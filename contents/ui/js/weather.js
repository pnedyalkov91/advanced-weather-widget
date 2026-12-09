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
 * weather.js - Pure weather utility functions
 *
 * .pragma library: No Qt APIs, no i18n, no QML-specific globals.
 * All functions take explicit parameters so callers remain in full control.
 * Import via: import "js/weather.js" as W
 *
 * Unit strings (km/h, hPa, ...) are marked with I18N_NOOP so xgettext extracts
 * them; formatWind()/formatPressure() return the English key, and the QML
 * caller is responsible for wrapping it in i18n() before display.
 */
.pragma library

function I18N_NOOP(s) { return s; }

// ── "Not supported" sentinel ─────────────────────────────────────────────────
//
// Numeric weather fields are normally NaN when a value is simply not loaded yet
// (transient) - formatters render that as "--". Some providers, however, never
// expose a given field at all (e.g. BBC has no precipitation amount and no
// per-hour UV index). Those providers set the field to NOT_SUPPORTED so the
// formatters can render a distinct, honest "N/A" instead of "--".
var NOT_SUPPORTED = -9999;
function isNotSupported(v) { return v === NOT_SUPPORTED; }

/**
 * Magnus-formula dew-point approximation.
 * T in °C, rh in % → dew point in °C (rounded to 1 decimal), NaN if unusable.
 * Shared helper so providers that lack a native dew point (BBC, met.no, …)
 * can derive one from temperature + humidity.
 */
function dewPoint(T, rh) {
    if (isNaN(T) || isNaN(rh) || rh <= 0)
        return NaN;
    var b = 17.67, c = 243.5;
    var gamma = Math.log(rh / 100.0) + (b * T) / (c + T);
    return Math.round((c * gamma) / (b - gamma) * 10) / 10;
}

// ── Open-Meteo national high-resolution models ───────────────────────────────
//
// Open-Meteo re-hosts the official national weather models. Passing the right
// `models=` value to the SAME forecast endpoint yields the official per-country
// high-resolution forecast (e.g. DWD ICON for Germany, Météo-France AROME for
// France) - same JSON shape, so no parsing changes are needed.
//
// Every value below was verified against the live API to return a non-null
// `current` block (temperature_2m + weather_code + wind + humidity) AND a
// multi-day `daily.temperature_2m_max`. Where a `_seamless` variant exists it is
// preferred: it blends the high-res short-range model (best near-term accuracy)
// with the provider's global model for the long tail, giving both accuracy and
// the full forecast horizon.
//
// Countries whose national model does NOT return usable `current` data
// (Australia's ACCESS, Korea's LDPS/GDPS/KMA-seamless all come back null via
// Open-Meteo) are intentionally omitted → they fall back to Open-Meteo's
// default global "best_match", i.e. the widget's previous behaviour.
//
// Keyed by ISO 3166-1 alpha-2 country code (uppercase).
var OPEN_METEO_COUNTRY_MODELS = {
    // DWD ICON - Germany + immediate Central-European neighbours the 2km
    // ICON-D2 domain covers well (Austria, Switzerland handled separately below).
    "DE": "dwd_icon_seamless",
    "AT": "dwd_icon_seamless",   // GeoSphere Austria has no usable OM current model; ICON-D2 covers Austria
    "PL": "dwd_icon_seamless",
    "CZ": "dwd_icon_seamless",
    "BE": "dwd_icon_seamless",
    "LU": "dwd_icon_seamless",

    // Météo-France AROME/ARPEGE
    "FR": "meteofrance_seamless",

    // UK Met Office (UKV 2km near-term)
    "GB": "ukmo_seamless",
    "IE": "ukmo_seamless",

    // NOAA - GFS seamless includes HRRR (3km CONUS) in the near term
    "US": "gfs_seamless",

    // MeteoSwiss ICON-CH (1-2km, Alpine)
    "CH": "meteoswiss_icon_seamless",
    "LI": "meteoswiss_icon_seamless",

    // MET Norway Nordic (1km) - covers the Nordics + Baltic
    "NO": "metno_seamless",
    "SE": "metno_seamless",
    "FI": "metno_seamless",

    // Environment Canada GEM HRDPS (2.5km)
    "CA": "gem_seamless",

    // CMA GRAPES (China) - no seamless variant; direct global model returns data
    "CN": "cma_grapes_global",

    // JMA MSM (Japan, 5km)
    "JP": "jma_seamless",

    // KNMI HARMONIE-AROME (Netherlands, 2km)
    "NL": "knmi_seamless",

    // DMI HARMONIE-AROME (Denmark + surrounding Europe, 2km)
    "DK": "dmi_seamless",

    // ItaliaMeteo ARPAE ICON-2I (Italy, 2km) - no seamless variant
    "IT": "italia_meteo_arpae_icon_2i"
};

