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
 * HistoryMetricTabs.qml - Temperature | Precipitation | Wind | Sunshine (the
 * same tabs as the forecast layouts) and the info button beside them.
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

    readonly property var _model: [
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
            key: "wind",
            glyph: "wind",
            label: i18n("Wind")
        },
        {
            key: "sun",
            glyph: "sun",
            label: i18n("Sunshine")
        }
    ]
    // Room the tabs need with their names (LayoutTabs: 14 px pictogram, 6 px
    // gap and 22 px padding per tab); without it only the pictograms show.
    readonly property real _namedWidth: _model.reduce(function (sum, tab) {
        return sum + metrics.advanceWidth(tab.label) + 42;
    }, 6)

    spacing: 4

    FontMetrics {
        id: metrics
        font: tabs.labelFont
    }

    Item {
        Layout.fillWidth: true
    }
    LayoutTabs {
        id: tabs
        model: bar._model
        currentKey: bar.currentKey
        textColor: Kirigami.Theme.textColor
        labelFont: bar.hview._f(11, false)
        animate: bar.hview.animationsEnabled
        showLabels: bar.width >= bar._namedWidth + infoButton.implicitWidth + bar.spacing * 3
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
