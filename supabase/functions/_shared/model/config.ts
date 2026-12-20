// ★ TrackCast condition model: EVERY tunable number lives in this file. ★
//
// Read model/README.md for what each rule does. Change a number, run
// `npm test` (scenario tests) and `npm run preview` (live calls for the
// seed track), and see whether the calls match what you'd expect at the track.
// Bump MODEL_VERSION whenever you change behaviour, so stored predictions
// can be told apart.

export const MODEL_VERSION = "rules-1.0.0";

export const MODEL_CONFIG = {
  /** The evening window, local clock hours. Periods are measured at their midpoints. */
  evening: {
    startHour: 18, // 6 PM
    endHour: 23, // last hourly slot shown is 11 PM
    periods: {
      early: { label: "Early", from: 18.0, to: 19.5, mid: 18.75 },
      middle: { label: "Middle", from: 19.5, to: 21.0, mid: 20.25 },
      late: { label: "Late", from: 21.0, to: 23.0, mid: 22.0 },
    },
  },

  /** Where a normally prepped track starts (moisture index units). Tacky-ish. */
  basePreppedMoisture: 0.66,

  /** Rule 1: antecedent moisture. Rain in each 24-hour window before 6 PM. */
  antecedent: {
    // [0–24 h before 6 PM (includes earlier the same day), 24–48 h, 48–72 h]
    windowWeights: [1.0, 0.6, 0.35],
    /** Part of each window's ET0 that counts against stored moisture (dry spells dry the base out). */
    priorEvapFraction: 0.35,
    /** Moisture index added per weighted mm of rain. */
    rainPerMm: 0.02,
    /** Moisture index removed per weighted mm of net drying (a dry spell). */
    deficitPerMm: 0.02,
    maxRainBoost: 0.55,
    maxDeficit: 0.12,
  },

  /** Rule 2: drying power from the afternoon prep through each period. */
  drying: {
    /** Drying is counted from this local hour (about when crews finish prep)… */
    prepHour: 15,
    /** …or from the end of the last rain, if rain fell later than that. */
    wetHourMm: 0.2,
    /** Moisture index removed per mm of boosted ET0. */
    perMm: 0.03,
    /** ET0 already includes wind and sun; these extra boosts reflect a bare, dark clay surface. */
    windBoostFromMs: 2,
    windBoostPerMs: 0.05,
    windBoostMax: 1.5,
    sunBoostMax: 0.2, // +20 % in full sun (shortwave ≥ sunFullWm2)
    sunFullWm2: 800,
  },

  /** Rule 3: soil. More clay → dries slower and holds rain longer. */
  soil: {
    defaultClayPct: 25,
    clayLowPct: 10,
    clayHighPct: 50,
    dryFactorAtLowClay: 1.25,
    dryFactorAtHighClay: 0.75,
    retentionAtLowClay: 0.85,
    retentionAtHighClay: 1.15,
  },

  /** Rule 4: laps run. Racing grinds moisture out as the night goes on. */
  laps: { early: 0.0, middle: 0.08, late: 0.17 },

  /** Rule 5: evening comeback after sunset as the temp/dew-point spread narrows. */
  comeback: {
    maxSpreadC: 3.0,
    maxWindMs: 3.0,
    maxAdd: 0.1,
    /** Full effect this many hours after sunset. */
    rampHours: 2.0,
    /** Smallest addition that earns the "may come back" note. */
    flagMin: 0.02,
  },

  /** Rule 6: rain during the evening → warning instead of a call. */
  rainRisk: {
    hourMm: 0.5,
    totalMm: 1.0,
    probPct: 50,
  },

  /** Rule 7: labels. Moisture at or above each floor. */
  labels: {
    heavyMin: 0.72,
    tackyMin: 0.5,
    slickMin: 0.3,
  },

  /** Confidence: start from lead time, then step down for each doubt (at most two steps). */
  confidence: {
    highMaxLeadDays: 1,
    mediumMaxLeadDays: 3,
    nearThreshold: 0.04,
    ambiguousProbMin: 30,
    ambiguousProbMax: 49,
    sameDayAmbiguousProbMax: 60,
    coldEveningC: 1.0,
  },
} as const;

export type ModelConfig = typeof MODEL_CONFIG;
