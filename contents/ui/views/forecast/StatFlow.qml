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
 * StatFlow.qml - the details that are switched on in the settings (wind, pressure, Kp, UV, precipitation sum,
 * visibility) of a day or an hour, each as [icon] value: side by side and wrapping (the list), or one under
 * the other (the cards, the strip). widthOf() tells the width a list of details needs.
 *
 *   fview     the ForecastView
 *   items     fview.statItems(entry, hourly, keepEmpty)
 *   vertical  one under the other, centered
 */
import QtQuick
import "../../js/core/iconResolver.js" as IconResolver
import "../../components"

Item {
    id: stats
    required property var fview
    property var items: []
    property bool vertical: false
    property int iconSize: 14
    property int fontPx: 9
    property color textColor: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
    property real itemSpacing: vertical ? 3 : 12
    property int hAlign: Qt.AlignLeft

    // every line is as tall as the wind arrow (when there is one), so the details sit on one line and
    // the lines one under the other keep an even rhythm
    readonly property real glyphSize: Math.round(iconSize * 1.6)
    readonly property real chipH: {
        for (var i = 0; i < (items || []).length; ++i)
            if (items[i].glyph !== "")
                return glyphSize;
        return iconSize + 2;
    }
    readonly property font labelFont: fview.weatherRoot ? fview.weatherRoot.wf(fontPx, false) : Qt.font({})
    readonly property real gap: 4

    implicitWidth: vertical ? col.implicitWidth : flow.implicitWidth
    implicitHeight: vertical ? col.implicitHeight : flow.implicitHeight

    FontMetrics {
        id: fm
        font: stats.labelFont
    }

    /** The width the widest line of `list` needs */
    function widthOf(list) {
        var m = 0;
        for (var i = 0; i < (list || []).length; ++i)
            m = Math.max(m, iconSize + gap + fm.advanceWidth(list[i].text) + (list[i].glyph !== "" ? glyphSize - iconSize : 0));
        return m;
    }

    component Chip: Row {
        id: chip
        required property var modelData
        spacing: stats.gap
        height: stats.chipH
        WeatherIcon {
            visible: chip.modelData.glyph === ""
            anchors.verticalCenter: parent.verticalCenter
            iconInfo: IconResolver.resolve(chip.modelData.icon, stats.iconSize, stats.fview.iconsBaseDir, stats.fview.itemsIconTheme)
            iconSize: stats.iconSize
            iconColor: stats.fview.themeTextColor
            opacity: 0.8
        }
        Text {
            visible: chip.modelData.glyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: chip.modelData.glyph
            color: stats.textColor
            font.family: stats.fview.wiFontLoader.status === FontLoader.Ready ? stats.fview.wiFontLoader.font.family : ""
            font.pixelSize: stats.glyphSize
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: chip.modelData.text
            color: stats.textColor
            font: stats.labelFont
        }
    }

    Flow {
        id: flow
        visible: !stats.vertical
        width: stats.width
        spacing: stats.itemSpacing
        layoutDirection: stats.hAlign === Qt.AlignRight ? Qt.RightToLeft : Qt.LeftToRight
        Repeater {
            model: stats.vertical ? [] : stats.items
            delegate: Chip {}
        }
    }

    Column {
        id: col
        visible: stats.vertical
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: stats.itemSpacing
        Repeater {
            model: stats.vertical ? stats.items : []
            delegate: Chip {
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }
}
