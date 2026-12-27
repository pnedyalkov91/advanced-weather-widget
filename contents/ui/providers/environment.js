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
 * environment.js - air quality and pollen from the SELECTED weather provider.
 *
 * No provider borrows another's data. Open-Meteo has its own code (WeatherService.qml and
 * forecast/EnvForecast.qml); every other provider that has an air-quality or pollen service is
 * here. A provider that has none is answered "unsupported" without any request.
 *
 *   fetch(service, provider, mode, callback)      mode: "now" | "days"
 *   callback({
 *       air:    "ok" | "none" | "plan" | "unsupported" | "failed",
 *       pollen: "ok" | "none" | "plan" | "unsupported" | "failed",
 *       now:    values | null,
 *       days:   { "yyyy-MM-dd": { "HH:00": values } },
 *       levelPollen: true when pollen is a level, not a grain count
 *   })
 *
 *   "none" = the provider answered, but with no values (not covered here, or left out for this plan)
 *   "plan" = the provider refused this part for the key (HTTP 402 / 403)
 *
 * values: pm10, pm2_5, no2, o3, so2 (µg/m³), co (mg/m³), usAqi, europeanAqi, aqhi and the pollen
 * keys (grains/m³; with levelPollen the position of the provider's level on the widget's scale).
 *
 * WeatherAPI, Visual Crossing and Pirate Weather carry these values in their weather answers: the
 * URL used here is the weather module's own, so Shared.xhr joins or reuses that request.
 */

.pragma library
.import "../js/core/debug.js" as Dbg
.import "../js/environment/airQuality.js" as AQI
.import "../js/network/sharedGet.js" as Shared
.import "../js/network/refusals.js" as Refusals
.import "weather/weatherApi.js" as WeatherApi
.import "weather/visualCrossing.js" as VisualCrossing
.import "weather/pirateWeather.js" as PirateWeather

var _REUSE_MS = 10 * 60000;          // dedicated air-quality answers are hourly data
var _WEATHERBIT_REUSE_MS = 60 * 60000;   // about 50 calls a day on the free plan

var _refused = {};                   // "provider|part|key" -> { status, until }

var _AIR_KEYS = ["pm10", "pm2_5", "no2", "o3", "so2", "co"];
var _MOLAR = { o3: 48.00, no2: 46.01, so2: 64.07, co: 28.01 };

// ── small helpers ───────────────────────────────────────────────────────────

function _num(v) {
    if (v === null || v === undefined || v === "" || v === -999)
        return NaN;
    var n = Number(v);
    return isFinite(n) && n >= 0 ? n : NaN;
}

function _ppbToUgm3(ppb, gas) {
    return ppb * _MOLAR[gas] / 24.45;
}

function _two(n) {
    return (n < 10 ? "0" : "") + n;
}

/** The place's date and hour of the instant `ms`. */
function _local(ms, offsetMins) {
    var d = new Date(ms + offsetMins * 60000);
    return {
        date: d.getUTCFullYear() + "-" + _two(d.getUTCMonth() + 1) + "-" + _two(d.getUTCDate()),
        hour: _two(d.getUTCHours()) + ":00"
    };
}

/** Merges the values that are numbers into target. */
function _merge(target, values) {
    for (var k in values)
        if (!isNaN(values[k]))
            target[k] = values[k];
    return target;
}

function _hasAny(values, keys) {
    for (var i = 0; i < keys.length; ++i)
        if (values[keys[i]] !== undefined && !isNaN(values[keys[i]]))
            return true;
    return false;
}

function _putHour(res, date, hour, values) {
    if (!date || !hour || (!_hasAny(values, Object.keys(values))))
        return;
    if (!res.days[date])
        res.days[date] = {};
    res.days[date][hour] = _merge(res.days[date][hour] || {}, values);
}

function _putAt(res, ms, ctx, values) {
    var at = _local(ms, ctx.offset);
    _putHour(res, at.date, at.hour, values);
}

function _putNow(res, values) {
    if (!_hasAny(values, Object.keys(values)))
        return;
    res.now = _merge(res.now || {}, values);
}

/** µg/m³ in, the widget's row out (CO in mg/m³). */
function _air(pm10, pm25, no2, o3, so2, coUgm3) {
    var co = _num(coUgm3);
    return {
        pm10: _num(pm10),
        pm2_5: _num(pm25),
        no2: _num(no2),
        o3: _num(o3),
        so2: _num(so2),
        co: isNaN(co) ? NaN : co / 1000
    };
}

