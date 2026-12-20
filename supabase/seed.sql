-- Slice 1 seed: one real track, taken from OpenStreetMap (© OpenStreetMap
-- contributors, ODbL). Coordinates are the centre of OSM way 608397609
-- (highway=raceway "Eldora Speedway"). Marked unverified like every OSM import.
-- The fixed id lets the app hard-code this track until the track list exists.

insert into public.tracks (id, name, city, state, lat, lon, status, source, source_ref, surface_notes)
values (
  '00000000-0000-0000-0000-000000000001',
  'Eldora Speedway', 'New Weston', 'OH',
  40.3186573, -84.6338539,
  'unverified', 'osm', 'osm:way/608397609',
  null
)
on conflict (id) do nothing;
