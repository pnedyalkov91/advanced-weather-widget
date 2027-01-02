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
import org.kde.plasma.plasmoid
import "schema.js" as Schema
import "settingsCompare.js" as Compare

// Joins a settings page to the database.
//
// Plasma's settings dialog loads and saves a page's `cfg_<key>` properties itself,
// but only for keys it finds in Plasmoid.configuration, and that is no longer where
// the settings are. So the pages use `st_<key>` instead (staged value of <key>) and
// this item does what the dialog did:
//
//   - puts the stored value of each `st_<key>` into the page when the page is made,
//   - tells the dialog whether there is something to Apply, also when a value is
//     changed back to the stored one,
//   - on Apply (the page's saveConfig()) writes the ones that changed to the store.
//
// Use it once in a page:
//
//     property bool unsavedChanges: false
//     signal cfg_storagePreferenceChanged
//     SettingsBridge { id: bridge; page: root }
//     function saveConfig() { bridge.save() }
//
// Do not declare `signal configurationChanged`: the dialog remembers that one, and
// Apply then stays enabled until it is pressed, whatever the values are. The
// dialog reads `unsavedChanges` instead (Plasma 6.4 and newer). It reads it when
// that property changes, and when a `cfg_<key>Changed` signal of a key it knows is
// emitted: storagePreference is such a key (main.xml). The signal is also all that
// an older Plasma listens to.
//
// A `st_` property needs no declaration here: every property of the page named
// st_<key> where <key> is a setting is taken. Other st_ names are left alone.
QtObject {
    id: bridge

    // The page this belongs to (the root item of the settings page)
    property var page: null

    // The settings of the widget being configured
    property var store: null

    property var _names: []
    property bool _restaging: false
    property bool _done: false

    // A restore, reset or delete (any page of the dialog): show what the store holds
    readonly property QtObject _link: Connections {
        target: Cfg
        function onRestaged(id) {
            if (id === Plasmoid.id)
                bridge.restage();
        }
    }

    // Evaluated while the page is made, before any Component.onCompleted of the
    // page or the items in it: they find the stored values in place, as they did
    // when the dialog supplied the cfg_ values.
    readonly property bool loaded: _load()

    function _load() {
        if (_done || !page)
            return _done;
        _done = true;
        var id = Plasmoid.id;
        var known = Cfg.attached(id);
        store = Cfg.attach(id, Plasmoid.configuration, "dialog");
        if (known)
            Cfg.refresh(id);

        // Names only: reading the values here would make this binding depend on
        // all of them
        var names = [];
        for (var k in page) {
            if (k.indexOf("st_") === 0 && Schema.has(k.substring(3)))
                names.push(k.substring(3));
        }
        _names = names;
        _restaging = true;
        for (var i = 0; i < names.length; ++i) {
            page["st_" + names[i]] = store[names[i]];
            page["st_" + names[i] + "Changed"].connect(_staged);
        }
        _restaging = false;
        return true;
    }

    // A staged value changed: is there something to apply?
    function _staged() {
        if (_restaging || !store)
            return;
        _update();
        // Each time, not only when unsavedChanges turns true: a value staged while
        // the page was being made did that before the dialog was listening
        if (page.unsavedChanges)
            page.cfg_storagePreferenceChanged();
    }

    function _update() {
        page.unsavedChanges = changes().length > 0;
    }

    // The keys whose staged value differs from the stored one
    function changes() {
        var out = [];
        if (!store)
            return out;
        for (var i = 0; i < _names.length; ++i) {
            var n = _names[i];
            if (!Compare.same(n, Schema.normalize(n, page["st_" + n]), store[n]))
                out.push(n);
        }
        return out;
    }

    // Apply: write what changed, together
    function save() {
        if (!store)
            return;
        var changed = {};
        var list = changes();
        for (var i = 0; i < list.length; ++i)
            changed[list[i]] = page["st_" + list[i]];
        if (list.length > 0)
            store.setMany(changed);
        Cfg.flush(Plasmoid.id);
        _update();
    }

    // The store changed under the page (a restore, a reset): show what it holds now,
    // so that a later Apply does not put the old values back
    function restage() {
        if (!store)
            return;
        _restaging = true;
        for (var i = 0; i < _names.length; ++i)
            page["st_" + _names[i]] = store[_names[i]];
        _restaging = false;
        _update();
    }
}
