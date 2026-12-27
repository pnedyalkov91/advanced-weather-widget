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
 * scaleGauge.js - plain dial with coloured zones, for the extra pages of the Details cards
 * (CAPE, cloud cover, solar radiation, freezing level ...). Same geometry as the other gauges; the
 * background of each page is in pageScenes.js.
 */
.pragma library
.import "gaugeCommon.js" as GC
.import "gaugeAnim.js" as GA
.import "pageScenes.js" as Scenes

var _COLOURS = {
    dark:  { blue: "#5ea8ff", teal: "#4ecdc4", green: "#4ed8a0", gold: "#ffcf63", orange: "#ff8c52", red: "#ff5d6c", violet: "#c4b4ff", grey: "#a9b4c0" },
    light: { blue: "#1a6fcc", teal: "#007070", green: "#0f8a5f", gold: "#9c7400", orange: "#c04000", red: "#b3001b", violet: "#5030a0", grey: "#5d6975" }
};

function colour(name, isDark) {
    var p = isDark ? _COLOURS.dark : _COLOURS.light;
    return p[name] || p.blue;
}

/** The zone the value falls in: zones = [[upper value, colour name, band key], ...] ascending. */
function zoneAt(zones, v) {
    for (var i = 0; i < zones.length; i++)
        if (v < zones[i][0])
            return zones[i];
    return zones[zones.length - 1];
}

/** p = { v, isDark, text, min, max, zones, ticks: [{v, label}], scene: page key } */
function draw(ctx, cw, ch, p) {
    ctx.clearRect(0, 0, cw, ch);
    var g = GC.geometry(cw, ch);
    if (!g.ok) return;

    var span = p.max - p.min;
    function frac(v) { return GC.clamp01((v - p.min) / span); }
    var has = GC.isNum(p.v);
    var from = p.min;
    var bands = p.zones.map(function (z) {
        var band = { from: frac(from), to: frac(z[0]), color: colour(z[1], p.isDark) };
        from = z[0];
        return band;
    });
    var cur = has ? colour(zoneAt(p.zones, p.v)[1], p.isDark) : colour("grey", p.isDark);

    if (GA.scene())
        Scenes.draw(ctx, g, p.scene, p, has ? frac(p.v) : 0, cur);
    if (!GA.dial())
        return;

    GC.drawDial(ctx, g, {
        bands: bands,
        t: has ? frac(p.v) : NaN,
        colorAt: function (tt) { return colour(zoneAt(p.zones, p.min + tt * span)[1], p.isDark); },
        ticks: p.ticks.map(function (tk) { return { t: frac(tk.v), label: tk.label }; }),
        text: p.text
    });
    if (has)
        GC.drawDot(ctx, g, frac(p.v), cur, p.isDark);
}
