# TrackCast

Dirt track condition forecasts for every evening of the coming week:
recent rain at the track, evening weather, and a plain-English Heavy / Tacky /
Slick / Dry-slick call for the early, middle and late parts of the night.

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
2. Log in and link: `npx supabase login`, then `npx supabase link --project-ref <ref>`.
3. Apply the schema and seed:
   `npx supabase db push`, then run `supabase/seed.sql` in the dashboard's SQL editor.
4. Deploy the function: `npx supabase functions deploy forecast --no-verify-jwt`.
5. Check it:
   `curl "https://<ref>.supabase.co/functions/v1/forecast?track_id=00000000-0000-0000-0000-000000000001" -H "apikey: <publishable key>"`.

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
