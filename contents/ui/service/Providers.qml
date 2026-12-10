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
import "../providers/alerts/alerts.js" as AlertsJS
import "../providers/alerts/librewxrAlerts.js" as LibreWxrAlertsJS
import "../providers/alerts/fossAlerts.js" as FossAlertsJS
import "../providers/spaceWeatherProvider.js" as SpaceWeatherJS

QtObject {
    /** Current-weather fetch for provider `p` (mirrors the old _tryProvider tail). */
    function fetchCurrent(p, service, chain, idx) {
        switch (p) {
        case "aemet":
            AemetJS.fetchCurrent(service, W, chain, idx, AemetMunicipiosData);
            return;
        case "pirateWeather":
            PirateWeatherJS.fetchCurrent(service, W, chain, idx);
            return;
        case "visualCrossing":
            VisualCrossingJS.fetchCurrent(service, W, chain, idx);
            return;
        case "tomorrowIo":
            TomorrowIoJS.fetchCurrent(service, W, chain, idx);
            return;
        case "stormGlass":
            StormGlassJS.fetchCurrent(service, W, chain, idx);
            return;
        case "weatherbit":
            WeatherbitJS.fetchCurrent(service, W, chain, idx);
            return;
        case "qWeather":
            QWeatherJS.fetchCurrent(service, W, chain, idx);
            return;
        case "openWeather":
            OpenWeatherJS.fetchCurrent(service, W, chain, idx);
            return;
        case "weatherApi":
            WeatherApiJS.fetchCurrent(service, W, chain, idx);
            return;
        case "metno":
            MetNoJS.fetchCurrent(service, W, chain, idx);
            return;
        case "bbc":
            BbcWeatherJS.fetchCurrent(service, W, chain, idx);
            return;
        default:
            OpenMeteoJS.fetchCurrent(service, chain, idx);
            return; // default = Open-Meteo
        }
    }

    /** Sequential hourly fetch for provider `ap`. Returns true if handled. */
    function fetchHourly(ap, service, dateStr) {
        switch (ap) {
        case "openMeteo":
            OpenMeteoJS.fetchHourly(service, dateStr);
            return true;
        case "aemet":
            AemetJS.fetchHourly(service, W, dateStr, AemetMunicipiosData);
            return true;
        case "pirateWeather":
            PirateWeatherJS.fetchHourly(service, W, dateStr);
            return true;
        case "openWeather":
            OpenWeatherJS.fetchHourly(service, W, dateStr);
            return true;
        case "weatherApi":
            WeatherApiJS.fetchHourly(service, W, dateStr);
            return true;
        case "metno":
            MetNoJS.fetchHourly(service, W, dateStr);
            return true;
        case "bbc":
            BbcWeatherJS.fetchHourly(service, W, dateStr);
            return true;
        case "visualCrossing":
            VisualCrossingJS.fetchHourly(service, W, dateStr);
            return true;
        case "tomorrowIo":
            TomorrowIoJS.fetchHourly(service, W, dateStr);
            return true;
        case "stormGlass":
            StormGlassJS.fetchHourly(service, W, dateStr);
            return true;
        case "weatherbit":
            WeatherbitJS.fetchHourly(service, W, dateStr);
            return true;
        case "qWeather":
            QWeatherJS.fetchHourly(service, W, dateStr);
            return true;
        default:
            return false;
        }
    }

    /** Parallel-safe hourly fetch for providers that support it. Returns true
     *  if handled (result delivered via callback), false to let the caller use
     *  its inline path. Needed by BBC and AEMET, whose id/municipio
     *  resolution is an async step that lives in-module, and by Open-Meteo,
     *  which shares its request with the Forecast tab's hourly fetch. */
    /** Hours of every day firstDate..lastDate in ONE request. callback({ dateStr: [hours] }) - {} on
     *  failure. Returns false (and never calls back) for a provider without an hourly endpoint.
     *  Every provider's hourly answer already holds many days (Open-Meteo: the range asked for; met.no, Pirate
     *  Weather, Tomorrow.io, StormGlass, Weatherbit, QWeather, OpenWeather, WeatherAPI, BBC, AEMET: their whole
     *  window; Visual Crossing: the range asked for), so one request serves every day of the Forecast tab. */
    function hasHourlyAll(ap) {
        return ["openMeteo", "metno", "openWeather", "weatherApi", "pirateWeather", "visualCrossing", "tomorrowIo", "stormGlass", "weatherbit", "qWeather", "bbc", "aemet"].indexOf(ap) >= 0;
    }
    function fetchHourlyAll(ap, service, firstDate, lastDate, callback) {
        switch (ap) {
        case "openMeteo":
            OpenMeteoJS.fetchHourlyAll(service, firstDate, lastDate, callback);
            return true;
        case "aemet":
            AemetJS.fetchHourlyAll(service, W, firstDate, lastDate, callback, AemetMunicipiosData);
            return true;
        case "pirateWeather":
            PirateWeatherJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "openWeather":
            OpenWeatherJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "weatherApi":
            WeatherApiJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "metno":
            MetNoJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "bbc":
            BbcWeatherJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "visualCrossing":
            VisualCrossingJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "tomorrowIo":
            TomorrowIoJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "stormGlass":
            StormGlassJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "weatherbit":
            WeatherbitJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        case "qWeather":
            QWeatherJS.fetchHourlyAll(service, W, firstDate, lastDate, callback);
            return true;
        default:
            return false;
        }
    }

    function fetchHourlyDirect(ap, service, dateStr, callback) {
        if (ap === "openMeteo") {
            // callback(arr, true): the second argument says the answer is the complete one the
            // Forecast tab would ask for itself (see main.qml fetchHourlyForDateDirect)
            OpenMeteoJS.fetchHourlyDirect(service, dateStr, function (arr) {
                callback(arr, arr && arr.length > 0);
            });
            return true;
        }
        if (ap === "bbc") {
            BbcWeatherJS.fetchHourlyDirect(service, W, dateStr, callback);
            return true;
        }
        if (ap === "aemet") {
            AemetJS.fetchHourlyDirect(service, W, dateStr, callback, AemetMunicipiosData);
            return true;
        }
        if (ap === "tomorrowIo") {
            // one day out of the forecast answer every other Tomorrow.io fetch shares (25 requests an hour)
            TomorrowIoJS.fetchHourlyAll(service, W, dateStr, dateStr, function (map) {
                callback(map[dateStr] || []);
            });
            return true;
        }
        if (ap === "weatherbit") {
            // one day out of the hourly answer every other Weatherbit fetch shares (about 50 calls a day)
            WeatherbitJS.fetchHourlyAll(service, W, dateStr, dateStr, function (map) {
                callback(map[dateStr] || []);
            });
            return true;
        }
        if (ap === "stormGlass") {
            // one day out of the answer every other StormGlass fetch shares (10 requests a day)
            StormGlassJS.fetchHourlyAll(service, W, dateStr, dateStr, function (map) {
                callback(map[dateStr] || []);
            });
            return true;
        }
        return false;
    }

    function fetchAlerts(service) {
        AlertsJS.fetchAlerts(service);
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

    /** Dispatch provider-specific air-quality handling. Returns true if the
     *  provider handles its native data and complementary fetch, or false if
     *  the caller should use Open-Meteo alone. */
    function fetchAirQuality(p, service) {
        switch (p) {
        case "pirateWeather":
            PirateWeatherJS.fetchAirQuality(service);
            return true;
        default:
            return false;
        }
    }

    function fetchPirateWeatherAirQuality(service, standards, generation) {
        return PirateWeatherJS.fetchAirQualityOnly(service, standards, generation);
    }
}
