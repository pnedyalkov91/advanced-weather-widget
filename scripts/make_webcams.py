#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later

"""Make contents/ui/components/vendor/webcams.json.gz, the webcams the radar
map shows when its webcam button is on (see glue-webcams.js).

Sources, each kept to the box given (Europe by default):
- OpenStreetMap, every object with a contact:webcam tag, read from an
  Overpass API server. The data is under the Open Database License (ODbL),
  (c) OpenStreetMap contributors.
- foto-webcam.eu, the cameras of its public list (metadata.php).
- Panomax, the cameras of its public map (api.panomax.com).
- Skaping, which publishes no list: its camera pages are found from the
  client references of about.skaping.com, then from page to page (each
  camera page links to others). A page gives its camera's place and, in
  og:image, its latest picture; the map reads the page each time.
- meter.ac, a Bulgarian network of home weather stations: the ones with a
  camera, placed by the network's own map.
- The cameras of webcams_fixed.json, next to this script: sites with no list
  to read (airport-bg.com, bulgaria-hotels.com), placed by hand.
- Road cameras of national open data: Digitraffic (Finland), Vegagerdin
  (Iceland), DGT (Spain), TfL JamCams (London), eismoinfo.lt (Lithuania).
- More road cameras: promet.si (Slovenia, DARS and DRSI, read from the
  vector tile its map asks for) and utinform.hu (Hungary).
- Vision-Environnement: the list its home page carries, kept to the
  pictures it hosts itself; the Roundshot cameras of that list give
  Roundshot's place for each of them (Roundshot publishes no list).
- Road cameras of open data outside Europe: DriveBC (British Columbia,
  the BC HighwayCams list of DataBC), Caltrans (California, its CWWP2
  data) and the Transport Department of Hong Kong (DATA.GOV.HK).
- More European open data, regions and cities: CITA (Luxembourg), the
  canton of Geneva, Open Data Euskadi (Basque Country), MeteoGalicia
  (Galicia), Calle 30 (Madrid), Malaga, Vigo and Grand Lyon.
- WhatsUpCams: its camera pages, from its sitemaps; a page gives the
  camera's place (its map link) and its latest snapshot.
- Windy.com: its map tiles give each camera's place, its camera details the
  name and the site the camera comes from. A Windy camera is left out when it
  comes from one of the sources above or one of them is within 150 m.
A camera of these sites also tagged in OpenStreetMap is kept once, as
the site's own.

Kept: the webcams whose address is a picture (JPEG, PNG, WebP) or an MJPEG
stream, that answer now with a picture, and whose picture is not older than
--max-age days when the server says when it changed. Web pages and YouTube
links are left out: the map could only open them in the browser.

Output, gzipped JSON:
  { "v": 1, "date": "YYYY-MM-DD",
    "c": [[lon, lat, "name", "url", kind, elevation, "page", source, direction, continent, country, video], ...] }
lon and lat rounded to 1e-4 degree, kind 0 for a picture, 1 for an MJPEG
stream, elevation in metres or null, page the camera's web page or null,
kind 2 for a page the map reads for its latest picture (Skaping),
continent eu, as, af, na, sa, oc or an (Antarctica), from the camera's place,
source 0 for OpenStreetMap, 1 for foto-webcam.eu, 2 for Panomax, 3 for Skaping,
4 for meter.ac, 5 for airport-bg.com, 6 for bulgaria-hotels.com,
7 for Digitraffic, 8 for Vegagerdin, 9 for DGT, 10 for TfL, 11 for
eismoinfo.lt, 12 for Windy.com, 13 for promet.si, 14 for utinform.hu,
15 for Vision-Environnement, 16 for Roundshot, 17 for WhatsUpCams,
18 for DriveBC, 19 for Caltrans, 20 for the Transport Department of Hong Kong,
21 for CITA, 22 for Geneva, 23 for Open Data Euskadi, 24 for MeteoGalicia,
25 for Calle 30, 26 for Malaga, 27 for Vigo, 28 for Grand Lyon,
direction where the camera looks, in degrees clockwise from north, or null
(given by OpenStreetMap's camera:direction, foto-webcam.eu, Vegagerdin's
descriptions, DriveBC and Windy's names).

Without --all-sources the box is the whole world, and only the open sources
are read and kept.

usage: make_webcams.py <out.json.gz> [--bbox S,W,N,E] [--overpass URL]
                       [--input overpass.json] [--no-foto-webcam]
                       [--no-panomax] [--no-skaping] [--no-meter-ac]
                       [--fixed FILE] [--no-roads] [--no-vision]
                       [--no-whatsupcams] [--no-windy]
                       [--max-age DAYS]
                       [--workers N]
"""
import argparse
import concurrent.futures
import datetime
import email.utils
import gzip
import html as htmllib
import json
import math
import os
import re
import time
import sys
import urllib.parse
import urllib.request

EUROPE = (34.0, -25.0, 72.0, 45.0)
WORLD = (-90.0, -180.0, 90.0, 180.0)
OVERPASS = "https://overpass-api.de/api/interpreter"
FOTO_WEBCAM = "https://www.foto-webcam.eu/webcam/include/metadata.php"
PANOMAX = "https://api.panomax.com/1.0/maps/panomaxweb"
SKAPING_SITEMAP = "https://about.skaping.com/page-sitemap.xml"
SKAPING_LINK_RE = re.compile(r"https?:\\?/\\?/www\.skaping\.com\\?/([a-z0-9_-]+\\?/[a-z0-9_-]+(?:\\?/[a-z0-9_-]+)?)", re.I)
SKAPING_SKIP_RE = re.compile(r"^(img|css|js|player|about|fonts|assets|static|api)/", re.I)
SKAPING_MAX_PAGES = 4000
METER_AC = "https://meter.ac/gs/nodes/html/"
FIXED = os.path.join(os.path.dirname(os.path.abspath(__file__)), "webcams_fixed.json")
DIGITRAFFIC = "https://tie.digitraffic.fi/api/weathercam/v1/stations"
VEGAGERDIN = "https://gagnaveita.vegagerdin.is/api/vefmyndavelar2014_1"
DGT = "https://nap.dgt.es/datex2/v3/dgt/DevicePublication/camaras_datex2_v36.xml"
TFL = "https://api.tfl.gov.uk/Place/Type/JamCam"
EISMOINFO = "https://eismoinfo.lt/eismoinfo-backend/camera-info-table"
WINDY_TILE = "https://node.windy.com/webcams/v2.0/pois/tiles/%d/%d/%d"
WINDY_DETAIL = "https://node.windy.com/webcams/v1.0/detail/%s"
WINDY_IMAGE = "https://imgproxy.windy.com/_/normal/plain/current/%s/original.jpg"
PROMET = "https://www.promet.si/dc/agg"
UTINFORM = "https://www.utinform.hu/api/public/webcam/all"
UTINFORM_IMAGE = "https://cdnuiwebcams.utinform.hu/webcamimages/%s_%s.jpg"
VISION = "https://www.vision-environnement.com/"
VISION_PAGE = "https://www.vision-environnement.com/livecams/webcam.php?webcam=%s"
VISION_OWN_RE = re.compile(r"^https://(www|s1)\.vision-environnement\.com/live/", re.I)
ROUNDSHOT_RE = re.compile(r"^https://backend\.roundshot\.com/cams/(\d+)/", re.I)
WHATSUPCAMS_SITEMAP = "https://www.whatsupcams.com/en/webcams-sitemap%d.xml"
WHATSUPCAMS_MAX_PAGES = 6000
DRIVEBC = ("https://catalogue.data.gov.bc.ca/dataset/6b39a910-6c77-476f-ac96-7b4f18849b1c/resource/"
           "a9d52d85-8402-4ce7-b2ac-a2779837c48a/download/webcams.csv")
CALTRANS = "https://cwwp2.dot.ca.gov/data/d%d/cctv/cctvStatusD%02d.json"
HONG_KONG = "https://static.data.gov.hk/td/traffic-snapshot-images/code/Traffic_Camera_Locations_En.xml"
CITA = "https://www.cita.lu/kml/cameras.kml"
CITA_IMAGE = "https://www.cita.lu/info_trafic/cameras/images/cccam_%s.jpg"
GENEVA = ("https://vector.sitg.ge.ch/arcgis/rest/services/INFOMOB_CAMERA/MapServer/0/query"
          "?where=1%3D1&outFields=*&outSR=4326&f=json")
