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
 * yesterday.js - past weather from the SELECTED provider, for the "Recent Days" card.
 *
 * No provider borrows another's data. MET Norway, BBC and AEMET have no usable history and are
 * answered "unsupported" without any request.
 *
 *   fetch(service, provider, callback)
 *   callback({
 *       provider: id,
 *       status: "ok" | "none" | "plan" | "limit" | "unsupported" | "failed",
 *       data: null unless "ok": {
 *           yesterday: { date, maxC, minC, windKmh, precipMm, hours: { "HH": tempC } },
 *           today:     the same, or null when the provider's history answer does not hold today (the
 *                      card then takes today from the weather that is already loaded),
 *           windKind:  "max" (highest wind) | "mean" (average wind) | "" (not compared)
 *       }
 *   })
 *
 *   "plan" = refused for this key (HTTP 401 / 402 / 403), "limit" = request limit used up
 *
 *   fetchPast(service, provider, callback, count)  asked only when the chart of past days is looked at;
 *       count = how many days (2 to PAST_DAYS, default all of them)
 *   callback({
 *       provider: id,
 *       status: as above (of yesterday),
 *       days:   up to `count` days, oldest first, the last one yesterday,
 *       stopped: "" or why there are fewer: "plan" | "limit" | "failed" | "none" | "short" (the provider
 *               does not go further back)
 *   })
 */

.pragma library
.import "../js/core/debug.js" as Dbg
.import "../js/network/sharedGet.js" as Shared
.import "../js/network/refusals.js" as Refusals
.import "openMeteoYesterday.js" as OpenMeteo

var _HOUR = 3600000;
var _DAY = 24 * _HOUR;

var PAST_DAYS = 7;       // the most the chart can show

var _cache = {};      // key -> { until, result }
var _pastCache = {};  // key -> { until, result }
var _dayCache = {};   // one past day of a provider that is asked day by day
var _pastWaiting = {};
var _waiting = {};    // key -> [callbacks]

// ── small helpers ───────────────────────────────────────────────────────────

function _num(v) {
    if (v === null || v === undefined || v === "" || Number(v) === -999)
        return NaN;
    var n = Number(v);
    return isFinite(n) ? n : NaN;
}

function _two(n) {
    return (n < 10 ? "0" : "") + n;
}

/** The place's date and hour of the instant `ms`. */
function _local(ms, offsetMins) {
    var d = new Date(ms + offsetMins * 60000);
    return {
        date: d.getUTCFullYear() + "-" + _two(d.getUTCMonth() + 1) + "-" + _two(d.getUTCDate()),
        hour: _two(d.getUTCHours())
    };
}

/** The instant of `hour`:00 on the place's day `date`. */
function _instant(date, hour, offsetMins) {
    var p = date.split("-");
    return Date.UTC(+p[0], +p[1] - 1, +p[2], hour) - offsetMins * 60000;
}

function _day(date) {
    return { date: date, maxC: NaN, minC: NaN, avgC: NaN, windKmh: NaN, precipMm: NaN, hours: {} };
}

/** The date `n` days before `date`. */
function _before(date, n) {
    var d = date.split("-");
    return _local(Date.UTC(+d[0], +d[1] - 1, +d[2], 12) - n * _DAY, 0).date;
}

/** Fills what a day's own summary did not give from its hours: rows of { hour, tempC, windKmh, precipMm }. */
function _fromHours(day, rows, windKind) {
    var max = -Infinity, min = Infinity, windMax = -Infinity, windSum = 0, winds = 0, rain = 0, rains = 0;
    rows.forEach(function (r) {
        if (!isNaN(r.tempC)) {
            day.hours[r.hour] = r.tempC;
            max = Math.max(max, r.tempC);
            min = Math.min(min, r.tempC);
        }
        if (!isNaN(r.windKmh)) {
            windMax = Math.max(windMax, r.windKmh);
            windSum += r.windKmh;
            winds++;
        }
        if (!isNaN(r.precipMm)) {
            rain += r.precipMm;
            rains++;
        }
    });
    // half a day or more, so that a high / low / total means something
    if (rows.length >= 12) {
        if (isNaN(day.maxC) && max !== -Infinity)
            day.maxC = max;
        if (isNaN(day.minC) && min !== Infinity)
            day.minC = min;
        if (isNaN(day.windKmh) && winds)
            day.windKmh = windKind === "mean" ? windSum / winds : windMax;
        if (isNaN(day.precipMm) && rains)
            day.precipMm = rain;
    }
    return day;
}

