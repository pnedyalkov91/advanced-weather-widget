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
.import "../core/weather.js" as W

/*
 * Calculations behind the "Next Rain" and "Best Time Outside" cards, on the hourly forecast of the
 * selected provider.
 *
 * All times are the LOCATION's wall clock packed into a UTC epoch (wallMs): hour strings need no
 * time-zone conversion, and "now" is Date.now() + the location's UTC offset.
 */

var HOUR = 3600000;
var RAIN_HORIZON = 24 * HOUR;
var WET_MM = 0.1;

function wallMs(dateStr, hhmm) {
    var d = String(dateStr || "").split("-"), t = String(hhmm || "").split(":");
    if (d.length < 3 || t.length < 2)
        return NaN;
    return Date.UTC(+d[0], +d[1] - 1, +d[2], +t[0], +t[1]);
}
function dateStrOf(ms) {
    return new Date(ms).toISOString().slice(0, 10);
}
function hhmm(ms) {
    return new Date(ms).toISOString().slice(11, 16);
}

/** A number the provider really sent, else NaN (null, "", and the "not supported" marker). */
function _num(v) {
    if (v === null || v === undefined || v === "")
        return NaN;
    var n = Number(v);
    return (!isFinite(n) || W.isNotSupported(n)) ? NaN : n;
}
function _pos(v) {
    var n = _num(v);
    return n < 0 ? NaN : n;
}

function isSnow(code) {
    var c = W.wmoCanonicalCode(code);
    return (c >= 71 && c <= 78) || c === 85 || c === 86 || c === 36 || c === 38 || c === 39;
}
function isStorm(code) {
    var c = W.wmoCanonicalCode(code);
    return c >= 95 && c <= 99;
}
function _isRainCode(code) {
    var c = W.wmoCanonicalCode(code);
    return (c >= 51 && c <= 69) || c === 79 || (c >= 80 && c <= 84) || (c >= 87 && c <= 90) || isStorm(code);
}

/** days: [{ dateStr, hours }] as the hourly fetch returns them -> one list in time order, each with
 *  its start `t` and length `step` (some providers send 3-hour steps further out). */
function samples(days) {
    var out = [], seen = {};
    (days || []).forEach(function (day) {
        (day.hours || []).forEach(function (h) {
            // the closing 00:00 entry belongs to the next day's own list
            if (!h || h.isNextDay === true)
                return;
            var t = wallMs(day.dateStr, h.hour);
            if (isNaN(t) || seen[t])
                return;
            seen[t] = true;
            out.push({
                t: t,
                tempC: _num(h.tempC),
                feelsC: _num(h.apparentC),
                mm: _pos(h.precipMm),
                prob: _pos(h.precipProb),
                code: _num(h.code),
                windKmh: _pos(h.windKmh),
                gustKmh: _pos(h.gustKmh),
                uv: _pos(h.uvIndex),
                visKm: _pos(h.visibilityKm)
            });
        });
    });
    out.sort(function (a, b) {
        return a.t - b.t;
    });
    for (var i = 0; i < out.length; ++i) {
        var gap = i + 1 < out.length ? out[i + 1].t - out[i].t : (i > 0 ? out[i - 1].step : HOUR);
        out[i].step = Math.min(Math.max(gap, HOUR), 3 * HOUR);
    }
    return out;
}

/** Wet by amount; where the provider gives none (BBC), by the sky code or a chance of 50 % and up. */
function isWet(s) {
    if (!isNaN(s.mm))
        return s.mm >= WET_MM;
    if (!isNaN(s.code) && (_isRainCode(s.code) || isSnow(s.code)))
        return true;
    return s.prob >= 50;
}

function _sampleAt(list, ms) {
    for (var i = 0; i < list.length; ++i)
        if (ms >= list[i].t && ms < list[i].t + list[i].step)
            return list[i];
    return null;
}

/**
 * { state: "none" | "dry" | "now" | "later", start, end (null = no end in sight), coverEnd,
 *   amountMm, probMax, snow, bars: [12 x { t, mm, prob, wet, known }] }
 * currentMm: the current conditions' rate (mm/h), so this agrees with the Precipitation card.
 */
