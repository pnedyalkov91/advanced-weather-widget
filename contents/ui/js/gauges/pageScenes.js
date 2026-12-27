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
 * pageScenes.js - the backgrounds behind the zone dial (scaleGauge.js), one per extra Details page.
 *
 * Like the other gauge scenes they stay inside the dial's half-disc, keep a low contrast so the text on top
 * stays readable, and take their movement from gaugeAnim.js: with animations off T() is 0 and each one is a
 * still picture. Every scene reads the value too (more cloud, more rain, a higher freezing line ...).
 *
 * A scene is fn(ctx, g, p, t, col): g = dial geometry, p = the draw parameters (v, isDark ...),
 * t = the value's position on the dial (0..1), col = the colour of its zone.
 */
.pragma library
.import "gaugeCommon.js" as GC
.import "gaugeAnim.js" as GA

function _water(isDark) { return isDark ? "#5ea8ff" : "#1a6fcc"; }
function _cloudCol(isDark) { return isDark ? "#dbe4f0" : "#6f86a6"; }
function _sunCol(isDark) { return isDark ? "#ffcf63" : "#c98a00"; }

/** A soft glow of the zone colour, rising from the dial centre. */
function _tint(ctx, g, col, a) {
    var tint = ctx.createRadialGradient(g.cx, g.baseY, 0, g.cx, g.baseY, g.r);
    tint.addColorStop(0, GC.rgba(col, a));
    tint.addColorStop(1, GC.rgba(col, 0));
    ctx.fillStyle = tint;
    ctx.fillRect(g.cx - g.r, g.baseY - g.r, 2 * g.r, g.r + 4);
}

function _glow(ctx, x, y, rad, col, a) {
    var gl = ctx.createRadialGradient(x, y, 0, x, y, rad);
    gl.addColorStop(0, GC.rgba(col, a));
    gl.addColorStop(1, GC.rgba(col, 0));
    ctx.fillStyle = gl;
    ctx.beginPath();
    ctx.arc(x, y, rad, 0, 2 * GC.PI);
    ctx.fill();
}

function _disc(ctx, x, y, rad, css) {
    ctx.beginPath();
    ctx.arc(x, y, rad, 0, 2 * GC.PI);
    ctx.fillStyle = css;
    ctx.fill();
}

function _line(ctx, x0, y0, x1, y1) {
    ctx.beginPath();
    ctx.moveTo(x0, y0);
    ctx.lineTo(x1, y1);
    ctx.stroke();
}

/** A flat-bottomed puffy cloud, w wide, its base at y. */
function _cloud(ctx, x, y, w, css) {
    ctx.beginPath();
    ctx.moveTo(x - w * 0.42, y);
    ctx.arc(x - w * 0.30, y - w * 0.10, w * 0.14, GC.PI * 0.75, GC.PI * 1.60, false);
    ctx.arc(x - w * 0.06, y - w * 0.20, w * 0.21, GC.PI * 1.10, GC.PI * 1.85, false);
    ctx.arc(x + w * 0.22, y - w * 0.13, w * 0.17, GC.PI * 1.35, GC.PI * 0.10, false);
    ctx.arc(x + w * 0.35, y - w * 0.04, w * 0.09, GC.PI * 1.60, GC.PI * 0.50, false);
    ctx.lineTo(x + w * 0.35, y + w * 0.05);
    ctx.lineTo(x - w * 0.36, y + w * 0.05);
    ctx.closePath();
    ctx.fillStyle = css;
    ctx.fill();
}

/** A filled wave from y down to the baseline, over the whole width. */
function _fillWave(ctx, g, y, amp, k, ph, css) {
    ctx.beginPath();
    GC.wavePath(ctx, g.cx - g.r, g.cx + g.r, y, amp, k, ph, false);
    ctx.lineTo(g.cx + g.r, g.baseY + 4);
    ctx.lineTo(g.cx - g.r, g.baseY + 4);
    ctx.closePath();
    ctx.fillStyle = css;
    ctx.fill();
}

/** Slanted rain streaks falling from `top` to `bottom`. */
function _rain(ctx, g, n, top, bottom, css, speed, seed) {
    var rng = GC.makeRng(seed);
    var h = Math.max(10, bottom - top);
    ctx.lineCap = "round";
    ctx.lineWidth = 1.5;
    ctx.strokeStyle = css;
    for (var i = 0; i < n; i++) {
        var x = g.cx - g.r * 0.9 + rng() * g.r * 1.8;
        var y = top + GA.wrap(rng() * h + GA.T() * speed * (0.8 + rng() * 0.5), h);
        _line(ctx, x, y, x - 2.5, y + 8);
    }
}

