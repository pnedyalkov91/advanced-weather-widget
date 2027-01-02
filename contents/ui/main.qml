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
 *  - Host WeatherService (API fetching) and NotificationManager (desktop notifications)
 *  - Wire timers and config Connections
 *  - Declare compactRepresentation and fullRepresentation
 *
 * Sub-views receive `weatherRoot: root` so they can read data and call
 * helpers without duplicating logic.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami

import "js/core/weather.js" as W
import "js/environment/airQuality.js" as AQI
import "js/core/configUtils.js" as ConfigUtils
import "js/core/debug.js" as Dbg
import "panel"
import "service"
import "views"
import "store"
import "map"

PlasmoidItem {
    id: root

    // Settings store (2.0.0): the widget's settings live in a database (see store/).
    // Evaluated while the widget is made, before anything reads a setting; it also
    // moves the settings of an older version over. Nothing else may call Cfg.attach
    // for this widget: everyone else reads Cfg.of(Plasmoid.id).
    readonly property var _settingsStore: Cfg.attach(Plasmoid.id, Plasmoid.configuration, "widget")
    // The applet id, kept for Component.onDestruction (Plasmoid is gone by then)
    readonly property int _settingsId: Plasmoid.id

    // Where this widget is: "tray", "panel-vertical", "panel-horizontal" or "desktop".
    // The Backup tab shows it in the list of widgets, so that they can be told apart.
    readonly property string _placement: inTray ? "tray" : (Plasmoid.formFactor === PlasmaCore.Types.Vertical ? "panel-vertical" : (Plasmoid.formFactor === PlasmaCore.Types.Horizontal ? "panel-horizontal" : "desktop"))
    // Evaluated again when the widget is moved (the applet keeps its id)
    readonly property bool _placementSaved: Cfg.setPlace(Plasmoid.id, _placement)

    // The settings dialog saved something: read the database again. The dialog is
    // another QML engine, so this counter in Plasmoid.configuration is what tells us.
    Connections {
        target: Plasmoid.configuration
        function onSettingsRevisionChanged() {
            Cfg.reload(root._settingsId);
        }
        // General > Backup: move the settings to the other storage. Later, so that
        // the dialog's own write is over first.
        function onStoragePreferenceChanged() {
            Qt.callLater(root._switchStorage);
        }
    }
    function _switchStorage() {
        Cfg.switchStorage(root._settingsId);
    }

    // In the system tray, do NOT set sizing / switch / preferredRepresentation
    // hints - they confuse Plasma's tray popup manager and cause a rapid
    // expanded toggling loop.  -1 lets Plasma use its own defaults.
    readonly property bool _isSimpleMode: (Cfg.of(Plasmoid.id).widgetLayoutMode || "advanced") === "simple"
    implicitWidth: inTray ? -1 : (_isSimpleMode ? 800 : 540)
    implicitHeight: inTray ? -1 : 550
    switchWidth: inTray ? -1 : 200
    switchHeight: inTray ? -1 : 100

    // In a panel (compact form factor) use the compact representation;
    // on the desktop prefer the full view.
    // In the system tray, leave unset (null) so Plasma's tray container
    // manages compact/full switching on its own.
    preferredRepresentation: inTray ? null : (Plasmoid.formFactor === PlasmaCore.Types.Horizontal || Plasmoid.formFactor === PlasmaCore.Types.Vertical) ? compactRepresentation : fullRepresentation

    hideOnWindowDeactivate: !Cfg.of(Plasmoid.id).keepOpen

    // "Keep the radar loaded": build the radar page in the background once
    // Plasma has finished starting up and the first weather data is in, so
    // the network is up for the map too. Plasma may build the full view at
    // startup on its own (applets opened often get preloaded), so FullView
    // waits for radarBackgroundReady rather than for the view to exist.
    readonly property bool radarKeepLoaded: Cfg.of(Plasmoid.id).radarKeepLoaded === true && Cfg.of(Plasmoid.id).radarEnabled !== false
    // "Keep the popup ready": the popup (Forecast, Details, History tabs) is built in the background
    // at the same moment and stays built when it is closed.  above.
    readonly property bool popupKeepLoaded: Cfg.of(Plasmoid.id).popupKeepLoaded === true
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
            var _fromCache = (weatherDataStaged === weatherCache._cacheRestoredObj);
            Dbg.mark("Weather", _fromCache ? "cached weather shown (restored from the last session)" : "weather data applied to the UI", _fromCache ? "will be replaced by the first refresh" : "provider=" + (weatherService._updateProvider || "?"));
            Dbg.log("Weather", Dbg.weatherSummary(weatherDataStaged));
            var _miss = Dbg.missingFields(weatherDataStaged);
            if (_miss.length > 0 && !_fromCache)
                Dbg.log("Weather", "fields the provider did NOT supply (shown as '--' / N/A): " + _miss);
        }
        // Fresh data from a provider (not the object just restored from the cache)
        if (weatherDataStaged && weatherDataStaged !== weatherCache._cacheRestoredObj) {
            weatherCache._wdLat = _locLat();
            weatherCache._wdLon = _locLon();
            weatherCache._wdStamp = weatherService._updateTimestampMs > 0 ? weatherService._updateTimestampMs : Date.now();
            weatherCache._wdProvider = weatherService._updateProvider || "";
            syncLost = false;
            weatherCache._recordPressure(weatherDataStaged.pressureHpa, weatherCache._wdStamp);
            weatherCache._scheduleCacheSave("weather");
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

    // The caches (last weather, hourly forecast, past hours, pressure history) live in service/WeatherCache.qml.
    WeatherCache {
        id: weatherCacheImpl
        weatherRoot: root
        service: weatherService
    }
    readonly property var weatherCache: weatherCacheImpl
    // Looked up on this item by the provider scripts, WeatherService and DetailsView (duck-typed there), so they stay here
    function rememberTodayHours(dateStr, arr) {
        return weatherCache.rememberTodayHours(dateStr, arr);
    }
    function pastHoursFor(dateStr) {
        return weatherCache.pastHoursFor(dateStr);
    }
    function _weatherDataIsForCurrentLocation() {
        return weatherCache._weatherDataIsForCurrentLocation();
    }
    readonly property var pressureSamples: weatherCache.pressureSamples
    // A property-change handler has to sit on the item that owns the property, so this one stays here
    onHourlyDataChanged: {
        if (weatherCache._hourlyApplying)
            return;
        if ((!hourlyData || hourlyData.length === 0) && weatherCache._hourlyReqDate !== "")
            Qt.callLater(weatherCache._hourlyRestoreIfEmpty);
    }
    // Write what is still pending before the widget goes away (this object outlives its children's callbacks)
    Component.onDestruction: {
        weatherCache._flushCaches();
        Cfg.flush(root._settingsId);
    }

    // While the last synchronisation failed, one small request a minute checks whether the Internet is back and
    // starts a refresh when it is (service/ConnectivityProbe.qml).
    ConnectivityProbe {
        id: connectivityProbeImpl
        weatherRoot: root
        service: weatherService
    }
    readonly property var connectivityProbe: connectivityProbeImpl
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
    readonly property bool pressureStationMode: Cfg.of(Plasmoid.id).pressureMode === "station"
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

    // The extra pages of the Details cards: what the selected provider sent beyond the basics, { key: number }
    readonly property var detailExtras: (weatherData && weatherData.extra) ? weatherData.extra : ({})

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
        return AQI.resolveStandard(Cfg.of(Plasmoid.id).countryCode, Cfg.of(Plasmoid.id).aqiStandard || "auto");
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
    // Multi-standard display: the Misc tab's three "show standards"
    // switches can select any combination of US AQI/European CAQI/Canadian
    // AQHI to show side by side, taking over from the single
    // resolved/overridden standard the accessors above use. With none of
    // the three on (the default), this collapses back to exactly that one
    // standard, so airQualityDisplays() is a superset of airQualityDisplay()
    // rather than a separate concept.
    function airQualityMultiMode() {
        return (Cfg.of(Plasmoid.id).aqiShowUs === true) || (Cfg.of(Plasmoid.id).aqiShowEu === true) || (Cfg.of(Plasmoid.id).aqiShowCa === true);
    }
    function airQualityActiveStandards() {
        if (!airQualityMultiMode())
            return [airQualityStandard()];
        var list = [];
        if (Cfg.of(Plasmoid.id).aqiShowUs === true)
            list.push("us");
        if (Cfg.of(Plasmoid.id).aqiShowEu === true)
            list.push("eu");
        if (Cfg.of(Plasmoid.id).aqiShowCa === true)
            list.push("ca");
        return list;
    }
    function pirateWeatherStandards() {
        if (airQualityMultiMode())
            return airQualityActiveStandards();
        return [AQI.pirateWeatherAqiUnits(Cfg.of(Plasmoid.id).countryCode, Cfg.of(Plasmoid.id).aqiStandard || "auto")];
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
    // Whether the refresh that is running now was asked for by the person (Refresh button / menu). Together
    // with notifier._notificationHourlyProvUsed it decides whether a finished refresh re-fetches the
    // notification rain window at once or leaves it to its own schedule.
    property bool _manualRefreshPending: false
    function _effectiveHourlyProvider() {
        var p = Cfg.of(Plasmoid.id).weatherProvider || "adaptive";
        return p === "adaptive" ? (weatherService._updateProvider || "openMeteo") : p;
    }
    // ── Air quality / pollen of the selected provider ───────────────────
    // "" (loading, or Open-Meteo) | "ok" | "none" | "plan" | "unsupported" | "failed" - providers/environment.js
    property string airQualityStatus: ""
    property string pollenStatus: ""
    /** Whose air quality and pollen are shown: the selected provider (adaptive = Open-Meteo). */
    function environmentProvider() {
        var p = Cfg.of(Plasmoid.id).weatherProvider || "adaptive";
        return p === "adaptive" ? "openMeteo" : p;
    }
    /** The message for a missing "air" / "pollen" reading, "" when there is nothing to say. */
    function environmentNote(part, status) {
        if (!status || status === "ok")
            return "";
        var name = weatherService._providerLabel(environmentProvider());
        var air = part === "air";
        if (status === "unsupported")
            return air ? i18n("%1 doesn't provide air quality.", name) : i18n("%1 doesn't provide pollen data.", name);
        if (status === "plan")
            return air ? i18n("Air quality is not included in your %1 plan.", name) : i18n("Pollen data is not included in your %1 plan.", name);
        if (status === "none")
            return air ? i18n("%1 sent no air quality: not in your plan, or not covered here.", name) : i18n("%1 sent no pollen data: not in your plan, or not covered here.", name);
        if (status === "noday")
            return air ? i18n("%1 has no air quality for this day.", name) : i18n("%1 has no pollen data for this day.", name);
        return air ? i18n("Air quality could not be loaded from %1.", name) : i18n("Pollen data could not be loaded from %1.", name);
    }
    /** The same in a few words, for a collapsed card. */
    function environmentShortNote(status) {
        if (status === "unsupported")
            return i18n("Not supported");
        if (status === "plan")
            return i18n("Not in your plan");
        if (status === "none")
            return i18n("No data");
        return "";
    }
    /** Yesterday's weather from the selected provider only (adaptive = Open-Meteo). */
    function fetchYesterday(callback) {
        weatherService.fetchYesterday(environmentProvider(), callback);
    }
    /** Whose weather is loaded now: it can lag behind the setting until the new provider answers. */
    function fetchPastDays(callback, count) {
        weatherService.fetchPastDays(environmentProvider(), callback, count);
    }
    function loadedProvider() {
        return weatherService._updateProvider || "";
    }
    function providerLabel(p) {
        return weatherService._providerLabel(p);
    }
    /** The hourly air quality and pollen of the coming days (Forecast tab; not used for Open-Meteo). */
    function fetchDayEnvironment(callback) {
        weatherService.fetchDayEnvironment(callback);
    }

    property var pollenDataStaged: []
    property var pollenData: []             // [{key, value: 0-12 rating, grains?}] per pollen type - set via _applyPollenData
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
    // Set/cleared directly by providers/weather/aemet.js on every AEMET request
    // (service.weatherRoot.aemetRateLimited = true/false) and read by
    // ForecastView.qml to show a "rate limited, retrying" message instead of
    // the generic "Loading hourly data..." placeholder. Was never declared
    // here, so every assignment from aemet.js was a silent no-op (QML logs
    // "Cannot assign to non-existent property" but does not throw or halt
    // execution) - the indicator just never lit up. Harmless to the actual
    // data fetch itself, but the indicator was dead code until this line.
    property bool aemetRateLimited: false
    // "", "expired", "rejected" or "missing": set while AEMET cannot be asked because of its API key
    property string aemetKeyProblem: ""

    // Parsed activeLocation - staged so the _locName/_locLat/_locLon/hasSelectedTown
    // cascade fires in the next event loop tick (Qt.callLater) rather than synchronously
    // inside the Cfg.of(Plasmoid.id) write, preventing UI hangs on location switch.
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

    // Prefer Cfg.of(Plasmoid.id) (reliably updated by both popup _applyPendingLocFields
    // and KCM Apply via st_* sync) over the in-memory _activeLoc* snapshots which can
    // lag when activeLocation JSON fails to propagate from the KCM context.
    function _locName() {
        return Cfg.of(Plasmoid.id).locationName || _activeLocName || "";
    }
    function _locLat() {
        return Cfg.of(Plasmoid.id).latitude !== 0 ? Cfg.of(Plasmoid.id).latitude : _activeLocLat;
    }
    function _locLon() {
        return Cfg.of(Plasmoid.id).longitude !== 0 ? Cfg.of(Plasmoid.id).longitude : _activeLocLon;
    }

    // Imperative rather than reactive - only notifies subscribers when the
    // boolean value actually flips. A reactive binding re-notifies on every
    // _activeLocName change (even true→true), which triggers FullView Layout
    // resize cascades costing ~70ms on every location switch.
    property bool hasSelectedTown: false
    function _updateHasSelectedTown() {
        var name = Cfg.of(Plasmoid.id).locationName || _activeLocName || "";
        var next;
        if (name.trim().length > 0) {
            next = true;
        } else if (Cfg.of(Plasmoid.id).autoDetectLocation) {
            var lat = Cfg.of(Plasmoid.id).latitude !== 0 ? Cfg.of(Plasmoid.id).latitude : _activeLocLat;
            var lon = Cfg.of(Plasmoid.id).longitude !== 0 ? Cfg.of(Plasmoid.id).longitude : _activeLocLon;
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
            var isSimple = (Cfg.of(Plasmoid.id).widgetLayoutMode || "advanced") === "simple";
            if ((Cfg.of(Plasmoid.id).widgetMinWidthMode || "auto") === "manual")
                return Math.max(200, Cfg.of(Plasmoid.id).widgetMinWidth || (isSimple ? 765 : 800));
            return isSimple ? 765 : 800;
        }
        Layout.minimumHeight: {
            if (root.inTray)
                return 0;
            if (!root.hasSelectedTown)
                return 220;
            var isSimple = (Cfg.of(Plasmoid.id).widgetLayoutMode || "advanced") === "simple";
            if ((Cfg.of(Plasmoid.id).widgetMinHeightMode || "auto") === "manual")
                return Math.max(200, Cfg.of(Plasmoid.id).widgetMinHeight || (isSimple ? 550 : 750));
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
            visible: Cfg.of(Plasmoid.id).headerShowLayoutButton !== false
            onTriggered: {
                // Through the popup when it exists, so each mode keeps its popup size.
                if (root.fullRepresentationItem && root.fullRepresentationItem.switchLayoutMode)
                    root.fullRepresentationItem.switchLayoutMode();
                else
                    Cfg.of(Plasmoid.id).widgetLayoutMode = root._isSimpleMode ? "advanced" : "simple";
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

    // All desktop notifications (alerts, rain, snow, UV, space weather, today / tomorrow summaries)
    // live in NotificationManager.qml; this file only tells it when the data has changed.
    NotificationManager {
        id: notifier
        weatherRoot: root
    }

    // "Detect my location automatically" (GeoClue2, then Qt Positioning, then IP geolocation) lives in
    // service/AutoLocation.qml. It writes the coordinates to the configuration, which is what starts the refresh.
    AutoLocation {
        id: autoLocation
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
        _batchingLocation = true;
        Cfg.of(Plasmoid.id).autoDetectLocation = false;
        Cfg.of(Plasmoid.id).activeLocation = JSON.stringify({
            name: loc.name || "",
            lat: loc.lat || 0,
            lon: loc.lon || 0,
            altitude: loc.altitude !== undefined ? loc.altitude : 0,
            timezone: loc.timezone || "",
            countryCode: loc.countryCode || ""
        });
        Cfg.of(Plasmoid.id).locationName = loc.name || "";
        Cfg.of(Plasmoid.id).latitude = loc.lat || 0;
        Cfg.of(Plasmoid.id).longitude = loc.lon || 0;
        if (loc.altitude !== undefined)
            Cfg.of(Plasmoid.id).altitude = loc.altitude;
        // (exact: the values of the place before must not stay when this one has none)
        if (loc.timezone || loc.exact)
            Cfg.of(Plasmoid.id).timezone = loc.timezone || "";
        if (loc.countryCode || loc.exact)
            Cfg.of(Plasmoid.id).countryCode = loc.countryCode || "";
        _batchingLocation = false;
        _pendingLoc = null;
        _pendingFullRefresh = true;
        refreshDebounce.restart();
    }

    /** Write all location fields as a single JSON config entry - one signal, one binding cascade. */
    function applyLocation(loc) {
        if (mapReturn)
            _mapDataShown = true;
        switchingLocation = true;
        // Any other choice of location ends the visit to a place of the map.
        if (!loc.exact && Cfg.of(Plasmoid.id).mapReturnLocation)
            Cfg.of(Plasmoid.id).mapReturnLocation = "";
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

    // ── A place picked on the Weather Map ────────────────────────────────
    // "More details" / "Forecast" of the map's popup move the widget there, the
    // only way those tabs can show it. The location before is kept until the
    // user goes back (FullView's bar) or chooses another one.
    signal openTabRequested(int tab)

    // Set by the map while it is full screen: that closes the popup, which is
    // then no reason to leave the place.
    property bool mapFullScreen: false

    // Closing the popup goes back to the location chosen before the map's.
    onExpandedChanged: {
        if (expanded || Plasmoid.formFactor === 0)
            return;
        Qt.callLater(function () {
            if (!root.expanded && !root.mapFullScreen)
                root.returnFromMapLocation();
        });
    }

    readonly property var mapReturn: {
        try {
            var r = JSON.parse(Cfg.of(Plasmoid.id).mapReturnLocation || "null");
            // The settings follow a choice 800 ms later: until then it is the pending one
            var lat = _pendingLoc ? _pendingLoc.lat : Cfg.of(Plasmoid.id).latitude;
            var lon = _pendingLoc ? _pendingLoc.lon : Cfg.of(Plasmoid.id).longitude;
            if (r && r.prev && r.to && Math.abs(r.to.lat - lat) < 0.001 && Math.abs(r.to.lon - lon) < 0.001)
                return r.prev;
        } catch (e) {}
        return null;
    }

    // Another place was chosen and its data has not arrived yet: the new name is
    // over the old values until then (FullView's hero shows a spinner).
    property bool switchingLocation: false
    // The data on hand is (still) that of a place of the map.
    property bool _mapDataShown: false
    // A place of the map is only looked at: no notifications about it, and none
    // on the way back until the data of the own place is here again.
    readonly property bool notificationsPaused: mapReturn !== null || _mapDataShown
    onMapReturnChanged: {
        if (mapReturn)
            _mapDataShown = true;
    }
    // (in case no refresh follows a choice)
    Timer {
        interval: 45000
        running: root.switchingLocation
        onTriggered: root.switchingLocation = false
    }

    function showLocationFromMap(loc) {
        var c = Cfg.of(Plasmoid.id);
        // A second jump keeps the first location as the way back.
        var prev = mapReturn || {
            name: c.locationName || "",
            lat: c.latitude,
            lon: c.longitude,
            altitude: c.altitude,
            timezone: c.timezone || "",
            countryCode: c.countryCode || "",
            autoDetect: c.autoDetectLocation === true
        };
        c.mapReturnLocation = JSON.stringify({
            prev: prev,
            to: {
                lat: loc.lat,
                lon: loc.lon
            }
        });
        loc.exact = true;
        applyLocation(loc);
    }

    function returnFromMapLocation() {
        var prev = mapReturn;
        if (!prev)
            return;
        _mapDataShown = true;
        switchingLocation = true;
        Cfg.of(Plasmoid.id).mapReturnLocation = "";
        _locPersistTimer.stop();
        activeLocStaged = prev;
        _pendingLoc = Object.assign({
            exact: true
        }, prev);
        _applyPendingLocFields();
        if (prev.autoDetect) {
            Cfg.of(Plasmoid.id).autoDetectLocation = true;
            autoLocation._startAutoDetect();
        }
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

    // Loading the hourly forecast (one request for all days where the provider can, the cache, the day on screen)
    // lives in service/HourlyLoader.qml. The three entry points below stay on this item: the views and the
    // notification code call them on weatherRoot, and the provider scripts hand their answer to setHourlyResult.
    HourlyLoader {
        id: hourlyLoaderImpl
        weatherRoot: root
        service: weatherService
    }
    readonly property var hourlyLoader: hourlyLoaderImpl
    function fetchHourlyForDate(dateStr, reload) {
        return hourlyLoader.fetchHourlyForDate(dateStr, reload);
    }
    function setHourlyResult(dateStr, arr) {
        return hourlyLoader.setHourlyResult(dateStr, arr);
    }
    function fetchHourlyForDateDirect(dateStr, callback, reuseFresh) {
        return hourlyLoader.fetchHourlyForDateDirect(dateStr, callback, reuseFresh);
    }

    // ══════════════════════════════════════════════════════════════════════
    // Value formatters - delegate pure math to weather.js, inject config here
    // ══════════════════════════════════════════════════════════════════════

    // ── Global date / time format ────────────────────────────────────────────
    // Settings → Misc → Date and Time. Every date or time the widget shows (panel,
    // tooltip, header, Details, Forecast, History, Simple view, alerts) goes
    // through the helpers below, so one setting changes them all. The old
    // header-only keys are the fallback until the new setting has been chosen.
    readonly property string dateFormatSetting: Cfg.of(Plasmoid.id).displayDateFormat || Cfg.of(Plasmoid.id).headerDateFormat || "locale-long"
    readonly property string timeFormatSetting: Cfg.of(Plasmoid.id).displayTimeFormat || Cfg.of(Plasmoid.id).headerTimeFormat || "locale"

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

    // Returns the effective temperature unit, respecting "kde" locale mode.
    function _tempUnit() {
        if (Cfg.of(Plasmoid.id).unitsMode === "kde")
            return Qt.locale().measurementSystem === 1 ? "F" : "C";
        return Cfg.of(Plasmoid.id).temperatureUnit || "C";
    }
    function tempValue(celsius, context) {
        if (W.isNotSupported(celsius))
            return i18n("N/A");
        var unit = _tempUnit();
        var primary = W.formatTemp(celsius, unit, Cfg.of(Plasmoid.id).roundValues, Cfg.of(Plasmoid.id).showTempUnit);
        if (!Cfg.of(Plasmoid.id).dualTempEnabled)
            return primary;
        var inCtx = (context === "panel" && Cfg.of(Plasmoid.id).dualTempInPanel) || (context === "tooltip" && Cfg.of(Plasmoid.id).dualTempInTooltip) || (context !== "panel" && context !== "tooltip" && Cfg.of(Plasmoid.id).dualTempInWidget);
        if (!inCtx)
            return primary;
        var altUnit = (unit === "C") ? "F" : "C";
        var sep = Cfg.of(Plasmoid.id).dualTempSeparator !== undefined ? Cfg.of(Plasmoid.id).dualTempSeparator : " / ";
        var secondary = W.formatTemp(celsius, altUnit, Cfg.of(Plasmoid.id).roundValues, Cfg.of(Plasmoid.id).showTempUnit);
        return Cfg.of(Plasmoid.id).dualTempSwapOrder ? secondary + sep + primary : primary + sep + secondary;
    }

    function _windUnit() {
        if (Cfg.of(Plasmoid.id).unitsMode === "kde")
            return Qt.locale().measurementSystem === 1 ? "mph" : "kmh";
        return Cfg.of(Plasmoid.id).windSpeedUnit || "kmh";
    }
    function windValue(kmh) {
        if (isNaN(kmh) || kmh === null || kmh === undefined)
            return "--";
        var unit = _windUnit();
        return W.formatWindValue(kmh, unit) + " " + i18n(W.windUnitLabel(unit));
    }

    function _pressureUnit() {
        if (Cfg.of(Plasmoid.id).unitsMode === "kde")
            return Qt.locale().measurementSystem === 1 ? "inHg" : "hPa";
        return Cfg.of(Plasmoid.id).pressureUnit || "hPa";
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
        if (Cfg.of(Plasmoid.id).unitsMode === "kde")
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

    // Display texts of the values (UV, air quality, pollen, space weather, snow, alerts, Kp forecast) live in
    // service/TextHelpers.qml. The views, the panel and the notifications call them on weatherRoot, so each one
    // stays here as a one-line forwarder.
    // "Keep no cache on disk" (Radar settings): deletes what was saved before.
    MapDiskCacheEraser {}

    TextHelpers {
        id: textHelpersImpl
        weatherRoot: root
    }
    readonly property var textHelpers: textHelpersImpl
    function kpForecastForDate(dateStr) {
        return textHelpers.kpForecastForDate(dateStr);
    }
    function kpForecastForHour(dateStr, hhmm) {
        return textHelpers.kpForecastForHour(dateStr, hhmm);
    }
    function uvIndexText(uv) {
        return textHelpers.uvIndexText(uv);
    }
    function airQualityText() {
        return textHelpers.airQualityText();
    }
    function pollenText() {
        return textHelpers.pollenText();
    }
    function spaceWeatherText() {
        return textHelpers.spaceWeatherText();
    }
    function snowDepthText(cm) {
        return textHelpers.snowDepthText(cm);
    }
    function alertColorPriority(color) {
        return textHelpers.alertColorPriority(color);
    }
    function primaryAlert() {
        return textHelpers.primaryAlert();
    }
    function alertsText() {
        return textHelpers.alertsText();
    }
    function alertTypeGlyph(typeNum) {
        return textHelpers.alertTypeGlyph(typeNum);
    }
    function _hourSampleEpoch(dateStr, hhmm) {
        return textHelpers._hourSampleEpoch(dateStr, hhmm);
    }

    // Weather code -> text / icon / glyph, day or night, today's date, the moon: service/ConditionHelpers.qml.
    // Called on weatherRoot from the views, the panel and the icon resolver, so each stays here as a one-line forwarder.
    ConditionHelpers {
        id: conditionsImpl
        weatherRoot: root
    }
    readonly property var conditions: conditionsImpl
    readonly property string _iconsBaseDir: conditions._iconsBaseDir
    readonly property int _nowTick: conditions._nowTick
    function weatherCodeToText(code, night) {
        return conditions.weatherCodeToText(code, night);
    }
    function _conditionSvgStem(code, night) {
        return conditions._conditionSvgStem(code, night);
    }
    function isTodayDateStr(ds) {
        return conditions.isTodayDateStr(ds);
    }
    function isDailyRowToday(di) {
        return conditions.isDailyRowToday(di);
    }
    function getSimpleModeIconSource() {
        return conditions.getSimpleModeIconSource();
    }
    function getMultilineModeIconSource() {
        return conditions.getMultilineModeIconSource();
    }
    function _conditionGlyph(code, night) {
        return conditions._conditionGlyph(code, night);
    }
    function isNightTime() {
        return conditions.isNightTime();
    }
    function moonPhaseLabel(date) {
        return conditions.moonPhaseLabel(date);
    }
    function moonPhaseGlyph(date) {
        return conditions.moonPhaseGlyph(date);
    }

    onWeatherAlertsChanged: {
        Dbg.mark("Alerts", "alerts updated", (weatherAlerts ? weatherAlerts.length : 0) + " active alert(s)" + (weatherAlerts && weatherAlerts.length > 0 ? ": " + weatherAlerts.map(function (a) {
                return (a.headline || a.event || "?") + " [" + (a.severity || a.color || "?") + "]";
            }).join("; ") : ""));
        notifier._evaluateNotifications();
    }
    onDailyDataChanged: notifier._evaluateNotifications()
    onUvIndexChanged: notifier._evaluateNotifications()
    onSpaceWeatherChanged: {
        Dbg.mark("Space Weather", "space-weather data updated", Dbg.shape(spaceWeather, 300));
        notifier._evaluateNotifications();
    }

    onLoadingChanged: {
        if (!loading) {
            weatherService._safetyTimer.stop();
            if (weatherData && !isNaN(weatherData.temperatureC))
                conditions._computeMoonTimes();
            // The rain/snow/tomorrow window is re-fetched right away only when something changed
            // that it depends on (a manual refresh, or the refresh ended up on another provider
            // than the one the window came from). Otherwise it stays on its own schedule (the
            // refresh interval, checked every 30 s) instead of asking for the same hours again
            // after every refresh.
            var _manualRefresh = _manualRefreshPending;
            _manualRefreshPending = false;
            var _provChanged = notifier._notificationHourlyProvUsed !== _effectiveHourlyProvider();
            // The data of a newly chosen place is here (not that of a refresh before it)
            var _resumed = false;
            if (!_pendingLoc && !refreshDebounce.running) {
                switchingLocation = false;
                if (_mapDataShown && mapReturn === null) {
                    _mapDataShown = false;
                    _resumed = true;
                    notifier._notificationHourlyWindow = [];
                }
            }
            if ((_manualRefresh || _provChanged) && hasSelectedTown && (notifier._notificationTypeEnabled("rain") || notifier._notificationTypeEnabled("snow") || notifier._notificationTypeEnabled("tomorrow")))
                Dbg.log("Hourly", "refresh finished → re-fetching the notification hours now (" + (_manualRefresh ? "manual refresh" : "provider is now '" + _effectiveHourlyProvider() + "'") + ")");
            notifier._refreshNotificationRainWindowIfNeeded(_manualRefresh || _provChanged || _resumed);
            notifier._evaluateNotifications();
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

    // What each panel chip shows (glyph / icon / text of a panel item token) lives in panel/PanelItems.qml;
    // CompactView and TooltipContent reach it as weatherRoot.panelItems.
    PanelItems {
        id: panelItemsImpl
        weatherRoot: root
    }
    readonly property var panelItems: panelItemsImpl

    /** Maps a WMO code + night flag to a condition custom icon key.
     *  Delegates to ConfigUtils.resolveConditionKey() - single source of truth. */
    function _resolveConditionKey(code, night) {
        return ConfigUtils.resolveConditionKey(code, night);
    }

    // ══════════════════════════════════════════════════════════════════════
    // Font helper - sub-views call weatherRoot.wf(px, bold)
    // ══════════════════════════════════════════════════════════════════════

    function wf(pixelSize, bold) {
        if (Cfg.of(Plasmoid.id).useSystemFont)
            return Qt.font({
                bold: bold || false
            });
        return Qt.font({
            family: Cfg.of(Plasmoid.id).fontFamily || "sans-serif",
            pixelSize: Cfg.of(Plasmoid.id).fontSize ? Cfg.of(Plasmoid.id).fontSize + (pixelSize - 11) : pixelSize,
            bold: (Cfg.of(Plasmoid.id).fontBold || bold) || false
        });
    }

    // wpf() - panel-specific font (uses panelUseSystemFont / panelFontFamily / panelFontBold).
    // The pixelSize parameter is always used as-is (multiline derives it from row height;
    // single-line passes panelFontPx which already incorporates panelFontSize).
    // wpf() - panel font; in manual mode converts stored pointSize to pixelSize.
    // Platform.FontDialog returns pointSize; Qt.font() needs pixelSize.
    // Standard 96 dpi conversion: 1pt = 4/3 px.
    function wpf(pixelSize, bold) {
        if (Cfg.of(Plasmoid.id).panelUseSystemFont)
            return Qt.font({
                pixelSize: pixelSize,
                bold: bold || false
            });
        var savedPt = Cfg.of(Plasmoid.id).panelFontSize || 0;
        var usePx = (savedPt > 0) ? Math.round(savedPt * 4 / 3) : pixelSize;
        return Qt.font({
            family: Cfg.of(Plasmoid.id).panelFontFamily || Kirigami.Theme.defaultFont.family,
            pixelSize: usePx,
            bold: (Cfg.of(Plasmoid.id).panelFontBold || bold) || false
        });
    }

    // ══════════════════════════════════════════════════════════════════════
    // Navigation helpers
    // ══════════════════════════════════════════════════════════════════════

    // The settings, at Appearance > Widget > Details (the dialog opens on its first
    // page; ui/config/shared/SettingsJump.qml takes it on from there)
    function openDetailsSettings() {
        Plasmoid.configuration.settingsPageRequest = "details:" + Date.now();
        openLocationSettings();
    }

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
        interval: Math.max(5, Cfg.of(Plasmoid.id).refreshIntervalMinutes) * 60000
        running: Cfg.of(Plasmoid.id).autoRefresh
        repeat: true
        onTriggered: {
            Dbg.log("Refresh", "auto-refresh timer fired (every " + Math.max(5, Cfg.of(Plasmoid.id).refreshIntervalMinutes) + " min)");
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
            notifier._refreshNotificationRainWindowIfNeeded(false);
            notifier._evaluateNotifications();
        }
    }

    // Config-change debounce - coalesces rapid-fire signals that occur when
    // KDE KCM applies all st_ values at once on Apply/OK.  latitude, longitude,
    // timezone and locationName are written to Cfg.of(Plasmoid.id) one by one;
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
        if (Cfg.of(Plasmoid.id).weatherProvider !== "pirateWeather")
            _pendingFullRefresh = true;
        refreshDebounce.restart();
    }
    Timer {
        id: refreshDebounce
        interval: 600
        repeat: false
        onTriggered: {
            var aqOnly = root._pendingAqiOnlyRefresh && !root._pendingFullRefresh && Cfg.of(Plasmoid.id).weatherProvider === "pirateWeather";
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
                notifier._refreshNotificationRainWindowIfNeeded(true);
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

    // ── Debug mode (Settings → General → Debug) ──────────────────────────────
    // js/core/debug.js is a .pragma library, so it cannot read Plasmoid itself: this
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
        Dbg.dumpConfig("Startup", Cfg.of(Plasmoid.id), _debugConfigKeys);
        Dbg.log("Debug", "API keys are never printed - only whether one is set. URLs in the log have their key/appid/token parameters removed.");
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
        running: Cfg.of(Plasmoid.id).debugMode === true && root._stallWatchActive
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
        if (Cfg.of(Plasmoid.id).debugMode === undefined)
            Dbg.warn("Debug", "config key 'debugMode' does not exist - add the <entry name=\"debugMode\" type=\"Bool\"> to contents/config/main.xml, then restart plasmashell. Debug output stays off until then.");
        var on = Cfg.of(Plasmoid.id).debugMode === true;
        Dbg.configure(Cfg.of(Plasmoid.id), source);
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
        Cfg.of(Plasmoid.id).weatherMapCacheActiveMB = 0;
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
        var s = Cfg.of(Plasmoid.id).activeLocation || "{}";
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
        weatherCache._restoreWeatherCache();   // the last known weather at once, replaced by the first refresh
        weatherCache._pressureHistLoad();      // earlier pressure readings, for the tendency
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
        notifier._loadNotificationSentKeys();
        notifier._loadAlertNotificationState();
        notifier._loadAlertTypeSettings();
        notifier._refreshNotificationRainWindowIfNeeded(true);
        notifier._evaluateNotifications();
        if (Cfg.of(Plasmoid.id).autoDetectLocation) {
            Dbg.log("Location", "automatic location detection is ON → starting tier 1 (GeoClue2)");
            autoLocation._startAutoDetect();
        }
        Dbg.mark("Startup", "main.qml Component.onCompleted finished", "everything after this is asynchronous (network, timers)");
    }

    Connections {
        target: Cfg.of(Plasmoid.id)
        function onDebugFiltersOffChanged() {
            Dbg.setFilters(Cfg.of(Plasmoid.id).debugFiltersOff);
        }
        function onDebugModeChanged() {
            root._syncDebugMode("changed in Settings");
        }
        function onActiveLocationChanged() {
            var s = Cfg.of(Plasmoid.id).activeLocation || "{}";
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
            Dbg.log("Refresh", "setting changed: locationName → \"" + Cfg.of(Plasmoid.id).locationName + "\"" + (root._batchingLocation ? " (batched, refresh follows once)" : " → refresh scheduled"));
            root._updateHasSelectedTown();
            root.weatherAlerts = [];
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onLatitudeChanged() {
            Dbg.log("Refresh", "setting changed: latitude → " + Cfg.of(Plasmoid.id).latitude + (root._batchingLocation ? " (batched)" : " → refresh scheduled"));
            root._pendingRainWindowRefresh = true;
            root.weatherAlerts = [];
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onLongitudeChanged() {
            Dbg.log("Refresh", "setting changed: longitude → " + Cfg.of(Plasmoid.id).longitude + (root._batchingLocation ? " (batched)" : " → refresh scheduled"));
            root._pendingRainWindowRefresh = true;
            root.weatherAlerts = [];
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onTimezoneChanged() {
            Dbg.log("Refresh", "setting changed: timezone → " + Cfg.of(Plasmoid.id).timezone);
            root._pendingRainWindowRefresh = true;
            if (!root._batchingLocation) {
                root._pendingFullRefresh = true;
                refreshDebounce.restart();
            }
        }
        function onWeatherProviderChanged() {
            Dbg.log("Refresh", "setting changed: weather provider → " + Cfg.of(Plasmoid.id).weatherProvider + " → refresh scheduled");
            root._pendingRainWindowRefresh = true;
            root._pendingFullRefresh = true;
            weatherService.invalidateAqiRequests();
            refreshDebounce.restart();
        }
        function onAemetApiKeyChanged() {
            if (Cfg.of(Plasmoid.id).weatherProvider !== "aemet")
                return;
            // (without this a replaced key is only used at the next scheduled refresh)
            Dbg.log("Refresh", "setting changed: AEMET API key → refresh scheduled");
            root._pendingRainWindowRefresh = true;
            root._pendingFullRefresh = true;
            refreshDebounce.restart();
        }
        function onForecastDaysChanged() {
            Dbg.log("Refresh", "setting changed: forecast days → " + Cfg.of(Plasmoid.id).forecastDays + " → refresh scheduled");
            root._pendingRainWindowRefresh = true;
            root._pendingFullRefresh = true;
            refreshDebounce.restart();
        }
        function onAqiStandardChanged() {
            Dbg.log("Refresh", "setting changed: air-quality standard → " + Cfg.of(Plasmoid.id).aqiStandard + " → AQ refresh scheduled");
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
            notifier._evaluateNotifications();
        }
        function onAlertNotificationsYellowEnabledChanged() {
            notifier._evaluateNotifications();
        }
        function onAlertNotificationsOrangeEnabledChanged() {
            notifier._evaluateNotifications();
        }
        function onAlertNotificationsRedEnabledChanged() {
            notifier._evaluateNotifications();
        }
        function onAlertNotificationsRepeatEnabledChanged() {
            notifier._evaluateNotifications();
        }
        function onAlertNotificationsIncludeTestsChanged() {
            notifier._evaluateNotifications();
        }
        function onAlertNotificationsRepeatMinutesChanged() {
            notifier._evaluateNotifications();
        }
        function onAlertNotificationsTypeSettingsChanged() {
            notifier._loadAlertTypeSettings();
            notifier._evaluateNotifications();
        }
        function onNotificationAlertsDaysChanged() {
            notifier._evaluateNotifications();
        }
        function onNotificationAlertsTimesChanged() {
            notifier._evaluateNotifications();
        }
        // Toggling a category back ON must not immediately fire it just
        // because Apply was hit - it should stay silent until its next
        // natural occurrence. So pre-mark today's key as "already sent"
        // rather than clearing it (which would make _evaluateNotifications()
        // treat it as never-fired and send right away).
        function onNotificationTodayEnabledChanged() {
            if (Cfg.of(Plasmoid.id).notificationTodayEnabled) {
                var dateKey = (root.dailyData && root.dailyData[0] && root.dailyData[0].dateStr) || Qt.formatDate(new Date(), "yyyy-MM-dd");
                notifier._markNotificationSentKey("today:" + dateKey);
            }
            notifier._evaluateNotifications();
        }
        function onNotificationTodayTimeChanged() {
            notifier._evaluateNotifications();
        }
        function onNotificationTomorrowEnabledChanged() {
            if (Cfg.of(Plasmoid.id).notificationTomorrowEnabled) {
                var d = root.dailyData && root.dailyData[1];
                if (d && d.dateStr)
                    notifier._markNotificationSentKey("tomorrow:" + d.dateStr);
            }
            notifier._refreshNotificationRainWindowIfNeeded(true);
            notifier._evaluateNotifications();
        }
        function onNotificationTomorrowTimeChanged() {
            notifier._evaluateNotifications();
        }
        function onNotificationRainEnabledChanged() {
            if (Cfg.of(Plasmoid.id).notificationRainEnabled)
                notifier._suppressRainNotificationOnce = true;
            notifier._refreshNotificationRainWindowIfNeeded(true);
            notifier._evaluateNotifications();
        }
        function onNotificationSnowEnabledChanged() {
            if (Cfg.of(Plasmoid.id).notificationSnowEnabled)
                notifier._suppressSnowNotificationOnce = true;
            notifier._refreshNotificationRainWindowIfNeeded(true);
            notifier._evaluateNotifications();
        }
        function onNotificationUvEnabledChanged() {
            notifier._evaluateNotifications();
        }
        function onNotificationUvTimeChanged() {
            notifier._evaluateNotifications();
        }
        function onNotificationSpaceWeatherEnabledChanged() {
            notifier._evaluateNotifications();
        }
        function onNotificationSpaceWeatherTimeChanged() {
            notifier._evaluateNotifications();
        }
        function onPanelInfoModeChanged() {
            root.panelScrollIndex = 0;
        }
    }
}
