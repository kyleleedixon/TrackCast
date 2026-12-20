# TrackCast: build plan (for approval)

Status: **approved 2026-12-19.** Build path: GitHub Actions (§0.1, option 1). Admin: web page. Day tabs: Fri · Sat · Sun, then tonight and the rest.
Slice 1 is in progress; see README.md.

---

## 0. Blockers and decisions before slice 1

### 0.1 This Mac can't produce a TestFlight build (blocker)

| Fact | Detail |
|---|---|
| This machine | MacBook Pro 11,4 (mid-2015, Intel), macOS 12.7.6, Command Line Tools only (no Xcode) |
| Newest Xcode it can run | Xcode 14.2 (iOS 16 SDK). That can't build an iOS 17 target. |
| Apple's upload rule | Since **April 28, 2026**, App Store Connect only accepts builds from **Xcode 26+ / iOS 26 SDK** |
| Xcode 26 needs | macOS 15.6 (Sequoia) or later, which this Mac can't officially run |

Options:

1. **GitHub Actions builds and uploads to TestFlight (works today, $0 to start).** A `macos-26` runner builds with fastlane and uploads. You test on your phone through TestFlight. The downside is a slow loop: about 10–15 minutes from change to phone, and no Simulator or SwiftUI previews here. Private repos get 2,000 free Actions minutes a month, but macOS minutes count 10×, so that's about 200 macOS minutes (roughly 15 builds). Public repos are free.
2. **An Apple Silicon Mac.** A used M1 MacBook Air is roughly $400–600. This gives the fast loop: Simulator, previews and direct uploads. **Recommended if racing season is the deadline.**
3. **A rented cloud Mac** (MacinCloud, AWS EC2 Mac and others), about $30–100 a month, used over remote desktop.

The backend, the condition model and its tests don't depend on Xcode, so those parts of slice 1 can start on this Mac today.

### 0.2 Other decisions

- **Open-Meteo licensing.** See section 5. The free tier is non-commercial *and* capped at 10,000 calls a day. Your requested refresh cadence (every 3 hours, plus hourly for hot tracks) for about 1,500 tracks goes over that cap no matter how the commercial question is answered. Plan: build on the free tier with a slower schedule, then switch to Standard (**$29/month**) at launch.
- **Admin screen.** I recommend one static web page (`admin/index.html`, using supabase-js) that you open in a browser and sign into as admin. Reviewing, merging and CSV import are much easier on a laptop than on a phone, and the page needs no hosting. The alternative is a hidden admin section inside the iOS app.
- **Day-tab order.** Proposed: `Fri · Sat · Sun | Today · then the other days in date order`, with "Tonight" marked, and tonight selected when the app opens. Tell me if you'd rather always open on the coming Friday.

---

## 1. Architecture

```
┌──────────────── iOS app (SwiftUI, iOS 17+) ────────────────┐
│ Track list · Track detail · Report sheets · Add track ·    │
│ About.  Anonymous Supabase session (JWT kept in Keychain). │
│ Calls ONLY Supabase. Never calls a weather API.            │
└───────────────┬────────────────────────────────────────────┘
                │ HTTPS (anon key + user JWT, row-level security)
┌───────────────▼──────────── Supabase ──────────────────────┐
│ Postgres + PostGIS                                          │
│   tracks, predictions, forecast_cache, reports, flags,      │
│   calibration, calibration_log, accuracy views              │
│ Edge Functions (Deno/TypeScript)                            │
│   forecast         GET cached 7-evening forecast (on-demand │
│                    recompute when stale)                    │
│   live-report · post-race-report · submit-track ·           │
│   flag-track · admin-import                                 │
│   refresh-forecasts  (pg_cron → pg_net, batched)            │
│   soil-lookup        (once per track)                       │
│   calibrate-weekly · morning-prompts (APNs push)            │
│ _shared/model/   ← THE condition model + config.ts          │
│ _shared/sources/ ← WeatherSource / RainSource / SoilSource  │
└──────┬──────────────┬───────────────┬──────────────────────┘
       │              │               │
  Open-Meteo     NWS api.weather.gov  USDA SDA (SSURGO)      [later: MRMS worker,
  (primary)      (fallback forecast)  (clay %, once)          track stations]
```

