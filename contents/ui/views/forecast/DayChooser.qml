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
 * DayChooser.qml - the days of the forecast as a row of small buttons, on the day page: a click opens that
 * day in place, so the days can be gone through without going back to the list first. Under the back button
 * in the header. The row scrolls sideways (drag, wheel) when the days do not fit, and keeps the open day in
 * view.
 *
 *   fview   the ForecastView
 */
import QtQuick
import QtQuick.Controls as QQC
import org.kde.plasma.plasmoid
import "../../store"

Item {
    id: chooser
    required property var fview
    readonly property var weatherRoot: fview.weatherRoot

    // room for the slim scrollbar under the chips, only while the days do not fit
    readonly property real barSpace: flick.contentWidth > flick.width + 1 ? 10 : 0
    readonly property real chipsH: 40
    implicitHeight: chipsH + barSpace
    height: implicitHeight

    // the days the daily layouts show (the same range as the list)
    readonly property var days: {
        var wr = weatherRoot;
        if (!wr || !wr.dailyData || wr.dailyData.length === 0)
            return [];
        var total = Math.min(Cfg.of(Plasmoid.id).forecastDays, wr.dailyData.length);
        var out = [];
        for (var di = fview.showToday ? 0 : 1; di < total; ++di) {
            var d = wr.dailyData[di];
            var p = String(d.dateStr || "").split("-");
            var dt = p.length === 3 ? new Date(parseInt(p[0], 10), parseInt(p[1], 10) - 1, parseInt(p[2], 10)) : null;
            out.push({
                di: di,
                name: fview._rowIsToday(di) ? i18n("Today") : (dt ? Qt.locale().dayName(dt.getDay(), Locale.ShortFormat) : ""),
                date: dt ? String(dt.getDate()) : "",
                temp: (typeof d.maxC === "number" && isFinite(d.maxC)) ? wr.tempValue(d.maxC) : ""
            });
        }
        return out;
    }
    readonly property int currentPos: {
        for (var i = 0; i < days.length; ++i)
            if (days[i].di === fview.dayDataIndex)
                return i;
        return -1;
    }

    function _reveal() {
        if (currentPos < 0 || flick.contentWidth <= flick.width)
            return;
        var item = row.children[currentPos];
        if (!item)
            return;
        var target = Math.max(0, Math.min(flick.contentWidth - flick.width, item.x + item.width / 2 - flick.width / 2));
        slide.stop();
        slide.to = target;
        slide.start();
    }
    onCurrentPosChanged: Qt.callLater(_reveal)
    Component.onCompleted: Qt.callLater(_reveal)

    Flickable {
        id: flick
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
        }
        height: chooser.chipsH
        clip: true
        contentWidth: row.width
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        onWidthChanged: Qt.callLater(chooser._reveal)
        // a slim bar under the chips that shows only when there are more days to scroll to
        QQC.ScrollBar.horizontal: QQC.ScrollBar {
            parent: flick.parent
            anchors.top: flick.bottom
            anchors.left: flick.left
            anchors.right: flick.right
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            policy: QQC.ScrollBar.AsNeeded
        }

        NumberAnimation {
            id: slide
            target: flick
            property: "contentX"
            duration: chooser.fview.animationsEnabled ? 220 : 0
            easing.type: Easing.OutCubic
        }
        // the wheel scrolls the row, while it is wider than the popup
        WheelHandler {
            enabled: flick.contentWidth > flick.width
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: function (event) {
                slide.stop();
                var d = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y) ? event.angleDelta.x : event.angleDelta.y;
                flick.contentX = Math.max(0, Math.min(flick.contentWidth - flick.width, flick.contentX - d));
            }
        }

        Row {
            id: row
            spacing: 6
            // centered while all the days fit
            x: Math.max(10, (flick.width - width) / 2)
            height: flick.height
            leftPadding: 0

            Repeater {
                model: chooser.days
                delegate: Rectangle {
                    id: chip
                    required property var modelData
                    required property int index
                    readonly property bool current: modelData.di === chooser.fview.dayDataIndex
                    readonly property color ink: chooser.fview.themeTextColor
                    width: Math.max(58, label.implicitWidth + 16)
                    height: row.height - 6
                    y: 3
                    radius: 8
                    color: current ? Qt.rgba(ink.r, ink.g, ink.b, 0.2) : (hover.hovered ? Qt.rgba(ink.r, ink.g, ink.b, 0.1) : Qt.rgba(ink.r, ink.g, ink.b, 0.05))
                    border.width: current ? 1 : 0
                    border.color: Qt.rgba(ink.r, ink.g, ink.b, 0.4)
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.name + " " + modelData.date

                    Column {
                        id: label
                        anchors.centerIn: parent
                        spacing: 0
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: chip.modelData.name + (chip.modelData.date !== "" ? " " + chip.modelData.date : "")
                            color: chip.ink
                            font: chooser.weatherRoot ? chooser.weatherRoot.wf(9, chip.current) : Qt.font({
                                bold: chip.current,
                                pixelSize: 10
                            })
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: chip.modelData.temp
                            color: chip.ink
                            opacity: 0.7
                            font: chooser.weatherRoot ? chooser.weatherRoot.wf(9, false) : Qt.font({
                                pixelSize: 10
                            })
                        }
                    }
                    HoverHandler {
                        id: hover
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler {
                        onTapped: {
                            if (!chip.current)
                                chooser.fview.openDay(chip.modelData.di);
                        }
                    }
                }
            }
        }
    }
}
