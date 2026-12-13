#!/usr/bin/env python3
"""Build data/spokane-courses-verified.json for the four City of Spokane municipal courses.

Reproducible pipeline (run from the repo root):
  python3 scripts/build-spokane-course-data.py            # use cached OSM snapshots + elevation cache
  python3 scripts/build-spokane-course-data.py --refresh  # re-fetch OSM (Overpass) and USGS 3DEP elevations

Sources (and only these):
  * City of Spokane Parks & Recreation course pages (course par, total yards, tee ratings/slopes).
  * OpenStreetMap via the Overpass API (golf=hole ways: ref, par, hole line tee->green). ODbL 1.0.
  * USGS 3D Elevation Program, Elevation Point Query Service (epqs.nationalmap.gov). Public domain.

Nothing is invented: a value that no listed source publishes is written as null and flagged.
"""
import json, math, os, sys, time, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "data", "sources")
OSM_DIR = os.path.join(SRC, "osm")
EPQS_CACHE = os.path.join(SRC, "usgs-epqs-cache.json")
OUT = os.path.join(ROOT, "data", "spokane-courses-verified.json")
UA = "OSL-SpokaneCourseData/1.0 (Open Scaffold Labs; dale@openscaffoldlabs.com)"
OVERPASS = "https://overpass-api.de/api/interpreter"
EPQS = "https://epqs.nationalmap.gov/v1/json"
RETRIEVED = "2026-12-12"

# Hand-transcribed from the City of Spokane course pages, retrieved 2026-12-12 (see "cityPageUrl").
# Ratings are "course rating/slope" exactly as the City prints them.
CITY = {
    "downriver": {
        "name": "Downriver Golf Course", "displayName": "Downriver",
        "cityPageUrl": "https://my.spokanecity.org/golf/downriver/",
        "address": "3225 N. Columbia Circle, Spokane, WA 99205", "proShopPhone": "509.327.5269",
        "par": 71, "yards": 6130, "established": 1916,
        "ratings": [("blue", "men", 69.1, 116), ("blue", "women", 73.0, 118), ("white", "men", 68.3, 114), ("white", "women", 70.8, 112)],
        "osm": {"type": "way", "id": 224776655, "osmName": "Downriver Golf Course", "bbox": "47.67989,-117.47600,47.68964,-117.45768"},
    },
    "esmeralda": {
        "name": "Esmeralda Golf Course", "displayName": "Esmeralda",
        "cityPageUrl": "https://my.spokanecity.org/golf/esmeralda/",
        "address": "3933 E. Courtland Ave., Spokane, WA 99217", "proShopPhone": "509.487.6291",
        "par": 70, "yards": 6331, "established": 1956,
        "ratings": [("blue", "men", 68.3, 111), ("blue", "women", 72.9, 120), ("white", "men", 67.2, 110), ("white", "women", 67.7, 112), ("red", "women", 69.7, 112)],
        "osm": {"type": "relation", "id": 20993502, "osmName": "Esmeralda Municipal Golf Course"},
    },
    "indian-canyon": {
        "name": "Indian Canyon Golf Course", "displayName": "Indian Canyon",
        "cityPageUrl": "https://my.spokanecity.org/golf/indian-canyon/",
        "address": "1000 S. Assembly Drive, Spokane, WA 99224", "proShopPhone": "509.747.5353",
        "par": 71, "yards": 6255, "established": None,
        "ratings": [("blue", "men", 69.8, 124), ("blue", "women", 75.1, 136), ("white", "men", 68.3, 121), ("white", "women", 73.4, 132), ("red", "men", 65.6, 112), ("red", "women", 70.2, 125)],
        "osm": {"type": "way", "id": 224773587, "osmName": "Indian Canyon Golf Course", "bbox": "47.64254,-117.48241,47.65622,-117.46474"},
    },
    "creek-at-qualchan": {
        "name": "The Creek at Qualchan Golf Course", "displayName": "The Creek at Qualchan",
        "cityPageUrl": "https://my.spokanecity.org/golf/qualchan/",
        "address": "301 E. Meadowlane Road, Spokane, WA 99224", "proShopPhone": "509.448.9317",
        "par": 72, "yards": 6559, "established": None,
        "ratings": [("blue", "men", 71.3, 127), ("blue", "women", 78.1, 138), ("white", "men", 69.4, 124), ("white", "women", 75.7, 133), ("short-white", "men", 68.5, 121), ("short-white", "women", 72.2, 123), ("red", "men", 66.7, 118), ("red", "women", 71.2, 120)],
        "osm": {"type": "way", "id": 227232050, "osmName": "Creek at Qualchan Golf Course", "bbox": "47.60146,-117.42526,47.61554,-117.40302"},
    },
}
ALLOWED = ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"]
assert list(CITY.keys()) == ALLOWED


