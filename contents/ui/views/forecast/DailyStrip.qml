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
 * DailyStrip.qml - "Strip" layout of the daily forecast: one slim column per day
 *
 * Weekday, condition icon, the high, a bar that shows where the day's low-to-high span sits within
 * the temperatures of all the days (coloured like the temperature scale), and the low. It is the
 * compact way to read the trend of the coming days at a glance. Clicking a column opens that day's
 * hourly forecast below; the open day's column is highlighted.
 *
 *   fview   the ForecastView
 *
 * Built only while this layout is the one shown (see ForecastView.dailyShown); the bars grow in one
 * after the other when it is built.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import "../../components"
import "../../js/core/tempColors.js" as TempColors
import "../../store"

Item {
    id: dailyStrip
    required property var fview

    readonly property bool shown: fview.dailyShown === "strip" && fview._dailyChartDays.length > 0

    width: parent.width
    visible: shown
    height: visible ? stripLoader.loadedHeight : 0

    Loader {
        id: stripLoader
        width: parent.width
        active: dailyStrip.shown
        sourceComponent: stripComponent
        readonly property real loadedHeight: item ? item.implicitHeight : 0
    }

    Component {
        id: stripComponent
        Item {
            id: body
            implicitHeight: stripH + 16 + scroller.barSpace

            readonly property var days: dailyStrip.fview._dailyChartDays
            readonly property int count: days.length
            readonly property real avail: width - 16
            // (wide enough for the rain of every day)
            readonly property real rainW: {
                var m = 0;
                for (var i = 0; i < days.length; ++i)
                    m = Math.max(m, rainProbe.widthFor(days[i].precipProb, days[i].precipMm));
                return Math.ceil(m);
            }
            // the details switched on in the settings, a line each ("--" for a day without a value)
            readonly property int statCount: dailyStrip.fview._dailyStatCount
            readonly property var statLists: days.map(function (d) {
                var wr = dailyStrip.fview.weatherRoot;
                return wr ? dailyStrip.fview.statItems(wr.dailyData[d.dataIndex], false, true) : [];
            })
            readonly property real statW: {
                var m = 0;
                for (var i = 0; i < statLists.length; ++i)
                    m = Math.max(m, statProbe.widthOf(statLists[i]));
                return Math.ceil(m);
            }
            readonly property real minColW: Math.max(58, rainW + 10, statW + 10)
            readonly property real colW: count > 0 ? Math.max(minColW, Math.floor(avail / count)) : minColW
            RainLabel {
                id: rainProbe
                visible: false
                fview: dailyStrip.fview
                stacked: true
                iconSize: 12
                fontPx: 9
                showAmount: !dailyStrip.fview._dailyPrecipSumOn
            }
            StatFlow {
                id: statProbe
                visible: false
                fview: dailyStrip.fview
                vertical: true
                items: body.statLists.length > 0 ? body.statLists[0] : []
                fontPx: 9
                iconSize: 12
                itemSpacing: 2
            }
            readonly property bool showPrecip: true
            readonly property real barH: 64
            readonly property real stripH: 124 + barH + (showPrecip ? (dailyStrip.fview._dailyPrecipSumOn ? 18 : 34) : 0) + (statCount > 0 ? statProbe.implicitHeight + 8 : 0)

            // the span of all the days: the bars are placed on it
            readonly property real lo: {
                var m = Infinity;
                for (var i = 0; i < days.length; ++i)
                    if (dailyStrip.fview._isNum(days[i].minC))
                        m = Math.min(m, days[i].minC);
                return isFinite(m) ? m : 0;
            }
            readonly property real hi: {
                var m = -Infinity;
                for (var i = 0; i < days.length; ++i)
                    if (dailyStrip.fview._isNum(days[i].maxC))
                        m = Math.max(m, days[i].maxC);
                return isFinite(m) ? Math.max(m, lo + 1) : lo + 1;
            }
            readonly property bool dark: TempColors.isDarkBackground(dailyStrip.fview.themeBackgroundColor)

            property bool entering: true
            Timer {
                interval: 900
                running: true
                onTriggered: body.entering = false
            }

            function _dayName(d) {
                var f = dailyStrip.fview;
                if (f._rowIsToday(d.dataIndex))
                    return i18n("Today");
                var p = (d.dateStr || "").split("-");
                return p.length === 3 ? Qt.locale().dayName(new Date(p[0], p[1] - 1, p[2]).getDay(), Locale.ShortFormat) : "";
            }

            // (a click opens the page of the day: no column stays selected)
            readonly property int openIndex: -1
            onOpenIndexChanged: {
                if (openIndex >= 0)
                    scroller.ensureVisible(8 + openIndex * colW, colW);
            }

            DayScroller {
                id: scroller
                anchors.fill: parent
                fview: dailyStrip.fview
                stepWidth: body.colW
                contentWidth: body.count * body.colW + 16

                Row {
                    x: 8
                    y: 8
                    spacing: 0

                    Repeater {
                        model: body.days
                        delegate: Item {
                            id: col
                            required property var modelData
                            required property int index

                            readonly property bool selected: body.openIndex === index
                            readonly property color text: dailyStrip.fview.themeTextColor
                            readonly property color accent: dailyStrip.fview.themeHighlightColor
                            // where the day's span lies on the scale of all the days (0 = coldest, 1 = warmest)
                            readonly property real posLow: dailyStrip.fview._isNum(modelData.minC) ? (modelData.minC - body.lo) / (body.hi - body.lo) : 0
                            readonly property real posHigh: dailyStrip.fview._isNum(modelData.maxC) ? (modelData.maxC - body.lo) / (body.hi - body.lo) : 0
                            // the bar grows in after the column has come in
                            property bool grown: false

                            width: body.colW
                            height: body.stripH

                            // ── entrance: the column slides in, grows and fades in, one after the other (CardEntrance);
                            // a column far outside the row is not drawn at all (zero opacity, it keeps its place) ──
                            readonly property real slotX: 8 + index * body.colW
                            readonly property bool onScreen: slotX + width > scroller.flickable.contentX - width && slotX < scroller.flickable.contentX + scroller.flickable.width + width
                            opacity: onScreen ? stage.progress : 0
                            transform: [
                                Translate {
                                    x: stage.dx
                                },
                                Scale {
                                    xScale: stage.s
                                    yScale: stage.s
                                    origin.x: col.width / 2
                                    origin.y: col.height / 2
                                }
                            ]
                            CardEntrance {
                                id: stage
                                index: col.index
                                duration: Math.round(dailyStrip.fview._motionMs * 0.9)
                                stagger: Math.round(dailyStrip.fview._motionMs * 0.1)
                            }
                            // (the temperature bar grows in once the column is there)
                            Connections {
                                target: stage
                                function onProgressChanged() {
                                    if (stage.progress >= 0.85)
                                        col.grown = true;
                                }
                            }
                            Component.onCompleted: {
                                stage.start(body.entering && (scroller.flickable.width <= 0 || col.slotX < scroller.flickable.width), dailyStrip.fview.animationsEnabled);
                                if (stage.progress >= 1)
                                    col.grown = true;
                            }
                            // (the tab was switched to: ForecastView.replayEntrance)
                            Connections {
                                target: dailyStrip.fview
                                function onHoldRunChanged() {
                                    stage.hold(col.onScreen, dailyStrip.fview.animationsEnabled);
                                    if (stage.progress < 1)
                                        col.grown = false;
                                }
                                function onDealRunChanged() {
                                    stage.start(col.onScreen, dailyStrip.fview.animationsEnabled);
                                    if (stage.progress >= 1)
                                        col.grown = true;
                                }
                            }

                            // the highlight behind the open day
                            Rectangle {
                                anchors {
                                    fill: parent
                                    leftMargin: 2
                                    rightMargin: 2
                                }
                                radius: 12
                                color: col.selected ? Qt.rgba(col.accent.r, col.accent.g, col.accent.b, 0.20) : Qt.rgba(col.text.r, col.text.g, col.text.b, colHover.hovered ? 0.08 : 0.0)
                                border.width: col.selected ? 1 : 0
                                border.color: Qt.rgba(col.accent.r, col.accent.g, col.accent.b, 0.8)
                                Behavior on color {
                                    ColorAnimation {
                                        duration: 160
                                    }
                                }
                            }

                            ColumnLayout {
                                anchors {
                                    fill: parent
                                    topMargin: 8
                                    bottomMargin: 8
                                }
                                spacing: 3

                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: body._dayName(col.modelData)
                                    color: col.text
                                    font: dailyStrip.fview.weatherRoot ? dailyStrip.fview.weatherRoot.wf(11, true) : Qt.font({
                                        bold: true
                                    })
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: dailyStrip.fview.weatherRoot && col.modelData.dateStr ? dailyStrip.fview.weatherRoot.formatIsoDate(col.modelData.dateStr, true) : ""
                                    color: col.text
                                    opacity: 0.6
                                    font: dailyStrip.fview.weatherRoot ? dailyStrip.fview.weatherRoot.wf(8, false) : Qt.font({})
                                }
                                WeatherIcon {
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.topMargin: 2
                                    iconInfo: dailyStrip.fview.resolveConditionIcon(col.modelData.code, false, dailyStrip.fview.iconSz)
                                    iconSize: 30
                                }
                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: dailyStrip.fview.weatherRoot ? dailyStrip.fview.weatherRoot.tempValue(col.modelData.maxC) : ""
                                    color: "#ff6e40"
                                    font: dailyStrip.fview.weatherRoot ? dailyStrip.fview.weatherRoot.wf(11, true) : Qt.font({
                                        bold: true
                                    })
                                }

                                // the span bar
                                Item {
                                    id: barBox
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.preferredWidth: 8
                                    Layout.preferredHeight: body.barH

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: width / 2
                                        color: Qt.rgba(col.text.r, col.text.g, col.text.b, 0.10)
                                    }
                                    Rectangle {
                                        id: span
                                        width: parent.width
                                        radius: width / 2
                                        // from the warmest end (top) down to the coldest; at least a dot tall
                                        readonly property real fullH: Math.max(width, (col.posHigh - col.posLow) * barBox.height)
                                        readonly property real fullY: Math.min(barBox.height - fullH, (1 - col.posHigh) * barBox.height)
                                        // grows out of its centre
                                        height: col.grown ? fullH : 0
                                        y: col.grown ? fullY : fullY + fullH / 2
                                        Behavior on height {
                                            enabled: dailyStrip.fview.animationsEnabled
                                            NumberAnimation {
                                                duration: 480
                                                easing.type: Easing.OutCubic
                                            }
                                        }
                                        Behavior on y {
                                            enabled: dailyStrip.fview.animationsEnabled
                                            NumberAnimation {
                                                duration: 480
                                                easing.type: Easing.OutCubic
                                            }
                                        }
                                        gradient: Gradient {
                                            GradientStop {
                                                position: 0.0
                                                color: TempColors.colorForTemperature(col.modelData.maxC, body.dark)
                                            }
                                            GradientStop {
                                                position: 1.0
                                                color: TempColors.colorForTemperature(col.modelData.minC, body.dark)
                                            }
                                        }
                                    }
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: dailyStrip.fview.weatherRoot ? dailyStrip.fview.weatherRoot.tempValue(col.modelData.minC) : ""
                                    color: "#42a5f5"
                                    font: dailyStrip.fview.weatherRoot ? dailyStrip.fview.weatherRoot.wf(11, false) : Qt.font({})
                                }
                                // [umbrella] chance, and under it [drop] amount (a narrow column)
                                RainLabel {
                                    visible: body.showPrecip
                                    fview: dailyStrip.fview
                                    prob: col.modelData.precipProb
                                    mm: col.modelData.precipMm
                                    stacked: true
                                    showAmount: !dailyStrip.fview._dailyPrecipSumOn
                                    iconSize: 12
                                    fontPx: 9
                                    textColor: "#26c6da"
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.preferredWidth: implicitWidth
                                    Layout.preferredHeight: implicitHeight
                                }
                                // the details switched on: wind, pressure, Kp, UV, precipitation sum, visibility
                                StatFlow {
                                    visible: body.statCount > 0
                                    fview: dailyStrip.fview
                                    vertical: true
                                    items: body.statLists[col.index] || []
                                    fontPx: 9
                                    iconSize: 12
                                    itemSpacing: 2
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: implicitHeight
                                }
                                Item {
                                    Layout.fillHeight: true
                                }
                            }

                            // (handlers, not a MouseArea: a drag along the strip still reaches the Flickable)
                            HoverHandler {
                                id: colHover
                                cursorShape: Qt.PointingHandCursor
                            }
                            TapHandler {
                                onTapped: dailyStrip.fview._selectDay(col.index)
                            }
                        }
                    }
                }
            }
        }
    }
}
