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
 * DetailGrid.qml - a wrapping grid of detail tiles (wind, pressure, sunrise ...) for the day / hour pages
 *
 *   fview   the ForecastView
 *   tiles   [{ icon, glyph, label, value, sub }]   icon: an IconResolver id ("pressure", "uvindex" ...),
 *           glyph: a weather-icons character (the wind direction arrow) shown instead of the icon,
 *           sub: an optional second line. Tiles without a value are the caller's to leave out.
 *
 * The tiles share the width: as many columns as fit with a minimum tile width, so a narrow popup shows
 * two columns and a wide one three or four - nothing ever needs to scroll sideways.
 */
import QtQuick
import QtQuick.Layouts
import "../../js/core/iconResolver.js" as IconResolver
import "../../components"

Item {
    id: grid
    required property var fview
    property var tiles: []
    property real minTileWidth: 138
    property real gap: 8
    property real margin: 10
    property real topMargin: margin

    readonly property int columns: Math.max(1, Math.min(4, Math.floor((width - 2 * margin + gap) / (minTileWidth + gap))))
    readonly property real tileWidth: Math.floor((width - 2 * margin - gap * (columns - 1)) / columns)
    readonly property real tileHeight: 70
    readonly property int rows: Math.ceil(tiles.length / columns)

    implicitHeight: tiles.length > 0 ? rows * tileHeight + (rows - 1) * gap + topMargin + margin : 0
    height: implicitHeight

    Repeater {
        model: grid.tiles
        delegate: Rectangle {
            id: tile
            required property var modelData
            required property int index
            readonly property color text: grid.fview.themeTextColor

            x: grid.margin + (index % grid.columns) * (grid.tileWidth + grid.gap)
            y: grid.topMargin + Math.floor(index / grid.columns) * (grid.tileHeight + grid.gap)
            width: grid.tileWidth
            height: grid.tileHeight
            radius: 10
            color: Qt.rgba(text.r, text.g, text.b, 0.08)
            border.width: 1
            border.color: Qt.rgba(text.r, text.g, text.b, 0.12)

            Behavior on x {
                enabled: grid.fview.animationsEnabled
                NumberAnimation {
                    duration: 160
                    easing.type: Easing.OutCubic
                }
            }

            RowLayout {
                anchors {
                    fill: parent
                    margins: 10
                }
                spacing: 8

                Item {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    Layout.alignment: Qt.AlignVCenter
                    Text {
                        anchors.centerIn: parent
                        visible: !!tile.modelData.glyph
                        text: tile.modelData.glyph || ""
                        color: Qt.rgba(tile.text.r, tile.text.g, tile.text.b, 0.85)
                        font.family: grid.fview._wiFontFamily
                        font.pixelSize: 24
                    }
                    WeatherIcon {
                        anchors.centerIn: parent
                        visible: !tile.modelData.glyph && !!tile.modelData.icon
                        iconInfo: visible ? IconResolver.resolve(tile.modelData.icon, 30, grid.fview.iconsBaseDir, grid.fview.itemsIconTheme) : null
                        iconSize: 30
                        iconColor: tile.text
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 1
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: tile.modelData.label || ""
                        color: Qt.rgba(tile.text.r, tile.text.g, tile.text.b, 0.62)
                        font: grid.fview.weatherRoot ? grid.fview.weatherRoot.wf(9, false) : Qt.font({})
                    }
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: tile.modelData.value || "--"
                        color: tile.text
                        font: grid.fview.weatherRoot ? grid.fview.weatherRoot.wf(12, true) : Qt.font({
                            bold: true
                        })
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: !!tile.modelData.sub
                        elide: Text.ElideRight
                        text: tile.modelData.sub || ""
                        color: Qt.rgba(tile.text.r, tile.text.g, tile.text.b, 0.62)
                        font: grid.fview.weatherRoot ? grid.fview.weatherRoot.wf(9, false) : Qt.font({})
                    }
                }
            }
        }
    }
}
