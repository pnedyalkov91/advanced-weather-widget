#!/usr/bin/env python3
"""Makes contents/scripts/countries.json.gz, read by place-cams.py to give
the user's own webcams their continent and country, as the webcam lists
have them (make_webcams.py).

The countries come from Natural Earth's 1:50m admin 0 countries (public
domain, https://www.naturalearthdata.com), in GeoJSON:

    python3 -I scripts/make_countries.py ne_50m_admin_0_countries.geojson

The file holds the widget's own outlines of Africa and of Europe's land
(make_webcams.continent) and, for each country, its English name, its box
and its polygons, rounded to 0.01 degree (about 1 km)."""
import gzip
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_webcams as m  # noqa: E402

OUT = os.path.join(HERE, "..", "contents", "scripts", "countries.json.gz")


def ring(points):
    out = []
    for x, y in points:
        p = [round(x, 2), round(y, 2)]
        if not out or out[-1] != p:
            out.append(p)
    return out if len(out) >= 4 else None


def main():
    with open(sys.argv[1], encoding="utf-8") as fh:
        data = json.load(fh)
    countries = []
    for f in data["features"]:
        g, p = f["geometry"], f["properties"]
        name = p.get("NAME_EN") or p.get("NAME") or p.get("ADMIN")
        polys = g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]]
        for poly in polys:
            rings = [r for r in (ring(r) for r in poly) if r]
            if not rings:
                continue
            xs = [x for x, _ in rings[0]]
            ys = [y for _, y in rings[0]]
            countries.append([name, [min(xs), min(ys), max(xs), max(ys)], rings])
    out = {
        "source": "Natural Earth 1:50m admin 0 countries (public domain)",
        "africa": [list(p) for p in m.AFRICA],
        "europe": [list(p) for p in m.EUROPE_LAND],
        "countries": countries,
    }
    with gzip.open(OUT + ".new", "wt", encoding="utf-8") as fh:
        json.dump(out, fh, ensure_ascii=False, separators=(",", ":"))
    os.replace(OUT + ".new", OUT)
    print("%d polygons written to %s (%d bytes)" % (len(countries), OUT, os.path.getsize(OUT)))


if __name__ == "__main__":
    main()
