const test = require('node:test');
const assert = require('node:assert/strict');

// Run with local Auth + Firestore emulators and a demo-* project. No SDK or
// credentials are needed; real emulator-issued tokens exercise security rules.
test('Firestore owner isolation and server-only action receipts', {
  skip: !process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST,
}, async () => {
  const firestore = process.env.FIRESTORE_EMULATOR_HOST;
  const auth = process.env.FIREBASE_AUTH_EMULATOR_HOST;
  const project = process.env.GCLOUD_PROJECT;
  assert.match(firestore, /^(?:127\.0\.0\.1|localhost):\d+$/);
  assert.match(auth, /^(?:127\.0\.0\.1|localhost):\d+$/);
  assert.match(project, /^demo-/);
  async function user() {
    const response = await fetch(`http://${auth}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=local-test`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ returnSecureToken: true }),
    });
    assert.equal(response.status, 200);
    const result = await response.json();
    return { uid: result.localId, token: result.idToken };
  }
  const owner = await user(), other = await user();
  async function access(path, caller, write = false) {
    const response = await fetch(`http://${firestore}/v1/projects/${project}/databases/(default)/documents/${path}`, {
      method: write ? 'PATCH' : 'GET', headers: { 'Content-Type': 'application/json',
        ...(caller ? { Authorization: `Bearer ${caller.token}` } : {}) },
      ...(write ? { body: JSON.stringify({ fields: { entries: { mapValue: { fields: {} } } } }) } : {}),
    });
    await response.arrayBuffer();
    return response.status;
  }
  for (const path of [`users/${owner.uid}/meal_logs/2026-11-10`,
    `users/${owner.uid}/profile/food_preferences`, `users/${owner.uid}/kitchen/test`]) {
    assert.equal(await access(path, owner, true), 200);
    assert.equal(await access(path, owner), 200);
    for (const caller of [other, null]) {
      assert.equal(await access(path, caller), 403);
      assert.equal(await access(path, caller, true), 403);
    }
  }
  const receipt = `ai_usage/${owner.uid}/coach_turns/test`;
  for (const caller of [owner, other, null]) {
    assert.equal(await access(receipt, caller), 403);
    assert.equal(await access(receipt, caller, true), 403);
  }

  const { initializeApp, deleteApp } = require('firebase-admin/app');
  const { getFirestore } = require('firebase-admin/firestore');
  const { createActionStore } = require('./coach_action_store');
  const app = initializeApp({ projectId: project });
  const database = getFirestore(app);
  try {
    const memory = `ai_usage/${owner.uid}/coach_preferences/latest`;
    const profile = `users/${owner.uid}/app_data/macrotime_profile_${owner.uid}`;
    await database.doc(`users/${owner.uid}/profile/food_preferences`).set({
      allergiesEstablished: true, allergies: ['peanut'],
    });
    await database.doc(memory).set({ likes: [], dislikes: ['salmon'], equipment: ['Rice cooker'] });
    await createActionStore(() => database).migrateFoodPreferences(owner.uid);

    const part = `${profile}/chunks/0`;
    const response = await fetch(`http://${firestore}/v1/projects/${project}/databases/(default)/documents/${part}`, {
      headers: { Authorization: `Bearer ${owner.token}` },
    });
    assert.equal(response.status, 200);
    assert.deepEqual(JSON.parse((await response.json()).fields.value.stringValue), {
      allergiesEstablished: true, allergies: ['peanut'], likes: [], dislikes: ['salmon'],
    });
    assert.equal(await access(part, other), 403);
    assert.equal(await access(memory, owner), 403);
  } finally {
    await database.terminate();
    await deleteApp(app);
  }
});
