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
 * ForecastDayRow.qml - The collapsed row of one forecast day (weekday, icon, temperatures, precipitation, expand chevron)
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
    // With the daily graph the rows are not listed (the graphs show the same
    // values); an opened day gets a separator instead, see hourlySeparator
    height: fview.dailyGraphs ? 0 : Math.max(52, rowLayoutInner.implicitHeight + 12)
    visible: height > 0
    color: (rowMouse.containsMouse || (fview.expandAll && !fview._collapsedDays[fview.weatherRoot.dailyData[dayItem.dataIndex].dateStr || ""]) || fview.expandedIndex === dayItem.index) ? Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.08) : "transparent"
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

        // ── visibility flags for the optional per-day stat items,
        // used to decide when to show a "•" separator between them ──
        readonly property bool _windVisible: fview.showWind && (((Cfg.of(Plasmoid.id).weatherProvider || "adaptive") === "aemet") || !isNaN(fview.weatherRoot.dailyData[dayItem.dataIndex].windKmh))
        readonly property bool _pressureVisible: Cfg.of(Plasmoid.id).forecastShowPressure === true
        readonly property bool _kpVisible: Cfg.of(Plasmoid.id).forecastShowKpIndex === true
        readonly property bool _uvVisible: Cfg.of(Plasmoid.id).forecastShowUvIndex === true
        readonly property bool _precipVisible: Cfg.of(Plasmoid.id).forecastShowPrecipSum === true
        readonly property bool _visibilityVisible: Cfg.of(Plasmoid.id).forecastShowVisibility === true

        Kirigami.Icon {
            source: ((fview.expandAll && !fview._collapsedDays[fview.weatherRoot.dailyData[dayItem.dataIndex].dateStr || ""]) || fview.expandedIndex === dayItem.index) ? "arrow-down" : "arrow-right"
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

        PlasmaComponents3.Label {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: fview.weatherRoot.weatherCodeToText(fview.weatherRoot.dailyData[dayItem.dataIndex].code)
            color: fview.themeTextColor
            font: fview.weatherRoot.wf(11, false)
            wrapMode: Text.WordWrap
        }

        Item {
            Layout.preferredWidth: 5
        }

        RowLayout {
            visible: rowLayoutInner._windVisible
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: Math.max(fview._forecastWindColumnWidth, implicitWidth)
            Layout.minimumWidth: fview._forecastWindColumnWidth
            Layout.maximumWidth: Math.max(fview._forecastWindColumnWidth, implicitWidth)
            spacing: 1

            Item {
                Layout.fillWidth: true
            }

            Item {
                visible: !isNaN(fview.weatherRoot.dailyData[dayItem.dataIndex].windDir)
                implicitWidth: fview.iconSz
                implicitHeight: fview.iconSz
                Layout.alignment: Qt.AlignVCenter

                Text {
                    anchors.centerIn: parent
                    text: W.windDirectionGlyph(fview.weatherRoot.dailyData[dayItem.dataIndex].windDir)
                    color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
                    font.family: fview.wiFontLoader.status === FontLoader.Ready ? fview.wiFontLoader.font.family : ""
                    font.pixelSize: fview.iconSz
                }
            }

            PlasmaComponents3.Label {
                text: fview.weatherRoot.windValue(fview.weatherRoot.dailyData[dayItem.dataIndex].windKmh)
                color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
                font: fview.weatherRoot.wf(10, false)
                elide: Text.ElideRight
            }

            Item {
                Layout.fillWidth: true
            }
        }

        PlasmaComponents3.Label {
            visible: rowLayoutInner._pressureVisible && rowLayoutInner._windVisible
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            text: "•"
            color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.4)
            font: fview.weatherRoot.wf(10, false)
        }

        RowLayout {
            visible: Cfg.of(Plasmoid.id).forecastShowPressure === true
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            Layout.preferredWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            Layout.minimumWidth: fview._forecastStatColumnWidth
            Layout.maximumWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            spacing: 4
            WeatherIcon {
                iconInfo: IconResolver.resolve("pressure", fview.iconSz, fview.iconsBaseDir, fview.itemsIconTheme)
                iconSize: fview.iconSz
            }
            PlasmaComponents3.Label {
                text: fview.weatherRoot.pressureValue(fview.weatherRoot.dailyData[dayItem.dataIndex].pressureHpa)
                color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
                font: fview.weatherRoot.wf(10, false)
            }
        }

        PlasmaComponents3.Label {
            visible: rowLayoutInner._kpVisible && (rowLayoutInner._windVisible || rowLayoutInner._pressureVisible)
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            text: "•"
            color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.4)
            font: fview.weatherRoot.wf(10, false)
        }

        RowLayout {
            visible: Cfg.of(Plasmoid.id).forecastShowKpIndex === true
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            Layout.preferredWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            Layout.minimumWidth: fview._forecastStatColumnWidth
            Layout.maximumWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            spacing: 4
            WeatherIcon {
                iconInfo: IconResolver.resolve("spaceweather", fview.iconSz, fview.iconsBaseDir, fview.itemsIconTheme)
                iconSize: fview.iconSz
            }
            PlasmaComponents3.Label {
                text: {
                    var e = fview.weatherRoot.kpForecastForDate(fview.weatherRoot.dailyData[dayItem.dataIndex].dateStr || "");
                    if (!e || isNaN(e.kp))
                        return i18n("No information");
                    return "Kp " + e.kp.toFixed(1) + " (" + (e.gScale || "G0") + ")";
                }
                color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
                font: fview.weatherRoot.wf(10, false)
            }
        }

        PlasmaComponents3.Label {
            visible: rowLayoutInner._uvVisible && (rowLayoutInner._windVisible || rowLayoutInner._pressureVisible || rowLayoutInner._kpVisible)
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            text: "•"
            color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.4)
            font: fview.weatherRoot.wf(10, false)
        }

        RowLayout {
            visible: Cfg.of(Plasmoid.id).forecastShowUvIndex === true
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            Layout.preferredWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            Layout.minimumWidth: fview._forecastStatColumnWidth
            Layout.maximumWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            spacing: 4
            WeatherIcon {
                iconInfo: IconResolver.resolve("uvindex", fview.iconSz, fview.iconsBaseDir, fview.itemsIconTheme)
                iconSize: fview.iconSz
            }
            PlasmaComponents3.Label {
                text: {
                    var uv = fview.weatherRoot.dailyData[dayItem.dataIndex].uvMax;
                    return isNaN(uv) ? "--" : "UV " + uv.toFixed(1);
                }
                color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
                font: fview.weatherRoot.wf(10, false)
            }
        }

        PlasmaComponents3.Label {
            visible: rowLayoutInner._precipVisible && (rowLayoutInner._windVisible || rowLayoutInner._pressureVisible || rowLayoutInner._kpVisible || rowLayoutInner._uvVisible)
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            text: "•"
            color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.4)
            font: fview.weatherRoot.wf(10, false)
        }

        RowLayout {
            visible: Cfg.of(Plasmoid.id).forecastShowPrecipSum === true
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            Layout.preferredWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            Layout.minimumWidth: fview._forecastStatColumnWidth
            Layout.maximumWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            spacing: 4
            WeatherIcon {
                iconInfo: IconResolver.resolve("precipsum", fview.iconSz, fview.iconsBaseDir, fview.itemsIconTheme)
                iconSize: fview.iconSz
            }
            PlasmaComponents3.Label {
                text: fview.weatherRoot.precipSumText(fview.weatherRoot.dailyData[dayItem.dataIndex].precipMm)
                color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
                font: fview.weatherRoot.wf(10, false)
            }
        }

        PlasmaComponents3.Label {
            visible: rowLayoutInner._visibilityVisible && (rowLayoutInner._windVisible || rowLayoutInner._pressureVisible || rowLayoutInner._kpVisible || rowLayoutInner._uvVisible || rowLayoutInner._precipVisible)
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            text: "•"
            color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.4)
            font: fview.weatherRoot.wf(10, false)
        }

        RowLayout {
            visible: Cfg.of(Plasmoid.id).forecastShowVisibility === true
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            Layout.preferredWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            Layout.minimumWidth: fview._forecastStatColumnWidth
            Layout.maximumWidth: Math.max(fview._forecastStatColumnWidth, implicitWidth)
            spacing: 4
            WeatherIcon {
                iconInfo: IconResolver.resolve("visibility", fview.iconSz, fview.iconsBaseDir, fview.itemsIconTheme)
                iconSize: fview.iconSz
            }
            PlasmaComponents3.Label {
                text: fview.weatherRoot.visibilityValue(fview.weatherRoot.dailyData[dayItem.dataIndex].visibilityKm)
                color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
                font: fview.weatherRoot.wf(10, false)
            }
        }

        PlasmaComponents3.Label {
            visible: rowLayoutInner._windVisible || rowLayoutInner._pressureVisible || rowLayoutInner._kpVisible || rowLayoutInner._uvVisible || rowLayoutInner._precipVisible || rowLayoutInner._visibilityVisible
            Layout.alignment: Qt.AlignVCenter
            Layout.leftMargin: 6
            Layout.rightMargin: 6
            text: "•"
            color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.4)
            font: fview.weatherRoot.wf(10, false)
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

    MouseArea {
        id: rowMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            var dateStr = fview.weatherRoot.dailyData[dayItem.dataIndex].dateStr || "";
            if (fview.expandAll) {
                // Toggle this specific day's collapsed state
                var col = Object.assign({}, fview._collapsedDays);
                if (col[dateStr]) {
                    delete col[dateStr];
                } else {
                    col[dateStr] = true;
                }
                fview._collapsedDays = col;
            } else {
                if (fview.expandedIndex === dayItem.index) {
                    fview.expandedIndex = -1;
                } else {
                    fview.expandedIndex = dayItem.index;
                    if (fview.weatherRoot) {
                        fview.weatherRoot.hourlyData = [];
                        fview.weatherRoot.fetchHourlyForDate(dateStr);
                    }
                }
            }
        }
    }
}
