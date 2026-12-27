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
 * openMeteo.js - Open-Meteo current + hourly fetcher
 *
 * Non-pragma JS - accesses config via service properties.
 * Qt global is available; Plasmoid/i18n/Locale are NOT (use service instead).
 */

.import "../../js/core/weather.js" as W
.import "../../js/core/debug.js" as Dbg
.import "../common.js" as Common

// Open-Meteo represents "this model doesn't report this field" as a bare
// null, NOT a missing key - undefined-only checks (`x !== undefined`) let
// null straight through. That's harmless for a `var`-held value, but once
// it lands on a QML `real`/`int` property (e.g. weatherRoot.uvIndex),
// null gets silently coerced to 0 - while undefined correctly becomes NaN.
// A "real" 0 UV index then displays as "0 (Low)" instead of "--". Always
// route field values through these helpers rather than checking
// `!== undefined` alone.
function _num(v) {
    return (v === null || v === undefined || (typeof v === "number" && isNaN(v))) ? NaN : v;
}
function _numOr(v, fallback) {
    var n = _num(v);
    return isNaN(n) ? fallback : n;
}
// Picks entry[key] when it's a usable value; otherwise falls back to
// backupEntry[key] and marks flag.used so callers know backup was needed.
// Used by the current/daily/hourly mergers so a day/hour/reading is never
// wholesale replaced by the best-match blend just because ONE field (most
// often UV) was null - every field the primary model DID report is kept.
function _pickField(entry, backupEntry, key, flag) {
    var v = entry ? entry[key] : undefined;
    if (v !== null && v !== undefined && !(typeof v === "number" && isNaN(v)))
        return v;
    flag.used = true;
    return backupEntry ? backupEntry[key] : v;
}

// ── Extra detail fields (shown on the day / hour pages of the Forecast tab) ───────────────────
// Daily: what the daily summary has beyond the basics. All of them are optional: a model that does not
// supply one answers null, which becomes NaN here and simply leaves the tile out.
var DAILY_EXTRA_PARAMS = ",apparent_temperature_max,apparent_temperature_min,rain_sum,showers_sum,"
    + "precipitation_hours,wind_gusts_10m_max,daylight_duration,sunshine_duration,"
    + "shortwave_radiation_sum,et0_fao_evapotranspiration,uv_index_clear_sky_max";
var DAILY_EXTRA_FIELDS = ["apparentMaxC", "apparentMinC", "rainMm", "showersMm", "precipHours",
    "gustKmh", "daylightSec", "sunshineSec", "radiationMJ", "et0Mm", "uvClearSkyMax"];
function _dailyExtras(d, i) {
    function g(name) {
        return (d.daily && d.daily[name]) ? _num(d.daily[name][i]) : NaN;
    }
    return {
        apparentMaxC: g("apparent_temperature_max"),
        apparentMinC: g("apparent_temperature_min"),
        rainMm: g("rain_sum"),
        showersMm: g("showers_sum"),
        precipHours: g("precipitation_hours"),
        gustKmh: g("wind_gusts_10m_max"),
        daylightSec: g("daylight_duration"),
        sunshineSec: g("sunshine_duration"),
        radiationMJ: g("shortwave_radiation_sum"),
        et0Mm: g("et0_fao_evapotranspiration"),
        uvClearSkyMax: g("uv_index_clear_sky_max")
    };
}
// Hourly: the same idea
var HOURLY_EXTRA_PARAMS = ",dew_point_2m,apparent_temperature,surface_pressure,cloud_cover,wind_gusts_10m,"
    + "snow_depth,snowfall,rain,showers,freezing_level_height,cape,is_day,shortwave_radiation";
var HOURLY_EXTRA_FIELDS = ["dewPointC", "apparentC", "pressureStationHpa", "cloudPct", "gustKmh",
    "snowDepthCm", "snowfallCm", "rainMm", "showersMm", "freezingLevelM", "capeJkg", "isDay", "radiationWm2"];
