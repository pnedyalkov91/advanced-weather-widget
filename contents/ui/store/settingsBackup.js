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
.import "settingsGroups.js" as Groups

/*
 * The backup file: what "Backup" writes and "Restore" reads.
 *
 *   {
 *     "format": "advanced-weather-widget-backup",
 *     "formatVersion": 2,
 *     "widgetVersion": "2.0.0",
 *     "exportedAt": "2026-12-14T12:00:00.000Z",
 *     "includesApiKeys": false,
 *     "settings": {
 *       "location.place":   { "locationName": "Sofia", "latitude": 42.69, ... },
 *       "general.provider": { "weatherProvider": "openMeteo", "refreshIntervalMinutes": 30, ... },
 *       ...
 *     }
 *   }
 *
 * `settings` has one entry for each group of settings that was saved (see
 * settingsGroups.js: the groups the dialog has, such as "appearance.widget.forecast"),
 * and each lists every setting of the group with its value, the ones at their default
 * too, so the file can be read and edited by hand. It holds the settings and the place
 * of the widget it was made in, not the state and not the caches. API keys are in it
 * only when asked for.
 *
 * A restore puts the file's values of the chosen groups in; a setting of such a group
 * that the file does not have goes to its default, with one exception: API keys the
 * file does not carry stay as they are, so restoring a file made without keys does not
 * wipe them. Settings of groups that are not chosen are left as they are.
 *
 * Files of formatVersion 1 (the first test builds) are still read: their `settings` is
 * flat ({ "weatherProvider": "bbc", ... }, only what differed from the default), with an
 * optional `groups` list.
 *
 * Plain functions with no state, so the file format can be tested without Qt.
 */

var FORMAT = "advanced-weather-widget-backup";
var FORMAT_VERSION = 2;

// The settings and the place of the widget the backup is made in. The webcams' stream
// script is left out: the widget runs it, so a file from someone else must not set it.
function isBackedUp(key) {
    if (key === "librewxrStreamScript")
        return false;
    var kind = Schema.kindOf(key);
    return kind === "setting" || kind === "place";
}

/*
 * values: {key: value} of the current settings (any kinds; others are ignored)
 * options: { includeApiKeys, widgetVersion, now (a Date), groups (leaf group ids; all when missing) }
 */
function build(values, options) {
    var settings = {};
    var withKeys = options && options.includeApiKeys === true;
    var groups = options && options.groups ? _knownGroups(options.groups) : Groups.leafIds();
    for (var g = 0; g < groups.length; ++g) {
        var keys = Groups.keysOf(groups[g]);
        var entry = {};
        for (var i = 0; i < keys.length; ++i) {
            var key = keys[i];
            if (!isBackedUp(key) || !Object.prototype.hasOwnProperty.call(values, key))
                continue;
            if (Schema.isSecret(key) && !withKeys)
                continue;
            entry[key] = Schema.normalize(key, values[key]);
        }
        settings[groups[g]] = entry;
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

// The ids in `ids` that are groups, in the order the groups are shown
function _knownGroups(ids) {
    var out = [];
    var all = Groups.leafIds();
    for (var i = 0; i < all.length; ++i) {
        if (ids.indexOf(all[i]) >= 0)
            out.push(all[i]);
    }
    return out;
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
 * info: total (settings read), changed (of them, the ones that differ from their
 * default), skipped (unknown keys, state, caches), invalid (wrong type), plus
 * includesApiKeys, exportedAt, widgetVersion, locations, groups (the group ids the file
 * holds) and counts ({group id: settings in the file that differ from the default}).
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

    var all = Groups.leafIds();
    // The groups the file holds: version 2 lists them as the entries of `settings`;
    // version 1 has a flat `settings` and may list them in `groups`
    var listed = {};
    var hasGroups = false;
    var flat = [];
    for (var name in doc.settings) {
        var value = doc.settings[name];
        if (all.indexOf(name) >= 0 && value && typeof value === "object" && !Array.isArray(value)) {
            hasGroups = true;
            listed[name] = true;
            flat.push(value);
        }
    }
    var plain = {};
    for (var n in doc.settings) {
        if (!(listed[n] === true))
            plain[n] = doc.settings[n];
    }
    flat.push(plain);
    if (Array.isArray(doc.groups)) {
        hasGroups = true;
        for (var l = 0; l < doc.groups.length; ++l) {
            if (all.indexOf(doc.groups[l]) >= 0)
                listed[doc.groups[l]] = true;
        }
    }

    var settings = {};
    var info = { total: 0, changed: 0, skipped: 0, invalid: 0, includesApiKeys: false, exportedAt: String(doc.exportedAt || ""), widgetVersion: String(doc.widgetVersion || ""), locations: 0, groups: [], counts: {} };
    for (var f = 0; f < flat.length; ++f) {
        for (var key in flat[f]) {
            if (!Schema.has(key) || !isBackedUp(key)) {
                info.skipped++;
                continue;
            }
            var v = flat[f][key];
            if (!_typeOk(key, v)) {
                info.invalid++;
                continue;
            }
            settings[key] = Schema.normalize(key, v);
            info.total++;
            var group = Groups.groupOf(key);
            if (settings[key] !== Schema.defaultOf(key)) {
                info.changed++;
                info.counts[group] = (info.counts[group] || 0) + 1;
            }
            if (Schema.isSecret(key) && settings[key] !== "")
                info.includesApiKeys = true;
        }
    }
    // The groups the file holds: the ones it lists, and (a file without a list) all
    for (var g = 0; g < all.length; ++g) {
        if (!hasGroups || listed[all[g]] === true || info.counts[all[g]] > 0)
            info.groups.push(all[g]);
        if (!info.counts[all[g]])
            info.counts[all[g]] = 0;
    }
    if (info.groups.length === 0 || (info.total === 0 && !hasGroups))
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
 * setting key of the chosen groups (the file's value; else the current API key; else
 * the default). `groups`: the leaf group ids to restore, all when missing; the
 * settings of the other groups are not in the result.
 */
function resolveRestore(parsed, current, groups) {
    var out = {};
    var wanted = groups ? Groups.keysFor(groups) : null;
    for (var i = 0; i < Schema.NAMES.length; ++i) {
        var key = Schema.NAMES[i];
        if (!isBackedUp(key) || (wanted && !wanted[key]))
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
