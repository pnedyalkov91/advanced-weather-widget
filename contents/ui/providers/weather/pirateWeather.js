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
 * pirateWeather.js - Pirate Weather current + hourly fetcher
 *
 * Non-pragma JS - accesses config via service properties.
 * Qt global is available; Plasmoid/i18n/Locale are NOT (use service instead).
 * W (weather.js) is passed as a parameter by the caller.
 *
 * Pirate Weather is a Dark Sky API-compatible service.
 * Docs: https://docs.pirateweather.net/en/latest/API/
 */

.import "../../js/core/debug.js" as Dbg
.import "../common.js" as Common
.import "../alerts/alertTypes.js" as AlertTypes
.import "../../js/network/sharedGet.js" as Shared
.import "../../js/environment/airQuality.js" as AQI

/**
 * Maps a Pirate Weather / Dark Sky icon string to a WMO weather code.
 */
function _iconToWmo(icon) {
    if (!icon) return 2;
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
            return 63;
        case "heavy-rain":
            return 65;
        case "possible-rain-day":
        case "possible-rain-night":
        case "possible-precipitation-day":
        case "possible-precipitation-night":
            return 81;
        case "precipitation":
            return 63;  // Generic precipitation, type unknown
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
            return 79;  // Ice pellets (WMO 4677 code 79)
        case "mixed":
            return 69;  // Rain, snow and ice together -> rain and snow mixed (WMO 68/69)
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
            return 18;  // Squalls / strong wind (WMO 18)
        case "hail":
            return 90;  // Hail (WMO 89/90) without thunder
        case "mist":
            return 10;
        case "haze":
            return 5;
        case "smoke":
            return 4;
        case "fog":
            return 45;
        case "thunderstorm":
        case "possible-thunderstorm-day":
        case "possible-thunderstorm-night":
            return 95;
        default:
            return 2;
    }
}

/**
 * Determine isDay from the icon string.
 * Returns 1 for day, 0 for night, -1 for unknown.
 */
function _iconIsDay(icon) {
    if (!icon) return -1;
    if (icon.indexOf("-night") >= 0) return 0;
    if (icon.indexOf("-day") >= 0) return 1;
    return -1;
}

function _aqiRequestStandards(service) {
    var root = service.weatherRoot;
    if (root && typeof root.airQualityMultiMode === "function" && root.airQualityMultiMode()
            && typeof root.airQualityActiveStandards === "function") {
        var activeStandards = root.airQualityActiveStandards();
        if (activeStandards && activeStandards.length > 0) {
            return activeStandards.filter(function (standard) {
                return standard === "us" || standard === "eu" || standard === "ca";
            });
        }
    }
    return [AQI.pirateWeatherAqiUnits(service.countryCode, service.aqiStandardOverride)];
}

function _aqiRequestStandard(service) {
    return _aqiRequestStandards(service)[0];
}

/**
 * The combined forecast URL shared by fetchCurrent (current + daily + alerts) and fetchHourly /
 * fetchHourlyAll (the hours of every day). In multi-standard mode, additional AQ-only requests
 * fetch the remaining native scales because Pirate Weather returns only one index per response.
 * Every request counts against the monthly quota (x-forecast-api-calls goes up by one each time).
 *  - units=ca: Celsius, km/h, hPa, km (as before)
 *  - extend=hourly: 168 hours instead of 48; the docs say it only affects the hourly block
 *  - version=2: only adds fields (the ones read here are unchanged)
 *  - aqiunits follows the selected or location-detected Pirate Weather scale;
 *    include=airqualitydetails
 *    returns pollutant details while units=ca keeps weather measurements
 *    in metric units.
 * Each requested scale falls back to the dev endpoint only when its production
 * response has no usable AQI value.
 */
function _forecastUrl(service, key, standard) {
    standard = standard || _aqiRequestStandard(service);
    return "https://api.pirateweather.net/forecast/"
        + encodeURIComponent(key) + "/"
        + service.latitude + "," + service.longitude
        + "?units=ca&aqiunits=" + standard + "&exclude=minutely&version=2&extend=hourly&icon=pirate"
        + "&include=airqualitydetails";
}