// ── Vapour deficit: leaves giving off vapour, faster when the air pulls harder ──
function _leaf(ctx, x, y, len, ang, css) {
    var dx = Math.cos(ang), dy = Math.sin(ang);
    var nx = -dy, ny = dx;
    var mx = x + dx * len * 0.5, my = y + dy * len * 0.5;
    ctx.beginPath();
    ctx.moveTo(x, y);
    ctx.quadraticCurveTo(mx + nx * len * 0.36, my + ny * len * 0.36, x + dx * len, y + dy * len);
    ctx.quadraticCurveTo(mx - nx * len * 0.36, my - ny * len * 0.36, x, y);
    ctx.closePath();
    ctx.fillStyle = css;
    ctx.fill();
}

function vpd(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.12);
    var green = p.isDark ? "#4ed8a0" : "#0f8a5f";
    var sides = [-1, 1];
    for (var s = 0; s < 2; s++) {
        var x = g.cx + sides[s] * g.r * 0.56;
        var sway = GA.osc(0.9, s * 2, 0.05);
        _leaf(ctx, x, g.baseY + 2, g.r * 0.34, -GC.PI / 2 - sides[s] * 0.55 + sway, GC.rgba(green, 0.30));
        _leaf(ctx, x, g.baseY + 2, g.r * 0.26, -GC.PI / 2 + sides[s] * 0.40 - sway, GC.rgba(green, 0.22));
    }
    var rng = GC.makeRng(17);
    var n = Math.round(8 + 22 * t);
    var h = g.r * 0.72;
    for (var i = 0; i < n; i++) {
        var bx = g.cx + (i % 2 ? 1 : -1) * g.r * (0.34 + rng() * 0.44);
        var k = GA.wrap(rng() * h + GA.T() * (7 + 26 * t), h);
        _disc(ctx, bx + GA.osc(1.3, i, 4), g.baseY - 12 - k, 1.2 + rng() * 1.8, GC.rgba(col, 0.45 * (1 - k / h) + 0.05));
    }
}

// ── Soil moisture: a cut through the soil, filled with water up to the value ──
function soil(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.08);
    var top = g.baseY - g.r * 0.34;
    var earth = p.isDark ? "#b98a5c" : "#8a5a2b";
    _fillWave(ctx, g, top, 2.0, 0.05, 1.3, GC.rgba(earth, 0.22));
    _fillWave(ctx, g, top + g.r * 0.12, 2.5, 0.04, 4.0, GC.rgba(earth, 0.14));
    var level = g.baseY - g.r * 0.32 * GC.clamp01(t);
    _fillWave(ctx, g, level, 2.2, 0.06, GA.T() * 0.8, GC.rgba(_water(p.isDark), 0.26));

    var rng = GC.makeRng(23);
    var i;
    for (i = 0; i < 40; i++)    // pebbles
        _disc(ctx, g.cx - g.r + rng() * 2 * g.r, top + 6 + rng() * (g.baseY - top), 0.8 + rng() * 1.6, GC.rgba(earth, 0.35));

    // sprouts, their roots reaching down
    var green = p.isDark ? "#4ed8a0" : "#0f8a5f";
    var sides = [-0.58, 0.58];
    for (i = 0; i < 2; i++) {
        var x = g.cx + g.r * sides[i];
        var sway = GA.osc(1.0, i * 3, 1.5);
        ctx.lineCap = "round";
        ctx.lineWidth = 1.6;
        ctx.strokeStyle = GC.rgba(green, 0.55);
        _line(ctx, x, top + 1, x + sway, top - 14);
        _leaf(ctx, x + sway, top - 13, 10, -GC.PI * 0.85, GC.rgba(green, 0.45));
        _leaf(ctx, x + sway, top - 13, 10, -GC.PI * 0.15, GC.rgba(green, 0.45));
        ctx.lineWidth = 1;
        ctx.strokeStyle = GC.rgba(earth, 0.65);
        _line(ctx, x, top + 2, x - 6, top + 15);
        _line(ctx, x, top + 2, x + 2, top + 19);
        _line(ctx, x, top + 2, x + 8, top + 12);
    }

    // drops soaking in
    var h = g.r * 0.45;
    for (i = 0; i < 5; i++) {
        var dx = g.cx - g.r * 0.7 + rng() * g.r * 1.4;
        var k = GA.wrap(rng() * h + GA.T() * 16, h);
        GC.dropletPath(ctx, dx, top - h + k, 2.4);
        ctx.fillStyle = GC.rgba(_water(p.isDark), 0.20 + 0.30 * (k / h));
        ctx.fill();
    }
}