function _hasData(day) {
    return !!day && (!isNaN(day.maxC) || !isNaN(day.minC) || Object.keys(day.hours).length > 0);
}

// ── the providers ───────────────────────────────────────────────────────────
// Each: key(service), windKind, ttlMs (how long a good answer is kept; default: until the date
// changes), run(ctx, done). run() calls done(status, yesterdayDay, todayDay).
// For the days before yesterday: past(ctx, done(status, days)) asks for a range in one request,
// day(ctx, date, done(status, day)) for one day. Neither = the provider goes back no further.

var _SOURCES = {};

_SOURCES.weatherApi = {
    key: function (s) { return s._waKey(); },
    windKind: "max",
    run: function (ctx, done) {
        this.day(ctx, ctx.yesterday, done);
    },
    day: function (ctx, date, done) {
        var url = "https://api.weatherapi.com/v1/history.json?key=" + encodeURIComponent(ctx.key)
            + "&q=" + encodeURIComponent(ctx.lat + "," + ctx.lon) + "&dt=" + date;
        _get(ctx, url, null, function (status, a, b, http) {
            // a day further back than the plan allows is answered with HTTP 400
            done(http === 400 && date !== ctx.yesterday ? "plan" : status);
        }, function (d) {
            var f = d.forecast && d.forecast.forecastday && d.forecast.forecastday[0];
            if (!f)
                return done("none");
            var day = _day(date);
            var s = f.day || {};
            day.maxC = _num(s.maxtemp_c);
            day.minC = _num(s.mintemp_c);
            day.avgC = _num(s.avgtemp_c);
            day.windKmh = _num(s.maxwind_kph);
            day.precipMm = _num(s.totalprecip_mm);
            done("ok", _fromHours(day, (f.hour || []).map(function (h) {
                return { hour: String(h.time).substring(11, 13), tempC: _num(h.temp_c), windKmh: _num(h.wind_kph), precipMm: _num(h.precip_mm) };
            }), "max"));
        });
    }
};

_SOURCES.visualCrossing = {
    key: function (s) { return s._vcKey(); },
    windKind: "max",
    ttlMs: _HOUR,        // the answer holds today's forecast too
    run: function (ctx, done) {
        var url = "https://weather.visualcrossing.com/VisualCrossingWebServices/rest/services/timeline/"
            + ctx.lat + "," + ctx.lon + "/" + ctx.yesterday + "/" + ctx.today
            + "?key=" + encodeURIComponent(ctx.key)
            + "&unitGroup=metric&include=days,hours&elements=datetime,temp,tempmax,tempmin,windspeed,precip";
        _get(ctx, url, null, done, function (d) {
            var found = {};
            (d.days || []).forEach(function (s) {
                var day = _day(String(s.datetime));
                day.maxC = _num(s.tempmax);
                day.minC = _num(s.tempmin);
                day.windKmh = _num(s.windspeed);
                day.precipMm = _num(s.precip);
                found[day.date] = _fromHours(day, (s.hours || []).map(function (h) {
                    return { hour: String(h.datetime).substring(0, 2), tempC: _num(h.temp), windKmh: _num(h.windspeed), precipMm: _num(h.precip) };
                }), "max");
            });
            done(found[ctx.yesterday] ? "ok" : "none", found[ctx.yesterday], found[ctx.today]);
        });
    },
    // daily values only: they cost 1 record a day, hours would cost 24
    past: function (ctx, done) {
        var url = "https://weather.visualcrossing.com/VisualCrossingWebServices/rest/services/timeline/"
            + ctx.lat + "," + ctx.lon + "/" + _before(ctx.today, ctx.days) + "/" + _before(ctx.today, 2)
            + "?key=" + encodeURIComponent(ctx.key)
            + "&unitGroup=metric&include=days&elements=datetime,temp,tempmax,tempmin,windspeed,precip";
        _get(ctx, url, null, done, function (d) {
            done("ok", (d.days || []).map(function (s) {
                var day = _day(String(s.datetime));
                day.maxC = _num(s.tempmax);
                day.minC = _num(s.tempmin);
                day.avgC = _num(s.temp);
                day.windKmh = _num(s.windspeed);
                day.precipMm = _num(s.precip);
                return day;
            }));
        });
    }
};