def http(url, data=None, tries=6):
    last = None
    for i in range(tries):
        try:
            req = urllib.request.Request(url, data=data, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=180) as r:
                return r.read()
        except Exception as e:  # noqa: BLE001
            last = e
            time.sleep(10 * (i + 1))
    raise RuntimeError("fetch failed: %s (%s)" % (url, last))


def overpass_query(osm):
    sel = "%s(%d)" % (osm["type"], osm["id"])
    area = (3600000000 if osm["type"] == "relation" else 2400000000) + osm["id"]
    # Features inside the course area (relations) or the course bounding box (ways), plus the course outline itself.
    if osm["type"] == "relation":
        body = 'area(%d)->.a;(way["golf"~"^(hole|tee|green)$"](area.a);node["golf"~"^(pin|tee|hole)$"](area.a););' % area
    else:
        # Course outline bounding box (Overpass "out bb") padded by 0.0015 degrees.
        bb = osm["bbox"]
        body = '(way["golf"~"^(hole|tee|green)$"](%s);node["golf"~"^(pin|tee|hole)$"](%s);%s;);' % (bb, bb, sel)
    return "[out:json][timeout:120];" + body + "out tags geom;"


def load_osm(slug, refresh):
    path = os.path.join(OSM_DIR, slug + ".json")
    if refresh or not os.path.exists(path):
        q = overpass_query(CITY[slug]["osm"])
        raw = http(OVERPASS, data=urllib.parse.urlencode({"data": q}).encode())
        json.loads(raw)
        os.makedirs(OSM_DIR, exist_ok=True)
        open(path, "wb").write(raw)
    return json.load(open(path))


def epqs(lat, lon, cache, refresh):
    key = "%.7f,%.7f" % (lat, lon)
    if not refresh and key in cache:
        return cache[key]
    url = EPQS + "?" + urllib.parse.urlencode({"x": "%.7f" % lon, "y": "%.7f" % lat, "wkid": 4326, "units": "Feet", "includeDate": "false"})
    d = json.loads(http(url))
    v = d.get("value")
    v = float(v) if v not in (None, "", -1000000) and float(v) > -1000 else None
    cache[key] = {"valueFeet": v, "rasterId": d.get("rasterId"), "resolutionMeters": d.get("resolution"), "url": url}
    time.sleep(0.2)
    return cache[key]


def round_half_away(x):
    return int(math.copysign(math.floor(abs(x) + 0.5), x))


def haversine_m(a, b):
    r = 6371008.8
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dp, dl = p2 - p1, math.radians(b[1] - a[1])
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(h))


def int_or_none(s):
    try:
        return int(str(s).strip())
    except (TypeError, ValueError):
        return None


