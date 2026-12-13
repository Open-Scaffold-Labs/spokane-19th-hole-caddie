#!/usr/bin/env python3
"""Generate the Android course catalog from data/spokane-courses-verified.json.

Writes android/core/src/main/kotlin/com/openscaffoldlabs/spokanegolf/core/GeneratedCourseData.kt.
Run from anywhere:  python3 scripts/generate-android-course-data.py
Pass --check to fail (exit 1) when the committed file is out of date instead of rewriting it.
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "data" / "spokane-courses-verified.json"
TARGET = ROOT / "android/core/src/main/kotlin/com/openscaffoldlabs/spokanegolf/core/GeneratedCourseData.kt"


def s(value):
    return json.dumps(value, ensure_ascii=False).replace("$", "\\$")


def opt_int(value):
    return "null" if value is None else str(int(value))


def point(p):
    return "null" if not p else f"LatLon({float(p['lat'])!r}, {float(p['lon'])!r})"


def render(data):
    out = [
        "// GENERATED FILE - DO NOT EDIT.",
        "// Source: data/spokane-courses-verified.json. Regenerate with: python3 scripts/generate-android-course-data.py",
        "// A unit test compares this file with the source JSON, so drift fails the build.",
        "package com.openscaffoldlabs.spokanegolf.core",
        "",
        "internal val GENERATED_COURSES: List<SpokaneCourse> = listOf(",
    ]
    for course in data["courses"]:
        city = course["city"]
        out.append("    SpokaneCourse(")
        out.append(f"        slug = {s(course['slug'])},")
        out.append(f"        name = {s(course['name'])},")
        out.append(f"        displayName = {s(course['displayName'])},")
        out.append(f"        par = {int(city['par'])},")
        out.append(f"        yards = {int(city['yards'])},")
        out.append(f"        address = {s(city['address'])},")
        out.append(f"        proShopPhone = {s(city['proShopPhone'])},")
        out.append("        ratings = listOf(")
        for r in city["ratings"]:
            out.append(
                f"            TeeRating({s(r['tee'])}, {s(r['gender'])}, {float(r['courseRating'])!r}, {int(r['slope'])}),"
            )
        out.append("        ),")
        out.append("        holes = listOf(")
        for h in course["holes"]:
            out.append(
                f"            HoleInfo({int(h['number'])}, {opt_int(h.get('par'))}, {opt_int(h.get('osmLineYards'))}, "
                f"{point(h.get('tee'))}, {point(h.get('green'))}, {opt_int(h.get('strokeIndex'))}),"
            )
        out.append("        ),")
        out.append("    ),")
    out.append(")")
    return "\n".join(out) + "\n"


def main():
    text = render(json.loads(SOURCE.read_text(encoding="utf-8")))
    if "--check" in sys.argv:
        if not TARGET.exists() or TARGET.read_text(encoding="utf-8") != text:
            print("GeneratedCourseData.kt is out of date; run scripts/generate-android-course-data.py", file=sys.stderr)
            return 1
        return 0
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    TARGET.write_text(text, encoding="utf-8")
    print(f"wrote {TARGET.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
