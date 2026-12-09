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
 * iconResolver.js - Unified icon resolution for the weather widget
 *
 * Single source of truth for mapping weather item IDs to icons.
 * All views (Panel, Tooltip, Widget/Details, Forecast) import this module
 * instead of duplicating lookup tables.
 *
 * Resolution priority:
 *   1. KDE system icon (always tried first - works with any Plasma icon theme)
 *   2. Bundled SVG fallback (from contents/icons/<theme>/wi-<name>.svg)
 *
 * .pragma library - no Qt globals, pure JS.
 */
.pragma library
.import "weather.js" as W
.import "debug.js" as Dbg

// ── KDE system icon names ───────────────────────────────────────────────────
// These are standard Breeze/Plasma icon names that exist in most KDE themes.
var _kdeIcons = {
    temperature:  "thermometer",
    feelslike:    "thermometer",
    humidity:     "weather-humidity",
    pressure:     "weather-pressure",
    wind:         "weather-windy",
    suntimes:     "weather-clear",
    "suntimes-sunrise": "weather-sunrise",
    "suntimes-sunset":  "weather-sunset",
    sunrise:      "weather-sunrise",
    sunset:       "weather-sunset",
    dewpoint:     "raindrop",
    visibility:   "weather-fog",
    moonphase:    "weather-clear-night",
    moonrise:     "weather-clear-night",
    moonset:      "weather-clear-night",
    condition:    "weather-few-clouds",
    location:     "mark-location",
    umbrella:     "weather-showers",
    preciprate:   "weather-showers",
    precipsum:    "flood",
    uvindex:      "weather-clear",
    airquality:   "weather-many-clouds",
    alerts:       "weather-storm",
    snowcover:    "weather-snow-scattered",
    pollen:       "weather-fog",
    spaceweather: "solar-eclipse",
    datetime:     "clock"
};

// ── Bundled SVG filenames (without "wi-" prefix and ".svg" suffix) ───────────
// These map to files like: contents/icons/<theme>/wi-<stem>.svg
var _svgStems = {
    temperature:  "thermometer",
    feelslike:    "thermometer",
    humidity:     "humidity",
    pressure:     "barometer",
    wind:         "strong-wind",
    suntimes:     "sunrise",
    "suntimes-sunrise": "sunrise",
    "suntimes-sunset":  "sunset",
    sunrise:      "sunrise",
    sunset:       "sunset",
    dewpoint:     "raindrop",
    visibility:   "fog",
    moonphase:    "night-clear",
    moonrise:     "moonrise",
    moonset:      "moonset",
    condition:    "day-sunny",
    location:     "wind-deg",
    umbrella:     "umbrella",
    preciprate:   "raindrops",
    precipsum:    "flood",
    uvindex:      "hot",
    airquality:   "smog",
    alerts:       "storm-warning",
    snowcover:    "snowflake-cold",
    pollen:       "sandstorm",
    spaceweather: "solar-eclipse",
    datetime:     "time-3"
};

// ── Wi-font glyph code points ───────────────────────────────────────────────
// Used only as a last-resort fallback when neither KDE nor SVG icons work,
// or when the user explicitly selects wi-font theme for compact panel display.
var _wiGlyphs = {
    temperature:  "\uF055",
    feelslike:    "\uF053",
    humidity:     "\uF07A",
    pressure:     "\uF079",
    wind:         "\uF050",
    suntimes:     "\uF051",
    "suntimes-sunrise": "\uF051",
    "suntimes-sunset":  "\uF052",
    sunrise:      "\uF051",
    sunset:       "\uF052",
    dewpoint:     "\uF078",
    visibility:   "\uF0B6",
    moonphase:    "\uF0D0",
    moonrise:     "\uF0C9",
    moonset:      "\uF0CA",
    condition:    "\uF013",
    location:     "\uF0B1",
    umbrella:     "\uF084",
    preciprate:   "\uF04E",
    precipsum:    "\uF07C",
    uvindex:      "\uF072",
    airquality:   "\uF074",
    alerts:       "\uF0CE",
    snowcover:    "\uF076",
    pollen:       "\uF082",
    spaceweather: "\uF06E",
    datetime:     "\uF08C"
};

