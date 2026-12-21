-- Profiles, points, badges, leaderboard, and track owner claims + official posts.

-- ── Profiles (optional: only racers who join the leaderboard) ────────────────────
create table public.profiles (
  user_id       uuid primary key references auth.users(id) on delete cascade,
  display_name  text not null check (display_name ~ '^[A-Za-z0-9][A-Za-z0-9 _.\-]{1,18}[A-Za-z0-9]$'),
  hidden        boolean not null default false,          -- admin moderation: off the leaderboard
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create unique index profiles_name_unique on public.profiles (lower(display_name));
alter table public.profiles enable row level security;
create policy profiles_admin_read on public.profiles for select using (public.is_admin());
create policy profiles_admin_update on public.profiles for update using (public.is_admin()) with check (public.is_admin());
grant select, update on public.profiles to authenticated;
grant all on public.profiles to service_role;

-- ── Points ledger: one row per scored thing ──────────────────────────────────────
create table public.report_points (
  id          bigserial primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  track_id    uuid references public.tracks(id) on delete set null,
  source      text not null check (source in ('live', 'post_race', 'suggestion', 'flag')),
  source_id   bigint not null,
  night       date not null,
  points      integer not null,
  agreed      boolean,            -- live reports: matched the other on-site reporters
  reason      text not null,
  scored_at   timestamptz not null default now(),
  unique (source, source_id)
);
create index report_points_user on public.report_points (user_id, night);
alter table public.report_points enable row level security;
create policy report_points_admin_read on public.report_points for select using (public.is_admin());
grant select on public.report_points to authenticated;
grant all on public.report_points to service_role;
grant usage, select on sequence public.report_points_id_seq to service_role;

-- Distinct conditions for agreement (here Black is its own step, unlike calibration).
create or replace function public.label_step(l public.cond_label) returns int
language sql immutable as $$ select case l when 'heavy' then 3 when 'tacky' then 2 when 'slick' then 1 else 0 end $$;

-- Scores everything not scored yet. Runs daily; safe to run any time.
--  • On-site live report, 6+ hours old: 1 point, +10 if it matched the other
--    on-site racers within 30 minutes (2+ of them), +3 if one step off.
--    With fewer than 2 others, compared with others' post-race reports for that period.
--  • Post-race report with an on-site check-in: 2 points.
--  • Suggested track approved: 5 points.  • Flag marked fixed: 2 points.
create or replace function public.score_reports() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer := 0; m integer;
begin
  with cand as (
    select l.id, l.user_id, l.track_id, l.label, l.created_at,
           coalesce(t.timezone, 'America/Chicago') as tz,
           (l.created_at at time zone coalesce(t.timezone, 'America/Chicago')) as lt
    from public.live_reports l join public.tracks t on t.id = l.track_id
    where l.on_site and l.created_at < now() - interval '6 hours' and l.created_at > now() - interval '21 days'
      and not exists (select 1 from public.report_points p where p.source = 'live' and p.source_id = l.id)
  ), crowd as (
    select c.*,
      (select count(distinct o.user_id) from public.live_reports o
        where o.track_id = c.track_id and o.on_site and o.user_id <> c.user_id
          and o.created_at between c.created_at - interval '30 minutes' and c.created_at + interval '30 minutes') as n_live,
      (select mode() within group (order by o.label) from public.live_reports o
        where o.track_id = c.track_id and o.on_site and o.user_id <> c.user_id
          and o.created_at between c.created_at - interval '30 minutes' and c.created_at + interval '30 minutes') as live_major,
      (case when c.lt::time >= '18:00' and c.lt::time < '19:30' then 'early'
            when c.lt::time >= '19:30' and c.lt::time < '21:00' then 'middle'
            when c.lt::time >= '21:00' then 'late' end) as period,
      (c.lt - interval '3 hours')::date as night
    from cand c
  ), withpost as (
    select w.*,
      (select count(*) from public.post_race_reports r
        where r.track_id = w.track_id and r.evening_date = w.night and r.user_id <> w.user_id and r.excluded_reason is null
          and (case w.period when 'early' then r.early when 'middle' then r.middle when 'late' then r.late end) is not null) as n_post,
      (select mode() within group (order by (case w.period when 'early' then r.early when 'middle' then r.middle when 'late' then r.late end))
         from public.post_race_reports r
        where r.track_id = w.track_id and r.evening_date = w.night and r.user_id <> w.user_id and r.excluded_reason is null
          and (case w.period when 'early' then r.early when 'middle' then r.middle when 'late' then r.late end) is not null) as post_major
    from crowd w
  ), scored as (
    select s.*,
      case when s.n_live >= 2 then s.live_major when s.n_post >= 2 then s.post_major end as major
    from withpost s
  )
  insert into public.report_points (user_id, track_id, source, source_id, night, points, agreed, reason)
  select user_id, track_id, 'live', id, night,
         1 + case when major is null then 0
                  when label = major then 10
                  when abs(public.label_step(label) - public.label_step(major)) = 1 then 3 else 0 end,
         case when major is null then null else label = major end,
         case when major is null then 'On-site report'
              when label = major then 'On-site report, matched the crowd'
              when abs(public.label_step(label) - public.label_step(major)) = 1 then 'On-site report, close to the crowd'
              else 'On-site report, crowd saw it differently' end
  from scored
  on conflict (source, source_id) do nothing;
  get diagnostics m = row_count; n := n + m;

  insert into public.report_points (user_id, track_id, source, source_id, night, points, reason)
  select r.user_id, r.track_id, 'post_race', r.id, r.evening_date, 2, 'Post-race report from the pits'
  from public.post_race_reports r
  where r.on_site_checkin and r.created_at < now() - interval '1 hour'
  on conflict (source, source_id) do nothing;
  get diagnostics m = row_count; n := n + m;

  insert into public.report_points (user_id, track_id, source, source_id, night, points, reason)
  select s.user_id, s.track_id, 'suggestion', s.id, (s.created_at at time zone 'UTC')::date, 5, 'Suggested a track that was added'
  from public.track_submissions s join public.tracks t on t.id = s.track_id
  where t.status in ('verified', 'unverified') and t.merged_into is null
  on conflict (source, source_id) do nothing;
  get diagnostics m = row_count; n := n + m;

  insert into public.report_points (user_id, track_id, source, source_id, night, points, reason)
  select f.user_id, f.track_id, 'flag', f.id, (f.created_at at time zone 'UTC')::date, 2, 'Reported a problem that was fixed'
  from public.track_flags f where f.status = 'resolved'
  on conflict (source, source_id) do nothing;
  get diagnostics m = row_count; n := n + m;
  return n;
end $$;
revoke all on function public.score_reports() from public, anon, authenticated;
grant execute on function public.score_reports() to service_role;

do $$
begin
  perform cron.unschedule('score-reports') where exists (select 1 from cron.job where jobname = 'score-reports');
  perform cron.schedule('score-reports', '15 * * * *', 'select public.score_reports()');
end $$;

-- ── My profile: points, rank, badges (works before joining, too) ─────────────────
create or replace function public.my_profile(p_season int default extract(year from now())::int)
returns jsonb
language sql stable security definer set search_path = public as $$
  with me as (select auth.uid() as id),
  pts as (
    select coalesce(sum(points) filter (where extract(year from night) = p_season), 0) as season_points,
           coalesce(sum(points), 0) as total_points,
           count(*) filter (where agreed) as agreements
    from public.report_points, me where user_id = me.id
  ),
  visits as (
    select count(distinct l.track_id) as tracks, count(distinct t.state) as states, count(*) as onsite_reports
    from public.live_reports l join public.tracks t on t.id = l.track_id, me
    where l.user_id = me.id and l.on_site
  ),
  firsts as (
    select count(*) as n from (
      select distinct on (l.track_id, (l.created_at at time zone coalesce(t.timezone, 'America/Chicago') - interval '3 hours')::date)
             l.user_id
      from public.live_reports l join public.tracks t on t.id = l.track_id
      where l.on_site
      order by l.track_id, (l.created_at at time zone coalesce(t.timezone, 'America/Chicago') - interval '3 hours')::date, l.created_at
    ) f, me where f.user_id = me.id
  ),
  found as (
    select count(*) as n from public.track_submissions s join public.tracks t on t.id = s.track_id, me
    where s.user_id = me.id and s.kind = 'new' and t.status in ('verified', 'unverified')
  ),
  prof as (select p.display_name, p.hidden from public.profiles p, me where p.user_id = me.id),
  myrank as (
    select r.rank from (
      select x.user_id, rank() over (order by sum(x.points) desc) as rank
      from public.report_points x join public.profiles p on p.user_id = x.user_id and not p.hidden
      where extract(year from x.night) = p_season
      group by x.user_id
    ) r, me where r.user_id = me.id
  )
  select jsonb_build_object(
    'display_name', (select display_name from prof),
    'season', p_season,
    'season_points', (select season_points from pts),
    'total_points', (select total_points from pts),
    'rank', (select rank from myrank),
    'tracks_visited', (select tracks from visits),
    'states_visited', (select states from visits),
    'onsite_reports', (select onsite_reports from visits),
    'badges', jsonb_build_array(
      jsonb_build_object('id', 'rookie', 'title', 'First report from the pits', 'goal', 1, 'progress', (select onsite_reports from visits)),
      jsonb_build_object('id', 'tracks5', 'title', '5 tracks', 'goal', 5, 'progress', (select tracks from visits)),
      jsonb_build_object('id', 'tracks10', 'title', '10 tracks', 'goal', 10, 'progress', (select tracks from visits)),
      jsonb_build_object('id', 'tracks25', 'title', '25 tracks', 'goal', 25, 'progress', (select tracks from visits)),
      jsonb_build_object('id', 'tracks50', 'title', '50 tracks', 'goal', 50, 'progress', (select tracks from visits)),
      jsonb_build_object('id', 'states3', 'title', '3 states', 'goal', 3, 'progress', (select states from visits)),
      jsonb_build_object('id', 'states10', 'title', '10 states', 'goal', 10, 'progress', (select states from visits)),
      jsonb_build_object('id', 'first', 'title', 'First in the pits (first report of the night)', 'goal', 1, 'progress', (select n from firsts)),
      jsonb_build_object('id', 'sharp', 'title', 'Sharp eye (10 reports that matched the crowd)', 'goal', 10, 'progress', (select agreements from pts)),
      jsonb_build_object('id', 'finder', 'title', 'Track finder (suggested a track that was added)', 'goal', 1, 'progress', (select n from found))
    )
  );
$$;
revoke all on function public.my_profile(int) from public, anon;
grant execute on function public.my_profile(int) to authenticated;

-- Leaderboard: racers who joined (have a profile). Scope 'all', 'state' (key = 'IA') or 'track' (key = uuid).
create or replace function public.leaderboard(p_scope text default 'all', p_key text default null,
                                              p_season int default extract(year from now())::int, p_limit int default 50)
returns table (rank bigint, display_name text, points bigint, tracks bigint, is_me boolean)
language sql stable security definer set search_path = public as $$
  select rank() over (order by sum(x.points) desc), p.display_name, sum(x.points),
         count(distinct x.track_id), x.user_id = auth.uid()
  from public.report_points x
  join public.profiles p on p.user_id = x.user_id and not p.hidden
  left join public.tracks t on t.id = x.track_id
  where extract(year from x.night) = p_season
    and (p_scope = 'all'
         or (p_scope = 'state' and t.state = upper(p_key))
         or (p_scope = 'track' and x.track_id::text = p_key))
  group by x.user_id, p.display_name
  order by 3 desc, 2
  limit least(greatest(p_limit, 1), 100);
$$;
revoke all on function public.leaderboard(text, text, int, int) from public;
grant execute on function public.leaderboard(text, text, int, int) to anon, authenticated;

-- Moves everything from one user to another (anonymous phone → Apple account).
create or replace function public.merge_users(p_from uuid, p_to uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_from = p_to then return; end if;
  update public.live_reports set user_id = p_to where user_id = p_from;
  delete from public.post_race_reports a where a.user_id = p_from
    and exists (select 1 from public.post_race_reports b where b.user_id = p_to and b.track_id = a.track_id and b.evening_date = a.evening_date);
  update public.post_race_reports set user_id = p_to where user_id = p_from;
  delete from public.track_submissions a where a.user_id = p_from
    and exists (select 1 from public.track_submissions b where b.user_id = p_to and b.track_id = a.track_id);
  update public.track_submissions set user_id = p_to where user_id = p_from;
  delete from public.track_flags a where a.user_id = p_from and a.status = 'open'
    and exists (select 1 from public.track_flags b where b.user_id = p_to and b.track_id = a.track_id and b.kind = a.kind and b.status = 'open');
  update public.track_flags set user_id = p_to where user_id = p_from;
  update public.report_points set user_id = p_to where user_id = p_from;
  -- Keep the account's own profile name if it has one.
  if exists (select 1 from public.profiles where user_id = p_to) then
    delete from public.profiles where user_id = p_from;
  else
    update public.profiles set user_id = p_to where user_id = p_from;
  end if;
  delete from auth.users where id = p_from and is_anonymous;
end $$;
revoke all on function public.merge_users(uuid, uuid) from public, anon, authenticated;
grant execute on function public.merge_users(uuid, uuid) to service_role;

-- ── Track owners ─────────────────────────────────────────────────────────────────
create table public.track_claims (
  id             bigserial primary key,
  track_id       uuid not null references public.tracks(id) on delete cascade,
  user_id        uuid not null references auth.users(id) on delete cascade,
  claimant_name  text not null check (char_length(claimant_name) between 2 and 80),
  role           text not null check (role in ('owner', 'promoter', 'manager', 'staff')),
  phone          text check (char_length(phone) <= 40),
  email          text check (char_length(email) <= 120),
  website        text check (char_length(website) <= 200),
  note           text check (char_length(note) <= 500),
  status         text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'revoked')),
  created_at     timestamptz not null default now(),
  reviewed_at    timestamptz
);
create unique index track_claims_one_pending on public.track_claims (track_id, user_id) where status in ('pending', 'approved');
alter table public.track_claims enable row level security;
create policy track_claims_admin_read on public.track_claims for select using (public.is_admin());
create policy track_claims_admin_update on public.track_claims for update using (public.is_admin()) with check (public.is_admin());
grant select, update on public.track_claims to authenticated;
grant all on public.track_claims to service_role;
grant usage, select on sequence public.track_claims_id_seq to service_role;