Key choices:

- **Supabase, as you suggested.** I found no strong reason to pick anything else. It covers Postgres with PostGIS (for "nearby" and duplicate checks within 1 mile), pg_cron and pg_net (scheduled jobs), Edge Functions (keeps keys on the server), **anonymous sign-ins** (each device gets a real ID that row-level security understands, which beats a home-made device ID) and row-level security.
- **The model runs on the server, not in the app.** That gives one source of truth, every prediction is stored with its inputs, calibration can rerun it, and you can tune it without an app update. The app only displays results.
- **Sunset is calculated on the server** with the NOAA solar algorithm (`_shared/model/sun.ts`), because the comeback rule needs it. It ships to the app in the forecast payload.
- **Rain source can be swapped.** The `RainSource` interface has `OpenMeteoPastRain` (v1). `MrmsRain` comes later. Hourly rain is stored in `rain_observations` with a `source` column, so we can switch sources and compare them over time.
- **Ready for stations.** `tracks.station_id` is nullable now. Later, a `stations` table plus a `StationSource` will feed the same model inputs.
- **The Supabase "anon key" is a public key by design.** It goes in the app and row-level security protects the data. The service-role key, the APNs key and any paid Open-Meteo key stay in Supabase secrets.

---

## 2. Database schema (Postgres, first migration draft)

