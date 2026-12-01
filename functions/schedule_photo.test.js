"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const { readSchedulePhoto, validateSchedulePhoto } = require("./schedule_photo");
const { parseWorkSchedule, conflictingShift } = require("./coach_work_schedule");

test("schedule photos keep only valid visible dates, days, and local clock times", () => {
  const row = { date: null, weekdays: [5, 1, 3, 1], start: "22:00", end: "06:00", label: "  Chemistry  " };
  const result = validateSchedulePhoto({ startDate: "2026-11-30", endDate: "2027-01-22", uncertain: false,
    entries: [row, row, { ...row, weekdays: [8] }, { ...row, date: "2026-02-30" },
      { ...row, start: "9:00" }, { ...row, date: "2026-12-02", weekdays: [] }] }, "school");
  assert.deepEqual(result, { startDate: "2026-11-30", endDate: "2027-01-22", uncertain: true,
    entries: [
      { date: null, weekdays: [1, 3, 5], start: "22:00", end: "06:00", label: "Chemistry" },
      { date: "2026-12-02", weekdays: [], start: "22:00", end: "06:00", label: "Chemistry" },
    ] });
});

test("schedule import sends the original image to Gemini and omits work labels", async () => {
  const image = { mimeType: "image/png", data: "sample" };
  const calls = [];
  const analyze = readSchedulePhoto({
    requireImage: () => image,
    enforceRateLimit: async (...args) => calls.push(args),
    callGemini: async (options) => {
      assert.match(options.systemInstruction, /photo as a work schedule/);
      assert.deepEqual(options.parts[1].inline_data, { mime_type: "image/png", data: "sample" });
      return JSON.stringify({ entries: [
        { date: "2026-11-30", weekdays: [], start: "09:00", end: "17:00", label: "Employee name" },
      ], uncertain: false });
    },
    parseJsonObject: JSON.parse,
    HttpsError: Error,
  });
  const result = await analyze({ app: {}, data: { kind: "work" } });
  assert.deepEqual(calls, [["schedule_photo_guest_pool", "guestSchedulePhoto"]]);
  assert.equal(result.entries[0].label, null);
  await assert.rejects(analyze({ data: { kind: "school" } }));
});

test("school hours block all meals and snacks even with a legacy school meal break", () => {
  const day = "2026-11-30";
  const school = { kind: "school", date: day, start: "09:00", end: "15:00", mealAccess: "breakOnly",
    breakStart: "12:00", breakEnd: "12:30", mealTiming: { lunch: "during" } };
  const work = { date: day, start: "22:00", end: "06:00", mealAccess: "none" };
  const schedule = parseWorkSchedule([school, work]);
  assert.deepEqual(conflictingShift(schedule, day, "12:15", "lunch"),
    { kind: "school", date: day, start: "09:00", end: "15:00", mealAccess: "none" });
  assert.equal(conflictingShift(schedule, day, "14:30", "snack")?.kind, "school");
  assert.equal(conflictingShift(schedule, day, "15:00", "dinner"), null);
  assert.equal(conflictingShift(schedule, "2026-12-01", "05:15"), work);
});

test("work meal preferences apply to the matching meal and overlapping date", () => {
  const day = "2026-11-30";
  const nextDay = "2026-12-01";
  const shift = { kind: "work", date: day, start: "09:00", end: "13:00", mealAccess: "anytime",
    mealTiming: { breakfast: "before", lunch: "skip" } };
  const nightShift = { kind: "work", date: day, start: "22:00", end: "08:00", mealAccess: "anytime",
    mealTiming: { breakfast: "after" } };
  const schedule = parseWorkSchedule([shift, nightShift]);
  assert.equal(conflictingShift(schedule, day, "08:45", "breakfast"), null);
  assert.equal(conflictingShift(schedule, day, "13:30", "breakfast"), shift);
  assert.equal(conflictingShift(schedule, day, "15:00", "lunch"), shift);
  assert.equal(conflictingShift(schedule, day, "18:30", "dinner"), null);
  assert.equal(conflictingShift(schedule, nextDay, "07:30", "breakfast"), nightShift);
  assert.equal(conflictingShift(schedule, nextDay, "08:00", "breakfast"), null);
  assert.equal(conflictingShift(schedule, nextDay, "12:00", "lunch"), null);
});

test("passing time blocks meals between consecutive same-day classes", () => {
  const day = "2026-11-30";
  const first = { kind: "school", date: day, start: "08:30", end: "09:45", mealAccess: "anytime",
    mealTiming: { breakfast: "outside" } };
  const next = { kind: "school", date: day, start: "10:00", end: "11:15", mealAccess: "anytime" };
  const last = { ...next, start: "11:31", end: "12:45", mealTiming: { lunch: "skip" } };
  const schedule = parseWorkSchedule([next, last, first]);
  for (const time of ["08:30", "09:50", "10:30"]) {
    const conflict = conflictingShift(schedule, day, time, "breakfast");
    assert.equal(conflict.start, "08:30");
    assert.equal(conflict.end, "11:15");
  }
  assert.equal(conflictingShift(schedule, day, "08:29", "breakfast"), null);
  assert.equal(conflictingShift(schedule, day, "11:15", "breakfast"), null);
  assert.equal(conflictingShift(schedule, day, "11:20", "lunch"), null);
  assert.equal(conflictingShift(schedule, day, "12:30", "lunch")?.kind, "school");
  assert.equal(conflictingShift(schedule, day, "12:45", "lunch"), null);

  for (const change of [{ date: "2026-12-01" }, { kind: "work" }, { start: "10:01" }]) {
    const unrelated = parseWorkSchedule([first, { ...next, ...change }]);
    assert.equal(conflictingShift(unrelated, day, "09:50", "snack"), null);
  }
});

test("a class that runs past midnight blocks the following date only until it ends", () => {
  const schedule = parseWorkSchedule([
    { kind: "school", date: "2026-11-30", start: "22:30", end: "00:45", mealAccess: "anytime" },
  ]);
  assert.equal(conflictingShift(schedule, "2026-12-01", "00:05", "snack")?.kind, "school");
  assert.equal(conflictingShift(schedule, "2026-12-01", "00:45", "breakfast"), null);
});