// Providers that only give a level: where it sits on the widget's 0-12 pollen scale.
var _LEVELS_4 = [0, 1.2, 3.7, 6.1, 9.6];          // Weatherbit 0-4
var _LEVELS_5 = [0, 0.8, 1.8, 3.7, 6.1, 9.6];     // Tomorrow.io 0-5

function _level(v, table) {
    var n = _num(v);
    if (isNaN(n))
        return NaN;
    n = Math.round(n);
    return n < table.length ? table[n] : table[table.length - 1];
}

// ── the providers ───────────────────────────────────────────────────────────
// requests(ctx) lists the requests of one fetch: { parts, url, headers, shared, reuseMs, parse(json, res, ctx) }
// `shared` marks the provider's own weather URL (its refusals belong to the weather fetch).

var _SOURCES = {};

_SOURCES.weatherApi = {
    air: true,
    pollen: true,
    key: function (s) { return s._waKey(); },
    requests: function (ctx) {
        return [{
            parts: ["air", "pollen"],
            url: WeatherApi._forecastUrl(ctx.service, ctx.key),
            shared: true,
            parse: _parseWeatherApi
        }];
    }
};

function _weatherApiRow(o) {
    var a = (o && o.air_quality) || {};
    var row = _air(a.pm10, a.pm2_5, a.no2, a.o3, a.so2, a.co);
    var p = (o && o.pollen) || {};
    for (var name in p)
        row[String(name).toLowerCase()] = _num(p[name]);
    return row;
}

function _parseWeatherApi(d, res) {
    _putNow(res, _weatherApiRow(d.current));
    var days = (d.forecast && d.forecast.forecastday) || [];
    for (var i = 0; i < days.length; ++i) {
        var hours = days[i].hour || [];
        for (var h = 0; h < hours.length; ++h) {
            var t = String(hours[h].time || "");
            _putHour(res, t.substring(0, 10), t.substring(11, 13) + ":00", _weatherApiRow(hours[h]));
        }
    }
}

_SOURCES.visualCrossing = {
    air: true,
    pollen: false,
    key: function (s) { return s._vcKey(); },
    requests: function (ctx) {
        if (ctx.mode === "now")
            return [{
                parts: ["air"],
                url: VisualCrossing._currentUrl(ctx.service, ctx.key),
                shared: true,
                parse: _parseVisualCrossing
            }];
        // Visual Crossing forecasts air quality for 5 days
        var from = _local(ctx.nowMs, ctx.offset).date;
        var to = _local(ctx.nowMs + 4 * 86400000, ctx.offset).date;
        return [{
            parts: ["air"],
            url: "https://weather.visualcrossing.com/VisualCrossingWebServices/rest/services/timeline/"
                + ctx.service.latitude + "," + ctx.service.longitude + "/" + from + "/" + to
                + "?key=" + encodeURIComponent(ctx.key)
                + "&unitGroup=metric&include=hours"
                + "&elements=datetime,pm10,pm2p5,no2,o3,so2,co,aqius",
            parse: _parseVisualCrossing
        }];
    }
};

function _visualCrossingRow(o) {
    var row = _air(o.pm10, o.pm2p5, o.no2, o.o3, o.so2, o.co);
    row.usAqi = _num(o.aqius);
    return row;
}

function _parseVisualCrossing(d, res) {
    if (d.currentConditions)
        _putNow(res, _visualCrossingRow(d.currentConditions));
    var days = d.days || [];
    for (var i = 0; i < days.length; ++i) {
        var hours = days[i].hours || [];
        for (var h = 0; h < hours.length; ++h)
            _putHour(res, days[i].datetime, String(hours[h].datetime || "").substring(0, 2) + ":00", _visualCrossingRow(hours[h]));
    }
}

_SOURCES.pirateWeather = {
    air: true,
    pollen: false,
    key: function (s) { return s._pwKey(); },
    requests: function (ctx) {
        var standard = PirateWeather._aqiRequestStandard(ctx.service);
        return [{
            parts: ["air"],
            url: PirateWeather._forecastUrl(ctx.service, ctx.key, standard),
            shared: true,
            parse: function (d, res, c) {
                _parsePirateWeather(d, res, c, standard);
            }
        }];
    }
};

function _pirateRow(o, standard) {
    var no2 = _num(o.no2Concentration), o3 = _num(o.ozoneConcentration);
    var so2 = _num(o.so2Concentration), co = _num(o.coConcentration);
    var row = _air(o.pm10, o.pm25, _ppbToUgm3(no2, "no2"), _ppbToUgm3(o3, "o3"), _ppbToUgm3(so2, "so2"), _ppbToUgm3(co, "co"));
    var index = _num(o.airQualityIndex);
    if (standard === "us")
        row.usAqi = index;
    else if (standard === "eu")
        row.europeanAqi = index;
    else if (standard === "ca")
        row.aqhi = index;
    return row;
}

