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
 * HistoryChartGraphs.qml - the history / forecast chart drawn with Qt Graphs: a GraphsView
 * with one smoothed LineSeries per temperature (the curve is made by js/core/chartMath.js),
 * the precipitation bars and the dots. Everything else (grid, labels, hover, zoom, the
 * interface) is HistoryChartBase.qml.
 *
 * Only loaded through a Loader (see HistoryView.qml, ForecastView.qml, SimpleView.qml):
 * when the Qt Graphs QML module is missing or too old to compile this file, the Loader
 * reports an error and the view falls back to HistoryChartKQC.qml.
 */

import QtQuick
import QtGraphs as Graphs
import org.kde.kirigami as Kirigami
import "../../js/core/chartMath.js" as ChartMath

HistoryChartBase {
    id: root

    function _lineWidth(i) {
        if (i >= seriesDefs.length)
            return 3;
        return seriesDefs[i].width || (seriesDefs[i].key === "meanC" ? 2 : 3);
    }

    function rebuild() {
        var slots = [series0, series1, series2, series3, series4];
        for (var a = 0; a < slots.length; ++a) {
            slots[a].clear();
            if (a >= root.seriesDefs.length)
                continue;
            var key = root.seriesDefs[a].key;
            var xs = [], ys = [];
            for (var i = 0; i < root.days.length; ++i) {
                var v = root.days[i][key];
                // Days without data are skipped, so the line bridges the gap.
                if (typeof v === "number" && isFinite(v)) {
                    xs.push(i);
                    ys.push(v);
                }
            }
            var c = ChartMath.smooth(xs, ys, ChartMath.samplesPerSegment(xs.length));
            for (var k = 0; k < c.x.length; ++k)
                slots[a].append(c.x[k], c.y[k]);
        }
    }
    // The data and the series definitions are set one after the other (the Forecast tab
    // sets its own definitions right after the data): build the lines once, afterwards,
    // rather than once for each - and never fill a line with the wrong data first.
    Timer {
        id: rebuildTimer
        interval: 0
        running: true
        onTriggered: root.rebuild()
    }
    Connections {
        target: root
        function onDaysChanged() {
            rebuildTimer.restart();
        }
        function onSeriesDefsChanged() {
            rebuildTimer.restart();
        }
    }

    // ── Qt Graphs: the temperature splines ─────────────────
    // Always viewport-sized; scrolling just moves the x range.
    Graphs.GraphsView {
        id: gv
        x: 0
        y: root.plotArea.gvY
        width: root.plotArea.vw
        height: root.plotArea.gvH
        marginLeft: 0
        marginRight: 0
        marginTop: 0
        marginBottom: 0

        // The view does not clip the plot area; clip here so lines
        // never spill over neighbouring items.
        clip: true

        theme: Graphs.GraphsTheme {
            gridVisible: false
            backgroundVisible: false
            plotAreaBackgroundVisible: false
        }

        axisX: Graphs.ValueAxis {
            visible: false
            lineVisible: false
            min: (root.plotScroller.contentX - root.plotArea.pad) / root.plotArea.step
            max: (root.plotScroller.contentX + root.plotArea.vw - root.plotArea.pad) / root.plotArea.step
        }
        axisY: Graphs.ValueAxis {
            visible: false
            lineVisible: false
            // The view is `marginV` taller than the plot at both ends: a line along the
            // highest / lowest grid line is then drawn whole, not cut in half by the
            // edge of the plot root.plotArea.
            readonly property real _pad: root.tempPlotH > 0 ? (root.tempScale.hi - root.tempScale.lo) * root.marginV / root.tempPlotH : 0
            min: root.tempScale.lo - _pad
            max: root.tempScale.hi + _pad
        }

        // Five slots; the ones beyond root.seriesDefs stay empty and hidden. The points are
        // the smoothed curve (root.plotArea.rebuild), so these are plain lines.
        Graphs.LineSeries {
            id: series0
            visible: root.style === "line" && root.nSeries > 0
            color: root.nSeries > 0 ? root.seriesDefs[0].color : "transparent"
            width: root._lineWidth(0)
        }
        Graphs.LineSeries {
            id: series1
            visible: root.style === "line" && root.nSeries > 1
            color: root.nSeries > 1 ? root.seriesDefs[1].color : "transparent"
            width: root._lineWidth(1)
        }
        Graphs.LineSeries {
            id: series2
            visible: root.style === "line" && root.nSeries > 2
            color: root.nSeries > 2 ? root.seriesDefs[2].color : "transparent"
            width: root._lineWidth(2)
        }
        Graphs.LineSeries {
            id: series3
            visible: root.style === "line" && root.nSeries > 3
            color: root.nSeries > 3 ? root.seriesDefs[3].color : "transparent"
            width: root._lineWidth(3)
        }
        Graphs.LineSeries {
            id: series4
            visible: root.style === "line" && root.nSeries > 4
            color: root.nSeries > 4 ? root.seriesDefs[4].color : "transparent"
            width: root._lineWidth(4)
        }
    }

    // ── precipitation bars ─────────────────────────────────
    Repeater {
        model: root.dayCount > 1 && root.showPrecip ? root.days : []
        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property real bw: Math.max(1, Math.min(root.plotArea.step * 0.62, 14))
            readonly property bool has: isFinite(modelData.precipMm) && modelData.precipMm > 0
            readonly property real bx: root.plotArea.xOf(index) - bw / 2
            visible: has && bx + bw > 0 && bx < root.plotArea.vw
            x: bx
            width: bw
            height: has ? Math.max(1, modelData.precipMm / root.precipMax * root.precipPlotH) : 0
            y: root.plotArea.precipBottom - height
            radius: Math.min(2, bw / 2)
            color: root.precipColor
            opacity: root.hoverIndex < 0 || root.hoverIndex === index ? 0.9 : 0.55
        }
    }


    Repeater {
        model: (root.plotPinned.showDots || !!root.glyphAt) && root.style === "line" ? root.seriesDefs : []
        delegate: Repeater {
            id: dotSeries
            required property var modelData
            model: root.days
            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property real v: typeof modelData[dotSeries.modelData.key] === "number" ? modelData[dotSeries.modelData.key] : NaN
                readonly property real cx: root.plotArea.xOf(index)
                readonly property string glyph: root.glyphAt ? (root.glyphAt(index, modelData) || "") : ""
                visible: isFinite(v) && cx > -width && cx < root.plotArea.vw + width && (glyph !== "" ? index % root.plotPinned.glyphStride === 0 : root.plotPinned.showDots)
                width: root.plotPinned.dotSize
                height: width
                radius: width / 2
                x: cx - width / 2
                y: isFinite(v) ? root.plotArea.yOf(v) - height / 2 : 0
                color: glyph !== "" ? "transparent" : dotSeries.modelData.color
                border.width: glyph !== "" ? 0 : 1
                border.color: Kirigami.Theme.backgroundColor
                HistoryChartBase.GlyphInk {
                    anchors.centerIn: parent
                    visible: parent.glyph !== ""
                    glyph: parent.glyph
                    family: root.glyphFont
                    pixelSize: root.plotPinned.glyphSize
                    color: dotSeries.modelData.color
                    backdrop: root.glyphBackdrop
                }
            }
        }
    }
}
