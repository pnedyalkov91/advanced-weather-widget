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
 * EnvForecast.qml - the hourly air quality and pollen of one day, for the day / hour pages
 *
 * The widget keeps only the CURRENT air quality and pollen. The pages of a day and of an hour show what is
 * expected for that day, so a page asks for it here: from the selected provider itself (Open-Meteo's
 * air-quality API, or providers/environment.js), kept for the rest of the session. The answer is the same
 * for every page of that day.
 *
 *   load(dateStr)            starts the request unless the day is loaded or on its way
 *   entry(dateStr)           { state: "loading" | "ok" | "failed", hours: { "HH:00": {...} } } or null; for
 *                            providers other than Open-Meteo also air / pollen (why a part is missing) and
 *                            levelPollen
 *   hourAt(dateStr, hhmm)    the values of the hour (hhmm: "HH:mm"), or null
 *   dayPeak(dateStr)         the highest value of the day for every field, or null
 *
 * Fields: europeanAqi, usAqi, aqhi (Canadian, worked out from the hour's PM2.5, NO2 and O3), pm10, pm2_5,
 * co (mg/m³), no2, so2, o3, and the pollen (grains/m³): alder, birch, grass,
 * mugwort, olive, ragweed (and hazel, oak, tree, weed from some providers). A value the provider does not
 * have is NaN.
 * `version` changes with every answer: bind to it (or to a function that reads it) to refresh.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../../js/core/debug.js" as Dbg
import "../../js/environment/airQuality.js" as AQI
import "../../store"

Item {
    id: env
    visible: false

    property var weatherRoot
    property int version: 0
    property var _cache: ({})
    // how long a loaded day is kept (ms); 0 = for the rest of the session
    property int okTtl: 0

    readonly property var _fields: [
        { api: "european_aqi", key: "europeanAqi" },
        { api: "us_aqi", key: "usAqi" },
        { api: "pm10", key: "pm10" },
        { api: "pm2_5", key: "pm2_5" },
        { api: "carbon_monoxide", key: "co" },
        { api: "nitrogen_dioxide", key: "no2" },
        { api: "sulphur_dioxide", key: "so2" },
        { api: "ozone", key: "o3" },
        { api: "alder_pollen", key: "alder" },
        { api: "birch_pollen", key: "birch" },
        { api: "grass_pollen", key: "grass" },
        { api: "mugwort_pollen", key: "mugwort" },
        { api: "olive_pollen", key: "olive" },
        { api: "ragweed_pollen", key: "ragweed" }
    ]

    function _provider() {
        return weatherRoot ? weatherRoot.environmentProvider() : "openMeteo";
    }

    function _key(dateStr) {
        return _provider() + "|" + Cfg.of(Plasmoid.id).latitude + "," + Cfg.of(Plasmoid.id).longitude + "|" + dateStr;
    }

    function entry(dateStr) {
        void (version);
        return _cache[_key(dateStr)] || null;
    }

    function hourAt(dateStr, hhmm) {
        var e = entry(dateStr);
        if (!e || e.state !== "ok" || !hhmm)
            return null;
        return e.hours[String(hhmm).substring(0, 2) + ":00"] || null;
    }

    function dayPeak(dateStr) {
        var e = entry(dateStr);
        if (!e || e.state !== "ok")
            return null;
        var peak = {};
        var keys = _fields.map(function (f) {
            return f.key;
        }).concat(["aqhi", "hazel", "oak", "tree", "weed"]);
        keys.forEach(function (k) {
            peak[k] = NaN;
        });
        var any = false;
        for (var h in e.hours) {
            keys.forEach(function (k) {
                var v = e.hours[h][k];
                if (v !== undefined && !isNaN(v) && (isNaN(peak[k]) || v > peak[k])) {
                    peak[k] = v;
                    any = true;
                }
            });
        }
        return any ? peak : null;
    }

    function load(dateStr) {
        if (!dateStr)
            return;
        var k = _key(dateStr);
        var e = _cache[k];
        if (e && (e.state === "loading" || (e.state === "ok" && (okTtl <= 0 || Date.now() - e.at < okTtl)) || (e.state === "failed" && Date.now() - e.at < 300000)))
            return;
        // (a day that is being asked again keeps its values meanwhile)
        _cache[k] = e && e.state === "ok" ? Object.assign({}, e, {
            at: Date.now()
        }) : {
            state: "loading",
            at: Date.now(),
            hours: {}
        };
        version++;
        if (_provider() !== "openMeteo")
            _loadFromProvider(dateStr, k);
        else
            _loadOpenMeteo(dateStr, k);
    }

    /** Stores an answer; a failed one does not take away what a day already holds. */
    function _keep(k, res) {
        if (!(res.state === "failed" && _cache[k] && _cache[k].state === "ok"))
            _cache[k] = res;
        version++;
    }

    /** The selected provider's own air quality and pollen (one answer covers the coming days). */
    function _loadFromProvider(dateStr, k) {
        weatherRoot.fetchDayEnvironment(function (res) {
            var hours = res.days[dateStr] || {};
            var rows = Object.keys(hours).map(function (h) {
                return hours[h];
            });
            function status(part, keys) {
                var found = rows.some(function (row) {
                    return keys.some(function (key) {
                        return row[key] !== undefined && !isNaN(row[key]);
                    });
                });
                return (res[part] === "ok" && !found) ? "noday" : res[part];
            }
            _keep(k, {
                state: (res.air === "failed" && res.pollen !== "ok") ? "failed" : "ok",
                at: Date.now(),
                hours: hours,
                air: status("air", ["pm10", "pm2_5", "no2", "o3", "so2", "co", "usAqi", "europeanAqi"]),
                pollen: status("pollen", ["alder", "birch", "grass", "mugwort", "olive", "ragweed", "hazel", "oak", "tree", "weed"]),
                levelPollen: res.levelPollen
            });
        });
    }

    function _loadOpenMeteo(dateStr, k) {
        var tz = (Cfg.of(Plasmoid.id).timezone || "").trim();
        var url = "https://air-quality-api.open-meteo.com/v1/air-quality"
            + "?latitude=" + Cfg.of(Plasmoid.id).latitude
            + "&longitude=" + Cfg.of(Plasmoid.id).longitude
            + "&timezone=" + encodeURIComponent(tz.length > 0 ? tz : "auto")
            + "&hourly=" + _fields.map(function (f) { return f.api; }).join(",")
            + "&start_date=" + dateStr + "&end_date=" + dateStr;
        var req = Dbg.xhr("Forecast", "air quality + pollen of " + dateStr);
        req.open("GET", url);
        req.onreadystatechange = function () {
            if (req.readyState !== XMLHttpRequest.DONE)
                return;
            var res = { state: "failed", at: Date.now(), hours: {} };
            if (req.status === 200) {
                try {
                    var d = JSON.parse(req.responseText);
                    if (d.hourly && d.hourly.time) {
                        for (var i = 0; i < d.hourly.time.length; ++i) {
                            var row = {};
                            _fields.forEach(function (f) {
                                var v = d.hourly[f.api] ? d.hourly[f.api][i] : null;
                                if (v === null || v === undefined)
                                    row[f.key] = NaN;
                                else
                                    row[f.key] = (f.key === "co") ? v / 1000.0 : v;
                            });
                            row.aqhi = AQI.aqhiFromPollutants(AQI.ugm3ToPpb(row.no2, "no2"), AQI.ugm3ToPpb(row.o3, "o3"), row.pm2_5);
                            res.hours[String(d.hourly.time[i]).substring(11, 16)] = row;
                        }
                        res.state = "ok";
                    }
                } catch (err) {
                    Dbg.warn("Forecast", "air quality of " + dateStr + " could not be read: " + err);
                }
            }
            _keep(k, res);
        };
        req.send();
    }
}
