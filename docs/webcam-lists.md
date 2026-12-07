# Webcam lists of your own

The Weather Maps tab shows webcams from open sources (OpenStreetMap and road
agencies in Europe, Canada, California and Hong Kong). You can add your own
cameras on top:

- one by one: a right click on the map, or Settings, Weather Maps, My webcams;
- as list files: Settings, Weather Maps, Webcam lists, "Add lists…" (several
  files at once) or "Add a folder…" (every list of a folder and of its
  subfolders, a list per country in a folder per continent, say).

The settings show the lists as a tree of their folders. A list unfolds into
its continents and countries, each with its own box, when its rows give them.

A list stays on your computer. It is read by your widget only and never
shipped with it, so it can hold the cameras of any site you are allowed to
look at.

## Format

A JSON file, gzipped or not (`.json`, `.json.gz`):

```json
{
  "v": 1,
  "source": "My site",
  "link": "https://my.site",
  "c": [
    [7.7521, 48.5734, "Cathedral", "https://my.site/cams/cathedral.jpg"],
    [7.2619, 47.7508, "Grand Ballon", "https://my.site/cams/ballon.jpg", 0, 1424, "https://my.site/ballon", null, 220, "eu", "France"]
  ]
}
```

- `v`: always 1.
- `source` (optional): the name shown as the credit of the list's cameras.
  Without it, the file name is shown.
- `link` (optional): the page the credit links to.
- `c`: one row per camera:

