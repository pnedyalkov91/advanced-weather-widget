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
import "../js/astronomy/moonphase.js" as Moon
import "../js/astronomy/suncalc.js" as SC
import "../js/astronomy/sunpath.js" as SunPath
import "../js/core/itemIcons.js" as ItemIcons
import "../js/core/configUtils.js" as ConfigUtils
import "../store"

QtObject {
    id: self
    required property var weatherRoot

    function parsePanelItemIcons() {
        return ConfigUtils.parseBoolMap(Cfg.of(Plasmoid.id).panelItemIcons || "");
    }

    /**
     * The icon of a panel item (js/core/itemIcons.js): { type, source, svgFallback, isMask }.
     * `tok` is an item id, or "suntimes-sunrise" / "-sunset", "moonphase-moonrise" / "-moonset".
     */
    function panelItemIconInfo(tok) {
        var cfg = Cfg.of(Plasmoid.id);
        // Sunrise / Sunset and the moon show one of two icons, by mode and time
        if (tok === "suntimes") {
            tok = _resolveSuntimesTok();
        } else if (tok === "moonphase") {
            var mode = cfg.panelMoonPhaseMode || "full";
            if (mode === "upcoming-times")
                mode = _moonUpcoming() === "rise" ? "moonrise" : "moonset";
            if (mode === "moonrise" || mode === "moonset")
                tok = "moonphase-" + mode;
        }

        var theme = cfg.panelIconTheme || "wi-font";
        if (theme === "symbolic" && cfg.panelSymbolicVariant === "light")
            theme = "symbolic-light";
        var ctx = {
            panel: true,
            theme: theme,
            size: cfg.panelIconSize || 22,
            iconsBase: weatherRoot._iconsBaseDir,
            custom: ConfigUtils.parseConfigMap(cfg.panelCustomIcons || ""),
            code: weatherRoot.weatherCode,
            night: weatherRoot.isNightTime(),
            windDirection: weatherRoot.windDirection
        };
        if (tok === "condition" && theme === "wi-font")
            ctx.conditionGlyph = weatherRoot._conditionGlyph(ctx.code, ctx.night);
        if (tok === "moonphase") {
            ctx.moonStem = Moon.moonPhaseSvgStem(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
            ctx.moonGlyph = weatherRoot.moonPhaseGlyph();
        }
        if (tok === "alerts" && theme === "wi-font") {
            var alert = weatherRoot.primaryAlert();
            if (alert)
                ctx.alertGlyph = weatherRoot.alertTypeGlyph(alert.awarenessType || 0);
        }
        return ItemIcons.resolve(tok, ctx);
    }

    /** Determines whether to show sunrise or sunset for suntimes panel item */
    function _resolveSuntimesTok() {
        var mode = Cfg.of(Plasmoid.id).panelSunTimesMode || "upcoming";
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
        var mode = Cfg.of(Plasmoid.id).panelSunTimesMode || "upcoming";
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
            var mm = Cfg.of(Plasmoid.id).panelMoonPhaseMode || "full";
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