/**
 * Resolves the Open-Meteo `models=` value to use for a given config setting and
 * location country.
 *
 * @param {string} setting     The `openMeteoModel` config value:
 *                             "auto"    → pick the national model by country;
 *                             "default" → force the global best_match;
 *                             "<id>"    → force a specific model id.
 * @param {string} countryCode ISO-3166 alpha-2 (any case); used only for "auto".
 * @returns {string} A model id, or "" meaning "add no models= param" (best_match).
 */
function resolveOpenMeteoModel(setting, countryCode) {
    var s = (setting || "auto").trim();
    if (s === "default" || s === "best_match")
        return "";                       // no models= param → global best_match
    if (s !== "auto" && s.length > 0)
        return s;                        // explicit user override
    var cc = (countryCode || "").toUpperCase();
    return OPEN_METEO_COUNTRY_MODELS[cc] || "";   // "" → fall back to best_match
}

/** Builds the "&models=<id>" URL fragment, or "" when best_match should be used. */
function openMeteoModelParam(setting, countryCode) {
    var m = resolveOpenMeteoModel(setting, countryCode);
    return m ? "&models=" + m : "";
}

// Display metadata for each national model id: the issuing weather service's
// name (shown in the footer) and its homepage. Keyed by Open-Meteo model id.
var OPEN_METEO_MODEL_INFO = {
    "dwd_icon_seamless":            { name: "DWD",               url: "https://www.dwd.de" },
    "meteofrance_seamless":         { name: "Météo-France",      url: "https://meteofrance.com" },
    "ukmo_seamless":                { name: "UK Met Office",     url: "https://www.metoffice.gov.uk" },
    "gfs_seamless":                 { name: "NOAA U.S.",         url: "https://www.weather.gov" },
    "meteoswiss_icon_seamless":     { name: "MeteoSwiss",        url: "https://www.meteoswiss.admin.ch" },
    "metno_seamless":               { name: "MET Norway",        url: "https://www.met.no" },
    "gem_seamless":                 { name: "GEM Canada",        url: "https://weather.gc.ca" },
    "cma_grapes_global":            { name: "CMA",               url: "https://www.cma.gov.cn" },
    "jma_seamless":                 { name: "JMA",               url: "https://www.jma.go.jp" },
    "knmi_seamless":                { name: "KNMI Nederlands",   url: "https://www.knmi.nl" },
    "dmi_seamless":                 { name: "DMI Danmark",       url: "https://www.dmi.dk" },
    "italia_meteo_arpae_icon_2i":   { name: "ItaliaMeteo",       url: "https://www.agenziaitaliameteo.it" }
};

/**
 * Returns { name, url } describing the active national high-resolution model
 * for the given config setting + country, or null when the plain global
 * best_match is in use (nothing extra to show in the footer).
 */
function openMeteoModelInfo(setting, countryCode) {
    var m = resolveOpenMeteoModel(setting, countryCode);
    return m && OPEN_METEO_MODEL_INFO[m] ? OPEN_METEO_MODEL_INFO[m] : null;
}

// ── Wind direction ──────────────────────────────────────────────────────────

/**
 * Converts a compass abbreviation ("N", "NNE", "SW", …) to degrees.
 * Used by providers (e.g. BBC) that report wind direction as text.
 * Returns NaN for unknown/empty input.
 */
var _COMPASS_DEGREES = {
    "N": 0, "NNE": 22.5, "NE": 45, "ENE": 67.5,
    "E": 90, "ESE": 112.5, "SE": 135, "SSE": 157.5,
    "S": 180, "SSW": 202.5, "SW": 225, "WSW": 247.5,
    "W": 270, "WNW": 292.5, "NW": 315, "NNW": 337.5,
    // Spanish 8-point abbreviations (AEMET's "direccion" wind field). N/NE/E/
    // SE/S are shared with the English table above; only the western points
    // differ (Oeste/Suroeste/Noroeste vs. West/Southwest/Northwest).
    "O": 270, "SO": 225, "NO": 315
};
function compassToDegrees(abbr) {
    if (!abbr) return NaN;
    var v = _COMPASS_DEGREES[String(abbr).toUpperCase().trim()];
    return (v === undefined) ? NaN : v;
}

