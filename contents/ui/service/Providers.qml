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
 * Providers.qml - lazily-loaded weather-provider dispatcher.
 *
 * All provider .js modules (and AEMET's bundled municipios dataset,
 * providers/weather/data/aemetMunicipios.js) are imported here instead of in
 * WeatherService.qml so they are NOT parsed/compiled during shell startup.
 * WeatherService creates this object on demand (first weather fetch, ~600 ms
 * after the widget loads) via Qt.createComponent, keeping ~3.7k lines of
 * provider JS off the critical startup path. The dispatch logic mirrors
 * what previously lived inline in WeatherService (_tryProvider /
 * fetchHourlyForDate / _fetchAlertsIfNeeded).
 */
import QtQuick

import "../js/core/weather.js" as W
import "../providers/weather/openMeteo.js" as OpenMeteoJS
import "../providers/weather/aemet.js" as AemetJS
import "../providers/weather/data/aemetMunicipios.js" as AemetMunicipiosData
import "../providers/weather/openWeather.js" as OpenWeatherJS
import "../providers/weather/weatherApi.js" as WeatherApiJS
import "../providers/weather/metNo.js" as MetNoJS
import "../providers/weather/bbcWeather.js" as BbcWeatherJS
import "../providers/weather/pirateWeather.js" as PirateWeatherJS
import "../providers/weather/visualCrossing.js" as VisualCrossingJS
import "../providers/weather/tomorrowIo.js" as TomorrowIoJS
import "../providers/weather/stormGlass.js" as StormGlassJS
import "../providers/weather/weatherbit.js" as WeatherbitJS
import "../providers/weather/qWeather.js" as QWeatherJS
import "../providers/alerts/librewxrAlerts.js" as LibreWxrAlertsJS
import "../providers/alerts/fossAlerts.js" as FossAlertsJS
import "../providers/spaceWeatherProvider.js" as SpaceWeatherJS
import "../providers/environment.js" as Environment
import "../providers/yesterday.js" as Yesterday

