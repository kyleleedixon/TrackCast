// Air numbers racers use for fuel jetting. Physics, not tuning, so the
// constants live here rather than in config.ts. TrackCast reports the air; it
// doesn't recommend jet sizes.

export interface AirMetrics {
  /** Water in the air, grains per pound of dry air (7,000 grains = 1 lb). */
  grains: number;
  /** Altitude in the standard atmosphere with the same air density, feet. */
  densityAltitudeFt: number;
  /** Air density as a percentage of sea-level standard (1.225 kg/m³). */
  airDensityPct: number;
  /** Station pressure, inches of mercury (not sea-level corrected). */
  pressureInHg: number;
}

/** Saturation vapor pressure over water, hPa (Buck 1981). */
export function vaporPressureHpa(dewPointC: number): number {
  return 6.1121 * Math.exp((18.678 - dewPointC / 234.5) * (dewPointC / (257.14 + dewPointC)));
}

/** pressureHpa is surface (station) pressure at the track's elevation. */
export function airMetrics(tempC: number, dewPointC: number, pressureHpa: number): AirMetrics {
  const pv = Math.min(vaporPressureHpa(dewPointC), pressureHpa * 0.2);
  const pd = pressureHpa - pv;
  const tK = tempC + 273.15;
  const rho = (pd * 100) / (287.058 * tK) + (pv * 100) / (461.495 * tK); // kg/m³
  const densityAltitudeFt = 145442.16 * (1 - Math.pow(rho / 1.225, 0.234969));
  const grains = 7000 * 0.621945 * (pv / pd);
  return {
    grains: Math.round(grains),
    densityAltitudeFt: Math.round(densityAltitudeFt / 10) * 10,
    airDensityPct: Math.round((rho / 1.225) * 1000) / 10,
    pressureInHg: Math.round((pressureHpa / 33.8639) * 100) / 100,
  };
}
