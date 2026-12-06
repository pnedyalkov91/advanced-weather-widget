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

Any assistant that can browse the web and run code can build such a file.

### For one site

Replace the site's address and ask:

> Make a list of the public webcams of the site https://example.org for the
> Advanced Weather Widget (KDE Plasma). Output one gzipped JSON file named
> `example-webcams.json.gz`, in this format:
> `{"v": 1, "source": "<site name>", "link": "<site address>", "c": [[lon, lat, "name", "picture url", kind, elevation, "page url", null, direction, "continent", "country"], ...]}`.
> For each camera: longitude and latitude in degrees (4 decimals), checked to
> fall on the camera's town or site; its name; the direct address of its
> latest picture (a JPEG, PNG or WebP that always shows the current image, or
> an MJPEG stream), never the address of a web page or of a video player;
> kind 0 for a picture, 1 for an MJPEG stream; its elevation in metres or
> null; its web page or null; null; the direction it looks in degrees from north, or
> null when unknown; its continent as a code ("eu" Europe, "as" Asia, "af"
> Africa, "na" North America with Central America, the Caribbean and
> Greenland, "sa" South America, "oc" Oceania, "an" Antarctica); and its
> country's name in English. Check that each picture address answers with an
> image. Leave out cameras with no direct picture address. Keep one row per
> picture address. Then give me the file.

### For a country

Replace the country's name and ask:

> Make a list of the public webcams of Portugal for the Advanced Weather
> Widget (KDE Plasma). Output one gzipped JSON file named
> `portugal-webcams.json.gz`, in this format:
> `{"v": 1, "source": "<the main source, or Portugal webcams>", "link": "<its address, or null>", "c": [[lon, lat, "name", "picture url", kind, elevation, "page url", null, direction, "continent", "country"], ...]}`.
> Look first for open data: the national road agency's camera feed, the
> OpenStreetMap objects of the country tagged `contact:webcam` (Overpass API),
> the weather service, the ports and airports. Then the webcams of towns,
> tourist offices and ski resorts. For each camera: longitude and latitude in
> degrees (4 decimals), inside the country; its name; the direct address of
> its latest picture (a JPEG, PNG or WebP that always shows the current image,
> or an MJPEG stream), never the address of a web page or of a video player;
> kind 0 for a picture, 1 for an MJPEG stream; its elevation in metres or
> null; its web page or null; null; the direction it looks in degrees from
> north, or null when unknown; its continent as a code ("eu" Europe, "as"
> Asia, "af" Africa, "na" North America with Central America, the Caribbean
> and Greenland, "sa" South America, "oc" Oceania, "an" Antarctica); and its
> country's name in English (for an overseas territory, the territory's own
> continent and country). Keep one row per picture address. Check that each
> picture address answers now with an image, and leave out those that do not
> or that show a picture older than 30 days. Tell me how many cameras each
> source gave, then give me the file.

Then add the file in Settings, Weather Maps, Webcam lists. Several countries
can go in one folder, added at once with "Add a folder…".
