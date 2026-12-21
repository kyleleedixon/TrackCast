// ★ TrackCast condition model: EVERY tunable number lives in this file. ★
//
// Read model/README.md for what each rule does. Change a number, run
// `npm test` (scenario tests) and `npm run preview` (live calls for the
// seed track), and see whether the calls match what you'd expect at the track.
// Bump MODEL_VERSION whenever you change behaviour, so stored predictions
// can be told apart.

export const MODEL_VERSION = "rules-1.1.0"; // 1.1: Dry-slick removed, Black + rubber risk added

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

  /** Rule 7: labels from moisture. At or above heavyMin → Heavy, tackyMin → Tacky, below → Slick.
   *  Black is never a moisture label: it comes only from High rubber risk (below). */
  labels: {
    heavyMin: 0.72,
    tackyMin: 0.5,
  },

  /** Rule 7b: rubber ("Black") risk for the Late period. Weather alone can't
   *  see rubber, so this is a risk flag: points add up, and only High turns a
   *  Slick late period into Black. Medium shows as a note. */
  rubber: {
    middleSlickPoints: 2, // already Slick by the middle period
    hotDayC: 29, // daytime high at or above (≈ 84 °F)
    hotPoints: 1,
    dryDayEt0Mm: 5.5, // the day's total ET0: strong drying
    dryDayPoints: 1,
    noRecentRainPoints: 1, // no net rain in the last 72 hours
    sunnyMaxCloudPct: 30, // average cloud cover 10 AM–6 PM at or below
    sunnyPoints: 1,
    lowHumidityPct: 50, // average humidity 6–11 PM at or below
    lowHumidityPoints: 1,
    hardMoistureMax: 0.35, // late moisture this low means a hard, dry surface
    hardPoints: 1,
    hardClayPct: 30, // clay-rich soil packs harder
    hardClayPoints: 0.5,
    lapsPoints: 0.5, // most laps have been run by the late period
    comebackPoints: -1, // moisture coming back works against rubber
    tendencyPoints: 2, // × the track's learned rubberTendency (−1…+1)
    mediumMin: 3.5,
    highMin: 6,
  },

  /** Weekly calibration from racer reports (calibration.ts, calibrate-weekly). */
  calibration: {
    /** Only reports from the last 8 weeks, and each report trains once. */
    windowWeeks: 8,
    /** Weighted reports needed before a scope's values move. */
    minReports: 5, // a single track
    minReportsRegional: 10, // state, soil class, global
    /** How much each kind of report counts. Watered-during-the-night reports count 0. */
    weights: { postRaceOnSite: 1.5, postRace: 1.0, liveOnSite: 1.0, liveOffSite: 0.5 },
    /** On-site check-ins count this much more (rubber tendency uses it too). */
    onSiteWeight: 1.5,
    /** Moisture offset: += learningRate × mean label error × indexPerLabel, capped per week. */
    learningRate: 0.5,
    indexPerLabel: 0.2,
    maxOffsetStepPerWeek: 0.05,
    offsetLimit: 0.25,
    /** Drying multiplier: nudged when errors differ between high- and low-drying nights. */
    dryingStep: 0.05,
    dryingTrendMinLabels: 0.5, // difference in mean error between the two groups, in labels
    dryingTrendMinWeight: 3, // weighted reports needed in each group
    dryingMin: 0.6,
    dryingMax: 1.6,
    /** Outliers: 2+ labels away from both the crowd that night and the forecast. */
    outlierLabels: 2,
    /** Soil classes for the regional fallback, by clay %. */
    soilClassBreaks: { low: 20, high: 35 },
    /** Rubber tendency: how often each risk level is *expected* to go Black late. */
    rubberExpected: { low: 0.1, medium: 0.4, high: 0.75 },
    rubberLearningRate: 0.5,
    rubberMaxStepPerWeek: 0.15,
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