EUSKADI = "https://api.euskadi.eus/traffic/v1.0/cameras?_page=%d"
METEOGALICIA = "https://servizos.meteogalicia.gal/mgrss/observacion/jsonCamaras.action"
CALLE30 = "https://mc30.es/xml-data/camaras.xml"
MALAGA = "https://datosabiertos.malaga.eu/recursos/transporte/trafico/da_camarasTrafico-4326.geojson"
VIGO = "https://datos.vigo.org/data/trafico/camaras-trafico.json"
GRAND_LYON = "https://www.data.gouv.fr/api/1/datasets/r/cdef209f-9029-4737-b33c-2c9ae9d6c129"
OSM, FOTO, PANO, SKAPING, METER = 0, 1, 2, 3, 4
FINTRAFFIC, ICELAND, SPAIN, LONDON, LITHUANIA, WINDY = 7, 8, 9, 10, 11, 12
SLOVENIA, HUNGARY, VISION_ENV, ROUNDSHOT, WHATSUPCAMS = 13, 14, 15, 16, 17
BRITISH_COLUMBIA, CALIFORNIA, HONG_KONG_TD = 18, 19, 20
LUXEMBOURG, GENEVA_SITG, BASQUE, GALICIA, MADRID_M30, MALAGA_CITY, VIGO_CITY, LYON = 21, 22, 23, 24, 25, 26, 27, 28
SOURCES = 29
# The sources whose terms let the widget show their cameras (see
# contents/ui/components/vendor/README.md). The others go only into a list
# made for oneself (--all-sources), added in the widget's settings.
OPEN_SOURCES = {OSM, FINTRAFFIC, SPAIN, LONDON, SLOVENIA, BRITISH_COLUMBIA, CALIFORNIA, HONG_KONG_TD,
                LUXEMBOURG, GENEVA_SITG, BASQUE, GALICIA, MADRID_M30, MALAGA_CITY, VIGO_CITY, LYON}
# Picture servers of the platforms left out: an OpenStreetMap camera served
# by one of them is left out too.
CLOSED_HOST_RE = re.compile(r"(^|\.)(foto-webcam\.eu|megacam\.at|panomax\.com|skaping\.com|meter\.ac|airport-bg\.com"
                            r"|bulgaria-hotels\.com|vegagerdin\.is|eismoinfo\.lt|utinform\.hu|vision-environnement\.com"
                            r"|roundshot\.com|whatsupcams\.com|windy\.com)$")


def open_only(cams):
    """The cameras of the open sources, without those served by a platform
    left out."""
    def host(url):
        return (urllib.parse.urlsplit(url or "").hostname or "").lower()
    return [c for c in cams if c["src"] in OPEN_SOURCES
            and not CLOSED_HOST_RE.search(host(c["url"])) and not CLOSED_HOST_RE.search(host(c.get("page")))]
# Windy cameras whose page is one of these sites are listed from the site.
WINDY_KNOWN_RE = re.compile(r"(^|\.)(foto-webcam\.eu|panomax\.com|skaping\.com|meter\.ac|airport-bg\.com|"
                            r"bulgaria-hotels\.com|vegagerdin\.is|digitraffic\.fi|dgt\.es|tfl\.gov\.uk|eismoinfo\.lt|liikennevirasto\.fi|londontraffic\.org|"
                            r"promet\.si|utinform\.hu|vision-environnement\.com|roundshot\.com|whatsupcams\.com|drivebc\.ca|"
                            r"dot\.ca\.gov|data\.one\.gov\.hk)$", re.I)
# Panomax cameras on cruise ships: where they are changes, the list's does not.
CRUISE_RE = re.compile(r"^(viking |msc |aida|mein schiff|costa |hurtigruten|havila|ponant|celebrity |norwegian )", re.I)
UA = "advanced-weather-widget-webcams/1.0"
IMAGE_RE = re.compile(r"\.(jpe?g|png|webp)$", re.I)
MJPEG_RE = re.compile(r"mjpg|mjpeg|video\.cgi|faststream", re.I)


COMPASS = {"n": 0, "nne": 22.5, "ne": 45, "ene": 67.5, "e": 90, "ese": 112.5, "se": 135, "sse": 157.5,
           "s": 180, "ssw": 202.5, "sw": 225, "wsw": 247.5, "w": 270, "wnw": 292.5, "nw": 315, "nnw": 337.5}
WORDS_RE = re.compile(r"^(north|south)?-?(east|west)?$", re.I)
ICELANDIC = {"norðurs": 0, "norðausturs": 45, "austurs": 90, "suðausturs": 135, "suðurs": 180,
             "suðvesturs": 225, "vesturs": 270, "norðvesturs": 315}


def bearing(text):
    """A direction in whole degrees from a number, a compass point (NE, NNW)
    or English words (North-east), or None."""
    if isinstance(text, (int, float)) and not isinstance(text, bool):
        return int(round(text)) % 360 if math.isfinite(text) else None
    t = str(text or "").strip().lower()
    if re.match(r"^\d+(\.\d+)?$", t):
        v = float(t)
        return int(round(v)) % 360 if v <= 360 else None
    if t in COMPASS:
        return int(round(COMPASS[t]))
    m = WORDS_RE.match(t)
    if m and (m.group(1) or m.group(2)):
        word = (m.group(1) or "")[:1] + (m.group(2) or "")[:1]
        return int(round(COMPASS[word]))
    return None


def kind_of(url):
    """0 for a picture, 1 for an MJPEG stream, None for anything else."""
    path = urllib.parse.urlsplit(url).path
    if IMAGE_RE.search(path):
        return 0
    if MJPEG_RE.search(url):
        return 1
    return None


def fetch_overpass(server, bbox):
    query = '[out:json][timeout:300];nwr["contact:webcam"](%s,%s,%s,%s);out center tags;' % bbox
    req = urllib.request.Request(server, data=urllib.parse.urlencode({"data": query}).encode(),
                                 headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=360) as r:
        return json.load(r)


def get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept-Encoding": "gzip"})
    with urllib.request.urlopen(req, timeout=120) as r:
        body = r.read()
        if r.headers.get("Content-Encoding") == "gzip" or body[:2] == b"\x1f\x8b":
            body = gzip.decompress(body)
    return json.loads(body)


def in_box(bbox, lat, lon):
    s, w, n, e = bbox
    return lat is not None and lon is not None and s <= lat <= n and w <= lon <= e


def site_key(url):
    """("foto", id) or ("pano", id) for a picture of these sites, else None:
    what tells the same camera listed twice."""
    m = re.search(r"foto-webcam\.eu/webcam/([^/]+)/", url)
    if m:
        return ("foto", m.group(1).lower())
    m = re.search(r"panodata\d*\.panomax\.com/cams/(\d+)/", url)
    if m:
        return ("pano", m.group(1))
    return None


def foto_webcam_cams(data, bbox):
    """The cameras of foto-webcam.eu's list, its hidden and offline ones left out."""
    for c in data.get("cams", []):
        if c.get("hidden") or c.get("offline"):
            continue
        lat, lon, link = c.get("latitude"), c.get("longitude"), c.get("link") or ""
        if link.startswith("http://"):
            link = "https://" + link[7:]
        if not in_box(bbox, lat, lon) or not link.startswith("https://"):
            continue
        if not link.endswith("/"):
            link += "/"
        ele = c.get("elevation")
        yield {"lon": lon, "lat": lat, "name": (c.get("name") or "").strip()[:80],
               "url": link + "current/1200.jpg", "kind": 0,
               "ele": round(ele) if isinstance(ele, (int, float)) else None,
               "page": link, "src": FOTO, "dir": bearing(c.get("direction"))}