```sql
create extension if not exists postgis;

create type track_status   as enum ('verified','unverified','pending','closed');
create type track_source   as enum ('osm','sanction_csv','user_submission','admin');
create type cond_label     as enum ('heavy','tacky','slick','black');  -- changed 2026-12-20: Black replaced Dry-slick
create type forecast_verdict as enum ('spot_on','too_wet','too_dry');
create type flag_kind      as enum ('wrong_location','closed','duplicate','other');
create type review_status  as enum ('open','resolved','dismissed');

-- Tracks ---------------------------------------------------------------
create table tracks (
  id            uuid primary key default gen_random_uuid(),
  name          text not null,
  city          text,
  state         char(2),
  lat           double precision not null,
  lon           double precision not null,
  geog          geography(point,4326) generated always as
                  (st_setsrid(st_makepoint(lon,lat),4326)::geography) stored,
  timezone      text,                       -- IANA, from Open-Meteo response
  surface_notes text,
  status        track_status not null default 'unverified',
  source        track_source not null,
  source_ref    text,                       -- e.g. 'osm:way/123456'
  station_id    text,                       -- future weather-station link
  clay_pct      numeric(5,2),               -- SSURGO dominant-component topsoil clay %
  clay_override numeric(5,2),               -- admin override (tracks are often hauled-in clay)
  soil_source   text, soil_fetched_at timestamptz,
  merged_into   uuid references tracks(id), -- set when merged; row hidden
  created_at    timestamptz default now(),
  updated_at    timestamptz default now()
);
create index on tracks using gist (geog);
create index on tracks using gin (to_tsvector('simple', name || ' ' || coalesce(city,'')));

-- Devices (rows keyed by Supabase anonymous auth users) -------------
create table devices (
  user_id     uuid primary key references auth.users(id),
  apns_token  text,
  push_opt_in boolean default false,
  created_at  timestamptz default now(),
  last_seen   timestamptz
);
create table favorites  (user_id uuid, track_id uuid references tracks, created_at timestamptz default now(),
                         primary key (user_id, track_id));
create table track_views(user_id uuid, track_id uuid references tracks, viewed_on date,
                         primary key (user_id, track_id, viewed_on));     -- drives prompts and "hot" tracks
create table admins     (user_id uuid primary key references auth.users(id));

-- Weather inputs ---------------------------------------------------------
create table rain_observations (           -- swappable rain source, hourly
  track_id uuid references tracks, hour_utc timestamptz, source text,  -- 'open_meteo' | 'mrms' | 'station'
  precip_mm real not null, fetched_at timestamptz default now(),
  primary key (track_id, hour_utc, source)
);
create table weather_snapshots (           -- raw API payload, kept 14 days for debugging
  id bigserial primary key, track_id uuid references tracks, source text,
  fetched_at timestamptz default now(), payload jsonb
);

-- Predictions (append-only, every run) ------------------------------------
create table predictions (
  id             bigserial primary key,
  track_id       uuid references tracks not null,
  evening_date   date not null,              -- track-local date
  created_at     timestamptz default now(),
  lead_days      smallint not null,
  model_version  text not null,              -- e.g. 'rules-1.0.0'
  calibration    jsonb,                      -- multiplier/offset applied + scope
  inputs         jsonb not null,             -- antecedent rain, ET0, wind, clay, hourly …
  moisture       jsonb not null,             -- {early, middle, late} index
  early cond_label, middle cond_label, late cond_label,   -- null when rain_risk
  comeback       boolean not null default false,
  rain_risk      boolean not null default false,
  confidence     text not null check (confidence in ('low','medium','high')),
  summary        text not null
);
create index on predictions (track_id, evening_date, created_at desc);

create table forecast_cache (               -- what the app reads; one row per track
  track_id uuid primary key references tracks,
  computed_at timestamptz not null,
  payload jsonb not null,                   -- 7 evenings + hourly strip + 72h rain + sunset
  tonight_label cond_label, tonight_rain_risk boolean   -- for the track-list row
);

-- Crowd reports ------------------------------------------------------------
create table live_reports (
  id bigserial primary key, track_id uuid references tracks not null, user_id uuid not null,
  label cond_label not null, created_at timestamptz default now(),
  on_site boolean default false, distance_m integer,           -- only if location shared
  prediction_id bigint references predictions
);
create index on live_reports (track_id, created_at desc);

create table post_race_reports (
  id bigserial primary key, track_id uuid references tracks not null, user_id uuid not null,
  evening_date date not null,
  early cond_label, middle cond_label, late cond_label,
  verdict forecast_verdict not null,
  comment text, watered_during_night boolean default false,
  on_site_checkin boolean default false,     -- had an on-site live report that evening
  weight real default 1.0, excluded_reason text,
  prediction_id bigint references predictions,   -- the day-of prediction being judged
  created_at timestamptz default now(),
  unique (user_id, track_id, evening_date)
);

-- Submissions & flags --------------------------------------------------------
create table track_submissions (            -- many devices can point at one pending track
  id bigserial primary key, user_id uuid not null,
  track_id uuid references tracks,            -- the pending (or existing) track this backs
  name text, city text, state char(2), lat double precision, lon double precision,
  kind text check (kind in ('new','confirm')), created_at timestamptz default now()
);
create table track_flags (
  id bigserial primary key, track_id uuid references tracks not null, user_id uuid not null,
  kind flag_kind not null, note text, duplicate_of uuid references tracks,
  status review_status default 'open', created_at timestamptz default now(),
  resolved_at timestamptz
);

-- Calibration ----------------------------------------------------------------
create table calibration (
  scope text check (scope in ('track','state','soil_class','global')),
  scope_key text,                            -- track uuid / 'IA' / 'clay_high' / 'all'
  drying_mult real default 1.0,              -- clamp 0.6–1.6
  moisture_offset real default 0.0,          -- clamp ±0.25 (index units)
  n_reports integer default 0, updated_at timestamptz default now(),
  primary key (scope, scope_key)
);
create table calibration_log (
  id bigserial primary key, run_at timestamptz default now(),
  scope text, scope_key text,
  before jsonb, after jsonb, n_reports integer, mean_error real, reason text
);

-- Accuracy (views) -------------------------------------------------------------
-- v_report_scores: each post-race report joined to its prediction, with
--   per-period hit (label matches) and verdict.
-- v_accuracy_track / v_accuracy_state / v_accuracy_overall: nights where the
--   weighted-majority verdict was spot_on ÷ nights with ≥ 1 report.
```

Row-level security, in short: `tracks` is readable when status is verified or unverified and `merged_into` is null. Report and flag tables are write-only through the Edge Functions, which apply the rate limits. Users can read and write their own `favorites` and `devices`. An `is_admin()` helper unlocks everything for the admin page.

Rate limits, enforced in the functions:

- Live report: one per device per track every 15 minutes. The live view only shows reports from the last 2 hours.
- Post-race report: one per device per track per evening.
- Submissions and flags: 10 per device per day.
- Outliers: a report is dropped from calibration if it's 2 or more labels away from both the crowd majority that night and the prediction, with no "watered" flag.

---

## 3. Condition model v1 (rules only, one module)

All of this lives in `supabase/functions/_shared/model/`. Every number is in `config.ts`, and `README.md` there explains each rule in plain language.

For each track and evening, the model computes a **moisture index M** from 0 (bone dry) to 1+ (soaked) at the middle of each period (Early 6:45, Middle 8:15, Late 10:00 PM):

1. **Antecedent moisture.** Hourly rain over the past 72 hours, plus any forecast rain earlier that day, is weighted by age: day −1 ×1.0, day −2 ×0.6, day −3 ×0.35, same day ×1.2. That gives `A` (mm).
2. **Drying power.** From noon to the period midpoint, `D = Σ ET0_h × windBoost(wind_h) × sunBoost(cloud_h, shortwave_h)`. Prior days' drying is accounted for by the age weighting in rule 1.
3. **Soil factor.** `soil = lerp(1.25, 0.75, clay%)`. High clay dries more slowly and holds moisture longer. The admin override wins over the SSURGO value.
4. **Base.** `M = base_prepped (0.55: a track prepped normally) + A × k_rain × retention(clay) − D × k_dry × soil × calib.drying_mult + calib.moisture_offset`.
5. **Laps run.** Middle −0.06 and Late −0.12. Racing grinds the moisture out.
6. **Evening comeback.** After sunset, if the temperature–dew point spread is 3 °C or less and wind is under 3 m/s, add up to +0.08 and set `comeback = true` ("may come back a little after dark").
7. **Rain during the evening.** If any 6–11 PM hour has 0.5 mm or more of rain, or a 50% or higher chance, set `rain_risk = true`. The app shows a warning instead of a condition call.
8. **Labels.** M ≥ 0.72 → Heavy, 0.50–0.72 → Tacky, below → Slick. **Black** (rubbered up) only comes from a High rubber risk in the Late period; Medium shows as a note. (Changed 2026-12-20: Dry-slick removed. See the model README.)
9. **Confidence.** Start with lead time: tonight or tomorrow = high, 2–3 days = medium, 4–6 days = low. Drop one level if M is within 0.05 of a threshold, if precipitation probability is ambiguous (30–50%), or if the rain sources disagree (once MRMS is added).
10. **Summary.** Template sentences, for example `"{Early}-start, {middle} through the middle, {late} late{, may come back a little after dark}."` Repeated labels are merged ("Tacky all night"). Every summary carries "Watering by the track crew can change this."

Every threshold above is a **starting guess** meant to be tuned against your knowledge and, later, real reports.

**Tests** (Deno, `supabase/tests/model/`) use hand-made scenarios:

- Dry week, then a hot windy day → Slick by the middle, Black late (High rubber risk), no comeback
- Cool, humid night after rain → Low rubber risk
- An inch of rain yesterday, then a cool cloudy night → Heavy all night, high confidence
- Rain forecast at 8 PM → rain_risk, no labels
- Light rain three days ago, mild day → Tacky to Slick
- Humid night with a narrowing dew point spread → comeback flagged on Late
- High clay vs. sandy soil with the same weather → clay stays wetter
- Six days out → low confidence
- Calibration offset applied → labels shift as expected
- Sunset algorithm checked against published sunset times for three cities

**Weekly calibration** (`calibrate-weekly`):

- Error per report is the signed label distance, with Heavy = 3, Tacky = 2, Slick = 1 and Black = 0. Late-period Black reports also train each track's rubber tendency. A verdict of "too wet" or "too dry" counts the same as 1 step.
- Reports are weighted ×1.5 when the user checked in on site. Reports marked "watered during the night" are excluded.
- Error is reported minus predicted, so a positive error means the track was wetter than called.
- A track needs at least 5 weighted reports in the last 8 weeks. Then `moisture_offset += 0.5 × mean_error × 0.2`, where 0.2 is about one label step in index units. The change is capped at ±0.05 per week. The drying multiplier is nudged the same way when the error trends with afternoon ET0.
- Tracks with fewer reports use the state calibration, then soil class, then global.
- Every change writes a row to `calibration_log`, with the reason.