// ── Cloud cover: as many drifting clouds as the sky holds, the sun behind them ──
function cloud(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.10);
    var sx = g.cx + g.r * 0.34, sy = g.baseY - g.r * 0.66;
    var sun = _sunCol(p.isDark);
    _glow(ctx, sx, sy, g.r * (0.24 + 0.03 * GA.pulse(5)), sun, 0.45 * (1 - 0.7 * t));
    _disc(ctx, sx, sy, g.r * 0.085, GC.rgba(sun, 0.70 - 0.45 * t));

    var rng = GC.makeRng(41);
    var n = Math.round(10 * GC.clamp01(t));
    var span = g.r * 2.6;
    for (var i = 0; i < n; i++) {
        var w = g.r * (0.34 + rng() * 0.26);
        var y = g.baseY - g.r * (0.14 + rng() * 0.62);
        var x = g.cx - g.r * 1.3 + GA.wrap(rng() * span + GA.T() * (5 + 7 * rng()), span);
        _cloud(ctx, x, y, w, GC.rgba(_cloudCol(p.isDark), 0.10 + 0.10 * rng()));
    }
}

// ── Precipitation chance: clouds, more rain the likelier it is ──
function chance(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.10);
    var cc = _cloudCol(p.isDark);
    var drift = GA.osc(0.5, 0, 5);
    _rain(ctx, g, Math.round(34 * t), g.baseY - g.r * 0.62, g.baseY - 2, GC.rgba(_water(p.isDark), 0.42), 55, 11);
    _cloud(ctx, g.cx - g.r * 0.34 + drift, g.baseY - g.r * 0.58, g.r * 0.62, GC.rgba(cc, 0.20));
    _cloud(ctx, g.cx + g.r * 0.30 - drift, g.baseY - g.r * 0.64, g.r * 0.52, GC.rgba(cc, 0.15));
    if (t >= 0.3)
        _fillWave(ctx, g, g.baseY - 6, 1.6, 0.09, GA.T() * 1.4, GC.rgba(_water(p.isDark), 0.20));
}

// ── CAPE: a cloud that towers higher with more energy, warm air rising into it ──
function _bolt(ctx, x, y, h, css) {
    ctx.beginPath();
    ctx.moveTo(x, y);
    ctx.lineTo(x - h * 0.22, y + h * 0.52);
    ctx.lineTo(x - h * 0.02, y + h * 0.50);
    ctx.lineTo(x - h * 0.16, y + h);
    ctx.lineTo(x + h * 0.24, y + h * 0.38);
    ctx.lineTo(x + h * 0.04, y + h * 0.40);
    ctx.lineTo(x + h * 0.18, y);
    ctx.closePath();
    ctx.fillStyle = css;
    ctx.fill();
}

function cape(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.14);
    var cc = _cloudCol(p.isDark);
    var base = g.baseY - g.r * 0.34;
    var tall = g.r * (0.04 + 0.34 * t);
    var x = g.cx + g.r * 0.08;
    _cloud(ctx, x, base, g.r * 0.95, GC.rgba(cc, 0.13));
    var i;
    for (i = 1; i <= 3; i++)
        _cloud(ctx, x + GA.osc(0.6, i * 1.7, 2), base - tall * i / 3, g.r * (0.70 - 0.11 * i), GC.rgba(cc, 0.09));
    if (p.v >= 1000)    // anvil
        _cloud(ctx, x + g.r * 0.10, base - tall - g.r * 0.10, g.r * 0.66, GC.rgba(cc, 0.08));

    // warm air going up
    var rng = GC.makeRng(5);
    var n = Math.round(3 + 15 * t);
    var h = g.r * 0.34;
    ctx.lineCap = "round";
    ctx.lineWidth = 1.6;
    for (i = 0; i < n; i++) {
        var ux = g.cx + (rng() - 0.5) * g.r * 1.1;
        var k = GA.wrap(rng() * h + GA.T() * (12 + 40 * t), h);
        ctx.strokeStyle = GC.rgba(col, 0.50 * (1 - k / h) + 0.08);
        _line(ctx, ux, g.baseY - 3 - k, ux, g.baseY - 10 - k);
    }

    // one short flash every few seconds when there is energy for thunder
    if (p.v >= 1000) {
        var phase = GA.wrap(GA.T(), 5.5);
        var flash = GA.isEnabled() && phase < 0.28;
        var bx = g.cx - g.r * 0.50;
        if (flash)
            _glow(ctx, bx, base + g.r * 0.08, g.r * 0.40, _sunCol(p.isDark), 0.30);
        _bolt(ctx, bx, base, g.r * 0.26, GC.rgba(_sunCol(p.isDark), flash ? 0.90 : 0.28));
    }
}

