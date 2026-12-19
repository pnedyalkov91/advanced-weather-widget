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
 * Layouts (Appearance → Widget → Forecast):
 *   Daily forecast layout  "rows" (Standard) or "graphs": one temperature /
 *                          precipitation graph of all the days with an icon per
 *                          day; clicking a day opens its hourly forecast below
 *   Hourly layout          "cards", "strip" or "graphs": the hourly forecast of
 *                          an opened day as a graph (temperature line, icons,
 *                          precipitation bars, sunrise / sunset marks)
 *   In both graph layouts each stat that is switched on (wind, pressure, Kp, UV,
 *   precipitation sum, visibility) has a graph of its own below the temperature
 *   graph (components/ForecastChartStack.qml); an opened day is headed by an
 *   "Hourly forecast for <date>" separator, which closes the day when clicked.
 * The graphs use components/history/HistoryChartGraphs.qml (Qt Graphs) and fall back to
 * components/history/HistoryChartKQC.qml (KDE Quick Charts), the same charts as the
 * History tab.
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
    property var weatherRoot
    property var verticalScrollView
    property int expandedIndex: -1
    // Daily layout "Graphs", one day open at a time: the open day's hourly forecast is folded
    // away (only its "Hourly forecast for ..." separator stays) - click the separator to toggle
    property bool hourlyCollapsed: false
    onExpandedIndexChanged: hourlyCollapsed = false

    // ── Auto-open: expand the first available day's hourly forecast ────────
    readonly property bool autoOpen: Cfg.of(Plasmoid.id).forecastAutoOpen !== false
    property bool _autoOpenDone: false
    // Which day/location/provider the open first day's hours were fetched for (see _doAutoOpen)
    property string _autoOpenKey: ""

    // ── Expand-all: show hourly for every day simultaneously ───────────────
    readonly property bool expandAll: Cfg.of(Plasmoid.id).forecastExpandAll === true
    // Per-day hourly cache: maps dateStr → hourly array; populated progressively
    property var _perDayHourlyData: ({})
    // Per-day loading state: maps dateStr → true while a fetch is in flight
    property var _loadingDays: ({})
    // Set of dateStr values the user has manually collapsed in expandAll mode
    property var _collapsedDays: ({})
    property var _expandAllQueue: []
    property int _expandAllActiveFetches: 0
    property int _expandAllFetchGeneration: 0
    readonly property int _expandAllMaxConcurrentFetches: 1

    // ── Past hours (today): grey out in place instead of removing ──────────
    // Off by default - "today"'s already-passed hours are filtered out of the
    // hourly forecast exactly as before. When on, they stay at their normal
    // timestamp position and are dimmed instead of disappearing.
    readonly property bool showPastHoursGreyed: Cfg.of(Plasmoid.id).forecastShowPastHours === true
    readonly property real _pastHourOpacity: 0.4

    function _cancelExpandAllFetch(clearData) {
        _expandAllFetchGeneration++;
        _expandAllQueue = [];
        _expandAllActiveFetches = 0;
        expandAllFetchPump.stop();
        _loadingDays = {};
        if (clearData)
            _perDayHourlyData = {};
    }

    // reload=true: new weather data has just arrived, so every day is asked from the provider again;
    // otherwise days whose hours were fetched in full a moment ago are reused.
    property bool _expandAllReload: false
    function _startExpandAll(reload) {
        _expandAllReload = reload === true;
        Dbg.log("Forecast", "expand-all started (" + (reload === true ? "new weather data → every day is asked again" : "cached hours are reused when fresh") + "), popup visible=" + forecastRoot.visible + ", forecast days in data=" + (weatherRoot ? weatherRoot.dailyData.length : 0));
        if (!weatherRoot || weatherRoot.dailyData.length === 0)
            return;
        _expandAllFetchGeneration++;
        _expandAllQueue = [];
        _expandAllActiveFetches = 0;
        _perDayHourlyData = {};
        var loading = {};
        var total = Math.min(Cfg.of(Plasmoid.id).forecastDays, weatherRoot.dailyData.length);
        var startDi = forecastRoot.showToday ? 0 : 1;
        for (var di = startDi; di < total; di++) {
            var dateStr = weatherRoot.dailyData[di].dateStr || "";
            if (!dateStr)
                continue;
            _expandAllQueue.push(dateStr);
            loading[dateStr] = true;
        }
        _loadingDays = loading;
        expandAllFetchPump.restart();
    }

    function _pumpExpandAllQueue() {
        if (!expandAll || !weatherRoot)
            return;
        var generation = _expandAllFetchGeneration;
        while (_expandAllActiveFetches < _expandAllMaxConcurrentFetches && _expandAllQueue.length > 0) {
            var dateStr = _expandAllQueue.shift();
            _expandAllActiveFetches++;
            (function (ds, gen) {
                    weatherRoot.fetchHourlyForDateDirect(ds, function (hourlyArr) {
                        if (gen !== forecastRoot._expandAllFetchGeneration)
                            return;
                        var dataUpd = Object.assign({}, forecastRoot._perDayHourlyData);
                        dataUpd[ds] = hourlyArr || [];
                        forecastRoot._perDayHourlyData = dataUpd;
                        var loadDone = Object.assign({}, forecastRoot._loadingDays);
                        delete loadDone[ds];
                        forecastRoot._loadingDays = loadDone;
                        forecastRoot._expandAllActiveFetches = Math.max(0, forecastRoot._expandAllActiveFetches - 1);
                        if (forecastRoot._expandAllQueue.length > 0)
                            expandAllFetchPump.restart();
                    }, !forecastRoot._expandAllReload);
                })(dateStr, generation);
        }
    }

    Timer {
        id: expandAllFetchPump
        interval: 80
        repeat: false
        onTriggered: forecastRoot._pumpExpandAllQueue()
    }

    function activateForecast() {
        _autoOpenDone = false;
        _collapsedDays = {};
        _loadingDays = {};
        if (expandAll) {
            _autoOpenDone = true;
            _perDayHourlyData = {};
            _startExpandAll();
        } else {
            _cancelExpandAllFetch(true);
            _doAutoOpen();
        }
    }

    onExpandAllChanged: {
        if (expandAll) {
            expandedIndex = -1;
            _autoOpenDone = true;
            _collapsedDays = {};
            _loadingDays = {};
            if (visible && weatherRoot && weatherRoot.dailyData.length > 0)
                _startExpandAll();
        } else {
            _cancelExpandAllFetch(true);
            _collapsedDays = {};
            _autoOpenDone = false;
            if (visible)
                _doAutoOpen();
        }
    }

    onAutoOpenChanged: {
        _autoOpenDone = false;
        if (visible && !expandAll)
            _doAutoOpen();
    }

    function _doAutoOpen(reload) {
        if (_autoOpenDone)
            return;
        if (!weatherRoot || weatherRoot.dailyData.length === 0)
            return;
        _autoOpenDone = true;
        if (expandAll) {
            Dbg.log("Forecast", "Forecast tab shown → expand-all is on, loading every day");
            _startExpandAll();
            return;
        }
        if (!autoOpen)
            return;
        Dbg.log("Forecast", "Forecast tab shown → opening the first day automatically" + (reload === true ? " (new weather data)" : ""));
        var firstDataIndex = forecastRoot.showToday ? 0 : 1;
        if (firstDataIndex >= weatherRoot.dailyData.length)
            return;
        var firstDate = weatherRoot.dailyData[firstDataIndex].dateStr || "";
        var openKey = firstDate + "|" + Cfg.of(Plasmoid.id).latitude + "," + Cfg.of(Plasmoid.id).longitude + "|" + (Cfg.of(Plasmoid.id).weatherProvider || "");
        // Coming back to the Forecast tab (or reopening the popup) with the first day still open for the
        // same day, place and provider: keep its hours on screen while they reload, instead of emptying
        // the panel and showing "Loading hourly data..." every time.
        var keepHours = forecastRoot.expandedIndex === 0 && weatherRoot.hourlyData && weatherRoot.hourlyData.length > 0 && forecastRoot._autoOpenKey === openKey;
        forecastRoot.expandedIndex = 0;
        if (!keepHours)
            weatherRoot.hourlyData = [];
        forecastRoot._autoOpenKey = openKey;
        weatherRoot.fetchHourlyForDate(firstDate, reload === true);
    }

    onVisibleChanged: {
        if (visible) {
            activateForecast();
        } else {
            _cancelExpandAllFetch(false);
        }
    }

    Connections {
        target: weatherRoot
        function onDailyDataChanged() {
            if (!forecastRoot.visible) {
                forecastRoot._autoOpenDone = false;
                forecastRoot._cancelExpandAllFetch(true);
                return;
            }
            if (forecastRoot.expandAll) {
                // expandAll always re-fetches when new data arrives -
                // independent of autoOpen and _autoOpenDone.
                forecastRoot._perDayHourlyData = {};
                forecastRoot._loadingDays = {};
                forecastRoot._startExpandAll(true);
            } else if (forecastRoot.expandedIndex >= 0) {
                // A day is already expanded (auto-opened or clicked) - re-fetch
                // its hourly data so the panel doesn't keep showing the forecast
                // from before the refresh. Keep the old data on screen while the
                // fetch is in flight to avoid a collapse/flash.
                var dataIndex = forecastRoot.showToday ? forecastRoot.expandedIndex : forecastRoot.expandedIndex + 1;
                if (dataIndex < weatherRoot.dailyData.length)
                    weatherRoot.fetchHourlyForDate(weatherRoot.dailyData[dataIndex].dateStr || "", true);
                else
                    forecastRoot.expandedIndex = -1;
            } else {
                forecastRoot._doAutoOpen(true);
            }
        }
    }

    // Set implicit height based on content
    implicitHeight: (weatherRoot && weatherRoot.dailyData.length > 0) ? forecastColumn.height : (emptyLabel.implicitHeight + 40)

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
    function _rowIsToday(di) {
        return !!weatherRoot && weatherRoot.isDailyRowToday(di);
    }
    readonly property bool showWind: Cfg.of(Plasmoid.id).forecastShowWind !== false
    readonly property string hourlyLayout: Cfg.of(Plasmoid.id).forecastHourlyLayout || "cards"
    // "graphs" = the days as one graph (Daily layout); anything else = the standard rows
    readonly property bool dailyGraphs: Cfg.of(Plasmoid.id).forecastLayout === "graphs"
    readonly property bool hourlyGraphs: hourlyLayout === "graphs"
    // How the "Graphs" layouts arrange their graphs (the "Graphs style" settings):
    //   "separate" (default) one graph for each detail that is switched on; the pointer is shared:
    //                        pointing at a day / hour in one graph shows its value in all of them
    //   "compact"            ONE graph (temperature, icons, precipitation); the other details are
    //                        shown for the day / hour under the pointer
    // (anything else, e.g. an empty value or an older "linked", counts as "separate")
    readonly property bool dailyCombined: Cfg.of(Plasmoid.id).forecastGraphsMode === "compact"
    readonly property bool hourlyCombined: Cfg.of(Plasmoid.id).forecastHourlyGraphsMode === "compact"
    onDailyGraphsChanged: hourlyCollapsed = false
    readonly property bool _forecastDualTemp: Cfg.of(Plasmoid.id).dualTempEnabled === true && Cfg.of(Plasmoid.id).dualTempInWidget !== false
    readonly property bool _forecastShowTempUnit: Cfg.of(Plasmoid.id).showTempUnit === true
    readonly property int _forecastWindColumnWidth: 104
    readonly property int _forecastStatColumnWidth: 92
    readonly property int _forecastTempColumnWidth: _forecastDualTemp ? (_forecastShowTempUnit ? 178 : 132) : (_forecastShowTempUnit ? 82 : 58)

    // ── Hourly forecast extra stats ─────────────────────────────────

    readonly property bool _hourlyShowPrecipProb: Cfg.of(Plasmoid.id).forecastHourlyShowPrecipProb !== false
    readonly property bool _hourlyShowWind: Cfg.of(Plasmoid.id).forecastHourlyShowWind !== false
    readonly property bool _hourlyShowPressure: Cfg.of(Plasmoid.id).forecastHourlyShowPressure === true
    readonly property bool _hourlyShowKpIndex: Cfg.of(Plasmoid.id).forecastHourlyShowKpIndex === true
    readonly property bool _hourlyShowUvIndex: Cfg.of(Plasmoid.id).forecastHourlyShowUvIndex === true
    readonly property bool _hourlyShowPrecipSum: Cfg.of(Plasmoid.id).forecastHourlyShowPrecipSum === true
    readonly property bool _hourlyShowVisibility: Cfg.of(Plasmoid.id).forecastHourlyShowVisibility === true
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
    readonly property int _hourlyCardHeight: 200 + _hourlyExtraRowCount * 26
    // Sum of strip rows always shown: time(18) + icon(60) + trend(56) + temp(32) + 3×2 spacing
    readonly property int _hourlyStripBaseHeight: 172
    readonly property int _hourlyStripContentHeight: _hourlyStripBaseHeight + (_hourlyShowPrecipProb ? 20 : 0) + (_hourlyShowWind ? 30 : 0) + _hourlyExtraRowCount * 20 + (!_hourlyShowPrecipSum ? 20 : 0)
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


    /** Open the hourly forecast of the day at delegate index `index` - the same as
     *  clicking its row in the standard layout. Clicking the day that is already
     *  open only unfolds it when it was folded (a double click on the graph zooms; the
     *  separator above the open day's hourly forecast folds / unfolds it). */
    function _selectDay(index) {
        if (!weatherRoot)
            return;
        var di = showToday ? index : index + 1;
        if (di < 0 || di >= weatherRoot.dailyData.length)
            return;
        if (expandAll) {
            // all days are open unless closed by hand: open the one that was
            var ds = weatherRoot.dailyData[di].dateStr || "";
            if (_collapsedDays[ds]) {
                var col = Object.assign({}, _collapsedDays);
                delete col[ds];
                _collapsedDays = col;
            }
            return;
        }
        if (expandedIndex === index) {
            // the day is already the open one: a click on its graph unfolds it again
            hourlyCollapsed = false;
            return;
        }
        expandedIndex = index;
        weatherRoot.hourlyData = [];
        weatherRoot.fetchHourlyForDate(weatherRoot.dailyData[di].dateStr || "");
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

    /** The graphs below the temperature graph, for the entries `items`: one for each stat
     *  that is switched on (the same switches as the stat rows / cards use) and has data.
     *  `hourly` picks the hourly switches instead of the daily ones. */
    function _metricList(items, hourly) {
        var out = [];
        var wr = weatherRoot;
        if (!wr || !items || items.length < 2)
            return out;
        var cfg = Cfg.of(Plasmoid.id);
        var on = hourly ? {
            wind: _hourlyShowWind,
            pressure: _hourlyShowPressure,
            kp: _hourlyShowKpIndex,
            uv: _hourlyShowUvIndex,
            precip: _hourlyShowPrecipSum,
            vis: _hourlyShowVisibility
        } : {
            wind: showWind,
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
            var now = new Date();
            nowMins = now.getHours() * 60 + now.getMinutes() - 60;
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
            if (_hourlyShowKpIndex && dayDate) {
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

    Column {
        id: forecastColumn
        width: parent.width
        spacing: 0
        visible: weatherRoot && weatherRoot.dailyData.length > 0

        // ── Daily layout "Graphs": all the days as one graph ──────────────
        // Click a day to open its hourly forecast below (the same panel the
        // standard layout opens under a day's row).
        DailyGraphBox {
            fview: forecastRoot
        }

        Repeater {
            model: {
                if (!weatherRoot || weatherRoot.dailyData.length === 0)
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

                // Whether this day's hourly forecast is open
                readonly property bool _isExpanded: forecastRoot.expandAll ? !forecastRoot._collapsedDays[(weatherRoot && weatherRoot.dailyData[dataIndex] ? weatherRoot.dailyData[dataIndex].dateStr : "") || ""] : (forecastRoot.expandedIndex === index && !forecastRoot.hourlyCollapsed)
                // The day has an hourly forecast section (its separator is shown in the
                // "Graphs" layout), whether that is unfolded or folded
                readonly property bool _isOpenDay: forecastRoot.expandAll || forecastRoot.expandedIndex === index

                // Per-delegate hourly data: in expandAll mode pulls from the
                // per-day cache; in single-expand mode uses weatherRoot.hourlyData
                // (only valid for the currently expanded day).
                property var _dayHourlyData: {
                    var dateStr = (weatherRoot && weatherRoot.dailyData[dataIndex]) ? (weatherRoot.dailyData[dataIndex].dateStr || "") : "";
                    if (forecastRoot.expandAll && dateStr) {
                        if (forecastRoot._collapsedDays[dateStr])
                            return [];
                        return forecastRoot._perDayHourlyData[dateStr] || [];
                    }
                    if (!forecastRoot.expandAll && forecastRoot.expandedIndex === index)
                        return weatherRoot ? weatherRoot.hourlyData : [];
                    return [];
                }

                readonly property string _daySunriseText: {
                    if (weatherRoot && weatherRoot.dailyData[dataIndex] && weatherRoot.dailyData[dataIndex].sunriseTimeText)
                        return weatherRoot.dailyData[dataIndex].sunriseTimeText;
                    return weatherRoot ? weatherRoot.sunriseTimeText : "--";
                }

                readonly property string _daySunsetText: {
                    if (weatherRoot && weatherRoot.dailyData[dataIndex] && weatherRoot.dailyData[dataIndex].sunsetTimeText)
                        return weatherRoot.dailyData[dataIndex].sunsetTimeText;
                    return weatherRoot ? weatherRoot.sunsetTimeText : "--";
                }

                readonly property bool _dayOutsideQWeatherHourlyRange: {
                    if ((Cfg.of(Plasmoid.id).weatherProvider || "adaptive") !== "qWeather")
                        return false;
                    var ds = (weatherRoot && weatherRoot.dailyData[dataIndex]) ? (weatherRoot.dailyData[dataIndex].dateStr || "") : "";
                    if (!ds)
                        return false;
                    var parts = ds.split("-");
                    if (parts.length < 3)
                        return false;
                    var year = parseInt(parts[0], 10);
                    var month = parseInt(parts[1], 10) - 1;
                    var day = parseInt(parts[2], 10);
                    if (isNaN(year) || isNaN(month) || isNaN(day))
                        return false;
                    var dayStartMs = new Date(year, month, day, 0, 0, 0, 0).getTime();
                    var hourlyLimitMs = (new Date()).getTime() + 168 * 3600 * 1000;
                    return dayStartMs >= hourlyLimitMs;
                }

                readonly property bool _dayOutsideAemetHourlyRange: {
                    if ((Cfg.of(Plasmoid.id).weatherProvider || "adaptive") !== "aemet")
                        return false;
                    if (!weatherRoot || !weatherRoot.dailyData || !weatherRoot.dailyData[0] || !weatherRoot.dailyData[dataIndex])
                        return false;
                    // AEMET's "horaria" product covers today + tomorrow BY
                    // CALENDAR DAY - day 3 onward has only the 7-day "diaria"
                    // summary, with no hourly breakdown. This used to compare
                    // the day's midnight against a rolling (now + 48h), which
                    // is wrong at every hour of the day: day+2's midnight is
                    // always earlier than now+48h, so the third day was never
                    // flagged and sat on "Loading hourly data…" forever even
                    // though there was nothing to load. Compare calendar dates
                    // instead, relative to the forecast's own "today"
                    // (dailyData[0] - AEMET's own local date, the same source
                    // as every row's dateStr) rather than the device clock, so
                    // a device/municipality timezone difference can't shift it.
                    var todayParts = (weatherRoot.dailyData[0].dateStr || "").split("-");
                    var dayParts = (weatherRoot.dailyData[dataIndex].dateStr || "").split("-");
                    if (todayParts.length < 3 || dayParts.length < 3)
                        return false;
                    var todayUtc = Date.UTC(parseInt(todayParts[0], 10), parseInt(todayParts[1], 10) - 1, parseInt(todayParts[2], 10));
                    var dayUtc = Date.UTC(parseInt(dayParts[0], 10), parseInt(dayParts[1], 10) - 1, parseInt(dayParts[2], 10));
                    if (isNaN(todayUtc) || isNaN(dayUtc))
                        return false;
                    return Math.round((dayUtc - todayUtc) / 86400000) >= 2;
                }

                readonly property bool _dayIsLoading: {
                    var dateStr = (weatherRoot && weatherRoot.dailyData[dataIndex]) ? (weatherRoot.dailyData[dataIndex].dateStr || "") : "";
                    if (forecastRoot.expandAll && dateStr && !forecastRoot._collapsedDays[dateStr])
                        return !!forecastRoot._loadingDays[dateStr];
                    return false;
                }

                // ── day row ─────────────────────────────────────────
                ForecastDayRow {
                    fview: forecastRoot
                    dayItem: dayDelegate
                }

                // ── Daily layout "Graphs": heading of an opened day's hourly forecast ──
                // A line, "Hourly forecast for <date>" and a line. Clicking it folds / unfolds the day.
                Item {
                    id: hourlySeparator
                    width: parent.width
                    visible: forecastRoot.dailyGraphs && _isOpenDay
                    height: visible ? Math.max(34, sepLabel.implicitHeight + 16) : 0

                    MouseArea {
                        id: sepMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        PlasmaComponents3.ToolTip.visible: containsMouse
                        PlasmaComponents3.ToolTip.delay: 600
                        PlasmaComponents3.ToolTip.text: _isExpanded ? i18n("Click to hide the hourly forecast") : i18n("Click to show the hourly forecast")
                        onClicked: {
                            var dateStr = weatherRoot.dailyData[dataIndex].dateStr || "";
                            if (forecastRoot.expandAll) {
                                var col = Object.assign({}, forecastRoot._collapsedDays);
                                if (col[dateStr])
                                    delete col[dateStr];
                                else
                                    col[dateStr] = true;
                                forecastRoot._collapsedDays = col;
                            } else if (forecastRoot.expandedIndex === index) {
                                forecastRoot.hourlyCollapsed = !forecastRoot.hourlyCollapsed;
                            }
                        }
                    }

                    RowLayout {
                        anchors {
                            fill: parent
                            leftMargin: 10
                            rightMargin: 14
                        }
                        spacing: 10

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            Layout.alignment: Qt.AlignVCenter
                            color: forecastRoot.themeTextColor
                            opacity: sepMouse.containsMouse ? 0.45 : 0.25
                        }
                        Kirigami.Icon {
                            source: _isExpanded ? "arrow-down" : "arrow-right"
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14
                            Layout.alignment: Qt.AlignVCenter
                            opacity: sepMouse.containsMouse ? 0.8 : 0.5
                        }
                        PlasmaComponents3.Label {
                            id: sepLabel
                            Layout.alignment: Qt.AlignVCenter
                            Layout.maximumWidth: Math.max(60, hourlySeparator.width - 80)
                            elide: Text.ElideRight
                            color: forecastRoot.themeTextColor
                            font: weatherRoot ? weatherRoot.wf(10, true) : Qt.font({})
                            text: {
                                if (!weatherRoot || !weatherRoot.dailyData[dataIndex])
                                    return "";
                                var ds = weatherRoot.dailyData[dataIndex].dateStr || "";
                                var name = i18n("Today");
                                if (!forecastRoot._rowIsToday(dataIndex)) {
                                    var parts = ds.split("-");
                                    name = parts.length === 3 ? Qt.locale().dayName(new Date(parts[0], parts[1] - 1, parts[2]).getDay(), Locale.LongFormat) : "";
                                }
                                var date = ds ? weatherRoot.formatIsoDate(ds, true) : "";
                                return i18n("Hourly forecast for %1", name !== "" ? name + ", " + date : date);
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            Layout.alignment: Qt.AlignVCenter
                            color: forecastRoot.themeTextColor
                            opacity: sepMouse.containsMouse ? 0.45 : 0.25
                        }
                    }
                }

                // ── inline hourly panel ─────────────────────────────
                Rectangle {
                    id: hourlyPanel
                    width: parent.width
                    // Graphs: as tall as the chart (a fixed guess until it is loaded)
                    readonly property real _graphPanelHeight: hourlyLoader.item && hourlyLoader.item.ready ? hourlyLoader.item.fullHeight : (hourlyLoader.item && hourlyLoader.item.expectedHeight > 0 ? hourlyLoader.item.expectedHeight : forecastRoot._hourlyGraphGuess)
                    height: _isExpanded ? (forecastRoot.hourlyLayout === "strip" ? forecastRoot._hourlyStripHeight : (forecastRoot.hourlyGraphs ? _graphPanelHeight : forecastRoot._hourlyCardHeight + 40)) : 0
                    visible: height > 0
                    clip: true
                    color: Qt.rgba(forecastRoot.themeTextColor.r, forecastRoot.themeTextColor.g, forecastRoot.themeTextColor.b, 0.04)
                    // (not for the graphs: their height is set once the charts are ready, and an
                    // animation running while the page is re-laid out makes it shake)
                    Behavior on height {
                        enabled: !forecastRoot.hourlyGraphs
                        NumberAnimation {
                            duration: 200
                            easing.type: Easing.InOutQuad
                        }
                    }

                    // Per-day loading spinner (expandAll parallel fetch)
                    PlasmaComponents3.BusyIndicator {
                        anchors.centerIn: parent
                        running: _dayIsLoading
                        visible: _dayIsLoading
                    }

                    // Plain loading text for single-expand mode
                    PlasmaComponents3.Label {
                        anchors.centerIn: parent
                        width: parent.width - 24
                        visible: !_dayIsLoading && _isExpanded && _dayHourlyData.length === 0
                        text: _dayOutsideQWeatherHourlyRange ? i18n("QWeather provides hourly forecasts for up to 168 hours (7 days). Daily forecast is still available for this date.") : _dayOutsideAemetHourlyRange ? i18n("AEMET provides hourly forecasts for up to 48 hours. Daily forecast is still available for this date.") : (((Cfg.of(Plasmoid.id).weatherProvider || "adaptive") === "aemet") && weatherRoot && weatherRoot.aemetRateLimited) ? i18n("AEMET: request limit reached for the moment. This will retry automatically - please wait a minute.") : i18n("Loading hourly data…")
                        color: forecastRoot.themeTextColor
                        font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                        wrapMode: Text.Wrap
                        horizontalAlignment: Text.AlignHCenter
                    }

                    // Only instantiate the heavy hourly UI for the expanded day.
                    Loader {
                        id: hourlyLoader
                        anchors.fill: parent
                        active: _isExpanded && weatherRoot && _dayHourlyData.length > 0
                        asynchronous: true
                        sourceComponent: forecastRoot.hourlyLayout === "strip" ? stripHourlyComponent : (forecastRoot.hourlyGraphs ? graphsHourlyComponent : cardsHourlyComponent)
                    }

                    Component {
                        id: graphsHourlyComponent
                        HourlyGraphs {
                            fview: forecastRoot
                            dayItem: dayDelegate
                        }
                    }

                    Component {
                        id: stripHourlyComponent
                        HourlyStrip {
                            fview: forecastRoot
                            dayItem: dayDelegate
                        }
                    }

                    Component {
                        id: cardsHourlyComponent
                        HourlyCards {
                            fview: forecastRoot
                            dayItem: dayDelegate
                        }
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    visible: forecastRoot.dailyGraphs ? _isOpenDay : _isExpanded
                    color: Qt.rgba(forecastRoot.themeTextColor.r, forecastRoot.themeTextColor.g, forecastRoot.themeTextColor.b, 0.08)
                }
            }
        }
    }
}
