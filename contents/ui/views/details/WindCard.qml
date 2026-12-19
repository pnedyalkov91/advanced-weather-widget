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
 * WindCard.qml - Wind compass card (cards mode, expandable)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 *   view.wiFontLoader  the weather-icon font loader (was `wiFont`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/core/weather.js" as W
import "../../js/gauges/windGauge.js" as WindGauge
import "../../components"

Item {
    id: windCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    // Collapsed header - styled like a standard row
    RowLayout {
        id: windHeader
        visible: !cardItem._isArcExpanded
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        height: cardItem._isArcExpanded ? 0 : view.regularCardHeight
        spacing: 8

        WeatherIcon {
            iconInfo: view.showIconFor("wind") ? view.resolveWindIcon() : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("wind"))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: view.labelFor("wind") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            elide: Text.ElideRight
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }
        PlasmaComponents3.Label {
            text: view.weatherRoot ? view.weatherRoot.windValue(view.weatherRoot.windKmh) : "--"
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(13, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            visible: view.weatherRoot && !isNaN(view.weatherRoot.windDirection)
            implicitWidth: view.iconSize
            implicitHeight: view.iconSize
            Layout.alignment: Qt.AlignVCenter
            Text {
                anchors.centerIn: parent
                text: view.weatherRoot ? W.windDirectionGlyph(view.weatherRoot.windDirection) : ""
                font.family: view.wiFontLoader.status === FontLoader.Ready ? view.wiFontLoader.font.family : ""
                font.pixelSize: view.iconSize
                color: view.themeTextColor
            }
        }
        Kirigami.Icon {
            source: "arrow-down"
            implicitWidth: 14
            implicitHeight: 14
            opacity: 0.45
            Layout.alignment: Qt.AlignVCenter
        }
    }
    MouseArea {
        anchors.top: windHeader.top
        anchors.left: windHeader.left
        anchors.right: windHeader.right
        height: windHeader.height
        cursorShape: Qt.PointingHandCursor
        onClicked: view._windExpanded = !cardItem._isArcExpanded
    }

    readonly property real wKmh: view.weatherRoot ? view.weatherRoot.windKmh : NaN
    readonly property real wDir: view.weatherRoot ? view.weatherRoot.windDirection : NaN
    readonly property var winfo: WindGauge.info(wKmh, view.isDark)

    // Expanded: compass on the left, speed / Beaufort band / bearing
    // on the right, collapse button top-right (shared ExpandedGauge).
    ExpandedGauge {
        visible: cardItem._isArcExpanded
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: view.labelFor("wind")
        layoutMode: "side"
        iconInfo: view.showIconFor("wind") ? view.resolveWindIcon() : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(windCard.winfo.color)
        valueText: view.weatherRoot ? view.weatherRoot.windValue(windCard.wKmh) : "--"
        valueColor: view.valueColor
        bandText: view.gaugeHelpers._windBandText(windCard.winfo.key)
        bandColor: windCard.winfo.color
        subText: isNaN(windCard.wDir) ? "" : (WindGauge.cardinal(windCard.wDir) + " " + Math.round(windCard.wDir) + "°")
        subColor: view.themeTextColor
        paintKey: windCard.wKmh + "|" + windCard.wDir + "|" + view.isDark + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            WindGauge.draw(ctx, w, h, {
                v: windCard.wKmh,
                dir: windCard.wDir,
                isDark: view.isDark,
                text: String(view.themeTextColor)
            });
        }
        onCollapseRequested: view._windExpanded = false
    }
}
