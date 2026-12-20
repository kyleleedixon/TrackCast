# TrackCast condition model (v1, rules-based)

This folder is the whole model. **All numbers are in `config.ts`.** The rest is
plumbing:

| File | What it does |
|---|---|
| `config.ts` | ★ Every threshold, weight and limit. Tune here. |
| `conditionModel.ts` | The rules below, as one pure function: weather in, call out. |
| `summary.ts` | The plain-English sentence templates. |
| `sun.ts` | Sunset from latitude/longitude (NOAA equations). |
| `time.ts` | Local-time helpers. |
| `types.ts` | Input and output shapes. |

## How a call is made

For each track and each of the next 7 evenings, the model works out a
**moisture index** at the middle of three periods: Early (6:45 PM), Middle
(8:15 PM) and Late (10:00 PM). Roughly, 0 means bone dry and 1 or more means
soaked. Each index then maps to a label:

| Moisture index | Label |
|---|---|
| ≥ 0.72 | **Heavy** |
| 0.50 – 0.72 | **Tacky** |
| 0.30 – 0.50 | **Slick** |
| < 0.30 | **Dry-slick** |

The index is built up like this:

1. **Start: a normally prepped track** (`basePreppedMoisture`, 0.66, which is tacky).
2. **Recent rain.** Rain in the three 24-hour windows before 6 PM counts at
   ×1.0, ×0.6 and ×0.35. The newest window includes rain forecast earlier
   that day. Part of each window's evaporation (ET0) is subtracted, so a dry,
   hot spell pulls the base drier. Clay-rich soil holds rain longer. Wet adds
   up to +0.55; a dry spell takes away up to −0.12.
3. **Drying since prep.** From 3 PM (or the end of the last rain, if later)
   up to the period, hourly ET0 is added up. Wind and sun boost it, because a
   bare, dark clay surface dries faster than the grass ET0 is defined for.
   Each boosted mm removes 0.03.
4. **Soil.** Sandy soil (10% clay) dries 1.25× as fast; heavy clay (50%) dries
   0.75× as fast. If soil data is missing, 25% clay is assumed and the app says so.
5. **Laps.** Racing grinds the moisture out: −0.08 by the middle, −0.17 by
   the late period.
6. **Comeback.** After sunset, if the temperature and dew point are within 3 °C
   of each other and the wind is light, the surface can take some moisture
   back (up to +0.10, building over two hours). If that adds at least 0.02,
   the call says "may come back a little after dark."
7. **Calibration.** A per-track (or state, or global) drying multiplier and
   moisture offset, learned weekly from racers' post-race reports. These are
   1.0 and 0 until there are enough reports.

**Rain during the evening wins over everything.** If any hour from 6 to 11 PM
has 0.5 mm or more of rain, the total is 1 mm or more, or the chance of rain
is 50% or higher, the app shows a rain-risk warning instead of a call.

**Confidence** starts at high (tonight or tomorrow), medium (2–3 days out) or
low (4 or more days out). It then drops one step for each doubt, at most two
steps in all. The doubts are: a period sitting within 0.04 of a label line, a
30–49% chance of rain in the evening, an uncertain chance of rain earlier that
day, and near-freezing temperatures.

**Watering is unknown.** Every call carries a note that the track crew's
watering can change conditions.

## Tuning workflow

```bash
npm test          # hand-made scenarios; prints every call
npm run preview   # live 7-evening calls for the seed track
npm run preview -- 41.65 -91.53 "Some Track"   # any coordinates
```

1. Change a number in `config.ts`.
2. Run both commands and read the calls. Do they match what you'd expect at the track?
3. If a scenario test now fails, decide whether the test or the number is wrong.
4. Bump `MODEL_VERSION`, so stored predictions show which rules produced them.

## Known limits (v1)

- Past rain comes from Open-Meteo's model, not radar or gauges. NOAA MRMS can
  plug in later through `sources/rain.ts`.
- Soil data describes the native ground, not the hauled-in racing clay. Admins
  can set `clay_override` per track.
- Every number here is a starting guess. Post-race reports and calibration are
  how it gets better.
