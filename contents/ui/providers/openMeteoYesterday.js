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
.pragma library
.import "../js/core/debug.js" as Dbg

/*
 * The past week and today from Open-Meteo, for the "Recent Days" card when Open-Meteo is the selected
 * provider (the others: providers/yesterday.js). All days come from the same source, so a difference
 * is a change in the weather and not between two forecast models. One request, kept for 30 minutes.
 */

var TTL_MS = 30 * 60000;
var FAILED_TTL_MS = 5 * 60000;
var _cache = {};     // url -> { t, data }   (data null = failed)
var _waiting = {};   // url -> [callbacks]

function url(latitude, longitude, timezone) {
    return "https://api.open-meteo.com/v1/forecast?latitude=" + Number(latitude).toFixed(4)
        + "&longitude=" + Number(longitude).toFixed(4)
        + "&timezone=" + encodeURIComponent(timezone && timezone.length > 0 ? timezone : "auto")
        + "&past_days=7&forecast_days=1"
        + "&daily=temperature_2m_max,temperature_2m_min,temperature_2m_mean,wind_speed_10m_max,precipitation_sum"
        + "&hourly=temperature_2m";
}

function _num(v) {
    return (v === null || v === undefined || v === "" || !isFinite(Number(v))) ? NaN : Number(v);
}

/** { yesterday: { date, maxC, minC, avgC, windKmh, precipMm, hours: {HH: tempC} }, today: {...},
 *    past: [the days up to yesterday, oldest first], utcOffsetSeconds }, or null when the answer lacks
 *    yesterday or today. */
function parse(d) {
    var days = d && d.daily && d.daily.time;
    if (!days || days.length < 2)
        return null;
    function day(i) {
        var out = {
            date: days[i],
            maxC: _num((d.daily.temperature_2m_max || [])[i]),
            minC: _num((d.daily.temperature_2m_min || [])[i]),
            avgC: _num((d.daily.temperature_2m_mean || [])[i]),
            windKmh: _num((d.daily.wind_speed_10m_max || [])[i]),
            precipMm: _num((d.daily.precipitation_sum || [])[i]),
            hours: {}
        };
        var times = (d.hourly && d.hourly.time) || [];
        for (var k = 0; k < times.length; ++k)
            if (String(times[k]).slice(0, 10) === out.date)
                out.hours[String(times[k]).slice(11, 13)] = _num((d.hourly.temperature_2m || [])[k]);
        return out;
    }
    var past = [];
    for (var n = 0; n < days.length - 1; ++n)
        past.push(day(n));
    return { yesterday: past[past.length - 1], today: day(days.length - 1), past: past, utcOffsetSeconds: _num(d.utc_offset_seconds) };
}

/** callback(data | null) */
function fetch(latitude, longitude, timezone, callback) {
    var u = url(latitude, longitude, timezone);
    var hit = _cache[u];
    if (hit && Date.now() - hit.t < (hit.data ? TTL_MS : FAILED_TTL_MS)) {
        callback(hit.data);
        return;
    }
    if (_waiting[u]) {
        _waiting[u].push(callback);
        return;
    }
    _waiting[u] = [callback];
    function done(data) {
        _cache = {};     // one place at a time is enough
        _cache[u] = { t: Date.now(), data: data };
        var list = _waiting[u] || [];
        delete _waiting[u];
        list.forEach(function (f) {
            // a view that was closed meanwhile must not stop the others
            try {
                f(data);
            } catch (e) {
                Dbg.log("Yesterday", "a caller is gone: " + e);
            }
        });
    }
    var req = Dbg.xhr("Open-Meteo Yesterday", "daily + hourly");
    req.open("GET", u);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        var data = null;
        if (req.status === 200) {
            try {
                data = parse(JSON.parse(req.responseText));
            } catch (e) {
                Dbg.warn("Yesterday", "unreadable answer -", e);
            }
        } else {
            Dbg.warn("Yesterday", "request failed, HTTP " + req.status);
        }
        done(data);
    };
    req.send();
}
