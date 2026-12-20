-- TrackCast slice 2: nationwide track list, admin tools, scheduled refresh.

-- "Hot" tracks get refreshed more often. Until favorites sync to the server
-- (slice 3, with anonymous sign-in), a track is hot if someone opened it recently.
alter table public.forecast_cache add column if not exists last_requested_at timestamptz;
alter table public.forecast_cache add column if not exists refresh_error text;

-- Soil lookup details (clay_pct itself is on tracks).
alter table public.tracks add column if not exists soil_note text;

-- Open-Meteo call budget, counted by the functions that call it.
create table if not exists public.api_usage (
  day     date not null,
  source  text not null,
  calls   integer not null default 0,
  primary key (day, source)
);
alter table public.api_usage enable row level security;
create policy api_usage_admin_read on public.api_usage for select using (public.is_admin());

create or replace function public.bump_api_usage(p_source text, p_calls integer)
returns integer language sql security definer set search_path = public as $$
  insert into public.api_usage (day, source, calls) values ((now() at time zone 'utc')::date, p_source, p_calls)
  on conflict (day, source) do update set calls = public.api_usage.calls + excluded.calls
  returning calls;
$$;
revoke execute on function public.bump_api_usage(text, integer) from public, anon, authenticated;

-- Track list for the app ------------------------------------------------------
-- Search by name/city/state, optionally sorted by distance from the user.
-- Returns tonight's headline from the cache (null until first computed).
create or replace function public.track_list(
  p_query text default null,
  p_lat double precision default null,
  p_lon double precision default null,
  p_limit integer default 100,
  p_offset integer default 0
)
returns table (
  id uuid, name text, city text, state char(2), lat double precision, lon double precision,
  status public.track_status, distance_miles double precision,
  tonight_label public.cond_label, tonight_rain_risk boolean, forecast_updated_at timestamptz
)
language sql stable security invoker set search_path = public, extensions as $$
  select t.id, t.name, t.city, t.state, t.lat, t.lon, t.status,
         case when p_lat is null or p_lon is null then null
              else st_distance(t.geog, st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography) / 1609.344 end,
         fc.tonight_label, coalesce(fc.tonight_rain_risk, false), fc.computed_at
  from public.tracks t
  left join public.forecast_cache fc on fc.track_id = t.id
  where t.status in ('verified', 'unverified') and t.merged_into is null
    and (p_query is null or p_query = ''
         or t.name ilike '%' || p_query || '%'
         or t.city ilike '%' || p_query || '%'
         or t.state ilike p_query)
  order by
    case when p_lat is null or p_lon is null then null
         else t.geog <-> st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography end nulls last,
    t.state, t.name
  limit least(greatest(p_limit, 1), 500) offset greatest(p_offset, 0);
$$;
grant execute on function public.track_list(text, double precision, double precision, integer, integer) to anon, authenticated;

-- Possible duplicates: same-ish name, or within a distance (used by admin now, submissions in slice 4).
create or replace function public.nearby_tracks(p_lat double precision, p_lon double precision, p_miles double precision default 1.0)
returns table (id uuid, name text, city text, state char(2), status public.track_status, distance_miles double precision)
language sql stable security invoker set search_path = public, extensions as $$
  select t.id, t.name, t.city, t.state, t.status,
         st_distance(t.geog, st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography) / 1609.344
  from public.tracks t
  where t.merged_into is null
    and st_dwithin(t.geog, st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography, p_miles * 1609.344)
  order by 6;
$$;
grant execute on function public.nearby_tracks(double precision, double precision, double precision) to anon, authenticated;