// ── Wet hours: rings on a puddle, more of them the longer it rains ──
function hours(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.09);
    var water = _water(p.isDark);
    var surface = g.baseY - g.r * 0.22;
    _fillWave(ctx, g, surface, 1.4, 0.05, GA.T() * 0.7, GC.rgba(water, 0.14));
    if (!(p.v > 0))
        return;
    _rain(ctx, g, Math.round(8 + 22 * t), g.baseY - g.r * 0.82, surface, GC.rgba(water, 0.34), 60, 29);
    var rng = GC.makeRng(13);
    var n = Math.round(3 + 8 * t);
    ctx.lineWidth = 1.2;
    for (var i = 0; i < n; i++) {
        var x = g.cx - g.r * 0.75 + rng() * g.r * 1.5;
        var y = surface + 4 + rng() * (g.baseY - surface - 8);
        var age = GA.wrap(rng() + GA.T() * 0.6, 1);
        var rad = 3 + 14 * age;
        ctx.strokeStyle = GC.rgba(water, 0.55 * (1 - age));
        ctx.save();
        ctx.translate(x, y);
        ctx.scale(1, 0.34);
        ctx.beginPath();
        ctx.arc(0, 0, rad, 0, 2 * GC.PI);
        ctx.restore();
        ctx.stroke();
    }
}

// ── Evapotranspiration: water under a sun, vapour wisps lifting off it ──
function et0(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.10);
    var water = _water(p.isDark);
    var surface = g.baseY - g.r * 0.18;
    var sun = _sunCol(p.isDark);
    var sx = g.cx + g.r * 0.40, sy = g.baseY - g.r * 0.64;
    _glow(ctx, sx, sy, g.r * (0.18 + 0.12 * t + 0.03 * GA.pulse(4)), sun, 0.40);
    _disc(ctx, sx, sy, g.r * 0.075, GC.rgba(sun, 0.65));

    _fillWave(ctx, g, surface, 2.0, 0.055, GA.T() * 0.9, GC.rgba(water, 0.22));
    _fillWave(ctx, g, surface + 8, 1.6, 0.07, 2 - GA.T() * 0.7, GC.rgba(water, 0.14));

    var n = Math.round(3 + 8 * t);
    var h = g.r * 0.42;
    ctx.lineCap = "round";
    ctx.lineWidth = 1.8;
    var rng = GC.makeRng(37);
    for (var i = 0; i < n; i++) {
        var x = g.cx - g.r * 0.72 + rng() * g.r * 1.44;
        var k = GA.wrap(rng() * h + GA.T() * (8 + 10 * t), h);
        var y = surface - 3 - k;
        ctx.strokeStyle = GC.rgba(water, 0.45 * (1 - k / h));
        ctx.beginPath();
        ctx.moveTo(x, y);
        ctx.bezierCurveTo(x - 6, y - 5, x + 6, y - 10, x + GA.osc(2, i, 2), y - 16);
        ctx.stroke();
    }
}

