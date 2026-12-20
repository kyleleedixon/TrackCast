-- Search by full state name ("Iowa") as well as code ("IA"), and return the
-- state name so the app can group tracks by state.

create table if not exists public.us_states (
  code char(2) primary key,
  name text not null unique
);
insert into public.us_states (code, name) values
  ('AL', 'Alabama'),
  ('AK', 'Alaska'),
  ('AZ', 'Arizona'),
  ('AR', 'Arkansas'),
  ('CA', 'California'),
  ('CO', 'Colorado'),
  ('CT', 'Connecticut'),
  ('DE', 'Delaware'),
  ('DC', 'District of Columbia'),
  ('FL', 'Florida'),
  ('GA', 'Georgia'),
  ('HI', 'Hawaii'),
  ('ID', 'Idaho'),
  ('IL', 'Illinois'),
  ('IN', 'Indiana'),
  ('IA', 'Iowa'),
  ('KS', 'Kansas'),
  ('KY', 'Kentucky'),
  ('LA', 'Louisiana'),
  ('ME', 'Maine'),
  ('MD', 'Maryland'),
  ('MA', 'Massachusetts'),
  ('MI', 'Michigan'),
  ('MN', 'Minnesota'),
  ('MS', 'Mississippi'),
  ('MO', 'Missouri'),
  ('MT', 'Montana'),
  ('NE', 'Nebraska'),
  ('NV', 'Nevada'),
  ('NH', 'New Hampshire'),
  ('NJ', 'New Jersey'),
  ('NM', 'New Mexico'),
  ('NY', 'New York'),
  ('NC', 'North Carolina'),
  ('ND', 'North Dakota'),
  ('OH', 'Ohio'),
  ('OK', 'Oklahoma'),
  ('OR', 'Oregon'),
  ('PA', 'Pennsylvania'),
  ('RI', 'Rhode Island'),
  ('SC', 'South Carolina'),
  ('SD', 'South Dakota'),
  ('TN', 'Tennessee'),
  ('TX', 'Texas'),
  ('UT', 'Utah'),
  ('VT', 'Vermont'),
  ('VA', 'Virginia'),
  ('WA', 'Washington'),
  ('WV', 'West Virginia'),
  ('WI', 'Wisconsin'),
  ('WY', 'Wyoming'),
  ('PR', 'Puerto Rico')
on conflict (code) do update set name = excluded.name;
alter table public.us_states enable row level security;
drop policy if exists us_states_read on public.us_states;
create policy us_states_read on public.us_states for select using (true);
grant select on public.us_states to anon, authenticated, service_role;

drop function if exists public.track_list(text, double precision, double precision, integer, integer);
create function public.track_list(
  p_query text default null,
  p_lat double precision default null,
  p_lon double precision default null,
  p_limit integer default 100,
  p_offset integer default 0
)
returns table (
  id uuid, name text, city text, state char(2), state_name text, lat double precision, lon double precision,
  status public.track_status, distance_miles double precision,
  tonight_label public.cond_label, tonight_rain_risk boolean, forecast_updated_at timestamptz
)
language sql stable security invoker set search_path = public, extensions as $$
  with q as (
    select nullif(btrim(p_query), '') as text,
           (select s.code from public.us_states s
             where lower(s.name) = lower(btrim(p_query)) or s.code = upper(btrim(p_query))) as state_code
  )
  select t.id, t.name, t.city, t.state, st.name, t.lat, t.lon, t.status,
         case when p_lat is null or p_lon is null then null
              else st_distance(t.geog, st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography) / 1609.344 end,
         fc.tonight_label, coalesce(fc.tonight_rain_risk, false), fc.computed_at
  from public.tracks t
  cross join q
  left join public.us_states st on st.code = t.state
  left join public.forecast_cache fc on fc.track_id = t.id
  where t.status in ('verified', 'unverified') and t.merged_into is null
    and (q.text is null
         -- A bare state code ("IA") means that state only.
         or (length(q.text) = 2 and q.state_code is not null and t.state = q.state_code)
         or ((length(q.text) <> 2 or q.state_code is null)
             and (t.state = q.state_code
                  or t.name ilike '%' || q.text || '%'
                  or t.city ilike '%' || q.text || '%'
                  or st.name ilike q.text || '%')))
  order by
    case when p_lat is null or p_lon is null then null
         else t.geog <-> st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography end nulls last,
    st.name, t.name
  limit least(greatest(p_limit, 1), 3000) offset greatest(p_offset, 0);
$$;
grant execute on function public.track_list(text, double precision, double precision, integer, integer)
  to anon, authenticated, service_role;
