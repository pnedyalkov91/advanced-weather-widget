/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleDaily.qml - the daily forecast of the Simple widget as List, Cards or Strip
 *
 * (The Graphs layout is SimpleView's own chart.) The days are the ones the forecast settings choose
 * (forecastDays, "Show Today"). Clicking a day emits dayActivated(index in weatherRoot.dailyData):
 * the Simple widget opens that day's hourly forecast.
 *
 *   layoutKey   "rows" (List) | "cards" | "strip"
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../../store"

Item {
    id: daily

    required property var weatherRoot
    required property var resolveConditionIconFn
    property string layoutKey: "cards"
    property string glyphFont: ""
    property bool animate: true
    property int motionMs: 330

    signal dayActivated(int dataIndex)

    readonly property int forecastDays: Cfg.of(Plasmoid.id).forecastDays || 5
    readonly property bool showToday: Cfg.of(Plasmoid.id).forecastShowToday !== false
    readonly property bool showWind: Cfg.of(Plasmoid.id).simpleShowForecastCompass !== false

    function _dayName(day, di, longName) {
        if (weatherRoot && weatherRoot.isDailyRowToday(di))
            return i18n("Today");
        var ds = day.dateStr || "";
        if (ds) {
            var p = ds.split("-");
            if (p.length === 3)
                return Qt.locale().dayName(new Date(parseInt(p[0]), parseInt(p[1]) - 1, parseInt(p[2])).getDay(), longName ? Locale.LongFormat : Locale.ShortFormat);
        }
        return new Date(day.time * 1000).toLocaleDateString(Qt.locale(), longName ? "dddd" : "ddd");
    }

    // The entries of the views (see SimpleColumnsView)
    readonly property var items: {
        var wr = daily.weatherRoot;
        if (!wr || !wr.dailyData)
            return [];
        var total = Math.min(daily.forecastDays, wr.dailyData.length);
        var out = [];
        for (var i = daily.showToday ? 0 : 1; i < total; ++i) {
            var d = wr.dailyData[i];
            var date = "";
            if (d.dateStr)
                date = wr.formatIsoDate(d.dateStr, true);
            else if (d.time)
                date = wr.formatDateObj(new Date(d.time * 1000), true);
            out.push({
                dataIndex: i,
                title: daily._dayName(d, i, true),
                titleShort: daily._dayName(d, i, false),
                sub: date,
                iconInfo: daily.resolveConditionIconFn(d.code, false, 48),
                cond: d.code !== undefined ? wr.weatherCodeToText(d.code) : "",
                windKmh: d.windKmh,
                windDeg: d.windDir,
                minC: d.minC,
                maxC: d.maxC,
                tempLow: wr.tempValue(d.minC),
                tempHigh: wr.tempValue(d.maxC),
                highlight: wr.isDailyRowToday(i),
                past: false
            });
        }
        return out;
    }

    Loader {
        anchors.fill: parent
        active: daily.visible
        sourceComponent: daily.layoutKey === "rows" ? rowsComponent : (daily.layoutKey === "strip" ? stripComponent : columnsComponent)
    }

    Component {
        id: rowsComponent
        SimpleRowsView {
            weatherRoot: daily.weatherRoot
            items: daily.items
            showWind: daily.showWind
            glyphFont: daily.glyphFont
            animate: daily.animate
            motionMs: daily.motionMs
            onActivated: function (i) {
                daily.dayActivated(daily.items[i].dataIndex);
            }
        }
    }
    Component {
        id: columnsComponent
        SimpleColumnsView {
            weatherRoot: daily.weatherRoot
            items: daily.items
            showWind: daily.showWind
            glyphFont: daily.glyphFont
            showCompass: true
            animate: daily.animate
            motionMs: daily.motionMs
            onActivated: function (i) {
                daily.dayActivated(daily.items[i].dataIndex);
            }
        }
    }
    Component {
        id: stripComponent
        SimpleStripView {
            weatherRoot: daily.weatherRoot
            items: daily.items
            showWind: daily.showWind
            glyphFont: daily.glyphFont
            animate: daily.animate
            motionMs: daily.motionMs
            onActivated: function (i) {
                daily.dayActivated(daily.items[i].dataIndex);
            }
        }
    }
}
