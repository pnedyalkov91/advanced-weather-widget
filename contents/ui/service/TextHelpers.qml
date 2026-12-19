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
 * TextHelpers.qml - the display texts of the values: UV, air quality, pollen, space weather, snow depth, alerts, Kp forecast
 *
 * Was part of main.qml; moved here unchanged except for the scope it used to inherit:
 *   weatherRoot   main.qml's root (was bare: pollenData, weatherAlerts, spaceWeather, airQualityDisplays(), _isImperial(), ...)
 *
 * main.qml owns one instance (`textHelpers`) and keeps every function as a one-line forwarder, because the views,
 * the panel and the notifications call them on the root.
 */
import QtQuick
import "../js/core/weather.js" as W

Item {
    id: self
    required property var weatherRoot

    /** {kp, gScale} for the given dateStr from the ~3-day NOAA Kp forecast, or null. */
    function kpForecastForDate(dateStr) {
        var m = weatherRoot.spaceWeatherDailyForecast || {};
        return m[dateStr] || null;
    }

    /** {kp, gScale} for the 3-hour NOAA Kp forecast period covering the given
     *  local dateStr + "HH:MM" sample, or null when outside the forecast range. */
    function kpForecastForHour(dateStr, hhmm) {
        var arr = weatherRoot.spaceWeatherForecastPeriods || [];
        var t = _hourSampleEpoch(dateStr, hhmm);
        if (isNaN(t))
            return null;
        for (var i = arr.length - 1; i >= 0; i--) {
            var p = arr[i];
            if (p.startMs <= t)
                return (t < p.startMs + 3 * 3600000) ? p : null;
        }
        return null;
    }

    function uvIndexText(uv) {
        if (W.isNotSupported(uv))
            return i18n("N/A");
        if (isNaN(uv))
            return "--";
        var v = Math.round(uv * 10) / 10;
        if (v <= 2)
            return v + " (" + i18n("Low") + ")";
        if (v <= 5)
            return v + " (" + i18n("Moderate") + ")";
        if (v <= 7)
            return v + " (" + i18n("High") + ")";
        if (v <= 10)
            return v + " (" + i18n("Very High") + ")";
        return v + " (" + i18n("Extreme") + ")";
    }

    function airQualityText() {
        var displays = weatherRoot.airQualityDisplays();
        var parts = [];
        for (var i = 0; i < displays.length; i++) {
            var d = displays[i];
            if (isNaN(d.value))
                continue;
            var bandText = d.band ? (d.band.emoji + " " + i18n(d.band.label) + " \u00B7 ") : "";
            parts.push(bandText + i18n(d.standardLabel) + ": " + Math.round(d.value));
        }
        return parts.length > 0 ? parts.join("   |   ") : "--";
    }

    /**
     * Returns the dominant pollen display text for the panel / tooltip chip.
     * Format: "<PollenName>: <Label> (<value>)"
     */
    function pollenText() {
        if (!weatherRoot.pollenData || weatherRoot.pollenData.length === 0)
            return "--";
        var best = null;
        for (var i = 0; i < weatherRoot.pollenData.length; i++) {
            var p = weatherRoot.pollenData[i];
            if (isNaN(p.value) || p.value === null)
                continue;
            if (!best || p.value > best.value)
                best = p;
        }
        if (!best)
            return "--";
        var label = "";
        if (best.value < 2.5)
            label = i18n("Low");
        else if (best.value < 4.9)
            label = i18n("Moderate");
        else if (best.value < 7.3)
            label = i18n("High");
        else
            label = i18n("Very High");
        var name = "";
        switch (best.key) {
        case "alder":
            name = i18n("Alder");
            break;
        case "birch":
            name = i18n("Birch");
            break;
        case "grass":
            name = i18n("Grass");
            break;
        case "mugwort":
            name = i18n("Mugwort");
            break;
        case "olive":
            name = i18n("Olive");
            break;
        case "ragweed":
            name = i18n("Ragweed");
            break;
        default:
            name = best.key;
        }
        return name + ": " + label + " (" + best.value.toFixed(1) + ")";
    }

    /**
     * Returns the space weather display text for the panel / tooltip chip.
     * Collapsed: "Kp 3.3" - or "Kp 5.0 · G1" when storm active.
     */
    function spaceWeatherText() {
        var sw = weatherRoot.spaceWeather;
        if (!sw || isNaN(sw.kp))
            return "--";
        return "Kp " + sw.kp.toFixed(1) + " · " + (sw.gScale || "G0");
    }

    function snowDepthText(cm) {
        if (W.isNotSupported(cm))
            return i18n("N/A");
        if (isNaN(cm))
            return "--";
        if (weatherRoot._isImperial())
            return (cm / 2.54).toFixed(1) + " " + i18n("in");
        return cm.toFixed(1) + " " + i18n("cm");
    }

    /** Returns a numeric priority for an alert color - higher = more severe. */
    function alertColorPriority(color) {
        var c = (color || "").toLowerCase();
        if (c === "red")
            return 3;
        if (c === "orange")
            return 2;
        if (c === "yellow")
            return 1;
        return 0;
    }

    /**
     * Returns the single highest-priority currently-active alert,
     * or the first alert if none are active yet.
     */
    function primaryAlert() {
        if (!weatherRoot.weatherAlerts || weatherRoot.weatherAlerts.length === 0)
            return null;
        var now = new Date();
        var best = null;
        for (var i = 0; i < weatherRoot.weatherAlerts.length; i++) {
            var a = weatherRoot.weatherAlerts[i];
            var onset = a.onset ? new Date(a.onset) : null;
            var expires = a.expires ? new Date(a.expires) : null;
            var active = (!onset || onset <= now) && (!expires || expires >= now);
            if (!active)
                continue;
            if (!best || alertColorPriority(a.color) > alertColorPriority(best.color))
                best = a;
        }
        return best || weatherRoot.weatherAlerts[0];
    }

    function alertsText() {
        if (!weatherRoot.weatherAlerts || weatherRoot.weatherAlerts.length === 0)
            return i18n("None");
        var p = primaryAlert();
        return p ? (p.displayName || p.headline || i18n("1 Alert")) : i18n("None");
    }

    function alertTypeGlyph(typeNum) {
        switch (typeNum) {
        case 1:
            return "\uF050"; // wind
        case 2:
            return "\uF076"; // snow/ice
        case 3:
            return "\uF01E"; // thunderstorm
        case 4:
            return "\uF014"; // fog
        case 5:
            return "\uF072"; // high temperature
        case 6:
            return "\uF076"; // low temperature
        case 7:
            return "\uF0CD"; // coastal event
        case 8:
            return "\uF0C7"; // forest fire
        case 9:
            return "\uF076"; // avalanche
        case 10:
            return "\uF019"; // rain
        case 11:
            return "\uF04E"; // flooding
        case 12:
            return "\uF019"; // rain-flood
        // "Others" (see providers/alerts/alertTypes.js)
        case 101:
            return "\uF056"; // tornado
        case 102:
            return "\uF073"; // tropical cyclone
        case 103:
            return "\uF0C5"; // tsunami
        case 104:
            return "\uF0C6"; // earthquake
        case 105:
            return "\uF0C8"; // volcano
        case 106:
            return "\uF082"; // dust / sandstorm
        case 107:
            return "\uF015"; // hail
        case 108:
            return "\uF062"; // air quality / smoke
        case 109:
            return "\uF0CC"; // marine / gale
        default:
            return "\uF0CE"; // generic warning
        }
    }


    function _hourSampleEpoch(dateStr, hhmm) {
        if (!dateStr || !hhmm || hhmm.length < 4)
            return NaN;
        return new Date(dateStr + "T" + hhmm + ":00").getTime();
    }
}
