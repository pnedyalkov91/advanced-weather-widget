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
 * DailyGraphBox.qml - Graph of all the days above the list (the daily trend with zoom controls)
 *
 * Was an inline block of ForecastView.qml; moved here unchanged except for the scope it used to inherit:
 *   fview      the ForecastView (was `forecastRoot`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasmoid
import "../../components"
import "../../js/core/weather.js" as W
import "../../store"

Item {
    id: dailyGraphBox
    required property var fview

    // all the graphs are loaded (or there is nothing to load): the layout switch waits for this
    readonly property bool chartReady: !dailyStack._on || dailyStack.ready

    width: parent.width
    visible: fview.dailyGraphs && fview._dailyChartDays.length > 1
    height: visible ? dailyGraphCol.implicitHeight + 12 : 0

    // What the chart asks for: formatted values and labels
    QtObject {
        id: dailyAdapter
        function _temp(c) {
            return fview._isNum(c) && fview.weatherRoot ? fview.weatherRoot.tempValue(c) : "--";
        }
        function _precip(mm) {
            return fview._isNum(mm) && fview.weatherRoot ? fview.weatherRoot.precipSumText(mm) : "--";
        }
        /** The axis labels follow Appearance > Misc > Date format exactly as it is set (a preset
         *  or a custom pattern, year included if the pattern has one). Only the two "Region
         *  default" choices, which have no pattern of their own, are shown as day and month. */
        function _date(ds, entry) {
            if (!fview.weatherRoot || !ds)
                return "--";
            var fmt = fview.weatherRoot.dateFormatSetting;
            if (fmt !== "locale-long" && fmt !== "locale-short" && fmt)
                return fview.weatherRoot.formatIsoDate(ds, true);
            var p = ds.substring(0, 10).split("-");
            if (p.length !== 3)
                return "--";
            return Qt.formatDate(new Date(parseInt(p[0], 10), parseInt(p[1], 10) - 1, parseInt(p[2], 10)), W.regionDayMonthPattern(Qt.locale().dateFormat(Locale.ShortFormat)));
        }
        function _day(ds, longName, entry) {
            if (!fview.weatherRoot || !ds)
                return "--";
            var name = i18n("Today");
            if (!entry || !fview._rowIsToday(entry.dataIndex)) {
                var parts = ds.split("-");
                name = parts.length === 3 ? Qt.locale().dayName(new Date(parts[0], parts[1] - 1, parts[2]).getDay(), Locale.LongFormat) : "";
            }
            // the weather condition follows the date
            var cond = entry && entry.code !== undefined && entry.code !== null ? fview.weatherRoot.weatherCodeToText(entry.code) : "";
            return name + ", " + fview.weatherRoot.formatIsoDate(ds, true) + (cond ? " · " + cond : "");
        }
    }

    // (the tab was switched to: ForecastView.replayEntrance - the graphs are drawn in from the left, once
    // they are loaded)
    property real drawn: 1
    property bool _drawWaiting: false
    function _draw() {
        _drawWaiting = false;
        drawAnim.restart();
    }
    NumberAnimation {
        id: drawAnim
        target: dailyGraphBox
        property: "drawn"
        from: 0
        to: 1
        duration: Math.round(dailyGraphBox.fview._motionMs * 1.4)
        easing.type: Easing.InOutCubic
    }
    Connections {
        target: dailyGraphBox.fview
        function onHoldRunChanged() {
            if (!dailyGraphBox.visible)
                return;
            drawAnim.stop();
            dailyGraphBox.drawn = 0;
        }
        function onDealRunChanged() {
            if (dailyGraphBox.drawn >= 1)
                return;
            if (dailyGraphBox.chartReady)
                dailyGraphBox._draw();
            else
                dailyGraphBox._drawWaiting = true;
        }
    }
    onChartReadyChanged: if (chartReady && _drawWaiting)
        _draw()
    // (never left hidden, whatever happens to the chart)
    Timer {
        interval: 1500
        running: dailyGraphBox._drawWaiting
        onTriggered: dailyGraphBox._draw()
    }

    Item {
        width: dailyGraphBox.width * dailyGraphBox.drawn
        height: dailyGraphBox.height
        clip: dailyGraphBox.drawn < 1

        ColumnLayout {
            id: dailyGraphCol
            x: 10
            y: 6
            width: dailyGraphBox.width - 24
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                visible: dailyStack._on && fview._dailyChartDays.length > 3
                spacing: 2

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    color: fview.themeTextColor
                    opacity: 0.7
                    font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                    text: {
                        var c = dailyStack.mainItem;
                        if (c && c.zoomed === true) {
                            var a = fview._dailyChartDays[Math.min(c.visibleFirst, fview._dailyChartDays.length - 1)];
                            var b = fview._dailyChartDays[Math.min(c.visibleLast, fview._dailyChartDays.length - 1)];
                            return a && b ? fview.weatherRoot.formatIsoDate(a.dateStr, true) + " – " + fview.weatherRoot.formatIsoDate(b.dateStr, true) : "";
                        }
                        return i18n("Click a day to see it in detail. Double-click the graph to zoom in");
                    }
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "zoom-out"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    enabled: !!dailyStack.mainItem && dailyStack.mainItem.zoomed === true
                    onClicked: dailyStack.mainItem.zoomOut()
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.text: i18n("Zoom out")
                    Accessible.name: i18n("Zoom out")
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "zoom-in"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    enabled: !!dailyStack.mainItem && dailyStack.mainItem.canZoomIn === true
                    onClicked: dailyStack.mainItem.zoomIn()
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.text: i18n("Zoom in (or double-click the graph, or hold Ctrl and scroll the mouse wheel)")
                    Accessible.name: i18n("Zoom in")
                }
                PlasmaComponents3.ToolButton {
                    icon.name: "zoom-original"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    enabled: !!dailyStack.mainItem && dailyStack.mainItem.zoomed === true
                    onClicked: dailyStack.mainItem.resetZoom()
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.text: i18n("Restore")
                    Accessible.name: i18n("Restore")
                }
            }

            // The temperature graph and a graph of its own for each stat that is switched on
            ForecastChartStack {
                id: dailyStack
                Layout.fillWidth: true
                active: fview.dailyGraphs
                chartSource: fview._chartSource
                glyphFont: fview._wiFontFamily
                dotsEnabled: Cfg.of(Plasmoid.id).forecastGraphDots
                view: dailyAdapter
                days: fview._dailyChartDays
                metrics: fview._dailyMetrics
                showMain: fview._dailyShowMain
                combined: fview.dailyCombined
                detailMetrics: fview._dailyDetailMetrics
                mainIndex: fview._mainIndexFor(fview._dailyMetrics, false)
                outerFlickable: fview._outerFlickable
                outerScroll: fview._scrollParentVertically
                selectable: true
                selectedIndex: -1
                onDaySelected: function (i) {
                    fview._selectDay(i);
                }
                onChartStatus: function (loader) {
                    fview._onChartStatus(loader);
                }
                configureMain: function (item) {
                    // a binding: the colors chosen in the settings apply at once
                    item.seriesDefs = Qt.binding(function () {
                        return [
                            {
                                key: "maxC",
                                color: fview._dailyGraphColors.temphigh || item.highColor,
                                label: i18nc("@label chart legend", "High")
                            },
                            {
                                key: "minC",
                                color: fview._dailyGraphColors.templow || item.lowColor,
                                label: i18nc("@label chart legend", "Low")
                            }
                        ];
                    });
                    item.showIcons = true;
                    item.iconSize = fview._graphIconSize;
                    item.iconAt = function (i) {
                        var d = fview._dailyChartDays[i];
                        return d ? fview.resolveConditionIcon(d.code, false, fview.iconSz) : null;
                    };
                    item.showPrecip = Qt.binding(function () {
                        // the combined graph has no graph of its own for the amount: the strip stays
                        return !fview._dailyOwnPrecip || fview.dailyCombined;
                    });
                }
            }

            // Neither chart module could be loaded
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                visible: fview.dailyGraphs && fview._dailyChartDays.length > 1 && fview._chartSource === ""
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                color: fview.themeTextColor
                opacity: 0.7
                font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                text: i18n("The chart needs the Qt Graphs or the KDE Quick Charts QML module.")
            }
        }
    }
}
