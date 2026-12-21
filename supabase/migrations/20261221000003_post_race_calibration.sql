-- Slice 5: post-race reports ("How did the forecast do?") and the weekly
-- calibration job that learns from them and from on-site live reports.

create type public.forecast_verdict as enum ('spot_on', 'too_wet', 'too_dry');
-- too_wet: the forecast called it wetter than it was (track was drier).
-- too_dry: the forecast called it drier than it was (track was wetter).

create table public.post_race_reports (
  id                    bigserial primary key,
  track_id              uuid not null references public.tracks(id) on delete cascade,
  user_id               uuid not null references auth.users(id) on delete cascade,
  evening_date          date not null,
  early                 public.cond_label,
  middle                public.cond_label,
  late                  public.cond_label,
  verdict               public.forecast_verdict not null,
  comment               text check (char_length(comment) <= 500),
  watered_during_night  boolean not null default false,
  on_site_checkin       boolean not null default false,   -- sent an on-site live report that evening
  weight                real not null default 1.0,
  excluded_reason       text,
  prediction_id         bigint references public.predictions(id) on delete set null,  -- the day-of call being judged
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  unique (user_id, track_id, evening_date)
);
create index post_race_track_night on public.post_race_reports (track_id, evening_date);
create index post_race_time on public.post_race_reports (created_at);

alter table public.post_race_reports enable row level security;
create policy post_race_admin_read on public.post_race_reports for select using (public.is_admin());
grant select on public.post_race_reports to authenticated;
grant all on public.post_race_reports to service_role;
grant usage, select on sequence public.post_race_reports_id_seq to service_role;

-- Calibration bookkeeping: each report trains once (cursor), every change is logged.
alter table public.calibration
  add column if not exists trained_through timestamptz,
  add column if not exists rubber_trained_through timestamptz;

create table public.calibration_log (
  id          bigserial primary key,
  run_at      timestamptz not null default now(),
  scope       text not null,
  scope_key   text not null,
  before      jsonb,
  after       jsonb,
  n_reports   real,
  mean_error  real,
  reason      text
);
alter table public.calibration_log enable row level security;
create policy calibration_log_admin_read on public.calibration_log for select using (public.is_admin());
grant select on public.calibration_log to authenticated;
grant all on public.calibration_log to service_role;
grant usage, select on sequence public.calibration_log_id_seq to service_role;

-- The evening a post-race report can be about right now, in the track's time:
-- tonight from 7 PM, otherwise the last two evenings.
create or replace function public.report_evenings(p_track_id uuid)
returns table (evening_date date)
language sql stable security definer set search_path = public as $$
  with now_local as (
    select (now() at time zone coalesce(t.timezone, 'America/Chicago')) as ts
    from public.tracks t where t.id = p_track_id
  )
  select d::date from now_local,
    generate_series((ts::date - 2), ts::date, interval '1 day') d
  where d::date < ts::date or extract(hour from ts) >= 19
  order by 1 desc;
$$;

-- What we called for an evening (the last forecast made that day before 6 PM),
-- for the report sheet. Labels and summary only.
create or replace function public.evening_call(p_track_id uuid, p_evening_date date)
returns table (prediction_id bigint, early public.cond_label, middle public.cond_label, late public.cond_label,
               rain_risk boolean, rubber_risk text, summary text)
language sql stable security definer set search_path = public as $$
  select p.id, p.early, p.middle, p.late, p.rain_risk, p.rubber_risk, p.summary
  from public.predictions p
  join public.tracks t on t.id = p.track_id
  where p.track_id = p_track_id and p.evening_date = p_evening_date
  order by (p.lead_days = 0 and (p.created_at at time zone coalesce(t.timezone, 'America/Chicago'))::time < time '18:00') desc,
           p.lead_days asc, p.created_at desc
  limit 1;
