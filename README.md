# TrackCast

Dirt track condition forecasts for every evening of the coming week:
recent rain at the track, evening weather, and a plain-English Heavy / Tacky /
Slick / Black call for the early, middle and late parts of the night.

- **Plan and architecture:** [docs/PLAN.md](docs/PLAN.md)
- **Condition model (tune here):** [supabase/functions/_shared/model/](supabase/functions/_shared/model/README.md)
- **API contract:** [docs/API.md](docs/API.md)

## Layout

```
supabase/   Postgres migrations, seed, Edge Functions, model + tests
ios/        SwiftUI app (XcodeGen spec; built on GitHub Actions)
scripts/    Dev tools (live forecast preview)
.github/    CI: model tests (Linux), iOS build + TestFlight (macOS)
```

## Model: test and preview (runs on any Mac with Node 24)

```bash
npm install
npm test            # scenario tests; prints every call
npm run preview     # live 7-evening forecast for the seed track
npm run typecheck
```

## Backend setup (one time)

1. Create a Supabase project at supabase.com and note its **project ref**.
2. Log in and link:
   `npx supabase login`, then `npx supabase link --project-ref <ref>`.
3. Apply the schema: `npx supabase db push`.
4. Load tracks: in the dashboard's SQL editor, run `supabase/seed.sql`
   (Eldora), then `supabase/seed/osm_tracks.sql` (the OpenStreetMap import).
5. Deploy the functions:
   `npx supabase functions deploy forecast refresh-forecasts --no-verify-jwt`.
6. Turn on the scheduler. Make a random secret (for example
   `openssl rand -base64 48 | tr -d '/+=' | cut -c1-64`) and store the same
   value in two places: the function secret `CRON_SECRET`
   (`npx supabase secrets set --env-file <file>`), and the database vault:
   ```sql
   select vault.create_secret('https://<ref>.supabase.co', 'project_url');
   select vault.create_secret('<the random secret>', 'cron_secret');
   ```
   The job sends only this secret, never your service key.
   The `refresh-forecasts` job then runs every 15 minutes. It fills every
   track's forecast within a few hours and looks up soil as it goes.
7. Create your admin login: Authentication → Users → **Add user** (email and
   password), copy the user's ID, then run
   `insert into admins (user_id) values ('<user id>');`.
8. Open `admin/index.html` in a browser. Enter the project URL, the
   publishable key and your login.

Check the forecast endpoint:
`curl "https://<ref>.supabase.co/functions/v1/forecast?track_id=00000000-0000-0000-0000-000000000001" -H "apikey: <publishable key>"`

### Refresh settings (Edge Function secrets)

| Name | Default | With a paid Open-Meteo plan |
|---|---|---|
| `REFRESH_BASE_HOURS` | 6 | 3 |
| `REFRESH_HOT_HOURS` | 1 | 1 |
| `HOT_TRACK_CAP` | 100 | 300 |
| `OPEN_METEO_DAILY_BUDGET` | 9000 | 30000 |
| `OPEN_METEO_API_KEY` | — | your key |

Set them with `npx supabase secrets set NAME=value`.

## Track list sources

- `node scripts/osm/import.ts` regenerates `supabase/seed/osm_tracks.sql` from
  OpenStreetMap. Rows are marked unverified, and unnamed ovals go to
  `data/osm/unnamed.csv` for review.
- `docs/SANCTIONING_CHECKLIST.md` lists the sanctioning-body track lists to
  check by hand. Add tracks with the admin page's CSV import.

## iOS builds (GitHub Actions)

This Mac can't run Xcode 26, so the app builds on GitHub's macOS runners.

1. In App Store Connect, create the app with bundle ID `com.kyledixon.trackcast`
   (or set your own in the `BUNDLE_ID` repository variable).
2. Create an App Store Connect API key (Users and Access → Integrations → **Admin** role).
3. In GitHub, go to Settings → Secrets and variables → Actions:
   - **Secrets:** `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (the whole .p8 file
     contents), and `APPLE_TEAM_ID`.
   - **Variables:** `SUPABASE_PROJECT_REF` and `SUPABASE_PUBLISHABLE_KEY`. If you
     leave these empty, the app shows bundled sample data with a banner.
4. In the Actions tab, open **iOS** and choose **Run workflow**. It builds, runs
   the tests and uploads to TestFlight.

Pushes to `main` that change `ios/` build and test only. macOS minutes count
10× against private-repo quotas.

## Data credits

Weather data by [Open-Meteo.com](https://open-meteo.com/) (CC BY 4.0). Track
locations © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) (ODbL).
Soil data from USDA NRCS SSURGO.
