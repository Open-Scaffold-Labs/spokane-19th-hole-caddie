# Spokane course data

`spokane-courses-verified.json` is the provenance manifest for the four City of Spokane municipal courses. Everything in the app's course data and in `db/migrations/0002_spokane_courses_seed.sql` is generated from it.

Rebuild:

```
python3 scripts/build-spokane-course-data.py            # from cached snapshots in data/sources/
python3 scripts/build-spokane-course-data.py --refresh  # re-fetch OpenStreetMap and USGS elevations
python3 scripts/generate-course-artifacts.py            # rewrite the seed SQL and Swift course data
```

## Sources (only these)

| Source | Gives us | License / terms |
| --- | --- | --- |
| City of Spokane Parks & Recreation course pages (`https://my.spokanecity.org/golf/<course>/`) and the City golf brochure PDF | Course par, total yards, tee course rating and slope, address, phone | Public City web pages |
| OpenStreetMap via the Overpass API (`https://overpass-api.de/api/interpreter`) | Hole numbers, hole par tags, tee-to-green hole lines | ODbL 1.0. Attribution: "© OpenStreetMap contributors" |
| USGS 3D Elevation Program, Elevation Point Query Service (`https://epqs.nationalmap.gov/v1/json`) | Ground elevation at each tee and green | Public domain (U.S. Government work) |

Raw snapshots are kept in `data/sources/osm/` (Overpass JSON) and `data/sources/usgs-epqs-cache.json` (every elevation lookup with its URL and raster id), so the build is reproducible offline.

## What is verified and what is not (retrieved 2026-12-12)

- City pages publish course-level par, yards and ratings/slopes only. They do **not** publish hole-by-hole yardages or stroke index, so those are null everywhere and listed under `needsCityConfirmation`.
- Hole par comes from OpenStreetMap `par` tags. It is marked `openstreetmap-cross-checked-city-total` only when all 18 OSM pars add up to the City-published course par (Downriver 71, Indian Canyon 71, The Creek at Qualchan 72).
- Esmeralda: OpenStreetMap maps only holes 3, 6 and 13, so 15 holes have no par, geometry or elevation yet.
- Tee = first node and green = last node of each OSM hole line. Elevation delta = green − tee (feet); plays-like delta = round(delta / 3) yards, turned off in competition mode.
- `osmLineYards` is a map measurement of the hole line, not a scorecard yardage.
