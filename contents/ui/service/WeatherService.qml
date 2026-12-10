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
 * WeatherService.qml - Weather API service layer
 *
 * Usage in main.qml:
 *   WeatherService { id: weatherService; weatherRoot: root }
 *
 * Providers are split into separate files under providers/.
 */
import QtQuick
import org.kde.plasma.plasmoid

import "../js/core/weather.js" as W
import "../js/environment/airQuality.js" as AQI
import "../js/core/debug.js" as Dbg
import "../js/core/appInfo.js" as AppInfo
import "../js/network/sharedGet.js" as Shared
import "../js/network/refusals.js" as Refusals

// NOTE: the 12 provider .js modules are intentionally NOT imported here.
// They live in Providers.qml, which is created lazily on the first fetch
// (see _providers()) so ~3.7k lines of provider JS stay off the shell-startup
// critical path. W stays imported because fetchHourlyForDateDirect uses it inline.

QtObject {
    id: service

    // ── Public interface ──────────────────────────────────────────────────
    /** Reference to the PlasmoidItem root - set from main.qml */
    property var weatherRoot

    property string _updateProvider: ""
    property real _updateTimestampMs: 0

    // ── Lazy provider dispatcher ─────────────────────────────────────────
    // Providers.qml (which imports all 12 provider modules) is loaded on first
    // use instead of at widget construction, keeping provider JS off the shell-
    // startup path. createComponent is synchronous for local files, so the
    // object is ready immediately after the first call.
    property var _providersComponent: null
    property var _providersObj: null
    function _providers() {
        if (_providersObj)
            return _providersObj;
        var _loadWatch = Dbg.stopwatch();
        if (!_providersComponent)
            _providersComponent = Qt.createComponent(Qt.resolvedUrl("Providers.qml"));
        if (_providersComponent.status === Component.Ready) {
            _providersObj = _providersComponent.createObject(service);
            Dbg.mark("WeatherService", "Providers.qml loaded", "parsing + compiling all provider modules took " + _loadWatch.ms() + " ms (lazy, first fetch only)");
        } else if (_providersComponent.status === Component.Error) {
            Dbg.warn("WeatherService", "Failed to load Providers.qml:", _providersComponent.errorString());
        }
        return _providersObj;
    }

    // ── Config mirrors (accessible from non-pragma JS providers) ──────────
    // Read directly from individual Plasmoid.configuration entries.
    // KCM Apply syncs cfg_* → Plasmoid.configuration.* for these keys.
    // The popup's _applyPendingLocFields() also writes them directly.
    // NOTE: We intentionally do NOT read from activeLocation here because
    // the KCM framework has no cfg_activeLocation property and therefore
    // never syncs it - the JSON would stay stale after KCM Apply.
    readonly property real latitude: Plasmoid.configuration.latitude
    readonly property real longitude: Plasmoid.configuration.longitude
    readonly property string timezone: (Plasmoid.configuration.timezone || "").trim()
    readonly property int forecastDays: Plasmoid.configuration.forecastDays
    readonly property real altitude: Plasmoid.configuration.altitude
    readonly property string countryCode: (Plasmoid.configuration.countryCode || "").toUpperCase()
    // Air-quality standard: "auto" resolves US AQI/European CAQI/Canadian
    // AQHI from countryCode; otherwise an explicit "us"/"eu"/"ca" override.
    readonly property string aqiStandardOverride: Plasmoid.configuration.aqiStandard || "auto"
    // Open-Meteo model selection ("auto" = official national high-res model by
    // country; "default" = global best_match; otherwise a literal models= id).
    readonly property string openMeteoModel: Plasmoid.configuration.openMeteoModel || "auto"
    readonly property string locationName: Plasmoid.configuration.locationName || ""
    // Alerts source: "native" (provider alerts + MeteoAlarm/NWS fallback),
    // "librewxr" (LibreWXR worldwide CAP alerts API), or "foss" (KDE FOSS
    // Public Alert Server - worldwide CAP alerts).
    readonly property string alertsProvider: Plasmoid.configuration.alertsProvider || "native"
    // Base URL shared with the LibreWXR radar view (librewxrUrl config entry)
    readonly property string librewxrBaseUrl: {
        var u = (Plasmoid.configuration.librewxrUrl || "https://api.librewxr.net").trim();
        u = u.replace(/\/+$/, "");
        return u || "https://api.librewxr.net";
    }
    // Base URL for the FOSS Public Alert Server (self-hostable; default is
    // KDE's public instance at https://alerts.kde.org).
    readonly property string fossBaseUrl: {
        var u = (Plasmoid.configuration.fossAlertUrl || "https://alerts.kde.org").trim();
        u = u.replace(/\/+$/, "");
        return u || "https://alerts.kde.org";
    }

    /**
     * Preferred alert language for the current location, as a lowercase
     * primary language subtag ("de", "fr", ...). "" means "native": the
     * alert parsers then keep their default (non-English info block first).
     * Read at fetch time, so a settings change applies on the next refresh.
     * Keys are "lat,lon" with 4 decimals, matching the Alerts settings tab.
     */
    function alertsLanguageForLocation() {
        if (Plasmoid.configuration.alertsLanguageNative !== false)
            return "";
        var map;
        try {
            map = JSON.parse(Plasmoid.configuration.alertsLanguageByLocation || "{}");
        } catch (e) {
            return "";
        }
        if (!map || typeof map !== "object")
            return "";
        var lat = parseFloat(latitude), lon = parseFloat(longitude);
        if (isNaN(lat) || isNaN(lon))
            return "";
        var v = map[lat.toFixed(4) + "," + lon.toFixed(4)];
        return (typeof v === "string") ? v.toLowerCase() : "";
    }

    // ── Private: API key helpers ─────────────────────────────────────────
    function _owKey() {
        return (Plasmoid.configuration.owApiKey || "").trim();
    }
    function _waKey() {
        return (Plasmoid.configuration.waApiKey || "").trim();
    }
    function _pwKey() {
        return (Plasmoid.configuration.pwApiKey || "").trim();
    }
    function _vcKey() {
        return (Plasmoid.configuration.vcApiKey || "").trim();
    }
    function _tioKey() {
        return (Plasmoid.configuration.tioApiKey || "").trim();
    }
    function _sgKey() {
        return (Plasmoid.configuration.sgApiKey || "").trim();
    }
    function _wbKey() {
        return (Plasmoid.configuration.wbApiKey || "").trim();
    }
    function _qwKey() {
        return (Plasmoid.configuration.qwApiKey || "").trim();
    }
    function _qwHost() {
        var h = (Plasmoid.configuration.qwApiHost || "").trim();
        if (!h)
            return "https://devapi.qweather.com";
        // Strip trailing slash
        return h.replace(/\/+$/, "");
    }
    function _aemetKey() {
        return (Plasmoid.configuration.aemetApiKey || "").trim();
    }

    // ── Private: location helpers ────────────────────────────────────────
    /**
     * True when the configured location is in Spain - used to gate AEMET,
     * which has zero coverage elsewhere. Prefers the resolved countryCode;
     * falls back to a quick bounding-box check (peninsula + Balearics +
     * Canary Islands) when it isn't set yet (e.g. right after a location
     * switch, before reverse-geocoding lands), mirroring alerts.js's
     * _looksLikeUS() fallback for the same situation.
     */
    function _isSpainLocation() {
        if (countryCode.length > 0)
            return countryCode === "ES";
        var lat = latitude, lon = longitude;
        if (isNaN(lat) || isNaN(lon))
            return false;
        if (lat >= 35.8 && lat <= 43.9 && lon >= -9.5 && lon <= 4.4)
            return true;    // peninsula + Balearics
        if (lat >= 27.5 && lat <= 29.5 && lon >= -18.3 && lon <= -13.3)
            return true; // Canary Islands
        return false;
    }

    // ── Private: space weather cache timestamp ──────────────────────────
    property real _lastSpaceWeatherFetch: 0

    // ── Request lifecycle - generation guard ────────────────────────────
    // _refreshGen increments on each refreshNow().  Callbacks captured at
    // send time compare their gen to the live value; a mismatch means a
    // newer refresh has started and the callback should silently bail out.
    // We intentionally do NOT call abort() on old XHRs - Qt QML's
    // XMLHttpRequest.abort() can block the JS thread on some platforms.
    property int _refreshGen: 0
    // Provider-side staging buffers used across multi-request fetch flows.
    // These must exist as declared QML properties because JS providers cannot
    // assign arbitrary new properties onto the WeatherService object.
    property var _tio_cur: null
    property var _wb_cur: null
    property var _qw_cur: null
    // BBC Weather is keyed by a numeric location id (not lat/lon). We cache the
    // id resolved from the locator service, keyed by rounded coordinates, so
    // repeat refreshes for the same location skip the extra lookup request.
    property string _bbcLocId: ""
    property string _bbcLocKey: ""
    // AEMET is keyed by a 5-digit INE municipio code, resolved by nearest-
    // match against the ~8,100-entry master list - now a bundled local
    // dataset (providers/weather/data/aemetMunicipios.js, see aemet.js's
    // "MUNICIPALITY RESOLUTION" comment) rather than a live fetch, so this
    // is populated synchronously on first use and never touches the
    // network. The resolved id itself is additionally cached keyed by
    // rounded coordinates, same pattern as _bbcLocId/_bbcLocKey above, and
    // seeded from persisted config (see _persistAemetMunicipio below) so a
    // Plasma restart doesn't even repeat the nearest-match scan for a
    // location that hasn't changed.
    property var _aemetMunicipios: null
    property string _aemetMuniId: Plasmoid.configuration.aemetMuniId || ""
    property string _aemetMuniKey: Plasmoid.configuration.aemetMuniKey || ""

    /** Write-through for the resolved municipio, called by aemet.js's
     *  _resolveMunicipio once a lookup succeeds. Guarded so a config schema
     *  without these keys degrades to in-memory-only caching (the previous
     *  behaviour) instead of throwing inside a provider callback. */
    function _persistAemetMunicipio(k, id) {
        try {
            Plasmoid.configuration.aemetMuniKey = k;
            Plasmoid.configuration.aemetMuniId = id;
            Plasmoid.configuration.writeConfig();
        } catch (e) {
            Dbg.warn("WeatherService", "Could not persist AEMET municipio:", e);
        }
    }
    // The daily (7-day) and hourly (~48h) products - time-cached (20 min,
    // see aemet.js's AEMET_CACHE_TTL_MS) rather than just per-refresh-
    // generation, since AEMET only regenerates these a few times a day, so
    // most refreshes at typical widget intervals can reuse the last fetch
    // outright. Shared by fetchCurrent's current-conditions refinement, a
    // single expanded Forecast day, and "expand all days" - see aemet.js's
    // _withDailyData()/_withHourlyData().
    property var _aemetDailyCache: null
    property var _aemetDailyPending: null
    property var _aemetHourlyCache: null
    property var _aemetHourlyPending: null
    // Timestamps (ms) of AEMET requests actually sent in roughly the last
    // 60 s - aemet.js's _aemetBudgetOk()/_aemetBudgetRecord() self-throttle
    // against this so the widget can't push its own key over AEMET's
    // ~50 req/min limit; see aemet.js's "429 (rate limit) DEFENSE" comment.
    property var _aemetRequestLog: []
    // Consecutive AEMET failures for the *sole-provider* auto-retry below -
    // drives its exponential backoff. Reset to 0 by a successful fetch (see
    // aemet.js's fetchCurrent combine()) or by refreshNow(force=true) - i.e.
    // a manual refresh starts backoff fresh rather than wherever it had
    // escalated to. Switching weatherProvider away from "aemet" does NOT
    // reset it - harmless, since the timer's onTriggered re-checks
    // weatherProvider and no-ops if it's no longer "aemet" - but backoff
    // will resume from its old point if the person switches back to AEMET
    // while it's still failing.
    property int _aemetRetryAttempt: 0
    // Set by aemet.js when any AEMET request comes back HTTP 429 (its
    // documented ~50 req/min-per-key limit) - checked once, in
    // _tryProvider's chain-exhaustion branch below, to show a specific
    // "rate limited" message instead of a generic "Failed: AEMET".
    property bool _aemetRateLimited: false
    // True once the current provider has written native alerts for this
    // refresh generation - lets _fetchAlertsIfNeeded() decide whether to
    // fall back to AlertsJS without having to blank weatherRoot.weatherAlerts
    // up front (which would hide a still-valid alert for the fetch duration).
    property bool _nativeAlertsSetThisGen: false
    // True once the selected provider has written a native air-quality index
    // for this refresh generation. The shared Open-Meteo AQ fetch uses this
    // flag to avoid overwriting it; Pirate Weather requests pollen only.
    property bool _nativeAqiSetThisGen: false
    // Independent from weather refresh generations: changing AQ display
    // settings can fetch Pirate Weather AQ data without restarting weather.
    property int _aqiSettingsGen: 0
    // Per-generation accumulator behind _mergeAqiData(), which combines
    // partial AQ patches without letting a later response overwrite fields.
    property var _aqiAccum: null
    property int _aqiAccumGen: -1

    property var _activeProviderChain: null
    property int _activeProviderIndex: -1
    // Debug-mode timing (see js/core/debug.js): when the current refresh / the current
    // provider attempt started. Only read by Dbg.* calls.
    property real _chainStartMs: 0
    property real _providerStartMs: 0

    // Safety timer - if a provider stays loading for 20 s, advance the chain
    // so the widget never gets stuck in "Loading…" forever.
    property Timer _safetyTimer: Timer {
        interval: 20000
        repeat: false
        onTriggered: {
            if (weatherRoot && weatherRoot.loading) {
                Dbg.warn("WeatherService", "Provider '" + service._activeProviderChain[service._activeProviderIndex] + "' did not answer within 20 s → moving on to the next one");
                Dbg.logPending("WeatherService");
                service.refreshNow(false, true, service._activeProviderChain.slice(), service._activeProviderIndex + 1);
            }
        }
    }

    property Timer _relativeUpdateTimer: Timer {
        interval: 60000
        running: service._updateTimestampMs > 0 && (service._updateProvider || "").length > 0
        repeat: true
        onTriggered: service._refreshRelativeUpdateText()
    }

    // Auto-retry for AEMET specifically, when it was the only provider
    // tried (explicit selection, no fallback) and failed outright. AEMET is
    // the one provider here with a real per-key rate limit, so - unlike
    // every other provider's failure, which gets the three quick retries
    // of _totalFailureRetryTimer below and then waits for the next
    // scheduled refresh or a manual tap - a rate-limited or transient
    // AEMET failure keeps getting automatic retries. The interval backs off
    // exponentially with service._aemetRetryAttempt (set by _tryProvider
    // just before restart(); see there for the exact schedule and for why a
    // FIXED retry interval was itself a real contributor to hitting 429 in
    // the first place) rather than a flat 15 s every time, so a sustained
    // failure (bad key, genuine outage, or - before this refactor - a
    // wrong municipio code 404ing every attempt) tapers off instead of
    // hammering AEMET indefinitely at a constant rate.
    property Timer _aemetAutoRetryTimer: Timer {
        repeat: false
        onTriggered: {
            Dbg.log("WeatherService", "AEMET auto-retry timer fired (attempt " + service._aemetRetryAttempt + ")");
            if ((Plasmoid.configuration.weatherProvider || "adaptive") === "aemet")
                service.refreshNow(false);
        }
    }

    // ── Auto-retry after a total provider-chain failure ─────────────────
    // Waking the laptop fires the resume-detection refresh (see main.qml's
    // heartbeat timer) before NetworkManager has actually reassociated with
    // Wi-Fi and DNS is working again - every provider in the chain fails
    // near-instantly (a connection/DNS error, not a slow per-request
    // timeout), exhausting all 11 within a fraction of a second, well
    // before the network is back. The widget was then stuck on
    // "Failed: ..." until the next scheduled auto-refresh
    // (refreshIntervalMinutes, commonly 15 min) or a manual tap. A short,
    // bounded, backed-off retry covers this - and any other transient
    // network blip - without hammering providers when genuinely offline
    // for a long stretch (e.g. on a plane). The count is reset by any
    // "real" refreshNow() call (manual, periodic, resume, config change)
    // and only preserved across the timer's own auto-retry call, so it
    // can't reset itself back to attempt 1 forever.
    // True when the last total failure was an answer of "no" from every provider tried (a rejected API
    // key, a used-up daily limit - see js/network/refusals.js): the Internet works, so no quick retries and
    // main.qml's connectivity probe stays off.
    property bool _lastFailureRefused: false
    property int _totalFailureRetryCount: 0
    readonly property var _totalFailureRetryDelaysMs: [5000, 15000, 45000]
    property Timer _totalFailureRetryTimer: Timer {
        interval: 5000
        repeat: false
        onTriggered: {
            Dbg.log("WeatherService", "auto-retry after total failure: starting retry " + service._totalFailureRetryCount + "/" + service._totalFailureRetryDelaysMs.length);
            service.refreshNow(false, true);
        }
    }

    // ── Public methods ────────────────────────────────────────────────────

    /** Full weather refresh - current + daily forecast.
     *  force=true bypasses the space weather fetch throttle (manual refresh).
     *  isAutoRetry=true marks an automatic retry or provider continuation -
     *  it preserves _totalFailureRetryCount instead of resetting it, so the
     *  timer's own retries don't reset their own backoff. */
    function refreshNow(force, isAutoRetry, retryChain, retryIndex) {
        _refreshGen++;
        _aqiSettingsGen++;
        _safetyTimer.stop();
        _totalFailureRetryTimer.stop();
        // A refresh that starts now makes a pending AEMET auto-retry redundant (it would only run a second
        // refresh behind this one: seen after switching from an unsupported place to a Spanish one). If this
        // refresh fails too, _tryProvider schedules the next retry itself.
        _aemetAutoRetryTimer.stop();
        if (isAutoRetry !== true)
            _totalFailureRetryCount = 0;
        if (force) {
            // A manual refresh is the person actively asking "try again now"
            // (e.g. right after fixing an API key) - don't leave them
            // waiting out however far the automatic backoff had climbed,
            // and don't let a stale queued auto-retry fire a second,
            // redundant fetch shortly after this one.
            _aemetAutoRetryTimer.stop();
            _aemetRetryAttempt = 0;
            // StormGlass' answer is otherwise reused for 3 h (10 requests a day on the free plan),
            // Tomorrow.io's forecast for 10 min (25 requests an hour), Weatherbit's daily forecast for 3 h (about 50 calls a day), and a provider that refused (bad key, daily limit) is otherwise left alone for a while
            Shared.invalidate("api.stormglass.io");
            Shared.invalidate("api.tomorrow.io");
            Shared.invalidate("api.weatherbit.io");
            Refusals.clear();
        }

        var r = weatherRoot;
        if (!r.hasSelectedTown) {
            Dbg.log("Refresh", "no location selected yet - nothing to fetch (panel stays empty until one is chosen)");
            r.loading = false;
            service._clearUpdateMetadata();
            r.updateText = "";
            r.syncLost = false;
            r.weatherDataStaged = null;
            r.aqiDataStaged = null;
            r.pollenDataStaged = [];
            r.spaceWeather = null;
            r.weatherAlerts = [];
            r.hourlyData = [];
            return;
        }
        r.loading = true;
        // Don't blank r.weatherAlerts here - that would hide the still-valid
        // alert from the UI for the whole duration of the fetch. The provider
        // (or the AlertsJS fallback) replaces it once new data is actually in.
        _nativeAlertsSetThisGen = false;
        _nativeAqiSetThisGen = false;

        var provider = Plasmoid.configuration.weatherProvider || "adaptive";
        var chain;
        if (provider === "adaptive") {
            // AEMET is intentionally not part of adaptive mode - it's the one
            // provider here with a real per-key rate limit, and it should only
            // ever be in play when someone has explicitly chosen it, not
            // silently engaged for Spain locations under a mode whose whole
            // point is "just make it work without me thinking about it".
            chain = ["openMeteo", "bbc", "metno", "pirateWeather", "visualCrossing", "tomorrowIo", "stormGlass", "weatherbit", "qWeather", "openWeather", "weatherApi"];
        } else {
            // Explicitly selecting a single provider (including "aemet") means
            // exactly that provider, with no fallback - a failure shows
            // "Failed: <name>" via _tryProvider's chain-exhaustion path rather
            // than silently substituting a different provider's data.
            chain = [provider];
        }
        if (retryChain)
            chain = retryChain;
        chain._gen = _refreshGen;

        if (retryChain === undefined) {
            // a fresh refresh (not the safety timer moving on to the next provider)
            Dbg.cycleBegin("Refresh", force ? "manual refresh" : (isAutoRetry === true ? "automatic retry" : "scheduled / settings change / resume"), "provider setting=\"" + provider + "\", location=\"" + (locationName || "?") + "\" (" + latitude + ", " + longitude + "), altitude=" + altitude + " m, tz=" + (timezone || "auto") + ", country=" + (countryCode || "?") + ", forecast days=" + forecastDays + ", generation #" + _refreshGen);
            _chainStartMs = Date.now();
        }
        Dbg.log("Refresh", "provider chain (" + chain.length + "): " + chain.join(" → ") + (retryChain ? "   [continuing at position " + ((retryIndex || 0) + 1) + "]" : ""));

        _tryProvider(chain, retryIndex === undefined ? 0 : retryIndex);
        // Fetch air quality + pollen in parallel with the main weather request.
        // Pirate Weather supplies AQI natively and uses Open-Meteo for pollen
        // only; other providers use the shared Open-Meteo AQ/pollen response.
        var ap = (provider === "adaptive") ? "openMeteo" : provider;
        var _pAQ = _providers();
        if (!_pAQ || !_pAQ.fetchAirQuality(ap, service)) {
            Dbg.log("Air quality", "provider '" + ap + "' has no native AQI → using the shared Open-Meteo air-quality/pollen fetch");
            _fetchAqi();
        } else {
            Dbg.log("Air quality", "provider '" + ap + "' supplies a native AQI; its handler runs the Open-Meteo pollen-only fetch");
        }
        // Pirate Weather's native AQI is read from its main forecast response;
        // the handler above requests pollen only, not Open-Meteo AQ data.
        // Fetch NOAA space weather independently (location-independent)
        // Skip if data was fetched recently (< 10 min) since it doesn't change
        // with location - unless this is a forced (manual) refresh.
        // NOTE: _lastSpaceWeatherFetch is stamped by the provider itself, only
        // once it actually has data back (see spaceWeather_provider.js) - not
        // eagerly here at request time. Stamping it here unconditionally used
        // to mean that if the fetch failed outright (e.g. no network yet at
        // Plasma startup), the throttle still treated it as "fresh" and
        // silently blocked every automatic retry for the next 10 minutes,
        // leaving space weather empty until someone hit the manual refresh
        // button (which passes force=true and bypasses the throttle).
        var now = Date.now();
        if (force === true || !_lastSpaceWeatherFetch || (now - _lastSpaceWeatherFetch) > 600000) {
            Dbg.log("Space Weather", "fetching NOAA SWPC data" + (force === true ? " (forced by manual refresh)" : (_lastSpaceWeatherFetch ? " (last fetch " + Math.round((now - _lastSpaceWeatherFetch) / 1000) + " s ago)" : " (first fetch)")));
            var _pSW = _providers();
            if (_pSW)
                _pSW.fetchSpaceWeather(service);
        } else {
            // Kp/solar wind/Bz/X-ray really don't change with location, so
            // skipping the NOAA re-fetch above is correct. But the derived
            // aurora-visibility percentage bundled into the same object DOES
            // depend on the observer's latitude and local darkness - both of
            // which may have just changed if this refresh was triggered by a
            // location switch. Recompute just that value from the still-fresh
            // cached Kp instead of leaving it stuck showing the old city's
            // number.
            Dbg.log("Space Weather", "NOAA data is only " + Math.round((now - _lastSpaceWeatherFetch) / 1000) + " s old (throttle: 600 s) → not re-fetched, aurora visibility just recomputed for this location");
            var _pSW2 = _providers();
            if (_pSW2)
                _pSW2.recomputeAuroraForLocation(service);
        }
    }

    /** Recomputes only the aurora-visibility percentage in weatherRoot.spaceWeather
     *  for the current latitude/darkness, without hitting the network. Used when
     *  the location changes but the NOAA data itself is still within its 10-min
     *  throttle window (see refreshNow). Safe to call at any time. */
    function recomputeAuroraForLocation() {
        var _p = _providers();
        if (_p)
            _p.recomputeAuroraForLocation(service);
    }

    /** Hourly data fetch for a specific date string (yyyy-MM-dd) */
    function fetchHourlyForDate(dateStr) {
        var provider = Plasmoid.configuration.weatherProvider || "adaptive";
        var ap = (provider === "adaptive") ? (service._updateProvider || "openMeteo") : provider;

        Dbg.log("Hourly", "requesting the hourly forecast for " + dateStr + " via '" + ap + "'");
        var _p = _providers();
        if (!_p || !_p.fetchHourly(ap, service, dateStr)) {
            Dbg.log("Hourly", "provider '" + ap + "' has no hourly endpoint → hourly list left empty");
            weatherRoot.hourlyData = [];
        }
    }

    /** True when the active provider can deliver all forecast days' hours in one request. */
    function canFetchHourlyAllDays() {
        var provider = Plasmoid.configuration.weatherProvider || "adaptive";
        var ap = (provider === "adaptive") ? (service._updateProvider || "openMeteo") : provider;
        var _p = _providers();
        return !!_p && _p.hasHourlyAll(ap);
    }

    /** The hours of every day firstDate..lastDate in one request. callback({ dateStr: [hours] }).
     *  Returns false - and never calls back - when the active provider has no hourly endpoint. */
    function fetchHourlyAllDays(firstDate, lastDate, callback) {
        var provider = Plasmoid.configuration.weatherProvider || "adaptive";
        var ap = (provider === "adaptive") ? (service._updateProvider || "openMeteo") : provider;
        var _p = _providers();
        if (!_p || !_p.hasHourlyAll(ap))
            return false;
        Dbg.log("Hourly", "requesting the hourly forecast for " + firstDate + " … " + lastDate + " via '" + ap + "' (all days in one request)");
        return _p.fetchHourlyAll(ap, service, firstDate, lastDate, callback);
    }

    /**
     * Parallel variant used by ForecastView's expand-all mode.
     * Fires a real XHR for the given dateStr and calls callback(hourlyArray)
     * when done - never touches weatherRoot.hourlyData, so multiple in-flight
     * requests don't clobber each other.
     *
     * Falls back to fetchHourlyForDate (sequential) for providers that don't
     * expose a direct fetch yet.
     */
    function fetchHourlyForDateDirect(dateStr, callback) {
        var provider = Plasmoid.configuration.weatherProvider || "adaptive";
        var ap = (provider === "adaptive") ? (service._updateProvider || "openMeteo") : provider;
        var lat = service.latitude;
        var lon = service.longitude;
        var tz = service.timezone || "auto";
        Dbg.log("Hourly", "requesting the hourly forecast for " + dateStr + " via '" + ap + "' (direct / parallel path)");

        // ── BBC Weather ───────────────────────────────────────────────────────
        // BBC's id resolution lives in its provider module, so delegate the
        // whole parallel fetch there instead of inlining it here.
        if (ap === "bbc") {
            var _pB = _providers();
            if (!_pB || !_pB.fetchHourlyDirect(ap, service, dateStr, callback))
                callback([]);
            return;
        }

        // ── AEMET ─────────────────────────────────────────────────────────────
        // Needs the same async municipio-resolution step as BBC's location-id
        // lookup above, so it's delegated to its own module rather than
        // inlined here like the single-request providers below.
        if (ap === "aemet") {
            var _pAe = _providers();
            if (!_pAe || !_pAe.fetchHourlyDirect(ap, service, dateStr, callback))
                callback([]);
            return;
        }

        // ── Open-Meteo ────────────────────────────────────────────────────────
        // Same request as the Forecast tab's own hourly fetch (all columns, closing midnight
        // entry, best-match backfill), so one answer serves both - see Providers.fetchHourlyDirect.
        if (ap === "openMeteo") {
            var _pO = _providers();
            if (!_pO || !_pO.fetchHourlyDirect(ap, service, dateStr, callback))
                callback([]);
            return;
        }

        // ── met.no ────────────────────────────────────────────────────────────
        if (ap === "metno") {
            var alt = service.altitude;
            var url = "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=" + encodeURIComponent(lat) + "&lon=" + encodeURIComponent(lon) + ((!isNaN(alt) && alt !== 0) ? "&altitude=" + Math.round(alt) : "");
            var xhr = Dbg.xhr("WeatherService", "hourlyDirect/metno");
            xhr.open("GET", url);
            xhr.setRequestHeader("User-Agent", AppInfo.USER_AGENT);
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE)
                    return;
                if (xhr.status !== 200) {
                    callback([]);
                    return;
                }
                try {
                    var d = JSON.parse(xhr.responseText);
                    var arr = [];
                    if (d.properties && d.properties.timeseries)
                        d.properties.timeseries.forEach(function (ts) {
                            var dd = new Date(ts.time);
                            if (Qt.formatDate(dd, "yyyy-MM-dd") !== dateStr)
                                return;
                            var det = ts.data && ts.data.instant ? ts.data.instant.details : null;
                            if (!det)
                                return;
                            var sym = ts.data && ts.data.next_1_hours && ts.data.next_1_hours.summary ? ts.data.next_1_hours.summary.symbol_code : "";
                            var p1h = ts.data && ts.data.next_1_hours && ts.data.next_1_hours.details ? ts.data.next_1_hours.details : null;
                            arr.push({
                                hour: Qt.formatTime(dd, "HH:mm"),
                                tempC: det.air_temperature,
                                code: W.metNoSymbolToWmo(sym),
                                windKmh: det.wind_speed !== undefined ? det.wind_speed * 3.6 : NaN,
                                windDeg: det.wind_from_direction !== undefined ? det.wind_from_direction : NaN,
                                humidity: det.relative_humidity,
                                precipProb: p1h && p1h.probability_of_precipitation !== undefined ? p1h.probability_of_precipitation : NaN,
                                precipMm: p1h && p1h.precipitation_amount !== undefined ? p1h.precipitation_amount : NaN
                            });
                        });
                    callback(arr);
                } catch (e) {
                    callback([]);
                }
            };
            xhr.send();
            return;
        }

        // ── OpenWeather ───────────────────────────────────────────────────────
        if (ap === "openWeather") {
            var key = service._owKey();
            if (!key) {
                callback([]);
                return;
            }
            var url = "https://api.openweathermap.org/data/2.5/forecast?lat=" + lat + "&lon=" + lon + "&units=metric&appid=" + encodeURIComponent(key);
            var xhr = Dbg.xhr("WeatherService", "hourlyDirect/openWeather");
            xhr.open("GET", url);
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE)
                    return;
                if (xhr.status !== 200) {
                    callback([]);
                    return;
                }
                try {
                    var fc = JSON.parse(xhr.responseText);
                    var arr = [];
                    if (fc.list)
                        fc.list.forEach(function (e) {
                            var d = new Date(e.dt * 1000);
                            if (Qt.formatDate(d, "yyyy-MM-dd") !== dateStr)
                                return;
                            arr.push({
                                hour: Qt.formatTime(d, "HH:mm"),
                                tempC: e.main.temp,
                                code: W.openWeatherCodeToWmo(e.weather[0].id),
                                windKmh: e.wind ? e.wind.speed * 3.6 : NaN,
                                windDeg: e.wind ? e.wind.deg : NaN,
                                humidity: e.main.humidity,
                                precipProb: e.pop !== undefined ? Math.round(e.pop * 100) : NaN,
                                precipMm: e.rain && e.rain["1h"] !== undefined ? e.rain["1h"] : e.rain && e.rain["3h"] !== undefined ? e.rain["3h"] / 3 : NaN
                            });
                        });
                    callback(arr);
                } catch (e) {
                    callback([]);
                }
            };
            xhr.send();
            return;
        }

        // ── Pirate Weather ────────────────────────────────────────────────────
        if (ap === "pirateWeather") {
            var key = service._pwKey();
            if (!key) {
                callback([]);
                return;
            }
            var url = "https://api.pirateweather.net/forecast/" + encodeURIComponent(key) + "/" + lat + "," + lon + "?units=ca&exclude=minutely,daily,alerts&extend=hourly";
            var xhr = Dbg.xhr("WeatherService", "hourlyDirect/pirateWeather");
            xhr.open("GET", url);
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE)
                    return;
                if (xhr.status !== 200) {
                    callback([]);
                    return;
                }
                try {
                    var d = JSON.parse(xhr.responseText);
                    var arr = [];
                    // Mirror of _iconToWmo() in providers/weather/pirateWeather.js - keep the two in sync.
                    function _pwIcon(icon) {
                        if (!icon)
                            return 2;
                        switch (icon) {
                        case "clear-day":
                        case "clear-night":
                            return 0;
                        case "mostly-clear-day":
                        case "mostly-clear-night":
                            return 1;
                        case "partly-cloudy-day":
                        case "partly-cloudy-night":
                        case "mostly-cloudy-day":
                        case "mostly-cloudy-night":
                            return 2;
                        case "cloudy":
                            return 3;
                        case "drizzle":
                            return 53;
                        case "light-rain":
                            return 61;
                        case "rain":
                        case "precipitation":
                            return 63;
                        case "heavy-rain":
                            return 65;
                        case "possible-rain-day":
                        case "possible-rain-night":
                        case "possible-precipitation-day":
                        case "possible-precipitation-night":
                            return 81;
                        case "flurries":
                        case "light-snow":
                            return 71;
                        case "snow":
                            return 73;
                        case "heavy-snow":
                            return 75;
                        case "possible-snow-day":
                        case "possible-snow-night":
                            return 85;
                        case "freezing-drizzle":
                            return 57;
                        case "sleet":
                        case "light-sleet":
                        case "very-light-sleet":
                        case "possible-sleet-day":
                        case "possible-sleet-night":
                        case "heavy-sleet":
                            return 79;
                        case "mixed":
                            return 69;
                        case "light-freezing-rain":
                        case "freezing-rain":
                        case "possible-freezing-rain-day":
                        case "possible-freezing-rain-night":
                            return 66;
                        case "heavy-freezing-rain":
                            return 67;
                        case "wind":
                        case "breezy":
                            return 2;
                        case "dangerous-wind":
                            return 18;
                        case "mist":
                            return 10;
                        case "haze":
                            return 5;
                        case "smoke":
                            return 4;
                        case "fog":
                            return 45;
                        case "hail":
                            return 90;
                        case "thunderstorm":
                        case "possible-thunderstorm-day":
                        case "possible-thunderstorm-night":
                            return 95;
                        default:
                            return 2;
                        }
                    }
                    if (d.hourly && d.hourly.data)
                        d.hourly.data.forEach(function (h) {
                            var dt = new Date(h.time * 1000);
                            if (Qt.formatDate(dt, "yyyy-MM-dd") !== dateStr)
                                return;
                            arr.push({
                                hour: Qt.formatTime(dt, "HH:mm"),
                                tempC: h.temperature,
                                code: _pwIcon(h.icon),
                                windKmh: h.windSpeed !== undefined ? h.windSpeed : NaN,
                                windDeg: h.windBearing !== undefined ? h.windBearing : NaN,
                                humidity: h.humidity !== undefined ? Math.round(h.humidity * 100) : NaN,
                                precipProb: h.precipProbability !== undefined ? Math.round(h.precipProbability * 100) : NaN,
                                precipMm: h.precipIntensity !== undefined ? h.precipIntensity : NaN
                            });
                        });
                    callback(arr);
                } catch (e) {
                    callback([]);
                }
            };
            xhr.send();
            return;
        }

        // ── WeatherAPI ────────────────────────────────────────────────────────
        if (ap === "weatherApi") {
            var key = service._waKey();
            if (!key) {
                callback([]);
                return;
            }
            var url = "https://api.weatherapi.com/v1/forecast.json?key=" + encodeURIComponent(key) + "&q=" + encodeURIComponent(lat + "," + lon) + "&days=7&aqi=no&alerts=no&dt=" + dateStr;
            var xhr = Dbg.xhr("WeatherService", "hourlyDirect/weatherApi");
            xhr.open("GET", url);
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE)
                    return;
                if (xhr.status !== 200) {
                    callback([]);
                    return;
                }
                try {
                    var d = JSON.parse(xhr.responseText);
                    var arr = [];
                    if (d.forecast && d.forecast.forecastday)
                        d.forecast.forecastday.forEach(function (day) {
                            if (day.date !== dateStr)
                                return;
                            if (day.hour)
                                day.hour.forEach(function (h) {
                                    arr.push({
                                        hour: Qt.formatTime(new Date(h.time_epoch * 1000), "HH:mm"),
                                        tempC: h.temp_c,
                                        code: W.weatherApiCodeToWmo(h.condition.code),
                                        windKmh: h.wind_kph,
                                        windDeg: h.wind_degree,
                                        humidity: h.humidity,
                                        precipProb: h.chance_of_rain !== undefined ? h.chance_of_rain : NaN,
                                        precipMm: h.precip_mm !== undefined ? h.precip_mm : NaN
                                    });
                                });
                        });
                    callback(arr);
                } catch (e) {
                    callback([]);
                }
            };
            xhr.send();
            return;
        }

        // ── Visual Crossing ───────────────────────────────────────────────────
        if (ap === "visualCrossing") {
            var key = service._vcKey();
            if (!key) {
                callback([]);
                return;
            }
            var url = "https://weather.visualcrossing.com/VisualCrossingWebServices/rest/services/timeline/" + lat + "," + lon + "/" + dateStr + "/" + dateStr + "?key=" + encodeURIComponent(key) + "&unitGroup=metric&include=hours&iconSet=icons2";
            var xhr = Dbg.xhr("WeatherService", "hourlyDirect/visualCrossing");
            xhr.open("GET", url);
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE)
                    return;
                if (xhr.status !== 200) {
                    callback([]);
                    return;
                }
                try {
                    var d = JSON.parse(xhr.responseText);
                    var arr = [];
                    function _vcIcon(icon) {
                        if (!icon)
                            return 2;
                        if (icon.indexOf("clear") >= 0)
                            return 0;
                        if (icon.indexOf("partly-cloudy") >= 0)
                            return 2;
                        if (icon === "cloudy")
                            return 3;
                        if (icon.indexOf("thunder") >= 0)
                            return 95;
                        if (icon.indexOf("snow") >= 0)
                            return 73;
                        if (icon === "sleet")
                            return 79;
                        if (icon.indexOf("rain") >= 0 || icon.indexOf("shower") >= 0)
                            return 63;
                        if (icon === "fog")
                            return 45;
                        return 2;
                    }
                    if (d.days && d.days.length > 0 && d.days[0].hours)
                        d.days[0].hours.forEach(function (h) {
                            arr.push({
                                hour: h.datetime ? h.datetime.substring(0, 5) : "--",
                                tempC: h.temp,
                                code: _vcIcon(h.icon),
                                windKmh: h.windspeed !== undefined ? h.windspeed : NaN,
                                windDeg: h.winddir !== undefined ? h.winddir : NaN,
                                humidity: h.humidity !== undefined ? Math.round(h.humidity) : NaN,
                                precipProb: h.precipprob !== undefined ? Math.round(h.precipprob) : NaN,
                                precipMm: h.precip !== undefined ? h.precip : NaN
                            });
                        });
                    callback(arr);
                } catch (e) {
                    callback([]);
                }
            };
            xhr.send();
            return;
        }

        // ── Tomorrow.io ───────────────────────────────────────────────────────
        // The forecast answer every other Tomorrow.io fetch shares - see tomorrowIo.js.
        if (ap === "tomorrowIo") {
            var _pT = _providers();
            if (!_pT || !_pT.fetchHourlyDirect(ap, service, dateStr, callback))
                callback([]);
            return;
        }

        // ── StormGlass ────────────────────────────────────────────────────────
        // The same request (and saved answer) as the Forecast tab's hourly fetch - see stormGlass.js.
        // A second, different URL here used to cost one more of the 10 daily requests of the free plan.
        if (ap === "stormGlass") {
            var _pS = _providers();
            if (!_pS || !_pS.fetchHourlyDirect(ap, service, dateStr, callback))
                callback([]);
            return;
        }

        // ── Weatherbit ────────────────────────────────────────────────────────
        // The hourly answer every other Weatherbit fetch shares - see weatherbit.js.
        if (ap === "weatherbit") {
            var _pW = _providers();
            if (!_pW || !_pW.fetchHourlyDirect(ap, service, dateStr, callback))
                callback([]);
            return;
        }

        // ── QWeather ──────────────────────────────────────────────────────────
        if (ap === "qWeather") {
            var key = service._qwKey();
            if (!key) {
                callback([]);
                return;
            }
            var base = service._qwHost();
            var loc = lon.toFixed(2) + "," + lat.toFixed(2);
            function _qwHourlySpanHours(ds) {
                if (!ds)
                    return 168;
                var parts = ds.split("-");
                if (parts.length < 3)
                    return 168;
                var year = parseInt(parts[0], 10);
                var month = parseInt(parts[1], 10) - 1;
                var day = parseInt(parts[2], 10);
                if (isNaN(year) || isNaN(month) || isNaN(day))
                    return 168;
                var targetEnd = new Date(year, month, day, 23, 59, 59, 999);
                var diffHours = Math.ceil((targetEnd.getTime() - (new Date()).getTime()) / 3600000);
                if (diffHours <= 24)
                    return 24;
                if (diffHours <= 72)
                    return 72;
                return 168;
            }
            var url = base + "/v7/weather/" + _qwHourlySpanHours(dateStr) + "h?location=" + encodeURIComponent(loc) + "&unit=m";
            var xhr = Dbg.xhr("WeatherService", "hourlyDirect/qWeather");
            xhr.open("GET", url);
            xhr.setRequestHeader("X-QW-Api-Key", key);
            xhr.onreadystatechange = function () {
                if (xhr.readyState !== XMLHttpRequest.DONE)
                    return;
                if (xhr.status !== 200) {
                    callback([]);
                    return;
                }
                try {
                    var d = JSON.parse(xhr.responseText);
                    var arr = [];
                    function _qwWmo(code) {
                        code = parseInt(code, 10);
                        if (isNaN(code))
                            return 2;
                        if (code === 100 || code === 150)
                            return 0;
                        if (code === 101 || code === 102 || code === 151 || code === 152)
                            return 2;
                        if (code === 103 || code === 104 || code === 153)
                            return 3;
                        if (code === 303)
                            return 97;
                        if (code === 302)
                            return 95;
                        if (code === 304)
                            return 99;
                        if (code === 300 || code === 301 || code === 350 || code === 351)
                            return 80;
                        if (code === 305 || code === 309 || code === 314)
                            return 61;
                        if (code === 306 || code === 315)
                            return 63;
                        if (code === 313)
                            return 66;
                        if (code >= 307 && code <= 318)
                            return 65;
                        if (code === 399)
                            return 63;
                        if (code === 400 || code === 408)
                            return 71;
                        if (code === 401 || code === 409)
                            return 73;
                        if (code === 402 || code === 403 || code === 410)
                            return 75;
                        if (code === 404)
                            return 68;
                        if (code === 405)
                            return 69;
                        if (code === 406 || code === 456)
                            return 83;
                        if (code === 407 || code === 457)
                            return 77;
                        if (code === 499)
                            return 73;
                        if (code === 500)
                            return 10;
                        if (code === 502 || (code >= 511 && code <= 513))
                            return 5;
                        if (code === 503)
                            return 7;
                        if (code === 504)
                            return 6;
                        if (code === 507 || code === 508)
                            return 9;
                        if (code >= 500 && code <= 515)
                            return 45;
                        return 2;
                    }
                    if (d.code === "200" && d.hourly)
                        d.hourly.forEach(function (h) {
                            var dt = new Date(h.fxTime);
                            if (Qt.formatDate(dt, "yyyy-MM-dd") !== dateStr)
                                return;
                            arr.push({
                                hour: Qt.formatTime(dt, "HH:mm"),
                                tempC: parseFloat(h.temp),
                                code: _qwWmo(h.icon),
                                windKmh: parseFloat(h.windSpeed),
                                windDeg: parseFloat(h.wind360),
                                humidity: parseFloat(h.humidity),
                                precipProb: h.pop !== undefined && h.pop !== null ? parseFloat(h.pop) : NaN,
                                precipMm: h.precip !== undefined && h.precip !== null ? parseFloat(h.precip) : NaN
                            });
                        });
                    callback(arr);
                } catch (e) {
                    callback([]);
                }
            };
            xhr.send();
            return;
        }

        callback([]);
    }

    // ── Private: provider chain ───────────────────────────────────────────

    property var _failed: []

    /**
     * Called by each provider after setting r.loading = false.
     * With the LibreWXR alerts provider selected, alerts always come from
     * LibreWXR (overwriting any provider-native alerts on success).
     * Otherwise (native mode): if the provider already populated
     * weatherAlerts (native alerts), this is a no-op - else it falls
     * back to MeteoAlarm / NWS.
     */
    function _fetchAlertsIfNeeded() {
        var r = weatherRoot;
        if (alertsProvider === "librewxr") {
            Dbg.log("WeatherService", "Alerts provider = LibreWXR → fetching " + librewxrBaseUrl);
            var _pL = _providers();
            if (_pL)
                _pL.fetchAlertsLibreWxr(service);
            return;
        }
        if (alertsProvider === "foss") {
            Dbg.log("WeatherService", "Alerts provider = FOSS Public Alert Server → fetching " + fossBaseUrl);
            var _pF = _providers();
            if (_pF)
                _pF.fetchAlertsFoss(service);
            return;
        }
        if (!_nativeAlertsSetThisGen) {
            Dbg.log("WeatherService", "No native alerts → fetching via AlertsJS (countryCode=" + countryCode + ")");
            var _pA = _providers();
            if (_pA)
                _pA.fetchAlerts(service);
        } else {
            Dbg.log("WeatherService", "Provider set", (r.weatherAlerts || []).length, "native alert(s) → skipping AlertsJS");
        }
    }

    /** Fetches shared Open-Meteo air quality and pollen for non-native providers. */
    function _fetchAqi() {
        _fetchAirQualityOpenMeteo(false);
    }

    /** Fetches only pollen when the selected provider supplies native air quality. */
    function _fetchPollen() {
        _fetchAirQualityOpenMeteo(true);
    }

    function invalidateAqiRequests() {
        _aqiSettingsGen++;
    }

    /** Refresh only Pirate Weather's selected native AQ indexes. */
    function refreshPirateWeatherAirQuality() {
        if ((Plasmoid.configuration.weatherProvider || "adaptive") !== "pirateWeather")
            return false;
        if (!weatherRoot.hasSelectedTown) {
            Dbg.log("Air quality", "no location selected yet - Pirate Weather AQ refresh skipped");
            return false;
        }

        var standards = [];
        if (weatherRoot.airQualityMultiMode()) {
            var active = weatherRoot.airQualityActiveStandards();
            for (var i = 0; i < active.length; i++) {
                if (active[i] === "us" || active[i] === "eu" || active[i] === "ca")
                    standards.push(active[i]);
            }
        } else {
            standards.push(AQI.pirateWeatherAqiUnits(countryCode, aqiStandardOverride));
        }
        if (standards.length === 0) {
            Dbg.log("Air quality", "no AQ standards selected - Pirate Weather AQ refresh skipped");
            return false;
        }

        var p = _providers();
        if (!p) {
            Dbg.warn("WeatherService", "could not load provider dispatcher for Pirate Weather AQ refresh");
            return false;
        }
        _aqiSettingsGen++;
        Dbg.log("Air quality", "requesting Pirate Weather native AQ scale(s) only: " + standards.join(", "));
        return p.fetchPirateWeatherAirQuality(service, standards, _aqiSettingsGen);
    }

    function _formatUpdateText(p) {
        service._updateTimestampMs = Date.now();
        service._updateProvider = p || "";
        // Every provider calls this exactly when its current-weather answer is in
        Dbg.mark("WeatherService", "current weather received from " + _providerLabel(p), (Date.now() - _providerStartMs) + " ms for this provider, " + (Date.now() - _chainStartMs) + " ms since the refresh started");
        return service._buildRelativeUpdateText(service._updateProvider);
    }

    function _clearUpdateMetadata() {
        service._updateTimestampMs = 0;
        service._updateProvider = "";
    }

    function _relativeUpdateAgeText() {
        var stamp = service._updateTimestampMs;
        if (!(stamp > 0))
            return "";
        var elapsedMinutes = Math.floor(Math.max(0, Date.now() - stamp) / 60000);
        if (elapsedMinutes < 1)
            return i18n("Updated just now");
        if (elapsedMinutes < 60)
            return i18np("Updated %1 minute ago", "Updated %1 minutes ago", elapsedMinutes);
        var elapsedHours = Math.floor(elapsedMinutes / 60);
        if (elapsedHours < 24)
            return i18np("Updated %1 hour ago", "Updated %1 hours ago", elapsedHours);
        var elapsedDays = Math.floor(elapsedHours / 24);
        return i18np("Updated %1 day ago", "Updated %1 days ago", elapsedDays);
    }

    function _providerUrl(p) {
        if (p === "aemet")
            return "https://www.aemet.es";
        if (p === "openWeather")
            return "https://openweathermap.org";
        if (p === "weatherApi")
            return "https://www.weatherapi.com";
        if (p === "metno")
            return "https://www.met.no";
        if (p === "bbc")
            return "https://www.bbc.com/weather";
        if (p === "pirateWeather")
            return "https://pirateweather.net";
        if (p === "visualCrossing")
            return "https://www.visualcrossing.com";
        if (p === "tomorrowIo")
            return "https://www.tomorrow.io";
        if (p === "stormGlass")
            return "https://stormglass.io";
        if (p === "weatherbit")
            return "https://www.weatherbit.io";
        if (p === "qWeather")
            return "https://www.qweather.com";
        return "https://open-meteo.com";
    }

    function _providerLinkLabel(p) {
        if (p === "aemet")
            return "AEMET";
        if (p === "openWeather")
            return "OpenWeather";
        if (p === "weatherApi")
            return "WeatherAPI.com";
        if (p === "metno")
            return "MET Norway";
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
        return "Open-Meteo";
    }

    function _buildRelativeUpdateText(p) {
        var provider = p || service._updateProvider;
        if ((provider || "").length === 0)
            return "";
        var providerLink = "<a href='" + service._providerUrl(provider) + "'>" + service._providerLinkLabel(provider) + "</a>";
        if (provider !== "openWeather" && provider !== "weatherApi" && provider !== "metno" && provider !== "bbc" && provider !== "pirateWeather" && provider !== "visualCrossing" && provider !== "tomorrowIo" && provider !== "stormGlass" && provider !== "weatherbit" && provider !== "qWeather" && provider !== "aemet") {
            var mi = W.openMeteoModelInfo(openMeteoModel, countryCode);
            if (mi)
                providerLink += " (<a href='" + mi.url + "'>" + mi.name + "</a>)";
        }
        return service._relativeUpdateAgeText() + " \u00B7 " + i18n("Weather provider:") + " " + providerLink;
    }

    function _refreshRelativeUpdateText() {
        if (!weatherRoot || weatherRoot.loading)
            return;
        var next = service._buildRelativeUpdateText(service._updateProvider);
        if (next.length > 0)
            weatherRoot.updateText = next;
    }

    function _providerLabel(p) {
        if (p === "aemet")
            return "AEMET";
        if (p === "openWeather")
            return "OpenWeather";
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
        return "Open-Meteo";
    }

    function _tryProvider(chain, idx) {
        // If a newer refresh has started, stop advancing this chain
        if (idx > 0 && _refreshGen !== chain._gen) {
            Dbg.log("WeatherService", "provider chain abandoned - a newer refresh (generation #" + _refreshGen + ") has already started");
            return;
        }

        if (idx >= chain.length) {
            Dbg.log("WeatherService", "✖ every provider in the chain failed (" + chain.join(", ") + ") after " + (Date.now() - _chainStartMs) + " ms → panel switches to 'no data'");
            weatherRoot.loading = false;
            _safetyTimer.stop();
            // Every provider failed: the panel shows "no data" instead of the last values (they are
            // kept for the popup). Data that belongs to another place is dropped - it is wrong, not old.
            weatherRoot.syncLost = true;
            if (!weatherRoot._weatherDataIsForCurrentLocation())
                weatherRoot.weatherDataStaged = null;
            if (chain.length === 1 && chain[0] === "aemet" && !_isSpainLocation()) {
                // Not a failure that can pass: no retries, no backoff. Choosing another provider or a place in
                // Spain starts a refresh by itself.
                service._clearUpdateMetadata();
                _aemetAutoRetryTimer.stop();
                _aemetRetryAttempt = 0;
                _aemetRateLimited = false;
                weatherRoot.updateText = i18n("AEMET only covers Spain — choose another weather provider or a location in Spain.");
                Dbg.log("WeatherService", "AEMET has no data for this location (outside Spain) → no automatic retry; a different provider or a location in Spain starts a new refresh");
                _failed = [];
                _fetchAlertsIfNeeded();
                return;
            }
            if (chain.length === 1 && chain[0] === "aemet") {
                service._clearUpdateMetadata();
                // Exponential backoff, capped at 5 minutes - long enough to
                // ride out almost any transient issue or several full
                // AEMET rate-limit windows, short enough that the widget
                // still recovers promptly once the underlying problem
                // clears. Replaces a flat 15 s (65 s if rate-limited)
                // retry, which - combined with _fetchAemetJsonR's one
                // retry per hop on both the daily and hourly products -
                // could alone reach up to 8 requests every 15 s (~32/min)
                // during a sustained failure, a meaningful fraction of
                // AEMET's own ~50 req/min quota from this widget's retries
                // alone. See aemet.js's "429 (rate limit) DEFENSE" comment
                // for the client-side request budget that backs this up.
                _aemetRetryAttempt = Math.min(_aemetRetryAttempt + 1, 10); // cap growth, not just the resulting delay
                var maxRetryMs = 5 * 60 * 1000;
                var backoffFactor = Math.pow(2, _aemetRetryAttempt - 1);
                if (_aemetRateLimited) {
                    weatherRoot.updateText = i18n("AEMET: request limit reached - retrying automatically in a minute.");
                    _aemetAutoRetryTimer.interval = Math.min(65000 * backoffFactor, maxRetryMs);
                } else {
                    weatherRoot.updateText = i18n("AEMET: request failed - retrying automatically.");
                    _aemetAutoRetryTimer.interval = Math.min(15000 * backoffFactor, maxRetryMs);
                }
                Dbg.log("WeatherService", "AEMET failed (" + (_aemetRateLimited ? "rate limited, HTTP 429" : "request failed") + ") → automatic retry #" + _aemetRetryAttempt + " in " + Math.round(_aemetAutoRetryTimer.interval / 1000) + " s (exponential backoff, max 5 min)");
                _aemetRateLimited = false;
                _failed = [];
                _fetchAlertsIfNeeded();
                _aemetAutoRetryTimer.restart();
                return;
            }
            var names = chain.map(function (p) {
                return _providerLabel(p);
            });
            service._clearUpdateMetadata();
            var refusal = Refusals.allRefused(chain);
            _lastFailureRefused = refusal !== null;
            if (refusal) {
                var keyRejected = refusal.status === 401 || refusal.status === 403;
                weatherRoot.updateText = keyRejected ? i18n("%1: the API key was rejected (HTTP %2)", names.join(", "), refusal.status) : i18n("%1: request limit reached (HTTP %2) — trying again later", names.join(", "), refusal.status);
                Dbg.log("WeatherService", "every provider refused the request (HTTP " + refusal.status + ") → no quick retries and no connectivity probe: the Internet works, retrying cannot help. The next scheduled refresh skips it until the refusal window ends; a manual refresh asks at once");
            } else if (_totalFailureRetryCount < _totalFailureRetryDelaysMs.length) {
                _totalFailureRetryTimer.interval = _totalFailureRetryDelaysMs[_totalFailureRetryCount];
                _totalFailureRetryCount++;
                _totalFailureRetryTimer.restart();
                weatherRoot.updateText = i18n("Failed: %1 — retrying…", names.join(", "));
                Dbg.log("WeatherService", "quick auto-retry " + _totalFailureRetryCount + "/" + _totalFailureRetryDelaysMs.length + " scheduled in " + Math.round(_totalFailureRetryTimer.interval / 1000) + " s");
            } else {
                weatherRoot.updateText = i18n("Failed: %1", names.join(", "));
                Dbg.log("WeatherService", "no quick retries left → waiting for the next scheduled refresh, a manual refresh, or the connectivity probe");
            }
            _failed = [];
            // Still fetch alerts even if all weather providers failed
            _fetchAlertsIfNeeded();
            return;
        }
        var p = chain[idx];
        var _p = _providers();
        if (!_p) {
            // Providers.qml failed to load - fail this refresh gracefully.
            weatherRoot.loading = false;
            _safetyTimer.stop();
            service._clearUpdateMetadata();
            weatherRoot.updateText = i18n("Failed to load weather providers");
            return;
        }
        _activeProviderChain = chain;
        _activeProviderIndex = idx;
        _safetyTimer.restart();
        if (idx > 0)
            Dbg.log("WeatherService", "previous provider '" + chain[idx - 1] + "' gave no usable data after " + (Date.now() - _providerStartMs) + " ms → falling back");
        _providerStartMs = Date.now();
        if (p === "aemet" && !_isSpainLocation()) {
            // AEMET has no data outside Spain: ask it nothing (no municipio lookup, no daily/hourly request)
            Dbg.log("WeatherService", "AEMET covers Spain only and this location is outside it (country=" + (countryCode || "?") + ", " + latitude + ", " + longitude + ") → AEMET is not asked anything");
            _tryProvider(chain, idx + 1);
            return;
        }
        Dbg.log("WeatherService", "trying provider " + (idx + 1) + "/" + chain.length + ": " + _providerLabel(p) + " [" + p + "] (20 s safety timeout armed)");
        _p.fetchCurrent(p, service, chain, idx);
    }

    // ─── Shared Open-Meteo air-quality + pollen fallback ────────────────────

    /**
     * Merges a partial air-quality patch into weatherRoot.aqiDataStaged.
     *
     * Native Pirate Weather and the shared Open-Meteo AQ fetch can both write
     * air-quality data during a refresh. They race, so a plain assignment
     * lets whichever response lands second discard the other's fields.
     *
     * Ownership is therefore split per field: a provider may claim
     * europeanAqi and set _nativeAqiSetThisGen; when used, the shared AQ fetch
     * contributes pollutants, usAqi, and (when relevant) aqhi, and only fills
     * in europeanAqi when no provider already claimed it.
     * Neither clobbers the other regardless of arrival order. Which of
     * europeanAqi/usAqi/aqhi is actually shown is decided at render time by
     * airQuality.js's resolveStandard() + standardDisplay() - see
     * weatherRoot.airQualityText() in main.qml.
     * Pirate Weather's parallel native-index replies merge into a per-scale map.
     *
     * At the start of each refresh generation the accumulator is seeded from
     * the data already on screen rather than from an empty object, so the
     * card doesn't flash "--" between the first and second response of the
     * new generation (same reasoning as weatherAlerts in refreshNow()). A
     * successful full AQ fetch rewrites all its own keys, so a stale reading
     * only survives a fetch that failed outright.
     */
    function _mergeAqiData(patch) {
        if (!patch)
            return;
        if (_aqiAccumGen !== _refreshGen) {
            _aqiAccum = weatherRoot.aqiData || {};
            _aqiAccumGen = _refreshGen;
        }
        var merged = {};
        var k;
        for (k in _aqiAccum)
            merged[k] = _aqiAccum[k];
        for (k in patch) {
            if (patch[k] === undefined)
                continue;
            if (k === "pirateWeatherAqiByStandard" && patch[k] && typeof patch[k] === "object") {
                var indexes = {};
                var previous = merged[k] || {};
                var standard;
                for (standard in previous)
                    indexes[standard] = previous[standard];
                for (standard in patch[k])
                    indexes[standard] = patch[k][standard];
                merged[k] = indexes;
            } else {
                merged[k] = patch[k];
            }
        }
        _aqiAccum = merged;
        // Hand the staging property a fresh object - QML compares by
        // reference, so mutating the accumulator in place would not notify.
        var out = {};
        for (k in merged)
            out[k] = merged[k];
        weatherRoot.aqiDataStaged = out;
    }

    /**
     * Fetches air-quality data and pollen from Open-Meteo. With pollenOnly,
     * requests pollen fields only, for providers that supply their own AQ data.
     * That path neither requests nor processes AQ indexes or concentrations.
     *
     * In full AQ mode, european_aqi and us_aqi are both requested in the same
     * "current" call regardless of which standard is resolved for this
     * location, so changing the Misc-tab override needs no refetch.
     *
     * In full AQ mode, AQHI is different: it's defined over 3-hour moving
     * averages, which the "current" snapshot can't give us. Only when
     * Canadian AQHI is actually needed - the resolved standard is Canadian,
     * or the Misc-tab "show standards" switches have the AQHI one on - does
     * this add an &hourly=...&past_hours=2 request for the three pollutants
     * the ECCC formula needs, scoped deliberately small and only fetched when
     * it'll actually be used.
     *
     * forecast_hours is set to 1, not 0, to actually include the current
     * hour: Open-Meteo's own time-range builder (forecastTimeRange2 in
     * ForecastapiQuery.swift) computes the window as a half-open range
     * [currentHour - past_hours, currentHour + forecast_hours) - the end is
     * exclusive, so forecast_hours=0 collapses that to end === currentHour
     * and excludes it, returning only the 2 *preceding* hours. forecast_hours=1
     * pushes the exclusive end one hour past "now", which is what actually
     * makes the current hour the last of the 3 included points.
     */
    function _fetchAirQualityOpenMeteo(pollenOnly) {
        var gen = _refreshGen;
        var r = weatherRoot;
        var tz = (Plasmoid.configuration.timezone || "").trim();
        var standard = pollenOnly ? "" : AQI.resolveStandard(Plasmoid.configuration.countryCode, Plasmoid.configuration.aqiStandard || "auto");
        // The three "show standards" switches (Misc tab) can request AQHI
        // even when it isn't the single resolved standard above - whenever
        // any of the three is on, they take over from the single-standard
        // selector, so the resolved standard on its own is not enough to
        // decide whether the AQHI hourly block is needed.
        var multiMode = (Plasmoid.configuration.aqiShowUs === true) || (Plasmoid.configuration.aqiShowEu === true) || (Plasmoid.configuration.aqiShowCa === true);
        var needsAqhi = !pollenOnly && (multiMode ? (Plasmoid.configuration.aqiShowCa === true) : (standard === "ca"));
        var pollenFields = "alder_pollen,birch_pollen,grass_pollen,mugwort_pollen,olive_pollen,ragweed_pollen";
        var currentFields = pollenOnly ? pollenFields : "european_aqi,us_aqi,pm10,pm2_5,carbon_monoxide,nitrogen_dioxide,sulphur_dioxide,ozone," + pollenFields;
        var url = "https://air-quality-api.open-meteo.com/v1/air-quality" + "?latitude=" + Plasmoid.configuration.latitude + "&longitude=" + Plasmoid.configuration.longitude + "&current=" + currentFields + "&timezone=" + encodeURIComponent(tz.length > 0 ? tz : "auto");
        if (needsAqhi)
            url += "&hourly=pm2_5,nitrogen_dioxide,ozone&past_hours=2&forecast_hours=1";
        var req = Dbg.xhr("WeatherService", pollenOnly ? "pollen (Open-Meteo)" : "air quality + pollen (Open-Meteo)");
        req.open("GET", url);
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            if (_refreshGen !== gen)
                return;
            if (req.status !== 200)
                return;
            try {
                var d = JSON.parse(req.responseText);
                var c = d.current || {};

                if (!pollenOnly) {
                    // Pollutants and us_aqi always come from here - they are
                    // the only source the UI has for them. europeanAqi is
                    // contributed only when no provider claimed it natively.
                    var patch = {
                        pm10: (c.pm10 !== undefined) ? c.pm10 : NaN,
                        pm2_5: (c.pm2_5 !== undefined) ? c.pm2_5 : NaN,
                        no2: (c.nitrogen_dioxide !== undefined) ? c.nitrogen_dioxide : NaN,
                        so2: (c.sulphur_dioxide !== undefined) ? c.sulphur_dioxide : NaN,
                        o3: (c.ozone !== undefined) ? c.ozone : NaN,
                        co: (c.carbon_monoxide !== undefined) ? c.carbon_monoxide / 1000.0 : NaN,
                        usAqi: (c.us_aqi !== undefined) ? c.us_aqi : NaN
                    };
                    if (!_nativeAqiSetThisGen)
                        patch.europeanAqi = (c.european_aqi !== undefined) ? c.european_aqi : NaN;

                    // aqhi is only ever populated on a generation that actually
                    // requested the hourly block above (needsAqhi) - explicitly
                    // NaN otherwise, so a stale reading from a previous
                    // Canadian location (or from AQHI being switched off) can't
                    // linger unused in the accumulator and be mistaken for
                    // fresh data.
                    //
                    // The average is taken over whatever trailing hours are
                    // actually present (up to 3) rather than requiring exactly
                    // 3, so a request-boundary edge case degrades to a shorter
                    // average instead of an empty result - the forecast_hours=1
                    // fix above should always yield exactly 3, but this doesn't
                    // depend on that holding precisely.
                    if (needsAqhi) {
                        var aqhi = NaN;
                        var h = d.hourly;
                        if (h && h.pm2_5 && h.nitrogen_dioxide && h.ozone && h.pm2_5.length >= 1) {
                            var n = h.pm2_5.length;
                            var take = Math.min(3, n);
                            var avgLast = function (arr) {
                                var sum = 0, count = 0;
                                for (var k = n - take; k < n; k++) {
                                    var v = arr[k];
                                    if (v === null || v === undefined || isNaN(v))
                                        continue;
                                    sum += v;
                                    count++;
                                }
                                return count > 0 ? sum / count : NaN;
                            };
                            var pm25_3h = avgLast(h.pm2_5);
                            var no2Ppb_3h = AQI.ugm3ToPpb(avgLast(h.nitrogen_dioxide), "no2");
                            var o3Ppb_3h = AQI.ugm3ToPpb(avgLast(h.ozone), "o3");
                            aqhi = AQI.aqhiFromPollutants(no2Ppb_3h, o3Ppb_3h, pm25_3h);
                        }
                        patch.aqhi = aqhi;
                    } else {
                        patch.aqhi = NaN;
                    }

                    if (!_nativeAqiSetThisGen) {
                        patch.pirateWeatherAqi = NaN;
                        patch.pirateWeatherAqiUnits = "";
                    }
                    _mergeAqiData(patch);
                    Dbg.log("Air quality", "Open-Meteo answer parsed (resolved standard=" + standard + (needsAqhi ? ", AQHI hourly block requested" : "") + (_nativeAqiSetThisGen ? ", European index kept from the weather provider" : "") + "): " + Dbg.json(patch));
                } else {
                    Dbg.log("Air quality", "Open-Meteo pollen-only answer parsed");
                }

                var pollenKeys = [
                    {
                        key: "alder",
                        field: "alder_pollen"
                    },
                    {
                        key: "birch",
                        field: "birch_pollen"
                    },
                    {
                        key: "grass",
                        field: "grass_pollen"
                    },
                    {
                        key: "mugwort",
                        field: "mugwort_pollen"
                    },
                    {
                        key: "olive",
                        field: "olive_pollen"
                    },
                    {
                        key: "ragweed",
                        field: "ragweed_pollen"
                    }
                ];
                var pd = [];
                pollenKeys.forEach(function (p) {
                    var v = c[p.field];
                    pd.push({
                        key: p.key,
                        value: (v !== undefined && v !== null) ? v : NaN
                    });
                });
                r.pollenDataStaged = pd;
                Dbg.log("Air quality", "pollen: " + pd.filter(function (x) {
                    return !isNaN(x.value);
                }).length + " of " + pd.length + " pollen types have data (none = outside the pollen model's coverage, usually Europe-only)");
            } catch (e) {
                Dbg.warn("Air quality", "could not parse the Open-Meteo " + (pollenOnly ? "pollen" : "air-quality") + " response:", e);
            }
        };
        req.send();
    }

    // ─── Sunrise/sunset fallback for providers that don't supply it ─────────

    /**
     * Fetches today's sunrise and sunset from Open-Meteo and writes them
     * into weatherRoot.  Called after met.no succeeds so night-icon logic
     * and isNightTime() work correctly even without a primary API for these.
     */
    // Sunrise/sunset of a place on a given date never change, so the answer is kept for the rest of that day:
    // later refreshes need no request, and the "--" that would otherwise show until the answer arrives is gone.
    // After a restart the times of the restored weather cache stand in ("seeded") so the first refresh does not
    // blank them either; the request is still made then, and its answer replaces the seeded values.
    property var _sunCache: null

    function _sunKey() {
        var tz = (Plasmoid.configuration.timezone || "").trim();
        return Number(Plasmoid.configuration.latitude).toFixed(3) + "," + Number(Plasmoid.configuration.longitude).toFixed(3) + "|" + tz + "|" + Qt.formatDate(new Date(), "yyyy-MM-dd");
    }

    function _seedSunTimes(data, stampMs) {
        if (!data || !data.sunriseTimeText || data.sunriseTimeText === "--" || !data.sunsetTimeText || data.sunsetTimeText === "--")
            return;
        if (Qt.formatDate(new Date(stampMs), "yyyy-MM-dd") !== Qt.formatDate(new Date(), "yyyy-MM-dd"))
            return; // the saved times are from another day
        _sunCache = {
            key: _sunKey(),
            sunriseText: data.sunriseTimeText,
            sunsetText: data.sunsetTimeText,
            utcOffsetSeconds: (data.locationUtcOffsetMins !== undefined && !isNaN(data.locationUtcOffsetMins)) ? data.locationUtcOffsetMins * 60 : undefined,
            seeded: true
        };
    }

    function _applySunTimes(r, c) {
        var base = r.weatherDataStaged || r.weatherData;
        if (!base || !c.sunriseText || !c.sunsetText)
            return;
        var newOffset = (c.utcOffsetSeconds !== undefined) ? Math.round(c.utcOffsetSeconds / 60) : base.locationUtcOffsetMins;
        if (base.sunriseTimeText === c.sunriseText && base.sunsetTimeText === c.sunsetText && base.locationUtcOffsetMins === newOffset) {
            Dbg.log("WeatherService", "sunrise/sunset answer matches what is already shown (" + c.sunriseText + " / " + c.sunsetText + ") → UI not updated again");
            return;
        }
        var patched = Object.assign({}, base);
        patched.sunriseTimeText = c.sunriseText;
        patched.sunsetTimeText = c.sunsetText;
        if (c.utcOffsetSeconds !== undefined)
            patched.locationUtcOffsetMins = Math.round(c.utcOffsetSeconds / 60);
        r.weatherDataStaged = patched;
        Dbg.log("WeatherService", "sunrise/sunset " + (c.seeded ? "taken from the saved weather" : (c.fromMemory ? "taken from memory" : "backfilled from Open-Meteo")) + ": " + c.sunriseText + " / " + c.sunsetText);
    }

    function _fetchSunTimesOpenMeteo() {
        var gen = _refreshGen;
        var r = weatherRoot;
        var tz = (Plasmoid.configuration.timezone || "").trim();
        var today = Qt.formatDate(new Date(), "yyyy-MM-dd");
        var cacheKey = _sunKey();
        if (_sunCache && _sunCache.key === cacheKey) {
            var hit = _sunCache;
            var patchFromHit = function () {
                if (_refreshGen !== gen)
                    return;
                _applySunTimes(r, {
                    sunriseText: hit.sunriseText,
                    sunsetText: hit.sunsetText,
                    utcOffsetSeconds: hit.utcOffsetSeconds,
                    seeded: hit.seeded === true,
                    fromMemory: true
                });
            };
            // Providers differ in the order: met.no / Tomorrow.io call this and assign their data right
            // after, so the patch runs on the next turn, before the data reaches the UI. The others
            // (BBC, QWeather, Weatherbit, WeatherAPI, AEMET, StormGlass) assign first and call this
            // afterwards: their data is staged but not on screen yet, so patch it right now - otherwise
            // the UI shows it once without the times and a second time with them.
            if (r.weatherDataStaged && r.weatherDataStaged !== r.weatherData)
                patchFromHit();
            else
                Qt.callLater(patchFromHit);
            if (hit.seeded !== true)
                return;
            // seeded from the saved weather: show it now, but still ask once for the real values
        }
        var url = "https://api.open-meteo.com/v1/forecast" + "?latitude=" + Plasmoid.configuration.latitude + "&longitude=" + Plasmoid.configuration.longitude + "&timezone=" + encodeURIComponent(tz.length > 0 ? tz : "auto") + "&daily=sunrise,sunset" + "&start_date=" + today + "&end_date=" + today;
        var req = Dbg.xhr("WeatherService", "sunrise/sunset backfill (Open-Meteo)");
        req.open("GET", url);
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            if (_refreshGen !== gen)
                return;
            if (req.status !== 200)
                return;  // leave what is shown in place - better than crashing
            try {
                var d = JSON.parse(req.responseText);
                if (d.daily && d.daily.sunrise && d.daily.sunrise.length > 0 && d.daily.sunset && d.daily.sunset.length > 0) {
                    var c = {
                        key: cacheKey,
                        sunriseText: Qt.formatTime(new Date(d.daily.sunrise[0]), "HH:mm"),
                        sunsetText: Qt.formatTime(new Date(d.daily.sunset[0]), "HH:mm"),
                        utcOffsetSeconds: d.utc_offset_seconds
                    };
                    _sunCache = c;
                    _applySunTimes(r, c);
                }
            } catch (e) {
                Dbg.warn("WeatherService", "could not parse the Open-Meteo sunrise/sunset response:", e);
            }
        };
        req.send();
    }

    /**
     * Backfills wind and UV from Open-Meteo (free, keyless, no rate limit)
     * for whichever fields AEMET's own response left NaN. AEMET's per-key
     * rate limit means "fetched fine overall but missing wind/UV for this
     * specific hour or day" is a real, recurring situation here, not just
     * an occasional gap - so unlike a provider with no rate limit at all,
     * it's worth a small supplementary request rather than just showing
     * "--". Only ever fills gaps: never overwrites a real AEMET value.
     * Patches weatherData (current) and dailyData (the 7-day array) in one
     * request; see aemet.js's fetchHourly for the separate per-day hourly
     * patch, mirroring how _fetchSunTimesOpenMeteo above only handles
     * sunrise/sunset/UTC offset.
     */
    function _fetchWindUvOpenMeteo() {
        var gen = _refreshGen;
        var r = weatherRoot;
        var tz = (Plasmoid.configuration.timezone || "").trim();
        // the provider has just STAGED its rows (weatherData only follows a moment later), so count those -
        // after a place change r.dailyData is still empty here and the backfill asked for one day only
        var _rows = (r.weatherDataStaged && r.weatherDataStaged.dailyData) ? r.weatherDataStaged.dailyData : (r.dailyData || []);
        var days = Math.min(Math.max(_rows.length, 1), 16);
        var url = "https://api.open-meteo.com/v1/forecast" + "?latitude=" + Plasmoid.configuration.latitude + "&longitude=" + Plasmoid.configuration.longitude + "&timezone=" + encodeURIComponent(tz.length > 0 ? tz : "auto") + "&current=wind_speed_10m,wind_direction_10m,uv_index" + "&daily=wind_speed_10m_max,wind_direction_10m_dominant,uv_index_max" + "&forecast_days=" + days;
        var req2 = Dbg.xhr("WeatherService", "wind/UV backfill (Open-Meteo)");
        req2.open("GET", url);
        req2.onreadystatechange = function () {
            if (req2.readyState !== XMLHttpRequest.DONE)
                return;
            if (_refreshGen !== gen)
                return;
            if (req2.status !== 200)
                return;
            try {
                var d = JSON.parse(req2.responseText);

                // One patched copy of the weather data for both parts (current + daily). The daily rows live
                // INSIDE weatherData (main.qml's dailyData is a read-only alias of weatherData.dailyData), so
                // they are changed by staging a new weatherData - assigning r.dailyData throws "Cannot assign
                // to read-only property" and used to discard the whole daily wind/UV backfill.
                if (r.weatherData) {
                    var patched = Object.assign({}, r.weatherData);
                    var curChanged = false;
                    if (d.current) {
                        if (isNaN(patched.windKmh) && d.current.wind_speed_10m !== undefined) {
                            patched.windKmh = d.current.wind_speed_10m;
                            curChanged = true;
                        }
                        if (isNaN(patched.windDirection) && d.current.wind_direction_10m !== undefined) {
                            patched.windDirection = d.current.wind_direction_10m;
                            curChanged = true;
                        }
                        if (isNaN(patched.uvIndex) && d.current.uv_index !== undefined) {
                            patched.uvIndex = d.current.uv_index;
                            curChanged = true;
                        }
                    }

                    var dailyChanged = false;
                    if (d.daily && d.daily.time && patched.dailyData && patched.dailyData.length > 0) {
                        var nd = patched.dailyData.slice();
                        for (var i = 0; i < d.daily.time.length; i++) {
                            for (var j = 0; j < nd.length; j++) {
                                if (nd[j].dateStr !== d.daily.time[i])
                                    continue;
                                var day = Object.assign({}, nd[j]);
                                if (isNaN(day.windKmh) && d.daily.wind_speed_10m_max && d.daily.wind_speed_10m_max[i] !== undefined) {
                                    day.windKmh = d.daily.wind_speed_10m_max[i];
                                    dailyChanged = true;
                                }
                                if (isNaN(day.windDir) && d.daily.wind_direction_10m_dominant && d.daily.wind_direction_10m_dominant[i] !== undefined) {
                                    day.windDir = d.daily.wind_direction_10m_dominant[i];
                                    dailyChanged = true;
                                }
                                if (isNaN(day.uvMax) && d.daily.uv_index_max && d.daily.uv_index_max[i] !== undefined) {
                                    day.uvMax = d.daily.uv_index_max[i];
                                    dailyChanged = true;
                                }
                                nd[j] = day;
                                break;
                            }
                        }
                        if (dailyChanged)
                            patched.dailyData = nd;
                    }
                    if (curChanged || dailyChanged)
                        r.weatherDataStaged = patched;
                    Dbg.log("WeatherService", "wind/UV backfill from Open-Meteo: current " + (curChanged ? "patched" : "complete already") + ", daily " + (dailyChanged ? "patched" : "complete already"));
                }
            } catch (e) {
                Dbg.warn("WeatherService", "could not parse the Open-Meteo wind/UV response:", e);
            }
        };
        req2.send();
    }
}