function _hourlyExtras(d, i) {
    function g(name) {
        return (d.hourly && d.hourly[name]) ? _num(d.hourly[name][i]) : NaN;
    }
    var snowM = g("snow_depth");
    return {
        dewPointC: g("dew_point_2m"),
        apparentC: g("apparent_temperature"),
        pressureStationHpa: g("surface_pressure"),
        cloudPct: g("cloud_cover"),
        gustKmh: g("wind_gusts_10m"),
        snowDepthCm: isNaN(snowM) ? NaN : snowM * 100,
        snowfallCm: g("snowfall"),
        rainMm: g("rain"),
        showersMm: g("showers"),
        freezingLevelM: g("freezing_level_height"),
        capeJkg: g("cape"),
        isDay: g("is_day"),
        radiationWm2: g("shortwave_radiation")
    };
}
// Fills the extra fields of `merged` from the primary entry, and from the backup where the primary has none
// (without touching the "backup model used" flag: the extras are never a reason for a second request)
function _mergeExtras(merged, entry, backupEntry, names) {
    for (var i = 0; i < names.length; ++i) {
        var v = entry ? entry[names[i]] : undefined;
        if (v === null || v === undefined || (typeof v === "number" && isNaN(v)))
            v = backupEntry ? backupEntry[names[i]] : NaN;
        merged[names[i]] = v;
    }
}

// ── Current conditions ────────────────────────────────────────────────────────
var CURRENT_PARAMS = "temperature_2m,apparent_temperature,relative_humidity_2m,"
    + "weather_code,wind_speed_10m,wind_direction_10m,pressure_msl,surface_pressure,"
    + "dew_point_2m,visibility,is_day,precipitation,uv_index,snow_depth";
// Values behind the extra pages of the Details cards, part of the same request: [API name, key, factor].
// Like the daily extras they are optional, so they never cause a second request.
var CURRENT_EXTRAS = [
    ["wind_gusts_10m", "gustKmh"],
    ["wind_speed_80m", "wind80Kmh"],
    ["wind_speed_120m", "wind120Kmh"],
    ["wind_speed_180m", "wind180Kmh"],
    ["cloud_cover", "cloudPct"],
    ["cloud_cover_low", "cloudLowPct"],
    ["cloud_cover_mid", "cloudMidPct"],
    ["cloud_cover_high", "cloudHighPct"],
    ["cape", "capeJkg"],
    ["lifted_index", "liftedIndex"],
    ["convective_inhibition", "cinJkg"],
    ["precipitation_probability", "precipProbPct"],
    ["vapour_pressure_deficit", "vpdKpa"],
    ["shortwave_radiation", "radiationWm2"],
    ["uv_index_clear_sky", "uvClearSky"],
    ["freezing_level_height", "freezingLevelM"],
    ["soil_temperature_0cm", "soil0C"],
    ["soil_temperature_6cm", "soil6C"],
    ["soil_moisture_0_to_1cm", "soilTopPct", 100],     // m³/m³ -> %
    ["soil_moisture_3_to_9cm", "soilRootPct", 100]
];
var CURRENT_EXTRA_NAMES = CURRENT_EXTRAS.map(function (f) { return f[0]; });

// weatherData.extra: the current values above plus today's row of the daily block
function _detailExtras(current, today) {
    var o = {};
    CURRENT_EXTRAS.forEach(function (f) {
        o[f[1]] = f[2] ? [current[f[0]], f[2]] : current[f[0]];
    });
    var t = today || {};
    o.apparentMaxC = t.apparentMaxC;
    o.apparentMinC = t.apparentMinC;
    o.windMaxKmh = t.windKmh;
    o.gustMaxKmh = t.gustKmh;
    o.rainTodayMm = t.rainMm;
    o.showersTodayMm = t.showersMm;
    o.snowTodayCm = t.snowCm;
    o.precipHours = t.precipHours;
    o.precipProbMaxPct = t.precipProb;
    o.daylightSec = t.daylightSec;
    o.sunshineSec = t.sunshineSec;
    o.radiationMJ = t.radiationMJ;
    o.et0Mm = t.et0Mm;
    o.uvClearSkyMax = t.uvClearSkyMax;
    return Common.extras(o);
}