function _parsePirateWeather(d, res, ctx, standard) {
    if (d.currently)
        _putNow(res, _pirateRow(d.currently, standard));
    var hours = (d.hourly && d.hourly.data) || [];
    for (var i = 0; i < hours.length; ++i)
        _putAt(res, hours[i].time * 1000, ctx, _pirateRow(hours[i], standard));
}

_SOURCES.openWeather = {
    air: true,
    pollen: false,
    key: function (s) { return s._owKey(); },
    requests: function (ctx) {
        // one request: the current hour and 4 days of hours
        return [{
            parts: ["air"],
            url: "https://api.openweathermap.org/data/2.5/air_pollution/forecast?lat=" + ctx.service.latitude
                + "&lon=" + ctx.service.longitude + "&appid=" + encodeURIComponent(ctx.key),
            parse: _parseOpenWeather
        }];
    }
};

function _parseOpenWeather(d, res, ctx) {
    var list = d.list || [];
    for (var i = 0; i < list.length; ++i) {
        var c = list[i].components || {};
        _putAt(res, list[i].dt * 1000, ctx, _air(c.pm10, c.pm2_5, c.no2, c.o3, c.so2, c.co));
    }
}

_SOURCES.weatherbit = {
    air: true,
    pollen: true,
    levelPollen: true,
    currentPollenOnly: true,
    key: function (s) { return s._wbKey(); },
    requests: function (ctx) {
        var place = "lat=" + ctx.service.latitude + "&lon=" + ctx.service.longitude + "&key=" + encodeURIComponent(ctx.key);
        if (ctx.mode === "now")
            return [{
                parts: ["air", "pollen"],
                url: "https://api.weatherbit.io/v2.0/current/airquality?" + place,
                reuseMs: _WEATHERBIT_REUSE_MS,
                parse: _parseWeatherbit
            }];
        // the forecast has no pollen fields
        return [{
            parts: ["air"],
            url: "https://api.weatherbit.io/v2.0/forecast/airquality?" + place + "&hours=72",
            reuseMs: _WEATHERBIT_REUSE_MS,
            parse: _parseWeatherbit
        }];
    }
};

function _weatherbitRow(o) {
    var row = _air(o.pm10, o.pm25, o.no2, o.o3, o.so2, o.co);
    row.usAqi = _num(o.aqi);
    row.tree = _level(o.pollen_level_tree, _LEVELS_4);
    row.grass = _level(o.pollen_level_grass, _LEVELS_4);
    row.weed = _level(o.pollen_level_weed, _LEVELS_4);
    return row;
}

function _parseWeatherbit(d, res, ctx) {
    var data = d.data || [];
    for (var i = 0; i < data.length; ++i) {
        var t = String(data[i].timestamp_local || "");
        if (t.length >= 13)
            _putHour(res, t.substring(0, 10), t.substring(11, 13) + ":00", _weatherbitRow(data[i]));
        else if (ctx.mode === "now")
            _putNow(res, _weatherbitRow(data[i]));
    }
}

_SOURCES.qWeather = {
    air: true,
    pollen: false,
    key: function (s) { return s._qwKey(); },
    requests: function (ctx) {
        // QWeather takes the coordinates with at most two decimals
        var place = Number(ctx.service.latitude).toFixed(2) + "/" + Number(ctx.service.longitude).toFixed(2);
        return [{
            parts: ["air"],
            url: ctx.service._qwHost() + "/airquality/v1/" + (ctx.mode === "now" ? "current/" : "hourly/") + place,
            headers: [["X-QW-Api-Key", ctx.key]],
            parse: _parseQWeather
        }];
    }
};

function _qWeatherRow(o) {
    var row = _air(NaN, NaN, NaN, NaN, NaN, NaN);
    var codes = { "pm2p5": "pm2_5", "pm10": "pm10", "no2": "no2", "o3": "o3", "so2": "so2", "co": "co" };
    var list = o.pollutants || [];
    for (var i = 0; i < list.length; ++i) {
        var key = codes[list[i].code];
        var con = list[i].concentration || {};
        var v = _num(con.value);
        if (!key || isNaN(v))
            continue;
        var unit = String(con.unit || "").toLowerCase();
        if (unit.indexOf("ppm") >= 0)
            v = _ppbToUgm3(v * 1000, key);
        else if (unit.indexOf("ppb") >= 0)
            v = _ppbToUgm3(v, key);
        else if (unit.indexOf("mg") === 0)
            v = v * 1000;
        row[key] = key === "co" ? v / 1000 : v;
    }
    var indexes = o.indexes || [];
    for (var j = 0; j < indexes.length; ++j)
        if (indexes[j].code === "us-epa")
            row.usAqi = _num(indexes[j].aqi);
    return row;
}

