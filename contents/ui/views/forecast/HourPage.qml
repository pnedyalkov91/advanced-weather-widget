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
 * chance and amount of precipitation, pressure, UV, visibility ...). Its time, icon and condition, and the
 * arrows that step to the hour before / after it (over midnight into the previous / next day), are in the header.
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

        // (the hour itself - its time, icon and condition - and the arrows to the neighbouring hours are in the header)
        Item {
            width: 1
            height: 8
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