/**
 * Maps wind degrees to a wi-font directional arrow glyph (16-point compass).
 * Glyphs are not sequential so a lookup table is used.
 * F060=N, F0D1=NNE, F05E=NE,  F05E=ENE,
 * F061=E, F05B=ESE, F05B=SE,  F05B=SSE,
 * F05C=S, F05A=SSW, F05A=SW,  F059=WSW,
 * F059=W, F05D=WNW, F05D=NW,  F05D=NNW
 */
function windDirectionGlyph(degrees) {
    if (isNaN(degrees) || degrees === null || degrees === undefined)
        return "\uF059"; // wi-wind fallback
        var glyphs = [
            "\uF060", // N
            "\uF05E", // NNE
            "\uF05E", // NE
            "\uF05E", // ENE
            "\uF061", // E
            "\uF05B", // ESE
            "\uF05B", // SE
            "\uF05B", // SSE
            "\uF05C", // S
            "\uF05A", // SSW
            "\uF05A", // SW
            "\uF059", // WSW
            "\uF059", // W
            "\uF05D", // WNW
            "\uF05D", // NW
            "\uF05D"  // NNW
        ];
        var idx = Math.floor(((degrees + 11.25) % 360) / 22.5) % 16;
        return glyphs[idx];
}

/**
 * Returns the wi-direction SVG filename stem (e.g. "direction-up-right")
 * for use as: Qt.resolvedUrl("../icons/wi-" + W.windDirectionSvgStem(deg) + ".svg")
 */
function windDirectionSvgStem(degrees) {
    if (isNaN(degrees) || degrees === null || degrees === undefined)
        return "strong-wind";
    var mapping = [
        "up", "up-right", "up-right", "up-right",
        "right", "down-right", "down-right", "down-right",
        "down", "down-left", "down-left", "down-left",
        "left", "up-left", "up-left", "up-left"
    ];
    var idx16 = Math.floor(((degrees + 11.25) % 360) / 22.5) % 16;
    return "direction-" + mapping[idx16];
}

/**
 * Returns the Meteocons wind-direction compass SVG stem (e.g. "wind-direction-ne")
 * for the dynamic meteocons theme wind icon. 8-point compass; "" when no bearing.
 *
 * dirDeg (0 = N) is the meteorological convention - the direction the wind
 * is blowing FROM (matching weather.js windDirectionGlyph() and the windCompass
 * canvases). The arrow must point in the flow/TO direction (dirDeg + 180).
 * The Meteocons wind-direction-* artwork points at its named direction (e.g.
 * wind-direction-n points up toward N), so the FROM bearing is shifted +180
 * to select the icon whose arrow points along the flow.
 */
function windDirectionCompassStem(deg) {
    if (typeof deg !== "number" || !isFinite(deg)) return "";
    var d = ((((deg + 180) % 360) + 360) % 360);
    var stems = ["wind-direction-n", "wind-direction-ne", "wind-direction-e",
                 "wind-direction-se", "wind-direction-s", "wind-direction-sw",
                 "wind-direction-w", "wind-direction-nw"];
    return stems[Math.round(d / 45) % 8];
}

// ── WMO code table 4677 (present weather, ww 00-99) ─────────────────────────

/**
 * The widget has its own text and icons for these WMO 4677 codes. Open-Meteo
 * only ever returns a subset, but other providers (Pirate Weather, OpenWeather,
 * WeatherAPI.com, ...) map to the rest.
 *
 * Every other ww code (00-99) is folded onto the nearest of these by
 * wmoCanonicalCode(), so ANY WMO code displays a sensible text and icon.
 * Every consumer (text, KDE icon, bundled SVG, custom-icon key, panel glyph,
 * notifications) calls wmoCanonicalCode() first and then only has to know the
 * codes in this list.
 */
var WMO_NATIVE_CODES = [
    0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 13, 14, 18, 19,
    36, 38, 39, 45, 48,
    51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 68, 69,
    71, 73, 75, 76, 77, 78, 79,
    80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90,
    95, 96, 97, 98, 99
];

