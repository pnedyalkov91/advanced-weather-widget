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
 * openWeather.js - OpenWeather current + hourly fetcher
 *
 * Non-pragma JS - accesses config via service properties.
 * Qt global is available; Plasmoid/i18n/Locale are NOT (use service instead).
 * W (weather.js) is passed as a parameter by the caller.
 */

.import "../../js/core/debug.js" as Dbg
.import "../common.js" as Common
.import "../../js/network/sharedGet.js" as Shared

function fetchCurrent(service, W, chain, idx) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._owKey();
    if (!key) {
        Dbg.log("OpenWeather", "no API key set in Settings → provider skipped, trying the next one");
        service._tryProvider(chain, idx + 1);
        return;
    }
    var baseUrl = "https://api.openweathermap.org/data/2.5/";
    var latlon = "lat=" + service.latitude
        + "&lon=" + service.longitude
        + "&units=metric&appid=" + encodeURIComponent(key);

    var req = Dbg.xhr("OpenWeather", "fetchCurrent");
    req.open("GET", baseUrl + "weather?" + latlon);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        var d;
        try {
            d = JSON.parse(req.responseText);
        } catch (e) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        if (!d || !d.main) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        var _placeOffsetMins = (d.timezone !== undefined) ? Math.round(d.timezone / 60) : NaN;
        var _cur = {
            temperatureC:    d.main.temp,
            apparentC:       d.main.feels_like,
            humidityPercent: d.main.humidity,
            pressureHpa:     d.main.pressure,       // sea level
            pressureStationHpa: (d.main.grnd_level !== undefined) ? d.main.grnd_level : NaN,   // ground level
            windKmh:         (d.wind && d.wind.speed !== undefined) ? d.wind.speed * 3.6 : NaN,
            windDirection:   (d.wind && d.wind.deg !== undefined) ? d.wind.deg : NaN,
            dewPointC:       Common.dewPoint(d.main.temp, d.main.humidity),
            visibilityKm:    (d.visibility !== undefined) ? d.visibility / 1000.0 : NaN,
            precipMmh:       (d.rain && d.rain["1h"] !== undefined) ? d.rain["1h"]
                                : (d.rain && d.rain["3h"] !== undefined) ? d.rain["3h"] / 3.0 : 0,
            uvIndex:         NaN,
            snowDepthCm:     NaN,
            weatherCode:     (d.weather && d.weather.length > 0) ? W.openWeatherCodeToWmo(d.weather[0].id) : 2,
            isDay:           -1,
            locationUtcOffsetMins: (d.timezone !== undefined) ? Math.round(d.timezone / 60) : 0,
            sunriseTimeText: (d.sys && d.sys.sunrise) ? Common.clockAtOffset(d.sys.sunrise, _placeOffsetMins) : "--",
            sunsetTimeText:  (d.sys && d.sys.sunset)  ? Common.clockAtOffset(d.sys.sunset,  _placeOffsetMins) : "--",
            dailyData:       [],
            extra:           Common.extras({
                gustKmh: [d.wind ? d.wind.gust : undefined, 3.6],
                cloudPct: d.clouds ? d.clouds.all : undefined
            })
        };

        // Fetch forecast separately
        var fcReq = Shared.xhr("OpenWeather", "fetchCurrent (forecast list)");
        fcReq.open("GET", baseUrl + "forecast?" + latlon);
        fcReq.onreadystatechange = function () {
            if (fcReq.readyState !== XMLHttpRequest.DONE)
                return;
            if (service._refreshGen !== gen) return;
            var nd = [];
            // an answer that is not JSON counts like a failed request: no forecast list, the current weather is still shown
            var fc = null;
            if (fcReq.status === 200) {
                try { fc = JSON.parse(fcReq.responseText); } catch (e) { fc = null; }
            }
            if (fc) {
                var days = {};
                var todayKey = Qt.formatDate(new Date(), "yyyy-MM-dd");
                var todayArr = [];
                if (fc.list)
                    fc.list.forEach(function (e) {
                        var dt = new Date(e.dt * 1000);
                        var dk = Qt.formatDate(dt, "yyyy-MM-dd");
                        var hr = dt.getHours();
                        if (dk === todayKey)
                            todayArr.push(_hourEntry(W, e, dt));
                        if (!days[dk])
                            days[dk] = { maxC: -Infinity, minC: Infinity, bestHr: -1, bestEntry: null, precipMm: 0, snowMm: 0 };
                        var day = days[dk];
                        if (e.main.temp_max > day.maxC)
                            day.maxC = e.main.temp_max;
                        if (e.main.temp_min < day.minC)
                            day.minC = e.main.temp_min;
                        // accumulate precipitation
                        if (e.rain && e.rain["3h"])
                            day.precipMm += e.rain["3h"];
                        if (e.snow && e.snow["3h"])
                            day.snowMm += e.snow["3h"];
                        // pick entry closest to noon for the weather code
                        if (day.bestHr < 0 || Math.abs(hr - 12) < Math.abs(day.bestHr - 12)) {
                            day.bestHr = hr;
                            day.bestEntry = e;
                        }
                    });
                // /forecast only lists the slots still to come: remember today's so far, and once the
                // last slot of the day has passed (after 21:00) rebuild today's row from them,
                // otherwise the first forecast row would be tomorrow's.
                if (todayArr.length > 0 && typeof r.rememberTodayHours === "function")
                    r.rememberTodayHours(todayKey, todayArr);
                if (!days[todayKey] && typeof r.pastHoursFor === "function") {
                    var pastToday = r.pastHoursFor(todayKey);
                    if (pastToday.length > 0) {
                        var pMax = -Infinity, pMin = Infinity, pRain = 0, pBest = null;
                        pastToday.forEach(function (h) {
                            if (h.tempC > pMax) pMax = h.tempC;
                            if (h.tempC < pMin) pMin = h.tempC;
                            if (h.precipMm === h.precipMm) pRain += h.precipMm * 3;
                            var hm = parseInt(String(h.hour).split(":")[0], 10);
                            if (pBest === null || Math.abs(hm - 12) < Math.abs(pBest.hm - 12))
                                pBest = { hm: hm, code: h.code };
                        });
                        if (isFinite(pMax) && isFinite(pMin) && pBest) {
                            nd.push({
                                day: Qt.formatDate(new Date(), "ddd"),
                                dateStr: todayKey,
                                maxC: pMax,
                                minC: pMin,
                                code: pBest.code,
                                precipMm: pRain,
                                snowCm: NaN,
                                precipProb: NaN,
                                windKmh: NaN,
                                windDir: NaN
                            });
                        }
                    }
                }
                Object.keys(days).sort().forEach(function (k) {
                    if (nd.length >= service.forecastDays)
                        return;
                    var day = days[k];
                    nd.push({
                        day: Qt.formatDate(new Date(day.bestEntry.dt * 1000), "ddd"),
                        dateStr: k,
                        maxC: day.maxC,
                        minC: day.minC,
                        code: W.openWeatherCodeToWmo(day.bestEntry.weather[0].id),
                        precipMm: day.precipMm,
                        snowCm: day.snowMm / 10.0, // mm → cm
                        precipProb: NaN,
                        windKmh: NaN,
                        windDir: NaN
                    });
                });
            }
            if (fc)
                Object.assign(_cur.extra, _restOfDayExtras(fc.list, d));
            _cur.dailyData = nd;
            r.weatherDataStaged = _cur;
            r.loading = false;
            r.updateText = service._formatUpdateText("openWeather");

            // No native alerts: LibreWXR / FOSS supply them when selected
            service._fetchAlertsIfNeeded();

            // Air quality comes from OpenWeather's air_pollution endpoint (providers/environment.js).
        };
        fcReq.send();
    };
    req.send();
}