def panomax_cams(data, bbox):
    """The cameras of Panomax's map: a 1200x630 view of the latest panorama."""
    for inst in (data.get("instances") or {}).values():
        cam = inst.get("cam") or {}
        lat, lon = cam.get("latitude"), cam.get("longitude")
        if not in_box(bbox, lat, lon) or not cam.get("id") or not inst.get("id"):
            continue
        if CRUISE_RE.match(inst.get("name") or ""):
            continue
        yield {"lon": lon, "lat": lat, "name": (inst.get("name") or cam.get("name") or "").strip()[:80],
               "url": "https://panodata.panomax.com/cams/%d/preview_og.jpg" % int(cam["id"]), "kind": 0,
               "ele": None, "page": "https://www.panomax.com/%d" % int(inst["id"]), "src": PANO}


def get_text(url, timeout=20):
    """The page's final address and text, or (url, "") when it does not answer."""
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (" + UA + ")"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.geturl(), r.read().decode("utf-8", "replace")
    except Exception:
        return url, ""


def skaping_links(html):
    """The Skaping camera pages a page links to."""
    out = set()
    for m in SKAPING_LINK_RE.findall(html):
        path = m.replace("\\/", "/").strip("/")
        if not SKAPING_SKIP_RE.match(path):
            out.add("https://www.skaping.com/" + path)
    return out


def skaping_camera(url, html):
    """The camera of a Skaping page, or None: its place, name and the folder
    of its pictures (what tells the same camera under two addresses)."""
    s = html.replace("\\/", "/")
    place = re.search(r'"camera":\{.*?"longitude":"?(-?[\d.]+)"?.*?"latitude":"?(-?[\d.]+)"?', s, re.S)
    og = re.search(r'property=["\']og:image["\']\s+content=["\'](https://skaping\.s3[^"\']+)', s)
    if not place or not og:
        return None
    pic = re.search(r"\.net/(.+?)/(\d{4})/(\d\d)/(\d\d)/", og.group(1))
    if not pic:
        return None
    title = re.search(r'property=["\']og:title["\']\s+content=["\']([^"\']*)', s)
    name = re.sub(r"^\s*Webcam\s*-\s*", "", title.group(1) if title else "").strip()
    return {"lon": float(place.group(1)), "lat": float(place.group(2)), "name": re.sub(r"\s+", " ", name)[:80],
            "url": url.rstrip("/"), "kind": 2, "ele": None, "page": url.rstrip("/"), "src": SKAPING,
            "folder": pic.group(1), "day": datetime.date(*map(int, pic.group(2, 3, 4)))}


def skaping_cams(bbox, max_age, workers):
    """Skaping's cameras with a picture of the last max_age days, found from
    its references then from page to page."""
    _, sitemap = get_text(SKAPING_SITEMAP)
    refs = [u for u in re.findall(r"<loc>([^<]+)", sitemap) if "references" in u]
    seen, todo, cams = set(), [], {}
    with concurrent.futures.ThreadPoolExecutor(min(workers, 12)) as pool:
        for _, html in pool.map(get_text, refs):
            for link in skaping_links(html):
                if link not in seen:
                    seen.add(link)
                    todo.append(link)
        while todo:
            batch, todo = todo, []
            for (final, html), asked in zip(pool.map(get_text, batch), batch):
                if not html:
                    continue
                cam = skaping_camera(asked, html)
                if cam and cam["folder"] not in cams:
                    cams[cam["folder"]] = cam
                for link in skaping_links(html):
                    if link not in seen and len(seen) < SKAPING_MAX_PAGES:
                        seen.add(link)
                        todo.append(link)
    today = datetime.date.today()
    for cam in cams.values():
        if in_box(bbox, cam["lat"], cam["lon"]) and (max_age <= 0 or (today - cam.pop("day")).days <= max_age):
            cam.pop("folder")
            yield cam


def meter_ac_cams(map_html, table_html, bbox):
    """The stations of meter.ac that have a camera: their place from the map
    page, their camera and height from the table page."""
    where = {}
    for lat, lon, name in re.findall(r"lat:(-?[\d.]+),lon:(-?[\d.]+),name:'([^']*)'", map_html):
        m = re.search(r">(N\d+) ([^<]+)<", name)
        if m:
            where[m.group(1)] = (float(lat), float(lon), m.group(2))
    for row in re.findall(r"<tr.*?</tr>", table_html, re.S):
        node = re.search(r"/gs/nodes/(N\d+)/", row)
        # &#128247; is the camera sign of the table.
        if not node or "&#128247;" not in row or node.group(1) not in where:
            continue
        lat, lon, name = where[node.group(1)]
        if not in_box(bbox, lat, lon):
            continue
        text = re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", row))
        ele = re.search(r"&#x2652; (-?[\d.]+)", text)
        base = "https://meter.ac/gs/nodes/%s/" % node.group(1)
        yield {"lon": lon, "lat": lat, "name": htmllib.unescape(name).replace("_", " ").strip()[:80],
               "url": base + "snap.jpg", "kind": 0, "ele": round(float(ele.group(1))) if ele else None,
               "page": base + "gauge.html", "src": METER}


def fixed_cams(path, bbox):
    """The cameras placed by hand in path, the bad ones left out."""
    with open(path, encoding="utf-8") as fh:
        rows = json.load(fh)
    for c in rows:
        try:
            cam = {"lon": float(c["lon"]), "lat": float(c["lat"]), "name": str(c.get("name") or "")[:80],
                   "url": str(c["url"]), "kind": int(c.get("kind", 0)), "ele": c.get("ele"),
                   "page": c.get("page"), "src": int(c["src"])}
        except (KeyError, TypeError, ValueError):
            print("left out of %s: %r" % (path, c), file=sys.stderr)
            continue
        if in_box(bbox, cam["lat"], cam["lon"]) and cam["url"].startswith("https://") \
                and cam["kind"] in (0, 1, 2) and 0 < cam["src"] < SOURCES:
            yield cam


def digitraffic_cams(data, bbox):
    """Finland's road weather cameras, one per view (preset) in collection."""
    for f in data.get("features", []):
        p = f.get("properties") or {}
        lon, lat = (f.get("geometry") or {}).get("coordinates", [None, None])[:2]
        if p.get("collectionStatus") != "GATHERING" or not in_box(bbox, lat, lon):
            continue
        name = re.sub(r"^(vt|kt|st|mt)\d+_", "", p.get("name") or "").replace("_", " ").strip()
        presets = [x["id"] for x in p.get("presets") or [] if x.get("inCollection") and x.get("id")]
        for n, pid in enumerate(presets):
            yield {"lon": lon, "lat": lat, "name": (name + (" %d" % (n + 1) if len(presets) > 1 else ""))[:80],
                   "url": "https://weathercam.digitraffic.fi/%s.jpg" % pid, "kind": 0, "ele": None,
                   "page": None, "src": FINTRAFFIC}


def vegagerdin_cams(data, bbox):
    """Iceland's road cameras."""
    for c in data:
        lat, lon, url = c.get("Breidd"), c.get("Lengd"), c.get("Slod") or ""
        if not in_box(bbox, lat, lon) or not url.startswith("https://"):
            continue
        name = c.get("Skyring") or c.get("Myndavel") or ""
        towards = re.search(r"\btil\s+(\w+)", c.get("Skyring") or "")
        yield {"lon": lon, "lat": lat, "name": name.strip()[:80], "url": url, "kind": 0, "ele": None,
               "page": None, "src": ICELAND, "dir": ICELANDIC.get(towards.group(1).lower()) if towards else None}


def dgt_cams(xml, bbox):
    """Spain's road cameras (DGT), from its DATEX II device publication."""
    for dev in re.findall(r"<ns2:device\b.*?</ns2:device>", xml, re.S):
        if "<ns2:typeOfDevice>camera<" not in dev:
            continue
        lat = re.search(r"<loc:latitude>(-?[\d.]+)<", dev)
        lon = re.search(r"<loc:longitude>(-?[\d.]+)<", dev)
        url = re.search(r"<fse:deviceUrl>(https://[^<]+)<", dev)
        if not (lat and lon and url) or not in_box(bbox, float(lat.group(1)), float(lon.group(1))):
            continue
        road = re.search(r"<loc:roadName>([^<]+)<", dev)
        km = re.search(r"<lse:kilometerPoint>([^<]+)<", dev)
        name = (road.group(1) if road else "") + (" km " + km.group(1) if km else "")
        yield {"lon": float(lon.group(1)), "lat": float(lat.group(1)), "name": htmllib.unescape(name).strip()[:80],
               "url": htmllib.unescape(url.group(1)), "kind": 0, "ele": None, "page": None, "src": SPAIN}