-- Official updates from a verified owner, e.g. "Rained out tonight".
create table public.track_posts (
  id          bigserial primary key,
  track_id    uuid not null references public.tracks(id) on delete cascade,
  user_id     uuid not null references auth.users(id) on delete cascade,
  kind        text not null check (kind in ('racing_tonight', 'rained_out', 'delayed', 'watered', 'update')),
  message     text check (char_length(message) <= 200),
  created_at  timestamptz not null default now(),
  removed     boolean not null default false
);
create index track_posts_track_time on public.track_posts (track_id, created_at desc);
alter table public.track_posts enable row level security;
create policy track_posts_admin_all on public.track_posts for all using (public.is_admin()) with check (public.is_admin());
grant select, update on public.track_posts to authenticated;
grant all on public.track_posts to service_role;
grant usage, select on sequence public.track_posts_id_seq to service_role;

create or replace function public.is_track_owner(p_track_id uuid, p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.track_claims c where c.track_id = p_track_id and c.user_id = p_user and c.status = 'approved');
$$;
revoke all on function public.is_track_owner(uuid, uuid) from public, anon, authenticated;
grant execute on function public.is_track_owner(uuid, uuid) to service_role;

-- What the track page shows: whether a verified owner runs it, and their posts from the last 18 hours.
create or replace function public.track_updates(p_track_id uuid)
returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'verified_owner', exists (select 1 from public.track_claims c where c.track_id = p_track_id and c.status = 'approved'),
    'i_am_owner', auth.uid() is not null and exists (
       select 1 from public.track_claims c where c.track_id = p_track_id and c.user_id = auth.uid() and c.status = 'approved'),
    'posts', coalesce((
      select jsonb_agg(jsonb_build_object('kind', p.kind, 'message', p.message, 'created_at', p.created_at) order by p.created_at desc)
      from public.track_posts p
      where p.track_id = p_track_id and not p.removed and p.created_at > now() - interval '18 hours'), '[]'::jsonb)
  );
