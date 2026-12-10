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
 * moonpath.js - Moon arc geometry, progress, rise/set calculation and canvas drawing
 *
 * MOONRISE / MOONSET - delegated to suncalc.js (getMoonTimes).
 * This file retains only canvas drawing helpers and arc-progress functions.
 *
 * The moon arc mirrors the sun arc from sunpath.js:
 *   Clockwise: left (moonrise) → top (transit) → right (moonset)
 *   moonX = cx + r·cos(π(1+p))
 *   moonY = hY + r·sin(π(1+p))   sin(3π/2)=-1 → above hY ✓
 *
 * Time arithmetic uses UTC + utcOffsetMins (Qt V4 does not support Intl).
 */

.pragma library

// parseMins / nowMinsAt / minsUntilNextEvent are shared with the sun arc.
.import "sunpath.js" as Sun

// ─────────────────────────────────────────────────────────────────────────────
// Moon arc progress
// ─────────────────────────────────────────────────────────────────────────────

function moonArcProgress(riseText, setText, utcOffsetMins) {
    var rise = Sun.parseMins(riseText);
    var set  = Sun.parseMins(setText);
    if (rise < 0 || set < 0) return 0.5;
    var now = Sun.nowMinsAt(utcOffsetMins);
    var adjSet = set < rise ? set + 1440 : set;
    var adjNow = (now < rise && set < rise) ? now + 1440 : now;
    return (adjNow - rise) / (adjSet - rise);
}

function nextMoonEvent(riseText, setText, utcOffsetMins) {
    var rise = Sun.parseMins(riseText);
    var set  = Sun.parseMins(setText);
    var now  = Sun.nowMinsAt(utcOffsetMins);
    var untilRise = Sun.minsUntilNextEvent(rise, now);
    var untilSet  = Sun.minsUntilNextEvent(set, now);
    if (untilRise < 0 && untilSet < 0) return "moonrise";
    if (untilRise < 0) return "moonset";
    if (untilSet < 0) return "moonrise";
    return untilRise <= untilSet ? "moonrise" : "moonset";
}

// ─────────────────────────────────────────────────────────────────────────────
// Canvas drawing
// ─────────────────────────────────────────────────────────────────────────────

function _drawMoonCrescent(ctx, mx, my, OR, age, isDark) {
    var IR     = OR * 0.68;
    var waxing = (age < 14.77);
    var offset = OR * 0.52 * (waxing ? 1 : -1);
    ctx.save();
    ctx.beginPath();
    ctx.arc(mx, my, OR, 0, 2 * Math.PI);
    ctx.fillStyle = isDark ? "#e8d8ff" : "#9070c8";
    ctx.fill();
    ctx.globalCompositeOperation = "destination-out";
    ctx.beginPath();
    ctx.arc(mx + offset, my, IR, 0, 2 * Math.PI);
    ctx.fill();
    ctx.restore();
    ctx.save();
    var rimStart = waxing ? Math.PI * 0.35 : Math.PI * 1.35;
    var rimEnd   = waxing ? Math.PI * 1.65 : Math.PI * 2.65;
    ctx.beginPath();
    ctx.arc(mx, my, OR, rimStart, rimEnd, false);
    ctx.strokeStyle = isDark ? "rgba(240,225,255,0.70)" : "rgba(200,175,255,0.70)";
    ctx.lineWidth = 1.2;
    ctx.stroke();
    ctx.restore();
}

function _drawFullMoon(ctx, mx, my, OR, isDark) {
    ctx.beginPath();
    ctx.arc(mx, my, OR, 0, 2 * Math.PI);
    ctx.fillStyle = isDark ? "#e8d8ff" : "#9070c8";
    ctx.fill();
    ctx.beginPath();
    ctx.arc(mx, my, OR * 0.65, 0, 2 * Math.PI);
    ctx.fillStyle = isDark ? "rgba(255,248,255,0.55)" : "rgba(210,190,255,0.55)";
    ctx.fill();
    ctx.save();
    ctx.beginPath();
    ctx.arc(mx, my, OR, 0, 2 * Math.PI);
    ctx.strokeStyle = isDark ? "rgba(240,225,255,0.70)" : "rgba(200,175,255,0.70)";
    ctx.lineWidth = 1.2;
    ctx.stroke();
    ctx.restore();
}