// ── Solar radiation: sunlight streaming to the ground; stars when there is none ──
function solar(ctx, g, p, t, col) {
    var sx = g.cx, sy = g.baseY - g.r * 0.74;
    var rng = GC.makeRng(19);
    var i;
    if (!(p.v >= 1)) {
        _tint(ctx, g, col, 0.10);
        var star = p.isDark ? "#e8eeff" : "#5d6975";
        for (i = 0; i < 26; i++) {
            var a = GC.PI + rng() * GC.PI;
            var d = g.r * (0.35 + 0.55 * rng());
            _disc(ctx, g.cx + Math.cos(a) * d, g.baseY + Math.sin(a) * d, 0.8 + rng() * 1.2,
                  GC.rgba(star, 0.20 + 0.45 * GA.pulse(2.5 + rng() * 3, i)));
        }
        return;
    }
    var sun = _sunCol(p.isDark);
    _tint(ctx, g, col, 0.08 + 0.10 * t);
    _glow(ctx, sx, sy, g.r * (0.22 + 0.22 * t + 0.03 * GA.pulse(3.5)), sun, 0.45);
    _disc(ctx, sx, sy, g.r * 0.08, GC.rgba(sun, 0.75));
    var n = Math.round(6 + 24 * t);
    var far = g.r * 0.95;
    ctx.lineCap = "round";
    ctx.lineWidth = 1.6;
    for (i = 0; i < n; i++) {
        var ang = 0.12 + rng() * (GC.PI - 0.24);   // downwards
        var k = GA.wrap(rng() * far + GA.T() * (22 + 40 * t), far);
        var r0 = g.r * 0.13 + k, r1 = r0 + 6 + 8 * t;
        ctx.strokeStyle = GC.rgba(sun, 0.55 * (1 - k / far) + 0.04);
        _line(ctx, sx + Math.cos(ang) * r0, sy + Math.sin(ang) * r0, sx + Math.cos(ang) * r1, sy + Math.sin(ang) * r1);
    }
}

// ── Sunshine: the sun on its path, as far along as the share of the day it shone ──
function sunshine(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.09);
    var sun = _sunCol(p.isDark);
    var cy = g.baseY - 8;
    var rad = g.r * 0.76;
    var end = GC.PI * (1 + GC.clamp01(t));

    var a;
    ctx.lineCap = "round";
    ctx.lineWidth = 1.4;
    ctx.strokeStyle = GC.rgba(p.text, 0.18);
    for (a = GC.PI; a < 2 * GC.PI - 0.02; a += 0.11) {      // the whole path, dashed
        ctx.beginPath();
        ctx.arc(g.cx, cy, rad, a, Math.min(2 * GC.PI, a + 0.055), false);
        ctx.stroke();
    }
    if (t > 0) {
        ctx.lineWidth = 3;
        ctx.strokeStyle = GC.rgba(sun, 0.55);
        ctx.beginPath();
        ctx.arc(g.cx, cy, rad, GC.PI, end, false);
        ctx.stroke();
    }
    var x = g.cx + Math.cos(end) * rad, y = cy + Math.sin(end) * rad;
    _glow(ctx, x, y, 18 + 6 * GA.pulse(3), sun, 0.55);
    _disc(ctx, x, y, 6, GC.rgba(sun, 0.95));
    ctx.lineWidth = 1.4;
    ctx.strokeStyle = GC.rgba(sun, 0.70);
    for (var i = 0; i < 8; i++) {
        var ra = i * GC.PI / 4 + GA.T() * 0.25;
        _line(ctx, x + Math.cos(ra) * 8.5, y + Math.sin(ra) * 8.5, x + Math.cos(ra) * 12, y + Math.sin(ra) * 12);
    }
    // a grey day brings its clouds
    if (t < 0.4) {
        var cc = GC.rgba(_cloudCol(p.isDark), 0.16);
        _cloud(ctx, g.cx - g.r * 0.30 + GA.osc(0.4, 0, 8), g.baseY - g.r * 0.48, g.r * 0.56, cc);
        _cloud(ctx, g.cx + g.r * 0.34 + GA.osc(0.35, 2, 8), g.baseY - g.r * 0.30, g.r * 0.46, cc);
    }
    _fillWave(ctx, g, g.baseY - 8, 1.2, 0.04, 2.0, GC.rgba(p.text, 0.08));
}

// ── Freezing level: mountains, the 0 °C line at its height, snow above and rain below ──
function _mountains(ctx, g) {
    ctx.beginPath();
    ctx.moveTo(g.cx - g.r, g.baseY + 4);
    ctx.lineTo(g.cx - g.r * 0.62, g.baseY - g.r * 0.36);
    ctx.lineTo(g.cx - g.r * 0.36, g.baseY - g.r * 0.18);
    ctx.lineTo(g.cx + g.r * 0.10, g.baseY - g.r * 0.62);
    ctx.lineTo(g.cx + g.r * 0.46, g.baseY - g.r * 0.24);
    ctx.lineTo(g.cx + g.r * 0.68, g.baseY - g.r * 0.40);
    ctx.lineTo(g.cx + g.r, g.baseY + 4);
    ctx.closePath();
}