def build(refresh=False):
    cache = {} if not os.path.exists(EPQS_CACHE) else json.load(open(EPQS_CACHE))
    courses = []
    for slug in ALLOWED:
        c = CITY[slug]
        osm = load_osm(slug, refresh)
        osm_base = osm.get("osm3s", {}).get("timestamp_osm_base")
        holes_osm = {}
        dupes = []
        for e in osm["elements"]:
            t = e.get("tags", {})
            if e.get("type") == "way" and t.get("golf") == "hole":
                ref = int_or_none(t.get("ref"))
                if ref is None or not 1 <= ref <= 18:
                    continue
                if ref in holes_osm:
                    dupes.append(ref)
                holes_osm[ref] = e
        osm_pars = {n: int_or_none(h["tags"].get("par")) for n, h in holes_osm.items()}
        complete_pars = len(holes_osm) == 18 and all(osm_pars.get(n) in (3, 4, 5, 6) for n in range(1, 19))
        osm_par_total = sum(osm_pars[n] for n in range(1, 19)) if complete_pars else None
        pars_match_city = complete_pars and osm_par_total == c["par"]
        holes = []
        for n in range(1, 19):
            e = holes_osm.get(n)
            hole = {"number": n, "par": None, "parSource": None, "strokeIndex": None, "strokeIndexSource": None,
                    "scorecardYards": {}, "scorecardYardsSource": None, "osmWayId": None, "osmLineYards": None,
                    "tee": None, "green": None, "teeElevationFt": None, "greenElevationFt": None,
                    "elevationDeltaFt": None, "playsLikeDeltaYd": None, "elevationSource": None,
                    "osmGeometry": None, "needsCityConfirmation": ["scorecardYards", "strokeIndex"]}
            if e is not None:
                pts = [(g["lat"], g["lon"]) for g in e.get("geometry", [])]
                hole["osmWayId"] = e["id"]
                hole["osmGeometry"] = {"type": "LineString", "coordinates": [[round(lon, 7), round(lat, 7)] for lat, lon in pts]}
                p = osm_pars.get(n)
                if p is not None and (pars_match_city or not complete_pars):
                    hole["par"] = p
                    hole["parSource"] = "openstreetmap-cross-checked-city-total" if pars_match_city else "openstreetmap-unconfirmed"
                    if not pars_match_city:
                        hole["needsCityConfirmation"].append("par")
                hi = int_or_none(e["tags"].get("handicap"))
                if hi is not None and 1 <= hi <= 18:
                    # OSM handicap tag kept for reference only; it is NOT used as the official stroke index.
                    hole["osmHandicapTag"] = hi
                if len(pts) >= 2:
                    tee, green = pts[0], pts[-1]
                    hole["tee"] = {"lat": round(tee[0], 7), "lon": round(tee[1], 7)}
                    hole["green"] = {"lat": round(green[0], 7), "lon": round(green[1], 7)}
                    hole["osmLineYards"] = round_half_away(sum(haversine_m(pts[i], pts[i + 1]) for i in range(len(pts) - 1)) / 0.9144)
                    te = epqs(tee[0], tee[1], cache, refresh)
                    ge = epqs(green[0], green[1], cache, refresh)
                    if te["valueFeet"] is not None and ge["valueFeet"] is not None:
                        hole["teeElevationFt"] = round(te["valueFeet"], 1)
                        hole["greenElevationFt"] = round(ge["valueFeet"], 1)
                        delta = round(hole["greenElevationFt"] - hole["teeElevationFt"], 1)
                        hole["elevationDeltaFt"] = delta
                        hole["playsLikeDeltaYd"] = round_half_away(delta / 3.0)
                        hole["elevationSource"] = {"service": "usgs-3dep-epqs", "teeRasterId": te["rasterId"], "greenRasterId": ge["rasterId"],
                                                   "teeResolutionM": te["resolutionMeters"], "greenResolutionM": ge["resolutionMeters"]}
            else:
                hole["needsCityConfirmation"].append("par")
                hole["needsCityConfirmation"].append("geometry")
            holes.append(hole)
        with_par = [h for h in holes if h["par"] is not None]
        with_elev = [h for h in holes if h["elevationDeltaFt"] is not None]
        courses.append({
            "slug": slug, "name": c["name"], "displayName": c["displayName"],
            "city": {"sourceUrl": c["cityPageUrl"], "retrieved": RETRIEVED, "address": c["address"], "proShopPhone": c["proShopPhone"],
                     "par": c["par"], "yards": c["yards"], "yardsNote": "Total yards as published by the City (longest tees).",
                     "established": c["established"],
                     "ratings": [{"tee": t, "gender": g, "courseRating": r, "slope": s} for t, g, r, s in c["ratings"]]},
            "osm": {"courseElementType": c["osm"]["type"], "courseElementId": c["osm"]["id"], "osmName": c["osm"]["osmName"],
                    "timestampOsmBase": osm_base, "holeWaysFound": len(holes_osm), "duplicateHoleRefs": sorted(set(dupes)),
                    "parTotal": osm_par_total, "parsMatchCityTotal": bool(pars_match_city), "query": overpass_query(c["osm"])},
            "coverage": {"holesWithPar": len(with_par), "holesWithGeometry": sum(1 for h in holes if h["tee"]),
                         "holesWithElevation": len(with_elev), "holesWithStrokeIndex": 0, "holesWithScorecardYards": 0},
            "holes": holes,
        })
    os.makedirs(SRC, exist_ok=True)
    json.dump(cache, open(EPQS_CACHE, "w"), indent=1, sort_keys=True)
    manifest = {
        "schema": "spokane-courses-verified/1",
        "retrieved": RETRIEVED,
        "generator": "scripts/build-spokane-course-data.py",
        "allowlist": ALLOWED,
        "policy": "Only values published by the City of Spokane, OpenStreetMap, or USGS 3DEP are stored. Unpublished values are null and listed in needsCityConfirmation.",
        "sources": [
            {"id": "city-of-spokane", "publisher": "City of Spokane Parks & Recreation", "urls": [CITY[s]["cityPageUrl"] for s in ALLOWED] +
             ["https://static.spokanecity.org/documents/golf/brochures/golf-the-best-of-beautiful-spokane-brochure.pdf"],
             "provides": ["course par", "course total yards", "tee course rating/slope"],
             "note": "The City pages and brochure do not publish hole-by-hole yardages or stroke index; those wait for the City scorecard PDF."},
            {"id": "openstreetmap", "publisher": "OpenStreetMap contributors", "url": OVERPASS, "license": "ODbL 1.0",
             "licenseUrl": "https://opendatacommons.org/licenses/odbl/1-0/", "attribution": "© OpenStreetMap contributors",
             "provides": ["hole numbers (ref)", "hole par tag", "hole line tee-to-green geometry"]},
            {"id": "usgs-3dep", "publisher": "U.S. Geological Survey, 3D Elevation Program", "url": EPQS, "license": "Public domain (U.S. Government work)",
             "attribution": "Elevation data: U.S. Geological Survey 3D Elevation Program", "provides": ["tee and green ground elevation (feet)"]},
        ],
        "derivations": {
            "tee": "first node of the OSM golf=hole way", "green": "last node of the OSM golf=hole way",
            "elevationDeltaFt": "greenElevationFt - teeElevationFt, rounded to 0.1 ft (positive = uphill)",
            "playsLikeDeltaYd": "round(elevationDeltaFt / 3.0), half away from zero; added to the yardage in non-competition play",
            "osmLineYards": "geodesic length of the OSM hole line in yards; a map measurement, not a scorecard yardage",
            "par": "OSM par tag; marked cross-checked only when all 18 OSM pars sum to the City-published course par",
        },
        "courses": courses,
    }
    json.dump(manifest, open(OUT, "w"), indent=1)
    open(OUT, "a").write("\n")
    for c in courses:
        print(c["slug"], c["coverage"], "osmPar", c["osm"]["parTotal"], "cityPar", c["city"]["par"])


if __name__ == "__main__":
    build(refresh="--refresh" in sys.argv)