function fetchCurrent(service, W, chain, idx) {
    var gen = service._refreshGen;
    var aqiGen = service._aqiSettingsGen;
    var r = service.weatherRoot;
    var key = service._pwKey();
    if (!key) {
        Dbg.log("Pirate Weather", "no API key set in Settings → provider skipped, trying the next one");
        service._tryProvider(chain, idx + 1);
        return;
    }

    var standard = _aqiRequestStandard(service);
    var url = _forecastUrl(service, key, standard);

    var req = Shared.xhr("Pirate Weather", "fetchCurrent");
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        try {
            var d = JSON.parse(req.responseText);
        } catch (e) {
            service._tryProvider(chain, idx + 1);
            return;
        }
        if (!d.currently) {
            service._tryProvider(chain, idx + 1);
            return;
        }

        var c = d.currently;
        if (service._aqiSettingsGen === aqiGen) {
            if (!_applyAirQuality(service, c, standard))
                _fetchDevAirQualityFallback(service, key, standard, aqiGen);
            _fetchAdditionalAirQualityIndexes(service, key, standard, aqiGen);
        }

        var day0 = (d.daily && d.daily.data && d.daily.data.length > 0) ? d.daily.data[0] : null;
        var _placeOffsetMins = (d.offset !== undefined) ? Math.round(d.offset * 60) : NaN;
        var nd = [];
        if (d.daily && d.daily.data) {
            var maxD = Math.min(service.forecastDays, d.daily.data.length);
            for (var i = 0; i < maxD; i++) {
                var dd = d.daily.data[i];
                nd.push({
                    day: Qt.formatDate(new Date(dd.time * 1000), "ddd"),
                    dateStr: Qt.formatDate(new Date(dd.time * 1000), "yyyy-MM-dd"),
                    maxC: (dd.temperatureMax !== undefined) ? dd.temperatureMax : dd.temperatureHigh,
                    minC: (dd.temperatureMin !== undefined) ? dd.temperatureMin : dd.temperatureLow,
                    code: _iconToWmo(dd.icon),
                    precipMm: (dd.precipAccumulation !== undefined) ? dd.precipAccumulation * 10 : NaN,
                    snowCm: (dd.snowAccumulation !== undefined) ? dd.snowAccumulation : NaN,
                    precipProb: (dd.precipProbability !== undefined) ? Math.round(dd.precipProbability * 100) : NaN,
                    windKmh: (dd.windSpeed !== undefined) ? dd.windSpeed : NaN,
                    windDir: (dd.windBearing !== undefined) ? dd.windBearing : NaN
                });
            }
        }
        r.weatherDataStaged = {
            temperatureC:    c.temperature,
            apparentC:       c.apparentTemperature,
            humidityPercent: (c.humidity !== undefined) ? c.humidity * 100 : NaN,
            windKmh:         (c.windSpeed !== undefined) ? c.windSpeed : NaN,
            windDirection:   (c.windBearing !== undefined) ? c.windBearing : NaN,
            pressureHpa:     (c.pressure !== undefined) ? c.pressure : NaN,
            dewPointC:       (c.dewPoint !== undefined) ? c.dewPoint : NaN,
            visibilityKm:    (c.visibility !== undefined) ? c.visibility : NaN,
            precipMmh:       (c.precipIntensity !== undefined) ? c.precipIntensity : NaN,
            uvIndex:         (c.uvIndex !== undefined) ? c.uvIndex : NaN,
            snowDepthCm:     NaN,
            weatherCode:     _iconToWmo(c.icon),
            isDay:           _iconIsDay(c.icon),
            locationUtcOffsetMins: (d.offset !== undefined) ? Math.round(d.offset * 60) : 0,
            sunriseTimeText: day0 && day0.sunriseTime ? Common.clockAtOffset(day0.sunriseTime, _placeOffsetMins) : "--",
            sunsetTimeText:  day0 && day0.sunsetTime  ? Common.clockAtOffset(day0.sunsetTime,  _placeOffsetMins) : "--",
            dailyData:       nd,
            extra:           Common.extras({
                gustKmh: c.windGust,
                cloudPct: [c.cloudCover, 100],
                capeJkg: c.cape,
                radiationWm2: c.solar,
                precipProbPct: [c.precipProbability, 100],
                gustMaxKmh: day0 ? day0.windGust : undefined,
                apparentMaxC: day0 ? day0.apparentTemperatureMax : undefined,
                apparentMinC: day0 ? day0.apparentTemperatureMin : undefined,
                precipProbMaxPct: [day0 ? day0.precipProbability : undefined, 100],
                rainTodayMm: [day0 ? day0.liquidAccumulation : undefined, 10],   // cm -> mm
                snowTodayCm: day0 ? day0.snowAccumulation : undefined
            })
        };
        // Air quality was merged from this response above (Pirate Weather has no pollen).
        r.loading = false;
        r.updateText = service._formatUpdateText("pirateWeather");

        // Pirate Weather's own alerts: used only when the alerts provider is
        // "Weather provider" (FOSS / LibreWXR never mix with them)
        if (service.alertsProvider === "provider" && d.alerts && d.alerts.length > 0) {
            if (_parseAlerts(r, d.alerts))
                service._nativeAlertsSetThisGen = true;
        }

        service._fetchAlertsIfNeeded();
    };
    req.send();
}