def tfl_cams(data, bbox):
    """London's JamCams, the available ones."""
    for c in data:
        props = {a.get("key"): a.get("value") for a in c.get("additionalProperties") or []}
        url = props.get("imageUrl") or ""
        if props.get("available") != "true" or not url.startswith("https://") or not in_box(bbox, c.get("lat"), c.get("lon")):
            continue
        video = props.get("videoUrl") or ""
        yield {"lon": c["lon"], "lat": c["lat"], "name": (c.get("commonName") or "").strip()[:80], "url": url,
               "kind": 0, "ele": None, "page": None, "src": LONDON,
               "video": video if video.startswith("https://") else None}


def drivebc_cams(text, bbox):
    """British Columbia's highway cameras, from the BC HighwayCams list of
    DataBC (Open Government Licence - British Columbia)."""
    import csv
    import io
    for row in csv.DictReader(io.StringIO(text.lstrip("\ufeff"))):
        try:
            lat, lon = float(row["latitude"]), float(row["longitude"])
        except (KeyError, ValueError):
            continue
        url = row.get("links_imageURL") or ""
        if not url.startswith("https://") or not in_box(bbox, lat, lon):
            continue
        try:
            ele = round(float(row.get("elevation") or ""))
        except ValueError:
            ele = None
        page = row.get("links_camDetailsPage") or ""
        yield {"lon": lon, "lat": lat, "name": (row.get("camName") or "").strip()[:80], "url": url, "kind": 0,
               "ele": ele, "page": page if page.startswith("https://") else None, "src": BRITISH_COLUMBIA,
               "dir": bearing(row.get("orientation"))}


def caltrans_cams(districts, bbox):
    """California's highway cameras in service, from the CWWP2 data of its
    twelve districts."""
    for data in districts:
        for item in data.get("data") or []:
            c = item.get("cctv") or {}
            if c.get("inService") != "true":
                continue
            loc = c.get("location") or {}
            try:
                lat, lon = float(loc["latitude"]), float(loc["longitude"])
            except (KeyError, TypeError, ValueError):
                continue
            url = ((c.get("imageData") or {}).get("static") or {}).get("currentImageURL") or ""
            if not url.startswith("https://") or not in_box(bbox, lat, lon):
                continue
            video = (c.get("imageData") or {}).get("streamingVideoURL") or ""
            try:
                ele = round(float(loc.get("elevation") or ""))
            except ValueError:
                ele = None
            yield {"lon": lon, "lat": lat, "name": (loc.get("locationName") or "").strip()[:80], "url": url,
                   "kind": 0, "ele": ele, "page": None, "src": CALIFORNIA,
                   "video": video if video.startswith("https://") else None}


def caltrans_fetch():
    """The CWWP2 camera lists of the districts that answer."""
    out = []
    for d in range(1, 13):
        try:
            out.append(get_json(CALTRANS % (d, d)))
        except Exception as err:
            print("Caltrans district %d left out: %s" % (d, err), file=sys.stderr)
    return out


def hong_kong_cams(text, bbox):
    """The traffic cameras of the Transport Department of Hong Kong, from
    DATA.GOV.HK."""
    import xml.etree.ElementTree as ET
    for img in ET.fromstring(text).iter("image"):
        try:
            lat, lon = float(img.findtext("latitude")), float(img.findtext("longitude"))
        except (TypeError, ValueError):
            continue
        url = (img.findtext("url") or "").strip()
        if not url.startswith("https://") or not in_box(bbox, lat, lon):
            continue
        name = re.sub(r"\s*\[[A-Z0-9]+\]$", "", (img.findtext("description") or "").strip())
        yield {"lon": lon, "lat": lat, "name": name[:80], "url": url, "kind": 0, "ele": None, "page": None,
               "src": HONG_KONG_TD}


def placed(src, bbox, lat, lon, name, url, ele=None, direction=None):
    """A picture camera of a source, or None when its place or its address
    is missing or out of the box."""
    try:
        lat, lon = float(lat), float(lon)
    except (TypeError, ValueError):
        return None
    if not in_box(bbox, lat, lon) or not re.match(r"https?://", url or ""):
        return None
    return {"lon": lon, "lat": lat, "name": (name or "").strip()[:80], "url": url, "kind": 0, "ele": ele,
            "page": None, "src": src, "dir": direction}


def cita_cams(kml, bbox):
    """Luxembourg's motorway cameras (CITA, CC0)."""
    for mark in re.findall(r"<Placemark\b.*?</Placemark>", kml, re.S):
        num = re.search(r"/webcam/map/(\d+)", mark)
        place = re.search(r"<coordinates>\s*(-?[\d.]+),(-?[\d.]+)", mark)
        name = re.search(r"<name>([^<]+)<", mark)
        if num and place:
            yield placed(LUXEMBOURG, bbox, place.group(2), place.group(1),
                         htmllib.unescape(name.group(1)) if name else "", CITA_IMAGE % num.group(1))


def geneva_cams(data, bbox):
    """The motorway cameras of the canton of Geneva (SITG)."""
    for f in data.get("features") or []:
        at, geo = f.get("attributes") or {}, f.get("geometry") or {}
        yield placed(GENEVA_SITG, bbox, geo.get("y"), geo.get("x"), at.get("NOM"), at.get("IMAGE_ALLER"))


def utm30_to_wgs84(x, y):
    """UTM zone 30 north on GRS80 (EPSG:25830) to latitude and longitude."""
    a, f, k0, lon0, e0 = 6378137.0, 1 / 298.257222101, 0.9996, math.radians(-3.0), 500000.0
    e2 = f * (2 - f)
    ep2 = e2 / (1 - e2)
    mu = y / k0 / (a * (1 - e2 / 4 - 3 * e2 ** 2 / 64 - 5 * e2 ** 3 / 256))
    e1 = (1 - math.sqrt(1 - e2)) / (1 + math.sqrt(1 - e2))
    p = (mu + (3 * e1 / 2 - 27 * e1 ** 3 / 32) * math.sin(2 * mu) + (21 * e1 ** 2 / 16 - 55 * e1 ** 4 / 32) * math.sin(4 * mu)
         + (151 * e1 ** 3 / 96) * math.sin(6 * mu))
    c, t = ep2 * math.cos(p) ** 2, math.tan(p) ** 2
    n = a / math.sqrt(1 - e2 * math.sin(p) ** 2)
    r = a * (1 - e2) / (1 - e2 * math.sin(p) ** 2) ** 1.5
    d = (x - e0) / (n * k0)
    lat = p - (n * math.tan(p) / r) * (d ** 2 / 2 - (5 + 3 * t + 10 * c - 4 * c ** 2 - 9 * ep2) * d ** 4 / 24)
    lon = lon0 + (d - (1 + 2 * t + c) * d ** 3 / 6) / math.cos(p)
    return math.degrees(lat), math.degrees(lon)


def euskadi_fetch():
    """Every page of Open Data Euskadi's traffic cameras."""
    out, page, pages = [], 1, 1
    while page <= pages:
        data = get_json(EUSKADI % page)
        out += data.get("cameras") or []
        pages = data.get("totalPages") or 1
        page += 1
    return out


def euskadi_cams(cams, bbox):
    """The Basque Country's traffic cameras: some places are in degrees,
    the others in UTM."""
    for c in cams:
        try:
            lat, lon = float(c["latitude"]), float(c["longitude"])
        except (KeyError, ValueError):
            continue
        if lat > 90:
            lat, lon = utm30_to_wgs84(lon, lat)
        name = c.get("cameraName") or c.get("road") or ""
        yield placed(BASQUE, bbox, lat, lon, name, c.get("urlImage"))


def meteogalicia_cams(data, bbox):
    """MeteoGalicia's weather cameras."""
    for c in data.get("listaCamaras") or []:
        yield placed(GALICIA, bbox, c.get("lat"), c.get("lon"), c.get("nomeCamara"), c.get("imaxeCamara"))