$$;
revoke all on function public.evening_call(uuid, date) from public;
grant execute on function public.evening_call(uuid, date) to anon, authenticated, service_role;
revoke all on function public.report_evenings(uuid) from public;
grant execute on function public.report_evenings(uuid) to anon, authenticated, service_role;

-- Saves (or updates) a post-race report. Called by the post-race-report Edge
-- Function with the verified user id.
create or replace function public.save_post_race_report(
  p_user_id uuid, p_track_id uuid, p_evening_date date,
  p_early public.cond_label, p_middle public.cond_label, p_late public.cond_label,
  p_verdict public.forecast_verdict, p_comment text, p_watered boolean
) returns table (id bigint, on_site boolean, updated boolean)
language plpgsql security definer set search_path = public as $$
declare
  tz text;
  pred bigint;
  onsite boolean;
  existed boolean;
begin
  select coalesce(t.timezone, 'America/Chicago') into tz from public.tracks t
   where t.id = p_track_id and t.merged_into is null and t.status in ('verified', 'unverified');
  if tz is null then raise exception 'track not found' using errcode = 'P0002'; end if;
  if not exists (select 1 from public.report_evenings(p_track_id) e where e.evening_date = p_evening_date) then
    raise exception 'evening not open for reports' using errcode = 'P0001';
  end if;
  select c.prediction_id into pred from public.evening_call(p_track_id, p_evening_date) c;
  -- Checked in on site that evening: an on-site live report between 3 PM and 3 AM local.
  select exists (
    select 1 from public.live_reports l
    where l.user_id = p_user_id and l.track_id = p_track_id and l.on_site
      and (l.created_at at time zone tz) between p_evening_date + time '15:00' and p_evening_date + 1 + time '03:00'
  ) into onsite;
  select exists (select 1 from public.post_race_reports r
                 where r.user_id = p_user_id and r.track_id = p_track_id and r.evening_date = p_evening_date) into existed;

  insert into public.post_race_reports as r
    (track_id, user_id, evening_date, early, middle, late, verdict, comment, watered_during_night,
     on_site_checkin, weight, excluded_reason, prediction_id)
  values
    (p_track_id, p_user_id, p_evening_date, p_early, p_middle, p_late, p_verdict, nullif(btrim(p_comment), ''), p_watered,
     onsite, case when p_watered then 0 when onsite then 1.5 else 1.0 end,
     case when p_watered then 'watered during the night' end, pred)
  on conflict (user_id, track_id, evening_date) do update set
    early = excluded.early, middle = excluded.middle, late = excluded.late, verdict = excluded.verdict,
    comment = excluded.comment, watered_during_night = excluded.watered_during_night,
    on_site_checkin = excluded.on_site_checkin, weight = excluded.weight,
    excluded_reason = excluded.excluded_reason, prediction_id = excluded.prediction_id, updated_at = now();

  return query select r.id, r.on_site_checkin, existed from public.post_race_reports r
    where r.user_id = p_user_id and r.track_id = p_track_id and r.evening_date = p_evening_date;
end $$;
revoke all on function public.save_post_race_report(uuid, uuid, date, public.cond_label, public.cond_label, public.cond_label, public.forecast_verdict, text, boolean) from public, anon, authenticated;
grant execute on function public.save_post_race_report(uuid, uuid, date, public.cond_label, public.cond_label, public.cond_label, public.forecast_verdict, text, boolean) to service_role;

-- For the signed-in app: tracks this racer reported from last night (or
-- tonight after 7 PM) without a post-race report yet.
create or replace function public.my_report_prompts()
returns table (track_id uuid, name text, evening_date date)
language sql stable security definer set search_path = public as $$
  select distinct on (l.track_id) l.track_id, t.name, (l.created_at at time zone coalesce(t.timezone, 'America/Chicago'))::date
  from public.live_reports l
  join public.tracks t on t.id = l.track_id
  where l.user_id = auth.uid()
    and l.created_at > now() - interval '36 hours'
    and (l.created_at at time zone coalesce(t.timezone, 'America/Chicago'))::date in (select e.evening_date from public.report_evenings(l.track_id) e)
    and not exists (select 1 from public.post_race_reports r
                    where r.user_id = auth.uid() and r.track_id = l.track_id
                      and r.evening_date = (l.created_at at time zone coalesce(t.timezone, 'America/Chicago'))::date)
  order by l.track_id, l.created_at desc;