$$;
revoke all on function public.track_updates(uuid) from public;
grant execute on function public.track_updates(uuid) to anon, authenticated;

create or replace view public.admin_claims with (security_invoker = true) as
  select c.*, t.name as track_name, t.city, t.state, t.lat, t.lon,
         (select count(*) from public.track_claims o where o.track_id = c.track_id and o.status = 'approved') as approved_owners
  from public.track_claims c join public.tracks t on t.id = c.track_id;
grant select on public.admin_claims to authenticated;

create or replace view public.admin_profiles with (security_invoker = true) as
  select p.*, coalesce((select sum(points) from public.report_points x where x.user_id = p.user_id), 0) as points
  from public.profiles p;
grant select on public.admin_profiles to authenticated;

-- ── What the app calls ───────────────────────────────────────────────────────────
-- Words a display name may not contain (admins add more from the SQL editor or admin page).
create table public.blocked_words (word text primary key check (word = lower(word)));
alter table public.blocked_words enable row level security;
create policy blocked_words_admin on public.blocked_words for all using (public.is_admin()) with check (public.is_admin());
grant select, insert, delete on public.blocked_words to authenticated;
grant all on public.blocked_words to service_role;
insert into public.blocked_words (word) values
  ('admin'), ('trackcast'), ('official'), ('moderator'), ('support'), ('staff');

