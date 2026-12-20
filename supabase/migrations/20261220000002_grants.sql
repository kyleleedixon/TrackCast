-- New Supabase projects don't grant table privileges to the API roles by
-- default. Grant only what each role needs; row-level security still decides
-- which rows each role can see or change.

-- Edge Functions (service role): full access to the app's tables.
grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant execute on all functions in schema public to service_role;

-- App users (anon) and signed-in users: read live tracks and forecasts.
grant usage on schema public to anon, authenticated;
grant select on public.tracks, public.forecast_cache to anon, authenticated;

-- Admin page (signed-in users; RLS restricts these to rows admins may touch).
grant insert, update on public.tracks to authenticated;
grant select on public.admin_tracks to authenticated;
grant select on public.admins to authenticated;
grant select on public.predictions, public.rain_observations, public.weather_snapshots, public.api_usage
  to authenticated;
grant select, insert, update, delete on public.calibration to authenticated;

-- Tables added by later migrations get service-role access automatically.
alter default privileges in schema public grant all on tables to service_role;
alter default privileges in schema public grant all on sequences to service_role;