// ══════════════════════════════════════════════════════════════════════════════
// Public API
// ══════════════════════════════════════════════════════════════════════════════

/**
 * Resolves an icon for the given item ID.
 *
 * Returns: { type: "kde"|"svg", source: string, kdeFallback: string, isMask: bool }
 *
 * @param {string} itemId     - Logical icon ID (e.g. "humidity", "wind", "sunrise")
 * @param {int}    iconSize   - Unused, kept so existing callers keep working: the bundled
 *                              artwork is vector (one SVG per icon, no size folders) and is
 *                              rasterised by the Image/Kirigami.Icon at the size it is drawn
 * @param {string} iconsBaseDir - Resolved URL to the icons/ folder
 *                                 (e.g. Qt.resolvedUrl("../icons/") from the calling QML)
 * @param {string} svgTheme   - "kde" for KDE-first strategy, or SVG theme subfolder:
 *                               "symbolic", "flat-color", "3d-oxygen", etc.
 *                               When "kde": KDE system icon primary, symbolic SVG fallback.
 *                               Otherwise: bundled SVG primary, KDE emergency fallback.
 */
function resolve(itemId, iconSize, iconsBaseDir, svgTheme) {
    var isKde = (svgTheme === "kde");
    var theme = _themeDir(isKde ? "flat-color" : (svgTheme || "symbolic"));
    var isMask = isKde ? false : (theme === "symbolic" || theme === "symbolic-light");
    var kdeIcon = _kdeIcons[itemId] || "";
    var svgStem = _svgStems[itemId] || "";

    var svgSource = "";
    if (svgStem.length > 0 && iconsBaseDir) {
        svgSource = iconsBaseDir + theme + "/wi-" + svgStem + ".svg";
    }

    if (isKde) {
        // KDE theme: system icon primary, symbolic SVG fallback
        if (kdeIcon.length > 0)
            return { type: "kde", source: kdeIcon, svgFallback: svgSource, isMask: isMask };
        if (svgSource.length > 0)
            return { type: "svg", source: svgSource, svgFallback: "", isMask: isMask };
    } else {
        // Bundled SVG theme: SVG primary, KDE emergency fallback
        if (svgSource.length > 0)
            return { type: "svg", source: svgSource, svgFallback: "", isMask: isMask };
        if (kdeIcon.length > 0)
            return { type: "kde", source: kdeIcon, svgFallback: "", isMask: false };
    }

    return { type: "kde", source: "", svgFallback: "", isMask: false };
}

/**
 * Resolves a weather condition icon.
 * Priority: KDE system icon → bundled SVG.
 *
 * @param {int}    weatherCode - WMO weather code
 * @param {bool}   isNight     - true if nighttime
 * @param {int}    iconSize    - desired icon size
 * @param {string} iconsBaseDir - resolved URL to icons/ folder
 * @param {string} svgTheme    - SVG theme subfolder
 */