-- Join the leaderboard, or change your name. Returns 'ok', 'taken', 'blocked' or 'invalid'.
create or replace function public.set_display_name(p_name text) returns text
language plpgsql security definer set search_path = public as $$
declare n text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
        squashed text := lower(regexp_replace(n, '[^A-Za-z0-9]', '', 'g'));
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  if n !~ '^[A-Za-z0-9][A-Za-z0-9 _.\-]{1,18}[A-Za-z0-9]$' then return 'invalid'; end if;
  if exists (select 1 from public.blocked_words b where squashed like '%' || b.word || '%') then return 'blocked'; end if;
  if exists (select 1 from public.profiles p where lower(p.display_name) = lower(n) and p.user_id <> auth.uid()) then return 'taken'; end if;
  insert into public.profiles (user_id, display_name) values (auth.uid(), n)
  on conflict (user_id) do update set display_name = excluded.display_name, updated_at = now();
  return 'ok';
end $$;
revoke all on function public.set_display_name(text) from public, anon;
grant execute on function public.set_display_name(text) to authenticated;

-- Leave the leaderboard but keep reports (they stay anonymous).
create or replace function public.leave_leaderboard() returns void
language sql security definer set search_path = public as $$
  delete from public.profiles where user_id = auth.uid();
$$;
revoke all on function public.leave_leaderboard() from public, anon;
grant execute on function public.leave_leaderboard() to authenticated;

