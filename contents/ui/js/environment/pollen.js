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
 * pollen.js - pollen types and how much of each is a lot
 *
 * Every reading is rated on one 0-12 scale:
 *   0-2.4   Low       Minimal to no risk
 *   2.5-4.8 Moderate  Mild symptoms in highly sensitive individuals
 *   4.9-7.2 High      Most allergy sufferers will experience discomfort
 *   7.3-12  Very High Serious risk; avoid outdoor activities
 *
 * A grain count (grains/m³) is not on that scale: a few grains of ragweed matter as much as
 * dozens of birch grains, so indexFor() places the count using the thresholds of its own type.
 * Providers that only send a level (Weatherbit, Tomorrow.io) are placed by providers/environment.js.
 *
 * Note: pollen type display names are i18n'd in QML (not here) because
 * .pragma library JS cannot call i18n().
 */

.pragma library

// No-op marker so xgettext can extract these strings (translated at runtime in QML).
function I18N_NOOP(s) { return s; }

// ─── Band definitions ─────────────────────────────────────────────────────────

var BANDS = [
    { maxExclusive: 2.5,  label: I18N_NOOP("Low"),       color: "#4CAF50", textColor: "#1B5E20", description: I18N_NOOP("Minimal to no risk.") },
    { maxExclusive: 4.9,  label: I18N_NOOP("Moderate"),  color: "#FFEB3B", textColor: "#5D4800", description: I18N_NOOP("Mild symptoms in highly sensitive individuals.") },
    { maxExclusive: 7.3,  label: I18N_NOOP("High"),      color: "#FF9800", textColor: "#7A3500", description: I18N_NOOP("Most allergy sufferers will experience discomfort.") },
    { maxExclusive: 99,   label: I18N_NOOP("Very High"), color: "#F44336", textColor: "#7F0000", description: I18N_NOOP("Serious risk; avoid outdoor activities.") }
];

// Every pollen type a provider can send. "tree" and "weed" are the providers that group them.
var NAMES = {
    alder: I18N_NOOP("Alder"),
    birch: I18N_NOOP("Birch"),
    grass: I18N_NOOP("Grass"),
    mugwort: I18N_NOOP("Mugwort"),
    olive: I18N_NOOP("Olive"),
    ragweed: I18N_NOOP("Ragweed"),
    hazel: I18N_NOOP("Hazel"),
    oak: I18N_NOOP("Oak"),
    tree: I18N_NOOP("Tree"),
    weed: I18N_NOOP("Weed")
};

// ─── Grain counts ─────────────────────────────────────────────────────────────
// [Moderate from, High from, Very High from] in grains/m³.
// MeteoSwiss, "Threshold values for pollen load classes of allergenic pollen types" (daily means).
// Olive is not in that table: Spanish Aerobiology Network (Galán et al. 2007), which has no
// Very High class (0 here).
var THRESHOLDS = {
    hazel: [11, 70, 250],
    alder: [11, 70, 250],
    birch: [11, 70, 300],
    oak: [50, 130, 400],
    grass: [20, 50, 150],
    mugwort: [6, 15, 50],
    ragweed: [6, 11, 40],
    olive: [51, 201, 0]
};

// ─── Public API ───────────────────────────────────────────────────────────────

/** Position (0-12) of a grain count of this type; NaN without a count or thresholds. */
function indexFor(key, grains) {
    var t = THRESHOLDS[key];
    if (!t || grains === null || grains === undefined || isNaN(grains))
        return NaN;
    var g = Math.max(0, grains);
    if (g <= t[0])
        return g / t[0] * 2.5;
    if (g <= t[1])
        return 2.5 + (g - t[0]) / (t[1] - t[0]) * 2.4;
    if (!t[2])
        return Math.min(7.2, 4.9 + (g - t[1]) / t[1] * 2.3);     // stays High
    if (g <= t[2])
        return 4.9 + (g - t[1]) / (t[2] - t[1]) * 2.4;
    return Math.min(12, 7.3 + (g - t[2]) / t[2] * 4.7);
}

/** One pollenData entry. `raw` is a grain count, or with isLevel a position on the 0-12 scale. */
function entry(key, raw, isLevel) {
    if (isLevel)
        return { key: key, value: raw };
    return { key: key, value: indexFor(key, raw), grains: raw };
}

/** The scale marks of a type: [{ at: position 0-12, label: grain count }]. */
function ticksFor(key) {
    var t = THRESHOLDS[key];
    if (!t)
        return [];
    var out = [{ at: 0, label: "0" }, { at: 2.5, label: String(t[0]) }, { at: 4.9, label: String(t[1]) }];
    if (t[2])
        out.push({ at: 7.3, label: String(t[2]) });
    return out;
}

var KEYS = Object.keys(NAMES);

function isKey(key) {
    return Object.prototype.hasOwnProperty.call(NAMES, key);
}

/** English name of a pollen type; wrap in i18n() before display. */
function nameFor(key) {
    return isKey(key) ? NAMES[key] : key;
}

/** The type switches in the settings that decide whether `key` is shown: the grouped and the
 *  extra tree types have no switch of their own. */
function switchesFor(key) {
    if (key === "tree" || key === "hazel" || key === "oak")
        return ["alder", "birch", "olive"];
    if (key === "weed")
        return ["mugwort", "ragweed"];
    return [key];
}

/**
 * Returns the band object for a UPI value (0-12).
 */
function bandForValue(v) {
    if (isNaN(v) || v === null || v === undefined) return BANDS[0];
    for (var i = 0; i < BANDS.length; i++) {
        if (v < BANDS[i].maxExclusive) return BANDS[i];
    }
    return BANDS[BANDS.length - 1];
}

/**
 * Returns colour hex for a UPI value.
 */
function colorForValue(v) {
    return bandForValue(v).color;
}

/**
 * Returns label string ("Low", "Moderate", etc.) for a UPI value.
 */
function labelForValue(v) {
    return bandForValue(v).label;
}

/**
 * Returns a fill percentage (0-100) for a 0-12 scale bar.
 */
function scalePercent(v) {
    return Math.min(100, Math.max(0, (v / 12) * 100));
}

/**
 * Given a pollenData array [{key, value}], returns the entry with the
 * highest value, or null if empty / all NaN.
 */
function dominant(pollenData) {
    if (!pollenData || pollenData.length === 0) return null;
    var best = null;
    for (var i = 0; i < pollenData.length; i++) {
        var p = pollenData[i];
        if (isNaN(p.value) || p.value === null) continue;
        if (!best || p.value > best.value) best = p;
    }
    return best;
}
