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
 * GaugeCard.qml - Generic gauge card (feels-like, humidity, dew point, visibility, precipitation, UV, snow)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../components"

Item {
    id: gaugeCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    readonly property string gid: cardItem.modelData
    readonly property real gv: view.gaugeHelpers._gaugeValue(gid)
    readonly property real gv2: view.gaugeHelpers._gaugeValue2(gid)
    readonly property var ginfo: view.gaugeHelpers._gaugeInfo(gid, gv)
    readonly property bool gImperial: view.weatherRoot ? view.weatherRoot._isImperial() : false
    readonly property string gTempUnit: view.weatherRoot ? view.weatherRoot._tempUnit() : "C"

    // Collapsed header: same as a regular row + chevron
    RowLayout {
        id: gaugeHeader
        visible: !cardItem._isArcExpanded
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        height: cardItem._isArcExpanded ? 0 : view.regularCardHeight
        spacing: 8

        WeatherIcon {
            iconInfo: view.showIconFor(gaugeCard.gid) ? view.resolveIcon(gaugeCard.gid) : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor(gaugeCard.gid))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: view.labelFor(gaugeCard.gid) + ":"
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
            text: view._detailValue(gaugeCard.gid)
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(13, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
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
        visible: !cardItem._isArcExpanded
        anchors.top: gaugeHeader.top
        anchors.left: gaugeHeader.left
        anchors.right: gaugeHeader.right
        height: gaugeHeader.height
        cursorShape: Qt.PointingHandCursor
        onClicked: view._setGaugeExpanded(gaugeCard.gid, true)
    }

    // Expanded: dial + overlay + collapse button
    ExpandedGauge {
        visible: cardItem._isArcExpanded
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: view.labelFor(gaugeCard.gid)
        iconInfo: view.showIconFor(gaugeCard.gid) ? view.resolveIcon(gaugeCard.gid) : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(gaugeCard.ginfo.color)
        valueText: view._detailValue(gaugeCard.gid)
        valueColor: view.valueColor
        bandText: view.gaugeHelpers._gaugeBandText(gaugeCard.gid, gaugeCard.ginfo.key)
        bandColor: gaugeCard.ginfo.color
        subText: view.gaugeHelpers._gaugeSubText(gaugeCard.gid)
        subColor: view.themeTextColor
        paintKey: gaugeCard.gid + "|" + gaugeCard.gv + "|" + gaugeCard.gv2 + "|" + view.isDark + "|" + gaugeCard.gImperial + "|" + gaugeCard.gTempUnit + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            view.gaugeHelpers._gaugeDraw(gaugeCard.gid, ctx, w, h, {
                v: gaugeCard.gv,
                v2: gaugeCard.gv2,
                isDark: view.isDark,
                text: String(view.themeTextColor),
                imperial: gaugeCard.gImperial,
                tempUnit: gaugeCard.gTempUnit
            });
        }
        onCollapseRequested: view._setGaugeExpanded(gaugeCard.gid, false)
    }
}
