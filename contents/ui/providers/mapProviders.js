/*
 * Copyright 2026 Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://gnu.org>.
 */


/**
 * mapProviders.js - Shared base map (background tile) definitions
 *
 * Single source of truth for the tile layers offered by the "Map background"
 * setting. Consumed by two different map engines:
 *
 *   - Leaflet (RadarWebEngineView.qml) uses tileUrlTemplate, which keeps the
 *     {s} subdomain placeholder for round-robin tile fetching.
 *   - QtLocation (ConfigMapSubPage.qml) uses singleHost, since its "osm"
 *     plugin takes one fixed host and appends {z}/{x}/{y}.png itself.
 *
 * Backgrounds come in two shapes. Raster ones carry tileUrlTemplate and go into
 * an L.tileLayer. Vector ones carry styleUrl with vector: true and go into an
 * L.maplibreGL layer instead - MapLibre renders them on a WebGL canvas that
 * Leaflet keeps in sync, so the radar overlays above them are untouched.
 *
 * `dark: true` marks the dark base maps: the radar page draws its coast and
 * border lines and its city names light on them, dark on the others.
 * `darkInk: true` keeps them dark over the weather layers all the same, and
 * gives the map's own names the look they take on the light maps there.
 *
 * All providers are free and require no API key. Attribution strings are HTML
 * because both consumers render rich text.
 *
 * Non-pragma JS - plain globals, imported with "as MapProvidersJS".
 */

var _OSM_LINK = "© <a href='https://www.openstreetmap.org/copyright'>OpenStreetMap</a> contributors";

/*
 * openstreetmap.org's own vector tiles (Shortbread schema). Their style.json,
 * fonts and sprites refuse the widget's file:// page (no CORS for it), the
 * tiles do not: the page builds the style with VersaTiles' builder (same
 * schema, fonts and sprites from VersaTiles) over these tiles.
 */
var _OSM_VECTOR_TILES = { tilejson: "3.0.0", tiles: ["https://vector.openstreetmap.org/shortbread_v1/{z}/{x}/{y}.mvt"], minzoom: 0, maxzoom: 14 };

/*
 * Deeper greens for the light VersaTiles themes (`colors` of their style
 * builder): woods, grass, parks, fields, wetlands and leisure areas about ten
 * points darker and a little more saturated than the theme's own, which fade
 * into the land under the weather layers.
 */
var _COLORFUL_GREENS = { natureWood: "#AEE08A", natureGrass: "#B4DE97", naturePark: "#BED47B", natureAgriculture: "#DAEE9F", natureWetland: "#ABDBBF", natureLeisure: "#D0E1B7" };
var _NATURAL_GREENS = { natureWood: "#99D86A", natureGrass: "#A2D57D", naturePark: "#AEC956", natureAgriculture: "#D0E788", natureWetland: "#98D1B0", natureLeisure: "#C4D9A7" };
/*
 * The colours of the raster map of openstreetmap.org (OSM Carto) for the
 * vector one, matched on screen against its tiles: woods, meadows, built-up
 * areas, salmon trunk roads, yellow secondary ones, purple borders, black
 * names. Its roads are drawn 1.3 times wider (`roadWidth`), as wide as the
 * raster's, and its names get a thin sharp halo (`labelHalo`), half seen.
 */
var _OSM_CARTO_COLORS = {
    background: "#F2EFE9", land: "#F2EFE9", water: "#AAD3DF", glacier: "#DDECEC",
    natureWood: "#ADD19E", natureGrass: "#CDEBB0", naturePark: "#C8FACC", natureAgriculture: "#EEF0D5",
    natureSand: "#F5E9C6", natureRock: "#EEE5DC", natureWetland: "#D3E6CF", natureLeisure: "#DFFCE2",
    areaResidential: "#E0DFDF", areaCommercial: "#F2DAD9", areaIndustrial: "#EBDBE8", areaWaste: "#C8C8A8",
    areaBurial: "#AACBAF", building: "#D9D0C9", buildingBg: "#C4B6AB", roadStreet: "#FFFFFF",
    roadStreetBg: "#BBBBBB", roadMotorway: "#E892A2", roadMotorwayBg: "#DC2A67", roadTrunk: "#F9B29C",
    roadTrunkBg: "#C84E2F", roadSecondary: "#F7FABF", roadSecondaryBg: "#707D05", transitRail: "#707070",
    transitSubway: "#999999", transitFoot: "#FA8072", boundary: "#8D618B", boundaryDisputed: "#C2A3C1",
    label: "#000000", labelHalo: "#FFFFFF99", labelWater: "#4D80B3"
};
/*
 * The same palette through the filter that makes "osm-dark" out of the
 * raster tiles (MapLibre's raster shader with hue 180, brightness 0.9 to 0,
 * contrast -0.1, saturation -0.2), every colour of the style computed, so
 * the vector map matches it. Road casings brought 70 % of the way to their
 * road: the raster's are hairlines, the inverted dark ones turned bright.
 */
