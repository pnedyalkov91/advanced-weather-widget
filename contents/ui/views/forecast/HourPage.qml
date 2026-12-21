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
 * HourPage.qml - the page of one hour: temperature, condition and the details of the hour (wind, humidity,
 * chance and amount of precipitation, pressure, UV, visibility ...). The arrows step to the hour before /
 * after it, over midnight into the previous / next day.
 *
 *   fview   the ForecastView (it knows the open hour: hourEntry, and the hours of the day: hourNav)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/core/weather.js" as W
import "../../js/astronomy/sunpath.js" as SunPath
import "../../components"

Item {
    id: page
    required property var fview
    readonly property var weatherRoot: fview.weatherRoot
    readonly property var _h: fview.hourEntry
    readonly property var _day: (weatherRoot && fview.dayDataIndex >= 0 && fview.dayDataIndex < weatherRoot.dailyData.length) ? weatherRoot.dailyData[fview.dayDataIndex] : null
    readonly property string _rise: _day && _day.sunriseTimeText ? _day.sunriseTimeText : (weatherRoot ? weatherRoot.sunriseTimeText : "--")
    readonly property string _set: _day && _day.sunsetTimeText ? _day.sunsetTimeText : (weatherRoot ? weatherRoot.sunsetTimeText : "--")
    readonly property bool _isNight: {
        if (!_h || !_h.hour)
            return false;
        var m = SunPath.parseMins(_h.hour), r = SunPath.parseMins(_rise), s = SunPath.parseMins(_set);
        return (m >= 0 && r >= 0 && s >= 0) ? (m < r || m >= s) : false;
    }
    readonly property int _navIndex: fview.hourNavIndex
    readonly property int _navCount: fview.hourNav.length

    implicitHeight: column.implicitHeight

    DetailModel {
        id: details
        fview: page.fview
    }
    readonly property string _dateStr: _day ? (_day.dateStr || "") : ""
    on_DateStrChanged: if (_dateStr !== "")
        fview.envForecast.load(_dateStr)
    Component.onCompleted: if (_dateStr !== "")
        fview.envForecast.load(_dateStr)
    readonly property var _content: details.hourSections(_h, _day)

    Column {
        id: column
        width: parent.width
        spacing: 0

        // ── the hour, with the arrows to its neighbours ──────────────────
        Item {
            width: parent.width
            height: Math.max(110, hero.implicitHeight + 32)

            RowLayout {
                anchors {
                    fill: parent
                    leftMargin: 6
                    rightMargin: 6
                }
                spacing: 4

                PlasmaComponents3.ToolButton {
                    Layout.alignment: Qt.AlignVCenter
                    icon.name: "go-previous"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    enabled: page._navIndex > 0 || (page._navIndex === 0 && fview.hasDay(fview.dayDataIndex - 1))
                    onClicked: fview.stepHour(-1)
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.text: page._navIndex === 0 ? i18n("Previous day, last hour") : i18n("Previous hour")
                    Accessible.name: i18n("Previous hour")
                }

                ColumnLayout {
                    id: hero
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 2

                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: {
                            if (!page._h || !weatherRoot)
                                return "";
                            var day = fview.dayTitle(fview.dayDataIndex);
                            return weatherRoot.formatTimeForDisplay(page._h.hour) + (day !== "" ? " · " + day : "");
                        }
                        color: fview.themeTextColor
                        font: weatherRoot ? weatherRoot.wf(12, true) : Qt.font({
                            bold: true
                        })
                    }
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 10
                        WeatherIcon {
                            Layout.alignment: Qt.AlignVCenter
                            iconInfo: page._h ? fview.resolveConditionIcon(page._h.code || 0, page._isNight, fview.iconSz) : null
                            iconSize: 56
                        }
                        PlasmaComponents3.Label {
                            Layout.alignment: Qt.AlignVCenter
                            text: page._h && weatherRoot ? weatherRoot.tempValue(page._h.tempC) : "--"
                            color: fview.themeTextColor
                            font: weatherRoot ? weatherRoot.wf(24, true) : Qt.font({
                                bold: true
                            })
                        }
                    }
                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: page._h && weatherRoot && page._h.code !== undefined ? weatherRoot.weatherCodeToText(page._h.code, page._isNight) : ""
                        color: fview.themeTextColor
                        opacity: 0.85
                        font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                    }
                }

                PlasmaComponents3.ToolButton {
                    Layout.alignment: Qt.AlignVCenter
                    icon.name: "go-next"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    enabled: page._navIndex >= 0 && (page._navIndex < page._navCount - 1 || fview.hasDay(fview.dayDataIndex + 1))
                    onClicked: fview.stepHour(1)
                    PlasmaComponents3.ToolTip.visible: hovered
                    PlasmaComponents3.ToolTip.text: page._navIndex === page._navCount - 1 ? i18n("Next day, first hour") : i18n("Next hour")
                    Accessible.name: i18n("Next hour")
                }
            }
        }

        DetailSections {
            width: parent.width
            fview: page.fview
            content: page._content
        }
        Item {
            width: 1
            height: 8
        }
    }
}
