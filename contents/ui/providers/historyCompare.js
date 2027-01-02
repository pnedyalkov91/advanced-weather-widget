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
 * historyCompare.js - the maths behind History > Compare: the same period (a
 * season, a month or the whole year) in up to five years, side by side, and
 * the years × months grid of History > Months.
 *
 * Pragma library: no access to Plasmoid/i18n/Qt. Requests go through
 * openMeteoHistory.fetchHistory (same cache, same error handling).
 *
 * A "year" of a period is the year it ENDS in, so December-February "2026" runs
 * from 1 December 2025 to 28 February 2026.
 * Days of different years are matched by month and day, never by their index,
 * so 29 February does not shift everything after it.
 */
.pragma library
.import "openMeteoHistory.js" as H

/** The chart has five series slots. */
var MAX_YEARS = 5;
/** How many years History > Months shows. */
var GRID_YEARS = 5;

/** One colour per year, newest first. Checked for colour-blind readers in this order. */
function yearColors(dark) {
    return dark ? ["#e76624", "#338ced", "#00a888", "#d28e05", "#e24d8b"] : ["#d95f27", "#2a78d6", "#138a63", "#a87400", "#c2457a"];
}

/** One request per year holds everything every metric needs. */
var VARS = [
    "temperature_2m_max", "temperature_2m_min", "temperature_2m_mean",
    "apparent_temperature_max", "apparent_temperature_min",
    "precipitation_sum", "snowfall_sum", "wind_speed_10m_max", "wind_gusts_10m_max",
    "sunshine_duration", "relative_humidity_2m_mean", "pressure_msl_mean", "cloud_cover_mean"
];

var METRICS = ["temperature", "rain", "snow", "wind", "sun", "humidity", "pressure", "cloud"];

var HOT_C = 30;
var FROST_C = 0;
/** Daily mean cloud cover of a clear and of an overcast day (%). */
var CLEAR_PERCENT = 20;
var OVERCAST_PERCENT = 80;
/** A period that has only just begun is not offered as a default year. */
var MIN_DAYS_FOR_DEFAULT = 14;

var SEASONS = ["spring", "summer", "autumn", "winter"];