def calle30_cams(xml, bbox):
    """The cameras of Madrid's M-30 ring road (Calle 30)."""
    import xml.etree.ElementTree as ET
    for c in ET.fromstring(xml.lstrip("\ufeff").encode()).iter("Camara"):
        url = (c.findtext("URL") or "").strip()
        if "/M30-PK" in url:
            continue  # out of service: the same "no picture" notice for all
        yield placed(MADRID_M30, bbox, c.findtext("Posicion/Latitud"), c.findtext("Posicion/Longitud"),
                     "M-30 " + (c.findtext("Nombre") or ""), "http://" + url if url else "")


def malaga_cams(data, bbox):
    """Malaga's traffic cameras."""
    for f in data.get("features") or []:
        at, at_place = f.get("properties") or {}, (f.get("geometry") or {}).get("coordinates") or [None, None]
        yield placed(MALAGA_CITY, bbox, at_place[1], at_place[0], at.get("NOMBRE"), at.get("URLIMAGEN"))


def vigo_cams(data, bbox):
    """Vigo's traffic cameras."""
    for c in data:
        yield placed(VIGO_CITY, bbox, c.get("lat"), c.get("lon"), c.get("nombre"), c.get("url"))


def lyon_cams(text, bbox):
    """The road cameras of Grand Lyon (CRITER)."""
    import csv
    import io
    for row in csv.DictReader(io.StringIO(text.lstrip("\ufeff"))):
        place = re.search(r"POINT \((-?[\d.]+) (-?[\d.]+)\)", row.get("the_geom") or "")
        if place:
            yield placed(LYON, bbox, place.group(2), place.group(1), row.get("libellelong") or row.get("nom"), row.get("url"))


def without_osm_doubles(osm, sites, metres=100):
    """The OpenStreetMap cameras, without those a site lists too: the same
    picture, or one closer than metres on the open data's side."""
    urls = {url_key(c["url"]) for c in sites}
    grid = {}
    for c in sites:
        grid.setdefault((int(math.floor(c["lat"] * 100)), int(math.floor(c["lon"] * 100))), []).append((c["lat"], c["lon"]))
    return [c for c in osm if url_key(c["url"]) not in urls and not near_any(c, grid, metres)]


def url_key(url):
    """An address without what differs from one copy to another."""
    return re.sub(r"^https?://(www\.)?", "", url.strip()).rstrip("?&#/").lower()


# The continent of a place, for the settings' groups of sources. Coarse on
# purpose: the edges between continents are drawn through seas, and the
# few land borders (Urals, Caucasus, Suez, Panama) by hand.
# The west side takes in Cape Verde and the western Canary Islands (La Palma,
# El Hierro), Madeira staying out.
AFRICA = [(-20.0, -40.0), (-20.0, 13.5), (-25.6, 13.5), (-25.6, 17.5), (-20.0, 17.5), (-20.0, 26.5), (-18.5, 29.5),
          (-15.5, 30.2), (-10.5, 33.5), (-6.2, 35.95), (-5.25, 35.95), (-2.0, 35.4),
          (0.0, 36.0), (3.0, 37.0), (8.6, 37.4), (9.9, 37.6), (11.2, 37.2), (11.6, 36.3), (12.0, 35.0), (14.0, 34.5),
          (20.0, 33.8), (24.5, 33.5), (29.0, 32.0), (32.3, 31.6), (32.35, 31.3), (32.55, 29.95), (33.8, 27.8),
          (36.5, 22.5), (39.5, 17.0), (43.3, 12.6), (52.5, 12.5), (60.0, 0.0), (63.0, -20.0), (60.0, -40.0)]
EUROPE_LAND = [(-25.0, 31.0), (-25.0, 82.0), (70.0, 82.0), (69.0, 70.0), (66.0, 68.0), (60.0, 64.0), (59.5, 60.0),
               (59.5, 55.0), (58.5, 51.5), (55.0, 51.0), (51.4, 51.2), (51.9, 47.1), (49.0, 46.5), (47.5, 45.5),
               (48.6, 41.8), (46.5, 41.9), (44.5, 42.7), (42.0, 43.2), (40.0, 43.4), (39.0, 43.3), (34.0, 43.2),
               (29.5, 42.0), (28.0, 41.98), (29.05, 41.3), (29.05, 41.0), (27.5, 40.4), (26.4, 40.2), (26.65, 39.5),
               (26.25, 38.4), (26.9, 37.6), (27.3, 36.9),
               (27.6, 36.75), (28.15, 36.55), (28.4, 36.45), (28.5, 35.5), (28.0, 34.0)]


def inside(poly, lon, lat):
    """Whether (lon, lat) is inside the polygon [(lon, lat), ...]."""
    hit = False
    j = len(poly) - 1
    for i in range(len(poly)):
        (xi, yi), (xj, yj) = poly[i], poly[j]
        if (yi > lat) != (yj > lat) and lon < (xj - xi) * (lat - yi) / (yj - yi) + xi:
            hit = not hit
        j = i
    return hit


def continent(lat, lon):
    """eu, as, af, na, sa, oc or an for a place."""
    if lat < -60:
        return "an"
    if lat > 59 and lon < -11:
        # Iceland, or Greenland (North America).
        return "eu" if 63 <= lat <= 66.7 and lon >= -25 else "na"
    if lon < -25:
        if 36 <= lat <= 40.5 and lon >= -32:
            return "eu"  # the Azores
        if 14 <= lat <= 17.5 and lon >= -25.6:
            return "af"  # Santo Antão, Cape Verde
        if lon < -140 and lat < 30:
            return "oc"  # Hawaii and Polynesia
        if lat < 7.2 or (lon > -77.2 and lat < 12.6 and (lon < -62 or lat < 9.5)):
            return "sa"
        return "na"
    if lon >= 172 and 50 <= lat <= 56:
        return "na"  # the western Aleutians
    if inside(AFRICA, lon, lat):
        return "af"
    if inside(EUROPE_LAND, lon, lat):
        return "eu"
    if (lat < 0 and lon >= 141) or (lat < -10.5 and lon >= 112) or (lon >= 144 and -30 < lat < 25):
        return "oc"
    return "as"


def lks94_to_wgs84(x, y):
    """Lithuania's LKS94 grid (EPSG:3346, transverse Mercator on GRS80) to
    latitude and longitude in degrees; x is the easting, y the northing."""
    a, f, k0, lon0, e0 = 6378137.0, 1 / 298.257222101, 0.9998, math.radians(24.0), 500000.0
    e2 = f * (2 - f)
    ep2 = e2 / (1 - e2)
    m = y / k0
    mu = m / (a * (1 - e2 / 4 - 3 * e2 ** 2 / 64 - 5 * e2 ** 3 / 256))
    e1 = (1 - math.sqrt(1 - e2)) / (1 + math.sqrt(1 - e2))
    p1 = (mu + (3 * e1 / 2 - 27 * e1 ** 3 / 32) * math.sin(2 * mu) + (21 * e1 ** 2 / 16 - 55 * e1 ** 4 / 32) * math.sin(4 * mu)
          + (151 * e1 ** 3 / 96) * math.sin(6 * mu) + (1097 * e1 ** 4 / 512) * math.sin(8 * mu))
    c1 = ep2 * math.cos(p1) ** 2
    t1 = math.tan(p1) ** 2
    n1 = a / math.sqrt(1 - e2 * math.sin(p1) ** 2)
    r1 = a * (1 - e2) / (1 - e2 * math.sin(p1) ** 2) ** 1.5
    d = (x - e0) / (n1 * k0)
    lat = p1 - (n1 * math.tan(p1) / r1) * (d ** 2 / 2 - (5 + 3 * t1 + 10 * c1 - 4 * c1 ** 2 - 9 * ep2) * d ** 4 / 24
                                          + (61 + 90 * t1 + 298 * c1 + 45 * t1 ** 2 - 252 * ep2 - 3 * c1 ** 2) * d ** 6 / 720)
    lon = lon0 + (d - (1 + 2 * t1 + c1) * d ** 3 / 6
                  + (5 - 2 * c1 + 28 * t1 - 3 * c1 ** 2 + 8 * ep2 + 24 * t1 ** 2) * d ** 5 / 120) / math.cos(p1)
    return math.degrees(lat), math.degrees(lon)