function nextRain(list, nowMs, currentMm) {
    var horizon = nowMs + RAIN_HORIZON;
    var ahead = (list || []).filter(function (s) {
        return s.t + s.step > nowMs && s.t < horizon;
    });
    var out = { state: "none", start: null, end: null, coverEnd: null, amountMm: NaN, probMax: NaN, snow: false, bars: [] };
    if (ahead.length === 0)
        return out;
    var last = ahead[ahead.length - 1];
    out.coverEnd = Math.min(last.t + last.step, horizon);

    var first = -1;
    var rainingNow = currentMm >= WET_MM && ahead[0].t <= nowMs;
    if (rainingNow)
        first = 0;
    else
        for (var i = 0; i < ahead.length; ++i)
            if (isWet(ahead[i])) {
                first = i;
                break;
            }

    ahead.forEach(function (s) {
        if (!isNaN(s.prob) && (isNaN(out.probMax) || s.prob > out.probMax))
            out.probMax = s.prob;
    });

    if (first < 0) {
        out.state = "dry";
    } else {
        out.state = ahead[first].t <= nowMs ? "now" : "later";
        out.start = ahead[first].t;
        out.snow = isSnow(ahead[first].code);
        var probMax = NaN;
        for (var j = first; j < ahead.length; ++j) {
            var s = ahead[j];
            // (the first hour counts even when only the current conditions say it rains)
            if (j > first && !isWet(s)) {
                out.end = s.t;
                break;
            }
            if (!isNaN(s.mm))
                out.amountMm = (isNaN(out.amountMm) ? 0 : out.amountMm) + s.mm;
            if (!isNaN(s.prob) && (isNaN(probMax) || s.prob > probMax))
                probMax = s.prob;
        }
        out.probMax = probMax;
    }

    var h0 = Math.floor(nowMs / HOUR) * HOUR;
    for (var k = 0; k < 12; ++k) {
        var t = h0 + k * HOUR;
        var b = _sampleAt(list, t);
        out.bars.push({
            t: t,
            mm: b ? b.mm : NaN,
            prob: b ? b.prob : NaN,
            wet: b ? (isWet(b) || (k === 0 && rainingNow)) : false,
            known: !!b
        });
    }
    return out;
}

// ── Air quality, pollen and alerts of an hour ────────────────────────────

/** How much the air of an hour counts against being out: 0 = fine, 60 = very bad. The European index
 *  decides where there is one, else the US index, else Canada's AQHI. */
function airSeverity(s) {
    if (s.euAqi >= 0)
        return Math.max(0, s.euAqi - 40);
    if (s.usAqi >= 0)
        return Math.max(0, (s.usAqi - 50) * 0.5);
    if (s.aqhi >= 0)
        return Math.max(0, (s.aqhi - 3) * 8);
    return 0;
}

/** 1 (minor) - 3 (severe or worse) of one alert. */
function alertLevel(a) {
    var c = String(a.color || "").toLowerCase();
    var sev = String(a.severity || "").toLowerCase();
    if (c === "red" || sev === "extreme" || sev === "severe")
        return 3;
    if (c === "orange" || sev === "moderate")
        return 2;
    return 1;
}

/** Alerts with their times as the location's wall clock. Without a readable start they count from now,
 *  without a readable end until the end of today. */
function alertSpans(alerts, offsetMins, nowMs) {
    var dayEnd = wallMs(dateStrOf(nowMs), "00:00") + 24 * HOUR;
    return (alerts || []).map(function (a) {
        var from = Date.parse(a.onset || a.effective || "");
        var to = Date.parse(a.expires || "");
        return {
            from: isNaN(from) ? nowMs : from + offsetMins * 60000,
            to: isNaN(to) ? dayEnd : to + offsetMins * 60000,
            level: alertLevel(a),
            name: String(a.displayName || a.event || a.headline || "")
        };
    });
}

/**
 * The samples with what is not in the hourly forecast added to each: euAqi, usAqi, aqhi, pollen (0 - 12),
 * pollenKey, alert (0 - 3), alertName. envAt(t) -> { euAqi, usAqi, aqhi, pollen, pollenKey } or null.
 */