function _parseAlerts(r, alerts) {
    var parsed = [];
    var now = new Date();
    for (var i = 0; i < alerts.length; i++) {
        var a = alerts[i];
        // Skip expired
        if (a.expires && a.expires > 0) {
            var exp = new Date(a.expires * 1000);
            if (exp < now) continue;
        }

        // Map severity to MeteoAlarm-compatible color
        var color = "";
        var severity = (a.severity || "").toLowerCase();
        if (severity === "extreme") color = "red";
        else if (severity === "severe") color = "red";
        else if (severity === "moderate") color = "orange";
        else if (severity === "minor") color = "yellow";

        var regions = (a.regions && a.regions.length > 0) ? a.regions.join(", ") : "";

        parsed.push({
            headline: a.title || "",
            displayName: a.title || "",
            severity: a.severity || "",
            description: a.description || "",
            event: a.title || "",
            area: regions,
            color: color,
            awarenessType: AlertTypes.awarenessFromTexts([a.title, a.description]),
            onset: a.time ? new Date(a.time * 1000).toISOString() : "",
            effective: a.time ? new Date(a.time * 1000).toISOString() : "",
            expires: a.expires ? new Date(a.expires * 1000).toISOString() : "",
            instruction: "",
            web: a.uri || "",
            source: "PirateWeather",
            action: "",
            senderName: ""
        });
    }

    // Only update if we actually got alerts from PW
    if (parsed.length > 0) {
        r.weatherAlerts = parsed;
        return true;
    }
    return false;
}

/** The hours of dateStr (plus the closing 00:00 of the next day) out of one parsed answer. */
function _hourlyDay(d, W, dateStr) {
    var arr = [];
    var nextDateStr = Common.nextDateStr(dateStr);
    var nextEntry = null;
    if (d.hourly && d.hourly.data) {
        d.hourly.data.forEach(function (h) {
            var dt = new Date(h.time * 1000);
            var hDateStr = Qt.formatDate(dt, "yyyy-MM-dd");
            var isTarget = hDateStr === dateStr;
            var isClosing = !nextEntry && hDateStr === nextDateStr;
            if (!isTarget && !isClosing) return;

            var entry = {
                hour: Qt.formatTime(dt, "HH:mm"),
                tempC: h.temperature,
                code: _iconToWmo(h.icon),
                windKmh: (h.windSpeed !== undefined) ? h.windSpeed : NaN,
                windDeg: (h.windBearing !== undefined) ? h.windBearing : NaN,
                humidity: (h.humidity !== undefined) ? Math.round(h.humidity * 100) : NaN,
                precipProb: (h.precipProbability !== undefined) ? Math.round(h.precipProbability * 100) : NaN,
                precipMm: (h.precipIntensity !== undefined) ? h.precipIntensity : NaN,
                apparentC: (h.apparentTemperature !== undefined) ? h.apparentTemperature : NaN,
                gustKmh: (h.windGust !== undefined) ? h.windGust : NaN,
                uvIndex: (h.uvIndex !== undefined) ? h.uvIndex : NaN
            };
            if (isTarget) {
                arr.push(entry);
            } else {
                // Data is chronological, so the first match for the next
                // date is its earliest (00:00) hour - append it to close
                // the hourly forecast's loop at midnight.
                entry.isNextDay = true;
                nextEntry = entry;
            }
        });
    }
    if (nextEntry) arr.push(nextEntry);
    
    return arr;
}

