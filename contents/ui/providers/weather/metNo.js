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
 * metNo.js - met.no current + hourly fetcher
 *
 * Non-pragma JS - accesses config via service properties.
 * Qt global is available; Plasmoid/i18n/Locale are NOT (use service instead).
 * W (weather.js) is passed as a parameter by the caller.
 */

.import "../../js/core/appInfo.js" as AppInfo
.import "../common.js" as Common
.import "../../js/network/sharedGet.js" as Shared

function fetchCurrent(service, W, chain, idx) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var alt = service.altitude;
    var url = "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat="
        + encodeURIComponent(service.latitude)
        + "&lon=" + encodeURIComponent(service.longitude)
        + ((!isNaN(alt) && alt !== 0) ? "&altitude=" + Math.round(alt) : "");

    var req = Shared.xhr("met.no", "fetchCurrent", { revalidate: true });
    req.open("GET", url);
    // met.no Terms of Service: User-Agent identifying the app is MANDATORY.
    req.setRequestHeader("User-Agent", AppInfo.USER_AGENT);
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
        if (!d || !d.properties || !d.properties.timeseries
                || d.properties.timeseries.length === 0) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        var ts = d.properties.timeseries[0];
        var det = (ts.data && ts.data.instant) ? ts.data.instant.details : null;
        if (!det) {
            service._tryProvider(chain, idx + 1);
            return;
        }

        var precipDet = (ts.data && ts.data.next_1_hours && ts.data.next_1_hours.details)
            ? ts.data.next_1_hours.details : null;
        var sym = (ts.data && ts.data.next_1_hours && ts.data.next_1_hours.summary)
            ? ts.data.next_1_hours.summary.symbol_code : "";
        var _cur = {
            temperatureC:    det.air_temperature,
            apparentC:       det.air_temperature,
            humidityPercent: det.relative_humidity,
            pressureHpa:     det.air_pressure_at_sea_level,
            windKmh:         (det.wind_speed !== undefined) ? det.wind_speed * 3.6 : NaN,
            windDirection:   (det.wind_from_direction !== undefined) ? det.wind_from_direction : NaN,
            dewPointC:       det.dew_point_temperature !== undefined
                                ? det.dew_point_temperature
                                : Common.dewPoint(det.air_temperature, det.relative_humidity),
            visibilityKm:    NaN,
            precipMmh:       (precipDet && precipDet.precipitation_amount !== undefined)
                                ? precipDet.precipitation_amount : 0,
            uvIndex:         (det.ultraviolet_index_clear_sky !== undefined)
                                ? det.ultraviolet_index_clear_sky : NaN,
            snowDepthCm:     NaN,
            weatherCode:     W.metNoSymbolToWmo(sym),
            isDay:           -1,
            locationUtcOffsetMins: 0,
            sunriseTimeText: "--",
            sunsetTimeText:  "--",
            dailyData:       [],   // filled below
            extra:           Common.extras({
                gustKmh: [det.wind_speed_of_gust, 3.6],
                cloudPct: det.cloud_area_fraction,
                cloudLowPct: det.cloud_area_fraction_low,
                cloudMidPct: det.cloud_area_fraction_medium,
                cloudHighPct: det.cloud_area_fraction_high,
                uvClearSky: det.ultraviolet_index_clear_sky,
                precipProbPct: precipDet ? precipDet.probability_of_precipitation : undefined
            })
        };
        // met.no sends no sunrise/sunset: they are computed for the location.
        service._completeSunTimes(_cur);

        // Build daily forecast from timeseries
        var days = {};
        d.properties.timeseries.forEach(function (t2) {
            var dd = new Date(t2.time);
            var dk = Qt.formatDate(dd, "yyyy-MM-dd");
            var hr = dd.getHours();
            var det2 = (t2.data && t2.data.instant) ? t2.data.instant.details : null;
            if (!det2)
                return;
            if (!days[dk])
                days[dk] = { maxC: -Infinity, minC: Infinity, bestHr: -1, bestCode: 0, precipMm: 0 };
            var day = days[dk];
            if (det2.air_temperature > day.maxC)
                day.maxC = det2.air_temperature;
            if (det2.air_temperature < day.minC)
                day.minC = det2.air_temperature;
            // accumulate precipitation
            var p1h = (t2.data && t2.data.next_1_hours && t2.data.next_1_hours.details)
                ? t2.data.next_1_hours.details : null;
            if (p1h && p1h.precipitation_amount !== undefined)
                day.precipMm += p1h.precipitation_amount;
            // pick entry closest to noon for the weather code
            if (day.bestHr < 0 || Math.abs(hr - 12) < Math.abs(day.bestHr - 12)) {
                var s2 = (t2.data && t2.data.next_1_hours
                    && t2.data.next_1_hours.summary)
                    ? t2.data.next_1_hours.summary.symbol_code : "";
                day.bestHr = hr;
                day.bestCode = W.metNoSymbolToWmo(s2);
            }
        });
        var nd = [];
        Object.keys(days).sort().forEach(function (k) {
            if (nd.length >= service.forecastDays)
                return;
            var day = days[k];
            nd.push({
                day: Qt.formatDate(new Date(k), "ddd"),
                dateStr: k,
                maxC: day.maxC,
                minC: day.minC,
                code: day.bestCode,
                precipMm: day.precipMm,
                snowCm: NaN,
                precipProb: NaN,
                windKmh: NaN,
                windDir: NaN
            });
        });
        _cur.dailyData = nd;
        Object.assign(_cur.extra, _restOfDayExtras(d.properties.timeseries));
        r.weatherDataStaged = _cur;
        r.loading = false;
        r.updateText = service._formatUpdateText("metno");

        // No native alerts: LibreWXR / FOSS supply them when selected
        service._fetchAlertsIfNeeded();
    };
    req.send();
}