| # | Field | Required | Value |
|---|---|---|---|
| 0 | longitude | yes | degrees, east positive |
| 1 | latitude | yes | degrees, north positive |
| 2 | name | yes | text, `""` if none |
| 3 | url | yes | `http(s)` address of the latest picture (JPEG, PNG, WebP) or of an MJPEG stream |
| 4 | kind | no | 0 picture (default), 1 MJPEG stream |
| 5 | elevation | no | metres, or `null` |
| 6 | page | no | the camera's web page, or `null` |
| 7 | source | no | `null` (the list's own source) |
| 8 | direction | no | where the camera looks, degrees from north (0 to 360), or `null` |
| 9 | continent | no | `"eu"` Europe, `"as"` Asia, `"af"` Africa, `"na"` North America (with Central America, the Caribbean and Greenland), `"sa"` South America, `"oc"` Oceania, `"an"` Antarctica, or `null` |
| 10 | country | no | its name in English (`"France"`), or `null` |

Fields left out at the end of a row are `null`.

The picture address must always give the latest picture: the map reloads it
every minute while its popup is open. A camera whose picture is already in the
widget's own list is not shown twice.

## Making a list with an AI assistant

Any assistant that can search the web and run Python can build such a file,
a local model too (for example Open WebUI with Ollama, web search and a
Jupyter code interpreter). The prompts below are written in steps so that a small model
can follow them, and they keep its context short.

### For one site

Replace the site's address and ask:

> Make a list of the public webcams of the site https://example.org for the
> Advanced Weather Widget (KDE Plasma), as one gzipped JSON file named
> `example-webcams.json.gz`. Work in Python. Print only counts and at most 5
> sample lines, never a whole page or list.
>
> 1. Find the site's camera pages, and in each one the direct address of the
>    latest picture. Look in the page's HTML and in the JSON it loads; the
>    picture address often ends in .jpg and stays the same while the picture
>    changes.
> 2. Find each camera's place: from the site, or from its town or summit.
>    Check that the point falls on that town or site.
> 3. Check each picture address: it must answer now with an image
>    (Content-Type image/..., or multipart/x-mixed-replace for MJPEG). Leave
>    out the others and the cameras with no direct picture address.
> 4. Write the file and give it to me.
>
> File format:
> `{"v": 1, "source": "<site name>", "link": "<site address>", "c": [[lon, lat, "name", "picture url", kind, elevation, "page url", null, direction, "continent", "country"], ...]}`.
> For each camera: longitude and latitude in degrees (4 decimals); its name;
> the direct address of its latest picture (a JPEG, PNG or WebP that always
> shows the current image, or an MJPEG stream), never the address of a web
> page or of a video player; kind 0 for a picture, 1 for an MJPEG stream; its
> elevation in metres or null; its web page or null; null; the direction it
> looks in degrees from north, or null when unknown; its continent as a code
> ("eu" Europe, "as" Asia, "af" Africa, "na" North America with Central
> America, the Caribbean and Greenland, "sa" South America, "oc" Oceania, "an"
> Antarctica); and its country's name in English. A territory with its own
> ISO 3166-1 code (Hong Kong, Macau, an overseas territory…) keeps its own
> name and continent. Keep one row per picture address.

### For a country

Replace the country's name, its two-letter ISO code (here PT) and the file
name, and ask:

> Make a list of the public webcams of Portugal for the Advanced Weather
> Widget (KDE Plasma), as one gzipped JSON file named
> `portugal-webcams.json.gz`. Work in Python, step by step. At every step:
> print only counts and at most 5 sample lines, never a whole page or list;
> open web pages with Python, never with a tool that reads a whole page to
> you; make at most 5 web searches; give up on a source after 3 tries that
> bring nothing new; and at the end of the step, write the file with all the
> cameras found so far, so that it is never lost.
>
> 1. OpenStreetMap. POST this query to
>    https://overpass-api.de/api/interpreter, with a User-Agent of your own:
>    `[out:json][timeout:300];area["ISO3166-1"="PT"][admin_level=2]->.a;nwr["contact:webcam"](area.a);out center tags;`
>    The server is often busy: if the answer is not JSON, wait 30 s and try
>    again, up to 3 times. Keep the objects whose `contact:webcam` is a direct
>    picture address.
> 2. Open data. Search the web, in English and in the country's language, for
>    the traffic cameras of the road agency and of the big cities, the open
>    data portal, the weather service, the ports and the airports. Look for a
>    feed (JSON, CSV, XML or an API) that lists many cameras with their
>    picture addresses and places: one such feed is worth more than hundreds
>    of single pages.
> 3. Other cameras: towns, tourist offices, ski resorts, beaches. Webcam
>    directories (webcamtaxi, skylinewebcams, earthcam…) mostly show videos:
>    use them only to find a camera's own site, never take their addresses.
> 4. Check each picture address, 10 at a time with a 10 s timeout: it must
>    answer now with an image (Content-Type image/..., or
>    multipart/x-mixed-replace for MJPEG). Leave out the others, and those
>    whose Last-Modified header is older than 30 days.
> 5. Keep only the cameras inside the country, write the file a last time,
>    and tell me how many cameras each source gave.
>
> File format:
> `{"v": 1, "source": "<the main source, or Portugal webcams>", "link": "<its address, or null>", "c": [[lon, lat, "name", "picture url", kind, elevation, "page url", null, direction, "continent", "country"], ...]}`.
> For each camera: longitude and latitude in degrees (4 decimals); its name;
> the direct address of its latest picture (a JPEG, PNG or WebP that always
> shows the current image, or an MJPEG stream), never the address of a web
> page or of a video player; kind 0 for a picture, 1 for an MJPEG stream; its
> elevation in metres or null; its web page or null; null; the direction it
> looks in degrees from north, or null when unknown; its continent as a code
> ("eu" Europe, "as" Asia, "af" Africa, "na" North America with Central
> America, the Caribbean and Greenland, "sa" South America, "oc" Oceania, "an"
> Antarctica); and its country's name in English. A territory with its own
> ISO 3166-1 code (Hong Kong, Macau, an overseas territory…) keeps its own
> name and continent. Keep one row per picture address.

Then add the file in Settings, Weather Maps, Webcam lists. Several countries
can go in one folder, added at once with "Add a folder…".
