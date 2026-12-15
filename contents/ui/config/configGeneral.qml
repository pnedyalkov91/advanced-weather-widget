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

import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.plasma.components as PlasmaComponents
import "tabs"
import "../js/core/debug.js" as Dbg
import "../js/core/appInfo.js" as AppInfo
import "../js/core/bbcLocator.js" as BbcLocator
import "../store"

KCM.AbstractKCM {
    id: root

    // Settings store (2.0.0). The settings are in the widget's database, not in
    // Plasmoid.configuration, so this page keeps them in st_<key> properties (the
    // dialog only handles cfg_<key>) and lets the bridge load them, report that
    // there is something to Apply, and save them. See store/SettingsBridge.qml.
    signal configurationChanged()
    SettingsBridge { id: bridge; page: root }
    function saveConfig() { bridge.save() }
    Kirigami.ColumnView.fillWidth: true

    // Debug mode (Settings -> Misc -> Debug). This dialog runs in its own QML
    // engine, so js/core/debug.js has to be told separately from the applet itself.
    QtObject {
        Component.onCompleted: Dbg.setEnabled(Cfg.of(Plasmoid.id).debugMode === true, "settings dialog")
    }

    // ── Config properties ─────────────────────────────────────────────────
    property string st_weatherProvider: "adaptive"
    // Last explicitly-chosen (non-adaptive) provider - restored when Adaptive
    // is turned back off. Kept in sync by onSt_weatherProviderChanged below.
    property string lastManualProvider: ""
    property string st_owApiKey: ""
    property string st_waApiKey: ""
    property string st_pwApiKey: ""
    property string st_vcApiKey: ""
    property string st_tioApiKey: ""
    property string st_sgApiKey: ""
    property string st_wbApiKey: ""
    property string st_qwApiKey: ""
    property string st_qwApiHost: ""
    property string st_aemetApiKey: ""
    // No longer shown in the UI (the Visible tabs setting on the Appearance page decides);
    // kept bound so the KCM does not lose the stored value.
    property bool st_radarEnabled: true
    property string st_radarProvider: "rainviewer"
    property string st_librewxrUrl: "https://api.librewxr.net"
    property bool st_librewxrCompat182: false
    property string st_librewxrWindQuality: "balanced"
    property int st_librewxrNightDepth: 40
    property int st_librewxrGlow: 30
    property string st_librewxrWebcamSourcesOff: ""
    property string st_librewxrWebcamLists: "[]"
    property string st_librewxrUserWebcams: ""
    property string st_librewxrWindPalettes: "[]"
    property string st_librewxrWindPalette: ""
    property string st_librewxrTempPalettes: "[]"
    property string st_librewxrTempPalette: ""
    property int st_librewxrTempOpacity: 45
    property real st_librewxrTempStep: 5
    property string st_weatherMapControlStyle: "plasma"
    property string st_weatherMapIconTheme: "weathermap"
    property bool st_radarGpuWorkaround: false
    property bool st_radarKeepLoaded: false
    property bool st_weatherMapPrepareLayers: false
    property int st_weatherMapCacheMB: 1024
    property string st_alertsProvider: "foss"
    property string st_fossAlertUrl: "https://alerts.kde.org"
    property bool st_alertsLanguageNative: true
    property string st_alertsLanguageByLocation: "{}"
    property bool st_autoRefresh: true
    property int st_refreshIntervalMinutes: 15


    // ── Derived state ─────────────────────────────────────────────────────
    readonly property bool isAdaptive: st_weatherProvider === "adaptive"
    readonly property bool isOpenWeather: st_weatherProvider === "openWeather"
    readonly property bool isWeatherApi: st_weatherProvider === "weatherApi"
    readonly property bool isPirateWeather: st_weatherProvider === "pirateWeather"
    readonly property bool isVisualCrossing: st_weatherProvider === "visualCrossing"
    readonly property bool isTomorrowIo: st_weatherProvider === "tomorrowIo"
    readonly property bool isStormGlass: st_weatherProvider === "stormGlass"
    readonly property bool isWeatherbit: st_weatherProvider === "weatherbit"
    readonly property bool isQWeather: st_weatherProvider === "qWeather"
    readonly property bool isAemet: st_weatherProvider === "aemet"
    readonly property bool needsKeyUi: isOpenWeather || isWeatherApi || isPirateWeather || isVisualCrossing || isTomorrowIo || isStormGlass || isWeatherbit || isQWeather || isAemet

    // Whether the Weather Maps / Radar tab is shown in the widget. That is decided
    // in Appearance -> Widget -> General -> Visible tabs (widgetVisibleTabs: a
    // semicolon-separated list of tab ids; the legacy "both" means all tabs and
    // "none" means all hidden - same reading as ConfigWidgetTab.visibleTabList()).
    // Read from the saved configuration instead of declaring a st_widgetVisibleTabs
    // copy here: this page is a separate KCM, so a declared copy would go stale and
    // could write an old value back over the Appearance page's choice on Apply.
    // The flip-side is that a switch changed on the Appearance page shows up here
    // once it has been applied.
    readonly property bool radarTabVisible: {
        var v = Cfg.of(Plasmoid.id).widgetVisibleTabs || "both";
        if (v === "both")
            return true;
        if (v === "none")
            return false;
        return v.split(";").map(function (t) {
            return t.trim();
        }).indexOf("radar") >= 0;
    }

    // Owned by the Location page (not part of this tab set), but declared
    // here too so this page can force it off for AEMET below - kcfg entries
    // can be read/written from any config page that declares the matching
    // st_ property, they all bind to the same on-disk value.
    property bool st_autoDetectLocation: false

    onSt_weatherProviderChanged: {
        if (st_weatherProvider !== "adaptive")
            lastManualProvider = st_weatherProvider;
        // AEMET needs your exact configured location (Spain-only, resolved
        // to a municipio) - IP-based auto-detect is too imprecise for that,
        // so turn it off the moment AEMET is chosen. Does not turn back on
        // by itself if you switch away from AEMET again.
        if (st_weatherProvider === "aemet")
            st_autoDetectLocation = false;
    }

    // ── API key test state ────────────────────────────────────────────────
    // 0 = idle, 1 = testing, 2 = success, 3 = error
    property int apiTestState: 0
    property string apiTestMessage: ""
    property int _testGen: 0

    // ── Radar GPU-compositing workaround (hybrid-GPU/Wayland crash) ───────
    // Writes/removes a plasma-workspace session env script. This can only be
    // consumed by plasmashell at next login (env scripts run before the
    // session starts), so toggling this has no live effect on the current
    // session - the InlineMessage below makes that explicit to the user.
    readonly property string _radarGpuScriptPath: "~/.config/plasma-workspace/env/advanced-weather-widget-radar-gpu-workaround.sh"

    // 0 = idle, 1 = checking, 2 = active this session, 3 = saved but needs a
    // logout, 4 = script missing/mismatched despite being enabled, 5 = just
    // turned off but still live for the rest of this session
    property int radarGpuTestState: 0
    property string radarGpuTestMessage: ""
    property var _radarGpuScriptPresent: undefined
    property var _radarGpuLiveActive: undefined

    // Whether this is a systemd-managed session - decides both whether
    // apply(false) even attempts a live env-var clear, and how the "Off -"
    // message below is worded. 0 = still checking, 1 = systemd, 2 = not
    // systemd (or systemctl unavailable). Detected once, not on every
    // checkStatus() round trip, since it can't change during a session.
    property int radarGpuSystemdState: 0

    // ── Weather map cache (ConfigRadarTab) ──────────────────────────────
    /** The map profile's storage folder: QtWebEngine's default cachePath for
        its storageName, in this process's cache location (plasmashell's). */
    readonly property string mapCachePath: decodeURIComponent(StandardPaths.writableLocation(StandardPaths.CacheLocation).toString().replace(/^file:\/\//, "")) + "/QtWebEngine/advanced-weather-widget-map"
    /** Bytes the cache takes on disk, -1 until read. */
    property real mapCacheUsedBytes: -1
    property bool _mapCacheReading: false
    // Always the same command text: the data source keeps one entry per
    // name, and names that change each time made plasmashell freeze.
    readonly property string _mapCacheDuCommand: "du -sb '" + mapCachePath.replace(/'/g, "'\\''") + "' 2>/dev/null || echo 0"
    function readMapCacheUsed() {
        Dbg.log("Config/General", "reading the map cache size; a read already running:", root._mapCacheReading);
        if (root._mapCacheReading)
            return;
        root._mapCacheReading = true;
        radarGpuWorkaroundExec.connectSource(root._mapCacheDuCommand);
    }

    /** Exposed so ConfigRadarTab.qml (a separate file/scope) can call apply()/checkStatus()/logout() */
    property alias radarGpuWorkaroundExec: radarGpuWorkaroundExec

    function _evaluateGpuStatus() {
        // Both checks are async and land independently - wait for both before
        // deciding on a combined status.
        if (root._radarGpuScriptPresent === undefined || root._radarGpuLiveActive === undefined)
            return;

        if (!root.st_radarGpuWorkaround) {
            // The switch is off - the script has already been removed (or
            // never existed). This isn't reporting on the switch itself,
            // just on what's still true for the CURRENTLY RUNNING session,
            // since env-var changes can't be retroactively applied to a
            // session that already started with the old value.
            if (root._radarGpuLiveActive) {
                root.radarGpuTestState = 5;
                if (root.radarGpuSystemdState === 1) {
                    root.radarGpuTestMessage = i18n("Off - the workaround script has been removed, so it won't load on your next login. Your system uses systemd, so anything launched fresh from here on may already reflect the cleared value - but anything already open (like a terminal you still have up) keeps showing the old one regardless, and a full log out and back in is the only guaranteed way to clear it everywhere.");
                } else if (root.radarGpuSystemdState === 2) {
                    root.radarGpuTestMessage = i18n("Off - the workaround script has been removed, so it won't load on your next login. This session already started with GPU compositing disabled though, and your system isn't systemd-managed, so there's no way to clear that live - it stays disabled (including anything you open freshly in this session) until you log out and back in.");
                } else {
                    root.radarGpuTestMessage = i18n("Off - the workaround script has been removed, so it won't load on your next login. This session already started with GPU compositing disabled though, so it stays that way (and anything already open, like a terminal, keeps showing the old value) until you log out and back in.");
                }
            } else {
                root.radarGpuTestState = 0;
                root.radarGpuTestMessage = "";
            }
            Dbg.log("Config/General", "radar GPU workaround status:", root.radarGpuTestMessage || "(off, nothing lingering)");
            return;
        }

        if (root._radarGpuLiveActive) {
            root.radarGpuTestState = 2;
            root.radarGpuTestMessage = i18n("Active - GPU compositing is currently disabled for the radar map in this session.");
        } else if (root._radarGpuScriptPresent) {
            root.radarGpuTestState = 3;
            root.radarGpuTestMessage = i18n("Saved, but not active yet - log out and back in for it to take effect.");
        } else {
            root.radarGpuTestState = 4;
            root.radarGpuTestMessage = i18n("The workaround script wasn't found on disk. Try toggling the option off and on again.");
        }
        Dbg.log("Config/General", "radar GPU workaround status:", root.radarGpuTestMessage);
    }

    Plasma5Support.DataSource {
        id: radarGpuWorkaroundExec
        engine: "executable"
        connectedSources: []
        Component.onCompleted: {
            // One-time, independent of checkStatus()'s recurring 2-way
            // check - "is this session systemd-managed" doesn't change
            // while the config page is open.
            connectSource("if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then echo SYSTEMD:YES; else echo SYSTEMD:NO; fi");
        }
        onNewData: function (sourceName, data) {
            var out = (data["stdout"] || "").toString().trim();
            if (sourceName === root._mapCacheDuCommand) {
                var used = parseInt(out, 10);
                root.mapCacheUsedBytes = isNaN(used) ? 0 : used;
                root._mapCacheReading = false;
                Dbg.log("Config/General", "map cache on disk:", root.mapCacheUsedBytes, "bytes in", root.mapCachePath);
            } else if (sourceName.indexOf("if grep -qs") === 0) {
                root._radarGpuScriptPresent = out.indexOf("SCRIPT:PRESENT") !== -1;
                Dbg.log("Config/General", "radar GPU workaround script on disk:", root._radarGpuScriptPresent ? "present, contains the expected export line" : "missing, or doesn't match the expected export line", "(" + root._radarGpuScriptPath + ")");
                root._evaluateGpuStatus();
            } else if (sourceName.indexOf("if [ \"$QTWEBENGINE_CHROMIUM_FLAGS\"") === 0) {
                root._radarGpuLiveActive = out.indexOf("LIVE:ACTIVE") !== -1;
                Dbg.log("Config/General", "QTWEBENGINE_CHROMIUM_FLAGS in this session:", root._radarGpuLiveActive ? "\"--disable-gpu-compositing\" - workaround is active" : "not set to the workaround value - not active in this session yet");
                root._evaluateGpuStatus();
            } else if (sourceName.indexOf("if [ -d /run/systemd/system ]") === 0) {
                root.radarGpuSystemdState = out.indexOf("SYSTEMD:YES") !== -1 ? 1 : 2;
                Dbg.log("Config/General", "systemd-managed session:", root.radarGpuSystemdState === 1 ? "yes" : "no (or systemctl unavailable)");
                // Refresh in case a status was already showing the
                // generic/unknown wording while this was still in flight.
                root._evaluateGpuStatus();
            } else if (data["exit code"] !== 0) {
                Dbg.warn("Config/General", "radar GPU workaround command failed:", sourceName, "stderr=", data["stderr"]);
            } else {
                Dbg.log("Config/General", "radar GPU workaround command OK:", sourceName);
            }
            disconnectSource(sourceName);
        }
        function apply(enabled) {
            var cmd;
            if (enabled) {
                cmd = "mkdir -p ~/.config/plasma-workspace/env && printf '%s\\n' 'export QTWEBENGINE_CHROMIUM_FLAGS=\"--disable-gpu-compositing\"' > " + root._radarGpuScriptPath;
            } else {
                // Removing the script only stops the NEXT login from picking
                // this up - it can't retroactively change an env var that
                // THIS session's already-running processes already inherited
                // at login. Best-effort extra step, gated on an actual
                // systemd check rather than just swallowing the error:
                // Plasma 6's systemd-based session startup also pushes
                // env-script exports into the systemd --user manager, so
                // anything launched via systemd/dbus activation from here on
                // (a fresh terminal, for instance - not one already open)
                // may pick up the cleared value without waiting for a full
                // logout. Plain `unset VARNAME` would NOT achieve this - it
                // would only affect this one-shot subprocess, which exits
                // immediately after, never touching the session it was
                // spawned from.
                cmd = "rm -f " + root._radarGpuScriptPath + "; if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then systemctl --user unset-environment QTWEBENGINE_CHROMIUM_FLAGS 2>/dev/null; fi";
            }
            connectSource(cmd);
            // Any earlier status check is stale now - clear it until re-checked.
            root.radarGpuTestState = 0;
            root.radarGpuTestMessage = "";
            root._radarGpuScriptPresent = undefined;
            root._radarGpuLiveActive = undefined;
        }
        function checkStatus() {
            root.radarGpuTestState = 1;
            root.radarGpuTestMessage = i18n("Checking…");
            root._radarGpuScriptPresent = undefined;
            root._radarGpuLiveActive = undefined;
            Dbg.log("Config/General", "checking radar GPU workaround status: script path =", root._radarGpuScriptPath, ", expected export = QTWEBENGINE_CHROMIUM_FLAGS=\"--disable-gpu-compositing\"");
            connectSource("if grep -qs 'QTWEBENGINE_CHROMIUM_FLAGS=\"--disable-gpu-compositing\"' " + root._radarGpuScriptPath + "; then echo SCRIPT:PRESENT; else echo SCRIPT:MISSING; fi");
            connectSource("if [ \"$QTWEBENGINE_CHROMIUM_FLAGS\" = \"--disable-gpu-compositing\" ]; then echo LIVE:ACTIVE; else echo LIVE:INACTIVE; fi");
        }
        function logout() {
            connectSource("qdbus org.kde.Shutdown /Shutdown org.kde.Shutdown.logout");
        }
    }

    // ── Provider location check state ─────────────────────────────────
    // 0 = idle, 1 = checking, 2 = ok, 3 = error
    property int locationCheckState: 0
    property string locationCheckMessage: ""
    property int _locGen: 0

    // Mirrors WeatherService.qml's _isSpainLocation() - this config page runs
    // in its own QML context with no access to the running WeatherService
    // instance, so the same countryCode-with-bbox-fallback check is
    // duplicated here rather than shared.
    function _isSpainLocation() {
        var cc = Cfg.of(Plasmoid.id).countryCode || "";
        if (cc.length > 0)
            return cc === "ES";
        var lat = Cfg.of(Plasmoid.id).latitude;
        var lon = Cfg.of(Plasmoid.id).longitude;
        if (isNaN(lat) || isNaN(lon))
            return false;
        if (lat >= 35.8 && lat <= 43.9 && lon >= -9.5 && lon <= 4.4)
            return true;    // peninsula + Balearics
        if (lat >= 27.5 && lat <= 29.5 && lon >= -18.3 && lon <= -13.3)
            return true;    // Canary Islands
        return false;
    }

    function verifyProviderLocation() {
        _locGen++;
        var myGen = _locGen;
        var lat = Cfg.of(Plasmoid.id).latitude;
        var lon = Cfg.of(Plasmoid.id).longitude;
        if (!lat && !lon) {
            locationCheckState = 0;
            return;
        }
        var provider = st_weatherProvider;
        if (provider === "adaptive" || provider === "openMeteo") {
            locationCheckState = 0;
            return;  // Open-Meteo/adaptive always works
        }
        locationCheckState = 1;
        locationCheckMessage = i18n("Checking location availability…");

        var req = Dbg.xhr("Config/General", "verifyProviderLocation");
        var url;
        if (provider === "openWeather") {
            var owKey = (st_owApiKey || "").trim();
            if (!owKey) {
                locationCheckState = 0;
                return;
            }
            url = "https://api.openweathermap.org/data/2.5/weather?lat=" + encodeURIComponent(lat) + "&lon=" + encodeURIComponent(lon) + "&units=metric&appid=" + encodeURIComponent(owKey);
        } else if (provider === "weatherApi") {
            var waKey = (st_waApiKey || "").trim();
            if (!waKey) {
                locationCheckState = 0;
                return;
            }
            url = "https://api.weatherapi.com/v1/current.json?key=" + encodeURIComponent(waKey) + "&q=" + encodeURIComponent(lat + "," + lon);
        } else if (provider === "pirateWeather") {
            var pwKey = (st_pwApiKey || "").trim();
            if (!pwKey) {
                locationCheckState = 0;
                return;
            }
            url = "https://api.pirateweather.net/forecast/" + encodeURIComponent(pwKey) + "/" + lat + "," + lon + "?units=ca&exclude=minutely,hourly,daily,alerts";
        } else if (provider === "visualCrossing") {
            var vcKey = (st_vcApiKey || "").trim();
            if (!vcKey) {
                locationCheckState = 0;
                return;
            }
            url = "https://weather.visualcrossing.com/VisualCrossingWebServices/rest/services/timeline/" + lat + "," + lon + "?key=" + encodeURIComponent(vcKey) + "&unitGroup=metric&include=current";
        } else if (provider === "tomorrowIo") {
            var tioKey = (st_tioApiKey || "").trim();
            if (!tioKey) {
                locationCheckState = 0;
                return;
            }
            url = "https://api.tomorrow.io/v4/weather/realtime?location=" + lat + "," + lon + "&units=metric&apikey=" + encodeURIComponent(tioKey);
        } else if (provider === "stormGlass") {
            // No location probe: every request counts against StormGlass' 10 a day on the free plan,
            // and its point endpoint accepts any coordinates. The "Test API key" button (an explicit
            // click) and the first refresh still tell the person if the key or place does not work.
            locationCheckState = 0;
            return;
        } else if (provider === "weatherbit") {
            var wbKey = (st_wbApiKey || "").trim();
            if (!wbKey) {
                locationCheckState = 0;
                return;
            }
            url = "https://api.weatherbit.io/v2.0/current?lat=" + encodeURIComponent(lat) + "&lon=" + encodeURIComponent(lon) + "&key=" + encodeURIComponent(wbKey) + "&units=M";
        } else if (provider === "metno") {
            url = "https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=" + encodeURIComponent(lat) + "&lon=" + encodeURIComponent(lon);
        } else if (provider === "bbc") {
            // BBC has no key; verify by resolving the nearest location id.
            url = BbcLocator.locatorUrl(lat, lon);
        } else if (provider === "qWeather") {
            var qwKey = (st_qwApiKey || "").trim();
            if (!qwKey) {
                locationCheckState = 0;
                return;
            }
            var qwHost = (st_qwApiHost || "").trim();
            if (!qwHost)
                qwHost = "https://devapi.qweather.com";
            qwHost = qwHost.replace(/\/+$/, "");
            var qwLoc = encodeURIComponent(lon.toFixed(2) + "," + lat.toFixed(2));
            url = qwHost + "/v7/weather/now?location=" + qwLoc + "&unit=m";
        } else if (provider === "aemet") {
            var aeKey = (st_aemetApiKey || "").trim();
            if (!aeKey) {
                locationCheckState = 0;
                return;
            }
            if (!root._isSpainLocation()) {
                locationCheckState = 3;
                locationCheckMessage = i18n("AEMET only covers Spain - this location has no coverage.");
                return;
            }
            // AEMET has no lat/lon endpoint - only the first ("self-discovery")
            // hop is checked here, against a fixed always-valid municipio
            // (28079 = Madrid), just to confirm the key/connectivity work.
            // The real per-location municipio resolution happens at refresh
            // time in the widget itself.
            url = "https://opendata.aemet.es/opendata/api/prediccion/especifica/municipio/diaria/28079?api_key=" + encodeURIComponent(aeKey);
        } else {
            locationCheckState = 0;
            return;
        }
        req.open("GET", url);
        if (provider === "metno")
            req.setRequestHeader("User-Agent", AppInfo.USER_AGENT);
        if (provider === "stormGlass")
            req.setRequestHeader("Authorization", (st_sgApiKey || "").trim());
        if (provider === "qWeather")
            req.setRequestHeader("X-QW-Api-Key", (st_qwApiKey || "").trim());
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            if (_locGen !== myGen)
                return;
            var pLabel = root.providerDisplayName(provider);
            if (provider === "aemet") {
                if (req.status === 200) {
                    try {
                        var aeBody = JSON.parse(req.responseText);
                        if (aeBody.estado !== 200 || typeof aeBody.datos !== "string") {
                            locationCheckState = 3;
                            locationCheckMessage = i18n("AEMET error (code %1). Check your API key.", aeBody.estado);
                            return;
                        }
                    } catch (e) {
                        locationCheckState = 3;
                        locationCheckMessage = i18n("Invalid response from AEMET.");
                        return;
                    }
                    // Deliberately just the one request - it's enough to
                    // confirm the key/connectivity/location work, without an
                    // extra hop to the short-lived "datos" URL.
                    locationCheckState = 2;
                    locationCheckMessage = i18n("Location is available on %1.", pLabel);
                } else {
                    locationCheckState = 3;
                    locationCheckMessage = i18n("Location is not available on %1 (HTTP %2). Try a different provider or location.", pLabel, req.status);
                }
                return;
            }
            if (req.status === 200) {
                locationCheckState = 2;
                locationCheckMessage = i18n("Location is available on %1.", pLabel);
            } else {
                locationCheckState = 3;
                locationCheckMessage = i18n("Location is not available on %1 (HTTP %2). Try a different provider or location.", pLabel, req.status);
            }
        };
        req.send();
    }

    function providerDisplayName(p) {
        if (p === "openWeather")
            return "OpenWeatherMap";
        if (p === "weatherApi")
            return "WeatherAPI.com";
        if (p === "metno")
            return "met.no";
        if (p === "bbc")
            return "BBC Weather";
        if (p === "pirateWeather")
            return "Pirate Weather";
        if (p === "visualCrossing")
            return "Visual Crossing";
        if (p === "tomorrowIo")
            return "Tomorrow.io";
        if (p === "stormGlass")
            return "StormGlass";
        if (p === "weatherbit")
            return "Weatherbit";
        if (p === "qWeather")
            return "QWeather";
        if (p === "aemet")
            return "AEMET";
        return "Open-Meteo";
    }

    function testApiKey(rawKey) {
        _testGen++;
        var myGen = _testGen;
        var key = (rawKey || "").trim();
        if (!key) {
            apiTestState = 3;
            apiTestMessage = i18n("API key is empty.");
            return;
        }
        apiTestState = 1;
        apiTestMessage = i18n("Testing connection…");

        var req = Dbg.xhr("Config/General", "testApiKey");
        var url;
        var useAuthHeader = false;
        if (root.isOpenWeather) {
            url = "https://api.openweathermap.org/data/2.5/weather?lat=42.7&lon=23.3&units=metric&appid=" + encodeURIComponent(key);
        } else if (root.isPirateWeather) {
            url = "https://api.pirateweather.net/forecast/" + encodeURIComponent(key) + "/42.7,23.3" + "?units=ca&exclude=minutely,hourly,daily,alerts";
        } else if (root.isVisualCrossing) {
            url = "https://weather.visualcrossing.com/VisualCrossingWebServices/rest/services/timeline/42.7,23.3" + "?key=" + encodeURIComponent(key) + "&unitGroup=metric&include=current";
        } else if (root.isTomorrowIo) {
            url = "https://api.tomorrow.io/v4/weather/realtime?location=42.7,23.3&units=metric&apikey=" + encodeURIComponent(key);
        } else if (root.isStormGlass) {
            url = "https://api.stormglass.io/v2/weather/point?lat=42.7&lng=23.3&params=airTemperature";
            useAuthHeader = true;
        } else if (root.isWeatherbit) {
            url = "https://api.weatherbit.io/v2.0/current?lat=42.7&lon=23.3&key=" + encodeURIComponent(key) + "&units=M";
        } else if (root.isQWeather) {
            var qwHost = (root.st_qwApiHost || "").trim();
            if (!qwHost)
                qwHost = "https://devapi.qweather.com";
            qwHost = qwHost.replace(/\/+$/, "");
            url = qwHost + "/v7/weather/now?location=23.30,42.70&unit=m";
            useAuthHeader = true;
        } else if (root.isAemet) {
            // Same fixed-reference-point approach as the other branches
            // above, adapted to AEMET's municipio-code addressing: 28079 is
            // Madrid, always valid, so this purely tests the key/connectivity.
            url = "https://opendata.aemet.es/opendata/api/prediccion/especifica/municipio/diaria/28079?api_key=" + encodeURIComponent(key);
        } else {
            url = "https://api.weatherapi.com/v1/current.json?key=" + encodeURIComponent(key) + "&q=42.7,23.3";
        }
        req.open("GET", url);
        if (root.isQWeather)
            req.setRequestHeader("X-QW-Api-Key", key);
        else if (useAuthHeader)
            req.setRequestHeader("Authorization", key);
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            if (_testGen !== myGen)
                return;
            if (req.status === 200) {
                // QWeather returns HTTP 200 even on auth failure - check body code
                if (root.isQWeather) {
                    try {
                        var qwBody = JSON.parse(req.responseText);
                        if (qwBody.code !== "200") {
                            apiTestState = 3;
                            apiTestMessage = i18n("QWeather error (code %1). Check your API key.", qwBody.code);
                            return;
                        }
                    } catch (e) {
                        apiTestState = 3;
                        apiTestMessage = i18n("Invalid response from QWeather.");
                        return;
                    }
                } else if (root.isAemet) {
                    try {
                        var aeBody = JSON.parse(req.responseText);
                        if (aeBody.estado !== 200 || typeof aeBody.datos !== "string") {
                            apiTestState = 3;
                            apiTestMessage = i18n("AEMET error (code %1). Check your API key.", aeBody.estado);
                            return;
                        }
                    } catch (e) {
                        apiTestState = 3;
                        apiTestMessage = i18n("Invalid response from AEMET.");
                        return;
                    }
                    // Deliberately just the one request above - it's enough
                    // to confirm the key/connectivity work, without an extra
                    // hop to the short-lived "datos" URL.
                }
                apiTestState = 2;
                var pLabel = root.providerDisplayName(root.st_weatherProvider);
                apiTestMessage = i18n("Connection successful! %1 key is valid.", pLabel);
                root.verifyProviderLocation();
            } else if (req.status === 401 || req.status === 403) {
                apiTestState = 3;
                apiTestMessage = i18n("Invalid API key. Please check and try again.");
            } else {
                apiTestState = 3;
                apiTestMessage = i18n("Connection failed (HTTP %1).", req.status);
            }
        };
        req.send();
    }

    // Providers without Adaptive - Adaptive is handled by the switch above
    readonly property var providerModel: [
        {
            text: i18n("Open-Meteo (recommended, free)"),
            value: "openMeteo"
        },
        {
            text: i18n("met.no (free)"),
            value: "metno"
        },
        {
            text: i18n("BBC Weather (free)"),
            value: "bbc"
        },
        {
            text: i18n("OpenWeatherMap (Key Required)"),
            value: "openWeather"
        },
        {
            text: i18n("WeatherAPI.com (Key Required)"),
            value: "weatherApi"
        },
        {
            text: i18n("Pirate Weather (Key Required)"),
            value: "pirateWeather"
        },
        {
            text: i18n("Visual Crossing (Key Required)"),
            value: "visualCrossing"
        },
        {
            text: i18n("Tomorrow.io (Key Required)"),
            value: "tomorrowIo"
        },
        {
            text: i18n("StormGlass (Key Required)"),
            value: "stormGlass"
        },
        {
            text: i18n("Weatherbit (Key Required)"),
            value: "weatherbit"
        },
        {
            text: i18n("QWeather (Key Required)"),
            value: "qWeather"
        },
        {
            text: i18n("AEMET - Spain only (Key Required)"),
            value: "aemet"
        }
    ]

    function providerIndexFor(val) {
        for (var i = 0; i < providerModel.length; ++i)
            if (providerModel[i].value === val)
                return i;
        return 0;
    }

    // ══════════════════════════════════════════════════════════════════════
    // TAB BAR - 4 tabs: Provider, Radar, Weather Alerts, Backup
    // ══════════════════════════════════════════════════════════════════════
    header: PlasmaComponents.TabBar {
        id: tabBar

        PlasmaComponents.TabButton {
            icon.name: "network-connect"
            text: i18n("Provider")
        }
        PlasmaComponents.TabButton {
            icon.name: "weather-showers-scattered"
            // Named like the popup's tab: LibreWXR plays the weather maps.
            text: root.st_radarProvider === "librewxr" ? i18n("Weather Maps") : i18n("Radar")
        }
        PlasmaComponents.TabButton {
            icon.name: "dialog-warning"
            text: i18n("Weather Alerts")
        }
        PlasmaComponents.TabButton {
            icon.name: "document-save"
            text: i18n("Backup")
        }
    }

    Kirigami.ScrollablePage {
        anchors.fill: parent

        // Tab pages live in a plain ColumnLayout and only the selected one is visible.
        // A StackLayout is as tall as its TALLEST page, which left empty space and a
        // permanent scrollbar under the shorter tabs; layouts ignore hidden items.
        ColumnLayout {
            Layout.fillWidth: true

            // TAB 0 - PROVIDER
            ConfigProviderTab {
                visible: tabBar.currentIndex === 0
                configRoot: root
            }

            // TAB 1 - RADAR
            ColumnLayout {
                visible: tabBar.currentIndex === 1
                Layout.fillWidth: true
                // The InlineMessage is a SIBLING of ConfigRadarTab, not a descendant:
                // enabled: false cascades to every descendant of an item and a child
                // cannot opt back out, so the notice has to live outside the disabled
                // subtree to stay fully legible (same pattern as the Panel tab in
                // configAppearance.qml).
                spacing: Kirigami.Units.smallSpacing
                Kirigami.InlineMessage {
                    Layout.fillWidth: true
                    visible: !root.radarTabVisible
                    type: Kirigami.MessageType.Information
                    text: i18n("Weather Maps / Radar is turned off, so these settings are read-only. Turn it on in Appearance \u203A Widget \u203A General \u203A Visible tabs.")
                    showCloseButton: false
                }
                ConfigRadarTab {
                    Layout.fillWidth: true
                    configRoot: root
                    // Read-only while the tab is hidden in the widget: enabled: false
                    // cascades to every control inside the grid.
                    enabled: root.radarTabVisible
                }
            }

            // TAB 2 - WEATHER ALERTS
            ConfigAlertsTab {
                visible: tabBar.currentIndex === 2
                configRoot: root
            }

            // TAB 3 - BACKUP, RESTORE AND DELETE
            ConfigBackupTab {
                visible: tabBar.currentIndex === 3
                configRoot: root
            }
        }
    }
}