// "current.precipitation" is the amount that fell in the last `interval` seconds (normally 900), not a
// rate: turn it into mm/h, which is what the widget shows. Done per answer, each has its own interval.
function _precipToRate(current) {
    if (current && current.interval > 0 && !isNaN(_num(current.precipitation)))
        current.precipitation = current.precipitation * 3600 / current.interval;
    return current;
}

function fetchCurrent(service, chain, idx, plain) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var tz = service.timezone;
    var requestedDays = Math.min(service.forecastDays, 16);
    var url = "https://api.open-meteo.com/v1/forecast"
        + "?latitude=" + service.latitude
        + "&longitude=" + service.longitude
        + "&timezone=" + encodeURIComponent(tz.length > 0 ? tz : "auto")
        + "&forecast_days=" + requestedDays
        + "&current=" + CURRENT_PARAMS + (plain ? "" : "," + CURRENT_EXTRA_NAMES.join(","))
        + "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,"
        + "precipitation_sum,snowfall_sum,precipitation_probability_max,wind_speed_10m_max,wind_direction_10m_dominant,"
        + "uv_index_max,pressure_msl_mean,visibility_mean" + DAILY_EXTRA_PARAMS
        + W.openMeteoModelParam(service.openMeteoModel, service.countryCode);

    var req = Dbg.xhr("Open-Meteo", "fetchCurrent");
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            // a rejected parameter must never cost the weather itself: ask once more without the extras
            if (req.status === 400 && !plain) {
                Dbg.warn("Open-Meteo", "request rejected (HTTP 400) → asking again without the extra detail values");
                fetchCurrent(service, chain, idx, true);
                return;
            }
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
        if (!d || !d.current) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        var c = _precipToRate(d.current);
        var nd = _parseDailyArray(d, requestedDays);

        // National high-res models (ICON-D2 for Germany, AROME for France,
        // UKMO for the UK, etc.) each cover a different number of days, and
        // several of them omit some "current" fields entirely (UV index
        // most commonly, but precipitation/visibility too) - Open-Meteo
        // represents both cases as null rather than erroring. Detect both
        // here rather than trusting a hardcoded per-country day/field list,
        // since coverage changes over time.
        var currentNeedsBackfill = _isCurrentIncomplete(c);
        var dailyNeedsBackfill = nd.length < requestedDays || nd.some(_isDailyIncomplete);
        Dbg.log("Open-Meteo", "model: " + (W.openMeteoModelParam(service.openMeteoModel, service.countryCode).replace("&models=", "") || "default best_match") + " (setting \"" + service.openMeteoModel + "\", country " + (service.countryCode || "?") + "); days requested " + requestedDays + ", received " + nd.length + "; current block " + (currentNeedsBackfill ? "INCOMPLETE" : "complete") + ", daily block " + (dailyNeedsBackfill ? "INCOMPLETE" : "complete") + ((currentNeedsBackfill || dailyNeedsBackfill) ? " → second request to the global best-match model will fill the gaps" : " → no backup request needed"));

        function finalize(finalCurrent, finalDaily) {
            if (service._refreshGen !== gen) return;
            r.weatherDataStaged = {
                temperatureC:        _num(finalCurrent.temperature_2m),
                apparentC:           _num(finalCurrent.apparent_temperature),
                humidityPercent:     _num(finalCurrent.relative_humidity_2m),
                windKmh:             _num(finalCurrent.wind_speed_10m),
                windDirection:       _num(finalCurrent.wind_direction_10m),
                pressureHpa:         _num(finalCurrent.pressure_msl),   // sea-level pressure (matches Foreca et al.)
                pressureStationHpa:  _num(finalCurrent.surface_pressure), // pressure at the surface (station / ground level)
                dewPointC:           _num(finalCurrent.dew_point_2m),
                visibilityKm:        isNaN(_num(finalCurrent.visibility)) ? NaN : finalCurrent.visibility / 1000.0,
                weatherCode:         _numOr(finalCurrent.weather_code, -1),
                isDay:               _numOr(finalCurrent.is_day, -1),
                precipMmh:           _num(finalCurrent.precipitation),
                uvIndex:             _num(finalCurrent.uv_index),
                snowDepthCm:         isNaN(_num(finalCurrent.snow_depth)) ? NaN : finalCurrent.snow_depth * 100,
                locationUtcOffsetMins: (d.utc_offset_seconds !== undefined) ? Math.round(d.utc_offset_seconds / 60) : 0,
                sunriseTimeText:     (d.daily && d.daily.sunrise && d.daily.sunrise.length > 0) ? Qt.formatTime(new Date(d.daily.sunrise[0]), "HH:mm") : "--",
                sunsetTimeText:      (d.daily && d.daily.sunset  && d.daily.sunset.length  > 0) ? Qt.formatTime(new Date(d.daily.sunset[0]),  "HH:mm") : "--",
                dailyData:           finalDaily,
                extra:               _detailExtras(finalCurrent, finalDaily[0])
            };
            r.loading = false;
            r.updateText = service._formatUpdateText("openMeteo");

            // No native alerts: LibreWXR / FOSS supply them when selected
            service._fetchAlertsIfNeeded();
        }

        if (!currentNeedsBackfill && !dailyNeedsBackfill) {
            finalize(c, nd);
            return;
        }

        // Fetch the same range from Open-Meteo's global best-match blend and
        // use it to fill in just the current-fields/days the high-res model
        // didn't cover. _mergeCurrent/_mergeDailyArrays are no-ops for any
        // field the primary model DID report, so it's safe to call this even
        // when only one of the two actually needs backfilling.
        _fetchBackup(service, gen, requestedDays, function (backupCurrent, backupNd) {
            finalize(_mergeCurrent(c, backupCurrent), _mergeDailyArrays(nd, backupNd, requestedDays));
        });
    };
    req.send();
}