-- Admin: merge one track into another ------------------------------------------
-- The duplicate is hidden (merged_into set, status closed); missing fields are
-- copied onto the keeper. Later slices move favorites and reports here too.
create or replace function public.admin_merge_tracks(p_duplicate uuid, p_keep uuid)
returns void language plpgsql security definer set search_path = public as $$
declare d public.tracks;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if p_duplicate = p_keep then raise exception 'cannot merge a track into itself'; end if;
  select * into d from public.tracks where id = p_duplicate for update;
  if not found then raise exception 'duplicate track not found'; end if;
  update public.tracks k set
    city          = coalesce(k.city, d.city),
    state         = coalesce(k.state, d.state),
    surface_notes = coalesce(k.surface_notes, d.surface_notes),
    clay_pct      = coalesce(k.clay_pct, d.clay_pct),
    clay_override = coalesce(k.clay_override, d.clay_override),
    station_id    = coalesce(k.station_id, d.station_id)
  where k.id = p_keep;
  update public.tracks set merged_into = p_keep, status = 'closed' where id = p_duplicate;
  -- Anything already merged into the duplicate now points at the keeper.
  update public.tracks set merged_into = p_keep where merged_into = p_duplicate;
  delete from public.forecast_cache where track_id = p_duplicate;
end $$;
revoke execute on function public.admin_merge_tracks(uuid, uuid) from public, anon;
grant execute on function public.admin_merge_tracks(uuid, uuid) to authenticated;

-- Which tracks the refresh job should recompute, most urgent first.
--   0 never computed · 1 cache is from a previous local day · 2 hot and older
--   than p_hot_hours · 3 older than p_base_hours
create or replace function public.tracks_due_for_refresh(
  p_base_hours double precision, p_hot_hours double precision, p_hot_cap integer, p_limit integer
)
returns table (id uuid, priority integer)
language sql stable security definer set search_path = public as $$
  with live as (
    select t.id, coalesce(t.timezone, 'America/Chicago') as tz, fc.computed_at, fc.last_requested_at
    from public.tracks t
    left join public.forecast_cache fc on fc.track_id = t.id
    where t.status in ('verified', 'unverified') and t.merged_into is null
  ),
  hot as (
    select id from live
    where last_requested_at > now() - interval '24 hours'
    order by last_requested_at desc
    limit greatest(p_hot_cap, 0)
  ),
  ranked as (
    select l.id, l.computed_at,
      case
        when l.computed_at is null then 0
        when (l.computed_at at time zone l.tz)::date < (now() at time zone l.tz)::date then 1
        when l.id in (select id from hot) and l.computed_at < now() - make_interval(secs => p_hot_hours * 3600) then 2
        when l.computed_at < now() - make_interval(secs => p_base_hours * 3600) then 3
      end as priority
    from live l
  )
  select id, priority from ranked
  where priority is not null
  order by priority, computed_at nulls first
  limit greatest(p_limit, 0);
$$;
revoke execute on function public.tracks_due_for_refresh(double precision, double precision, integer, integer) from public, anon, authenticated;

-- Admin view: tracks with forecast freshness and soil, for the admin page.
create or replace view public.admin_tracks with (security_invoker = true) as
  select t.*, fc.computed_at as forecast_computed_at, fc.last_requested_at, fc.refresh_error
  from public.tracks t left join public.forecast_cache fc on fc.track_id = t.id;

-- Scheduled jobs (pg_cron + pg_net) ------------------------------------------------
-- The refresh function decides which tracks are due and respects the daily
-- call budget, so running it every 15 minutes is cheap when nothing is due.
-- Set the two vault secrets first (see README): project_url and service_role_key.
create extension if not exists pg_cron;
create extension if not exists pg_net;

do $$
begin
  perform cron.unschedule('refresh-forecasts') where exists (select 1 from cron.job where jobname = 'refresh-forecasts');
  perform cron.schedule('refresh-forecasts', '*/15 * * * *', $job$
    select net.http_post(
      url     := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/refresh-forecasts',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'service_role_key')),
      body    := '{}'::jsonb,
      timeout_milliseconds := 120000);
  $job$);

  perform cron.unschedule('prune-snapshots') where exists (select 1 from cron.job where jobname = 'prune-snapshots');
  perform cron.schedule('prune-snapshots', '17 4 * * *', $job$
    delete from public.weather_snapshots where fetched_at < now() - interval '14 days';
  $job$);
end $$;
