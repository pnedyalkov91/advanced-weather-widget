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
 * main.qml - Advanced Weather Widget root
 *
 * Responsibilities:
 *  - Declare all weather data properties (the "model")
 *  - Expose helper functions used by sub-views (tempValue, windValue, ...)
 *  - Host WeatherService (API fetching)
 *  - Wire timers and config Connections
 *  - Declare compactRepresentation and fullRepresentation
 *
 * Sub-views receive `weatherRoot: root` so they can read data and call
 * helpers without duplicating logic.
 */
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtPositioning
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.notification
import org.kde.kirigami as Kirigami

import "js/weather.js" as W
import "js/airQuality.js" as AQI
import "js/moonphase.js" as Moon
import "js/suncalc.js" as SC
import "js/sunpath.js" as SunPath
import "js/iconResolver.js" as IconResolver
import "js/configUtils.js" as ConfigUtils
import "js/debug.js" as Dbg

PlasmoidItem {
    id: root

    // In the system tray, do NOT set sizing / switch / preferredRepresentation
    // hints - they confuse Plasma's tray popup manager and cause a rapid
    // expanded toggling loop.  -1 lets Plasma use its own defaults.
    readonly property bool _isSimpleMode: (Plasmoid.configuration.widgetLayoutMode || "advanced") === "simple"
    implicitWidth: inTray ? -1 : (_isSimpleMode ? 800 : 540)
    implicitHeight: inTray ? -1 : 550
    switchWidth: inTray ? -1 : 200
    switchHeight: inTray ? -1 : 100

    // In a panel (compact form factor) use the compact representation;
    // on the desktop prefer the full view.
    // In the system tray, leave unset (null) so Plasma's tray container
    // manages compact/full switching on its own.
    preferredRepresentation: inTray ? null : (Plasmoid.formFactor === PlasmaCore.Types.Horizontal || Plasmoid.formFactor === PlasmaCore.Types.Vertical) ? compactRepresentation : fullRepresentation

    hideOnWindowDeactivate: !Plasmoid.configuration.keepOpen

    // "Keep the radar loaded": build the radar page in the background once
    // Plasma has finished starting up and the first weather data is in, so
    // the network is up for the map too. Plasma may build the full view at
    // startup on its own (applets opened often get preloaded), so FullView
    // waits for radarBackgroundReady rather than for the view to exist.
    readonly property bool radarKeepLoaded: Plasmoid.configuration.radarKeepLoaded === true && Plasmoid.configuration.radarEnabled !== false
    // "Keep the popup ready": the popup (Forecast, Details, History tabs) is built in the background
    // at the same moment and stays built when it is closed.  above.
    readonly property bool popupKeepLoaded: Plasmoid.configuration.popupKeepLoaded === true
    readonly property bool _prepareWanted: radarKeepLoaded || popupKeepLoaded
    readonly property bool _shellStarted: {
        var corona = Plasmoid.containment ? Plasmoid.containment.corona : null;
        return !corona || corona.isStartupCompleted === true;
    }
    readonly property bool _radarPreloadReady: _prepareWanted && _shellStarted && ((!loading && !isNaN(temperatureC)) || _radarPreloadWaited)
    // A weather request that fails (rate limit, provider down) must not hold
    // the radar back for good: give up waiting for it after a minute.
    property bool _radarPreloadWaited: false
    Timer {
        interval: 60000
        running: root._prepareWanted && root._shellStarted && !root.radarBackgroundReady
        onTriggered: root._radarPreloadWaited = true
    }
    // Latched: later weather refreshes must not unload the radar.
    property bool radarBackgroundReady: false
    on_RadarPreloadReadyChanged: {
        if (_radarPreloadReady && !radarBackgroundReady) {
            Dbg.log("Radar", "Plasma started, preparing the radar in the background; weather loaded=", !isNaN(temperatureC));
            radarBackgroundReady = true;
            Dbg.mark("Radar", "background preload released", "shell started and first weather in (or 60 s wait elapsed)");
            preloadFullRepresentation = true;
        }
    }
    onRadarKeepLoadedChanged: {
        if (!_prepareWanted)
            radarBackgroundReady = false;
    }
    onPopupKeepLoadedChanged: {
        if (!_prepareWanted)
            radarBackgroundReady = false;
    }

    // System tray status - keeps the widget visible in the notification area.
    Plasmoid.status: PlasmaCore.Types.ActiveStatus

    // Detect system tray - evaluated immediately at property-init time
    // so the compactRepresentation binding resolves BEFORE Plasma
    // instantiates the compact view.  Belt-and-suspenders: containmentType
    // first, pluginName second, formFactor alone third.
    property bool inTray: _detectInTray()

    function _detectInTray() {
        // Method 1: containmentType == 129 (CustomEmbedded) + Horizontal
        try {
            if (Plasmoid.containment.containmentType == 129 && Plasmoid.formFactor == 2) {
                return true;
            }
        } catch (e) {}
        // Method 2: pluginName contains 'systemtray'
        try {
            var pn = Plasmoid.containment.pluginName || "";
            if (pn.indexOf("systemtray") >= 0) {
                return true;
            }
        } catch (e) {}
        return false;
    }

    // ══════════════════════════════════════════════════════════════════════
    // Weather data model
    // ══════════════════════════════════════════════════════════════════════

    property bool loading: false

    // Single-object weather data. Providers write r.weatherDataStaged = {...} once.
    // Qt.callLater defers the actual weatherData assignment to the next event loop tick
    // so the XHR callback returns immediately - the 17 accessor Changed signals fire
    // when the UI thread is idle instead of blocking the network callback.
    property var weatherDataStaged: null
    property var weatherData: null

    // True while the last synchronisation failed (every provider failed, or the update timed
    // out): the panel then shows the "no data" icon and "--" instead of the last values, so
    // outdated data is never read as current. Cleared as soon as fresh data arrives.
    property bool syncLost: false

    function _applyWeatherData() {
        // Qt.callLater does not merge a call made while the queue is being processed into the one already
        // waiting, so a second staging in the same turn (e.g. the sunrise/sunset patch right after the provider
        // data) queues a second run for the very same object. Nothing to do then: the UI already shows it.
        if (weatherData === weatherDataStaged)
            return;
        weatherData = weatherDataStaged;
        if (weatherDataStaged) {
            var _fromCache = (weatherDataStaged === _cacheRestoredObj);
            Dbg.mark("Weather", _fromCache ? "cached weather shown (restored from the last session)" : "weather data applied to the UI", _fromCache ? "will be replaced by the first refresh" : "provider=" + (weatherService._updateProvider || "?"));
            Dbg.log("Weather", Dbg.weatherSummary(weatherDataStaged));
            var _miss = Dbg.missingFields(weatherDataStaged);
            if (_miss.length > 0 && !_fromCache)
                Dbg.log("Weather", "fields the provider did NOT supply (shown as '--' / N/A): " + _miss);
        }
        // Fresh data from a provider (not the object just restored from the cache)
        if (weatherDataStaged && weatherDataStaged !== _cacheRestoredObj) {
            _wdLat = _locLat();
            _wdLon = _locLon();
            _wdStamp = weatherService._updateTimestampMs > 0 ? weatherService._updateTimestampMs : Date.now();
            _wdProvider = weatherService._updateProvider || "";
            syncLost = false;
            _recordPressure(weatherDataStaged.pressureHpa, _wdStamp);
            _scheduleCacheSave("weather");
        }
    }
    onWeatherDataStagedChanged: {
        if (Dbg.enabled() && weatherDataStaged) {
            // who replaced the weather data: lets the debug log explain why it is applied more than once
            var st = "";
            try {
                st = String(new Error().stack || "").split("\n").slice(0, 4).map(function (l) {
                    return l.replace(/file:\/\/\/[^:]*\//, "");
                }).join(" ← ");
            } catch (e) {}
            Dbg.log("Weather", "new weather data staged" + (st ? " by: " + st : ""));
        }
        Qt.callLater(_applyWeatherData);
    }

    // ══════════════════════════════════════════════════════════════════════
    // Caches - something useful on screen at once after a restart
    //   weatherCache    the last weather data (current + daily), shown while the first refresh runs
    //   hourlyCache     the hourly forecast of today and tomorrow, shown while the provider answers
    //                   and put back if it fails
    //   pastHoursCache  today's hours as they were forecast, for providers that only send the hours
    //                   still to come (OpenWeather, met.no, ...), so "Show past weather info" has them
    // All three are JSON in hidden settings. They are written at most once every 5 s (and on exit),
    // and only used for the same place (and provider) - the weather one within 12 hours.
    // They add no network request: they only keep what the providers already sent.
    // ══════════════════════════════════════════════════════════════════════
    readonly property real _cacheMaxAgeMs: 12 * 3600 * 1000
    // ~5 km: GPS / auto-detect jitter must not defeat the cache
    readonly property real _cacheLocTolerance: 0.05
    property var _cacheRestoredObj: null
    property real _wdLat: 0
    property real _wdLon: 0
    property real _wdStamp: 0
    property string _wdProvider: ""
    property var _hourlyCacheObj: null
    // Hours of the forecast days after tomorrow. Kept in memory only (not in the saved settings, so
    // the config file does not grow by a few KB per day); reset when the place or provider changes.
    property var _hourlyExtraObj: ({
            prov: "",
            lat: 0,
            lon: 0,
            days: ({})
        })
    property var _pastHoursObj: null
    property bool _dirtyWeather: false
    property bool _dirtyHourly: false
    property bool _dirtyPast: false
    property bool _dirtyPressure: false

    // ── Pressure history: the barometric tendency ──────────────────────────
    // Not every provider sends past pressures, so the widget keeps its own: every fresh answer adds
    // the current pressure (at most one sample per 10 min, the last 12 h, for this place only).
    // The Details tab turns them into the change over the last 3 hours (rising / steady / falling).
    // Saved with the other caches; format { lat, lon, s: [[ms, hPa], ...] } oldest first.
    property var _pressureHistObj: null
    property var pressureSamples: []
    readonly property real _pressureKeepMs: 12 * 3600 * 1000
    readonly property real _pressureMinGapMs: 10 * 60 * 1000
    function _pressureHistLoad() {
        try {
            var s = Plasmoid.configuration.pressureHistoryCache || "";
            var c = s ? _cacheDecode(s) : null;
            if (c && c.s && c.s.length > 0 && _sameLocation(c.lat, c.lon)) {
                _pressureHistObj = c;
                pressureSamples = c.s.slice();
            }
        } catch (e) {}
    }
    function _recordPressure(hpa, ts) {
        if (typeof hpa !== "number" || !isFinite(hpa) || hpa < 800 || hpa > 1100 || !hasSelectedTown)
            return;
        var c = _pressureHistObj;
        if (!c || !c.s || !_sameLocation(c.lat, c.lon)) {
            c = {
                lat: _locLat(),
                lon: _locLon(),
                s: []
            };
            _pressureHistObj = c;
        }
        var now = ts > 0 ? ts : Date.now();
        var s = c.s;
        if (s.length > 0 && now - s[s.length - 1][0] < _pressureMinGapMs)
            return;
        s.push([now, Math.round(hpa * 10) / 10]);
        while (s.length > 0 && now - s[0][0] > _pressureKeepMs)
            s.shift();
        pressureSamples = s.slice();
        _scheduleCacheSave("pressure");
    }
    property string _hourlyReqDate: ""
    property bool _hourlyApplying: false

    function _cacheProviderKey() {
        return Plasmoid.configuration.weatherProvider || "adaptive";
    }
    function _sameLocation(lat, lon) {
        return Math.abs(lat - _locLat()) <= _cacheLocTolerance && Math.abs(lon - _locLon()) <= _cacheLocTolerance;
    }
    // Whether the weather on screen belongs to the place that is selected now
    function _weatherDataIsForCurrentLocation() {
        return _sameLocation(_wdLat, _wdLon);
    }
    function _hhmmToMins(t) {
        var p = String(t || "").split(":");
        return p.length < 2 ? -1 : parseInt(p[0], 10) * 60 + parseInt(p[1], 10);
    }
    // NaN and Infinity do not survive JSON: they are written as markers and turned back on reading
    function _cacheEncode(o) {
        return JSON.stringify(o, function (k, v) {
            if (typeof v === "number" && !isFinite(v))
                return isNaN(v) ? "__NaN__" : (v > 0 ? "__Inf__" : "__-Inf__");
            return v;
        });
    }
    function _cacheDecode(s) {
        return JSON.parse(s, function (k, v) {
            if (v === "__NaN__")
                return NaN;
            if (v === "__Inf__")
                return Infinity;
            if (v === "__-Inf__")
                return -Infinity;
            return v;
        });
    }

    Timer {
        id: _cacheSaveTimer
        interval: 5000
        repeat: false
        onTriggered: root._flushCaches()
    }
    function _scheduleCacheSave(kind) {
        if (kind === "weather")
            _dirtyWeather = true;
        else if (kind === "hourly")
            _dirtyHourly = true;
        else if (kind === "past")
            _dirtyPast = true;
        else if (kind === "pressure")
            _dirtyPressure = true;
        _cacheSaveTimer.restart();
    }
    function _flushCaches() {
        _cacheSaveTimer.stop();
        try {
            if (_dirtyWeather) {
                _dirtyWeather = false;
                if (weatherData && weatherData !== _cacheRestoredObj)
                    Plasmoid.configuration.weatherCache = _cacheEncode({
                        ts: _wdStamp,
                        prov: _wdProvider,
                        lat: _wdLat,
                        lon: _wdLon,
                        data: weatherData
                    });
            }
            if (_dirtyHourly && _hourlyCacheObj) {
                _dirtyHourly = false;
                Plasmoid.configuration.hourlyCache = _cacheEncode(_hourlyCacheObj);
            }
            if (_dirtyPast && _pastHoursObj) {
                _dirtyPast = false;
                Plasmoid.configuration.pastHoursCache = _cacheEncode(_pastHoursObj);
            }
            if (_dirtyPressure && _pressureHistObj) {
                _dirtyPressure = false;
                Plasmoid.configuration.pressureHistoryCache = _cacheEncode(_pressureHistObj);
            }
        } catch (e) {}
    }
    Component.onDestruction: _flushCaches()

    // Called once at startup, before the first refresh: shows the last weather of this place
    // (at most 12 hours old) with its real age ("Updated 3 hours ago"), until fresh data replaces it.
    function _restoreWeatherCache() {
        try {
            var s = Plasmoid.configuration.weatherCache || "";
            if (!s || !hasSelectedTown || weatherData || weatherDataStaged)
                return;
            var c = _cacheDecode(s);
            if (!c || !c.data || !(c.ts > 0)) {
                Dbg.log("Cache", "saved weather cache is empty or unreadable - nothing to show until the first refresh");
                return;
            }
            if (Date.now() - c.ts > _cacheMaxAgeMs || !_sameLocation(c.lat, c.lon)) {
                Dbg.log("Cache", "saved weather cache NOT used: " + (Date.now() - c.ts > _cacheMaxAgeMs ? "older than 12 h (" + Math.round((Date.now() - c.ts) / 60000) + " min)" : "it belongs to another location"));
                return;
            }
            Dbg.log("Cache", "restoring saved weather from " + (c.prov || "?") + ", " + Math.round((Date.now() - c.ts) / 60000) + " min old, for (" + c.lat + ", " + c.lon + ")");
            _wdLat = c.lat;
            _wdLon = c.lon;
            _wdStamp = c.ts;
            _wdProvider = c.prov || "";
            _cacheRestoredObj = c.data;
            weatherService._updateTimestampMs = c.ts;
            weatherService._updateProvider = c.prov || "";
            weatherService._seedSunTimes(c.data, c.ts);
            weatherDataStaged = c.data;
            var t = weatherService._buildRelativeUpdateText(c.prov || "");
            if (t.length > 0)
                updateText = t;
        } catch (e) {}
    }

    // ── Hourly cache: { lat, lon, prov, days: { "yyyy-MM-dd": { ms, arr } } } ──
    function _hourlyCacheEnsure() {
        var prov = _cacheProviderKey();
        var o = _hourlyCacheObj;
        if (o && o.prov === prov && _sameLocation(o.lat, o.lon))
            return o;
        var loaded = null;
        try {
            var s = Plasmoid.configuration.hourlyCache || "";
            if (s)
                loaded = _cacheDecode(s);
        } catch (e) {
            loaded = null;
        }
        if (loaded && loaded.days && loaded.prov === prov && _sameLocation(loaded.lat, loaded.lon)) {
            _hourlyCacheObj = loaded;
            return loaded;
        }
        _hourlyCacheObj = {
            lat: _locLat(),
            lon: _locLon(),
            prov: prov,
            days: {}
        };
        return _hourlyCacheObj;
    }
    // The in-memory days (after tomorrow) for the current place and provider.
    function _hourlyExtraDays() {
        var prov = _cacheProviderKey();
        var o = _hourlyExtraObj;
        if (o.prov !== prov || !_sameLocation(o.lat, o.lon)) {
            o = {
                prov: prov,
                lat: _locLat(),
                lon: _locLon(),
                days: {}
            };
            _hourlyExtraObj = o;
        }
        return o.days;
    }
    // The saved entry of a day: the persisted ones (today, tomorrow) first, then the in-memory ones.
    function _hourlyCacheEntry(dateStr) {
        return _hourlyCacheEnsure().days[dateStr] || _hourlyExtraDays()[dateStr] || null;
    }
    function _hourlyCacheGet(dateStr) {
        if (!dateStr || !hasSelectedTown)
            return null;
        var e = _hourlyCacheEntry(dateStr);
        if (!e || !e.arr || !e.arr.length || !(Date.now() - e.ms <= _cacheMaxAgeMs))
            return null;
        return e.arr;
    }
    // How long hours that were fetched in full stay good enough for the Forecast tab to show without
    // asking again: never longer than the refresh interval (the daily data is that old at most), and
    // at most 10 minutes.
    function _hourlyFreshMs() {
        return Math.min(Math.max(1, Plasmoid.configuration.refreshIntervalMinutes || 15), 10) * 60000;
    }
    // The saved hours of `dateStr` when they came from the complete request and are still fresh
    // (same place and provider - the cache is reset when either changes); null otherwise.
    function _hourlyCacheGetFresh(dateStr) {
        if (!dateStr || !hasSelectedTown)
            return null;
        var e = _hourlyCacheEntry(dateStr);
        if (!e || e.full !== true || !e.arr || !e.arr.length)
            return null;
        return (Date.now() - e.ms) <= _hourlyFreshMs() ? e : null;
    }
    // `full` = the hours came from the complete hourly request (the one the Forecast tab makes), so
    // _hourlyCacheGetFresh may hand them to the Forecast tab instead of asking the provider again.
    function _hourlyCachePut(dateStr, arr, full) {
        if (!dateStr || !arr || !arr.length || !hasSelectedTown)
            return;
        // Only the two first forecast days (today and tomorrow) are kept: it bounds the size even
        // when "expand all days" loads a whole week
        var keep = {};
        var dd = dailyData;
        if (dd && dd.length > 0 && dd[0].dateStr) {
            keep[dd[0].dateStr] = true;
            if (dd.length > 1 && dd[1].dateStr)
                keep[dd[1].dateStr] = true;
        } else {
            var d0 = new Date();
            keep[Qt.formatDate(d0, "yyyy-MM-dd")] = true;
            keep[Qt.formatDate(new Date(d0.getTime() + 86400000), "yyyy-MM-dd")] = true;
        }
        var o = _hourlyCacheEnsure();
        var entry = {
            ms: Date.now(),
            arr: arr,
            full: full === true
        };
        var extra = _hourlyExtraDays();
        if (keep[dateStr]) {
            o.days[dateStr] = entry;
            delete extra[dateStr];
        } else if (full === true) {
            // later days: complete hours only, in memory only
            extra[dateStr] = entry;
        }
        Object.keys(o.days).forEach(function (k) {
            if (!keep[k])
                delete o.days[k];
        });
        // forget the days that are over (and today/tomorrow, which live in the saved cache)
        var todayStr = Qt.formatDate(new Date(), "yyyy-MM-dd");
        Object.keys(extra).forEach(function (k) {
            if (k < todayStr || keep[k])
                delete extra[k];
        });
        _scheduleCacheSave("hourly");
    }
    function _applyHourly(arr) {
        _hourlyApplying = true;
        hourlyData = arr;
        _hourlyApplying = false;
    }
    // The provider failed (or sent nothing) for the requested day: put the saved hours back
    function _hourlyRestoreIfEmpty() {
        if ((hourlyData && hourlyData.length > 0) || !_hourlyReqDate)
            return;
        var cached = _hourlyCacheGet(_hourlyReqDate);
        if (cached)
            _applyHourly(_withPastHours(_hourlyReqDate, cached));
    }
    onHourlyDataChanged: {
        if (_hourlyApplying)
            return;
        if ((!hourlyData || hourlyData.length === 0) && _hourlyReqDate !== "")
            Qt.callLater(_hourlyRestoreIfEmpty);
    }

    // ── Hours already passed today ────────────────────────────────────────
    // Several providers only send the hours still to come (OpenWeather's free plan, met.no,
    // QWeather, ...). Today's hours are remembered as they were forecast - at every refresh for
    // OpenWeather, whose daily request already carries them, and whenever today's hourly
    // forecast is loaded for the others - so "Show past weather info for today" can show them.
    // Format: { date, lat, lon, prov, hours: { "HH:mm": entry } }
    function _pastHoursFind(dateStr) {
        var c = _pastHoursObj;
        if (!c) {
            try {
                var s = Plasmoid.configuration.pastHoursCache || "";
                if (s)
                    c = _cacheDecode(s);
            } catch (e) {
                c = null;
            }
            _pastHoursObj = c || null;
        }
        if (c && c.date === dateStr && c.hours && c.prov === _cacheProviderKey() && _sameLocation(c.lat, c.lon))
            return c;
        return null;
    }
    function rememberTodayHours(dateStr, arr) {
        if (!arr || !arr.length || !hasSelectedTown || !isTodayDateStr(dateStr))
            return;
        var c = _pastHoursFind(dateStr);
        if (!c) {
            c = {
                date: dateStr,
                lat: _locLat(),
                lon: _locLon(),
                prov: _cacheProviderKey(),
                hours: {}
            };
            _pastHoursObj = c;
        }
        var any = false;
        arr.forEach(function (h) {
            if (h && h.isNextDay !== true && h.hour) {
                c.hours[h.hour] = h;
                any = true;
            }
        });
        if (any)
            _scheduleCacheSave("past");
    }
    /** The remembered hours of `dateStr` (today only), earliest first; [] when there are none. */
    function pastHoursFor(dateStr) {
        var c = _pastHoursFind(dateStr);
        if (!c)
            return [];
        var out = Object.keys(c.hours).map(function (k) {
            return c.hours[k];
        });
        out.sort(function (a, b) {
            return _hhmmToMins(a.hour) - _hhmmToMins(b.hour);
        });
        return out;
    }
    // With "Show past weather info" on, puts the remembered earlier hours in front of the received ones
    function _withPastHours(dateStr, arr) {
        if (!arr || !arr.length || Plasmoid.configuration.forecastShowPastHours !== true || !isTodayDateStr(dateStr))
            return arr;
        var past = pastHoursFor(dateStr);
        if (past.length === 0)
            return arr;
        var have = {};
        var first = 100000;
        arr.forEach(function (h) {
            if (h && h.isNextDay !== true && h.hour) {
                have[h.hour] = true;
                first = Math.min(first, _hhmmToMins(h.hour));
            }
        });
        var before = past.filter(function (h) {
            return !have[h.hour] && _hhmmToMins(h.hour) < first;
        });
        return before.length > 0 ? before.concat(arr) : arr;
    }

    // ── Connectivity probe, only while the last synchronisation failed ───────
    // After a total failure WeatherService retries three times (5, 15 and 45 s). If the network
    // takes longer to come back (wake from sleep, Wi-Fi roaming, a VPN) nothing else would happen
    // until the next scheduled refresh. While syncLost, one small request a minute checks whether
    // the Internet is reachable again and, when it is, starts a refresh at once (at most every
    // 2 minutes). It never declares the connection lost - only the providers' own failure does -
    // so a network that blocks these two hosts cannot turn the panel to "--" by itself.
    // (the connectivity-check addresses of KDE and GNOME, the same ones NetworkManager uses)
    readonly property var _probeUrls: ["https://networkcheck.kde.org/", "https://nmcheck.gnome.org/check_network_status.txt"]
    property bool _probeBusy: false
    property var _probeReq: null
    property real _lastProbeRefreshMs: 0
    function _probeFinish(online) {
        if (!_probeBusy)
            return;
        _probeBusy = false;
        _probeTimeout.stop();
        _probeReq = null;
        Dbg.log("Connectivity", "probe finished: " + (online ? "Internet reachable" : "no answer from any probe host") + (online && syncLost ? (loading ? " (a refresh is already running)" : ((Date.now() - _lastProbeRefreshMs) > 120000 ? " → starting a refresh" : " (but a probe-triggered refresh ran less than 2 min ago)")) : ""));
        if (online && syncLost && !loading && (Date.now() - _lastProbeRefreshMs) > 120000) {
            _lastProbeRefreshMs = Date.now();
            refreshWeather(false);
        }
    }
    function _probeNext(idx) {
        var old = _probeReq;
        _probeReq = null;
        try {
            if (old)
                old.abort();
        } catch (e) {}
        if (idx + 1 < _probeUrls.length)
            _probeTry(idx + 1);
        else
            _probeFinish(false);
    }
    function _probeTry(idx) {
        var rq = Dbg.xhr("Connectivity", "probe " + _probeUrls[idx]);
        _probeReq = rq;
        rq.onreadystatechange = function () {
            if (rq.readyState !== XMLHttpRequest.DONE || root._probeReq !== rq)
                return;
            // Any HTTP answer means the Internet is reachable; status 0 = no connection
            if (rq.status > 0)
                root._probeFinish(true);
            else
                root._probeNext(idx);
        };
        _probeTimeout.stop();
        _probeTimeout.idx = idx;
        _probeTimeout.restart();
        try {
            rq.open("GET", _probeUrls[idx]);
            rq.send();
        } catch (e) {
            _probeNext(idx);
        }
    }
    function _runProbe() {
        if (_probeBusy || !syncLost || !hasSelectedTown || weatherService._lastFailureRefused)
            return;
        _probeBusy = true;
        Dbg.log("Connectivity", "last sync failed → probing whether the Internet is back (" + _probeUrls.join(", ") + ")");
        _probeTry(0);
    }
    Timer {
        id: _probeTimeout
        property int idx: 0
        interval: 8000
        repeat: false
        onTriggered: root._probeNext(idx)
    }
    Timer {
        interval: 60000
        repeat: true
        // AEMET alone has its own retry timer (and a request quota to respect)
        // (and a provider that answered "no" - bad key, used-up daily limit - is not a lost connection)
        running: root.syncLost && root.hasSelectedTown && root._cacheProviderKey() !== "aemet" && !weatherService._lastFailureRefused
        onTriggered: root._runProbe()
    }
    // Sunrise/sunset (and therefore isNightTime()) only settle once weatherData
    // lands for the new location - which can be after the location-switch
    // refresh already ran its (network-free) aurora recompute. Re-run it here
    // too so a distant-timezone location change still ends up with the right
    // day/night state instead of briefly inheriting the previous city's.
    onWeatherDataChanged: weatherService.recomputeAuroraForLocation()

    readonly property real temperatureC: weatherData ? weatherData.temperatureC : NaN
    readonly property real apparentC: weatherData ? weatherData.apparentC : NaN
    readonly property real windKmh: weatherData ? weatherData.windKmh : NaN
    readonly property real windDirection: weatherData ? weatherData.windDirection : NaN
    // Always the pressure reduced to SEA LEVEL (what every provider is normalised to). The tendency, the
    // dial position and the Low / Normal / High band are worked out from it; the station / ground-level
    // pressure is only applied when a value is shown (see pressureValue()).
    readonly property real pressureHpa: weatherData ? weatherData.pressureHpa : NaN
    // Ground-level pressure the provider itself sent (Open-Meteo, OpenWeather, Tomorrow.io, Weatherbit,
    // StormGlass), NaN for the others and for weather cached by an older version.
    readonly property real pressureStationHpa: (weatherData && weatherData.pressureStationHpa !== undefined && weatherData.pressureStationHpa !== null) ? weatherData.pressureStationHpa : NaN
    // "sea" | "station" - the page of the Pressure card (arrows / dots) or Settings -> Appearance -> Misc;
    // one persisted value, so it is remembered across restarts.
    readonly property bool pressureStationMode: Plasmoid.configuration.pressureMode === "station"
    // Station pressure = sea-level pressure * ratio. From the provider's own pair of values when it sends
    // both, otherwise calculated from the location's altitude and the air temperature.
    readonly property bool pressureStationIsNative: {
        var m = pressureHpa, s = pressureStationHpa;
        if (!(isFinite(m) && isFinite(s) && m > 300 && s > 300))
            return false;
        var q = s / m;
        return q > 0.5 && q < 1.5;
    }
    readonly property real pressureStationRatio: pressureStationIsNative ? pressureStationHpa / pressureHpa : W.stationPressureRatio(weatherService.altitude, temperatureC)
    readonly property real humidityPercent: weatherData ? weatherData.humidityPercent : NaN
    readonly property real visibilityKm: weatherData ? weatherData.visibilityKm : NaN
    readonly property real dewPointC: weatherData ? weatherData.dewPointC : NaN
    readonly property real precipMmh: weatherData ? weatherData.precipMmh : NaN
    readonly property real uvIndex: weatherData ? weatherData.uvIndex : NaN
    readonly property real snowDepthCm: weatherData ? weatherData.snowDepthCm : NaN
    readonly property int weatherCode: weatherData ? weatherData.weatherCode : -1
    readonly property int isDay: weatherData ? weatherData.isDay : -1
    readonly property int locationUtcOffsetMins: weatherData ? weatherData.locationUtcOffsetMins : 0
    readonly property string sunriseTimeText: weatherData ? weatherData.sunriseTimeText : "--"
    readonly property string sunsetTimeText: weatherData ? weatherData.sunsetTimeText : "--"
    readonly property var dailyData: weatherData ? weatherData.dailyData : []
    readonly property real precipSumMm: dailyData.length > 0 && !isNaN(dailyData[0].precipMm) ? dailyData[0].precipMm : NaN

    property var aqiDataStaged: null
    property var aqiData: null
    function _applyAqiData() {
        aqiData = aqiDataStaged;
        Dbg.mark("Air quality", "air-quality data applied", Dbg.json(aqiDataStaged, 300));
    }
    onAqiDataStagedChanged: Qt.callLater(_applyAqiData)

    // Inline accessors - callers subscribe to aqiData directly rather than
    // 8 separate reactive properties each adding their own subscriber chain.
    //
    // Which standard is displayed (US AQI / European CAQI / Canadian AQHI)
    // is resolved fresh on every call from the location's country code, or
    // the user's manual override in the Misc tab - see airQuality.js's
    // resolveStandard(). Pirate Weather stores its location-selected native
    // scale separately because its regional codes extend beyond these three.
    function airQualityStandard() {
        return AQI.resolveStandard(Plasmoid.configuration.countryCode, Plasmoid.configuration.aqiStandard || "auto");
    }
    function airQualityDisplay() {
        if (!aqiData)
            return {
                value: NaN,
                band: null,
                standardLabel: ""
            };
        if (aqiData.pirateWeatherAqiUnits) {
            var standards = pirateWeatherStandards();
            var standard = standards.length > 0 ? standards[0] : aqiData.pirateWeatherAqiUnits;
            var indexes = aqiData.pirateWeatherAqiByStandard || {};
            var value = indexes[standard];
            if (value === undefined && aqiData.pirateWeatherAqiUnits === standard)
                value = aqiData.pirateWeatherAqi;
            return AQI.pirateWeatherDisplay(standard, value);
        }
        return AQI.standardDisplay(airQualityStandard(), aqiData.europeanAqi, aqiData.usAqi, aqiData.aqhi);
    }
    function airQualityIndex() {
        return airQualityDisplay().value;
    }
    function airQualityBand() {
        return airQualityDisplay().band;
    }
    function airQualityLabel() {
        var b = airQualityBand();
        return b ? i18n(b.label) : "";
    }
    // Multi-standard display: the Misc tab's three "show standards"
    // switches can select any combination of US AQI/European CAQI/Canadian
    // AQHI to show side by side, taking over from the single
    // resolved/overridden standard the accessors above use. With none of
    // the three on (the default), this collapses back to exactly that one
    // standard, so airQualityDisplays() is a superset of airQualityDisplay()
    // rather than a separate concept.
    function airQualityMultiMode() {
        return (Plasmoid.configuration.aqiShowUs === true) || (Plasmoid.configuration.aqiShowEu === true) || (Plasmoid.configuration.aqiShowCa === true);
    }
    function airQualityActiveStandards() {
        if (!airQualityMultiMode())
            return [airQualityStandard()];
        var list = [];
        if (Plasmoid.configuration.aqiShowUs === true)
            list.push("us");
        if (Plasmoid.configuration.aqiShowEu === true)
            list.push("eu");
        if (Plasmoid.configuration.aqiShowCa === true)
            list.push("ca");
        return list;
    }
    function pirateWeatherStandards() {
        if (airQualityMultiMode())
            return airQualityActiveStandards();
        return [AQI.pirateWeatherAqiUnits(Plasmoid.configuration.countryCode, Plasmoid.configuration.aqiStandard || "auto")];
    }
    function airQualityDisplays() {
        if (!aqiData)
            return [];
        if (aqiData.pirateWeatherAqiUnits) {
            var indexes = aqiData.pirateWeatherAqiByStandard || {};
            return pirateWeatherStandards().map(function (standard) {
                var value = indexes[standard];
                if (value === undefined && aqiData.pirateWeatherAqiUnits === standard)
                    value = aqiData.pirateWeatherAqi;
                return AQI.pirateWeatherDisplay(standard, value);
            }).filter(function (display) {
                return !isNaN(display.value);
            });
        }
        var d = aqiData;
        return airQualityActiveStandards().map(function (std) {
            return AQI.standardDisplay(std, d.europeanAqi, d.usAqi, d.aqhi);
        });
    }
    function aqiPm10() {
        return aqiData ? aqiData.pm10 : NaN;
    }
    function aqiPm2_5() {
        return aqiData ? aqiData.pm2_5 : NaN;
    }
    function aqiCo() {
        return aqiData ? aqiData.co : NaN;
    }
    function aqiNo2() {
        return aqiData ? aqiData.no2 : NaN;
    }
    function aqiSo2() {
        return aqiData ? aqiData.so2 : NaN;
    }
    function aqiO3() {
        return aqiData ? aqiData.o3 : NaN;
    }
    property var weatherAlerts: []         // [{headline, severity, description}]
    // Per-alert notification state, keyed by alert fingerprint (identity -
    // not location), so dismiss/postpone survive switching locations:
    //   fingerprint -> { dismissed: bool, nextDueMs: number, expiresMs: number }
    // Persisted to Plasmoid.configuration.alertNotificationState.
    property var _alertNotificationState: ({})
    // The fingerprint of the alert currently shown in weatherAlertNotification -
    // lets the Dismiss/Postpone actions know which entry to update.
    property string _activeAlertNotificationFingerprint: ""
    property var _notificationSentKeys: ({})
    // Keys older than this are pruned when persisting, so the stored map can't
    // grow without bound (e.g. time-based rain keys). 3 days covers "today" +
    // a buffer across DST / timezone shifts.
    readonly property int _notificationSentKeyMaxAgeMs: 3 * 24 * 60 * 60 * 1000
    property var _notificationHourlyWindow: []
    property int _notificationHourlyReqId: 0
    property real _notificationHourlyLastFetchMs: 0
    // Which provider the notification rain window was last fetched from, and whether the refresh
    // that is running now was asked for by the person (Refresh button / menu). They decide whether
    // a finished refresh has to re-fetch the window at once or can leave it to its own schedule.
    property string _notificationHourlyProvUsed: ""
    property bool _manualRefreshPending: false
    function _effectiveHourlyProvider() {
        var p = Plasmoid.configuration.weatherProvider || "adaptive";
        return p === "adaptive" ? (weatherService._updateProvider || "openMeteo") : p;
    }
    property var pollenDataStaged: []
    property var pollenData: []             // [{key, value}] UPI 0-12 per pollen type - set via _applyPollenData
    function _applyPollenData() {
        pollenData = pollenDataStaged;
        Dbg.mark("Air quality", "pollen data applied", (pollenDataStaged ? pollenDataStaged.length : 0) + " pollen type(s)");
    }
    onPollenDataStagedChanged: Qt.callLater(_applyPollenData)
    property var spaceWeather: null         // NOAA SWPC data object
    property var spaceWeatherDailyForecast: ({}) // dateStr -> {kp, gScale}, ~3 days ahead
    property var spaceWeatherForecastPeriods: [] // sorted [{startMs, kp, gScale}], 3-hour UTC periods
    property string moonriseTimeText: "--"
    property string moonsetTimeText: "--"
    property var hourlyData: []
    property int panelScrollIndex: 0
    property string updateText: ""
    // Set/cleared directly by providers/aemet.js on every AEMET request
    // (service.weatherRoot.aemetRateLimited = true/false) and read by
    // ForecastView.qml to show a "rate limited, retrying" message instead of
    // the generic "Loading hourly data..." placeholder. Was never declared
    // here, so every assignment from aemet.js was a silent no-op (QML logs
    // "Cannot assign to non-existent property" but does not throw or halt
    // execution) - the indicator just never lit up. Harmless to the actual
    // data fetch itself, but the indicator was dead code until this line.
    property bool aemetRateLimited: false

    // Parsed activeLocation - staged so the _locName/_locLat/_locLon/hasSelectedTown
    // cascade fires in the next event loop tick (Qt.callLater) rather than synchronously
    // inside the Plasmoid.configuration write, preventing UI hangs on location switch.
    property var activeLocStaged: ({})
    // Individual typed fields - QML detects per-field changes precisely,
    // avoiding the full var-object dirty cascade.
    property string _activeLocName: ""
    property real _activeLocLat: 0
    property real _activeLocLon: 0
    property string _activeLocTz: ""
    property string _activeLocCC: ""
    property real _activeLocAlt: 0

    function _applyActiveLoc() {
        if (_batchingLocation)
            return;
        var o = activeLocStaged;
        if (!o)
            return;
        _activeLocName = o.name || "";
        _activeLocLat = o.lat || 0;
        _activeLocLon = o.lon || 0;
        _activeLocTz = o.timezone || "";
        _activeLocCC = o.countryCode || "";
        _activeLocAlt = o.altitude !== undefined ? o.altitude : 0;
        // No refreshDebounce here - activeLocation (the source for
        // WeatherService._activeLoc) hasn't been written yet at this point.
        // The actual refresh is triggered by:
        //  • Popup path:    _applyPendingLocFields() writes activeLocation
        //                   first, then calls refreshDebounce.restart()
        //  • KCM Apply:     save() writes activeLocation first, then
        //                   KCM syncs individual props → onLatitudeChanged
        //                   → refreshDebounce.restart()
    }

    // Prefer Plasmoid.configuration (reliably updated by both popup _applyPendingLocFields
    // and KCM Apply via cfg_* sync) over the in-memory _activeLoc* snapshots which can
    // lag when activeLocation JSON fails to propagate from the KCM context.
    function _locName() {
        return Plasmoid.configuration.locationName || _activeLocName || "";
    }
    function _locLat() {
        return Plasmoid.configuration.latitude !== 0 ? Plasmoid.configuration.latitude : _activeLocLat;
    }
    function _locLon() {
        return Plasmoid.configuration.longitude !== 0 ? Plasmoid.configuration.longitude : _activeLocLon;
    }

    // Imperative rather than reactive - only notifies subscribers when the
    // boolean value actually flips. A reactive binding re-notifies on every
    // _activeLocName change (even true→true), which triggers FullView Layout
    // resize cascades costing ~70ms on every location switch.
    property bool hasSelectedTown: false
    function _updateHasSelectedTown() {
        var name = Plasmoid.configuration.locationName || _activeLocName || "";
        var next;
        if (name.trim().length > 0) {
            next = true;
        } else if (Plasmoid.configuration.autoDetectLocation) {
            var lat = Plasmoid.configuration.latitude !== 0 ? Plasmoid.configuration.latitude : _activeLocLat;
            var lon = Plasmoid.configuration.longitude !== 0 ? Plasmoid.configuration.longitude : _activeLocLon;
            next = (lat !== 0.0 || lon !== 0.0);
        } else {
            next = false;
        }
        if (hasSelectedTown !== next)
            hasSelectedTown = next;
    }
    on_ActiveLocNameChanged: _updateHasSelectedTown()
    on_ActiveLocLatChanged: _updateHasSelectedTown()
    on_ActiveLocLonChanged: _updateHasSelectedTown()
    onActiveLocStagedChanged: Qt.callLater(_applyActiveLoc)

    // ══════════════════════════════════════════════════════════════════════
    // Representations
    // ══════════════════════════════════════════════════════════════════════

    // toolTipMainText: {
    //     if (!hasSelectedTown) return i18n("No location set");
    //     return Plasmoid.configuration.locationName || i18n("Weather");
    // }
    // toolTipSubText: {
    //     if (!hasSelectedTown || isNaN(temperatureC)) return "";
    //     var parts = [];
    //     parts.push(tempValue(temperatureC));
    //     if (weatherCode >= 0)
    //         parts.push(weatherCodeToText(weatherCode, isNightTime()));
    //     if (!isNaN(humidityPercent))
    //         parts.push(i18n("Humidity") + ": " + Math.round(humidityPercent) + "%");
    //     if (!isNaN(windKmh))
    //         parts.push(i18n("Wind") + ": " + windValue(windKmh));
    //     return parts.join(" | ");
    // }
    // toolTipTextFormat: Text.PlainText

    toolTipMainText: ""  // suppress Plasma's built-in metadata tooltip
    toolTipSubText: ""

    // ── Separate Component declarations for panel vs tray ────────────────
    property Component cr: CompactView {
        weatherRoot: root
    }
    property Component crInTray: CompactRepresentationInTray {}

    compactRepresentation: inTray ? crInTray : cr

    fullRepresentation: FullView {
        weatherRoot: root
        inSystemTray: root.inTray
        // ── Popup size ───────────────────────────────────────────────────
        // In the system tray use preferred sizes only (no large minimums)
        // so Plasma can actually show the popup in the constrained tray area.
        // In the panel, enforce minimums as configured.
        //
        // This is the SINGLE SOURCE OF TRUTH for Layout.minimumWidth/Height.
        // FullView.qml deliberately does not set these itself - keep it that
        // way, or its internal binding will silently shadow whichever of the
        // two happens to apply last.

        Layout.minimumWidth: {
            if (root.inTray)
                return 0;
            if (!root.hasSelectedTown)
                return 280;
            var isSimple = (Plasmoid.configuration.widgetLayoutMode || "advanced") === "simple";
            if ((Plasmoid.configuration.widgetMinWidthMode || "auto") === "manual")
                return Math.max(200, Plasmoid.configuration.widgetMinWidth || (isSimple ? 765 : 800));
            return isSimple ? 765 : 800;
        }
        Layout.minimumHeight: {
            if (root.inTray)
                return 0;
            if (!root.hasSelectedTown)
                return 220;
            var isSimple = (Plasmoid.configuration.widgetLayoutMode || "advanced") === "simple";
            if ((Plasmoid.configuration.widgetMinHeightMode || "auto") === "manual")
                return Math.max(200, Plasmoid.configuration.widgetMinHeight || (isSimple ? 550 : 750));
            return isSimple ? 550 : 750;
        }
    }

    // ══════════════════════════════════════════════════════════════════════
    // Contextual actions - shown in Plasma's system-tray popup header bar
    // (HighPriority → toolbar button next to pin & configure)
    // ══════════════════════════════════════════════════════════════════════

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Detect / change location")
            icon.name: "find-location-symbolic"
            priority: PlasmaCore.Action.HighPriority
            onTriggered: openLocationSettings()
        },
        PlasmaCore.Action {
            text: i18n("Refresh")
            icon.name: "view-refresh-symbolic"
            priority: PlasmaCore.Action.HighPriority
            enabled: !root.loading
            onTriggered: refreshWeather(true)
        },
        PlasmaCore.Action {
            text: root._isSimpleMode ? i18n("Switch to advanced view") : i18n("Switch to simple view")
            icon.name: root._isSimpleMode ? "view-list-details-symbolic" : "view-list-icons-symbolic"
            priority: PlasmaCore.Action.HighPriority
            visible: Plasmoid.configuration.headerShowLayoutButton !== false
            onTriggered: {
                // Through the popup when it exists, so each mode keeps its popup size.
                if (root.fullRepresentationItem && root.fullRepresentationItem.switchLayoutMode)
                    root.fullRepresentationItem.switchLayoutMode();
                else
                    Plasmoid.configuration.widgetLayoutMode = root._isSimpleMode ? "advanced" : "simple";
            }
        }
    ]

    // ══════════════════════════════════════════════════════════════════════
    // Service - all API calls delegated to WeatherService
    // ══════════════════════════════════════════════════════════════════════

    WeatherService {
        id: weatherService
        weatherRoot: root
    }

    // Each notification category gets its own Notification instance.
    // QML's Notification.sendEvent() updates the *same* underlying
    // notification (by id) on repeat calls rather than creating a new one -
    // sharing one instance across categories meant that when several were
    // due in the same evaluator tick, each sendEvent() silently replaced the
    // previous category's still-in-flight notification, so only the last
    // one evaluated (space weather) ever appeared on screen.
    Notification {
        id: todayNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: tomorrowNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: rainNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: uvNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: spaceWeatherNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }

    // Dedicated notification for weather alerts. When repeat is enabled it stays
    // open (no auto-timeout) and offers Dismiss / Postpone actions. When repeat is
    // disabled it is shown once as a normal auto-closing notification with no actions.
    Notification {
        id: weatherAlertNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: root._alertNotificationRepeatEnabled() ? (Notification.Persistent | Notification.SkipGrouping | Notification.DefaultEvent) : (Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent)

        actions: root._alertNotificationRepeatEnabled() ? [dismissAlertAction, postponeAlertAction] : []

        // Stop the alert sound whenever this notification goes away, no
        // matter how: Dismiss, Postpone, the notification's own close (×)
        // button, or - when repeat is disabled - CloseOnTimeout. Without
        // this, a long custom sound file (a multi-minute song, say) just
        // keeps playing after the notification itself is gone, since
        // nothing was ever telling the alert sound player to stop.
        onClosed: alertSoundLoader.stop()
    }

    // One-time, non-critical heads-up for an alert that hasn't started yet.
    // Separate instance from weatherAlertNotification (see comment above) so
    // it can't clobber, or be clobbered by, an in-flight active-alert
    // notification due in the same evaluator tick. Always auto-closing with
    // no actions - there is nothing to dismiss/postpone before it's active.
    Notification {
        id: upcomingAlertNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }

    // Plays the (optional, per-severity) alert sound. A dedicated player
    // rather than relying on the desktop notification's own sound handling -
    // componentName is deliberately the generic "plasma_workspace" above (see
    // the comment further up), which has no per-severity concept, so a custom
    // sound choice has to be played by the applet itself.
    //
    // MediaPlayer, not SoundEffect: QSoundEffect only decodes uncompressed
    // WAV/PCM on Linux - mp3/ogg/etc. silently fail to play regardless of
    // which Qt Multimedia backend is installed (this is a hard limitation of
    // QSoundEffect itself, not a missing-codec/missing-package issue). Since
    // users can pick literally any audio file in the config UI, MediaPlayer
    // is the type that actually honours that - it decodes whatever the
    // installed FFmpeg/GStreamer backend supports, which in practice is
    // everything. `source` is set right before each play() call in
    // _playAlertSound() rather than bound, since the user can change the
    // sound file at any time in the config UI.
    //
    // Alert sounds are played by components/AlertSoundPlayer.qml, which hands
    // the file to an external player (pw-play/paplay) instead of using
    // QtMultimedia, so no multimedia backend is ever initialised inside
    // plasmashell. Loaded on first use.
    Loader {
        id: alertSoundLoader
        visible: false
        active: false
        asynchronous: false
        source: Qt.resolvedUrl("components/AlertSoundPlayer.qml")

        function play(url) {
            active = true;          // synchronous load -> item is ready below
            if (item)
                item.playUrl(url);
        }
        function stop() {
            if (item)
                item.stop();
        }
    }

    Connections {
        target: alertSoundLoader.item
        function onFailed(message) {
            Dbg.warn("Alert sound", "alert sound failed to play:", message);
        }
    }

    NotificationAction {
        id: dismissAlertAction
        label: i18n("Dismiss")
        onActivated: root._dismissAlertNotification()
    }

    NotificationAction {
        id: postponeAlertAction
        // No fixed "%1 min" label: the actual postpone delay is computed
        // per-alert (halfway to its expiry, capped by the repeat-interval
        // setting), so a static minute count here would often be wrong.
        label: i18n("Postpone")
        onActivated: root._postponeAlertNotification()
    }

    // ══════════════════════════════════════════════════════════════════════
    // Auto-detect location - 3-tier fallback
    //
    // Tier 1: GeoClue2 explicitly (PositionSource name: "geoclue2")
    // Tier 2: Any available Qt Positioning plugin (PositionSource, no name)
    // Tier 3: IP-based geolocation (ipwho.is, HTTPS)
    //
    // Active whenever the user has chosen "Automatically detect location".
    // On every position update it:
    //   1. Writes lat/lon/alt directly to Plasmoid.configuration so the
    //      weather fetch and the config dialog both see the fresh values.
    //   2. Triggers a weather refresh (via onLatitudeChanged / onLongitudeChanged).
    //   3. Calls _autoReverseGeocode to update the city name - but ONLY when
    //      a name is already stored. First-time naming (empty locationName) is
    //      handled exclusively by configLocation.qml's confirm dialog so the
    //      user can review the detected place before it is saved.
    // ══════════════════════════════════════════════════════════════════════

    // Which tier is currently active: 0 = idle, 1 = geoclue2, 2 = generic, 3 = IP
    property int _locationTier: 0

    /** Joins "City, Region, Country", skipping empty parts and parts that
     *  repeat an earlier one (e.g. city-states where city == region). */
    function _ipLocationName(city, region, country) {
        var parts = [];
        [city, region, country].forEach(function (p) {
            p = (p || "").trim();
            if (p.length > 0 && parts.every(function (x) {
                return x.toLowerCase() !== p.toLowerCase();
            }))
                parts.push(p);
        });
        return parts.join(", ");
    }

    // ipInfo (optional, IP-based tier only): { name, countryCode } taken from
    // the IP geolocation response. When it carries a name, that name is used
    // directly and the Nominatim reverse geocode is skipped.
    function _applyAutoPosition(lat, lon, alt, ipInfo) {
        // Deactivate sources after a successful fix to avoid duplicate callbacks
        geoclue2Source.active = false;
        genericPositionSource.active = false;
        Plasmoid.configuration.latitude = lat;
        Plasmoid.configuration.longitude = lon;
        if (!isNaN(alt) && alt > 0)
            Plasmoid.configuration.altitude = Math.round(alt);
        if (ipInfo && ipInfo.name && ipInfo.name.length > 0) {
            Plasmoid.configuration.locationName = ipInfo.name;
            if (ipInfo.countryCode && ipInfo.countryCode.length > 0)
                Plasmoid.configuration.countryCode = ipInfo.countryCode.toUpperCase();
            return;
        }
        // Always reverse-geocode: on first run locationName is empty and
        // would never get populated if we skipped it.
        _autoReverseGeocode(lat, lon);
    }

    function _startAutoDetect() {
        if (!Plasmoid.configuration.autoDetectLocation)
            return;
        _locationTier = 1;
        geoclue2Source.active = true;
        geoclue2Source.update();
        // Timeout: if GeoClue2 doesn't respond within 8 s, escalate
        _geoclue2Timer.restart();
    }

    function _escalateToGenericSource() {
        geoclue2Source.active = false;
        _locationTier = 2;
        genericPositionSource.active = true;
        genericPositionSource.update();
        _genericSourceTimer.restart();
    }

    function _escalateToIpGeo() {
        genericPositionSource.active = false;
        _locationTier = 3;
        _ipGeolocate();
    }

    Timer {
        id: _geoclue2Timer
        interval: 8000
        repeat: false
        onTriggered: {
            if (_locationTier === 1) {
                Dbg.log("Location", "GeoClue2 timed out, trying generic PositionSource…");
                _escalateToGenericSource();
            }
        }
    }
    Timer {
        id: _genericSourceTimer
        interval: 8000
        repeat: false
        onTriggered: {
            if (_locationTier === 2) {
                Dbg.log("Location", "Generic PositionSource timed out, trying IP geolocation…");
                _escalateToIpGeo();
            }
        }
    }
    Timer {
        id: _ipGeoTimer
        interval: 10000
        repeat: false
        property var _activeReq: null
        onTriggered: {
            if (_locationTier === 3 && _activeReq) {
                Dbg.warn("Location", "Tier 3 IP geolocation timed out");
                _activeReq.abort();
                _activeReq = null;
                _locationTier = 0;
            }
        }
    }
    Timer {
        id: _autoDetectRepeatTimer
        interval: 300000   // re-check every 5 minutes
        repeat: true
        running: Plasmoid.configuration.autoDetectLocation
        onTriggered: _startAutoDetect()
    }

    // Tier 1 - GeoClue2 explicitly
    PositionSource {
        id: geoclue2Source
        name: "geoclue2"
        active: false
        updateInterval: 300000

        onPositionChanged: {
            var c = position.coordinate;
            if (!c || !c.isValid)
                return;
            _geoclue2Timer.stop();
            _locationTier = 0;
            Dbg.log("Location", "Tier 1 (GeoClue2): position acquired");
            _applyAutoPosition(c.latitude, c.longitude, c.altitude);
        }
        onSourceErrorChanged: {
            if (sourceError !== PositionSource.NoError && _locationTier === 1) {
                Dbg.log("Location", "Tier 1 (GeoClue2) error:", sourceError, "- escalating");
                _geoclue2Timer.stop();
                _escalateToGenericSource();
            }
        }
    }

    // Tier 2 - any available Qt Positioning plugin
    PositionSource {
        id: genericPositionSource
        active: false
        updateInterval: 300000

        onPositionChanged: {
            var c = position.coordinate;
            if (!c || !c.isValid)
                return;
            _genericSourceTimer.stop();
            _locationTier = 0;
            Dbg.log("Location", "Tier 2 (generic PositionSource): position acquired");
            _applyAutoPosition(c.latitude, c.longitude, c.altitude);
        }
        onSourceErrorChanged: {
            if (sourceError !== PositionSource.NoError && _locationTier === 2) {
                Dbg.log("Location", "Tier 2 (generic) error:", sourceError, "- escalating to IP");
                _genericSourceTimer.stop();
                _escalateToIpGeo();
            }
        }
    }

    // Tier 3 - IP-based geolocation. HTTPS only: the free ip-api.com endpoint is
    // plain HTTP, so it is not used (anyone on the network could read or forge it).
    function _ipGeolocate() {
        Dbg.log("Location", "Tier 3: trying ipwho.is…");
        var req = Dbg.xhr("Location", "IP geolocation: ipwho.is");
        _ipGeoTimer._activeReq = req;
        _ipGeoTimer.restart();
        req.open("GET", "https://ipwho.is/");
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            _ipGeoTimer.stop();
            _ipGeoTimer._activeReq = null;
            if (req.status === 200) {
                try {
                    var data = JSON.parse(req.responseText);
                    var lat = parseFloat(data.latitude);
                    var lon = parseFloat(data.longitude);
                    if (data.success === true && !isNaN(lat) && !isNaN(lon)) {
                        _locationTier = 0;
                        Dbg.log("Location", "Tier 3 (ipwho.is): position acquired");
                        _applyAutoPosition(lat, lon, NaN, {
                            name: _ipLocationName(data.city, data.region, data.country),
                            countryCode: data.country_code || ""
                        });
                        return;
                    }
                } catch (e) {
                    Dbg.warn("Location", "ipwho.is parse error:", e);
                }
            }
            _locationTier = 0;
            Dbg.warn("Location", "All 3 tiers failed - no position available");
        };
        req.send();
    }

    /**
     * Reverse-geocodes lat/lon via Nominatim and writes the nearest city
     * name directly to Plasmoid.configuration.locationName.
     * Uses the system locale language with English fallback.
     * Falls back through: city → town → village → hamlet → suburb →
     *                     municipality → county → display_name.
     */
    function _autoReverseGeocode(lat, lon) {
        var req = Dbg.xhr("Location", "reverse geocode (Nominatim)");
        var lang = Qt.locale().name.split("_")[0];
        var acceptLang = (lang.length > 0) ? lang + ",en;q=0.8" : "en";
        req.open("GET", "https://nominatim.openstreetmap.org/reverse" + "?format=jsonv2&zoom=10&addressdetails=1" + "&accept-language=" + acceptLang + "&lat=" + lat + "&lon=" + lon);
        req.setRequestHeader("User-Agent", "AdvancedWeatherWidget/1.0 (KDE Plasma plasmoid)");
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            if (req.status !== 200)
                return;
            try {
                var data = JSON.parse(req.responseText);
                if (!data)
                    return;
                var a = (data.address) ? data.address : {};
                var city = a.city || a.town || a.village || a.hamlet || a.suburb || a.municipality || a.county || "";
                var country = a.country || "";
                var name;
                if (city.length > 0 && country.length > 0)
                    name = city + ", " + country;
                else if (city.length > 0)
                    name = city;
                else if (country.length > 0)
                    name = country;
                else
                    name = data.display_name || "";
                if (name.length > 0)
                    Plasmoid.configuration.locationName = name;
                // Capture country code for MeteoAlarm alerts
                var cc = (a.country_code || "").toUpperCase();
                if (cc.length > 0)
                    Plasmoid.configuration.countryCode = cc;
            } catch (e) {
                Dbg.warn("Location", "reverse geocode parse error:", e);
            }
        };
        req.send();
    }

    /** Set to true around a batch location-config write to suppress intermediate debounce restarts. */
    property bool _batchingLocation: false

    /** Pending location for deferred individual-field sync. */
    property var _pendingLoc: null

    /** Sync individual config fields from the pending location - called deferred. */
    function _applyPendingLocFields() {
        var loc = _pendingLoc;
        if (!loc)
            return;
        _pendingLoc = null;
        _batchingLocation = true;
        Plasmoid.configuration.autoDetectLocation = false;
        Plasmoid.configuration.activeLocation = JSON.stringify({
            name: loc.name || "",
            lat: loc.lat || 0,
            lon: loc.lon || 0,
            altitude: loc.altitude !== undefined ? loc.altitude : 0,
            timezone: loc.timezone || "",
            countryCode: loc.countryCode || ""
        });
        Plasmoid.configuration.locationName = loc.name || "";
        Plasmoid.configuration.latitude = loc.lat || 0;
        Plasmoid.configuration.longitude = loc.lon || 0;
        if (loc.altitude !== undefined)
            Plasmoid.configuration.altitude = loc.altitude;
        if (loc.timezone)
            Plasmoid.configuration.timezone = loc.timezone;
        if (loc.countryCode)
            Plasmoid.configuration.countryCode = loc.countryCode;
        _batchingLocation = false;
        _pendingFullRefresh = true;
        refreshDebounce.restart();
    }

    /** Write all location fields as a single JSON config entry - one signal, one binding cascade. */
    function applyLocation(loc) {
        // Stage both the in-memory update and the KConfig persist - both deferred
        // so the click handler returns in <1ms and the popup closes without a hang.
        activeLocStaged = {
            name: loc.name || "",
            lat: loc.lat || 0,
            lon: loc.lon || 0,
            altitude: loc.altitude !== undefined ? loc.altitude : 0,
            timezone: loc.timezone || "",
            countryCode: loc.countryCode || ""
        };
        // _applyActiveLoc fires via onActiveLocStagedChanged → Qt.callLater
        // KConfig persist fires 800ms later via _locPersistTimer
        _pendingLoc = loc;
        _locPersistTimer.restart();
    }

    /** Refresh current weather + forecast (called by button, timers, config changes).
     *  force=true (manual refresh button) also bypasses the space weather throttle. */
    function refreshWeather(force) {
        Dbg.log("Refresh", "refreshWeather(" + (force === true ? "force" : "") + ") called");
        refreshDebounce.stop();
        _pendingFullRefresh = false;
        _pendingAqiOnlyRefresh = false;
        if (force === true)
            _manualRefreshPending = true;
        weatherService.refreshNow(force === true);
    }

    // ── All forecast days in one request (Open-Meteo) ───────────────────────────────────────
    // Open-Meteo answers the hours of the whole forecast in a single small reply, so instead of one
    // request per day the widget asks once and keeps every day in the hourly cache. Requests that
    // arrive while it is in flight (the Forecast tab, expand-all, the notification check) wait for it.
    property var _hourlyBulkWaiters: null
    property int _hourlyBulkToken: 0
    // Open-Meteo is asked for an explicit range, so a day missing from its answer can still be tried on its
    // own. The other providers answer with whatever window they have: a day missing from it is simply not
    // forecast hourly, and asking again would send the same request for nothing.
    function _hourlyBulkIsAuthoritative() {
        return _effectiveHourlyProvider() !== "openMeteo";
    }
    // A provider that never answers (a request that was dropped) must not leave later callers waiting forever
    Timer {
        id: _hourlyBulkWatchdog
        interval: 30000
        repeat: false
        onTriggered: {
            if (!root._hourlyBulkWaiters)
                return;
            Dbg.warn("Hourly", "the all-days hourly request got no answer in 30 s → giving up on it");
            root._hourlyBulkToken++;
            var w = root._hourlyBulkWaiters;
            root._hourlyBulkWaiters = null;
            w.forEach(function (f) {
                f(null);
            });
        }
    }
    // { first, last } = today .. the last forecast day (as many days as the daily forecast asks for,
    // at most 16 - Open-Meteo's limit); null when this provider cannot do it. Every provider's hourly
    // answer holds several days, so all of them share this one request (see Providers.hasHourlyAll). It does not wait for
    // the daily data, so it can run at startup, right after the saved place is read.
    function _hourlyBulkRange() {
        if (!hasSelectedTown || !weatherService.canFetchHourlyAllDays())
            return null;
        var days = Math.max(1, Math.min(16, Plasmoid.configuration.forecastDays || 7));
        var d0 = new Date();
        var d1 = new Date(d0.getTime());
        d1.setDate(d1.getDate() + days - 1);
        return {
            first: Qt.formatDate(d0, "yyyy-MM-dd"),
            last: Qt.formatDate(d1, "yyyy-MM-dd")
        };
    }
    // callback(map) with { dateStr: [hours] }, or callback(null) when the request failed or this
    // provider cannot fetch all days at once.
    function _fetchHourlyBulk(callback) {
        var r = _hourlyBulkRange();
        if (!r) {
            callback(null);
            return;
        }
        if (_hourlyBulkWaiters) {
            Dbg.log("Hourly", "another hourly request joined the all-days request that is already in flight (" + (_hourlyBulkWaiters.length + 1) + " waiting)");
            _hourlyBulkWaiters.push(callback);
            return;
        }
        _hourlyBulkWaiters = [callback];
        var token = ++_hourlyBulkToken;
        _hourlyBulkWatchdog.restart();
        var placeKey = _cacheProviderKey() + "|" + _locLat() + "|" + _locLon();
        var t0 = Date.now();
        var handled = weatherService.fetchHourlyAllDays(r.first, r.last, function (map) {
            if (token !== _hourlyBulkToken)
                return; // already given up on (watchdog)
            _hourlyBulkWatchdog.stop();
            var waiters = _hourlyBulkWaiters || [];
            _hourlyBulkWaiters = null;
            var n = 0;
            var firstGot = "", lastGot = "";
            if (placeKey !== _cacheProviderKey() + "|" + _locLat() + "|" + _locLon()) {
                Dbg.log("Hourly", "hourly forecast of all days arrived after the place/provider changed → dropped");
                map = null;
            } else if (map) {
                Object.keys(map).forEach(function (ds) {
                    var a = map[ds];
                    if (a && a.length) {
                        _hourlyCachePut(ds, a, true);
                        rememberTodayHours(ds, a);
                        n++;
                        if (!firstGot || ds < firstGot)
                            firstGot = ds;
                        if (!lastGot || ds > lastGot)
                            lastGot = ds;
                    }
                });
                if (n > 0)
                    Dbg.mark("Hourly", "hourly forecast of all days received", n + " day(s) (" + firstGot + " … " + lastGot + ") in one request, " + (Date.now() - t0) + " ms");
                else
                    Dbg.warn("Hourly", "the one-request hourly forecast (" + r.first + " … " + r.last + ") failed or came back empty after " + (Date.now() - t0) + " ms");
            }
            waiters.forEach(function (w) {
                w(n > 0 ? map : null);
            });
        });
        if (!handled) {
            _hourlyBulkWatchdog.stop();
            var w0 = _hourlyBulkWaiters || [];
            _hourlyBulkWaiters = null;
            w0.forEach(function (w) {
                w(null);
            });
        }
    }

    /** Fetch hourly data for a specific date - called by FullView.
     *  reload=true (new weather data just arrived) always asks the provider; otherwise hours that
     *  were fetched in full a moment ago are reused. */
    function fetchHourlyForDate(dateStr, reload) {
        _hourlyReqDate = dateStr;
        // The same hours were fetched in full a moment ago (e.g. by the notification check after the
        // last refresh): show them and spare the provider a second identical request.
        var fresh = reload === true ? null : _hourlyCacheGetFresh(dateStr);
        if (fresh) {
            Dbg.log("Hourly", "hourly forecast for " + dateStr + " taken from the cache - fetched in full " + Math.round((Date.now() - fresh.ms) / 1000) + " s ago (fresh for " + Math.round(_hourlyFreshMs() / 1000) + " s), request skipped");
            _applyHourly(_withPastHours(dateStr, fresh.arr));
            return;
        }
        // Nothing on screen yet: show the saved hours of that day at once, the provider replaces
        // them when it answers. (Hours already on screen are kept while the new ones load.)
        if (!hourlyData || hourlyData.length === 0) {
            var cached = _hourlyCacheGet(dateStr);
            if (cached)
                _applyHourly(_withPastHours(dateStr, cached));
        }
        if (_hourlyBulkRange()) {
            // Open-Meteo: one request brings every forecast day, so the next days are instant too
            _fetchHourlyBulk(function (map) {
                if (_hourlyReqDate !== dateStr)
                    return;
                var arr = map ? map[dateStr] : null;
                if (arr && arr.length)
                    setHourlyResult(dateStr, arr);
                else if (_hourlyBulkIsAuthoritative()) {
                    // not in the provider's hourly window, or the request failed: no second identical request;
                    // saved hours of that day if there are any, otherwise an empty list
                    var kept = map ? null : _hourlyCacheGet(dateStr);
                    if (kept)
                        _applyHourly(_withPastHours(dateStr, kept));
                    else
                        setHourlyResult(dateStr, []);
                } else
                    weatherService.fetchHourlyForDate(dateStr); // failed, or not in the range: that day alone
            });
            return;
        }
        weatherService.fetchHourlyForDate(dateStr);
    }

    /** The providers hand their hourly answer for `dateStr` in here (instead of writing hourlyData
     *  themselves). An answer for a day that is no longer the requested one - the person already
     *  opened another day - is dropped, so it cannot replace the hours on screen or be saved
     *  under the wrong day. */
    function setHourlyResult(dateStr, arr) {
        if (_hourlyReqDate !== "" && dateStr !== _hourlyReqDate) {
            Dbg.log("Hourly", "hourly answer for " + dateStr + " ignored - " + _hourlyReqDate + " is the requested day now");
            return;
        }
        Dbg.mark("Hourly", "hourly forecast received for " + dateStr, (arr ? arr.length : 0) + " hour(s)");
        _hourlyCachePut(dateStr, arr, true);
        rememberTodayHours(dateStr, arr);
        hourlyData = _withPastHours(dateStr, arr);
    }

    /** Fetch hourly data without touching shared hourlyData - used by expand-all forecast.
     *  reuseFresh=true hands out hours that were fetched in full a moment ago instead of asking again. */
    function fetchHourlyForDateDirect(dateStr, callback, reuseFresh) {
        if (reuseFresh === true) {
            var fresh = _hourlyCacheGetFresh(dateStr);
            if (fresh) {
                Dbg.log("Hourly", "hourly forecast for " + dateStr + " taken from the cache (asked a second time, e.g. by the notification check or expand-all) - fetched in full " + Math.round((Date.now() - fresh.ms) / 1000) + " s ago, request skipped");
                callback(_withPastHours(dateStr, fresh.arr));
                return;
            }
        }
        if (_hourlyBulkRange()) {
            _fetchHourlyBulk(function (map) {
                var arr = map ? map[dateStr] : null;
                if (arr && arr.length)
                    callback(_withPastHours(dateStr, arr));
                else if (map && !_hourlyBulkIsAuthoritative())
                    _fetchHourlyDay(dateStr, callback);
                else
                // answered, but this day is not in the range
                {
                    var cached = _hourlyCacheGet(dateStr);
                    callback(cached ? _withPastHours(dateStr, cached) : []);
                }
            });
            return;
        }
        _fetchHourlyDay(dateStr, callback);
    }
    // One day on its own, through the provider's parallel-safe path
    function _fetchHourlyDay(dateStr, callback) {
        weatherService.fetchHourlyForDateDirect(dateStr, function (arr, full) {
            if (arr && arr.length) {
                _hourlyCachePut(dateStr, arr, full === true);
                rememberTodayHours(dateStr, arr);
                callback(_withPastHours(dateStr, arr));
            } else {
                // failed (or nothing for that day): fall back on the saved hours
                var cached = _hourlyCacheGet(dateStr);
                callback(cached ? _withPastHours(dateStr, cached) : (arr || []));
            }
        });
    }

    // ══════════════════════════════════════════════════════════════════════
    // Value formatters - delegate pure math to weather.js, inject config here
    // ══════════════════════════════════════════════════════════════════════

    // ── Global date / time format ────────────────────────────────────────────
    // Settings → Misc → Date and Time. Every date or time the widget shows (panel,
    // tooltip, header, Details, Forecast, History, Simple view, alerts) goes
    // through the helpers below, so one setting changes them all. The old
    // header-only keys are the fallback until the new setting has been chosen.
    readonly property string dateFormatSetting: Plasmoid.configuration.displayDateFormat || Plasmoid.configuration.headerDateFormat || "locale-long"
    readonly property string timeFormatSetting: Plasmoid.configuration.displayTimeFormat || Plasmoid.configuration.headerTimeFormat || "locale"

    /** True when the chosen time format shows a 24-hour clock. */
    readonly property bool timeIs24h: {
        var f = timeFormatSetting === "locale" ? Qt.locale().timeFormat(Locale.ShortFormat) : timeFormatSetting;
        f = f.replace(/'[^']*'/g, "");
        return f.indexOf("H") !== -1 || f.indexOf("k") !== -1;
    }

    /** Date part of a Date. compact = tight place: long region format becomes short. */
    function formatDateObj(d, compact) {
        if (!(d instanceof Date) || isNaN(d.getTime()))
            return "";
        var fmt = dateFormatSetting;
        if (fmt === "locale-long")
            return d.toLocaleDateString(Qt.locale(), compact === true ? Locale.ShortFormat : Locale.LongFormat);
        if (fmt === "locale-short")
            return d.toLocaleDateString(Qt.locale(), Locale.ShortFormat);
        return Qt.formatDate(d, fmt);
    }
    /** Time part of a Date ("locale" = the system's short time format). */
    function formatTimeObj(d) {
        if (!(d instanceof Date) || isNaN(d.getTime()))
            return "";
        var fmt = timeFormatSetting;
        return Qt.formatTime(d, fmt === "locale" ? Qt.locale().timeFormat(Locale.ShortFormat) : fmt);
    }
    /** "<date>  <time>" of a Date. */
    function formatDateTimeObj(d, compact) {
        var ds = formatDateObj(d, compact);
        var ts = formatTimeObj(d);
        return ds + ((ds.length > 0 && ts.length > 0) ? "  " : "") + ts;
    }
    /** "<date>  <time>" of right now (the Date / Time item and the header clock). */
    function formatDateTimeNow(compact) {
        return formatDateTimeObj(new Date(), compact);
    }
    /** Date of a "yyyy-MM-dd" string, as a local date (empty text when it is not a date). */
    function formatIsoDate(iso, compact) {
        var p = (typeof iso === "string" ? iso.substring(0, 10) : "").split("-");
        if (p.length !== 3)
            return "";
        var d = new Date(parseInt(p[0], 10), parseInt(p[1], 10) - 1, parseInt(p[2], 10));
        return formatDateObj(d, compact);
    }
    /** True when the chosen date format already contains the weekday name. */
    function dateHasWeekday(compact) {
        var fmt = dateFormatSetting;
        if (fmt === "locale-long")
            return compact !== true;
        if (fmt === "locale-short")
            return false;
        return /ddd/.test(fmt.replace(/'[^']*'/g, ""));
    }

    /** The chosen formats as Qt patterns plus the locale's day / month names,
     *  as JSON. The radar map pages cannot read Qt formats, so they format their
     *  own timestamps from this (names and patterns still come from Qt). */
    function dateTimeSpecJson() {
        var loc = Qt.locale();
        var days = [], daysShort = [], months = [], monthsShort = [];
        for (var i = 0; i < 7; i++) {
            days.push(loc.dayName(i, Locale.LongFormat));
            daysShort.push(loc.dayName(i, Locale.ShortFormat));
        }
        for (var m = 0; m < 12; m++) {
            months.push(loc.monthName(m, Locale.LongFormat));
            monthsShort.push(loc.monthName(m, Locale.ShortFormat));
        }
        var df = dateFormatSetting;
        var tf = timeFormatSetting;
        return JSON.stringify({
            date: df === "locale-long" ? loc.dateFormat(Locale.LongFormat) : (df === "locale-short" ? loc.dateFormat(Locale.ShortFormat) : df),
            time: tf === "locale" ? loc.timeFormat(Locale.ShortFormat) : tf,
            days: days,
            daysShort: daysShort,
            months: months,
            monthsShort: monthsShort,
            am: loc.amText,
            pm: loc.pmText
        });
    }
    readonly property string dateTimeSpec: dateTimeSpecJson()

    // Kept for any caller still passing per-item formats: they are ignored now.
    function _formatItemDateTime(dateFmt, timeFmt) {
        return formatDateTimeNow(false);
    }

    // Returns the effective temperature unit, respecting "kde" locale mode.
    function _tempUnit() {
        if (Plasmoid.configuration.unitsMode === "kde")
            return Qt.locale().measurementSystem === 1 ? "F" : "C";
        return Plasmoid.configuration.temperatureUnit || "C";
    }
    function tempValue(celsius, context) {
        if (W.isNotSupported(celsius))
            return i18n("N/A");
        var unit = _tempUnit();
        var primary = W.formatTemp(celsius, unit, Plasmoid.configuration.roundValues, Plasmoid.configuration.showTempUnit);
        if (!Plasmoid.configuration.dualTempEnabled)
            return primary;
        var inCtx = (context === "panel" && Plasmoid.configuration.dualTempInPanel) || (context === "tooltip" && Plasmoid.configuration.dualTempInTooltip) || (context !== "panel" && context !== "tooltip" && Plasmoid.configuration.dualTempInWidget);
        if (!inCtx)
            return primary;
        var altUnit = (unit === "C") ? "F" : "C";
        var sep = Plasmoid.configuration.dualTempSeparator !== undefined ? Plasmoid.configuration.dualTempSeparator : " / ";
        var secondary = W.formatTemp(celsius, altUnit, Plasmoid.configuration.roundValues, Plasmoid.configuration.showTempUnit);
        return Plasmoid.configuration.dualTempSwapOrder ? secondary + sep + primary : primary + sep + secondary;
    }

    function _windUnit() {
        if (Plasmoid.configuration.unitsMode === "kde")
            return Qt.locale().measurementSystem === 1 ? "mph" : "kmh";
        return Plasmoid.configuration.windSpeedUnit || "kmh";
    }
    function windValue(kmh) {
        if (isNaN(kmh) || kmh === null || kmh === undefined)
            return "--";
        var unit = _windUnit();
        return W.formatWindValue(kmh, unit) + " " + i18n(W.windUnitLabel(unit));
    }

    function _pressureUnit() {
        if (Plasmoid.configuration.unitsMode === "kde")
            return Qt.locale().measurementSystem === 1 ? "inHg" : "hPa";
        return Plasmoid.configuration.pressureUnit || "hPa";
    }
    /** Formats a pressure given in hPa AT SEA LEVEL (current, forecast or history value) for display: as is,
     *  or - with the switch in the Pressure card on "Station" - scaled to the pressure at the location's altitude. */
    function pressureValue(hpa) {
        if (W.isNotSupported(hpa))
            return i18n("N/A");
        if (isNaN(hpa) || hpa === null || hpa === undefined)
            return "--";
        var unit = _pressureUnit();
        var shown = pressureStationMode ? hpa * pressureStationRatio : hpa;
        return W.formatPressureValue(shown, unit) + " " + i18n(W.pressureUnitLabel(unit));
    }

    function _isImperial() {
        if (Plasmoid.configuration.unitsMode === "kde")
            return Qt.locale().measurementSystem === 1;
        return (_tempUnit() === "F");
    }

    function precipValue(mmh) {
        if (W.isNotSupported(mmh))
            return i18n("N/A");
        if (isNaN(mmh))
            return "--";
        if (_isImperial())
            return (mmh / 25.4).toFixed(2) + " " + i18n("in/h");
        return mmh.toFixed(1) + " " + i18n("mm/h");
    }

    function precipSumText(mm) {
        if (W.isNotSupported(mm))
            return i18n("N/A");
        if (isNaN(mm))
            return "--";
        if (_isImperial())
            return (mm / 25.4).toFixed(2) + " " + i18n("in");
        return mm.toFixed(1) + " " + i18n("mm");
    }

    function visibilityValue(km) {
        if (W.isNotSupported(km))
            return i18n("N/A");
        if (isNaN(km))
            return "--";
        if (_isImperial())
            return (km * 0.621371).toFixed(1) + " " + i18n("mi");
        return km.toFixed(1) + " " + i18n("km");
    }

    /** {kp, gScale} for the given dateStr from the ~3-day NOAA Kp forecast, or null. */
    function kpForecastForDate(dateStr) {
        var m = spaceWeatherDailyForecast || {};
        return m[dateStr] || null;
    }

    /** {kp, gScale} for the 3-hour NOAA Kp forecast period covering the given
     *  local dateStr + "HH:MM" sample, or null when outside the forecast range. */
    function kpForecastForHour(dateStr, hhmm) {
        var arr = spaceWeatherForecastPeriods || [];
        var t = _hourSampleEpoch(dateStr, hhmm);
        if (isNaN(t))
            return null;
        for (var i = arr.length - 1; i >= 0; i--) {
            var p = arr[i];
            if (p.startMs <= t)
                return (t < p.startMs + 3 * 3600000) ? p : null;
        }
        return null;
    }

    function uvIndexText(uv) {
        if (W.isNotSupported(uv))
            return i18n("N/A");
        if (isNaN(uv))
            return "--";
        var v = Math.round(uv * 10) / 10;
        if (v <= 2)
            return v + " (" + i18n("Low") + ")";
        if (v <= 5)
            return v + " (" + i18n("Moderate") + ")";
        if (v <= 7)
            return v + " (" + i18n("High") + ")";
        if (v <= 10)
            return v + " (" + i18n("Very High") + ")";
        return v + " (" + i18n("Extreme") + ")";
    }

    function airQualityText() {
        var displays = airQualityDisplays();
        var parts = [];
        for (var i = 0; i < displays.length; i++) {
            var d = displays[i];
            if (isNaN(d.value))
                continue;
            var bandText = d.band ? (d.band.emoji + " " + i18n(d.band.label) + " \u00B7 ") : "";
            parts.push(bandText + i18n(d.standardLabel) + ": " + Math.round(d.value));
        }
        return parts.length > 0 ? parts.join("   |   ") : "--";
    }

    /**
     * Returns the dominant pollen display text for the panel / tooltip chip.
     * Format: "<PollenName>: <Label> (<value>)"
     */
    function pollenText() {
        if (!pollenData || pollenData.length === 0)
            return "--";
        var best = null;
        for (var i = 0; i < pollenData.length; i++) {
            var p = pollenData[i];
            if (isNaN(p.value) || p.value === null)
                continue;
            if (!best || p.value > best.value)
                best = p;
        }
        if (!best)
            return "--";
        var label = "";
        if (best.value < 2.5)
            label = i18n("Low");
        else if (best.value < 4.9)
            label = i18n("Moderate");
        else if (best.value < 7.3)
            label = i18n("High");
        else
            label = i18n("Very High");
        var name = "";
        switch (best.key) {
        case "alder":
            name = i18n("Alder");
            break;
        case "birch":
            name = i18n("Birch");
            break;
        case "grass":
            name = i18n("Grass");
            break;
        case "mugwort":
            name = i18n("Mugwort");
            break;
        case "olive":
            name = i18n("Olive");
            break;
        case "ragweed":
            name = i18n("Ragweed");
            break;
        default:
            name = best.key;
        }
        return name + ": " + label + " (" + best.value.toFixed(1) + ")";
    }

    /**
     * Returns the space weather display text for the panel / tooltip chip.
     * Collapsed: "Kp 3.3" - or "Kp 5.0 · G1" when storm active.
     */
    function spaceWeatherText() {
        var sw = spaceWeather;
        if (!sw || isNaN(sw.kp))
            return "--";
        return "Kp " + sw.kp.toFixed(1) + " · " + (sw.gScale || "G0");
    }

    function snowDepthText(cm) {
        if (W.isNotSupported(cm))
            return i18n("N/A");
        if (isNaN(cm))
            return "--";
        if (_isImperial())
            return (cm / 2.54).toFixed(1) + " " + i18n("in");
        return cm.toFixed(1) + " " + i18n("cm");
    }

    /** Returns a numeric priority for an alert color - higher = more severe. */
    function alertColorPriority(color) {
        var c = (color || "").toLowerCase();
        if (c === "red")
            return 3;
        if (c === "orange")
            return 2;
        if (c === "yellow")
            return 1;
        return 0;
    }

    /**
     * Returns the single highest-priority currently-active alert,
     * or the first alert if none are active yet.
     */
    function primaryAlert() {
        if (!weatherAlerts || weatherAlerts.length === 0)
            return null;
        var now = new Date();
        var best = null;
        for (var i = 0; i < weatherAlerts.length; i++) {
            var a = weatherAlerts[i];
            var onset = a.onset ? new Date(a.onset) : null;
            var expires = a.expires ? new Date(a.expires) : null;
            var active = (!onset || onset <= now) && (!expires || expires >= now);
            if (!active)
                continue;
            if (!best || alertColorPriority(a.color) > alertColorPriority(best.color))
                best = a;
        }
        return best || weatherAlerts[0];
    }

    function alertsText() {
        if (!weatherAlerts || weatherAlerts.length === 0)
            return i18n("None");
        var p = primaryAlert();
        return p ? (p.displayName || p.headline || i18n("1 Alert")) : i18n("None");
    }

    function alertTypeGlyph(typeNum) {
        switch (typeNum) {
        case 1:
            return "\uF050"; // wind
        case 2:
            return "\uF076"; // snow/ice
        case 3:
            return "\uF01E"; // thunderstorm
        case 4:
            return "\uF014"; // fog
        case 5:
            return "\uF072"; // high temperature
        case 6:
            return "\uF076"; // low temperature
        case 7:
            return "\uF0CD"; // coastal event
        case 8:
            return "\uF0C7"; // forest fire
        case 9:
            return "\uF076"; // avalanche
        case 10:
            return "\uF019"; // rain
        case 11:
            return "\uF04E"; // flooding
        case 12:
            return "\uF019"; // rain-flood
        default:
            return "\uF0CE"; // generic warning
        }
    }

    /** Canonical MeteoAlarm awareness types exposed in the config UI.
     *  rain-flood (12) is folded into rain (10); unknown (0) is not configurable. */
    function _alertTypeList() {
        return [
            {
                type: 1,
                name: i18n("Wind")
            },
            {
                type: 2,
                name: i18n("Snow/Ice")
            },
            {
                type: 3,
                name: i18n("Thunderstorm")
            },
            {
                type: 4,
                name: i18n("Fog")
            },
            {
                type: 5,
                name: i18n("High temperature")
            },
            {
                type: 6,
                name: i18n("Low temperature")
            },
            {
                type: 7,
                name: i18n("Coastal event")
            },
            {
                type: 8,
                name: i18n("Forest fire")
            },
            {
                type: 9,
                name: i18n("Avalanche")
            },
            {
                type: 10,
                name: i18n("Rain")
            },
            {
                type: 11,
                name: i18n("Flood")
            }
        ];
    }

    /** Normalizes an alert's awareness type to one of the configurable types
     *  (folds rain-flood 12 → rain 10; everything unknown → 10/rain is NOT assumed,
     *  unknown stays 0 and is treated as always-allowed with the global interval). */
    function _alertConfigType(awarenessType) {
        var t = parseInt(awarenessType, 10);
        if (isNaN(t))
            return 0;
        if (t === 12)
            return 10;   // rain-flood → rain
        return t;
    }

    /** Default repeat interval (minutes) for alert types that haven't set
     *  their own - there is no global "Repeat reminder every" setting anymore;
     *  each alert type carries its own interval. */
    readonly property int _defaultAlertRepeatMinutes: 30

    /** Parsed JSON map: awareness type → { enabled, minutes }. */
    property var _alertTypeSettings: ({})
    function _loadAlertTypeSettings() {
        try {
            var o = JSON.parse(Plasmoid.configuration.alertNotificationsTypeSettings || "{}");
            _alertTypeSettings = (o && typeof o === "object") ? o : ({});
        } catch (e) {
            _alertTypeSettings = ({});
        }
    }

    /** Whether the given alert's type is enabled for notifications.
     *  Unknown types (0) and types with no stored setting default to enabled. */
    function _alertTypeEnabled(awarenessType) {
        var t = _alertConfigType(awarenessType);
        if (t === 0)
            return true;
        var s = _alertTypeSettings[t];
        if (!s || s.enabled === undefined)
            return true;
        return s.enabled === true;
    }

    /** Per-type repeat interval in minutes, falling back to the default. */
    function _alertTypeRepeatMinutes(awarenessType) {
        var t = _alertConfigType(awarenessType);
        var s = (t !== 0) ? _alertTypeSettings[t] : null;
        var m = (s && s.minutes !== undefined) ? parseInt(s.minutes, 10) : NaN;
        if (isNaN(m))
            m = _defaultAlertRepeatMinutes;
        return Math.max(1, Math.min(720, m));
    }

    function _resetAlertNotificationState() {
        _alertNotificationState = ({});
        Plasmoid.configuration.alertNotificationState = "{}";
    }

    /** Marks a once-per-day key as already sent (without actually sending a
     *  notification) - used when a category is toggled back on, so it stays
     *  silent for today/now instead of immediately firing, and only resumes
     *  notifying from its next natural occurrence (e.g. tomorrow). */
    function _markNotificationSentKey(key) {
        _notificationSentKeys[key] = Date.now();
        _persistNotificationSentKeys();
    }

    // Rain notifications are keyed by a dynamically-computed upcoming event
    // timestamp (no stable per-day key to pre-mark), so re-arming uses a
    // one-shot suppression flag instead: skip exactly the first evaluation
    // right after enabling, then resume normal firing.
    property bool _suppressRainNotificationOnce: false
    property bool _suppressSnowNotificationOnce: false

    function _notificationTimeToMinutes(raw, fallback) {
        var s = (raw || "").trim();
        var m = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(s);
        if (!m)
            return fallback;
        return parseInt(m[1], 10) * 60 + parseInt(m[2], 10);
    }

    function _notificationTypeEnabled(type) {
        switch (type) {
        case "alerts":
            return Plasmoid.configuration.alertNotificationsEnabled === true;
        case "today":
            return Plasmoid.configuration.notificationTodayEnabled === true;
        case "tomorrow":
            return Plasmoid.configuration.notificationTomorrowEnabled === true;
        case "rain":
            return Plasmoid.configuration.notificationRainEnabled === true;
        case "snow":
            return Plasmoid.configuration.notificationSnowEnabled === true;
        case "uv":
            return Plasmoid.configuration.notificationUvEnabled === true;
        case "space":
            return Plasmoid.configuration.notificationSpaceWeatherEnabled === true;
        default:
            return false;
        }
    }

    /** Allows a once-per-day notification any time at/after timeStr (and before midnight).
     *  The actual once-per-day limit is enforced by _sendNotificationOnce's per-day key,
     *  so a missed evaluator tick around the scheduled time (e.g. plasmashell restart,
     *  suspend) doesn't skip the notification entirely for that day. */
    function _dailyTimeAllows(timeStr, now) {
        var t = _notificationTimeToMinutes(timeStr, 8 * 60);
        var nowM = now.getHours() * 60 + now.getMinutes();
        return nowM >= t;
    }

    /** True when the alert is a routine/exercise/test message rather than a
     *  genuine warning. Structured provider fields are checked first (CAP
     *  `status`/`msgType`/`scope`, event codes such as the US EAS tests RWT/RMT/
     *  NPT/DMO/ADR, MeteoAlarm-style flags); the title is only a last-resort
     *  fallback for providers that don't pass those fields through. */
    function _isTestAlert(a) {
        if (!a)
            return false;
        function norm(v) {
            return (v === undefined || v === null) ? "" : String(v).trim().toLowerCase();
        }

        // 1. Explicit boolean flags, if a parser sets one.
        if (a.isTest === true || a.test === true)
            return true;

        // 2. CAP status / message type: "Test" and "Exercise" are never real warnings.
        var status = norm(a.status);
        if (status === "test" || status === "exercise" || status === "draft")
            return true;
        var msgType = norm(a.messageType || a.msgType);
        if (msgType === "test")
            return true;
        // CAP scope "Private"/"Restricted" is used for internal exercises.
        var scope = norm(a.scope);
        if (scope === "private" || scope === "restricted")
            return true;

        // 3. Event code (EAS/SAME-style test codes).
        var codes = [a.eventCode, a.code, a.event_code, a.sameCode];
        for (var i = 0; i < codes.length; i++) {
            var c = norm(codes[i]);
            if (c === "rwt" || c === "rmt" || c === "npt" || c === "dmo" || c === "adr" || c === "tst")
                return true;
        }

        // 4. Title fallback: whole-phrase match on the event/headline text,
        //    so e.g. "Required Weekly Test" or "Monthly Test of the Alert
        //    System" are caught, while real warnings that merely contain the
        //    word "test" somewhere are not (the phrase needs a routine-test
        //    shape, not just the word).
        var titles = [a.event, a.displayName, a.headline];
        var testRe = /\b(required\s+(weekly|monthly|annual)\s+test|(weekly|monthly|routine|national|periodic|scheduled)\s+(test|exercise|drill)|test\s+(alert|message|warning)|(alert|warning|emergency)\s+system\s+test|this\s+is\s+a\s+test|test\s+of\s+the\s+\w+(\s+\w+){0,3}\s+(system|network))\b/i;
        for (var j = 0; j < titles.length; j++) {
            var t = norm(titles[j]);
            if (t.length > 0 && testRe.test(t))
                return true;
        }
        return false;
    }

    /** Whether test/exercise alerts should be delivered at all (default: no). */
    function _alertTestsAllowed() {
        return Plasmoid.configuration.alertNotificationsIncludeTests === true;
    }

    function _alertColorAllowed(color, severity) {
        var c = (color || "").toLowerCase();
        var s = (severity || "").toLowerCase();
        // Backward-compatible fallback to old minSeverity if new switches are absent.
        var hasSwitches = (Plasmoid.configuration.alertNotificationsYellowEnabled !== undefined) && (Plasmoid.configuration.alertNotificationsOrangeEnabled !== undefined) && (Plasmoid.configuration.alertNotificationsRedEnabled !== undefined);
        if (!hasSwitches) {
            var p = alertColorPriority(c);
            var minSeverity = (Plasmoid.configuration.alertNotificationsMinSeverity || "orange").toLowerCase();
            if (minSeverity === "red")
                return p >= 3;
            if (minSeverity === "yellow")
                return p >= 1;
            return p >= 2;
        }
        // Extreme is its own "purple" tier - the parsers map it to color "red",
        // so distinguish it by severity here. When the purple switch is absent
        // (older config), fall through to the red switch so extreme alerts are
        // never silently dropped.
        if (s === "extreme" && Plasmoid.configuration.alertNotificationsPurpleEnabled !== undefined)
            return Plasmoid.configuration.alertNotificationsPurpleEnabled === true;
        if (c === "red")
            return Plasmoid.configuration.alertNotificationsRedEnabled === true;
        if (c === "orange")
            return Plasmoid.configuration.alertNotificationsOrangeEnabled === true;
        if (c === "yellow")
            return Plasmoid.configuration.alertNotificationsYellowEnabled === true;
        return true;
    }

    /** Whether the given alert's severity has its sound switch on. Callers
     *  are expected to have already run the alert through _alertColorAllowed()
     *  (the notification-visibility gate) - this only adds the separate,
     *  narrower "and also play a sound" gate on top, so it doesn't repeat
     *  the legacy minSeverity fallback that function has. Extreme is
     *  distinguished from Severe the same way as above: both map to color
     *  "red", so severity (not color) decides the purple case. */
    function _alertSoundAllowed(color, severity) {
        var c = (color || "").toLowerCase();
        var s = (severity || "").toLowerCase();
        if (s === "extreme")
            return Plasmoid.configuration.alertNotificationsSoundPurpleEnabled === true;
        if (c === "red")
            return Plasmoid.configuration.alertNotificationsSoundRedEnabled === true;
        if (c === "orange")
            return Plasmoid.configuration.alertNotificationsSoundOrangeEnabled === true;
        if (c === "yellow")
            return Plasmoid.configuration.alertNotificationsSoundYellowEnabled === true;
        return false;
    }

    /** Fallback alert sound when the user hasn't chosen one: a short siren
     *  bundled with the widget at contents/sounds/alert-default.ogg (a
     *  sibling of contents/icons/ - same package layout _iconsBaseDir below
     *  relies on), so it doesn't depend on any system sound theme being
     *  installed. MediaPlayer (unlike SoundEffect) decodes Ogg fine - see
     *  the MediaPlayer comment above. If this file is ever missing/
     *  unreadable, playback just fails silently (see the
     *  Connections on alertSoundLoader) - the notification itself is unaffected either way,
     *  since it's sent independently via KNotification. Keep this filename
     *  in sync with defaultAlertSoundUrl in configNotifications.qml, which
     *  uses the same bundled file for its "Test" button's fallback. */
    function _defaultAlertSoundUrl() {
        return Qt.resolvedUrl("../sounds/alert-default.ogg");
    }

    /** Plays the alert sound for a single alert, if its severity has sound
     *  enabled. Only called for the main/active alert notification - the
     *  "upcoming" heads-up is deliberately silent (see its own comment). */
    function _playAlertSound(alert) {
        // A routine test must never sound the siren, even if the user opted in
        // to seeing test notifications.
        if (_isTestAlert(alert))
            return;
        if (!_alertSoundAllowed(alert.color, alert.severity))
            return;
        var file = Plasmoid.configuration.alertNotificationsSoundFile || "";
        alertSoundLoader.play(file.length > 0 ? file : _defaultAlertSoundUrl());
    }

    function _isAlertActiveNow(a, now) {
        var onset = a && a.onset ? new Date(a.onset) : null;
        var expires = a && a.expires ? new Date(a.expires) : null;
        return (!onset || onset <= now) && (!expires || expires >= now);
    }

    /** Identity of an alert: the key its dismiss / postpone / "already shown" state is kept under.
     *
     *  It has to name the EVENT, not one message about it. Providers (NWS above all) re-issue the same
     *  advisory every few hours as a new message with a new id, <effective>, <expires> and headline; a
     *  key built from those times turns every routine re-issue into a "new" alert, so a dismissed
     *  advisory kept coming back. Parsers that can tell which event a message belongs to (the NWS VTEC
     *  code, or the CAP <references> chain) put it in `eventKey`. Alerts without one (MeteoAlarm,
     *  MET Norway, ...) keep the old name + times key, because their times are stable. */
    function _alertFingerprint(a) {
        var name = (a.displayName || a.headline || "").trim().toLowerCase();
        var src = (a.source || "").trim().toLowerCase();
        if (a.eventKey)
            return ["event", name, src, String(a.eventKey).toLowerCase()].join("|");
        var onset = a.onset || "";
        var expires = a.expires || "";
        return [name, src, onset, expires].join("|");
    }

    /** How serious an alert is, 0..4 (4 = extreme / "purple"). Lets the notifier tell "the same event,
     *  now worse" - which deserves a new notification even after Dismiss - from a routine re-issue. */
    function _alertSeverityRank(a) {
        if ((a.severity || "").toLowerCase() === "extreme")
            return 4;
        return alertColorPriority(a.color);
    }

    /** Whether the persistent alert notification should repeat (and offer
     *  Dismiss/Postpone). When false, each alert is shown exactly once. */
    function _alertNotificationRepeatEnabled() {
        return Plasmoid.configuration.alertNotificationsRepeatEnabled !== false;
    }

    /** Looks up (or lazily creates) the per-alert state entry for a fingerprint. */
    function _alertEntry(fingerprint) {
        var entry = _alertNotificationState[fingerprint];
        if (!entry) {
            entry = {
                dismissed: false,
                nextDueMs: 0,
                expiresMs: 0
            };
            _alertNotificationState[fingerprint] = entry;
        }
        return entry;
    }

    function _dismissAlertNotification() {
        if (!_activeAlertNotificationFingerprint)
            return;
        var entry = _alertEntry(_activeAlertNotificationFingerprint);
        entry.dismissed = true;
        _persistAlertNotificationState();
    }

    /** Postpone duration: halfway between now and the alert's expiry, capped
     *  by the alert type's own repeat interval as a maximum - so a multi-day
     *  alert doesn't go silent for absurdly long, but a soon-to-expire alert
     *  gets a shorter, more relevant snooze instead of always waiting the
     *  full repeat interval. */
    function _alertPostponeMs(expiresMs, awarenessType) {
        var maxMs = _alertTypeRepeatMinutes(awarenessType) * 60000;
        if (!expiresMs)
            return maxMs;
        var untilExpiry = expiresMs - Date.now();
        if (untilExpiry <= 0)
            return maxMs;
        return Math.min(maxMs, Math.max(60000, Math.round(untilExpiry / 2)));
    }

    function _postponeAlertNotification() {
        if (!_activeAlertNotificationFingerprint)
            return;
        var entry = _alertEntry(_activeAlertNotificationFingerprint);
        entry.dismissed = false;
        entry.nextDueMs = Date.now() + _alertPostponeMs(entry.expiresMs, entry.awarenessType);
        _persistAlertNotificationState();
    }

    function _formatAlertTimestamp(raw) {
        if (!raw)
            return "";
        var d = new Date(raw);
        if (isNaN(d.getTime()))
            return "";
        return formatDateObj(d, true) + " " + formatTimeObj(d);
    }

    /** "<onset> - <expires>" / "until <expires>" / "from <onset>" / "". */
    function _alertEffectiveRangeText(a) {
        var onset = _formatAlertTimestamp(a.onset || a.effective);
        var expires = _formatAlertTimestamp(a.expires);
        if (onset && expires)
            return onset + " - " + expires;
        if (onset)
            return i18n("from %1", onset);
        if (expires)
            return i18n("until %1", expires);
        return "";
    }

    /** Notification title: "<Location>, <Region>" (region from the alert area, if known). */
    function _alertNotificationTitle(a, location) {
        var loc = (location || "").trim();
        if (loc.length === 0)
            loc = i18n("your location");
        var region = (a.area || "").trim();
        return region.length > 0 ? (loc + ", " + region) : loc;
    }

    /** Escapes HTML-significant characters so alert text can't break the
     *  notification body's <b> markup. */
    function _escapeHtml(s) {
        return (s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    /** Maps an alert severity/color to a colored-circle emoji - KDE notification
     *  bodies strip <font color>, but emoji glyphs keep their own color.
     *  Extreme gets its own purple marker so it's visually distinct from
     *  Severe (both of which the parsers map to color "red"). */
    function _alertSeverityEmoji(color, severity) {
        var s = (severity || "").toLowerCase();
        if (s === "extreme")
            return "🟣"; // 🟣 purple - Extreme
        var c = (color || "").toLowerCase();
        if (c === "red")
            return "🔴"; // 🔴
        if (c === "orange")
            return "🟠"; // 🟠
        if (c === "yellow")
            return "🟡"; // 🟡
        return "";
    }

    /** Translatable, uppercased severity label. Maps the CAP severity enum
     *  (Extreme/Severe/Moderate/Minor/Unknown) and the color fallbacks
     *  (red/orange/yellow/green) to localized strings; unknown values fall
     *  back to the raw string, uppercased. */
    function _alertSeverityLabel(severity) {
        var s = (severity || "").trim().toLowerCase();
        switch (s) {
        case "extreme":
            return i18nc("Alert severity", "EXTREME");
        case "severe":
        case "red":
            return i18nc("Alert severity", "SEVERE");
        case "moderate":
        case "orange":
            return i18nc("Alert severity", "MODERATE");
        case "minor":
        case "yellow":
            return i18nc("Alert severity", "MINOR");
        case "unknown":
            return i18nc("Alert severity", "UNKNOWN");
        case "green":
            return i18nc("Alert severity", "MINIMAL");
        }
        return (severity || "").toUpperCase();
    }

    /** Notification body: severity, headline, effective range, instruction, provider. */
    function _alertNotificationBody(a) {
        var lines = [];
        var severity = (a.severity || a.color || "").trim();
        var emoji = _alertSeverityEmoji(a.color, a.severity);
        if (severity.length > 0) {
            var marker = emoji.length > 0 ? (emoji + " ") : "";
            lines.push(i18n("<b>Severity:</b> %1%2", marker, _escapeHtml(_alertSeverityLabel(severity))));
        }
        lines.push(i18n("<b>Headline:</b> %1", _escapeHtml(a.displayName || a.headline || i18n("Weather alert"))));
        var range = _alertEffectiveRangeText(a);
        if (range.length > 0)
            lines.push(i18n("<b>Effective:</b> %1", range));
        var instruction = (a.instruction || "").trim();
        if (instruction.length > 0)
            lines.push(i18n("<b>Instruction:</b> %1", _escapeHtml(instruction)));
        var provider = (a.senderName || a.source || "").trim();
        if (provider.length > 0)
            lines.push(i18n("<b>Provider:</b> %1", _escapeHtml(provider)));
        return lines.join("\n");
    }

    /** Builds an absolute file path to a bundled flat-color weather icon. */
    function _bundledAlertIcon(stem) {
        return _iconsBaseDir + "flat-color/wi-" + stem + ".svg";
    }

    /**
     * Picks an icon for the alert notification matching the alert's weather
     * type. Rain, snow/ice, fog and thunderstorm use the KDE icon theme's
     * native weather icons; the remaining types use the bundled flat-color
     * icon set, falling back to a generic storm-warning icon when unknown.
     */
    function _alertNotificationIconName(a) {
        switch (a.awarenessType) {
        case 2:                                         // snow/ice
        case 9:
            return "weather-snow";                 // avalanche
        case 3:
            return "weather-storm";                // thunderstorm
        case 4:
            return "weather-fog";                  // fog
        case 10:
        case 12:
            return "weather-showers";              // rain / rain-flood
        }
        var stem = "storm-warning";
        switch (a.awarenessType) {
        case 1:
            stem = "strong-wind";
            break;          // wind
        case 5:
            stem = "hot";
            break;                  // high temperature
        case 6:
            stem = "snowflake-cold";
            break;       // low temperature
        case 7:
            stem = "small-craft-advisory";
            break; // coastal event
        case 8:
            stem = "fire";
            break;                 // forest fire
        case 11:
            stem = "flood";
            break;                // flooding
        }
        return _bundledAlertIcon(stem);
    }

    /** Sends (or refreshes) the persistent weather-alert notification for a
     *  single alert, and plays the alert sound if its severity has one enabled. */
    function _sendAlertNotification(alert) {
        var location = (_locName() || "").trim();
        _activeAlertNotificationFingerprint = _alertFingerprint(alert);
        weatherAlertNotification.title = _alertNotificationTitle(alert, location);
        weatherAlertNotification.text = _alertNotificationBody(alert);
        weatherAlertNotification.iconName = _alertNotificationIconName(alert);
        if (Plasmoid.configuration.alertNotificationsCriticalEnabled) {
            weatherAlertNotification.urgency = Notification.CriticalUrgency;
        } else {
            var p = alertColorPriority(alert.color);
            weatherAlertNotification.urgency = (p >= 3) ? Notification.HighUrgency : (p >= 2) ? Notification.NormalUrgency : Notification.LowUrgency;
        }
        weatherAlertNotification.sendEvent();
        _playAlertSound(alert);
    }

    /** Body text for the upcoming-alert heads-up: same shape as
     *  _alertNotificationBody but "Starts:" instead of "Effective:", since
     *  the alert hasn't begun yet - and no Instruction line (advice like
     *  "avoid travel" doesn't apply until the alert is actually active). */
    function _upcomingAlertNotificationBody(a) {
        var lines = [];
        var severity = (a.severity || a.color || "").trim();
        var emoji = _alertSeverityEmoji(a.color, a.severity);
        if (severity.length > 0) {
            var marker = emoji.length > 0 ? (emoji + " ") : "";
            lines.push(i18n("<b>Severity:</b> %1%2", marker, _escapeHtml(_alertSeverityLabel(severity))));
        }
        lines.push(i18n("<b>Headline:</b> %1", _escapeHtml(a.displayName || a.headline || i18n("Weather alert"))));
        var starts = _formatAlertTimestamp(a.onset);
        if (starts.length > 0)
            lines.push(i18n("<b>Starts:</b> %1", starts));
        var provider = (a.senderName || a.source || "").trim();
        if (provider.length > 0)
            lines.push(i18n("<b>Provider:</b> %1", _escapeHtml(provider)));
        return lines.join("\n");
    }

    /** Sends the single, non-critical "this alert hasn't started yet" heads-up. */
    function _sendUpcomingAlertNotification(alert) {
        var location = (_locName() || "").trim();
        upcomingAlertNotification.title = i18n("Upcoming: %1", _alertNotificationTitle(alert, location));
        upcomingAlertNotification.text = _upcomingAlertNotificationBody(alert);
        upcomingAlertNotification.iconName = _alertNotificationIconName(alert);
        // Deliberately never Critical, regardless of the severity/critical
        // setting - this is an informational heads-up, not an active hazard.
        var p = alertColorPriority(alert.color);
        upcomingAlertNotification.urgency = (p >= 2) ? Notification.NormalUrgency : Notification.LowUrgency;
        upcomingAlertNotification.sendEvent();
    }

    /** Picks the dedicated Notification instance for a dedup key's category,
     *  so simultaneously-due notifications don't clobber each other (see the
     *  comment above the Notification declarations). */
    function _notificationObjectForKey(key) {
        if (key.indexOf("today:") === 0)
            return todayNotification;
        if (key.indexOf("tomorrow:") === 0)
            return tomorrowNotification;
        if (key.indexOf("rain-") === 0)
            return rainNotification;
        if (key.indexOf("uv-") === 0)
            return uvNotification;
        if (key.indexOf("space-") === 0)
            return spaceWeatherNotification;
        return todayNotification;
    }

    function _sendNotification(title, text, urgency, iconName, notificationObj) {
        var n = notificationObj || todayNotification;
        Dbg.log("Notifications", "sending desktop notification: \"" + title + "\" (urgency " + urgency + ")");
        n.title = title;
        n.text = text;
        n.urgency = urgency;
        n.iconName = iconName || _bundledAlertIcon("storm-warning");
        n.sendEvent();
    }

    function _sendNotificationOnce(key, title, text, urgency, iconName) {
        var notificationObj = _notificationObjectForKey(key);
        if (!key || key.length === 0) {
            _sendNotification(title, text, urgency, iconName, notificationObj);
            return true;
        }
        if (_notificationSentKeys[key])
            return false;
        _notificationSentKeys[key] = Date.now();
        _persistNotificationSentKeys();
        _sendNotification(title, text, urgency, iconName, notificationObj);
        return true;
    }

    /** Load the persisted once-per-day keys so dedup survives a plasmashell restart. */
    function _loadNotificationSentKeys() {
        try {
            var o = JSON.parse(Plasmoid.configuration.notificationSentKeys || "{}");
            _notificationSentKeys = (o && typeof o === "object") ? o : ({});
        } catch (e) {
            _notificationSentKeys = ({});
        }
    }

    /** Load the persisted per-alert dismiss/postpone state so it survives a restart. */
    function _loadAlertNotificationState() {
        try {
            var o = JSON.parse(Plasmoid.configuration.alertNotificationState || "{}");
            _alertNotificationState = (o && typeof o === "object") ? o : ({});
        } catch (e) {
            _alertNotificationState = ({});
        }
    }

    /** Drop entries for alerts that have expired, then write the map back to config. */
    function _persistAlertNotificationState() {
        var now = Date.now();
        var pruned = {};
        for (var k in _alertNotificationState) {
            if (!_alertNotificationState.hasOwnProperty(k))
                continue;
            var entry = _alertNotificationState[k];
            if (!entry.expiresMs || entry.expiresMs >= now)
                pruned[k] = entry;
        }
        _alertNotificationState = pruned;
        Plasmoid.configuration.alertNotificationState = JSON.stringify(pruned);
    }

    /** Prune stale keys, then write the map back to config. */
    function _persistNotificationSentKeys() {
        var cutoff = Date.now() - _notificationSentKeyMaxAgeMs;
        var pruned = {};
        for (var k in _notificationSentKeys) {
            if (_notificationSentKeys.hasOwnProperty(k) && _notificationSentKeys[k] >= cutoff)
                pruned[k] = _notificationSentKeys[k];
        }
        _notificationSentKeys = pruned;
        Plasmoid.configuration.notificationSentKeys = JSON.stringify(pruned);
    }

    /**
     * Weather-alert notifications fire whenever a new alert becomes active
     * (no day/time schedule - alerts are checked on every weather refresh,
     * which polls every refreshIntervalMinutes). While an alert remains
     * active, the notification repeats every per-type interval
     * (_alertTypeRepeatMinutes, default 30) until the user dismisses it (no
     * repeat until a new alert appears) or postpones it (repeats again after
     * the postpone interval).
     *
     * State is tracked per alert *identity* (fingerprint: name+source+
     * onset+expires), not per location - so dismissing/postponing an alert
     * sticks even if the user switches to a different location and back
     * (or to a different location under the same regional warning).
     */
    function _processAlertNotifications(now) {
        if (!Plasmoid.configuration.alertNotificationsEnabled) {
            _resetAlertNotificationState();
            return;
        }

        var alerts = weatherAlerts || [];
        if (alerts.length === 0)
            return;

        var nowMs = now.getTime();
        var repeatEnabled = _alertNotificationRepeatEnabled();
        var upcomingEnabled = Plasmoid.configuration.alertNotificationsUpcomingEnabled !== false;
        var didChange = false;

        for (var i = 0; i < alerts.length; i++) {
            var a = alerts[i];
            // Routine tests (e.g. "Required Weekly Test") are skipped unless the
            // user explicitly opted in. Checked first: they usually arrive as
            // "unknown" type/severity, which the filters below deliberately let
            // through.
            if (!_alertTestsAllowed() && _isTestAlert(a))
                continue;
            if (!_alertColorAllowed(a.color, a.severity))
                continue;
            if (!_alertTypeEnabled(a.awarenessType))
                continue;

            // Entry is created here (not inside the "active" branch below) so
            // upcomingNotified survives the whole not-yet-active period, right
            // up until the alert actually starts.
            var fp = _alertFingerprint(a);
            var entry = _alertNotificationState[fp];
            var rank = _alertSeverityRank(a);
            if (!entry) {
                entry = {
                    dismissed: false,
                    nextDueMs: 0,
                    expiresMs: 0,
                    shownOnce: false,
                    awarenessType: 0,
                    upcomingNotified: false,
                    rank: rank
                };
                _alertNotificationState[fp] = entry;
                didChange = true;
            } else if (entry.rank === undefined) {
                // state saved by an older version: adopt the current level, do not re-notify
                entry.rank = rank;
                didChange = true;
            } else if (rank > entry.rank) {
                // the SAME event became more severe: that is news, so notify again even if it was dismissed
                entry.rank = rank;
                entry.dismissed = false;
                entry.shownOnce = false;
                entry.nextDueMs = 0;
                entry.upcomingNotified = false;
                didChange = true;
            }
            // Keep the expiry fresh so pruning drops it once it truly expires.
            var expMs = a.expires ? new Date(a.expires).getTime() : 0;
            if (expMs !== entry.expiresMs) {
                entry.expiresMs = expMs;
                didChange = true;
            }
            // Track the type so Postpone can use the per-type interval as its cap.
            var awType = parseInt(a.awarenessType, 10) || 0;
            if (awType !== entry.awarenessType) {
                entry.awarenessType = awType;
                didChange = true;
            }

            if (!_isAlertActiveNow(a, now)) {
                // Not started yet - a single, non-critical heads-up, once.
                if (upcomingEnabled && !entry.upcomingNotified && a.onset && new Date(a.onset) > now) {
                    _sendUpcomingAlertNotification(a);
                    entry.upcomingNotified = true;
                    didChange = true;
                }
                continue;
            }

            var isNewAlert = !entry.shownOnce;
            if (isNewAlert) {
                _sendAlertNotification(a);
                entry.shownOnce = true;
                entry.nextDueMs = nowMs + _alertTypeRepeatMinutes(a.awarenessType) * 60000;
                didChange = true;
                continue;
            }

            // Repeat disabled: alert was already shown once; never re-fire while
            // it stays active (the user only wants a single, button-less alert).
            if (!repeatEnabled)
                continue;

            if (entry.dismissed)
                continue;

            if (nowMs >= entry.nextDueMs) {
                _sendAlertNotification(a);
                entry.nextDueMs = nowMs + _alertTypeRepeatMinutes(a.awarenessType) * 60000;
                didChange = true;
            }
        }

        if (didChange)
            _persistAlertNotificationState();
    }

    /** Lowercases the first character, for mid-sentence use (e.g. "Overcast" -> "overcast"). */
    function _lowercaseFirst(s) {
        if (!s || s.length === 0)
            return s;
        return s.charAt(0).toLowerCase() + s.slice(1);
    }

    /** "<Day> there will be <condition> with a low of <min> and a high of <max>." */
    function _highLowSummary(dayLabel, condition, d) {
        var hi = tempValue(d.maxC);
        var lo = tempValue(d.minC);
        return i18n("%1 there will be %2 with a low of %3 and a high of %4.", dayLabel, _lowercaseFirst(condition), lo, hi);
    }

    function _processTodayNotification(now) {
        if (!_notificationTypeEnabled("today"))
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationTodayTime, now))
            return;
        if (!dailyData || dailyData.length === 0)
            return;
        var d = dailyData[0];
        var location = (_locName() || "").trim() || i18n("your location");
        var condition = weatherCodeToText(d.code);
        var msg = _highLowSummary(i18n("Today"), condition, d);
        var title = i18n("%1 - Today", location);
        var icon = W.weatherCodeToIcon(d.code, isNightTime());
        var dateKey = d.dateStr || Qt.formatDate(now, "yyyy-MM-dd");
        _sendNotificationOnce("today:" + dateKey, title, msg, Notification.NormalUrgency, icon);
    }

    function _conditionPriority(code) {
        code = W.wmoCanonicalCode(code);
        if (code === 95 || code === 96 || code === 97 || code === 98 || code === 99)
            return 6; // thunderstorm
        if (code === 19)
            return 6; // funnel cloud / tornado
        if ((code >= 71 && code <= 86) || code === 36 || code === 38 || code === 39)
            return 5;                  // snow / snow showers / blowing snow
        if ((code >= 51 && code <= 69) || (code >= 80 && code <= 90))
            return 4; // drizzle/rain/sleet/showers/hail
        if (code === 4 || code === 5 || code === 6 || code === 7 || code === 9 || code === 10 || code === 45 || code === 48)
            return 3;                // fog / mist / haze / smoke / dust
        if (code === 3)
            return 2;
        if (code === 2)
            return 1;
        return 0;
    }

    function _conditionPhrase(code) {
        code = W.wmoCanonicalCode(code);
        if (code === 96 || code === 99)
            return i18n("showers and thunderstorms");
        if (code === 95 || code === 97)
            return i18n("thunderstorms");
        if (code === 98)
            return i18n("a thunderstorm with dust storm");
        if (code === 13)
            return i18n("lightning");
        if (code === 19)
            return i18n("a funnel cloud or tornado");
        if (code === 18)
            return i18n("squalls");
        if (code === 85 || code === 86)
            return i18n("snow showers");
        if (code === 83 || code === 84)
            return i18n("rain and snow showers");
        if (code === 68 || code === 69)
            return i18n("rain and snow");
        if (code === 38 || code === 39)
            return i18n("blowing snow");
        if (code === 36)
            return i18n("drifting snow");
        if (code === 76 || code === 78)
            return i18n("ice crystals");
        if ((code >= 71 && code <= 77))
            return i18n("snow");
        if (code >= 80 && code <= 82)
            return i18n("showers");
        if (code === 14)
            return i18n("distant precipitation");
        if (code === 56 || code === 57 || code === 66 || code === 67)
            return i18n("freezing rain");
        if (code === 79)
            return i18n("ice pellets");
        if (code === 87 || code === 88)
            return i18n("snow pellet showers");
        if (code === 89 || code === 90)
            return i18n("hail");
        if (code === 6)
            return i18n("dust haze");
        if (code === 7 || code === 9)
            return i18n("dust or sand storms");
        if (code >= 61 && code <= 65)
            return i18n("rain");
        if (code === 51 || code === 53 || code === 55)
            return i18n("drizzle");
        if (code === 4)
            return i18n("smoke");
        if (code === 5)
            return i18n("haze");
        if (code === 10)
            return i18n("mist");
        if (code === 45 || code === 48)
            return i18n("fog");
        if (code === 3)
            return i18n("overcast skies");
        if (code === 2)
            return i18n("cloudy skies");
        if (code === 1)
            return i18n("a few clouds");
        return i18n("clear skies");
    }

    /** Picks the most notable part-of-day condition (morning/afternoon/tonight) for dateStr. */
    function _dayConditionSummary(dateStr, fallbackCode) {
        var segs = [
            {
                label: i18n("Morning"),
                startH: 6,
                endH: 12,
                best: -1,
                code: 0
            },
            {
                label: i18n("Afternoon"),
                startH: 12,
                endH: 18,
                best: -1,
                code: 0
            },
            {
                label: i18n("Tonight"),
                startH: 18,
                endH: 24,
                best: -1,
                code: 0
            }
        ];
        var arr = _notificationHourlyWindow || [];
        for (var i = 0; i < arr.length; i++) {
            var p = arr[i];
            if (p.dateStr !== dateStr)
                continue;
            var hour = new Date(p.timeMs).getHours();
            for (var s = 0; s < segs.length; s++) {
                if (hour >= segs[s].startH && hour < segs[s].endH) {
                    var pr = _conditionPriority(p.code);
                    if (pr > segs[s].best) {
                        segs[s].best = pr;
                        segs[s].code = p.code;
                    }
                }
            }
        }
        var winner = null;
        for (var k = 0; k < segs.length; k++) {
            if (segs[k].best >= 3 && (!winner || segs[k].best > winner.best))
                winner = segs[k];
        }
        if (winner)
            return i18n("%1 %2", winner.label, _conditionPhrase(winner.code));
        return weatherCodeToText(fallbackCode);
    }

    function _processTomorrowNotification(now) {
        if (!_notificationTypeEnabled("tomorrow"))
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationTomorrowTime, now))
            return;
        if (!dailyData || dailyData.length < 2)
            return;
        var d = dailyData[1];
        if (!d || !d.dateStr)
            return;
        var location = (_locName() || "").trim() || i18n("your location");
        var condition = _dayConditionSummary(d.dateStr, d.code);
        var msg = _highLowSummary(i18n("Tomorrow"), condition, d);
        var title = i18n("%1 - Tomorrow", location);
        var icon = W.weatherCodeToIcon(d.code, false);
        _sendNotificationOnce("tomorrow:" + d.dateStr, title, msg, Notification.NormalUrgency, icon);
    }

    function _isStormCode(code) {
        code = W.wmoCanonicalCode(code);
        return code === 95 || code === 96 || code === 97 || code === 98 || code === 99;
    }

    /** Snow fall / snow grains (71-77) and snow showers (85-86). */
    function _isSnowCode(code) {
        code = W.wmoCanonicalCode(code);
        return (code >= 71 && code <= 78) || code === 85 || code === 86 || code === 36 || code === 38 || code === 39;
    }

    function _isRainOrStormCode(code) {
        if (_isStormCode(code))
            return true;
        // Drizzle (51-57), rain & freezing rain (61-67), ice pellets (79),
        // rain showers (80-82). Deliberately excludes the snow band (71-77,
        // 85-86) so snowfall does not trigger a "Rain expected" notification.
        code = W.wmoCanonicalCode(code);
        return (code >= 51 && code <= 69) || code === 79 || (code >= 80 && code <= 84) || (code >= 87 && code <= 90);
    }

    function _hourSampleEpoch(dateStr, hhmm) {
        if (!dateStr || !hhmm || hhmm.length < 4)
            return NaN;
        return new Date(dateStr + "T" + hhmm + ":00").getTime();
    }

    /** Finds the next start/end transition for a boolean sample field ("wet" or "snow").
     *  Returns { timeMs, active, code, dateStr, prevCode } or null. */
    function _nextConditionTransition(nowMs, wantStart, field) {
        var arr = _notificationHourlyWindow || [];
        if (arr.length === 0)
            return null;
        var prevActive = false;
        var prevCode = NaN;
        var hadPast = false;
        for (var i = 0; i < arr.length; i++) {
            var p = arr[i];
            if (p.timeMs <= nowMs) {
                prevActive = p[field];
                prevCode = p.code;
                hadPast = true;
            } else {
                break;
            }
        }
        if (!hadPast) {
            prevActive = false;
            prevCode = NaN;
        }
        if (!wantStart && !prevActive)
            return null;
        for (var j = 0; j < arr.length; j++) {
            var c = arr[j];
            if (c.timeMs <= nowMs)
                continue;
            if (wantStart && !prevActive && c[field])
                return {
                    timeMs: c.timeMs,
                    active: c[field],
                    code: c.code,
                    dateStr: c.dateStr,
                    prevCode: prevCode
                };
            if (!wantStart && prevActive && !c[field])
                return {
                    timeMs: c.timeMs,
                    active: c[field],
                    code: c.code,
                    dateStr: c.dateStr,
                    prevCode: prevCode
                };
            prevActive = c[field];
            prevCode = c.code;
        }
        return null;
    }

    function _nextRainTransition(nowMs, wantStart) {
        return _nextConditionTransition(nowMs, wantStart, "wet");
    }

    function _nextSnowTransition(nowMs, wantStart) {
        return _nextConditionTransition(nowMs, wantStart, "snow");
    }

    /** "Thunderstorm" for storm codes (95/96/99), otherwise "Rain". */
    function _rainOrThunderLabel(code) {
        return _isStormCode(code) ? i18n("Thunderstorms") : i18n("Rain");
    }

    /** "in the next hours" / "this morning" / "this afternoon" / "tonight" for a target time. */
    function _dayPartLabel(targetMs, nowMs) {
        if ((targetMs - nowMs) <= 3 * 3600000)
            return i18n("in the next few hours");
        var h = new Date(targetMs).getHours();
        if (h >= 6 && h < 12)
            return i18n("this morning");
        if (h >= 12 && h < 18)
            return i18n("this afternoon");
        return i18n("tonight");
    }

    /** Rain/snow transitions are only notified when they happen "today": before
     *  tomorrow 06:00, so late-night rain still counts as "tonight" but
     *  _dayPartLabel's same-day wording stays truthful. The hourly window spans
     *  today + tomorrow (the tomorrow-outlook notification needs it), so without
     *  this cutoff a dry today would trigger "Rain expected this afternoon" for
     *  an event more than a day away.
     *
     *  Anchoring the +30h purely to today's midnight breaks right after midnight
     *  itself: at 00:05, "today 00:00 + 30h" is still ~30h in the future, so an
     *  event a full day out (e.g. 01:00 the next calendar day) slips under the
     *  cutoff and gets announced as "tonight". When "now" is already in the
     *  00:00-06:00 stretch, the boundary is today's own 06:00 instead, so the
     *  window reflects what's actually left of the current early morning rather
     *  than granting a fresh 30h on top of it. */
    function _conditionNotificationCutoffMs(nowMs) {
        var d = new Date(nowMs);
        var hourNow = d.getHours();
        d.setHours(0, 0, 0, 0);
        var windowHours = (hourNow < 6) ? 6 : 30;
        return d.getTime() + windowHours * 3600000;
    }

    function _processRainNotifications(now) {
        if (!Plasmoid.configuration.notificationRainEnabled)
            return;
        if ((_notificationHourlyWindow || []).length === 0)
            return;
        if (_suppressRainNotificationOnce) {
            _suppressRainNotificationOnce = false;
            return;
        }
        var nowMs = now.getTime();
        var startEv = _nextRainTransition(nowMs, true);
        var endEv = _nextRainTransition(nowMs, false);
        // Events past today are tomorrow-outlook territory, not "expected soon".
        var cutoffMs = _conditionNotificationCutoffMs(nowMs);
        if (startEv && startEv.timeMs >= cutoffMs)
            startEv = null;
        if (endEv && endEv.timeMs >= cutoffMs)
            endEv = null;
        if (startEv && (!endEv || startEv.timeMs <= endEv.timeMs)) {
            var label = _rainOrThunderLabel(startEv.code);
            var title = i18n("%1 is expected", label);
            var msg = i18n("%1 is possible %2.", label, _dayPartLabel(startEv.timeMs, nowMs));
            var icon = W.weatherCodeToIcon(startEv.code, isNightTime());
            _sendNotificationOnce("rain-start:" + startEv.dateStr, title, msg, Notification.NormalUrgency, icon);
        } else if (endEv) {
            var label2 = _rainOrThunderLabel(endEv.prevCode);
            var title2 = i18n("%1 is ending", label2);
            var msg2 = i18n("%1 is expected to end %2.", label2, _dayPartLabel(endEv.timeMs, nowMs));
            var icon2 = W.weatherCodeToIcon(endEv.prevCode, isNightTime());
            _sendNotificationOnce("rain-end:" + endEv.dateStr, title2, msg2, Notification.NormalUrgency, icon2);
        }
    }

    function _processSnowNotifications(now) {
        if (!Plasmoid.configuration.notificationSnowEnabled)
            return;
        if ((_notificationHourlyWindow || []).length === 0)
            return;
        if (_suppressSnowNotificationOnce) {
            _suppressSnowNotificationOnce = false;
            return;
        }
        var nowMs = now.getTime();
        var startEv = _nextSnowTransition(nowMs, true);
        var endEv = _nextSnowTransition(nowMs, false);
        // Events past today are tomorrow-outlook territory, not "expected soon".
        var cutoffMs = _conditionNotificationCutoffMs(nowMs);
        if (startEv && startEv.timeMs >= cutoffMs)
            startEv = null;
        if (endEv && endEv.timeMs >= cutoffMs)
            endEv = null;
        if (startEv && (!endEv || startEv.timeMs <= endEv.timeMs)) {
            var title = i18n("Snow is expected");
            var msg = i18n("Snow is possible %1.", _dayPartLabel(startEv.timeMs, nowMs));
            var icon = W.weatherCodeToIcon(startEv.code, isNightTime());
            _sendNotificationOnce("snow-start:" + startEv.dateStr, title, msg, Notification.NormalUrgency, icon);
        } else if (endEv) {
            var title2 = i18n("Snow is ending");
            var msg2 = i18n("Snow is expected to end %1.", _dayPartLabel(endEv.timeMs, nowMs));
            var icon2 = W.weatherCodeToIcon(endEv.prevCode, isNightTime());
            _sendNotificationOnce("snow-end:" + endEv.dateStr, title2, msg2, Notification.NormalUrgency, icon2);
        }
    }

    function _yesterdayDateStr(todayStr) {
        var d = new Date(todayStr + "T00:00:00");
        d.setDate(d.getDate() - 1);
        return Qt.formatDate(d, "yyyy-MM-dd");
    }

    /** "an increase/decrease/similar ... from yesterday", or "" if no valid prior value. */
    function _trendText(curr, prevVal, prevDateStr, todayStr) {
        if (prevDateStr !== _yesterdayDateStr(todayStr) || isNaN(prevVal) || prevVal < 0)
            return "";
        if (curr > prevVal + 0.05)
            return i18n("an increase from yesterday");
        if (curr < prevVal - 0.05)
            return i18n("a decrease from yesterday");
        return i18n("similar to yesterday");
    }

    function _uvLevelText(uv) {
        if (uv <= 2)
            return i18n("low");
        if (uv <= 5)
            return i18n("moderate");
        if (uv <= 7)
            return i18n("high");
        if (uv <= 10)
            return i18n("very high");
        return i18n("extreme");
    }

    function _processUvNotification(now) {
        if (!Plasmoid.configuration.notificationUvEnabled)
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationUvTime, now))
            return;
        if (!dailyData || dailyData.length === 0)
            return;
        var d = dailyData[0];
        // isNaN(null) is false in JS (null coerces to 0), so it must be checked
        // explicitly here - otherwise a null uvMax reads as a real 0 UV index.
        var uvMax = (d.uvMax !== undefined && d.uvMax !== null && !isNaN(d.uvMax)) ? d.uvMax : uvIndex;
        if (uvMax === null || isNaN(uvMax))
            return;
        var todayStr = d.dateStr || Qt.formatDate(now, "yyyy-MM-dd");
        var trend = _trendText(uvMax, Plasmoid.configuration.notificationUvLastValue, Plasmoid.configuration.notificationUvLastDate, todayStr);
        var valueText = (Math.round(uvMax * 10) / 10).toString();
        var msg = i18n("UV index will be %1 (%2)", _uvLevelText(uvMax), valueText);
        if (trend.length > 0)
            msg = msg + ", " + trend;
        msg = msg + ".";
        var title = i18n("UV index");
        var fired = _sendNotificationOnce("uv-today:" + todayStr, title, msg, Notification.NormalUrgency, "weather-clear");
        if (fired) {
            Plasmoid.configuration.notificationUvLastDate = todayStr;
            Plasmoid.configuration.notificationUvLastValue = uvMax;
        }
    }

    function _gScaleToNumber(g) {
        var s = (g || "G0").toString().toUpperCase().replace("G", "");
        var n = parseInt(s, 10);
        return isNaN(n) ? 0 : n;
    }

    function _kpLevelText(gScale) {
        switch (_gScaleToNumber(gScale || "G0")) {
        case 0:
            return i18n("quiet");
        case 1:
            return i18n("minor");
        case 2:
            return i18n("moderate");
        case 3:
            return i18n("strong");
        case 4:
            return i18n("severe");
        default:
            return i18n("extreme");
        }
    }

    function _processSpaceWeatherNotification(now) {
        if (!Plasmoid.configuration.notificationSpaceWeatherEnabled)
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationSpaceWeatherTime, now))
            return;
        var sw = spaceWeather;
        var todayStr = Qt.formatDate(now, "yyyy-MM-dd");
        // "Will be" = today's outlook, so prefer the NOAA daily forecast max;
        // the current observed Kp is only a fallback when the forecast feed failed.
        var fc = kpForecastForDate(todayStr);
        var kpVal = (fc && !isNaN(fc.kp)) ? fc.kp : (sw && !isNaN(sw.kp) ? sw.kp : NaN);
        var gVal = (fc && fc.gScale) ? fc.gScale : ((sw && sw.gScale) ? sw.gScale : "G0");
        if (isNaN(kpVal))
            return;
        var trend = _trendText(kpVal, Plasmoid.configuration.notificationSpaceWeatherLastKp, Plasmoid.configuration.notificationSpaceWeatherLastDate, todayStr);
        var msg = i18n("Geomagnetic activity is expected to be %1 (Kp %2)", _kpLevelText(gVal), kpVal.toFixed(1));
        if (trend.length > 0)
            msg = msg + ", " + trend;
        msg = msg + ".";
        var title = i18n("Geomagnetic activity");
        var fired = _sendNotificationOnce("space-today:" + todayStr, title, msg, Notification.NormalUrgency, "weather-clear-night");
        if (fired) {
            Plasmoid.configuration.notificationSpaceWeatherLastDate = todayStr;
            Plasmoid.configuration.notificationSpaceWeatherLastKp = kpVal;
        }
    }

    /** Runs fn(now), logging (but not propagating) any exception so one
     *  failing notification type can't block the others. */
    function _safeNotificationStep(name, fn, now) {
        try {
            fn(now);
        } catch (e) {
            Dbg.warn("Notifications", "" + name + " failed: " + e);
        }
    }

    function _evaluateNotifications() {
        var now = new Date();
        _safeNotificationStep("alerts", _processAlertNotifications, now);
        _safeNotificationStep("today", _processTodayNotification, now);
        _safeNotificationStep("tomorrow", _processTomorrowNotification, now);
        _safeNotificationStep("rain", _processRainNotifications, now);
        _safeNotificationStep("snow", _processSnowNotifications, now);
        _safeNotificationStep("uv", _processUvNotification, now);
        _safeNotificationStep("space", _processSpaceWeatherNotification, now);
    }

    function _refreshNotificationRainWindowIfNeeded(force) {
        if (!hasSelectedTown) {
            _notificationHourlyWindow = [];
            return;
        }
        if (!_notificationTypeEnabled("rain") && !_notificationTypeEnabled("snow") && !_notificationTypeEnabled("tomorrow")) {
            _notificationHourlyWindow = [];
            return;
        }
        var nowMs = Date.now();
        var pollMs = Math.max(5, Plasmoid.configuration.refreshIntervalMinutes || 15) * 60000;
        if (!force && (nowMs - _notificationHourlyLastFetchMs) < pollMs)
            return;
        _notificationHourlyLastFetchMs = nowMs;
        _notificationHourlyProvUsed = _effectiveHourlyProvider();

        var today = Qt.formatDate(new Date(), "yyyy-MM-dd");
        var tomorrowDate = new Date();
        tomorrowDate.setDate(tomorrowDate.getDate() + 1);
        var tomorrow = Qt.formatDate(tomorrowDate, "yyyy-MM-dd");
        var reqId = ++_notificationHourlyReqId;

        fetchHourlyForDateDirect(today, function (a) {
            if (reqId !== _notificationHourlyReqId)
                return;
            fetchHourlyForDateDirect(tomorrow, function (b) {
                if (reqId !== _notificationHourlyReqId)
                    return;
                var merged = [];
                function pushSamples(dateStr, rows) {
                    rows = rows || [];
                    for (var i = 0; i < rows.length; i++) {
                        var h = rows[i];
                        // the closing entry (the next day's 00:00) belongs to the next day's own list
                        if (h.isNextDay === true)
                            continue;
                        var tms = _hourSampleEpoch(dateStr, h.hour || "");
                        if (isNaN(tms))
                            continue;
                        var code = (h.code !== undefined) ? h.code : NaN;
                        var precip = (h.precipMm !== undefined && h.precipMm !== null) ? h.precipMm : NaN;
                        // Snow also reports precipitation (water equivalent), so it's excluded
                        // from the amount check below. The 0.2mm threshold applies whenever we
                        // have a precip figure (so a low-accumulation drizzle code doesn't count
                        // as wet); code-only classification is now just the fallback for when
                        // precip data is missing.
                        var wet = !isNaN(precip) ? (!_isSnowCode(code) && precip >= 0.2) : _isRainOrStormCode(code);
                        var snow = _isSnowCode(code);
                        merged.push({
                            timeMs: tms,
                            wet: wet,
                            snow: snow,
                            code: code,
                            dateStr: dateStr
                        });
                    }
                }
                pushSamples(today, a || []);
                pushSamples(tomorrow, b || []);
                merged.sort(function (x, y) {
                    return x.timeMs - y.timeMs;
                });
                _notificationHourlyWindow = merged;
                _evaluateNotifications();
            }, true); // reuse: with Open-Meteo, today's request has just brought tomorrow as well
        });
    }

    // ══════════════════════════════════════════════════════════════════════
    // Weather code / condition helpers  (need i18n - must stay in QML)
    // ══════════════════════════════════════════════════════════════════════

    /**
     * Returns the human-readable condition string for a WMO weather code (WW).
     * Uses the full Open-Meteo / WMO WW code table.
     * Pass night=true (or call isNightTime()) to get "Clear night" for code 0.
     * Forecast rows pass no night argument - daytime descriptions are used.
     */
    function weatherCodeToText(code, night) {
        var n = (night === true);
        // Any WMO 4677 code (0-99) is folded onto one that has text below.
        code = W.wmoCanonicalCode(code);
        switch (code) {
        case 0:
            return n ? i18n("Clear night") : i18n("Clear sky");
        case 1:
            return i18n("Mainly clear");
        case 2:
            return i18n("Partly cloudy");
        case 3:
            return i18n("Overcast");
        case 4:
            return i18n("Smoke");
        case 5:
            return i18n("Haze");
        case 6:
            return i18n("Dust haze");
        case 7:
            return i18n("Blowing dust or sand");
        case 9:
            return i18n("Dust or sandstorm");
        case 10:
            return i18n("Mist");
        case 13:
            return i18n("Lightning, no thunder");
        case 14:
            return i18n("Distant precipitation");
        case 18:
            return i18n("Squalls");
        case 19:
            return i18n("Funnel cloud or tornado");
        case 36:
            return i18n("Drifting snow");
        case 38:
            return i18n("Blowing snow");
        case 39:
            return i18n("Heavy blowing snow");
        case 45:
            return i18n("Fog");
        case 48:
            return i18n("Rime fog");
        case 51:
            return i18n("Light drizzle");
        case 53:
            return i18n("Drizzle");
        case 55:
            return i18n("Heavy drizzle");
        case 56:
            return i18n("Light freezing drizzle");
        case 57:
            return i18n("Freezing drizzle");
        case 61:
            return i18n("Light rain");
        case 63:
            return i18n("Rain");
        case 65:
            return i18n("Heavy rain");
        case 66:
            return i18n("Light freezing rain");
        case 67:
            return i18n("Freezing rain");
        case 68:
            return i18n("Light rain and snow");
        case 69:
            return i18n("Rain and snow");
        case 71:
            return i18n("Light snow");
        case 73:
            return i18n("Snow");
        case 75:
            return i18n("Heavy snow");
        case 77:
            return i18n("Snow grains");
        case 76:
            return i18n("Ice crystals");
        case 78:
            return i18n("Snow crystals");
        case 79:
            return i18n("Ice pellets");
        case 80:
            return i18n("Light showers");
        case 81:
            return i18n("Showers");
        case 82:
            return i18n("Heavy showers");
        case 83:
            return i18n("Light rain and snow showers");
        case 84:
            return i18n("Rain and snow showers");
        case 85:
            return i18n("Light snow showers");
        case 86:
            return i18n("Snow showers");
        case 87:
            return i18n("Light snow pellet showers");
        case 88:
            return i18n("Snow pellet showers");
        case 89:
            return i18n("Light hail showers");
        case 90:
            return i18n("Hail showers");
        case 95:
            return i18n("Thunderstorm");
        case 97:
            return i18n("Heavy thunderstorm");
        case 98:
            return i18n("Thunderstorm with dust storm");
        case 96:
            return i18n("Thunderstorm with hail");
        case 99:
            return i18n("Heavy thunderstorm with hail");
        default:
            return i18n("Partly cloudy");
        }
    }

    /** Returns the condition icon SVG stem for a weather code + night flag. */
    function _conditionSvgStem(code, night) {
        return IconResolver._conditionSvgStem(code, night);
    }

    // Icons base directory - resolved once so it works in all contexts
    readonly property string _iconsBaseDir: Qt.resolvedUrl("../icons/") + ""

    // Ticks once a minute. moonPhaseLabel()/moonPhaseGlyph()/_moonUpcoming()
    // below depend only on new Date() - unlike isNightTime() they don't
    // even have sunrise/sunset text to fall back on for a once-a-day
    // self-heal, so a live binding built directly on one of them (e.g. a
    // panel chip in CompactView.qml, or DetailsView.qml's moon phase card)
    // would otherwise freeze at whatever value was first evaluated and
    // never change again for the rest of the session. Referencing this
    // property first gives such bindings a real, changing QML dependency.
    property int _nowTick: 0
    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root._nowTick = (new Date()).getTime()
    }

    /** True when `ds` ("yyyy-MM-dd") is today's date - on this computer's calendar, or on the
     *  forecast location's calendar when its UTC offset is known. Providers disagree on which
     *  calendar their day keys use (OpenWeather groups by the computer's local date, Open-Meteo
     *  by the location's), so either one counts. An offset of 0 may just mean "not supplied"
     *  (several providers emit 0 as a placeholder), so it is not used to build a second date. */
    function isTodayDateStr(ds) {
        void (_nowTick);   // re-evaluate bindings as the clock passes midnight
        if (!ds)
            return false;
        var key = String(ds).substring(0, 10);
        var now = new Date();
        if (key === Qt.formatDate(now, "yyyy-MM-dd"))
            return true;
        var off = locationUtcOffsetMins;
        if (off) {
            var l = new Date(now.getTime() + off * 60000);
            var lk = l.getUTCFullYear() + "-" + ("0" + (l.getUTCMonth() + 1)).slice(-2) + "-" + ("0" + l.getUTCDate()).slice(-2);
            if (key === lk)
                return true;
        }
        return false;
    }

    /** True when daily forecast row `di` really is today's. Row 0 is normally today, but it can be
     *  tomorrow (OpenWeather has no slot left for today in the late evening) or yesterday
     *  (StormGlass starts at midnight UTC). An undated row 0 keeps the old "first row = today". */
    function isDailyRowToday(di) {
        var row = dailyData ? dailyData[di] : null;
        if (!row)
            return false;
        return row.dateStr ? isTodayDateStr(row.dateStr) : di === 0;
    }

    function getSimpleModeIconSource() {
        var theme = Plasmoid.configuration.panelIconTheme || "wi-font";
        var code = weatherCode;
        var night = isNightTime();
        var style = Plasmoid.configuration.panelSimpleIconStyle || "symbolic";
        // Custom style: use per-condition custom icons from panelCustomIcons
        if (style === "custom") {
            var customMap = {};
            var raw = Plasmoid.configuration.panelCustomIcons || "";
            if (raw.length > 0) {
                raw.split(";").forEach(function (pair) {
                    var kv = pair.split("=");
                    if (kv.length === 2 && kv[0].trim().length > 0)
                        customMap[kv[0].trim()] = kv[1].trim();
                });
            }
            if (customMap["condition-custom"] === "1") {
                var condKey = _resolveConditionKey(code, night);
                if (condKey in customMap && customMap[condKey].length > 0)
                    return customMap[condKey];
            }
            return W.weatherCodeToIcon(code, night);
        }
        // Bundled SVG themes: the style itself names the folder under contents/icons/.
        // There is one SVG per icon (no size folders): it is vector artwork and
        // Kirigami.Icon sizes the result itself.
        if (style === "symbolic-bundled" || style === "flat-color" || style === "3d-oxygen" || style === "meteocons") {
            var bundledTheme = (style === "symbolic-bundled") ? "symbolic" : style;
            return IconResolver.svgUrl(IconResolver._conditionSvgStem(code, night), 32, _iconsBaseDir, bundledTheme);
        }
        if (style === "colorful" || theme === "kde" || theme === "custom")
            return W.weatherCodeToIcon(code, night);
        var iconSz = Plasmoid.configuration.panelIconSize || 22;
        var resolvedTheme = (theme === "symbolic" && Plasmoid.configuration.panelSymbolicVariant === "light") ? "symbolic-light" : theme;
        return IconResolver.svgUrl(IconResolver._conditionSvgStem(code, night), iconSz, _iconsBaseDir, resolvedTheme);
    }

    function getMultilineModeIconSource() {
        var code = weatherCode;
        var night = isNightTime();
        var style = Plasmoid.configuration.panelMultilineIconStyle || "colorful";
        if (style === "custom") {
            var customMap = {};
            var raw = Plasmoid.configuration.panelCustomIcons || "";
            if (raw.length > 0) {
                raw.split(";").forEach(function (pair) {
                    var kv = pair.split("=");
                    if (kv.length === 2 && kv[0].trim().length > 0)
                        customMap[kv[0].trim()] = kv[1].trim();
                });
            }
            if (customMap["condition-custom"] === "1") {
                var condKey = _resolveConditionKey(code, night);
                if (condKey in customMap && customMap[condKey].length > 0)
                    return customMap[condKey];
            }
            return W.weatherCodeToIcon(code, night);
        }
        return W.weatherCodeToIcon(code, night);
    }

    /**
     * Weather Icons font glyph for a condition. Any WMO 4677 code (0-99) is
     * folded onto the codes the widget knows first (W.wmoCanonicalCode).
     */
    function _conditionGlyph(code, night) {
        var c = W.wmoCanonicalCode(code);
        if (c === 0)
            return night ? "\uF02E" : "\uF00D";
        if (c === 1 || c === 2)
            return night ? "\uF086" : "\uF002";
        if (c === 3)
            return "\uF013";
        if (c === 4)
            return "\uF062";                   // wi-smoke
        if (c === 5 || c === 10 || c === 45 || c === 48)
            return "\uF014";                   // wi-fog (haze, mist, fog, rime fog)
        if (c === 6)
            return "\uF063";                   // wi-dust
        if (c === 7 || c === 9)
            return "\uF082";                   // wi-sandstorm
        if (c === 13)
            return "\uF016";                   // wi-lightning
        if (c === 14)
            return "\uF01C";                   // wi-sprinkle
        if (c === 18)
            return "\uF050";                   // wi-strong-wind
        if (c === 19)
            return "\uF056";                   // wi-tornado
        if (c === 76 || c === 78)
            return "\uF076";                   // wi-snowflake-cold
        if (c === 36 || c === 38 || c === 39 || c === 71 || c === 73 || c === 75 || c === 77 || c === 85 || c === 86)
            return "\uF064";                   // snow
        if (c === 56 || c === 57 || c === 66 || c === 67 || c === 68 || c === 69 || c === 83 || c === 84)
            return "\uF017";                   // wi-rain-mix (freezing rain, rain and snow)
        if (c === 79)
            return "\uF0B5";                   // wi-sleet (ice pellets)
        if (c === 87 || c === 88 || c === 89 || c === 90)
            return "\uF015";                   // wi-hail
        if (c >= 95 && c <= 99)
            return "\uF01E";                   // wi-thunderstorm
        if ((c >= 51 && c <= 65) || (c >= 80 && c <= 82))
            return night ? "\uF028" : "\uF019";
        return "\uF041";
    }

    function getSimpleModeIconChar() {
        return _conditionGlyph(weatherCode, isNightTime());
    }

    function isNightTime() {
        // _nowTick (added alongside the fix below): the comment beneath
        // this already correctly diagnosed "this only runs when something
        // explicitly triggers a recompute rather than continuously" as the
        // cause of the stuck-until-refresh symptom - but treated it as
        // unfixable overhead. Referencing _nowTick here fixes that: any
        // live binding that calls isNightTime() directly (several exist in
        // CompactView.qml's panel/tray icons) now gets new Date() as a
        // real, continuously-ticking QML dependency instead of only the
        // sunrise/sunset text's once-a-day one.
        void (_nowTick);
        // Derive from sunrise/sunset first. This is what the forecast strip
        // already does when it picks its own icons (ForecastView.qml), so
        // going through the same route keeps the condition icon and the
        // forecast below it in agreement. Trusting the provider's day/night
        // flag ahead of these is what let BBC's `isNight` put a moon on a
        // sunny afternoon while the forecast right underneath showed suns.
        //
        // "now" has to be the TARGET LOCATION's own local clock, not the
        // device's - sunriseTimeText/sunsetTimeText are already
        // location-local "HH:mm" strings (WeatherService fetches them with
        // an explicit timezone= param), so comparing them against the
        // device's own system time silently breaks the moment the two
        // zones diverge. Barely noticeable switching between nearby
        // cities, but badly wrong for far-away ones (e.g. Sofia →
        // Antarctica, ~10-13h apart) - it can flip day/night outright.
        // And because this only runs when something explicitly triggers a
        // recompute rather than continuously, the wrong result then sits
        // there looking "stuck" until a manual refresh happens to be
        // issued at a moment where the mismatch is less visible, giving
        // the impression that only the refresh button "fixes" it.
        // DetailsView already solves this the same way for its sun/moon
        // widgets via SunPath.nowMinsAt(locationUtcOffsetMins); reuse that
        // here instead of re-deriving the math.
        var nowMins = SunPath.nowMinsAt(locationUtcOffsetMins);
        function parseMins(t) {
            if (!t || t === "--")
                return -1;
            var p = t.split(":");
            return (p.length < 2) ? -1 : parseInt(p[0]) * 60 + parseInt(p[1]);
        }
        var rise = parseMins(sunriseTimeText);
        var set_ = parseMins(sunsetTimeText);
        if (rise >= 0 && set_ >= 0)
            return nowMins < rise || nowMins >= set_;
        // Fallback: the API-reported is_day flag, which is still the only
        // thing available on first load, before the sunrise/sunset strings
        // have been populated.
        if (isDay >= 0)
            return isDay === 0;
        return false;
    }

    // ══════════════════════════════════════════════════════════════════════
    // Moon phase helpers  (i18n wrapping for labels done here)
    // ══════════════════════════════════════════════════════════════════════

    function moonPhaseLabel() {
        void (_nowTick);
        // Each string is a literal so xgettext can extract all 8 translations.
        // moonPhaseNameKey() returns the English key; we map it here.
        var key = Moon.moonPhaseNameKey(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
        if (key === "New Moon")
            return i18n("New Moon");
        if (key === "Waxing Crescent")
            return i18n("Waxing Crescent");
        if (key === "First Quarter")
            return i18n("First Quarter");
        if (key === "Waxing Gibbous")
            return i18n("Waxing Gibbous");
        if (key === "Full Moon")
            return i18n("Full Moon");
        if (key === "Waning Gibbous")
            return i18n("Waning Gibbous");
        if (key === "Last Quarter")
            return i18n("Last Quarter");
        if (key === "Waning Crescent")
            return i18n("Waning Crescent");
        return key; // fallback: untranslated (should never be reached)
    }

    function moonPhaseGlyph() {
        void (_nowTick);
        return Moon.moonPhaseFontIcon(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
    }

    /** Compute moonrise / moonset using suncalc.js and update root properties */
    function _computeMoonTimes() {
        var lat = Plasmoid.configuration.latitude;
        var lon = Plasmoid.configuration.longitude;
        if (isNaN(lat) || isNaN(lon) || (lat === 0 && lon === 0)) {
            moonriseTimeText = "--";
            moonsetTimeText = "--";
            return;
        }
        var t = SC.getMoonTimes(new Date(), lat, lon, locationUtcOffsetMins);
        moonriseTimeText = t.rise || "--";
        moonsetTimeText = t.set || "--";
    }

    onWeatherAlertsChanged: {
        Dbg.mark("Alerts", "alerts updated", (weatherAlerts ? weatherAlerts.length : 0) + " active alert(s)" + (weatherAlerts && weatherAlerts.length > 0 ? ": " + weatherAlerts.map(function (a) {
                return (a.headline || a.event || "?") + " [" + (a.severity || a.color || "?") + "]";
            }).join("; ") : ""));
        _evaluateNotifications();
    }
    onDailyDataChanged: _evaluateNotifications()
    onUvIndexChanged: _evaluateNotifications()
    onSpaceWeatherChanged: {
        Dbg.mark("Space Weather", "space-weather data updated", Dbg.shape(spaceWeather, 300));
        _evaluateNotifications();
    }

    onLoadingChanged: {
        if (!loading) {
            weatherService._safetyTimer.stop();
            if (weatherData && !isNaN(weatherData.temperatureC))
                _computeMoonTimes();
            // The rain/snow/tomorrow window is re-fetched right away only when something changed
            // that it depends on (a manual refresh, or the refresh ended up on another provider
            // than the one the window came from). Otherwise it stays on its own schedule (the
            // refresh interval, checked every 30 s) instead of asking for the same hours again
            // after every refresh.
            var _manualRefresh = _manualRefreshPending;
            _manualRefreshPending = false;
            var _provChanged = _notificationHourlyProvUsed !== _effectiveHourlyProvider();
            if ((_manualRefresh || _provChanged) && hasSelectedTown && (_notificationTypeEnabled("rain") || _notificationTypeEnabled("snow") || _notificationTypeEnabled("tomorrow")))
                Dbg.log("Hourly", "refresh finished → re-fetching the notification hours now (" + (_manualRefresh ? "manual refresh" : "provider is now '" + _effectiveHourlyProvider() + "'") + ")");
            _refreshNotificationRainWindowIfNeeded(_manualRefresh || _provChanged);
            _evaluateNotifications();
        }
    }

    // ══════════════════════════════════════════════════════════════════════
    // Panel item helpers - used by CompactView to build panel chips
    // ══════════════════════════════════════════════════════════════════════

    function parseSunTimeMins(t) {
        if (!t || t === "--")
            return -1;
        var p = t.split(":");
        return (p.length < 2) ? -1 : parseInt(p[0]) * 60 + parseInt(p[1]);
    }

    /**
     * Re-formats an internal "HH:mm" (24 h) string with the global time format
     * (Settings → Misc → Date and Time; "Region default" = the system's short
     * time format, e.g. "h:mm AP" or "HH:mm").  A synthetic Date lets
     * Qt.formatTime apply it without any manual AM/PM logic.
     */
    function formatTimeForDisplay(hhmmStr) {
        if (!hhmmStr || hhmmStr === "--")
            return "--";
        var parts = hhmmStr.split(":");
        if (parts.length < 2)
            return hhmmStr;
        var h = parseInt(parts[0], 10);
        var m = parseInt(parts[1], 10);
        if (isNaN(h) || isNaN(m))
            return hhmmStr;
        var d = new Date();
        d.setHours(h, m, 0, 0);
        return formatTimeObj(d);
    }

    function parsePanelItemIcons() {
        return ConfigUtils.parseBoolMap(Plasmoid.configuration.panelItemIcons || "");
    }

    /** Returns the wi-font glyph (or Kirigami icon name) for a panel chip */
    function panelItemGlyph(tok) {
        if (tok === "temperature")
            return "\uF055";        // wi-thermometer
        if (tok === "feelslike")
            return "\uF055";        // wi-thermometer
        if (tok === "humidity")
            return "\uF07A";        // wi-humidity
        if (tok === "pressure")
            return "\uF079";        // wi-barometer
        if (tok === "location")
            return "\uF0B1";       // wi-direction (F0B1)
        if (tok === "moonphase") {
            var mm = Plasmoid.configuration.panelMoonPhaseMode || "full";
            if (mm === "moonrise")
                return "\uF0C9";
            if (mm === "moonset")
                return "\uF0CA";
            if (mm === "upcoming-times")
                return _moonUpcoming() === "rise" ? "\uF0C9" : "\uF0CA";
            return moonPhaseGlyph();
        }
        if (tok === "moonphase-moonrise")
            return "\uF0C9";
        if (tok === "moonphase-moonset")
            return "\uF0CA";
        if (tok === "wind")
            return W.windDirectionGlyph(windDirection);
        if (tok === "condition")
            return _conditionGlyph(weatherCode, isNightTime());
        if (tok === "suntimes") {
            var mode = Plasmoid.configuration.panelSunTimesMode || "upcoming";
            if (mode === "sunset")
                return "\uF052";
            var nowMins = (new Date()).getHours() * 60 + (new Date()).getMinutes();
            var riseMins = parseSunTimeMins(sunriseTimeText);
            var setMins = parseSunTimeMins(sunsetTimeText);
            if (mode === "upcoming") {
                if (riseMins >= 0 && nowMins < riseMins)
                    return "\uF051";
                if (setMins >= 0 && nowMins < setMins)
                    return "\uF052";
            }
            return "\uF051";
        }
        if (tok === "preciprate")
            return "\uF04E";        // wi-sprinkle (rain drop)
        if (tok === "precipsum")
            return "\uF07C";
        if (tok === "uvindex")
            return "\uF072";        // wi-hot
        if (tok === "airquality")
            return "\uF074";        // wi-smog
        if (tok === "pollen")
            return "\uF082";        // wi-sandstorm
        if (tok === "spaceweather")
            return "\uF06E";        // wi-solar-eclipse
        if (tok === "alerts") {
            var pa = primaryAlert();
            if (pa)
                return alertTypeGlyph(pa.awarenessType || 0);
            return "\uF0CE";        // wi-gale-warning (flag)
        }
        if (tok === "snowcover")
            return "\uF076";        // wi-snowflake-cold
        if (tok === "datetime")
            return "\uF08C";        // wi-time-3
        return "";
    }

    // ─────────────────────────────────────────────────────────────────────────
    // panelItemIconInfo(tok) - returns { type, source } for the active icon theme
    //
    //   type: "wi"       → wi-font glyph char (Text element)
    //         "kirigami" → Kirigami icon name
    //         "svg"      → resolved URL of an SVG in contents/icons/<theme>/
    //         "kde"      → KDE system icon name (Kirigami.Icon, may be missing)
    //
    // SVG file name convention (files must exist under contents/icons/<theme>/):
    //   thermometer.svg  humidity.svg  barometer.svg  wind.svg
    //   sunrise.svg  sunset.svg  location.svg
    //   condition-<code>.svg  (e.g. condition-0.svg for clear sky)
    //   moon-<phase>.svg  (e.g. wi-moon-alt-full.svg)
    // ─────────────────────────────────────────────────────────────────────────
    function panelItemIconInfo(tok) {
        var theme = Plasmoid.configuration.panelIconTheme || "wi-font";

        // ── Font icons (default) ──────────────────────────────────────────────
        if (theme === "wi-font") {
            var g = panelItemGlyph(tok);
            return {
                type: "wi",
                source: g,
                svgFallback: "",
                isMask: false
            };
        }

        // ── Custom icon theme - user picks each icon individually ────────────
        if (theme === "custom") {
            var customMap = {};
            var raw = Plasmoid.configuration.panelCustomIcons || "";
            if (raw.length > 0) {
                raw.split(";").forEach(function (pair) {
                    var kv = pair.split("=");
                    if (kv.length === 2 && kv[0].trim().length > 0)
                        customMap[kv[0].trim()] = kv[1].trim();
                });
            }
            var defaults = {
                condition: W.weatherCodeToIcon(weatherCode, isNightTime()),
                temperature: "thermometer",
                feelslike: "thermometer",
                humidity: "weather-showers",
                pressure: "weather-overcast",
                wind: "weather-windy",
                moonphase: "weather-clear-night",
                location: "mark-location",
                preciprate: "weather-showers",
                precipsum: "flood",
                uvindex: "weather-clear",
                airquality: "weather-many-clouds",
                pollen: "sandstorm",
                spaceweather: "stars",
                alerts: "weather-storm",
                snowcover: "weather-snow-scattered"
            };

            if (tok === "condition") {
                if (customMap["condition-custom"] === "1") {
                    var code2 = weatherCode;
                    var night2 = isNightTime();
                    var condKey = _resolveConditionKey(code2, night2);
                    var fallback2 = W.weatherCodeToIcon(code2, night2);
                    var condSaved2 = (condKey in customMap && customMap[condKey].length > 0) ? customMap[condKey] : fallback2;
                    return {
                        type: "kde",
                        source: condSaved2,
                        svgFallback: "",
                        isMask: false
                    };
                }
                return {
                    type: "kde",
                    source: W.weatherCodeToIcon(weatherCode, isNightTime()),
                    svgFallback: "",
                    isMask: false
                };
            }

            if (tok === "suntimes") {
                var mode2 = Plasmoid.configuration.panelSunTimesMode || "upcoming";
                var nowM2 = (new Date()).getHours() * 60 + (new Date()).getMinutes();
                var riseM2 = parseSunTimeMins(sunriseTimeText);
                var setM2 = parseSunTimeMins(sunsetTimeText);
                var useSet2 = (mode2 === "sunset") || (mode2 === "upcoming" && riseM2 >= 0 && nowM2 >= riseM2 && (setM2 < 0 || nowM2 < setM2));
                var sunKey2 = useSet2 ? "suntimes-sunset" : "suntimes-sunrise";
                var sunDef2 = useSet2 ? "weather-sunset" : "weather-sunrise";
                var sunSaved2 = (sunKey2 in customMap && customMap[sunKey2].length > 0) ? customMap[sunKey2] : sunDef2;
                return {
                    type: "kde",
                    source: sunSaved2,
                    svgFallback: "",
                    isMask: false
                };
            }

            if (tok === "moonphase" || tok === "moonphase-moonrise" || tok === "moonphase-moonset") {
                if (tok === "moonphase-moonrise") {
                    var mrSaved = (("moonrise" in customMap) && customMap["moonrise"].length > 0) ? customMap["moonrise"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: mrSaved,
                        svgFallback: "",
                        isMask: false
                    };
                }
                if (tok === "moonphase-moonset") {
                    var msSaved = (("moonset" in customMap) && customMap["moonset"].length > 0) ? customMap["moonset"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: msSaved,
                        svgFallback: "",
                        isMask: false
                    };
                }
                var mm2 = Plasmoid.configuration.panelMoonPhaseMode || "full";
                if (mm2 === "moonrise") {
                    var mrS2 = (("moonrise" in customMap) && customMap["moonrise"].length > 0) ? customMap["moonrise"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: mrS2,
                        svgFallback: "",
                        isMask: false
                    };
                }
                if (mm2 === "moonset") {
                    var msS2 = (("moonset" in customMap) && customMap["moonset"].length > 0) ? customMap["moonset"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: msS2,
                        svgFallback: "",
                        isMask: false
                    };
                }
                if (mm2 === "upcoming-times") {
                    var utKey = _moonUpcoming() === "rise" ? "moonrise" : "moonset";
                    var utSaved = ((utKey in customMap) && customMap[utKey].length > 0) ? customMap[utKey] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: utSaved,
                        svgFallback: "",
                        isMask: false
                    };
                }
                // Phase-showing modes: use bundled SVG moon phase icon
                var iconSzC = Plasmoid.configuration.panelIconSize || 22;
                var moonStemC = Moon.moonPhaseSvgStem(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
                return IconResolver.resolveMoonPhase(moonStemC, iconSzC, _iconsBaseDir, "flat-color");
            }

            var iconName = (tok in customMap && customMap[tok].length > 0) ? customMap[tok] : (tok in defaults ? defaults[tok] : "");
            return {
                type: "kde",
                source: iconName,
                svgFallback: "",
                isMask: false
            };
        }

        // ── KDE / SVG themes - unified via IconResolver ──────────────────────
        // KDE theme: KDE icon primary, symbolic SVG fallback.
        // SVG themes: SVG primary, KDE fallback.
        // KDE theme: KDE primary, symbolic SVG fallback (handled by IconResolver).
        var iconSz = Plasmoid.configuration.panelIconSize || 22;
        var svgTheme = (theme === "symbolic" && Plasmoid.configuration.panelSymbolicVariant === "light") ? "symbolic-light" : theme;

        // Dynamic items: condition, suntimes, moonphase
        if (tok === "condition")
            return IconResolver.resolveCondition(weatherCode, isNightTime(), iconSz, _iconsBaseDir, svgTheme);

        if (tok === "suntimes") {
            var sunTok = _resolveSuntimesTok();
            return IconResolver.resolve(sunTok, iconSz, _iconsBaseDir, svgTheme);
        }

        if (tok === "moonphase" || tok === "moonphase-moonrise" || tok === "moonphase-moonset") {
            if (tok === "moonphase-moonrise")
                return IconResolver.resolve("moonrise", iconSz, _iconsBaseDir, svgTheme);
            if (tok === "moonphase-moonset")
                return IconResolver.resolve("moonset", iconSz, _iconsBaseDir, svgTheme);
            var mm3 = Plasmoid.configuration.panelMoonPhaseMode || "full";
            if (mm3 === "moonrise")
                return IconResolver.resolve("moonrise", iconSz, _iconsBaseDir, svgTheme);
            if (mm3 === "moonset")
                return IconResolver.resolve("moonset", iconSz, _iconsBaseDir, svgTheme);
            if (mm3 === "upcoming-times")
                return IconResolver.resolve(_moonUpcoming() === "rise" ? "moonrise" : "moonset", iconSz, _iconsBaseDir, svgTheme);
            var moonStem = Moon.moonPhaseSvgStem(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
            return IconResolver.resolveMoonPhase(moonStem, iconSz, _iconsBaseDir, svgTheme);
        }

        // Meteocons wind item: directional compass icon (static for all other themes)
        if (tok === "wind")
            return IconResolver.resolveWindDirection(W.windDirectionCompassStem(windDirection), iconSz, _iconsBaseDir, svgTheme);

        // Standard items: temperature, humidity, pressure, wind, location, etc.
        return IconResolver.resolve(tok, iconSz, _iconsBaseDir, svgTheme);
    }

    /** Determines whether to show sunrise or sunset for suntimes panel item */
    function _resolveSuntimesTok() {
        var mode = Plasmoid.configuration.panelSunTimesMode || "upcoming";
        if (mode === "sunset")
            return "suntimes-sunset";
        if (mode === "sunrise")
            return "suntimes-sunrise";
        if (mode === "both")
            return "suntimes-sunrise"; // CompactView handles both-mode split
        // "upcoming": pick based on current time
        var nowM = (new Date()).getHours() * 60 + (new Date()).getMinutes();
        var riseM = parseSunTimeMins(sunriseTimeText);
        var setM = parseSunTimeMins(sunsetTimeText);
        var useSet = (riseM >= 0 && nowM >= riseM && (setM < 0 || nowM < setM));
        return useSet ? "suntimes-sunset" : "suntimes-sunrise";
    }

    /** Returns "rise" or "set" depending on which moon event is next */
    function _moonUpcoming() {
        void (_nowTick);
        // Location-local "now", same as isNightTime() - was previously the
        // device's own getHours()/getMinutes(), which is wrong once the
        // configured location is in a different timezone than the device.
        var nowM = SunPath.nowMinsAt(locationUtcOffsetMins);
        var riseM = parseSunTimeMins(moonriseTimeText);
        var setM = parseSunTimeMins(moonsetTimeText);
        if (riseM >= 0 && nowM < riseM)
            return "rise";
        if (setM >= 0 && nowM < setM)
            return "set";
        return "rise";
    }

    /** Maps a WMO code + night flag to a condition custom icon key.
     *  Delegates to ConfigUtils.resolveConditionKey() - single source of truth. */
    function _resolveConditionKey(code, night) {
        return ConfigUtils.resolveConditionKey(code, night);
    }

    /** Returns the display text for a panel chip */
    function panelItemTextOnly(tok) {
        var mode = Plasmoid.configuration.panelSunTimesMode || "upcoming";
        if (tok === "location")
            return (_locName() || "").split(",")[0].trim();
        if (tok === "temperature")
            return tempValue(temperatureC);
        if (tok === "condition")
            return weatherCodeToText(weatherCode, isNightTime());
        if (tok === "wind")
            return windValue(windKmh);
        if (tok === "feelslike")
            return tempValue(apparentC);
        if (tok === "humidity")
            return isNaN(humidityPercent) ? "--" : Math.round(humidityPercent) + "%";
        if (tok === "pressure")
            return pressureValue(pressureHpa);
        if (tok === "moonphase" || tok === "moonphase-moonrise" || tok === "moonphase-moonset") {
            if (tok === "moonphase-moonrise")
                return formatTimeForDisplay(moonriseTimeText);
            if (tok === "moonphase-moonset")
                return formatTimeForDisplay(moonsetTimeText);
            var mm = Plasmoid.configuration.panelMoonPhaseMode || "full";
            if (mm === "phase")
                return moonPhaseLabel();
            if (mm === "moonrise")
                return formatTimeForDisplay(moonriseTimeText);
            if (mm === "moonset")
                return formatTimeForDisplay(moonsetTimeText);
            if (mm === "upcoming-times")
                return _moonUpcoming() === "rise" ? formatTimeForDisplay(moonriseTimeText) : formatTimeForDisplay(moonsetTimeText);
            // "full", "upcoming", "times" - main chip shows phase label; CompactView handles multi-chip
            return moonPhaseLabel();
        }
        if (tok === "suntimes") {
            var nowMins = (new Date()).getHours() * 60 + (new Date()).getMinutes();
            var riseMins = parseSunTimeMins(sunriseTimeText);
            var setMins = parseSunTimeMins(sunsetTimeText);
            if (mode === "upcoming") {
                if (riseMins >= 0 && nowMins < riseMins)
                    return formatTimeForDisplay(sunriseTimeText);
                if (setMins >= 0 && nowMins < setMins)
                    return formatTimeForDisplay(sunsetTimeText);
                return formatTimeForDisplay(sunriseTimeText);
            }
            if (mode === "sunrise")
                return formatTimeForDisplay(sunriseTimeText);
            if (mode === "sunset")
                return formatTimeForDisplay(sunsetTimeText);
            return formatTimeForDisplay(sunriseTimeText) + " / " + formatTimeForDisplay(sunsetTimeText);
        }
        if (tok === "preciprate")
            return precipValue(precipMmh);
        if (tok === "precipsum")
            return precipSumText(precipSumMm);
        if (tok === "uvindex")
            return uvIndexText(uvIndex);
        if (tok === "airquality")
            return airQualityText();
        if (tok === "pollen")
            return pollenText();
        if (tok === "spaceweather")
            return spaceWeatherText();
        if (tok === "alerts")
            return alertsText();
        if (tok === "snowcover")
            return snowDepthText(snowDepthCm);
        if (tok === "datetime")
            return formatDateTimeNow(false);
        return "";
    }

    // ══════════════════════════════════════════════════════════════════════
    // Font helper - sub-views call weatherRoot.wf(px, bold)
    // ══════════════════════════════════════════════════════════════════════

    function wf(pixelSize, bold) {
        if (Plasmoid.configuration.useSystemFont)
            return Qt.font({
                bold: bold || false
            });
        return Qt.font({
            family: Plasmoid.configuration.fontFamily || "sans-serif",
            pixelSize: Plasmoid.configuration.fontSize ? Plasmoid.configuration.fontSize + (pixelSize - 11) : pixelSize,
            bold: (Plasmoid.configuration.fontBold || bold) || false
        });
    }

    // wpf() - panel-specific font (uses panelUseSystemFont / panelFontFamily / panelFontBold).
    // The pixelSize parameter is always used as-is (multiline derives it from row height;
    // single-line passes panelFontPx which already incorporates panelFontSize).
    // wpf() - panel font; in manual mode converts stored pointSize to pixelSize.
    // Platform.FontDialog returns pointSize; Qt.font() needs pixelSize.
    // Standard 96 dpi conversion: 1pt = 4/3 px.
    function wpf(pixelSize, bold) {
        if (Plasmoid.configuration.panelUseSystemFont)
            return Qt.font({
                pixelSize: pixelSize,
                bold: bold || false
            });
        var savedPt = Plasmoid.configuration.panelFontSize || 0;
        var usePx = (savedPt > 0) ? Math.round(savedPt * 4 / 3) : pixelSize;
        return Qt.font({
            family: Plasmoid.configuration.panelFontFamily || Kirigami.Theme.defaultFont.family,
            pixelSize: usePx,
            bold: (Plasmoid.configuration.panelFontBold || bold) || false
        });
    }

    // ══════════════════════════════════════════════════════════════════════
    // Navigation helpers
    // ══════════════════════════════════════════════════════════════════════

    function openLocationSettings() {
        var action = Plasmoid.internalAction("configure");
        if (action)
            action.trigger();
    }

    // ══════════════════════════════════════════════════════════════════════
    // Timers
    // ══════════════════════════════════════════════════════════════════════

    // Auto-refresh weather data
    Timer {
        interval: Math.max(5, Plasmoid.configuration.refreshIntervalMinutes) * 60000
        running: Plasmoid.configuration.autoRefresh
        repeat: true
        onTriggered: {
            Dbg.log("Refresh", "auto-refresh timer fired (every " + Math.max(5, Plasmoid.configuration.refreshIntervalMinutes) + " min)");
            refreshWeather();
        }
    }

    // Notification evaluator loop. Runs every 30s so postponed alert
    // reminders (down to 1 minute) fire promptly; the hourly rain/tomorrow
    // data fetch inside _refreshNotificationRainWindowIfNeeded is separately
    // throttled to refreshIntervalMinutes, so this doesn't add extra requests.
    Timer {
        interval: 30000
        running: true
        repeat: true
        onTriggered: {
            _refreshNotificationRainWindowIfNeeded(false);
            _evaluateNotifications();
        }
    }

    // Config-change debounce - coalesces rapid-fire signals that occur when
    // KDE KCM applies all cfg_ values at once on Apply/OK.  latitude, longitude,
    // timezone and locationName are written to Plasmoid.configuration one by one;
    // each triggers onXxxChanged → without debouncing, refreshWeather() fires
    // with only the first value updated (e.g. lat written, lon still 0) which
    // sends a bad API request and shows garbage data.  The 350 ms window allows
    // all config keys to settle before a single real refresh is performed.
    // _pendingRainWindowRefresh piggybacks the same settling window: calling
    // _refreshNotificationRainWindowIfNeeded() directly from the individual
    // onLatitudeChanged/onLongitudeChanged handlers (as a previous version
    // did) reads service.latitude/longitude before both have been written,
    // fetching hourly data for a mismatched old/new coordinate pair - so the
    // rain/upcoming-hours notification silently has no data after a location
    // switch. Deferring it here guarantees coordinates have settled first.
    property bool _pendingRainWindowRefresh: false
    property bool _pendingFullRefresh: false
    property bool _pendingAqiOnlyRefresh: false
    function _scheduleAqiSettingsRefresh() {
        weatherService.invalidateAqiRequests();
        _pendingAqiOnlyRefresh = true;
        if (Plasmoid.configuration.weatherProvider !== "pirateWeather")
            _pendingFullRefresh = true;
        refreshDebounce.restart();
    }
    Timer {
        id: refreshDebounce
        interval: 600
        repeat: false
        onTriggered: {
            var aqOnly = root._pendingAqiOnlyRefresh && !root._pendingFullRefresh
                && Plasmoid.configuration.weatherProvider === "pirateWeather";
            root._pendingAqiOnlyRefresh = false;
            root._pendingFullRefresh = false;
            if (aqOnly) {
                Dbg.log("Refresh", "air-quality settings settled → refreshing Pirate Weather AQ only");
                weatherService.refreshPirateWeatherAirQuality();
            } else {
                Dbg.log("Refresh", "settings/location settled (debounce done or skipped) → refreshing");
                refreshWeather();
            }
            if (root._pendingRainWindowRefresh) {
                root._pendingRainWindowRefresh = false;
                root._refreshNotificationRainWindowIfNeeded(true);
            }
        }
    }

    // Persists location to KConfig after popup closes - avoids blocking KConfig
    // D-Bus writes on the UI thread during the location-switch click animation.
    Timer {
        id: _locPersistTimer
        interval: 800
        repeat: false
        onTriggered: root._applyPendingLocFields()
    }

    // Panel scroll ticker removed - "scroll/cycle" mode was removed.
    // The multiline Timer in CompactView.qml handles scrolling independently.

    // ══════════════════════════════════════════════════════════════════════
    // System resume detection - refresh weather after hibernate/suspend
    // ══════════════════════════════════════════════════════════════════════

    // Heartbeat timer: detects time jumps indicating system was asleep.
    // When the system wakes from hibernate/suspend, this timer runs immediately
    // and detects that more time has passed than the interval.
    property var _lastHeartbeat: Date.now()
    Timer {
        interval: 60000  // 1 minute
        running: true
        repeat: true
        onTriggered: {
            var now = Date.now();
            var elapsed = now - root._lastHeartbeat;
            root._lastHeartbeat = now;
            // If more than 3 minutes passed since last tick, system was likely suspended
            if (elapsed > 180000) {
                Dbg.log("Refresh", "heartbeat gap of " + Math.round(elapsed / 1000) + " s → the system was probably asleep, refreshing after resume");
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
    }

    // ══════════════════════════════════════════════════════════════════════
    // Startup + config change reactions
    // ══════════════════════════════════════════════════════════════════════

    // ── Debug mode (Settings → Misc → Debug) ─────────────────────────────────
    // js/debug.js is a .pragma library, so it cannot read Plasmoid itself: this
    // pushes the setting into it, and prints the environment + the (secret-free)
    // configuration once whenever debug mode is on.
    readonly property var _debugConfigKeys: ["weatherProvider", "locationName", "latitude", "longitude", "altitude", "timezone", "countryCode", "autoDetectLocation", "forecastDays", "autoRefresh", "refreshIntervalMinutes", "openMeteoModel", "alertsProvider", "librewxrUrl", "fossAlertUrl", "aqiStandard", "unitsMode", "temperatureUnit", "widgetLayoutMode", "radarEnabled", "radarLayer", "radarKeepLoaded", "popupKeepLoaded", "keepOpen", "owApiKey", "waApiKey", "pwApiKey", "vcApiKey", "tioApiKey", "sgApiKey", "wbApiKey", "qwApiKey", "qwApiHost", "aemetApiKey"]
    function _debugBanner() {
        Dbg.environment("Startup", {
            inTray: inTray,
            formFactor: Plasmoid.formFactor,
            location: Plasmoid.location,
            shellStartupCompleted: _shellStarted,
            hasSelectedTown: hasSelectedTown
        });
        Dbg.dumpConfig("Startup", Plasmoid.configuration, _debugConfigKeys);
        Dbg.log("Startup", "API keys are never printed - only whether one is set. URLs in the log have their key/appid/token parameters removed.");
    }
    // ── GUI-thread stall detector (debug mode only, first 60 s after the widget starts) ───────
    // A 50 ms timer that fires much later than due means the GUI thread was busy: nothing ran, no
    // timer, no network reply. The report says when, for how long and what was logged just before.
    property bool _stallWatchActive: true
    property real _stallLastTickMs: 0
    Timer {
        id: _stallWatch
        interval: 50
        repeat: true
        running: Plasmoid.configuration.debugMode === true && root._stallWatchActive
        onRunningChanged: {
            if (running)
                root._stallLastTickMs = Dbg.now();
        }
        onTriggered: {
            var t = Dbg.now();
            var gap = t - root._stallLastTickMs;
            var from = root._stallLastTickMs;
            root._stallLastTickMs = t;
            if (gap - interval >= 150) {
                // lines logged right at the start of the gap are what triggered the work (a click), not proof that the thread was free
                var between = Dbg.linesBetween(from + 60, t - 60);
                var msg = "QML timers were late by ~" + (gap - interval) + " ms (from +" + from + " ms to +" + t + " ms). ";
                msg += "Debug lines logged inside it (apart from the first/last 60 ms): " + between + ". A line inside the gap does not prove the thread was free - it can be the work itself logging just before it blocks (e.g. a click opening a day).";
                Dbg.log("Stall", msg + " Last debug line before it: " + (Dbg.lastLineBefore(from) || "(none)") + " | first line after it: " + (Dbg.firstLineAfter(from) || "(none yet)"));
            }
            if (t > 60000)
                root._stallWatchActive = false;
        }
    }

    function _syncDebugMode(source) {
        // Missing key = the entry was not added to contents/config/main.xml yet, so the
        // Settings switch can never take effect. Say so once instead of staying silent.
        if (Plasmoid.configuration.debugMode === undefined)
            Dbg.warn("Debug", "config key 'debugMode' does not exist - add the <entry name=\"debugMode\" type=\"Bool\"> to contents/config/main.xml, then restart plasmashell. Debug output stays off until then.");
        var on = Plasmoid.configuration.debugMode === true;
        Dbg.setEnabled(on, source);
        if (on)
            _debugBanner();
    }

    Component.onCompleted: {
        // FIRST thing: turn debug output on (if enabled) so start-up is traced
        Dbg.mark("Startup", "main.qml root created", "Plasma has built the widget and is now running Component.onCompleted");
        _syncDebugMode("setting 'Debug mode' is on");
        // No map profile yet in this Plasma session: the settings show the
        // chosen cache size until the map (made later, its tab opened or
        // prepared on a timer) writes the size it really has.
        Plasmoid.configuration.weatherMapCacheActiveMB = 0;
        // Re-check in case the initial property binding ran before
        // containment was fully wired up.
        if (!inTray) {
            var detected = _detectInTray();
            if (detected)
                inTray = true;
        }

        // DefaultBackground: Plasma draws the standard widget frame on the desktop.
        // ConfigurableBackground: tells Plasma to show the "Show / Hide background"
        // toggle button when the widget is on the desktop in edit mode.
        // Must be set here (not as a static binding) so Plasma picks it up after
        // the component is fully live - same pattern used by Wunderground and others.
        Plasmoid.backgroundHints = PlasmaCore.Types.DefaultBackground | PlasmaCore.Types.ConfigurableBackground;
        // Populate location fields immediately from saved config (no deferral needed at startup)
        var s = Plasmoid.configuration.activeLocation || "{}";
        try {
            var o = JSON.parse(s);
            if (o && typeof o === "object") {
                root._activeLocName = o.name || "";
                root._activeLocLat = o.lat || 0;
                root._activeLocLon = o.lon || 0;
                root._activeLocTz = o.timezone || "";
                root._activeLocCC = o.countryCode || "";
                root._activeLocAlt = o.altitude !== undefined ? o.altitude : 0;
            }
        } catch (e) {}
        _updateHasSelectedTown();
        Dbg.mark("Startup", "saved location read", hasSelectedTown ? "\"" + _activeLocName + "\" (" + _activeLocLat + ", " + _activeLocLon + "), tz=" + (_activeLocTz || "auto") + ", country=" + (_activeLocCC || "?") : "none selected yet");
        _restoreWeatherCache();   // the last known weather at once, replaced by the first refresh
        _pressureHistLoad();      // earlier pressure readings, for the tendency
        Dbg.log("Startup", "first refresh scheduled in 600 ms (debounce)");
        _pendingFullRefresh = true;
        refreshDebounce.restart();
        // Timer items can stay silent for the first ~2-2.5 s after plasmashell starts (see the "Stall"
        // lines in the debug log), which would hold the first refresh back although the debounce is only
        // there to let changing settings settle. With a saved place nothing is left to settle at startup,
        // so the refresh starts on the next event-loop turn (after the cached weather has been staged);
        // the debounce timer is stopped by it, so there is no second refresh.
        if (hasSelectedTown)
            Qt.callLater(function () {
                if (!refreshDebounce.running)
                    return;
                Dbg.log("Startup", "saved place known → starting the first refresh now instead of waiting for the debounce timer");
                refreshDebounce.stop();
                refreshDebounce.triggered();
            });
        // Restore the once-per-day "already sent" keys BEFORE the first evaluation
        // so a plasmashell restart doesn't re-fire daily notifications already
        // shown today (e.g. the geomagnetic-activity summary).
        _loadNotificationSentKeys();
        _loadAlertNotificationState();
        _loadAlertTypeSettings();
        _refreshNotificationRainWindowIfNeeded(true);
        _evaluateNotifications();
        if (Plasmoid.configuration.autoDetectLocation) {
            Dbg.log("Location", "automatic location detection is ON → starting tier 1 (GeoClue2)");
            _startAutoDetect();
        }
        Dbg.mark("Startup", "main.qml Component.onCompleted finished", "everything after this is asynchronous (network, timers)");
    }

    Connections {
        target: Plasmoid.configuration
        function onDebugModeChanged() {
            root._syncDebugMode("changed in Settings");
        }
        function onActiveLocationChanged() {
            var s = Plasmoid.configuration.activeLocation || "{}";
            try {
                var o = JSON.parse(s);
                if (o && typeof o === "object") {
                    // Skip if fields already match (set by applyLocation via _applyActiveLoc)
                    if (root._activeLocLat === (o.lat || 0) && root._activeLocLon === (o.lon || 0) && root._activeLocName === (o.name || ""))
                        return;
                    root.activeLocStaged = o;
                    return;
                }
            } catch (e) {}
            root.activeLocStaged = {};
        }
        // Location/provider/timezone changes must NOT reset alert-notification
        // state: it's keyed by alert identity (fingerprint), not location, so
        // dismiss/postpone correctly survive switching locations. They also
        // must NOT clear _notificationSentKeys - that would make
        // today/tomorrow/rain/UV/space-weather notifications (deduped only by
        // date) re-fire immediately for the new location even though they
        // already fired today.
        function onLocationNameChanged() {
            Dbg.log("Refresh", "setting changed: locationName → \"" + Plasmoid.configuration.locationName + "\"" + (root._batchingLocation ? " (batched, refresh follows once)" : " → refresh scheduled"));
            root._updateHasSelectedTown();
            root.weatherAlerts = [];
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onLatitudeChanged() {
            Dbg.log("Refresh", "setting changed: latitude → " + Plasmoid.configuration.latitude + (root._batchingLocation ? " (batched)" : " → refresh scheduled"));
            root._pendingRainWindowRefresh = true;
            root.weatherAlerts = [];
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onLongitudeChanged() {
            Dbg.log("Refresh", "setting changed: longitude → " + Plasmoid.configuration.longitude + (root._batchingLocation ? " (batched)" : " → refresh scheduled"));
            root._pendingRainWindowRefresh = true;
            root.weatherAlerts = [];
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onTimezoneChanged() {
            Dbg.log("Refresh", "setting changed: timezone → " + Plasmoid.configuration.timezone);
            root._pendingRainWindowRefresh = true;
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onWeatherProviderChanged() {
            Dbg.log("Refresh", "setting changed: weather provider → " + Plasmoid.configuration.weatherProvider + " → refresh scheduled");
            root._pendingRainWindowRefresh = true;
            root._pendingFullRefresh = true;
            weatherService.invalidateAqiRequests();
            refreshDebounce.restart();
        }
        function onForecastDaysChanged() {
            Dbg.log("Refresh", "setting changed: forecast days → " + Plasmoid.configuration.forecastDays + " → refresh scheduled");
            root._pendingRainWindowRefresh = true;
            root._pendingFullRefresh = true;
            refreshDebounce.restart();
        }
        function onAqiStandardChanged() {
            Dbg.log("Refresh", "setting changed: air-quality standard → " + Plasmoid.configuration.aqiStandard + " → AQ refresh scheduled");
            root._scheduleAqiSettingsRefresh();
        }
        function onAqiShowUsChanged() {
            Dbg.log("Refresh", "setting changed: US AQI display → AQ refresh scheduled");
            root._scheduleAqiSettingsRefresh();
        }
        function onAqiShowEuChanged() {
            Dbg.log("Refresh", "setting changed: European CAQI display → AQ refresh scheduled");
            root._scheduleAqiSettingsRefresh();
        }
        function onAqiShowCaChanged() {
            Dbg.log("Refresh", "setting changed: Canadian AQHI display → AQ refresh scheduled");
            root._scheduleAqiSettingsRefresh();
        }
        // The alert language is resolved when alerts are fetched, so refetch
        // when it is changed (debounced: both keys are written on Apply).
        function onAlertsLanguageNativeChanged() {
            root._pendingFullRefresh = true;
            refreshDebounce.restart();
        }
        function onAlertsLanguageByLocationChanged() {
            root._pendingFullRefresh = true;
            refreshDebounce.restart();
        }
        // These must NOT call _resetAlertNotificationState(): that wipes the
        // dismiss/postpone state for every alert (all severities), so toggling
        // just one severity switch would re-notify every other already-
        // dismissed active alert too. Alerts excluded by _alertColorAllowed()
        // are simply skipped in _processAlertNotifications - no reset needed;
        // their dismiss state (if any) is preserved for when they're re-enabled.
        function onAlertNotificationsEnabledChanged() {
            root._evaluateNotifications();
        }
        function onAlertNotificationsYellowEnabledChanged() {
            root._evaluateNotifications();
        }
        function onAlertNotificationsOrangeEnabledChanged() {
            root._evaluateNotifications();
        }
        function onAlertNotificationsRedEnabledChanged() {
            root._evaluateNotifications();
        }
        function onAlertNotificationsRepeatEnabledChanged() {
            root._evaluateNotifications();
        }
        function onAlertNotificationsIncludeTestsChanged() {
            root._evaluateNotifications();
        }
        function onNotificationAlertsRepeatMinutesChanged() {
            root._evaluateNotifications();
        }
        function onAlertNotificationsTypeSettingsChanged() {
            root._loadAlertTypeSettings();
            root._evaluateNotifications();
        }
        function onNotificationAlertsDaysChanged() {
            root._evaluateNotifications();
        }
        function onNotificationAlertsTimesChanged() {
            root._evaluateNotifications();
        }
        // Toggling a category back ON must not immediately fire it just
        // because Apply was hit - it should stay silent until its next
        // natural occurrence. So pre-mark today's key as "already sent"
        // rather than clearing it (which would make _evaluateNotifications()
        // treat it as never-fired and send right away).
        function onNotificationTodayEnabledChanged() {
            if (Plasmoid.configuration.notificationTodayEnabled) {
                var dateKey = (root.dailyData && root.dailyData[0] && root.dailyData[0].dateStr) || Qt.formatDate(new Date(), "yyyy-MM-dd");
                root._markNotificationSentKey("today:" + dateKey);
            }
            root._evaluateNotifications();
        }
        function onNotificationTodayTimeChanged() {
            root._evaluateNotifications();
        }
        function onNotificationTomorrowEnabledChanged() {
            if (Plasmoid.configuration.notificationTomorrowEnabled) {
                var d = root.dailyData && root.dailyData[1];
                if (d && d.dateStr)
                    root._markNotificationSentKey("tomorrow:" + d.dateStr);
            }
            root._refreshNotificationRainWindowIfNeeded(true);
            root._evaluateNotifications();
        }
        function onNotificationTomorrowTimeChanged() {
            root._evaluateNotifications();
        }
        function onNotificationRainEnabledChanged() {
            if (Plasmoid.configuration.notificationRainEnabled)
                root._suppressRainNotificationOnce = true;
            root._refreshNotificationRainWindowIfNeeded(true);
            root._evaluateNotifications();
        }
        function onNotificationSnowEnabledChanged() {
            if (Plasmoid.configuration.notificationSnowEnabled)
                root._suppressSnowNotificationOnce = true;
            root._refreshNotificationRainWindowIfNeeded(true);
            root._evaluateNotifications();
        }
        function onNotificationUvEnabledChanged() {
            root._evaluateNotifications();
        }
        function onNotificationUvTimeChanged() {
            root._evaluateNotifications();
        }
        function onNotificationSpaceWeatherEnabledChanged() {
            root._evaluateNotifications();
        }
        function onNotificationSpaceWeatherTimeChanged() {
            root._evaluateNotifications();
        }
        function onPanelInfoModeChanged() {
            root.panelScrollIndex = 0;
        }
    }
}
