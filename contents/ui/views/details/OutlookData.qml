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
 * OutlookData.qml - data and texts of the "Next Rain", "Best Time Outside" and "Recent Days" cards.
 *
 * Loads only what the cards in use need: the hourly forecast of today and tomorrow from the selected
 * provider (through the same cache as the Forecast tab), for Best Time Outside also that provider's air
 * quality and pollen, and for Recent Days the past weather of the same provider (providers/yesterday.js;
 * a provider without history gets a message instead). The older days are asked only when their chart is
 * looked at. Weather alerts are the ones the widget already has.
 * The calculations are in js/outlook/outlook.js.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../../js/outlook/outlook.js" as O
import "../../js/astronomy/suncalc.js" as SunCalc
import "../../js/environment/airQuality.js" as AQI
import "../../js/environment/pollen.js" as Pollen
import "../../js/core/weather.js" as W
import "../../store"
import "../forecast"

Item {
    id: self
    required property var view
    visible: false

    readonly property var weatherRoot: view.weatherRoot
    readonly property bool needHours: view.detailIds.indexOf("nextrain") >= 0 || view.detailIds.indexOf("outside") >= 0
    readonly property bool needOutside: view.detailIds.indexOf("outside") >= 0
    readonly property bool needYesterday: view.detailIds.indexOf("yesterday") >= 0

    // null until the first answer; [] when the provider sent nothing
    property var samples: null
    // yesterday: the answer of providers/yesterday.js, null while loading
    property var compare: null
    // the past days, same source; null until the chart was opened and answered
    property var past: null
    property bool _pastWanted: false
    property int _pastGen: 0
    property int _hoursGen: 0
    property int _compareGen: 0
    property string _loadedDay: ""
    property int tick: 0

    readonly property int offsetMins: weatherRoot ? weatherRoot.locationUtcOffsetMins : 0
    /** The location's wall clock (see outlook.js). */
    function nowMs() {
        return Date.now() + offsetMins * 60000;
    }

    function load() {
        _loadHours();
        _loadEnvironment();
        _loadCompare();
        _loadPast();
    }
    // the card is on its chart page (open, closed or a list row): its days are wanted
    readonly property bool pastPage: needYesterday && view.pageIndexFor("yesterday") === 1
    onPastPageChanged: if (pastPage)
        Qt.callLater(wantPast)
    // another number of days in the settings: ask again (only the missing days are new requests
    // for the providers that are asked day by day)
    readonly property int pastCount: view.pastDays
    onPastCountChanged: if (_pastWanted)
        Qt.callLater(_loadPast)
    /** The chart of the past days is being looked at. */
    function wantPast() {
        if (_pastWanted && past !== null)
            return;
        _pastWanted = true;
        _loadPast();
    }
    function _loadPast() {
        var gen = ++_pastGen;
        var r = weatherRoot;
        if (!_pastWanted || !needYesterday || !r || !r.hasSelectedTown) {
            past = null;
            return;
        }
        r.fetchPastDays(function (result) {
            if (gen === _pastGen)
                past = result;
        }, pastCount);
    }
    // hourly air quality and pollen of the two days, from the selected provider
    EnvForecast {
        id: env
        weatherRoot: self.weatherRoot
        okTtl: 3 * 3600000
    }
    function _loadEnvironment() {
        var r = weatherRoot;
        if (!needOutside || !r || !r.hasSelectedTown || !r.weatherData)
            return;
        env.load(O.dateStrOf(nowMs()));
        env.load(O.dateStrOf(nowMs() + 24 * O.HOUR));
    }
    function _loadHours() {
        var gen = ++_hoursGen;
        var r = weatherRoot;
        if (!needHours || !r || !r.hasSelectedTown || !r.weatherData) {
            samples = null;
            return;
        }
        var today = O.dateStrOf(nowMs());
        var tomorrow = O.dateStrOf(nowMs() + 24 * O.HOUR);
        _loadedDay = today;
        r.fetchHourlyForDateDirect(today, function (a) {
            if (gen !== _hoursGen)
                return;
            r.fetchHourlyForDateDirect(tomorrow, function (b) {
                if (gen !== _hoursGen)
                    return;
                samples = O.samples([
                    {
                        dateStr: today,
                        hours: a
                    },
                    {
                        dateStr: tomorrow,
                        hours: b
                    }
                ]);
            }, true);
        }, true);
    }
    function _loadCompare() {
        var gen = ++_compareGen;
        var r = weatherRoot;
        if (!needYesterday || !r || !r.hasSelectedTown) {
            compare = null;
            return;
        }
        r.fetchYesterday(function (result) {
            if (gen === _compareGen)
                compare = result;
        });
    }

    // Another place or provider: the hours on hand belong to the old one
    readonly property string _sourceKey: weatherRoot ? weatherRoot._locLat() + "|" + weatherRoot._locLon() + "|" + (Cfg.of(Plasmoid.id).weatherProvider || "adaptive") : ""
    on_SourceKeyChanged: {
        samples = null;
        compare = null;
        past = null;
        Qt.callLater(load);
    }
    onNeedHoursChanged: Qt.callLater(load)
    onNeedOutsideChanged: Qt.callLater(load)
    onNeedYesterdayChanged: Qt.callLater(load)
    Component.onCompleted: Qt.callLater(load)
    Connections {
        target: self.weatherRoot
        function onWeatherDataChanged() {
            Qt.callLater(self.load);
        }
    }
    Timer {
        interval: 60000
        repeat: true
        running: self.needHours || self.needYesterday
        onTriggered: {
            self.tick++;
            if (self.needHours && self._loadedDay !== "" && self._loadedDay !== O.dateStrOf(self.nowMs()))
                self.load();
            else
                self._loadEnvironment();     // asks again only once its three hours are up
        }
    }

    // ── Results ───────────────────────────────────────────────────────────
    readonly property var rain: {
        void (tick);
        if (!samples || !weatherRoot)
            return null;
        var mmh = weatherRoot.precipMmh;
        return O.nextRain(samples, nowMs(), mmh > 0 ? mmh : 0);
    }
    function _sunFor(dateStr) {
        var r = weatherRoot;
        var noon = new Date(O.wallMs(dateStr, "12:00") - offsetMins * 60000);
        var t = SunCalc.getSunTimes(noon, r._locLat(), r._locLon(), offsetMins);
        return {
            rise: O.wallMs(dateStr, t.rise),
            set: O.wallMs(dateStr, t.set)
        };
    }
    readonly property var activities: ["walk", "run", "cycle"]
    // the ones the card pages through (walking when the user left none on)
    readonly property var shownActivities: {
        var on = activities.filter(function (a) {
            return view.partShown("outside", a);
        });
        return on.length ? on : ["walk"];
    }

    /** The most severe pollen among the types switched on in the settings: { pollen: 0 - 12, key } */
    function _worstPollen(row, levels) {
        var best = null;
        Pollen.KEYS.forEach(function (k) {
            var v = row[k];
            if (v === undefined || v === null || isNaN(v) || !view._pollenItemVisible(k))
                return;
            var index = levels ? v : Pollen.indexFor(k, v);
            if (!isNaN(index) && (!best || index > best.pollen))
                best = {
                    pollen: index,
                    pollenKey: k
                };
        });
        return best;
    }
    /** Air quality and pollen of one hour (wall clock), for O.decorate(). Where the provider has no
     *  hourly values, today's hours take the current reading of the same provider. */
    function _environmentAt(t) {
        var date = O.dateStrOf(t);
        var entry = env.entry(date);
        var row = entry && entry.state === "ok" ? entry.hours[O.hhmm(t).substring(0, 2) + ":00"] : null;
        var out = {
            euAqi: NaN,
            usAqi: NaN,
            aqhi: NaN,
            pollen: NaN,
            pollenKey: ""
        };
        if (row) {
            out.euAqi = row.europeanAqi;
            out.usAqi = row.usAqi;
            out.aqhi = row.aqhi;
        }
        var worst = row ? _worstPollen(row, entry.levelPollen) : null;
        var today = date === O.dateStrOf(nowMs());
        var r = weatherRoot;
        if (today && !(out.euAqi >= 0 || out.usAqi >= 0 || out.aqhi >= 0) && r.aqiData) {
            out.euAqi = r.aqiData.europeanAqi;
            out.usAqi = r.aqiData.usAqi;
            out.aqhi = r.aqiData.aqhi;
        }
        if (today && !worst)
            (r.pollenData || []).forEach(function (p) {
                if (!isNaN(p.value) && view._pollenItemVisible(p.key) && (!worst || p.value > worst.pollen))
                    worst = {
                        pollen: p.value,
                        pollenKey: p.key
                    };
            });
        if (worst) {
            out.pollen = worst.pollen;
            out.pollenKey = worst.pollenKey;
        }
        return out;
    }
    /** The hours with air quality, pollen and alerts added. */
    readonly property var scored: {
        void (tick);
        void (env.version);
        if (!samples || !weatherRoot)
            return null;
        var alerts = O.alertSpans(weatherRoot.weatherAlerts, offsetMins, nowMs());
        return O.decorate(samples, _environmentAt, alerts);
    }
    readonly property var windows: {
        void (tick);
        if (!scored || !weatherRoot)
            return null;
        var out = {};
        activities.forEach(function (a) {
            out[a] = O.bestWindow(scored, nowMs(), a, _sunFor);
        });
        return out;
    }

    // ── Texts ─────────────────────────────────────────────────────────────
    function clock(ms) {
        return weatherRoot.formatTimeForDisplay(O.hhmm(ms));
    }
    /** "14:00", or "tomorrow 14:00" */
    function when(ms) {
        return O.dateStrOf(ms) === O.dateStrOf(nowMs()) ? clock(ms) : i18n("tomorrow %1", clock(ms));
    }
    /** The same for the closed row, which has little room. */
    function shortWhen(ms) {
        return O.dateStrOf(ms) === O.dateStrOf(nowMs()) ? clock(ms) : i18n("Tomorrow %1", clock(ms));
    }
    readonly property string noHoursText: samples === null ? i18n("Loading…") : i18n("No hourly data")

    /** { headline, sub } */
    readonly property var rainTexts: {
        void (tick);
        var x = rain;
        if (!x || x.state === "none")
            return {
                headline: noHoursText,
                short: "--",
                sub: "",
                band: noHoursText,
                detail: ""
            };
        var sub = [];
        if (x.state === "dry") {
            var hours = Math.round((x.coverEnd - nowMs()) / O.HOUR);
            var headline = hours >= 23 ? i18n("No rain in the next 24 h") : i18n("No rain until %1", when(x.coverEnd));
            if (x.probMax >= 20 && view.partShown("nextrain", "chance"))
                sub.push(i18n("Chance up to %1", Math.round(x.probMax) + "%"));
            return {
                headline: headline,
                short: i18n("Dry"),
                sub: sub.join(" · "),
                band: headline,
                detail: sub.join(" · ")
            };
        }
        // inside the dial the value already says when: the line under it what, the last one how much
        var head, brief, band, detail = [];
        if (x.state === "now") {
            band = x.snow ? i18n("Snowing now") : i18n("Raining now");
            if (x.end !== null)
                head = x.snow ? i18n("Snow until %1", when(x.end)) : i18n("Rain until %1", when(x.end));
            else
                head = x.snow ? i18n("Snow with no end in sight") : i18n("Rain with no end in sight");
            // an end more than half a day away would read as today's time: then only say what falls
            brief = x.end !== null && x.end - nowMs() < 12 * O.HOUR ? i18n("Until %1", clock(x.end)) : (x.snow ? i18n("Snowing") : i18n("Raining"));
        } else {
            head = x.snow ? i18n("Snow from %1", when(x.start)) : i18n("Rain from %1", when(x.start));
            brief = O.dateStrOf(x.start) === O.dateStrOf(nowMs()) ? i18n("From %1", clock(x.start)) : shortWhen(x.start);
            var mins = Math.round((x.start - nowMs()) / 60000);
            var soon = mins < 60 ? i18n("Within the hour") : i18n("In about %1 h", Math.round(mins / 60));
            sub.push(soon);
            band = (x.snow ? i18n("Snow") : i18n("Rain")) + " · " + soon;
            if (x.end !== null && view.partShown("nextrain", "until")) {
                sub.push(i18n("until %1", when(x.end)));
                detail.push(i18n("until %1", clock(x.end)));
            }
        }
        if (x.amountMm >= 0.1 && view.partShown("nextrain", "amount")) {
            sub.push(weatherRoot.precipSumText(x.amountMm));
            detail.push(weatherRoot.precipSumText(x.amountMm));
        }
        if (x.probMax >= 1 && view.partShown("nextrain", "chance")) {
            sub.push(Math.round(x.probMax) + "%");
            detail.push(Math.round(x.probMax) + "%");
        }
        return {
            headline: head,
            short: brief,
            sub: sub.join(" · "),
            band: band,
            detail: detail.join(" · ")
        };
    }

    function activityLabel(a) {
        return a === "run" ? i18n("Running") : a === "cycle" ? i18n("Cycling") : i18n("Walking");
    }
    function levelLabel(level) {
        return level === "great" ? i18n("Great") : level === "good" ? i18n("Good") : level === "fair" ? i18n("Fair") : i18n("Poor");
    }
    function _reasonLabel(reason) {
        return ({
                cold: i18n("cold"),
                heat: i18n("heat"),
                rain: i18n("rain"),
                snow: i18n("snow"),
                storm: i18n("thunderstorms"),
                wind: i18n("wind"),
                uv: i18n("strong sun"),
                fog: i18n("fog"),
                air: i18n("poor air"),
                pollen: i18n("pollen"),
                alert: i18n("weather alert")
            })[reason] || "";
    }

    // ── Factors and advice of Best Time Outside ───────────────────────────

    function _escape(s) {
        return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }
    /** { text, level 0 - 3 } of the air quality, in the scale the widget shows; null without a value. */
    function _air(f) {
        var values = {
            eu: f.euAqi,
            us: f.usAqi,
            ca: f.aqhi
        };
        var order = [weatherRoot.airQualityStandard(), "eu", "us", "ca"];
        for (var i = 0; i < order.length; i++) {
            var std = order[i];
            if (isNaN(values[std]))
                continue;
            var shown = AQI.standardDisplay(std, values.eu, values.us, values.ca);
            var severity = O.airSeverity({
                euAqi: std === "eu" ? values.eu : NaN,
                usAqi: std === "us" ? values.us : NaN,
                aqhi: std === "ca" ? values.ca : NaN
            });
            var v = Math.round(shown.value);
            // where the index's own bands change what one can do outside: fine / sensitive people
            // take care / cut back / stay in
            var steps = std === "us" ? [50, 100, 150] : std === "ca" ? [3, 6, 10] : [40, 60, 80];
            return {
                label: i18n(shown.standardLabel),
                text: String(v),
                level: severity >= 40 ? 3 : severity >= 20 ? 2 : severity > 0 ? 1 : 0,
                tier: v <= steps[0] ? 0 : v <= steps[1] ? 1 : v <= steps[2] ? 2 : 3
            };
        }
        return null;
    }
    /** Why a part of the environment has no value: "Not provided", "Not in your plan", "No data". */
    function _envMissing(part) {
        void (env.version);
        var entry = env.entry(O.dateStrOf(nowMs()));
        if (entry && entry.state === "loading")
            return "…";
        var status = entry ? (entry[part] || "") : "";
        if (status === "unsupported")
            return i18n("Not provided");
        if (status === "plan")
            return i18n("Not in plan");
        return i18n("No data");
    }
    /** [{ key, label, value, level: 0 fine, 1 watch, 2 poor, 3 bad, known }] for the tiles. */
    function factorTiles(a) {
        void (tick);
        var w = windows ? windows[a] : null;
        if (!w)
            return [];
        var f = w.factors;
        var limits = O.ACTIVITIES[a];
        var out = [];
        function tile(key, label, value, level, missing) {
            out.push({
                key: key,
                label: label,
                value: missing ? missing : value,
                level: missing ? 0 : level,
                known: !missing
            });
        }
        var na = i18n("Not provided");
        var t = f.feelsC;
        tile("feels", i18n("Feels like"), isNaN(t) ? "" : weatherRoot.tempValue(t), t < limits.lo - 10 || t > limits.hi + 7 ? 2 : (t < limits.lo || t > limits.hi ? 1 : 0), isNaN(t) ? na : "");
        tile("gust", i18n("Wind gusts"), isNaN(f.gustKmh) ? "" : weatherRoot.windValue(f.gustKmh), f.gustKmh >= 75 ? 3 : f.gustKmh >= 55 ? 2 : f.gustKmh >= 40 ? 1 : 0, isNaN(f.gustKmh) ? na : "");
        tile("uv", i18n("UV index"), String(Math.round(f.uv)), f.uv >= 8 ? 3 : f.uv >= 6 ? 2 : f.uv >= 3 ? 1 : 0, isNaN(f.uv) ? na : "");
        var air = _air(f);
        tile("air", air ? air.label : i18n("Air"), air ? air.text : "", air ? air.level : 0, air ? "" : _envMissing("air"));
        var hasPollen = !isNaN(f.pollen);
        tile("pollen", hasPollen && f.pollen >= 2.5 ? i18n("Pollen: %1", i18n(Pollen.nameFor(f.pollenKey))) : i18n("Pollen"), hasPollen ? i18n(Pollen.labelForValue(f.pollen)) : "", f.pollen >= 7.3 ? 3 : f.pollen >= 4.9 ? 2 : f.pollen >= 2.5 ? 1 : 0, hasPollen ? "" : _envMissing("pollen"));
        tile("day", i18n("Daylight"), clock(w.rise) + "–" + clock(w.set), 0, "");
        tile("rain", i18n("Rain"), f.wet ? (f.snow ? i18n("Snow") : i18n("Wet")) : (isNaN(f.prob) ? i18n("Dry") : Math.round(f.prob) + "%"), f.wet ? 2 : f.prob >= 40 ? 1 : 0, "");
        tile("alert", i18n("Alerts"), f.alert ? f.alertName || i18n("Active") : i18n("None"), f.alert, "");
        return out;
    }
    /** Whether the air is all right to be out in, said for good air too. */
    function _airAdvice(a, air) {
        var value = air.label + " " + air.text;
        if (air.tier === 0)
            return a === "cycle" ? i18n("%1: the air is fine for a ride outside.", value) : a === "run" ? i18n("%1: the air is fine for a run outside.", value) : i18n("%1: the air is fine for a walk outside.", value);
        if (air.tier === 1)
            return i18n("%1: the air is OK to go out. Sensitive people should not push hard.", value);
        if (air.tier === 2)
            return i18n("%1: the air is poor. Keep it short and easy; sensitive people better stay in.", value);
        return i18n("%1: the air is very poor. Better stay indoors.", value);
    }
    /** What to do about it, for the tooltip of the card (rich text). */
    function advice(a) {
        void (tick);
        var w = windows ? windows[a] : null;
        if (!w)
            return "";
        var f = w.factors;
        var limits = O.ACTIVITIES[a];
        var lines = [];
        var t = isNaN(f.feelsC) ? f.tempC : f.feelsC;
        if (f.alert >= 3)
            lines.push(i18n("Severe weather alert: %1. Better stay in.", _escape(f.alertName)));
        else if (f.alert > 0)
            lines.push(i18n("Weather alert: %1. Check the Alerts card before you go.", _escape(f.alertName)));
        if (t < 0)
            lines.push(i18n("Below freezing: cover hands and ears, and watch for ice."));
        else if (t < limits.lo)
            lines.push(i18n("Cool for this: dress in layers."));
        if (t > limits.hi)
            lines.push(i18n("Warm for this: take water and keep to the shade."));
        if (f.wet)
            lines.push(f.snow ? i18n("Snow: wear shoes with a good grip.") : a === "cycle" ? i18n("Wet roads: brake early and use lights.") : i18n("Take a rain jacket."));
        else if (f.prob >= 30)
            lines.push(i18n("It may rain: a light jacket will not hurt."));
        if (f.gustKmh >= 40)
            lines.push(a === "cycle" ? i18n("Strong gusts: hold the line in side winds.") : i18n("Strong gusts: keep away from old trees and loose objects."));
        if (f.uv >= 8)
            lines.push(i18n("Very strong sun: sunscreen, hat and sunglasses, and avoid midday."));
        else if (f.uv >= 3)
            lines.push(i18n("Use sunscreen and sunglasses."));
        if (f.pollen >= 2.5)
            lines.push(i18n("%1 pollen is up: if you are allergic, take your medicine first and rinse off after.", i18n(Pollen.nameFor(f.pollenKey))));
        if (w.set - w.end < O.HOUR)
            lines.push(i18n("It gets dark at %1: take lights or something reflective.", clock(w.set)));
        if (w.reasons.indexOf("fog") >= 0)
            lines.push(i18n("Fog: wear something that is easy to see."));
        var air = _air(f);
        if (!lines.length && (!air || air.tier === 0))
            lines.push(i18n("Nothing special to prepare for. Enjoy!"));
        // first, after a weather alert
        if (air)
            lines.splice(f.alert > 0 ? 1 : 0, 0, _airAdvice(a, air));
        var text = lines.map(function (l) {
            return "• " + l;
        }).join("<br>");
        var missing = factorTiles(a).filter(function (x) {
            return !x.known && x.value !== "…";
        }).map(function (x) {
            return x.label;
        });
        if (missing.length)
            text += "<br><br>" + i18n("Not counted, no value from the provider: %1", missing.join(", "));
        return text;
    }
    /** { headline, short, sub, level, score } of one activity */
    function outsideTexts(a) {
        void (tick);
        var w = windows ? windows[a] : null;
        if (!w)
            return {
                headline: windows ? i18n("No daylight hours left") : noHoursText,
                short: "--",
                sub: "",
                level: "",
                score: NaN
            };
        var start = w.start <= nowMs() ? i18n("Now") : clock(w.start);
        var span = start + "–" + clock(w.end);
        var headline = w.tomorrow ? i18n("Tomorrow %1", span) : span;
        var sub = [];
        if (!isNaN(w.feelsC))
            sub.push(weatherRoot.tempValue(w.feelsC));
        sub.push(w.wet ? i18n("wet") : (w.prob >= 20 ? i18n("rain %1", Math.round(w.prob) + "%") : i18n("dry")));
        if (!isNaN(w.windKmh))
            sub.push(i18n("wind %1", weatherRoot.windValue(w.windKmh)));
        var verdict = levelLabel(w.level);
        if (w.reason)
            verdict += " · " + _reasonLabel(w.reason);
        var brief = w.tomorrow ? shortWhen(w.start) : span;
        return {
            headline: headline,
            span: span,
            tomorrow: w.tomorrow,
            short: brief,
            sub: sub.join(" · "),
            verdict: verdict,
            level: w.level,
            score: w.score,
            wet: w.factors.wet,
            snow: w.factors.snow
        };
    }

    function _degrees(diffC) {
        return Math.round(Math.abs(diffC) * (weatherRoot._tempUnit() === "F" ? 1.8 : 1)) + "°";
    }
    /** Today, from the weather already loaded: for providers whose history answer does not hold it. */
    function _loadedToday(provider, date, windKind) {
        var day = {
            date: date,
            maxC: NaN,
            minC: NaN,
            windKmh: NaN,
            precipMm: NaN,
            hours: {}
        };
        var r = weatherRoot;
        var data = r.weatherData;
        var loaded = r.loadedProvider();
        // another provider's weather is still on screen: never compare across providers
        if (!data || (loaded !== "" && loaded !== provider))
            return day;
        var rows = data.dailyData || [];
        for (var i = 0; i < rows.length; i++) {
            if (rows[i].dateStr !== date)
                continue;
            day.maxC = rows[i].maxC;
            day.minC = rows[i].minC;
            day.precipMm = rows[i].precipMm;
            day.windKmh = rows[i].windKmh;
            // (Tomorrow.io's daily row has the average wind, its extra value the highest)
            if (windKind === "max" && data.extra && data.extra.windMaxKmh !== undefined)
                day.windKmh = data.extra.windMaxKmh;
        }
        return day;
    }

    /** Why there is nothing to compare: { headline, short, rows: [] } */
    function _noCompare(status, name) {
        var headline, brief = "--";
        if (status === "unsupported") {
            headline = i18n("%1 doesn't provide yesterday's weather.", name);
            brief = i18n("Not supported");
        } else if (status === "plan") {
            headline = i18n("Yesterday's weather is not included in your %1 plan.", name);
            brief = i18n("Not in your plan");
        } else if (status === "limit") {
            headline = i18n("%1 request limit reached. Try again later.", name);
            brief = i18n("Limit reached");
        } else if (status === "none") {
            headline = i18n("%1 sent no data for yesterday.", name);
            brief = i18n("No data");
        } else {
            headline = i18n("Yesterday's weather could not be loaded from %1.", name);
        }
        return {
            headline: headline,
            short: brief,
            rows: [],
            source: ""
        };
    }

    /** { headline, short, rows: [{ label, before, now, delta, sign }], diffC, hourly } */
    readonly property var compareTexts: {
        void (tick);
        var result = compare;
        if (!result || !weatherRoot)
            return {
                headline: i18n("Loading…"),
                short: "--",
                rows: [],
                diffC: NaN,
                hourly: false
            };
        var name = weatherRoot.providerLabel(result.provider);
        if (result.status !== "ok")
            return _noCompare(result.status, name);
        var c = result.data;
        var offset = c.utcOffsetSeconds === undefined || isNaN(c.utcOffsetSeconds) ? offsetMins * 60 : c.utcOffsetSeconds;
        var wall = new Date(Date.now() + offset * 1000);
        var hh = wall.toISOString().slice(11, 13);
        var today = c.today || _loadedToday(result.provider, wall.toISOString().slice(0, 10), c.windKind);
        var rows = [];
        function temp(label, before, now) {
            if (isNaN(before) || isNaN(now))
                return;
            var d = now - before;
            rows.push({
                label: label,
                short: label,
                before: weatherRoot.tempValue(before),
                now: weatherRoot.tempValue(now),
                sign: Math.abs(d) < 0.5 ? 0 : (d > 0 ? 1 : -1),
                delta: _degrees(d)
            });
        }
        var tBefore = c.yesterday.hours[hh] === undefined ? NaN : c.yesterday.hours[hh];
        var tNow = today.hours[hh];
        if (tNow === undefined) {
            // no hour for today in the answer: the current reading of the same provider
            var loaded = weatherRoot.loadedProvider();
            tNow = weatherRoot.weatherData && (loaded === "" || loaded === result.provider) ? weatherRoot.temperatureC : NaN;
        }
        temp(i18n("This hour"), tBefore, tNow);
        temp(i18n("High"), c.yesterday.maxC, today.maxC);
        temp(i18n("Low"), c.yesterday.minC, today.minC);
        if (view.partShown("yesterday", "wind") && c.windKind !== "" && !isNaN(c.yesterday.windKmh) && !isNaN(today.windKmh)) {
            var w = today.windKmh - c.yesterday.windKmh;
            rows.push({
                label: c.windKind === "mean" ? i18n("Wind") : i18n("Max wind"),
                short: i18n("Wind"),
                before: weatherRoot.windValue(c.yesterday.windKmh),
                now: weatherRoot.windValue(today.windKmh),
                sign: Math.abs(w) < 3 ? 0 : (w > 0 ? 1 : -1),
                delta: ""
            });
        }
        if (view.partShown("yesterday", "rain") && !isNaN(c.yesterday.precipMm) && !isNaN(today.precipMm)) {
            var p = today.precipMm - c.yesterday.precipMm;
            rows.push({
                label: i18n("Precipitation"),
                short: i18n("Rain"),
                before: weatherRoot.precipSumText(c.yesterday.precipMm),
                now: weatherRoot.precipSumText(today.precipMm),
                sign: Math.abs(p) < 0.5 ? 0 : (p > 0 ? 1 : -1),
                delta: ""
            });
        }
        // the headline compares this hour; without it, the day's highs
        var hourly = !isNaN(tNow) && !isNaN(tBefore);
        var a = hourly ? tNow - tBefore : today.maxC - c.yesterday.maxC;
        var headline, brief;
        if (isNaN(a)) {
            headline = i18n("Nothing to compare yet");
            brief = "--";
        } else if (Math.abs(a) < 1.5) {
            headline = hourly ? i18n("About the same now as yesterday") : i18n("About the same as yesterday");
            brief = i18n("Same");
        } else if (a > 0) {
            headline = hourly ? i18n("Now %1 warmer than yesterday", _degrees(a)) : i18n("%1 warmer than yesterday", _degrees(a));
            brief = i18n("%1 warmer", _degrees(a));
        } else {
            headline = hourly ? i18n("Now %1 colder than yesterday", _degrees(a)) : i18n("%1 colder than yesterday", _degrees(a));
            brief = i18n("%1 colder", _degrees(a));
        }
        return {
            headline: headline,
            short: brief,
            rows: rows,
            diffC: a,
            hourly: hourly
        };
    }

    // ── The table of the past days ────────────────────────────────────────
    function _toUnit(c) {
        return weatherRoot._tempUnit() === "F" ? c * 9 / 5 + 32 : c;
    }
    function _average(day) {
        if (!isNaN(day.avgC) && day.avgC !== undefined)
            return day.avgC;
        var values = Object.keys(day.hours || {}).map(function (h) {
            return day.hours[h];
        }).filter(function (v) {
            return !isNaN(v);
        });
        // most of a day, else the middle between its extremes
        if (values.length >= 18)
            return values.reduce(function (s, v) {
                return s + v;
            }, 0) / values.length;
        return (day.maxC + day.minC) / 2;
    }
    /** "2026-12-20" as the system's locale writes day and month. */
    function _shortDate(dateStr) {
        var p = dateStr.split("-");
        var pattern = W.regionDayMonthPattern(Qt.locale().dateFormat(Locale.ShortFormat));
        return new Date(+p[0], +p[1] - 1, +p[2]).toLocaleDateString(Qt.locale(), pattern);
    }
    function _trendDay(day, label, today, date) {
        var hi = _toUnit(day.maxC), lo = _toUnit(day.minC);
        var mm = day.precipMm;
        var imperial = weatherRoot._isImperial();
        return {
            label: label,
            today: today,
            date: date,
            hi: hi,
            lo: lo,
            avg: _toUnit(_average(day)),
            mm: mm,
            hiText: isNaN(hi) ? "" : Math.round(hi) + "°",
            loText: isNaN(lo) ? "" : Math.round(lo) + "°",
            avgText: isNaN(_average(day)) ? "" : Math.round(_toUnit(_average(day))) + "°",
            mmText: isNaN(mm) ? "" : String(imperial ? Math.round(mm / 25.4 * 100) / 100 : mm >= 10 ? Math.round(mm) : Math.round(mm * 10) / 10)
        };
    }
    /** { message, days: [...], short, note, rainUnit, count, rainMm } - the table page. */
    readonly property var trend: {
        void (tick);
        var result = past;
        var empty = {
            message: i18n("Loading…"),
            days: [],
            short: "--",
            note: ""
        };
        if (!weatherRoot)
            return empty;
        if (!result) {
            // nothing asked for past days when yesterday itself is already refused
            if (compare && compare.status !== "ok")
                return {
                    message: _noCompare(compare.status, weatherRoot.providerLabel(compare.provider)).headline,
                    days: [],
                    short: "--",
                    note: ""
                };
            return empty;
        }
        if (result.status !== "ok")
            return {
                message: _noCompare(result.status, weatherRoot.providerLabel(result.provider)).headline,
                days: [],
                short: "--",
                note: ""
            };
        var todayStr = O.dateStrOf(nowMs());
        var today = compare && compare.data && compare.data.today ? compare.data.today : _loadedToday(result.provider, todayStr, compare && compare.data ? compare.data.windKind : "");
        var older = result.days.filter(function (d) {
            return d.date < todayStr;
        }).slice(-pastCount);
        var days = older.map(function (d) {
            var date = _shortDate(d.date);
            return _trendDay(d, date, false, date);
        });
        if (today && !(isNaN(today.maxC) && isNaN(today.minC)))
            days.push(_trendDay(today, i18n("Today"), true, _shortDate(today.date || todayStr)));
        var note = result.stopped === "plan" ? i18n("Your plan goes back no further") : result.stopped === "limit" ? i18n("Request limit reached: older days later") : result.stopped === "failed" ? i18n("Older days could not be loaded") : result.stopped === "short" ? i18n("The provider only keeps yesterday") : "";
        var highs = [], lows = [], rain = 0, rains = 0;
        older.forEach(function (d) {
            if (!isNaN(d.maxC))
                highs.push(d.maxC);
            if (!isNaN(d.minC))
                lows.push(d.minC);
            if (!isNaN(d.precipMm)) {
                rain += d.precipMm;
                rains++;
            }
        });
        var brief = highs.length && lows.length ? weatherRoot.tempValue(Math.min.apply(null, lows)) + " … " + weatherRoot.tempValue(Math.max.apply(null, highs)) : "--";
        return {
            message: "",
            days: days,
            short: brief,
            note: note,
            rainUnit: weatherRoot._isImperial() ? i18n("in") : i18n("mm"),
            count: older.length,
            rainMm: rains ? rain : NaN
        };
    }
}
