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

/**
 * HistoryMetricTabs.qml - what History > Compare and Months show (the same tabs
 * as the forecast layouts; with this many, only the chosen one is named) and
 * the info button beside them.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

import "../../views/forecast"

RowLayout {
    id: bar

    /** The HistoryView (fonts, animations). */
    property var hview
    property string currentKey: "temperature"
    /** What the info button tells. */
    property string info: ""

    signal activated(string key)

    spacing: 4

    Item {
        Layout.fillWidth: true
    }
    LayoutTabs {
        model: [
            {
                key: "temperature",
                glyph: "temp",
                label: i18n("Temperature")
            },
            {
                key: "rain",
                glyph: "rain",
                label: i18n("Precipitation")
            },
            {
                key: "snow",
                glyph: "snow",
                label: i18n("Snow")
            },
            {
                key: "wind",
                glyph: "wind",
                label: i18n("Wind")
            },
            {
                key: "sun",
                glyph: "sun",
                label: i18n("Sunshine")
            },
            {
                key: "humidity",
                glyph: "humidity",
                label: i18n("Humidity")
            },
            {
                key: "pressure",
                glyph: "pressure",
                label: i18n("Pressure")
            },
            {
                key: "cloud",
                glyph: "cloud",
                label: i18n("Cloud cover")
            }
        ]
        currentKey: bar.currentKey
        textColor: Kirigami.Theme.textColor
        labelFont: bar.hview._f(11, false)
        animate: bar.hview.animationsEnabled
        labelCurrentOnly: true
        accessibleName: i18n("What to compare")
        onActivated: function (key) {
            bar.activated(key);
        }
    }
    PlasmaComponents3.ToolButton {
        id: infoButton
        property bool pinned: false
        icon.name: "dialog-information"
        display: PlasmaComponents3.AbstractButton.IconOnly
        Accessible.name: i18n("Information")
        Accessible.description: bar.info
        onClicked: {
            pinned = true;
            pinTimer.restart();
        }
        onHoveredChanged: if (hovered)
            pinned = false
        Timer {
            id: pinTimer
            interval: 10000
            onTriggered: infoButton.pinned = false
        }
        PlasmaComponents3.ToolTip.visible: hovered || pinned
        PlasmaComponents3.ToolTip.delay: pinned ? 0 : 250
        PlasmaComponents3.ToolTip.timeout: -1
        PlasmaComponents3.ToolTip.text: bar.info
    }
    Item {
        Layout.fillWidth: true
    }
}