QtObject {
    // ── The provider table ─────────────────────────────────────────────────
    // One row per weather provider; every dispatch function below reads it.
    //   m      the provider's module
    //   w      true when its functions take the weather helpers (W) right after `service`
    //   extra  a trailing argument some modules take (AEMET's bundled municipios list)
    //   own    true when the module has its own parallel-safe fetchHourlyDirect (BBC and AEMET:
    //          their id / municipio lookup is an async step that lives in the module)
    // Open-Meteo is the default row for an unknown id in fetchCurrent.
    readonly property var _table: ({
        "openMeteo":      { m: OpenMeteoJS,      w: false },
        "aemet":          { m: AemetJS,          w: true, extra: AemetMunicipiosData, own: true },
        "bbc":            { m: BbcWeatherJS,     w: true, own: true },
        "metno":          { m: MetNoJS,          w: true },
        "openWeather":    { m: OpenWeatherJS,    w: true },
        "pirateWeather":  { m: PirateWeatherJS,  w: true },
        "weatherApi":     { m: WeatherApiJS,     w: true },
        "visualCrossing": { m: VisualCrossingJS, w: true },
        "tomorrowIo":     { m: TomorrowIoJS,     w: true },
        "stormGlass":     { m: StormGlassJS,     w: true },
        "weatherbit":     { m: WeatherbitJS,     w: true },
        "qWeather":       { m: QWeatherJS,       w: true }
    })

    /** The providers "adaptive" tries, in turn. AEMET is left out on purpose: it has a per-key rate
     *  limit and is only used when chosen by name. */
    readonly property var adaptiveChain: ["openMeteo", "bbc", "metno", "pirateWeather", "visualCrossing", "tomorrowIo", "stormGlass", "weatherbit", "qWeather", "openWeather", "weatherApi"]

    /** The table row of provider `p`, or null (own properties only, so "constructor" is no provider). */
    function _row(p) {
        return Object.prototype.hasOwnProperty.call(_table, p) ? _table[p] : null;
    }

    /** Calls fn of provider p's module as fn(service, [W,] ...args, [extra]). */
    function _call(row, fn, service, args) {
        var a = [service];
        if (row.w)
            a.push(W);
        a = a.concat(args);
        if (row.extra)
            a.push(row.extra);
        return row.m[fn].apply(row.m, a);
    }

    /** Current-weather fetch for provider `p` (an unknown id means Open-Meteo). */
    function fetchCurrent(p, service, chain, idx) {
        _call(_row(p) || _table.openMeteo, "fetchCurrent", service, [chain, idx]);
    }

    /** Sequential hourly fetch for provider `ap`. Returns true if handled. */
    function fetchHourly(ap, service, dateStr) {
        var row = _row(ap);
        if (!row)
            return false;
        _call(row, "fetchHourly", service, [dateStr]);
        return true;
    }

    /** Every provider's hourly answer already holds many days (Open-Meteo: the range asked for; met.no, Pirate
     *  Weather, Tomorrow.io, StormGlass, Weatherbit, QWeather, OpenWeather, WeatherAPI, BBC, AEMET: their whole
     *  window; Visual Crossing: the range asked for), so one request serves every day of the Forecast tab. */
    function hasHourlyAll(ap) {
        return _row(ap) !== null;
    }
    /** Hours of every day firstDate..lastDate in ONE request. callback({ dateStr: [hours] }) - {} on
     *  failure. Returns false (and never calls back) for a provider without an hourly endpoint. */
    function fetchHourlyAll(ap, service, firstDate, lastDate, callback) {
        var row = _row(ap);
        if (!row)
            return false;
        _call(row, "fetchHourlyAll", service, [firstDate, lastDate, callback]);
        return true;
    }

    /** Parallel-safe hourly fetch of ONE day (ForecastView's expand-all fallback). Returns true if
     *  handled (the result comes through callback), false for a provider without an hourly endpoint. */
    function fetchHourlyDirect(ap, service, dateStr, callback) {
        var row = _row(ap);
        if (!row)
            return false;
        if (ap === "openMeteo") {
            // callback(arr, true): the second argument says the answer is the complete one the
            // Forecast tab would ask for itself (see main.qml fetchHourlyForDateDirect)
            _call(row, "fetchHourlyDirect", service, [dateStr, function (arr) {
                callback(arr, arr && arr.length > 0);
            }]);
        } else if (row.own) {
            _call(row, "fetchHourlyDirect", service, [dateStr, callback]);
        } else {
            // One day out of the answer that every other fetch of this provider shares, so the
            // request (and its quota: StormGlass 10 a day, Tomorrow.io 25 an hour, Weatherbit
            // about 50 a day) is the same one the Forecast tab already made.
            fetchHourlyAll(ap, service, dateStr, dateStr, function (map) {
                callback(map[dateStr] || []);
            });
        }
        return true;
    }

    function fetchAlertsLibreWxr(service) {
        LibreWxrAlertsJS.fetchAlerts(service);
    }
    function fetchAlertsFoss(service) {
        FossAlertsJS.fetchAlerts(service);
    }
    function fetchSpaceWeather(service) {
        SpaceWeatherJS.fetchSpaceWeather(service);
    }
    function recomputeAuroraForLocation(service) {
        SpaceWeatherJS.recomputeAuroraForLocation(service);
    }

    /** Air quality and pollen from provider `p` itself (not Open-Meteo, which has its own code).
     *  mode "now" | "days"; callback(result), see providers/environment.js. */
    function fetchEnvironment(p, service, mode, callback) {
        Environment.fetch(service, p, mode, callback);
    }

    function clearEnvironment() {
        Environment.clear();
        Yesterday.clear();
    }

    /** Yesterday's weather from provider `p`; callback(result), see providers/yesterday.js. */
    function fetchYesterday(p, service, callback) {
        Yesterday.fetch(service, p, callback);
    }

    /** The days up to yesterday from provider `p`, see providers/yesterday.js. */
    function fetchPastDays(p, service, callback, count) {
        Yesterday.fetchPast(service, p, callback, count);
    }

    function fetchPirateWeatherAirQuality(service, standards, generation) {
        return PirateWeatherJS.fetchAirQualityOnly(service, standards, generation);
    }
}