function freezing(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.09);
    var level = g.baseY - g.r * (0.08 + 0.62 * GC.clamp01(t));
    var rock = p.isDark ? "#9fb6d4" : "#4a6283";
    var snow = p.isDark ? "#ffffff" : "#5a8fc8";
    _mountains(ctx, g);
    ctx.fillStyle = GC.rgba(rock, 0.18);
    ctx.fill();
    ctx.save();                 // white tops: the part of the mountains above the line
    _mountains(ctx, g);
    ctx.clip();
    ctx.fillStyle = GC.rgba(snow, p.isDark ? 0.34 : 0.40);
    ctx.fillRect(g.cx - g.r, g.baseY - g.r, 2 * g.r, level - (g.baseY - g.r));
    ctx.restore();

    ctx.lineCap = "round";
    ctx.lineWidth = 1.6;
    ctx.strokeStyle = GC.rgba(col, 0.55);
    var shift = GA.wrap(GA.T() * 5, 12);
    for (var x = g.cx - g.r + shift - 12; x < g.cx + g.r; x += 12)
        _line(ctx, x, level, x + 6, level);

    var rng = GC.makeRng(61);
    var top = g.baseY - g.r;
    var above = level - top;
    var i;
    ctx.lineWidth = 1;
    ctx.strokeStyle = GC.rgba(snow, 0.60);
    for (i = 0; i < 14; i++) {
        var fx = g.cx - g.r * 0.85 + rng() * g.r * 1.7 + GA.osc(1.1, i, 3);
        var fy = top + GA.wrap(rng() * above + GA.T() * (8 + (i % 4) * 3), above);
        GC.snowflakePath(ctx, fx, fy, 2.4 + rng() * 2);
        ctx.stroke();
    }
    var below = g.baseY - level;
    if (below > 14) {
        ctx.lineWidth = 1.4;
        ctx.strokeStyle = GC.rgba(_water(p.isDark), 0.45);
        for (i = 0; i < 12; i++) {
            var rx = g.cx - g.r * 0.85 + rng() * g.r * 1.7;
            var ry = level + 3 + GA.wrap(rng() * below + GA.T() * 38, below - 10);
            _line(ctx, rx, ry, rx - 1.5, ry + 5);
        }
    }
}

// ── Rain coming / not coming: the Next Rain card ──
function fairday(ctx, g, p, t, col) {
    _tint(ctx, g, _sunCol(p.isDark), 0.10);
    var sx = g.cx + g.r * 0.54, sy = g.baseY - g.r * 0.46;
    var sun = _sunCol(p.isDark);
    _glow(ctx, sx, sy, g.r * (0.22 + 0.04 * GA.pulse(5)), sun, 0.40);
    _disc(ctx, sx, sy, g.r * 0.08, GC.rgba(sun, 0.65));
    ctx.lineCap = "round";
    ctx.lineWidth = 1.4;
    ctx.strokeStyle = GC.rgba(sun, 0.40);
    for (var i = 0; i < 8; i++) {
        var a = i * GC.PI / 4 + GA.T() * 0.15;
        var r0 = g.r * 0.11, r1 = g.r * (0.145 + 0.012 * GA.pulse(3, i));
        _line(ctx, sx + Math.cos(a) * r0, sy + Math.sin(a) * r0, sx + Math.cos(a) * r1, sy + Math.sin(a) * r1);
    }
    var cc = _cloudCol(p.isDark);
    var span = g.r * 2.6;
    _cloud(ctx, g.cx - g.r * 1.3 + GA.wrap(g.r * 0.8 + GA.T() * 5, span), g.baseY - g.r * 0.60, g.r * 0.40, GC.rgba(cc, 0.14));
    _cloud(ctx, g.cx - g.r * 1.3 + GA.wrap(g.r * 2.1 + GA.T() * 7, span), g.baseY - g.r * 0.34, g.r * 0.28, GC.rgba(cc, 0.11));
}