var _OSM_CARTO_DARK_COLORS = {
    background: "#1C1A16", land: "#1C1A16", water: "#233D45", glacier: "#182222",
    natureWood: "#445B3A", natureGrass: "#334721", naturePark: "#1E3E20", natureAgriculture: "#242614",
    natureSand: "#302812", natureRock: "#26211B", natureWetland: "#283425", natureLeisure: "#162918",
    areaResidential: "#262525", areaCommercial: "#2E1E1E", areaIndustrial: "#251B23", areaWaste: "#484833",
    areaBurial: "#3E5341", siteConstruction: "#5151511A", siteEducation: "#49490020", siteHospital: "#A03D3D1A",
    siteDanger: "#FF5E5E4D", sitePrison: "#130C121A", siteParking: "#201E1C", siteSports: "#18161326",
    building: "#36312C", buildingBg: "#4E453E", roadStreet: "#0B0B0B", roadStreetBg: "#1C1C1C",
    roadMotorway: "#6A323D", roadMotorwayBg: "#81374B", roadTrunk: "#603224", roadTrunkBg: "#7C4434",
    roadSecondary: "#2C2E07", roadSecondaryBg: "#535624", transitRail: "#7F7F7F", transitSubway: "#5E5E5E",
    transitCycle: "#0C1216", transitFoot: "#8D3E35", boundary: "#7E627D", boundaryDisputed: "#4C384C",
    label: "#DADADA", labelHalo: "#0B0B0B99", labelShield: "#0B0B0B", labelSymbol: "#87858A",
    labelPoi: "#87878766", labelHousenumber: "#D4D1CF4D", labelWater: "#517293"
};
/*
 * The town, region and country names of these two maps (`labels`), set by
 * eye in the widget, over the weather or not: bold dark ink a little bigger
 * on the light one, plain mid grey bigger still on the dark one, both in a
 * soft halo faintly seen.
 */
var _OSM_CARTO_NAMES = { color: "#141414", halo: "rgba(255, 255, 255, 0.3)", haloWidth: 1.3, regionHaloWidth: 1, haloBlur: 0.8, bold: true, size: 1.15 };
var _OSM_CARTO_DARK_NAMES = { color: "#8f8f8f", halo: "rgba(0, 0, 0, 0.3)", haloWidth: 1.3, regionHaloWidth: 1, haloBlur: 0.8, bold: false, size: 1.38 };
/*
 * The colours of CyclOSM (its palette.mss and road-colors.mss) for the
 * vector map: pinkish land, beige primary roads, grey motorways where bikes
 * may not go, dark country borders, cycle ways in its deep blue.
 */
var _CYCLOSM_COLORS = {
    background: "#EEE5DC", land: "#EEE5DC", water: "#8ECBEB", glacier: "#DDECEC",
    natureWood: "#95BD84", natureGrass: "#E2EECB", naturePark: "#C2DEBD", natureAgriculture: "#FBF0E3",
    natureSand: "#F5E9C6", natureRock: "#EEE5DC", natureWetland: "#C8D7AB", natureLeisure: "#BCD7B7",
    areaResidential: "#FAF0E7", areaCommercial: "#DED8DD", areaIndustrial: "#E4DCD3", areaWaste: "#C5C3C3",
    areaBurial: "#D6DED2", building: "#E4DFDB", buildingBg: "#CEC5BE", roadStreet: "#F6F6F6",
    roadStreetBg: "#888888", roadMotorway: "#D4D4D4", roadMotorwayBg: "#F6F6F6", roadTrunk: "#F4DFC3",
    roadTrunkBg: "#D8B267", roadSecondary: "#F6F8D2", roadSecondaryBg: "#B1BB5D", transitRail: "#888888",
    transitSubway: "#999999", transitCycle: "#0000CE", transitFoot: "#7A5B36", boundary: "#333333",
    boundaryDisputed: "#888888", label: "#222222", labelHalo: "#FFFFFFA8", labelWater: "#557A8D"
};
// Its names: near black, small and plain, in a white halo of 1 px at two thirds.
var _CYCLOSM_NAMES = { color: "#222222", halo: "rgba(255, 255, 255, 0.66)", haloWidth: 1, regionHaloWidth: 0.8, haloBlur: 0, bold: false, size: 0.9 };
/*
 * Its roads and paths, matched on screen against its tiles: the small
 * streets, service roads and paths shown a zoom level earlier (the raster
 * draws one level more detailed), trunk roads grey like the motorways
 * (no bikes), tracks dark green and dashed with no casing, paths teal,
 * footways brown.
 */