function resolveCondition(weatherCode, isNight, iconSize, iconsBaseDir, svgTheme) {
    var isKde = (svgTheme === "kde" || svgTheme === "kde-symbolic");
    var isMaskOverride = (svgTheme === "kde-symbolic");
    var theme = _themeDir(isKde ? (isMaskOverride ? "symbolic" : "flat-color") : (svgTheme || "symbolic"));
    var isMask = isKde ? isMaskOverride : (theme === "symbolic" || theme === "symbolic-light");
    var kdeIcon = _conditionKdeIcon(weatherCode, isNight);
    if (isMaskOverride && kdeIcon.length > 0) kdeIcon += "-symbolic";
    var svgStem = _conditionSvgStem(weatherCode, isNight);

    var svgSource = "";
    if (svgStem.length > 0 && iconsBaseDir) {
        svgSource = iconsBaseDir + theme + "/wi-" + svgStem + ".svg";
    }

    if (isKde) {
        if (kdeIcon.length > 0)
            return { type: "kde", source: kdeIcon, svgFallback: svgSource, isMask: isMask };
        if (svgSource.length > 0)
            return { type: "svg", source: svgSource, svgFallback: "", isMask: isMask };
    } else {
        if (svgSource.length > 0)
            return { type: "svg", source: svgSource, svgFallback: "", isMask: isMask };
        if (kdeIcon.length > 0)
            return { type: "kde", source: kdeIcon, svgFallback: "", isMask: false };
    }

    return { type: "kde", source: "weather-none-available", svgFallback: "", isMask: false };
}

/**
 * Resolves a moon phase icon.
 *
 * @param {string} moonPhaseSvgStem - e.g. "moon-alt-full" from moonphase.js
 * @param {int}    iconSize
 * @param {string} iconsBaseDir
 * @param {string} svgTheme
 */
function resolveMoonPhase(moonPhaseSvgStem, iconSize, iconsBaseDir, svgTheme) {
    var isKde = (svgTheme === "kde");
    var theme = _themeDir(isKde ? "flat-color" : (svgTheme || "symbolic"));
    var isMask = isKde ? false : (theme === "symbolic" || theme === "symbolic-light");
    var svgSource = "";
    if (moonPhaseSvgStem && iconsBaseDir) {
        svgSource = iconsBaseDir + theme + "/wi-" + moonPhaseSvgStem + ".svg";
    }

    if (isKde) {
        var moonKde = "weather-clear-night";
        return {
            type: "kde",
            source: moonKde,
            svgFallback: svgSource,
            isMask: isMask
        };
    }

    if (svgSource.length > 0) {
        return {
            type: "svg",
            source: svgSource,
            svgFallback: "",
            isMask: isMask
        };
    }

    return {
        type: "kde",
        source: "weather-clear-night",
        svgFallback: "",
        isMask: isMask
    };
}

/**
 * Resolves the wind icon.
 *
 * Meteocons-only dynamic resolution (cloned from resolveMoonPhase): when the
 * SVG theme is "meteocons" and a compass stem is available, the wind item
 * uses the directional wind-direction icons. All other themes (SVG themes,
 * kde, empty stem) delegate to resolve() so the static strong-wind behavior
 * is bit-for-bit unchanged.
 *
 * @param {string} windStem     - e.g. "wind-direction-ne" from weather.js
 * @param {int}    iconSize
 * @param {string} iconsBaseDir
 * @param {string} svgTheme
 */
function resolveWindDirection(windStem, iconSize, iconsBaseDir, svgTheme) {
    var theme = svgTheme || "symbolic";
    if (theme === "meteocons" && windStem && windStem.length > 0 && iconsBaseDir) {
        return {
            type: "svg",
            source: iconsBaseDir + "meteocons/wi-" + windStem + ".svg",
            svgFallback: "",
            isMask: false
        };
    }
    return resolve("wind", iconSize, iconsBaseDir, svgTheme);
}

/**
 * Returns the wi-font glyph for an item ID.
 * Useful for the panel compact view which still supports wi-font rendering.
 */
function wiGlyph(itemId) {
    return _wiGlyphs[itemId] || "\uF00D";
}

/**
 * Returns the KDE icon name for an item ID (or "" if none).
 */
function kdeIconName(itemId) {
    return _kdeIcons[itemId] || "";
}

/**
 * Returns the SVG stem for an item ID (without prefix/suffix).
 */
function svgStem(itemId) {
    return _svgStems[itemId] || "";
}

