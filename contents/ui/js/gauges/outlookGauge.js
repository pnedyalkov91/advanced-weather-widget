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
 * outlookGauge.js - the two pictures of the outlook cards that the zone dial (scaleGauge.js) cannot
 * draw: the next 12 hours of rain on the dial's arc, and the chart of the past days.
 * Same two layers as every gauge: the scene moves (gaugeAnim.js), the dial / chart does not.
 */
.pragma library
.import "gaugeCommon.js" as GC
.import "gaugeAnim.js" as GA
.import "pageScenes.js" as Scenes
.import "scaleGauge.js" as Scale

/**
 * p = { isDark, text, bars: 12 x { wet, frac (0..1, how heavy), known }, ticks: [{ at (0..12), label }] }
 */
function drawRain(ctx, cw, ch, p) {
    ctx.clearRect(0, 0, cw, ch);
    var g = GC.geometry(cw, ch);
    if (!g.ok)
        return;
    var blue = Scale.colour("blue", p.isDark);
    var bars = p.bars || [];
    var wet = 0, first = -1, heavy = 0;
    bars.forEach(function (b, i) {
        if (!b.wet)
            return;
        wet++;
        heavy = Math.max(heavy, b.frac);
        if (first < 0)
            first = i;
    });

    if (GA.scene()) {
        // the heavier and longer, the more rain falls in the scene
        var t = wet ? GC.clamp01(0.3 + heavy * 0.4 + wet / 24) : 0;
        Scenes.draw(ctx, g, wet ? "chance" : "fairday", p, t, wet ? blue : Scale.colour("gold", p.isDark));
    }
    if (!GA.dial())
        return;

    var gap = 0.016;
    ctx.lineCap = "butt";
    for (var i = 0; i < 12; i++) {
        var bar = bars[i] || {};
        ctx.beginPath();
        ctx.arc(g.cx, g.baseY, g.r, GC.angleAt(i / 12) + (i ? gap : 0), GC.angleAt((i + 1) / 12) - (i < 11 ? gap : 0), false);
        ctx.lineWidth = bar.wet ? 8 + 8 * bar.frac : 8;
        ctx.strokeStyle = bar.wet ? GC.rgba(blue, 0.55 + 0.45 * bar.frac) : GC.rgba(p.text, bar.known ? 0.16 : 0.06);
        ctx.stroke();
    }
    GC.drawTicks(ctx, g, (p.ticks || []).map(function (k) {
        return { t: k.at / 12, label: k.label };
    }), p.text);
    if (first >= 0)
        GC.drawDot(ctx, g, (first + 0.5) / 12, blue, p.isDark);
}

function _polyline(ctx, pts, colour, width) {
    ctx.beginPath();
    var on = false;
    pts.forEach(function (q) {
        if (!q) {
            on = false;         // a day without a value breaks the line
            return;
        }
        if (on)
            ctx.lineTo(q.x, q.y);
        else
            ctx.moveTo(q.x, q.y);
        on = true;
    });
    ctx.lineWidth = width;
    ctx.lineJoin = "round";
    ctx.lineCap = "round";
    ctx.strokeStyle = colour;
    ctx.stroke();
}

function _dot(ctx, q, colour, rad) {
    ctx.beginPath();
    ctx.arc(q.x, q.y, rad, 0, 2 * GC.PI);
    ctx.fillStyle = colour;
    ctx.fill();
}

/** Where the chart puts things (also used to check the layout). */
function chartLayout(cw, ch, note) {
    var top = note ? 42 : 30, days = ch - 27;                         // the card's title above, day names and pager below
    var room = days - top;
    return {
        left: 8, right: cw - 8,
        tempTop: top + 12, tempBottom: top + room * 0.66 - 11,
        rainTop: top + room * 0.74, rainBottom: days - 3,
        dayY: days + 6,
        ok: cw > 80 && ch > 120
    };
}

/**
 * p = { isDark, text, note (a line under the title), days: [{ label, hi, lo, avg, mm, hiText, loText,
 *       mmText, today }] }
 * hi / lo / avg in any one unit, mm in millimetres; NaN = the provider has no value.
 */