function decorate(list, envAt, alerts) {
    return (list || []).map(function (s) {
        var out = {};
        for (var k in s)
            out[k] = s[k];
        var e = envAt ? envAt(s.t) : null;
        out.euAqi = e ? _pos(e.euAqi) : NaN;
        out.usAqi = e ? _pos(e.usAqi) : NaN;
        out.aqhi = e ? _pos(e.aqhi) : NaN;
        out.pollen = e ? _pos(e.pollen) : NaN;
        out.pollenKey = e && !isNaN(out.pollen) ? e.pollenKey : "";
        out.alert = 0;
        out.alertName = "";
        (alerts || []).forEach(function (a) {
            if (a.from < s.t + s.step && a.to > s.t && a.level > out.alert) {
                out.alert = a.level;
                out.alertName = a.name;
            }
        });
        return out;
    });
}

/** What the window holds of every factor, the worst of its hours (NaN = the provider has no value). */
function factorsOf(win) {
    var worst = null, alert = 0, alertName = "", pollenKey = "", pollen = NaN;
    win.forEach(function (s) {
        if (!isNaN(s.pollen) && (isNaN(pollen) || s.pollen > pollen)) {
            pollen = s.pollen;
            pollenKey = s.pollenKey;
        }
        if (s.alert > alert) {
            alert = s.alert;
            alertName = s.alertName;
        }
    });
    var feels = _meanOf(win, "feelsC");
    return {
        feelsC: feels,
        tempC: _meanOf(win, "tempC"),
        gustKmh: _maxOf(win, "gustKmh"),
        windKmh: _meanOf(win, "windKmh"),
        uv: _maxOf(win, "uv"),
        euAqi: _maxOf(win, "euAqi"),
        usAqi: _maxOf(win, "usAqi"),
        aqhi: _maxOf(win, "aqhi"),
        pollen: pollen,
        pollenKey: pollenKey,
        prob: _maxOf(win, "prob"),
        wet: win.some(isWet),
        snow: win.some(function (s) {
            return isSnow(s.code);
        }),
        alert: alert,
        alertName: alertName
    };
}

// ── Best time outside ────────────────────────────────────────────────────

var ACTIVITIES = {
    walk:  { lo: 10, hi: 25, wind: 20, windCost: 1.2, uvCost: 6, snow: 25, fog: 5,  airCost: 0.8 },
    run:   { lo: 6,  hi: 18, wind: 20, windCost: 1.2, uvCost: 8, snow: 35, fog: 5,  airCost: 1.2 },
    cycle: { lo: 13, hi: 25, wind: 15, windCost: 2.0, uvCost: 6, snow: 50, fog: 20, airCost: 1.0 }
};

/** 0 - 100 for one hour, and what takes points off: { score, cost: { cold, heat, rain, ... } } */
function scoreHour(s, activity) {
    var a = ACTIVITIES[activity] || ACTIVITIES.walk;
    var cost = {};
    var t = isNaN(s.feelsC) ? s.tempC : s.feelsC;
    if (t < a.lo)
        cost.cold = Math.min(60, (a.lo - t) * 4);
    if (t > a.hi)
        cost.heat = Math.min(60, (t - a.hi) * 5);
    if (isStorm(s.code))
        cost.storm = 70;
    if (isSnow(s.code))
        cost.snow = a.snow;
    else if (isWet(s))
        cost.rain = 45 + (isNaN(s.mm) ? 10 : Math.min(30, s.mm * 8));
    else if (s.prob > 20)
        cost.rain = (s.prob - 20) * 0.45;
    var wind = 0;
    if (s.windKmh > a.wind)
        wind += (s.windKmh - a.wind) * a.windCost;
    if (s.gustKmh > 40)
        wind += (s.gustKmh - 40) * 0.8;
    if (wind > 0)
        cost.wind = Math.min(60, wind);
    if (s.uv > 5)
        cost.uv = (s.uv - 5) * a.uvCost;
    if (s.visKm < 1)
        cost.fog = a.fog;
    // what decorate() added: air quality, pollen and weather alerts of the hour
    var air = airSeverity(s);
    if (air > 0)
        cost.air = Math.min(60, air * a.airCost);
    if (s.pollen >= 2.5)
        cost.pollen = Math.min(35, (s.pollen - 2.5) * 5);
    if (s.alert > 0)
        cost.alert = [0, 20, 40, 70][s.alert];
    var total = 0;
    Object.keys(cost).forEach(function (k) {
        total += cost[k];
    });
    return { score: Math.round(Math.max(0, 100 - total)), cost: cost };
}