-- Delete everything we hold about me (Apple requires an in-app way to do this).
create or replace function public.delete_my_data() returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'sign in first'; end if;
  delete from public.track_posts where user_id = me;
  delete from public.track_claims where user_id = me;
  delete from public.report_points where user_id = me;
  delete from public.profiles where user_id = me;
  delete from public.post_race_reports where user_id = me;
  delete from public.live_reports where user_id = me;
  delete from public.track_flags where user_id = me;
  delete from public.track_submissions where user_id = me;
  delete from auth.users where id = me;
end $$;
revoke all on function public.delete_my_data() from public, anon;
grant execute on function public.delete_my_data() to authenticated;

-- "I run this track." Needs a signed-in (Apple) account, not an anonymous one.
-- Returns 'ok', 'already', 'needs_account', 'not_found' or 'too_many'.
create or replace function public.claim_track(p_track_id uuid, p_name text, p_role text,
                                              p_phone text, p_email text, p_website text, p_note text)
returns text
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'sign in first'; end if;
  if coalesce((auth.jwt() ->> 'is_anonymous')::boolean, true) then return 'needs_account'; end if;
  if not exists (select 1 from public.tracks t where t.id = p_track_id and t.status in ('verified', 'unverified') and t.merged_into is null) then
    return 'not_found';
  end if;
  if exists (select 1 from public.track_claims c where c.track_id = p_track_id and c.user_id = me and c.status in ('pending', 'approved')) then
    return 'already';
  end if;
  if (select count(*) from public.track_claims c where c.user_id = me and c.created_at > now() - interval '1 day') >= 3 then
    return 'too_many';
  end if;
  insert into public.track_claims (track_id, user_id, claimant_name, role, phone, email, website, note)
  values (p_track_id, me, btrim(p_name), p_role, nullif(btrim(p_phone), ''), nullif(btrim(p_email), ''),
          nullif(btrim(p_website), ''), nullif(btrim(p_note), ''));
  return 'ok';
end $$;
revoke all on function public.claim_track(uuid, text, text, text, text, text, text) from public, anon;
grant execute on function public.claim_track(uuid, text, text, text, text, text, text) to authenticated;

-- Official update from a verified owner. Returns 'ok', 'not_owner' or 'too_many'.
create or replace function public.post_track_update(p_track_id uuid, p_kind text, p_message text) returns text
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not public.is_track_owner(p_track_id, me) then return 'not_owner'; end if;
  if (select count(*) from public.track_posts p where p.track_id = p_track_id and p.created_at > now() - interval '1 day') >= 10 then
    return 'too_many';
  end if;
  insert into public.track_posts (track_id, user_id, kind, message)
  values (p_track_id, me, p_kind, nullif(left(btrim(coalesce(p_message, '')), 200), ''));
  return 'ok';
end $$;
revoke all on function public.post_track_update(uuid, text, text) from public, anon;
grant execute on function public.post_track_update(uuid, text, text) to authenticated;
