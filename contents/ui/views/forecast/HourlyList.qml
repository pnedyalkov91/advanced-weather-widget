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
 * HourlyList.qml - the hourly forecast of one day as a list: one row per hour (time, icon, condition,
 * chance of rain, temperature), with the sunrise / sunset as rows of their own. A click on an hour opens
 * its page (fview.openHour). It does not scroll by itself: the page it sits in does (fullHeight).
 *
 *   fview     the ForecastView
 *   dayItem   the day page (dataIndex, _dayHourlyData, _daySunriseText, _daySunsetText)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/core/weather.js" as W
import "../../js/core/iconResolver.js" as IconResolver
import "../../js/astronomy/sunpath.js" as SunPath
import "../../components"

Item {
    id: listRoot
    required property var fview
    required property var dayItem

    readonly property real rowH: 46
    readonly property bool ready: true
    readonly property real fullHeight: listColumn.implicitHeight + 8
    implicitHeight: fullHeight

    // the rows come in one after the other (CardEntrance) while the list is new; "entering" is true for its
    // first moments only
    property bool entering: true
    Timer {
        interval: 1200
        running: true
        onTriggered: listRoot.entering = false
    }

    // the hours (and the sunrise / sunset rows between them), as the cards list them
    readonly property var _entries: {
        var data = dayItem._dayHourlyData;
        if (!data || !data.length)
            return [];
        var nowMins = -1;
        if (fview._rowIsToday(dayItem.dataIndex)) {
            nowMins = fview._nowMins() - 60;
        }
        var source;
        if (fview.showPastHoursGreyed) {
            source = nowMins >= 0 ? data.map(function (h) {
                var m = SunPath.parseMins(h.hour);
                return (h.isNextDay !== true && m >= 0 && m < nowMins) ? Object.assign({}, h, {
                    isPast: true
                }) : h;
            }) : data;
        } else {
            source = nowMins >= 0 ? data.filter(function (h) {
                var m = SunPath.parseMins(h.hour);
                return h.isNextDay === true || m < 0 || m >= nowMins;
            }) : data;
        }
        // (the closing entry, the next day's 00:00, is not an hour of this day)
        source = source.filter(function (h) {
            return h.isNextDay !== true;
        });
        if (!fview.showSunEvents)
            return source;
        var rise = SunPath.parseMins(dayItem._daySunriseText);
        var set_ = SunPath.parseMins(dayItem._daySunsetText);
        var riseDone = rise < 0 || (nowMins >= 0 && rise < nowMins);
        var setDone = set_ < 0 || (nowMins >= 0 && set_ < nowMins);
        var out = [];
        source.forEach(function (h) {
            var hm = SunPath.parseMins(h.hour);
            if (!riseDone && hm >= 0 && hm > rise) {
                out.push({
                    isSunrise: true,
                    time: dayItem._daySunriseText
                });
                riseDone = true;
            }
            if (!setDone && hm >= 0 && hm > set_) {
                out.push({
                    isSunset: true,
                    time: dayItem._daySunsetText
                });
                setDone = true;
            }
            out.push(h);
        });
        return out;
    }

    Column {
        id: listColumn
        x: 0
        y: 4
        width: parent.width
        spacing: 0

        Repeater {
            model: listRoot._entries
            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool isSun: modelData.isSunrise === true || modelData.isSunset === true
                readonly property color text: listRoot.fview.themeTextColor
                readonly property bool isNight: {
                    if (isSun || !modelData.hour)
                        return false;
                    var m = SunPath.parseMins(modelData.hour);
                    var rise = SunPath.parseMins(listRoot.dayItem._daySunriseText);
                    var set_ = SunPath.parseMins(listRoot.dayItem._daySunsetText);
                    return (m >= 0 && rise >= 0 && set_ >= 0) ? (m < rise || m >= set_) : false;
                }
                readonly property string timeText: {
                    var s = isSun ? modelData.time : modelData.hour;
                    return listRoot.fview.weatherRoot ? listRoot.fview.weatherRoot.formatTimeForDisplay(s) : (s || "--");
                }
                readonly property string rainText: {
                    if (isSun)
                        return "";
                    var pp = W.hourlyPrecipProbText(modelData.precipProb, modelData.code);
                    if (pp !== null && pp !== undefined)
                        return pp;
                    if (modelData.precipMm !== undefined && !isNaN(modelData.precipMm) && modelData.precipMm > 0 && W.isPrecipCode(modelData.code))
                        return listRoot.fview.weatherRoot.precipValue(modelData.precipMm);
                    return "";
                }

                width: parent.width
                height: Math.max(listRoot.rowH, rowLay.implicitHeight + 10)
                opacity: stage.progress * (modelData.isPast === true ? listRoot.fview._pastHourOpacity : 1)
                transform: Translate {
                    x: stage.dx
                }
                CardEntrance {
                    id: stage
                    index: row.index
                    shift: 40
                    shrink: 1
                    progress: listRoot.entering && listRoot.fview.animationsEnabled ? 0 : 1
                    duration: Math.round(listRoot.fview._motionMs * 0.9)
                    stagger: Math.round(listRoot.fview._motionMs * 0.1)
                }
                Component.onCompleted: stage.start(listRoot.entering, listRoot.fview.animationsEnabled)

                Rectangle {
                    anchors {
                        fill: parent
                        leftMargin: 6
                        rightMargin: 6
                        topMargin: 1
                        bottomMargin: 1
                    }
                    radius: 8
                    color: Qt.rgba(row.text.r, row.text.g, row.text.b, hover.hovered && !row.isSun ? 0.10 : (row.index % 2 === 0 ? 0.04 : 0))
                    Behavior on color {
                        ColorAnimation {
                            duration: 120
                        }
                    }
                }

                RowLayout {
                    id: rowLay
                    anchors {
                        fill: parent
                        leftMargin: 14
                        rightMargin: 14
                    }
                    spacing: 8

                    PlasmaComponents3.Label {
                        Layout.preferredWidth: 64
                        text: row.timeText
                        color: row.text
                        font: listRoot.fview.weatherRoot ? listRoot.fview.weatherRoot.wf(11, true) : Qt.font({
                            bold: true
                        })
                    }

                    WeatherIcon {
                        Layout.preferredWidth: 32
                        Layout.alignment: Qt.AlignVCenter
                        iconInfo: row.isSun ? IconResolver.resolve(row.modelData.isSunrise ? "sunrise" : "sunset", 32, listRoot.fview.iconsBaseDir, listRoot.fview.itemsIconTheme) : listRoot.fview.resolveConditionIcon(row.modelData.code || 0, row.isNight, listRoot.fview.iconSz)
                        iconSize: row.isSun ? 28 : 32
                        iconColor: row.isSun ? row.text : Kirigami.Theme.textColor
                    }

                    // the condition, and under it the details that are switched on (wind, pressure ...)
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 2
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: row.isSun ? (row.modelData.isSunrise ? i18n("Sunrise") : i18n("Sunset")) : (listRoot.fview.weatherRoot && row.modelData.code !== undefined ? listRoot.fview.weatherRoot.weatherCodeToText(row.modelData.code, row.isNight) : "")
                            color: row.text
                            opacity: row.isSun ? 0.7 : 1
                            font: listRoot.fview.weatherRoot ? listRoot.fview.weatherRoot.wf(10, false) : Qt.font({})
                        }
                        StatFlow {
                            Layout.fillWidth: true
                            Layout.preferredHeight: implicitHeight
                            visible: !row.isSun && items.length > 0
                            fview: listRoot.fview
                            items: row.isSun ? [] : listRoot.fview.statItems(row.modelData, true, false)
                            fontPx: 9
                            iconSize: 13
                            itemSpacing: 10
                        }
                    }

                    RowLayout {
                        visible: row.rainText !== ""
                        Layout.preferredWidth: 62
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 2
                        WeatherIcon {
                            iconInfo: IconResolver.resolve("umbrella", 22, listRoot.fview.iconsBaseDir, listRoot.fview.itemsIconTheme)
                            iconSize: 22
                            iconColor: row.text
                            opacity: 0.8
                        }
                        PlasmaComponents3.Label {
                            text: row.rainText
                            color: row.text
                            opacity: 0.8
                            font: listRoot.fview.weatherRoot ? listRoot.fview.weatherRoot.wf(9, false) : Qt.font({})
                        }
                    }
                    Item {
                        visible: row.rainText === ""
                        Layout.preferredWidth: 62
                    }

                    PlasmaComponents3.Label {
                        Layout.preferredWidth: 50
                        horizontalAlignment: Text.AlignRight
                        visible: !row.isSun
                        text: listRoot.fview.weatherRoot ? listRoot.fview.weatherRoot.tempValue(row.modelData.tempC) : "--"
                        color: row.text
                        font: listRoot.fview.weatherRoot ? listRoot.fview.weatherRoot.wf(12, true) : Qt.font({
                            bold: true
                        })
                    }
                    Kirigami.Icon {
                        visible: !row.isSun
                        source: "arrow-right"
                        Layout.preferredWidth: 12
                        Layout.preferredHeight: 12
                        opacity: 0.4
                    }
                    Item {
                        visible: row.isSun
                        Layout.preferredWidth: 62
                    }
                }

                HoverHandler {
                    id: hover
                    enabled: !row.isSun
                    cursorShape: Qt.PointingHandCursor
                }
                TapHandler {
                    enabled: !row.isSun
                    onTapped: listRoot.fview.openHour(row.modelData)
                }
            }
        }
    }
}