// A "current" reading is incomplete when the primary (often national
// high-res) model doesn't report a field for it. temperature/weather_code
// are must-have; uv_index/precipitation/visibility are the fields most
// commonly missing from high-res models' current block - this is the exact
// condition behind the "UV index shows 0" reports: a bare null used to sail
// through untouched and get coerced to 0 by QML's real-property binding.
function _isCurrentIncomplete(c) {
    if (!c) return true;
    if (isNaN(_num(c.temperature_2m))) return true;
    if (isNaN(_num(c.weather_code))) return true;
    if (isNaN(_num(c.uv_index))) return true;
    if (isNaN(_num(c.precipitation))) return true;
    if (isNaN(_num(c.visibility))) return true;
    return false;
}

// Fills in only the current fields the primary model left null, keeping
// every field it DID report (never a wholesale swap to the coarser blend).
function _mergeCurrent(primary, backup) {
    var fields = ["temperature_2m", "apparent_temperature", "relative_humidity_2m",
        "weather_code", "wind_speed_10m", "wind_direction_10m", "pressure_msl", "surface_pressure",
        "dew_point_2m", "visibility", "is_day", "precipitation", "uv_index", "snow_depth"];
    var flag = { used: false };
    var merged = {};
    for (var i = 0; i < fields.length; ++i)
        merged[fields[i]] = _pickField(primary, backup, fields[i], flag);
    if (flag.used) merged.isBackupModel = true;
    _mergeExtras(merged, primary, backup, CURRENT_EXTRA_NAMES);
    return merged;
}

// Parses the "daily" block of an Open-Meteo /v1/forecast response into the
// widget's internal per-day shape. Shared by the primary (model-specific)
// fetch and the best-match backup fetch used to fill gaps beyond a national
// high-res model's forecast horizon.
function _parseDailyArray(d, requestedDays) {
    var nd = [];
    if (d.daily && d.daily.time) {
        var maxD = Math.min(requestedDays, d.daily.time.length);
        for (var i = 0; i < maxD; ++i)
            nd.push(Object.assign({
                day: Qt.formatDate(new Date(d.daily.time[i]), "ddd"),
                dateStr: d.daily.time[i],
                maxC: d.daily.temperature_2m_max[i],
                minC: d.daily.temperature_2m_min[i],
                code: d.daily.weather_code[i],
                precipMm: d.daily.precipitation_sum ? d.daily.precipitation_sum[i] : NaN,
                snowCm: d.daily.snowfall_sum ? d.daily.snowfall_sum[i] : NaN,
                precipProb: d.daily.precipitation_probability_max ? d.daily.precipitation_probability_max[i] : NaN,
                windKmh: d.daily.wind_speed_10m_max ? d.daily.wind_speed_10m_max[i] : NaN,
                windDir: d.daily.wind_direction_10m_dominant ? d.daily.wind_direction_10m_dominant[i] : NaN,
                uvMax: d.daily.uv_index_max ? d.daily.uv_index_max[i] : NaN,
                pressureHpa: d.daily.pressure_msl_mean ? d.daily.pressure_msl_mean[i] : NaN,
                visibilityKm: d.daily.visibility_mean ? d.daily.visibility_mean[i] / 1000.0 : NaN
            }, _dailyExtras(d, i)));
    }
    return nd;
}