var _CYCLOSM_ROADS = [
    { layers: "^(tunnel-|bridge-)?street-(minor|minor-bicycle|service|livingstreet|pedestrian)(:outline)?$", paint: { "line-opacity": 1 } },
    { layers: "^(tunnel-|bridge-)?street-trunk(-link)?$", paint: { "line-color": "#D4D4D4" } },
    { layers: "^(tunnel-|bridge-)?street-trunk(-link)?:outline$", paint: { "line-color": "#ABABAB" } },
    { layers: "^(tunnel-|bridge-)?street-track:outline$", layout: { visibility: "none" } },
    { layers: "^(tunnel-|bridge-)?street-track$", paint: { "line-opacity": 1, "line-color": "#114021", "line-dasharray": [4, 1.5],
        "line-width": ["interpolate", ["linear"], ["zoom"], 12, 0.6, 14, 1, 16, 1.6, 18, 3] } },
    { layers: "^(tunnel-|bridge-)?way-path$", paint: { "line-opacity": 1, "line-color": "#007360", "line-dasharray": [2, 1.5],
        "line-width": ["interpolate", ["linear"], ["zoom"], 12, 0.6, 14, 0.9, 16, 1.4, 18, 3] } },
    { layers: "^(tunnel-|bridge-)?way-(footway|steps)$", paint: { "line-opacity": 1, "line-color": "#7A5B36", "line-dasharray": [2, 1.5],
        "line-width": ["interpolate", ["linear"], ["zoom"], 12, 0.6, 14, 0.9, 16, 1.4, 18, 3] } },
    { layers: "^(tunnel-|bridge-)?way-cycleway$", paint: { "line-opacity": 1 } },
    // Land covers shown as early as the tiles carry them, at once.
    { layers: "^land-forest$", minzoom: 5, paint: { "fill-opacity": 1 } },
    { layers: "^land-(commercial|industrial|residential|agriculture|waste|sand)$", minzoom: 8, paint: { "fill-opacity": 1 } },
    { layers: "^land-(grass|vegetation|wetland|rock|park|garden|leisure)$", minzoom: 9, paint: { "fill-opacity": 1 } },
    // Thin grey borders.
    { layers: "^boundary-country$", paint: { "line-color": "#6E6E6E", "line-width": ["interpolate", ["linear"], ["zoom"], 3, 0.5, 10, 1.6] } },
    { layers: "^boundary-country:outline$", paint: { "line-opacity": 0.4 } },
    { layers: "^boundary-state$", paint: { "line-color": "#9A9A9A", "line-width": ["interpolate", ["linear"], ["zoom"], 7, 0.5, 10, 1] } },
    { layers: "^boundary-state:outline$", paint: { "line-opacity": 0.3 } }
];
// The satellite's: plain white, a little bigger, in a dark soft halo seen
// enough to read them over the busy imagery.
var _SATELLITE_NAMES = { color: "#FFFFFF", halo: "rgba(0, 0, 0, 0.55)", haloWidth: 1.3, regionHaloWidth: 1, haloBlur: 0.8, bold: false, size: 1.15 };
/*
 * The colours of the Humanitarian map (HOT's HDM-CartoCSS palette.mss):
 * off-white land, grey-green woods, mauve motorways, old-rose primary
 * roads, sand secondary ones, slate country borders, dark names.
 */
