/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * PickController.qml - "weather where you click" on the Weather Map.
 *
 * Talks to the page's pin (map/web/pick-pin.js), finds out about the clicked
 * place and hands it to the card (PickCard.qml):
 *   the widget's own place   its weather as the widget holds it, no request
 *   anywhere else            its name (Photon, Nominatim as a second try), time
 *                            zone and altitude (Open-Meteo), then the weather of
 *                            the selected provider (service/PointWeather.qml);
 *                            all kept in pickCache.js
 */
import QtQuick
import org.kde.plasma.plasmoid

import "pickCache.js" as PickCache
import "../../js/core/debug.js" as Dbg
import "../../store"

Item {
    id: picker

    /** The map view: js() runs code in its page. */
    required property var view
    property var weatherRoot

    readonly property var config: Cfg.of(Plasmoid.id)
    readonly property bool active: config.weatherMapClickWeather === true

    // ── The place shown ──────────────────────────────────────────────────
    property bool open: false
    property bool isHome: false
    property real lat: 0
    property real lon: 0
    property var place: null      // { name, area, countryCode }
    property var meta: null       // { timezone, offsetMins, altitude }
    property var result: null     // { data, ms, from }, anywhere but home
    property bool failed: false
    // Where its pin is, in the page's pixels.
    property real anchorX: 0
    property real anchorY: 0
    property bool anchorSeen: false

    readonly property string provider: config.weatherProvider || "adaptive"
    readonly property var homeData: weatherRoot && weatherRoot.weatherData
        && weatherRoot._weatherDataIsForCurrentLocation() ? weatherRoot.weatherData : null
    readonly property var weather: isHome ? homeData : (result ? result.data : null)
    readonly property string dataProvider: isHome
        ? (weatherRoot && weatherRoot.weatherCache ? weatherRoot.weatherCache._wdProvider : "")
        : (result ? result.from : "")
    readonly property real dataStamp: isHome
        ? (weatherRoot && weatherRoot.weatherCache ? weatherRoot.weatherCache._wdStamp : 0)
        : (result ? result.ms : 0)
    readonly property bool loading: !failed && !weather
    readonly property string name: isHome ? (config.locationName || "") : (place ? place.name : "")
    readonly property string area: isHome ? "" : (place ? place.area : "")
    readonly property real altitude: isHome ? config.altitude : (meta && meta.altitude !== undefined ? meta.altitude : NaN)
    // The widget can move to the place once its time zone is known.
    readonly property bool canOpen: isHome || (!!place && !!meta && !!meta.timezone)

    // Its time zone and offset from UTC (NaN while unknown).
    readonly property string timezone: isHome ? (config.timezone || "") : (meta ? meta.timezone : "")
    readonly property real offsetMins: isHome
        ? (homeData ? weatherRoot.locationUtcOffsetMins : NaN)
        : (meta ? meta.offsetMins : NaN)

    // ── The saved locations ──────────────────────────────────────────────
    function _savedList() {
        try {
            var list = JSON.parse(config.savedLocations || "[]");
            return Array.isArray(list) ? list : [];
        } catch (e) {
            return [];
        }
    }
    // The same place as in the location settings: within 0.01 degree.
    readonly property bool saved: {
        var a = isHome ? config.latitude : lat, o = isHome ? config.longitude : lon;
        return _savedList().some(function (l) {
            return Math.abs(l.lat - a) < 0.01 && Math.abs(l.lon - o) < 0.01;
        });
    }

    /** Adds the place shown to the saved locations. It does not switch to it. */
    function addToLocations() {
        if (!canOpen || saved)
            return;
        var country = !isHome && place.country && place.country !== name ? ", " + place.country : "";
        var list = _savedList();
        list.push({
            name: name + country,
            lat: isHome ? config.latitude : lat,
            lon: isHome ? config.longitude : lon,
            altitude: isNaN(altitude) ? 0 : altitude,
            timezone: timezone,
            countryCode: isHome ? (config.countryCode || "") : place.countryCode
        });
        config.savedLocations = JSON.stringify(list);
    }

    // Counts the clicks: an answer for an earlier one is only kept in the cache.
    property int _generation: 0

    // ── The page ─────────────────────────────────────────────────────────
    function inject() {
        if (!active)
            return;
        view.js("if (window.awwPick) { window.awwPick.enable(true); window.awwPick.setHome(" + view.lat + ", " + view.lon + "); }"
            + " else if (!document.getElementById('aww-pick-js')) { var s = document.createElement('script');"
            + " s.id = 'aww-pick-js'; s.src = './pick-pin.js'; document.head.appendChild(s); }");
    }

    function close() {
        _generation++;
        open = false;
        view.js("if (window.awwPick) window.awwPick.clear();");
    }

    /** A new page: nothing of the old pin is left on it. */
    function reset() {
        _generation++;
        open = false;
    }

    onActiveChanged: {
        if (active) {
            if (view.started)
                inject();
        } else {
            reset();
            view.js("if (window.awwPick) window.awwPick.enable(false);");
        }
    }

    /** A "[pick] " line of the page's console. */
    function message(text) {
        if (text === "ready") {
            inject();
        } else if (text === "pin") {
            if (lat || lon)
                open = !open;
        } else if (text.indexOf("xy ") === 0) {
            var p = text.split(" ");
            anchorX = Number(p[1]);
            anchorY = Number(p[2]);
            anchorSeen = p[3] === "1";
        } else if (text.indexOf("at ") === 0) {
            try {
                var at = JSON.parse(text.slice(3));
                show(Number(at.lat), Number(at.lon), at.home === true);
            } catch (e) {
                Dbg.warn("Map click", "unreadable message from the page:", text);
            }
        }
    }

    // The widget moved to another place: the card of the old one goes.
    Connections {
        target: picker.view
        function onLatChanged() { picker._homeMoved(); }
        function onLonChanged() { picker._homeMoved(); }
        // A webcam over the map takes the card's place.
        function onCamViewerChanged() { if (picker.view.camViewer && picker.open) picker.close(); }
    }
    function _homeMoved() {
        if (!active)
            return;
        if (open)
            close();
        view.js("if (window.awwPick) window.awwPick.setHome(" + view.lat + ", " + view.lon + ");");
    }

    // ── The place ────────────────────────────────────────────────────────
    function show(newLat, newLon, home) {
        var generation = ++_generation;
        lat = newLat;
        lon = newLon;
        isHome = home;
        failed = false;
        place = null;
        meta = null;
        result = null;
        open = true;
        if (home) {
            failed = !homeData && !(weatherRoot && weatherRoot.loading);
            return;
        }
        var e = PickCache.entry(newLat, newLon);
        var kept = e.weather[provider];
        if (kept && Date.now() - kept.ms < Math.max(10, config.refreshIntervalMinutes || 15) * 60000)
            result = kept;
        place = e.place;
        meta = e.meta;

        // Name and time zone first: the provider needs the country and the time zone.
        var waiting = 0;
        function next() {
            if (--waiting > 0 || generation !== _generation)
                return;
            if (!result)
                _fetchWeather(generation, newLat, newLon);
        }
        waiting = 1 + (e.place ? 0 : 1) + (e.meta ? 0 : 1);
        if (!e.place)
            _fetchPlace(newLat, newLon, function (found) {
                if (found)
                    e.place = found;
                if (generation === _generation)
                    place = found || { name: _coords(newLat, newLon), area: "", countryCode: "" };
                next();
            });
        if (!e.meta)
            _fetchMeta(newLat, newLon, function (found) {
                if (found)
                    e.meta = found;
                if (generation === _generation)
                    meta = found;
                next();
            });
        next();
    }

    function retry() {
        show(lat, lon, isHome);
        if (isHome && weatherRoot)
            weatherRoot.refreshWeather(false);
    }

    function _coords(a, o) {
        return a.toFixed(3) + ", " + o.toFixed(3);
    }

    function _getJson(url, done) {
        var req = new XMLHttpRequest();
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            var d = null;
            if (req.status === 200) {
                try {
                    d = JSON.parse(req.responseText);
                } catch (e) {}
            }
            done(d);
        };
        req.open("GET", url);
        req.send();
    }

    function _placeOf(name, admin, country, code) {
        var area = [];
        if (admin && admin !== name)
            area.push(admin);
        if (country && country !== name)
            area.push(country);
        return { name: name, area: area.join(", "), country: country || "", countryCode: (code || "").toUpperCase() };
    }

    /** Reverse geocoding: Photon, then Nominatim if Photon has nothing. */
    function _fetchPlace(a, o, done) {
        _getJson("https://photon.komoot.io/reverse?lat=" + a + "&lon=" + o + "&radius=20&limit=1&lang=default", function (d) {
            var p = d && d.features && d.features[0] ? d.features[0].properties : null;
            var name = p ? (p.city || p.town || p.village || p.locality || p.district || p.name || p.county || p.state) : "";
            if (name) {
                done(picker._placeOf(name, p.state || p.county, p.country, p.countrycode));
                return;
            }
            var lang = Qt.locale().name.split("_")[0] || "en";
            picker._getJson("https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=10&addressdetails=1&accept-language=" + lang + "&lat=" + a + "&lon=" + o, function (n) {
                var ad = n && n.address ? n.address : null;
                var found = ad ? (ad.city || ad.town || ad.village || ad.municipality || ad.county || ad.state || ad.country) : "";
                done(found ? picker._placeOf(found, ad.state || ad.county, ad.country, ad.country_code) : null);
            });
        });
    }

    /** Time zone and altitude, as the location settings ask for them. */
    function _fetchMeta(a, o, done) {
        _getJson("https://api.open-meteo.com/v1/forecast?latitude=" + a + "&longitude=" + o + "&current=temperature_2m&timezone=auto", function (d) {
            done(d && d.timezone ? {
                timezone: d.timezone,
                offsetMins: Math.round((d.utc_offset_seconds || 0) / 60),
                altitude: d.elevation !== undefined && !isNaN(d.elevation) ? Math.round(d.elevation) : undefined
            } : null);
        });
    }

    // ── Its weather ──────────────────────────────────────────────────────
    function _fetchWeather(generation, a, o) {
        var component = Qt.createComponent(Qt.resolvedUrl("../../service/PointWeather.qml"));
        if (component.status !== Component.Ready) {
            Dbg.warn("Map click", "Failed to load PointWeather.qml:", component.errorString());
            failed = true;
            return;
        }
        var job = component.createObject(picker, {
            config: config,
            latitude: a,
            longitude: o,
            altitude: meta && meta.altitude !== undefined ? meta.altitude : 0,
            timezone: meta ? meta.timezone : "",
            countryCode: place ? place.countryCode : "",
            // (without an answer: the hours the longitude suggests)
            utcOffsetMins: meta ? meta.offsetMins : Math.round(o / 15) * 60
        });
        var asked = provider;
        job.finished.connect(function (found, from) {
            var kept = found ? { data: found, ms: Date.now(), from: from } : null;
            if (kept)
                PickCache.entry(a, o).weather[asked] = kept;
            if (generation === picker._generation) {
                picker.result = kept;
                picker.failed = !kept;
            }
            job.destroy();
        });
        job.start();
    }

    // Home: the widget's refresh can fail while the card waits for it.
    Connections {
        target: picker.weatherRoot
        ignoreUnknownSignals: true
        function onLoadingChanged() {
            if (picker.open && picker.isHome)
                picker.failed = !picker.homeData && !picker.weatherRoot.loading;
        }
    }

    // ── The buttons ──────────────────────────────────────────────────────
    /** Opens a tab of the widget (0 Details, 1 Forecast) for the place shown. */
    function openTab(tab) {
        if (!weatherRoot || !canOpen)
            return;
        var location = isHome ? null : {
            name: name,
            lat: lat,
            lon: lon,
            altitude: meta.altitude !== undefined ? meta.altitude : 0,
            timezone: meta.timezone,
            countryCode: place.countryCode
        };
        close();
        view.setFullScreen(false);
        if (location)
            weatherRoot.showLocationFromMap(location);
        weatherRoot.openTabRequested(tab);
    }
}
