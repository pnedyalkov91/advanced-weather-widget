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
 * providers/common.js - helpers shared by the weather and alert providers.
 *
 * Not a .pragma library on purpose: nextDateStr() uses Qt.formatDate, exactly
 * like the per-provider copies it replaces.
 */

.import "../js/core/weather.js" as Weather

/** The day after "yyyy-MM-dd", as "yyyy-MM-dd". */
function nextDateStr(dateStr) {
    var d = new Date(dateStr + "T00:00:00");
    d.setDate(d.getDate() + 1);
    return Qt.formatDate(d, "yyyy-MM-dd");
}

/**
 * Builds { "yyyy-MM-dd": hours[] } for every day from firstDate to lastDate
 * (at most 40) by calling the provider's own hourlyDay(d, W, dateStr).
 */
function hourlyDays(hourlyDay, d, W, firstDate, lastDate) {
    var map = {};
    var ds = firstDate;
    for (var guard = 0; guard < 40 && ds <= lastDate; ++guard) {
        var a = hourlyDay(d, W, ds);
        if (a && a.length)
            map[ds] = a;
        ds = nextDateStr(ds);
    }
    return map;
}

/** Dew point in °C from air temperature (°C) and relative humidity (%). */
/**
 * "HH:mm" of a moment (epoch seconds) on the clock of a place whose UTC offset is `offsetMins`.
 * Qt.formatTime would use the clock of the computer, which is wrong whenever the place is in another time zone.
 * Without a usable offset it falls back to the computer's clock (what the providers did before).
 */
function clockAtOffset(epochSec, offsetMins) {
    if (typeof offsetMins !== "number" || isNaN(offsetMins))
        return Qt.formatTime(new Date(epochSec * 1000), "HH:mm");
    var t = new Date(epochSec * 1000 + offsetMins * 60000);
    var h = t.getUTCHours(), m = t.getUTCMinutes();
    return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m;
}

function dewPoint(T, rh) {
    return Weather.dewPoint(T, rh);
}

/** Great-circle distance in km. */
function haversineKm(lat1, lon1, lat2, lon2) {
    var R = 6371;
    var dLat = (lat2 - lat1) * Math.PI / 180;
    var dLon = (lon2 - lon1) * Math.PI / 180;
    var a = Math.sin(dLat / 2) * Math.sin(dLat / 2) +
            Math.cos(lat1 * Math.PI / 180) * Math.cos(lat2 * Math.PI / 180) *
            Math.sin(dLon / 2) * Math.sin(dLon / 2);
    return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

// ── CAP alert geometry (alerts.js, fossAlerts.js) ───────────────────────────

function pointInCircle(lat, lon, circleStr) {
    var parts = circleStr.trim().split(/\s+/);
    if (parts.length < 2) return false;
    var center = parts[0].split(",");
    if (center.length < 2) return false;
    var cLat = parseFloat(center[0]);
    var cLon = parseFloat(center[1]);
    var radius = parseFloat(parts[1]);
    if (isNaN(cLat) || isNaN(cLon) || isNaN(radius)) return false;
    return haversineKm(lat, lon, cLat, cLon) <= radius;
}

function pointInPolygon(lat, lon, polygon) {
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
        var yi = polygon[i][0], xi = polygon[i][1];
        var yj = polygon[j][0], xj = polygon[j][1];
        if (((yi > lat) !== (yj > lat)) &&
            (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi)) {
            inside = !inside;
        }
    }
    return inside;
}

function parseCapPolygon(polyStr) {
    var points = [];
    var pairs = polyStr.trim().split(/\s+/);
    for (var i = 0; i < pairs.length; i++) {
        var parts = pairs[i].split(",");
        if (parts.length >= 2) {
            var lat = parseFloat(parts[0]);
            var lon = parseFloat(parts[1]);
            if (!isNaN(lat) && !isNaN(lon))
                points.push([lat, lon]);
        }
    }
    return points;
}
