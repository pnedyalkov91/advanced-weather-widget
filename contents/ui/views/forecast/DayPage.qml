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
 * DayPage.qml - the page of one forecast day: the day's hourly forecast in the layout of the "Hourly" tab bar
 * (List / Cards / Strip / Graphs) and, below it, everything the forecast has for the day (DetailModel /
 * DetailSections: weather, wind, precipitation, sun and moon, air quality, pollen, space weather, alerts). A click on an hour opens the hour page (fview.openHour).
 *
 * It also is the `dayItem` the hourly components read: dataIndex, _dayHourlyData, _daySunriseText and
 * _daySunsetText.
 *
 *   fview   the ForecastView (it knows which day is open: dayDataIndex)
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

Item {
    id: page
    required property var fview
    readonly property var weatherRoot: fview.weatherRoot

    // ── what the hourly components read ──────────────────────────────────
    readonly property int dataIndex: fview.dayDataIndex
    readonly property var _day: (weatherRoot && dataIndex >= 0 && dataIndex < weatherRoot.dailyData.length) ? weatherRoot.dailyData[dataIndex] : null
    readonly property var _dayHourlyData: weatherRoot && weatherRoot.hourlyData ? weatherRoot.hourlyData : []
    readonly property string _daySunriseText: {
        if (_day && _day.sunriseTimeText)
            return _day.sunriseTimeText;
        return weatherRoot ? weatherRoot.sunriseTimeText : "--";
    }
    readonly property string _daySunsetText: {
        if (_day && _day.sunsetTimeText)
            return _day.sunsetTimeText;
        return weatherRoot ? weatherRoot.sunsetTimeText : "--";
    }

    readonly property bool _outsideQWeatherRange: {
        if ((Cfg.of(Plasmoid.id).weatherProvider || "adaptive") !== "qWeather")
            return false;
        var ds = _day ? (_day.dateStr || "") : "";
        var parts = ds.split("-");
        if (parts.length < 3)
            return false;
        var dayStartMs = new Date(parseInt(parts[0], 10), parseInt(parts[1], 10) - 1, parseInt(parts[2], 10), 0, 0, 0, 0).getTime();
        return !isNaN(dayStartMs) && dayStartMs >= (new Date()).getTime() + 168 * 3600 * 1000;
    }
    readonly property bool _outsideAemetRange: {
        if ((Cfg.of(Plasmoid.id).weatherProvider || "adaptive") !== "aemet")
            return false;
        if (!weatherRoot || !weatherRoot.dailyData || !weatherRoot.dailyData[0] || !_day)
            return false;
        // AEMET's hourly product covers today and tomorrow by calendar day (see the notes in git history of
        // ForecastView: the third day on has only the daily summary)
        var t = (weatherRoot.dailyData[0].dateStr || "").split("-");
        var d = (_day.dateStr || "").split("-");
        if (t.length < 3 || d.length < 3)
            return false;
        var a = Date.UTC(parseInt(t[0], 10), parseInt(t[1], 10) - 1, parseInt(t[2], 10));
        var b = Date.UTC(parseInt(d[0], 10), parseInt(d[1], 10) - 1, parseInt(d[2], 10));
        return !isNaN(a) && !isNaN(b) && Math.round((b - a) / 86400000) >= 2;
    }

    implicitHeight: column.implicitHeight

    // ── everything the forecast has for the day (DetailModel), in sections of tiles ──
    DetailModel {
        id: details
        fview: page.fview
    }
    readonly property string _dateStr: _day ? (_day.dateStr || "") : ""
    on_DateStrChanged: if (_dateStr !== "")
        fview.envForecast.load(_dateStr)
    Component.onCompleted: if (_dateStr !== "")
        fview.envForecast.load(_dateStr)
    readonly property var _content: details.daySections(_day, fview.hourNav)

    Column {
        id: column
        width: parent.width
        spacing: 0

        // ── hero: the day, its condition and its temperatures ────────────
        Item {
            width: parent.width
            height: Math.max(84, heroText.implicitHeight + 28)

            RowLayout {
                anchors {
                    fill: parent
                    leftMargin: 14
                    rightMargin: 14
                }
                spacing: 12

                WeatherIcon {
                    Layout.alignment: Qt.AlignVCenter
                    iconInfo: page._day ? fview.resolveConditionIcon(page._day.code, false, fview.iconSz) : null
                    iconSize: 56
                }
                ColumnLayout {
                    id: heroText
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 2
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: fview.dayTitle(page.dataIndex)
                        color: fview.themeTextColor
                        font: weatherRoot ? weatherRoot.wf(14, true) : Qt.font({
                            bold: true
                        })
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: page._day && page._day.dateStr ? weatherRoot.formatIsoDate(page._day.dateStr, true) : ""
                        color: fview.themeTextColor
                        opacity: 0.7
                        font: weatherRoot ? weatherRoot.wf(10, false) : Qt.font({})
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        text: page._day && weatherRoot ? weatherRoot.weatherCodeToText(page._day.code) : ""
                        color: fview.themeTextColor
                        font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                    }
                }
                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 4
                    PlasmaComponents3.Label {
                        text: page._day && weatherRoot ? weatherRoot.tempValue(page._day.maxC) : "--"
                        color: "#ff6e40"
                        font: weatherRoot ? weatherRoot.wf(18, true) : Qt.font({
                            bold: true
                        })
                    }
                    PlasmaComponents3.Label {
                        text: "/"
                        color: fview.themeTextColor
                        opacity: 0.6
                        font: weatherRoot ? weatherRoot.wf(14, false) : Qt.font({})
                    }
                    PlasmaComponents3.Label {
                        text: page._day && weatherRoot ? weatherRoot.tempValue(page._day.minC) : "--"
                        color: "#42a5f5"
                        font: weatherRoot ? weatherRoot.wf(14, false) : Qt.font({})
                    }
                }
            }
        }


        // ── the hours: heading + their layout tabs ───────────────────────
        Item {
            width: parent.width
            height: hourlyBar.implicitHeight + 16

            Rectangle {
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    leftMargin: 10
                    rightMargin: 10
                }
                height: 1
                color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.12)
            }
            Column {
                id: hourlyBar
                x: 10
                y: 10
                width: parent.width - 20
                spacing: 6
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: i18n("Hourly forecast")
                    color: fview.themeTextColor
                    opacity: 0.75
                    font: weatherRoot ? weatherRoot.wf(11, true) : Qt.font({
                        bold: true
                    })
                }
                Item {
                    width: parent.width
                    height: hourlyTabs.height
                    LayoutTabs {
                        id: hourlyTabs
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(implicitWidth, parent.width)
                        accessibleName: i18n("Hourly forecast layout")
                        model: fview.hourlyTabModel
                        currentKey: fview.hourlyLayout
                        textColor: fview.themeTextColor
                        labelFont: weatherRoot ? weatherRoot.wf(10, false) : Qt.font({
                            pixelSize: 11
                        })
                        showLabels: page.width >= 400
                        animate: fview.animationsEnabled
                        onActivated: function (key) {
                            Cfg.of(Plasmoid.id).forecastHourlyLayout = key;
                        }
                    }
                }
            }
        }

        // ── the hourly forecast ──────────────────────────────────────────
        Rectangle {
            id: hourlyPanel
            width: parent.width
            readonly property bool _hasHours: page._dayHourlyData.length > 0
            readonly property string _layout: hourlyHost.shownKey
            readonly property real _graphPanelHeight: hourlyLoader.item && hourlyLoader.item.ready ? hourlyLoader.item.fullHeight : (hourlyLoader.item && hourlyLoader.item.expectedHeight > 0 ? hourlyLoader.item.expectedHeight : fview._hourlyGraphGuess)
            readonly property real _listHeight: hourlyLoader.item && hourlyLoader.item.fullHeight !== undefined && _layout === "rows" ? hourlyLoader.item.fullHeight : 8 * 46
            height: !_hasHours ? 96 : (_layout === "rows" ? _listHeight : (_layout === "strip" ? fview._hourlyStripHeight : (_layout === "graphs" ? _graphPanelHeight : fview._hourlyCardHeight + 40 + fview._hourlyScrollbarSpace)))
            clip: true
            color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.04)
            Behavior on height {
                enabled: hourlyPanel._layout !== "graphs"
                NumberAnimation {
                    duration: hourlyHost.transitioning ? Math.round(fview._motionMs * 0.9) : 200
                    easing.type: hourlyHost.transitioning ? Easing.OutCubic : Easing.InOutQuad
                }
            }

            AnimatedLayoutHost {
                id: hourlyHost
                anchors.fill: parent
                targetKey: fview.hourlyLayout
                order: ["rows", "cards", "strip", "graphs"]
                animate: fview.animationsEnabled
                duration: fview._motionMs
                contentReady: !hourlyLoader.active || (hourlyLoader.status === Loader.Ready && (!hourlyLoader.item || hourlyLoader.item.ready !== false))

                PlasmaComponents3.Label {
                    anchors.centerIn: parent
                    width: parent.width - 24
                    visible: !hourlyPanel._hasHours
                    text: page._outsideQWeatherRange ? i18n("QWeather provides hourly forecasts for up to 168 hours (7 days). Daily forecast is still available for this date.") : page._outsideAemetRange ? i18n("AEMET provides hourly forecasts for up to 48 hours. Daily forecast is still available for this date.") : (((Cfg.of(Plasmoid.id).weatherProvider || "adaptive") === "aemet") && weatherRoot && weatherRoot.aemetRateLimited) ? i18n("AEMET: request limit reached for the moment. This will retry automatically - please wait a minute.") : i18n("Loading hourly data…")
                    color: fview.themeTextColor
                    font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                    wrapMode: Text.Wrap
                    horizontalAlignment: Text.AlignHCenter
                }

                Loader {
                    id: hourlyLoader
                    anchors.fill: parent
                    active: !!weatherRoot && hourlyPanel._hasHours
                    asynchronous: true
                    sourceComponent: {
                        switch (hourlyHost.shownKey) {
                        case "rows":
                            return listComponent;
                        case "strip":
                            return stripComponent;
                        case "graphs":
                            return graphsComponent;
                        }
                        return cardsComponent;
                    }
                }

                Component {
                    id: listComponent
                    HourlyList {
                        fview: page.fview
                        dayItem: page
                    }
                }
                Component {
                    id: cardsComponent
                    HourlyCards {
                        fview: page.fview
                        dayItem: page
                    }
                }
                Component {
                    id: stripComponent
                    HourlyStrip {
                        fview: page.fview
                        dayItem: page
                    }
                }
                Component {
                    id: graphsComponent
                    HourlyGraphs {
                        fview: page.fview
                        dayItem: page
                    }
                }
            }
        }
        // ── all the details of the day, below its hours ──────────────────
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