/**
 * Extra Details values from the forecast list. It only holds the slots still to come, so "today" means the
 * rest of the day (restOfDay); the current reading counts too.
 */
function _restOfDayExtras(list, now) {
    var todayKey = Qt.formatDate(new Date(), "yyyy-MM-dd");
    var slots = (list || []).filter(function (e) {
        return Qt.formatDate(new Date(e.dt * 1000), "yyyy-MM-dd") === todayKey;
    });
    var next = (list && list.length > 0) ? list[0] : null;
    var o = { precipProbPct: [next ? next.pop : undefined, 100] };      // chance in the next 3 hours
    if (slots.length > 0) {
        var all = slots.concat([now]);
        var gust = Common.maxOf(all, function (e) { return e.wind ? e.wind.gust : NaN; });
        var wind = Common.maxOf(all, function (e) { return e.wind ? e.wind.speed : NaN; });
        var feels = function (e) { return e.main ? e.main.feels_like : NaN; };
        o.gustMaxKmh = [gust, 3.6];
        o.windMaxKmh = [wind, 3.6];
        o.apparentMaxC = Common.maxOf(all, feels);
        o.apparentMinC = Common.minOf(all, feels);
        o.precipProbMaxPct = [Common.maxOf(slots, function (e) { return e.pop; }), 100];
        o.restOfDay = 1;
    }
    return Common.extras(o);
}