// ── Best time outside: hills, the sky of the window, somebody walking / running / cycling ──
function _person(ctx, x, y, running, css) {
    var w = running ? 9 : 5;
    var sw = GA.isEnabled() ? Math.sin(GA.T() * w) : 0.6;
    var lean = running ? 3 : 0.5;
    var hip = y - 9, neck = y - 17;
    ctx.strokeStyle = css;
    ctx.lineCap = "round";
    ctx.lineWidth = 2;
    _line(ctx, x, hip, x + lean, neck);
    _line(ctx, x, hip, x + sw * 5, y);
    _line(ctx, x, hip, x - sw * 5, y);
    _line(ctx, x + lean * 0.8, neck + 2, x + lean - sw * 5, neck + (running ? 6 : 8));
    _line(ctx, x + lean * 0.8, neck + 2, x + lean + sw * 5, neck + (running ? 6 : 8));
    _disc(ctx, x + lean * 1.3, neck - 4, 3.2, css);
}

function _cyclist(ctx, x, y, css) {
    var rw = 6.5;
    ctx.strokeStyle = css;
    ctx.lineCap = "round";
    ctx.lineWidth = 1.5;
    var back = x - 10, front = x + 10, hub = y - rw;
    [back, front].forEach(function (wx) {
        ctx.beginPath();
        ctx.arc(wx, hub, rw, 0, 2 * GC.PI);
        ctx.stroke();
        var a = GA.T() * 6;
        _line(ctx, wx - Math.cos(a) * rw, hub - Math.sin(a) * rw, wx + Math.cos(a) * rw, hub + Math.sin(a) * rw);
    });
    _line(ctx, back, hub, x - 1, hub);
    _line(ctx, x - 1, hub, x - 4, hub - 9);
    _line(ctx, x - 4, hub - 9, x + 7, hub - 9);
    _line(ctx, x + 7, hub - 9, front, hub);
    _line(ctx, x - 1, hub, x + 7, hub - 9);
    // the rider
    ctx.lineWidth = 2;
    var ped = GA.isEnabled() ? Math.sin(GA.T() * 6) * 3 : 2;
    _line(ctx, x - 4, hub - 11, x + 3, hub - 17);
    _line(ctx, x + 3, hub - 17, x + 8, hub - 10);
    _line(ctx, x - 4, hub - 11, x + ped, hub - 3);
    _disc(ctx, x + 5, hub - 21, 3.2, css);
}

function outdoors(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.12);
    var rng = GC.makeRng(31);
    var i;
    if (p.wet || p.snow) {
        var cc = _cloudCol(p.isDark);
        var drift = GA.osc(0.5, 0, 5);
        _cloud(ctx, g.cx - g.r * 0.40 + drift, g.baseY - g.r * 0.60, g.r * 0.50, GC.rgba(cc, 0.20));
        _cloud(ctx, g.cx + g.r * 0.36 - drift, g.baseY - g.r * 0.66, g.r * 0.44, GC.rgba(cc, 0.16));
        if (p.wet && !p.snow)
            _rain(ctx, g, 26, g.baseY - g.r * 0.60, g.baseY - 2, GC.rgba(_water(p.isDark), 0.36), 55, 13);
        else
            for (i = 0; i < 26; i++) {
                var sx = g.cx - g.r * 0.9 + rng() * g.r * 1.8;
                var h = g.r * 0.62;
                var k = GA.wrap(rng() * h + GA.T() * (9 + 8 * rng()), h);
                _disc(ctx, sx + GA.osc(0.9, i, 3), g.baseY - h + k, 1 + rng() * 1.4, GC.rgba(p.isDark ? "#ffffff" : "#6f86a6", 0.45));
            }
    } else {
        var sun = _sunCol(p.isDark);
        var ux = g.cx + g.r * 0.54, uy = g.baseY - g.r * 0.48;
        _glow(ctx, ux, uy, g.r * (0.22 + 0.04 * GA.pulse(5)), sun, 0.40);
        _disc(ctx, ux, uy, g.r * 0.075, GC.rgba(sun, 0.65));
        _cloud(ctx, g.cx - g.r * 1.3 + GA.wrap(g.r * 0.9 + GA.T() * 5, g.r * 2.6), g.baseY - g.r * 0.60, g.r * 0.34, GC.rgba(_cloudCol(p.isDark), 0.12));
    }
    var green = p.isDark ? "#4ed8a0" : "#0f8a5f";
    _fillWave(ctx, g, g.baseY - g.r * 0.17, 5, 0.028, 1.1, GC.rgba(green, 0.13));
    _fillWave(ctx, g, g.baseY - 9, 3, 0.045, 3.6, GC.rgba(green, 0.20));
    // there and back on the left, clear of the text in the middle
    var span = g.r * 0.34;
    var k2 = GA.wrap(GA.T() * (p.activity === "walk" ? 6 : 14), 2 * span);
    var px = g.cx - g.r * 0.82 + (k2 < span ? k2 : 2 * span - k2);
    var ink = GC.rgba(col, 0.75);
    ctx.save();
    if (k2 >= span && GA.isEnabled()) {
        ctx.translate(px * 2, 0);
        ctx.scale(-1, 1);
    }
    if (p.activity === "cycle")
        _cyclist(ctx, px, g.baseY - 8, ink);
    else
        _person(ctx, px, g.baseY - 8, p.activity === "run", ink);
    ctx.restore();
}

