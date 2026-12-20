-- TrackCast slice 1: tracks, predictions, forecast cache, rain observations.
-- Later slices add reports, submissions, flags and accuracy views in their own migrations.

create extension if not exists postgis with schema extensions;

create type public.track_status as enum ('verified', 'unverified', 'pending', 'closed');
create type public.track_source as enum ('osm', 'sanction_csv', 'user_submission', 'admin');
create type public.cond_label   as enum ('heavy', 'tacky', 'slick', 'dry_slick');

-- Tracks ---------------------------------------------------------------------
create table public.tracks (
  id              uuid primary key default gen_random_uuid(),
  name            text not null,
  city            text,
  state           char(2),
  lat             double precision not null check (lat between -90 and 90),
  lon             double precision not null check (lon between -180 and 180),
  geog            extensions.geography(point, 4326)
                    generated always as (extensions.st_setsrid(extensions.st_makepoint(lon, lat), 4326)::extensions.geography) stored,
  timezone        text,                          -- IANA, filled from the first Open-Meteo response
  surface_notes   text,
  status          public.track_status not null default 'unverified',
  source          public.track_source not null,
  source_ref      text,                          -- e.g. 'osm:way/608397609'
  station_id      text,                          -- future: linked weather station / surface sensor
  clay_pct        numeric(5,2),                  -- SSURGO dominant-component topsoil clay %
  clay_override   numeric(5,2),                  -- admin override (racing surfaces are often hauled-in clay)
  soil_source     text,
  soil_fetched_at timestamptz,
  merged_into     uuid references public.tracks(id),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index tracks_geog_idx on public.tracks using gist (geog);
create index tracks_search_idx on public.tracks
  using gin (to_tsvector('simple', name || ' ' || coalesce(city, '') || ' ' || coalesce(state, '')));
create unique index tracks_source_ref_idx on public.tracks (source_ref) where source_ref is not null;

-- Admins -------------------------------------------------------------------------
create table public.admins (user_id uuid primary key references auth.users(id) on delete cascade);

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

-- Weather inputs -----------------------------------------------------------------
create table public.rain_observations (
  track_id   uuid not null references public.tracks(id) on delete cascade,
  hour_local timestamp not null,                 -- track-local wall-clock hour
  source     text not null,                      -- 'open_meteo' | 'mrms' | 'station'
  precip_mm  real not null,
  fetched_at timestamptz not null default now(),
  primary key (track_id, hour_local, source)
);

create table public.weather_snapshots (            -- raw responses, pruned after 14 days
  id         bigserial primary key,
  track_id   uuid not null references public.tracks(id) on delete cascade,
  source     text not null,
  fetched_at timestamptz not null default now(),
  payload    jsonb not null
);
create index weather_snapshots_track_idx on public.weather_snapshots (track_id, fetched_at desc);

-- Calibration (filled by the weekly job in slice 5; read by the model now) -------
create table public.calibration (
  scope           text not null check (scope in ('track', 'state', 'soil_class', 'global')),
  scope_key       text not null,
  drying_mult     real not null default 1.0 check (drying_mult between 0.6 and 1.6),
  moisture_offset real not null default 0.0 check (moisture_offset between -0.25 and 0.25),
  n_reports       integer not null default 0,
  updated_at      timestamptz not null default now(),
  primary key (scope, scope_key)
);

-- Predictions: append-only, one row per track × evening × run ---------------------
create table public.predictions (
  id            bigserial primary key,
  track_id      uuid not null references public.tracks(id) on delete cascade,
  evening_date  date not null,
  created_at    timestamptz not null default now(),
  lead_days     smallint not null,
  model_version text not null,
  calibration   jsonb,
  inputs        jsonb not null,
  moisture      jsonb not null,
  early         public.cond_label,
  middle        public.cond_label,
  late          public.cond_label,
  comeback      boolean not null default false,
  rain_risk     boolean not null default false,
  confidence    text not null check (confidence in ('low', 'medium', 'high')),
  summary       text not null
);
create index predictions_track_evening_idx on public.predictions (track_id, evening_date, created_at desc);

-- What the app reads: the latest 7-evening payload per track -----------------------
create table public.forecast_cache (
  track_id          uuid primary key references public.tracks(id) on delete cascade,
  computed_at       timestamptz not null,
  payload           jsonb not null,
  tonight_label     public.cond_label,           -- for the track-list row
  tonight_rain_risk boolean not null default false
);

-- Row-level security ----------------------------------------------------------------
-- The app uses the public anon/publishable key. Reads are limited to live tracks;
-- every write goes through Edge Functions with the service role.
alter table public.tracks            enable row level security;
alter table public.admins            enable row level security;
alter table public.rain_observations enable row level security;
alter table public.weather_snapshots enable row level security;
alter table public.calibration       enable row level security;
alter table public.predictions       enable row level security;
alter table public.forecast_cache    enable row level security;

create policy tracks_public_read on public.tracks for select
  using ((status in ('verified', 'unverified') and merged_into is null) or public.is_admin());
create policy tracks_admin_write on public.tracks for all
  using (public.is_admin()) with check (public.is_admin());

create policy admins_self_read on public.admins for select using (user_id = auth.uid());

create policy forecast_cache_public_read on public.forecast_cache for select using (
  exists (select 1 from public.tracks t
          where t.id = track_id and t.status in ('verified', 'unverified') and t.merged_into is null)
);

create policy predictions_admin_read on public.predictions for select using (public.is_admin());
create policy calibration_admin_all  on public.calibration for all using (public.is_admin()) with check (public.is_admin());
create policy rain_admin_read        on public.rain_observations for select using (public.is_admin());
create policy snapshots_admin_read   on public.weather_snapshots for select using (public.is_admin());

-- Housekeeping ------------------------------------------------------------------------
create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
create trigger tracks_touch before update on public.tracks
  for each row execute function public.touch_updated_at();

insert into public.calibration (scope, scope_key) values ('global', 'all');
