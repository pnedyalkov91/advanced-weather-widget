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
 * HourChooser.qml - the hours of the open day, from 00:00 to 00:00 of the next day, as a row of small buttons
 * on the hour page: a click opens that hour in place, so the hours can be gone through without going back to
 * the day first. The last button is the next day's midnight (it opens the first hour of the next day). Under
 * the back button in the header, the same design as the days (DayChooser). The row scrolls sideways (drag,
 * wheel) and keeps the open hour in view.
 *
 *   fview   the ForecastView
 */
import QtQuick
import QtQuick.Controls as QQC
import org.kde.plasma.components as PlasmaComponents3
import "../../store"

Item {
    id: chooser
    required property var fview
    readonly property var weatherRoot: fview.weatherRoot

    // room for the slim scrollbar under the chips, only while the hours do not fit
    readonly property real barSpace: flick.contentWidth > flick.width + 1 ? 10 : 0
    readonly property real chipsH: 40
    implicitHeight: chipsH + barSpace
    height: implicitHeight

    function _same(a, b) {
        if (!a || !b)
            return false;
        return (a.timeIso !== undefined && a.timeIso === b.timeIso) || (a.timeIso === undefined && a.hour === b.hour);
    }

    // the hours of the day, and the midnight that closes it (when the next day can be opened)
    readonly property var hours: {
        var wr = weatherRoot;
        if (!wr)
            return [];
        var out = [];
        var data = wr.hourlyData || [];
        var nextDay = fview.hasDay(fview.dayDataIndex + 1);
        for (var i = 0; i < data.length; ++i) {
            var h = data[i];
            if (h.isNextDay === true && !nextDay)
                continue;
            out.push({
                entry: h,
                closing: h.isNextDay === true,
                past: fview.hourIsPast(h),
                time: wr.formatTimeForDisplay(h.hour),
                temp: (typeof h.tempC === "number" && isFinite(h.tempC)) ? wr.tempValue(h.tempC) : ""
            });
        }
        return out;
    }
    readonly property int currentPos: {
        for (var i = 0; i < hours.length; ++i)
            if (!hours[i].closing && _same(hours[i].entry, fview.hourEntry))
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

    // The arrows at the two ends of the hours: the same hour of the day before / after
    PlasmaComponents3.ToolButton {
        id: previousDay
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.leftMargin: 2
        height: chooser.chipsH
        icon.name: "go-previous"
        display: PlasmaComponents3.AbstractButton.IconOnly
        enabled: chooser.fview.hasDay(chooser.fview.dayDataIndex - 1)
        onClicked: chooser.fview.stepDay(-1)
        PlasmaComponents3.ToolTip.visible: hovered
        PlasmaComponents3.ToolTip.text: i18n("Previous day")
        Accessible.name: i18n("Previous day")
    }
    PlasmaComponents3.ToolButton {
        id: nextDay
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.rightMargin: 2
        height: chooser.chipsH
        icon.name: "go-next"
        display: PlasmaComponents3.AbstractButton.IconOnly
        enabled: chooser.fview.hasDay(chooser.fview.dayDataIndex + 1)
        onClicked: chooser.fview.stepDay(1)
        PlasmaComponents3.ToolTip.visible: hovered
        PlasmaComponents3.ToolTip.text: i18n("Next day")
        Accessible.name: i18n("Next day")
    }

    Flickable {
        id: flick
        anchors {
            left: previousDay.right
            right: nextDay.left
            top: parent.top
        }
        height: chooser.chipsH
        clip: true
        contentWidth: row.width + 20
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        onWidthChanged: Qt.callLater(chooser._reveal)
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
            // centered while all the hours fit
            x: Math.max(10, (flick.width - width) / 2)
            height: flick.height

            Repeater {
                model: chooser.hours
                delegate: Rectangle {
                    id: chip
                    required property var modelData
                    required property int index
                    readonly property bool current: index === chooser.currentPos
                    readonly property color ink: chooser.fview.themeTextColor
                    width: Math.max(52, label.implicitWidth + 16)
                    height: row.height - 6
                    y: 3
                    radius: 8
                    color: current ? Qt.rgba(ink.r, ink.g, ink.b, 0.2) : (hover.hovered ? Qt.rgba(ink.r, ink.g, ink.b, 0.1) : Qt.rgba(ink.r, ink.g, ink.b, 0.05))
                    border.width: current ? 1 : 0
                    border.color: Qt.rgba(ink.r, ink.g, ink.b, 0.4)
                    // the closing midnight belongs to the next day: a little dimmer
                    opacity: modelData.closing ? 0.75 : 1
                    Accessible.role: Accessible.Button
                    Accessible.name: modelData.time

                    Column {
                        id: label
                        anchors.centerIn: parent
                        spacing: 0
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: chip.modelData.time
                            color: chip.ink
                            // an hour that has passed (today) is fainter
                            opacity: chip.modelData.past ? 0.55 : 1
                            font: chooser.weatherRoot ? chooser.weatherRoot.wf(9, chip.current) : Qt.font({
                                bold: chip.current,
                                pixelSize: 10
                            })
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: chip.modelData.temp
                            color: chip.ink
                            opacity: chip.modelData.past ? 0.4 : 0.7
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
                            if (chip.modelData.closing)
                                chooser.fview.gotoDayHour(chooser.fview.dayDataIndex + 1, 1);
                            else if (!chip.current)
                                chooser.fview.showHour(chip.modelData.entry);
                        }
                    }
                }
            }
        }
    }
}