// A day is "incomplete" when the national high-res model has no forecast
// for it, OR when it covers the day but leaves one field null - Open-Meteo
// represents both cases as null rather than omitting the day or erroring,
// so length alone isn't a reliable signal. UV is the field most commonly
// missing (ICON-D2, AROME, UKMO, etc. cover temp/code but not
// uv_index_max), but precip probability, wind, pressure and visibility can
// be missing too; all are checked so the per-field merge below can fill in
// just the missing value(s) without touching fields the model DID report.
function _isDailyIncomplete(entry) {
    if (!entry) return true;
    if (isNaN(_num(entry.maxC))) return true;
    if (isNaN(_num(entry.minC))) return true;
    if (isNaN(_num(entry.code))) return true;
    if (isNaN(_num(entry.uvMax))) return true;
    if (isNaN(_num(entry.precipMm))) return true;
    if (isNaN(_num(entry.precipProb))) return true;
    if (isNaN(_num(entry.windKmh))) return true;
    if (isNaN(_num(entry.pressureHpa))) return true;
    if (isNaN(_num(entry.visibilityKm))) return true;
    return false;
}

// Fetches the same current + daily range from Open-Meteo's global best-match
// blend, used to fill in whichever current fields and/or days the primary
// (often national high-res) model didn't cover. Deliberately omits &models=
// so Open-Meteo picks its own default, which has full worldwide coverage.
function _fetchBackup(service, gen, requestedDays, callback) {
    var tz = service.timezone;
    var url = "https://api.open-meteo.com/v1/forecast"
        + "?latitude=" + service.latitude
        + "&longitude=" + service.longitude
        + "&timezone=" + encodeURIComponent(tz.length > 0 ? tz : "auto")
        + "&forecast_days=" + requestedDays
        + "&current=" + CURRENT_PARAMS + "," + CURRENT_EXTRA_NAMES.join(",")
        + "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,"
        + "precipitation_sum,snowfall_sum,precipitation_probability_max,wind_speed_10m_max,wind_direction_10m_dominant,"
        + "uv_index_max,pressure_msl_mean,visibility_mean" + DAILY_EXTRA_PARAMS;

    var req = Dbg.xhr("Open-Meteo", "_fetchBackup");
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen || req.status !== 200) {
            callback(null, []);
            return;
        }
        try {
            var d = JSON.parse(req.responseText);
            callback(_precipToRate(d.current) || null, _parseDailyArray(d, requestedDays));
        } catch (e) {
            callback(null, []);
        }
    };
    req.send();
}