---

## 4. Data sources: terms and how each is used

| Source | Use | License / terms | Limits | Cost |
|---|---|---|---|---|
| **Open-Meteo Forecast API** | 7-day hourly forecast with `past_days=3` (temperature, RH, dew point, precipitation, precip probability, cloud cover, wind, ET0, shortwave). 9 variables over 10 days = 1 call per track. | Data under **CC BY 4.0** (attribution required). **Free API is for non-commercial use only.** | Free: < 10,000/day, 5,000/hour, 600/minute | Free; **Standard $29/month (1M calls)**, Professional $99/month (5M). Confirm on the pricing page before you subscribe. |
| **NWS api.weather.gov** | Fallback forecast if Open-Meteo fails (no ET0, so the model derives it with Hargreaves) | US government, public domain. Requires an identifying User-Agent. | Unpublished, "reasonable" use | Free |
| **Open-Meteo past precipitation** | v1 rain source (model reanalysis, not gauges) | as above | in the same call | — |
| **NOAA MRMS QPE** (later) | Radar plus gauge hourly rain at each point | NOAA open data on the AWS `noaa-mrms-pds` bucket, free to use | ~24 CONUS files/day, about 1 MB each | Free data. Needs a small GRIB2 worker (Python) because Edge Functions can't decode GRIB2. It could run on a GitHub Actions cron or a $5/month VM. |
| **USDA SDA (SSURGO)** | Topsoil clay % of the dominant soil component at the track point, fetched once per track | US government, public. Documented REST endpoint `sdmdataaccess.sc.egov.usda.gov/tabular/post.rest` | No key. We'll throttle to about 1 request/second. | Free |
| **OpenStreetMap (Overpass API)** | One-time import of track candidates | **ODbL 1.0**, see the notes below | Overpass fair use; one regional query at a time | Free |

**OpenStreetMap notes:**

- Show "© OpenStreetMap contributors" with a link to `openstreetmap.org/copyright` on the About screen *and* near any track that came from OSM. Track rows will carry the source.
- ODbL is **share-alike**. The tracks table is a derivative database once we edit OSM rows. If the app publicly uses it, we must offer that derivative database (the OSM-sourced rows plus our corrections to them) under ODbL **if someone asks**. Keeping OSM-sourced rows identifiable (`source = 'osm'`) makes this manageable. Rows you add by hand or from submissions can stay separate as a "collective database." **This isn't legal advice.** If TrackCast becomes a business, have someone check it.

**SSURGO caveat:** dirt tracks are usually built from hauled-in clay, so SSURGO describes the ground under and around the track, not the racing surface. Treat it as a weak prior. `clay_override` lets you correct known tracks.

**Overpass query plan:** run it state by state for `leisure=track` and `highway=raceway` with `sport=motor` and `surface ∈ {dirt, clay, ground, earth}`, plus `leisure=stadium/sports_centre + sport=motor` areas that enclose such a track. Then keep only oval-shaped closed ways, and remove kart tracks, motocross and drag strips by tag (`sport=karting`, `motocross`, `motocross=*`, `dragstrip`). Everything is imported as `unverified`, and nothing is invented.

---

## 5. API call volume and monthly cost

Assumptions:

- **1,500 tracks** after OSM cleanup. That's a guess; the import will tell us. US dirt ovals are probably in the high hundreds to low thousands.
- **300 "hot" tracks**: favorited by anyone, viewed in the last 24 hours, or the tracks a user's nearest list shows.
- 1 Open-Meteo call per track per refresh.

**Your requested cadence (paid plan):**

| Job | Calls/day | Calls/month |
|---|---:|---:|
| All tracks every 3 hours (8×) | 12,000 | 360,000 |
| Hot tracks hourly (16 extra runs) | 4,800 | 144,000 |
| On-demand refresh when a cache is stale | ~300 | ~9,000 |
| **Total** | **~17,100** | **~513,000** |

This **exceeds the free tier** (10,000/day) → **Open-Meteo Standard, $29/month** (1M calls), with about 2× headroom. At 3,000 tracks the total is about 900,000/month, still Standard but tight. The next tier is Professional at $99.

