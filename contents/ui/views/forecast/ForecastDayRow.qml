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
 * ForecastDayRow.qml - The row of one forecast day in the list layout (weekday, icon, condition, rain, temperatures); a click opens the day
 *
 * Was an inline block of ForecastView.qml; moved here unchanged except for the scope it used to inherit:
 *   fview      the ForecastView (was `forecastRoot`)
 *   dayItem   the day delegate this item sits in (dataIndex, _dayHourlyData, ... were bare names)
 *   fview.wiFontLoader  the weather-icon font loader (was `wiFont`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "../../js/core/weather.js" as W
import "../../js/core/iconResolver.js" as IconResolver
import "../../components"
import "../../store"

Rectangle {
    id: dayRow
    required property var fview
    required property var dayItem

    width: parent.width
    // With the daily cards / strip / graph the rows are not listed (they show the same
    // values); an opened day gets a separator instead, see hourlySeparator
    height: fview.dailyRows ? Math.max(52, rowLayoutInner.implicitHeight + 12) : 0
    visible: height > 0
    color: rowHover.hovered ? Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.08) : "transparent"
    Behavior on color {
        ColorAnimation {
            duration: 120
        }
    }

    RowLayout {
        id: rowLayoutInner
        anchors {
            fill: parent
            leftMargin: 10
            rightMargin: 14
        }
        spacing: 0

        Kirigami.Icon {
            source: "arrow-right"
            width: 14
            height: 14
            opacity: 0.45
            Layout.alignment: Qt.AlignVCenter
            Layout.rightMargin: 6
        }

        ColumnLayout {
            Layout.preferredWidth: 110
            Layout.minimumWidth: 110
            Layout.maximumWidth: 110
            Layout.alignment: Qt.AlignVCenter
            spacing: 1
            PlasmaComponents3.Label {
                width: parent.width
                elide: Text.ElideRight
                text: {
                    var di = dayItem.dataIndex;
                    if (fview._rowIsToday(di))
                        return i18n("Today");
                    var ds = fview.weatherRoot.dailyData[di].dateStr;
                    if (!ds)
                        return "";
                    var parts = ds.split("-");
                    if (parts.length !== 3)
                        return "";
                    var d = new Date(parts[0], parts[1] - 1, parts[2]);
                    return Qt.locale().dayName(d.getDay(), Locale.LongFormat);
                }
                color: fview.themeTextColor
                font: fview.weatherRoot.wf(12, true)
            }
            PlasmaComponents3.Label {
                text: {
                    var ds = fview.weatherRoot.dailyData[dayItem.dataIndex].dateStr || "";
                    if (!ds)
                        return "";
                    return fview.weatherRoot.formatIsoDate(ds, true);
                }
                color: fview.themeTextColor
                font: fview.weatherRoot.wf(9, false)
            }
        }

        WeatherIcon {
            iconInfo: fview.resolveConditionIcon(fview.weatherRoot.dailyData[dayItem.dataIndex].code, false, fview.iconSz)
            iconSize: 28
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            Layout.rightMargin: 4
        }

        // the condition, and under it the details that are switched on (wind, pressure ...)
        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: 3
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                text: fview.weatherRoot.weatherCodeToText(fview.weatherRoot.dailyData[dayItem.dataIndex].code)
                color: fview.themeTextColor
                font: fview.weatherRoot.wf(11, false)
                wrapMode: Text.WordWrap
            }
            StatFlow {
                Layout.fillWidth: true
                Layout.preferredHeight: implicitHeight
                visible: items.length > 0
                fview: dayRow.fview
                items: dayRow.fview.statItems(dayRow.fview.weatherRoot.dailyData[dayItem.dataIndex], false, false)
                fontPx: 9
                iconSize: 13
            }
        }

        Item {
            Layout.preferredWidth: 5
        }

        // the rain: [umbrella] chance · [drop] amount, or what the provider gives of the two
        RainLabel {
            id: rainItem
            readonly property var _d: fview.weatherRoot.dailyData[dayItem.dataIndex]
            fview: dayRow.fview
            prob: _d.precipProb
            mm: _d.precipMm
            showAmount: !fview._dailyPrecipSumOn
            iconSize: fview.iconSz
            fontPx: 10
            visible: fview._isNum(_d.precipProb) || (showAmount && fview._isNum(_d.precipMm) && _d.precipMm > 0)
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: implicitWidth
            Layout.preferredHeight: implicitHeight
            Layout.rightMargin: 14
        }

        RowLayout {
            spacing: 2
            Layout.alignment: Qt.AlignRight
            Layout.preferredWidth: Math.max(fview._forecastTempColumnWidth, implicitWidth)
            Layout.minimumWidth: fview._forecastTempColumnWidth
            Layout.maximumWidth: Math.max(fview._forecastTempColumnWidth, implicitWidth)
            Item {
                Layout.fillWidth: true
            }
            PlasmaComponents3.Label {
                text: fview.weatherRoot.tempValue(fview.weatherRoot.dailyData[dayItem.dataIndex].minC)
                color: "#42a5f5"
                font: fview.weatherRoot.wf(12, false)
            }
            PlasmaComponents3.Label {
                text: "/"
                color: fview.themeTextColor
                font: fview.weatherRoot.wf(12, false)
            }
            PlasmaComponents3.Label {
                text: fview.weatherRoot.tempValue(fview.weatherRoot.dailyData[dayItem.dataIndex].maxC)
                color: "#ff6e40"
                font: fview.weatherRoot.wf(12, true)
            }
        }
    }

    HoverHandler {
        id: rowHover
        cursorShape: Qt.PointingHandCursor
    }
    // a click opens the page of the day
    TapHandler {
        onTapped: fview.openDay(dayItem.dataIndex)
    }
}
