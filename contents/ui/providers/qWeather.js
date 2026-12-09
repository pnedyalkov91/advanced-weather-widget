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
 * qWeather.js - QWeather (和风天气) current + daily + hourly fetcher
 *
 * Non-pragma JS - accesses config via service properties.
 * Qt global is available; Plasmoid/i18n/Locale are NOT (use service instead).
 * W (weather.js) is passed as a parameter by the caller.
 *
 * QWeather API docs: https://dev.qweather.com/en/docs/api/weather/
 * Authentication: API KEY via `X-QW-Api-Key` request header.
 * Location format: longitude,latitude (up to 2 decimal places).
 *
 * API host is user-configurable (service._qwHost()) because QWeather
 * assigns a project-specific host to each developer account.
 * Falls back to devapi.qweather.com when no host is configured.
 */

.import "../js/debug.js" as Dbg

/**
 * Map a QWeather icon code to WMO weather code.
 *
 * QWeather icon codes:
 *   100 Sunny (day), 150 Clear (night)
 *   101-103 Cloudy variants (day), 151-153 (night)
 *   104 Overcast
 *   300-301 Shower rain (day), 350-351 (night)
 *   302-303 Thunderstorm
 *   304 Hail
 *   305-318 Rain variants
 *   399 Rain (generic)
 *   400-410 Snow variants
 *   499 Snow (generic)
 *   500-515 Fog/haze/mist/dust
 *   900 Hot, 901 Cold
 */
function _qwCodeToWmo(code) {
    var code = parseInt(code, 10);
    if (isNaN(code)) return 2;
    // Clear / Sunny
    if (code === 100 || code === 150) return 0;
    // Few clouds / partly cloudy
    if (code === 101 || code === 102 || code === 151 || code === 152) return 2;
    // Cloudy / overcast
    if (code === 103 || code === 104 || code === 153) return 3;
    // Thunderstorm
    if (code === 303) return 97;                  // Intense thunderstorm
    if (code === 302) return 95;
    // Hail
    if (code === 304) return 99;
    // Shower rain (day/night)
    if (code === 300 || code === 301 || code === 350 || code === 351) return 80;
    // Rain variants
    if (code === 305 || code === 309 || code === 314) return 61;  // light rain
    if (code === 306 || code === 315) return 63;  // moderate rain
    // Freezing rain (must be checked before the heavy-rain range below, which includes 313)
    if (code === 313) return 66;
    if (code >= 307 && code <= 318) return 65;    // heavy rain
    if (code === 399) return 63;               // generic rain
    // Snow
    if (code === 400 || code === 408) return 71;  // light snow
    if (code === 401 || code === 409) return 73;  // moderate snow
    if (code === 402 || code === 403 || code === 410) return 75; // heavy snow / snowstorm
    if (code === 404) return 68;               // Sleet (rain and snow mixed, light)
    if (code === 405) return 69;               // Rain and snow
    if (code === 406 || code === 456) return 83; // Shower rain and snow
    if (code === 407 || code === 457) return 77; // Snow flurry (showery snow)
    if (code === 499) return 73;               // generic snow
    // Mist / haze / fog / dust
    if (code === 500) return 10;                                   // Mist
    if (code === 502 || (code >= 511 && code <= 513)) return 5;   // Haze, Moderate/Heavy/Severe haze
    if (code === 503) return 7;                                    // Blowing sand
    if (code === 504) return 6;                                    // Floating dust
    if (code === 507 || code === 508) return 9;                    // Sandstorm / Severe sandstorm
    if (code >= 500 && code <= 515) return 45;                     // Fog, Sand, Dust, storms, Dense/Strong/Heavy fog
    // Hot / Cold
    if (code === 900 || code === 901) return 0;
    return 2; // fallback
}

/**
 * Determine isDay from QWeather icon code.
 * Night icons: 150-153, 350-351, 456-457.
 */
function _isDay(iconCode) {
    var code = parseInt(iconCode, 10);
    if ((code >= 150 && code <= 153) || code === 350 || code === 351 || code === 456 || code === 457)
        return 0;
    return 1;
}

function _calcDewPoint(T, rh) {
    if (isNaN(T) || isNaN(rh) || rh <= 0)
        return NaN;
    var b = 17.67, c = 243.5;
    var gamma = Math.log(rh / 100.0) + (b * T) / (c + T);
    return Math.round((c * gamma) / (b - gamma) * 10) / 10;
}

/**
 * Parse a UTC offset (in minutes) from a QWeather ISO8601 timestamp.
 * QWeather's obsTime/updateTime look like "2026-10-12T23:07+08:00" (or "Z").
 * Returns NaN when the string carries no usable zone info.
 */
