// Shared types for the TrackCast condition model.
// Plain TypeScript: no enums or other non-erasable syntax, so the same files
// run in Supabase Edge Functions (Deno) and in Node 24 for tests and scripts.

export type ConditionLabel = "heavy" | "tacky" | "slick" | "black";
export type RubberRisk = "low" | "medium" | "high";
export type PeriodKey = "early" | "middle" | "late";
export type Confidence = "low" | "medium" | "high";

/** One hour of weather at the track. `time` is track-local wall-clock time, "YYYY-MM-DDTHH:MM". */
export interface HourlyWeather {
  time: string;
  tempC: number;
  rhPct: number;
  dewPointC: number;
  precipMm: number;
  /** Chance of precipitation; null for past hours on some sources. */
  precipProbPct: number | null;
  cloudPct: number;
  windMs: number;
  /** Reference evapotranspiration (FAO-56 ET0) for the hour, mm. */
  et0Mm: number;
  shortwaveWm2: number;
  /** Surface (station) pressure, hPa. Only used for the jetting numbers; null if missing. */
  pressureHpa?: number | null;
}

/** Per-track (or regional) correction learned from post-race reports. */
export interface Calibration {
  dryingMult: number;
  moistureOffset: number;
  /** −1 (rarely rubbers up) … 0 (neutral) … +1 (rubbers up often). Learned from reports. */
  rubberTendency?: number;
  /** Where it came from: "track", "state:IA", "soil_class:clay_high", "global" or "none". */
  scope: string;
}

export interface ModelInput {
  /** Track-local date of the evening, "YYYY-MM-DD". */
  eveningDate: string;
  /** Must cover at least 72 hours before 6 PM through 11 PM that evening. */
  hourly: HourlyWeather[];
  /** Sunset as local clock hours, e.g. 20.75 for 8:45 PM. */
  sunsetLocalHours: number;
  /** Topsoil clay %, or null if unknown (config.soil.defaultClayPct is used). */
  clayPct: number | null;
  /** 0 = tonight, 1 = tomorrow, … */
  leadDays: number;
  calibration?: Calibration;
}

export interface PeriodResult {
  key: PeriodKey;
  /** null when the evening has a rain-risk warning instead of a call. */
  label: ConditionLabel | null;
  /** Moisture index: about 0 = bone dry, 1+ = soaked. */
  moisture: number;
  /** How much the evening-comeback rule added to this period. */
  comebackAdded: number;
  /** Diagnostics for tuning. */
  dryingMm: number;
  lapsAdjust: number;
}

export interface RainRiskDetail {
  maxProbPct: number;
  totalMm: number;
  /** Local "HH:MM" of the wettest or most likely hour. */
  peakTime: string;
}

export interface ModelInputsUsed {
  antecedentWindows: { hoursAgo: string; rainMm: number; et0Mm: number; weight: number }[];
  antecedentWeightedMm: number;
  antecedentTerm: number;
  clayPctUsed: number;
  clayKnown: boolean;
  soilDryFactor: number;
  soilRetention: number;
  dryingStartLocal: string;
  calibration: Calibration;
  minEveningTempC: number;
}

export interface ModelOutput {
  modelVersion: string;
  eveningDate: string;
  rainRisk: boolean;
  rainRiskDetail: RainRiskDetail | null;
  periods: PeriodResult[];
  comeback: boolean;
  confidence: Confidence;
  confidenceReasons: string[];
  /** Chance the Late period goes Black (rubbered up); null when there's a rain-risk warning. */
  rubberRisk: RubberRisk | null;
  rubberRiskPoints: number;
  rubberRiskFactors: string[];
  summary: string;
  notes: string[];
  inputs: ModelInputsUsed;
}
