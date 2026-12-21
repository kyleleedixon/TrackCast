# TrackCast API (slice 1)

The app talks only to Supabase. Every request sends the publishable key in an
`apikey` header.

## `GET /functions/v1/forecast?track_id=<uuid>`

Returns the track's 7-evening forecast. It's served from `forecast_cache` when
the cache is fresh: less than 3 hours old (`FORECAST_STALE_MINUTES`) and with
the same local "tonight". Otherwise the function recomputes on demand. If the
weather API fails and an older cache exists, it returns that cache with
`"stale": true`.

| Status | Meaning |
|---|---|
| 200 | Payload below |
| 400 | `track_id` isn't a UUID |
| 404 | Track unknown, pending, closed or merged |
| 503 | No cache and the weather API is down |

### Payload (`payloadVersion: 1`)

Built by `supabase/functions/_shared/forecast/buildForecast.ts` and decoded by
`ios/TrackCast/Models/Forecast.swift`. Units are metric (°C, m/s, mm). Times
are track-local wall-clock strings.

```jsonc
{
  "payloadVersion": 1,
  "modelVersion": "rules-1.0.0",
  "computedAt": "2026-12-19T20:05:11.123Z",
  "stale": false,
  "track": { "id": "…", "name": "Eldora Speedway", "city": "New Weston", "state": "OH",
             "lat": 40.3186573, "lon": -84.6338539, "status": "unverified",
             "clayPct": null, "timezone": "America/New_York" },
  "sources": { "forecast": "open_meteo", "rain": "open_meteo", "soil": null },
  "evenings": [                       // 7 entries: tonight first, in date order
    {
      "date": "2026-12-19", "weekday": "Sat", "leadDays": 0, "isTonight": true,
      "sunset": "17:14",
      "predictionId": 123,             // the stored prediction (for reports later)
      "rainRisk": false,
      "rainRiskDetail": null,          // { maxProbPct, totalMm, peakTime "HH:MM" } when rainRisk
      "periods": [                     // label is null when rainRisk
        { "key": "early",  "label": "tacky", "moisture": 0.64 },
        { "key": "middle", "label": "tacky", "moisture": 0.56 },
        { "key": "late",   "label": "slick", "moisture": 0.46 }
      ],
      "comeback": false,
      "confidence": "medium",          // low | medium | high
      "confidenceReasons": ["Tonight's forecast", "Near-freezing temperatures"],
      "rubberRisk": "medium",          // low | medium | high (Late period); null when rainRisk
      "rubberRiskFactors": ["Slick by the middle of the night", "Sunny afternoon"],
      "summary": "Tacky early and through the middle, slick late.",
      "notes": ["Track crews water and work the surface, …"],
      "rain72h": {
        "totalMm": 0,
        "hourly": [ { "time": "2026-12-16T18:00", "mm": 0 } /* × 72, oldest first */ ],
        "days":   [ { "date": "2026-12-16", "weekday": "Wed", "mm": 0, "partial": true, "sameDay": false } ]
      },
      "hourly": [                      // 6 PM … 11 PM
        { "time": "2026-12-19T18:00", "tempC": 1.4, "rhPct": 67, "dewPointC": -4.1,
          "windMs": 4.8, "cloudPct": 75, "precipMm": 0, "precipProbPct": 1 }
      ]
    }
  ]
}
```

Labels: `heavy`, `tacky`, `slick`, `black` (rubbered up). `black` only appears on the late period, when `rubberRisk` is `high`.

Adding fields is safe, because the app ignores unknown keys. Renaming or removing
a field needs a `payloadVersion` bump and an app update.

## Signed-in endpoints (anonymous users)

The app signs in anonymously (`POST /auth/v1/signup` with `{}`) and sends the
access token as `Authorization: Bearer …` plus the publishable key as `apikey`.

| Endpoint | Body | Limits |
|---|---|---|
| `POST /functions/v1/live-report` | `{ track_id, label, lat?, lon? }` | 1 per track per 15 min; 12/hour. On-site if within 1,000 m (only the distance is stored). |
| `POST /functions/v1/submit-track` | `{ name, lat, lon, note?, force? }` or `{ confirm_track_id, note? }` | 10 suggestions + flags per day |
| `POST /functions/v1/flag-track` | `{ track_id, kind, note?, duplicate_of? }` (`kind`: wrong_location, wrong_name, closed, duplicate, not_dirt, other) | same daily limit; one open flag per kind per track |
| `POST /rest/v1/rpc/live_summary` | `{ p_track_id }` | public; counts only |

`submit-track` replies `possible_duplicates` (with candidates) unless `force` is
set, `exists`, or `created`/`confirmed` with the number of racers backing it.
New tracks are `pending` and hidden until an admin approves them.

## Profiles, points and owners (signed-in database functions)

Called at `POST /rest/v1/rpc/<name>` with the user's access token.

| Function | What it does |
|---|---|
| `my_profile()` | Season/total points, rank, tracks and states visited, badge progress. Works before joining. |
| `set_display_name(p_name)` | Join the leaderboard or rename → `ok`, `taken`, `blocked`, `invalid`. |
| `leave_leaderboard()` | Removes the name; points stay, anonymously. |
| `delete_my_data()` | Deletes every report, point, name and claim, then the user. |
| `leaderboard(p_scope, p_key)` | Public. `all`, `state` (key `IA`) or `track` (key = track id); season by year. |
| `track_updates(p_track_id)` | Public. Verified-owner flag and owner posts from the last 18 hours. |
| `claim_track(...)` | Owner claim; requires Sign in with Apple → `ok`, `already`, `needs_account`, `not_found`, `too_many`. |
| `post_track_update(p_track_id, p_kind, p_message)` | Verified owners only; 10 a day per track. |

Points are written by `score_reports()` (pg_cron, hourly at :15). Live reports are scored 6+ hours later
against other on-site reports within 30 minutes (or post-race reports for that period).

`POST /functions/v1/link-account` (Apple session token in Authorization, `{anonymous_token}` in the body)
moves an anonymous phone's history into the Apple account after Sign in with Apple.
