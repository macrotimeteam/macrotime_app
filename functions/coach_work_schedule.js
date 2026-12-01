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
  const schedule = raw.map(shift => {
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
    if (shift.kind === "school") {
      return { shift: { date: shift.date, start: shift.start, end: shift.end,
        kind: "school", mealAccess: "none" }, start, end };
    }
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
  const classes = schedule.filter(entry => entry.shift.kind === "school").sort((a, b) => a.start - b.start);
  const classBlocks = [];
  for (const entry of classes) {
    const previous = classBlocks.at(-1);
    if (previous && previous.shift.date === entry.shift.date &&
        entry.start <= previous.end + schoolPassingMinutes && entry.end - previous.start < dayMinutes) {
      if (entry.end > previous.end) {
        previous.end = entry.end;
        previous.shift.end = entry.shift.end;
      }
    } else classBlocks.push(entry);
  }
  return [...classBlocks, ...schedule.filter(entry => entry.shift.kind !== "school")];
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

function conflictingShift(schedule, day, time, slot) {
  if (!schedule.length || !date(day) || typeof time !== "string" || !clockPattern.test(time)) return null;
  const dateStart = dayStart(day);
  const meal = dateStart + minutes(time);
  const window = Object.hasOwn(mealWindows, slot) ? mealWindows[slot] : null;
  return schedule.find(({ shift, start, end, breakStart, breakEnd }) => {
    const during = meal >= start && meal < end;
    if (shift.kind === "school") return during;
    if (window && start < dateStart + window[1] && end > dateStart + window[0]) {
      const blocked = timingConflict(shift.mealTiming?.[slot], meal, start, end);
      if (blocked !== undefined) return blocked;
    }
    return shift.mealAccess !== "anytime" && during &&
      !(shift.mealAccess === "breakOnly" && meal >= breakStart && meal < breakEnd);
  })?.shift ?? null;
}

module.exports = { parseWorkSchedule, conflictingShift };