_SOURCES.stormGlass = {
    key: function (s) { return s._sgKey(); },
    windKind: "max",
    ttlMs: 6 * _HOUR,    // the free plan is 10 requests a day, the forecast uses most of them
    limitStatus: 402,    // StormGlass answers 402 when the daily quota is used up
    run: function (ctx, done) {
        var url = "https://api.stormglass.io/v2/weather/point?lat=" + ctx.lat + "&lng=" + ctx.lon
            + "&params=airTemperature,windSpeed,precipitation"
            + "&start=" + Math.floor(_instant(ctx.yesterday, 0, ctx.offset) / 1000)
            + "&end=" + Math.floor(_instant(ctx.today, 23, ctx.offset) / 1000);
        _get(ctx, url, [["Authorization", ctx.key]], done, function (d) {
            var rows = {};
            (d.hours || []).forEach(function (h) {
                var at = _local(Date.parse(h.time), ctx.offset);
                var ws = _sg(h.windSpeed);
                (rows[at.date] = rows[at.date] || []).push({ hour: at.hour, tempC: _sg(h.airTemperature),
                    windKmh: isNaN(ws) ? NaN : ws * 3.6, precipMm: _sg(h.precipitation) });
            });
            var yesterday = _fromHours(_day(ctx.yesterday), rows[ctx.yesterday] || [], "max");
            var today = _fromHours(_day(ctx.today), rows[ctx.today] || [], "max");
            done(_hasData(yesterday) ? "ok" : "none", yesterday, today);
        });
    },
    past: function (ctx, done) {
        var url = "https://api.stormglass.io/v2/weather/point?lat=" + ctx.lat + "&lng=" + ctx.lon
            + "&params=airTemperature,precipitation"
            + "&start=" + Math.floor(_instant(_before(ctx.today, ctx.days), 0, ctx.offset) / 1000)
            + "&end=" + Math.floor(_instant(_before(ctx.today, 2), 23, ctx.offset) / 1000);
        _get(ctx, url, [["Authorization", ctx.key]], done, function (d) {
            var rows = {};
            (d.hours || []).forEach(function (h) {
                var at = _local(Date.parse(h.time), ctx.offset);
                (rows[at.date] = rows[at.date] || []).push({ hour: at.hour, tempC: _sg(h.airTemperature),
                    windKmh: NaN, precipMm: _sg(h.precipitation) });
            });
            done("ok", _daysOf(rows, "max"));
        });
    }
};

/** { date: rows of its hours } -> days, oldest first. */
function _daysOf(rows, windKind) {
    return Object.keys(rows).sort().map(function (date) {
        return _fromHours(_day(date), rows[date], windKind);
    });
}

/** StormGlass gives one value per model: its own blend ("sg"), else the first. */
function _sg(o) {
    if (!o || typeof o !== "object")
        return _num(o);
    if (o.sg !== undefined)
        return _num(o.sg);
    var names = Object.keys(o);
    return names.length ? _num(o[names[0]]) : NaN;
}

_SOURCES.pirateWeather = {
    key: function (s) { return s._pwKey(); },
    windKind: "mean",    // its daily wind speed is the day's average
    run: function (ctx, done) {
        this.day(ctx, ctx.yesterday, done);
    },
    day: function (ctx, date, done) {
        var path = "/forecast/" + encodeURIComponent(ctx.key) + "/" + ctx.lat + "," + ctx.lon + ","
            + Math.floor(_instant(date, 12, ctx.offset) / 1000)
            + "?units=ca&exclude=currently,minutely,alerts";
        function parse(d) {
            var offset = (d.offset !== undefined) ? Math.round(d.offset * 60) : ctx.offset;
            var day = _day(date);
            var s = (d.daily && d.daily.data && d.daily.data[0]) || null;
            if (s && s.time !== undefined && _local(s.time * 1000 + 12 * _HOUR, offset).date === date) {
                day.maxC = _num(s.temperatureMax !== undefined ? s.temperatureMax : s.temperatureHigh);
                day.minC = _num(s.temperatureMin !== undefined ? s.temperatureMin : s.temperatureLow);
                day.windKmh = _num(s.windSpeed);
                day.precipMm = _num(s.precipAccumulation) * 10;     // cm -> mm
            }
            var rows = [];
            ((d.hourly && d.hourly.data) || []).forEach(function (h) {
                var at = _local(h.time * 1000, offset);
                if (at.date === date)
                    rows.push({ hour: at.hour, tempC: _num(h.temperature), windKmh: _num(h.windSpeed), precipMm: _num(h.precipIntensity) });
            });
            _fromHours(day, rows, "mean");
            done(_hasData(day) ? "ok" : "none", day);
        }
        // recent hours are served by the forecast host; the Time Machine host is asked when that says the time is too old
        _get(ctx, "https://api.pirateweather.net" + path, null, function (status, a, b, http) {
            if (http === 400)
                _get(ctx, "https://timemachine.pirateweather.net" + path, null, done, parse);
            else
                done(status, a, b);
        }, parse);
    }
};

