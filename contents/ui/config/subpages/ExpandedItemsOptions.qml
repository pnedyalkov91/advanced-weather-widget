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
 * (air quality pollutants, pollen types, space weather entries). ConfigDetailsSubPage.qml has one of them per item;
 * it sets `visible`, the config key and the texts (the texts stay in that file so they are found by string extraction).
 *
 * The setting is a comma separated list of keys. A missing value (undefined / null) means "all of them"; an empty
 * string means "none".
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

    Layout.fillWidth: true
    Layout.leftMargin: Kirigami.Units.iconSizes.smallMedium * 2 + Kirigami.Units.largeSpacing * 2
    Layout.rightMargin: Kirigami.Units.largeSpacing
    Layout.bottomMargin: Kirigami.Units.smallSpacing
    spacing: Kirigami.Units.smallSpacing

    readonly property var allKeys: choices.map(function (c) {
        return c.key;
    })

    function items() {
        var s = configRoot[cfgKey];
        if (s === undefined || s === null)
            return allKeys.slice();
        return s.length ? s.split(",") : [];
    }
    function has(k) {
        return items().indexOf(k) >= 0;
    }
    function store(newVal) {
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
                onToggled: opts.toggle(modelData.key, checked)
            }
        }
    }
}