def eismoinfo_cams(data, bbox):
    """Lithuania's road cameras (eismoinfo.lt)."""
    for c in data:
        url = c.get("image") or ""
        if not isinstance(c.get("x"), (int, float)) or not isinstance(c.get("y"), (int, float)) or not url.startswith("https://"):
            continue
        lat, lon = lks94_to_wgs84(c["x"], c["y"])
        if in_box(bbox, lat, lon):
            yield {"lon": lon, "lat": lat, "name": (c.get("name") or "").strip()[:80], "url": url, "kind": 0,
                   "ele": None, "page": None, "src": LITHUANIA}


def pb_varint(b, i):
    """A protobuf varint of b at i, and the index after it."""
    r = s = 0
    while True:
        x = b[i]
        i += 1
        r |= (x & 0x7f) << s
        s += 7
        if x < 0x80:
            return r, i


def pb_fields(b):
    """The (field, wire type, value) of a protobuf message."""
    i = 0
    while i < len(b):
        key, i = pb_varint(b, i)
        f, t = key >> 3, key & 7
        if t == 0:
            v, i = pb_varint(b, i)
        elif t == 2:
            n, i = pb_varint(b, i)
            v, i = b[i:i + n], i + n
        elif t == 1:
            v, i = b[i:i + 8], i + 8
        elif t == 5:
            v, i = b[i:i + 4], i + 4
        else:
            raise ValueError("protobuf wire type %d" % t)
        yield f, t, v


def pb_bytes(tag, data):
    """A length-delimited protobuf field, its key bytes given."""
    n, size = len(data), b""
    while True:
        x, n = n & 0x7f, n >> 7
        size += bytes([x | 0x80 if n else x])
        if not n:
            return tag + size + data


def promet_tile(body):
    """The features of the vector tile promet.si answers: (properties, lon, lat),
    its coordinates being degrees times 1e7."""
    import struct
    for f, _, layer in pb_fields(body):
        if f != 3:
            continue
        keys, vals, feats = [], [], []
        for g, _, w in pb_fields(layer):
            if g == 3:
                keys.append(w.decode("utf-8", "replace"))
            elif g == 4:
                val = None
                for h, _, x in pb_fields(w):
                    val = x.decode("utf-8", "replace") if h == 1 else struct.unpack("<d", x)[0] if h == 3 else x
                vals.append(val)
            elif g == 2:
                feats.append(w)
        for fb in feats:
            tags, geom = [], []
            for g, _, w in pb_fields(fb):
                if g in (2, 4):
                    out, i = [], 0
                    while i < len(w):
                        v, i = pb_varint(w, i)
                        out.append(v)
                    if g == 2:
                        tags = out
                    else:
                        geom = out
            if len(geom) < 3:
                continue
            props = {keys[tags[j]]: vals[tags[j + 1]] for j in range(0, len(tags) - 1, 2)}
            zz = lambda n: (n >> 1) ^ -(n & 1)
            yield props, zz(geom[1]) / 1e7, zz(geom[2]) / 1e7


def promet_fetch():
    """What promet.si's map asks for to show its cameras."""
    import uuid
    body = (pb_bytes(b"\x1a", pb_bytes(b"\x0a", b"kamere") + b"\xa0\x01\x02")
            + pb_bytes(b"\xaa\x01", b"en_US") + pb_bytes(b"\xb2\x01", b"www.promet.si")
            + pb_bytes(b"\xba\x01", str(uuid.uuid4()).encode()) + pb_bytes(b"\xd2\x01", b"2.0"))
    req = urllib.request.Request(PROMET, data=body, headers={
        "User-Agent": "Mozilla/5.0 (" + UA + ")", "Content-Type": "application/vnd.mapbox-vector-tile",
        "Accept": "application/vnd.mapbox-vector-tile"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def promet_cams(body, bbox):
    """Slovenia's road cameras (DARS, DRSI) as promet.si shows them."""
    for p, lon, lat in promet_tile(body):
        url = p.get("Image") or ""
        if not url.startswith("https://") or not in_box(bbox, lat, lon):
            continue
        name = (p.get("Title") or "").strip()
        desc = (p.get("ShortDescription") or "").strip()
        yield {"lon": lon, "lat": lat, "name": (name + (", " + desc if desc else ""))[:80], "url": url,
               "kind": 0, "ele": None, "page": "https://www.promet.si/en/cameras", "src": SLOVENIA}


def utinform_cams(data, bbox):
    """Hungary's road cameras, one per published view of an active place."""
    for f in data.get("features", []):
        p = f.get("properties") or {}
        lon, lat = ((f.get("geometry") or {}).get("coordinates") or [None, None])[:2]
        if not (p.get("active") and p.get("published")) or not in_box(bbox, lat, lon):
            continue
        place = p.get("id") or ""
        if not re.match(r"^[A-Za-z0-9_-]+$", place):
            continue
        for w in p.get("webcams") or []:
            if not w.get("published") or not str(w.get("cameraNum", "")).isdigit():
                continue
            name = (p.get("placeName") or "").strip()
            view = (w.get("cameraView") or "").strip()
            yield {"lon": lon, "lat": lat, "name": (name + (" -> " + view if view else ""))[:80],
                   "url": UTINFORM_IMAGE % (place, w["cameraNum"]), "kind": 0, "ele": None,
                   "page": "https://www.utinform.hu/hu/map?p=webcamX" + place, "src": HUNGARY}


def vision_list(html):
    """The cameras Vision-Environnement's home page lists."""
    i = html.find("const WEBCAMS = [")
    if i < 0:
        return []
    return json.JSONDecoder().raw_decode(html[html.index("[", i):])[0]


def vision_cams(rows, bbox):
    """Vision-Environnement's own pictures, and the Roundshot cameras of its
    list (their latest panorama, at its default size)."""
    for r in rows:
        lat, lon, img = r.get("lat"), r.get("lon"), r.get("img") or ""
        if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)) or not in_box(bbox, lat, lon):
            continue
        name = (r.get("nom") or "").strip()
        view = (r.get("streamby") or "").strip()
        if view and view != "0" and view.lower() not in name.lower():
            name += ": " + view
        rs = ROUNDSHOT_RE.match(img)
        if rs:
            yield {"lon": lon, "lat": lat, "name": name[:80], "url": "https://backend.roundshot.com/cams/%s/default" % rs.group(1),
                   "kind": 0, "ele": None, "page": None, "src": ROUNDSHOT}
        elif VISION_OWN_RE.match(img) and re.match(r"^[a-z0-9_-]+$", r.get("id") or "", re.I):
            yield {"lon": lon, "lat": lat, "name": name[:80], "url": img, "kind": 0, "ele": None,
                   "page": VISION_PAGE % r["id"], "src": VISION_ENV}


def whatsupcams_camera(url, html):
    """The camera of a WhatsUpCams page, or None: its map link's place and
    its snapshot."""
    place = re.search(r"maps\.google\.com/maps\?q=(-?[\d.]+)%2C(-?[\d.]+)", html)
    shot = re.search(r'"thumbnailUrl":"(https:\\?/\\?/cdn\.whatsupcams\.com\\?/snapshot\\?/[A-Za-z0-9_-]+\.jpg)"', html)
    if not place or not shot:
        return None
    title = re.search(r'property=["\']og:title["\']\s+content=["\']([^"\']*)', html)
    name = htmllib.unescape(title.group(1) if title else "")
    name = re.sub(r"\s*[-|]\s*WhatsUpCams.*$", "", re.sub(r"^\s*(Live\s+)?Webcam\s+", "", name, flags=re.I), flags=re.I)
    return {"lat": float(place.group(1)), "lon": float(place.group(2)), "name": re.sub(r"\s+", " ", name).strip()[:80],
            "url": shot.group(1).replace("\\/", "/"), "kind": 0, "ele": None, "page": url, "src": WHATSUPCAMS}