function drawPast(ctx, cw, ch, p) {
    ctx.clearRect(0, 0, cw, ch);
    var L = chartLayout(cw, ch, p.note);
    var days = p.days || [];
    if (!L.ok || !days.length)
        return;
    var n = days.length;
    var col = (L.right - L.left) / n;
    function x(i) {
        return L.left + (i + 0.5) * col;
    }
    var blue = Scale.colour("blue", p.isDark), orange = Scale.colour("orange", p.isDark), gold = Scale.colour("gold", p.isDark);
    var i;

    if (GA.scene()) {
        // clouds pass behind the chart, and it rains in the columns of the days that had rain
        var rng = GC.makeRng(67);
        var cloud = p.isDark ? "#dbe4f0" : "#6f86a6";
        for (i = 0; i < 4; i++) {
            var w = 34 + rng() * 34;
            var span = cw + 2 * w;
            var cx = -w + GA.wrap(rng() * span + GA.T() * (4 + 5 * rng()), span);
            var cy = L.tempTop + rng() * (L.tempBottom - L.tempTop);
            ctx.beginPath();
            ctx.arc(cx - w * 0.25, cy, w * 0.16, 0, 2 * GC.PI);
            ctx.arc(cx, cy - w * 0.09, w * 0.23, 0, 2 * GC.PI);
            ctx.arc(cx + w * 0.26, cy, w * 0.17, 0, 2 * GC.PI);
            ctx.fillStyle = GC.rgba(cloud, 0.07);
            ctx.fill();
        }
        ctx.lineCap = "round";
        ctx.lineWidth = 1.2;
        ctx.strokeStyle = GC.rgba(blue, 0.28);
        days.forEach(function (d, k) {
            if (!(d.mm >= 0.5))
                return;
            var h = L.dayY - L.tempTop;
            var drops = Math.min(9, 2 + Math.round(d.mm));
            for (var j = 0; j < drops; j++) {
                var dx = x(k) + (rng() - 0.5) * col * 0.7;
                var dy = L.tempTop + GA.wrap(rng() * h + GA.T() * (40 + 25 * rng()), h - 8);
                ctx.beginPath();
                ctx.moveTo(dx, dy);
                ctx.lineTo(dx - 1.6, dy + 6);
                ctx.stroke();
            }
        });
    }
    if (!GA.dial())
        return;

    // ── temperatures: a capsule from low to high per day, lines through highs, averages and lows ──
    var min = Infinity, max = -Infinity;
    days.forEach(function (d) {
        [d.hi, d.lo, d.avg].forEach(function (v) {
            if (GC.isNum(v)) {
                min = Math.min(min, v);
                max = Math.max(max, v);
            }
        });
    });
    var span2 = Math.max(4, max - min);
    var mid = (max + min) / 2;
    function y(v) {
        return (L.tempTop + L.tempBottom) / 2 - (v - mid) / span2 * (L.tempBottom - L.tempTop);
    }
    function points(key) {
        return days.map(function (d, k) {
            return GC.isNum(d[key]) ? { x: x(k), y: y(d[key]) } : null;
        });
    }
    var barW = Math.max(4, Math.min(11, col * 0.24));
    var rad = barW / 2;
    days.forEach(function (d, k) {
        if (!GC.isNum(d.hi) || !GC.isNum(d.lo))
            return;
        var y0 = y(d.hi), y1 = y(d.lo);
        var fill = ctx.createLinearGradient(0, y0, 0, y1 + 0.1);
        var a = d.today ? 0.60 : 0.32;
        fill.addColorStop(0, GC.rgba(orange, a));
        fill.addColorStop(1, GC.rgba(blue, a));
        ctx.beginPath();
        ctx.moveTo(x(k), y0);
        ctx.lineTo(x(k), y1 + 0.01);
        ctx.lineCap = "round";
        ctx.lineWidth = barW;
        ctx.strokeStyle = fill;
        ctx.stroke();
    });
    var hi = points("hi"), lo = points("lo"), avg = points("avg");
    _polyline(ctx, hi, orange, 2);
    _polyline(ctx, avg, GC.rgba(gold, 0.85), 1.2);
    _polyline(ctx, lo, blue, 2);
    days.forEach(function (d, k) {
        if (hi[k]) {
            _dot(ctx, hi[k], orange, d.today ? rad * 0.75 : 2.5);
            GC.label(ctx, d.hiText, x(k), hi[k].y - 6, 9, p.text, 0.85, d.today, "center", "bottom");
        }
        if (avg[k])
            _dot(ctx, avg[k], gold, 1.6);
        if (lo[k]) {
            _dot(ctx, lo[k], blue, d.today ? rad * 0.75 : 2.5);
            GC.label(ctx, d.loText, x(k), lo[k].y + 6, 9, p.text, 0.60, d.today, "center", "top");
        }
    });

    // ── precipitation: a bar per day, at least 5 mm high so that drizzle looks small ──
    var top = days.reduce(function (m, d) {
        return d.mm > m ? d.mm : m;
    }, 5);
    var rainH = L.rainBottom - L.rainTop - 9;
    var mmW = Math.max(5, Math.min(22, col * 0.5));
    days.forEach(function (d, k) {
        var h = d.mm > 0 ? Math.max(2, rainH * d.mm / top) : 1;
        ctx.fillStyle = d.mm > 0 ? GC.rgba(blue, d.today ? 0.95 : 0.65) : GC.rgba(p.text, 0.18);
        ctx.fillRect(x(k) - mmW / 2, L.rainBottom - h, mmW, h);
        if (d.mm >= 0.05)
            GC.label(ctx, d.mmText, x(k), L.rainBottom - h - 1, 8, p.text, 0.75, false, "center", "bottom");
        GC.label(ctx, d.label, x(k), L.dayY, 9, p.text, d.today ? 0.95 : 0.55, d.today, "center", "middle");
    });
}