**Free-tier mode (dev and private beta, non-commercial):**

| Job | Calls/day |
|---|---:|
| All tracks every 6 hours | 6,000 |
| Hot tracks (capped at 100) hourly, 18 extra runs | 1,800 |
| On-demand | ≤ 1,000 (hard cap in code) |
| **Total** | **≤ 8,800** |

The cadence lives in `config` (`REFRESH_BASE_HOURS`, `REFRESH_HOT_HOURS`, `HOT_TRACK_CAP`, `DAILY_CALL_BUDGET`). The job counts its own calls and stops before the budget runs out.

**Other services:**

| Item | Volume | Cost |
|---|---|---|
| Supabase | Edge Function calls: jobs ~1,000/day (batches of 50 tracks) + app ~300k/month at 1k daily users | Free tier for development. **Pro $25/month** at launch (free projects pause after a week idle and have no backups). |
| USDA SDA | ~1,500 calls once, then new tracks only | $0 |
| NWS | fallback only | $0 |
| MRMS (later) | ~720 files/month | $0 data, about $0–5 compute |
| APNs push | — | $0 |
| CI builds (if option 1 in §0.1) | ~15 builds/month | $0 within free minutes, more if you build often |

**Total at launch: about $54/month** (Supabase Pro + Open-Meteo Standard). **$0 during development** on free tiers with the slower cadence.

---

## 6. File structure

```
TrackCast/
├─ docs/
│  ├─ PLAN.md                      ← this file
│  ├─ DATA_SOURCES.md              ← terms, attribution text, limits
│  └─ SANCTIONING_CHECKLIST.md     ← lists for you to check by hand
├─ supabase/
│  ├─ config.toml
│  ├─ migrations/                  ← schema, RLS, views, pg_cron jobs
│  ├─ seed/one_track.sql           ← slice 1 hard-coded track
│  ├─ functions/
│  │  ├─ _shared/
│  │  │  ├─ model/                 ← ★ condition model (tune here)
│  │  │  │  ├─ README.md           ← every rule in plain language
│  │  │  │  ├─ config.ts           ← ★ ALL thresholds and weights
│  │  │  │  ├─ conditionModel.ts   ← pure functions, no I/O
│  │  │  │  ├─ summary.ts          ← sentence templates
│  │  │  │  ├─ calibration.ts
│  │  │  │  └─ sun.ts              ← NOAA sunset algorithm
│  │  │  ├─ sources/               ← weather.ts, openMeteo.ts, nws.ts,
│  │  │  │                           rain.ts (interface), ssurgo.ts
│  │  │  ├─ db.ts  auth.ts  rateLimit.ts  geo.ts
│  │  ├─ forecast/  refresh-forecasts/  soil-lookup/
│  │  ├─ live-report/  post-race-report/  submit-track/  flag-track/
│  │  ├─ admin-import/  calibrate-weekly/  morning-prompts/
│  └─ tests/model/*.test.ts        ← scenario tests
├─ scripts/osm/                    ← Overpass queries + loader (Node, run once)
├─ admin/index.html                ← admin page (if chosen)
├─ ios/
│  ├─ project.yml                  ← XcodeGen spec (no hand-edited .xcodeproj)
│  ├─ TrackCast/
│  │  ├─ App/        TrackCastApp.swift, AppEnvironment.swift
│  │  ├─ Design/     Theme.swift (colors, big type), ConditionColors.swift
│  │  ├─ Models/     Track, EveningForecast, ConditionLabel, Report…
│  │  ├─ Services/   APIClient, AnonymousAuth, LocationService,
│  │  │              FavoritesStore, PushService
│  │  ├─ Features/
│  │  │  ├─ TrackList/   ├─ TrackDetail/ (DayTabs, ConditionTimeline,
│  │  │  │                  RainCard, HourlyStrip, LiveReportsCard,
│  │  │  │                  RightNowSheet, FlagSheet)
│  │  │  ├─ AddTrack/    ├─ PostRace/    └─ About/
│  │  ├─ Resources/  Assets.xcassets (AppIcon, colors), PrivacyInfo.xcprivacy
│  │  └─ Info.plist  (location usage text, bundle ID)
│  └─ TrackCastTests/              ← decoding, day-tab ordering
├─ fastlane/ + .github/workflows/ios.yml   ← only if CI builds (§0.1)
└─ README.md
```

