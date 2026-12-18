// ==========================================================================
// Glue script 1: query-param parsing + widget globals (BEFORE the engine).
// ==========================================================================
var PARAMS = new URLSearchParams(window.location.search);

function paramNum(name, fallback) {
  var v = parseFloat(PARAMS.get(name));
  return isNaN(v) ? fallback : v;
}

// Contract defaults: lat/lon (0), zoom (7 clamped 3..13), server, hour12,
// locale, strings, bglist, bg, layer, color (rounded 0..12), arrows, theme.
var LAT = paramNum('lat', 0);
var LON = paramNum('lon', 0);
var INIT_ZOOM = Math.max(3, Math.min(13, paramNum('zoom', 7)));
var API_BASE = PARAMS.get('server') || 'https://api.librewxr.net';
var HOUR12 = PARAMS.get('hour12') === '1';
var SYS_LOCALE = PARAMS.get('locale') || undefined;

var STRINGS = {};
try { STRINGS = JSON.parse(PARAMS.get('strings') || '{}'); } catch (e) {}

function tr(key, fallback) {
  return STRINGS[key] || fallback;
}

var BG_LIST = [];
try { BG_LIST = JSON.parse(PARAMS.get('bglist') || '[]'); } catch (e) {}

// "auto" resolves against the current map theme; an explicit id stays put.
function bgEntry(id) {
  for (var i = 0; i < BG_LIST.length; i++) {
    if (BG_LIST[i].id === id) return BG_LIST[i];
  }
  return null;
}

// Fallback tiles for the (unexpected) case where QML sent no choices at all.
// Keyless vendor vector styles cannot serve as the raster fallback: they need
// MapLibre, and without a WebGL context there is nothing to draw. The dark
// entry is the OpenFreeMap Dark vector style with the standard OSM raster
// tiles as the stand-in until MapLibre has loaded (or if it never does); the
// light entry is plain OSM-standard raster tiles.
var FALLBACK_BG = {
  dark: {
    id: 'auto',
    styleUrl: 'https://tiles.openfreemap.org/styles/dark',
    vector: true,
    dark: true,
    // Raster stand-in used until MapLibre has loaded, and if it never does.
    url: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
    attribution: '&copy; <a href="https://openstreetmap.org">OpenStreetMap</a> contributors | Tiles by <a href="https://openfreemap.org/">OpenFreeMap</a> | <a href="https://librewxr.net/">LibreWXR</a>'
  },
  light: {
    id: 'auto',
    url: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
    attribution: '&copy; <a href="https://openstreetmap.org">OpenStreetMap</a> contributors | <a href="https://librewxr.net/">LibreWXR</a>'
  }
};

function resolveBg(id, theme) {
  if (id === 'auto') {
    var themed = bgEntry(theme === 'dark' ? 'osm-eclipse' : 'openfreemap-liberty-relief') ||
      (theme === 'dark' ? null : bgEntry('osm-standard'));
    return themed || FALLBACK_BG[theme] || FALLBACK_BG.dark;
  }
  return bgEntry(id) || FALLBACK_BG[theme] || FALLBACK_BG.dark;
}

// WebGL: MapLibre needs it (the vector base maps, the whole MapLibre page).
var webglOk = null;
function hasWebGL() {
  if (webglOk !== null) return webglOk;
  if (PARAMS.get('webgl') === '0') return (webglOk = false);   // test knob
  try {
    var c = document.createElement('canvas');
    webglOk = !!(c.getContext('webgl2') || c.getContext('webgl'));
  } catch (e) {
    webglOk = false;
  }
  return webglOk;
}