var _HOT_COLORS = {
    background: "#F7F6F1", land: "#F7F6F1", water: "#90CCCB", glacier: "#ECF0F1",
    natureWood: "#B2C29D", natureGrass: "#E8ECDC", naturePark: "#D0DCAE", natureAgriculture: "#DEDDBE",
    natureSand: "#EEE5B2", natureRock: "#E8E4DA", natureWetland: "#E3E9E2", natureLeisure: "#D0DCAE",
    areaResidential: "#EEECE3", areaCommercial: "#EFEEEA", areaIndustrial: "#D7C8CB", areaWaste: "#DEDDBE",
    areaBurial: "#D6DED2", building: "#DCD7D7", buildingBg: "#C6C1C1", roadStreet: "#F7F6F1",
    roadStreetBg: "#DEDDD9", roadMotorway: "#A098B0", roadMotorwayBg: "#86799E", roadTrunk: "#D2938E",
    roadTrunkBg: "#BD847F", roadSecondary: "#E9CBB0", roadSecondaryBg: "#D2B79E", transitRail: "#999999",
    transitSubway: "#AAAAAA", transitFoot: "#BFA286", boundary: "#537076", boundaryDisputed: "#A59C9B",
    label: "#222222", labelHalo: "#FFFFFFA8", labelWater: "#42908F"
};
// Its meadows, fields and woods from zoom 7 as its tiles have them, its
// roads single lines until zoom 10.
var _HOT_ROADS = [
    { layers: "^land-(agriculture|grass|vegetation|forest|park|leisure|wetland)$", minzoom: 7, paint: { "fill-opacity": 1 } },
    { layers: "^(tunnel-|bridge-)?street-(motorway|trunk|primary|secondary)(-link)?:outline$", minzoom: 10 }
];
var _HOT_NAMES = { color: "#222222", halo: "rgba(255, 255, 255, 0.66)", haloWidth: 1, regionHaloWidth: 0.8, haloBlur: 0, bold: false, size: 1 };
/*
 * The colours of OpenTopoMap (its own vector style, otm_layers.json): grey
 * land, pale green woods, cyan water with blue rivers, orange motorways,
 * yellow main roads, every road edged in black, violet borders.
 */
var _OTM_COLORS = {
    background: "#EEEEEE", land: "#EEEEEE", water: "#A3DDE8", glacier: "#FFFFFF",
    natureWood: "#CCE599", natureGrass: "#EEEEEE", naturePark: "#C2F3A2", natureAgriculture: "#EEEEEE",
    natureSand: "#F2E8B6", natureRock: "#E4E0DA", natureWetland: "#D8ECDF", natureLeisure: "#C2F3A2",
    areaResidential: "#DADADA", areaCommercial: "#DADADA", areaIndustrial: "#DADADA", areaWaste: "#DADADA",
    areaBurial: "#C8DCB8", building: "#333333", buildingBg: "#000000", roadStreet: "#FFFFFF",
    roadStreetBg: "#000000", roadMotorway: "#FB9E2A", roadMotorwayBg: "#000000", roadTrunk: "#FDFD4F",
    roadTrunkBg: "#000000", roadSecondary: "#FDFD4F", roadSecondaryBg: "#000000", transitRail: "#000000",
    transitSubway: "#555555", transitFoot: "#000000", boundary: "#CE60EF", boundaryDisputed: "#CE60EF",
    label: "#000000", labelHalo: "#FFFFFF", labelWater: "#0000FF"
};
var _OTM_NAMES = { color: "#000000", halo: "rgba(255, 255, 255, 1)", haloWidth: 1.5, regionHaloWidth: 1.5, haloBlur: 0, bold: false, size: 1 };
// Its rivers blue, its borders violet and see-through, its tracks dashed black.
var _OTM_ROADS = [
    { layers: "^water-(river|canal)$", minzoom: 6, paint: { "line-color": "#0000FF", "line-opacity": 1,
        "line-width": ["interpolate", ["linear"], ["zoom"], 6, 0.7, 12, 2, 16, 5] } },
    { layers: "^water-(stream|ditch)$", minzoom: 11, paint: { "line-color": "#0000FF", "line-opacity": 1,
        "line-width": ["interpolate", ["linear"], ["zoom"], 11, 0.4, 12, 0.6, 16, 1.5] } },
    { layers: "^boundary-(country|state)$", paint: { "line-color": "rgba(206, 96, 239, 0.8)" } },
    { layers: "^boundary-(country|state):outline$", layout: { visibility: "none" } },
    { layers: "^(tunnel-|bridge-)?street-track:outline$", layout: { visibility: "none" } },
    { layers: "^(tunnel-|bridge-)?street-track$", paint: { "line-color": "#000000", "line-dasharray": [6, 6],
        "line-width": ["interpolate", ["linear"], ["zoom"], 12, 0.4, 14, 0.7, 16, 1.2] } },
    { layers: "^(tunnel-|bridge-)?way-(path|footway|steps)$", paint: { "line-color": "#000000", "line-dasharray": [3, 3],
        "line-width": ["interpolate", ["linear"], ["zoom"], 12, 0.3, 14, 0.6, 16, 1] } },
    { layers: "^land-forest$", minzoom: 5, paint: { "fill-opacity": 1 } },
    // Its secondary roads from zoom 8, as its tiles have them.
    { layers: "^(tunnel-|bridge-)?street-secondary(-link)?(:outline)?$", minzoom: 8, paint: { "line-opacity": 1 } }
];
var _MUTED_GREENS = { natureWood: "#BBDAA5", natureGrass: "#BFD9AD", naturePark: "#C4D19D", natureAgriculture: "#D9E4B3", natureWetland: "#B8D7C4", natureLeisure: "#D0DBC1" };

