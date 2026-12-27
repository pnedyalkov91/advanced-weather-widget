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
 * stormGlass.js - StormGlass current + hourly fetcher
 *
 * Non-pragma JS - accesses config via service properties.
 * StormGlass provides hourly marine and weather data. No native weather code
 * is returned, so we derive a WMO code from cloud cover, precipitation, and
 * temperature.
 * Docs: https://docs.stormglass.io/
 */

.import "../../js/core/debug.js" as Dbg
.import "../common.js" as Common
.import "../../js/network/sharedGet.js" as Shared
.import "../../js/network/refusals.js" as Refusals

/**
 * Derives a WMO weather code from cloud cover, precipitation, and temp.
 * StormGlass does not provide a native weather condition code.
 */
var _PARAMS = "airTemperature,humidity,pressure,windSpeed,windDirection,"
    + "visibility,precipitation,snowDepth,cloudCover,dewPointTemperature,gust,windSpeed80m,windSpeed100m,rain";

// The free plan allows 10 requests a day (about one per 2.4 h), yet the widget refreshes every few
// minutes. The answer is a 10-day hourly forecast and the current hour is picked out of it each
// time, so it stays correct for hours: one answer is reused for 3 h (8 requests a day at most,
// leaving a few for restarts and manual refreshes, which ask again - see refreshNow(force)).
var _REUSE_MS = 3 * 3600 * 1000;
var _SHARED_OPTS = { reuseMs: _REUSE_MS };

/** StormGlass' "pressure" is the pressure at the model's own surface (Sofia, 559 m: 943 hPa while the
 *  sea-level sources said 1014), but this widget shows sea-level pressure for every provider.
 *  Reduces it with the standard barometric formula and the location's altitude; unchanged at 0 m. */
function _seaLevelHpa(p, tempC, altM) {
    if (isNaN(p) || isNaN(altM) || altM === 0 || Math.abs(altM) > 5000)
        return p;
    var k = 0.0065 * altM;
    var t = isNaN(tempC) ? 15 : tempC;
    return p * Math.pow(1 - k / (t + k + 273.15), -5.257);
}

function _deriveWmoCode(cloudCover, precipitation, temp) {
    var cc = (cloudCover !== undefined && cloudCover !== null && !isNaN(cloudCover)) ? cloudCover : 0;
    var pr = (precipitation !== undefined && precipitation !== null && !isNaN(precipitation)) ? precipitation : 0;
    var t  = (temp !== undefined && temp !== null && !isNaN(temp)) ? temp : 10;

    if (pr > 0.1) {
        if (t <= 0) {
            if (pr > 2) return 75;   // heavy snow
            if (pr > 0.5) return 73; // moderate snow
            return 71;               // light snow
        }
        if (pr > 7.5) return 65;     // heavy rain
        if (pr > 2.5) return 63;     // moderate rain
        return 61;                   // light rain
    }
    if (cc > 80) return 3;           // overcast
    if (cc > 50) return 2;           // partly cloudy
    if (cc > 20) return 1;           // mainly clear
    return 0;                        // clear
}

/**
 * Extracts the StormGlass "sg" source value from a multi-source object.
 * Falls back to the first available source if "sg" is missing.
 */
function _val(obj) {
    if (obj === undefined || obj === null) return NaN;
    if (typeof obj === "number") return obj;
    if (obj.sg !== undefined) return obj.sg;
    // Fallback: use first available source
    var keys = Object.keys(obj);
    if (keys.length > 0) return obj[keys[0]];
    return NaN;
}

/** Extra Details values: the current hour, plus today's (local date) hours of the same answer. */
function _detailExtras(hours, c) {
    var todayKey = Qt.formatDate(new Date(), "yyyy-MM-dd");
    var today = hours.filter(function (h) {
        return Qt.formatDate(new Date(h.time), "yyyy-MM-dd") === todayKey;
    });
    function field(name) {
        return function (h) { return _val(h[name]); };
    }
    var wet = today.filter(function (h) { return _val(h.precipitation) >= 0.1; }).length;
    return Common.extras({
        gustKmh: [_val(c.gust), 3.6],
        cloudPct: _val(c.cloudCover),
        wind80Kmh: [_val(c.windSpeed80m), 3.6],
        wind100Kmh: [_val(c.windSpeed100m), 3.6],
        gustMaxKmh: [Common.maxOf(today, field("gust")), 3.6],
        windMaxKmh: [Common.maxOf(today, field("windSpeed")), 3.6],
        rainTodayMm: Common.sumOf(today, field("rain")),      // mm/h over hours = mm
        precipHours: today.length > 0 ? wet : undefined
    });
}