function _parseQWeather(d, res, ctx) {
    if (d.pollutants || d.indexes)
        _putNow(res, _qWeatherRow(d));
    var hours = d.hours || [];
    for (var i = 0; i < hours.length; ++i) {
        var ms = Date.parse(hours[i].forecastTime);
        if (!isNaN(ms))
            _putAt(res, ms, ctx, _qWeatherRow(hours[i]));
    }
}

_SOURCES.tomorrowIo = {
    air: true,
    pollen: true,
    levelPollen: true,
    key: function (s) { return s._tioKey(); },
    requests: function (ctx) {
        // two requests: a plan may include one set of fields and not the other
        function url(fields) {
            return "https://api.tomorrow.io/v4/timelines?location=" + ctx.service.latitude + "," + ctx.service.longitude
                + "&fields=" + fields + "&timesteps=1h&units=metric&apikey=" + encodeURIComponent(ctx.key);
        }
        return [{
            parts: ["air"],
            url: url("particulateMatter25,particulateMatter10,pollutantO3,pollutantNO2,pollutantSO2,pollutantCO,epaIndex"),
            parse: _parseTomorrowIo
        }, {
            parts: ["pollen"],
            url: url("treeIndex,grassIndex,weedIndex"),
            parse: _parseTomorrowIo
        }];
    }
};

function _tomorrowRow(v) {
    var no2 = _num(v.pollutantNO2), o3 = _num(v.pollutantO3);
    var so2 = _num(v.pollutantSO2), coPpm = _num(v.pollutantCO);
    var row = _air(v.particulateMatter10, v.particulateMatter25, _ppbToUgm3(no2, "no2"), _ppbToUgm3(o3, "o3"),
                   _ppbToUgm3(so2, "so2"), _ppbToUgm3(coPpm * 1000, "co"));
    row.usAqi = _num(v.epaIndex);
    row.tree = _level(v.treeIndex, _LEVELS_5);
    row.grass = _level(v.grassIndex, _LEVELS_5);
    row.weed = _level(v.weedIndex, _LEVELS_5);
    return row;
}

function _parseTomorrowIo(d, res, ctx) {
    var lines = (d.data && d.data.timelines) || [];
    var list = (lines[0] && lines[0].intervals) || [];
    for (var i = 0; i < list.length; ++i) {
        var ms = Date.parse(list[i].startTime);
        if (!isNaN(ms))
            _putAt(res, ms, ctx, _tomorrowRow(list[i].values || {}));
    }
}

// ── public API ──────────────────────────────────────────────────────────────

function supportsAir(provider) {
    return provider === "openMeteo" || !!(_SOURCES[provider] && _SOURCES[provider].air);
}

function supportsPollen(provider) {
    return provider === "openMeteo" || !!(_SOURCES[provider] && _SOURCES[provider].pollen);
}

/** Forgets remembered refusals and the saved dedicated answers (manual refresh). */
function clear() {
    _refused = {};
    WeatherApi.resetPlain();
    VisualCrossing.resetPlain();
    Shared.invalidate("/air_pollution/");
    Shared.invalidate("/airquality");
    Shared.invalidate("/v4/timelines");
}

function _refusalStatus(http) {
    return (http === 402 || http === 403) ? "plan" : "failed";
}

/** The computed indexes of one row, for those the provider did not send. */
function _complete(row) {
    for (var i = 0; i < _AIR_KEYS.length; ++i)
        if (row[_AIR_KEYS[i]] === undefined)
            row[_AIR_KEYS[i]] = NaN;
    if (row.europeanAqi === undefined || isNaN(row.europeanAqi))
        row.europeanAqi = AQI.europeanAqiFromPollutants(row);
    if (row.usAqi === undefined || isNaN(row.usAqi))
        row.usAqi = AQI.usAqiFromPollutants(row);
    if (row.aqhi === undefined || isNaN(row.aqhi))
        row.aqhi = AQI.aqhiFromPollutants(AQI.ugm3ToPpb(row.no2, "no2"), AQI.ugm3ToPpb(row.o3, "o3"), row.pm2_5);
    return row;
}