def whatsupcams_cams(bbox, workers):
    """WhatsUpCams' cameras, page by page from its sitemaps."""
    pages = []
    for n in range(1, 10):
        _, xml = get_text(WHATSUPCAMS_SITEMAP % n)
        found = re.findall(r"<loc>(https://www\.whatsupcams\.com/en/webcams/[^<]+)</loc>", xml)
        if not found:
            break
        pages += found
    seen = set()
    with concurrent.futures.ThreadPoolExecutor(min(workers, 6)) as pool:
        for url, (_, html) in zip(pages, pool.map(get_text, pages[:WHATSUPCAMS_MAX_PAGES])):
            cam = whatsupcams_camera(url, html) if html else None
            if cam and cam["url"] not in seen and in_box(bbox, cam["lat"], cam["lon"]):
                seen.add(cam["url"])
                yield cam


def windy_tile(z, x, y):
    req = urllib.request.Request(WINDY_TILE % (z, x, y), headers={"User-Agent": UA, "Referer": "https://www.windy.com/"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return z, x, y, json.load(r)
        except Exception:
            time.sleep(2)
    print("Windy tile %d/%d/%d did not answer" % (z, x, y), file=sys.stderr)
    return z, x, y, {}


def windy_places(bbox, max_age, workers):
    """{id: (lat, lon)} of the Windy cameras updated in the last max_age days.
    A tile thins its cameras out to fit the screen, so the crawl goes down to
    zoom 9 everywhere there is one, then further where tiles are full."""
    s, w, n, e = bbox

    def xy(z, lat, lon):
        k = 2 ** z
        return int((lon + 180) / 360 * k), int((1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 * k)

    z0 = 6
    (x0, y0), (x1, y1) = xy(z0, n, w), xy(z0, s, e)
    todo = [(z0, x, y) for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)]
    oldest = (time.time() - max_age * 86400) * 1000 if max_age > 0 else 0
    out = {}
    with concurrent.futures.ThreadPoolExecutor(min(workers, 6)) as pool:
        while todo:
            deeper = []
            for z, x, y, d in pool.map(lambda a: windy_tile(*a), todo):
                ids = d.get("id") or []
                for i, cid in enumerate(ids):
                    try:
                        k = 2 ** z
                        lon = (x + d["tileX"][i] / 256) / k * 360 - 180
                        lat = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * (y + d["tileY"][i] / 256) / k))))
                        fresh = d["lastUpdatedOn"][i] >= oldest
                    except (KeyError, IndexError, TypeError):
                        continue
                    if fresh and in_box(bbox, lat, lon):
                        out[str(cid)] = (lat, lon)
                if ids and (z < 9 or (len(ids) >= 8 and z < 13)):
                    deeper += [(z + 1, 2 * x + i, 2 * y + j) for i in (0, 1) for j in (0, 1)]
            todo = deeper
    return out


def windy_detail(cid):
    try:
        req = urllib.request.Request(WINDY_DETAIL % cid, headers={"User-Agent": UA, "Referer": "https://www.windy.com/"})
        with urllib.request.urlopen(req, timeout=30) as r:
            return cid, json.load(r)
    except Exception:
        return cid, None


def windy_cams(bbox, max_age, workers, details=None):
    """The Windy cameras, with their name and their own page. details: the
    camera details already read, by id, so that they are not read again."""
    places = windy_places(bbox, max_age, workers)
    print("%d Windy webcams on the map tiles" % len(places), file=sys.stderr)
    details = details or {}
    todo = [cid for cid in places if not details.get(cid)]
    with concurrent.futures.ThreadPoolExecutor(min(workers, 6)) as pool:
        read = dict(pool.map(windy_detail, todo))
    for cid in places:
        d = details.get(cid) or read.get(cid)
        if not d:
            continue
        page = htmllib.unescape(d.get("pageUrl") or "")
        host = urllib.parse.urlsplit(page).hostname or ""
        if WINDY_KNOWN_RE.search(host):
            continue
        loc = d.get("location") or d.get("loc") or {}
        lat, lon = loc.get("lat"), loc.get("lon")
        if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
            lat, lon = places[cid]
        title = re.sub(r"\s+", " ", d.get("title") or "").strip()
        towards = re.search(r"\u203a\s*([A-Za-z-]+)", title)
        yield {"lon": lon, "lat": lat, "name": title[:80],
               "url": WINDY_IMAGE % cid, "kind": 0, "ele": None,
               "page": "https://www.windy.com/webcams/%s" % cid, "src": WINDY, "checked": True,
               "dir": bearing(towards.group(1)) if towards else None}


def near_any(cam, grid, metres=150):
    """Whether a camera of grid (cells of 0.01 degree) is within metres."""
    ci, cj = int(math.floor(cam["lat"] * 100)), int(math.floor(cam["lon"] * 100))
    k = math.cos(math.radians(cam["lat"]))
    for i in (ci - 1, ci, ci + 1):
        for j in (cj - 1, cj, cj + 1):
            for lat, lon in grid.get((i, j), ()):
                if math.hypot(lat - cam["lat"], (lon - cam["lon"]) * k) * 111195 < metres:
                    return True
    return False


def candidates(elements):
    """The webcams of the Overpass answer whose address is a picture or a
    stream, once each by address."""
    seen = set()
    for el in elements:
        tags = el.get("tags", {})
        lat = el.get("lat", el.get("center", {}).get("lat"))
        lon = el.get("lon", el.get("center", {}).get("lon"))
        if lat is None or lon is None:
            continue
        for url in (u.strip() for u in tags.get("contact:webcam", "").split(";")):
            if not url.lower().startswith(("http://", "https://")):
                continue
            kind = kind_of(url)
            if kind is None or url in seen:
                continue
            seen.add(url)
            name = tags.get("name") or tags.get("description") or tags.get("operator") or ""
            ele = None
            try:
                ele = round(float(tags.get("ele", "").replace("m", "").strip()))
            except ValueError:
                pass
            yield {"lon": lon, "lat": lat, "name": name.strip()[:80], "url": url, "kind": kind, "ele": ele,
                   "page": None, "src": OSM,
                   "dir": bearing(tags.get("camera:direction") or tags.get("contact:webcam:direction") or tags.get("direction"))}
            break


