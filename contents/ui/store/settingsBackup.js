/*
 * Copyright 2026  Petar Nedyalkov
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
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

.pragma library
.import "schema.js" as Schema

/*
 * The backup file: what "Backup" writes and "Restore" reads.
 *
 *   {
 *     "format": "advanced-weather-widget-backup",
 *     "formatVersion": 1,
 *     "widgetVersion": "2.0.0",
 *     "exportedAt": "2026-12-14T12:00:00.000Z",
 *     "includesApiKeys": false,
 *     "settings": { "weatherProvider": "openMeteo", "refreshIntervalMinutes": 30, ... }
 *   }
 *
 * `settings` holds only the settings and the place of the widget it was made in (not
 * the state and not the caches) that differ from their default. A restore puts the file's settings in and sets all the other
 * settings to their default, with one exception: API keys the file does not carry
 * stay as they are, so restoring a file made without keys does not wipe them.
 *
 * Plain functions with no state, so the file format can be tested without Qt.
 */

var FORMAT = "advanced-weather-widget-backup";
var FORMAT_VERSION = 1;

// The settings and the place of the widget the backup is made in
function isBackedUp(key) {
    var kind = Schema.kindOf(key);
    return kind === "setting" || kind === "place";
}

/*
 * values: {key: value} of the current settings (any kinds; others are ignored)
 * options: { includeApiKeys, widgetVersion, now (a Date) }
 */
function build(values, options) {
    var settings = {};
    var withKeys = options && options.includeApiKeys === true;
    for (var i = 0; i < Schema.NAMES.length; ++i) {
        var key = Schema.NAMES[i];
        if (!isBackedUp(key) || !Object.prototype.hasOwnProperty.call(values, key))
            continue;
        if (Schema.isSecret(key) && !withKeys)
            continue;
        var v = Schema.normalize(key, values[key]);
        if (v !== Schema.defaultOf(key))
            settings[key] = v;
    }
    return JSON.stringify({
        format: FORMAT,
        formatVersion: FORMAT_VERSION,
        widgetVersion: (options && options.widgetVersion) || "",
        exportedAt: ((options && options.now) || new Date()).toISOString(),
        includesApiKeys: withKeys,
        settings: settings
    }, null, 2);
}

function _typeOk(key, v) {
    switch (Schema.ENTRIES[key].t) {
    case "B":
        return typeof v === "boolean";
    case "I":
    case "D":
        return typeof v === "number" && isFinite(v);
    default:
        return typeof v === "string";
    }
}

/*
 * Read a backup. Returns { ok: true, settings, info } or { ok: false, error }
 * where error is "notJson", "notBackup", "newer" or "empty".
 *
 * settings: {key: value} of the keys the file carries that are settings of this
 * version and have the right type (a value out of range is put in range).
 * info: counts for the confirmation: total, skipped (unknown keys, state, caches),
 * invalid (wrong type), plus includesApiKeys, exportedAt, widgetVersion, locations.
 */
function parse(text) {
    var doc;
    try {
        doc = JSON.parse(text);
    } catch (e) {
        return { ok: false, error: "notJson" };
    }
    if (!doc || typeof doc !== "object" || doc.format !== FORMAT || !doc.settings || typeof doc.settings !== "object" || Array.isArray(doc.settings))
        return { ok: false, error: "notBackup" };
    if (typeof doc.formatVersion !== "number" || doc.formatVersion > FORMAT_VERSION)
        return { ok: false, error: "newer" };

    var settings = {};
    var info = { total: 0, skipped: 0, invalid: 0, includesApiKeys: false, exportedAt: String(doc.exportedAt || ""), widgetVersion: String(doc.widgetVersion || ""), locations: 0 };
    for (var key in doc.settings) {
        if (!Schema.has(key) || !isBackedUp(key)) {
            info.skipped++;
            continue;
        }
        var v = doc.settings[key];
        if (!_typeOk(key, v)) {
            info.invalid++;
            continue;
        }
        settings[key] = Schema.normalize(key, v);
        info.total++;
        if (Schema.isSecret(key) && settings[key] !== "")
            info.includesApiKeys = true;
    }
    if (info.total === 0)
        return { ok: false, error: "empty" };
    try {
        var locs = JSON.parse(settings.savedLocations || "[]");
        info.locations = Array.isArray(locs) ? locs.length : 0;
    } catch (e) {}
    return { ok: true, settings: settings, info: info };
}

/*
 * The full set of settings a restore leads to: `parsed` is parse()'s `settings`,
 * `current` is {key: value} of what is set now. Returns {key: value} for every
 * setting key (the file's value; else the current API key; else the default).
 */
function resolveRestore(parsed, current) {
    var out = {};
    for (var i = 0; i < Schema.NAMES.length; ++i) {
        var key = Schema.NAMES[i];
        if (!isBackedUp(key))
            continue;
        if (Object.prototype.hasOwnProperty.call(parsed, key))
            out[key] = parsed[key];
        else if (Schema.isSecret(key) && current && Object.prototype.hasOwnProperty.call(current, key))
            out[key] = Schema.normalize(key, current[key]);
        else
            out[key] = Schema.defaultOf(key);
    }
    return out;
}

// A file name for the backup: advanced-weather-widget-2026-12-14.json
function fileName(now) {
    function two(n) {
        return n < 10 ? "0" + n : String(n);
    }
    var d = now || new Date();
    return "advanced-weather-widget-" + d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate()) + ".json";
}
