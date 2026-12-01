"use strict";

const { randomUUID } = require("node:crypto");
const { digest } = require("./coach_action_store");
const { parseCoachActionRequest } = require("./coach_actions");

const lifetimeMs = 11 * 60 * 1000;
const leaseMs = 245000;
const maxAttempts = 2;
const active = job => job?.phase === "queued" || job?.phase === "running";
const idPattern = /^[a-zA-Z0-9_-]{1,100}$/;
const genericFailure = "Coach couldn't finish this meal plan. Try again.";

function createCoachPlanJobs({ getFirestore, requireAuth, HttpsError, generate, sendNotification, now = Date.now }) {
  function refs(uid, requestId) {
    const db = getFirestore();
    const user = db.collection("users").doc(uid);
    const privateUser = db.collection("ai_usage").doc(uid);
    return {
      db,
      view: user.collection("coach_planning").doc("latest"),
      job: privateUser.collection("coach_planning").doc("latest"),
      event: requestId ? privateUser.collection("coach_plan_queue").doc(requestId) : null,
    };
  }

  async function start(request) {
    const uid = requireAuth(request);
    const data = request.data;
    let parsed;
    try {
      parsed = parseCoachActionRequest(data);
      if ((!data?.planningMode && !data?.backgroundTurn) || !parsed.local) throw Error("planning mode");
    } catch (_) {
      throw new HttpsError("invalid-argument", "Choose how you want Coach to plan your meals.");
    }
    const { db, job, view, event } = refs(uid, data.requestId);
    const fingerprint = digest(data);
    return db.runTransaction(async transaction => {
      const existing = (await transaction.get(job)).data();
      if (existing?.requestId === data.requestId) {
        if (existing.fingerprint !== fingerprint) {
          throw new HttpsError("failed-precondition", "Start a new meal plan request.");
        }
        return { requestId: data.requestId };
      }
      if (active(existing) && existing.expiresAt > now()) {
        throw new HttpsError("already-exists", "Coach is already working on your meal plan.");
      }
      const expiresAt = now() + lifetimeMs;
      transaction.set(job, { requestId: data.requestId, fingerprint, request: data,
        phase: "queued", attempts: 0, expiresAt });
      transaction.set(view, { requestId: data.requestId, message: data.message, mode: data.planningMode ?? "turn",
        baseVersion: data.current?.versionId ?? null, phase: "queued", expiresAt,
        ...(data.backgroundTurn && parsed.current ? {
          basePlan: parsed.current.plan,
          baseGoals: data.localGoals ?? data.fallbackGoals,
          baseTemporaryGoals: data.localGoals == null,
        } : {}) });
      transaction.create(event, {});
      return { requestId: data.requestId };
    });
  }

  // Both the worker and the notification opt-in can race to deliver. Claim a
  // single send in Firestore. A messaging failure never removes a ready plan.
  async function notify(uid, requestId) {
    const { db, job } = refs(uid);
    const token = await db.runTransaction(async transaction => {
      const state = (await transaction.get(job)).data();
      if (state?.requestId !== requestId || state.phase !== "ready" || state.notifyPlan === false ||
          !state.token || state.notified) return null;
      transaction.update(job, { notified: true, token: null });
      return state.token;
    });
    if (!token) return;
    try {
      await sendNotification(token);
    } catch (error) {
      console.warn("Meal plan notification failed", { code: error.code ?? "unknown" });
    }
  }

  async function registerNotification(request) {
    const uid = requireAuth(request);
    const { requestId, token } = request.data ?? {};
    if (typeof requestId !== "string" || !idPattern.test(requestId) ||
        typeof token !== "string" || !/^[a-zA-Z0-9:_-]{15,4096}$/.test(token)) {
      throw new HttpsError("invalid-argument", "Invalid meal plan notification registration.");
    }
    const { db, job } = refs(uid);
    const registered = await db.runTransaction(async transaction => {
      const state = (await transaction.get(job)).data();
      if (state?.requestId !== requestId || (!active(state) && (state.phase !== "ready" || state.notifyPlan === false))) return false;
      if (!state.notified) transaction.update(job, { token });
      return true;
    });
    if (registered) await notify(uid, requestId);
    return { registered };
  }

  async function retire(request) {
    const uid = requireAuth(request);
    const { requestId } = request.data ?? {};
    if (typeof requestId !== "string" || !idPattern.test(requestId)) {
      throw new HttpsError("invalid-argument", "Invalid meal plan request.");
    }
    const { db, job, view, event } = refs(uid, requestId);
    await db.runTransaction(async transaction => {
      const state = (await transaction.get(job)).data();
      if (state?.requestId !== requestId || state.phase === "retired") return;
      transaction.set(job, { requestId, fingerprint: state.fingerprint, phase: "retired" });
      transaction.delete(view);
      if (active(state)) transaction.delete(event);
    });
    return {};
  }

  async function work({ params: { uid, requestId } }) {
    const { db, job, view, event } = refs(uid, requestId);
    const claimId = randomUUID();
    const state = await db.runTransaction(async transaction => {
      const current = (await transaction.get(job)).data();
      if (current?.requestId !== requestId || !active(current)) {
        transaction.delete(event);
        return null;
      }
      const timestamp = now();
      if (current.phase === "running" && current.leaseUntil > timestamp) {
        // A retried event must not acknowledge a still-leased job after a
        // worker interruption. Retry until it completes or the lease expires.
        throw Error("Meal plan job is already leased");
      }
      if (current.expiresAt <= timestamp || current.attempts >= maxAttempts) {
        transaction.set(job, { requestId, fingerprint: current.fingerprint, phase: "failed" });
        transaction.update(view, { phase: "failed", failure: genericFailure });
        transaction.delete(event);
        return null;
      }
      transaction.update(job, { phase: "running", claimId,
        attempts: current.attempts + 1, leaseUntil: timestamp + leaseMs });
      transaction.update(view, { phase: "running" });
      return current;
    });
    if (!state) {
      await notify(uid, requestId);
      return;
    }
    let result, phase, failure, notifyPlan, expectedVersions;
    try {
      result = await generate({ auth: { uid }, data: state.request });
      phase = ["kitchenEmpty", "clarification"].includes(result.kind) ? result.kind : "ready";
      notifyPlan = result.kind === "complete" && !!result.plan;
      if (!state.request.backgroundTurn && phase === "ready" && result.kind !== "conversation" && (!notifyPlan || result.localChanges != null)) {
        throw Error("Invalid background plan result");
      }
      if (state.request.backgroundTurn && result.localChanges) {
        const { upserts, deletes } = result.localChanges;
        const byId = new Map((state.request.localVersions ?? []).map(row => [row.id, row.version]));
        const ids = [...upserts.map(row => row.id), ...deletes];
        if (ids.length && !state.request.localVersions) throw Error("Missing Meal Log versions");
        expectedVersions = Object.fromEntries(ids.map(id => [id, byId.get(id) ?? null]));
      }
    } catch (error) {
      console.warn("Meal plan job failed", { code: error.code ?? "unknown" });
      if (state.attempts + 1 < maxAttempts && ["unavailable", "deadline-exceeded", "internal"].includes(error.code)) {
        await db.runTransaction(async transaction => {
          const current = (await transaction.get(job)).data();
          if (current?.claimId === claimId) {
            transaction.update(job, { phase: "queued", claimId: null, leaseUntil: null });
            transaction.update(view, { phase: "queued" });
          }
        });
        throw Error("Retry meal plan generation");
      }
      phase = "failed";
      failure = error instanceof HttpsError && ["resource-exhausted", "failed-precondition"].includes(error.code)
        ? error.message : genericFailure;
      result = null;
    }
    await db.runTransaction(async transaction => {
      const current = (await transaction.get(job)).data();
      if (current?.claimId !== claimId) return;
      // Discard the input, Meal Log snapshot, and notification token as soon
      // as they are no longer needed. The read-only view stores the result.
      transaction.set(job, { requestId, fingerprint: current.fingerprint, phase,
        ...(phase === "ready" ? { notifyPlan } : {}),
        ...(notifyPlan && current.token ? { token: current.token } : {}) });
      // Existing apps already accept a clarification as a completed Coach result.
      transaction.update(view, { phase: phase === "clarification" ? "ready" : phase,
        result, failure: failure ?? null, ...(expectedVersions ? { expectedVersions } : {}) });
      transaction.delete(event);
    });
    await notify(uid, requestId);
  }
  return { start, registerNotification, retire, work };
}

module.exports = { createCoachPlanJobs };
