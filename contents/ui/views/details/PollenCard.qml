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
 * PollenCard.qml - Pollen card (cards mode, expandable)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/gauges/pollenGauge.js" as PollenGauge
import "../../js/environment/pollen.js" as Pollen
import "../../components"

Item {
    id: pollenCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    // Computed once at root level to avoid per-delegate re-evaluation
    readonly property var entries: view.pollenEntries
    readonly property var dominant: view.pollenDominant

    function pollenName(key) {
        switch (key) {
        case "alder":
            return i18n("Alder");
        case "birch":
            return i18n("Birch");
        case "grass":
            return i18n("Grass");
        case "mugwort":
            return i18n("Mugwort");
        case "olive":
            return i18n("Olive");
        case "ragweed":
            return i18n("Ragweed");
        default:
            return key;
        }
    }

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
            iconInfo: view.showIconFor("pollen") ? view.resolveIcon("pollen") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("pollen"))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: view.labelFor("pollen") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }

        // Dominant pollen info
        Rectangle {
            visible: pollenCard.dominant !== null
            width: 10
            height: 10
            radius: 2
            color: pollenCard.dominant ? Pollen.colorForValue(pollenCard.dominant.value) : "transparent"
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: {
                if (!pollenCard.dominant)
                    return "--";
                var d = pollenCard.dominant;
                return pollenCard.pollenName(d.key) + ": " + i18n(Pollen.labelForValue(d.value)) + " (" + d.value.toFixed(1) + " " + i18n("grains/m³") + ")";
            }
            color: pollenCard.dominant ? view.bandTextColor(Pollen.bandForValue(pollenCard.dominant.value)) : view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
            elide: Text.ElideRight
            Layout.alignment: Qt.AlignVCenter
        }

        // Expand chevron
        Item {
            visible: !view.isList && view._anyPollenVisible()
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
                onClicked: view._pollenExpanded = true
            }
        }
    }

    // ── Expanded view: one dial per pollen type, switched with < > ──
    // Pages = the types enabled in the settings that have a reading.
    // The scale (position, colour zones, ticks) comes from pollen.js.
    readonly property var pages: pollenCard.entries.filter(function (e) {
        return view._pollenItemVisible(e.key);
    })
    property int page: 0
    readonly property int safePage: Math.min(Math.max(0, page), Math.max(0, pages.length - 1))
    readonly property var cur: pages.length > 0 ? pages[safePage] : null
    readonly property var curBand: cur ? Pollen.bandForValue(cur.value) : null
    readonly property real curT: cur ? Pollen.scalePercent(cur.value) / 100 : NaN
    readonly property var scaleZones: {
        function p(v) {
            return Pollen.scalePercent(v) / 100;
        }
        return [
            {
                from: 0,
                to: p(2.5),
                color: String(Qt.color(Pollen.colorForValue(1.2)))
            },
            {
                from: p(2.5),
                to: p(4.9),
                color: String(Qt.color(Pollen.colorForValue(3.7)))
            },
            {
                from: p(4.9),
                to: p(7.3),
                color: String(Qt.color(Pollen.colorForValue(6.1)))
            },
            {
                from: p(7.3),
                to: 1,
                color: String(Qt.color(Pollen.colorForValue(9.6)))
            }
        ];
    }
    readonly property var scaleTicks: {
        var vals = [0, 2.5, 4.9, 7.3, 12];
        var out = [];
        for (var i = 0; i < vals.length; i++)
            out.push({
                t: Pollen.scalePercent(vals[i]) / 100,
                label: String(vals[i])
            });
        return out;
    }

    ExpandedGauge {
        visible: cardItem._isArcExpanded
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: view.labelFor("pollen")
        iconInfo: view.showIconFor("pollen") ? view.resolveIcon("pollen") : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(pollenCard.curBand ? view.bandTextColor(pollenCard.curBand) : view.accentFor("pollen"))
        valueText: pollenCard.cur ? (pollenCard.cur.value.toFixed(1) + " " + i18n("grains/m³")) : "--"
        valueColor: view.valueColor
        bandText: pollenCard.curBand ? i18n(pollenCard.curBand.label) : ""
        bandColor: view.bandTextColor(pollenCard.curBand)
        subText: pollenCard.cur ? pollenCard.pollenName(pollenCard.cur.key) : ""
        subColor: view.themeTextColor
        pageCount: pollenCard.pages.length
        pageIndex: pollenCard.safePage
        onPreviousRequested: pollenCard.page = pollenCard.safePage - 1
        onNextRequested: pollenCard.page = pollenCard.safePage + 1
        onPageSelected: function (i) {
            pollenCard.page = i;
        }
        infoText: pollenCard.curBand ? i18n(pollenCard.curBand.description) : ""
        infoWidth: 260
        paintKey: (pollenCard.cur ? pollenCard.cur.key : "") + "|" + pollenCard.curT + "|" + view.isDark + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            PollenGauge.draw(ctx, w, h, {
                t: pollenCard.curT,
                bandColor: pollenCard.curBand ? pollenCard.curBand.color : "#8BC34A",
                zones: pollenCard.scaleZones,
                key: pollenCard.cur ? pollenCard.cur.key : "",
                ticks: pollenCard.scaleTicks,
                isDark: view.isDark,
                text: String(view.themeTextColor)
            });
        }
        onCollapseRequested: view._pollenExpanded = false
    }

    // No reading at all for this location
    PlasmaComponents3.Label {
        visible: cardItem._isArcExpanded && pollenCard.entries.length === 0
        anchors.top: parent.top
        anchors.topMargin: 12
        anchors.horizontalCenter: parent.horizontalCenter
        width: parent.width - 90
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: i18n("Pollen data not available for this location.")
        color: view.themeDisabledTextColor
        font: view.weatherRoot ? view.weatherRoot.wf(10, false) : Qt.font({})
    }
}
