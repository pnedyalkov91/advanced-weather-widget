/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleHourlyGraph.qml - the "Graphs" layout of the hourly page of the Simple widget
 *
 * The same chart as the daily graph of the Simple widget (ForecastChartStack, one compact graph):
 * the temperature with a weather icon for every hour; pointing at an hour lists its wind, pressure, Kp, UV and visibility
 * (the "Show in forecast" switches of the settings, the same as the daily graph's).
 * Qt Graphs first, KDE Quick Charts when that module is missing.
 *
 *   chartItems   [{ dateStr, tempC, windKmh, windDeg, code, isNight, hourText, titleText }]
 */
import QtQuick
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "../../js/core/weather.js" as W
import "../../js/core/debug.js" as Dbg
import "../../components"
import "../../store"

Item {
    id: graph

    property var weatherRoot: null
    property var resolveConditionIconFn: null
    property var chartItems: []
    property string glyphFont: ""
    property real shadeBefore: -1

    readonly property bool ready: stack.ready
    implicitHeight: stack.implicitHeight

    readonly property string _graphsUrl: String(Qt.resolvedUrl("../../components/history/HistoryChartGraphs.qml"))
    readonly property string _kqcUrl: String(Qt.resolvedUrl("../../components/history/HistoryChartKQC.qml"))
    property string _chartSource: _graphsUrl

    function _isNum(v) {
        return typeof v === "number" && isFinite(v);
    }

    QtObject {
        id: adapter
        function _temp(c) {
            return graph._isNum(c) && graph.weatherRoot ? graph.weatherRoot.tempValue(c) : "--";
        }
        function _precip(v) {
            return "--";
        }
        function _date(key, entry) {
            return entry ? entry.hourText : (key || "--");
        }
        function _day(key, longName, entry) {
            return entry ? entry.titleText : (key || "--");
        }
    }

    // The details listed for the hour under the pointer: the "Show in forecast" switches of the Graphs layout
    // (the same ones as the daily graph; all on by default). A detail is listed when some hour has a value.
    readonly property bool _fcWind: Cfg.of(Plasmoid.id).simpleForecastShowWind !== false
    readonly property bool _fcPressure: Cfg.of(Plasmoid.id).simpleForecastShowPressure !== false
    readonly property bool _fcKp: Cfg.of(Plasmoid.id).simpleForecastShowKpIndex !== false
    readonly property bool _fcUv: Cfg.of(Plasmoid.id).simpleForecastShowUvIndex !== false
    readonly property bool _fcVis: Cfg.of(Plasmoid.id).simpleForecastShowVisibility !== false

    readonly property var _detailMetrics: {
        var items = graph.chartItems;
        var wr = graph.weatherRoot;
        var out = [];
        if (!wr)
            return out;
        function has(key) {
            for (var i = 0; i < items.length; ++i)
                if (graph._isNum(items[i][key]))
                    return true;
            return false;
        }
        if (graph._fcWind && has("windKmh"))
            out.push({
                key: "windKmh",
                label: i18n("Wind"),
                color: "#66bb6a",
                fmt: function (v) {
                    return wr.windValue(v);
                },
                glyph: function (i, entry) {
                    return entry && graph._isNum(entry.windDeg) ? W.windDirectionGlyph(entry.windDeg) : "";
                }
            });
        if (graph._fcPressure && has("pressureHpa"))
            out.push({
                key: "pressureHpa",
                label: i18n("Pressure"),
                color: "#ab47bc",
                pressureMode: wr.pressureStationMode ? "station" : "sea",
                fmt: function (v) {
                    return wr.pressureValue(v);
                }
            });
        if (graph._fcKp && has("kp"))
            out.push({
                key: "kp",
                label: i18n("Kp index (G scale)"),
                color: "#ffa726",
                fmt: function (v) {
                    return String(Math.round(v));
                },
                badge: function (i, key, v, e) {
                    return "Kp " + v.toFixed(1) + " (" + ((e && e.gScale) || "G0") + ")";
                }
            });
        if (graph._fcUv && has("uv"))
            out.push({
                key: "uv",
                label: i18n("UV index"),
                color: "#ffb300",
                fmt: function (v) {
                    return String(Math.round(v * 10) / 10);
                }
            });
        if (graph._fcVis && has("visibilityKm"))
            out.push({
                key: "visibilityKm",
                label: i18n("Visibility"),
                color: "#90a4ae",
                fmt: function (v) {
                    return wr.visibilityValue(v);
                }
            });
        return out;
    }

    ForecastChartStack {
        id: stack
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
        }
        active: true
        chartSource: graph._chartSource
        view: adapter
        days: graph.chartItems
        metrics: []
        showMain: true
        mainIndex: 0
        combined: true
        detailMetrics: graph._detailMetrics
        glyphFont: graph.glyphFont
        outerFlickable: null
        minZoomDays: 6
        shadeBefore: graph.shadeBefore
        labelSampleText: {
            var wide = new Date();
            wide.setHours(12, 0, 0, 0);
            return graph.weatherRoot ? graph.weatherRoot.formatTimeObj(wide) : "";
        }
        configureMain: function (chart) {
            chart.seriesDefs = Qt.binding(function () {
                return [
                    {
                        key: "tempC",
                        color: "#ff6e40",
                        label: i18n("Temperature")
                    }
                ];
            });
            chart.showIcons = true;
            chart.iconSize = Kirigami.Units.gridUnit * 2;
            chart.showPrecip = false;
            chart.iconAt = function (i) {
                var d = graph.chartItems[i];
                return d && graph.resolveConditionIconFn ? graph.resolveConditionIconFn(d.code, d.isNight, 48) : null;
            };
        }
        // Qt Graphs missing or too old: the KQuickCharts chart (a moment later: switching from inside
        // its own status change would be a binding loop)
        onChartStatus: function (loader) {
            if (loader.status !== Loader.Error || graph._chartSource !== graph._graphsUrl)
                return;
            Dbg.warn("Simple view", "Qt Graphs chart unavailable, using KDE Quick Charts");
            Qt.callLater(function () {
                graph._chartSource = graph._kqcUrl;
            });
        }
    }

    PlasmaComponents3.Label {
        anchors.centerIn: parent
        width: parent.width - 24
        visible: stack.chartSource === ""
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        opacity: 0.7
        text: i18n("The chart needs the Qt Graphs or the KDE Quick Charts QML module.")
    }
}
