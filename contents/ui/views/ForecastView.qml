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
 * ForecastView.qml - "Forecast" tab of the main widget popup
 *
 * Three pages, one inside the other (the page slides in from the side, see forecast/AnimatedLayoutHost.qml):
 *   days   the days in the layout of the header's tab bar: List (rows), Cards, Strip or Graphs.
 *          They show the temperatures, the condition and the rain, and the details that are switched on in the settings
 *          (wind, pressure ...) - all of them are on the pages
 *   day    a click on a day: its weather in detail (wind, pressure, UV, sunrise / sunset ...) and its
 *          hourly forecast as List, Cards, Strip or Graphs (forecast/DayPage.qml)
 *   hour   a click on an hour: the details of that hour (forecast/HourPage.qml)
 * The header (forecast/ForecastHeader.qml) has the layout tabs of the days, or the back button.
 * With the graph layouts the temperature graph can be joined by a graph per detail (wind, pressure ...);
 * see _showStatsInLayouts.
 * The graphs use components/history/HistoryChartGraphs.qml (Qt Graphs) and fall back to
 * components/history/HistoryChartKQC.qml (KDE Quick Charts), the same charts as the History tab.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

import "../js/core/weather.js" as W
import "../js/core/iconResolver.js" as IconResolver
import "../js/core/configUtils.js" as ConfigUtils
import "../js/core/debug.js" as Dbg
import "../js/core/wheel.js" as Wheel
import "../js/astronomy/sunpath.js" as SunPath
import "forecast"
import "../store"

