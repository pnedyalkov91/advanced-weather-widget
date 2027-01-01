#!/usr/bin/env python3
"""Gives each of the user's own webcams (my-webcams.json) its continent
("ct": eu, as, af, na, sa, oc, an) and its country ("co", English name, ""
for none), as the webcam lists have them, from countries.json.gz (made by
scripts/make_countries.py from Natural Earth). The file is written again
only when something changed.

    python3 -I place-cams.py my-webcams.json
    python3 -I place-cams.py LAT LON    prints "continent|country"
"""
import gzip
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
NEAR_KM = 50


def inside(poly, lon, lat):
    hit = False
    j = len(poly) - 1
    for i in range(len(poly)):
        (xi, yi), (xj, yj) = poly[i], poly[j]
        if (yi > lat) != (yj > lat) and lon < (xj - xi) * (lat - yi) / (yj - yi) + xi:
            hit = not hit
        j = i
    return hit


def continent(d, lat, lon):
    """The same as make_webcams.continent."""
    if lat < -60:
        return "an"
    if lat > 59 and lon < -11:
        return "eu" if 63 <= lat <= 66.7 and lon >= -25 else "na"
    if lon < -25:
        if 36 <= lat <= 40.5 and lon >= -32:
            return "eu"
        if 14 <= lat <= 17.5 and lon >= -25.6:
            return "af"
        if lon < -140 and lat < 30:
            return "oc"
        if lat < 7.2 or (lon > -77.2 and lat < 12.6 and (lon < -62 or lat < 9.5)):
            return "sa"
        return "na"
    if lon >= 172 and 50 <= lat <= 56:
        return "na"
    if inside(d["africa"], lon, lat):
        return "af"
    if inside(d["europe"], lon, lat):
        return "eu"
    if (lat < 0 and lon >= 141) or (lat < -10.5 and lon >= 112) or (lon >= 144 and -30 < lat < 25):
        return "oc"
    return "as"


def country(d, lon, lat):
    """The country the place is in, else the nearest coast within NEAR_KM."""
    for name, (x0, y0, x1, y1), rings in d["countries"]:
        if x0 <= lon <= x1 and y0 <= lat <= y1 and inside(rings[0], lon, lat) \
                and not any(inside(h, lon, lat) for h in rings[1:]):
            return name
    best, found = NEAR_KM, ""
    pad = NEAR_KM / 111.0
    k = math.cos(math.radians(lat))
    for name, (x0, y0, x1, y1), rings in d["countries"]:
        if not (x0 - pad / max(k, 0.1) <= lon <= x1 + pad / max(k, 0.1) and y0 - pad <= lat <= y1 + pad):
            continue
        for x, y in rings[0]:
            dist = 111.0 * math.hypot((x - lon) * k, y - lat)
            if dist < best:
                best, found = dist, name
    return found


def load():
    with gzip.open(os.path.join(HERE, "countries.json.gz"), "rt", encoding="utf-8") as fh:
        return json.load(fh)


def main():
    if len(sys.argv) == 3:
        lat, lon = float(sys.argv[1]), float(sys.argv[2])
        d = load()
        print(continent(d, lat, lon) + "|" + country(d, lon, lat))
        return
    path = sys.argv[1]
    try:
        with open(path, encoding="utf-8") as fh:
            cams = json.load(fh)
    except (OSError, ValueError):
        return
    if not isinstance(cams, list):
        return
    d = None
    changed = False
    for cam in cams:
        if not isinstance(cam, dict):
            continue
        try:
            lon, lat = float(cam["lon"]), float(cam["lat"])
        except (KeyError, TypeError, ValueError):
            continue
        # Placed already, at this place.
        if cam.get("at") == [lon, lat] and "ct" in cam and "co" in cam:
            continue
        if d is None:
            d = load()
        cam["ct"] = continent(d, lat, lon)
        cam["co"] = country(d, lon, lat)
        cam["at"] = [lon, lat]
        changed = True
    if changed:
        with open(path + ".new", "w", encoding="utf-8") as fh:
            fh.write("[\n" + ",\n".join(json.dumps(c, ensure_ascii=False) for c in cams) + "\n]\n")
        os.replace(path + ".new", path)


if __name__ == "__main__":
    main()
