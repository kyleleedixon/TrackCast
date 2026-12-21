-- Slice 4: racers suggest missing tracks and flag problems with existing ones.
-- Both are written only by Edge Functions (submit-track, flag-track), which
-- check the anonymous user and apply the daily limit. Admins review them.

create type public.flag_kind as enum ('wrong_location', 'wrong_name', 'closed', 'duplicate', 'not_dirt', 'other');
create type public.review_status as enum ('open', 'resolved', 'dismissed');

-- Each row is one racer backing one track: 'new' created a pending track,
-- 'confirm' agreed with a pending track someone else suggested.
create table public.track_submissions (
  id          bigserial primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  track_id    uuid not null references public.tracks(id) on delete cascade,
  kind        text not null check (kind in ('new', 'confirm')),
  name        text,
  lat         double precision,
  lon         double precision,
  note        text check (char_length(note) <= 500),
  created_at  timestamptz not null default now(),
  unique (user_id, track_id)
);
create index track_submissions_track on public.track_submissions (track_id);
create index track_submissions_user_time on public.track_submissions (user_id, created_at desc);

create table public.track_flags (
  id            bigserial primary key,
  track_id      uuid not null references public.tracks(id) on delete cascade,
  user_id       uuid not null references auth.users(id) on delete cascade,
  kind          public.flag_kind not null,
  note          text check (char_length(note) <= 500),
  duplicate_of  uuid references public.tracks(id) on delete set null,
  status        public.review_status not null default 'open',
  created_at    timestamptz not null default now(),
  resolved_at   timestamptz
);
create index track_flags_open on public.track_flags (status, created_at desc);
create index track_flags_user_time on public.track_flags (user_id, created_at desc);
-- One open flag of each kind per racer per track.
create unique index track_flags_one_open on public.track_flags (track_id, user_id, kind) where status = 'open';

alter table public.track_submissions enable row level security;
alter table public.track_flags enable row level security;
create policy track_submissions_admin_read on public.track_submissions for select using (public.is_admin());
create policy track_submissions_admin_delete on public.track_submissions for delete using (public.is_admin());
create policy track_flags_admin_read on public.track_flags for select using (public.is_admin());
create policy track_flags_admin_update on public.track_flags for update using (public.is_admin()) with check (public.is_admin());
grant select, delete on public.track_submissions to authenticated;
grant select, update on public.track_flags to authenticated;
grant all on public.track_submissions, public.track_flags to service_role;
grant usage, select on sequence public.track_submissions_id_seq, public.track_flags_id_seq to service_role;

-- Admins may delete pending tracks they reject.
drop policy if exists tracks_admin_delete on public.tracks;
create policy tracks_admin_delete on public.tracks for delete using (public.is_admin() and status = 'pending');
grant delete on public.tracks to authenticated;

-- Possible duplicates for a suggestion: live or pending tracks within p_miles,
-- or with a similar name anywhere in the state. Used by submit-track.
create or replace function public.track_duplicates(p_lat double precision, p_lon double precision, p_name text, p_state text, p_miles double precision default 1.0)
returns table (id uuid, name text, city text, state char(2), status public.track_status, distance_miles double precision, backers integer)
language sql stable security definer set search_path = public, extensions as $$
  with words as (
    -- Distinctive words of the suggested name (drops "speedway", "raceway" …).
    select array_agg(w) as w from (
      select lower(w) as w from regexp_split_to_table(coalesce(p_name, ''), '[^A-Za-z0-9]+') w
      where length(w) >= 3 and lower(w) not in
        ('the', 'and', 'speedway', 'raceway', 'motor', 'motorsports', 'park', 'track', 'dirt', 'oval', 'race', 'racing', 'county', 'fairgrounds', 'international')
    ) x
  )
  select t.id, t.name, t.city, t.state, t.status,
         st_distance(t.geog, st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography) / 1609.344 as distance_miles,
         (select count(*)::int from public.track_submissions s where s.track_id = t.id) as backers
  from public.tracks t, words
  where t.merged_into is null
    and t.status in ('verified', 'unverified', 'pending')
    and (st_dwithin(t.geog, st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography, p_miles * 1609.344)
         or (t.state = upper(p_state) and words.w is not null
             and exists (select 1 from unnest(words.w) w where t.name ilike '%' || w || '%')))
  order by distance_miles
  limit 8;
$$;
revoke all on function public.track_duplicates(double precision, double precision, text, text, double precision) from public, anon, authenticated;
grant execute on function public.track_duplicates(double precision, double precision, text, text, double precision) to service_role;

-- Admin review queues.
create or replace view public.admin_pending_tracks with (security_invoker = true) as
  select t.id, t.name, t.city, t.state, t.lat, t.lon, t.source, t.source_ref, t.surface_notes, t.created_at,
         count(s.id)::int as backers,
         min(s.created_at) as first_suggested_at,
         string_agg(nullif(s.note, ''), ' · ' order by s.created_at) as notes
  from public.tracks t
  left join public.track_submissions s on s.track_id = t.id
  where t.status = 'pending' and t.merged_into is null
  group by t.id;

create or replace view public.admin_open_flags with (security_invoker = true) as
  select f.track_id, t.name as track_name, t.city, t.state, t.lat, t.lon, t.status as track_status,
         f.kind, count(*)::int as flaggers, min(f.created_at) as first_at, max(f.created_at) as last_at,
         string_agg(nullif(f.note, ''), ' · ' order by f.created_at) as notes,
         (array_agg(f.duplicate_of) filter (where f.duplicate_of is not null))[1] as duplicate_of
  from public.track_flags f
  join public.tracks t on t.id = f.track_id
  where f.status = 'open'
  group by f.track_id, t.name, t.city, t.state, t.lat, t.lon, t.status, f.kind;
grant select on public.admin_pending_tracks, public.admin_open_flags to authenticated;

-- Close every open flag of one kind on a track.
create or replace function public.admin_close_flags(p_track_id uuid, p_kind public.flag_kind, p_status public.review_status)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  update public.track_flags set status = p_status, resolved_at = now()
  where track_id = p_track_id and kind = p_kind and status = 'open';
end $$;
revoke execute on function public.admin_close_flags(uuid, public.flag_kind, public.review_status) from public, anon;
grant execute on function public.admin_close_flags(uuid, public.flag_kind, public.review_status) to authenticated;

-- Merging now also moves reports, suggestions and flags to the keeper.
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
  update public.tracks set merged_into = p_keep where merged_into = p_duplicate;
  update public.live_reports set track_id = p_keep where track_id = p_duplicate;
  -- A racer who backed both keeps one backing.
  delete from public.track_submissions s where s.track_id = p_duplicate
    and exists (select 1 from public.track_submissions k where k.track_id = p_keep and k.user_id = s.user_id);
  update public.track_submissions set track_id = p_keep where track_id = p_duplicate;
  update public.track_flags set status = 'resolved', resolved_at = now()
    where track_id = p_duplicate and status = 'open';
  delete from public.forecast_cache where track_id = p_duplicate;
end $$;
revoke execute on function public.admin_merge_tracks(uuid, uuid) from public, anon;
grant execute on function public.admin_merge_tracks(uuid, uuid) to authenticated;
