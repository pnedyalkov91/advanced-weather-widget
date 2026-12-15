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
 * HourlyLoader.qml - loads the hourly forecast of a day: the all-days request, the cache, the day on screen
 *
 * Was part of main.qml; moved here unchanged except for the scope it used to inherit:
 *   weatherRoot   main.qml's root (was bare: hourlyData, hasSelectedTown, _locLat(), _effectiveHourlyProvider(), ...)
 *   service       the WeatherService (was the id `weatherService`)
 *   self          this item (was `root` in the watchdog timer)
 *
 * main.qml owns one instance (`hourlyLoader`) and keeps fetchHourlyForDate / fetchHourlyForDateDirect / setHourlyResult as
 * one-line forwarders, because the views, the notifications and every provider script call them on the root.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../js/core/debug.js" as Dbg
import "../store"

Item {
    id: self
    required property var weatherRoot
    required property var service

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
        return weatherRoot._effectiveHourlyProvider() !== "openMeteo";
    }
    // A provider that never answers (a request that was dropped) must not leave later callers waiting forever
    Timer {
        id: _hourlyBulkWatchdog
        interval: 30000
        repeat: false
        onTriggered: {
            if (!self._hourlyBulkWaiters)
                return;
            Dbg.warn("Hourly", "the all-days hourly request got no answer in 30 s → giving up on it");
            self._hourlyBulkToken++;
            var w = self._hourlyBulkWaiters;
            self._hourlyBulkWaiters = null;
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
        if (!weatherRoot.hasSelectedTown || !service.canFetchHourlyAllDays())
            return null;
        var days = Math.max(1, Math.min(16, Cfg.of(Plasmoid.id).forecastDays || 7));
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
        var placeKey = weatherRoot.weatherCache._cacheProviderKey() + "|" + weatherRoot._locLat() + "|" + weatherRoot._locLon();
        var t0 = Date.now();
        var handled = service.fetchHourlyAllDays(r.first, r.last, function (map) {
            if (token !== _hourlyBulkToken)
                return; // already given up on (watchdog)
            _hourlyBulkWatchdog.stop();
            var waiters = _hourlyBulkWaiters || [];
            _hourlyBulkWaiters = null;
            var n = 0;
            var firstGot = "", lastGot = "";
            if (placeKey !== weatherRoot.weatherCache._cacheProviderKey() + "|" + weatherRoot._locLat() + "|" + weatherRoot._locLon()) {
                Dbg.log("Hourly", "hourly forecast of all days arrived after the place/provider changed → dropped");
                map = null;
            } else if (map) {
                Object.keys(map).forEach(function (ds) {
                    var a = map[ds];
                    if (a && a.length) {
                        weatherRoot.weatherCache._hourlyCachePut(ds, a, true);
                        weatherRoot.weatherCache.rememberTodayHours(ds, a);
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
        weatherRoot.weatherCache._hourlyReqDate = dateStr;
        // The same hours were fetched in full a moment ago (e.g. by the notification check after the
        // last refresh): show them and spare the provider a second identical request.
        var fresh = reload === true ? null : weatherRoot.weatherCache._hourlyCacheGetFresh(dateStr);
        if (fresh) {
            Dbg.log("Hourly", "hourly forecast for " + dateStr + " taken from the cache - fetched in full " + Math.round((Date.now() - fresh.ms) / 1000) + " s ago (fresh for " + Math.round(weatherRoot.weatherCache._hourlyFreshMs() / 1000) + " s), request skipped");
            weatherRoot.weatherCache._applyHourly(weatherRoot.weatherCache._withPastHours(dateStr, fresh.arr));
            return;
        }
        // Nothing on screen yet: show the saved hours of that day at once, the provider replaces
        // them when it answers. (Hours already on screen are kept while the new ones load.)
        if (!weatherRoot.hourlyData || weatherRoot.hourlyData.length === 0) {
            var cached = weatherRoot.weatherCache._hourlyCacheGet(dateStr);
            if (cached)
                weatherRoot.weatherCache._applyHourly(weatherRoot.weatherCache._withPastHours(dateStr, cached));
        }
        if (_hourlyBulkRange()) {
            // Open-Meteo: one request brings every forecast day, so the next days are instant too
            _fetchHourlyBulk(function (map) {
                if (weatherRoot.weatherCache._hourlyReqDate !== dateStr)
                    return;
                var arr = map ? map[dateStr] : null;
                if (arr && arr.length)
                    setHourlyResult(dateStr, arr);
                else if (_hourlyBulkIsAuthoritative()) {
                    // not in the provider's hourly window, or the request failed: no second identical request;
                    // saved hours of that day if there are any, otherwise an empty list
                    var kept = map ? null : weatherRoot.weatherCache._hourlyCacheGet(dateStr);
                    if (kept)
                        weatherRoot.weatherCache._applyHourly(weatherRoot.weatherCache._withPastHours(dateStr, kept));
                    else
                        setHourlyResult(dateStr, []);
                } else
                    service.fetchHourlyForDate(dateStr); // failed, or not in the range: that day alone
            });
            return;
        }
        service.fetchHourlyForDate(dateStr);
    }

    /** The providers hand their hourly answer for `dateStr` in here (instead of writing hourlyData
     *  themselves). An answer for a day that is no longer the requested one - the person already
     *  opened another day - is dropped, so it cannot replace the hours on screen or be saved
     *  under the wrong day. */
    function setHourlyResult(dateStr, arr) {
        if (weatherRoot.weatherCache._hourlyReqDate !== "" && dateStr !== weatherRoot.weatherCache._hourlyReqDate) {
            Dbg.log("Hourly", "hourly answer for " + dateStr + " ignored - " + weatherRoot.weatherCache._hourlyReqDate + " is the requested day now");
            return;
        }
        Dbg.mark("Hourly", "hourly forecast received for " + dateStr, (arr ? arr.length : 0) + " hour(s)");
        weatherRoot.weatherCache._hourlyCachePut(dateStr, arr, true);
        weatherRoot.weatherCache.rememberTodayHours(dateStr, arr);
        weatherRoot.hourlyData = weatherRoot.weatherCache._withPastHours(dateStr, arr);
    }

    /** Fetch hourly data without touching shared hourlyData - used by expand-all forecast.
     *  reuseFresh=true hands out hours that were fetched in full a moment ago instead of asking again. */
    function fetchHourlyForDateDirect(dateStr, callback, reuseFresh) {
        if (reuseFresh === true) {
            var fresh = weatherRoot.weatherCache._hourlyCacheGetFresh(dateStr);
            if (fresh) {
                Dbg.log("Hourly", "hourly forecast for " + dateStr + " taken from the cache (asked a second time, e.g. by the notification check or expand-all) - fetched in full " + Math.round((Date.now() - fresh.ms) / 1000) + " s ago, request skipped");
                callback(weatherRoot.weatherCache._withPastHours(dateStr, fresh.arr));
                return;
            }
        }
        if (_hourlyBulkRange()) {
            _fetchHourlyBulk(function (map) {
                var arr = map ? map[dateStr] : null;
                if (arr && arr.length)
                    callback(weatherRoot.weatherCache._withPastHours(dateStr, arr));
                else if (map && !_hourlyBulkIsAuthoritative())
                    _fetchHourlyDay(dateStr, callback);
                else
                // answered, but this day is not in the range
                {
                    var cached = weatherRoot.weatherCache._hourlyCacheGet(dateStr);
                    callback(cached ? weatherRoot.weatherCache._withPastHours(dateStr, cached) : []);
                }
            });
            return;
        }
        _fetchHourlyDay(dateStr, callback);
    }
    // One day on its own, through the provider's parallel-safe path
    function _fetchHourlyDay(dateStr, callback) {
        service.fetchHourlyForDateDirect(dateStr, function (arr, full) {
            if (arr && arr.length) {
                weatherRoot.weatherCache._hourlyCachePut(dateStr, arr, full === true);
                weatherRoot.weatherCache.rememberTodayHours(dateStr, arr);
                callback(weatherRoot.weatherCache._withPastHours(dateStr, arr));
            } else {
                // failed (or nothing for that day): fall back on the saved hours
                var cached = weatherRoot.weatherCache._hourlyCacheGet(dateStr);
                callback(cached ? weatherRoot.weatherCache._withPastHours(dateStr, cached) : (arr || []));
            }
        });
    }
}