_SOURCES.tomorrowIo = {
    key: function (s) { return s._tioKey(); },
    windKind: "max",
    run: function (ctx, done) {
        // the last 24 hours and yesterday's daily values; kept until the date changes
        var url = "https://api.tomorrow.io/v4/weather/history/recent?location=" + ctx.lat + "," + ctx.lon
            + "&timesteps=1h,1d&units=metric&apikey=" + encodeURIComponent(ctx.key);
        _get(ctx, url, null, done, function (d) {
            var t = d.timelines || {};
            var day = _day(ctx.yesterday);
            (t.daily || []).forEach(function (e) {
                if (_local(Date.parse(e.time), ctx.offset).date !== ctx.yesterday)
                    return;
                var v = e.values || {};
                day.maxC = _num(v.temperatureMax);
                day.minC = _num(v.temperatureMin);
                day.windKmh = _num(v.windSpeedMax) * 3.6;
                var sum = NaN;
                ["rainAccumulationSum", "sleetAccumulationLweSum", "snowAccumulationLweSum", "iceAccumulationLweSum"].forEach(function (n) {
                    var x = _num(v[n]);
                    if (!isNaN(x))
                        sum = (isNaN(sum) ? 0 : sum) + x;
                });
                day.precipMm = sum;
            });
            // only hours: the last 24 h do not hold all of yesterday, so no high / low from them
            (t.hourly || []).forEach(function (h) {
                var at = _local(Date.parse(h.time), ctx.offset);
                var temp = _num(h.values && h.values.temperature);
                if (at.date === ctx.yesterday && !isNaN(temp))
                    day.hours[at.hour] = temp;
            });
            // 24 h back from e.g. 06:45 starts at 07:00: the next hour stands in for the one just left out
            var next = _two(Number(ctx.hour) + 1);
            if (day.hours[ctx.hour] === undefined && day.hours[next] !== undefined)
                day.hours[ctx.hour] = day.hours[next];
            done(_hasData(day) ? "ok" : "none", day);
        });
    }
};

_SOURCES.weatherbit = {
    key: function (s) { return s._wbKey(); },
    windKind: "mean",    // the daily forecast it is compared with has the day's average
    run: function (ctx, done) {
        var url = "https://api.weatherbit.io/v2.0/history/hourly?lat=" + ctx.lat + "&lon=" + ctx.lon
            + "&start_date=" + ctx.yesterday + "&end_date=" + ctx.today
            + "&tz=local&units=M&key=" + encodeURIComponent(ctx.key);
        _get(ctx, url, null, done, function (d) {
            var rows = [];
            (d.data || []).forEach(function (h) {
                var t = String(h.timestamp_local || "");
                var ws = _num(h.wind_spd);
                if (t.substring(0, 10) === ctx.yesterday)
                    rows.push({ hour: t.substring(11, 13), tempC: _num(h.temp), windKmh: ws * 3.6, precipMm: _num(h.precip) });
            });
            var day = _fromHours(_day(ctx.yesterday), rows, "mean");
            done(_hasData(day) ? "ok" : "none", day);
        });
    },
    past: function (ctx, done) {
        var url = "https://api.weatherbit.io/v2.0/history/hourly?lat=" + ctx.lat + "&lon=" + ctx.lon
            + "&start_date=" + _before(ctx.today, ctx.days) + "&end_date=" + ctx.yesterday
            + "&tz=local&units=M&key=" + encodeURIComponent(ctx.key);
        _get(ctx, url, null, done, function (d) {
            var rows = {};
            (d.data || []).forEach(function (h) {
                var t = String(h.timestamp_local || "");
                var date = t.substring(0, 10);
                if (date && date < ctx.yesterday)
                    (rows[date] = rows[date] || []).push({ hour: t.substring(11, 13), tempC: _num(h.temp),
                        windKmh: _num(h.wind_spd) * 3.6, precipMm: _num(h.precip) });
            });
            done("ok", _daysOf(rows, "mean"));
        });
    }
};

