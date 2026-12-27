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
 * draw: the next 12 hours of rain on the dial's arc, and the scene behind the table of the past days.
 * Same two layers as every gauge: the scene moves (gaugeAnim.js), the dial does not.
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

/**
 * The scene behind the table of the past days: clouds pass, and it rains in the columns of the days that
 * had rain. There is no dial layer.
 * p = { isDark, days: [{ mm }], left (where the first day's column starts), col (width of a column) }
 */
function drawPast(ctx, cw, ch, p) {
    ctx.clearRect(0, 0, cw, ch);
    var days = p.days || [];
    var top = 16, bottom = ch - 20;
    if (!GA.scene() || cw < 80 || bottom - top < 40)
        return;
    var blue = Scale.colour("blue", p.isDark);
    var rng = GC.makeRng(67);
    var cloud = p.isDark ? "#dbe4f0" : "#6f86a6";
    for (var i = 0; i < 4; i++) {
        var w = 34 + rng() * 34;
        var span = cw + 2 * w;
        var cx = -w + GA.wrap(rng() * span + GA.T() * (4 + 5 * rng()), span);
        var cy = top + 10 + rng() * (bottom - top) * 0.6;
        ctx.beginPath();
        ctx.arc(cx - w * 0.25, cy, w * 0.16, 0, 2 * GC.PI);
        ctx.arc(cx, cy - w * 0.09, w * 0.23, 0, 2 * GC.PI);
        ctx.arc(cx + w * 0.26, cy, w * 0.17, 0, 2 * GC.PI);
        ctx.fillStyle = GC.rgba(cloud, 0.07);
        ctx.fill();
    }
    ctx.lineCap = "round";
    ctx.lineWidth = 1.2;
    ctx.strokeStyle = GC.rgba(blue, 0.22);
    days.forEach(function (d, k) {
        if (!(d.mm >= 0.5))
            return;
        var h = bottom - top;
        var drops = Math.min(9, 2 + Math.round(d.mm));
        for (var j = 0; j < drops; j++) {
            var dx = p.left + (k + 0.5) * p.col + (rng() - 0.5) * p.col * 0.7;
            var dy = top + GA.wrap(rng() * h + GA.T() * (40 + 25 * rng()), h - 8);
            ctx.beginPath();
            ctx.moveTo(dx, dy);
            ctx.lineTo(dx - 1.6, dy + 6);
            ctx.stroke();
        }
    });
}
