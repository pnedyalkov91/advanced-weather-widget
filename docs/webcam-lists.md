# Webcam lists of your own

The Weather Maps tab shows webcams from open sources (OpenStreetMap, road and
weather agencies and cities in Europe, Canada, California and Hong Kong). You
can add your own cameras on top:

- one by one: a right click on the map, or Settings, Weather Maps, My webcams;
  the form can put it in a category and in any plain list of My webcams, and the
  Edit button of its bubble opens the same form;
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
| 3 | url | yes | `http(s)` address of the latest picture (JPEG, PNG, WebP), of an MJPEG stream, or of a video (MP4, WebM, HLS) |
| 4 | kind | no | 0 picture (default), 1 MJPEG stream, 3 video |
| 5 | elevation | no | metres, or `null` |
| 6 | page | no | the camera's web page, or `null` |
| 7 | source | no | `null` (the list's own source) |
| 8 | direction | no | where the camera looks, degrees from north (0 to 360), or `null` |
| 9 | continent | no | `"eu"` Europe, `"as"` Asia, `"af"` Africa, `"na"` North America (with Central America, the Caribbean and Greenland), `"sa"` South America, `"oc"` Oceania, `"an"` Antarctica, or `null` |
| 10 | country | no | its name in English (`"France"`), or `null` |
| 11 | video | no | address of the video a picture camera also has (MP4, WebM, HLS), or `null`: its box shows either |
| 12 | categories | no | a text or a list of them (`"beach"`, `["beach", "top"]`), or `null` |

Fields left out at the end of a row are `null`.

The picture address must always give the latest picture: the map reloads it
every minute while its popup is open. A camera whose picture is already in the
widget's own list is not shown twice.

## A list in My webcams

"Add a webcam…" in My webcams can also take a list ("Choose a list…"). It is
shown there, with a box to hide it, and its cameras are treated as your own:
any page is kept, and opens over the map, or is played by your
[stream script](#a-stream-script) ("Use the stream script", for the whole list). It is either in the format above,
with kind 2 for a camera's page, or as `my-webcams.json`:

```json
[
  {"lon": 7.7521, "lat": 48.5734, "name": "Cathedral", "url": "https://my.site/cathedral", "type": "video", "ct": "eu", "co": "France"}
]
```

`type` (`"picture"` or `"video"`), `ct` (continent), `co` (country) and `cat`
(categories) are optional. `"script": 1` sends the camera through your stream script. For a YouTube video, `"controls": 0` hides the
controls of its player.

The webcams added by hand are in
`~/.local/share/advanced-weather-widget/my-webcams.json`, first under My
webcams. A list added there, written the same way and not compressed, has its
webcams edited and removed one by one too: the changes go to its own file.

## A stream script

Some webcams only give a web page. If you have a script that finds the video
stream of such a page, the widget can run it and play the stream on the map:

1. in Settings, Weather Maps, Webcams, enter its path in "Stream script"
   (options may follow it);
2. add the camera with the address of its page, and tick "Use the stream
   script" (or tick it on a whole list of My webcams).

The script gets the address of the page as its last argument, and answers on
its standard output, one item a line:

| Line | Needed | Meaning |
|---|---|---|
| `https://…` | yes | address of the stream: HLS (`.m3u8`), MP4, WebM, MJPEG or a picture |
| `TIME=14:32:10` | no | local time of the camera, `HH:MM` or `HH:MM:SS`, before the address or within a second after it |
| `ERROR=message` | no | shown instead of the video, when there is no stream |

- The first `http(s)` address printed is the one played: send your own messages
  to the standard error (`>&2`).
- It has 30 seconds to answer.
- It may end once the address is printed. If it keeps running (a local
  `ffmpeg`, say), the widget stops it when the camera is closed.
- If it prints nothing, the page of the camera opens as usual.
- A script that starts `mpv` with the address works too: the widget takes the
  address, and `mpv` does not open.

```sh
#!/bin/sh
# Prints the first HLS stream named in a web page.
page=$1
echo "Looking for a stream in $page" >&2
stream=$(curl -fsSL --max-time 20 "$page" | grep -oE "https?://[^\"' <>]+\.m3u8[^\"' <>]*" | head -n 1)
if [ -z "$stream" ]; then
    echo "ERROR=No stream found"
    exit 1
fi
echo "TIME=$(TZ=Europe/Paris date +%H:%M:%S)"
echo "$stream"
```

Try it in a terminal first: `sh my-script.sh https://example.org/my-camera`.
The widget runs it with your own rights, so only use a script you trust, with
webcams you are allowed to play this way. It is not saved in the backups of the
settings: enter it again after a restore on another computer.

## Categories

When at least one camera of a list has a category (`"cat": ["beach", "top"]`,
or field 12 of a row), the list unfolds into two branches: by country, and by
category, then continent and country. Each has boxes of its own, and never
changes the other's. The map shows every camera ticked in either: to see only
some categories, untick "By country" first. These names are
translated: `landscape`, `beach`, `city`, `harbour`, `lake`, `ski`,
`mountain`, `volcano`, `unesco`, `animals`, `christmas`, `traffic`, `top`,
`new`, `web`. Any other is shown as it is written.

## Making a list with an AI assistant

An AI assistant can build such a file. How to ask depends on where its code
runs:

- A coding agent on your computer (Claude Code, Codex CLI, Gemini CLI,
  Mistral Vibe, or Open WebUI with a Jupyter server) runs Python with web
  access: use the prompts "For one site" and "For a country" below.
- A chat app (ChatGPT, Gemini, Le Chat, claude.ai…) mostly runs its Python
  in a sandbox that cannot reach the web, or only a few sites. Use the prompt
  "In a chat app": the assistant searches with its own tools and gives you a
  Python script, which you run on your computer.

With a local model (Ollama, say):

- In Open WebUI, the Pyodide code interpreter runs in the browser and cannot
  reach the web: use a Jupyter server.
- Give the model a context of 64,000 tokens or more. Turn on context
  compaction with a threshold well below it (about 40,000 for 64,000): the
  history is summed up when you send a message, never during an answer.
  That is why the country prompt comes in one message per step. A large
  hosted model can take the four messages at once.

### For one site

Replace the site's address and the file name, and ask:

> Make a list of the public webcams of the site https://example.org for the
> Advanced Weather Widget (KDE Plasma), as one gzipped JSON file named
> `example-webcams.json.gz`. Work in Python. Print only counts and at most 5
> sample lines, never a whole page or list. Open pages with Python, never
> with a tool that reads a whole page to you.
>
> 1. Find the site's camera pages, and in each one the direct address of the
>    latest picture. Look in the page's HTML and in the JSON it loads; the
>    picture address often ends in .jpg and stays the same while the picture
>    changes. When a page fills its cameras in with JavaScript, look in its
>    .js files for the address of the list it loads (`.json`, `/api/`).
> 2. Find each camera's place: from the site, or else from its town or
>    summit with OpenStreetMap's Nominatim
>    (https://nominatim.openstreetmap.org/search?format=json&q=..., one
>    request a second, with a User-Agent of your own). Never guess a place.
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

Send the messages below one at a time, each when the assistant has ended its
answer to the one before. Replace the country's name, its two-letter ISO code
(here PT), its continent code and the file name.

**Message 1:**

> Make a list of the public webcams of Portugal for the Advanced Weather
> Widget (KDE Plasma), as one gzipped JSON file named
> `portugal-webcams.json.gz`. I will give you the work in steps, one message
> each. In every step:
>
> - work in Python, and open web pages with Python, never with a tool that
>   reads a whole page to you;
> - print only counts and at most 5 sample lines, never a whole page or list;
> - make at most 5 web searches, and give up on a source after 3 tries that
>   bring nothing new;
> - end the step with `save(rows)`, so that nothing found is ever lost.
>
> First run this code. It keeps the cameras by picture address in the file,
> in the widget's format, and loads the file again if it is already there.
>
> ```python
> import gzip, json, os
> FILE, SOURCE, LINK = "portugal-webcams.json.gz", "Portugal webcams", None
> CONTINENT, COUNTRY = "eu", "Portugal"
> cams = {}
> if os.path.exists(FILE):
>     with gzip.open(FILE, "rt", encoding="utf-8") as fh:
>         cams = {r[3]: r for r in json.load(fh)["c"]}
>
> def save(rows, continent=CONTINENT, country=COUNTRY):
>     """rows: (lon, lat, name, picture_url, kind, elevation, page, direction).
>     kind 0 for a picture, 1 for an MJPEG stream; unknown values are None."""
>     for lon, lat, name, url, kind, ele, page, direction in rows:
>         cams[url] = [round(lon, 4), round(lat, 4), name, url, kind, ele, page, None,
>                      direction, continent, country]
>     with gzip.open(FILE, "wt", encoding="utf-8") as fh:
>         json.dump({"v": 1, "source": SOURCE, "link": LINK, "c": list(cams.values())},
>                   fh, ensure_ascii=False)
>     print(len(cams), "cameras in", FILE)
> ```
>
> A camera is kept only with the direct address of its latest picture (a
> JPEG, PNG or WebP that always shows the current image, or an MJPEG
> stream), never the address of a web page or of a video player. A
> territory with its own ISO 3166-1 code (Hong Kong, Macau, an overseas
> territory…) keeps its own name and continent: give them to `save`.
>
> Step 1, OpenStreetMap. POST this query to
> https://overpass-api.de/api/interpreter, with a User-Agent of your own:
> `[out:json][timeout:300];area["ISO3166-1"="PT"][admin_level=2]->.a;nwr["contact:webcam"](area.a);out center tags;`
> The server is often busy: if the answer is not JSON, wait 30 s and try
> again, up to 3 times. Save the objects whose `contact:webcam` is a direct
> picture address, with their name, `ele`, `website` and
> `camera:direction` when they have them.

**Message 2:**

> Step 2, open data. Same rules as before, and end with `save(rows)`.
> Search the web, in English and in the country's language, for the traffic
> cameras of the road agency and of the big cities, the open data portal, the
> weather service, the ports and the airports. Look for a feed (JSON, CSV,
> XML or an API) that lists many cameras with their picture addresses and
> places: one such feed is worth more than hundreds of single pages. When a
> camera map fills its cameras in with JavaScript, look in its .js files for
> the address of the list it loads (`.json`, `/api/`).

**Message 3:**

> Step 3, other cameras. Same rules as before, and end with `save(rows)`.
> Look for the cameras of towns, tourist offices, ski resorts and beaches.
> Webcam directories (webcamtaxi, skylinewebcams, earthcam…) mostly show
> videos: use them only to find a camera's own site, never take their
> addresses. When a site gives no place, find it from the town or summit
> with OpenStreetMap's Nominatim
> (https://nominatim.openstreetmap.org/search?format=json&q=..., one request
> a second, with a User-Agent of your own). Never guess a place.

**Message 4:**

> Step 4, check. Same rules as before. Check every picture address in
> `cams`, 10 at a time with a 10 s timeout: it must answer now with an image
> (Content-Type image/..., or multipart/x-mixed-replace for MJPEG). Remove
> from `cams` the others, those whose Last-Modified header is older than 30
> days, and those outside Portugal. Then call `save([])` to write the file a
> last time, and tell me how many cameras each source gave.

If the assistant stops in the middle of a step (its context full, say),
send:

> Go on with the step you were in. Run the setup code of my first message
> again: it loads what you already saved.

Then add the file in Settings, Weather Maps, Webcam lists. Several countries
can go in one folder, added at once with "Add a folder…".

### In a chat app

Replace the country (or write "of the site https://example.org"), its
two-letter ISO code, its continent code and the file names, and ask:

> Make a list of the public webcams of Portugal for the Advanced Weather
> Widget (KDE Plasma). Your Python may not reach the web, so work in two
> parts.
>
> First, search the web and read pages with your own tools, in English and
> in the country's language. Look for:
>
> 1. feeds (JSON, CSV, XML or an API) that list many cameras with their
>    picture addresses and places: the road agency and the big cities'
>    traffic cameras, the open data portal, the weather service, the ports,
>    the airports. When a camera map fills its cameras in with JavaScript,
>    look in its .js files for the address of the list it loads;
> 2. single cameras of towns, tourist offices, ski resorts and beaches, with
>    the direct address of their latest picture and their place. Webcam
>    directories (webcamtaxi, skylinewebcams, earthcam…) mostly show videos:
>    use them only to find a camera's own site, never take their addresses.
>
> Then give me one Python script, `portugal_webcams.py`, using only the
> standard library, that I will run on my computer. It must:
>
> - POST to https://overpass-api.de/api/interpreter, with a User-Agent of
>   its own, this query:
>   `[out:json][timeout:300];area["ISO3166-1"="PT"][admin_level=2]->.a;nwr["contact:webcam"](area.a);out center tags;`
>   and keep the objects whose `contact:webcam` is a direct picture
>   address; if the answer is not JSON, wait 30 s and try again, up to 3
>   times;
> - read each feed you found and take its cameras;
> - add the single cameras you found, written in the script;
> - check each picture address, 10 at a time with a 10 s timeout: it must
>   answer now with an image (Content-Type image/..., or
>   multipart/x-mixed-replace for MJPEG), and its Last-Modified header, when
>   there is one, must not be older than 30 days;
> - keep the cameras inside Portugal, one row per picture address;
> - write `portugal-webcams.json.gz` and print how many cameras each source
>   gave. A source that fails is skipped with a message, the others still
>   count.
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
> name and continent.

Run it with `python3 portugal_webcams.py`, then add the file in Settings,
Weather Maps, Webcam lists. Read a script before you run it: it should only
download from the sites it names and write the one file.