var MAP_BACKGROUNDS = {
    /*
     * The vector tiles openstreetmap.org serves itself (Shortbread schema,
     * VersaTiles "colorful" style), under the OSMF vector tile usage policy.
     * The raster tiles stay for what cannot draw vector: the location picker
     * (QtLocation), a machine without WebGL, the time before MapLibre loads.
     */
    "osm-standard": {
        styleUrl: "https://vector.openstreetmap.org/styles/shortbread/colorful.json",
        vector: true,
        versatiles: { builder: "osm", roadWidth: 1.3, labelHalo: { width: 0.6, blur: 0 }, labels: _OSM_CARTO_NAMES, options: { theme: "colorful", colors: _OSM_CARTO_COLORS, urls: { osm: _OSM_VECTOR_TILES } } },
        tileUrlTemplate: "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png",
        singleHost: "https://tile.openstreetmap.org/",
        maxZoom: 19,
        attribution: _OSM_LINK
    },
    // The raster tiles of openstreetmap.org, to compare with the vector map.
    "osm-standard-raster": {
        tileUrlTemplate: "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png",
        singleHost: "https://tile.openstreetmap.org/",
        maxZoom: 19,
        attribution: _OSM_LINK
    },
    "osm-humanitarian": {
        tileUrlTemplate: "https://{s}.tile.openstreetmap.fr/hot/{z}/{x}/{y}.png",
        singleHost: "https://a.tile.openstreetmap.fr/hot/",
        maxZoom: 20,
        attribution: _OSM_LINK + " | Tiles style by <a href='https://www.hotosm.org/'>HOT</a>"
    },
    // The Humanitarian map drawn from the OSM vector tiles in its colours.
    "osm-humanitarian-vector": {
        styleUrl: "https://vector.openstreetmap.org/styles/shortbread/colorful.json",
        vector: true,
        versatiles: { builder: "osm", labelHalo: { width: 0.6, blur: 0 }, labels: _HOT_NAMES, overrides: _HOT_ROADS,
                      // Its land cover at zoom 6, where the OSM tiles have none.
                      lowLand: { maxzoom: 7, opacity: 0.85, kinds: { forest: "#B2C29D", farmland: "#DEDDBE", grassland: "#E8ECDC" } },
                      options: { theme: "colorful", colors: _HOT_COLORS, urls: { osm: _OSM_VECTOR_TILES } } },
        relief: true,
        maxZoom: 19,
        attribution: _OSM_LINK + " | Style: <a href='https://www.hotosm.org/'>HOT</a> | Relief: <a href='https://registry.opendata.aws/terrain-tiles/'>Terrain Tiles</a> | Land cover at low zoom: <a href='https://esa-worldcover.org/'>ESA WorldCover</a>"
    },
    "cyclosm": {
        tileUrlTemplate: "https://{s}.tile-cyclosm.openstreetmap.fr/cyclosm/{z}/{x}/{y}.png",
        singleHost: "https://a.tile-cyclosm.openstreetmap.fr/cyclosm/",
        maxZoom: 20,
        attribution: _OSM_LINK + " | Tiles style by <a href='https://www.cyclosm.org/'>CyclOSM</a>"
    },
    // CyclOSM drawn from the OSM vector tiles in its own colours, with its
    // relief (multiplied, strong when zoomed out) and its blue cycle ways.
    "cyclosm-vector": {
        styleUrl: "https://vector.openstreetmap.org/styles/shortbread/colorful.json",
        vector: true,
        versatiles: { builder: "osm", roadWidth: 1.3, labelHalo: { width: 0.6, blur: 0 }, labels: _CYCLOSM_NAMES, overrides: _CYCLOSM_ROADS,
                      // Its woods at zoom 6, where the OSM tiles have none.
                      lowLand: { maxzoom: 7, opacity: 0.75, kinds: { forest: "#95BD84" } },
                      options: { theme: "colorful", colors: _CYCLOSM_COLORS, urls: { osm: _OSM_VECTOR_TILES } } },
        cycle: true,
        cycleColor: "#0000CE",
        // The cycle and mountain bike routes of Waymarked Trails, in
        // CyclOSM's colours: international magenta, national purple,
        // regional violet blue (from zoom 8), local blue (from 11); every
        // MTB route orange red. Its opacities by zoom (routes.mss), its
        // thin lines up to zoom 10 from the tiles of the level below at
        // half size (detail), which also bring the regional routes at 8
        // as CyclOSM has them. Route labels in boxes of the network's
        // colour with light text (shields), dropped where drawn smaller,
        // one tile in three keeping its own (CyclOSM spaces them widely).
        cycleRoutes: "https://tile.waymarkedtrails.org/cycling/{z}/{x}/{y}.png",
        cycleRoutesColors: [["#B20303", "#FF00FF"], ["#152EEC", "#AA00FF"], ["#F59D06", "#5500FF", 8], ["#7D31C6", "#0000FF", 11]],
        mtbRoutes: "https://tile.waymarkedtrails.org/mtb/{z}/{x}/{y}.png",
        mtbRoutesColors: [["#152EEC", "#D15000"], ["#7D31C6", "#D15000", 11], ["#B20303", "#D15000"], ["#F59D06", "#D15000", 8]],
        // Waymarked draws the local MTB routes from tile zoom 12: zoom 11
        // is made of those too.
        cycleRoutesLook: { opacity: [[0, 0.75], [8, 0.6], [11, 0.25]], halo: 0.3, detail: [[0, 1], [11, 0]], shields: true, shieldText: "#F6F6F6", shieldEvery: 3 },
        mtbRoutesLook: { opacity: [[0, 0.75], [8, 0.6], [11, 0.5]], halo: 0.3, detail: [[0, 1], [12, 0]], shields: true, shieldText: "#F6F6F6", shieldEvery: 3 },
        relief: true,
        reliefExaggeration: [[5, 0.35], [8, 0.5], [10, 0.7], [12, 0.95]],
        reliefShade: { shadow: ["interpolate", ["linear"], ["zoom"], 8, "rgba(50, 45, 40, 0.6)", 12, "rgba(50, 45, 40, 0.8)"],
                       highlight: "rgba(255, 255, 255, 0.3)", accent: "rgba(50, 45, 40, 0.4)" },
        // Its orange contour lines: every 50 and 100 m from zoom 11, 20 m
        // from 12, 10 m from 13; heights on the major ones from 14.
        contours: { color: "#C45700", labelColor: "#FFA970", labelHalo: "rgba(0, 0, 0, 0.3)",
                    thresholds: { 11: [50, 100], 12: [20, 100], 13: [10, 50] } },
        maxZoom: 19,
        attribution: _OSM_LINK + " | Style: <a href='https://www.cyclosm.org/'>CyclOSM</a> | Cycle and MTB routes: <a href='https://waymarkedtrails.org/'>Waymarked Trails</a> | Relief and contours: <a href='https://registry.opendata.aws/terrain-tiles/'>Terrain Tiles</a> | Woods at low zoom: <a href='https://esa-worldcover.org/'>ESA WorldCover</a>"
    },
    "opentopomap": {
        tileUrlTemplate: "https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png",
        singleHost: "https://a.tile.opentopomap.org/",
        maxZoom: 17,
        attribution: _OSM_LINK + ", SRTM | © <a href='https://opentopomap.org/'>OpenTopoMap</a> (CC-BY-SA)"
    },
    /*
     * OpenTopoMap drawn from the OSM vector tiles in the colours of its own
     * vector style: the land tinted by height when zoomed out (colorRelief,
     * as its tiles do), its relief and orange contour lines.
     */
    "opentopomap-vector": {
        styleUrl: "https://vector.openstreetmap.org/styles/shortbread/colorful.json",
        vector: true,
        darkInk: true,
        versatiles: { builder: "osm", labelHalo: { width: 0.6, blur: 0 }, labels: _OTM_NAMES, overrides: _OTM_ROADS,
                      options: { theme: "colorful", colors: _OTM_COLORS, urls: { osm: _OSM_VECTOR_TILES } } },
        relief: true,
        reliefExaggeration: [[5, 0.8], [9, 0.7], [12, 0.8]],
        reliefShade: { shadow: "rgba(45, 49, 0, 0.75)", highlight: "rgba(255, 255, 255, 0.35)", accent: "rgba(45, 49, 0, 0.35)" },
        colorRelief: { maxzoom: 9, colors: [[1, "#117803"], [100, "#48A245"], [300, "#E7DA9E"], [1500, "#A14300"], [3000, "#821E1E"], [4000, "#6E6E6E"], [5000, "#FFFFFF"]] },
        contours: { color: "rgba(196, 87, 0, 0.7)", labelColor: "#BC7E55", labelHalo: "rgba(255, 255, 255, 0.5)",
                    thresholds: { 10: [50, 1000], 11: [20, 500], 12: [10, 100] } },
        maxZoom: 17,
        attribution: _OSM_LINK + " | Style: <a href='https://opentopomap.org/'>OpenTopoMap</a> (CC-BY-SA) | Relief and contours: <a href='https://registry.opendata.aws/terrain-tiles/'>Terrain Tiles</a>"
    },
    /*
     * The dark basemap LibreWXR itself moved to when CARTO closed its keyless
     * tiles: plain OSM raster recoloured in CSS. `invert` tells the consumer
     * to put the filter class on the base layer's own container, never on the
     * tile pane, which radar and overlays share in RainViewer.
     *
     * It is the only dark background that needs no WebGL. The OpenFreeMap
     * dark styles are vector, so a machine without a GL context falls back to
     * raster and loses every dark option without this one.
     */
    "osm-dark": {
        tileUrlTemplate: "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png",
        singleHost: "https://tile.openstreetmap.org/",
        maxZoom: 19,
        invert: true,
        dark: true,
        attribution: _OSM_LINK
    },
    // The look of "osm-dark" drawn from the OSM vector tiles; the inverted
    // raster without WebGL.
    "osm-dark-vector": {
        styleUrl: "https://vector.openstreetmap.org/styles/shortbread/colorful.json",
        vector: true,
        versatiles: { builder: "osm", roadWidth: 1.3, labelHalo: { width: 0.6, blur: 0 }, labels: _OSM_CARTO_DARK_NAMES, options: { theme: "colorful", colors: _OSM_CARTO_DARK_COLORS, urls: { osm: _OSM_VECTOR_TILES } } },
        tileUrlTemplate: "https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png",
        singleHost: "https://tile.openstreetmap.org/",
        maxZoom: 19,
        invert: true,
        dark: true,
        attribution: _OSM_LINK
    },
    // The dark style of the OSM vector tiles.
    "osm-eclipse": {
        styleUrl: "https://vector.openstreetmap.org/styles/shortbread/eclipse.json",
        vector: true,
        darkInk: true,
        versatiles: { builder: "osm", options: { theme: "colorful-dark", urls: { osm: _OSM_VECTOR_TILES } } },
        dark: true,
        maxZoom: 19,
        attribution: _OSM_LINK
    },
    /*
     * The OSM vector map with its cycle ways in strong blue (`cycle`), and
     * the cycle routes of Waymarked Trails over it (`cycleRoutes`).
     */
    "osm-cycle": {
        styleUrl: "https://vector.openstreetmap.org/styles/shortbread/colorful.json",
        vector: true,
        versatiles: { builder: "osm", options: { theme: "colorful", colors: _COLORFUL_GREENS, urls: { osm: _OSM_VECTOR_TILES } } },
        cycle: true,
        cycleRoutes: "https://tile.waymarkedtrails.org/cycling/{z}/{x}/{y}.png",
        maxZoom: 19,
        attribution: _OSM_LINK + " | Cycle routes: <a href='https://cycling.waymarkedtrails.org/'>Waymarked Trails</a>"
    },
    /*
     * VersaTiles (free public server, no key, no guarantee): OSM vector
     * tiles in their own styles. `versatiles` is what the page gives their
     * style builder (vendor/versatiles-style.js), for the labels in the
     * widget's language; `styleUrl` is the ready-made style without it.
     */
    "versatiles-muted": {
        styleUrl: "https://tiles.versatiles.org/assets/styles/muted/style.json",
        vector: true,
        versatiles: { builder: "osm", options: { theme: "muted", colors: _MUTED_GREENS } },
        maxZoom: 19,
        attribution: _OSM_LINK + " | Tiles by <a href='https://versatiles.org/'>VersaTiles</a>"
    },
    "versatiles-natural-relief": {
        styleUrl: "https://tiles.versatiles.org/assets/styles/natural/style.json",
        vector: true,
        versatiles: { builder: "osm", options: { theme: "natural", colors: _NATURAL_GREENS } },
        relief: true,
        maxZoom: 19,
        attribution: _OSM_LINK + " | Tiles by <a href='https://versatiles.org/'>VersaTiles</a> | Relief: <a href='https://registry.opendata.aws/terrain-tiles/'>Terrain Tiles</a>"
    },
    // Sentinel-2 over the world, national orthophotos where there are some;
    // the names of the OSM vector map over it (`namesFrom`).
    "versatiles-satellite": {
        styleUrl: "https://tiles.versatiles.org/assets/styles/satellite/style.json",
        vector: true,
        darkInk: true,
        versatiles: { builder: "satellite", labels: _SATELLITE_NAMES, options: {} },
        dark: true,
        // The imagery stays bright on the night side: a deeper night here only.
        nightScale: 1.5,
        namesFrom: "https://vector.openstreetmap.org/styles/shortbread/colorful.json",
        relief: true,
        reliefTiles: "https://tiles.versatiles.org/tiles/elevation-raster/{z}/{x}/{y}",
        reliefTileSize: 512,
        reliefMaxZoom: 12,
        reliefExaggeration: [[6, 0.35], [9, 0.5], [12, 0.85]],
        maxZoom: 19,
        attribution: _OSM_LINK + " | Imagery: <a href='https://versatiles.org/sources/'>VersaTiles sources</a> (Copernicus Sentinel-2, IGN...) | Relief: © <a href='https://mapterhorn.com/'>Mapterhorn</a>"
    },
    "openfreemap-positron": {
        styleUrl: "https://tiles.openfreemap.org/styles/positron",
        vector: true,
        maxZoom: 20,
        attribution: _OSM_LINK + " | Tiles by <a href='https://openfreemap.org/'>OpenFreeMap</a>"
    },
    "openfreemap-liberty": {
        styleUrl: "https://tiles.openfreemap.org/styles/liberty",
        vector: true,
        maxZoom: 20,
        attribution: _OSM_LINK + " | Tiles by <a href='https://openfreemap.org/'>OpenFreeMap</a>"
    },
    // Liberty with the relief shaded by the page from open elevation tiles
    // (AWS Terrain Tiles, Terrarium encoding): `relief: true`.
    "openfreemap-liberty-relief": {
        styleUrl: "https://tiles.openfreemap.org/styles/liberty",
        vector: true,
        relief: true,
        maxZoom: 20,
        attribution: _OSM_LINK + " | Tiles by <a href='https://openfreemap.org/'>OpenFreeMap</a> | Relief: <a href='https://registry.opendata.aws/terrain-tiles/'>Terrain Tiles</a>"
    },
    "openfreemap-fiord": {
        styleUrl: "https://tiles.openfreemap.org/styles/fiord",
        vector: true,
        darkInk: true,
        dark: true,
        maxZoom: 20,
        attribution: _OSM_LINK + " | Tiles by <a href='https://openfreemap.org/'>OpenFreeMap</a>"
    },
    "openfreemap-dark": {
        styleUrl: "https://tiles.openfreemap.org/styles/dark",
        vector: true,
        darkInk: true,
        dark: true,
        maxZoom: 20,
        attribution: _OSM_LINK + " | Tiles by <a href='https://openfreemap.org/'>OpenFreeMap</a>"
    }
};