var _WMO_ALIASES = {
    8: 7,                                   // dust/sand whirls          -> blowing dust or sand
    11: 45, 12: 45,                         // shallow fog               -> fog
    15: 14, 16: 14,                         // precipitation in the distance / near the station
    17: 95,                                 // thunder heard, no precip  -> thunderstorm
    // 20-29: "during the preceding hour, not at the time of observation"
    20: 51, 21: 61, 22: 71, 23: 68, 24: 66, 25: 80, 26: 85, 27: 89, 28: 45, 29: 95,
    30: 9, 31: 9, 32: 9, 33: 9, 34: 9, 35: 9, // slight/severe duststorm or sandstorm
    37: 36,                                 // heavy drifting snow       -> drifting snow
    40: 45, 41: 45, 42: 45, 43: 45, 44: 45, 46: 45, 47: 45, // fog variants (sky visible/invisible, thinning/thickening)
    49: 48,                                 // fog depositing rime, sky invisible
    50: 51, 52: 53, 54: 55,                 // intermittent drizzle      -> continuous drizzle of same intensity
    58: 61, 59: 63,                         // drizzle and rain          -> rain
    60: 61, 62: 63, 64: 65,                 // intermittent rain         -> continuous rain of same intensity
    70: 71, 72: 73, 74: 75,                 // intermittent snowfall     -> continuous snowfall of same intensity
    91: 61, 92: 63,                         // rain now, thunder in the preceding hour
    93: 71, 94: 73                          // snow/hail now, thunder in the preceding hour
};

/**
 * Folds any WMO 4677 code onto a code the widget has text and icons for
 * (see WMO_NATIVE_CODES). Values that are not WMO codes (-1 = unknown, NaN,
 * out of range) are returned unchanged so existing "unknown" handling works.
 */
function wmoCanonicalCode(code) {
    var c = Number(code);
    if (!isFinite(c) || c < 0 || c > 99 || Math.floor(c) !== c) return code;
    return _WMO_ALIASES.hasOwnProperty(c) ? _WMO_ALIASES[c] : c;
}

// ── Plasma/Breeze theme icon names ──────────────────────────────────────────

/**
 * Returns a KDE icon name for a WMO weather code.
 *
 * Maps every WMO 4677 code (00-99) to the best matching icon from the
 * Breeze icon theme, using proper day/night variants wherever they exist.
 *
 * symbolic: when true, appends "-symbolic" so the active icon theme
 *   serves the monochrome variant (standard Plasma convention).
 */
function weatherCodeToIcon(code, night, symbolic) {
    var n = (night !== undefined) ? night : false;
    var s = (symbolic === true) ? "-symbolic" : "";
    var d = n ? "night" : "day";

    code = wmoCanonicalCode(code);
    if (code < 0)   return "weather-none-available";

    // 0 - Clear sky
    if (code === 0)
        return (n ? "weather-clear-night" : "weather-clear") + s;

    // 1 - Mainly clear
    if (code === 1)
        return (n ? "weather-few-clouds-night" : "weather-few-clouds") + s;

    // 2 - Partly cloudy
    if (code === 2)
        return "weather-clouds-" + d + s;

    // 3 - Overcast 
    if (code === 3)
        return "weather-many-clouds" + s;

    // 4 - Smoke, 5 - Haze, 10 - Mist (WMO table 4677; not Open-Meteo outputs,
    // but reported by several other providers). Breeze has no dedicated icons
    // for them, so they share the fog icon; only the text differs.
    // 45, 48 - Fog / rime fog
    // 6 - Dust, 7 - Blowing dust or sand, 9 - Dust/sandstorm: Breeze has no dust
    // or sand icon; they reduce visibility like fog, so they share the fog icon.
    if (code === 4 || code === 5 || code === 6 || code === 7 || code === 9 ||
            code === 10 || code === 45 || code === 48)
        return "weather-fog" + s;

    // 13 - Lightning, no thunder heard / 97 - Heavy thunderstorm
    if (code === 13 || code === 97)
        return "weather-storm-" + d + s;

    // 14 - Precipitation in sight, not (or not yet) reaching the station
    if (code === 14)
        return "weather-showers-scattered-" + d + s;

    // 18 - Squalls (sudden strong wind)
    if (code === 18)
        return (n ? "weather-clouds-wind-night" : "weather-clouds-wind") + s;

    // 19 - Funnel cloud(s) / tornado; 98 - thunderstorm with dust/sandstorm.
    // Breeze has no tornado icon, so use the storm icon.
    if (code === 19 || code === 98)
        return "weather-storm" + s;

    // 51, 53, 55 - Drizzle
    if (code === 51 || code === 53 || code === 55)
        return "weather-showers-scattered" + s; 

    // 56, 57 - Freezing drizzle
    if (code === 56 || code === 57)
        return "weather-freezing-rain" + s;

    // 61, 63, 65 - Rain 
    if (code === 61 || code === 63 || code === 65)
        return "weather-showers" + s; 

    // 66, 67 - Freezing rain
    if (code === 66 || code === 67)
        return "weather-freezing-rain" + s;

    // 68, 69 - Rain (or drizzle) and snow mixed; 83, 84 - rain and snow showers
    if (code === 68 || code === 69 || code === 83 || code === 84)
        return "weather-snow-rain" + s;

    // 71, 73, 75 - Snow fall
    if (code === 71)
        return "weather-snow-scattered" + s;
    if (code === 73 || code === 75)
        return "weather-snow" + s;

    // 36 - Drifting snow, 38 - Blowing snow, 39 - Heavy blowing snow
    if (code === 36)
        return "weather-snow-scattered" + s;
    if (code === 38 || code === 39)
        return "weather-snow" + s;

    // 76 - Diamond dust, 77 - Snow grains, 78 - Ice crystals
    if (code === 76 || code === 77 || code === 78)
        return "weather-snow-scattered" + s;

    // 79 - Ice pellets (WMO table 4677; not an Open-Meteo output, but used by
    // providers such as Pirate Weather, Tomorrow.io and WeatherAPI.com).
    // Breeze has no dedicated ice-pellet icon; weather-hail is the closest match.
    // 87, 88 - Snow pellet / small hail showers, 89, 90 - Hail showers (no thunder)
    if (code === 79 || (code >= 87 && code <= 90))
        return "weather-hail" + s;

    // 80, 81, 82 - Rain showers
    if (code === 80 || code === 81 || code === 82)
        return "weather-showers-" + d + s; // Sun/Moon + cloud + rain drops

    // 85, 86 - Snow showers ()
    if (code === 85 || code === 86)
        return "weather-snow-" + d + s; // Sun/Moon + cloud + snowflake

    // 95 - Thunderstorm
    if (code === 95)
        return "weather-storm-" + d + s;

    // 96, 99 - Thunderstorm with hail 
    if (code === 96 || code === 99)
        return "weather-storm" + s;

    return (n ? "weather-clear-night" : "weather-clear") + s;  // Fallback for unknown codes
}

