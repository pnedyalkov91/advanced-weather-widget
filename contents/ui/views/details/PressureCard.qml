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
 * PressureCard.qml - Barometer card with the pressure tendency (cards mode, expandable)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "../../js/core/weather.js" as W
import "../../js/gauges/barometerGauge.js" as BarometerGauge
import "../../components"
import "../../store"

Item {
    id: pressureCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    // Collapsed header: label, then  < level  value >  (like the Alerts header -
    // the arrows flip between sea-level and station pressure), then the expand chevron
    RowLayout {
        id: pressureHeader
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
            iconInfo: view.showIconFor("pressure") ? view.resolveIcon("pressure") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("pressure"))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            id: pressureTitle
            text: view.labelFor("pressure") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            elide: Text.ElideRight
            // takes the free room, and gives it up first when the row is narrow
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
        }

        // Left arrow: back to sea level (dimmed on the first page)
        Item {
            visible: pressureCard.showSwitch
            implicitWidth: 16
            implicitHeight: 16
            Layout.alignment: Qt.AlignVCenter
            opacity: pressureCard.stationMode ? 0.75 : 0.20
            Layout.rightMargin: -4
            Kirigami.Icon {
                anchors.fill: parent
                source: "arrow-left"
            }
            MouseArea {
                anchors.fill: parent
                anchors.margins: -3
                cursorShape: pressureCard.stationMode ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: if (pressureCard.stationMode)
                    view._setPressureStationMode(false)
            }
        }
        // which level the value is for ("sea level", the usual one, is left out when the row is too narrow)
        PlasmaComponents3.Label {
            id: pressureModeLabel
            // icon, arrows, chevron and spacing take about iconSize + 86
            visible: pressureCard.stationMode || pressureHeader.width >= pressureTitle.implicitWidth + implicitWidth + pressureValueLabel.implicitWidth + view.iconSize + 86
            text: pressureCard.modeName
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(10, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            id: pressureValueLabel
            text: view.weatherRoot ? view.weatherRoot.pressureValue(view.weatherRoot.pressureHpa) : "--"
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(13, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
        }
        // Right arrow: on to station pressure (dimmed on the last page)
        Item {
            visible: pressureCard.showSwitch
            implicitWidth: 16
            implicitHeight: 16
            Layout.alignment: Qt.AlignVCenter
            opacity: pressureCard.stationMode ? 0.20 : 0.75
            Layout.leftMargin: -4
            Kirigami.Icon {
                anchors.fill: parent
                source: "arrow-right"
            }
            MouseArea {
                anchors.fill: parent
                anchors.margins: -3
                cursorShape: !pressureCard.stationMode ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: if (!pressureCard.stationMode)
                    view._setPressureStationMode(true)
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
        anchors.top: pressureHeader.top
        anchors.left: pressureHeader.left
        anchors.right: pressureHeader.right
        height: pressureHeader.height
        cursorShape: Qt.PointingHandCursor
        onClicked: view._pressureExpanded = !cardItem._isArcExpanded
    }

    readonly property real hpa: view.weatherRoot ? view.weatherRoot.pressureHpa : NaN
    readonly property string pUnit: view.weatherRoot ? view.weatherRoot._pressureUnit() : "hPa"
    readonly property var pinfo: BarometerGauge.info(hpa, view.isDark)
    // Tendency: change over the last 3 h and where the pressure was then
    readonly property var tend: view.gaugeHelpers._pressureTendency()
    // switched off in the options: the trend line / the sea level <-> station switch
    readonly property bool showTendency: view.partShown("pressure", "tendency")
    readonly property bool showSwitch: view.partShown("pressure", "switch")
    readonly property var tendInfo: tend.ok && showTendency ? BarometerGauge.tendency(tend.d3) : ({
            key: "",
            dir: 0
        })
    readonly property real prevHpa: (showTendency && tend.ok && !isNaN(hpa)) ? hpa - tend.d3 : NaN
    // Two pages: sea level or station / ground level. The page is the persisted setting
    // Cfg.of(Plasmoid.id).pressureMode (see root._setPressureStationMode), so it is
    // kept across restarts. The dial itself (position, colours, Low / Normal / High)
    // always works on the sea-level pressure so it means the same at any altitude; on
    // the station page the numbers shown - value, scale labels, tendency - are scaled
    // to the station level.
    readonly property bool stationMode: view.weatherRoot ? view.weatherRoot.pressureStationMode : false
    readonly property string modeName: stationMode ? i18n("Station") : i18n("Sea level")
    readonly property real pScale: (stationMode && view.weatherRoot) ? view.weatherRoot.pressureStationRatio : 1
    // Tick labels in the display unit (hPa / inHg / mmHg ...)
    readonly property var tickLabels: {
        var out = [];
        for (var i = 0; i < BarometerGauge.TICKS.length; i++)
            out.push(W.formatPressureValue(BarometerGauge.TICKS[i] * pressureCard.pScale, pressureCard.pUnit));
        return out;
    }
    // What the info tooltip says about the selected mode
    readonly property string modeInfo: {
        var wr = view.weatherRoot;
        if (!wr)
            return "";
        if (!pressureCard.stationMode)
            return i18n("Showing sea-level pressure: the pressure reduced to sea level, as used in weather reports and forecasts.");
        var s = i18n("Showing station pressure: the air pressure at your location's altitude, like a barometer on your wall would read. The dial and the Low / Normal / High label still follow the sea-level equivalent.");
        if (wr.pressureStationIsNative)
            return s + "<br><br>" + i18n("The value comes straight from the weather provider.");
        var alt = Math.round(Cfg.of(Plasmoid.id).altitude);
        if (alt === 0)
            return s + "<br><br>" + i18n("Your altitude is not set (0 m), so it is the same as the sea-level pressure. Set the altitude in the location settings.");
        return s + "<br><br>" + i18n("Calculated from the sea-level pressure for your altitude (%1 m).", alt);
    }

    // Expanded: barometer dial + overlay + collapse button
    ExpandedGauge {
        visible: cardItem._isArcExpanded
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: view.labelFor("pressure") + " (" + pressureCard.modeName + ")"
        iconInfo: view.showIconFor("pressure") ? view.resolveIcon("pressure") : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(pressureCard.pinfo.color)
        valueText: view.weatherRoot ? view.weatherRoot.pressureValue(pressureCard.hpa) : "--"
        valueColor: view.valueColor
        bandText: view.gaugeHelpers._pressureBandText(pressureCard.pinfo.key)
        bandColor: pressureCard.pinfo.color
        subText: !pressureCard.showTendency ? "" : pressureCard.tend.ok ? (view.gaugeHelpers._tendencyText(pressureCard.tendInfo.key) + " \u00B7 " + view.gaugeHelpers._pressureDeltaText(pressureCard.tend.d3 * pressureCard.pScale, pressureCard.pUnit)) : i18n("Tendency: collecting data")
        subColor: pressureCard.showTendency && pressureCard.tend.ok ? BarometerGauge.tendencyColor(pressureCard.tendInfo.dir, view.isDark) : view.themeTextColor
        infoTitle: pressureCard.showTendency ? i18n("Pressure tendency") : view.labelFor("pressure")
        infoText: {
            var parts = [];
            if (pressureCard.showTendency)
                parts.push(pressureCard.tend.ok ? i18n("Change over the last 3 hours, worked out from the readings the widget has collected. The open ring on the dial marks the pressure 3 hours ago.") : i18n("The widget collects pressure readings as it updates; about an hour of readings is needed to work out the trend."));
            if (pressureCard.modeInfo.length > 0)
                parts.push(pressureCard.modeInfo);
            if (pressureCard.showSwitch && pressureCard.modeInfo.length > 0)
                parts.push(i18n("Use the arrows or the dots below to switch between sea-level and station pressure."));
            return parts.join("<br><br>");
        }
        infoWidth: 300
        // the info icon sits right after the value
        infoNextToValue: true
        // two pages (sea level / station), switched with < > or the dots
        pageCount: pressureCard.showSwitch ? 2 : 1
        pageIndex: pressureCard.stationMode ? 1 : 0
        onPreviousRequested: view._setPressureStationMode(false)
        onNextRequested: view._setPressureStationMode(true)
        onPageSelected: function (i) {
            view._setPressureStationMode(i === 1);
        }
        paintKey: pressureCard.hpa + "|" + pressureCard.prevHpa + "|" + pressureCard.pUnit + "|" + pressureCard.pScale + "|" + view.isDark + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            BarometerGauge.draw(ctx, w, h, {
                v: pressureCard.hpa,
                isDark: view.isDark,
                text: String(view.themeTextColor),
                labels: pressureCard.tickLabels,
                prev: pressureCard.prevHpa,
                trendDir: pressureCard.tendInfo.dir
            });
        }
        onCollapseRequested: view._pressureExpanded = false
    }
}
