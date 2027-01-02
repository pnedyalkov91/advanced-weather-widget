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
import "settingsGroups.js" as Groups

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
// Several widgets (a panel, the tray, the desktop) share their settings: the provider,
// API keys, appearance, notification settings and the list of saved places. They are
// kept under the uid "shared" (Sql.SHARED) and every widget reads and writes them
// there. What is one widget's own is under its uid: the place it shows (so a panel
// and the desktop can show different places), its cache, and its state (popup size,
// open cards, notifications already sent). A widget that is new starts with the place
// of an existing one (Sql.seedPlace). The Backup tab has a switch that gives each
// widget its own settings again (Sql.resolveProfile).
//
// Two ways to store, published in Plasmoid.configuration.storageMode so that the
// dialog does the same:
//   "database"  SQLite through QtQuick.LocalStorage (SettingsDb.qml), the default
//   "config"    the Plasma configuration, exactly as 1.9.2 did. Used when the user
//               chooses it, and when the database cannot be opened, so a missing
//               QtQuick.LocalStorage package never takes the widget down.
// The user's choice is Plasmoid.configuration.storagePreference (one widget's own):
// the dialog writes it, the widget moves its data (switchStorage) and changes
// storageMode, and the dialog follows (followStorage).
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
            places: {},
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
    // A widget saved settings that the other widgets share: they read them again
    readonly property Timer _peerTimer: Timer {
        interval: 120
        onTriggered: reg._reloadPeers(-1)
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
            profile: "",
            place: _s.places[id] || "",
            migration: {
                count: 0,
                kept: 0,
                error: ""
            },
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
        if (e.role === "dialog")
            _followMode(e);
        _flushEntry(e);
        _load(e, false);
        if (e.role === "widget")
            _reloadPeers(id);
    }

    // ── Changing the storage (General > Backup) ───────────────────────

    // Widget: do what storagePreference asks for. Returns false when it could not
    // be done; the settings then stay where they were.
    function switchStorage(id) {
        var e = _s.entries[id];
        if (!e || e.role !== "widget")
            return false;
        var wanted = String(e.config.storagePreference || "");
        var ok = true;
        if (wanted === "config" && e.mode === "database")
            ok = _toConfig(e);
        else if (wanted === "database" && e.mode === "config")
            ok = _toDatabase(e);
        // "database" is a request, not a state: clear it. A return that failed
        // stays a choice of the configuration, unless the database had failed
        var settled = e.mode === "config" && (wanted === "config" || (!ok && e.migration.error === "")) ? "config" : "";
        if (String(e.config.storagePreference || "") !== settled)
            e.config.storagePreference = settled;
        return ok;
    }

    // Dialog: the widget changed the storage, read from the new one
    function followStorage(id) {
        var e = _s.entries[id];
        if (!e)
            return;
        reload(id);
        restaged(id);
    }

    function _followMode(e) {
        var mode = e.config.storageMode === "database" ? "database" : "config";
        if (mode === e.mode)
            return;
        if (mode === "database") {
            var uid = String(e.config.instanceUid || "");
            if (uid === "" || !_db())
                return;
            e.uid = uid;
            e.mode = "database";
            e.profile = _resolve(e) || uid;
        } else {
            // Not written yet: it goes where the settings are now
            for (var p in e.pending)
                e.config[p] = e.pending[p];
            e.mode = "config";
        }
        e.pending = {};
    }

    // Everything the widgets still have to save, before data is moved
    function _flushAll() {
        for (var id in _s.entries)
            _flushEntry(_s.entries[id]);
    }

    // Copy this widget's settings, state and cache into the Plasma configuration.
    // The database keeps its rows: other widgets use the shared ones.
    function _toConfig(e) {
        _flushAll();
        if (e.mode !== "database")
            return true; // the database failed while saving: already there
        _load(e, false);
        var i, key;
        for (i = 0; i < Schema.NAMES.length; ++i) {
            key = Schema.NAMES[i];
            if (e.config[key] !== undefined)
                e.config[key] = e.store[key];
        }
        for (i = 0; i < Schema.NAMES.length; ++i) {
            key = Schema.NAMES[i];
            if (e.config[key] === undefined || Schema.normalize(key, e.config[key]) === Schema.normalize(key, e.store[key]))
                continue;
            console.warn("AdvancedWeatherWidget: the setting", key, "did not reach the Plasma configuration; the database stays in use");
            // A half-made copy must not override the database at the next start
            for (var k = 0; k < Schema.NAMES.length; ++k) {
                if (e.config[Schema.NAMES[k]] !== undefined)
                    e.config[Schema.NAMES[k]] = Schema.defaultOf(Schema.NAMES[k]);
            }
            return false;
        }
        e.mode = "config";
        e.pending = {};
        e.migration = {
            count: 0,
            kept: 0,
            error: ""
        };
        e.config.storageMode = "config";
        return true;
    }

    // Back from the Plasma configuration: what the widget has now is what it keeps
    function _toDatabase(e) {
        var db = _db();
        if (!db)
            return false;
        _flushAll();
        if (!_widgetDatabase(e, db, true))
            return false;
        e.config.storageMode = "database";
        // The shared settings may be this widget's now
        _reloadPeers(e.id);
        return true;
    }

    // The other widgets of this engine read their settings again (the settings
    // they share changed, or sharing was switched)
    function _reloadPeers(exceptId) {
        for (var id in _s.entries) {
            var p = _s.entries[id];
            if (String(id) === String(exceptId) || p.role !== "widget" || p.mode !== "database")
                continue;
            _flushEntry(p);
            _load(p, false);
        }
    }

    // Where the widget is: "desktop", "panel-horizontal", "panel-vertical" or "tray".
    // Shown in the list of widgets in the Backup tab. May be called before attach().
    function setPlace(id, place) {
        _s.places[id] = place;
        var e = _s.entries[id];
        if (!e)
            return true;
        e.place = place;
        if (e.mode === "database" && e.uid !== "") {
            var db = _db();
            if (db)
                db.write(function (tx) {
                    Sql.setPlace(tx, e.uid, place);
                    return true;
                });
        }
        return true;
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
            _s.dbError = "QtQuick.LocalStorage is not available";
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
        var wanted = String(e.config.storagePreference || "");
        // The user's choice, and the settings are already there
        if (wanted === "config" && e.config.storageMode !== "database") {
            _useConfig(e, "");
            return;
        }
        // Asked to move back, and not done before Plasma stopped
        var returning = wanted === "database" && e.config.storageMode === "config";
        var db = _db();
        if (db && _widgetDatabase(e, db, returning)) {
            e.mode = "database";
            if (e.config.storageMode !== "database")
                e.config.storageMode = "database";
            // The same for a move to the configuration
            if (wanted === "config")
                _toConfig(e);
            else if (wanted !== "")
                e.config.storagePreference = "";
            return;
        }
        // No database: the settings stay where they were
        _useConfig(e, _s.db ? _s.db.error : (_s.dbError || "the database could not be opened"));
    }

    function _useConfig(e, error) {
        e.mode = "config";
        // The uid stays in the configuration for a later return to the database
        e.uid = "";
        e.migration = {
            count: 0,
            kept: 0,
            error: error
        };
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
            e.profile = _resolve(e);
            if (e.profile === "")
                e.profile = uid;
        } else {
            e.mode = "config";
        }
        _load(e, true);
    }

    // The widget's start with a database: find or make its uid, move what an older
    // version left in the configuration over, load. Returns false when anything
    // went wrong; nothing was removed from the configuration then.
    // returning: the user moves back from the configuration, which is then the
    // whole truth: older rows of the widget go, and its settings become the
    // shared ones while sharing is on.
    function _widgetDatabase(e, db, returning) {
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
            // A setting put back to its default in the configuration has no row
            // in `rows`: without this the old database value would come back
            if (returning)
                Sql.deleteSettings(tx, uid, ["setting", "place", "state", "cache"]);
            // A value still in the configuration is newer than the database's: it
            // was written after the last move (a downgrade and a new upgrade) or
            // the move did not finish. Where they are equal it changes nothing.
            // It goes to the widget's own record; the profile (below) decides what
            // the widget uses.
            Sql.saveSettings(tx, uid, rows, now);
            // A widget that has no place yet starts with the place of another one
            Sql.seedPlace(tx, uid, now);
            var profile;
            if (!returning) {
                profile = Sql.resolveProfile(tx, uid, now);
            } else if (Sql.isShared(tx)) {
                Sql.deleteSettings(tx, Sql.SHARED, Sql.PROFILE_KINDS);
                Sql.copyKinds(tx, uid, Sql.SHARED, Sql.PROFILE_KINDS, now);
                Sql.setMeta(tx, "shared_seeded", "1");
                profile = Sql.SHARED;
            } else {
                profile = uid;
            }
            var all = Sql.loadProfile(tx, uid, profile, null);
            // (a return is not a move from an older version: 0 settings moved)
            Sql.saveInstance(tx, uid, e.id, reg.widgetVersion, all.locationName || "", now, returning ? 0 : rows.length);
            if (e.place !== "")
                Sql.setPlace(tx, uid, e.place);
            // Widgets that were removed and not seen for 90 days leave nothing behind
            Sql.pruneStale(tx, 90, uid, now);
            return {
                uid: uid,
                profile: profile,
                cloned: copyFrom !== "",
                ownSettings: Sql.countSettings(tx, uid, ["setting"])
            };
        });
        if (result === undefined)
            return false;

        // Look again, from outside the transaction, before anything is removed:
        // what moved must be in the widget's own record, and the widget must be
        // able to read its settings
        var check = db.read(function (tx) {
            return {
                own: Sql.loadSettings(tx, result.uid, null),
                used: Sql.loadProfile(tx, result.uid, result.profile, null)
            };
        });
        if (check === undefined)
            return false;
        for (var j = 0; j < rows.length; ++j) {
            if (check.own[rows[j].key] !== rows[j].text) {
                console.warn("AdvancedWeatherWidget: the setting", rows[j].key, "did not reach the database; the old configuration stays");
                return false;
            }
        }

        e.uid = result.uid;
        e.profile = result.profile;
        e.mode = "database";
        e.migration = {
            count: returning ? 0 : legacy.length,
            kept: !returning && result.profile !== result.uid && legacy.length > 0 ? legacy.length : 0,
            error: ""
        };
        if (cfg.instanceUid !== result.uid)
            cfg.instanceUid = result.uid;
        // The database holds everything: now the configuration can let go of it
        for (var k = 0; k < legacy.length; ++k)
            cfg[legacy[k]] = Schema.defaultOf(legacy[k]);
        if (legacy.length > 0)
            console.log("AdvancedWeatherWidget: moved " + legacy.length + " settings from the Plasma configuration to the database" + (result.cloned ? " (copy of a cloned widget)" : "") + (e.migration.kept > 0 ? "; the widget uses the settings that all widgets share, its own are kept in its record" : ""));

        _applyValues(e, check.used, returning ? ["setting", "place", "state", "cache"] : null);
        return true;
    }

    // ── Loading ────────────────────────────────────────────────────────

    // initial: everything (caches too); otherwise the settings and the state, which
    // are what another engine can have changed
    function _load(e, initial, only) {
        var values = {};
        if (e.mode === "database") {
            var db = _db();
            var kinds = only ? only : (initial && e.role === "widget" ? null : ["setting", "place", "state"]);
            // Sharing may have been switched since: ask again which profile to use
            if (!initial || e.role === "dialog") {
                var profile = _resolve(e);
                if (profile !== "")
                    e.profile = profile;
            }
            var rows = db ? db.read(function (tx) {
                return Sql.loadProfile(tx, e.uid, e.profile || e.uid, kinds);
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
        // what was read is what may be reset: a reload of some kinds must not touch the rest
        _applyValues(e, values, initial ? null : (only || ["setting", "place", "state"]));
    }

    // The uid that holds this widget's settings now ("" when the database fails)
    function _resolve(e) {
        var db = _db();
        var r = db ? db.write(function (tx) {
            return Sql.resolveProfile(tx, e.uid, reg._now());
        }) : undefined;
        return r === undefined ? "" : r;
    }

    // text values of the database, or ready values of the configuration
    function _applyValues(e, values, resetKinds) {
        var typed = {};
        for (var key in values) {
            if (!Schema.has(key))
                continue;
            typed[key] = e.mode === "database" ? Schema.decode(key, values[key]) : values[key];
        }
        e.store.applyLoaded(typed, resetKinds);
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
                var own = [];
                var shared = [];
                var sharedSettings = false;
                for (var i = 0; i < keys.length; ++i) {
                    var key = keys[i];
                    var v = e.pending[key];
                    var kind = Schema.kindOf(key);
                    var row = {
                        key: key,
                        kind: kind,
                        text: Schema.isDefault(key, v) ? null : Schema.encode(key, v)
                    };
                    // Only the settings can be the profile's; the place, the state and
                    // the cache are the widget's own
                    if (kind !== "setting" || e.profile === e.uid) {
                        own.push(row);
                    } else {
                        shared.push(row);
                        sharedSettings = true;
                    }
                }
                var db = _db();
                var done = db ? db.write(function (tx) {
                    var now = reg._now();
                    if (own.length > 0)
                        Sql.saveSettings(tx, e.uid, own, now);
                    if (shared.length > 0)
                        Sql.saveSettings(tx, e.profile, shared, now);
                    return true;
                }) : undefined;
                if (done === true) {
                    e.pending = {};
                    e.failures = 0;
                    if (e.role === "dialog")
                        e.needBump = true;
                    else if (sharedSettings) {
                        // Another widget may be showing these: let it read them
                        _peerTimer.restart();
                    }
                } else if (++e.failures >= 3) {
                    // The database keeps failing: go back to the configuration rather
                    // than lose what is being set
                    console.warn("AdvancedWeatherWidget: the database keeps failing, storing in the Plasma configuration from now on");
                    e.mode = "config";
                    e.config.storageMode = "config";
                    e.migration = {
                        count: 0,
                        kept: 0,
                        error: "the database keeps failing"
                    };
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

    // What is left in Plasma's configuration for this widget: every declared setting
    // that is not at its default (after a move there should be none), by kind
    function legacyLeft(id) {
        var e = _s.entries[id];
        var out = {
            settings: 0,
            state: 0,
            cache: 0,
            secrets: 0,
            keys: []
        };
        if (!e)
            return out;
        for (var i = 0; i < Schema.NAMES.length; ++i) {
            var key = Schema.NAMES[i];
            var raw = e.config[key];
            if (raw === undefined || Schema.normalize(key, raw) === Schema.defaultOf(key))
                continue;
            out.keys.push(key);
            var kind = Schema.kindOf(key);
            if (kind === "setting" || kind === "place")
                out.settings++;
            else if (kind === "state")
                out.state++;
            else
                out.cache++;
            if (Schema.isSecret(key))
                out.secrets++;
        }
        return out;
    }

    // The name of the database (its file is named after it, see the Backup tab)
    function databaseName() {
        return _s.db ? _s.db.name : "advanced-weather-widget";
    }

    // What the page shows about the storage and the move from an older version:
    //   mode      "database" or "config" (Plasma's configuration, the fallback)
    //   shared    the settings are shared by all widgets
    //   settings, state, cache, secrets   what the database holds for this widget
    //   legacy    what Plasma's configuration holds (legacyLeft)
    //   migration { state: "none" | "moved" | "failed", count, kept, at, error }
    //   ownSettings  settings in the widget's own record that it does not use
    function status(id) {
        var e = _s.entries[id];
        var info = {
            mode: e ? e.mode : "",
            databaseAvailable: databaseAvailable(),
            error: _s.db ? _s.db.error : (_s.dbError || ""),
            uid: e ? e.uid : "",
            name: databaseName(),
            place: e ? e.place : "",
            shared: false,
            // The configuration is used because the user chose it
            chosen: false,
            // Sharing in the database, also while this widget does not use it
            databaseShared: false,
            // Entries of the configuration that find and select the storage
            bootstrap: 0,
            version: widgetVersion,
            settings: 0,
            state: 0,
            cache: 0,
            secrets: 0,
            others: 0,
            ownSettings: 0,
            legacy: legacyLeft(id),
            migration: {
                state: "none",
                count: 0,
                kept: 0,
                at: 0,
                error: ""
            }
        };
        if (!e)
            return info;
        var bootstrap = ["instanceUid", "storageMode", "storagePreference", "settingsRevision"];
        for (var b = 0; b < bootstrap.length; ++b) {
            if (e.config[bootstrap[b]])
                info.bootstrap++;
        }
        if (e.mode !== "database") {
            var other = _db();
            info.databaseShared = other ? other.read(function (tx) {
                return Sql.isShared(tx);
            }) === true : false;
            info.chosen = e.config.storagePreference === "config";
            if (!info.chosen) {
                info.migration.state = "failed";
                info.migration.error = e.migration.error;
                info.migration.count = info.legacy.keys.length;
            }
            return info;
        }
        flush(id);
        var db = _db();
        var data = db ? db.read(function (tx) {
            var profile = e.profile || e.uid;
            var settings = Sql.loadSettings(tx, profile, ["setting"]);
            var secrets = 0;
            for (var key in settings) {
                if (Schema.has(key) && Schema.isSecret(key))
                    secrets++;
            }
            var all = Sql.listInstances(tx);
            var me = null;
            for (var i = 0; i < all.length; ++i) {
                if (all[i].uid === e.uid)
                    me = all[i];
            }
            return {
                shared: Sql.isShared(tx),
                settings: Object.keys(settings).length + Sql.countSettings(tx, e.uid, ["place"]),
                secrets: secrets,
                state: Sql.countSettings(tx, e.uid, ["state"]),
                cache: Sql.countSettings(tx, e.uid, ["cache"]),
                others: Math.max(0, all.length - 1),
                ownSettings: profile !== e.uid ? Sql.countSettings(tx, e.uid, ["setting"]) : 0,
                me: me
            };
        }) : undefined;
        if (data) {
            info.shared = data.shared;
            info.settings = data.settings;
            info.secrets = data.secrets;
            info.state = data.state;
            info.cache = data.cache;
            info.others = data.others;
            info.ownSettings = data.ownSettings;
            if (data.me) {
                info.place = data.me.place || info.place;
                info.migration.count = data.me.migrated;
                info.migration.at = data.me.migratedAt;
                if (data.me.migrated > 0)
                    info.migration.state = "moved";
            }
        }
        info.migration.kept = info.migration.state === "moved" ? info.ownSettings : 0;
        if (info.legacy.keys.length > 0 && info.migration.state === "none")
            info.migration.state = "failed";
        return info;
    }

    // Whether all widgets share their settings (only with the database)
    function sharing(id) {
        var e = _s.entries[id];
        if (!e || e.mode !== "database")
            return false;
        var db = _db();
        var on = db ? db.read(function (tx) {
            return Sql.isShared(tx);
        }) : undefined;
        return on === true;
    }

    // Share the settings between all widgets, or give each its own. A widget that
    // has none of its own starts as a copy of the shared ones.
    function setSharing(id, on) {
        var e = _s.entries[id];
        if (!e || e.mode !== "database")
            return false;
        flush(id);
        var db = _db();
        var ok = db ? db.write(function (tx) {
            Sql.setShared(tx, on);
            return true;
        }) : undefined;
        if (ok !== true)
            return false;
        _load(e, false);
        _bump(e);
        restaged(id);
        return true;
    }

    // The text of a backup file (see settingsBackup.js)
    // groups: the leaf group ids to save (settingsGroups.js); all when missing
    function exportSettings(id, includeApiKeys, groups) {
        var e = _s.entries[id];
        if (!e)
            return "";
        flush(id);
        return Backup.build(_current(e, ["setting", "place"]), {
            includeApiKeys: includeApiKeys === true,
            groups: groups || null,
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

    // How many settings of this widget differ from the default in each group (what a
    // backup would hold): {group id: count}
    function backupSummary(id, includeApiKeys) {
        var e = _s.entries[id];
        return e ? Groups.countChanged(_current(e, ["setting", "place"]), includeApiKeys === true) : {};
    }

    // Put the settings of a parsed backup in. API keys the file does not carry stay.
    // groups: the leaf group ids to restore; all that the file holds when missing.
    function restoreSettings(id, parsed, groups) {
        var e = _s.entries[id];
        if (!e || !parsed || !parsed.ok)
            return false;
        e.store.setMany(Backup.resolveRestore(parsed.settings, _current(e, ["setting", "place"]), groups || parsed.info.groups));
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
            if (Schema.kindOf(key) === "setting" || Schema.kindOf(key) === "place")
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
    // the defaults. While the settings are shared they go for every widget; the
    // place, the state and the cache are only this widget's.
    function deleteAll(id) {
        return _deleteKinds(id, ["setting", "place", "state", "cache"]);
    }

    function _deleteKinds(id, kinds) {
        var e = _s.entries[id];
        if (!e)
            return false;
        e.pending = {};
        if (e.mode === "database") {
            var db = _db();
            var ok = db ? db.write(function (tx) {
                // The widget's own record too (what an older version left there while
                // the widget used the shared settings)
                Sql.deleteSettings(tx, e.uid, kinds);
                // Only the settings are the profile's
                if (e.profile !== "" && e.profile !== e.uid && kinds.indexOf("setting") >= 0)
                    Sql.deleteSettings(tx, e.profile, ["setting"]);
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
        e.store.applyLoaded(values, null);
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