_SOURCES.openWeather = {
    key: function (s) { return s._owKey(); },
    windKind: "max",
    ttlMs: _HOUR,
    perHour: true,       // "this hour yesterday" is its own request
    run: function (ctx, done) {
        // One Call 3.0: a separate subscription. Its daily summaries give both days; today's forecast
        // list only holds the hours still to come.
        var base = "https://api.openweathermap.org/data/3.0/onecall/";
        var place = "lat=" + ctx.lat + "&lon=" + ctx.lon + "&units=metric&appid=" + encodeURIComponent(ctx.key);
        var sign = ctx.offset < 0 ? "-" : "+";
        var tz = "&tz=" + encodeURIComponent(sign + _two(Math.floor(Math.abs(ctx.offset) / 60)) + ":" + _two(Math.abs(ctx.offset) % 60));
        var summary = _owSummary;
        _get(ctx, base + "day_summary?" + place + "&date=" + ctx.yesterday + tz, null, done, function (y) {
            var yesterday = summary(ctx.yesterday, y);
            // the other two are extras: a failure there leaves their rows out
            _get(ctx, base + "day_summary?" + place + "&date=" + ctx.today + tz, null, function () {
                hour(yesterday, null);
            }, function (t) {
                hour(yesterday, summary(ctx.today, t));
            });
        });
        function hour(yesterday, today) {
            function finish() {
                done(_hasData(yesterday) ? "ok" : "none", yesterday, today);
            }
            _get(ctx, base + "timemachine?" + place + "&dt=" + Math.floor((ctx.nowMs - _DAY) / 1000), null, finish, function (h) {
                var v = h.data && h.data[0];
                if (v && !isNaN(_num(v.temp)))
                    yesterday.hours[ctx.hour] = _num(v.temp);
                finish();
            });
        }
    },
    day: function (ctx, date, done) {
        var sign = ctx.offset < 0 ? "-" : "+";
        var url = "https://api.openweathermap.org/data/3.0/onecall/day_summary?lat=" + ctx.lat + "&lon=" + ctx.lon
            + "&units=metric&appid=" + encodeURIComponent(ctx.key) + "&date=" + date
            + "&tz=" + encodeURIComponent(sign + _two(Math.floor(Math.abs(ctx.offset) / 60)) + ":" + _two(Math.abs(ctx.offset) % 60));
        _get(ctx, url, null, done, function (d) {
            var day = _owSummary(date, d);
            done(_hasData(day) ? "ok" : "none", day);
        });
    }
};

function _owSummary(date, d) {
    var day = _day(date);
    day.maxC = _num(d.temperature && d.temperature.max);
    day.minC = _num(d.temperature && d.temperature.min);
    day.windKmh = _num(d.wind && d.wind.max && d.wind.max.speed) * 3.6;
    day.precipMm = _num(d.precipitation && d.precipitation.total);
    return day;
}