function fetchHourly(service, W, dateStr) {
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._pwKey();
    if (!key) {
        Dbg.log("Pirate Weather", "no API key set in Settings → no hourly forecast");
        r.hourlyData = [];
        return;
    }

    // (168 hours of hourly data come with the same answer as the current weather)
    var url = _forecastUrl(service, key);

    var req = Shared.xhr("Pirate Weather", "fetchHourly");
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (service._refreshGen !== gen) return;
        if (req.status !== 200) {
            r.hourlyData = [];
            return;
        }
        try {
            var d = JSON.parse(req.responseText);
        } catch (e) {
            r.hourlyData = [];
            return;
        }

        r.setHourlyResult(dateStr, _hourlyDay(d, W, dateStr));
    };
    req.send();
}

/** Hours of every day firstDate..lastDate from ONE request: callback({ dateStr: [hours] }), {} on any failure. */
function fetchHourlyAll(service, W, firstDate, lastDate, callback) {
    var dateStr = firstDate;
    var gen = service._refreshGen;
    var r = service.weatherRoot;
    var key = service._pwKey();
    if (!key) {
        Dbg.log("Pirate Weather", "no API key set in Settings → no hourly forecast");
        callback({});
        return;
    }

    // (168 hours of hourly data come with the same answer as the current weather)
    var url = _forecastUrl(service, key);

    var req = Shared.xhr("Pirate Weather", "fetchHourlyAll");
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE)
            return;
        if (req.status !== 200) {
            callback({});
            return;
        }
        try {
            var d = JSON.parse(req.responseText);
        } catch (e) {
            callback({});
            return;
        }

        callback(Common.hourlyDays(_hourlyDay, d, W, firstDate, lastDate));
    };
    req.send();
}

/**
 * Converts a gas concentration from parts-per-billion to micrograms per
 * cubic metre at 25°C / 1 atm (the conversion EPA/WHO use), so that
 * o3/no2/so2/co line up with pm10/pm2_5, which PW already reports in µg/m³.
 *   µg/m³ = ppb * molarMass / 24.45
 */
function _ppbToUgm3(ppb, molarMass) {
    if (ppb === undefined || ppb === null || isNaN(ppb)) return NaN;
    return ppb * molarMass / 24.45;
}

var _MOLAR_MASS = { o3: 48.00, no2: 46.01, so2: 64.07, co: 28.01 };

function _aqNumber(value) {
    if (value === undefined || value === null || value === -999 || isNaN(value))
        return NaN;
    var number = Number(value);
    return isFinite(number) ? number : NaN;
}

