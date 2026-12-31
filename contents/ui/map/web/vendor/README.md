# Open-Meteo file reader

Vendored for the radar map (librewxr-map.html), which reads the wind of the
whole planet from Open-Meteo's open-data files
(https://openmeteo.s3.amazonaws.com/data_spatial/).

- `index.browser.js`: `@openmeteo/file-reader` 0.0.20, `dist/esm/index.browser.js`
- `om_file_format.web.js`, `om_file_format.web.wasm`: `@openmeteo/file-format-wasm` 0.0.20, `dist/`

License: GPL-2.0-only (https://github.com/open-meteo/typescript-omfiles).

Served from unpkg, the WebAssembly arrives truncated in QtWebEngine, hence
this local copy.

# Coasts and borders

`coast-borders.bin`: the coasts and land borders the radar map draws over
its color layers (temperature...). Natural Earth 1:10m, public domain
(https://www.naturalearthdata.com/), simplified to about 500 m and packed by
`scripts/make_coast_lines.py`.

# City names

`places.json.gz`: the names of the big cities the radar map draws over its
color layers (every national capital and every place of 100 000 or more
people, about 3 100), with their names in the widget's languages that
Natural Earth has (not Bulgarian or Czech: those show the default name).
Natural Earth 1:10m populated places, public domain
(https://www.naturalearthdata.com/), packed by `scripts/make_places.py`.

# Moon

`moon.jpg`: the Moon's colors, equirectangular, 0 degrees of longitude in
the middle, for the Moon drawn around the globe. NASA's Scientific
Visualization Studio, CGI Moon Kit (Lunar Reconnaissance Orbiter Camera
color map, `lroc_color_poles_1k.jpg`), public domain
(https://svs.gsfc.nasa.gov/4720), scaled down to 512 x 256.

# Night lights

`night-lights.bin.gz`: the lights of the Earth at night as the 920 000
lit cells of a 3 km grid with their brightness, from which the map draws
its points (more or fewer with the density setting) for the towns lit on
the night side. Made by
`scripts/make_night_lights.py` from NASA Earth Observatory's Black Marble
2016, grey, 3 km (`BlackMarble_2016_3km_gray.jpg`, 13500 x 6750, Suomi NPP
VIIRS), public domain
(https://earthobservatory.nasa.gov/features/NightLights).

# VersaTiles style builder

`versatiles-style.js`: `@versatiles/style` 9.1.3, the browser bundle of the
release (https://github.com/versatiles-org/versatiles-style/releases/tag/v9.1.3).
The radar map builds its VersaTiles base maps with it (`VersaTilesStyle.osm()`,
`VersaTilesStyle.satellite()`), with the labels in the widget's language.

License: MIT (https://github.com/versatiles-org/versatiles-style).

# Contour lines

`maplibre-contour.js`: maplibre-contour 0.1.1 (`dist/index.min.js`), which
draws contour lines in the page from the same elevation tiles as the relief,
for the base maps that ask for them (CyclOSM). BSD-3-Clause, Michael Barry
and contributors, license text in `maplibre-contour.LICENSE`
(https://github.com/onthegomap/maplibre-contour).

# Webcams

`webcams.json.gz`: the webcams the radar map shows with its webcam button,
all over the world, made by `scripts/make_webcams.py` from the sources
whose terms let them be shown:

- OpenStreetMap objects tagged `contact:webcam` whose address is a picture or
  an MJPEG stream: data (c) OpenStreetMap contributors, under the Open
  Database License 1.0 (https://www.openstreetmap.org/copyright). The
  pictures stay their operators' own.
- Fintraffic Digitraffic road cameras (Finland): "Source: Fintraffic /
  digitraffic.fi", under CC BY 4.0
  (https://www.digitraffic.fi/en/terms-of-service/).
- DGT road cameras (Spain), from the national access point, under CC BY
  (https://nap.dgt.es/dataset/camaras-dgt-datex2-v3-7).
- TfL JamCams (London): "Powered by TfL Open Data", under the TfL open data
  licence, based on the Open Government Licence
  (https://tfl.gov.uk/corporate/terms-and-conditions/transport-data-service).
- promet.si road cameras (Slovenia): "Traffic Information Centre for Public
  Roads", non-commercial reproduction with the source named
  (https://www.promet.si/en/kolofon).
- DriveBC highway cameras (British Columbia, Canada), from the BC Data
  Catalogue, under the Open Government Licence - British Columbia
  (https://www2.gov.bc.ca/gov/content/data/open-data/open-government-licence-bc).
- Caltrans CCTV cameras (California), public domain
  (https://dot.ca.gov/conditions-of-use).
- Transport Department traffic cameras (Hong Kong), from DATA.GOV.HK, reuse
  allowed with the source named (https://data.gov.hk/en/terms-and-conditions).
- CITA motorway cameras (Luxembourg), under CC0
  (https://creativecommons.org/publicdomain/zero/1.0/).
- Canton of Geneva motorway cameras (SITG, Switzerland), open data
  (https://sitg.ge.ch/donnees/infomob-camera).
- Open Data Euskadi traffic cameras (Basque Country, Spain), under CC BY 4.0.
- MeteoGalicia weather cameras (Galicia, Spain), under CC BY-SA 4.0.
- Calle 30 cameras (Madrid, Spain), from datos.madrid.es, under CC BY 4.0.
- Malaga traffic cameras (Spain), under CC BY-SA 4.0.
- Vigo traffic cameras (Spain), under ODC-BY 1.0.
- Grand Lyon road cameras (CRITER, France), under the Licence Ouverte.

Only the cameras that answered with a recent picture when the file was made
are kept, with their place, name, elevation, addresses and continent. The pictures stay
on the cameras' own servers and are fetched when a camera is opened on the
map, where its source and licence are credited and linked. The file itself,
a database derived from OpenStreetMap, is under the Open Database License 1.0.

`webcams-sources.js`: the number of cameras of each source on each continent,
for the list of sources in the settings, written by the same script.

The script reads other platforms too with `--all-sources`, for a list made
for oneself: such a list is added in the settings (Weather Maps, Webcam
lists) and stays on the user's computer. Those platforms reserve their
rights, so their cameras are not shipped with the widget.

# MapLibre GL JS

`maplibre-gl/`: the library that draws the radar map (librewxr-map.html),
BSD-3-Clause (`maplibre-gl/LICENSE.txt`,
https://github.com/maplibre/maplibre-gl-js). The version is in
`maplibre-gl/VERSION`. A local copy, so the map does not download it from
unpkg.com on every new web profile (and the page can run without keeping a
disk cache).

To move to another version, from the widget's source folder:

    python3 scripts/update_map_libs.py --check      # is there a newer one?
    python3 scripts/update_map_libs.py 6.23.1       # or: latest

Then look at the radar map in Plasma before releasing: the map's own code
(`scripts/librewxr-map-src/glue-adapter*.js`) uses this library's API.