function _qwOffsetMinsFromIso(s) {
    if (!s) return NaN;
    s = String(s).trim();
    if (/[Zz]$/.test(s)) return 0;
    var m = s.match(/([+-])(\d{2}):?(\d{2})\s*$/);
    if (!m) return NaN;
    var sign = (m[1] === "-") ? -1 : 1;
    var h = parseInt(m[2], 10), mi = parseInt(m[3], 10);
    if (isNaN(h) || isNaN(mi)) return NaN;
    return sign * (h * 60 + mi);
}

/** The calendar date (YYYY-MM-DD) immediately after dateStr, in the widget's
 *  own local time - used to append the closing 00:00 entry so the hourly
 *  forecast reads 00:00..00:00 instead of stopping at 23:00. */
function _nextDateStr(dateStr) {
    var d = new Date(dateStr + "T00:00:00");
    d.setDate(d.getDate() + 1);
    return Qt.formatDate(d, "yyyy-MM-dd");
}

function _forecastSpans(days) {
    if (days <= 3) return [3];
    if (days <= 7) return [7, 3];
    if (days <= 10) return [10, 7, 3];
    if (days <= 15) return [15, 10, 7, 3];
    return [30, 15, 10, 7, 3];
}

function _hourlySpanHours(dateStr) {
    if (!dateStr)
        return 168;
    var parts = dateStr.split("-");
    if (parts.length < 3)
        return 168;
    var year = parseInt(parts[0], 10);
    var month = parseInt(parts[1], 10) - 1;
    var day = parseInt(parts[2], 10);
    if (isNaN(year) || isNaN(month) || isNaN(day))
        return 168;
    var targetEnd = new Date(year, month, day, 23, 59, 59, 999);
    var diffHours = Math.ceil((targetEnd.getTime() - (new Date()).getTime()) / 3600000);
    if (diffHours <= 24)
        return 24;
    if (diffHours <= 72)
        return 72;
    return 168;
}

function fetchCurrent(service, W, chain, idx) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._qwKey();
    if (!key) {
        Dbg.log("QWeather", "no API key set in Settings → provider skipped, trying the next one");
        service._tryProvider(chain, idx + 1);
        return;
    }
    var base = service._qwHost();
    // QWeather location format: longitude,latitude (up to 2 decimals)
    var loc = service.longitude.toFixed(2) + "," + service.latitude.toFixed(2);
    var url = base + "/v7/weather/now?location=" + encodeURIComponent(loc)
        + "&unit=m";

    var req = Dbg.xhr("QWeather", "fetchCurrent");
    req.open("GET", url);
    req.setRequestHeader("X-QW-Api-Key", key);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE) return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        var d;
        try { d = JSON.parse(req.responseText); } catch (e) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        if (d.code !== "200" || !d.now) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        var n = d.now;
        var _qwOff = _qwOffsetMinsFromIso(n.obsTime || d.updateTime);
        service._qw_cur = {
            temperatureC:    parseFloat(n.temp),
            apparentC:       parseFloat(n.feelsLike),
            humidityPercent: parseFloat(n.humidity),
            pressureHpa:     parseFloat(n.pressure),
            windKmh:         parseFloat(n.windSpeed),
            windDirection:   parseFloat(n.wind360),
            dewPointC:       (n.dew !== undefined && n.dew !== null)
                                ? parseFloat(n.dew)
                                : _calcDewPoint(parseFloat(n.temp), parseFloat(n.humidity)),
            visibilityKm:    parseFloat(n.vis),
            precipMmh:       parseFloat(n.precip) || 0,
            uvIndex:         NaN,
            snowDepthCm:     NaN,
            weatherCode:     _qwCodeToWmo(n.icon),
            isDay:           _isDay(n.icon),
            locationUtcOffsetMins: (isNaN(_qwOff) ? 0 : _qwOff),
            sunriseTimeText: "--",
            sunsetTimeText:  "--",
            dailyData:       []
        };
        _fetchDaily(service, W, key, loc, gen, base);
    };
    req.send();
}

function _fetchDaily(service, W, key, loc, gen, base) {
    _fetchDailyAttempt(service, W, key, loc, gen, base, _forecastSpans(service.forecastDays), 0);
}