function _drawNewMoon(ctx, mx, my, OR, isDark) {
    ctx.beginPath();
    ctx.arc(mx, my, OR, 0, 2 * Math.PI);
    ctx.fillStyle = isDark ? "rgba(60,40,90,0.75)" : "rgba(30,20,60,0.75)";
    ctx.fill();
    ctx.beginPath();
    ctx.arc(mx, my, OR, 0, 2 * Math.PI);
    ctx.strokeStyle = isDark ? "rgba(160,130,220,0.55)" : "rgba(100,75,170,0.55)";
    ctx.lineWidth = 1.2;
    ctx.stroke();
}

function _drawMoonBody(ctx, mx, my, OR, age, isDark) {
    if (age < 1.5 || age > 28.0) _drawNewMoon(ctx, mx, my, OR, isDark);
    else if (age >= 13.5 && age <= 16.0) _drawFullMoon(ctx, mx, my, OR, isDark);
    else _drawMoonCrescent(ctx, mx, my, OR, age, isDark);
}

function _drawStars(ctx, cw, ch, hY, count, isDark) {
    var seed = 137;
    function rand() {
        seed = ((seed * 1664525) + 1013904223) & 0xffffffff;
        return (seed >>> 0) / 4294967296;
    }
    ctx.save();
    for (var i = 0; i < count; i++) {
        var sx = rand() * cw, sy = rand() * (hY - 14);
        var sr = rand() * 1.1 + 0.4, sal = rand() * 0.50 + 0.20;
        ctx.beginPath();
        ctx.arc(sx, sy, sr, 0, 2 * Math.PI);
        ctx.fillStyle = isDark ? "rgba(225,215,255," + sal + ")" : "rgba(100,75,180," + sal + ")";
        ctx.fill();
    }
    ctx.restore();
}