// Map projection on the MapLibre page: 'flat' (Web Mercator) or 'globe'.
var PROJECTION_INIT = PARAMS.get('proj') === 'globe' ? 'globe' : 'flat';
// Day and night on the MapLibre page; on unless the widget says no.
var DAYNIGHT_INIT = PARAMS.get('night') !== '0';
// Glow of the globe's atmosphere, in percent; the adapter reads and bounds it.
var GLOW_INIT = PARAMS.get('glow');
// Darkness of the deep night, in percent of black; the adapter reads and bounds it.
var NIGHTDEPTH_INIT = PARAMS.get('nightdepth');
// Brightness of the lights of the towns at night, in percent (0 for none).
var LIGHTS_INIT = PARAMS.get('lights');
// Points of the lights of the towns: those a cell of full light gets.
var LIGHTS_DENSITY_INIT = PARAMS.get('lightsdensity');
var RIM_INIT = PARAMS.get('rim');
// The Moon around the globe: its distance in Earth radii, its size as a
// multiple of the real Moon's; the adapter reads and bounds them.
var MOON_DIST_INIT = PARAMS.get('moondist');
var MOON_SIZE_INIT = PARAMS.get('moonsize');
// What the map prepares while hidden: 'none', 'first' (the latest image) or
// 'all' (the whole animation).
var PREPARE_MODE = /^(first|all)$/.test(PARAMS.get('prepare')) ? PARAMS.get('prepare') : 'none';
var ARROWS_ON = PARAMS.get('arrows') === '1';
var ACTIVE_LAYER = PARAMS.get('layer') || 'radar';   // 'radar' | 'satellite' | 'both'
var CELLS_INIT = PARAMS.get('cells') || '';
var ALERTS_INIT = PARAMS.get('alerts') === '1';
var SMOOTH_INIT = PARAMS.get('smooth') === null ? true : PARAMS.get('smooth') === '1';
var SNOW_INIT = PARAMS.get('snow') === null ? true : PARAMS.get('snow') === '1';
var FORMAT_INIT = PARAMS.get('format') || 'webp';
var TILESIZE_INIT = PARAMS.get('tilesize') || 'auto';
var CURRENT_COLOR = Math.max(0, Math.min(12, Math.round(paramNum('color', 10))));
var ACTIVE_THEME = PARAMS.get('theme') === 'light' ? 'light' : 'dark';
var BG_CURRENT = PARAMS.get('bg') || 'auto';

// The page ships a generic UI font stack (-apple-system, Segoe UI, Roboto...),
// none of which is what Plasma is using, so the toolbar and its dropdowns end
// up in a different typeface from the rest of the widget. QML passes the
// theme's font family; feed it to --font-ui, which the viewer stylesheet
// already keys off. Quoted because family names carry spaces.
(function () {
  var family = (PARAMS.get('font') || '').trim();
  if (!family) return;
  var stack = '"' + family.replace(/"/g, '') + '", "Noto Sans", sans-serif';
  var style = document.createElement('style');
  style.textContent = ':root { --font-ui: ' + stack + '; }';
  document.head.appendChild(style);
})();

// Wind layer (glue-wind.js): on/off, frame rate and elevation weighting are
// test knobs seeded from the URL; the QML side only drives on/off.
var WIND_ON = PARAMS.get('wind') === '1';
var WIND_FPS = Math.max(4, Math.min(30, paramNum('windfps', 10)));
var WIND_MAX_FPS = Math.max(WIND_FPS, Math.min(30, paramNum('windmaxfps', 20)));
var WIND_LINE_WIDTH = paramNum('windwidth', 1);   // CSS px, clamped by the layer
var WIND_DENSITY = paramNum('winddensity', 1);   // particle density factor, 1 = one per 300 px2
var WIND_PALETTE_PARAM = PARAMS.get('windpalette') || '';   // 8 "max:rrggbb", empty: the default palette
var WIND_RELIEF = PARAMS.get('windrelief') !== '0';
var WIND_LEVEL = PARAMS.get('windlevel') === '700hPa' ? '700hPa' : '10m';
// Test knobs, never set by the widget: another base for the Open-Meteo API
// (a caching proxy, so tests spare the quota) and for the open-data files.
var WIND_API_BASE = PARAMS.get('omapi') || '';
var WIND_FILES_BASE = PARAMS.get('omfiles') || '';

// Temperature layer (glue-temp-layer.js, MapLibre page only): on/off, the
// palette ("t:rrggbb" with t in °C; empty: the vivid one), the opacity in
// percent, the band width (0: smooth) and the unit of the bands and legend.
var TEMP_ON = PARAMS.get('temp') === '1';
// Coasts and borders over the color layers; on unless the widget says no.
var LINES_INIT = PARAMS.get('lines') !== '0';
// Their width, a factor (0.5 to 3) on the one drawn by default.
var LINES_WIDTH_INIT = PARAMS.get('lineswidth');
// The names of the big cities over the color layers; on unless the widget says no.
var CITIES_INIT = PARAMS.get('cities') !== '0';
// The place search's button, on unless the widget says no; the distance
// scale: 'metric', 'imperial' or 'off'.
var SEARCH_INIT = PARAMS.get('search') !== '0';
var SCALE_INIT = PARAMS.get('scale') || 'metric';
// The Sun and the Moon around the globe, from the widget's settings.
var SKY_INIT = PARAMS.get('sky') !== '0';
var TEMP_PALETTE_PARAM = PARAMS.get('temppalette') || '';
var TEMP_OPACITY = PARAMS.get('tempopacity');
var TEMP_STEP = PARAMS.get('tempstep');
var TEMP_UNIT = PARAMS.get('tempunit') === 'F' ? 'F' : 'C';
// The widget's wind unit, for the readout under the pointer (Ctrl).
var WIND_UNIT = ['kmh', 'ms', 'kn', 'mph'].indexOf(PARAMS.get('windunit')) >= 0 ? PARAMS.get('windunit') : 'kmh';