/** One 3-hour slot of /forecast as an hourly row (shared by the hourly view and the daily builder). */
function _hourEntry(W, e, d) {
    return {
        hour: Qt.formatTime(d, "HH:mm"),
        tempC: e.main.temp,
        code: W.openWeatherCodeToWmo(e.weather[0].id),
        windKmh: e.wind ? e.wind.speed * 3.6 : NaN,
        windDeg: e.wind ? e.wind.deg : NaN,
        gustKmh: (e.wind && e.wind.gust !== undefined) ? e.wind.gust * 3.6 : NaN,
        apparentC: (e.main.feels_like !== undefined) ? e.main.feels_like : NaN,
        humidity: e.main.humidity,
        precipProb: (e.pop !== undefined && e.pop !== null)
            ? Math.round(e.pop * 100) : NaN,
        precipMm: (e.rain && e.rain["1h"] !== undefined) ? e.rain["1h"]
            : (e.rain && e.rain["3h"] !== undefined) ? (e.rain["3h"] / 3)
            : NaN
    };
}

/** The hours of dateStr (plus the closing 00:00 of the next day) out of one parsed answer. */
function _hourlyDay(fc, W, dateStr) {
    var arr = [];
    var nextDateStr = Common.nextDateStr(dateStr);
    var nextEntry = null;
    function buildEntry(e, d) {
        return {
            hour: Qt.formatTime(d, "HH:mm"),
            tempC: e.main.temp,
            code: W.openWeatherCodeToWmo(e.weather[0].id),
            windKmh: e.wind ? e.wind.speed * 3.6 : NaN,
            windDeg: e.wind ? e.wind.deg : NaN,
            gustKmh: (e.wind && e.wind.gust !== undefined) ? e.wind.gust * 3.6 : NaN,
            apparentC: (e.main.feels_like !== undefined) ? e.main.feels_like : NaN,
            humidity: e.main.humidity,
            precipProb: (e.pop !== undefined && e.pop !== null)
                ? Math.round(e.pop * 100) : NaN,
            precipMm: (e.rain && e.rain["1h"] !== undefined) ? e.rain["1h"]
                : (e.rain && e.rain["3h"] !== undefined) ? (e.rain["3h"] / 3)
                : NaN
        };
    }
    if (fc.list)
        fc.list.forEach(function (e) {
            var d = new Date(e.dt * 1000);
            var dkey = Qt.formatDate(d, "yyyy-MM-dd");
            if (dkey === dateStr) {
                arr.push(buildEntry(e, d));
            } else if (!nextEntry && dkey === nextDateStr) {
                // The list is chronological, so the first match for the
                // next date is its earliest step - append it to close
                // the hourly forecast's loop at (near) midnight.
                nextEntry = buildEntry(e, d);
                nextEntry.isNextDay = true;
            }
        });
    if (nextEntry) arr.push(nextEntry);
    
    return arr;
}

function fetchHourly(service, W, dateStr) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._owKey();
    if (!key) {
        Dbg.log("OpenWeather", "no API key set in Settings → no hourly forecast");
        r.hourlyData = [];
        return;
    }
    var url = "https://api.openweathermap.org/data/2.5/forecast?lat="
        + service.latitude
        + "&lon=" + service.longitude
        + "&units=metric&appid=" + encodeURIComponent(key);
    var req = Shared.xhr("OpenWeather", "fetchHourly");
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            r.hourlyData = [];
            return;
        }
        var fc;
        try {
            fc = JSON.parse(req.responseText);
        } catch (e) {
            r.hourlyData = [];
            return;
        }
        r.setHourlyResult(dateStr, _hourlyDay(fc, W, dateStr));
    };
    req.send();
}

/** Hours of every day firstDate..lastDate from ONE request: callback({ dateStr: [hours] }), {} on any failure. */
function fetchHourlyAll(service, W, firstDate, lastDate, callback) {
    var dateStr = firstDate;
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._owKey();
    if (!key) {
        Dbg.log("OpenWeather", "no API key set in Settings → no hourly forecast");
        callback({});
        return;
    }
    var url = "https://api.openweathermap.org/data/2.5/forecast?lat="
        + service.latitude
        + "&lon=" + service.longitude
        + "&units=metric&appid=" + encodeURIComponent(key);
    var req = Shared.xhr("OpenWeather", "fetchHourlyAll");
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (req.status !== 200) {
            callback({});
            return;
        }
        var fc;
        try {
            fc = JSON.parse(req.responseText);
        } catch (e) {
            callback({});
            return;
        }
        callback(Common.hourlyDays(_hourlyDay, fc, W, firstDate, lastDate));
    };
    req.send();
}