function drawMoonArc(ctx, cw, ch, prog, isDark, glowPulse, age) {
    ctx.clearRect(0, 0, cw, ch);

    // Guard: canvas not yet laid out - nothing useful to draw
    if (cw <= 0 || ch <= 0) return;

    var padH = 28, cx = cw / 2, hY = ch - 14;
    var r = Math.min(cx - padH, hY - 12);

    // Guard: canvas too narrow/short for a valid arc radius
    if (r <= 0) return;
    var isAbove = (prog >= 0 && prog <= 1);
    var clampP  = Math.max(0, Math.min(1, prog));
    var a = Math.PI * (1 + clampP);
    var bodyX = cx + r * Math.cos(a), bodyY = hY + r * Math.sin(a);

    // Sky
    var skyGrad = ctx.createLinearGradient(cx, hY - r, cx, hY);
    skyGrad.addColorStop(0,   isDark ? "rgba(25,15,55,0.42)" : "rgba(15,8,45,0.26)");
    skyGrad.addColorStop(0.6, isDark ? "rgba(20,12,48,0.15)" : "rgba(12,6,38,0.10)");
    skyGrad.addColorStop(1,   "rgba(0,0,0,0)");
    ctx.fillStyle = skyGrad;
    ctx.beginPath(); ctx.arc(cx, hY, r, Math.PI, 2 * Math.PI, false); ctx.closePath(); ctx.fill();
    _drawStars(ctx, cw, ch, hY, 28, isDark);

    // Illumination sky glow
    if (isAbove) {
        var illum = (1 - Math.cos((age / 29.53) * 2 * Math.PI)) / 2;
        var gAlpha = illum * (isDark ? 0.08 : 0.05);
        if (gAlpha > 0.01) {
            var sg = ctx.createRadialGradient(bodyX, bodyY, 0, bodyX, bodyY, r * 0.6);
            sg.addColorStop(0,   "rgba(180,150,255," + (gAlpha * 3).toFixed(3) + ")");
            sg.addColorStop(0.4, "rgba(150,120,230," + gAlpha.toFixed(3) + ")");
            sg.addColorStop(1,   "rgba(0,0,0,0)");
            ctx.fillStyle = sg;
            ctx.beginPath(); ctx.arc(cx, hY, r, Math.PI, 2 * Math.PI, false); ctx.closePath(); ctx.fill();
        }
    }

    // Arc
    if (isAbove) {
        if (clampP < 1) {
            ctx.save(); ctx.beginPath();
            ctx.arc(cx, hY, r, Math.PI * (1 + clampP), 2 * Math.PI, false);
            ctx.strokeStyle = isDark ? "rgba(190,155,255,0.22)" : "rgba(110,70,200,0.22)";
            ctx.lineWidth = 2; ctx.setLineDash([4, 7]); ctx.stroke(); ctx.setLineDash([]); ctx.restore();
        }
        if (clampP > 0) {
            ctx.beginPath(); ctx.arc(cx, hY, r, Math.PI, Math.PI * (1 + clampP), false);
            ctx.strokeStyle = isDark ? "rgba(200,165,255,0.90)" : "rgba(120,80,215,0.90)";
            ctx.lineWidth = 2.5; ctx.stroke();
        }
    } else {
        ctx.save(); ctx.beginPath(); ctx.arc(cx, hY, r, Math.PI, 2 * Math.PI, false);
        ctx.strokeStyle = isDark ? "rgba(190,155,255,0.13)" : "rgba(110,70,200,0.13)";
        ctx.lineWidth = 1.5; ctx.setLineDash([4, 7]); ctx.stroke(); ctx.setLineDash([]); ctx.restore();
    }

    // Horizon
    ctx.beginPath(); ctx.moveTo(cx - r - 10, hY); ctx.lineTo(cx + r + 10, hY);
    ctx.strokeStyle = isDark ? "rgba(175,145,255,0.30)" : "rgba(100,65,195,0.30)";
    ctx.lineWidth = 1.5; ctx.stroke();
    [cx - r, cx + r].forEach(function(ex) {
        ctx.beginPath(); ctx.arc(ex, hY, 3.5, 0, 2 * Math.PI);
        ctx.fillStyle = isDark ? "rgba(175,145,255,0.50)" : "rgba(100,65,195,0.50)"; ctx.fill();
    });
    ctx.beginPath(); ctx.arc(cx, hY - r, 2.5, 0, 2 * Math.PI);
    ctx.fillStyle = isDark ? "rgba(200,170,255,0.28)" : "rgba(120,85,210,0.28)"; ctx.fill();

    // Glow
    var pulse = (glowPulse !== undefined) ? glowPulse : 0;
    var illumF = isAbove ? (1 - Math.cos((age / 29.53) * 2 * Math.PI)) / 2 : 0.3;
    var glowR  = 14 + illumF * 8 + pulse * 5;
    var glow = ctx.createRadialGradient(bodyX, bodyY, 0, bodyX, bodyY, glowR);
    glow.addColorStop(0,    isDark ? "rgba(220,200,255,0.80)" : "rgba(160,120,255,0.80)");
    glow.addColorStop(0.35, isDark ? "rgba(185,155,255,0.38)" : "rgba(120,80,220,0.38)");
    glow.addColorStop(0.70, isDark ? "rgba(155,120,245,0.14)" : "rgba(90,55,190,0.14)");
    glow.addColorStop(1,    "rgba(0,0,0,0)");
    ctx.fillStyle = glow; ctx.beginPath(); ctx.arc(bodyX, bodyY, glowR, 0, 2 * Math.PI); ctx.fill();

    // Moon body
    _drawMoonBody(ctx, bodyX, bodyY, 8, age, isDark);
}