// ── Compared with yesterday: warm light or falling frost, by how far it moved ──
function compare(ctx, g, p, t, col) {
    _tint(ctx, g, col, 0.13);
    var diff = GC.isNum(p.v) ? p.v : 0;
    var rng = GC.makeRng(53);
    var i;
    if (diff <= -1.5) {
        var n = Math.round(Math.min(18, 6 - diff * 1.5));
        ctx.lineWidth = 1;
        for (i = 0; i < n; i++) {
            var x = g.cx - g.r * 0.88 + rng() * g.r * 1.76;
            var h = g.r * 0.80;
            var k = GA.wrap(rng() * h + GA.T() * (8 + 10 * rng()), h);
            ctx.strokeStyle = GC.rgba(col, 0.45);
            ctx.beginPath();
            GC.snowflakePath(ctx, x + GA.osc(0.8, i, 4), g.baseY - h + k, 2.5 + rng() * 2);
            ctx.stroke();
        }
    } else if (diff >= 1.5) {
        var sx = g.cx + g.r * 0.54, sy = g.baseY - g.r * 0.46;
        _glow(ctx, sx, sy, g.r * (0.26 + 0.05 * GA.pulse(4)), col, 0.45);
        _disc(ctx, sx, sy, g.r * 0.08, GC.rgba(col, 0.65));
        // heat rising
        ctx.lineWidth = 1.4;
        for (i = 0; i < 6; i++) {
            var bx = g.cx - g.r * 0.78 + rng() * g.r * 0.75;
            var up = GA.wrap(rng() * g.r * 0.5 + GA.T() * 12, g.r * 0.5);
            ctx.strokeStyle = GC.rgba(col, 0.40 * (1 - up / (g.r * 0.5)));
            ctx.beginPath();
            GC.wavePath(ctx, bx - 9, bx + 9, g.baseY - 8 - up, 2, 0.35, GA.T() * 2 + i, false);
            ctx.stroke();
        }
    } else {
        var cc = _cloudCol(p.isDark);
        var span = g.r * 2.6;
        _cloud(ctx, g.cx - g.r * 1.3 + GA.wrap(g.r * 0.7 + GA.T() * 5, span), g.baseY - g.r * 0.60, g.r * 0.40, GC.rgba(cc, 0.14));
        _cloud(ctx, g.cx - g.r * 1.3 + GA.wrap(g.r * 2.0 + GA.T() * 7, span), g.baseY - g.r * 0.40, g.r * 0.30, GC.rgba(cc, 0.11));
    }
    _fillWave(ctx, g, g.baseY - 7, 2.2, 0.05, GA.T() * 0.7, GC.rgba(col, 0.14));
}

// page key (details/DetailPages.qml) -> scene
var _SCENES = {
    vpd: vpd, soil: soil, cloud: cloud, chance: chance, cape: cape, hours: hours,
    et0: et0, solar: solar, sunshine: sunshine, freezing: freezing,
    fairday: fairday, outdoors: outdoors, compare: compare
};

/** Draws the scene of a page, clipped to the dial; nothing for a page without one. */
function draw(ctx, g, key, p, t, col) {
    var fn = _SCENES[key];
    if (!fn)
        return;
    GC.clipDisc(ctx, g, 6);
    fn(ctx, g, p, GC.isNum(t) ? GC.clamp01(t) : 0, col);
    ctx.restore();
}
