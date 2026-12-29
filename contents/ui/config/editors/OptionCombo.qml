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

/** OptionCombo - a "label: drop-down" line in the options of an item (ItemListEditor.qml). */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

RowLayout {
    id: option
    required property string label
    required property var choices // [{ text, value }]
    required property var current
    signal chosen(var value)

    spacing: Kirigami.Units.largeSpacing
    QQC2.Label {
        text: option.label
        font: Kirigami.Theme.smallFont
        opacity: 0.8
    }
    QQC2.ComboBox {
        Layout.fillWidth: true
        Layout.maximumWidth: Kirigami.Units.gridUnit * 18
        textRole: "text"
        model: option.choices
        currentIndex: Math.max(0, option.choices.findIndex(c => c.value === option.current))
        onActivated: index => option.chosen(option.choices[index].value)
    }
    Item {
        Layout.fillWidth: true
    }
}
