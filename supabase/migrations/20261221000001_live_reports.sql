-- Slice 3: live crowd reports ("How's the track right now?").
-- Written only by the live-report Edge Function (which checks the user and
-- applies the rate limits). The app reads an anonymous summary, never rows.

create table if not exists public.live_reports (
  id            bigserial primary key,
  track_id      uuid not null references public.tracks(id) on delete cascade,
  user_id       uuid not null references auth.users(id) on delete cascade,
  label         public.cond_label not null,
  created_at    timestamptz not null default now(),
  on_site       boolean not null default false,
  distance_m    integer,                     -- only when the reporter shared location; coordinates are never stored
  prediction_id bigint references public.predictions(id) on delete set null
);
create index if not exists live_reports_track_time on public.live_reports (track_id, created_at desc);
create index if not exists live_reports_user_time  on public.live_reports (user_id, created_at desc);

alter table public.live_reports enable row level security;
drop policy if exists live_reports_admin_read on public.live_reports;
create policy live_reports_admin_read on public.live_reports for select using (public.is_admin());
grant select on public.live_reports to authenticated;
grant all on public.live_reports to service_role;
grant usage, select on sequence public.live_reports_id_seq to service_role;

-- What the track page shows: counts by label over the last 2 hours. No user ids.
create or replace function public.live_summary(p_track_id uuid)
returns table (
  total_2h integer, total_1h integer, on_site_2h integer,
  heavy integer, tacky integer, slick integer, black integer,
  latest_at timestamptz
)
language sql stable security definer set search_path = public as $$
  select count(*)::int,
         count(*) filter (where created_at > now() - interval '1 hour')::int,
         count(*) filter (where on_site)::int,
         count(*) filter (where label = 'heavy')::int,
         count(*) filter (where label = 'tacky')::int,
         count(*) filter (where label = 'slick')::int,
         count(*) filter (where label = 'black')::int,
         max(created_at)
  from public.live_reports
  where track_id = p_track_id and created_at > now() - interval '2 hours';
$$;
revoke all on function public.live_summary(uuid) from public;
grant execute on function public.live_summary(uuid) to anon, authenticated, service_role;