Item {
    id: forecastRoot

    // Cached theme colors - a single PlasmaTheme attachment on the view root
    // instead of one per item: every Kirigami.Theme attachment re-syncs
    // (connect+disconnect on the window object) on each window expose, which
    // froze popup opening while hundreds of delegate items were alive.
    readonly property color themeTextColor: Kirigami.Theme.textColor
    readonly property color themeBackgroundColor: Kirigami.Theme.backgroundColor
    readonly property color themeHighlightColor: Kirigami.Theme.highlightColor
    property var weatherRoot
    property var verticalScrollView

    // ── Pages: days → day → hour ────────────────────────────────────────────
    property string page: "days"
    // Index (in weatherRoot.dailyData) of the open day, and the open hour (an entry of weatherRoot.hourlyData)
    property int dayDataIndex: -1
    property bool _daySwitching: false
    property var hourEntry: null
    // (FullView asks whether the forecast has been "activated" - there is nothing to open automatically any more)
    property bool _autoOpenDone: true

    readonly property var hourlyTabModel: [
        {
            key: "rows",
            label: i18nc("@item forecast layout, one row per hour", "List")
        },
        {
            key: "cards",
            label: i18n("Cards")
        },
        {
            key: "strip",
            label: i18n("Strip")
        },
        {
            key: "graphs",
            label: i18n("Graphs")
        }
    ]

    // The hours of the open day that can be stepped through on the hour page
    readonly property var hourNav: {
        var d = weatherRoot ? weatherRoot.hourlyData : null;
        return d ? d.filter(function (h) {
            return h.isNextDay !== true;
        }) : [];
    }
    readonly property int hourNavIndex: {
        if (!hourEntry)
            return -1;
        for (var i = 0; i < hourNav.length; ++i) {
            var h = hourNav[i];
            if ((h.timeIso !== undefined && h.timeIso === hourEntry.timeIso) || (h.timeIso === undefined && h.hour === hourEntry.hour))
                return i;
        }
        return -1;
    }

    /** "Today" or the weekday of the day at weatherRoot.dailyData[di] */
    function dayTitle(di) {
        if (!weatherRoot || di < 0 || di >= weatherRoot.dailyData.length)
            return "";
        if (_rowIsToday(di))
            return i18n("Today");
        var parts = (weatherRoot.dailyData[di].dateStr || "").split("-");
        return parts.length === 3 ? Qt.locale().dayName(new Date(parts[0], parts[1] - 1, parts[2]).getDay(), Locale.LongFormat) : "";
    }

    readonly property string pageTitle: {
        if (!weatherRoot || page === "days")
            return "";
        var ds = (dayDataIndex >= 0 && dayDataIndex < weatherRoot.dailyData.length) ? (weatherRoot.dailyData[dayDataIndex].dateStr || "") : "";
        var date = ds ? weatherRoot.formatIsoDate(ds, true) : "";
        var name = dayTitle(dayDataIndex);
        var day = name !== "" ? name + (date !== "" ? ", " + date : "") : date;
        if (page === "day")
            return day;
        return (hourEntry ? weatherRoot.formatTimeForDisplay(hourEntry.hour) + " · " : "") + day;
    }

    /** Opens the page of the day at weatherRoot.dailyData[di] and loads its hours.
     *  Changing the day on the day page slides the old day out and the new one in (towards the left when
     *  the new day comes after the old one). */
    function openDay(di) {
        if (!weatherRoot || di < 0 || di >= weatherRoot.dailyData.length)
            return;
        if (page === "day" && dayDataIndex !== di) {
            var dir = di > dayDataIndex ? 1 : -1;
            pageHost.transitionWith(dir, function () {
                forecastRoot._applyDay(di, true);
            });
            return;
        }
        _applyDay(di, false);
    }

    function _applyDay(di, rebuild) {
        // (changing day while on the day page builds the page anew: no scroll positions or zoom of the last day)
        if (rebuild) {
            _daySwitching = true;
            Qt.callLater(function () {
                forecastRoot._daySwitching = false;
            });
            scrollToTop();
        }
        dayDataIndex = di;
        hourEntry = null;
        weatherRoot.hourlyData = [];
        weatherRoot.fetchHourlyForDate(weatherRoot.dailyData[di].dateStr || "");
        page = "day";
    }

    function openHour(entry) {
        if (!entry)
            return;
        hourEntry = entry;
        page = "hour";
    }

    // The first / last day that can be opened (the range the daily layouts and the day chooser show)
    readonly property int _firstDay: showToday ? 0 : 1
    readonly property int _lastDay: weatherRoot ? Math.min(Cfg.of(Plasmoid.id).forecastDays, weatherRoot.dailyData.length) - 1 : -1
    function hasDay(di) {
        return !!weatherRoot && di >= _firstDay && di <= _lastDay;
    }
    // while the hours of another day load for the hour page: +1 opens its first hour, -1 its last
    property int _pendingStep: 0
    property string _pendingHourText: ""

    /** The hour page steps to the hour before (-1) / after (+1); at the end of the day it goes on with the next
     *  (or the previous) day */
    function stepHour(delta) {
        var i = hourNavIndex + delta;
        if (i >= 0 && i < hourNav.length) {
            showHour(hourNav[i], delta);
            return;
        }
        if (hourNavIndex >= 0)
            gotoDayHour(dayDataIndex + delta, delta > 0 ? 1 : -1);
    }

    /** Switches the hour page to `entry`: the old hour slides out and the new one in (towards the left when the
     *  new hour comes later; `dir` says so when the hour is not one of this day's, -1 / 1) */
    function showHour(entry, dir) {
        if (!entry || entry === hourEntry)
            return;
        if (dir === undefined || dir === 0) {
            var from = hourNavIndex, to = -1;
            for (var i = 0; i < hourNav.length; ++i)
                if (hourNav[i] === entry || (hourNav[i].timeIso !== undefined && hourNav[i].timeIso === entry.timeIso)) {
                    to = i;
                    break;
                }
            dir = (from >= 0 && to >= 0 && to < from) ? -1 : 1;
        }
        if (page !== "hour") {
            hourEntry = entry;
            return;
        }
        pageHost.transitionWith(dir > 0 ? 1 : -1, function () {
            forecastRoot.hourEntry = entry;
        });
    }

    /** Shows the hour page of another day: its first (which: 1) or last (-1) hour, once its hours are loaded */
    /** Opens the same hour of the day before / after (`delta` -1 / 1): the first / last hour when that day has
     *  no such hour */
    function stepDay(delta) {
        if (!hourEntry)
            return;
        gotoDayHour(dayDataIndex + delta, delta > 0 ? 1 : -1, hourEntry.hour);
    }
    function gotoDayHour(di, which, hourText) {
        if (!hasDay(di))
            return;
        _pendingStep = which;
        _pendingHourText = hourText || "";
        dayDataIndex = di;
        weatherRoot.hourlyData = [];
        weatherRoot.fetchHourlyForDate(weatherRoot.dailyData[di].dateStr || "");
    }

    function goBack() {
        if (page === "hour")
            page = "day";
        else if (page === "day")
            page = "days";
    }

    function scrollToTop() {
        var f = _outerFlickable;
        if (f)
            f.contentY = f.originY || 0;
    }

    /** A click on day `index` of the daily layouts (the delegate index: it counts from the first day shown) */
    function _selectDay(index) {
        openDay(showToday ? index : index + 1);
    }

    /** "NNE" for 22 degrees */
    function compassText(deg) {
        var names = [i18nc("compass direction", "N"), i18nc("compass direction", "NNE"), i18nc("compass direction", "NE"), i18nc("compass direction", "ENE"), i18nc("compass direction", "E"), i18nc("compass direction", "ESE"), i18nc("compass direction", "SE"), i18nc("compass direction", "SSE"), i18nc("compass direction", "S"), i18nc("compass direction", "SSW"), i18nc("compass direction", "SW"), i18nc("compass direction", "WSW"), i18nc("compass direction", "W"), i18nc("compass direction", "WNW"), i18nc("compass direction", "NW"), i18nc("compass direction", "NNW")];
        return names[Math.floor((((deg % 360) + 360) % 360 + 11.25) / 22.5) % 16];
    }

    /** The rain of a day as one text: "90% · 50.0 mm" (chance / amount), only the chance when nothing is expected
     *  to fall, only the amount when the provider gives no chance, "" when it has neither.
     *  `sep` goes between the two (" · " by default). */
    function rainText(prob, mm, sep) {
        var parts = [];
        if (_isNum(prob))
            parts.push(Math.round(prob) + "%");
        if (_isNum(mm) && mm > 0 && weatherRoot)
            parts.push(weatherRoot.precipSumText(mm));
        return parts.join(sep === undefined ? " · " : sep);
    }

    /** The air quality and pollen of the days whose pages were opened (forecast/EnvForecast.qml) */
    readonly property alias envForecast: envForecastImpl
    EnvForecast {
        id: envForecastImpl
        weatherRoot: forecastRoot.weatherRoot
    }

    /** Sunrise / sunset ("HH:mm" or "--") of the daily entry `d` (the current ones when it has none) */
    function daySunrise(d) {
        if (d && d.sunriseTimeText)
            return d.sunriseTimeText;
        return weatherRoot ? weatherRoot.sunriseTimeText : "--";
    }
    function daySunset(d) {
        if (d && d.sunsetTimeText)
            return d.sunsetTimeText;
        return weatherRoot ? weatherRoot.sunsetTimeText : "--";
    }

    /** "9 h 41 min" between two "HH:mm" times, "" when either is unknown */
    function daylightText(rise, set_) {
        var a = SunPath.parseMins(rise), b = SunPath.parseMins(set_);
        if (a < 0 || b < 0 || b <= a)
            return "";
        var m = b - a;
        return i18nc("daylight length: hours, minutes", "%1 h %2 min", Math.floor(m / 60), m % 60);
    }

    // ── Past hours (today): grey out in place instead of removing ──────────
    // Off by default - "today"'s already-passed hours are filtered out of the
    // hourly forecast exactly as before. When on, they stay at their normal
    // timestamp position and are dimmed instead of disappearing.
    readonly property bool showPastHoursGreyed: Cfg.of(Plasmoid.id).forecastShowPastHours === true
    readonly property real _pastHourOpacity: 0.4

    // ── Entrance replay ────────────────────────────────────────────────────
    // The tab was switched to (FullView): the days of the layout shown come in again. They are hidden at once
    // (holdRun) and started a moment later (dealRun): the first frame of a view that has just been shown can
    // take long enough to swallow a whole animation.
    property int holdRun: 0
    property int dealRun: 0
    function replayEntrance() {
        if (!animationsEnabled)
            return;
        ++holdRun;
        replayTimer.restart();
    }
    Timer {
        id: replayTimer
        interval: 60
        onTriggered: forecastRoot.dealRun++
    }

    function activateForecast() {
        // the popup was opened (or the tab shown): start at the days
        _autoOpenDone = true;
        page = "days";
        dayDataIndex = -1;
        hourEntry = null;
    }

    onVisibleChanged: {
        if (visible)
            activateForecast();
    }

    Connections {
        target: weatherRoot
        function onDailyDataChanged() {
            if (!forecastRoot.visible || forecastRoot.page === "days")
                return;
            // new weather data: load the hours of the open day again (the old ones stay up meanwhile)
            if (forecastRoot.dayDataIndex < weatherRoot.dailyData.length)
                weatherRoot.fetchHourlyForDate(weatherRoot.dailyData[forecastRoot.dayDataIndex].dateStr || "", true);
            else
                forecastRoot.activateForecast();
        }
        function onHourlyDataChanged() {
            // the hours of the day the hour page has stepped into: open the first / last of them
            if (forecastRoot._pendingStep !== 0 && forecastRoot.page === "hour") {
                var nav = forecastRoot.hourNav;
                if (nav.length > 0) {
                    var step = forecastRoot._pendingStep;
                    forecastRoot._pendingStep = 0;
                    var pick = step > 0 ? nav[0] : nav[nav.length - 1];
                    if (forecastRoot._pendingHourText !== "") {
                        for (var q = 0; q < nav.length; ++q)
                            if (nav[q].isNextDay !== true && nav[q].hour === forecastRoot._pendingHourText) {
                                pick = nav[q];
                                break;
                            }
                        forecastRoot._pendingHourText = "";
                    }
                    forecastRoot.showHour(pick, step);
                    forecastRoot.scrollToTop();
                }
                return;
            }
            // the open hour follows the reloaded hours
            if (forecastRoot.page !== "hour" || !forecastRoot.hourEntry)
                return;
            var i = forecastRoot.hourNavIndex;
            if (i < 0) {
                var d = forecastRoot.hourNav;
                for (var k = 0; k < d.length; ++k)
                    if (d[k].hour === forecastRoot.hourEntry.hour) {
                        forecastRoot.hourEntry = d[k];
                        return;
                    }
            } else {
                forecastRoot.hourEntry = forecastRoot.hourNav[i];
            }
        }
    }

    // the mouse's "back" button
    TapHandler {
        acceptedButtons: Qt.BackButton
        onTapped: forecastRoot.goBack()
    }

    // Set implicit height based on content
    implicitHeight: (weatherRoot && weatherRoot.dailyData.length > 0) ? layoutHeader.height + pageHost.height : (emptyLabel.implicitHeight + 40)

    // Font for weather icons (wind direction glyph)
    FontLoader {
        id: wiFont
        source: Qt.resolvedUrl("../../fonts/weathericons-regular-webfont.ttf")
    }
    // its family, for the wind arrows of the graphs ("" until the font is loaded)
    readonly property string _wiFontFamily: wiFont.status === FontLoader.Ready ? wiFont.font.family : ""
    // Handed to the extracted components (an id is not reachable through `fview`)
    readonly property var wiFontLoader: wiFont

    // Resolved at load time so the path is correct in all rendering contexts
    readonly property url iconsBaseDir: Qt.resolvedUrl("../../icons/")

    // Forecast icon theme - uses the same theme as the main condition icon.
    readonly property string widgetIconTheme: {
        var t = Cfg.of(Plasmoid.id).conditionIconTheme || "symbolic";
        return (t === "wi-font") ? "symbolic" : t;
    }
    readonly property int iconSz: Cfg.of(Plasmoid.id).widgetIconSize || 16
    readonly property string iconTheme: widgetIconTheme
    // Icon theme used for the optional daily-forecast stat items (Appearance → Widget → Items)
    readonly property string itemsIconTheme: {
        var t = Cfg.of(Plasmoid.id).widgetIconTheme || "symbolic";
        return (t === "wi-font") ? "symbolic" : t;
    }
    readonly property bool showSunEvents: Cfg.of(Plasmoid.id).forecastShowSunEvents !== false
    readonly property bool showToday: Cfg.of(Plasmoid.id).forecastShowToday !== false

    /** True when daily row `di` is really today's date (see weatherRoot.isDailyRowToday). */
    // The time now AT THE LOCATION in minutes since midnight - the hours of the forecast are the location's
    // hours, which are not the computer's when the location is in another time zone.
    /** True for an hour of today that has passed (the same rule as the strip and the cards: the current hour
     *  is not past yet) */
    function hourIsPast(h) {
        if (!h || h.isNextDay === true || !_rowIsToday(dayDataIndex))
            return false;
        var m = SunPath.parseMins(h.hour);
        return m >= 0 && m < _nowMins() - 60;
    }

    /** True when the open hour falls between sunset and sunrise (for its icon) */
    readonly property bool hourIsNight: {
        if (!hourEntry || !hourEntry.hour || !weatherRoot)
            return false;
        var day = (dayDataIndex >= 0 && dayDataIndex < weatherRoot.dailyData.length) ? weatherRoot.dailyData[dayDataIndex] : null;
        var rise = day && day.sunriseTimeText ? day.sunriseTimeText : weatherRoot.sunriseTimeText;
        var set_ = day && day.sunsetTimeText ? day.sunsetTimeText : weatherRoot.sunsetTimeText;
        var m = SunPath.parseMins(hourEntry.hour), r = SunPath.parseMins(rise), s = SunPath.parseMins(set_);
        return (m >= 0 && r >= 0 && s >= 0) ? (m < r || m >= s) : false;
    }

    function _nowMins() {
        // (an offset of 0 may just mean "not supplied", as isTodayDateStr notes: then it is the computer's clock)
        var off = weatherRoot ? weatherRoot.locationUtcOffsetMins : 0;
        return SunPath.nowMinsAt(off ? off : undefined);
    }
    function _rowIsToday(di) {
        return !!weatherRoot && weatherRoot.isDailyRowToday(di);
    }
    // Wind, pressure, Kp, UV, precipitation sum and visibility are shown in the layouts (and graphs) when they are
    // switched on in the settings, "Show in daily forecast" / "Show in hourly forecast" - as in 1.9.x. All the
    // details are on the day / hour pages, whatever the switches say.
    readonly property bool _showStatsInLayouts: true
    readonly property bool showWind: Cfg.of(Plasmoid.id).forecastShowWind !== false
    readonly property bool _dailyPrecipSumOn: Cfg.of(Plasmoid.id).forecastShowPrecipSum === true
    /** how many of the details are switched on for the days (the cards and the strip leave room for each) */
    readonly property int _dailyStatCount: {
        var c = Cfg.of(Plasmoid.id), n = 0;
        if (c.forecastShowWind !== false) n++;
        if (c.forecastShowPressure === true) n++;
        if (c.forecastShowKpIndex === true) n++;
        if (c.forecastShowUvIndex === true) n++;
        if (c.forecastShowPrecipSum === true) n++;
        if (c.forecastShowVisibility === true) n++;
        return n;
    }

    /**
     * The details that are switched on in the settings for a day (hourly: false) or an hour (hourly: true), for
     * StatFlow: [{key, icon, glyph (the wind direction), text}]. `e` is the entry of weatherRoot.dailyData or of
     * the hours. A detail the forecast has no value for is left out - or, with keepEmpty, shown as "--" (the cards
     * keep their lines aligned that way).
     */
    function statItems(e, hourly, keepEmpty) {
        var out = [];
        var wr = weatherRoot;
        if (!wr || !e)
            return out;
        var cfg = Cfg.of(Plasmoid.id);
        var on = hourly ? {
            wind: cfg.forecastHourlyShowWind !== false,
            pressure: cfg.forecastHourlyShowPressure === true,
            kp: cfg.forecastHourlyShowKpIndex === true,
            uv: cfg.forecastHourlyShowUvIndex === true,
            precip: cfg.forecastHourlyShowPrecipSum === true,
            vis: cfg.forecastHourlyShowVisibility === true
        } : {
            wind: cfg.forecastShowWind !== false,
            pressure: cfg.forecastShowPressure === true,
            kp: cfg.forecastShowKpIndex === true,
            uv: cfg.forecastShowUvIndex === true,
            precip: cfg.forecastShowPrecipSum === true,
            vis: cfg.forecastShowVisibility === true
        };
        function add(key, icon, text, glyph) {
            if (text === "" || text === null || text === undefined) {
                if (!keepEmpty)
                    return;
                text = "--";
            }
            out.push({
                key: key,
                icon: icon,
                glyph: glyph || "",
                text: text
            });
        }
        var dir = hourly ? e.windDeg : e.windDir;
        if (on.wind)
            add("wind", "wind", _isNum(e.windKmh) ? wr.windValue(e.windKmh) : "", _isNum(dir) ? W.windDirectionGlyph(dir) : "");
        if (on.pressure)
            add("pressure", "pressure", _isNum(e.pressureHpa) ? wr.pressureValue(e.pressureHpa) : "");
        if (on.kp) {
            var date = e.dateStr || (hourly ? (weatherRoot.dailyData[dayDataIndex] || {}).dateStr : "") || "";
            var k = (hourly ? wr.kpForecastForHour(date, e.hour || "") : null) || wr.kpForecastForDate(date);
            add("kp", "spaceweather", (k && _isNum(k.kp)) ? "Kp " + k.kp.toFixed(1) + " (" + (k.gScale || "G0") + ")" : "");
        }
        if (on.uv) {
            var uv = hourly ? e.uvIndex : e.uvMax;
            add("uv", "uvindex", _isNum(uv) ? "UV " + uv.toFixed(1) : "");
        }
        if (on.precip)
            add("precip", "precipsum", _isNum(e.precipMm) ? wr.precipSumText(e.precipMm) : "");
        if (on.vis)
            add("vis", "visibility", _isNum(e.visibilityKm) ? wr.visibilityValue(e.visibilityKm) : "");
        return out;
    }
    // Hourly layout: "rows" (List), "cards" (also for an unknown value), "strip" or "graphs"
    readonly property string hourlyLayout: {
        var v = Cfg.of(Plasmoid.id).forecastHourlyLayout;
        return (v === "rows" || v === "strip" || v === "graphs") ? v : "cards";
    }
    // Daily layout as chosen: "rows" (also for an unknown value), "cards", "strip" or "graphs"
    readonly property string dailyLayout: {
        var v = Cfg.of(Plasmoid.id).forecastLayout;
        return (v === "cards" || v === "strip" || v === "graphs") ? v : "rows";
    }
    // The daily layout that is on screen. It follows dailyLayout one frame later, when the page has
    // been photographed for the slide / fade (see bodyHost): build everything from this value.
    readonly property string dailyShown: bodyHost.shownKey
    // "graphs" = the days as one graph; "rows" = the list; "cards" / "strip" = a row of
    // cards / slim columns.
    readonly property bool dailyGraphs: dailyShown === "graphs"
    readonly property bool dailyRows: dailyShown === "rows"
    readonly property bool hourlyGraphs: hourlyLayout === "graphs"

    // Slide / fade between layouts: the Forecast settings switch, and the desktop's own animation
    // speed (Kirigami.Units durations are 0 when the user turned animations off)
    readonly property bool animationsEnabled: Cfg.of(Plasmoid.id).forecastAnimations !== false && Kirigami.Units.longDuration > 0
    readonly property int _motionMs: Math.round(Kirigami.Units.veryLongDuration * 0.9)
    // How the "Graphs" layouts arrange their graphs (the "Graphs style" settings):
    //   "separate" (default) one graph for each detail that is switched on; the pointer is shared:
    //                        pointing at a day / hour in one graph shows its value in all of them
    //   "compact"            ONE graph (temperature, icons, precipitation); the other details are
    //                        shown for the day / hour under the pointer
    // (anything else, e.g. an empty value or an older "linked", counts as "separate")
    readonly property bool dailyCombined: Cfg.of(Plasmoid.id).forecastGraphsMode === "compact"
    readonly property bool hourlyCombined: Cfg.of(Plasmoid.id).forecastHourlyGraphsMode === "compact"
    readonly property bool _forecastDualTemp: Cfg.of(Plasmoid.id).dualTempEnabled === true && Cfg.of(Plasmoid.id).dualTempInWidget !== false
    readonly property bool _forecastShowTempUnit: Cfg.of(Plasmoid.id).showTempUnit === true
    readonly property int _forecastWindColumnWidth: 104
    readonly property int _forecastStatColumnWidth: 92
    readonly property int _forecastTempColumnWidth: _forecastDualTemp ? (_forecastShowTempUnit ? 178 : 132) : (_forecastShowTempUnit ? 82 : 58)

    // ── Hourly forecast extra stats ─────────────────────────────────

    readonly property bool _hourlyShowPrecipProb: Cfg.of(Plasmoid.id).forecastHourlyShowPrecipProb !== false
    readonly property bool _hourlyShowWind: _showStatsInLayouts && Cfg.of(Plasmoid.id).forecastHourlyShowWind !== false
    readonly property bool _hourlyShowPressure: _showStatsInLayouts && Cfg.of(Plasmoid.id).forecastHourlyShowPressure === true
    readonly property bool _hourlyShowKpIndex: _showStatsInLayouts && Cfg.of(Plasmoid.id).forecastHourlyShowKpIndex === true
    readonly property bool _hourlyShowUvIndex: _showStatsInLayouts && Cfg.of(Plasmoid.id).forecastHourlyShowUvIndex === true
    readonly property bool _hourlyShowPrecipSum: _showStatsInLayouts && Cfg.of(Plasmoid.id).forecastHourlyShowPrecipSum === true
    readonly property bool _hourlyShowVisibility: _showStatsInLayouts && Cfg.of(Plasmoid.id).forecastHourlyShowVisibility === true
    readonly property int _hourlyExtraRowCount: {
        var c = 0;
        if (forecastRoot._hourlyShowPressure)
            c++;
        if (forecastRoot._hourlyShowKpIndex)
            c++;
        if (forecastRoot._hourlyShowUvIndex)
            c++;
        if (forecastRoot._hourlyShowPrecipSum)
            c++;
        if (forecastRoot._hourlyShowVisibility)
            c++;
        return c;
    }
    // room under the hourly Cards for their scroll bar
    readonly property int _hourlyScrollbarSpace: 14
    readonly property int _hourlyCardHeight: 200 + 30 + (_hourlyShowWind ? 10 : 0) + _hourlyExtraRowCount * 26
    // Sum of strip rows always shown: time(18) + icon(60) + trend(56) + temp(32) + 3×2 spacing
    readonly property int _hourlyStripBaseHeight: 202
    readonly property int _hourlyStripContentHeight: _hourlyStripBaseHeight + (_hourlyShowPrecipProb ? 20 : 0) + (_hourlyShowWind ? 36 : 0) + _hourlyExtraRowCount * 20 + (!_hourlyShowPrecipSum ? 20 : 0)
    // Reserve room for the horizontal scrollbar so it never covers the last row or the
    // day-section divider. Breeze (and other classic themes) render an always-visible,
    // thicker inline scrollbar than the default Plasma overlay, so size the reserve to
    // the actual scrollbar height at runtime (with a sensible floor).
    readonly property int _hourlyStripScrollbarReserve: Math.max(16, _stripScrollbarHeight + 6)
    property int _stripScrollbarHeight: 16
    readonly property int _hourlyStripHeight: _hourlyStripContentHeight + 8 + _hourlyStripScrollbarReserve
    // Height of an opened day's graph panel until its chart is loaded (the panel then
    // takes the chart's own height)
    // (the height of the last chart that was measured: opening another day then does not
    // change the page's height a second time when its chart is ready)
    property real _hourlyGraphGuess: Kirigami.Units.gridUnit * 16
    // ... per number of graphs (a day without Kp data has one graph less than the others)
    property var _hourlyGuessByCount: ({})
    // Size of the weather icons above the graphs
    readonly property real _graphIconSize: 24
    // Sunrise / sunset marks (time + icon) in the hourly graphs: a line through the graphs, the time and
    // the icon inside the first graph. Follows the "sunrise / sunset" switch of the forecast settings.
    readonly property bool _graphSunMarks: true
    readonly property int _hourlyCardWidth: {
        var w = 100;
        if (_hourlyShowKpIndex)
            w = Math.max(w, 132);
        if (_hourlyShowVisibility)
            w = Math.max(w, 112);
        if (_hourlyShowPressure)
            w = Math.max(w, 108);
        if (_hourlyShowPrecipSum)
            w = Math.max(w, 104);
        if (_hourlyShowUvIndex)
            w = Math.max(w, 100);
        if (_hourlyShowWind)
            w = Math.max(w, 100);
        return w;
    }

    // A physical wheel always counts by angleDelta, even where Qt 6.12/Wayland also fills pixelDelta
    // with the wheel's degrees (QTBUG-150280): see js/core/wheel.js.
    function _wheelDeltaX(wheel) {
        return !_isClassicMouseWheel(wheel) && wheel.pixelDelta.x !== 0 ? wheel.pixelDelta.x : wheel.angleDelta.x;
    }

    function _wheelDeltaY(wheel) {
        return !_isClassicMouseWheel(wheel) && wheel.pixelDelta.y !== 0 ? wheel.pixelDelta.y : wheel.angleDelta.y;
    }

    function _wheelWantsHorizontal(wheel) {
        if (wheel.modifiers & Qt.ShiftModifier)
            return true;
        var dx = Math.abs(_wheelDeltaX(wheel));
        var dy = Math.abs(_wheelDeltaY(wheel));
        return dx > 0 && dx >= dy;
    }

    function _isClassicMouseWheel(wheel) {
        return Wheel.isClassicWheel(wheel);
    }

    function _hourlyWheelWantsHorizontal(wheel) {
        if (_wheelWantsHorizontal(wheel))
            return true;
        // Classic mouse wheels emit vertical angleDelta only.
        // In hourly horizontal views, map that to horizontal scroll.
        return _isClassicMouseWheel(wheel) && wheel.angleDelta.y !== 0;
    }

    /** The Flickable that scrolls the page. `verticalScrollView` can be the ScrollView or - as in
     *  FullView - already its Flickable (ScrollView.contentItem); the Flickable's own
     *  `contentItem` is just its inner container, which cannot scroll. */
    function _flickableOf(v) {
        if (!v)
            return null;
        var cands = [v, v.flickableItem, v.contentItem];
        for (var i = 0; i < cands.length; ++i) {
            var f = cands[i];
            if (f && f.contentHeight !== undefined && f.contentY !== undefined && f.height !== undefined)
                return f;
        }
        return null;
    }

    function _scrollParentVertically(wheel) {
        if (!verticalScrollView)
            return false;
        var delta = _wheelDeltaY(wheel);
        if (delta === 0)
            return false;
        var scale = !_isClassicMouseWheel(wheel) && wheel.pixelDelta.y !== 0 ? 1 : 0.5;
        var amount = delta * scale;

        var flick = _flickableOf(verticalScrollView);
        if (flick) {
            var oy = flick.originY || 0;
            var maxY = Math.max(0, flick.contentHeight - flick.height);
            flick.contentY = oy + Math.max(0, Math.min(maxY, flick.contentY - oy - amount));
            return true;
        }

        var bar = verticalScrollView.PlasmaComponents3.ScrollBar ? verticalScrollView.PlasmaComponents3.ScrollBar.vertical : null;
        if (bar) {
            var maxPos = Math.max(0, 1.0 - bar.size);
            bar.position = Math.max(0, Math.min(maxPos, bar.position - amount / 1200));
            return true;
        }
        return false;
    }

    /** Resolve a condition icon, handling the "custom" theme with per-condition overrides.
     *  Delegates to ConfigUtils.resolveCustomConditionIcon() - single source of truth. */
    function resolveConditionIcon(code, isNight, iconSize) {
        return ConfigUtils.resolveCustomConditionIcon(code, isNight, iconSize, forecastRoot.iconsBaseDir, forecastRoot.widgetIconTheme, Cfg.of(Plasmoid.id).widgetConditionCustomIcons || "", W.weatherCodeToIcon, IconResolver.resolveCondition);
    }

    // ══════════════════════════════════════════════════════════════════════
    // Graph layouts (Daily layout / Hourly layout = Graphs)
    // ══════════════════════════════════════════════════════════════════════

    // Chart engine: Qt Graphs, else KDE Quick Charts (when a chart cannot be
    // loaded the next engine is used; shared by the daily and hourly charts)
    property bool _graphsOk: true
    property bool _kqcOk: true
    property bool _chartSwitching: false
    readonly property string _chartSource: _graphsOk ? String(Qt.resolvedUrl("../components/history/HistoryChartGraphs.qml")) : (_kqcOk ? String(Qt.resolvedUrl("../components/history/HistoryChartKQC.qml")) : "")

    /** Called when a chart Loader changes status: on an error, move on to the next engine. */
    function _onChartStatus(loader) {
        if (!loader || loader.status !== Loader.Error || _chartSource === "")
            return;
        // an error of an engine that has already been given up on (another chart got there first)
        if (String(loader.source).indexOf(_chartSource) < 0)
            return;
        // Switching the source from inside its own status change would be a
        // binding loop, so do it a moment later.
        // several graphs (the temperature graph and the metric graphs) report the same failure
        if (_chartSwitching)
            return;
        if (_graphsOk) {
            Dbg.warn("Forecast", "Qt Graphs chart unavailable, using KDE Quick Charts");
            _chartSwitching = true;
            Qt.callLater(function () {
                forecastRoot._graphsOk = false;
                forecastRoot._chartSwitching = false;
            });
        } else if (_kqcOk) {
            Dbg.warn("Forecast", "KDE Quick Charts (org.kde.quickcharts) unavailable, no chart");
            _chartSwitching = true;
            Qt.callLater(function () {
                forecastRoot._kqcOk = false;
                forecastRoot._chartSwitching = false;
            });
        }
    }

    // The Flickable behind the charts: a wheel turn the chart cannot use scrolls it
    readonly property var _outerFlickable: _flickableOf(verticalScrollView)

    function _isNum(v) {
        return typeof v === "number" && isFinite(v);
    }


    // The days of the daily graph - the same days the standard rows show
    readonly property var _dailyChartDays: {
        var out = [];
        if (!weatherRoot || !weatherRoot.dailyData)
            return out;
        var dd = weatherRoot.dailyData;
        var total = Math.min(Cfg.of(Plasmoid.id).forecastDays, dd.length);
        for (var di = showToday ? 0 : 1; di < total; ++di) {
            var d = dd[di];
            var kp = NaN, gScale = "";
            if (Cfg.of(Plasmoid.id).forecastShowKpIndex === true) {
                var ke = weatherRoot.kpForecastForDate(d.dateStr || "");
                if (ke && isFinite(ke.kp)) {
                    kp = ke.kp;
                    gScale = ke.gScale || "G0";
                }
            }
            out.push({
                dateStr: d.dateStr || "",
                dataIndex: di,
                maxC: d.maxC,
                minC: d.minC,
                precipMm: d.precipMm,
                precipProb: d.precipProb,
                code: d.code,
                // the metric graphs
                windKmh: d.windKmh,
                windDeg: d.windDir,
                pressureHpa: d.pressureHpa,
                kp: kp,
                gScale: gScale,
                uv: d.uvMax,
                precipSum: d.precipMm,
                visibilityKm: d.visibilityKm
            });
        }
        return out;
    }

    /** Colour of a Kp bar by its G scale (G0 = quiet ... G5 = extreme storm) */
    function _kpColor(g) {
        var map = {
            G0: "#66bb6a",
            G1: "#d4e157",
            G2: "#ffca28",
            G3: "#ffa726",
            G4: "#ff7043",
            G5: "#ef5350"
        };
        return map[g] || map.G0;
    }

    /** The colors chosen in the settings, "wind=#66bb6a;temphigh=#ef5350" -> { wind: "#66bb6a", ... }
     *  (keys: wind, pressure, kp, uv, precip, vis; the temperature graph: temphigh, templow, temp) */
    function _parseGraphColors(str) {
        var out = {};
        var parts = String(str || "").split(";");
        for (var i = 0; i < parts.length; ++i) {
            var kv = parts[i].split("=");
            if (kv.length === 2 && /^#[0-9a-fA-F]{6}$/.test(kv[1].trim()))
                out[kv[0].trim()] = kv[1].trim();
        }
        return out;
    }
    readonly property var _dailyGraphColors: _parseGraphColors(Cfg.of(Plasmoid.id).forecastGraphColors)
    readonly property var _hourlyGraphColors: _parseGraphColors(Cfg.of(Plasmoid.id).forecastHourlyGraphColors)

    /** How many of the `metrics` graphs come before the temperature graph in the order chosen in
     *  the settings ("temp;wind;pressure;..."). A saved order that has no "temp" in it (made
     *  before the temperature graph could be moved) keeps the temperature graph on top. */
    function _mainIndexFor(metrics, hourly) {
        var cfg = Cfg.of(Plasmoid.id);
        var order = String((hourly ? cfg.forecastHourlyGraphOrder : cfg.forecastGraphOrder) || "").split(";");
        var at = order.indexOf("temp");
        if (at < 0)
            return 0;
        var tok = {
            windKmh: "wind",
            pressureHpa: "pressure",
            kp: "kp",
            uv: "uv",
            precipSum: "precip",
            visibilityKm: "vis"
        };
        var n = 0;
        for (var i = 0; i < (metrics || []).length; ++i) {
            var r = order.indexOf(tok[metrics[i].key]);
            if ((r < 0 ? 99 : r) < at)
                n++;
        }
        return n;
    }

    /** The graphs below the temperature graph, for the entries `items`: one for each detail that is switched on in the settings
     *  ("Show in daily / hourly forecast": wind, pressure, Kp, UV, precipitation sum, visibility) and that the
     *  forecast has data for (the "Graphs" layouts show them: the "Extended" style draws one graph for each, the "Compact" style lists them for the day / hour
     *  under the pointer). The layouts other than the graphs show no such details (see _showStatsInLayouts).
     *  `hourly` is kept for the callers. */
    function _metricList(items, hourly) {
        var out = [];
        var wr = weatherRoot;
        var cfg = Cfg.of(Plasmoid.id);
        if (!wr || !items || items.length < 2)
            return out;
        // the switches "Show in daily / hourly forecast" of the settings (the same as in 1.9.x)
        var on = hourly ? {
            wind: cfg.forecastHourlyShowWind !== false,
            pressure: cfg.forecastHourlyShowPressure === true,
            kp: cfg.forecastHourlyShowKpIndex === true,
            uv: cfg.forecastHourlyShowUvIndex === true,
            precip: cfg.forecastHourlyShowPrecipSum === true,
            vis: cfg.forecastHourlyShowVisibility === true
        } : {
            wind: cfg.forecastShowWind !== false,
            pressure: cfg.forecastShowPressure === true,
            kp: cfg.forecastShowKpIndex === true,
            uv: cfg.forecastShowUvIndex === true,
            precip: cfg.forecastShowPrecipSum === true,
            vis: cfg.forecastShowVisibility === true
        };
        function has(key) {
            for (var i = 0; i < items.length; ++i)
                if (_isNum(items[i][key]))
                    return true;
            return false;
        }
        if (on.wind && has("windKmh"))
            out.push({
                key: "windKmh",
                label: i18n("Wind"),
                color: "#66bb6a",
                style: "line",
                fmt: function (v) {
                    return wr.windValue(v);
                },
                // the wind direction arrow (a weather-icons glyph) instead of the dots, and after the
                // value in the hover box; it takes the color of the graph
                glyph: function (i, entry) {
                    return entry && _isNum(entry.windDeg) ? W.windDirectionGlyph(entry.windDeg) : "";
                },
                scaleMin: 0,
                minSpan: 10
            });
        if (on.pressure && has("pressureHpa"))
            out.push({
                key: "pressureHpa",
                label: i18n("Pressure"),
                color: "#ab47bc",
                style: "line",
                // read here (not only in fmt) so the graphs are rebuilt when the sea level / station
                // switch in the Pressure card is used
                pressureMode: wr && wr.pressureStationMode ? "station" : "sea",
                fmt: function (v) {
                    return wr.pressureValue(v);
                },
                minSpan: 6
            });
        if (on.kp && has("kp"))
            out.push({
                key: "kp",
                label: i18n("Kp index (G scale)"),
                color: "#ffa726",
                style: "bars",
                fmt: function (v) {
                    return String(Math.round(v));
                },
                badge: function (i, key, v, e) {
                    return "Kp " + v.toFixed(1) + " (" + ((e && e.gScale) || "G0") + ")";
                },
                barColorAt: function (i, e) {
                    return forecastRoot._kpColor(e ? e.gScale : "G0");
                },
                scaleMin: 0,
                scaleMax: 9,
                scaleStep: 3
            });
        if (on.uv && has("uv"))
            out.push({
                key: "uv",
                label: i18n("UV index"),
                color: "#ffb300",
                style: "line",
                fmt: function (v) {
                    return String(Math.round(v * 10) / 10);
                },
                scaleMin: 0,
                minSpan: 6
            });
        if (on.precip && has("precipSum"))
            out.push({
                key: "precipSum",
                label: i18n("Precipitation sum"),
                color: "#26c6da",
                style: "bars",
                fmt: function (v) {
                    return wr.precipSumText(v);
                },
                scaleMin: 0,
                minSpan: 2
            });
        if (on.vis && has("visibilityKm"))
            out.push({
                key: "visibilityKm",
                label: i18n("Visibility"),
                color: "#90a4ae",
                style: "line",
                fmt: function (v) {
                    return wr.visibilityValue(v);
                },
                scaleMin: 0,
                minSpan: 10
            });
        // the order chosen in the settings (Forecast → details), the rest keeps its place
        var order = String((hourly ? cfg.forecastHourlyGraphOrder : cfg.forecastGraphOrder) || "wind;pressure;kp;uv;precip;vis").split(";");
        var tok = {
            windKmh: "wind",
            pressureHpa: "pressure",
            kp: "kp",
            uv: "uv",
            precipSum: "precip",
            visibilityKm: "vis"
        };
        // the colors chosen in the settings ("wind=#66bb6a;uv=#ffb300"): they replace the built-in ones
        var custom = _parseGraphColors(hourly ? cfg.forecastHourlyGraphColors : cfg.forecastGraphColors);
        for (var q = 0; q < out.length; ++q) {
            var own = custom[tok[out[q].key]];
            if (own) {
                out[q].color = own;
                // the Kp bars follow the G scale; an own color paints all of them
                delete out[q].barColorAt;
            }
        }
        function rank(m) {
            var r = order.indexOf(tok[m.key]);
            return r < 0 ? 99 : r;
        }
        for (var a = 1; a < out.length; ++a) {
            var cur = out[a], b = a - 1;
            while (b >= 0 && rank(out[b]) > rank(cur)) {
                out[b + 1] = out[b];
                b--;
            }
            out[b + 1] = cur;
        }
        return out;
    }

    // The metric graphs of the daily graph. The temperature graph's precipitation strip is
    // left out when the precipitation sum has a graph of its own (it would show the same bars).
    readonly property var _dailyMetrics: _metricList(_dailyChartDays, false)
    // The temperature graph can be switched off in the settings; it stays when there is no other
    // graph, so the Graphs layout is never empty
    readonly property bool _dailyShowMain: Cfg.of(Plasmoid.id).forecastShowTemp !== false || _dailyMetrics.length === 0
    // what the combined graph lists on hover: the details, except the amount of precipitation that its strip shows
    readonly property var _dailyDetailMetrics: _dailyMetrics.filter(function (m) {
        return m.key !== "precipSum";
    })
    readonly property bool _dailyOwnPrecip: {
        for (var i = 0; i < _dailyMetrics.length; ++i)
            if (_dailyMetrics[i].key === "precipSum")
                return true;
        return false;
    }

    /** Fractional index (into `items`, which carry `minutes`) of the time of day `t` (minutes), or -1. */
    function _fracIndex(items, t) {
        for (var i = 0; i + 1 < items.length; ++i) {
            var a = items[i].minutes, b = items[i + 1].minutes;
            if (a >= 0 && b > a && t >= a && t <= b)
                return i + (t - a) / (b - a);
        }
        return -1;
    }

    /** Everything the hourly graph needs for one day:
     *  { items, percent, markers, shadeBefore }. The hours follow the same rules as
     *  the strip and the cards: for today the hours that have passed (less one hour)
     *  are dropped, or - with "keep past hours" on - kept and greyed out. */
    function _hourlyChartData(hourly, dataIndex, sunriseText, sunsetText, dayDate) {
        var result = {
            items: [],
            percent: false,
            markers: [],
            shadeBefore: -1
        };
        if (!hourly || !hourly.length || !weatherRoot)
            return result;
        var rise = SunPath.parseMins(sunriseText), set_ = SunPath.parseMins(sunsetText);
        var nowMins = -1;
        if (forecastRoot._rowIsToday(dataIndex)) {
            nowMins = forecastRoot._nowMins() - 60;
        }
        var items = [], anyProb = false;
        for (var i = 0; i < hourly.length; ++i) {
            var h = hourly[i];
            // the closing entry (the next day's 00:00) is the end of this day
            var m = h.isNextDay === true ? 1440 : SunPath.parseMins(h.hour);
            var isPast = h.isNextDay !== true && nowMins >= 0 && m >= 0 && m < nowMins;
            if (isPast && !showPastHoursGreyed)
                continue;
            var key = (h.hour && h.hour !== "--") ? h.hour : "";
            var label = "--";
            if (key !== "") {
                var parts = key.split(":");
                if (parts.length >= 2) {
                    var dt = new Date();
                    dt.setHours(parseInt(parts[0], 10), parseInt(parts[1], 10), 0, 0);
                    label = weatherRoot.formatTimeObj(dt);
                } else {
                    label = key;
                }
            }
            // probability of precipitation, by the same rule as the strip / cards
            var ppText = W.hourlyPrecipProbText(h.precipProb, h.code);
            var prob = (ppText !== null && ppText !== undefined) ? parseFloat(ppText) : NaN;
            if (isFinite(prob))
                anyProb = true;
            // Kp: the 3-hour NOAA period, else the day's value (as the strip / cards do)
            var kpv = NaN, kpg = "";
            if (Cfg.of(Plasmoid.id).forecastHourlyShowKpIndex === true && dayDate) {
                var ke = weatherRoot.kpForecastForHour(dayDate, key) || weatherRoot.kpForecastForDate(dayDate);
                if (ke && isFinite(ke.kp)) {
                    kpv = ke.kp;
                    kpg = ke.gScale || "G0";
                }
            }
            var night = false;
            if (m >= 0 && rise >= 0 && set_ >= 0) {
                var mm1 = m % 1440;
                night = mm1 < rise || mm1 >= set_;
            }
            // the hover title of the graphs: the time and the weather condition
            var cond = h.code !== undefined && h.code !== null ? weatherRoot.weatherCodeToText(h.code, night) : "";
            var title = label + (cond ? " · " + cond : "");
            items.push({
                dateStr: key,
                tempC: h.tempC,
                prob: prob,
                mm: h.precipMm,
                precipMm: NaN,
                // the metric graphs
                windKmh: h.windKmh,
                windDeg: h.windDeg,
                pressureHpa: h.pressureHpa,
                kp: kpv,
                gScale: kpg,
                uv: h.uvIndex,
                precipSum: h.precipMm,
                visibilityKm: h.visibilityKm,
                code: h.code || 0,
                entry: h,
                minutes: m,
                isNight: night,
                hourText: label,
                titleText: title
            });
            if (isPast)
                result.shadeBefore = items.length - 0.5;
        }
        // The bars show the chance of precipitation when the provider gives it,
        // otherwise the amount.
        for (var k = 0; k < items.length; ++k)
            items[k].precipMm = anyProb ? items[k].prob : (_isNum(items[k].mm) ? items[k].mm : NaN);
        result.items = items;
        result.percent = anyProb;
        if (_graphSunMarks && showSunEvents && items.length > 1) {
            var events = [
                {
                    t: rise,
                    kind: "sunrise",
                    text: sunriseText
                },
                {
                    t: set_,
                    kind: "sunset",
                    text: sunsetText
                }
            ];
            for (var e = 0; e < events.length; ++e) {
                var ev = events[e];
                if (ev.t < 0 || (nowMins >= 0 && ev.t < nowMins))
                    continue;
                var pos = _fracIndex(items, ev.t);
                if (pos < 0)
                    continue;
                result.markers.push({
                    pos: pos,
                    label: weatherRoot.formatTimeForDisplay(ev.text),
                    iconInfo: IconResolver.resolve(ev.kind, 32, forecastRoot.iconsBaseDir, forecastRoot.itemsIconTheme)
                });
            }
        }
        return result;
    }

    // ── empty state ───────────────────────────────────────────────────────
    PlasmaComponents3.BusyIndicator {
        id: emptyBusy
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: emptyLabel.top
        anchors.bottomMargin: 8
        running: visible
        visible: weatherRoot && weatherRoot.loading && weatherRoot.dailyData.length === 0
    }

    PlasmaComponents3.Label {
        id: emptyLabel
        anchors.centerIn: parent
        visible: !weatherRoot || weatherRoot.dailyData.length === 0
        text: (weatherRoot && weatherRoot.loading) ? i18n("Loading forecast…") : i18n("No forecast data")
        color: forecastRoot.themeTextColor
        font: weatherRoot ? weatherRoot.wf(12, false) : Qt.font({})
    }

    // ── Header: the layout tabs ───────────────────────────────────────────
    // Sticks to the top of the popup while the forecast scrolls under it.
    ForecastHeader {
        id: layoutHeader
        fview: forecastRoot
        blurSource: pageHost
        width: parent.width
        z: 5
        y: {
            var f = forecastRoot._outerFlickable;
            if (!f)
                return 0;
            var off = f.contentY - (f.originY || 0);
            // (the view is as tall as its implicitHeight: the page gets no height of its own)
            return Math.max(0, Math.min(off, Math.max(0, forecastRoot.implicitHeight - height)));
        }
        stuck: y > 0.5

        // (a stuck header has a background: clicks in its empty parts must not reach the forecast under it)
        MouseArea {
            anchors.fill: parent
            enabled: layoutHeader.stuck
            z: -1
        }
    }

    // ── Body: everything below the header: the page that is open. A change of page slides it out and the
    // next one in (the layouts of the days and of the hours have such a host of their own).
    // It is clipped at the bottom edge of the header: the page does not show through (or behind) the header
    // when it is stuck - what is behind the header there is the blurred copy the header draws itself.
    Item {
        id: pageClip
        y: layoutHeader.y + layoutHeader.height
        width: parent.width
        height: Math.max(0, layoutHeader.height + pageHost.height - y)
        clip: true
    }
    AnimatedLayoutHost {
        id: pageHost
        parent: pageClip
        y: layoutHeader.height - pageClip.y
        width: parent.width
        visible: weatherRoot && weatherRoot.dailyData.length > 0
        targetKey: forecastRoot.page
        order: ["days", "day", "hour"]
        // the pages are the live page (no picture of the old one): the new page slides in
        liveKeys: ["days", "day", "hour"]
        animate: forecastRoot.animationsEnabled
        duration: forecastRoot._motionMs
        contentHeight: pageHost.shownKey === "days" ? bodyHost.height : (pageHost.shownKey === "day" ? (dayLoader.item ? dayLoader.item.implicitHeight : 0) : (hourLoader.item ? hourLoader.item.implicitHeight : 0))
        onSwitched: forecastRoot.scrollToTop()

        Loader {
            id: dayLoader
            width: parent.width
            active: pageHost.shownKey === "day" && !forecastRoot._daySwitching
            sourceComponent: DayPage {
                fview: forecastRoot
            }
        }
        Loader {
            id: hourLoader
            width: parent.width
            active: pageHost.shownKey === "hour"
            sourceComponent: HourPage {
                fview: forecastRoot
            }
        }

        // ── the days: a change of their layout slides the days out and the new layout in ──
        AnimatedLayoutHost {
            id: bodyHost
            width: parent.width
            visible: pageHost.shownKey === "days"
            targetKey: forecastRoot.dailyLayout
            order: ["rows", "cards", "strip", "graphs"]
            // no picture of the old layout, except for the graphs (their charts are built asynchronously:
            // the picture keeps something on screen). The cards and the strip come in card by card.
            liveKeys: ["rows", "cards", "strip"]
            itemKeys: ["cards", "strip"]
            animate: forecastRoot.animationsEnabled
            duration: forecastRoot._motionMs
            contentHeight: forecastColumn.height
            // the daily graph is built asynchronously: the old layout stays until its charts are ready
            contentReady: !forecastRoot.dailyGraphs || dailyGraphsBox.chartReady

            Column {
                id: forecastColumn
                width: parent.width
                spacing: 0

                // A click on a day opens its page (forecast/DayPage.qml)
                DailyCards {
                    fview: forecastRoot
                }
                DailyStrip {
                    fview: forecastRoot
                }
                DailyGraphBox {
                    id: dailyGraphsBox
                    fview: forecastRoot
                }

                // the list
                Repeater {
                    // (the rows are only built while the list is the layout: the other layouts do not keep
                    // them around, invisible)
                    model: {
                        if (!weatherRoot || weatherRoot.dailyData.length === 0 || !forecastRoot.dailyRows)
                            return 0;
                        var total = Math.min(Cfg.of(Plasmoid.id).forecastDays, weatherRoot.dailyData.length);
                        return forecastRoot.showToday ? total : Math.max(0, total - 1);
                    }

                    delegate: Column {
                        id: dayDelegate
                        required property int index
                        readonly property int dataIndex: forecastRoot.showToday ? index : index + 1
                        width: parent.width
                        spacing: 0
                        // the rows come in one after the other (CardEntrance)
                        opacity: dayStage.progress
                        transform: Translate {
                            x: dayStage.dx
                        }
                        CardEntrance {
                            id: dayStage
                            index: dayDelegate.index
                            shift: 40
                            shrink: 1
                            duration: Math.round(forecastRoot._motionMs * 0.9)
                            stagger: Math.round(forecastRoot._motionMs * 0.1)
                        }
                        Component.onCompleted: dayStage.start(true, forecastRoot.animationsEnabled)
                        Connections {
                            target: forecastRoot
                            function onHoldRunChanged() {
                                dayStage.hold(true, forecastRoot.animationsEnabled);
                            }
                            function onDealRunChanged() {
                                dayStage.start(true, forecastRoot.animationsEnabled);
                            }
                        }

                        ForecastDayRow {
                            fview: forecastRoot
                            dayItem: dayDelegate
                        }
                        Rectangle {
                            width: parent.width
                            height: 1
                            visible: forecastRoot.dailyRows
                            color: Qt.rgba(forecastRoot.themeTextColor.r, forecastRoot.themeTextColor.g, forecastRoot.themeTextColor.b, 0.08)
                        }
                    }
                }
            }
        }
    }
}