// ── Provider code converters ────────────────────────────────────────────────

/** Converts an OpenWeather condition code to WMO weather code */
function openWeatherCodeToWmo(code) {
    if (code === 202 || code === 212) return 97;  // thunderstorm with heavy rain / heavy thunderstorm
    if (code >= 200 && code < 300) return 95;
    if (code >= 300 && code < 600) return 63;
    // Snow group: sleet and "rain and snow" are mixed precipitation (WMO 68/69, 83/84)
    if (code === 611)              return 69;  // sleet
    if (code === 612)              return 83;  // light shower sleet
    if (code === 613)              return 84;  // shower sleet
    if (code === 615)              return 68;  // light rain and snow
    if (code === 616)              return 69;  // rain and snow
    if (code >= 600 && code < 700) return 73;
    // Atmosphere group (7xx)
    if (code === 701)              return 10;  // mist
    if (code === 711)              return 4;   // smoke
    if (code === 721)              return 5;   // haze
    if (code === 731)              return 7;   // sand/dust whirls
    if (code === 751)              return 7;   // sand
    if (code === 761)              return 6;   // dust
    if (code === 762)              return 4;   // volcanic ash (WMO 04 covers volcanic ash)
    if (code === 771)              return 18;  // squalls
    if (code === 781)              return 19;  // tornado (funnel cloud)
    if (code >= 700 && code < 800) return 45;  // fog
    if (code === 800)              return 0;
    if (code === 801 || code === 802) return 2;
    if (code === 803 || code === 804) return 3;
    return 2;
}

/** Converts a met.no symbol_code string to WMO weather code */
function metNoSymbolToWmo(s) {
    if (!s) return 2;
    if (s.indexOf("thunder") >= 0)                          return s.indexOf("heavy") >= 0 ? 97 : 95;
    if (s.indexOf("sleet") >= 0) {                          // rain and snow mixed
        var sleetLight = s.indexOf("light") >= 0;
        if (s.indexOf("showers") >= 0)                      return sleetLight ? 83 : 84;
        return sleetLight ? 68 : 69;
    }
    if (s.indexOf("snow") >= 0)                             return 73;
    if (s.indexOf("rain") >= 0 || s.indexOf("drizzle") >= 0) return 63;
    if (s.indexOf("fog") >= 0)                              return 45;
    if (s.indexOf("clearsky") >= 0)                         return 0;
    if (s.indexOf("cloudy") >= 0)                           return 3;
    return 2;
}