// Merges the model-specific daily array with the best-match backup on a
// PER-FIELD basis, matched by dateStr so timezone/date-boundary differences
// between the two requests can't misalign the days (positional fallback for
// a day the primary fetch didn't return at all). A day flagged incomplete
// only has the specific field(s) that were actually null replaced - e.g. a
// day missing just uvMax keeps its high-res maxC/minC/windKmh/etc. rather
// than being swapped wholesale for the coarser blend's numbers.
function _mergeDailyArrays(primary, backup, requestedDays) {
    var backupByDate = {};
    for (var i = 0; i < backup.length; ++i)
        backupByDate[backup[i].dateStr] = backup[i];

    var fields = ["day", "dateStr", "maxC", "minC", "code", "precipMm", "snowCm",
        "precipProb", "windKmh", "windDir", "uvMax", "pressureHpa", "visibilityKm"];
    var merged = [];
    var len = Math.max(primary.length, requestedDays);
    for (var j = 0; j < len; ++j) {
        var entry = primary[j];
        if (!_isDailyIncomplete(entry)) {
            merged.push(entry);
            continue;
        }
        var backupEntry = (entry && backupByDate[entry.dateStr]) ? backupByDate[entry.dateStr] : backup[j];
        if (!entry && !backupEntry) continue; // nothing for this slot from either source

        var flag = { used: false };
        var mergedEntry = {};
        for (var k = 0; k < fields.length; ++k)
            mergedEntry[fields[k]] = _pickField(entry, backupEntry, fields[k], flag);
        // Only flagged when a field actually came from the blend - a day
        // can trip _isDailyIncomplete and still have every field filled by
        // the primary model except the one that triggered the check.
        _mergeExtras(mergedEntry, entry, backupEntry, DAILY_EXTRA_FIELDS);
        if (flag.used) mergedEntry.isBackupModel = true;
        merged.push(mergedEntry);
    }
    return merged;
}

// Open-Meteo's air quality and pollen are fetched in WeatherService.qml (_fetchAirQualityOpenMeteo).

function fetchHourly(service, dateStr) {
    var r = service.weatherRoot;
    _loadHourlyRange(service, dateStr, dateStr, "fetchHourly", true,
        function (map) { r.setHourlyResult(dateStr, map[dateStr] || []); },
        function () { r.hourlyData = []; });
}

// Same request and the same result as fetchHourly (all columns, the closing midnight entry, the
// best-match backfill), but handed to `callback(hourlyArray)` instead of being written into the
// shared hourlyData - so several days can be loaded side by side, and so the answer is the one the
// Forecast tab would ask for itself (the hourly cache can serve it without a second request).
// `callback` is called exactly once; with [] when the request failed.
function fetchHourlyDirect(service, dateStr, callback) {
    _loadHourlyRange(service, dateStr, dateStr, "hourlyDirect", false,
        function (map) { callback(map[dateStr] || []); },
        function () { callback([]); });
}

// The hours of every day from firstDate to lastDate (yyyy-MM-dd) in ONE request. Open-Meteo
// answers the whole forecast (16 days x 24 hours) in a single reply of a few KB, and counts such a
// request as ~1.1 calls - the same as one day. `callback(map)` gets { "yyyy-MM-dd": [hours] } in the
// same shape as fetchHourly, or {} when the request failed. Called exactly once.
function fetchHourlyAll(service, firstDate, lastDate, callback) {
    _loadHourlyRange(service, firstDate, lastDate, "hourlyAll", false,
        function (map) { callback(map); },
        function () { callback({}); });
}

function _hourlyUrl(service, firstDate, endDate, withModel) {
    var tz = service.timezone;
    return "https://api.open-meteo.com/v1/forecast?latitude="
        + service.latitude
        + "&longitude=" + service.longitude
        + "&timezone=" + encodeURIComponent(tz.length > 0 ? tz : "auto")
        + "&hourly=temperature_2m,weather_code,wind_speed_10m,wind_direction_10m,relative_humidity_2m,precipitation_probability,precipitation,pressure_msl,visibility,uv_index" + HOURLY_EXTRA_PARAMS
        + "&start_date=" + firstDate + "&end_date=" + endDate
        + (withModel ? W.openMeteoModelParam(service.openMeteoModel, service.countryCode) : "");
}

function _addDays(dateStr, n) {
    var d = new Date(dateStr + "T00:00:00");
    d.setDate(d.getDate() + n);
    return Qt.formatDate(d, "yyyy-MM-dd");
}

function _dateRange(firstDate, lastDate) {
    var out = [];
    var d = firstDate;
    while (d <= lastDate && out.length < 20) {
        out.push(d);
        d = Common.nextDateStr(d);
    }
    return out;
}

