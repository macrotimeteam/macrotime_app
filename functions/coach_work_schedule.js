"use strict";

const { date } = require("./coach");
const dayMinutes = 1440;
const clockPattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
const fields = new Set(["date", "start", "end", "mealAccess", "breakStart", "breakEnd", "kind"]);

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

function conflictingShift(schedule, day, time) {
  if (!schedule.length || !date(day) || typeof time !== "string" || !clockPattern.test(time)) return null;
  const meal = dayStart(day) + minutes(time);
  return schedule.find(({ shift, start, end, breakStart, breakEnd }) =>
    shift.mealAccess !== "anytime" && meal >= start && meal < end &&
    !(shift.mealAccess === "breakOnly" && meal >= breakStart && meal < breakEnd))?.shift ?? null;
}

module.exports = { parseWorkSchedule, conflictingShift };
