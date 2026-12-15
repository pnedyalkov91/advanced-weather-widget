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

pragma Singleton

import QtQuick
import "schema.js" as Schema
import "settingsSql.js" as Sql
import "settingsBackup.js" as Backup

// Where the widget keeps its settings and its other data (2.0.0).
//
// Before 2.0.0 every setting was an entry of Plasma's configuration, written to
// ~/.config/plasma-org.kde.plasma.desktop-appletsrc, and the code read
// Plasmoid.configuration.<key>. Now it reads  Cfg.of(Plasmoid.id).<key>  instead:
// the same names, the same change signals, but backed by a SQLite database.
//
// One Cfg per QML engine, many widgets per engine (two weather widgets share it),
// so everything here is kept per applet id. The settings dialog runs in a second
// engine of the same process and has its own copy of this file; the two meet in the
// database and in Plasmoid.configuration.settingsRevision (see _bump / reload).
//
// Two ways to store, chosen when the widget starts and published in
// Plasmoid.configuration.storageMode so that the dialog does the same:
//   "database"  SQLite through QtQuick.LocalStorage (SettingsDb.qml)
//   "config"    the Plasma configuration, exactly as 1.9.2 did. Used when the
//               database cannot be opened, so a missing QtQuick.LocalStorage
//               package never takes the widget down.
//
// Moving from 1.9.2: main.xml still declares every old entry. On its first start
// the widget copies the values it finds there to the database, checks that they
// are in, and only then sets the entries back to their default, which takes them
// out of appletsrc. Nothing is deleted before it has been verified.
QtObject {
    id: reg

    // The version written into the database (shown for a widget in the dialog).
    // Keep in step with "Version" in metadata.json.
    readonly property string widgetVersion: "2.0.0"

    // Counts attached widgets. A binding that calls of() reads it, so it is
    // evaluated again when its widget's settings arrive.
    property int version: 0

    // The stored values were replaced as a whole (restore, reset, delete): settings
    // pages show them again (SettingsBridge.restage)
    signal restaged(int id)

    // Mutable state lives in a plain object, not in properties: a binding that
    // reads a property it also writes would be a binding loop.
    readonly property var _s: ({
            stores: {},
            entries: {},
            def: null,
            db: null,
            dbTried: false,
            storeComp: null,
            n: 0
        })

    // Saves wait a moment so that several changes become one transaction. The
    // dialog's wait is short: the widget is waiting for it.
    readonly property Timer _slowTimer: Timer {
        interval: 300
        onTriggered: reg._flushDue("widget")
    }
    readonly property Timer _fastTimer: Timer {
        interval: 15
        onTriggered: reg._flushDue("dialog")
    }

    // ── What the code reads ────────────────────────────────────────────

    // The settings of the widget with this applet id. Before the widget has called
    // attach() this is a store holding the defaults; the caller's binding is
    // evaluated again once the real one exists.
    function of(id) {
        var v = version; // dependency
        return _s.stores[id] || _defaultStore();
    }

    function attached(id) {
        return _s.entries[id] !== undefined;
    }

    // "database" or "config" ("" before attach)
    function mode(id) {
        var e = _s.entries[id];
        return e ? e.mode : "";
    }

    // ── Starting ───────────────────────────────────────────────────────

    // Load the settings of a widget. role is "widget" (main.qml: moves the old
    // settings over, owns the uid) or "dialog" (a settings page: follows the
    // storage the widget chose). Safe to call again; returns the same store.
    function attach(id, config, role) {
        var existing = _s.entries[id];
        if (existing)
            return existing.store;
        var store = _newStore();
        var e = {
            id: id,
            config: config,
            role: role,
            store: store,
            mode: "config",
            uid: "",
            pending: {},
            failures: 0,
            needBump: false
        };
        _s.entries[id] = e;
        store.persistRequested.connect(function (key, value) {
            reg._queue(e, key, value);
        });
        store.flushRequested.connect(function () {
            reg.flush(id);
        });
        if (role === "widget")
            _startWidget(e);
        else
            _startDialog(e);
        store._attached = true;
        _s.stores[id] = store;
        _s.n = _s.n + 1;
        version = _s.n; // write only
        return store;
    }

    // Save what is waiting for this widget (also when it is being closed)
    function flush(id) {
        var e = _s.entries[id];
        if (e)
            _flushEntry(e);
    }

    // Read the settings again: the dialog saved something. The widget's own
    // unsaved changes go first so that they are not lost.
    function reload(id) {
        var e = _s.entries[id];
        if (!e)
            return;
        _flushEntry(e);
        _load(e, false);
    }

    // For a settings page: the latest values of the dialog's store, which
    // may be older than the widget's or another page's
    function refresh(id) {
        reload(id);
    }

    // ── The database ───────────────────────────────────────────────────

    function _db() {
        if (_s.db)
            return _s.db.ready ? _s.db : null;
        if (_s.dbTried)
            return null;
        _s.dbTried = true;
        var comp = Qt.createComponent(Qt.resolvedUrl("SettingsDb.qml"));
        if (comp.status !== Component.Ready) {
            console.warn("AdvancedWeatherWidget: QtQuick.LocalStorage is not available, keeping the settings in the Plasma configuration:", comp.errorString());
            return null;
        }
        var obj = comp.createObject(reg);
        if (!obj || !obj.open())
            return null;
        _s.db = obj;
        return obj;
    }

    function databaseAvailable() {
        return _db() !== null;
    }

    function _now() {
        return Math.floor(Date.now() / 1000);
    }

    function _newUid() {
        return Date.now().toString(36) + Math.random().toString(36).substring(2, 10);
    }

    function _newStore() {
        if (!_s.storeComp)
            _s.storeComp = Qt.createComponent(Qt.resolvedUrl("SettingsStore.qml"));
        if (_s.storeComp.status !== Component.Ready)
            console.error("AdvancedWeatherWidget: SettingsStore.qml:", _s.storeComp.errorString());
        return _s.storeComp.createObject(reg);
    }

    function _defaultStore() {
        if (!_s.def)
            _s.def = _newStore();
        return _s.def;
    }

    // ── Choosing the storage ───────────────────────────────────────────

    function _startWidget(e) {
        var db = _db();
        if (db && _widgetDatabase(e, db)) {
            e.mode = "database";
            if (e.config.storageMode !== "database")
                e.config.storageMode = "database";
            return;
        }
        // No database: the settings stay where they were
        e.mode = "config";
        e.uid = "";
        if (e.config.storageMode !== "config")
            e.config.storageMode = "config";
        _load(e, true);
    }

    function _startDialog(e) {
        var uid = String(e.config.instanceUid || "");
        var db = e.config.storageMode === "database" && uid !== "" ? _db() : null;
        if (db) {
            e.mode = "database";
            e.uid = uid;
        } else {
            e.mode = "config";
        }
        _load(e, true);
    }

    // The widget's start with a database: find or make its uid, move what an older
    // version left in the configuration over, load. Returns false when anything
    // went wrong; nothing was removed from the configuration then.
    function _widgetDatabase(e, db) {
        var cfg = e.config;
        var uid = String(cfg.instanceUid || "");
        var now = _now();

        // Everything an older version (or a start that was interrupted) left in the
        // configuration: each key that is not at its default
        var legacy = [];
        var rows = [];
        for (var i = 0; i < Schema.NAMES.length; ++i) {
            var key = Schema.NAMES[i];
            var raw = cfg[key];
            if (raw === undefined)
                continue;
            var v = Schema.normalize(key, raw);
            if (v !== Schema.defaultOf(key)) {
                legacy.push(key);
                rows.push({
                    key: key,
                    kind: Schema.kindOf(key),
                    text: Schema.encode(key, v)
                });
            }
        }

        var result = db.write(function (tx) {
            var inst = uid !== "" ? Sql.getInstance(tx, uid) : null;
            var copyFrom = "";
            if (inst && inst.appletId !== 0 && inst.appletId !== e.id) {
                // Same uid, other applet: Plasma copied this widget (a cloned panel).
                // It starts as the original, then goes its own way.
                copyFrom = uid;
                uid = "";
            }
            if (uid === "") {
                uid = reg._newUid();
                if (copyFrom !== "")
                    Sql.copyInstance(tx, copyFrom, uid, now);
            }
            // A value still in the configuration is newer than the database's: it
            // was written after the last move (a downgrade and a new upgrade) or
            // the move did not finish. Where they are equal it changes nothing.
            Sql.saveSettings(tx, uid, rows, now);
            var all = Sql.loadSettings(tx, uid, null);
            Sql.saveInstance(tx, uid, e.id, reg.widgetVersion, all.locationName || "", now);
            return {
                uid: uid,
                values: all,
                cloned: copyFrom !== ""
            };
        });
        if (result === undefined)
            return false;

        // Look again, from outside the transaction, before anything is removed
        var check = db.read(function (tx) {
            return Sql.loadSettings(tx, result.uid, null);
        });
        if (check === undefined)
            return false;
        for (var j = 0; j < rows.length; ++j) {
            if (check[rows[j].key] !== rows[j].text) {
                console.warn("AdvancedWeatherWidget: the setting", rows[j].key, "did not reach the database; the old configuration stays");
                return false;
            }
        }

        e.uid = result.uid;
        e.mode = "database";
        if (cfg.instanceUid !== result.uid)
            cfg.instanceUid = result.uid;
        // The database holds everything: now the configuration can let go of it
        for (var k = 0; k < legacy.length; ++k)
            cfg[legacy[k]] = Schema.defaultOf(legacy[k]);
        if (legacy.length > 0)
            console.log("AdvancedWeatherWidget: moved " + legacy.length + " settings from the Plasma configuration to the database" + (result.cloned ? " (copy of a cloned widget)" : ""));

        _applyValues(e, check, false);
        return true;
    }

    // ── Loading ────────────────────────────────────────────────────────

    // initial: everything (caches too); otherwise the settings and the state, which
    // are what another engine can have changed
    function _load(e, initial) {
        var values = {};
        if (e.mode === "database") {
            var db = _db();
            var kinds = initial && e.role === "widget" ? null : ["setting", "state"];
            var rows = db ? db.read(function (tx) {
                return Sql.loadSettings(tx, e.uid, kinds);
            }) : undefined;
            if (rows === undefined) {
                console.warn("AdvancedWeatherWidget: cannot read the database, the settings stay as they are");
                return;
            }
            values = rows;
        } else {
            for (var i = 0; i < Schema.NAMES.length; ++i) {
                var key = Schema.NAMES[i];
                if (e.config[key] !== undefined)
                    values[key] = Schema.normalize(key, e.config[key]);
            }
        }
        _applyValues(e, values, !initial);
    }

    // text values of the database, or ready values of the configuration
    function _applyValues(e, values, resetMissing) {
        var typed = {};
        for (var key in values) {
            if (!Schema.has(key))
                continue;
            typed[key] = e.mode === "database" ? Schema.decode(key, values[key]) : values[key];
        }
        e.store.applyLoaded(typed, resetMissing);
    }

    // ── Saving ─────────────────────────────────────────────────────────

    function _queue(e, key, value) {
        if (e.mode === "config") {
            e.config[key] = value;
            if (e.role === "dialog") {
                e.needBump = true;
                _fastTimer.restart();
            }
            return;
        }
        e.pending[key] = value;
        if (e.role === "dialog")
            _fastTimer.restart();
        else if (!_slowTimer.running)
            _slowTimer.start();
    }

    function _flushDue(role) {
        for (var id in _s.entries) {
            var e = _s.entries[id];
            if (e.role === role)
                _flushEntry(e);
        }
    }

    function _flushEntry(e) {
        if (e.mode === "database") {
            var keys = Object.keys(e.pending);
            if (keys.length > 0) {
                var rows = [];
                for (var i = 0; i < keys.length; ++i) {
                    var key = keys[i];
                    var v = e.pending[key];
                    rows.push({
                        key: key,
                        kind: Schema.kindOf(key),
                        text: Schema.isDefault(key, v) ? null : Schema.encode(key, v)
                    });
                }
                var db = _db();
                var done = db ? db.write(function (tx) {
                    Sql.saveSettings(tx, e.uid, rows, reg._now());
                    return true;
                }) : undefined;
                if (done === true) {
                    e.pending = {};
                    e.failures = 0;
                    if (e.role === "dialog")
                        e.needBump = true;
                } else if (++e.failures >= 3) {
                    // The database keeps failing: go back to the configuration rather
                    // than lose what is being set
                    console.warn("AdvancedWeatherWidget: the database keeps failing, storing in the Plasma configuration from now on");
                    e.mode = "config";
                    e.config.storageMode = "config";
                    for (var p in e.pending)
                        e.config[p] = e.pending[p];
                    e.pending = {};
                    e.needBump = e.role === "dialog";
                }
            }
        }
        if (e.needBump) {
            e.needBump = false;
            _bump(e);
        }
    }

    // Tell the widget (another engine) that the database changed
    function _bump(e) {
        e.config.settingsRevision = ((Number(e.config.settingsRevision) || 0) + 1) % 1000000;
    }

    // ── The Backup, Restore and Delete page of the settings ───────────

    function _current(e, kinds) {
        var out = {};
        for (var i = 0; i < Schema.NAMES.length; ++i) {
            var key = Schema.NAMES[i];
            if (!kinds || kinds.indexOf(Schema.kindOf(key)) >= 0)
                out[key] = e.store[key];
        }
        return out;
    }

    // What the page shows about the storage
    function status(id) {
        var e = _s.entries[id];
        var info = {
            mode: e ? e.mode : "",
            databaseAvailable: databaseAvailable(),
            error: _s.db ? _s.db.error : "",
            uid: e ? e.uid : "",
            name: _s.db ? _s.db.name : "advanced-weather-widget",
            settings: 0,
            state: 0,
            cache: 0,
            others: 0
        };
        if (!e || e.mode !== "database")
            return info;
        flush(id);
        var db = _db();
        var counts = db ? db.read(function (tx) {
            return {
                settings: Sql.countSettings(tx, e.uid, ["setting"]),
                state: Sql.countSettings(tx, e.uid, ["state"]),
                cache: Sql.countSettings(tx, e.uid, ["cache"]),
                others: Math.max(0, Sql.listInstances(tx).length - 1)
            };
        }) : undefined;
        if (counts) {
            info.settings = counts.settings;
            info.state = counts.state;
            info.cache = counts.cache;
            info.others = counts.others;
        }
        return info;
    }

    // The text of a backup file (see settingsBackup.js)
    function exportSettings(id, includeApiKeys) {
        var e = _s.entries[id];
        if (!e)
            return "";
        flush(id);
        return Backup.build(_current(e, ["setting"]), {
            includeApiKeys: includeApiKeys === true,
            widgetVersion: widgetVersion,
            now: new Date()
        });
    }

    function backupFileName() {
        return Backup.fileName(new Date());
    }

    // Read a backup file's text; { ok, settings, info } or { ok: false, error }
    function parseBackup(text) {
        return Backup.parse(text);
    }

    // Put the settings of a parsed backup in. API keys the file does not carry stay.
    function restoreSettings(id, parsed) {
        var e = _s.entries[id];
        if (!e || !parsed || !parsed.ok)
            return false;
        e.store.setMany(Backup.resolveRestore(parsed.settings, _current(e, ["setting"])));
        flush(id);
        restaged(id);
        return true;
    }

    // Every setting back to its default (API keys and saved places included)
    function resetSettings(id) {
        var e = _s.entries[id];
        if (!e)
            return false;
        var values = {};
        for (var i = 0; i < Schema.NAMES.length; ++i) {
            var key = Schema.NAMES[i];
            if (Schema.kindOf(key) === "setting")
                values[key] = Schema.defaultOf(key);
        }
        e.store.setMany(values);
        flush(id);
        restaged(id);
        return true;
    }

    // Remove what the widget can fetch or work out again: the caches and the
    // remembered state (open cards, popup size, notifications already sent)
    function clearCache(id) {
        return _deleteKinds(id, ["cache", "state"]);
    }

    // Remove everything of this widget from the database; it starts again with
    // the defaults
    function deleteAll(id) {
        return _deleteKinds(id, ["setting", "state", "cache"]);
    }

    function _deleteKinds(id, kinds) {
        var e = _s.entries[id];
        if (!e)
            return false;
        e.pending = {};
        if (e.mode === "database") {
            var db = _db();
            var ok = db ? db.write(function (tx) {
                Sql.deleteSettings(tx, e.uid, kinds);
                return true;
            }) : undefined;
            if (ok !== true)
                return false;
        }
        // The store takes the defaults without writing them back
        var values = {};
        for (var i = 0; i < Schema.NAMES.length; ++i) {
            var key = Schema.NAMES[i];
            if (kinds.indexOf(Schema.kindOf(key)) >= 0) {
                values[key] = Schema.defaultOf(key);
                if (e.mode === "config")
                    e.config[key] = Schema.defaultOf(key);
            }
        }
        e.store.applyLoaded(values, false);
        _bump(e);
        restaged(id);
        return true;
    }

    // The other widgets in the database: [{uid, label, lastSeen, version, rows}]
    function otherInstances(id) {
        var e = _s.entries[id];
        if (!e || e.mode !== "database")
            return [];
        var db = _db();
        var all = db ? db.read(function (tx) {
            return Sql.listInstances(tx);
        }) : undefined;
        var out = [];
        for (var i = 0; all && i < all.length; ++i) {
            if (all[i].uid !== e.uid)
                out.push(all[i]);
        }
        return out;
    }

    // Remove one other widget's data (never this widget's own)
    function deleteInstance(id, uid) {
        var e = _s.entries[id];
        if (!e || e.mode !== "database" || uid === e.uid || uid === "")
            return false;
        var db = _db();
        return db ? db.write(function (tx) {
            Sql.deleteInstance(tx, uid);
            return true;
        }) === true : false;
    }

    // The data of widgets that were not started for `days` days; returns how many
    function pruneStale(id, days) {
        var e = _s.entries[id];
        if (!e || e.mode !== "database")
            return 0;
        var db = _db();
        var n = db ? db.write(function (tx) {
            var stale = Sql.staleInstances(tx, days, e.uid, reg._now());
            for (var i = 0; i < stale.length; ++i)
                Sql.deleteInstance(tx, stale[i]);
            return stale.length;
        }) : undefined;
        return n === undefined ? 0 : n;
    }
}