// The request behind fetchHourly / fetchHourlyDirect / fetchHourlyAll. onDone(map) gets
// { dateStr: [hours] } for every day of the range, onFail() is called when the request (or its
// answer) was unusable. useGen=true drops the answer silently when a newer refresh cycle has
// started in the meantime (the shared hourlyData path).
function _loadHourlyRange(service, firstDate, lastDate, label, useGen, onDone, onFail) {
    var gen = service._refreshGen;
    var dates = _dateRange(firstDate, lastDate);
    if (dates.length === 0) {
        onFail();
        return;
    }
    function stale() { return useGen && service._refreshGen !== gen; }
    function build(d) {
        var map = {};
        for (var i = 0; i < dates.length; ++i)
            map[dates[i]] = _parseHourlyArray(d, dates[i], Common.nextDateStr(dates[i]));
        return map;
    }
    function send(endDate, withModel, lbl, handler) {
        var req = Dbg.xhr("Open-Meteo", lbl);
        req.open("GET", _hourlyUrl(service, firstDate, endDate, withModel));
        req.onreadystatechange = function () {
            if (req.readyState === XMLHttpRequest.DONE)
                handler(req);
        };
        req.send();
    }
    function primary(endDate) {
        send(endDate, true, label, function (req) {
            if (stale()) return;
            // end_date is one day past the last day so the answer also carries that day's closing
            // midnight hour. On the very last day of the forecast range that day does not exist
            // (HTTP 400): ask again without it.
            if (req.status === 400 && endDate !== lastDate) {
                Dbg.log("Open-Meteo", "hourly " + firstDate + " … " + endDate + " refused (HTTP 400, probably past the end of the forecast) → asking again up to " + lastDate + ", without the closing midnight hour");
                primary(lastDate);
                return;
            }
            if (req.status !== 200) {
                onFail();
                return;
            }
            var map;
            try {
                map = build(JSON.parse(req.responseText));
            } catch (e) {
                Dbg.warn("Open-Meteo", "hourly answer for " + firstDate + " … " + lastDate + " could not be read: " + e);
                onFail();
                return;
            }

            // Same national-model horizon issue as the daily forecast: if a day falls outside the
            // high-res model's coverage, Open-Meteo returns either no hours or null-filled hours
            // for it. Backfill those days from the global best-match blend (one extra request).
            var needy = dates.filter(function (ds) {
                return map[ds].length === 0 || map[ds].some(_isHourlyIncomplete);
            });
            if (needy.length === 0) {
                onDone(map);
                return;
            }
            Dbg.log("Open-Meteo", "hourly data incomplete for " + needy.length + " day(s) (" + needy.join(", ") + ") → backfilling from the global best-match model");
            send(endDate, false, "_fetchHourlyBackup", function (breq) {
                if (stale()) return;
                if (breq.status === 200) {
                    try {
                        var bmap = build(JSON.parse(breq.responseText));
                        needy.forEach(function (ds) {
                            map[ds] = _mergeHourlyArrays(map[ds], bmap[ds]);
                        });
                    } catch (e) {
                        Dbg.warn("Open-Meteo", "hourly backfill answer could not be read: " + e);
                    }
                }
                onDone(map);
            });
        });
    }
    // end_date: one day past the last day, for the closing midnight hour - except when that day is
    // beyond what the API serves (it answers up to today + 15 days; a later end_date is refused with
    // HTTP 400, as the last day of a 16-day forecast would be). The 400 retry above stays as the
    // safety net for the time-zone edges, where "today" differs by a day.
    var closingEnd = Common.nextDateStr(lastDate);
    var maxEnd = _addDays(Qt.formatDate(new Date(), "yyyy-MM-dd"), 15);
    primary(closingEnd > maxEnd ? lastDate : closingEnd);
}

