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

/*
 * The SQL of the widget's database. Every function takes the transaction `tx`
 * that QtQuick.LocalStorage hands out (SettingsDb.qml) and nothing else, so this
 * file holds no state and can be tested without Qt.
 *
 * Tables:
 *   meta       schema version, `share` (settings shared by all widgets: "1" or "0"),
 *              `shared_seeded` ("1" once the shared profile was first filled)
 *   instances  one row per widget that was ever started: uid, Plasma's applet id,
 *              when it was created and last seen, the widget version, a label (its
 *              location), where it is (place), what moved over from 1.9.2
 *   settings   (uid, key) -> text. `kind` is setting, place, state or cache (schema.js).
 *              uid is a widget's own uid, or SHARED: the profile that all widgets
 *              use for their settings and cache while sharing is on. The state
 *              (popup size, open cards, ...) is always the widget's own.
 *
 * Values are text; schema.js knows each key's type and converts. A key that has
 * its default value has no row (like Plasma's own configuration).
 */

var SCHEMA_VERSION = 4;

// The uid of the settings that all widgets share (never the uid of a widget)
var SHARED = "shared";

// What a shared profile holds; the rest (place, state, cache) is each widget's own
var PROFILE_KINDS = ["setting"];

function createSchema(tx) {
    tx.executeSql("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)");
    tx.executeSql("CREATE TABLE IF NOT EXISTS instances (" +
                  "uid TEXT PRIMARY KEY, applet_id INTEGER NOT NULL DEFAULT 0, " +
                  "created INTEGER NOT NULL, last_seen INTEGER NOT NULL, " +
                  "version TEXT NOT NULL DEFAULT '', label TEXT NOT NULL DEFAULT '', " +
                  "place TEXT NOT NULL DEFAULT '', migrated INTEGER NOT NULL DEFAULT 0, " +
                  "migrated_at INTEGER NOT NULL DEFAULT 0)");
    tx.executeSql("CREATE TABLE IF NOT EXISTS settings (" +
                  "uid TEXT NOT NULL, key TEXT NOT NULL, kind TEXT NOT NULL, " +
                  "value TEXT NOT NULL, updated INTEGER NOT NULL, PRIMARY KEY (uid, key))");
    tx.executeSql("CREATE INDEX IF NOT EXISTS settings_by_kind ON settings (uid, kind)");
    var have = schemaVersion(tx);
    if (have === 0) {
        tx.executeSql("INSERT INTO meta (key, value) VALUES ('schema', ?)", [String(SCHEMA_VERSION)]);
        return;
    }
    if (have < 2) {
        // 2: where a widget is, what moved over from 1.9.2. A database that is
        // new has the columns already, so look first.
        var cols = {};
        var info = tx.executeSql("PRAGMA table_info(instances)");
        for (var i = 0; i < info.rows.length; ++i)
            cols[info.rows.item(i).name] = true;
        if (!cols.place)
            tx.executeSql("ALTER TABLE instances ADD COLUMN place TEXT NOT NULL DEFAULT ''");
        if (!cols.migrated)
            tx.executeSql("ALTER TABLE instances ADD COLUMN migrated INTEGER NOT NULL DEFAULT 0");
        if (!cols.migrated_at)
            tx.executeSql("ALTER TABLE instances ADD COLUMN migrated_at INTEGER NOT NULL DEFAULT 0");
    }
    if (have > 0 && have < 3) {
        // 3 (a short step in testing builds): nothing to do any more, 4 covers it
    }
    if (have > 0 && have < 4) {
        // 4: the place a widget shows, its cache and the notifications it sent are the
        // widget's own (they were shared). Every widget keeps the place that was
        // shared, the shared copies of the rest are dropped (fetched again).
        var place = ["autoDetectLocation", "locationName", "latitude", "longitude", "altitude", "timezone", "countryCode", "activeLocation"];
        var own = ["weatherCache", "hourlyCache", "pastHoursCache", "pressureHistoryCache", "aemetMuniId", "aemetMuniKey",
                   "notificationUvLastDate", "notificationUvLastValue", "notificationSpaceWeatherLastDate", "notificationSpaceWeatherLastKp",
                   "notificationSentKeys", "alertNotificationState",
                   "simplePanelIsVertical", "simplePanelDim", "simplePanelLargeDim", "simpleIconAutoSz", "simpleFontAutoSz", "radarZoom"];
        tx.executeSql("INSERT OR REPLACE INTO settings (uid, key, kind, value, updated) " +
                      "SELECT i.uid, s.key, 'place', s.value, s.updated FROM instances i, settings s " +
                      "WHERE s.uid = ? AND s.key IN (" + _marks(place.length) + ")", [SHARED].concat(place));
        tx.executeSql("DELETE FROM settings WHERE uid = ? AND key IN (" + _marks(place.length + own.length) + ")", [SHARED].concat(place, own));
        tx.executeSql("UPDATE settings SET kind = 'place' WHERE uid <> ? AND key IN (" + _marks(place.length) + ")", [SHARED].concat(place));
        tx.executeSql("DELETE FROM settings WHERE kind = 'sync'");
    }
    if (have > 0 && have < SCHEMA_VERSION)
        tx.executeSql("UPDATE meta SET value = ? WHERE key = 'schema'", [String(SCHEMA_VERSION)]);
}

