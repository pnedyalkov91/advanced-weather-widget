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
 * pressureGauge.js - Canvas drawing for the expandable Pressure card.
 *
 * Draws a semicircular dial over the sea-level pressure range (970-1040 hPa)
 * with a coloured progress arc and a marker dot at the current reading.
 */
.pragma library

var LO = 970;
var HI = 1040;

/** Normalised 0..1 position of an hPa value on the gauge. */
function progress(hpa) {
    if (hpa === undefined || hpa === null || isNaN(hpa)) return 0.5;
    return Math.max(0, Math.min(1, (hpa - LO) / (HI - LO)));
}

/** Qualitative band key for an hPa value: "low" | "normal" | "high". */
function band(hpa) {
    if (hpa === undefined || hpa === null || isNaN(hpa)) return "normal";
    if (hpa < 1000) return "low";
    if (hpa > 1025) return "high";
    return "normal";
}

/** Pads a 0-255 channel value to a 2-digit hex string. */
function _hx(n) {
    var s = Math.max(0, Math.min(255, Math.round(n))).toString(16);
    return s.length < 2 ? "0" + s : s;
}

/**
 * Theme-aware colour for an hPa value across the LO..HI gauge range -
 * low pressure (storm-ish) → blue/violet, normal → teal/green, high
 * (fair-weather) → warm amber. Mirrors the same multi-stop interpolation
 * pattern used by the hourly-forecast temperature trend line. Returns a
 * "#rrggbb" string usable both as a Canvas fill/strokeStyle and as a QML
 * `color` binding.
 */
function pressureColor(hpa, isDark) {
    if (hpa === undefined || hpa === null || isNaN(hpa))
        return isDark ? "#4ecdc4" : "#007070";
    var stops = isDark ? [
        { t: 970,  r: 120, g: 130, b: 255 },
        { t: 1000, r:  80, g: 190, b: 230 },
        { t: 1013, r:  78, g: 205, b: 196 },
        { t: 1025, r: 120, g: 220, b: 140 },
        { t: 1040, r: 255, g: 190, b:  90 }
    ] : [
        { t: 970,  r:  70, g:  70, b: 210 },
        { t: 1000, r:   0, g: 120, b: 190 },
        { t: 1013, r:   0, g: 112, b: 112 },
        { t: 1025, r:  40, g: 140, b:  60 },
        { t: 1040, r: 200, g: 120, b:   0 }
    ];
    var t = Math.max(LO, Math.min(HI, hpa));
    if (t <= stops[0].t) { var s0 = stops[0]; return "#" + _hx(s0.r) + _hx(s0.g) + _hx(s0.b); }
    if (t >= stops[stops.length - 1].t) { var sN = stops[stops.length - 1]; return "#" + _hx(sN.r) + _hx(sN.g) + _hx(sN.b); }
    for (var i = 1; i < stops.length; i++) {
        if (t <= stops[i].t) {
            var frac = (t - stops[i - 1].t) / (stops[i].t - stops[i - 1].t);
            var r = stops[i - 1].r + frac * (stops[i].r - stops[i - 1].r);
            var g = stops[i - 1].g + frac * (stops[i].g - stops[i - 1].g);
            var b = stops[i - 1].b + frac * (stops[i].b - stops[i - 1].b);
            return "#" + _hx(r) + _hx(g) + _hx(b);
        }
    }
    return isDark ? "#4ecdc4" : "#007070";
}