// Parses the "hourly" block of an Open-Meteo /v1/forecast response into the
// widget's internal per-hour shape. Shared by the primary (model-specific)
// fetch and the best-match backup fetch. When dateStr/nextDateStr are given,
// keeps only dateStr's own hours plus nextDateStr's exact 00:00 entry
// (flagged isNextDay) - the response covers both dates (see fetchHourly),
// so this is what actually closes the hourly forecast's loop at midnight.
function _parseHourlyArray(d, dateStr, nextDateStr) {
    var arr = [];
    if (d.hourly && d.hourly.time)
        for (var i = 0; i < d.hourly.time.length; ++i) {
            var t = d.hourly.time[i];
            var isTarget = !dateStr || t.substring(0, 10) === dateStr;
            var isClosing = !isTarget && nextDateStr && t === (nextDateStr + "T00:00");
            if (dateStr && !isTarget && !isClosing) continue;
            var entry = {
                timeIso: t,
                hour: Qt.formatTime(new Date(t), "HH:mm"),
                tempC: d.hourly.temperature_2m[i],
                code: d.hourly.weather_code[i],
                windKmh: d.hourly.wind_speed_10m[i],
                windDeg: d.hourly.wind_direction_10m ? d.hourly.wind_direction_10m[i] : NaN,
                humidity: d.hourly.relative_humidity_2m[i],
                precipProb: d.hourly.precipitation_probability ? d.hourly.precipitation_probability[i] : NaN,
                precipMm: d.hourly.precipitation ? d.hourly.precipitation[i] : NaN,
                pressureHpa: d.hourly.pressure_msl ? d.hourly.pressure_msl[i] : NaN,
                visibilityKm: d.hourly.visibility ? d.hourly.visibility[i] / 1000.0 : NaN,
                uvIndex: d.hourly.uv_index ? d.hourly.uv_index[i] : NaN
            };
            Object.assign(entry, _hourlyExtras(d, i));
            if (isClosing) entry.isNextDay = true;
            arr.push(entry);
        }
    return arr;
}

// An hour is "incomplete" when the national high-res model has no data for
// it, OR reports some fields but leaves others null. Mirrors
// _isDailyIncomplete: UV is checked here too now - previously it wasn't,
// so an hourly-only null UV silently passed through as "0 (Low)" even
// after the equivalent daily bug was fixed.
function _isHourlyIncomplete(entry) {
    if (!entry) return true;
    if (isNaN(_num(entry.tempC))) return true;
    if (isNaN(_num(entry.code))) return true;
    if (isNaN(_num(entry.uvIndex))) return true;
    if (isNaN(_num(entry.windKmh))) return true;
    if (isNaN(_num(entry.humidity))) return true;
    if (isNaN(_num(entry.pressureHpa))) return true;
    if (isNaN(_num(entry.visibilityKm))) return true;
    return false;
}

// Fetches the same day (plus the following day, for the midnight-closing
// entry) from Open-Meteo's global best-match blend to use as backfill.
// Deliberately omits &models= so Open-Meteo picks its own default, which has
// full worldwide coverage.
function _mergeHourlyArrays(primary, backup) {
    var backupByTime = {};
    for (var i = 0; i < backup.length; ++i)
        backupByTime[backup[i].timeIso] = backup[i];

    var fields = ["timeIso", "hour", "tempC", "code", "windKmh", "windDeg", "humidity",
        "precipProb", "precipMm", "pressureHpa", "visibilityKm", "uvIndex"];
    var len = Math.max(primary.length, backup.length);
    var merged = [];
    for (var j = 0; j < len; ++j) {
        var entry = primary[j];
        if (!_isHourlyIncomplete(entry)) {
            merged.push(entry);
            continue;
        }
        var backupEntry = (entry && backupByTime[entry.timeIso]) ? backupByTime[entry.timeIso] : backup[j];
        if (!entry && !backupEntry) continue;

        var flag = { used: false };
        var mergedEntry = {};
        for (var k = 0; k < fields.length; ++k)
            mergedEntry[fields[k]] = _pickField(entry, backupEntry, fields[k], flag);
        _mergeExtras(mergedEntry, entry, backupEntry, HOURLY_EXTRA_FIELDS);
        if (flag.used) mergedEntry.isBackupModel = true;
        // Neither field is in `fields` (nothing to backfill per-field) -
        // carry the flag itself across the merge so the closing midnight
        // entry stays marked whichever side it came from.
        if ((entry && entry.isNextDay) || (backupEntry && backupEntry.isNextDay))
            mergedEntry.isNextDay = true;
        merged.push(mergedEntry);
    }
    return merged;
}
