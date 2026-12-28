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
            iconInfo: view.showIconFor("wind") ? view.resolveWindIcon() : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("wind"))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: windCard.cardTitle + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            elide: Text.ElideRight
            // takes the free room, and gives it up first when the arrows leave too little
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
        }
        PageArrows {
            view: windCard.view
            cardId: "wind"
            step: -1
        }
        PlasmaComponents3.Label {
            text: windCard.cardValue
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(13, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            visible: view.weatherRoot && !isNaN(view.weatherRoot.windDirection) && view.partShown("wind", "direction")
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
        PageArrows {
            view: windCard.view
            cardId: "wind"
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
    // the extra page the card is on (gusts, ...), null on the first one; all of them use the compass
    readonly property var page: view.extraPage("wind")
    readonly property real shownKmh: page ? page.v : wKmh
    readonly property string cardTitle: page ? page.label : view.labelFor("wind")
    readonly property string cardValue: page ? page.value : (view.weatherRoot ? view.weatherRoot.windValue(wKmh) : "--")

    // Expanded: compass on the left, speed / Beaufort band / bearing
    // on the right, collapse button top-right (shared ExpandedGauge).
    ExpandedGauge {
        visible: cardItem._isArcExpanded
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: windCard.cardTitle
        layoutMode: "side"
        iconInfo: view.showIconFor("wind") ? view.resolveWindIcon() : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(windCard.page ? windCard.page.colour : windCard.winfo.color)
        valueText: windCard.cardValue
        valueColor: view.valueColor
        bandText: windCard.page ? windCard.page.band : view.gaugeHelpers._windBandText(windCard.winfo.key)
        bandColor: windCard.page ? windCard.page.colour : windCard.winfo.color
        subText: windCard.page ? windCard.page.sub : (isNaN(windCard.wDir) || !view.partShown("wind", "direction") ? "" : (WindGauge.cardinal(windCard.wDir) + " " + Math.round(windCard.wDir) + "°"))
        subColor: view.themeTextColor
        infoText: windCard.page ? windCard.page.info : ""
        infoTitle: (windCard.page && windCard.page.info.length > 0) ? windCard.page.label : ""
        infoWidth: 300
        infoNextToValue: true
        pageCount: view.pageCountFor("wind")
        pageIndex: view.pageIndexFor("wind")
        onPreviousRequested: view.setPageIndex("wind", pageIndex - 1)
        onNextRequested: view.setPageIndex("wind", pageIndex + 1)
        onPageSelected: function (i) {
            view.setPageIndex("wind", i);
        }
        paintKey: windCard.shownKmh + "|" + windCard.wDir + "|" + view.isDark + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            WindGauge.draw(ctx, w, h, {
                v: windCard.shownKmh,
                dir: windCard.wDir,
                isDark: view.isDark,
                text: String(view.themeTextColor)
            });
        }
        onCollapseRequested: view._windExpanded = false
    }
}