function fetchCurrent(service, W, chain, idx) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._sgKey();
    if (!key) {
        Dbg.log("StormGlass", "no API key set in Settings → provider skipped, trying the next one");
        service._tryProvider(chain, idx + 1);
        return;
    }

    var refused = Refusals.active("stormGlass", key);
    if (refused) {
        Refusals.logSkip("StormGlass", "fetchCurrent", refused);
        service._tryProvider(chain, idx + 1);
        return;
    }

    var params = _PARAMS;

    var url = "https://api.stormglass.io/v2/weather/point"
        + "?lat=" + service.latitude
        + "&lng=" + service.longitude
        + "&params=" + params;

    var req = Shared.xhr("StormGlass", "fetchCurrent", _SHARED_OPTS);
    req.open("GET", url);
    req.setRequestHeader("Authorization", key);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            if (Refusals.isRefusal(req.status))
                Refusals.note("stormGlass", req.status, key);
            service._tryProvider(chain, idx + 1);
            return;
        }
        try {
            var d = JSON.parse(req.responseText);
        } catch (e) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        if (!d.hours || d.hours.length === 0) {
            service._tryProvider(chain, idx + 1);
            return;
        }

        // Find the hour closest to now
        var now = Date.now();
        var bestIdx = 0;
        var bestDiff = Math.abs(new Date(d.hours[0].time).getTime() - now);
        for (var i = 1; i < d.hours.length; i++) {
            var diff = Math.abs(new Date(d.hours[i].time).getTime() - now);
            if (diff < bestDiff) {
                bestDiff = diff;
                bestIdx = i;
            }
        }

        var c = d.hours[bestIdx];
        var temp = _val(c.airTemperature);
        var cc = _val(c.cloudCover);
        var precip = _val(c.precipitation);

        var ws = _val(c.windSpeed);
        var sd = _val(c.snowDepth);
        var rawPressure = _val(c.pressure);
        var seaLevelPressure = _seaLevelHpa(rawPressure, temp, service.altitude);
        if (seaLevelPressure !== rawPressure)
            Dbg.log("StormGlass", "pressure " + Math.round(rawPressure) + " hPa is at the model's surface → "
                + Math.round(seaLevelPressure) + " hPa at sea level (altitude " + service.altitude + " m)");
        var _cur = {
            temperatureC:    temp,
            apparentC:       NaN,
            humidityPercent: _val(c.humidity),
            windKmh:         !isNaN(ws) ? ws * 3.6 : NaN,
            windDirection:   _val(c.windDirection),
            pressureHpa:     seaLevelPressure,
            pressureStationHpa: rawPressure,   // the model's own surface pressure = ground level
            dewPointC:       _val(c.dewPointTemperature),
            visibilityKm:    _val(c.visibility),
            precipMmh:       precip,
            uvIndex:         NaN,
            snowDepthCm:     !isNaN(sd) ? sd * 100 : NaN,
            weatherCode:     _deriveWmoCode(cc, precip, temp),
            isDay:           -1,
            locationUtcOffsetMins: 0,
            sunriseTimeText: "--",
            sunsetTimeText:  "--",
            dailyData:       [],
            extra:           _detailExtras(d.hours, c)
        };

        // Build daily forecast by aggregating hourly data
        var dayMap = {};
        for (var j = 0; j < d.hours.length; j++) {
            var h = d.hours[j];
            var dt = new Date(h.time);
            var ds = Qt.formatDate(dt, "yyyy-MM-dd");
            if (!dayMap[ds]) {
                dayMap[ds] = {
                    day: Qt.formatDate(dt, "ddd"),
                    dateStr: ds,
                    maxC: -Infinity,
                    minC: Infinity,
                    maxPrecip: 0,
                    avgCC: 0,
                    avgTemp: 0,
                    count: 0
                };
            }
            var entry = dayMap[ds];
            var ht = _val(h.airTemperature);
            if (!isNaN(ht)) {
                if (ht > entry.maxC) entry.maxC = ht;
                if (ht < entry.minC) entry.minC = ht;
                entry.avgTemp += ht;
            }
            var hp = _val(h.precipitation);
            if (!isNaN(hp) && hp > entry.maxPrecip) entry.maxPrecip = hp;
            var hcc = _val(h.cloudCover);
            if (!isNaN(hcc)) entry.avgCC += hcc;
            entry.count++;
        }

        var nd = [];
        var dateKeys = Object.keys(dayMap).sort();
        // StormGlass's data starts at midnight UTC, so shortly after local midnight the first
        // group can still be yesterday's (the keys above are local dates): skip past days.
        var _sgToday = Qt.formatDate(new Date(), "yyyy-MM-dd");
        var _sgUpcoming = dateKeys.filter(function (x) { return x >= _sgToday; });
        if (_sgUpcoming.length > 0)
            dateKeys = _sgUpcoming;
        var maxD = Math.min(service.forecastDays, dateKeys.length);
        for (var k = 0; k < maxD; k++) {
            var de = dayMap[dateKeys[k]];
            var avgCC = de.count > 0 ? de.avgCC / de.count : 0;
            var avgTemp = de.count > 0 ? de.avgTemp / de.count : 10;
            nd.push({
                day: de.day,
                dateStr: de.dateStr,
                maxC: de.maxC === -Infinity ? NaN : de.maxC,
                minC: de.minC === Infinity ? NaN : de.minC,
                code: _deriveWmoCode(avgCC, de.maxPrecip, avgTemp),
                precipMm: de.maxPrecip > 0 ? de.maxPrecip : NaN,
                snowCm: NaN,
                precipProb: NaN,
                windKmh: NaN,
                windDir: NaN
            });
        }
        _cur.dailyData = nd;
        // This answer has no sunrise/sunset: they are computed for the location.
        service._completeSunTimes(_cur);
        r.weatherDataStaged = _cur;
        // StormGlass has no air quality or pollen.
        r.loading = false;
        r.updateText = service._formatUpdateText("stormGlass");

        // No native alerts: LibreWXR / FOSS supply them when selected
        service._fetchAlertsIfNeeded();

        // Air quality fetched in parallel from WeatherService.refreshNow()
    };
    req.send();
}

