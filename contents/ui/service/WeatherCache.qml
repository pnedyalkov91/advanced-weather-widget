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
 * WeatherCache.qml - what the widget keeps between runs: the last weather, the hourly forecast, today's past hours
 *                    and the pressure history, so something useful is on screen at once after a restart
 *
 * Was part of main.qml; moved here unchanged except for the scope it used to inherit:
 *   weatherRoot   main.qml's root (was bare: weatherData, dailyData, hourlyData, hasSelectedTown, _locLat(), ...)
 *   service       the WeatherService (was the id `weatherService`)
 *   self          this item (was `root` in the save timer)
 *
 * main.qml owns one instance (`weatherCache`); it flushes it when the widget is destroyed.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../js/astronomy/sunpath.js" as SunPath
import "../js/core/debug.js" as Dbg

Item {
    id: self
    required property var weatherRoot
    required property var service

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
        if (typeof hpa !== "number" || !isFinite(hpa) || hpa < 800 || hpa > 1100 || !weatherRoot.hasSelectedTown)
            return;
        var c = _pressureHistObj;
        if (!c || !c.s || !_sameLocation(c.lat, c.lon)) {
            c = {
                lat: weatherRoot._locLat(),
                lon: weatherRoot._locLon(),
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
        return Math.abs(lat - weatherRoot._locLat()) <= _cacheLocTolerance && Math.abs(lon - weatherRoot._locLon()) <= _cacheLocTolerance;
    }
    // Whether the weather on screen belongs to the place that is selected now
    function _weatherDataIsForCurrentLocation() {
        return _sameLocation(_wdLat, _wdLon);
    }
    function _hhmmToMins(t) {
        return SunPath.parseMins(String(t || ""));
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
        onTriggered: self._flushCaches()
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
                if (weatherRoot.weatherData && weatherRoot.weatherData !== _cacheRestoredObj)
                    Plasmoid.configuration.weatherCache = _cacheEncode({
                        ts: _wdStamp,
                        prov: _wdProvider,
                        lat: _wdLat,
                        lon: _wdLon,
                        data: weatherRoot.weatherData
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

    // Called once at startup, before the first refresh: shows the last weather of this place
    // (at most 12 hours old) with its real age ("Updated 3 hours ago"), until fresh data replaces it.
    function _restoreWeatherCache() {
        try {
            var s = Plasmoid.configuration.weatherCache || "";
            if (!s || !weatherRoot.hasSelectedTown || weatherRoot.weatherData || weatherRoot.weatherDataStaged)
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
            service._updateTimestampMs = c.ts;
            service._updateProvider = c.prov || "";
            service._seedSunTimes(c.data, c.ts);
            weatherRoot.weatherDataStaged = c.data;
            var t = service._buildRelativeUpdateText(c.prov || "");
            if (t.length > 0)
                weatherRoot.updateText = t;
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
            lat: weatherRoot._locLat(),
            lon: weatherRoot._locLon(),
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
                lat: weatherRoot._locLat(),
                lon: weatherRoot._locLon(),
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
        if (!dateStr || !weatherRoot.hasSelectedTown)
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
        if (!dateStr || !weatherRoot.hasSelectedTown)
            return null;
        var e = _hourlyCacheEntry(dateStr);
        if (!e || e.full !== true || !e.arr || !e.arr.length)
            return null;
        return (Date.now() - e.ms) <= _hourlyFreshMs() ? e : null;
    }
    // `full` = the hours came from the complete hourly request (the one the Forecast tab makes), so
    // _hourlyCacheGetFresh may hand them to the Forecast tab instead of asking the provider again.
    function _hourlyCachePut(dateStr, arr, full) {
        if (!dateStr || !arr || !arr.length || !weatherRoot.hasSelectedTown)
            return;
        // Only the two first forecast days (today and tomorrow) are kept: it bounds the size even
        // when "expand all days" loads a whole week
        var keep = {};
        var dd = weatherRoot.dailyData;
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
        weatherRoot.hourlyData = arr;
        _hourlyApplying = false;
    }
    // The provider failed (or sent nothing) for the requested day: put the saved hours back
    function _hourlyRestoreIfEmpty() {
        if ((weatherRoot.hourlyData && weatherRoot.hourlyData.length > 0) || !_hourlyReqDate)
            return;
        var cached = _hourlyCacheGet(_hourlyReqDate);
        if (cached)
            _applyHourly(_withPastHours(_hourlyReqDate, cached));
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
        if (!arr || !arr.length || !weatherRoot.hasSelectedTown || !weatherRoot.isTodayDateStr(dateStr))
            return;
        var c = _pastHoursFind(dateStr);
        if (!c) {
            c = {
                date: dateStr,
                lat: weatherRoot._locLat(),
                lon: weatherRoot._locLon(),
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
        if (!arr || !arr.length || Plasmoid.configuration.forecastShowPastHours !== true || !weatherRoot.isTodayDateStr(dateStr))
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
}
