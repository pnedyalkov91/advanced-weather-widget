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
about 20 000 in Europe, made by `scripts/make_webcams.py` from these sources:
the OpenStreetMap objects tagged `contact:webcam` whose address is a picture
or an MJPEG stream, the public camera list of foto-webcam.eu, the public map
of Panomax, the Skaping camera pages found from its client references
(the map reads such a page for its latest picture when it is opened), the
meter.ac stations that have a camera, and the cameras of airport-bg.com and
bulgaria-hotels.com placed by hand in scripts/webcams_fixed.json, the road
cameras of national open data (Fintraffic Digitraffic, CC BY 4.0; Vegagerdin;
DGT; TfL JamCams, Powered by TfL Open Data; eismoinfo.lt; promet.si for
Slovenia; utinform.hu for Hungary), the pictures Vision-Environnement hosts
and the Roundshot cameras its list places, the WhatsUpCams camera pages,
and the Windy.com cameras that none of these covers. Only those that answered with a recent picture when the file
was made are kept. Only the place, name, elevation and addresses are kept;
the pictures stay on the cameras' own servers and are fetched when a camera
is opened on the map, where its source is credited and linked.
OpenStreetMap data (c) OpenStreetMap contributors, under the Open Database
License (https://www.openstreetmap.org/copyright).
