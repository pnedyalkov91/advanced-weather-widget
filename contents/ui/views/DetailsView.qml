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
 * DetailsView.qml - Dynamic "Details" tab content for the popup
 */
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

import "../js/core/weather.js" as W
import "../js/astronomy/moonphase.js" as Moon
import "../js/astronomy/moonpath.js" as MoonPath
import "../js/astronomy/sunpath.js" as SunPath
import "../js/gauges/feelsLikeGauge.js" as FeelsLikeGauge
import "../js/gauges/humidityGauge.js" as HumidityGauge
import "../js/gauges/dewPointGauge.js" as DewPointGauge
import "../js/gauges/visibilityGauge.js" as VisibilityGauge
import "../js/gauges/precipGauge.js" as PrecipGauge
import "../js/gauges/precipSumGauge.js" as PrecipSumGauge
import "../js/gauges/uvGauge.js" as UvGauge
import "../js/gauges/snowGauge.js" as SnowGauge
import "../js/astronomy/suncalc.js" as SC
import "../js/core/iconResolver.js" as IconResolver
import "../js/core/configUtils.js" as ConfigUtils
import "../js/environment/airQuality.js" as AQI
import "../components"
import "details"

Item {
    id: root

    // Cached theme colors - a single PlasmaTheme attachment on the view root
    // instead of one per item: every Kirigami.Theme attachment re-syncs
    // (connect+disconnect on the window object) on each window expose, which
    // froze popup opening while hundreds of delegate items were alive.
    readonly property color themeTextColor: Kirigami.Theme.textColor
    readonly property color themeBackgroundColor: Kirigami.Theme.backgroundColor
    readonly property color themeDisabledTextColor: Kirigami.Theme.disabledTextColor
    readonly property color themeHighlightColor: Kirigami.Theme.highlightColor
    readonly property color themeHighlightedTextColor: Kirigami.Theme.highlightedTextColor
    property var weatherRoot

    // Helper: true if weatherRoot exists and has a valid (non-NaN) temperature
    readonly property bool hasData: weatherRoot && !isNaN(weatherRoot.temperatureC)

    // Implicit height based on content (ScrollView's contentHeight) or empty label
    implicitHeight: Math.max(hasData ? detailsScroll.contentHeight : (emptyLabel.implicitHeight + 40), 50)

    // Font for weather icons
    FontLoader {
        id: wiFont
        source: Qt.resolvedUrl("../../fonts/weathericons-regular-webfont.ttf")
    }
    // Handed to the extracted card components (an id is not reachable through `view`)
    readonly property var wiFontLoader: wiFont

    // ── Icon size from configuration ──────────────────────────────────────
    readonly property int iconSize: Plasmoid.configuration.widgetIconSize || 16
    // Smaller glyph size for decorative indicators inside arc card info rows
    // (sunrise ↑↓ and moonrise ↑↓ above the time label). Proportional to
    // iconSize but capped so they fit inside the 44 px bottom row.
    readonly property int glyphIconSize: Math.max(12, Math.round(iconSize * 0.55))

    // ── Theme helper - true when KDE is using a dark colour scheme ────────
    readonly property bool isDark: root.themeTextColor.r > 0.5

    // ── Colour palette - adapts to dark / light theme ─────────────────────
    readonly property color cardBg: Qt.rgba(root.themeTextColor.r, root.themeTextColor.g, root.themeTextColor.b, 0.07)
    readonly property color cardBorder: Qt.rgba(root.themeTextColor.r, root.themeTextColor.g, root.themeTextColor.b, 0.13)
    readonly property color valueColor: root.themeTextColor

    // Accent colours - shift toward darker hues on light themes for contrast
    readonly property color accentBlue: isDark ? "#5ea8ff" : "#1a6fcc"
    readonly property color accentWarm: isDark ? "#ffb347" : "#b86000"
    readonly property color accentTeal: isDark ? "#4ecdc4" : "#007070"
    readonly property color accentGold: isDark ? "#ffcf63" : "#9c7400"
    readonly property color accentOrange: isDark ? "#ff8c52" : "#c04000"
    readonly property color accentViolet: isDark ? "#c4b4ff" : "#5030a0"

    // Pick the text-safe variant of a band/scale color on light themes.
    // band objects from airQuality.js and pollen.js carry both .color (vivid)
    // and .textColor (high-contrast dark variant).
    function bandTextColor(band) {
        if (!band)
            return root.themeTextColor;
        return isDark ? band.color : band.textColor;
    }

    // ── icon theme ────────────────────────────────────────────────────────
    // Normalise legacy "wi-font" to "symbolic"; "kde" is valid.
    readonly property string iconTheme: {
        var t = Plasmoid.configuration.widgetIconTheme || "symbolic";
        return (t === "wi-font") ? "symbolic" : t;
    }
    readonly property int iconSz: iconSize
    readonly property bool isList: (Plasmoid.configuration.widgetDetailsLayout || "cards2") === "list"
    readonly property string sunTimesMode: Plasmoid.configuration.widgetSunTimesMode || "both"
    readonly property string moonMode: Plasmoid.configuration.widgetMoonMode || "full"

    // Ticks once a minute. upcomingSunEvent()/upcomingMoonEvent() below call
    // helpers that read new Date() internally, which is not a QML
    // dependency - same root cause as suntimesCard._isNight. Rather than
    // caching one result, these two are read from many different icon/label
    // bindings scattered across this file, so instead each function reads
    // this tick property first: any binding that calls into either function,
    // however indirectly, then picks up _nowTick as a real dependency and
    // re-evaluates every minute instead of only when sunrise/sunset text
    // next changes value (roughly once a day).
    property int _nowTick: 0
    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root._nowTick = (new Date()).getTime()
    }

    /** Returns "sunrise" or "sunset" depending on which is next (for upcoming mode) */
    function upcomingSunEvent() {
        void (root._nowTick);
        if (!weatherRoot)
            return "sunrise";
        var utcOff = weatherRoot.locationUtcOffsetMins || 0;
        var nowM = SunPath.nowMinsAt(utcOff);
        var riseM = SunPath.parseMins(weatherRoot.sunriseTimeText);
        var setM = SunPath.parseMins(weatherRoot.sunsetTimeText);
        var untilRise = SunPath.minsUntilNextEvent(riseM, nowM);
        var untilSet = SunPath.minsUntilNextEvent(setM, nowM);
        if (untilRise < 0 && untilSet < 0)
            return "sunrise";
        if (untilRise < 0)
            return "sunset";
        if (untilSet < 0)
            return "sunrise";
        return untilRise <= untilSet ? "sunrise" : "sunset";
    }

    /** Returns "moonrise" or "moonset" depending on which is next (for upcoming mode) */
    function upcomingMoonEvent(riseText, setText) {
        void (root._nowTick);
        var utcOff = (weatherRoot ? weatherRoot.locationUtcOffsetMins : 0) || 0;
        return MoonPath.nextMoonEvent(riseText, setText, utcOff);
    }

    /** Whether to show sunrise items in sun collapsed/list row */
    function showSunrise() {
        var m = sunTimesMode;
        if (m === "both")
            return true;
        if (m === "sunrise")
            return true;
        if (m === "sunset")
            return false;
        return upcomingSunEvent() === "sunrise"; // upcoming
    }

    /** Whether to show sunset items in sun collapsed/list row */
    function showSunset() {
        var m = sunTimesMode;
        if (m === "both")
            return true;
        if (m === "sunrise")
            return false;
        if (m === "sunset")
            return true;
        return upcomingSunEvent() === "sunset"; // upcoming
    }

    /** Whether to show moonrise items in moon collapsed/list row */
    function showMoonrise(riseText, setText) {
        var m = moonMode;
        if (m === "full" || m === "times" || m === "moonrise")
            return true;
        if (m === "moonset" || m === "phase")
            return false;
        // "upcoming" and "upcoming-times"
        return upcomingMoonEvent(riseText, setText) === "moonrise";
    }

    /** Whether to show moonset items in moon collapsed/list row */
    function showMoonset(riseText, setText) {
        var m = moonMode;
        if (m === "full" || m === "times" || m === "moonset")
            return true;
        if (m === "moonrise" || m === "phase")
            return false;
        // "upcoming" and "upcoming-times"
        return upcomingMoonEvent(riseText, setText) === "moonset";
    }

    /** Whether to show the moon phase name in collapsed/list row */
    function showMoonPhase() {
        var m = moonMode;
        return m !== "times" && m !== "moonrise" && m !== "moonset" && m !== "upcoming-times";
    }

    // ── Expanded view item visibility helpers ─────────────────────────────
    // Empty string == user explicitly disabled all items (no fallback to defaults).
    // undefined/null == schema not yet ready; fall back to defaults.
    function _aqiItemVisible(key) {
        var itemsStr = Plasmoid.configuration.aqiExpandedItems;
        if (itemsStr === undefined || itemsStr === null)
            return ["pm2_5", "pm10", "no2", "o3", "so2", "co"].indexOf(key) >= 0;
        return itemsStr.split(",").indexOf(key) >= 0;
    }
    function _pollenItemVisible(key) {
        var itemsStr = Plasmoid.configuration.pollenExpandedItems;
        if (itemsStr === undefined || itemsStr === null)
            return ["alder", "birch", "grass", "mugwort", "olive", "ragweed"].indexOf(key) >= 0;
        return itemsStr.split(",").indexOf(key) >= 0;
    }
    function _swItemVisible(key) {
        var itemsStr = Plasmoid.configuration.spaceWeatherExpandedItems;
        if (itemsStr === undefined || itemsStr === null)
            return ["gscale", "kp", "solarwind", "aurora", "bz", "xray"].indexOf(key) >= 0;
        return itemsStr.split(",").indexOf(key) >= 0;
    }
    function _anyAqiVisible() {
        return ["pm2_5", "pm10", "no2", "o3", "so2", "co"].some(_aqiItemVisible);
    }
    function _anyPollenVisible() {
        return ["alder", "birch", "grass", "mugwort", "olive", "ragweed"].some(_pollenItemVisible);
    }
    function _anySwVisible() {
        return ["gscale", "kp", "solarwind", "aurora", "bz", "xray"].some(_swItemVisible);
    }

    // Auto-collapse expanded cards when their sub-items are all disabled
    Connections {
        target: Plasmoid.configuration
        function onAqiExpandedItemsChanged() {
            if (!root._anyAqiVisible())
                root._aqiExpanded = false;
        }
        function onPollenExpandedItemsChanged() {
            if (!root._anyPollenVisible())
                root._pollenExpanded = false;
        }
        function onSpaceWeatherExpandedItemsChanged() {
            if (!root._anySwVisible())
                root._swExpanded = false;
        }
    }

    // ── Persisted expand / collapse state ────────────────────────────────
    // This view is destroyed whenever the popup unloads it (and on every
    // plasmashell restart), so the open/closed state of the expandable cards
    // lives in Plasmoid.configuration.detailsExpandedCards: a JSON map
    // { cardId: bool }. A card with no entry keeps its default below.
    function _loadExpanded(id, def) {
        try {
            var m = JSON.parse(Plasmoid.configuration.detailsExpandedCards || "{}");
            if (m && typeof m[id] === "boolean")
                return m[id];
        } catch (e) {}
        return def;
    }
    function _saveExpanded(id, on) {
        var m = {};
        try {
            m = JSON.parse(Plasmoid.configuration.detailsExpandedCards || "{}") || {};
        } catch (e) {
            m = {};
        }
        if (m[id] === on)
            return;
        m[id] = on;
        Plasmoid.configuration.detailsExpandedCards = JSON.stringify(m);
    }

    // Collapse state for the two arc cards.
    property bool _sunExpanded: _loadExpanded("suntimes", true)
    property bool _moonExpanded: _loadExpanded("moonphase", true)
    // Wind compass / pressure gauge default to collapsed (opt-in expansion) so
    // adding the feature doesn't change every user's existing card layout.
    property bool _windExpanded: _loadExpanded("wind", false)
    property bool _pressureExpanded: _loadExpanded("pressure", false)
    property bool _alertsExpanded: _loadExpanded("alerts", false)
    property bool _aqiExpanded: _loadExpanded("airquality", false)
    property bool _pollenExpanded: _loadExpanded("pollen", false)
    property bool _swExpanded: _loadExpanded("spaceweather", false)
    property bool _dtExpanded: _loadExpanded("datetime", false)
    on_SunExpandedChanged: _saveExpanded("suntimes", _sunExpanded)
    on_MoonExpandedChanged: _saveExpanded("moonphase", _moonExpanded)
    on_WindExpandedChanged: _saveExpanded("wind", _windExpanded)
    on_PressureExpandedChanged: _saveExpanded("pressure", _pressureExpanded)
    on_AlertsExpandedChanged: _saveExpanded("alerts", _alertsExpanded)
    on_AqiExpandedChanged: _saveExpanded("airquality", _aqiExpanded)
    on_PollenExpandedChanged: _saveExpanded("pollen", _pollenExpanded)
    on_SwExpandedChanged: _saveExpanded("spaceweather", _swExpanded)
    on_DtExpandedChanged: _saveExpanded("datetime", _dtExpanded)

    // ── Expandable gauge cards (cards mode only) ─────────────────────────
    // Feels like, humidity, dew point, visibility, precipitation, precipitation
    // sum, UV index and snow cover. Collapsed = the regular compact row (plus a
    // chevron); expanded = a Canvas gauge drawn by js/<name>Gauge.js, in the
    // same style as the pressure card. All default to collapsed.
    readonly property var _gaugeIds: ["feelslike", "humidity", "dewpoint", "visibility", "preciprate", "precipsum", "uvindex", "snowcover"]
    // id -> bool, read straight from the persisted map (see _saveExpanded above),
    // so a click re-evaluates every binding that reads it.
    readonly property var _gaugeExpanded: {
        try {
            var m = JSON.parse(Plasmoid.configuration.detailsExpandedCards || "{}");
            return (m && typeof m === "object") ? m : {};
        } catch (e) {
            return {};
        }
    }
    function _isGaugeId(id) {
        return _gaugeIds.indexOf(id) >= 0;
    }
    function _setGaugeExpanded(id, on) {
        _saveExpanded(id, on);
    }

    // ── Expand / collapse all (header button in FullView.qml) ────────────
    // Cards that can be expanded right now: cards mode only, the ones shown in
    // widgetDetailsOrder, and not the AQI / pollen / space weather cards whose
    // sub-items are all switched off (their chevron is hidden, so expanding
    // them would only show an empty gauge).
    function _isExpandableCard(id) {
        if (isList)
            return false;
        switch (id) {
        case "suntimes":
        case "moonphase":
        case "wind":
        case "pressure":
        case "alerts":
        case "datetime":
            return true;
        case "airquality":
            return _anyAqiVisible();
        case "pollen":
            return _anyPollenVisible();
        case "spaceweather":
            return _anySwVisible();
        }
        return _isGaugeId(id);
    }
    function _cardExpanded(id) {
        switch (id) {
        case "suntimes":
            return _sunExpanded;
        case "moonphase":
            return _moonExpanded;
        case "wind":
            return _windExpanded;
        case "pressure":
            return _pressureExpanded;
        case "alerts":
            return _alertsExpanded;
        case "airquality":
            return _aqiExpanded;
        case "pollen":
            return _pollenExpanded;
        case "spaceweather":
            return _swExpanded;
        case "datetime":
            return _dtExpanded;
        }
        return _gaugeExpanded[id] === true;
    }
    // Sets the property behind a card. The gauge cards have none: they are
    // read straight from the persisted map (see _gaugeExpanded).
    function _setCardProperty(id, on) {
        switch (id) {
        case "suntimes":
            _sunExpanded = on;
            break;
        case "moonphase":
            _moonExpanded = on;
            break;
        case "wind":
            _windExpanded = on;
            break;
        case "pressure":
            _pressureExpanded = on;
            break;
        case "alerts":
            _alertsExpanded = on;
            break;
        case "airquality":
            _aqiExpanded = on;
            break;
        case "pollen":
            _pollenExpanded = on;
            break;
        case "spaceweather":
            _swExpanded = on;
            break;
        case "datetime":
            _dtExpanded = on;
            break;
        }
    }

    readonly property var _expandableIds: detailIds.filter(function (id) {
        return root._isExpandableCard(id);
    })
    /** The header button is only offered when there is something to toggle. */
    readonly property bool canToggleAll: hasData && _expandableIds.length > 0
    /** True when every expandable card is open (the button then collapses). */
    readonly property bool allExpanded: {
        var ids = _expandableIds;
        if (ids.length === 0)
            return false;
        for (var i = 0; i < ids.length; i++) {
            if (!_cardExpanded(ids[i]))
                return false;
        }
        return true;
    }

    function setAllExpanded(on) {
        var ids = _expandableIds;
        if (ids.length === 0)
            return;
        // One write to the persisted map instead of one per card. The property
        // handlers (on_XExpandedChanged -> _saveExpanded) then find the value
        // already stored and skip their own write.
        var m = {};
        try {
            m = JSON.parse(Plasmoid.configuration.detailsExpandedCards || "{}") || {};
        } catch (e) {
            m = {};
        }
        for (var i = 0; i < ids.length; i++)
            m[ids[i]] = on;
        Plasmoid.configuration.detailsExpandedCards = JSON.stringify(m);
        for (var j = 0; j < ids.length; j++)
            _setCardProperty(ids[j], on);
    }
    function toggleAllExpanded() {
        setAllExpanded(!allExpanded);
    }

    /** Metric the gauge shows (metric units; the JS converts for display). */
    function _gaugeValue(id) {
        var w = weatherRoot;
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
        var w = weatherRoot;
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
            return FeelsLikeGauge.info(v, isDark);
        case "humidity":
            return HumidityGauge.info(v, isDark);
        case "dewpoint":
            return DewPointGauge.info(v, isDark);
        case "visibility":
            return VisibilityGauge.info(v, isDark);
        case "preciprate":
            return PrecipGauge.info(v, isDark);
        case "precipsum":
            return PrecipSumGauge.info(v, isDark);
        case "uvindex":
            return UvGauge.info(v, isDark);
        case "snowcover":
            return SnowGauge.info(v, isDark);
        }
        return {
            key: "",
            color: root.accentFor(id)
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
        var s = root.weatherRoot ? root.weatherRoot.pressureSamples : null;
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
        var w = weatherRoot;
        if (!w)
            return "";
        if (id === "feelslike" || id === "dewpoint")
            return isNaN(w.temperatureC) ? "" : i18n("Air %1", w.tempValue(w.temperatureC));
        if (id === "uvindex") {
            var pk = _gaugeValue2("uvindex");
            return isNaN(pk) ? "" : i18n("Peak %1", (Math.round(pk * 10) / 10).toString());
        }
        return "";
    }
    property int _currentAlertIndex: 0

    /** Pressure card pages: 0 = sea level, 1 = station (ground level). The page is the persisted
     *  setting Plasmoid.configuration.pressureMode (also set in Settings -> Appearance -> Misc), so
     *  the collapsed arrows, the expanded dots and the settings all show and change the same thing,
     *  and the choice is kept across restarts. */
    function _setPressureStationMode(on) {
        Plasmoid.configuration.pressureMode = on ? "station" : "sea";
    }

    readonly property int regularCardHeight: Plasmoid.configuration.widgetCardsHeightAuto ? 30 : (Plasmoid.configuration.widgetCardsHeight || 30)

    // ── Resolved icons base URL ───────────────────────────────────────────
    readonly property string iconsBaseDir: Qt.resolvedUrl("../../icons/")

    // ── Icon resolution via IconResolver ──────────────────────────────────
    /** Returns a saved custom icon name for the given item, or "".
     *  Delegates to ConfigUtils.parseConfigMap() - single source of truth. */
    function getDetailsCustomIcon(itemId) {
        var m = ConfigUtils.parseConfigMap(Plasmoid.configuration.widgetDetailsCustomIcons || "");
        return (itemId in m) ? m[itemId] : "";
    }
    /** Resolves an icon for the given detail card ID */
    function resolveIcon(itemId) {
        if (root.iconTheme === "kde") {
            var custom = getDetailsCustomIcon(itemId);
            if (custom.length > 0)
                return {
                    type: "kde",
                    source: custom,
                    svgFallback: "",
                    isMask: false
                };
        }
        return IconResolver.resolve(itemId, root.iconSize, root.iconsBaseDir, root.iconTheme);
    }
    /** Resolves the current moon phase icon */
    function resolveMoonPhaseIcon() {
        void (root._nowTick);
        var stem = Moon.moonPhaseSvgStem(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
        // Always use bundled SVG for moon phase (flat-color for KDE theme)
        var theme = (root.iconTheme === "kde") ? "flat-color" : root.iconTheme;
        return IconResolver.resolveMoonPhase(stem, root.iconSize, root.iconsBaseDir, theme);
    }
    /** Resolves the wind icon - meteocons compass when dynamic, otherwise static.
     *  Preserves the KDE-theme custom icon path from resolveIcon(). */
    function resolveWindIcon() {
        if (root.iconTheme === "kde") {
            var custom = getDetailsCustomIcon("wind");
            if (custom.length > 0)
                return {
                    type: "kde",
                    source: custom,
                    svgFallback: "",
                    isMask: false
                };
        }
        return IconResolver.resolveWindDirection(W.windDirectionCompassStem(root.weatherRoot ? root.weatherRoot.windDirection : NaN), root.iconSize, root.iconsBaseDir, root.iconTheme);
    }
    function accentFor(id) {
        return ({
                feelslike: root.accentWarm,
                humidity: root.accentBlue,
                pressure: root.accentTeal,
                wind: root.accentBlue,
                suntimes: root.accentGold,
                dewpoint: root.accentTeal,
                visibility: root.themeTextColor,
                moonphase: root.accentViolet,
                condition: root.themeTextColor,
                preciprate: root.accentBlue,
                precipsum: root.accentBlue,
                uvindex: root.accentOrange,
                airquality: root.accentTeal,
                pollen: root.accentGold,
                spaceweather: root.accentViolet,
                alerts: root.accentOrange,
                snowcover: root.accentBlue,
                datetime: root.accentGold
            })[id] || root.accentBlue;
    }

    // When the icon theme is symbolic, icons should render monochrome (textColor).
    // Accent colours are only applied for non-mask themes (flat-color, 3d-oxygen, kde).
    function iconColorFor(c) {
        return (root.iconTheme === "symbolic") ? root.themeTextColor : c;
    }
    function labelFor(id) {
        return ({
                feelslike: i18n("Feels Like"),
                humidity: i18n("Humidity"),
                pressure: i18n("Pressure"),
                wind: i18n("Wind"),
                suntimes: i18n("Sunrise/Sunset"),
                dewpoint: i18n("Dew Point"),
                visibility: i18n("Visibility"),
                moonphase: i18n("Moon"),
                condition: i18n("Condition"),
                preciprate: i18n("Precipitation"),
                precipsum: i18n("Precipitation Sum"),
                uvindex: i18n("UV Index"),
                airquality: i18n("Air Quality"),
                pollen: i18n("Pollen"),
                spaceweather: i18n("Space Weather"),
                alerts: i18n("Alerts"),
                snowcover: i18n("Snow Cover"),
                datetime: i18n("Date / Time")
            })[id] || id;
    }

    // List of detail IDs in configured order
    readonly property var detailIds: (Plasmoid.configuration.widgetDetailsOrder || "feelslike;humidity;pressure;wind;suntimes;dewpoint;visibility;moonphase").split(";").map(s => s.trim()).filter(s => s.length > 0)

    // Cached row layout - only rebuilds when detailIds or isList changes,
    // not on every weatherRoot property update.
    readonly property var _cachedRows: buildRows()

    // Per-detail cached values computed at root level.
    // Each card delegate uses _detailValue(id) which reads one of these root properties,
    // so each card only subscribes to its own relevant property - not the full switch.
    readonly property string _dvFeelslike: weatherRoot ? weatherRoot.tempValue(weatherRoot.apparentC) : "--"
    readonly property string _dvHumidity: weatherRoot && !isNaN(weatherRoot.humidityPercent) ? Math.round(weatherRoot.humidityPercent) + "%" : "--"
    readonly property string _dvPressure: weatherRoot ? weatherRoot.pressureValue(weatherRoot.pressureHpa) : "--"
    readonly property string _dvDewpoint: weatherRoot ? weatherRoot.tempValue(weatherRoot.dewPointC) : "--"
    readonly property string _dvVisibility: weatherRoot ? weatherRoot.visibilityValue(weatherRoot.visibilityKm) : "--"
    // _dvCondition depends on isNightTime(), which internally calls new
    // Date() (see suntimesCard._isNight further down for the full
    // writeup) - so, like _isNight, this must be a plain property
    // recomputed on a timer and on weatherRoot signals, NOT a readonly
    // binding, or the day/night wording here goes stale until weatherCode
    // next happens to change value.
    property string _dvCondition: "--"
    readonly property string _dvPreciprate: weatherRoot ? weatherRoot.precipValue(weatherRoot.precipMmh) : "--"
    readonly property string _dvPrecipsum: weatherRoot ? weatherRoot.precipSumText(weatherRoot.precipSumMm) : "--"
    readonly property string _dvUvindex: weatherRoot ? weatherRoot.uvIndexText(weatherRoot.uvIndex) : "--"
    readonly property string _dvAirquality: weatherRoot ? weatherRoot.airQualityText() : "--"
    readonly property string _dvPollen: weatherRoot ? weatherRoot.pollenText() : "--"
    readonly property string _dvSpaceweather: weatherRoot ? weatherRoot.spaceWeatherText() : "--"
    readonly property string _dvAlerts: weatherRoot ? weatherRoot.alertsText() : "--"
    readonly property string _dvSnowcover: weatherRoot ? weatherRoot.snowDepthText(weatherRoot.snowDepthCm) : "--"
    function _updateDvCondition() {
        _dvCondition = weatherRoot ? weatherRoot.weatherCodeToText(weatherRoot.weatherCode, weatherRoot.isNightTime()) : "--";
    }
    Component.onCompleted: _updateDvCondition()
    Timer {
        interval: 60000
        running: root.detailIds.indexOf("condition") >= 0
        repeat: true
        triggeredOnStart: true
        onTriggered: root._updateDvCondition()
    }
    Connections {
        target: root.weatherRoot
        // Same two triggers suntimesCard uses: a full data refresh, and the
        // separate is_day signal path - so "condition" catches up promptly
        // instead of waiting for the 60s timer or for weatherCode to change.
        function onWeatherDataChanged() {
            root._updateDvCondition();
        }
        function onIsDayChanged() {
            root._updateDvCondition();
        }
    }

    property int _dateTimeTick: 0
    Timer {
        interval: 60000
        running: root.detailIds.indexOf("datetime") >= 0
        repeat: true
        onTriggered: root._dateTimeTick++
    }
    readonly property string _dvDatetime: {
        var _ = root._dateTimeTick;
        if (!weatherRoot)
            return "--";
        return weatherRoot.formatDateTimeNow(false);
    }

    function _detailValue(id) {
        switch (id) {
        case "feelslike":
            return _dvFeelslike;
        case "humidity":
            return _dvHumidity;
        case "pressure":
            return _dvPressure;
        case "dewpoint":
            return _dvDewpoint;
        case "visibility":
            return _dvVisibility;
        case "condition":
            return _dvCondition;
        case "preciprate":
            return _dvPreciprate;
        case "precipsum":
            return _dvPrecipsum;
        case "uvindex":
            return _dvUvindex;
        case "airquality":
            return _dvAirquality;
        case "pollen":
            return _dvPollen;
        case "spaceweather":
            return _dvSpaceweather;
        case "alerts":
            return _dvAlerts;
        case "snowcover":
            return _dvSnowcover;
        case "datetime":
            return _dvDatetime;
        default:
            return "--";
        }
    }

    // AQI computed once at root level - not per-delegate - to avoid
    // re-running AQI lookups and building pollutants array N times.
    readonly property var aqiRootDisplays: weatherRoot ? (weatherRoot.aqiData, weatherRoot.airQualityDisplays()) : []
    readonly property var aqiRootPollutants: {
        if (!weatherRoot)
            return [];
        var r = weatherRoot;
        return [
            {
                key: "pm2_5",
                value: r.aqiPm2_5(),
                si: AQI.subIndex("pm2_5", r.aqiPm2_5())
            },
            {
                key: "pm10",
                value: r.aqiPm10(),
                si: AQI.subIndex("pm10", r.aqiPm10())
            },
            {
                key: "no2",
                value: r.aqiNo2(),
                si: AQI.subIndex("no2", r.aqiNo2())
            },
            {
                key: "o3",
                value: r.aqiO3(),
                si: AQI.subIndex("o3", r.aqiO3())
            },
            {
                key: "so2",
                value: r.aqiSo2(),
                si: AQI.subIndex("so2", r.aqiSo2())
            },
            {
                key: "co",
                value: r.aqiCo(),
                si: AQI.subIndex("co", r.aqiCo())
            }
        ];
    }

    // Pollen computed once at root level - not per-delegate - to avoid
    // re-running filter() N times (once per card) on every pollenData write.
    readonly property var pollenEntries: {
        var pd = weatherRoot ? weatherRoot.pollenData : null;
        if (!pd)
            return [];
        return pd.filter(function (p) {
            return !isNaN(p.value);
        });
    }
    readonly property var pollenDominant: {
        var best = null;
        for (var i = 0; i < pollenEntries.length; i++) {
            if (!best || pollenEntries[i].value > best.value)
                best = pollenEntries[i];
        }
        return best;
    }

    // Per-item icon visibility map - delegates to ConfigUtils.parseBoolMap()
    readonly property var iconShowMap: ConfigUtils.parseBoolMap(Plasmoid.configuration.widgetDetailsItemIcons || "")
    function showIconFor(itemId) {
        return (itemId in iconShowMap) ? iconShowMap[itemId] : true;
    }

    // Build rows: each row is an array of 1 or 2 IDs.
    function buildRows() {
        var rows = [];
        var i = 0;
        if (root.isList) {
            while (i < detailIds.length) {
                rows.push([detailIds[i]]);
                i++;
            }
        } else {
            while (i < detailIds.length) {
                if (i + 1 < detailIds.length) {
                    rows.push([detailIds[i], detailIds[i + 1]]);
                    i += 2;
                } else {
                    rows.push([detailIds[i]]);
                    i++;
                }
            }
        }
        return rows;
    }

    // ── empty state ───────────────────────────────────────────────────────
    Label {
        id: emptyLabel
        anchors.centerIn: parent
        visible: !root.hasData
        text: (weatherRoot && weatherRoot.loading) ? i18n("Loading details…") : i18n("No details data")
        color: root.themeTextColor
        opacity: 0.4
        font: weatherRoot ? weatherRoot.wf(12, false) : Qt.font({})
    }

    // ── UI when data exists ───────────────────────────────────────────────
    // Flickable instead of ScrollView: styled ScrollViews (e.g. KDE Union) pad the
    // view by scrollbar size, which created a binding loop on bottomPadding (and a
    // crash in plasmawindowed). Attached ScrollBars on a Flickable overlay the
    // content, so there is no style padding to loop on (see _showGap below for the
    // gap that keeps the cards clear of the vertical bar).
    Flickable {
        id: detailsScroll
        anchors.fill: parent
        clip: true
        visible: root.hasData
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: detailsColumn.width
        contentHeight: detailsColumn.height

        ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
        }
        ScrollBar.horizontal: ScrollBar {
            policy: ScrollBar.AsNeeded
        }

        // The vertical scrollbar overlays the right edge, so when the content is
        // taller than the view the cards leave room for it (same 24 px as the
        // History tab); when everything fits they use the full width.
        //
        // Rule: gap <=> contentHeight > height (exactly when the bar is shown).
        // It is set from the handlers below rather than bound, and card heights
        // are computed from the full-width card size (see _refScale), so adding
        // the gap cannot change the content height and flip the rule back.
        // The flip guard is only a safety net: if the state still flip-flops it
        // keeps the gap on for a moment, then re-evaluates.
        readonly property real _scrollBarGap: 24
        property bool _showGap: false
        property int _gapFlips: 0
        property bool _gapLocked: false

        function _updateGap() {
            if (_gapLocked || height <= 0)
                return;
            var want = contentHeight > height;
            if (want === _showGap)
                return;
            if (_gapFlips >= 3) {
                _showGap = true;
                _gapLocked = true;
                _gapFlipReset.restart();
                return;
            }
            _gapFlips++;
            _gapFlipReset.restart();
            _showGap = want;
        }
        Timer {
            id: _gapFlipReset
            interval: 600
            onTriggered: {
                detailsScroll._gapFlips = 0;
                if (detailsScroll._gapLocked) {
                    detailsScroll._gapLocked = false;
                    detailsScroll._updateGap();
                }
            }
        }
        onContentHeightChanged: _updateGap()
        onHeightChanged: _updateGap()
        Component.onCompleted: _updateGap()

        Column {
            id: detailsColumn
            width: Math.max(detailsScroll.width - (detailsScroll._showGap ? detailsScroll._scrollBarGap : 0), 560)
            // Card width as it would be WITHOUT the scrollbar gap: card heights use
            // it so showing/hiding the gap never changes the content height.
            readonly property real _refScale: Math.max(detailsScroll.width, 560) / width
            spacing: root.isList ? 0 : 8
            // Clear the horizontal scrollbar when the content is wider than the view
            // (compares widths only, so it cannot loop with the vertical bar).
            bottomPadding: width > detailsScroll.width ? 16 : 4

            Repeater {
                model: root._cachedRows

                delegate: RowLayout {
                    id: rowItem
                    required property var modelData   // array of 1 or 2 IDs
                    width: parent.width
                    spacing: root.isList ? 0 : 8

                    Repeater {
                        model: rowItem.modelData

                        delegate: Rectangle {
                            id: card
                            required property string modelData   // the detail ID

                            // Card height
                            readonly property bool isExpandedCard: card.modelData === "suntimes" || card.modelData === "moonphase" || (card.modelData === "alerts" && (!root.isList || (weatherRoot && weatherRoot.weatherAlerts && weatherRoot.weatherAlerts.length > 1))) || card.modelData === "airquality" || card.modelData === "pollen" || card.modelData === "spaceweather" || (card.modelData === "datetime" && !root.isList) || ((card.modelData === "wind" || card.modelData === "pressure") && !root.isList) || (!root.isList && root._isGaugeId(card.modelData))
                            // suntimes and moonphase: height scales with card width
                            // so the arc grows when the widget is stretched.
                            readonly property int autoHeight: {
                                var arcLikeHeight = Plasmoid.configuration.widgetExpandedCardsHeightAuto ? Math.max(165, Math.round(card.width * detailsColumn._refScale * 0.55)) : Plasmoid.configuration.widgetExpandedCardsHeight;
                                if (card.modelData === "alerts") {
                                    var n = weatherRoot ? (weatherRoot.weatherAlerts || []).length : 0;
                                    if (root.isList && n <= 1)
                                        return 30;
                                    return arcLikeHeight;
                                }
                                if (card.modelData === "airquality")
                                    return arcLikeHeight;
                                if (card.modelData === "pollen") {
                                    return arcLikeHeight;
                                }
                                if (card.modelData === "spaceweather")
                                    return arcLikeHeight;
                                if (card.modelData === "suntimes" || card.modelData === "moonphase" || card.modelData === "datetime")
                                    return arcLikeHeight;
                                if (card.modelData === "wind" || card.modelData === "pressure")
                                    return arcLikeHeight;
                                if (root._isGaugeId(card.modelData) && !root.isList)
                                    return arcLikeHeight;
                                if (isExpandedCard)
                                    return 80;
                                return 30;  // ← adjust this value to change regular card height
                            }
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignTop
                            // List mode: compact fixed height; Cards mode: auto or manual
                            // Arc cards animate between expanded (arc view) and
                            // collapsed (compact header-only row, ~44 px).
                            readonly property bool _isArcExpanded: {
                                if (!card.isExpandedCard)
                                    return true;
                                if (card.modelData === "suntimes")
                                    return root._sunExpanded;
                                if (card.modelData === "moonphase")
                                    return root._moonExpanded;
                                if (card.modelData === "wind")
                                    return root._windExpanded;
                                if (card.modelData === "pressure")
                                    return root._pressureExpanded;
                                if (card.modelData === "alerts")
                                    return root._alertsExpanded;
                                if (card.modelData === "airquality")
                                    return root._aqiExpanded;
                                if (card.modelData === "pollen")
                                    return root._pollenExpanded;
                                if (card.modelData === "spaceweather")
                                    return root._swExpanded;
                                if (card.modelData === "datetime")
                                    return root._dtExpanded;
                                if (root._isGaugeId(card.modelData))
                                    return root._gaugeExpanded[card.modelData] === true;
                                return true;
                            }
                            Layout.preferredHeight: root.isList ? (card.isExpandedCard ? 44 : 38) : (card.isExpandedCard ? (card._isArcExpanded ? autoHeight : root.regularCardHeight) : (Plasmoid.configuration.widgetCardsHeightAuto ? autoHeight : Plasmoid.configuration.widgetCardsHeight))
                            Behavior on Layout.preferredHeight {
                                NumberAnimation {
                                    duration: 200
                                    easing.type: Easing.InOutQuad
                                }
                            }
                            radius: root.isList ? 0 : 10
                            // List mode: no card background - just a flat row
                            color: root.isList ? "transparent" : root.cardBg
                            border.color: root.isList ? "transparent" : root.cardBorder
                            border.width: root.isList ? 0 : 1

                            // ── Separator line shown in list mode ─────────────────
                            Rectangle {
                                visible: root.isList
                                anchors.bottom: parent.bottom
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 6
                                anchors.rightMargin: 6
                                height: 1
                                color: Qt.rgba(root.themeTextColor.r, root.themeTextColor.g, root.themeTextColor.b, 0.10)
                            }

                            // Standard item: single row
                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                spacing: 8
                                visible: !card.isExpandedCard && card.modelData !== "wind" && !(card.modelData === "alerts" && weatherRoot && weatherRoot.weatherAlerts && weatherRoot.weatherAlerts.length > 0) && card.modelData !== "airquality" && card.modelData !== "pollen" && card.modelData !== "spaceweather" && card.modelData !== "datetime"

                                WeatherIcon {
                                    iconInfo: root.showIconFor(card.modelData) ? root.resolveIcon(card.modelData) : null
                                    iconSize: root.iconSize
                                    iconColor: root.iconColorFor(root.accentFor(card.modelData))
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                // label (dim)
                                Label {
                                    text: root.labelFor(card.modelData) + ":"
                                    color: root.themeTextColor
                                    opacity: 0.55
                                    font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                                    elide: Text.ElideRight
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Item {
                                    Layout.fillWidth: true
                                }
                                // scalar value
                                Label {
                                    visible: card.modelData !== "wind"
                                    text: root._detailValue(card.modelData)
                                    color: root.valueColor
                                    font: weatherRoot ? weatherRoot.wf(13, true) : Qt.font({
                                        bold: true
                                    })
                                    Layout.alignment: Qt.AlignVCenter
                                }
                            }

                            // Wind special (icon + speed + arrow) - LIST MODE only.
                            // Cards mode uses the expandable compass card below.
                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                spacing: 8
                                visible: card.modelData === "wind" && root.isList

                                WeatherIcon {
                                    iconInfo: root.showIconFor("wind") ? root.resolveWindIcon() : null
                                    iconSize: root.iconSize
                                    iconColor: root.iconColorFor(root.accentFor("wind"))
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Label {
                                    text: root.labelFor("wind") + ":"
                                    color: root.themeTextColor
                                    opacity: 0.55
                                    font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Item {
                                    Layout.fillWidth: true
                                }
                                // Speed and arrow
                                RowLayout {
                                    visible: card.modelData === "wind"
                                    spacing: 6
                                    Label {
                                        text: weatherRoot ? weatherRoot.windValue(weatherRoot.windKmh) : "--"
                                        color: root.valueColor
                                        font: weatherRoot ? weatherRoot.wf(13, true) : Qt.font({
                                            bold: true
                                        })
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    Item {
                                        visible: weatherRoot && !isNaN(weatherRoot.windDirection)
                                        implicitWidth: root.iconSize
                                        implicitHeight: root.iconSize
                                        Layout.alignment: Qt.AlignVCenter
                                        Text {
                                            anchors.centerIn: parent
                                            text: W.windDirectionGlyph(weatherRoot.windDirection)
                                            font.family: wiFont.status === FontLoader.Ready ? wiFont.font.family : ""
                                            font.pixelSize: root.iconSize
                                            color: root.themeTextColor
                                        }
                                    }
                                }
                            } // RowLayout (standard)

                            // ── Wind compass (cards mode, expandable) ─────────────
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "wind" && !root.isList
                                sourceComponent: WindCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── Pressure gauge (cards mode, expandable) ───────────
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "pressure" && !root.isList
                                sourceComponent: PressureCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── Expandable gauges (cards mode) ────────────────────
                            // Feels like / humidity / dew point / visibility / precipitation /
                            // precipitation sum / UV index / snow cover. One Loader, built only
                            // for these card types (see the pressure note above). Collapsed it
                            // looks like the regular row plus a chevron; expanded it hosts the
                            // shared ExpandedGauge, drawn by js/<name>Gauge.js.
                            Loader {
                                anchors.fill: parent
                                active: !root.isList && root._isGaugeId(card.modelData)
                                sourceComponent: GaugeCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── Air Quality display ──────────────────────────────────
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "airquality"
                                sourceComponent: AqiCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── Pollen display ──────────────────────────────────────
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "pollen"
                                sourceComponent: PollenCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── Space Weather display ────────────────────────────────
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "spaceweather"
                                sourceComponent: SpaceWeatherCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── Alerts display ──────────────────────────────────────
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "alerts" && weatherRoot && (!root.isList || (weatherRoot.weatherAlerts && weatherRoot.weatherAlerts.length > 0))
                                sourceComponent: AlertsCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ═══════════════════════════════════════════════════════════════
                            // Date / Time - live clock + calendar card
                            // ═══════════════════════════════════════════════════════════════
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "datetime" && !root.isList
                                sourceComponent: DateTimeCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── LIST MODE: compact datetime row ──────────────────────────
                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                visible: card.modelData === "datetime" && root.isList
                                spacing: 8

                                WeatherIcon {
                                    iconInfo: root.showIconFor("datetime") ? root.resolveIcon("datetime") : null
                                    iconSize: root.iconSize
                                    iconColor: root.iconColorFor(root.accentFor("datetime"))
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Label {
                                    text: root.labelFor("datetime") + ":"
                                    color: root.themeTextColor
                                    opacity: 0.55
                                    font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                                    Layout.alignment: Qt.AlignVCenter
                                }
                                Item {
                                    Layout.fillWidth: true
                                }
                                Label {
                                    text: root._dvDatetime
                                    color: root.valueColor
                                    font: weatherRoot ? weatherRoot.wf(13, true) : Qt.font({
                                        bold: true
                                    })
                                    elide: Text.ElideRight
                                    Layout.alignment: Qt.AlignVCenter
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignRight
                                }
                            }

                            // ═══════════════════════════════════════════════════════════════
                            // Suntimes - animated sun/moon arc card
                            //
                            // DAY:   sun travels left→noon→right   (warm gold palette)
                            // NIGHT: moon travels right→midnight→left  (cool blue palette)
                            //        stars appear; bottom row flips: sunset left, sunrise right
                            //
                            // ═════════════════════════════════════════════════════════════════
                            // Suntimes - animated sun/moon arc card
                            //
                            // DAY:   sun travels left→noon→right   (warm gold palette)
                            // NIGHT: moon travels right→midnight→left (cool pink/violet palette)
                            //        stars appear in sky; bottom row flips labels
                            //
                            // _isNight is driven by an explicit _updateProg() function - NOT
                            // a QML binding - because QML bindings only re-evaluate when their
                            // declared QML dependencies change.  new Date() inside a JS call is
                            // NOT a QML dependency, so a binding would freeze at the value it
                            // had when sunrise/sunset strings last changed, making night mode
                            // never trigger after the widget first loads with daytime data.
                            // ═════════════════════════════════════════════════════════════════
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "suntimes" && !root.isList
                                sourceComponent: SunTimesCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── LIST MODE: compact sunrise/sunset row ─────────────
                            // Direct child of card Rectangle - never hidden by arc Item
                            SunTimesListRow {
                                view: root
                                cardItem: card
                            }

                            // ═══════════════════════════════════════════════════════════════
                            // Moon Phase - animated arc card
                            //
                            // The moon travels clockwise from left (moonrise) → top (transit)
                            // → right (moonset), exactly mirroring the sun arc architecture.
                            // The body is a phase-accurate crescent/full/new disc.
                            // Stars are always shown in the background.
                            // Bottom row: [↑ moonrise] [phase name · illumination%] [↓ moonset]
                            // ═══════════════════════════════════════════════════════════════
                            // Built only for its own card type - a dormant twin of every heavy
                            // section in every card multiplied item count ~9x and froze the details tab.
                            Loader {
                                anchors.fill: parent
                                active: card.modelData === "moonphase" && !root.isList
                                sourceComponent: MoonCard {
                                    view: root
                                    cardItem: card
                                }
                            }

                            // ── LIST MODE: compact moon phase row ─────────────────
                            // Direct child of card Rectangle - never hidden by arc Item
                            MoonListRow {
                                view: root
                                cardItem: card
                            }
                        } // Rectangle (card)
                    } // Repeater (items)

                    // spacer for odd rows
                    Item {
                        Layout.fillWidth: true
                        visible: rowItem.modelData.length === 1 && !root.isList
                    }
                } // RowLayout (row)
            } // Repeater (rows)
        } // Column
    } // ScrollView

    // Keep duration units translatable; the JS arc helpers return literal h/m.
    function durationText(totalMins) {
        if (!isFinite(totalMins))
            return "--";
        if (totalMins <= 0)
            return i18n("%1m", 0);
        var h = Math.floor(totalMins / 60);
        var m = totalMins % 60;
        if (h === 0)
            return i18n("%1m", m);
        if (m === 0)
            return i18n("%1h", h);
        return i18n("%1h %2m", h, m);
    }
}