/**
 * Builds a full SVG URL for a given stem.
 *
 * Returns "" (never a relative string) when the stem is missing or
 * iconsBaseDir is not a file reference.  A relative "symbolic/wi-x.svg" is
 * not a file to any consumer - Kirigami.Icon treats it as a theme icon name
 * and Qt then walks every theme directory for it (and for each dash-stripped
 * variant).  The base directory has to be resolved in QML
 * (Qt.resolvedUrl("../icons/")); this pragma-library module only validates it.
 * An empty result means "draw nothing yet" - callers already treat "" that way.
 */
function svgUrl(stem, iconSize, iconsBaseDir, svgTheme) {
    var base = String(iconsBaseDir === undefined || iconsBaseDir === null ? "" : iconsBaseDir);
    if (!stem || base.length === 0 || (base.indexOf("://") < 0 && base.charAt(0) !== "/")) {
        Dbg.warn("Icons", "svgUrl: no usable icons base dir for stem '" + stem + "' (got '" + base + "') - binding evaluated before the base dir was resolved?");
        return "";
    }
    var theme = _themeDir(svgTheme || "symbolic");
    return base + theme + "/wi-" + stem + ".svg";
}

// ── KDE theme names known to be missing ──────────────────────────────────────
// Qt's icon loader does not cache negative lookups, so every WeatherIcon that
// asks the current theme for a name it lacks (Breeze has no "raindrop",
// "flood", "weather-sunrise", ...) pays the full theme-chain walk again.
// WeatherIcon records a name here the first time the theme reports it missing
// (and only when it has a bundled fallback to draw instead); later icons for
// the same name skip straight to the bundled artwork.  Module state lives for
// the life of the QML engine - a theme switched at runtime keeps drawing the
// bundled fallback for these names until plasmashell restarts, which is a
// complete, consistent set, so that is a benign degrade.
var _kdeMissing = {};

function markKdeIconMissing(name) {
    if (name)
        _kdeMissing[name] = true;
}

function isKdeIconMissing(name) {
    return _kdeMissing[name] === true;
}

// ══════════════════════════════════════════════════════════════════════════════
// Internal helpers
// ══════════════════════════════════════════════════════════════════════════════

// "symbolic-light" (the panel's light symbolic variant) has no folder of its
// own: the symbolic artwork is a single black shape (fill="currentColor") that
// is tinted at draw time with the theme's text colour, so it is already dark on
// light themes and light on dark ones.  The variant only has to pick the same
// files, and still counts as a mask (the isMask checks compare the original
// theme name / the "symbolic" folder, both true here).
function _themeDir(theme) {
    return theme === "symbolic-light" ? "symbolic" : theme;
}

// True when `code` isn't a usable WMO weather code - missing (null/undefined),
// still loading (NaN), or the widget's own "genuinely unavailable" sentinel
// (-1, used by openMeteo.js's current-conditions fetch once a code survives
// both the primary and best-match backfill still unset). WMO codes are never
// negative, so `code < 0` alone is a safe catch-all once null/NaN are also
// covered - plain `code < 0` is false for both of those (JS coerces null to
// 0 for `<`, and any comparison with NaN is false), which is exactly how a
// missing code used to slip through as "partly cloudy" (SVG theme) or even
// "thunderstorm" (NaN, SVG theme) instead of an honest "no data" icon.
function _isUnknownCode(code) {
    return code === null || code === undefined ||
        (typeof code === "number" && isNaN(code)) || code < 0;
}

// Single source of truth for the WMO -> KDE icon mapping is weather.js
// (W.weatherCodeToIcon), the same function the panel and tray use. This
// function only adds the null/NaN guard that weather.js does not have.
function _conditionKdeIcon(code, night) {
    if (_isUnknownCode(code)) return "weather-none-available";
    return W.weatherCodeToIcon(code, night ? true : false, false);
}

