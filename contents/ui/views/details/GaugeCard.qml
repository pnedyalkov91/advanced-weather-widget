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
import "../../js/gauges/scaleGauge.js" as ScaleGauge

Item {
    id: gaugeCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    readonly property string gid: cardItem.modelData
    readonly property real gv: view.gaugeHelpers._gaugeValue(gid)
    // the second value of the dial (air temperature, UV peak): off together with its line
    readonly property string gv2Part: gid === "uvindex" ? "peak" : "air"
    readonly property real gv2: view.partShown(gid, gv2Part) ? view.gaugeHelpers._gaugeValue2(gid) : NaN
    readonly property var ginfo: view.gaugeHelpers._gaugeInfo(gid, gv)
    readonly property bool gImperial: view.weatherRoot ? view.weatherRoot._isImperial() : false
    readonly property string gTempUnit: view.weatherRoot ? view.weatherRoot._tempUnit() : "C"
    // the extra page the card is on (details/DetailPages.qml), null on the first one
    readonly property var page: view.extraPage(gid)
    readonly property string cardTitle: page ? page.label : view.labelFor(gid)
    readonly property string cardValue: page ? page.value : view._detailValue(gid)

    // Collapsed header: same as a regular row + chevron
    RowLayout {
        id: gaugeHeader
        visible: !cardItem._isArcExpanded
        // above the click area below, so the arrows get their own clicks
        z: 1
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
            text: gaugeCard.cardTitle + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            elide: Text.ElideRight
            // takes the free room, and gives it up first when the arrows leave too little
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
        }
        PageArrows {
            view: gaugeCard.view
            cardId: gaugeCard.gid
            step: -1
        }
        PlasmaComponents3.Label {
            text: gaugeCard.cardValue
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(13, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
        }
        PageArrows {
            view: gaugeCard.view
            cardId: gaugeCard.gid
            step: 1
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
        title: gaugeCard.cardTitle
        iconInfo: view.showIconFor(gaugeCard.gid) ? view.resolveIcon(gaugeCard.gid) : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(gaugeCard.page ? gaugeCard.page.colour : gaugeCard.ginfo.color)
        valueText: gaugeCard.cardValue
        valueColor: view.valueColor
        bandText: gaugeCard.page ? gaugeCard.page.band : view.gaugeHelpers._gaugeBandText(gaugeCard.gid, gaugeCard.ginfo.key)
        bandColor: gaugeCard.page ? gaugeCard.page.colour : gaugeCard.ginfo.color
        subText: gaugeCard.page ? gaugeCard.page.sub : view.gaugeHelpers._gaugeSubText(gaugeCard.gid)
        subColor: view.themeTextColor
        infoText: gaugeCard.page ? gaugeCard.page.info : ""
        infoTitle: (gaugeCard.page && gaugeCard.page.info.length > 0) ? gaugeCard.page.label : ""
        infoWidth: 300
        infoNextToValue: true
        pageCount: view.pageCountFor(gaugeCard.gid)
        pageIndex: view.pageIndexFor(gaugeCard.gid)
        onPreviousRequested: view.setPageIndex(gaugeCard.gid, pageIndex - 1)
        onNextRequested: view.setPageIndex(gaugeCard.gid, pageIndex + 1)
        onPageSelected: function (i) {
            view.setPageIndex(gaugeCard.gid, i);
        }
        paintKey: gaugeCard.gid + "|" + (gaugeCard.page ? gaugeCard.page.key + "|" + gaugeCard.page.v + "|" + gaugeCard.page.v2 + "|" + view.weatherRoot.windDirection : gaugeCard.gv + "|" + gaugeCard.gv2) + "|" + view.isDark + "|" + gaugeCard.gImperial + "|" + gaugeCard.gTempUnit + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            var p = gaugeCard.page;
            var args = {
                v: p ? p.v : gaugeCard.gv,
                v2: p ? p.v2 : gaugeCard.gv2,
                isDark: view.isDark,
                text: String(view.themeTextColor),
                imperial: gaugeCard.gImperial,
                tempUnit: gaugeCard.gTempUnit
            };
            if (p && p.gauge === "scale") {
                args.min = p.min;
                args.max = p.max;
                args.zones = p.zones;
                args.ticks = p.ticks;
                args.scene = p.key;
                ScaleGauge.draw(ctx, w, h, args);
            } else {
                view.gaugeHelpers._gaugeDraw(p ? p.gauge : gaugeCard.gid, ctx, w, h, args);
            }
        }
        onCollapseRequested: view._setGaugeExpanded(gaugeCard.gid, false)
    }
}