var DEFAULT_MAP_BACKGROUND = "osm-standard";

/**
 * "auto" is the shipped default: the widget picks the background instead of
 * the user. Maps that have a light/dark theme of their own (LibreWXR) resolve
 * it against that theme, which reproduces exactly what they did before this
 * setting existed; maps that have no theme (RainViewer) get the standard OSM
 * tiles they always used.
 */
var AUTO_MAP_BACKGROUND = "auto";

/** Ids offered by the "Map background" picker, in display order. */
var MAP_BACKGROUND_ORDER = ["auto",
    "osm-standard", "osm-standard-raster", "osm-dark", "osm-dark-vector", "osm-eclipse",
    "osm-humanitarian", "osm-humanitarian-vector", "versatiles-muted",
    "cyclosm", "cyclosm-vector", "osm-cycle",
    "opentopomap", "opentopomap-vector", "versatiles-natural-relief",
    "versatiles-satellite",
    "openfreemap-positron", "openfreemap-liberty", "openfreemap-liberty-relief", "openfreemap-fiord", "openfreemap-dark"];

/**
 * Resolve a background id to its definition.
 *
 * @param id         one of MAP_BACKGROUND_ORDER; anything unknown falls back
 *                   to the default background
 * @param themeHint  "dark" or "light", only consulted for "auto"; omit it on
 *                   maps that have no theme of their own
 */
function resolveMapBackground(id, themeHint) {
    if (id === AUTO_MAP_BACKGROUND)
        return MAP_BACKGROUNDS[themeHint === "dark" ? "openfreemap-dark"
                               : themeHint === "light" ? "openfreemap-liberty-relief" : DEFAULT_MAP_BACKGROUND];
    return MAP_BACKGROUNDS[id] || MAP_BACKGROUNDS[DEFAULT_MAP_BACKGROUND];
}

/** True for backgrounds that need MapLibre GL rather than a raster tile layer. */
function isVectorBackground(p) {
    return !!(p && p.vector && p.styleUrl);
}
