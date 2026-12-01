"use strict";

const { date } = require("./coach");
const dayMinutes = 1440;
const clockPattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
const fields = new Set(["date", "start", "end", "mealAccess", "breakStart", "breakEnd", "kind", "mealTiming"]);
const mealWindows = { breakfast: [420, 600], lunch: [690, 840], dinner: [1020, 1200] };
const schoolPassingMinutes = 15;
const timingChoices = new Set(["during", "outside", "before", "after", "skip"]);

function minutes(time) {
  if (typeof time !== "string" || !clockPattern.test(time)) throw Error("work schedule time");
  return Number(time.slice(0, 2)) * 60 + Number(time.slice(3));
}

function dayStart(day) {
  return Date.parse(day + "T00:00:00Z") / 60000;
}

function parseWorkSchedule(raw) {
  if (raw === undefined) return [];
  if (!Array.isArray(raw) || raw.length > 500) throw Error("work schedule");
  return raw.map(shift => {
    if (!shift || typeof shift !== "object" || Array.isArray(shift) ||
        Object.keys(shift).some(key => !fields.has(key)) || !date(shift.date) ||
        (Object.hasOwn(shift, "kind") && !["work", "school"].includes(shift.kind)) ||
        !["anytime", "breakOnly", "none"].includes(shift.mealAccess)) throw Error("work shift");
    const timing = shift.mealTiming;
    if (Object.hasOwn(shift, "mealTiming") && (!timing || typeof timing !== "object" || Array.isArray(timing) ||
        Object.entries(timing).some(([slot, value]) => !Object.hasOwn(mealWindows, slot) || !timingChoices.has(value)))) {
      throw Error("work shift meal timing");
    }
    const day = dayStart(shift.date);
    const start = day + minutes(shift.start);
    let end = day + minutes(shift.end);
    if (end === start) throw Error("work shift length");
    if (end < start) end += dayMinutes;
    let breakStart, breakEnd;
    if (shift.mealAccess === "breakOnly") {
      breakStart = day + minutes(shift.breakStart);
      breakEnd = day + minutes(shift.breakEnd);
      if (end >= day + dayMinutes) {
        if (breakStart < start) breakStart += dayMinutes;
        if (breakEnd < start) breakEnd += dayMinutes;
      }
      if (breakStart < start || breakEnd <= breakStart || breakEnd > end) throw Error("work shift break");
    } else if (Object.hasOwn(shift, "breakStart") || Object.hasOwn(shift, "breakEnd")) {
      throw Error("unexpected work shift break");
    }
    return { shift, start, end, breakStart, breakEnd };
  });
}

function timingConflict(choice, meal, start, end) {
  switch (choice) {
    case "during": return false;
    case "skip": return true;
    case "before": return meal >= start;
    case "after": return meal < end;
    case "outside": return meal >= start && meal < end;
  }
}

function schoolMealConflict(schedule, day, dateStart, window, slot, meal) {
  const from = dateStart + window[0], until = dateStart + window[1];
  const classes = schedule.filter(({ shift, start, end }) =>
    shift.kind === "school" && shift.date === day && start <= until && end > from)
    .sort((a, b) => a.start - b.start);
  const groups = [];
  for (const entry of classes) {
    const last = groups.at(-1);
    if (last && entry.start > from && entry.start <= last.latest.end + schoolPassingMinutes) {
      last.entries.push(entry);
      if (entry.end > last.latest.end) last.latest = entry;
    } else {
      groups.push({ entries: [entry], latest: entry });
    }
  }
  for (const { entries, latest } of groups) {
    if (entries.length < 2) continue;
    const [first] = entries;
    const choices = new Set(entries.filter(({ start }) => start < until)
      .map(({ shift }) => shift.mealTiming?.[slot]).filter(Boolean));
    if (choices.size !== 1) continue;
    const [choice] = choices;
    if (timingConflict(choice, meal, first.start, latest.end)) {
      return { date: day, start: first.shift.start, end: latest.shift.end,
        kind: "school", mealAccess: "anytime", mealTiming: { [slot]: choice } };
    }
  }
  return null;
}

function conflictingShift(schedule, day, time, slot) {
  if (!schedule.length || !date(day) || typeof time !== "string" || !clockPattern.test(time)) return null;
  const dateStart = dayStart(day);
  const meal = dateStart + minutes(time);
  const window = Object.hasOwn(mealWindows, slot) ? mealWindows[slot] : null;
  const schoolConflict = window && schoolMealConflict(schedule, day, dateStart, window, slot, meal);
  if (schoolConflict) return schoolConflict;
  return schedule.find(({ shift, start, end, breakStart, breakEnd }) => {
    const during = meal >= start && meal < end;
    if (window && start < dateStart + window[1] && end > dateStart + window[0]) {
      const blocked = timingConflict(shift.mealTiming?.[slot], meal, start, end);
      if (blocked !== undefined) return blocked;
    }
    return shift.mealAccess !== "anytime" && during &&
      !(shift.mealAccess === "breakOnly" && meal >= breakStart && meal < breakEnd);
  })?.shift ?? null;
}

module.exports = { parseWorkSchedule, conflictingShift };
