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
 * AutoLocation.qml - "Detect my location automatically": GeoClue2, then any Qt Positioning source, then IP geolocation
 *
 * Was part of main.qml; moved here unchanged (it needs nothing from main.qml). It writes latitude / longitude /
 * altitude and, when it can, the place name and country code to the configuration; changing those is what makes
 * main.qml refresh the weather. main.qml starts it with `autoLocation._startAutoDetect()`.
 */
import QtQuick
import QtPositioning
import org.kde.plasma.plasmoid
import "../js/core/debug.js" as Dbg
import "../js/core/appInfo.js" as AppInfo
import "../js/core/configUtils.js" as ConfigUtils

Item {
    id: self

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
                            name: ConfigUtils.ipLocationName(data.city, data.region, data.country),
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
        req.setRequestHeader("User-Agent", AppInfo.USER_AGENT);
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
                // Capture the country code (AQI standard, Open-Meteo model, ...)
                var cc = (a.country_code || "").toUpperCase();
                if (cc.length > 0)
                    Plasmoid.configuration.countryCode = cc;
            } catch (e) {
                Dbg.warn("Location", "reverse geocode parse error:", e);
            }
        };
        req.send();
    }
}