function _applyAirQuality(service, c, standard) {
    if (!c)
        return false;

    standard = standard || _aqiRequestStandard(service);
    var nativeIndex = _aqNumber(c.airQualityIndex);
    var pm10 = _aqNumber(c.pm10);
    var pm25 = _aqNumber(c.pm25);
    var ozonePpb = _aqNumber(c.ozoneConcentration);
    var no2Ppb = _aqNumber(c.no2Concentration);
    var so2Ppb = _aqNumber(c.so2Concentration);
    var coPpb = _aqNumber(c.coConcentration);
    var coUgm3 = _ppbToUgm3(coPpb, _MOLAR_MASS.co);
    var ozoneUgm3 = _ppbToUgm3(ozonePpb, _MOLAR_MASS.o3);
    var no2Ugm3 = _ppbToUgm3(no2Ppb, _MOLAR_MASS.no2);
    var so2Ugm3 = _ppbToUgm3(so2Ppb, _MOLAR_MASS.so2);
    var hasPollutants = !isNaN(pm10) || !isNaN(pm25) || !isNaN(ozonePpb)
        || !isNaN(no2Ppb) || !isNaN(so2Ppb) || !isNaN(coPpb);
    if (isNaN(nativeIndex) && !hasPollutants)
        return false;

    var indexes = {};
    indexes[standard] = nativeIndex;
    var patch = {
        pirateWeatherAqi: nativeIndex,
        pirateWeatherAqiUnits: standard,
        pirateWeatherAqiByStandard: indexes,
        europeanAqi: NaN,
        usAqi: NaN,
        aqhi: NaN,
        pm10: pm10,
        pm2_5: pm25,
        o3: ozoneUgm3,
        no2: no2Ugm3,
        so2: so2Ugm3,
        co: isNaN(coUgm3) ? NaN : coUgm3 / 1000.0
    };

    service._mergeAqiData(patch);
    return !isNaN(nativeIndex);
}

function _airQualityOnlyUrl(host, service, key, standard) {
    return "https://" + host + "/forecast/"
        + encodeURIComponent(key) + "/"
        + service.latitude + "," + service.longitude
        + "?units=ca&aqiunits=" + standard
        + "&exclude=minutely,hourly,daily,alerts,summary"
        + "&include=airqualitydetails&version=2";
}

function _fetchDevAirQualityFallback(service, key, standard, aqiGen) {
    Dbg.log("Pirate Weather", "production response has no usable " + standard + " AQI; retrying AQ details on dev endpoint");
    var url = _airQualityOnlyUrl("dev.pirateweather.net", service, key, standard);

    var req = Dbg.xhr("Pirate Weather", "fetchAirQualityDevFallback " + standard);
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE || service._aqiSettingsGen !== aqiGen)
            return;
        if (req.status !== 200) {
            Dbg.log("Pirate Weather", "dev air-quality fallback failed with HTTP " + req.status);
            return;
        }

        var d;
        try {
            d = JSON.parse(req.responseText);
        } catch (e) {
            Dbg.log("Pirate Weather", "dev air-quality fallback returned invalid JSON");
            return;
        }
        if (!_applyAirQuality(service, d.currently, standard))
            Dbg.log("Pirate Weather", "dev air-quality fallback had no native " + standard + " AQI index");
    };
    req.send();
}

function _fetchAirQualityOnlyStandard(service, key, standard, aqiGen) {
    var url = _airQualityOnlyUrl("api.pirateweather.net", service, key, standard);
    var req = Dbg.xhr("Pirate Weather", "fetchAirQualityOnly " + standard);
    req.open("GET", url);
    req.onreadystatechange = function () {
        if (req.readyState !== XMLHttpRequest.DONE || service._aqiSettingsGen !== aqiGen)
            return;
        if (req.status !== 200) {
            Dbg.log("Pirate Weather", "AQ-only request for " + standard + " failed with HTTP " + req.status);
            return;
        }

        var d;
        try {
            d = JSON.parse(req.responseText);
        } catch (e) {
            Dbg.log("Pirate Weather", "AQ-only request for " + standard + " returned invalid JSON");
            return;
        }
        if (!_applyAirQuality(service, d.currently, standard))
            _fetchDevAirQualityFallback(service, key, standard, aqiGen);
    };
    req.send();
}

function _fetchAdditionalAirQualityIndexes(service, key, usedStandard, aqiGen) {
    var standards = _aqiRequestStandards(service);
    for (var i = 0; i < standards.length; i++) {
        if (standards[i] !== usedStandard)
            _fetchAirQualityOnlyStandard(service, key, standards[i], aqiGen);
    }
}

function fetchAirQualityOnly(service, standards, aqiGen) {
    var key = service._pwKey();
    if (!key) {
        Dbg.warn("Pirate Weather", "no API key set in Settings → AQ-only refresh skipped");
        return false;
    }
    for (var i = 0; i < standards.length; i++)
        _fetchAirQualityOnlyStandard(service, key, standards[i], aqiGen);
    return true;
}
