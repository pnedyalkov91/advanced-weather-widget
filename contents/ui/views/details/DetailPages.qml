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
 * DetailPages.qml - the extra pages of the Details cards (wind gusts, CAPE, cloud cover ...)
 *
 * `pages` = { cardId: [page, ...] }. The first page of every card is { key: "base" }: the card as it
 * always was. The values are the selected provider's own (weatherData.extra); a page it has no value for is
 * left out, so a card with nothing extra has no arrows. So is a page the user switched off (its key is the
 * part name, see view.partShown). Only vapour deficit and wet bulb can be worked out here, from temperature
 * and humidity.
 *
 * A page: { key, label, value, gauge, v, v2, zones, min, max, ticks, band, colour, sub, info }
 *   gauge  "scale" (js/gauges/scaleGauge.js, needs min/max/zones/ticks), "wind" (compass), or the id of
 *          one of the existing gauges (v and v2 in metric units, as that gauge takes them)
 *
 * It lives in QML (not JS) so the texts can be translated with i18n().
 */
import QtQuick
import "../../js/core/weather.js" as W
import "../../js/gauges/scaleGauge.js" as ScaleGauge
import "../../js/gauges/windGauge.js" as WindGauge

QtObject {
    id: self
    required property var view

    readonly property var pages: _build()

    function _n(v) {
        return typeof v === "number" && isFinite(v) && v !== W.NOT_SUPPORTED;
    }
    /** Keeps a number and its unit on the same line when a sub-line wraps. */
    function _nb(s) {
        return String(s).replace(/ /g, "\u00a0").replace(/\//g, "\u2060/\u2060");
    }
    function _pct(v) {
        return Math.round(v) + "%";
    }
    function _height(m) {
        return view.weatherRoot._isImperial() ? Math.round(m * 3.28084) + " " + i18n("ft") : Math.round(m) + " " + i18n("m");
    }
    function _duration(sec) {
        return view.durationText(Math.round(sec / 60));
    }
    function _ticks(values, label) {
        return values.map(function (v, i) {
            // numbers at both ends, plain marks between them
            return {
                v: v,
                label: (i === 0 || i === values.length - 1) ? (label ? label(v) : String(v)) : ""
            };
        });
    }
    /** A page on the generic dial. */
    function _scale(key, label, value, v, zones, ticks, bandText, sub, info) {
        var z = ScaleGauge.zoneAt(zones, v);
        return {
            key: key,
            label: label,
            value: value,
            gauge: "scale",
            v: v,
            v2: NaN,
            min: ticks[0].v,
            max: ticks[ticks.length - 1].v,
            zones: zones,
            ticks: ticks,
            band: bandText,
            colour: ScaleGauge.colour(z[1], view.isDark),
            sub: sub || "",
            info: info || ""
        };
    }
    /** A page drawn by one of the existing gauges. */
    function _gauge(key, label, value, gauge, v, v2, sub, info) {
        var gi = view.gaugeHelpers._gaugeInfo(gauge, v);
        return {
            key: key,
            label: label,
            value: value,
            gauge: gauge,
            v: v,
            v2: v2 === undefined ? NaN : v2,
            band: view.gaugeHelpers._gaugeBandText(gauge, gi.key),
            colour: gi.color,
            sub: sub || "",
            info: info || ""
        };
    }
    /** A page on the wind compass. */
    function _compass(key, label, value, kmh, sub, info) {
        var wi = WindGauge.info(kmh, view.isDark);
        return {
            key: key,
            label: label,
            value: value,
            gauge: "wind",
            v: kmh,
            v2: NaN,
            band: view.gaugeHelpers._windBandText(wi.key),
            colour: wi.color,
            sub: sub || "",
            info: info || ""
        };
    }
    /** Wet bulb temperature from temperature (°C) and humidity (%), Stull's formula (valid 5-99 %). */
    function _wetBulb(t, rh) {
        if (!_n(t) || !_n(rh) || rh < 5 || rh > 99 || t < -20 || t > 50)
            return NaN;
        return t * Math.atan(0.151977 * Math.sqrt(rh + 8.313659)) + Math.atan(t + rh) - Math.atan(rh - 1.676331) + 0.00391838 * Math.pow(rh, 1.5) * Math.atan(0.023101 * rh) - 4.686035;
    }

    /** Vapour pressure deficit (kPa) from temperature (°C) and humidity (%), Tetens' saturation pressure. */
    function _vapourDeficit(t, rh) {
        if (!_n(t) || !_n(rh) || rh < 0 || rh > 100)
            return NaN;
        return 0.6108 * Math.exp(17.27 * t / (t + 237.3)) * (1 - rh / 100);
    }

    function _build() {
        var w = view.weatherRoot;
        var out = {};
        if (!w)
            return out;
        var x = w.detailExtras || {};
        var n = _n;
        function card(id) {
            if (!out[id])
                out[id] = [
                    {
                        key: "base"
                    }
                ];
            return out[id];
        }

        // ── Best time outside: one page per activity ─────────────────────
        // (the first page, walking, is the card itself)
        if (view.detailIds.indexOf("outside") >= 0) {
            view.outlook.shownActivities.slice(1).forEach(function (a) {
                card("outside").push({
                    key: a,
                    label: view.outlook.activityLabel(a),
                    value: view.outlook.outsideTexts(a).short
                });
            });
        }

        // ── Recent days: against yesterday, then the chart of the past days ──
        if (view.detailIds.indexOf("yesterday") >= 0)
            card("yesterday").push({
                key: "past",
                label: i18n("Past Days"),
                value: view.outlook.trend.short
            });

        // ── Wind ─────────────────────────────────────────────────────────
        if (n(x.gustKmh))
            card("wind").push(_compass("gusts", i18n("Wind Gusts"), w.windValue(x.gustKmh), x.gustKmh, n(w.windKmh) ? i18n("Wind %1", _nb(w.windValue(w.windKmh))) : "", i18n("A gust is a short burst of wind, stronger than the average speed.")));
        if (n(x.gustMaxKmh))
            card("wind").push(_compass("max", i18n("Peak Gust Today"), w.windValue(x.gustMaxKmh), x.gustMaxKmh, n(x.windMaxKmh) ? i18n("Wind up to %1", _nb(w.windValue(x.windMaxKmh))) : "", ""));
        if (n(x.wind80Kmh)) {
            var higher = [];
            if (n(x.wind100Kmh))
                higher.push(i18n("100 m: %1", _nb(w.windValue(x.wind100Kmh))));
            if (n(x.wind120Kmh))
                higher.push(i18n("120 m: %1", _nb(w.windValue(x.wind120Kmh))));
            if (n(x.wind180Kmh))
                higher.push(i18n("180 m: %1", _nb(w.windValue(x.wind180Kmh))));
            card("wind").push(_compass("aloft", i18n("Wind at 80 m"), w.windValue(x.wind80Kmh), x.wind80Kmh, higher.join("\n"), i18n("Wind higher above the ground, about rooftop to turbine height.")));
        }

        // ── Feels like ───────────────────────────────────────────────────
        if (n(x.apparentMaxC) && n(x.apparentMinC))
            card("feelslike").push(_gauge("today", i18n("Feels Like Today"), w.tempValue(x.apparentMinC) + " … " + w.tempValue(x.apparentMaxC), "feelslike", x.apparentMaxC, NaN, x.restOfDay ? i18n("Rest of the day") : i18n("Lowest … highest"), ""));
        if (n(x.soil0C))
            card("feelslike").push(_gauge("ground", i18n("Ground Temp."), w.tempValue(x.soil0C), "feelslike", x.soil0C, w.temperatureC, n(x.soil6C) ? i18n("6 cm deep: %1", w.tempValue(x.soil6C)) : "", i18n("Temperature of the soil surface. Below freezing means ground frost.")));

        // ── Humidity ─────────────────────────────────────────────────────
        var vpd = n(x.vpdKpa) ? x.vpdKpa : _vapourDeficit(w.temperatureC, w.humidityPercent);
        if (n(vpd))
            card("humidity").push(_scale("vpd", i18n("Vapour Deficit"), vpd.toFixed(2) + " " + i18n("kPa"), vpd, [[0.4, "blue"], [1.6, "green"], [3, "orange"]], _ticks([0, 0.4, 1.6, 3]), vpd < 0.4 ? i18n("Low") : (vpd <= 1.6 ? i18n("Moderate") : i18n("High")), "", i18n("Vapour pressure deficit: how strongly the air draws water out of plants. Under 0.4 kPa they transpire little, over 1.6 kPa a lot.") + (n(x.vpdKpa) ? "" : "<br><br>" + i18n("Calculated from temperature and humidity."))));
        if (n(x.soilTopPct))
            card("humidity").push(_scale("soil", i18n("Soil Moisture"), _pct(x.soilTopPct), x.soilTopPct, [[10, "orange"], [20, "gold"], [35, "green"], [60, "blue"]], _ticks([0, 10, 20, 35, 60], function (v) {
                return v + "%";
            }), x.soilTopPct < 10 ? i18n("Very dry") : (x.soilTopPct < 20 ? i18n("Dry") : (x.soilTopPct < 35 ? i18n("Moist") : i18n("Wet"))), n(x.soilRootPct) ? i18n("3–9 cm deep: %1", _pct(x.soilRootPct)) : "", i18n("Share of water by volume in the top centimetre of soil.")));

        // ── Dew point ────────────────────────────────────────────────────
        var wet = _wetBulb(w.temperatureC, w.humidityPercent);
        if (n(wet))
            card("dewpoint").push(_gauge("wetbulb", i18n("Wet Bulb"), w.tempValue(wet), "feelslike", wet, w.temperatureC, n(w.temperatureC) ? i18n("Air %1", w.tempValue(w.temperatureC)) : "", i18n("The lowest temperature evaporation can cool to. Above about 31 °C sweating hardly cools the body.<br><br>Calculated from temperature and humidity.")));

        // ── Visibility: cloud cover ──────────────────────────────────────
        if (n(x.cloudPct)) {
            var layers = [];
            if (n(x.cloudLowPct))
                layers.push(_nb(i18n("Low %1", _pct(x.cloudLowPct))));
            if (n(x.cloudMidPct))
                layers.push(_nb(i18n("Mid %1", _pct(x.cloudMidPct))));
            if (n(x.cloudHighPct))
                layers.push(_nb(i18n("High %1", _pct(x.cloudHighPct))));
            card("visibility").push(_scale("cloud", i18n("Cloud Cover"), _pct(x.cloudPct), x.cloudPct, [[25, "gold"], [50, "teal"], [85, "blue"], [100, "grey"]], _ticks([0, 25, 50, 85, 100], function (v) {
                return v + "%";
            }), x.cloudPct < 25 ? i18n("Clear") : (x.cloudPct < 50 ? i18n("Partly cloudy") : (x.cloudPct < 85 ? i18n("Mostly cloudy") : i18n("Overcast"))), layers.join(" · "), ""));
        }

        // ── Precipitation: chance and storm energy ───────────────────────
        // (without a chance for right now, today's is shown)
        var now = n(x.precipProbPct);
        var prob = now ? x.precipProbPct : x.precipProbMaxPct;
        if (n(prob))
            card("preciprate").push(_scale("chance", i18n("Precip. Chance"), _pct(prob), prob, [[30, "teal"], [60, "blue"], [100, "violet"]], _ticks([0, 30, 60, 100], function (v) {
                return v + "%";
            }), prob < 30 ? i18n("Low") : (prob < 60 ? i18n("Moderate") : i18n("High")), !now ? i18n("Today") : (n(x.precipProbMaxPct) ? i18n("Today up to %1", _pct(x.precipProbMaxPct)) : ""), ""));
        if (n(x.capeJkg)) {
            var c = x.capeJkg;
            var storm = [];
            if (n(x.liftedIndex))
                storm.push(i18n("Lifted index %1", x.liftedIndex.toFixed(1)));
            if (n(x.cinJkg))
                storm.push(i18n("CIN %1 J/kg", Math.round(x.cinJkg)));
            card("preciprate").push(_scale("cape", i18n("CAPE"), Math.round(c) + " " + i18n("J/kg"), c, [[300, "green"], [1000, "gold"], [2500, "orange"], [4000, "red"]], _ticks([0, 300, 1000, 2500, 4000]), c < 300 ? i18n("Stable") : (c < 1000 ? i18n("Weak instability") : (c < 2500 ? i18n("Moderate instability") : i18n("Strong instability"))), storm.join("\n"), i18n("Convective available potential energy: the energy available to thunderstorms. It shows how strong a storm could become, not that one will form.<br>Lifted index below 0 also means unstable air. CIN is the energy holding storms back.")));
        }

        // ── Precipitation sum: kinds, duration, water balance ────────────
        if (n(x.rainTodayMm)) {
            var kinds = [];
            if (n(x.showersTodayMm))
                kinds.push(i18n("Showers %1", _nb(w.precipSumText(x.showersTodayMm))));
            if (n(x.snowTodayCm))
                kinds.push(i18n("Snow %1", _nb(w.snowDepthText(x.snowTodayCm))));
            card("precipsum").push(_gauge("rain", i18n("Rain Today"), w.precipSumText(x.rainTodayMm), "precipsum", x.rainTodayMm, NaN, kinds.join("\n"), ""));
        }
        if (n(x.precipHours))
            card("precipsum").push(_scale("hours", i18n("Wet Hours"), _duration(x.precipHours * 3600), x.precipHours, [[3, "teal"], [8, "blue"], [24, "violet"]], _ticks([0, 3, 8, 24]), x.precipHours === 0 ? i18n("None") : (x.precipHours < 3 ? i18n("Short") : (x.precipHours < 8 ? i18n("Long") : i18n("Most of the day"))), n(x.precipProbMaxPct) ? i18n("Chance up to %1", _pct(x.precipProbMaxPct)) : "", ""));
        if (n(x.et0Mm)) {
            var balance = n(w.precipSumMm) ? w.precipSumMm - x.et0Mm : NaN;
            card("precipsum").push(_scale("et0", i18n("Evapotranspiration"), w.precipSumText(x.et0Mm), x.et0Mm, [[2, "green"], [5, "gold"], [10, "orange"]], _ticks([0, 2, 5, 10], function (v) {
                return w.precipSumText(v);
            }), x.et0Mm < 2 ? i18n("Low") : (x.et0Mm < 5 ? i18n("Moderate") : i18n("High")), n(balance) ? i18n("Balance %1", (balance > 0 ? "+" : "") + w.precipSumText(balance)) : "", i18n("Water a watered lawn would lose today (FAO reference). The balance is today's precipitation minus this.")));
        }

        // ── UV: clear sky, solar radiation, sunshine ─────────────────────
        if (n(x.uvClearSky))
            card("uvindex").push(_gauge("clear", i18n("UV Without Clouds"), (Math.round(x.uvClearSky * 10) / 10).toString(), "uvindex", x.uvClearSky, x.uvClearSkyMax, n(x.uvClearSkyMax) ? i18n("Peak %1", (Math.round(x.uvClearSkyMax * 10) / 10).toString()) : "", i18n("The UV index if there were no clouds.")));
        if (n(x.radiationWm2))
            card("uvindex").push(_scale("solar", i18n("Solar Radiation"), Math.round(x.radiationWm2) + " " + i18n("W/m²"), x.radiationWm2, [[200, "blue"], [500, "teal"], [800, "gold"], [1100, "orange"]], _ticks([0, 200, 500, 800, 1100]), x.radiationWm2 < 1 ? i18n("None") : (x.radiationWm2 < 200 ? i18n("Weak") : (x.radiationWm2 < 500 ? i18n("Moderate") : i18n("Strong"))), n(x.radiationMJ) ? i18n("Today %1 MJ/m²", x.radiationMJ.toFixed(1)) : "", ""));
        if (n(x.sunshineSec) && n(x.daylightSec) && x.daylightSec > 0) {
            var share = Math.min(100, x.sunshineSec / x.daylightSec * 100);
            card("uvindex").push(_scale("sunshine", i18n("Sunshine Today"), _duration(x.sunshineSec), share, [[30, "grey"], [70, "gold"], [100, "orange"]], _ticks([0, 30, 70, 100], function (v) {
                return v + "%";
            }), i18n("%1 of daylight", _pct(share)), i18n("Daylight %1", _duration(x.daylightSec)), ""));
        }

        // ── Snow: new snow and freezing level ────────────────────────────
        if (n(x.snowTodayCm))
            card("snowcover").push(_gauge("snowfall", i18n("New Snow Today"), w.snowDepthText(x.snowTodayCm), "snowcover", x.snowTodayCm, NaN, "", ""));
        if (n(x.freezingLevelM))
            card("snowcover").push(_scale("freezing", i18n("Freezing Level"), _height(x.freezingLevelM), x.freezingLevelM, [[500, "violet"], [1500, "blue"], [3000, "teal"], [5000, "green"]], _ticks([0, 500, 1500, 3000, 5000], function (v) {
                return _height(v);
            }), x.freezingLevelM < 500 ? i18n("Very low") : (x.freezingLevelM < 1500 ? i18n("Low") : (x.freezingLevelM < 3000 ? i18n("Moderate") : i18n("High"))), "", i18n("Height above sea level where the air is 0 °C.")));

        // the pages the user switched off (the activities are filtered above)
        Object.keys(out).forEach(function (id) {
            out[id] = out[id].filter(function (p, i) {
                return i === 0 || id === "outside" || view.partShown(id, p.key);
            });
            if (out[id].length < 2)
                delete out[id];
        });
        return out;
    }
}