$$;
revoke all on function public.my_report_prompts() from public, anon;
grant execute on function public.my_report_prompts() to authenticated;

-- Every report the calibration job learns from, lined up with what was predicted.
-- Post-race: one row per period the racer labeled, or one verdict-only row.
-- Live: on-site or not, mapped to Early (6–7:30), Middle (7:30–9) or Late (9–11:59 PM).
create or replace view public.calibration_observations as
  select r.track_id, t.state, coalesce(t.clay_override, t.clay_pct) as clay_pct,
         r.evening_date as night, r.user_id, per.key as period,
         per.reported::text as reported, r.verdict::text as verdict,
         per.predicted::text as predicted, pr.rubber_risk as predicted_rubber_risk,
         (pr.inputs -> 'dryingMm' ->> per.key)::real as drying_mm,
         r.weight, 'post_race'::text as source, r.on_site_checkin as on_site, r.updated_at as created_at
  from public.post_race_reports r
  join public.tracks t on t.id = r.track_id
  join public.predictions pr on pr.id = r.prediction_id
  cross join lateral (values ('early', r.early, pr.early), ('middle', r.middle, pr.middle), ('late', r.late, pr.late))
       as per(key, reported, predicted)
  where r.excluded_reason is null and per.reported is not null
union all
  select r.track_id, t.state, coalesce(t.clay_override, t.clay_pct),
         r.evening_date, r.user_id, null, null, r.verdict::text, null, pr.rubber_risk, null,
         r.weight, 'post_race', r.on_site_checkin, r.updated_at
  from public.post_race_reports r
  join public.tracks t on t.id = r.track_id
  left join public.predictions pr on pr.id = r.prediction_id
  where r.excluded_reason is null and r.early is null and r.middle is null and r.late is null
union all
  select l.track_id, t.state, coalesce(t.clay_override, t.clay_pct),
         (l.created_at at time zone coalesce(t.timezone, 'America/Chicago'))::date,
         l.user_id, lp.key, l.label::text, null,
         (case lp.key when 'early' then pr.early when 'middle' then pr.middle else pr.late end)::text,
         pr.rubber_risk,
         (pr.inputs -> 'dryingMm' ->> lp.key)::real,
         case when l.on_site then 1.0 else 0.5 end, 'live', l.on_site, l.created_at
  from public.live_reports l
  join public.tracks t on t.id = l.track_id
  join public.predictions pr on pr.id = l.prediction_id
  cross join lateral (
    select case
      when lt::time >= time '18:00' and lt::time < time '19:30' then 'early'
      when lt::time >= time '19:30' and lt::time < time '21:00' then 'middle'
      when lt::time >= time '21:00' then 'late'
    end as key
    from (select l.created_at at time zone coalesce(t.timezone, 'America/Chicago') as lt) x
  ) lp
  where lp.key is not null;
revoke all on public.calibration_observations from public, anon, authenticated;
grant select on public.calibration_observations to service_role;

-- Weekly calibration: Mondays at 12:00 UTC (early morning in the US, after the weekend's racing).
do $$
begin
  perform cron.unschedule('calibrate-weekly') where exists (select 1 from cron.job where jobname = 'calibrate-weekly');
  perform cron.schedule('calibrate-weekly', '0 12 * * 1', $job$
    select net.http_post(
      url     := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/calibrate-weekly',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'cron_secret')),
      body    := '{}'::jsonb,
      timeout_milliseconds := 150000);
  $job$);
end $$;
