// Time helpers. The model works in track-local wall-clock time, so every
// "YYYY-MM-DDTHH:MM" string is converted to an hour count (as if it were UTC)
// for simple arithmetic. DST shifts are ignored: at most one hour, twice a year.

/** Hours since 1970-01-01T00:00 for a local wall-clock string "YYYY-MM-DDTHH:MM". */
export function localHour(time: string): number {
  const y = Number(time.slice(0, 4));
  const mo = Number(time.slice(5, 7));
  const d = Number(time.slice(8, 10));
  const h = time.length >= 13 ? Number(time.slice(11, 13)) : 0;
  const mi = time.length >= 16 ? Number(time.slice(14, 16)) : 0;
  return Date.UTC(y, mo - 1, d, h, mi) / 3_600_000;
}

/** Inverse of localHour: "YYYY-MM-DDTHH:MM". */
export function localTimeString(hours: number): string {
  return new Date(Math.round(hours * 60) * 60_000).toISOString().slice(0, 16);
}

/** "YYYY-MM-DD" shifted by whole days. */
export function addDays(date: string, days: number): string {
  return localTimeString(localHour(date) + days * 24).slice(0, 10);
}

/** "HH:MM" for decimal clock hours (20.75 → "20:45"). */
export function clockString(hours: number): string {
  const total = Math.round(hours * 60);
  const h = Math.floor(total / 60) % 24;
  const m = total % 60;
  return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}`;
}

/** 12-hour label for decimal clock hours (20.0 → "8 PM", 20.5 → "8:30 PM"). */
export function clock12(hours: number): string {
  const total = Math.round(hours * 60);
  const h24 = Math.floor(total / 60) % 24;
  const m = total % 60;
  const suffix = h24 >= 12 ? "PM" : "AM";
  const h12 = h24 % 12 === 0 ? 12 : h24 % 12;
  return m === 0 ? `${h12} ${suffix}` : `${h12}:${String(m).padStart(2, "0")} ${suffix}`;
}

/** Track-local "YYYY-MM-DD" for an instant, in an IANA time zone. */
export function localDateIn(timeZone: string, at: Date): string {
  // en-CA formats as YYYY-MM-DD.
  return new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(at);
}

/** Track-local clock hours (e.g. 17.3) for an instant, in an IANA time zone. */
export function localClockHoursIn(timeZone: string, at: Date): number {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone,
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  }).formatToParts(at);
  const h = Number(parts.find((p) => p.type === "hour")?.value ?? 0);
  const m = Number(parts.find((p) => p.type === "minute")?.value ?? 0);
  return h + m / 60;
}

/** Short weekday ("Fri") for a "YYYY-MM-DD" date. */
export function weekdayShort(date: string): string {
  const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  return names[new Date(localHour(date) * 3_600_000).getUTCDay()];
}
