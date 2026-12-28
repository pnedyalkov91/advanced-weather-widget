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
 * ExpandedItemsOptions - the "show these entries in the expanded view" check boxes of one Details item
 * (air quality pollutants, pollen types, space weather entries). DetailsItemsEditor.qml creates one for the item whose
 * options are open and sets the config key and the texts (the texts stay in that file so they are found by string
 * extraction).
 *
 * The setting is a comma separated list of keys. A missing value (undefined / null) means "all of them"; an empty
 * string means "none".
 *
 * With `hiddenPrefix` set (the parts of a card: pages, second lines) the setting is instead the list of the entries
 * that are OFF, as "prefix.key", shared by all items: a part added later is then on without touching the setting.
 * Entries in `keepOne` cannot all be switched off.
 * Requires: configRoot (the settings page, holds the st_ key), cfgKey, headline, choices
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: opts
    required property var configRoot
    required property string cfgKey          // e.g. "st_aqiExpandedItems"
    required property string headline
    required property var choices            // [{ key: "pm10", text: "PM10" }, ...] in display order
    property string hiddenPrefix: ""
    property var keepOne: []
    property string hint: ""

    spacing: Kirigami.Units.smallSpacing

    readonly property var allKeys: choices.map(function (c) {
        return c.key;
    })

    function tokens() {
        return String(configRoot[cfgKey] || "").split(",").filter(function (t) {
            return t.length > 0;
        });
    }
    function items() {
        if (hiddenPrefix !== "") {
            var off = tokens();
            return allKeys.filter(function (k) {
                return off.indexOf(hiddenPrefix + "." + k) < 0;
            });
        }
        var s = configRoot[cfgKey];
        if (s === undefined || s === null)
            return allKeys.slice();
        return s.length ? s.split(",") : [];
    }
    function has(k) {
        return items().indexOf(k) >= 0;
    }
    /** Keep these entries on (comma separated), the rest off. */
    function store(newVal) {
        if (hiddenPrefix !== "") {
            var on = newVal.split(",");
            // at least one of `keepOne` stays on
            if (keepOne.length && !keepOne.some(function (k) {
                return on.indexOf(k) >= 0;
            }))
                on.push(keepOne[0]);
            var other = tokens().filter(function (t) {
                return t.indexOf(hiddenPrefix + ".") !== 0;
            });
            newVal = other.concat(allKeys.filter(function (k) {
                return on.indexOf(k) < 0;
            }).map(function (k) {
                return hiddenPrefix + "." + k;
            })).join(",");
        }
        if (newVal !== configRoot[cfgKey])
            configRoot[cfgKey] = newVal;
    }
    function toggle(k, on) {
        var arr = items();
        var i = arr.indexOf(k);
        if (on && i < 0)
            arr.push(k);
        else if (!on && i >= 0)
            arr.splice(i, 1);
        store(arr.join(","));
    }

    RowLayout {
        Layout.fillWidth: true
        QQC2.Label {
            text: opts.headline
            font: Kirigami.Theme.smallFont
            opacity: 0.8
            Layout.fillWidth: true
        }
        QQC2.CheckBox {
            visible: opts.choices.length > 1
            text: i18n("Enable all")
            tristate: true
            checkState: {
                var n = opts.items().length;
                if (n === 0)
                    return Qt.Unchecked;
                if (n === opts.allKeys.length)
                    return Qt.Checked;
                return Qt.PartiallyChecked;
            }
            // Decide next state from the CURRENT state (before Qt auto-cycles)
            nextCheckState: function () {
                var enableAll = checkState !== Qt.Checked;
                opts.store(enableAll ? opts.allKeys.join(",") : "");
                return enableAll ? Qt.Checked : Qt.Unchecked;
            }
        }
    }
    Flow {
        Layout.fillWidth: true
        spacing: Kirigami.Units.largeSpacing
        Repeater {
            model: opts.choices
            QQC2.CheckBox {
                required property var modelData
                text: modelData.text
                checked: opts.has(modelData.key)
                // the last one of `keepOne` that is still on stays on
                enabled: !(opts.keepOne.indexOf(modelData.key) >= 0 && checked && opts.keepOne.filter(function (k) {
                    return opts.has(k);
                }).length === 1)
                onToggled: opts.toggle(modelData.key, checked)
            }
        }
    }
    QQC2.Label {
        visible: opts.hint !== ""
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: opts.hint
        font: Kirigami.Theme.smallFont
        opacity: 0.6
    }
}