/** The hours of dateStr (plus the closing 00:00 of the next day) out of one parsed answer. */
function _hourlyDay(d, W, dateStr) {
    var arr = [];
    var nextDateStr = Common.nextDateStr(dateStr);
    var nextEntry = null;
    if (d.hours) {
        d.hours.forEach(function (h) {
            var dt = new Date(h.time);
            var hDateStr = Qt.formatDate(dt, "yyyy-MM-dd");
            var isTarget = hDateStr === dateStr;
            var isClosing = !nextEntry && hDateStr === nextDateStr;
            if (!isTarget && !isClosing) return;

            var t = _val(h.airTemperature);
            var cc = _val(h.cloudCover);
            var pr = _val(h.precipitation);
            var ws = _val(h.windSpeed);

            var entry = {
                hour: Qt.formatTime(dt, "HH:mm"),
                tempC: t,
                code: _deriveWmoCode(cc, pr, t),
                windKmh: !isNaN(ws) ? ws * 3.6 : NaN,
                windDeg: _val(h.windDirection),
                humidity: (function() { var v = _val(h.humidity); return !isNaN(v) ? Math.round(v) : NaN; })(),
                precipProb: NaN, // not available from StormGlass
                precipMm: pr,
                gustKmh: _val(h.gust) * 3.6
            };
            if (isTarget) {
                arr.push(entry);
            } else {
                // d.hours is chronological, so the first match for the
                // next date is its earliest hour - append it to close
                // the hourly forecast's loop at midnight.
                entry.isNextDay = true;
                nextEntry = entry;
            }
        });
    }
    if (nextEntry) arr.push(nextEntry);
    
    return arr;
}

function fetchHourly(service, W, dateStr) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._sgKey();
    if (!key) {
        Dbg.log("StormGlass", "no API key set in Settings → no hourly forecast");
        r.hourlyData = [];
        return;
    }

    var refused = Refusals.active("stormGlass", key);
    if (refused) {
        Refusals.logSkip("StormGlass", "fetchHourly", refused);
        r.hourlyData = [];
        return;
    }

    // the same parameters as fetchCurrent (a superset of what the hours need) so both can share ONE request:
    // StormGlass counts requests, not parameters, and the free plan allows only 10 a day
    var params = _PARAMS;

    var url = "https://api.stormglass.io/v2/weather/point"
        + "?lat=" + service.latitude
        + "&lng=" + service.longitude
        + "&params=" + params;

    var req = Shared.xhr("StormGlass", "fetchHourly", _SHARED_OPTS);
    req.open("GET", url);
    req.setRequestHeader("Authorization", key);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            if (Refusals.isRefusal(req.status))
                Refusals.note("stormGlass", req.status, key);
            r.hourlyData = [];
            return;
        }
        try {
            var d = JSON.parse(req.responseText);
        } catch (e) {
            r.hourlyData = [];
            return;
        }

        r.setHourlyResult(dateStr, _hourlyDay(d, W, dateStr));
    };
    req.send();
}

/** Hours of every day firstDate..lastDate from ONE request: callback({ dateStr: [hours] }), {} on any failure. */
function fetchHourlyAll(service, W, firstDate, lastDate, callback) {
    var dateStr = firstDate;
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._sgKey();
    if (!key) {
        Dbg.log("StormGlass", "no API key set in Settings → no hourly forecast");
        callback({});
        return;
    }

    var refused = Refusals.active("stormGlass", key);
    if (refused) {
        Refusals.logSkip("StormGlass", "fetchHourlyAll", refused);
        callback({});
        return;
    }

    // the same parameters as fetchCurrent (a superset of what the hours need) so both can share ONE request:
    // StormGlass counts requests, not parameters, and the free plan allows only 10 a day
    var params = _PARAMS;

    var url = "https://api.stormglass.io/v2/weather/point"
        + "?lat=" + service.latitude
        + "&lng=" + service.longitude
        + "&params=" + params;

    var req = Shared.xhr("StormGlass", "fetchHourlyAll", _SHARED_OPTS);
    req.open("GET", url);
    req.setRequestHeader("Authorization", key);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (req.status !== 200) {
            if (Refusals.isRefusal(req.status))
                Refusals.note("stormGlass", req.status, key);
            callback({});
            return;
        }
        try {
            var d = JSON.parse(req.responseText);
        } catch (e) {
            callback({});
            return;
        }

        callback(Common.hourlyDays(_hourlyDay, d, W, firstDate, lastDate));
    };
    req.send();
}
