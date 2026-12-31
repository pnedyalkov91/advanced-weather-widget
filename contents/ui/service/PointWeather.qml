/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * PointWeather.qml - the current weather of any point, from the selected provider,
 * without touching the widget's own data.
 *
 * The provider modules talk to a "service" (WeatherService) and write their answer
 * into its weatherRoot. This is a stand-in for both, good for one lookup: it has
 * the same names, keeps the answer to itself, and fetches no alerts, air quality
 * or hourly data. A provider module that starts using a new member of the service
 * needs it here too.
 *
 *   var job = component.createObject(parent, { config: ..., latitude: ..., ... });
 *   job.finished.connect(function (data, provider) { ... });   // data null on failure
 *   job.start();
 */
import QtQuick

import "../js/astronomy/suncalc.js" as SunCalc
import "../js/core/debug.js" as Dbg

QtObject {
    id: service

    /** The widget's settings (Cfg.of(Plasmoid.id)): provider and API keys. */
    required property var config

    property real latitude: 0
    property real longitude: 0
    property real altitude: 0
    property string timezone: ""
    property string countryCode: ""
    property int utcOffsetMins: 0

    signal finished(var data, string provider)

    // ── What the providers read ──────────────────────────────────────────
    readonly property int forecastDays: 2
    readonly property string openMeteoModel: config.openMeteoModel || "auto"
    readonly property string aqiStandardOverride: config.aqiStandard || "auto"
    readonly property string alertsProvider: "none"

    function _owKey() { return (config.owApiKey || "").trim(); }
    function _waKey() { return (config.waApiKey || "").trim(); }
    function _pwKey() { return (config.pwApiKey || "").trim(); }
    function _vcKey() { return (config.vcApiKey || "").trim(); }
    function _tioKey() { return (config.tioApiKey || "").trim(); }
    function _sgKey() { return (config.sgApiKey || "").trim(); }
    function _wbKey() { return (config.wbApiKey || "").trim(); }
    function _qwKey() { return (config.qwApiKey || "").trim(); }
    function _qwHost() {
        var h = (config.qwApiHost || "").trim();
        return h ? h.replace(/\/+$/, "") : "https://devapi.qweather.com";
    }
    function _aemetKey() { return (config.aemetApiKey || "").trim(); }
    function _isSpainLocation() {
        if (countryCode.length > 0)
            return countryCode === "ES";
        return (latitude >= 35.8 && latitude <= 43.9 && longitude >= -9.5 && longitude <= 4.4)
            || (latitude >= 27.5 && latitude <= 29.5 && longitude >= -18.3 && longitude <= -13.3);
    }

    // ── What the providers keep between their steps ──────────────────────
    property int _refreshGen: 0
    property int _aqiSettingsGen: 0
    property bool _nativeAlertsSetThisGen: false
    property var _tio_cur: null
    property var _wb_cur: null
    property var _qw_cur: null
    property string _bbcLocId: ""
    property string _bbcLocKey: ""
    property var _aemetMunicipios: null
    property string _aemetMuniId: ""
    property string _aemetMuniKey: ""
    property var _aemetDailyCache: null
    property var _aemetDailyPending: null
    property var _aemetHourlyCache: null
    property var _aemetHourlyPending: null
    property var _aemetRequestLog: []
    property int _aemetRetryAttempt: 0
    property bool _aemetRateLimited: false

    // ── What the providers call ──────────────────────────────────────────
    function _formatUpdateText() { return ""; }
    function _fetchAlertsIfNeeded() {}
    function _mergeAqiData() {}
    function _placeOffsetMins() { return utcOffsetMins; }
    function _completeSunTimes(cur) {
        SunCalc.completeSunTimes(cur, latitude, longitude, utcOffsetMins, new Date());
    }

    // ── Where the providers write ────────────────────────────────────────
    readonly property QtObject weatherRoot: QtObject {
        property var weatherDataStaged: null
        property var weatherData: null
        property var weatherAlerts: []
        property var hourlyData: []
        property bool loading: false
        property string updateText: ""
        property real uvIndex: NaN
        property bool aemetRateLimited: false
        property string aemetKeyProblem: ""
        onWeatherDataStagedChanged: if (weatherDataStaged) Qt.callLater(service._finish, weatherDataStaged)
    }

    // ── The lookup ───────────────────────────────────────────────────────
    property var _providersObj: null
    property string _current: ""
    property bool _done: false
    property Timer _timeout: Timer {
        interval: 20000
        onTriggered: service._finish(null)
    }

    function start() {
        var component = Qt.createComponent(Qt.resolvedUrl("Providers.qml"));
        if (component.status !== Component.Ready) {
            Dbg.warn("PointWeather", "Failed to load Providers.qml:", component.errorString());
            _finish(null);
            return;
        }
        _providersObj = component.createObject(service);
        var provider = config.weatherProvider || "adaptive";
        var chain = provider === "adaptive" ? _providersObj.adaptiveChain.slice() : [provider];
        chain._gen = _refreshGen;
        _timeout.start();
        _tryProvider(chain, 0);
    }

    function _tryProvider(chain, idx) {
        if (_done)
            return;
        if (idx >= chain.length) {
            _finish(null);
            return;
        }
        _current = chain[idx];
        _providersObj.fetchCurrent(_current, service, chain, idx);
    }

    function _finish(data) {
        if (_done)
            return;
        _done = true;
        _timeout.stop();
        finished(data, _current);
    }
}