---

## 7. Slices and what "done" means

| # | Slice | Done when |
|---|---|---|
| 1 | One hard-coded track, 7-evening forecast | Model, config and scenario tests pass. `forecast` function returns real Open-Meteo data for one seeded track. App shows day tabs, timeline, call and confidence, rain chart, hourly strip. Dark theme. |
| 2 | Nationwide list + OSM import + admin | Overpass import loads `unverified` candidates. Soil lookup runs. Refresh job runs on schedule. App list has search, favorites, nearby sort and tonight's headline. Admin page can review, edit, merge, verify, close and import CSV. Sanctioning checklist delivered. |
| 3 | Live crowd reports | "How's the track right now?" works with the 15-minute limit and 2-hour window. Track page summary reads e.g. "6 reports in the last hour: mostly Tacky". |
| 4 | Submissions + flags | Add-track form with map pin, duplicate prompt (same name or within 1 mile), pending queue with device counts, flag queue. |
| 5 | Post-race reports + calibration | Morning card and optional push. Report sheet. Weekly job with caps, minimum report counts, regional fallback and log. |
| 6 | Accuracy views | Track page shows "right 7 of last 10" once there are at least 5 reported nights. Admin view by track, state and overall. |

TestFlight prep (bundle ID `com.<you>.trackcast`, app icon, privacy manifest, location permission text) goes in slice 1, so every slice can ship to your phone.

Draft location permission text: *"TrackCast uses your location to sort tracks by distance and, if you send a track report from the pits, to mark it as an on-site report. Your location is never shown to other users."*

Privacy manifest:

- Data collected: coarse and precise location (app functionality, not linked to identity) and a device ID (anonymous auth).
- Required-reason API: UserDefaults (CA92.1).
- No tracking.

---

## 8. What I'll need from you

1. Approval of this plan, or changes to it.
2. A build-path choice (§0.1).
3. An admin page choice (web page or inside the app).
4. A Supabase account. Create a project and give me the project ref. I'll install the Supabase CLI and Deno via Homebrew, then you run `supabase login`.
5. A bundle ID prefix, e.g. `com.kyledixon`, and later an App Store Connect API key for uploads.
6. One real track you know well for slice 1, so you can judge the forecast against your own experience.

---

## 9. Product direction (agreed 2026-12-20; keep in mind, not yet built)

**Positioning.** "The dirt weather app": weather and track conditions for dirt tracks.

**Racer reports feed the model.** Live on-site reports and post-race reports both train
each track's calibration weekly (slice 5). Tonight's forecast is never overwritten by a
few reports; the crowd's call is shown next to it.

**Gamification (reporters).** Points, badges and a leaderboard.
- Points come only from *on-site* reports and are scored after the night closes, against
  the on-site majority within ±30 min (and the post-race consensus), so copying the live
  card early doesn't pay. Off-site reports are still accepted and shown, but earn nothing
  and count less in calibration.
- Badges: tracks visited on-site (5, 10, 25, 50), states, streaks, first report of the night.
- Leaderboards per track, state and season. Requires a chosen display name (moderated,
  with a word filter and an admin "rename" action) and an in-app "Delete my data" button.

**Track owner claims.** "I run this track" → admin verifies against the track's public
contact → verified badge, editable details, official status posts (racing tonight /
rained out / watered at 4 PM), race nights.

**Track weather stations.** Owner connects Davis WeatherLink, Ambient Weather or Tempest
through their official APIs; the station's measured rain becomes that track's RainSource.

**Money.** Reporting and the basic forecast stay free (reports are the product's fuel).
1. Racer "Pro" subscription (~$3–5/mo or $25–30/yr): push alerts, jetting history/log,
   comparisons, "nights like this one".
2. Track "Pro" for owners (~$20–50/mo in season): official posts pushed to followers,
   station hookup, schedules, rainout decision help.
3. Endemic sponsors (tires, fuel, parts) instead of ad networks.
Commercial use requires the paid Open-Meteo plan.