/** Converts a WeatherAPI.com condition code to WMO weather code */
function weatherApiCodeToWmo(code) {
    // https://www.weatherapi.com/docs/weather_conditions.json
    switch (Number(code)) {
        case 1000: return 0;                       // Sunny / Clear
        case 1003: return 2;                       // Partly cloudy
        case 1006:                                 // Cloudy
        case 1009: return 3;                       // Overcast
        case 1030: return 10;                      // Mist
        case 1135: return 45;                      // Fog
        case 1147: return 48;                      // Freezing fog (fog depositing rime)
        case 1063: return 61;                      // Patchy rain possible
        case 1066: return 71;                      // Patchy snow possible
        case 1069: return 68;                      // Patchy sleet possible (rain and snow mixed)
        case 1072: return 56;                      // Patchy freezing drizzle possible
        case 1087: return 95;                      // Thundery outbreaks possible
        case 1114: return 38;                      // Blowing snow
        case 1117: return 39;                      // Blizzard (heavy blowing snow)
        case 1150:                                 // Patchy light drizzle
        case 1153: return 51;                      // Light drizzle
        case 1168: return 56;                      // Freezing drizzle
        case 1171: return 57;                      // Heavy freezing drizzle
        case 1180:                                 // Patchy light rain
        case 1183: return 61;                      // Light rain
        case 1186:                                 // Moderate rain at times
        case 1189: return 63;                      // Moderate rain
        case 1192:                                 // Heavy rain at times
        case 1195: return 65;                      // Heavy rain
        case 1198: return 66;                      // Light freezing rain
        case 1201: return 67;                      // Moderate or heavy freezing rain
        case 1204: return 68;                      // Light sleet (rain and snow mixed)
        case 1207: return 69;                      // Moderate or heavy sleet
        case 1210:                                 // Patchy light snow
        case 1213: return 71;                      // Light snow
        case 1216:                                 // Patchy moderate snow
        case 1219: return 73;                      // Moderate snow
        case 1222:                                 // Patchy heavy snow
        case 1225: return 75;                      // Heavy snow
        case 1237: return 79;                      // Ice pellets
        case 1240: return 80;                      // Light rain shower
        case 1243: return 81;                      // Moderate or heavy rain shower
        case 1246: return 82;                      // Torrential rain shower
        case 1249: return 83;                      // Light sleet showers (rain and snow showers)
        case 1252: return 84;                      // Moderate or heavy sleet showers
        case 1255: return 85;                      // Light snow showers
        case 1258: return 86;                      // Moderate or heavy snow showers
        case 1261:                                 // Light showers of ice pellets
        case 1264: return 79;                      // Moderate or heavy showers of ice pellets
        case 1273:                                 // Patchy light rain with thunder
        case 1276:                                 // Moderate or heavy rain with thunder
        case 1279:                                 // Patchy light snow with thunder
        case 1282: return 95;                      // Moderate or heavy snow with thunder
        default:   return 2;
    }
}

/** Converts a Pirate Weather / Dark Sky icon string to WMO weather code */
function pirateWeatherIconToWmo(icon) {
    if (!icon) return 2;
    switch (icon) {
        case "clear-day":
        case "clear-night":
            return 0;
        case "partly-cloudy-day":
        case "partly-cloudy-night":
            return 2;
        case "cloudy":
            return 3;
        case "rain":
            return 63;
        case "snow":
            return 73;
        case "sleet":
            return 79;  // Dark Sky "sleet" = ice pellets
        case "wind":
            return 2;
        case "fog":
            return 45;
        case "thunderstorm":
            return 95;
        case "hail":
            return 99;
        default:
            return 2;
    }
}

/**
 * Converts a BBC Weather (Met Office) numeric weatherType to a WMO weather code.
 * BBC uses the standard Met Office 0-30 code table; see
 * https://www.metoffice.gov.uk/services/data/datapoint/code-definitions
 */