/** Extra Details values for the rest of today: the timeseries starts at the current hour. */
function _restOfDayExtras(timeseries) {
    var todayKey = Qt.formatDate(new Date(), "yyyy-MM-dd");
    var slots = timeseries.filter(function (t) {
        return Qt.formatDate(new Date(t.time), "yyyy-MM-dd") === todayKey;
    });
    if (slots.length === 0)
        return {};
    function instant(name) {
        return function (t) {
            var det = (t.data && t.data.instant) ? t.data.instant.details : null;
            return det ? det[name] : NaN;
        };
    }
    var prob = Common.maxOf(slots, function (t) {
        var block = t.data ? (t.data.next_1_hours || t.data.next_6_hours) : null;
        return (block && block.details) ? block.details.probability_of_precipitation : NaN;
    });
    return Common.extras({
        gustMaxKmh: [Common.maxOf(slots, instant("wind_speed_of_gust")), 3.6],
        windMaxKmh: [Common.maxOf(slots, instant("wind_speed")), 3.6],
        precipProbMaxPct: prob,
        restOfDay: 1
    });
}

/** The hours of dateStr (plus the closing 00:00 of the next day) out of one parsed answer. */
function _hourlyDay(d, W, dateStr) {
    var arr = [];
    var nextDateStr = Common.nextDateStr(dateStr);
    var nextEntry = null;
    if (d.properties && d.properties.timeseries)
        d.properties.timeseries.forEach(function (ts) {
            var dd = new Date(ts.time);
            var dkey = Qt.formatDate(dd, "yyyy-MM-dd");
            var isTarget = dkey === dateStr;
            var isClosing = !nextEntry && dkey === nextDateStr;
            if (!isTarget && !isClosing) return;

            var det = (ts.data && ts.data.instant)
                ? ts.data.instant.details : null;
            if (!det)
                return;
            var sym = (ts.data && ts.data.next_1_hours
                && ts.data.next_1_hours.summary)
                ? ts.data.next_1_hours.summary.symbol_code : "";
            var entry = {
                hour: Qt.formatTime(dd, "HH:mm"),
                tempC: det.air_temperature,
                code: W.metNoSymbolToWmo(sym),
                windKmh: det.wind_speed !== undefined
                    ? det.wind_speed * 3.6 : NaN,
                windDeg: det.wind_from_direction !== undefined
                    ? det.wind_from_direction : NaN,
                humidity: det.relative_humidity,
                precipProb: (ts.data && ts.data.next_1_hours
                    && ts.data.next_1_hours.details
                    && ts.data.next_1_hours.details.probability_of_precipitation !== undefined)
                    ? ts.data.next_1_hours.details.probability_of_precipitation : NaN,
                precipMm: (ts.data && ts.data.next_1_hours
                    && ts.data.next_1_hours.details
                    && ts.data.next_1_hours.details.precipitation_amount !== undefined)
                    ? ts.data.next_1_hours.details.precipitation_amount : NaN,
                // the rest of the hour's details (shown on the hour page)
                pressureHpa: det.air_pressure_at_sea_level !== undefined ? det.air_pressure_at_sea_level : NaN,
                dewPointC: det.dew_point_temperature !== undefined ? det.dew_point_temperature : NaN,
                cloudPct: det.cloud_area_fraction !== undefined ? det.cloud_area_fraction : NaN,
                gustKmh: det.wind_speed_of_gust !== undefined ? det.wind_speed_of_gust * 3.6 : NaN,
                uvIndex: det.ultraviolet_index_clear_sky !== undefined ? det.ultraviolet_index_clear_sky : NaN
            };
            if (isTarget) {
                arr.push(entry);
            } else {
                // met.no's timeseries is chronological, so the first
                // entry matched for the next date is its earliest
                // (00:00) hour - append it to close the loop at midnight.
                entry.isNextDay = true;
                nextEntry = entry;
            }
        });
    if (nextEntry) arr.push(nextEntry);
    
    return arr;
}

function fetchHourly(service, W, dateStr) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var alt = service.altitude;
    var url = "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat="
        + encodeURIComponent(service.latitude)
        + "&lon=" + encodeURIComponent(service.longitude)
        + ((!isNaN(alt) && alt !== 0) ? "&altitude=" + Math.round(alt) : "");
    var req = Shared.xhr("met.no", "fetchHourly", { revalidate: true });
    req.open("GET", url);
    req.setRequestHeader("User-Agent", AppInfo.USER_AGENT);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            r.hourlyData = [];
            return;
        }
        var d;
        try {
            d = JSON.parse(req.responseText);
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
    var alt = service.altitude;
    var url = "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat="
        + encodeURIComponent(service.latitude)
        + "&lon=" + encodeURIComponent(service.longitude)
        + ((!isNaN(alt) && alt !== 0) ? "&altitude=" + Math.round(alt) : "");
    var req = Shared.xhr("met.no", "fetchHourlyAll", { revalidate: true });
    req.open("GET", url);
    req.setRequestHeader("User-Agent", AppInfo.USER_AGENT);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (req.status !== 200) {
            callback({});
            return;
        }
        var d;
        try {
            d = JSON.parse(req.responseText);
        } catch (e) {
            callback({});
            return;
        }
        callback(Common.hourlyDays(_hourlyDay, d, W, firstDate, lastDate));
    };
    req.send();
}
