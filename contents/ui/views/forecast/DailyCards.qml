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
 * DailyCards.qml - "Cards" layout of the daily forecast: one card per day in a scrolling row
 *
 * Each card: weekday, date, the condition icon and text, low / high and a line for every stat that
 * is switched on in the forecast settings. Clicking a card opens that day's hourly forecast below
 * (the same panel the graphs layout opens), the open day's card is highlighted.
 *
 *   fview   the ForecastView
 *
 * The cards are only built while this layout is the one shown (see ForecastView.dailyShown) and
 * come in one after the other (a short stagger) when they are built.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import "../../components"
import "../../js/core/iconResolver.js" as IconResolver
import "../../js/core/weather.js" as W
import "../../store"

Item {
    id: dailyCards
    required property var fview

    readonly property bool shown: fview.dailyShown === "cards" && fview._dailyChartDays.length > 0

    width: parent.width
    visible: shown
    height: visible ? cardsLoader.loadedHeight : 0

    Loader {
        id: cardsLoader
        width: parent.width
        active: dailyCards.shown
        sourceComponent: cardsComponent
        // (a Loader has no implicit height of its own)
        readonly property real loadedHeight: item ? item.implicitHeight : 0
    }

    Component {
        id: cardsComponent
        Item {
            id: body
            implicitHeight: cardH + 20 + scroller.barSpace

            readonly property var days: dailyCards.fview._dailyChartDays
            readonly property int count: days.length
            readonly property real spacing: 6
            readonly property real avail: width - 20

            // under the temperatures: the rain and a line for each detail switched on in the settings
            // (a day the forecast has no value for shows "--", so the lines stay aligned)
            readonly property int statCount: dailyCards.fview._dailyStatCount
            readonly property var statLists: days.map(function (d) {
                var wr = dailyCards.fview.weatherRoot;
                return wr ? dailyCards.fview.statItems(wr.dailyData[d.dataIndex], false, true) : [];
            })
            // as many cards as fit are stretched to fill the width; more of them scroll
            // (and wide enough for the rain of every day: the cards all have the same width, nothing is cut)
            readonly property real rainW: {
                var m = 0;
                for (var i = 0; i < days.length; ++i)
                    m = Math.max(m, rainProbe.widthFor(days[i].precipProb, days[i].precipMm));
                return Math.ceil(m);
            }
            readonly property real statW: {
                var m = 0;
                for (var i = 0; i < statLists.length; ++i)
                    m = Math.max(m, statProbe.widthOf(statLists[i]));
                return Math.ceil(m);
            }
            readonly property real minCardW: Math.max(112, rainW + 16, statW + 16)
            readonly property real cardW: count > 0 ? Math.max(minCardW, Math.floor((avail - spacing * (count - 1)) / count)) : minCardW
            RainLabel {
                id: rainProbe
                visible: false
                fview: dailyCards.fview
                fontPx: 9
                showAmount: !dailyCards.fview._dailyPrecipSumOn
            }
            StatFlow {
                id: statProbe
                visible: false
                fview: dailyCards.fview
                vertical: true
                items: body.statLists.length > 0 ? body.statLists[0] : []
                fontPx: 9
                iconSize: 13
            }
            // (the height of the lines is measured: whatever the details, nothing is cut off at the bottom)
            readonly property real cardH: 150 + 19 + (statCount > 0 ? statProbe.implicitHeight + 6 : 0)

            // The cards play their entrance only when the layout has just been built,
            // not each time the weather data refreshes and the model is rebuilt
            property bool entering: true
            Timer {
                interval: 900
                running: true
                onTriggered: body.entering = false
            }

            function _dayName(d) {
                var f = dailyCards.fview;
                if (f._rowIsToday(d.dataIndex))
                    return i18n("Today");
                var p = (d.dateStr || "").split("-");
                return p.length === 3 ? Qt.locale().dayName(new Date(p[0], p[1] - 1, p[2]).getDay(), Locale.LongFormat) : "";
            }

            // keep the open day in view
            // (a click opens the page of the day: no card stays selected)
            readonly property int openIndex: -1
            onOpenIndexChanged: {
                if (openIndex >= 0)
                    scroller.ensureVisible(10 + openIndex * (cardW + spacing), cardW);
            }

            DayScroller {
                id: scroller
                anchors.fill: parent
                fview: dailyCards.fview
                stepWidth: body.cardW
                contentWidth: cardRow.width + 20

                Row {
                    id: cardRow
                    x: 10
                    y: 10
                    spacing: body.spacing

                    Repeater {
                        model: body.days
                        delegate: Rectangle {
                            id: card
                            required property var modelData
                            required property int index

                            readonly property bool selected: body.openIndex === index
                            readonly property color text: dailyCards.fview.themeTextColor
                            readonly property color accent: dailyCards.fview.themeHighlightColor

                            width: body.cardW
                            height: body.cardH
                            radius: 10
                            color: selected ? Qt.rgba(accent.r, accent.g, accent.b, 0.22) : Qt.rgba(text.r, text.g, text.b, cardHover.hovered ? 0.13 : 0.08)
                            border.width: 1
                            border.color: selected ? Qt.rgba(accent.r, accent.g, accent.b, 0.85) : Qt.rgba(text.r, text.g, text.b, 0.12)
                            scale: cardTap.pressed ? 0.97 : 1.0
                            Behavior on color {
                                ColorAnimation {
                                    duration: 160
                                }
                            }
                            Behavior on border.color {
                                ColorAnimation {
                                    duration: 160
                                }
                            }
                            Behavior on scale {
                                NumberAnimation {
                                    duration: 110
                                    easing.type: Easing.OutQuad
                                }
                            }

                            // ── entrance: the card slides in, grows and fades in, one after the other (CardEntrance) ──
                            // and a card far outside the row is not drawn at all (zero opacity: the scene graph skips it,
                            // the row still keeps its place)
                            readonly property real slotX: 10 + index * (body.cardW + body.spacing)
                            readonly property bool onScreen: slotX + width > scroller.flickable.contentX - width && slotX < scroller.flickable.contentX + scroller.flickable.width + width
                            opacity: onScreen ? stage.progress : 0
                            transform: [
                                Translate {
                                    x: stage.dx
                                },
                                Scale {
                                    xScale: stage.s
                                    yScale: stage.s
                                    origin.x: card.width / 2
                                    origin.y: card.height / 2
                                }
                            ]
                            CardEntrance {
                                id: stage
                                index: card.index
                                duration: Math.round(dailyCards.fview._motionMs * 0.9)
                                stagger: Math.round(dailyCards.fview._motionMs * 0.12)
                            }
                            Component.onCompleted: stage.start(body.entering && (scroller.flickable.width <= 0 || card.slotX < scroller.flickable.width), dailyCards.fview.animationsEnabled)
                            // (the tab was switched to: ForecastView.replayEntrance)
                            Connections {
                                target: dailyCards.fview
                                function onHoldRunChanged() {
                                    stage.hold(card.onScreen, dailyCards.fview.animationsEnabled);
                                }
                                function onDealRunChanged() {
                                    stage.start(card.onScreen, dailyCards.fview.animationsEnabled);
                                }
                            }

                            ColumnLayout {
                                anchors {
                                    fill: parent
                                    margins: 8
                                }
                                spacing: 3

                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: body._dayName(card.modelData)
                                    color: card.text
                                    font: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.wf(12, true) : Qt.font({
                                        bold: true
                                    })
                                }
                                Text {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: dailyCards.fview.weatherRoot && card.modelData.dateStr ? dailyCards.fview.weatherRoot.formatIsoDate(card.modelData.dateStr, true) : ""
                                    color: card.text
                                    opacity: 0.7
                                    font: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.wf(9, false) : Qt.font({})
                                }
                                WeatherIcon {
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.topMargin: 2
                                    iconInfo: dailyCards.fview.resolveConditionIcon(card.modelData.code, false, dailyCards.fview.iconSz)
                                    iconSize: 38
                                }
                                Text {
                                    id: condText
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 2 * fontMetrics.height
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    wrapMode: Text.WordWrap
                                    elide: Text.ElideRight
                                    maximumLineCount: 2
                                    text: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.weatherCodeToText(card.modelData.code) : ""
                                    color: card.text
                                    font: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.wf(9, false) : Qt.font({})
                                    FontMetrics {
                                        id: fontMetrics
                                        font: condText.font
                                    }
                                }
                                RowLayout {
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    Text {
                                        text: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.tempValue(card.modelData.minC) : ""
                                        color: "#42a5f5"
                                        font: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.wf(12, false) : Qt.font({})
                                    }
                                    Text {
                                        text: "/"
                                        color: card.text
                                        font: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.wf(12, false) : Qt.font({})
                                    }
                                    Text {
                                        text: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.tempValue(card.modelData.maxC) : ""
                                        color: "#ff6e40"
                                        font: dailyCards.fview.weatherRoot ? dailyCards.fview.weatherRoot.wf(12, true) : Qt.font({
                                            bold: true
                                        })
                                    }
                                }

                                // the rain: [umbrella] chance · [drop] amount (the rest is on the day's page)
                                RainLabel {
                                    fview: dailyCards.fview
                                    prob: card.modelData.precipProb
                                    mm: card.modelData.precipMm
                                    showAmount: !dailyCards.fview._dailyPrecipSumOn
                                    fontPx: 9
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.preferredWidth: implicitWidth
                                    Layout.preferredHeight: implicitHeight
                                }
                                // the details switched on: wind, pressure, Kp, UV, precipitation sum, visibility
                                StatFlow {
                                    visible: body.statCount > 0
                                    fview: dailyCards.fview
                                    vertical: true
                                    items: body.statLists[card.index] || []
                                    fontPx: 9
                                    iconSize: 13
                                    Layout.topMargin: 2
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: implicitHeight
                                }
                                Item {
                                    Layout.fillHeight: true
                                }
                            }

                            // (handlers, not a MouseArea: a drag along the row still reaches the Flickable)
                            HoverHandler {
                                id: cardHover
                                cursorShape: Qt.PointingHandCursor
                            }
                            TapHandler {
                                id: cardTap
                                onTapped: dailyCards.fview._selectDay(card.index)
                            }
                        }
                    }
                }
            }
        }
    }
}
