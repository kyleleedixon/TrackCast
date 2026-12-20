# Track lists to check by hand

OpenStreetMap only knows the dirt tracks someone has mapped *and* tagged with a
dirt surface. Sanctioning bodies publish member-track lists that fill the gaps.
**Don't scrape them.** For each one:

1. Find its track list (usually under "Tracks", "Sanctioned Tracks" or "Schedule" on its website).
2. Read the site's terms of use. Note whether copying the list is allowed, and if not, email and ask.
3. Add tracks by hand in the admin page, or put them in a CSV (format below) and import it.
   Use coordinates you checked yourself on a map. Imported rows land as **unverified**.

| ✓ | Body | What it sanctions | Notes |
|---|---|---|---|
| ☐ | **IMCA** | Modifieds, stock cars, hobby stocks, sport compacts, sprints | Largest weekly dirt network; strongest in the Midwest and Plains |
| ☐ | **USMTS** | Modifieds | Touring series plus weekly member tracks |
| ☐ | **WISSOTA** | Late models, modifieds, street stocks | Upper Midwest and southern Canada |
| ☐ | **DIRTcar** (World Racing Group) | Late models, modifieds, sportsman, 4-cylinders (includes the former UMP) | Weekly tracks across the Midwest and Northeast |
| ☐ | **World of Outlaws** (sprint cars, late models) | Touring | Track list = schedule venues; good for big tracks |
| ☐ | **Lucas Oil Late Model Dirt Series** | Touring late models | Schedule venues |
| ☐ | **USAC** | Sprints, midgets, Silver Crown | Includes some pavement; check each track's surface |
| ☐ | **POWRi** | Midgets, sprints, micros | Midwest; micro-sprint tracks are small ovals (decide whether to include) |
| ☐ | **ASCS** (American Sprint Car Series) | Sprint cars | Regional series in the South, Plains and West |
| ☐ | **USRA** | Modifieds, stock cars | Midwest and South |
| ☐ | **NASCAR weekly series** | Weekly short tracks | Mostly paved, but some dirt member tracks; filter by surface |
| ☐ | **State fair and county fairground listings** | — | Many fairgrounds run dirt ovals; state fair boards publish venue lists |

Not every body above publishes a full list, and some lists change every
season. Treat this table as a starting point, and check what each site
currently says.

## CSV format for import

```csv
name,city,state,lat,lon,surface_notes,source_ref
Example Speedway,Exampletown,IA,41.123456,-93.654321,"3/8 mile clay oval",imca:2026-list
```

- `state` is the two-letter code. `lat` and `lon` are decimal degrees.
- `source_ref` is optional, but it helps you remember where a row came from.
- The importer checks each row against existing tracks for a matching name or
  a track within 1 mile, and shows you the matches before importing.
