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

import QtQuick
import QtQuick.LocalStorage
import "settingsSql.js" as Sql

// The one place that touches QtQuick.LocalStorage. Cfg.qml makes this with
// Qt.createComponent() so that a system without the module (it is a separate
// package on Debian-based distributions) gives an error that can be handled,
// instead of a widget that does not load.
//
// The database lives in plasmashell's own QML storage. All QML engines of the
// process open the same file, so the widget and its settings dialog share it.
QtObject {
    id: db

    // false when the database could not be opened or the schema could not be made
    property bool ready: false
    // Why it is not ready (for the log and the settings)
    property string error: ""

    readonly property string name: "advanced-weather-widget"

    property var _handle: null

    function open() {
        if (_handle)
            return ready;
        try {
            _handle = LocalStorage.openDatabaseSync(name, "", "Advanced Weather Widget", 8 * 1024 * 1024);
            _handle.transaction(function (tx) {
                Sql.createSchema(tx);
            });
            ready = true;
            error = "";
        } catch (e) {
            _handle = null;
            ready = false;
            error = String(e);
            console.warn("AdvancedWeatherWidget: cannot open the database:", error);
        }
        return ready;
    }

    // Run fn(tx) in a write transaction. Returns what fn returned, or `undefined`
    // when the transaction failed (it was rolled back and `error` says why).
    function write(fn) {
        if (!open())
            return undefined;
        var result;
        try {
            _handle.transaction(function (tx) {
                result = fn(tx);
            });
        } catch (e) {
            error = String(e);
            console.warn("AdvancedWeatherWidget: database write failed:", error);
            return undefined;
        }
        return result;
    }

    // Run fn(tx) in a read transaction
    function read(fn) {
        if (!open())
            return undefined;
        var result;
        try {
            _handle.readTransaction(function (tx) {
                result = fn(tx);
            });
        } catch (e) {
            error = String(e);
            console.warn("AdvancedWeatherWidget: database read failed:", error);
            return undefined;
        }
        return result;
    }
}
