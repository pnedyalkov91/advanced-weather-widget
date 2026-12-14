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
 * PanelItems.qml - what each panel chip shows: the glyph / icon and the text of one panel item token
 *
 * Was part of main.qml; moved here unchanged except for the scope it used to inherit:
 *   weatherRoot   main.qml's root (was bare: sunriseTimeText, tempValue(), isNightTime(), ...)
 *
 * main.qml owns one instance (`panelItems`); CompactView and TooltipContent call it through weatherRoot.panelItems.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../js/core/weather.js" as W
import "../js/astronomy/moonphase.js" as Moon
import "../js/astronomy/suncalc.js" as SC
import "../js/astronomy/sunpath.js" as SunPath
import "../js/core/iconResolver.js" as IconResolver
import "../js/core/configUtils.js" as ConfigUtils

QtObject {
    id: self
    required property var weatherRoot

    function parsePanelItemIcons() {
        return ConfigUtils.parseBoolMap(Plasmoid.configuration.panelItemIcons || "");
    }

    /** Returns the wi-font glyph (or Kirigami icon name) for a panel chip */
    function panelItemGlyph(tok) {
        if (tok === "temperature")
            return "\uF055";        // wi-thermometer
        if (tok === "feelslike")
            return "\uF055";        // wi-thermometer
        if (tok === "humidity")
            return "\uF07A";        // wi-humidity
        if (tok === "pressure")
            return "\uF079";        // wi-barometer
        if (tok === "location")
            return "\uF0B1";       // wi-direction (F0B1)
        if (tok === "moonphase") {
            var mm = Plasmoid.configuration.panelMoonPhaseMode || "full";
            if (mm === "moonrise")
                return "\uF0C9";
            if (mm === "moonset")
                return "\uF0CA";
            if (mm === "upcoming-times")
                return _moonUpcoming() === "rise" ? "\uF0C9" : "\uF0CA";
            return weatherRoot.moonPhaseGlyph();
        }
        if (tok === "moonphase-moonrise")
            return "\uF0C9";
        if (tok === "moonphase-moonset")
            return "\uF0CA";
        if (tok === "wind")
            return W.windDirectionGlyph(weatherRoot.windDirection);
        if (tok === "condition")
            return weatherRoot._conditionGlyph(weatherRoot.weatherCode, weatherRoot.isNightTime());
        if (tok === "suntimes") {
            var mode = Plasmoid.configuration.panelSunTimesMode || "upcoming";
            if (mode === "sunset")
                return "\uF052";
            var nowMins = (new Date()).getHours() * 60 + (new Date()).getMinutes();
            var riseMins = weatherRoot.parseSunTimeMins(weatherRoot.sunriseTimeText);
            var setMins = weatherRoot.parseSunTimeMins(weatherRoot.sunsetTimeText);
            if (mode === "upcoming") {
                if (riseMins >= 0 && nowMins < riseMins)
                    return "\uF051";
                if (setMins >= 0 && nowMins < setMins)
                    return "\uF052";
            }
            return "\uF051";
        }
        if (tok === "preciprate")
            return "\uF04E";        // wi-sprinkle (rain drop)
        if (tok === "precipsum")
            return "\uF07C";
        if (tok === "uvindex")
            return "\uF072";        // wi-hot
        if (tok === "airquality")
            return "\uF074";        // wi-smog
        if (tok === "pollen")
            return "\uF082";        // wi-sandstorm
        if (tok === "spaceweather")
            return "\uF06E";        // wi-solar-eclipse
        if (tok === "alerts") {
            var pa = weatherRoot.primaryAlert();
            if (pa)
                return weatherRoot.alertTypeGlyph(pa.awarenessType || 0);
            return "\uF0CE";        // wi-gale-warning (flag)
        }
        if (tok === "snowcover")
            return "\uF076";        // wi-snowflake-cold
        if (tok === "datetime")
            return "\uF08C";        // wi-time-3
        return "";
    }

    // ─────────────────────────────────────────────────────────────────────────
    // panelItemIconInfo(tok) - returns { type, source } for the active icon theme
    //
    //   type: "wi"       → wi-font glyph char (Text element)
    //         "kirigami" → Kirigami icon name
    //         "svg"      → resolved URL of an SVG in contents/icons/<theme>/
    //         "kde"      → KDE system icon name (Kirigami.Icon, may be missing)
    //
    // SVG file name convention (files must exist under contents/icons/<theme>/):
    //   thermometer.svg  humidity.svg  barometer.svg  wind.svg
    //   sunrise.svg  sunset.svg  location.svg
    //   condition-<code>.svg  (e.g. condition-0.svg for clear sky)
    //   moon-<phase>.svg  (e.g. wi-moon-alt-full.svg)
    // ─────────────────────────────────────────────────────────────────────────
    function panelItemIconInfo(tok) {
        var theme = Plasmoid.configuration.panelIconTheme || "wi-font";

        // ── Font icons (default) ──────────────────────────────────────────────
        if (theme === "wi-font") {
            var g = panelItemGlyph(tok);
            return {
                type: "wi",
                source: g,
                svgFallback: "",
                isMask: false
            };
        }

        // ── Custom icon theme - user picks each icon individually ────────────
        if (theme === "custom") {
            var customMap = {};
            var raw = Plasmoid.configuration.panelCustomIcons || "";
            if (raw.length > 0) {
                raw.split(";").forEach(function (pair) {
                    var kv = pair.split("=");
                    if (kv.length === 2 && kv[0].trim().length > 0)
                        customMap[kv[0].trim()] = kv[1].trim();
                });
            }
            var defaults = {
                condition: W.weatherCodeToIcon(weatherRoot.weatherCode, weatherRoot.isNightTime()),
                temperature: "thermometer",
                feelslike: "thermometer",
                humidity: "weather-showers",
                pressure: "weather-overcast",
                wind: "weather-windy",
                moonphase: "weather-clear-night",
                location: "mark-location",
                preciprate: "weather-showers",
                precipsum: "flood",
                uvindex: "weather-clear",
                airquality: "weather-many-clouds",
                pollen: "sandstorm",
                spaceweather: "stars",
                alerts: "weather-storm",
                snowcover: "weather-snow-scattered"
            };

            if (tok === "condition") {
                if (customMap["condition-custom"] === "1") {
                    var code2 = weatherRoot.weatherCode;
                    var night2 = weatherRoot.isNightTime();
                    var condKey = weatherRoot._resolveConditionKey(code2, night2);
                    var fallback2 = W.weatherCodeToIcon(code2, night2);
                    var condSaved2 = (condKey in customMap && customMap[condKey].length > 0) ? customMap[condKey] : fallback2;
                    return {
                        type: "kde",
                        source: condSaved2,
                        svgFallback: "",
                        isMask: false
                    };
                }
                return {
                    type: "kde",
                    source: W.weatherCodeToIcon(weatherRoot.weatherCode, weatherRoot.isNightTime()),
                    svgFallback: "",
                    isMask: false
                };
            }

            if (tok === "suntimes") {
                var mode2 = Plasmoid.configuration.panelSunTimesMode || "upcoming";
                var nowM2 = (new Date()).getHours() * 60 + (new Date()).getMinutes();
                var riseM2 = weatherRoot.parseSunTimeMins(weatherRoot.sunriseTimeText);
                var setM2 = weatherRoot.parseSunTimeMins(weatherRoot.sunsetTimeText);
                var useSet2 = (mode2 === "sunset") || (mode2 === "upcoming" && riseM2 >= 0 && nowM2 >= riseM2 && (setM2 < 0 || nowM2 < setM2));
                var sunKey2 = useSet2 ? "suntimes-sunset" : "suntimes-sunrise";
                var sunDef2 = useSet2 ? "weather-sunset" : "weather-sunrise";
                var sunSaved2 = (sunKey2 in customMap && customMap[sunKey2].length > 0) ? customMap[sunKey2] : sunDef2;
                return {
                    type: "kde",
                    source: sunSaved2,
                    svgFallback: "",
                    isMask: false
                };
            }

            if (tok === "moonphase" || tok === "moonphase-moonrise" || tok === "moonphase-moonset") {
                if (tok === "moonphase-moonrise") {
                    var mrSaved = (("moonrise" in customMap) && customMap["moonrise"].length > 0) ? customMap["moonrise"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: mrSaved,
                        svgFallback: "",
                        isMask: false
                    };
                }
                if (tok === "moonphase-moonset") {
                    var msSaved = (("moonset" in customMap) && customMap["moonset"].length > 0) ? customMap["moonset"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: msSaved,
                        svgFallback: "",
                        isMask: false
                    };
                }
                var mm2 = Plasmoid.configuration.panelMoonPhaseMode || "full";
                if (mm2 === "moonrise") {
                    var mrS2 = (("moonrise" in customMap) && customMap["moonrise"].length > 0) ? customMap["moonrise"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: mrS2,
                        svgFallback: "",
                        isMask: false
                    };
                }
                if (mm2 === "moonset") {
                    var msS2 = (("moonset" in customMap) && customMap["moonset"].length > 0) ? customMap["moonset"] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: msS2,
                        svgFallback: "",
                        isMask: false
                    };
                }
                if (mm2 === "upcoming-times") {
                    var utKey = _moonUpcoming() === "rise" ? "moonrise" : "moonset";
                    var utSaved = ((utKey in customMap) && customMap[utKey].length > 0) ? customMap[utKey] : "weather-clear-night";
                    return {
                        type: "kde",
                        source: utSaved,
                        svgFallback: "",
                        isMask: false
                    };
                }
                // Phase-showing modes: use bundled SVG moon phase icon
                var iconSzC = Plasmoid.configuration.panelIconSize || 22;
                var moonStemC = Moon.moonPhaseSvgStem(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
                return IconResolver.resolveMoonPhase(moonStemC, iconSzC, weatherRoot._iconsBaseDir, "flat-color");
            }

            var iconName = (tok in customMap && customMap[tok].length > 0) ? customMap[tok] : (tok in defaults ? defaults[tok] : "");
            return {
                type: "kde",
                source: iconName,
                svgFallback: "",
                isMask: false
            };
        }

        // ── KDE / SVG themes - unified via IconResolver ──────────────────────
        // KDE theme: KDE icon primary, symbolic SVG fallback.
        // SVG themes: SVG primary, KDE fallback.
        // KDE theme: KDE primary, symbolic SVG fallback (handled by IconResolver).
        var iconSz = Plasmoid.configuration.panelIconSize || 22;
        var svgTheme = (theme === "symbolic" && Plasmoid.configuration.panelSymbolicVariant === "light") ? "symbolic-light" : theme;

        // Dynamic items: condition, suntimes, moonphase
        if (tok === "condition")
            return IconResolver.resolveCondition(weatherRoot.weatherCode, weatherRoot.isNightTime(), iconSz, weatherRoot._iconsBaseDir, svgTheme);

        if (tok === "suntimes") {
            var sunTok = _resolveSuntimesTok();
            return IconResolver.resolve(sunTok, iconSz, weatherRoot._iconsBaseDir, svgTheme);
        }

        if (tok === "moonphase" || tok === "moonphase-moonrise" || tok === "moonphase-moonset") {
            if (tok === "moonphase-moonrise")
                return IconResolver.resolve("moonrise", iconSz, weatherRoot._iconsBaseDir, svgTheme);
            if (tok === "moonphase-moonset")
                return IconResolver.resolve("moonset", iconSz, weatherRoot._iconsBaseDir, svgTheme);
            var mm3 = Plasmoid.configuration.panelMoonPhaseMode || "full";
            if (mm3 === "moonrise")
                return IconResolver.resolve("moonrise", iconSz, weatherRoot._iconsBaseDir, svgTheme);
            if (mm3 === "moonset")
                return IconResolver.resolve("moonset", iconSz, weatherRoot._iconsBaseDir, svgTheme);
            if (mm3 === "upcoming-times")
                return IconResolver.resolve(_moonUpcoming() === "rise" ? "moonrise" : "moonset", iconSz, weatherRoot._iconsBaseDir, svgTheme);
            var moonStem = Moon.moonPhaseSvgStem(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
            return IconResolver.resolveMoonPhase(moonStem, iconSz, weatherRoot._iconsBaseDir, svgTheme);
        }

        // Meteocons wind item: directional compass icon (static for all other themes)
        if (tok === "wind")
            return IconResolver.resolveWindDirection(W.windDirectionCompassStem(weatherRoot.windDirection), iconSz, weatherRoot._iconsBaseDir, svgTheme);

        // Standard items: temperature, humidity, pressure, wind, location, etc.
        return IconResolver.resolve(tok, iconSz, weatherRoot._iconsBaseDir, svgTheme);
    }

    /** Determines whether to show sunrise or sunset for suntimes panel item */
    function _resolveSuntimesTok() {
        var mode = Plasmoid.configuration.panelSunTimesMode || "upcoming";
        if (mode === "sunset")
            return "suntimes-sunset";
        if (mode === "sunrise")
            return "suntimes-sunrise";
        if (mode === "both")
            return "suntimes-sunrise"; // CompactView handles both-mode split
        // "upcoming": pick based on current time
        var nowM = (new Date()).getHours() * 60 + (new Date()).getMinutes();
        var riseM = weatherRoot.parseSunTimeMins(weatherRoot.sunriseTimeText);
        var setM = weatherRoot.parseSunTimeMins(weatherRoot.sunsetTimeText);
        var useSet = (riseM >= 0 && nowM >= riseM && (setM < 0 || nowM < setM));
        return useSet ? "suntimes-sunset" : "suntimes-sunrise";
    }

    /** Returns "rise" or "set" depending on which moon event is next */
    function _moonUpcoming() {
        void (weatherRoot._nowTick);
        // Location-local "now", same as isNightTime() - was previously the
        // device's own getHours()/getMinutes(), which is wrong once the
        // configured location is in a different timezone than the device.
        var nowM = SunPath.nowMinsAt(weatherRoot.locationUtcOffsetMins);
        var riseM = weatherRoot.parseSunTimeMins(weatherRoot.moonriseTimeText);
        var setM = weatherRoot.parseSunTimeMins(weatherRoot.moonsetTimeText);
        if (riseM >= 0 && nowM < riseM)
            return "rise";
        if (setM >= 0 && nowM < setM)
            return "set";
        return "rise";
    }

    /** Returns the display text for a panel chip */
    function panelItemTextOnly(tok) {
        var mode = Plasmoid.configuration.panelSunTimesMode || "upcoming";
        if (tok === "location")
            return (weatherRoot._locName() || "").split(",")[0].trim();
        if (tok === "temperature")
            return weatherRoot.tempValue(weatherRoot.temperatureC);
        if (tok === "condition")
            return weatherRoot.weatherCodeToText(weatherRoot.weatherCode, weatherRoot.isNightTime());
        if (tok === "wind")
            return weatherRoot.windValue(weatherRoot.windKmh);
        if (tok === "feelslike")
            return weatherRoot.tempValue(weatherRoot.apparentC);
        if (tok === "humidity")
            return isNaN(weatherRoot.humidityPercent) ? "--" : Math.round(weatherRoot.humidityPercent) + "%";
        if (tok === "pressure")
            return weatherRoot.pressureValue(weatherRoot.pressureHpa);
        if (tok === "moonphase" || tok === "moonphase-moonrise" || tok === "moonphase-moonset") {
            if (tok === "moonphase-moonrise")
                return weatherRoot.formatTimeForDisplay(weatherRoot.moonriseTimeText);
            if (tok === "moonphase-moonset")
                return weatherRoot.formatTimeForDisplay(weatherRoot.moonsetTimeText);
            var mm = Plasmoid.configuration.panelMoonPhaseMode || "full";
            if (mm === "phase")
                return weatherRoot.moonPhaseLabel();
            if (mm === "moonrise")
                return weatherRoot.formatTimeForDisplay(weatherRoot.moonriseTimeText);
            if (mm === "moonset")
                return weatherRoot.formatTimeForDisplay(weatherRoot.moonsetTimeText);
            if (mm === "upcoming-times")
                return _moonUpcoming() === "rise" ? weatherRoot.formatTimeForDisplay(weatherRoot.moonriseTimeText) : weatherRoot.formatTimeForDisplay(weatherRoot.moonsetTimeText);
            // "full", "upcoming", "times" - main chip shows phase label; CompactView handles multi-chip
            return weatherRoot.moonPhaseLabel();
        }
        if (tok === "suntimes") {
            var nowMins = (new Date()).getHours() * 60 + (new Date()).getMinutes();
            var riseMins = weatherRoot.parseSunTimeMins(weatherRoot.sunriseTimeText);
            var setMins = weatherRoot.parseSunTimeMins(weatherRoot.sunsetTimeText);
            if (mode === "upcoming") {
                if (riseMins >= 0 && nowMins < riseMins)
                    return weatherRoot.formatTimeForDisplay(weatherRoot.sunriseTimeText);
                if (setMins >= 0 && nowMins < setMins)
                    return weatherRoot.formatTimeForDisplay(weatherRoot.sunsetTimeText);
                return weatherRoot.formatTimeForDisplay(weatherRoot.sunriseTimeText);
            }
            if (mode === "sunrise")
                return weatherRoot.formatTimeForDisplay(weatherRoot.sunriseTimeText);
            if (mode === "sunset")
                return weatherRoot.formatTimeForDisplay(weatherRoot.sunsetTimeText);
            return weatherRoot.formatTimeForDisplay(weatherRoot.sunriseTimeText) + " / " + weatherRoot.formatTimeForDisplay(weatherRoot.sunsetTimeText);
        }
        if (tok === "preciprate")
            return weatherRoot.precipValue(weatherRoot.precipMmh);
        if (tok === "precipsum")
            return weatherRoot.precipSumText(weatherRoot.precipSumMm);
        if (tok === "uvindex")
            return weatherRoot.uvIndexText(weatherRoot.uvIndex);
        if (tok === "airquality")
            return weatherRoot.airQualityText();
        if (tok === "pollen")
            return weatherRoot.pollenText();
        if (tok === "spaceweather")
            return weatherRoot.spaceWeatherText();
        if (tok === "alerts")
            return weatherRoot.alertsText();
        if (tok === "snowcover")
            return weatherRoot.snowDepthText(weatherRoot.snowDepthCm);
        if (tok === "datetime")
            return weatherRoot.formatDateTimeNow(false);
        return "";
    }
}
