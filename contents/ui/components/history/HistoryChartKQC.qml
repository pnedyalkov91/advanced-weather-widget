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
 * HistoryChartKQC.qml - fallback history / forecast chart drawn with KDE's KQuickCharts
 * (import org.kde.quickcharts, KDE Frameworks 6), used when the Qt Graphs module is not
 * available. Same look, interface and behaviour as HistoryChartGraphs.qml: only the drawing
 * differs (everything else is HistoryChartBase.qml):
 *   - the temperature lines are Charts.LineChart items, with the dots drawn here
 *   - the daily precipitation is one Charts.BarChart
 *
 * Why only a window of days is handed to KQuickCharts: LineChart builds its smoothed curve
 * with one point per 2 px of item width (and a scene-graph segment per 6 points), and it
 * recomputes everything whenever its geometry changes - even when it is only moved. A chart
 * as wide as the whole zoomed period (tens of thousands of pixels) therefore froze Plasma.
 * Now each LineChart / BarChart holds just the days in and around the view (never much wider
 * than the chart itself) and sits inside a plain Item that slides with the scroll position,
 * so scrolling moves one Item and never touches the KQuickCharts geometry. The dots are
 * drawn here, from the same coordinates.
 *
 * Only loaded through a Loader (see HistoryView.qml, ForecastView.qml, SimpleView.qml), and
 * only when the Qt Graphs chart could not be loaded.
 */

import QtQuick
import org.kde.kirigami as Kirigami
import org.kde.quickcharts as Charts
import "../../js/core/chartMath.js" as ChartMath

