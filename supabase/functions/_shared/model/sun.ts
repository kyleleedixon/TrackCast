// Sunset from coordinates, using NOAA's general solar position equations
// (https://gml.noaa.gov/grad/solcalc/solareqns.PDF). Accurate to a minute or
// two in the contiguous US, which is plenty for an evening forecast.

const RAD = Math.PI / 180;

function dayOfYear(y: number, m: number, d: number): number {
  return (Date.UTC(y, m - 1, d) - Date.UTC(y, 0, 1)) / 86_400_000 + 1;
}

function isLeap(y: number): boolean {
  return (y % 4 === 0 && y % 100 !== 0) || y % 400 === 0;
}

/**
 * Sunset for a calendar date at a point, as a UTC Date.
 * `date` is "YYYY-MM-DD" (the local date you care about). Returns null during
 * polar day/night, which can't happen in the lower 48.
 */
export function sunsetUtc(date: string, lat: number, lon: number): Date | null {
  const y = Number(date.slice(0, 4));
  const m = Number(date.slice(5, 7));
  const d = Number(date.slice(8, 10));
  const doy = dayOfYear(y, m, d);
  const daysInYear = isLeap(y) ? 366 : 365;

  // Iterate twice: the first pass guesses sunset near 6 PM local solar time.
  let utcMinutes = 720 - 4 * lon + 360;
  for (let i = 0; i < 2; i++) {
    const hour = utcMinutes / 60;
    const g = ((2 * Math.PI) / daysInYear) * (doy - 1 + (hour - 12) / 24);
    const eqTime =
      229.18 *
      (0.000075 +
        0.001868 * Math.cos(g) -
        0.032077 * Math.sin(g) -
        0.014615 * Math.cos(2 * g) -
        0.040849 * Math.sin(2 * g));
    const decl =
      0.006918 -
      0.399912 * Math.cos(g) +
      0.070257 * Math.sin(g) -
      0.006758 * Math.cos(2 * g) +
      0.000907 * Math.sin(2 * g) -
      0.002697 * Math.cos(3 * g) +
      0.00148 * Math.sin(3 * g);
    const cosH =
      Math.cos(90.833 * RAD) / (Math.cos(lat * RAD) * Math.cos(decl)) -
      Math.tan(lat * RAD) * Math.tan(decl);
    if (cosH < -1 || cosH > 1) return null;
    const haDeg = Math.acos(cosH) / RAD;
    utcMinutes = 720 - 4 * (lon - haDeg) - eqTime;
  }
  return new Date(Date.UTC(y, m - 1, d) + utcMinutes * 60_000);
}
