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
 * HourlyGraphs.qml - Hourly graphs of one expanded day (temperature, precipitation, wind ... stacked, with the sunrise / sunset marks)
 *
 * Was an inline block of ForecastView.qml; moved here unchanged except for the scope it used to inherit:
 *   fview      the ForecastView (was `forecastRoot`)
 *   dayItem   the day delegate this item sits in (dataIndex, _dayHourlyData, ... were bare names)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasmoid
import "../../components"
import "../../store"

Item {
    id: graphsRoot
    required property var fview
    required property var dayItem

    // the panel is as tall as the chart plus its margins
    implicitHeight: hourlyStack.mainItem ? hourlyStack.implicitHeight + 16 + _barH : 0
    // all graphs are loaded: only then the panel takes the chart's own height
    // (it keeps the height of the last chart until then, so nothing jumps)
    readonly property bool ready: hourlyStack.ready
    readonly property real fullHeight: hourlyStack.implicitHeight + 16 + _barH
    // the zoom bar above the graphs (as the daily graphs have): only with enough hours to zoom into
    readonly property bool _hasBar: _data.items.length > 3
    readonly property real _barH: _hasBar ? hourlyBar.implicitHeight + 2 : 0
    // what a chart with this many graphs measured last time
    readonly property string _heightKey: _metrics.length + (_showMain ? "" : "x")
    readonly property real expectedHeight: fview._hourlyGuessByCount[_heightKey] || 0
    function _remember() {
        if (!ready || fullHeight <= 0)
            return;
        fview._hourlyGraphGuess = fullHeight;
        var m = Object.assign({}, fview._hourlyGuessByCount);
        m[_heightKey] = fullHeight;
        fview._hourlyGuessByCount = m;
    }
    onReadyChanged: _remember()
    onFullHeightChanged: _remember()

    // chart data of this day (rebuilt when the hourly data change)
    readonly property var _data: fview._hourlyChartData(dayItem._dayHourlyData, dayItem.dataIndex, dayItem._daySunriseText, dayItem._daySunsetText, (fview.weatherRoot && fview.weatherRoot.dailyData[dayItem.dataIndex] ? fview.weatherRoot.dailyData[dayItem.dataIndex].dateStr : "") || "")
    // the graphs below the temperature graph
    readonly property var _metrics: fview._metricList(_data.items, true)
    // the temperature graph (with its icons and precipitation strip) can be
    // switched off; it stays when there is no other graph
    readonly property bool _showMain: Cfg.of(Plasmoid.id).forecastHourlyShowTemp !== false || _metrics.length === 0
    readonly property int _mainIndex: fview._mainIndexFor(_metrics, true)
    // what the combined graph lists on hover (the amount is left out when the strip shows it)
    readonly property var _detailMetrics: _metrics.filter(function (m) {
        return m.key !== "precipSum" || graphsRoot._data.percent || !fview._hourlyShowPrecipProb;
    })
    readonly property bool _ownPrecip: {
        for (var i = 0; i < _metrics.length; ++i)
            if (_metrics[i].key === "precipSum")
                return true;
        return false;
    }

    // What the chart asks for: formatted values and labels
    QtObject {
        id: hourlyAdapter
        function _temp(c) {
            return fview._isNum(c) && fview.weatherRoot ? fview.weatherRoot.tempValue(c) : "--";
        }
        function _precip(v) {
            if (!fview._isNum(v) || !fview.weatherRoot)
                return "--";
            return graphsRoot._data.percent ? Math.round(v) + "%" : fview.weatherRoot.precipSumText(v);
        }
        function _date(key, entry) {
            return entry ? entry.hourText : (key || "--");
        }
        function _day(key, longName, entry) {
            return entry ? entry.titleText : (key || "--");
        }
    }

    // Zoom in / out / restore (the same buttons as above the daily graphs)
    RowLayout {
        id: hourlyBar
        x: 10
        y: 6
        width: parent.width - 20
        visible: graphsRoot._hasBar && hourlyStack._on
        spacing: 2

        PlasmaComponents3.Label {
            Layout.fillWidth: true
            elide: Text.ElideRight
            color: fview.themeTextColor
            opacity: 0.7
            font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
            text: {
                var c = hourlyStack.mainItem;
                var it = graphsRoot._data.items;
                if (c && c.zoomed === true && it.length > 0) {
                    var a = it[Math.min(c.visibleFirst, it.length - 1)];
                    var b = it[Math.min(c.visibleLast, it.length - 1)];
                    return a && b ? a.hourText + " – " + b.hourText : "";
                }
                return i18n("Click an hour to see it in detail. Double-click the graph to zoom in");
            }
        }
        PlasmaComponents3.ToolButton {
            icon.name: "zoom-out"
            display: PlasmaComponents3.AbstractButton.IconOnly
            enabled: !!hourlyStack.mainItem && hourlyStack.mainItem.zoomed === true
            onClicked: hourlyStack.mainItem.zoomOut()
            PlasmaComponents3.ToolTip.visible: hovered
            PlasmaComponents3.ToolTip.text: i18n("Zoom out")
            Accessible.name: i18n("Zoom out")
        }
        PlasmaComponents3.ToolButton {
            icon.name: "zoom-in"
            display: PlasmaComponents3.AbstractButton.IconOnly
            enabled: !!hourlyStack.mainItem && hourlyStack.mainItem.canZoomIn === true
            onClicked: hourlyStack.mainItem.zoomIn()
            PlasmaComponents3.ToolTip.visible: hovered
            PlasmaComponents3.ToolTip.text: i18n("Zoom in (or double-click the graph, or hold Ctrl and scroll the mouse wheel)")
            Accessible.name: i18n("Zoom in")
        }
        PlasmaComponents3.ToolButton {
            icon.name: "zoom-original"
            display: PlasmaComponents3.AbstractButton.IconOnly
            enabled: !!hourlyStack.mainItem && hourlyStack.mainItem.zoomed === true
            onClicked: hourlyStack.mainItem.resetZoom()
            PlasmaComponents3.ToolTip.visible: hovered
            PlasmaComponents3.ToolTip.text: i18n("Restore")
            Accessible.name: i18n("Restore")
        }
    }

    ForecastChartStack {
        id: hourlyStack
        x: 10
        y: 8 + graphsRoot._barH
        width: parent.width - 20
        active: true
        opacity: ready ? 1 : 0
        chartSource: fview._chartSource
        glyphFont: fview._wiFontFamily
        dotsEnabled: Cfg.of(Plasmoid.id).forecastHourlyGraphDots
        view: hourlyAdapter
        days: graphsRoot._data.items
        metrics: graphsRoot._metrics
        showMain: graphsRoot._showMain
        combined: fview.hourlyCombined
        selectable: true
        onDaySelected: function (i) {
            var it = graphsRoot._data.items[i];
            if (it && it.entry)
                fview.openHour(it.entry);
        }
        detailMetrics: graphsRoot._detailMetrics
        mainIndex: graphsRoot._mainIndex
        outerFlickable: fview._outerFlickable
        outerScroll: fview._scrollParentVertically
        minZoomDays: 6
        markers: graphsRoot._data.markers
        shadeBefore: graphsRoot._data.shadeBefore
        // the widest time label ("12:00 PM" in a 12-hour locale)
        labelSampleText: {
            var wide = new Date();
            wide.setHours(12, 0, 0, 0);
            return fview.weatherRoot ? fview.weatherRoot.formatTimeObj(wide) : "";
        }
        onChartStatus: function (loader) {
            fview._onChartStatus(loader);
        }
        configureMain: function (item) {
            // a binding: the color chosen in the settings applies at once
            item.seriesDefs = Qt.binding(function () {
                return [
                    {
                        key: "tempC",
                        color: fview._hourlyGraphColors.temp || item.highColor,
                        label: i18n("Temperature")
                    }
                ];
            });
            item.showIcons = true;
            item.iconSize = fview._graphIconSize;
            item.iconAt = function (i) {
                var d = graphsRoot._data.items[i];
                return d ? fview.resolveConditionIcon(d.code, d.isNight, fview.iconSz) : null;
            };
            item.precipPercent = Qt.binding(function () {
                return graphsRoot._data.percent;
            });
            item.precipLegend = Qt.binding(function () {
                return graphsRoot._data.percent ? i18n("Chance of precipitation") : i18nc("@label chart legend", "Precipitation");
            });
            // the strip is the "Precip." switch of the hourly settings; the amount of
            // precipitation has a graph of its own: the strip stays only when it
            // shows the chance of precipitation instead
            item.showPrecip = Qt.binding(function () {
                return fview._hourlyShowPrecipProb && (graphsRoot._data.percent || !graphsRoot._ownPrecip || fview.hourlyCombined);
            });
            // the color of the bars, chosen in the settings
            item.precipColor = Qt.binding(function () {
                return fview._hourlyGraphColors.precipprob || "#26c6da";
            });
        }
    }

    PlasmaComponents3.Label {
        anchors.centerIn: parent
        width: parent.width - 24
        visible: fview._chartSource === ""
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        color: fview.themeTextColor
        opacity: 0.7
        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
        text: i18n("The chart needs the Qt Graphs or the KDE Quick Charts QML module.")
    }
}