function bbcWeatherTypeToWmo(code) {
    switch (Number(code)) {
        case 0:  // Clear sky (night)
        case 1:  // Sunny (day)
            return 0;
        case 2:  // Partly cloudy (night)
        case 3:  // Sunny intervals (day)
            return 2;
        case 5:  // Mist
            return 10;
        case 6:  // Fog
            return 45;
        case 7:  // Light cloud
            return 3;
        case 8:  // Thick cloud
            return 3;
        case 9:  // Light rain shower (night)
        case 10: // Light rain shower (day)
        case 11: // Drizzle
        case 12: // Light rain
            return 61;
        case 13: // Heavy rain shower (night)
        case 14: // Heavy rain shower (day)
        case 15: // Heavy rain
            return 63;
        case 16: // Sleet shower (night)
        case 17: // Sleet shower (day)
            return 83;  // rain and snow showers (Met Office sleet = rain and snow mixed)
        case 18: // Sleet
            return 69;  // rain and snow mixed
        case 19: // Hail shower (night)
        case 20: // Hail shower (day)
            return 89;  // hail showers
        case 21: // Hail
            return 90;
        case 22: // Light snow shower (night)
        case 23: // Light snow shower (day)
        case 24: // Light snow
            return 71;
        case 25: // Heavy snow shower (night)
        case 26: // Heavy snow shower (day)
        case 27: // Heavy snow
            return 75;
        case 28: // Thunder shower (night)
        case 29: // Thunder shower (day)
        case 30: // Thunder
            return 95;
        default:
            return 2;
    }
}

/**
 * Determines day/night from a BBC weatherType code.
 * Even codes below 30 are night variants, odd codes are day variants;
 * 0 (clear sky) is night, 1 (sunny) is day. Returns 1/0/-1.
 */
function bbcWeatherTypeIsDay(code) {
    var c = Number(code);
    if (isNaN(c)) return -1;
    if (c === 5 || c === 6 || c === 7 || c === 8) return -1; // mist/fog/cloud: ambiguous
    if (c >= 0 && c <= 30) return (c % 2 === 1) ? 1 : 0;
    return -1;
}

/**
 * Converts an AEMET "estadoCielo" sky-state code to a WMO weather code.
 * AEMET's codes are two digits (cloud amount) with an optional trailing "n"
 * for the night variant (e.g. "12", "12n") - the WMO code itself doesn't
 * encode day/night, so the suffix is stripped here and handled separately
 * by aemetSkyIsDay(). See https://www.aemet.es for the published code table;
 * this is a coarse bucketing (matching the style of the other
 * provider->WMO converters above), not a 1:1 mapping.
 */
function aemetSkyToWmo(code) {
    if (!code) return 2;
    var base = String(code).replace(/n$/i, "");
    switch (base) {
        case "11": return 0;   // Despejado (clear)
        case "12": return 1;   // Poco nuboso (mostly clear)
        case "13": return 2;   // Intervalos nubosos (cloud intervals)
        case "14": return 3;   // Nuboso (cloudy)
        case "15": return 3;   // Muy nuboso (very cloudy)
        case "16": return 3;   // Cubierto (overcast)
        case "17": return 2;   // Nubes altas (high clouds)
        case "81": return 45;  // Niebla (fog)
        case "82": return 10;  // Bruma (mist)
        case "83": return 6;   // Calima (dust haze: dust in suspension)
        default: break;
    }
    // Remaining families are "<cloud state><precip type>" 2-digit codes in
    // the 2x/3x/4x/5x/6x/7x ranges - bucket by the family (tens digit set)
    // rather than every individual cloud-amount variant.
    var n = parseInt(base, 10);
    if (isNaN(n)) return 2;
    if (n >= 23 && n <= 26) return 63;  // cloud intervals/cloudy/overcast + rain
    if (n >= 33 && n <= 36) return 73;  // ...+ snow
    if (n >= 43 && n <= 46) return 61;  // ...+ light/scattered rain ("lluvia escasa")
    if (n >= 51 && n <= 54) return 95;  // ...+ storm
    if (n >= 61 && n <= 64) return 95;  // ...+ storm and light rain
    if (n >= 71 && n <= 74) return 71;  // ...+ light/scattered snow ("nieve escasa")
    return 2;
}

/**
 * Day/night from an AEMET "estadoCielo" code's trailing "n" suffix.
 * Returns 1 (day), 0 (night), or -1 if the code carries no suffix info.
 */
function aemetSkyIsDay(code) {
    if (!code) return -1;
    return /n$/i.test(String(code)) ? 0 : 1;
}

// ── Unit formatters ─────────────────────────────────────────────────────────

/**
 * Formats a temperature value.
 * @param {number} celsius   Raw value in Celsius
 * @param {string} unit      "C" or "F"
 * @param {boolean} round    Round to integer if true
 */
function formatTemp(celsius, unit, round, showUnit) {
    if (isNaN(celsius) || celsius === null || celsius === undefined) return "--";
    var value = (unit === "F") ? (celsius * 9 / 5 + 32) : celsius;
    var numStr = round ? String(Math.round(value)) : Number(value).toFixed(1);
    if (showUnit) return numStr + " \u00B0" + unit;
    return numStr + "\u00B0"; // Unicode degree symbol
}