_SOURCES.qWeather = {
    key: function (s) { return s._qwKey(); },
    windKind: "",        // the daily forecast has no comparable wind
    places: {},          // "lat,lon" -> LocationID
    run: function (ctx, done) {
        this.day(ctx, ctx.yesterday, done);
    },
    day: function (ctx, date, done) {
        var host = ctx.service._qwHost();
        var headers = [["X-QW-Api-Key", ctx.key]];
        var places = this.places;
        var at = Number(ctx.lon).toFixed(2) + "," + Number(ctx.lat).toFixed(2);
        function history(id) {
            var url = host + "/v7/historical/weather?location=" + encodeURIComponent(id)
                + "&date=" + date.replace(/-/g, "") + "&unit=m";
            _get(ctx, url, headers, done, function (d) {
                if (!d.weatherDaily && !d.weatherHourly)
                    return done(_qwStatus(d.code));
                var day = _day(date);
                var s = d.weatherDaily || {};
                day.maxC = _num(s.tempMax);
                day.minC = _num(s.tempMin);
                day.precipMm = _num(s.precip);
                _fromHours(day, (d.weatherHourly || []).map(function (h) {
                    return { hour: String(h.time).substring(11, 13), tempC: _num(h.temp), windKmh: NaN, precipMm: _num(h.precip) };
                }), "");
                done(_hasData(day) ? "ok" : "none", day);
            });
        }
        // Time Machine only takes a LocationID: look the place up first
        if (places[at])
            return history(places[at]);
        _get(ctx, host + "/geo/v2/city/lookup?location=" + encodeURIComponent(at), headers, done, function (c) {
            var place = c.location && c.location[0];
            if (!place)
                return done(_qwStatus(c.code));
            places[at] = place.id;
            history(place.id);
        });
    }
};

/** QWeather can also refuse inside a 200 answer. */
function _qwStatus(code) {
    var c = Number(code);
    return (c === 401 || c === 402 || c === 403) ? "plan" : c === 429 ? "limit" : "none";
}

// ── requests ────────────────────────────────────────────────────────────────

/** GET url; parse(json) on success, else fail(status, undefined, undefined, httpStatus). */
function _get(ctx, url, headers, fail, parse) {
    var req = Shared.xhr("Yesterday", ctx.provider);
    req.open("GET", url);
    (headers || []).forEach(function (h) {
        req.setRequestHeader(h[0], h[1]);
    });
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        var s = req.status;
        if (s !== 200) {
            var status = (s === ctx.limitStatus || s === 429) ? "limit" : (s === 401 || s === 402 || s === 403) ? "plan" : "failed";
            fail(status, undefined, undefined, s);
            return;
        }
        try {
            parse(JSON.parse(req.responseText));
        } catch (e) {
            Dbg.warn("Yesterday", "could not read the " + ctx.provider + " answer: " + e);
            fail("failed");
        }
    };
    req.send();
}

function _ttl(status, src, nowMs, offset) {
    if (status === "plan")
        return _HOUR;
    if (status === "limit")
        return 15 * 60000;
    if (status !== "ok")
        return 5 * 60000;
    // until the place's date changes (the key carries the date, so this only tidies up)
    return src.ttlMs || _DAY;
}

/** Forgets what was not answered well, so that a manual refresh asks again. Good answers are kept:
 *  yesterday does not change, and some plans allow only a few requests a day. */
function clear() {
    for (var k in _cache)
        if (_cache[k].result.status !== "ok")
            delete _cache[k];
    for (var p in _pastCache)
        if (_pastCache[p].result.stopped !== "")
            delete _pastCache[p];
}

/** What a request is built from: place, key, the place's own date and hour. */
function _context(service, provider, src, key, nowMs) {
    var offset = service._placeOffsetMins();
    var now = _local(nowMs, offset);
    return {
        service: service,
        provider: provider,
        key: key,
        lat: service.latitude,
        lon: service.longitude,
        offset: offset,
        nowMs: nowMs,
        hour: now.hour,
        today: now.date,
        yesterday: _local(nowMs - _DAY, offset).date,
        limitStatus: src.limitStatus
    };
}

function _answer(list, result) {
    list.forEach(function (f) {
        // a view that was closed meanwhile must not stop the others
        try {
            f(result);
        } catch (e) {
            Dbg.log("Yesterday", "a caller is gone: " + e);
        }
    });
}