/** The current values from the hours, when the answer has no "current" block; AQHI from up to 3 hours. */
function _completeNow(res, ctx) {
    var trail = [];
    for (var back = 0; back < 3; ++back) {
        var at = _local(ctx.nowMs - back * 3600000, ctx.offset);
        var row = res.days[at.date] ? res.days[at.date][at.hour] : null;
        if (row)
            trail.push(row);
    }
    if (!res.now) {
        var first = trail[0];
        if (!first) {
            // a forecast that starts at the next full hour
            var next = _local(ctx.nowMs + 3600000, ctx.offset);
            first = res.days[next.date] ? res.days[next.date][next.hour] : null;
        }
        if (!first)
            return;
        res.now = _merge({}, first);
    }
    var sum = { no2: 0, o3: 0, pm2_5: 0 }, n = 0;
    trail.forEach(function (r) {
        if (!isNaN(r.no2) && !isNaN(r.o3) && !isNaN(r.pm2_5)) {
            sum.no2 += r.no2;
            sum.o3 += r.o3;
            sum.pm2_5 += r.pm2_5;
            n++;
        }
    });
    // a provider's own AQHI (Pirate Weather, Canada) stays; a computed one uses the 3-hour mean
    if (n > 1 && ctx.provider !== "pirateWeather")
        res.now.aqhi = AQI.aqhiFromPollutants(AQI.ugm3ToPpb(sum.no2 / n, "no2"), AQI.ugm3ToPpb(sum.o3 / n, "o3"), sum.pm2_5 / n);
}

function _finish(res, ctx, statuses) {
    var pollenKeys = ["alder", "birch", "grass", "mugwort", "olive", "ragweed", "hazel", "oak", "tree", "weed"];
    var rows = [];
    for (var date in res.days)
        for (var hour in res.days[date])
            rows.push(_complete(res.days[date][hour]));
    if (res.now)
        _complete(res.now);
    _completeNow(res, ctx);
    if (res.now)
        rows.push(res.now);
    ["air", "pollen"].forEach(function (part) {
        if (statuses[part] === undefined)
            return;                                    // "unsupported"
        if (statuses[part] !== "ok") {
            res[part] = statuses[part];
            return;
        }
        var keys = part === "air" ? _AIR_KEYS.concat(["usAqi", "europeanAqi"]) : pollenKeys;
        var found = rows.some(function (r) { return _hasAny(r, keys); });
        res[part] = found ? "ok" : "none";
    });
}

function fetch(service, provider, mode, callback) {
    var src = _SOURCES[provider];
    var res = {
        provider: provider,
        air: supportsAir(provider) ? "failed" : "unsupported",
        pollen: supportsPollen(provider) ? "failed" : "unsupported",
        now: null,
        days: {},
        levelPollen: !!(src && src.levelPollen)
    };
    var key = src ? src.key(service) : "";
    if (!src || !key) {
        callback(res);
        return;
    }
    var ctx = {
        service: service,
        provider: provider,
        key: key,
        mode: mode,
        offset: service._placeOffsetMins(),
        nowMs: Date.now()
    };
    var statuses = {};
    if (mode === "days" && src.currentPollenOnly)
        res.pollen = "noday";
    var requests = src.requests(ctx);
    var left = requests.length;
    function done(q, status) {
        q.parts.forEach(function (p) {
            statuses[p] = status;
        });
        if (--left === 0) {
            _finish(res, ctx, statuses);
            Dbg.log("Air quality", provider + " (" + mode + "): air quality " + res.air + ", pollen " + res.pollen);
            callback(res);
        }
    }
    requests.forEach(function (q) {
        var memo = provider + "|" + q.parts.join("+") + "|" + key;
        var held = _refused[memo];
        if (held && Date.now() < held.until) {
            done(q, _refusalStatus(held.status));
            return;
        }
        // its limit is used up, or the weather request it shares was refused: send nothing
        var limited = Refusals.active(provider, key);
        if (limited && (limited.status === 429 || q.shared)) {
            done(q, "failed");
            return;
        }
        var req = Shared.xhr("Air quality", provider + " " + q.parts.join(" + "), { reuseMs: q.reuseMs || (q.shared ? 0 : _REUSE_MS) });
        req.open("GET", q.url);
        (q.headers || []).forEach(function (h) {
            req.setRequestHeader(h[0], h[1]);
        });
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            if (req.status !== 200) {
                if (!q.shared && Refusals.isRefusal(req.status))
                    _refused[memo] = { status: req.status, until: Date.now() + (req.status === 429 ? 15 : 60) * 60000 };
                done(q, _refusalStatus(req.status));
                return;
            }
            var status = "ok";
            try {
                q.parse(JSON.parse(req.responseText), res, ctx);
            } catch (e) {
                Dbg.warn("Air quality", "could not read the " + provider + " answer: " + e);
                status = "failed";
            }
            done(q, status);
        };
        req.send();
    });
}