function _fetchDailyAttempt(service, W, key, loc, gen, base, spans, spanIdx) {
    var r = service.weatherRoot;
    var span = spans[spanIdx];
    var url = base + "/v7/weather/" + span + "d?location=" + encodeURIComponent(loc)
        + "&unit=m";

    var req = Dbg.xhr("QWeather", "_fetchDailyAttempt");
    req.open("GET", url);
    req.setRequestHeader("X-QW-Api-Key", key);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE) return;
        if (service._refreshGen !== gen) return;
        var nd = [];
        if (req.status === 200) {
            var d;
            try { d = JSON.parse(req.responseText); } catch (e) { /* ignore */ }
            if (d && d.code === "200" && d.daily) {
                for (var i = 0; i < d.daily.length && i < service.forecastDays; i++) {
                    var day = d.daily[i];
                    nd.push({
                        day: Qt.formatDate(new Date(day.fxDate), "ddd"),
                        dateStr: day.fxDate,
                        maxC: parseFloat(day.tempMax),
                        minC: parseFloat(day.tempMin),
                        code: _qwCodeToWmo(day.iconDay),
                        precipMm: (day.precip !== undefined && day.precip !== null) ? parseFloat(day.precip) : NaN,
                        snowCm: 0, // not separated in QWeather daily
                        uvMax: (day.uvIndex !== undefined) ? parseFloat(day.uvIndex) : NaN,
                        precipProb: (day.pop !== undefined) ? parseFloat(day.pop) : NaN,
                        windKmh: (day.windSpeed !== undefined) ? parseFloat(day.windSpeed) : NaN,
                        windDir: (day.wind360 !== undefined) ? parseFloat(day.wind360) : NaN,
                        sunriseTimeText: day.sunrise || "--",
                        sunsetTimeText: day.sunset || "--"
                    });
                }
                if (d.daily.length > 0) {
                    if (d.daily[0].uvIndex !== undefined)
                        service._qw_cur.uvIndex = parseFloat(d.daily[0].uvIndex);
                    if (d.daily[0].sunrise)
                        service._qw_cur.sunriseTimeText = d.daily[0].sunrise;
                    if (d.daily[0].sunset)
                        service._qw_cur.sunsetTimeText = d.daily[0].sunset;
                }
            }
        } else if (spanIdx + 1 < spans.length) {
            _fetchDailyAttempt(service, W, key, loc, gen, base, spans, spanIdx + 1);
            return;
        }
        if (nd.length === 0 && spanIdx + 1 < spans.length) {
            _fetchDailyAttempt(service, W, key, loc, gen, base, spans, spanIdx + 1);
            return;
        }
        // QWeather daily responses carry their own updateTime with the
        // location's +HH:MM zone (e.g. "+08:00" for Shanghai). If the /now
        // response had no usable obsTime, try the daily one before giving up.
        if (!service._qw_cur.locationUtcOffsetMins && d && d.updateTime) {
            var _off2 = _qwOffsetMinsFromIso(d.updateTime);
            if (!isNaN(_off2)) service._qw_cur.locationUtcOffsetMins = _off2;
        }
        var _needSunPatch = !service._qw_cur.locationUtcOffsetMins;
        service._qw_cur.dailyData = nd;
        var r = service.weatherRoot;
        r.weatherDataStaged = service._qw_cur;
        service._qw_cur = null;
        r.loading = false;
        r.updateText = service._formatUpdateText("qWeather");

        service._fetchAlertsIfNeeded();
        // QWeather's own sunrise/sunset strings ARE already location-local
        // "HH:mm", but without a numeric UTC offset every DetailsView calc
        // combining them with locationUtcOffsetMins (sun-arc progress,
        // time-until-sunset, moon arc, upcoming events) silently uses UTC.
        // The ISO parse above fixes the common case with no extra request;
        // fall back to Open-Meteo (same as BBC/met.no/stormGlass) when the
        // timestamps carried no zone info.
        if (_needSunPatch) {
            try { service._fetchSunTimesOpenMeteo(); } catch (e) {}
        }
        // Air quality: QWeather's /airquality/v1/current returns whichever
        // of its 70+ supported index standards it defaults to when no
        // `type=` filter is requested (its own proprietary QAQI most
        // likely, not necessarily US EPA/CAQI/AQHI) - see the removed
        // _qwAqiLabel()/_fetchAirQuality() that used to read indexes[0]
        // without pinning that down. Rather than risk mislabeling an
        // unidentified scale as one of the three standards this widget
        // supports, this is left to the shared Open-Meteo air-quality
        // fetch, which WeatherService.refreshNow() already runs
        // unconditionally for this provider (Providers.qml has no
        // "qWeather" case in its fetchAirQuality() switch) - that's the
        // sole source of pollutants and all three index values here, same
        // as for most other providers.
    };
    req.send();
}

