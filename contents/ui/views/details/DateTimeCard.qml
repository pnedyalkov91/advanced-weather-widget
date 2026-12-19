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
 * DateTimeCard.qml - Date and time card with the month calendar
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
import "../../components"
import "../../store"

Item {
    id: datetimeCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    property int _tick: 0
    Timer {
        interval: 1000
        running: datetimeCard.visible
        repeat: true
        onTriggered: datetimeCard._tick++
    }

    // ── Collapsed header row ──────────────────────────────
    RowLayout {
        id: dtHeader
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            leftMargin: 10
            rightMargin: 10
        }
        height: view.regularCardHeight
        spacing: 8
        visible: !cardItem._isArcExpanded

        WeatherIcon {
            iconInfo: view.showIconFor("datetime") ? view.resolveIcon("datetime") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("datetime"))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: view.labelFor("datetime") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }
        PlasmaComponents3.Label {
            text: {
                var _ = datetimeCard._tick;
                return view.weatherRoot ? view.weatherRoot.formatDateTimeNow(false) : "--";
            }
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(12, true) : Qt.font({
                bold: true
            })
            elide: Text.ElideRight
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignRight
        }
        Item {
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
                onClicked: view._dtExpanded = true
            }
        }
    }

    // ── Expanded view ─────────────────────────────────────
    ColumnLayout {
        id: dtExpanded
        visible: cardItem._isArcExpanded
        anchors {
            fill: parent
            leftMargin: 10
            rightMargin: 10
            topMargin: 4
            bottomMargin: 4
        }
        spacing: 2

        // Collapse chevron - top-right only
        Item {
            Layout.fillWidth: true
            height: 14
            Item {
                anchors.right: parent.right
                width: 14
                height: 14
                Kirigami.Icon {
                    anchors.fill: parent
                    source: "arrow-up"
                    opacity: 0.45
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: view._dtExpanded = false
                }
            }
        }

        // ── Calendar grid ─────────────────────────────────
        Item {
            id: calItem
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Month offset for prev/next navigation (0 = current month)
            property int _offset: 0
            // Reset to current month when card collapses
            property bool watchExpanded: view._dtExpanded
            onWatchExpandedChanged: if (!view._dtExpanded)
                _offset = 0

            // "Today" - always real today (for highlight)
            readonly property int _todayDay: {
                var _ = datetimeCard._tick;
                return new Date().getDate();
            }
            readonly property int _todayMonth: {
                var _ = datetimeCard._tick;
                return new Date().getMonth();
            }
            readonly property int _todayYear: {
                var _ = datetimeCard._tick;
                return new Date().getFullYear();
            }

            // "Viewed" month - today + offset
            readonly property date _viewDate: new Date(_todayYear, _todayMonth + _offset, 1)
            readonly property int _viewMonth: _viewDate.getMonth()
            readonly property int _viewYear: _viewDate.getFullYear()
            readonly property int _firstDow: _viewDate.getDay()   // 0=Sun
            readonly property int _daysInMonth: new Date(_viewYear, _viewMonth + 1, 0).getDate()
            readonly property int _fdo: {
                var cfg = Cfg.of(Plasmoid.id).calendarFirstDayOfWeek;
                var firstDow = (cfg >= 0) ? cfg : Qt.locale().firstDayOfWeek;
                return (_firstDow - firstDow + 7) % 7;
            }

            ColumnLayout {
                anchors.fill: parent
                spacing: 2

                // Month + year header with prev/next buttons
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    // Prev month
                    Item {
                        implicitWidth: 16
                        implicitHeight: 16
                        Layout.alignment: Qt.AlignVCenter
                        Kirigami.Icon {
                            anchors.fill: parent
                            source: "arrow-left"
                            opacity: 0.55
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: calItem._offset--
                        }
                    }

                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: calItem._viewDate.toLocaleDateString(Qt.locale(), "MMMM yyyy")
                        color: view.themeTextColor
                        opacity: calItem._offset === 0 ? 0.75 : 1.0
                        font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                            bold: true
                        })
                    }

                    // Next month
                    Item {
                        implicitWidth: 16
                        implicitHeight: 16
                        Layout.alignment: Qt.AlignVCenter
                        Kirigami.Icon {
                            anchors.fill: parent
                            source: "arrow-right"
                            opacity: 0.55
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: calItem._offset++
                        }
                    }
                }

                // Day-of-week header row
                Row {
                    id: dowHeader
                    Layout.fillWidth: true
                    spacing: 0
                    Repeater {
                        model: 7
                        delegate: Item {
                            required property int index
                            width: dowHeader.width / 7
                            height: 16
                            PlasmaComponents3.Label {
                                anchors.centerIn: parent
                                text: {
                                    var loc = Qt.locale();
                                    var cfg = Cfg.of(Plasmoid.id).calendarFirstDayOfWeek;
                                    var firstDow = (cfg >= 0) ? cfg : loc.firstDayOfWeek;
                                    var d = (index + firstDow) % 7;
                                    return loc.dayName(d === 0 ? 7 : d, Locale.NarrowFormat);
                                }
                                font: view.weatherRoot ? view.weatherRoot.wf(9, true) : Qt.font({
                                    bold: true,
                                    pixelSize: 9
                                })
                                color: view.themeTextColor
                                opacity: 0.45
                            }
                        }
                    }
                }

                // Calendar day cells - 6 rows × 7 cols = 42 slots
                Grid {
                    id: calGrid
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 7
                    rows: 6
                    spacing: 0

                    Repeater {
                        model: 42
                        delegate: Item {
                            required property int index
                            width: calGrid.width / 7
                            height: calGrid.height / 6

                            readonly property int _dayNum: index - calItem._fdo + 1
                            readonly property bool _valid: _dayNum >= 1 && _dayNum <= calItem._daysInMonth
                            readonly property bool _isToday: _valid && _dayNum === calItem._todayDay && calItem._viewMonth === calItem._todayMonth && calItem._viewYear === calItem._todayYear

                            Rectangle {
                                anchors.centerIn: parent
                                width: Math.min(parent.width, parent.height) - 2
                                height: width
                                radius: width / 2
                                color: parent._isToday ? view.themeHighlightColor : "transparent"
                                opacity: parent._isToday ? 0.9 : 1.0
                            }
                            PlasmaComponents3.Label {
                                anchors.centerIn: parent
                                visible: parent._valid
                                text: parent._dayNum
                                font: view.weatherRoot ? view.weatherRoot.wf(10, parent._isToday) : Qt.font({
                                    pixelSize: 10,
                                    bold: parent._isToday
                                })
                                color: parent._isToday ? view.themeHighlightedTextColor : view.themeTextColor
                                opacity: parent._isToday ? 1.0 : 0.75
                            }
                        }
                    }
                }
            }
        }
    }
}
