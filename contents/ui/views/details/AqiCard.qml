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
 * AqiCard.qml - Air-quality card (cards mode, expandable)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/gauges/aqiGauge.js" as AqiGauge
import "../../js/environment/airQuality.js" as AQI
import "../../components"

Item {
    id: aqiCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    // Computed once at root level to avoid per-delegate re-evaluation
    readonly property var aqiDisplays: view.aqiRootDisplays
    readonly property var _visibleDisplays: aqiCard.aqiDisplays.filter(function (d) {
        return !isNaN(d.value);
    })
    readonly property var pollutants: view.aqiRootPollutants

    // Why there is no reading, when the selected provider has none ("" otherwise)
    readonly property bool _hasData: _visibleDisplays.length > 0 || pollutants.some(function (p) {
        return !isNaN(p.value);
    })
    readonly property string _status: view.weatherRoot ? view.weatherRoot.airQualityStatus : ""
    readonly property string shortNote: (!_hasData && view.weatherRoot) ? view.weatherRoot.environmentShortNote(_status) : ""
    readonly property string note: (!_hasData && view.weatherRoot) ? view.weatherRoot.environmentNote("air", _status) : ""

    // ── Collapsed header row ──────────────────────────────
    RowLayout {
        anchors {
            fill: parent
            leftMargin: 10
            rightMargin: 10
        }
        height: view.regularCardHeight
        spacing: 8
        visible: !cardItem._isArcExpanded

        WeatherIcon {
            iconInfo: view.showIconFor("airquality") ? view.resolveIcon("airquality") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("airquality"))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: view.labelFor("airquality") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }

        // One colored badge per active standard (1-3, from the
        // Misc tab's "show standards" switches; exactly 1 when
        // none of them are on).
        Row {
            Layout.alignment: Qt.AlignVCenter
            spacing: 10

            PlasmaComponents3.Label {
                visible: aqiCard._visibleDisplays.length === 0
                text: aqiCard.shortNote || "--"
                color: view.valueColor
                font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                    bold: true
                })
            }

            Repeater {
                model: aqiCard._visibleDisplays
                delegate: Row {
                    spacing: 4
                    Rectangle {
                        width: 10
                        height: 10
                        radius: 2
                        anchors.verticalCenter: parent.verticalCenter
                        color: modelData.band ? view.bandTextColor(modelData.band) : "transparent"
                    }
                    PlasmaComponents3.Label {
                        text: i18n(modelData.standardLabel) + ": " + Math.round(modelData.value)
                        color: modelData.band ? view.bandTextColor(modelData.band) : view.valueColor
                        font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                            bold: true
                        })
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }
        }

        // Expand chevron
        Item {
            visible: !view.isList && view._anyAqiVisible()
            implicitWidth: 14
            implicitHeight: 14
            Layout.alignment: Qt.AlignVCenter
            Kirigami.Icon {
                anchors.fill: parent
                source: "arrow-down"
                opacity: 0.45
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: view._aqiExpanded = true
            }
        }
    }

    // ── Expanded view: one dial per pollutant, switched with < > ──
    // Pages = the pollutants enabled in the settings. The scale (position,
    // band, ticks) comes from airQuality.js; aqiGauge.js only draws it.
    readonly property var pages: aqiCard.pollutants.filter(function (p) {
        return view._aqiItemVisible(p.key);
    })
    property int page: 0
    readonly property int safePage: Math.min(Math.max(0, page), Math.max(0, pages.length - 1))
    readonly property var cur: pages.length > 0 ? pages[safePage] : null
    readonly property bool curHasSi: cur !== null && !isNaN(cur.si)
    readonly property var curBand: curHasSi ? AQI.bandForSubIndex(cur.si) : null
    readonly property real curT: curHasSi ? AQI.scalePercent(cur.si, 100) / 100 : NaN
    readonly property var scaleTicks: {
        var vals = [0, 25, 50, 75, 100];
        var out = [];
        for (var i = 0; i < vals.length; i++)
            out.push({
                t: AQI.scalePercent(vals[i], 100) / 100,
                label: String(vals[i])
            });
        return out;
    }

    function pollutantName(key) {
        switch (key) {
        case "pm2_5":
            return i18n("Particulate Matter (PM2.5)");
        case "pm10":
            return i18n("Particulate Matter (PM10)");
        case "no2":
            return i18n("Nitrogen Dioxide (NO₂)");
        case "o3":
            return i18n("Ozone (O₃)");
        case "so2":
            return i18n("Sulfur Dioxide (SO₂)");
        case "co":
            return i18n("Carbon Monoxide (CO)");
        default:
            return key;
        }
    }

    ExpandedGauge {
        visible: cardItem._isArcExpanded
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: view.labelFor("airquality")
        iconInfo: view.showIconFor("airquality") ? view.resolveIcon("airquality") : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(aqiCard.curBand ? view.bandTextColor(aqiCard.curBand) : view.accentFor("airquality"))
        valueText: (aqiCard.cur && !isNaN(aqiCard.cur.value)) ? (aqiCard.cur.value.toFixed(1) + " " + i18n(AQI.unitFor(aqiCard.cur.key))) : "--"
        valueColor: view.valueColor
        bandText: aqiCard.curBand ? (i18n(aqiCard.curBand.shortLabel) + " · " + Math.round(aqiCard.cur.si)) : ""
        bandColor: view.bandTextColor(aqiCard.curBand)
        subText: aqiCard.cur ? aqiCard.pollutantName(aqiCard.cur.key) : ""
        subColor: view.themeTextColor
        pageCount: aqiCard.pages.length
        pageIndex: aqiCard.safePage
        onPreviousRequested: aqiCard.page = aqiCard.safePage - 1
        onNextRequested: aqiCard.page = aqiCard.safePage + 1
        onPageSelected: function (i) {
            aqiCard.page = i;
        }
        infoText: aqiCard.curBand ? i18n(aqiCard.curBand.description) : ""
        infoWidth: 260
        paintKey: (aqiCard.cur ? aqiCard.cur.key : "") + "|" + aqiCard.curT + "|" + (aqiCard.curHasSi ? aqiCard.cur.si : "") + "|" + view.isDark + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            AqiGauge.draw(ctx, w, h, {
                t: aqiCard.curT,
                si: aqiCard.curHasSi ? aqiCard.cur.si : NaN,
                bandColor: aqiCard.curBand ? aqiCard.curBand.color : "#4CAF50",
                key: aqiCard.cur ? aqiCard.cur.key : "",
                ticks: aqiCard.scaleTicks,
                isDark: view.isDark,
                text: String(view.themeTextColor)
            });
        }
        onCollapseRequested: view._aqiExpanded = false
    }

    // The selected provider has no air quality to show
    PlasmaComponents3.Label {
        visible: cardItem._isArcExpanded && aqiCard.note !== ""
        anchors.top: parent.top
        anchors.topMargin: 12
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - 90
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: aqiCard.note
        color: view.themeDisabledTextColor
        font: view.weatherRoot ? view.weatherRoot.wf(10, false) : Qt.font({})
    }
}
