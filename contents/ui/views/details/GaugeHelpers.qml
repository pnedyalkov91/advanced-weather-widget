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
 * GaugeHelpers.qml - what the Details gauge cards and the wind / pressure cards show, as plain functions
 *
 * Was part of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view   the DetailsView (was `root`, and the bare weatherRoot / isDark of its scope)
 *
 * DetailsView owns one instance (`gaugeHelpers`); GaugeCard, WindCard and PressureCard call it as `view.gaugeHelpers.X`.
 */
import QtQuick
import "../../js/core/weather.js" as W
import "../../js/gauges/feelsLikeGauge.js" as FeelsLikeGauge
import "../../js/gauges/humidityGauge.js" as HumidityGauge
import "../../js/gauges/dewPointGauge.js" as DewPointGauge
import "../../js/gauges/visibilityGauge.js" as VisibilityGauge
import "../../js/gauges/precipGauge.js" as PrecipGauge
import "../../js/gauges/precipSumGauge.js" as PrecipSumGauge
import "../../js/gauges/uvGauge.js" as UvGauge
import "../../js/gauges/snowGauge.js" as SnowGauge

Item {
    id: self
    required property var view

    /** Metric the gauge shows (metric units; the JS converts for display). */
    function _gaugeValue(id) {
        var w = view.weatherRoot;
        if (!w)
            return NaN;
        switch (id) {
        case "feelslike":
            return w.apparentC;
        case "humidity":
            return w.humidityPercent;
        case "dewpoint":
            return w.dewPointC;
        case "visibility":
            return w.visibilityKm;
        case "preciprate":
            return w.precipMmh;
        case "precipsum":
            return w.precipSumMm;
        case "uvindex":
            return w.uvIndex;
        case "snowcover":
            return w.snowDepthCm;
        }
        return NaN;
    }
    /** Secondary metric: air temperature (feels like / dew point), today's peak (UV). */
    function _gaugeValue2(id) {
        var w = view.weatherRoot;
        if (!w)
            return NaN;
        switch (id) {
        case "feelslike":
        case "dewpoint":
            return w.temperatureC;
        case "uvindex":
            {
                var d = w.dailyData;
                // isNaN(null) is false, so null must be rejected explicitly
                if (d && d.length > 0 && d[0].uvMax !== undefined && d[0].uvMax !== null && !isNaN(d[0].uvMax))
                    return d[0].uvMax;
                return NaN;
            }
        }
        return NaN;
    }
    /** {key, color} of the band the value falls in. */
    function _gaugeInfo(id, v) {
        switch (id) {
        case "feelslike":
            return FeelsLikeGauge.info(v, view.isDark);
        case "humidity":
            return HumidityGauge.info(v, view.isDark);
        case "dewpoint":
            return DewPointGauge.info(v, view.isDark);
        case "visibility":
            return VisibilityGauge.info(v, view.isDark);
        case "preciprate":
            return PrecipGauge.info(v, view.isDark);
        case "precipsum":
            return PrecipSumGauge.info(v, view.isDark);
        case "uvindex":
            return UvGauge.info(v, view.isDark);
        case "snowcover":
            return SnowGauge.info(v, view.isDark);
        }
        return {
            key: "",
            color: view.accentFor(id)
        };
    }
    function _gaugeDraw(id, ctx, w, h, p) {
        switch (id) {
        case "feelslike":
            FeelsLikeGauge.draw(ctx, w, h, p);
            break;
        case "humidity":
            HumidityGauge.draw(ctx, w, h, p);
            break;
        case "dewpoint":
            DewPointGauge.draw(ctx, w, h, p);
            break;
        case "visibility":
            VisibilityGauge.draw(ctx, w, h, p);
            break;
        case "preciprate":
            PrecipGauge.draw(ctx, w, h, p);
            break;
        case "precipsum":
            PrecipSumGauge.draw(ctx, w, h, p);
            break;
        case "uvindex":
            UvGauge.draw(ctx, w, h, p);
            break;
        case "snowcover":
            SnowGauge.draw(ctx, w, h, p);
            break;
        }
    }
    /** Band key -> translated label. Literal i18n() calls so xgettext finds them. */
    function _gaugeBandText(id, key) {
        if (!key)
            return "";
        switch (key) {
        case "dry":
            return i18n("Dry");
        case "comfortable":
            return i18n("Comfortable");
        case "humid":
            return i18n("Humid");
        case "veryhumid":
            return i18n("Very humid");
        case "oppressive":
            return i18n("Oppressive");
        case "fog":
            return i18n("Fog");
        case "poor":
            return i18n("Poor");
        case "moderate":
            return i18n("Moderate");
        case "good":
            return i18n("Good");
        case "excellent":
            return i18n("Excellent");
        case "none":
            return id === "snowcover" ? i18n("No snow") : i18n("None");
        case "light":
            return i18n("Light");
        case "heavy":
            return i18n("Heavy");
        case "extreme":
            return i18n("Extreme");
        case "low":
            return i18n("Low");
        case "high":
            return i18n("High");
        case "veryhigh":
            return i18n("Very high");
        case "deep":
            return i18n("Deep");
        case "verydeep":
            return i18n("Very deep");
        case "freezing":
            return i18n("Freezing");
        case "cold":
            return i18n("Cold");
        case "cool":
            return i18n("Cool");
        case "warm":
            return i18n("Warm");
        case "hot":
            return i18n("Hot");
        case "extremeheat":
            return i18n("Extreme heat");
        }
        return "";
    }
    /** Beaufort band key (windGauge.js) -> translated label. */
    function _windBandText(key) {
        switch (key) {
        case "calm":
            return i18n("Calm");
        case "lightair":
            return i18n("Light air");
        case "lightbreeze":
            return i18n("Light breeze");
        case "gentlebreeze":
            return i18n("Gentle breeze");
        case "moderatebreeze":
            return i18n("Moderate breeze");
        case "freshbreeze":
            return i18n("Fresh breeze");
        case "strongbreeze":
            return i18n("Strong breeze");
        case "neargale":
            return i18n("Near gale");
        case "gale":
            return i18n("Gale");
        case "stronggale":
            return i18n("Strong gale");
        case "storm":
            return i18n("Storm");
        case "violentstorm":
            return i18n("Violent storm");
        case "hurricane":
            return i18n("Hurricane");
        }
        return "";
    }
    /**
     * Pressure change over the last 3 hours, from the readings main.qml collects
     * (weatherRoot.pressureSamples = [[ms, hPa], ...]). The sample about 3 h before the
     * newest one is compared with it (at least 1 h apart, the change is scaled to 3 h).
     * -> { ok: false } while there is not enough history, else { ok, d3 (hPa / 3 h) }
     */
    function _pressureTendency() {
        var s = view.weatherRoot ? view.weatherRoot.pressureSamples : null;
        if (!s || s.length < 2)
            return {
                ok: false
            };
        var latest = s[s.length - 1];
        var target = latest[0] - 3 * 3600000;
        var best = null, bestDist = 1e18;
        for (var i = 0; i < s.length - 1; i++) {
            if (latest[0] - s[i][0] < 3600000)
                continue;
            var dist = Math.abs(s[i][0] - target);
            if (dist < bestDist) {
                best = s[i];
                bestDist = dist;
            }
        }
        if (!best)
            return {
                ok: false
            };
        return {
            ok: true,
            d3: (latest[1] - best[1]) * 10800000 / (latest[0] - best[0])
        };
    }
    /** "+1.2 hPa / 3 h" in the display unit. */
    function _pressureDeltaText(d3, unit) {
        var ratio = parseFloat(String(W.formatPressureValue(1000, unit)).replace(",", ".")) / 1000;
        if (!isFinite(ratio) || ratio <= 0 || ratio > 1.5)
            ratio = 1;
        var v = d3 * ratio;
        return i18n("%1 %2 / 3 h", (v > 0 ? "+" : "") + v.toFixed(ratio < 0.5 ? 2 : 1), i18n(W.pressureUnitLabel(unit)));
    }
    /** Tendency key (barometerGauge.js) -> translated label. */
    function _tendencyText(key) {
        switch (key) {
        case "steady":
            return i18n("Steady");
        case "rising_slowly":
            return i18n("Rising slowly");
        case "rising":
            return i18n("Rising");
        case "rising_quickly":
            return i18n("Rising quickly");
        case "rising_rapidly":
            return i18n("Rising very rapidly");
        case "falling_slowly":
            return i18n("Falling slowly");
        case "falling":
            return i18n("Falling");
        case "falling_quickly":
            return i18n("Falling quickly");
        case "falling_rapidly":
            return i18n("Falling very rapidly");
        }
        return "";
    }
    /** Pressure band key (barometerGauge.js) -> translated label. */
    function _pressureBandText(key) {
        switch (key) {
        case "low":
            return i18n("Low");
        case "high":
            return i18n("High");
        case "normal":
            return i18n("Normal");
        }
        return "";
    }
    /** Optional small line under the band label. */
    function _gaugeSubText(id) {
        var w = view.weatherRoot;
        if (!w)
            return "";
        if (!view.partShown(id, id === "uvindex" ? "peak" : "air"))
            return "";
        if (id === "feelslike" || id === "dewpoint")
            return isNaN(w.temperatureC) ? "" : i18n("Air %1", w.tempValue(w.temperatureC));
        if (id === "uvindex") {
            var pk = _gaugeValue2("uvindex");
            return isNaN(pk) ? "" : i18n("Peak %1", (Math.round(pk * 10) / 10).toString());
        }
        return "";
    }
}