/** True for WMO weather codes whose icon implies some form of precipitation
 *  (drizzle/rain/showers, snow, thunderstorm). */
function isPrecipCode(code) {
    var c = wmoCanonicalCode(code);
    return (c >= 51 && c <= 69) || (c >= 71 && c <= 90) ||
        c === 95 || c === 96 || c === 97 || c === 98 || c === 99;
}

/**
 * Formats an hourly precipitation-probability percentage for display.
 * Open-Meteo's `weather_code` and `precipitation_probability` are derived
 * from different model fields and can disagree for a given hour (e.g. a
 * thunderstorm code with a 0% probability) - this is an upstream data
 * inconsistency, not a bug in how we read the API. When the icon implies
 * precipitation, floor the displayed percentage to a small nonzero value
 * so it doesn't visually contradict the icon.
 * @param {number} precipProb  Precipitation probability (0-100), may be NaN
 * @param {number} code        WMO weather code driving the hour's icon
 */
function hourlyPrecipProbText(precipProb, code) {
    if (precipProb === undefined || precipProb === null || isNaN(precipProb))
        return null;
    var pct = Math.round(precipProb);
    if (pct < 5 && isPrecipCode(code))
        pct = 5;
    return pct + "%";
}

/** English unit-label keys for wind speed; wrap in i18n() before display. */
var WIND_UNIT_LABELS = {
    mph: I18N_NOOP("mph"),
    ms:  I18N_NOOP("m/s"),
    kn:  I18N_NOOP("kn"),
    kmh: I18N_NOOP("km/h")
};

/** English unit-label keys for pressure; wrap in i18n() before display. */
var PRESSURE_UNIT_LABELS = {
    mmHg: I18N_NOOP("mmHg"),
    inHg: I18N_NOOP("inHg"),
    hPa:  I18N_NOOP("hPa")
};

/**
 * Formats a wind speed value's number only (no unit suffix).
 * @param {number} kmh   Speed in km/h
 * @param {string} unit  "kmh" | "mph" | "ms" | "kn"
 */
function formatWindValue(kmh, unit) {
    if (isNaN(kmh) || kmh === null || kmh === undefined) return "--";
    if (unit === "mph") return (kmh * 0.621371).toFixed(1);
    if (unit === "ms")  return (kmh / 3.6).toFixed(1);
    if (unit === "kn")  return (kmh * 0.539957).toFixed(1);
    return String(Math.round(kmh));
}

/** Returns the English unit-label key for the given wind unit; wrap in i18n(). */
function windUnitLabel(unit) {
    return WIND_UNIT_LABELS[unit] || WIND_UNIT_LABELS.kmh;
}

/**
 * Formats a pressure value's number only (no unit suffix).
 * @param {number} hpa   Pressure in hPa
 * @param {string} unit  "hPa" | "mmHg" | "inHg"
 */
function formatPressureValue(hpa, unit) {
    if (isNaN(hpa) || hpa === null || hpa === undefined) return "--";
    if (unit === "mmHg") return (hpa * 0.750062).toFixed(0);
    if (unit === "inHg") return (hpa * 0.02953).toFixed(2);
    return String(Math.round(hpa));
}

/**
 * Ratio between the pressure at a place's own altitude (station / "ground level" pressure, what a
 * wall barometer reads) and the same pressure reduced to sea level (what weather reports use):
 * station = seaLevel * ratio. Standard barometric formula with the air temperature; the ratio does
 * not depend on the pressure itself, so it also scales forecast and history values.
 * 1 at 0 m (or for an unusable altitude); above 1 below sea level.
 * @param {number} altM   Altitude in metres
 * @param {number} tempC  Air temperature in °C (15 when unknown)
 */
function stationPressureRatio(altM, tempC) {
    if (!isFinite(altM) || altM === 0 || Math.abs(altM) > 5000)
        return 1;
    var k = 0.0065 * altM;
    var t = isFinite(tempC) ? tempC : 15;
    return Math.pow(1 - k / (t + k + 273.15), 5.257);
}

/** Returns the English unit-label key for the given pressure unit; wrap in i18n(). */
function pressureUnitLabel(unit) {
    return PRESSURE_UNIT_LABELS[unit] || PRESSURE_UNIT_LABELS.hPa;
}

// windDirSvgFilename() removed - was a duplicate of windDirectionSvgStem().
// Callers should use windDirectionSvgStem() instead.