function isPeriodId(id) {
    return id === "year" || SEASONS.indexOf(id) >= 0 || /^m([1-9]|1[0-2])$/.test(String(id))
        || /^[wd](0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(String(id));
}

/** "week" or "day" for a period that starts on a picked date, else "". */
function anchorKind(periodId) {
    var id = String(periodId);
    return /^w\d/.test(id) ? "week" : (/^d\d/.test(id) ? "day" : "");
}

/** The week or day starting on the month and day of `iso`. */
function anchorId(kind, iso) {
    return (kind === "week" ? "w" : "d") + String(iso).substring(5);
}

function _isNum(v) {
    return typeof v === "number" && isFinite(v);
}
function _pad(n) {
    return (n < 10 ? "0" : "") + n;
}

/** First month (1-12) of the period, and how many months it has. */
function months(periodId, southern) {
    if (anchorKind(periodId) !== "")
        return { first: parseInt(String(periodId).substring(1, 3), 10), count: 1 };
    if (periodId === "year")
        return { first: 1, count: 12 };
    var north = { spring: 3, summer: 6, autumn: 9, winter: 12 };
    var south = { spring: 9, summer: 12, autumn: 3, winter: 6 };
    var first = (southern ? south : north)[periodId];
    if (first !== undefined)
        return { first: first, count: 3 };
    return { first: parseInt(String(periodId).substring(1), 10), count: 1 };
}

/** True when the period starts in one calendar year and ends in the next. */
function crossesYear(periodId, southern) {
    var m = months(periodId, southern);
    if (anchorKind(periodId) === "week")
        return m.first === 12 && parseInt(String(periodId).substring(4), 10) + 6 > 31;
    return m.first + m.count - 1 > 12;
}

function range(periodId, year, southern) {
    var m = months(periodId, southern);
    var startYear = crossesYear(periodId, southern) ? year - 1 : year;
    var kind = anchorKind(periodId);
    if (kind !== "") {
        // (29 February is the 28th in other years)
        var day = Math.min(parseInt(String(periodId).substring(4), 10), daysInMonth(startYear, m.first));
        var start = H.isoOf(startYear, m.first - 1, day);
        return { start: start, end: kind === "week" ? H.addDays(start, 6) : start };
    }
    return {
        start: H.isoOf(startYear, m.first - 1, 1),
        end: H.isoOf(startYear, m.first - 1 + m.count, 0)
    };
}

function yearLabel(periodId, year, southern) {
    return crossesYear(periodId, southern) ? (year - 1) + "/" + _pad(year % 100) : String(year);
}

/** The newest year whose period has begun. */
function latestYear(periodId, southern, latestIso) {
    var y = H.parseIso(latestIso).getFullYear() + 1;
    while (range(periodId, y, southern).start > latestIso)
        y--;
    return y;
}

/** Every year that can be picked, newest first. */
function availableYears(periodId, southern, latestIso) {
    var out = [];
    for (var y = latestYear(periodId, southern, latestIso); range(periodId, y, southern).start >= H.EARLIEST_DATE; --y)
        out.push(y);
    return out;
}

function defaultYears(periodId, southern, latestIso) {
    var top = latestYear(periodId, southern, latestIso);
    var r = range(periodId, top, southern);
    var end = r.end < latestIso ? r.end : latestIso;
    // (a week or a day that has begun is what was asked for)
    if (anchorKind(periodId) === "" && H.daysBetween(r.start, end) + 1 < MIN_DAYS_FOR_DEFAULT)
        top--;
    return [top, top - 1, top - 2];
}

/** The years of History > Months, newest first. A year that has only just begun
 *  is left out, as in the default years of Compare. */
function gridYears(southern, latestIso) {
    var top = defaultYears("year", southern, latestIso)[0];
    return availableYears("year", southern, latestIso).filter(function (y) {
        return y <= top;
    }).slice(0, GRID_YEARS);
}

/** The stored "2026,2025" as a list, newest first; the default years when it
 *  is empty or nothing in it can be shown for this period. */
function resolveYears(text, periodId, southern, latestIso) {
    var top = latestYear(periodId, southern, latestIso);
    var out = [];
    var parts = String(text || "").split(",");
    for (var i = 0; i < parts.length && out.length < MAX_YEARS; ++i) {
        var y = parseInt(parts[i], 10);
        if (isNaN(y) || y > top || out.indexOf(y) >= 0 || range(periodId, y, southern).start < H.EARLIEST_DATE)
            continue;
        out.push(y);
    }
    if (out.length === 0)
        out = defaultYears(periodId, southern, latestIso);
    out.sort(function (a, b) { return b - a; });
    return out;
}

/** Where a month/day sits inside the period (sortable). */
function _order(iso, firstMonth) {
    var month = parseInt(iso.substring(5, 7), 10);
    var day = parseInt(iso.substring(8, 10), 10);
    return ((month - firstMonth + 12) % 12) * 100 + day;
}

/**
 * Lines the years up by month and day (a week or a day: by its position).
 * days: one array of openMeteoHistory day objects per year, in the order of
 * `years` (newest first).
 * Returns { slots: [{ order, month, dateStr, days: [day|null per year] }],
 *           partial, until }
 * While the newest year is unfinished, every year is cut at the last day the
 * newest one has data for, so that like is compared with like.
 */
function align(periodId, southern, years, days, latestIso) {
    var first = months(periodId, southern).first;
    var anchored = anchorKind(periodId) !== "";
    var byOrder = {};
    var lastData = "";
    for (var y = 0; y < years.length; ++y) {
        var r = range(periodId, years[y], southern);
        var byDate = {};
        var list = days[y] || [];
        for (var i = 0; i < list.length; ++i) {
            byDate[list[i].dateStr] = list[i];
            if (y === 0 && list[i].hasData && list[i].dateStr > lastData)
                lastData = list[i].dateStr;
        }
        // Walk the whole period, fetched or not, so the slots are complete.
        // (counted: a loop over dates must not depend on the next one being later)
        var length = H.daysBetween(r.start, r.end) + 1;
        for (var n = 0; n < length; ++n) {
            var iso = H.addDays(r.start, n);
            var o = anchored ? n : _order(iso, first);
            var slot = byOrder[o];
            if (!slot) {
                slot = byOrder[o] = { order: o, month: parseInt(iso.substring(5, 7), 10), dateStr: iso, days: [] };
                for (var k = 0; k < years.length; ++k)
                    slot.days.push(null);
            }
            var d = byDate[iso];
            if (d && d.hasData)
                slot.days[y] = d;
        }
    }

    var slots = [];
    for (var key in byOrder)
        slots.push(byOrder[key]);
    slots.sort(function (a, b) { return a.order - b.order; });

    var partial = false, until = "";
    var newest = range(periodId, years[0], southern);
    // (a finished period with a hole at its very end is not "unfinished")
    var unfinished = newest.end > latestIso || (lastData !== "" && lastData < newest.end && H.daysBetween(lastData, latestIso) <= 10);
    if (unfinished && lastData !== "") {
        var cut = anchored ? H.daysBetween(newest.start, lastData) : _order(lastData, first);
        slots = slots.filter(function (s) { return s.order <= cut; });
        partial = true;
        until = lastData;
    }
    return { slots: slots, partial: partial, until: until };
}

function _yearDays(slots, y) {
    var out = [];
    for (var i = 0; i < slots.length; ++i)
        if (slots[i].days[y])
            out.push(slots[i].days[y]);
    return out;
}

/** The table's numbers, one object per year. */
function _first(day, key, fallback) {
    return _isNum(day[key]) ? day[key] : day[fallback];
}
/** Largest (dir 1) or smallest (dir -1) number of `list`; NaN for none. */
function _best(list, dir) {
    var best = NaN;
    for (var i = 0; i < list.length; ++i)
        if (_isNum(list[i]) && (!_isNum(best) || (dir > 0 ? list[i] > best : list[i] < best)))
            best = list[i];
    return best;
}
function _average(list) {
    var sum = 0, n = 0;
    for (var i = 0; i < list.length; ++i)
        if (_isNum(list[i])) {
            sum += list[i];
            n++;
        }
    return n > 0 ? sum / n : NaN;
}
function _count(list, test) {
    var n = 0, any = false;
    for (var i = 0; i < list.length; ++i)
        if (_isNum(list[i])) {
            any = true;
            if (test(list[i]))
                n++;
        }
    return any ? n : NaN;
}

function stats(slots, nYears) {
    var out = [];
    for (var y = 0; y < nYears; ++y) {
        var days = _yearDays(slots, y);
        var s = H.summarize(days);
        // (a day of hours knows its own extremes; other days only their daily value)
        var pick = function (key, fallback) {
            return days.map(function (d) {
                return fallback ? _first(d, key, fallback) : d[key];
            });
        };
        var maxC = pick("maxC"), minC = pick("minC"), wind = pick("windKmh");
        var snow = pick("snowCm"), cloud = pick("cloudPercent");
        var hasRain = _isNum(s.totalPrecipMm);
        var hasSnow = _isNum(s.totalSnowCm);
        out.push({
            count: s.count,
            avgMeanC: s.avgMeanC,
            avgMaxC: s.avgMaxC,
            avgMinC: s.avgMinC,
            warmestC: s.hottest ? s.hottest.v : NaN,
            coldestC: s.coldest ? s.coldest.v : NaN,
            hotDays: _count(maxC, function (v) { return v >= HOT_C; }),
            frostDays: _count(minC, function (v) { return v < FROST_C; }),
            feelsHighC: _average(pick("apparentMaxC")),
            feelsLowC: _average(pick("apparentMinC")),
            feelsMaxC: _best(pick("apparentMaxC"), 1),
            feelsMinC: _best(pick("apparentMinC"), -1),
            totalPrecipMm: s.totalPrecipMm,
            wetDays: hasRain ? s.wetDays : NaN,
            wettestMm: s.wettest ? s.wettest.v : NaN,
            wetHours: _average(pick("wetHours")),
            wettestHourMm: _best(pick("wettestHourMm"), 1),
            totalSnowCm: s.totalSnowCm,
            snowDays: hasSnow ? s.snowDays : NaN,
            snowiestCm: _best(snow, 1),
            avgWindKmh: _average(pick("avgWindKmh", "windKmh")),
            maxWindKmh: _best(wind, 1),
            maxGustKmh: _best(pick("gustKmh"), 1),
            sunHours: s.totalSunshineHours,
            sunPerDay: _isNum(s.totalSunshineHours) && s.count > 0 ? s.totalSunshineHours / s.count : NaN,
            avgHumidity: s.avgHumidity,
            maxHumidity: _best(pick("maxHumidity", "humidity"), 1),
            minHumidity: _best(pick("minHumidity", "humidity"), -1),
            avgPressureHpa: s.avgPressureHpa,
            maxPressureHpa: _best(pick("maxPressureHpa", "pressureHpa"), 1),
            minPressureHpa: _best(pick("minPressureHpa", "pressureHpa"), -1),
            avgCloudPercent: s.avgCloudPercent,
            clearDays: _count(cloud, function (v) { return v < CLEAR_PERCENT; }),
            overcastDays: _count(cloud, function (v) { return v > OVERCAST_PERCENT; })
        });
    }
    return out;
}

/** A day's value for a chart; sunshine is stored in seconds and shown in hours. */
function _value(day, field) {
    if (!day)
        return NaN;
    var v = day[field];
    if (!_isNum(v))
        return NaN;
    return field === "sunshineSec" ? v / 3600 : v;
}

/**
 * Entries for the line chart: [{ dateStr, y0, y1, y2 }].
 * window > 1: centred rolling mean over that many slots (needs more than half
 * of them); a day without data stays empty and the chart bridges it.
 */
function lineEntries(slots, nYears, field, window) {
    var half = Math.floor((window || 1) / 2);
    var out = [];
    for (var i = 0; i < slots.length; ++i) {
        var e = { dateStr: slots[i].dateStr };
        for (var y = 0; y < nYears; ++y) {
            var v = _value(slots[i].days[y], field);
            if (half > 0 && _isNum(v)) {
                var sum = 0, n = 0;
                for (var j = Math.max(0, i - half); j <= Math.min(slots.length - 1, i + half); ++j) {
                    var w = _value(slots[j].days[y], field);
                    if (_isNum(w)) {
                        sum += w;
                        n++;
                    }
                }
                v = n > half ? sum / n : NaN;
            }
            e["y" + y] = v;
        }
        out.push(e);
    }
    return out;
}

/** Entries for the running-total chart. */
function totalEntries(slots, nYears, field) {
    var sums = [], out = [];
    for (var y = 0; y < nYears; ++y)
        sums.push(NaN);
    for (var i = 0; i < slots.length; ++i) {
        var e = { dateStr: slots[i].dateStr };
        for (var k = 0; k < nYears; ++k) {
            var v = _value(slots[i].days[k], field);
            if (_isNum(v))
                sums[k] = (_isNum(sums[k]) ? sums[k] : 0) + v;
            e["y" + k] = sums[k];
        }
        out.push(e);
    }
    return out;
}

/** Totals per month: [{ month, values: [per year] }], in the period's order. */
function monthlyTotals(slots, nYears, field) {
    var out = [], cur = null;
    for (var i = 0; i < slots.length; ++i) {
        if (!cur || cur.month !== slots[i].month) {
            cur = { month: slots[i].month, values: [] };
            for (var y = 0; y < nYears; ++y)
                cur.values.push(NaN);
            out.push(cur);
        }
        for (var k = 0; k < nYears; ++k) {
            var v = _value(slots[i].days[k], field);
            if (_isNum(v))
                cur.values[k] = (_isNum(cur.values[k]) ? cur.values[k] : 0) + v;
        }
    }
    return out;
}

/** Totals per day of a week: [{ dateStr, values: [per year] }]. */
function dayTotals(slots, nYears, field) {
    return slots.map(function (s) {
        var values = [];
        for (var y = 0; y < nYears; ++y)
            values.push(_value(s.days[y], field));
        return { dateStr: s.dateStr, values: values };
    });
}

/** One day object out of its hours, with the fields of the daily data. */
function dayFromHours(dateStr, hours) {
    var pick = function (key) {
        return hours.map(function (h) { return h[key]; });
    };
    var total = function (key) {
        var mean = _average(pick(key));
        return _isNum(mean) ? mean * pick(key).filter(_isNum).length : NaN;
    };
    var temp = pick("tempC"), feels = pick("apparentC");
    return {
        dateStr: dateStr,
        hasData: temp.some(_isNum),
        maxC: _best(temp, 1),
        minC: _best(temp, -1),
        meanC: _average(temp),
        apparentMaxC: _best(feels, 1),
        apparentMinC: _best(feels, -1),
        precipMm: total("precipMm"),
        wetHours: _count(pick("precipMm"), function (v) { return v >= 0.1; }),
        wettestHourMm: _best(pick("precipMm"), 1),
        snowCm: total("snowCm"),
        windKmh: _best(pick("windKmh"), 1),
        avgWindKmh: _average(pick("windKmh")),
        gustKmh: _best(pick("gustKmh"), 1),
        sunshineSec: total("sunshineSec"),
        humidity: _average(pick("humidity")),
        maxHumidity: _best(pick("humidity"), 1),
        minHumidity: _best(pick("humidity"), -1),
        pressureHpa: _average(pick("pressureHpa")),
        maxPressureHpa: _best(pick("pressureHpa"), 1),
        minPressureHpa: _best(pick("pressureHpa"), -1),
        cloudPercent: _average(pick("cloudPercent"))
    };
}

/** Lines the hours of the years up by the time of day:
 *  [{ dateStr: "…T14:00" (of the newest year), days: [hour|null per year] }] */
function hourSlots(hours) {
    var byTime = {};
    for (var y = 0; y < hours.length; ++y)
        for (var i = 0; hours[y] && i < hours[y].length; ++i) {
            var time = hours[y][i].dateStr.substring(11, 16);
            var slot = byTime[time];
            if (!slot) {
                slot = byTime[time] = { time: time, dateStr: hours[y][i].dateStr, days: [] };
                for (var k = 0; k < hours.length; ++k)
                    slot.days.push(null);
            }
            if (hours[y][i].hasData)
                slot.days[y] = hours[y][i];
        }
    return Object.keys(byTime).sort().map(function (t) { return byTime[t]; });
}

/** values[0] minus the average of the others; NaN when there is nothing to compare. */
function difference(values) {
    var sum = 0, n = 0;
    for (var i = 1; i < values.length; ++i)
        if (_isNum(values[i])) {
            sum += values[i];
            n++;
        }
    return _isNum(values[0]) && n > 0 ? values[0] - sum / n : NaN;
}

/** Days as one number: how = "sum" | "avg" | "max"; NaN without data. */
function aggregate(days, field, how) {
    var sum = 0, n = 0, max = NaN;
    for (var i = 0; i < days.length; ++i) {
        var v = _value(days[i], field);
        if (!_isNum(v))
            continue;
        sum += v;
        n++;
        max = _isNum(max) ? Math.max(max, v) : v;
    }
    if (n === 0)
        return NaN;
    return how === "sum" ? sum : (how === "max" ? max : sum / n);
}

function _monthOf(iso) {
    return parseInt(iso.substring(5, 7), 10);
}
function _dayOf(iso) {
    return parseInt(iso.substring(8, 10), 10);
}
function daysInMonth(year, month) {
    return parseInt(H.isoOf(year, month, 0).substring(8, 10), 10);
}
function _monthDays(list, month, throughDay) {
    return (list || []).filter(function (d) {
        return d.hasData && _monthOf(d.dateStr) === month && (!throughDay || _dayOf(d.dateStr) <= throughDay);
    });
}

/** The last day with data of `year`, or "" when that year is complete. */
function unfinishedUntil(year, list, latestIso) {
    var last = "";
    for (var i = 0; list && i < list.length; ++i)
        if (list[i].hasData && list[i].dateStr > last)
            last = list[i].dateStr;
    var end = year + "-12-31";
    if (last === "" || last >= end)
        return "";
    return end > latestIso || H.daysBetween(last, latestIso) <= 10 ? last : "";
}

/**
 * Years × months. days[i] belongs to years[i] (newest first), whole calendar years.
 * Returns { rows: [{ year, values[12], partial[12], total, totalPartial }],
 *           min, max (over the month cells), until }
 */
function monthGrid(years, days, field, how, latestIso) {
    var until = unfinishedUntil(years[0], days[0], latestIso);
    var rows = [], min = NaN, max = NaN;
    for (var y = 0; y < years.length; ++y) {
        var values = [], partial = [];
        for (var m = 1; m <= 12; ++m) {
            var v = aggregate(_monthDays(days[y], m), field, how);
            values.push(v);
            partial.push(y === 0 && until !== "" && _monthOf(until) === m && _dayOf(until) < daysInMonth(years[0], m));
            if (_isNum(v)) {
                min = _isNum(min) ? Math.min(min, v) : v;
                max = _isNum(max) ? Math.max(max, v) : v;
            }
        }
        rows.push({
            year: years[y],
            values: values,
            partial: partial,
            total: aggregate((days[y] || []).filter(function (d) { return d.hasData; }), field, how),
            totalPartial: y === 0 && until !== ""
        });
    }
    return { rows: rows, min: min, max: max, until: until };
}

/**
 * One month (1-12) across the years. A month the newest year has not finished
 * is cut at the same day in every year.
 * Returns { values: [per year], until, difference, average }
 */
function monthAcross(years, days, month, field, how, latestIso) {
    var until = unfinishedUntil(years[0], days[0], latestIso);
    var cut = until !== "" && _monthOf(until) === month && _dayOf(until) < daysInMonth(years[0], month);
    var values = [];
    for (var y = 0; y < years.length; ++y)
        values.push(aggregate(_monthDays(days[y], month, cut ? _dayOf(until) : 0), field, how));
    var diff = difference(values);
    return {
        values: values,
        until: cut ? until : "",
        difference: diff,
        average: _isNum(diff) ? values[0] - diff : NaN
    };
}

/**
 * Loads every year (opts = { latitude, longitude, timezone, force }).
 * callback(err, days, hours) once: days[i] belongs to years[i]. A day period
 * is loaded hour by hour (hours[i]); its days[i] are worked out from the hours.
 * Returns a handle with abort(); an aborted load never calls back.
 */
function fetchYears(opts, periodId, southern, years, latestIso, callback) {
    var handle = {
        aborted: false,
        _parts: [],
        abort: function () {
            this.aborted = true;
            for (var i = 0; i < this._parts.length; ++i)
                this._parts[i].abort();
        }
    };
    var result = [], hours = [], pending = years.length, failed = false;
    var byHour = anchorKind(periodId) === "day";

    years.forEach(function (year, index) {
        var r = range(periodId, year, southern);
        var request = byHour ? H.fetchDayHours : H.fetchHistory;
        var part = request({
            date: r.start,
            latitude: opts.latitude,
            longitude: opts.longitude,
            timezone: opts.timezone,
            start: r.start,
            end: r.end < latestIso ? r.end : latestIso,
            force: opts.force === true,
            vars: VARS
        }, function (err, res) {
            if (handle.aborted || failed)
                return;
            if (err || !res) {
                failed = true;
                var error = err || { status: 0, message: "" };
                handle.abort();
                callback(error, null, null);
                return;
            }
            if (byHour) {
                hours[index] = res.hours;
                result[index] = [dayFromHours(r.start, res.hours)];
            } else {
                result[index] = res.days;
            }
            if (--pending === 0)
                callback(null, result, byHour ? hours : null);
        });
        handle._parts.push(part);
    });
    return handle;
}