def alive(cam, max_age, timeout=12):
    """Whether the address answers now with a picture (or a stream) recent
    enough. Only the first bytes are read. A page (kind 2) was checked when
    it was read."""
    if cam["kind"] == 2 or cam.get("checked"):
        return True
    try:
        req = urllib.request.Request(cam["url"], headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            ctype = (r.headers.get("Content-Type") or "").lower()
            head = r.read(4096)
            if cam["kind"] == 1:
                return "multipart" in ctype or ctype.startswith("image/")
            if not (ctype.startswith("image/") or head[:3] == b"\xff\xd8\xff" or head[:8] == b"\x89PNG\r\n\x1a\n"):
                return False
            modified = r.headers.get("Last-Modified")
            if modified and max_age > 0:
                when = email.utils.parsedate_to_datetime(modified)
                if when.tzinfo is None:
                    when = when.replace(tzinfo=datetime.timezone.utc)
                age = datetime.datetime.now(datetime.timezone.utc) - when
                if age.days > max_age:
                    return False
            return True
    except Exception:
        return False


def main():
    ap = argparse.ArgumentParser(description="Make the radar map's webcam list from OpenStreetMap.")
    ap.add_argument("out")
    ap.add_argument("--bbox", help="south,west,north,east (default: the world, or Europe with --all-sources)")
    ap.add_argument("--overpass", default=OVERPASS)
    ap.add_argument("--input", help="an Overpass JSON answer already fetched")
    ap.add_argument("--no-foto-webcam", action="store_true", help="leave foto-webcam.eu out")
    ap.add_argument("--no-panomax", action="store_true", help="leave Panomax out")
    ap.add_argument("--no-skaping", action="store_true", help="leave Skaping out")
    ap.add_argument("--no-meter-ac", action="store_true", help="leave meter.ac out")
    ap.add_argument("--fixed", default=FIXED, help="the cameras placed by hand ('' for none)")
    ap.add_argument("--no-roads", action="store_true", help="leave the national road cameras out")
    ap.add_argument("--no-vision", action="store_true", help="leave Vision-Environnement and Roundshot out")
    ap.add_argument("--no-whatsupcams", action="store_true", help="leave WhatsUpCams out")
    ap.add_argument("--no-windy", action="store_true", help="leave Windy.com out")
    ap.add_argument("--all-sources", action="store_true",
                    help="keep every source, for a list made for oneself (the widget ships the open ones only)")
    ap.add_argument("--windy-details", help="a JSON file of Windy camera details already read, by id")
    ap.add_argument("--max-age", type=int, default=30, help="drop pictures older than this many days (0: keep)")
    ap.add_argument("--workers", type=int, default=32)
    args = ap.parse_args()
    if not args.all_sources:
        # Not read at all: their cameras would be left out anyway.
        args.no_foto_webcam = args.no_panomax = args.no_skaping = args.no_meter_ac = True
        args.no_vision = args.no_whatsupcams = args.no_windy = True

    bbox = tuple(float(v) for v in args.bbox.split(",")) if args.bbox else (EUROPE if args.all_sources else WORLD)
    if args.input:
        with open(args.input, encoding="utf-8") as fh:
            data = json.load(fh)
    else:
        data = fetch_overpass(args.overpass, bbox)
    cams = list(candidates(data.get("elements", [])))
    print("%d OpenStreetMap webcams with a picture or stream address" % len(cams), file=sys.stderr)
    sites = []
    if not args.no_foto_webcam:
        sites += list(foto_webcam_cams(get_json(FOTO_WEBCAM), bbox))
    if not args.no_panomax:
        sites += list(panomax_cams(get_json(PANOMAX), bbox))
    if not args.no_skaping:
        sk = list(skaping_cams(bbox, args.max_age if args.max_age > 0 else 0, args.workers))
        print("%d Skaping webcams" % len(sk), file=sys.stderr)
        sites += sk
    if not args.no_meter_ac:
        mt = list(meter_ac_cams(get_text(METER_AC + "map.html")[1], get_text(METER_AC + "current.html")[1], bbox))
        print("%d meter.ac webcams" % len(mt), file=sys.stderr)
        sites += mt
    if args.fixed:
        fx = list(fixed_cams(args.fixed, bbox))
        print("%d webcams placed by hand" % len(fx), file=sys.stderr)
        sites += fx
    if not args.no_roads:
        for label, fetch in (("Digitraffic", lambda: digitraffic_cams(get_json(DIGITRAFFIC), bbox)),
                             ("Vegagerdin", lambda: vegagerdin_cams(get_json(VEGAGERDIN), bbox)),
                             ("DGT", lambda: dgt_cams(get_text(DGT, 60)[1], bbox)),
                             ("TfL", lambda: tfl_cams(get_json(TFL), bbox)),
                             ("eismoinfo.lt", lambda: eismoinfo_cams(get_json(EISMOINFO), bbox)),
                             ("promet.si", lambda: promet_cams(promet_fetch(), bbox)),
                             ("utinform.hu", lambda: utinform_cams(get_json(UTINFORM), bbox)),
                             ("DriveBC", lambda: drivebc_cams(get_text(DRIVEBC, 60)[1], bbox)),
                             ("Caltrans", lambda: caltrans_cams(caltrans_fetch(), bbox)),
                             ("Hong Kong", lambda: hong_kong_cams(get_text(HONG_KONG, 60)[1], bbox)),
                             ("CITA", lambda: cita_cams(get_text(CITA, 60)[1], bbox)),
                             ("Geneva", lambda: geneva_cams(get_json(GENEVA), bbox)),
                             ("Open Data Euskadi", lambda: euskadi_cams(euskadi_fetch(), bbox)),
                             ("MeteoGalicia", lambda: meteogalicia_cams(get_json(METEOGALICIA), bbox)),
                             ("Calle 30", lambda: calle30_cams(get_text(CALLE30, 60)[1], bbox)),
                             ("Malaga", lambda: malaga_cams(get_json(MALAGA), bbox)),
                             ("Vigo", lambda: vigo_cams(get_json(VIGO), bbox)),
                             ("Grand Lyon", lambda: lyon_cams(get_text(GRAND_LYON, 60)[1], bbox))):
            if not args.all_sources and label in ("Vegagerdin", "eismoinfo.lt", "utinform.hu"):
                continue
            try:
                road = [c for c in fetch() if c]
            except Exception as err:
                print("%s left out: %s" % (label, err), file=sys.stderr)
                continue
            print("%d %s webcams" % (len(road), label), file=sys.stderr)
            sites += road
    if not args.no_vision:
        try:
            ve = list(vision_cams(vision_list(get_text(VISION, 120)[1]), bbox))
            print("%d Vision-Environnement and %d Roundshot webcams" % (sum(c["src"] == VISION_ENV for c in ve),
                  sum(c["src"] == ROUNDSHOT for c in ve)), file=sys.stderr)
            sites += ve
        except Exception as err:
            print("Vision-Environnement left out: %s" % err, file=sys.stderr)
    if not args.no_whatsupcams:
        wu = list(whatsupcams_cams(bbox, args.workers))
        print("%d WhatsUpCams webcams" % len(wu), file=sys.stderr)
        sites += wu
    print("%d webcams of the sites" % len(sites), file=sys.stderr)
    unique = {}
    for c in sites:
        # A partner camera of foto-webcam.eu has its picture on its own site.
        unique.setdefault(site_key(c["url"]) or ("url", url_key(c["url"])), c)
    sites = list(unique.values())
    known = set(unique)
    cams = sites + without_osm_doubles([c for c in cams if site_key(c["url"]) not in known], sites)

    with concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
        ok = list(pool.map(lambda c: alive(c, args.max_age), cams))
    kept = [c for c, good in zip(cams, ok) if good]
    print("%d answer with a recent picture" % len(kept), file=sys.stderr)

    if not args.no_windy:
        grid = {}
        for c in kept:
            grid.setdefault((int(math.floor(c["lat"] * 100)), int(math.floor(c["lon"] * 100))), []).append((c["lat"], c["lon"]))
        details = None
        if args.windy_details:
            with open(args.windy_details, encoding="utf-8") as fh:
                details = json.load(fh)
        windy = [c for c in windy_cams(bbox, args.max_age, args.workers, details) if not near_any(c, grid)]
        print("%d Windy webcams kept, away from the others" % len(windy), file=sys.stderr)
        kept += windy

    if not args.all_sources:
        kept = open_only(kept)
        print("%d webcams of the open sources" % len(kept), file=sys.stderr)
    kept.sort(key=lambda c: (round(c["lat"], 4), round(c["lon"], 4)))
    out = {"v": 1, "date": datetime.date.today().isoformat(),
           "c": [[round(c["lon"], 4), round(c["lat"], 4), c["name"], c["url"], c["kind"], c["ele"], c["page"], c["src"],
                  c.get("dir"), continent(c["lat"], c["lon"])]
                + ([None, c["video"]] if c.get("video") else []) for c in kept]}
    with gzip.open(args.out, "wt", encoding="utf-8") as fh:
        json.dump(out, fh, ensure_ascii=False, separators=(",", ":"))
    write_counts(out["c"], os.path.join(os.path.dirname(os.path.abspath(args.out)), COUNTS_FILE))


COUNTS_FILE = "webcams-sources.js"


def write_counts(rows, path):
    """Write the number of cameras of each source on each continent, for the
    settings' list of sources, as a QML JavaScript library:
    counts[continent][source] = number."""
    counts = {}
    for c in rows:
        src = c[7] if len(c) > 7 and isinstance(c[7], int) else 0
        ct = c[9] if len(c) > 9 and c[9] else continent(c[1], c[0])
        by = counts.setdefault(ct, {})
        by[src] = by.get(src, 0) + 1
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("// The number of cameras of each source in webcams.json.gz, by continent and\n"
                 "// by the source's number. Written by scripts/make_webcams.py: do not edit.\n"
                 ".pragma library\n\n"
                 "var counts = %s;\n" % json.dumps({ct: {str(k): counts[ct][k] for k in sorted(counts[ct])}
                                                     for ct in sorted(counts)}, separators=(", ", ": ")))


if __name__ == "__main__":
    main()
