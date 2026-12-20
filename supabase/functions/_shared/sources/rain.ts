// Rain sources are swappable. The model only sees HourlyWeather.precipMm; a
// RainSource can overwrite the *past* hours with a better estimate (NOAA MRMS
// radar + gauges, or a track's own station) before the model runs.
//
// v1: OpenMeteoPastRain (model reanalysis, already in the forecast response).
// Later: MrmsRain reads hourly values that a GRIB2 worker writes into
// rain_observations (source = 'mrms'); StationRain reads a linked station.

import type { HourlyWeather } from "../model/types.ts";

export interface RainSource {
  /** Stored in rain_observations.source and shown in the payload. */
  readonly name: string;
  /** Observed rain, mm, keyed by track-local "YYYY-MM-DDTHH:MM", for hours before `beforeLocal`. */
  observedRain(trackId: string, fromLocal: string, beforeLocal: string): Promise<Map<string, number>>;
}

/** The forecast response already carries past precipitation, so this source adds nothing. */
export class OpenMeteoPastRain implements RainSource {
  readonly name = "open_meteo";
  async observedRain(): Promise<Map<string, number>> {
    return new Map();
  }
}

/** Replace past hours' precipitation with observed values where the source has them. */
export function applyObservedRain(hourly: HourlyWeather[], observed: Map<string, number>): HourlyWeather[] {
  if (observed.size === 0) return hourly;
  return hourly.map((h) => (observed.has(h.time) ? { ...h, precipMm: observed.get(h.time)! } : h));
}