function _conditionSvgStem(code, night) {
    // Deliberately returns "" rather than guessing a cloud/rain stem - an
    // empty stem makes resolveCondition()'s existing SVG-primary/KDE-fallback
    // chain fall through to _conditionKdeIcon()'s "weather-none-available"
    // instead of rendering a wrong (and for NaN, alarmingly wrong -
    // thunderstorm) icon for data that simply isn't there.
    if (_isUnknownCode(code)) return "";
    // Fold every WMO 4677 code (0-99) onto the ones that have art below.
    code = W.wmoCanonicalCode(code);
    var dn = night ? "night-" : "day-";
    switch (code) {
    case 1:  return dn + "mostly-clear";
    case 2:  return dn + "partly-cloudy";
    case 4:                          // Smoke
    case 5:                          // Haze
    case 10:                         // Mist
    case 45: return "fog";
    case 6:  return "smog";          // Widespread dust in suspension
    case 7:                          // Blowing dust or sand
    case 9:  return "sandstorm";     // Dust/sandstorm in sight
    case 13: return night ? "night-alt-thunderstorm" : "day-thunderstorm"; // Lightning visible, no thunder
    case 14: return dn + "showers-light"; // Precipitation in sight, not reaching the ground
    case 18: return "strong-wind";   // Squalls
    case 19: return "storm-warning"; // Funnel cloud / tornado
    case 36: return "snow-light";    // Slight or moderate drifting snow
    case 38: return "snow-moderate"; // Blowing snow, slight or moderate
    case 39: return "snow-heavy";    // Blowing snow, heavy
    case 68: return "freezing-rain-light";    // Rain and snow mixed, slight
    case 69: return "freezing-rain-moderate"; // Rain and snow mixed, moderate or heavy
    case 76: return "snowflake-cold"; // Diamond dust / ice crystals
    case 78: return "snowflake-cold"; // Isolated star-like snow crystals
    case 48: return "rime-fog";
    case 51: return "drizzle-light";
    case 53: return "drizzle-moderate";
    case 55: return "drizzle-heavy";
    case 56: return "freezing-drizzle-light";
    case 57: return "freezing-drizzle-moderate";
    case 61: return "rain-light";
    case 63: return "rain-moderate";
    case 65: return "rain-heavy";
    case 66: return "freezing-rain-light";
    case 67: return "freezing-rain-moderate";
    case 71: return "snow-light";
    case 73: return "snow-moderate";
    case 75: return "snow-heavy";
    case 77: return "snow-grains";
    case 79: return "snow-grains";    // Ice pellets: no dedicated art, small frozen grains are the closest match
    case 80: return dn + "showers-light";
    case 81: return dn + "showers-moderate";
    case 82: return dn + "showers-heavy";
    case 85: return dn + "snow-showers-light";
    case 83: return dn + "snow-showers-light";   // Rain and snow showers, slight
    case 84: return dn + "snow-showers-heavy";   // Rain and snow showers, moderate or heavy
    case 86: return dn + "snow-showers-heavy";
    case 87:                         // Snow pellet showers
    case 88:
    case 89:                         // Hail showers (no thunder)
    case 90: return "snow-grains";
    case 95: return "storm";
    case 96: return "storm-hail-light";
    case 97: return "storm";         // Heavy thunderstorm, rain/snow, no hail
    case 98: return "storm";         // Thunderstorm with duststorm
    case 99: return "storm-hail-heavy";
    }
    // Codes outside the WMO table above: legacy ranges.
    if (code === 0)  return night ? "night-clear" : "day-sunny";
    if (code <= 2)   return night ? "night-alt-partly-cloudy" : "day-cloudy";
    if (code === 3)  return "cloudy";
    if (code <= 48)  return night ? "night-fog" : "day-fog";
    if (code <= 65)  return night ? "night-alt-rain" : "day-rain";
    if (code <= 75)  return night ? "night-alt-snow" : "day-snow";
    return night ? "night-alt-thunderstorm" : "day-thunderstorm";
}