/** The hours of dateStr (plus the closing 00:00 of the next day) out of one parsed answer. */
function _hourlyDay(d, W, dateStr) {
    var hours = [];
    var nextDateStr = _nextDateStr(dateStr);
    var nextEntry = null;
    if (d && d.code === "200" && d.hourly) {
        for (var i = 0; i < d.hourly.length; i++) {
            var h = d.hourly[i];
            var fxTime = new Date(h.fxTime);
            var fxDateStr = Qt.formatDate(fxTime, "yyyy-MM-dd");
            var isTarget = fxDateStr === dateStr;
            var isClosing = !nextEntry && fxDateStr === nextDateStr;
            if (!isTarget && !isClosing) continue;
            var entry = {
                hour: Qt.formatTime(fxTime, "HH:mm"),
                tempC: parseFloat(h.temp),
                code: _qwCodeToWmo(h.icon),
                windKmh: parseFloat(h.windSpeed),
                windDeg: parseFloat(h.wind360),
                windDir: parseFloat(h.wind360),
                humidity: parseFloat(h.humidity),
                humidityPercent: parseFloat(h.humidity),
                pressureHpa: parseFloat(h.pressure),
                precipMm: (h.precip !== undefined && h.precip !== null) ? parseFloat(h.precip) : NaN,
                precipMmh: (h.precip !== undefined && h.precip !== null) ? parseFloat(h.precip) : NaN,
                precipProb: (h.pop !== undefined && h.pop !== null) ? parseFloat(h.pop) : NaN,
                pop: (h.pop !== undefined && h.pop !== null) ? parseFloat(h.pop) : NaN,
                dewPointC: (h.dew !== undefined && h.dew !== null)
                    ? parseFloat(h.dew)
                    : _calcDewPoint(parseFloat(h.temp), parseFloat(h.humidity))
            };
            if (isTarget) {
                hours.push(entry);
            } else {
                // d.hourly is chronological, so the first match for
                // the next date is its earliest (00:00) hour -
                // append it to close the loop at midnight. Only
                // present when the requested span (see
                // _hourlySpanHours) happens to reach that far.
                entry.isNextDay = true;
                nextEntry = entry;
            }
        }
    }
    if (nextEntry) hours.push(nextEntry);
    return hours;
}

/** Hours of every day firstDate..lastDate out of ONE already-parsed answer: { "yyyy-MM-dd": [hours] }
 *  (days the answer does not cover are left out). Same per-day result fetchHourly gives. */
function _hourlyDays(d, W, firstDate, lastDate) {
    var map = {};
    var ds = firstDate;
    for (var guard = 0; guard < 40 && ds <= lastDate; ++guard) {
        var a = _hourlyDay(d, W, ds);
        if (a && a.length)
            map[ds] = a;
        ds = _nextDateStr(ds);
    }
    return map;
}

function fetchHourly(service, W, dateStr) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._qwKey();
    if (!key) {
        Dbg.log("QWeather", "no API key set in Settings → no hourly forecast");
        r.hourlyData = [];
        return;
    }
    var base = service._qwHost();
    var loc = service.longitude.toFixed(2) + "," + service.latitude.toFixed(2);
    var url = base + "/v7/weather/" + _hourlySpanHours(dateStr) + "h?location=" + encodeURIComponent(loc)
        + "&unit=m";

    var req = Dbg.xhr("QWeather", "fetchHourly");
    req.open("GET", url);
    req.setRequestHeader("X-QW-Api-Key", key);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE) return;
        if (service._refreshGen !== gen) return;
        var d;
        if (req.status === 200) {
            try { d = JSON.parse(req.responseText); } catch (e) { /* ignore */ }
        }
        r.setHourlyResult(dateStr, _hourlyDay(d, W, dateStr));
    };
    req.send();
}

/** Hours of every day firstDate..lastDate from ONE request: callback({ dateStr: [hours] }), {} on any failure. */
function fetchHourlyAll(service, W, firstDate, lastDate, callback) {
    var key = service._qwKey();
    if (!key) {
        Dbg.log("QWeather", "no API key set in Settings → no hourly forecast");
        callback({});
        return;
    }
    var base = service._qwHost();
    var loc = service.longitude.toFixed(2) + "," + service.latitude.toFixed(2);
    // the span (24/72/168 h) is chosen for the LAST day wanted, so one answer reaches as far as the requested range
    var url = base + "/v7/weather/" + _hourlySpanHours(lastDate) + "h?location=" + encodeURIComponent(loc)
        + "&unit=m";

    var req = Dbg.xhr("QWeather", "fetchHourlyAll");
    req.open("GET", url);
    req.setRequestHeader("X-QW-Api-Key", key);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE) return;
        var d;
        if (req.status === 200) {
            try { d = JSON.parse(req.responseText); } catch (e) { /* ignore */ }
        }
        callback(_hourlyDays(d, W, firstDate, lastDate));
    };
    req.send();
}