function level(score) {
    return score >= 80 ? "great" : score >= 60 ? "good" : score >= 40 ? "fair" : "poor";
}

function _meanOf(list, key) {
    var sum = 0, n = 0;
    list.forEach(function (s) {
        if (!isNaN(s[key])) {
            sum += s[key];
            n++;
        }
    });
    return n ? sum / n : NaN;
}
function _maxOf(list, key) {
    var m = NaN;
    list.forEach(function (s) {
        if (!isNaN(s[key]) && (isNaN(m) || s[key] > m))
            m = s[key];
    });
    return m;
}

/**
 * The best 2 hours of daylight left today, or of tomorrow when today has none left.
 * sunFor(dateStr) -> { rise: wallMs, set: wallMs } (NaN, NaN = take 06:00 - 22:00).
 * Returns null without data, else { tomorrow, start, end, score, level, reason, reasons (worst first),
 * factors (see factorsOf), rise, set, feelsC, windKmh, prob, wet, bars: [{ t, score, best }] }.
 */
function bestWindow(list, nowMs, activity, sunFor) {
    var today = dateStrOf(nowMs);
    var days = [today, dateStrOf(nowMs + 24 * HOUR)];
    for (var d = 0; d < days.length; ++d) {
        var ds = days[d];
        var sun = sunFor ? sunFor(ds) : null;
        var rise = sun && !isNaN(sun.rise) ? sun.rise : wallMs(ds, "06:00");
        var set = sun && !isNaN(sun.set) ? sun.set : wallMs(ds, "22:00");
        var light = (list || []).filter(function (s) {
            var mid = s.t + s.step / 2;
            // (the hour that is running counts while at least half an hour of it is left)
            return dateStrOf(s.t) === ds && mid >= rise && mid <= set && s.t + s.step - nowMs >= HOUR / 2
                    && !(isNaN(s.tempC) && isNaN(s.feelsC));
        });
        if (light.length === 0)
            continue;
        var scored = light.map(function (s) {
            return scoreHour(s, activity);
        });
        var best = null;
        // 2 hours; 1 when no 2 are left
        for (var want = 2; want >= 1 && !best; --want) {
            for (var i = 0; i < light.length; ++i) {
                var len = 0, sum = 0, min = 100, j = i;
                while (j < light.length && len < want * HOUR && (j === i || light[j].t === light[j - 1].t + light[j - 1].step)) {
                    len += light[j].step;
                    sum += scored[j].score * light[j].step;
                    min = Math.min(min, scored[j].score);
                    j++;
                }
                if (len < want * HOUR)
                    continue;
                // the worst hour weighs in, so a window is not chosen for one fine hour next to a wet one
                var value = 0.7 * sum / len + 0.3 * min;
                if (!best || value > best.value + 0.5)
                    best = { value: value, from: i, to: j };
            }
        }
        if (!best)
            continue;
        var win = light.slice(best.from, best.to);
        var costs = {};
        scored.slice(best.from, best.to).forEach(function (r) {
            Object.keys(r.cost).forEach(function (k) {
                costs[k] = (costs[k] || 0) + r.cost[k] / win.length;
            });
        });
        var reason = "";
        Object.keys(costs).forEach(function (k) {
            if (costs[k] >= 12 && (!reason || costs[k] > costs[reason]))
                reason = k;
        });
        var reasons = Object.keys(costs).filter(function (k) {
            return costs[k] >= 4;
        }).sort(function (x, y) {
            return costs[y] - costs[x];
        });
        var feels = _meanOf(win, "feelsC");
        var lastHour = win[win.length - 1];
        var score = Math.round(best.value);
        return {
            tomorrow: d > 0,
            start: win[0].t,
            end: lastHour.t + lastHour.step,
            score: score,
            level: level(score),
            reason: reason,
            reasons: reasons,
            factors: factorsOf(win),
            rise: rise,
            set: set,
            feelsC: isNaN(feels) ? _meanOf(win, "tempC") : feels,
            windKmh: _meanOf(win, "windKmh"),
            prob: _maxOf(win, "prob"),
            wet: win.some(isWet),
            bars: light.map(function (s, k) {
                return { t: s.t, score: scored[k].score, best: k >= best.from && k < best.to };
            })
        };
    }
    return null;
}
