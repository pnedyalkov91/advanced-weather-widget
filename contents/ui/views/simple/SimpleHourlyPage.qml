/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleHourlyPage.qml - what a click on a day opens in the Simple widget: the hours of that day, in place of the daily forecast
 *
 * Only what the day squares show: the time, the weather icon, the temperature and the wind. A bar on
 * top has the way back, the previous / next day and the day's title; below it the hours in the layout of
 * the daily forecast (List, Cards, Strip, Graphs), the one the layout button in the widget's header sets.
 * Changing the layout slides / fades the hours like the Advanced forecast does.
 *
 * The hours are weatherRoot.hourlyData: whoever opens the page loads them (fetchHourlyForDate).
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "../../js/astronomy/sunpath.js" as SunPath
import "../../components"
import "../forecast"
import "../../store"

Item {
    id: page

    required property var weatherRoot
    required property var resolveConditionIconFn
    property int dayDataIndex: -1
    property string layoutKey: "cards"
    property string glyphFont: ""
    property bool animate: true
    property int motionMs: 330
    // the first / last day that can be opened (the arrows stop there)
    property int firstDay: 0
    property int lastDay: -1

    signal back
    signal stepDay(int delta)

    readonly property var _day: weatherRoot && dayDataIndex >= 0 && dayDataIndex < weatherRoot.dailyData.length ? weatherRoot.dailyData[dayDataIndex] : null
    readonly property bool showWind: Cfg.of(Plasmoid.id).simpleShowForecastCompass !== false
    // the details the graph lists (the "Show in forecast" switches of the Graphs layout, shared with the daily graph)
    readonly property bool fcKp: Cfg.of(Plasmoid.id).simpleForecastShowKpIndex !== false
    readonly property bool showPast: Cfg.of(Plasmoid.id).forecastShowPastHours === true
    readonly property bool isToday: !!weatherRoot && dayDataIndex >= 0 && weatherRoot.isDailyRowToday(dayDataIndex)

    // "Today, 22 Dec" / "Tuesday, 22 Dec"
    readonly property string title: {
        if (!_day || !weatherRoot)
            return "";
        var name = "";
        if (isToday) {
            name = i18n("Today");
        } else {
            var p = (_day.dateStr || "").split("-");
            if (p.length === 3)
                name = Qt.locale().dayName(new Date(p[0], p[1] - 1, p[2]).getDay(), Locale.LongFormat);
        }
        var date = _day.dateStr ? weatherRoot.formatIsoDate(_day.dateStr, true) : "";
        return name !== "" ? name + (date !== "" ? ", " + date : "") : date;
    }

    function _nowMins() {
        var off = weatherRoot ? weatherRoot.locationUtcOffsetMins : 0;
        return SunPath.nowMinsAt(off ? off : undefined);
    }

    // The hours that are shown: the closing entry (the next day's 00:00) is left out; on today the hours that
    // are over are left out too, or faded when "show past weather" is on (as the Advanced forecast does)
    readonly property var hours: {
        var data = weatherRoot ? weatherRoot.hourlyData : null;
        if (!data || !data.length)
            return [];
        var rise = _day && _day.sunriseTimeText ? SunPath.parseMins(_day.sunriseTimeText) : -1;
        var set_ = _day && _day.sunsetTimeText ? SunPath.parseMins(_day.sunsetTimeText) : -1;
        var nowMins = isToday ? _nowMins() - 60 : -1;
        var out = [];
        for (var i = 0; i < data.length; ++i) {
            var h = data[i];
            if (h.isNextDay === true)
                continue;
            var m = SunPath.parseMins(h.hour);
            var past = nowMins >= 0 && m >= 0 && m < nowMins;
            if (past && !showPast)
                continue;
            var night = (m >= 0 && rise >= 0 && set_ >= 0) ? (m < rise || m >= set_) : false;
            out.push({
                entry: h,
                minutes: m,
                past: past,
                isNight: night
            });
        }
        return out;
    }

    function _timeText(h) {
        var key = (h.hour && h.hour !== "--") ? h.hour : "";
        if (key === "")
            return "--";
        var parts = key.split(":");
        if (parts.length >= 2) {
            var dt = new Date();
            dt.setHours(parseInt(parts[0], 10), parseInt(parts[1], 10), 0, 0);
            return weatherRoot.formatTimeObj(dt);
        }
        return key;
    }

    // The entries of the List / Cards / Strip views (see SimpleColumnsView)
    readonly property var items: {
        var wr = page.weatherRoot;
        if (!wr)
            return [];
        return page.hours.map(function (x) {
            var h = x.entry;
            return {
                title: page._timeText(h),
                sub: "",
                iconInfo: page.resolveConditionIconFn(h.code, x.isNight, 48),
                cond: h.code !== undefined && h.code !== null ? wr.weatherCodeToText(h.code, x.isNight) : "",
                windKmh: h.windKmh,
                windDeg: h.windDeg,
                tempC: h.tempC,
                tempMain: wr.tempValue(h.tempC),
                past: x.past,
                highlight: false
            };
        });
    }

    // The entries of the graph
    readonly property var chartItems: {
        var wr = page.weatherRoot;
        var out = [];
        var dayDate = page._day && page._day.dateStr ? page._day.dateStr : "";
        if (!wr)
            return out;
        for (var i = 0; i < page.hours.length; ++i) {
            var x = page.hours[i], h = x.entry;
            var label = page._timeText(h);
            var cond = h.code !== undefined && h.code !== null ? wr.weatherCodeToText(h.code, x.isNight) : "";
            // Kp: the 3-hour NOAA period, else the day's value (as the Advanced hourly graph does)
            var kpv = NaN, kpg = "";
            if (page.fcKp && dayDate !== "") {
                var ke = wr.kpForecastForHour(dayDate, h.hour || "") || wr.kpForecastForDate(dayDate);
                if (ke && isFinite(ke.kp)) {
                    kpv = ke.kp;
                    kpg = ke.gScale || "G0";
                }
            }
            out.push({
                dateStr: (h.hour && h.hour !== "--") ? h.hour : "",
                tempC: h.tempC,
                precipMm: NaN,
                windKmh: h.windKmh,
                windDeg: h.windDeg,
                // what the graph lists for the hour under the pointer ("Show in forecast" switches of the settings)
                pressureHpa: h.pressureHpa,
                kp: kpv,
                gScale: kpg,
                uv: h.uvIndex,
                visibilityKm: h.visibilityKm,
                code: h.code || 0,
                isNight: x.isNight,
                hourText: label,
                titleText: label + (cond ? " \u00b7 " + cond : ""),
                entry: h
            });
        }
        return out;
    }
    readonly property real shadeBefore: {
        for (var i = page.hours.length - 1; i >= 0; --i)
            if (page.hours[i].past)
                return i + 0.5;
        return -1;
    }

    // Waiting for the hours (the request is under way) / none to show
    property bool waiting: true
    Timer {
        interval: 8000
        running: page.waiting
        onTriggered: page.waiting = false
    }
    onHoursChanged: if (hours.length > 0)
        waiting = false

    function _font(px, bold) {
        return page.weatherRoot ? page.weatherRoot.wf(px, bold) : Qt.font({
            bold: bold
        });
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // ── the bar: Back on the left; in the middle, between the arrows, the day: its date, the weather and
        // the low / high of the day ───────────────────────────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            PlasmaComponents3.ToolButton {
                id: backButton
                icon.name: "go-previous"
                text: i18n("Back")
                onClicked: page.back()
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: i18n("Back to the daily forecast")
            }
            Item {
                Layout.fillWidth: true
            }
            PlasmaComponents3.ToolButton {
                icon.name: "go-previous"
                display: PlasmaComponents3.AbstractButton.IconOnly
                enabled: page.dayDataIndex > page.firstDay
                onClicked: page.stepDay(-1)
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: i18n("Previous day")
                Accessible.name: i18n("Previous day")
            }
            PlasmaComponents3.Label {
                text: page.title
                color: Kirigami.Theme.textColor
                font: page._font(12, true)
                elide: Text.ElideRight
                Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            }
            WeatherIcon {
                visible: !!page._day
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 6
                iconInfo: page._day ? page.resolveConditionIconFn(page._day.code, false, 32) : null
                iconSize: 28
            }
            PlasmaComponents3.Label {
                visible: !!page._day && page.width > Kirigami.Units.gridUnit * 30
                text: page._day && page.weatherRoot ? page.weatherRoot.weatherCodeToText(page._day.code) : ""
                color: Kirigami.Theme.textColor
                opacity: 0.8
                font: page._font(10, false)
                elide: Text.ElideRight
                Layout.maximumWidth: Kirigami.Units.gridUnit * 12
            }
            PlasmaComponents3.Label {
                visible: !!page._day
                textFormat: Text.RichText
                text: page._day && page.weatherRoot ? "<font color='#42a5f5'>" + page.weatherRoot.tempValue(page._day.minC) + "</font> / <font color='#ff6e40'><b>" + page.weatherRoot.tempValue(page._day.maxC) + "</b></font>" : ""
                color: Kirigami.Theme.textColor
                font: page._font(11, false)
            }
            PlasmaComponents3.ToolButton {
                icon.name: "go-next"
                display: PlasmaComponents3.AbstractButton.IconOnly
                enabled: page.dayDataIndex < page.lastDay
                onClicked: page.stepDay(1)
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: i18n("Next day")
                Accessible.name: i18n("Next day")
            }
            Item {
                Layout.fillWidth: true
            }
            // (as wide as the Back button, so the day sits in the middle of the page)
            Item {
                Layout.preferredWidth: backButton.width
                Layout.preferredHeight: 1
            }
        }

        // ── the hours ─────────────────────────────────────────────────────────
        AnimatedLayoutHost {
            id: host
            Layout.fillWidth: true
            Layout.fillHeight: true
            targetKey: page.layoutKey
            order: ["rows", "cards", "strip", "graphs"]
            animate: page.animate
            duration: page.motionMs
            liveKeys: ["rows", "cards", "strip"]
            itemKeys: ["rows", "cards", "strip"]
            contentReady: host.shownKey !== "graphs" || (graphLoader.item ? graphLoader.item.ready : false)

            Loader {
                anchors.fill: parent
                active: page.items.length > 0 && host.shownKey === "rows"
                sourceComponent: SimpleRowsView {
                    weatherRoot: page.weatherRoot
                    items: page.items
                    showWind: page.showWind
                    glyphFont: page.glyphFont
                    animate: page.animate
                    motionMs: page.motionMs
                    clickable: false
                }
            }
            Loader {
                anchors.fill: parent
                active: page.items.length > 0 && host.shownKey === "cards"
                sourceComponent: SimpleColumnsView {
                    weatherRoot: page.weatherRoot
                    items: page.items
                    showWind: page.showWind
                    glyphFont: page.glyphFont
                    showCompass: true
                    compassSize: 48
                    iconSize: 40
                    minItemW: Kirigami.Units.gridUnit * 5
                    maxItemH: Kirigami.Units.gridUnit * 14
                    animate: page.animate
                    motionMs: page.motionMs
                    clickable: false
                }
            }
            Loader {
                anchors.fill: parent
                active: page.items.length > 0 && host.shownKey === "strip"
                sourceComponent: SimpleStripView {
                    weatherRoot: page.weatherRoot
                    items: page.items
                    showWind: page.showWind
                    glyphFont: page.glyphFont
                    animate: page.animate
                    motionMs: page.motionMs
                    clickable: false
                }
            }
            Loader {
                id: graphLoader
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                active: page.items.length > 1 && host.shownKey === "graphs"
                sourceComponent: SimpleHourlyGraph {
                    weatherRoot: page.weatherRoot
                    resolveConditionIconFn: page.resolveConditionIconFn
                    chartItems: page.chartItems
                    glyphFont: page.glyphFont
                    shadeBefore: page.shadeBefore
                }
            }
        }
    }

    // ── no hours (yet) ────────────────────────────────────────────────────────
    PlasmaComponents3.BusyIndicator {
        anchors.centerIn: parent
        running: visible
        visible: page.items.length === 0 && page.waiting
    }
    PlasmaComponents3.Label {
        anchors.centerIn: parent
        width: parent.width - 40
        visible: page.items.length === 0 && !page.waiting
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        opacity: 0.7
        text: i18n("The hourly forecast of this day is not available.")
    }
}
