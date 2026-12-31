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
 * alertTypes.js - the alert type numbers and the keyword classifier.
 *
 * 1-11 are the MeteoAlarm awareness types (12, rain-flood, is folded into 10
 * by NotificationManager). 0 means "unknown": it is always notified and gets
 * the generic warning icon.
 *
 * 101 and up are the "Others" types for hazards that MeteoAlarm has no number
 * for (mostly US / non-European events). They start at 101 so that they can
 * never clash with a number a feed sends in its own awareness_type parameter.
 *
 * Keep the list in ConfigNotifyAlertsTab.qml (alertTypeList / alertTypeListOthers)
 * and TextHelpers.alertTypeGlyph() in step with this file.
 */
.pragma library

var WIND = 1, SNOW_ICE = 2, THUNDERSTORM = 3, FOG = 4, HIGH_TEMP = 5, LOW_TEMP = 6,
    COASTAL = 7, FOREST_FIRE = 8, AVALANCHE = 9, RAIN = 10, FLOOD = 11;

var TORNADO = 101, TROPICAL_CYCLONE = 102, TSUNAMI = 103, EARTHQUAKE = 104,
    VOLCANO = 105, DUST_STORM = 106, HAIL = 107, AIR_QUALITY = 108, MARINE = 109;

// Ordered specific → generic: the first rule that matches wins, so a flood
// alert that also talks about "rain" is a flood, and a "Severe Thunderstorm
// Warning" that mentions hail and wind gusts stays a thunderstorm. Word
// boundaries matter: a bare "ice" would match "notice", "service", "advice".
var _RULES = [
    [TORNADO,          /\b(tornado(es)?|funnel clouds?|waterspouts?)\b/],
    [TROPICAL_CYCLONE, /\b(hurricanes?|typhoons?|cyclones?|tropical (storm|cyclone|depression|disturbance))\b/],
    [TSUNAMI,          /\btsunamis?\b/],
    [EARTHQUAKE,       /\b(earthquakes?|seismic|aftershocks?)\b/],
    [VOLCANO,          /\b(volcan\w*|ash ?fall|ash cloud)\b/],
    [DUST_STORM,       /\b((dust|sand) ?storms?|blowing (dust|sand)|dust advisory|haboob)\b/],
    [THUNDERSTORM,     /\b(thunder\w*|lightning)\b/],
    [HAIL,             /\bhail\w*\b/],
    [SNOW_ICE,         /\b(blizzards?|snow\w*|ice|icy|sleet|freezing (rain|drizzle|fog)|winter (storm|weather))\b/],
    [AVALANCHE,        /\bavalanches?\b/],
    [MARINE,           /\b(gale|small craft|hazardous seas|special marine|marine (weather|warning))\b/],
    [COASTAL,          /\b(coastal|storm surge|surf|rip currents?|beach hazards?|seiche)\b/],
    [FOREST_FIRE,      /\b(\w*fires?|red flag)\b/],
    [AIR_QUALITY,      /\b(smoke|air quality|air stagnation|haze)\b/],
    [FOG,              /\bfog\b/],
    [HIGH_TEMP,        /\bheat/],
    [LOW_TEMP,         /\b(cold|freeze|freezing|frost|chill)\b/],
    [FLOOD,            /\bfloods?(ing)?\b/],
    [RAIN,             /\b(rain\w*|showers?|monsoon)\b/],
    [WIND,             /\b(winds?|gusts?|squalls?)\b/]
];

/**
 * Alert type number for free alert text, or 0 when nothing matches (non-English
 * feeds fall back to 0). Callers try the event name first, then the headline,
 * then the description, so a short, authoritative text decides when it can.
 */
function awarenessFromText(text) {
    var t = String(text || "").toLowerCase();
    if (!t) return 0;
    for (var i = 0; i < _RULES.length; i++) {
        if (_RULES[i][1].test(t)) return _RULES[i][0];
    }
    return 0;
}

/** Same, trying each of the given texts in turn (first non-zero result wins). */
function awarenessFromTexts(texts) {
    for (var i = 0; i < texts.length; i++) {
        var n = awarenessFromText(texts[i]);
        if (n) return n;
    }
    return 0;
}