function _marks(n) {
    var out = [];
    for (var i = 0; i < n; ++i)
        out.push("?");
    return out.join(",");
}

function getMeta(tx, key, fallback) {
    var rs = tx.executeSql("SELECT value FROM meta WHERE key = ?", [key]);
    return rs.rows.length === 0 ? fallback : rs.rows.item(0).value;
}

function setMeta(tx, key, value) {
    tx.executeSql("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", [key, String(value)]);
}

// The schema number the database was made with (0 when there is none yet)
function schemaVersion(tx) {
    var rs = tx.executeSql("SELECT value FROM meta WHERE key = 'schema'");
    return rs.rows.length === 0 ? 0 : parseInt(rs.rows.item(0).value, 10) || 0;
}

function _instance(row) {
    return {
        uid: row.uid,
        appletId: row.applet_id,
        created: row.created,
        lastSeen: row.last_seen,
        version: row.version,
        label: row.label,
        place: row.place || "",
        migrated: row.migrated || 0,
        migratedAt: row.migrated_at || 0
    };
}

function getInstance(tx, uid) {
    var rs = tx.executeSql("SELECT * FROM instances WHERE uid = ?", [uid]);
    return rs.rows.length === 0 ? null : _instance(rs.rows.item(0));
}

// Add the widget, or update when it was seen again. `migrated` is how many settings
// of an older version were moved in just now (0: nothing, the earlier figure stays).
function saveInstance(tx, uid, appletId, version, label, now, migrated) {
    var rs = tx.executeSql("SELECT created FROM instances WHERE uid = ?", [uid]);
    var moved = migrated > 0;
    if (rs.rows.length === 0) {
        tx.executeSql("INSERT INTO instances (uid, applet_id, created, last_seen, version, label, migrated, migrated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                      [uid, appletId, now, now, version, label || "", moved ? migrated : 0, moved ? now : 0]);
    } else {
        tx.executeSql("UPDATE instances SET applet_id = ?, last_seen = ?, version = ?, label = ? WHERE uid = ?",
                      [appletId, now, version, label || "", uid]);
        if (moved)
            tx.executeSql("UPDATE instances SET migrated = ?, migrated_at = ? WHERE uid = ?", [migrated, now, uid]);
    }
}

// Where the widget is: desktop, panel-horizontal, panel-vertical, tray
function setPlace(tx, uid, place) {
    tx.executeSql("UPDATE instances SET place = ? WHERE uid = ?", [place || "", uid]);
}

// The location name shown for the widget in the list of widgets
function setLabel(tx, uid, label) {
    tx.executeSql("UPDATE instances SET label = ? WHERE uid = ?", [label || "", uid]);
}

function listInstances(tx) {
    var out = [];
    var rs = tx.executeSql("SELECT i.*, " +
                           "(SELECT COUNT(*) FROM settings s WHERE s.uid = i.uid) AS rows_count, " +
                           "(SELECT COUNT(*) FROM settings s WHERE s.uid = i.uid AND s.kind = 'setting') AS setting_rows " +
                           "FROM instances i ORDER BY i.last_seen DESC");
    for (var i = 0; i < rs.rows.length; ++i) {
        var inst = _instance(rs.rows.item(i));
        inst.rows = rs.rows.item(i).rows_count;
        inst.settingRows = rs.rows.item(i).setting_rows;
        out.push(inst);
    }
    return out;
}

function _kindClause(kinds) {
    if (!kinds || kinds.length === 0)
        return { sql: "", args: [] };
    var marks = [];
    for (var i = 0; i < kinds.length; ++i)
        marks.push("?");
    return { sql: " AND kind IN (" + marks.join(", ") + ")", args: kinds.slice() };
}

// {key: text} of one widget, limited to the kinds given (all when none)
function loadSettings(tx, uid, kinds) {
    var k = _kindClause(kinds);
    var rs = tx.executeSql("SELECT key, value FROM settings WHERE uid = ?" + k.sql, [uid].concat(k.args));
    var out = {};
    for (var i = 0; i < rs.rows.length; ++i)
        out[rs.rows.item(i).key] = rs.rows.item(i).value;
    return out;
}

// rows: [{key, kind, text}]; text null removes the row (the value is the default again)
function saveSettings(tx, uid, rows, now) {
    for (var i = 0; i < rows.length; ++i) {
        var r = rows[i];
        if (r.text === null || r.text === undefined)
            tx.executeSql("DELETE FROM settings WHERE uid = ? AND key = ?", [uid, r.key]);
        else
            tx.executeSql("INSERT OR REPLACE INTO settings (uid, key, kind, value, updated) VALUES (?, ?, ?, ?, ?)",
                          [uid, r.key, r.kind, r.text, now]);
    }
}

// Remove every row of the kinds given (all when none); returns how many there were
function deleteSettings(tx, uid, kinds) {
    var k = _kindClause(kinds);
    var rs = tx.executeSql("DELETE FROM settings WHERE uid = ?" + k.sql, [uid].concat(k.args));
    return rs.rowsAffected;
}

function countSettings(tx, uid, kinds) {
    var k = _kindClause(kinds);
    var rs = tx.executeSql("SELECT COUNT(*) AS n FROM settings WHERE uid = ?" + k.sql, [uid].concat(k.args));
    return rs.rows.item(0).n;
}

// A copy of one widget's rows under another uid (a cloned widget starts as the original)
function copyInstance(tx, fromUid, toUid, now) {
    tx.executeSql("INSERT OR REPLACE INTO settings (uid, key, kind, value, updated) " +
                  "SELECT ?, key, kind, value, ? FROM settings WHERE uid = ?", [toUid, now, fromUid]);
}

// The widget and all its rows
function deleteInstance(tx, uid) {
    tx.executeSql("DELETE FROM settings WHERE uid = ?", [uid]);
    tx.executeSql("DELETE FROM instances WHERE uid = ?", [uid]);
}

// Widgets not started for `days` days, except `exceptUid`; returns their uids
function staleInstances(tx, days, exceptUid, now) {
    var limit = now - days * 86400;
    var rs = tx.executeSql("SELECT uid FROM instances WHERE last_seen < ? AND uid <> ?", [limit, exceptUid || ""]);
    var out = [];
    for (var i = 0; i < rs.rows.length; ++i)
        out.push(rs.rows.item(i).uid);
    return out;
}

// ── The shared profile ──────────────────────────────────────────────────

function isShared(tx) {
    return getMeta(tx, "share", "1") !== "0";
}

function setShared(tx, on) {
    setMeta(tx, "share", on ? "1" : "0");
}

// A copy of the rows of the given kinds under another uid (existing rows of the
// target with the same key are replaced)
function copyKinds(tx, fromUid, toUid, kinds, now) {
    var k = _kindClause(kinds);
    tx.executeSql("INSERT OR REPLACE INTO settings (uid, key, kind, value, updated) " +
                  "SELECT ?, key, kind, value, ? FROM settings WHERE uid = ?" + k.sql,
                  [toUid, now, fromUid].concat(k.args));
}

// The widget that has the most settings of its own; `preferUid` wins a tie
function bestInstance(tx, preferUid) {
    var rs = tx.executeSql("SELECT uid, COUNT(*) AS n FROM settings WHERE kind = 'setting' AND uid <> ? GROUP BY uid", [SHARED]);
    var best = "";
    var bestN = 0;
    for (var i = 0; i < rs.rows.length; ++i) {
        var uid = rs.rows.item(i).uid;
        var n = rs.rows.item(i).n;
        if (n > bestN || (n === bestN && uid === preferUid)) {
            best = uid;
            bestN = n;
        }
    }
    return best;
}

// Which uid holds the settings and cache of the widget `uid`: SHARED while the
// settings are shared, else its own. Makes the profile when it is needed:
//  - the first time the settings are shared, the shared profile is a copy of the
//    widget that has the most settings (the one the user set up);
//  - a widget that has none of its own and stops sharing starts as a copy of the
//    shared profile.
function resolveProfile(tx, uid, now) {
    if (isShared(tx)) {
        if (getMeta(tx, "shared_seeded", "") !== "1") {
            var best = bestInstance(tx, uid);
            if (best !== "")
                copyKinds(tx, best, SHARED, PROFILE_KINDS, now);
            setMeta(tx, "shared_seeded", "1");
        }
        return SHARED;
    }
    if (countSettings(tx, uid, ["setting"]) === 0 && countSettings(tx, SHARED, ["setting"]) > 0)
        copyKinds(tx, SHARED, uid, PROFILE_KINDS, now);
    return uid;
}

// {key: text} of a widget as the widget uses it: settings and cache from the
// profile, state from its own uid. `kinds` limits what is read (all when none).
function loadProfile(tx, uid, profileUid, kinds) {
    var out = {};
    var want = kinds && kinds.length > 0 ? kinds : ["setting", "place", "state", "cache"];
    var fromProfile = [];
    var fromOwn = [];
    for (var i = 0; i < want.length; ++i) {
        if (want[i] !== "setting" || profileUid === uid)
            fromOwn.push(want[i]);
        else
            fromProfile.push(want[i]);
    }
    var a = fromProfile.length > 0 ? loadSettings(tx, profileUid, fromProfile) : {};
    var b = fromOwn.length > 0 ? loadSettings(tx, uid, fromOwn) : {};
    var key;
    for (key in a)
        out[key] = a[key];
    for (key in b)
        out[key] = b[key];
    return out;
}

// Make another widget's settings the shared ones
function adoptSettings(tx, fromUid, now) {
    tx.executeSql("DELETE FROM settings WHERE uid = ? AND kind = 'setting'", [SHARED]);
    copyKinds(tx, fromUid, SHARED, ["setting"], now);
}

// A widget that has no place of its own yet (a new one) starts with the place of the
// widget that has the most: a copy, done once (`placed_<uid>`), so that resetting the
// place later does not bring a place back
function seedPlace(tx, uid, now) {
    if (getMeta(tx, "placed_" + uid, "") === "1")
        return;
    setMeta(tx, "placed_" + uid, "1");
    if (countSettings(tx, uid, ["place"]) > 0)
        return;
    var rs = tx.executeSql("SELECT s.uid AS uid, COUNT(*) AS n, i.last_seen AS seen FROM settings s JOIN instances i ON i.uid = s.uid " +
                           "WHERE s.kind = 'place' AND s.uid <> ? GROUP BY s.uid ORDER BY n DESC, seen DESC LIMIT 1", [uid]);
    if (rs.rows.length > 0)
        copyKinds(tx, rs.rows.item(0).uid, uid, ["place"], now);
}

// Forget the widgets not started for `days` days (removed widgets leave their data)
function pruneStale(tx, days, exceptUid, now) {
    var stale = staleInstances(tx, days, exceptUid, now);
    for (var i = 0; i < stale.length; ++i) {
        deleteInstance(tx, stale[i]);
        tx.executeSql("DELETE FROM meta WHERE key = ?", ["placed_" + stale[i]]);
    }
    return stale.length;
}
