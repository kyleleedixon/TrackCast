-- Conditions are now Heavy, Tacky, Slick, Black (rubbered up).
-- Dry-slick is removed; every stored Dry-slick becomes Slick.
-- Postgres can't drop an enum value, so the type is rebuilt.

-- track_list returns the label type, so it's dropped and recreated around the change.
drop function if exists public.track_list(text, double precision, double precision, integer, integer);

alter type public.cond_label rename to cond_label_old;
create type public.cond_label as enum ('heavy', 'tacky', 'slick', 'black');

alter table public.predictions
  alter column early  type public.cond_label using (case early::text  when 'dry_slick' then 'slick' else early::text  end)::public.cond_label,
  alter column middle type public.cond_label using (case middle::text when 'dry_slick' then 'slick' else middle::text end)::public.cond_label,
  alter column late   type public.cond_label using (case late::text   when 'dry_slick' then 'slick' else late::text   end)::public.cond_label;

alter table public.forecast_cache
  alter column tonight_label type public.cond_label
  using (case tonight_label::text when 'dry_slick' then 'slick' else tonight_label::text end)::public.cond_label;

drop type public.cond_label_old;

-- Rubber (Black) risk for the Late period, and each track's learned tendency.
alter table public.predictions add column if not exists rubber_risk text
  check (rubber_risk in ('low', 'medium', 'high'));
alter table public.calibration add column if not exists rubber_tendency real not null default 0
  check (rubber_tendency between -1 and 1);

-- Cached payloads still say "dry_slick"; clear them so the next request or
-- refresh rebuilds them with the new labels (stored predictions are kept).
delete from public.forecast_cache;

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
grant execute on function public.track_list(text, double precision, double precision, integer, integer)
  to anon, authenticated, service_role;