HistoryChartBase {
    id: root

    // ── Data for KQuickCharts ─────────────────────────────────────────────
    // A LineChart cannot skip a day, so each series is cut to the span between
    // its first and last day with data, and gaps inside that span are filled
    // linearly (the same straight bridge the Qt Graphs chart draws).
    // `real[i]` tells whether entry i is a measured value (dots are drawn only for those).
    function _series(ds, key) {
        var a = -1, b = -1;
        for (var i = 0; i < ds.length; ++i) {
            var v = ds[i][key];
            if (typeof v === "number" && isFinite(v)) {
                if (a < 0)
                    a = i;
                b = i;
            }
        }
        if (a < 0 || b <= a)
            return {
                start: Math.max(a, 0),
                count: a < 0 ? 0 : 1,
                values: [],
                real: []
            };
        var vals = [], real = [];
        var prev = a;
        for (var k = a; k <= b; ++k) {
            var x = ds[k][key];
            if (typeof x === "number" && isFinite(x)) {
                vals.push(x);
                real.push(true);
                prev = k;
            } else {
                var nx = k + 1;
                while (nx <= b && !(typeof ds[nx][key] === "number" && isFinite(ds[nx][key])))
                    ++nx;
                var y0 = ds[prev][key], y1 = ds[nx][key];
                vals.push(y0 + (y1 - y0) * (k - prev) / (nx - prev));
                real.push(false);
            }
        }
        return {
            start: a,
            count: b - a + 1,
            values: vals,
            real: real
        };
    }
    readonly property var seriesData: {
        var o = {};
        for (var i = 0; i < seriesDefs.length; ++i)
            o[seriesDefs[i].key] = _series(days, seriesDefs[i].key);
        return o;
    }
    // Daily precipitation for the BarChart (missing days count as 0)
    readonly property var precipArray: {
        var out = [];
        for (var i = 0; i < days.length; ++i)
            out.push(isFinite(days[i].precipMm) ? days[i].precipMm : 0);
        return out;
    }

    // The days KQuickCharts is given: the ones in view plus a few either
    // side. The count only depends on the zoom, so while panning the
    // charts keep their size and only the data shifts by whole days.
    readonly property int winCount: Math.min(root.dayCount, Math.ceil(root.plotArea.vw / root.plotArea.step) + 4)
    readonly property int winFirst: root.dayCount > 0 ? Math.max(0, Math.min(root.dayCount - winCount, Math.floor((root.plotScroller.contentX - root.plotArea.pad) / root.plotArea.step) - 1)) : 0
    readonly property int winLast: winFirst + winCount - 1

    // ── hover column ───────────────────────────────────────
    // (a BarChart cannot dim a single bar, so the hovered day gets a band)
    Rectangle {
        visible: root.hoverIndex >= 0 && root.hoverIndex < root.dayCount
        x: root.plotArea.xOf(root.hoverIndex) - root.plotArea.step / 2
        y: root.plotArea.gvY
        width: root.plotArea.step
        height: root.plotArea.precipBottom - root.plotArea.gvY
        color: Kirigami.Theme.textColor
        opacity: 0.08
    }

    // ── KQuickCharts: the three temperature lines ──────────
    // One LineChart per series, holding only the days of the
    // window (root.winFirst … winLast) that the series covers. The
    // chart is the same size whatever the scroll position; its
    // holder Item slides, so point i sits exactly at root.plotArea.xOf(i)
    // and the y range is the plot's scale.
    Repeater {
        model: root.dayCount > 1 && root.style === "line" ? root.seriesDefs.slice(0, 3) : []
        delegate: Item {
            id: holder
            required property var modelData
            readonly property var sd: root.seriesData[modelData.key]
            // first / last day of this series inside the window
            readonly property int first: sd ? Math.max(sd.start, root.winFirst) : 0
            readonly property int last: sd ? Math.min(sd.start + sd.count - 1, root.winLast) : -1
            readonly property bool ok: !!sd && sd.count >= 2 && last > first
            // The curve is made here (a monotone smoothing that never goes above the
            // highest or below the lowest value, js/core/chartMath.js) and handed over as a
            // plain line, instead of LineChart's own `interpolate`, which overshoots.
            readonly property var curve: {
                if (!ok)
                    return [];
                var vals = sd.values.slice(first - sd.start, last - sd.start + 1);
                var xs = [];
                for (var i = 0; i < vals.length; ++i)
                    xs.push(i);
                return ChartMath.smooth(xs, vals, Math.max(1, Math.min(10, Math.ceil(root.plotArea.step / 6)))).y;
            }

            visible: ok
            x: root.plotArea.xOf(first)
            y: root.plotArea.py
            width: Math.max(1, (last - first) * root.plotArea.step)
            height: root.plotArea.ph

            Charts.LineChart {
                anchors.fill: parent
                interpolate: false
                lineWidth: holder.modelData.width || (holder.modelData.key === "meanC" ? 2.5 : 3)
                fillOpacity: 0
                yRange {
                    from: root.tempScale.lo
                    to: root.tempScale.hi
                    automatic: false
                }
                valueSources: [
                    Charts.ArraySource {
                        array: holder.curve
                    }
                ]
                colorSource: Charts.ArraySource {
                    array: [holder.modelData.color]
                }
            }
        }
    }

    // ── a dot per measured day (like the KDE weather applet) ──
    // Drawn here rather than by LineChart's pointDelegate, which
    // would be rebuilt whenever the chart is resized; left out
    // when the days are too close together.
    Repeater {
        model: (root.plotPinned.showDots || !!root.glyphAt) && root.dayCount > 1 && root.style === "line" ? root.seriesDefs : []
        delegate: Item {
            id: dotSet
            required property var modelData
            readonly property var sd: root.seriesData[modelData.key]

            Repeater {
                model: dotSet.sd ? root.winCount : 0
                delegate: Rectangle {
                    required property int index
                    readonly property int day: root.winFirst + index
                    readonly property int rel: day - dotSet.sd.start
                    readonly property string glyph: root.glyphAt && day >= 0 && day < root.days.length ? (root.glyphAt(day, root.days[day]) || "") : ""
                    visible: rel >= 0 && rel < dotSet.sd.count && dotSet.sd.real[rel] === true && (glyph !== "" ? day % root.plotPinned.glyphStride === 0 : root.plotPinned.showDots)
                    width: root.plotPinned.dotSize
                    height: width
                    radius: width / 2
                    x: root.plotArea.xOf(day) - width / 2
                    y: visible ? root.plotArea.yOf(dotSet.sd.values[rel]) - height / 2 : 0
                    color: glyph !== "" ? "transparent" : dotSet.modelData.color
                    border.width: glyph !== "" ? 0 : 1
                    border.color: Kirigami.Theme.backgroundColor
                    HistoryChartBase.GlyphInk {
                        anchors.centerIn: parent
                        visible: parent.glyph !== ""
                        glyph: parent.glyph
                        family: root.glyphFont
                        pixelSize: root.plotPinned.glyphSize
                        color: dotSet.modelData.color
                        backdrop: root.glyphBackdrop
                    }
                }
            }
        }
    }

    // ── precipitation bars (one BarChart, a slot per day) ───
    // Window of days only, like the lines; slot i is `step` wide
    // and centred on root.plotArea.xOf(i).
    Item {
        visible: root.dayCount > 1 && root.showPrecip
        x: root.plotArea.xOf(root.winFirst) - root.plotArea.step / 2
        y: root.plotArea.precipTop
        width: root.winCount * root.plotArea.step
        height: root.precipPlotH

        Charts.BarChart {
            anchors.fill: parent
            barWidth: Math.max(1, Math.min(root.plotArea.step * 0.62, 14))
            radius: Math.min(2, barWidth / 2)
            yRange {
                from: 0
                to: root.precipMax
                automatic: false
            }
            valueSources: [
                Charts.ArraySource {
                    array: root.precipArray.slice(root.winFirst, root.winFirst + root.winCount)
                }
            ]
            // same 0.9 opacity as the bars of the Qt Graphs chart
            colorSource: Charts.ArraySource {
                array: [Qt.alpha(root.precipColor, 0.9)]
            }
        }
    }

}
