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
 * ConnectivityProbe.qml - while the last synchronisation failed, checks once a minute whether the Internet is back
 *
 * Was part of main.qml; moved here unchanged except for the scope it used to inherit:
 *   weatherRoot   main.qml's root (was bare: syncLost, loading, hasSelectedTown, refreshWeather(), ...)
 *   service       the WeatherService (was the id `weatherService`)
 *   self          this item (was `root` in the request callback and the timers)
 *
 * main.qml owns one instance (`connectivityProbe`); nothing else calls into it.
 */
import QtQuick
import "../js/core/debug.js" as Dbg

Item {
    id: self
    required property var weatherRoot
    required property var service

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
        Dbg.log("Connectivity", "probe finished: " + (online ? "Internet reachable" : "no answer from any probe host") + (online && weatherRoot.syncLost ? (weatherRoot.loading ? " (a refresh is already running)" : ((Date.now() - _lastProbeRefreshMs) > 120000 ? " → starting a refresh" : " (but a probe-triggered refresh ran less than 2 min ago)")) : ""));
        if (online && weatherRoot.syncLost && !weatherRoot.loading && (Date.now() - _lastProbeRefreshMs) > 120000) {
            _lastProbeRefreshMs = Date.now();
            weatherRoot.refreshWeather(false);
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
            if (rq.readyState !== XMLHttpRequest.DONE || self._probeReq !== rq)
                return;
            // Any HTTP answer means the Internet is reachable; status 0 = no connection
            if (rq.status > 0)
                self._probeFinish(true);
            else
                self._probeNext(idx);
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
        if (_probeBusy || !weatherRoot.syncLost || !weatherRoot.hasSelectedTown || service._lastFailureRefused)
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
        onTriggered: self._probeNext(idx)
    }
    Timer {
        interval: 60000
        repeat: true
        // AEMET alone has its own retry timer (and a request quota to respect)
        // (and a provider that answered "no" - bad key, used-up daily limit - is not a lost connection)
        running: weatherRoot.syncLost && weatherRoot.hasSelectedTown && weatherRoot.weatherCache._cacheProviderKey() !== "aemet" && !service._lastFailureRefused
        onTriggered: self._runProbe()
    }
}
