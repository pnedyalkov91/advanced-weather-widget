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

/**
 * HistoryYearsLoader.qml - loads the same period of several years for History >
 * Compare and History > Months (requests and cache: providers/historyCompare.js
 * and providers/openMeteoHistory.js).
 *
 * `shown` is replaced as a whole when an answer arrives, so whatever is drawn
 * from it never mixes two answers. Changes of `years`, `periodId` or the
 * location are picked up by themselves, a moment later.
 */
import QtQuick

import "../../providers/openMeteoHistory.js" as H
import "../../providers/historyCompare.js" as C

Item {
    id: loader

    property var weatherRoot
    property string periodId: "year"
    property var years: []

    property string status: "idle"            // idle | loading | ok | error
    property int errorStatus: 0
    property string errorText: ""
    /** { key, periodId, southern, years, days, hours (a day period), latest } or null. */
    property var shown: null
    property string latest: H.latestAvailable()

    readonly property bool hasLocation: !!weatherRoot && weatherRoot.hasSelectedTown === true
    readonly property string _locKey: hasLocation ? (weatherRoot._locLat() + "," + weatherRoot._locLon()) : ""
    readonly property bool southern: hasLocation && Number(weatherRoot._locLat()) < 0

    /** Data for something else than before is on screen now. */
    signal replaced

    property double _loadedAt: 0
    property int _gen: 0
    property var _handle: null

    function _abortPending() {
        if (_handle) {
            _handle.abort();
            _handle = null;
        }
    }

    function load(force) {
        timer.stop();
        latest = H.latestAvailable();
        if (!hasLocation || years.length === 0) {
            _abortPending();
            _gen++;
            shown = null;
            status = "idle";
            return;
        }
        var lat = weatherRoot._locLat();
        var lon = weatherRoot._locLon();
        var wanted = years, id = periodId, south = southern, until = latest;
        var key = [lat, lon, id, wanted.join(","), until].join("|");
        if (!force && shown && key === shown.key && status === "ok")
            return;

        _abortPending();
        var my = ++_gen;
        status = "loading";
        _handle = C.fetchYears({
            latitude: lat,
            longitude: lon,
            timezone: weatherRoot._activeLocTz || "",
            force: force === true
        }, id, south, wanted, until, function (err, days, hours) {
            if (my !== loader._gen)
                return;
            loader._handle = null;
            if (err || !days) {
                loader.errorStatus = err ? err.status : 0;
                loader.errorText = err ? err.message : "";
                loader.shown = null;
                loader.status = "error";
                return;
            }
            var other = !loader.shown || loader.shown.key !== key;
            loader.shown = {
                key: key,
                periodId: id,
                southern: south,
                years: wanted,
                days: days,
                hours: hours,
                latest: until
            };
            loader._loadedAt = Date.now();
            loader.status = "ok";
            if (other)
                loader.replaced();
        });
    }

    function reload() {
        load(true);
    }
    function reloadIfStale() {
        if (status === "loading")
            return;
        load(status !== "ok" || Date.now() - _loadedAt > 30 * 60 * 1000);
    }

    /** Load a moment from now (several changes in a row make one request). */
    function schedule() {
        timer.restart();
    }

    Timer {
        id: timer
        interval: 250
        onTriggered: loader.load(false)
    }
    onYearsChanged: schedule()
    onPeriodIdChanged: schedule()
    on_LocKeyChanged: schedule()

    Component.onDestruction: {
        _gen++;
        _abortPending();
    }
}
