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
 * DetailModel.qml - what the day page and the hour page show: every value the forecast has for a day / an
 * hour, sorted into sections of tiles. A value the provider does not give is left out, so the pages show
 * everything the chosen provider (plus the air quality / pollen service) supports and nothing empty.
 *
 *   daySections(day, hours)      day: weatherRoot.dailyData[i], hours: the day's hourly entries
 *   hourSections(hour, day)      hour: one hourly entry,        day: the daily entry of its day
 *
 * Both return { sections: [{ title, tiles: [{ icon, glyph, label, value, sub }], note }], alerts: [...] }.
 * It lives in QML (not JS) so the texts can be translated with i18n(). The page asks EnvForecast to load
 * the air quality / pollen of its day (env.load) - a binding must not start requests itself.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../../js/core/weather.js" as W
import "../../js/astronomy/suncalc.js" as SC
import "../../js/environment/airQuality.js" as AQI
import "../../js/environment/pollen.js" as Pollen
import "../../store"

Item {
    id: model
    required property var fview
    readonly property var wr: fview.weatherRoot
    readonly property var env: fview.envForecast
    visible: false

    // ── small helpers ────────────────────────────────────────────────────
    function _n(v) {
        return typeof v === "number" && isFinite(v) && v !== W.NOT_SUPPORTED;
    }
    function _tile(icon, label, value, sub, glyph) {
        return {
            icon: icon || "",
            glyph: glyph || "",
            label: label,
            value: value,
            sub: sub || ""
        };
    }
    function _vals(hours, key) {
        var out = [];
        for (var i = 0; i < hours.length; ++i)
            if (_n(hours[i][key]))
                out.push(hours[i][key]);
        return out;
    }
    function _mean(arr) {
        if (arr.length === 0)
            return NaN;
        var s = 0;
        for (var i = 0; i < arr.length; ++i)
            s += arr[i];
        return s / arr.length;
    }
    function _max(arr) {
        return arr.length ? Math.max.apply(null, arr) : NaN;
    }
    function _min(arr) {
        return arr.length ? Math.min.apply(null, arr) : NaN;
    }
    function _pct(v) {
        return Math.round(v) + "%";
    }
    function _pressureText(hpa) {
        var unit = wr._pressureUnit();
        return W.formatPressureValue(hpa, unit) + " " + i18n(W.pressureUnitLabel(unit));
    }
    function _durationText(sec) {
        var m = Math.round(sec / 60);
        return i18n("%1 h %2 min", Math.floor(m / 60), m % 60);
    }
    function _lengthText(m) {
        return wr._isImperial() ? Math.round(m * 3.28084) + " " + i18n("ft") : Math.round(m) + " " + i18n("m");
    }
    function _windSub(deg) {
        return _n(deg) ? fview.compassText(deg) + " · " + Math.round(deg) + "°" : "";
    }
    function _hhmm(t) {
        return t && t !== "--" ? wr.formatTimeForDisplay(t) : "";
    }
    /** a moment inside the forecast day (local noon of the location) for the moon calculations */
    function _noon(dateStr) {
        var p = String(dateStr || "").split("-");
        if (p.length < 3)
            return new Date();
        return new Date(Date.UTC(parseInt(p[0], 10), parseInt(p[1], 10) - 1, parseInt(p[2], 10), 12) - wr.locationUtcOffsetMins * 60000);
    }
    function _dayStartMs(dateStr) {
        var p = String(dateStr || "").split("-");
        if (p.length < 3)
            return NaN;
        return Date.UTC(parseInt(p[0], 10), parseInt(p[1], 10) - 1, parseInt(p[2], 10)) - wr.locationUtcOffsetMins * 60000;
    }

    // ── sections that day and hour share ─────────────────────────────────
    function _sunMoon(dateStr, rise, set_, daylightSec, sunshineSec, when) {
        var out = [];
        if (_hhmm(rise) !== "")
            out.push(_tile("sunrise", i18n("Sunrise"), _hhmm(rise)));
        if (_hhmm(set_) !== "")
            out.push(_tile("sunset", i18n("Sunset"), _hhmm(set_)));
        var len = _n(daylightSec) ? _durationText(daylightSec) : fview.daylightText(rise, set_);
        if (len !== "")
            out.push(_tile("suntimes", i18n("Daylight"), len));
        if (_n(sunshineSec))
            out.push(_tile("", i18n("Sunshine"), _durationText(sunshineSec), "", "\uF00D"));
        var moon = _noon(dateStr);
        out.push(_tile("", i18n("Moon phase"), wr.moonPhaseLabel(moon), Math.round(SC.getMoonIllumination(when || moon).fraction * 100) + "% " + i18n("illuminated"), wr.moonPhaseGlyph(moon)));
        var lat = Cfg.of(Plasmoid.id).latitude, lon = Cfg.of(Plasmoid.id).longitude;
        if (isFinite(lat) && isFinite(lon) && !(lat === 0 && lon === 0)) {
            var mt = SC.getMoonTimes(moon, lat, lon, wr.locationUtcOffsetMins);
            if (_hhmm(mt.rise) !== "")
                out.push(_tile("moonrise", i18n("Moonrise"), _hhmm(mt.rise)));
            if (_hhmm(mt.set) !== "")
                out.push(_tile("moonset", i18n("Moonset"), _hhmm(mt.set)));
        }
        return out;
    }

    /** the air quality and the pollen: `v` = the values of the hour / the peaks of the day (null: not here) */
    function _airTiles(v) {
        var out = [];
        if (!v)
            return out;
        var disp = AQI.standardDisplay(wr.airQualityStandard(), v.europeanAqi, v.usAqi, v.aqhi);
        if (_n(disp.value))
            out.push(_tile("airquality", i18n("Air quality"), (disp.band ? disp.band.emoji + " " : "") + Math.round(disp.value), (disp.band ? i18n(disp.band.label) + " · " : "") + i18n(disp.standardLabel)));
        var gases = [["pm2_5", i18n("PM2.5")], ["pm10", i18n("PM10")], ["o3", i18n("Ozone")], ["no2", i18n("Nitrogen dioxide")], ["so2", i18n("Sulphur dioxide")], ["co", i18n("Carbon monoxide")]];
        for (var i = 0; i < gases.length; ++i) {
            var x = v[gases[i][0]];
            if (_n(x))
                out.push(_tile("airquality", gases[i][1], x.toFixed(gases[i][0] === "co" ? 2 : 1) + " " + i18n(AQI.unitFor(gases[i][0]))));
        }
        return out;
    }
    function _pollenTiles(v, levelOnly) {
        var out = [];
        if (!v)
            return out;
        for (var i = 0; i < Pollen.KEYS.length; ++i) {
            var x = v[Pollen.KEYS[i]];
            if (!_n(x))
                continue;
            var name = i18n(Pollen.nameFor(Pollen.KEYS[i]));
            if (levelOnly)
                out.push(_tile("pollen", name, i18n(Pollen.labelForValue(x))));
            else
                out.push(_tile("pollen", name, Math.round(x * 10) / 10 + " " + i18n("grains/m³"), i18n(Pollen.labelForValue(Pollen.indexFor(Pollen.KEYS[i], x)))));
        }
        return out;
    }
    function _noteSection(title, note) {
        return {
            title: title,
            tiles: [],
            note: note
        };
    }
    function _envSections(dateStr, v, peak) {
        var out = [];
        var e = env ? env.entry(dateStr) : null;
        var air = _airTiles(v);
        var pollen = _pollenTiles(v, !!(e && e.levelPollen));
        if (e && e.state === "loading") {
            out.push(_noteSection(i18n("Air quality and pollen"), i18n("Loading air quality and pollen…")));
            return out;
        }
        // why a part is missing (providers other than Open-Meteo)
        var airNote = (e && air.length === 0) ? wr.environmentNote("air", e.air) : "";
        var pollenNote = (e && pollen.length === 0) ? wr.environmentNote("pollen", e.pollen) : "";
        if (e && e.state === "failed" && !airNote && air.length === 0) {
            out.push(_noteSection(i18n("Air quality and pollen"), i18n("Air quality and pollen could not be loaded.")));
            return out;
        }
        if (air.length > 0)
            out.push({
                title: peak ? i18n("Air quality (daily peak)") : i18n("Air quality"),
                tiles: air,
                note: ""
            });
        else if (airNote)
            out.push(_noteSection(i18n("Air quality"), airNote));
        if (pollen.length > 0)
            out.push({
                title: peak ? i18n("Pollen (daily peak)") : i18n("Pollen"),
                tiles: pollen,
                note: ""
            });
        else if (pollenNote)
            out.push(_noteSection(i18n("Pollen"), pollenNote));
        return out;
    }
    function _spaceTile(ke) {
        return ke && isFinite(ke.kp) ? [_tile("spaceweather", i18n("Geomagnetic activity"), "Kp " + ke.kp.toFixed(1), ke.gScale || "G0")] : [];
    }

    /** the alerts that are in force at some moment of [fromMs, toMs) */
    function _alerts(fromMs, toMs) {
        var out = [];
        var all = wr && wr.weatherAlerts ? wr.weatherAlerts : [];
        for (var i = 0; i < all.length; ++i) {
            var a = all[i];
            var on = a.onset ? new Date(a.onset).getTime() : NaN;
            var ex = a.expires ? new Date(a.expires).getTime() : NaN;
            if (isFinite(fromMs) && ((isFinite(on) && on >= toMs) || (isFinite(ex) && ex <= fromMs)))
                continue;
            var when = "";
            if (isFinite(on) && isFinite(ex))
                when = Qt.locale().toString(new Date(on), Locale.ShortFormat) + " – " + Qt.locale().toString(new Date(ex), Locale.ShortFormat);
            else if (isFinite(ex))
                when = i18n("Until %1", Qt.locale().toString(new Date(ex), Locale.ShortFormat));
            out.push({
                title: a.displayName || a.headline || i18n("Weather alert"),
                when: when,
                description: a.description || "",
                color: a.color || "yellow"
            });
        }
        return out;
    }

    // ── the day ──────────────────────────────────────────────────────────
    function daySections(d, hours) {
        var res = {
            sections: [],
            alerts: []
        };
        if (!d || !wr)
            return res;
        hours = hours || [];
        var n = _n;
        var dateStr = d.dateStr || "";
        void (env && env.version);

        // weather
        var wx = [];
        var feelMax = n(d.apparentMaxC) ? d.apparentMaxC : _max(_vals(hours, "apparentC"));
        var feelMin = n(d.apparentMinC) ? d.apparentMinC : _min(_vals(hours, "apparentC"));
        if (n(feelMax) && n(feelMin))
            wx.push(_tile("feelslike", i18n("Feels like"), wr.tempValue(feelMin) + " / " + wr.tempValue(feelMax), i18n("Lowest / highest")));
        var hum = _vals(hours, "humidity");
        if (hum.length > 0)
            wx.push(_tile("humidity", i18n("Humidity"), _pct(_mean(hum)), i18n("Average") + " · " + _pct(_min(hum)) + " – " + _pct(_max(hum))));
        var dews = _vals(hours, "dewPointC");
        if (dews.length === 0)
            for (var i = 0; i < hours.length; ++i) {
                var dp = W.dewPoint(hours[i].tempC, hours[i].humidity);
                if (n(dp))
                    dews.push(dp);
            }
        if (dews.length > 0)
            wx.push(_tile("dewpoint", i18n("Dew point"), wr.tempValue(_mean(dews)), i18n("Average")));
        var cloud = _vals(hours, "cloudPct");
        if (cloud.length > 0)
            wx.push(_tile("", i18n("Cloud cover"), _pct(_mean(cloud)), i18n("Average"), "\uF041"));
        if (n(d.visibilityKm))
            wx.push(_tile("visibility", i18n("Visibility"), wr.visibilityValue(d.visibilityKm)));
        var sea = n(d.pressureHpa) ? d.pressureHpa : _mean(_vals(hours, "pressureHpa"));
        if (n(sea)) {
            wx.push(_tile("pressure", i18n("Pressure (sea level)"), _pressureText(sea)));
            var st = _mean(_vals(hours, "pressureStationHpa"));
            if (!n(st) && n(wr.pressureStationRatio))
                st = sea * wr.pressureStationRatio;
            if (n(st))
                wx.push(_tile("pressure", i18n("Pressure (station)"), _pressureText(st)));
        }
        if (n(d.uvMax))
            wx.push(_tile("uvindex", i18n("UV index"), wr.uvIndexText(d.uvMax), i18n("Highest of the day")));
        var cape = _max(_vals(hours, "capeJkg"));
        if (n(cape))
            wx.push(_tile("", i18n("CAPE (storm energy)"), Math.round(cape) + " J/kg", i18n("Highest of the day"), "\uF016"));
        if (n(d.et0Mm))
            wx.push(_tile("", i18n("Evapotranspiration"), wr.precipSumText(d.et0Mm), "", "\uF078"));
        if (wx.length > 0)
            res.sections.push({
                title: i18n("Weather"),
                tiles: wx,
                note: ""
            });

        // wind
        var wind = [];
        if (n(d.windKmh))
            wind.push(_tile("wind", i18n("Wind"), wr.windValue(d.windKmh), _windSub(d.windDir), n(d.windDir) ? W.windDirectionGlyph(d.windDir) : ""));
        var gust = n(d.gustKmh) ? d.gustKmh : _max(_vals(hours, "gustKmh"));
        if (n(gust))
            wind.push(_tile("", i18n("Wind gusts"), wr.windValue(gust), i18n("Highest of the day"), "\uF050"));
        if (wind.length > 0)
            res.sections.push({
                title: i18n("Wind"),
                tiles: wind,
                note: ""
            });

        // precipitation and snow
        var pr = [];
        if (n(d.precipMm))
            pr.push(_tile("precipsum", i18n("Precipitation sum"), wr.precipSumText(d.precipMm)));
        if (n(d.precipProb))
            pr.push(_tile("umbrella", i18n("Chance of precipitation"), _pct(d.precipProb)));
        if (n(d.rainMm))
            pr.push(_tile("", i18n("Rain"), wr.precipSumText(d.rainMm), "", "\uF078"));
        if (n(d.showersMm))
            pr.push(_tile("", i18n("Showers"), wr.precipSumText(d.showersMm), "", "\uF04E"));
        if (n(d.precipHours))
            pr.push(_tile("preciprate", i18n("Hours with precipitation"), _durationText(d.precipHours * 3600)));
        if (n(d.snowCm))
            pr.push(_tile("snowcover", i18n("Snowfall"), wr.snowDepthText(d.snowCm)));
        var depth = _max(_vals(hours, "snowDepthCm"));
        if (n(depth))
            pr.push(_tile("snowcover", i18n("Snow cover"), wr.snowDepthText(depth), i18n("Depth on the ground")));
        var fz = _max(_vals(hours, "freezingLevelM"));
        if (n(fz))
            pr.push(_tile("", i18n("Freezing level"), _lengthText(fz), i18n("Highest of the day"), "\uF076"));
        if (pr.length > 0)
            res.sections.push({
                title: i18n("Precipitation and snow"),
                tiles: pr,
                note: ""
            });

        // sun and moon
        var sun = _sunMoon(dateStr, fview.daySunrise(d), fview.daySunset(d), d.daylightSec, d.sunshineSec, null);
        if (n(d.radiationMJ))
            sun.push(_tile("", i18n("Solar radiation"), d.radiationMJ.toFixed(1) + " MJ/m²", i18n("Sum of the day"), "\uF072"));
        if (sun.length > 0)
            res.sections.push({
                title: i18n("Sun and moon"),
                tiles: sun,
                note: ""
            });

        // air quality, pollen
        if (dateStr !== "") {
            var secs = _envSections(dateStr, env ? env.dayPeak(dateStr) : null, true);
            for (var k = 0; k < secs.length; ++k)
                res.sections.push(secs[k]);
        }

        // space weather
        var space = _spaceTile(wr.kpForecastForDate(dateStr));
        if (space.length > 0)
            res.sections.push({
                title: i18n("Space weather"),
                tiles: space,
                note: ""
            });

        var t0 = _dayStartMs(dateStr);
        res.alerts = _alerts(t0, t0 + 86400000);
        return res;
    }

    // ── the hour ─────────────────────────────────────────────────────────
    function hourSections(h, d) {
        var res = {
            sections: [],
            alerts: []
        };
        if (!h || !wr)
            return res;
        var n = _n;
        var dateStr = d ? (d.dateStr || "") : "";
        var hhmm = h.hour || "";
        void (env && env.version);

        var wx = [];
        if (n(h.apparentC))
            wx.push(_tile("feelslike", i18n("Feels like"), wr.tempValue(h.apparentC)));
        if (n(h.humidity))
            wx.push(_tile("humidity", i18n("Humidity"), _pct(h.humidity)));
        var dew = n(h.dewPointC) ? h.dewPointC : W.dewPoint(h.tempC, h.humidity);
        if (n(dew))
            wx.push(_tile("dewpoint", i18n("Dew point"), wr.tempValue(dew)));
        if (n(h.cloudPct))
            wx.push(_tile("", i18n("Cloud cover"), _pct(h.cloudPct), "", "\uF041"));
        if (n(h.visibilityKm))
            wx.push(_tile("visibility", i18n("Visibility"), wr.visibilityValue(h.visibilityKm)));
        if (n(h.pressureHpa)) {
            wx.push(_tile("pressure", i18n("Pressure (sea level)"), _pressureText(h.pressureHpa)));
            var st = n(h.pressureStationHpa) ? h.pressureStationHpa : (n(wr.pressureStationRatio) ? h.pressureHpa * wr.pressureStationRatio : NaN);
            if (n(st))
                wx.push(_tile("pressure", i18n("Pressure (station)"), _pressureText(st)));
        }
        if (n(h.uvIndex))
            wx.push(_tile("uvindex", i18n("UV index"), wr.uvIndexText(h.uvIndex)));
        if (n(h.capeJkg))
            wx.push(_tile("", i18n("CAPE (storm energy)"), Math.round(h.capeJkg) + " J/kg", "", "\uF016"));
        if (n(h.radiationWm2))
            wx.push(_tile("", i18n("Solar radiation"), Math.round(h.radiationWm2) + " W/m²", "", "\uF072"));
        if (wx.length > 0)
            res.sections.push({
                title: i18n("Weather"),
                tiles: wx,
                note: ""
            });

        var wind = [];
        if (n(h.windKmh))
            wind.push(_tile("wind", i18n("Wind"), wr.windValue(h.windKmh), _windSub(h.windDeg), n(h.windDeg) ? W.windDirectionGlyph(h.windDeg) : ""));
        if (n(h.gustKmh))
            wind.push(_tile("", i18n("Wind gusts"), wr.windValue(h.gustKmh), "", "\uF050"));
        if (wind.length > 0)
            res.sections.push({
                title: i18n("Wind"),
                tiles: wind,
                note: ""
            });

        var pr = [];
        var pp = W.hourlyPrecipProbText(h.precipProb, h.code);
        if (pp !== null)
            pr.push(_tile("umbrella", i18n("Chance of precipitation"), pp));
        if (n(h.precipMm))
            pr.push(_tile("preciprate", i18n("Precipitation"), wr.precipSumText(h.precipMm)));
        if (n(h.rainMm))
            pr.push(_tile("", i18n("Rain"), wr.precipSumText(h.rainMm), "", "\uF078"));
        if (n(h.showersMm))
            pr.push(_tile("", i18n("Showers"), wr.precipSumText(h.showersMm), "", "\uF04E"));
        if (n(h.snowfallCm))
            pr.push(_tile("snowcover", i18n("Snowfall"), wr.snowDepthText(h.snowfallCm)));
        if (n(h.snowDepthCm))
            pr.push(_tile("snowcover", i18n("Snow cover"), wr.snowDepthText(h.snowDepthCm), i18n("Depth on the ground")));
        if (n(h.freezingLevelM))
            pr.push(_tile("", i18n("Freezing level"), _lengthText(h.freezingLevelM), "", "\uF076"));
        if (pr.length > 0)
            res.sections.push({
                title: i18n("Precipitation and snow"),
                tiles: pr,
                note: ""
            });

        var hourMs = _dayStartMs(dateStr) + (parseInt(hhmm.substring(0, 2), 10) || 0) * 3600000;
        var sun = _sunMoon(dateStr, fview.daySunrise(d), fview.daySunset(d), d ? d.daylightSec : NaN, NaN, isFinite(hourMs) ? new Date(hourMs) : null);
        if (sun.length > 0)
            res.sections.push({
                title: i18n("Sun and moon"),
                tiles: sun,
                note: ""
            });

        if (dateStr !== "") {
            var secs = _envSections(dateStr, env ? env.hourAt(dateStr, hhmm) : null, false);
            for (var k = 0; k < secs.length; ++k)
                res.sections.push(secs[k]);
        }

        var space = _spaceTile(wr.kpForecastForHour(dateStr, hhmm) || wr.kpForecastForDate(dateStr));
        if (space.length > 0)
            res.sections.push({
                title: i18n("Space weather"),
                tiles: space,
                note: ""
            });

        res.alerts = _alerts(hourMs, hourMs + 3600000);
        return res;
    }
}