function fetch(service, provider, callback) {
    var nowMs = Date.now();
    if (provider === "openMeteo") {
        OpenMeteo.fetch(service.latitude, service.longitude, (service.timezone || "").trim(), function (data) {
            if (data)
                data.windKind = "max";
            callback({ provider: provider, status: data ? "ok" : "failed", data: data });
        });
        return;
    }
    var src = _SOURCES[provider];
    var key = src ? src.key(service) : "";
    if (!src || !key) {
        callback({ provider: provider, status: src ? "failed" : "unsupported", data: null });
        return;
    }
    var ctx = _context(service, provider, src, key, nowMs);
    var id = [provider, ctx.lat, ctx.lon, ctx.today, src.perHour ? ctx.hour : "", key].join("|");
    var hit = _cache[id];
    if (hit && nowMs < hit.until) {
        callback(hit.result);
        return;
    }
    // the key itself is refused or used up (the forecast was told so): send nothing
    var refused = Refusals.active(provider, key);
    if (refused) {
        callback({ provider: provider, status: (refused.status === 429 || refused.status === src.limitStatus) ? "limit" : "failed", data: null });
        return;
    }
    if (_waiting[id]) {
        _waiting[id].push(callback);
        return;
    }
    _waiting[id] = [callback];
    src.run(ctx, function (status, yesterday, today) {
        var result = {
            provider: provider,
            status: status,
            data: status === "ok" ? { yesterday: yesterday, today: today || null, windKind: src.windKind } : null
        };
        // drop what has run out (each widget may show its own place, so keep the others)
        for (var k in _cache)
            if (_cache[k].until <= Date.now())
                delete _cache[k];
        _cache[id] = { until: Date.now() + _ttl(status, src, nowMs, ctx.offset), result: result };
        Dbg.log("Yesterday", provider + ": " + status);
        var list = _waiting[id] || [];
        delete _waiting[id];
        _answer(list, result);
    });
}

/** The days up to yesterday, for the chart (see the top of the file). */
function fetchPast(service, provider, callback, count) {
    var wanted = Math.max(2, Math.min(PAST_DAYS, Number(count) || PAST_DAYS));
    fetch(service, provider, function (last) {
        if (last.status !== "ok") {
            callback({ provider: provider, status: last.status, days: [], stopped: "" });
            return;
        }
        // Open-Meteo sends all of them along with yesterday
        if (provider === "openMeteo") {
            callback({ provider: provider, status: "ok", days: last.data.past.slice(-wanted), stopped: "" });
            return;
        }
        var src = _SOURCES[provider];
        var yesterday = last.data.yesterday;
        if (!src.past && !src.day) {
            callback({ provider: provider, status: "ok", days: [yesterday], stopped: "short" });
            return;
        }
        var nowMs = Date.now();
        var ctx = _context(service, provider, src, src.key(service), nowMs);
        ctx.days = wanted;
        var id = [provider, ctx.lat, ctx.lon, ctx.today, ctx.key, wanted].join("|");
        var hit = _pastCache[id];
        if (hit && nowMs < hit.until) {
            callback(hit.result);
            return;
        }
        if (_pastWaiting[id]) {
            _pastWaiting[id].push(callback);
            return;
        }
        _pastWaiting[id] = [callback];
        function finish(older, stopped) {
            var days = older.filter(function (d) {
                return d.date < yesterday.date && _hasData(d);
            }).concat([yesterday]);
            var result = { provider: provider, status: "ok", days: days.slice(-wanted), stopped: stopped };
            for (var k in _pastCache)
                if (_pastCache[k].until <= Date.now())
                    delete _pastCache[k];
            _pastCache[id] = { until: Date.now() + (stopped === "" || stopped === "none" ? _DAY : _ttl(stopped, src, nowMs, ctx.offset)), result: result };
            Dbg.log("Yesterday", provider + ": " + result.days.length + " past day(s)" + (stopped ? ", stopped: " + stopped : ""));
            var list = _pastWaiting[id] || [];
            delete _pastWaiting[id];
            _answer(list, result);
        }
        if (src.past) {
            src.past(ctx, function (status, days) {
                finish(days || [], status === "ok" ? (days && days.length ? "" : "none") : status);
            });
            return;
        }
        // day by day, newest first: the first refusal ends it
        var older = [];
        function next(n) {
            if (n > wanted)
                return finish(older, "");
            var date = _before(ctx.today, n);
            var dayId = [provider, ctx.lat, ctx.lon, date, ctx.key].join("|");
            if (_dayCache[dayId]) {
                older.unshift(_dayCache[dayId]);
                return next(n + 1);
            }
            src.day(ctx, date, function (status, day) {
                if (status !== "ok")
                    return finish(older, status);
                for (var k in _dayCache)
                    if (_dayCache[k].date < _before(ctx.today, PAST_DAYS + 1))
                        delete _dayCache[k];
                _dayCache[dayId] = day;
                older.unshift(day);
                next(n + 1);
            });
        }
        next(2);
    });
}
