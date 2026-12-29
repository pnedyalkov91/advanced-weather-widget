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
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

import "../js/core/weather.js" as W
import "../js/astronomy/moonphase.js" as Moon
import "../js/astronomy/moonpath.js" as MoonPath
import "../js/astronomy/sunpath.js" as SunPath
import "../js/astronomy/suncalc.js" as SC
import "../js/core/iconResolver.js" as IconResolver
import "../js/core/configUtils.js" as ConfigUtils
import "../js/environment/airQuality.js" as AQI
import "../js/environment/pollen.js" as Pollen
import "../components"
import "details"
import "forecast"
import "../store"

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

    // Every card rises, grows a little and fades in, one place after the other (CardEntrance). It plays when
    // the view is built, when the Details tab is shown again (replayEntrance) and when the first data arrives.
    // Off with the Forecast animations switch (forecastAnimations) or when the desktop has animations off.
    readonly property bool animationsEnabled: Cfg.of(Plasmoid.id).forecastAnimations !== false && Kirigami.Units.longDuration > 0
    readonly property int _motionMs: Math.round(Kirigami.Units.veryLongDuration * 0.9)
    property int dealRun: 0
    function replayEntrance() {
        dealRun++;
    }
    onHasDataChanged: if (hasData)
        Qt.callLater(root.replayEntrance)

    // ── Edit mode (pencil button in the popup header) ────────────────────
    // The cards give way to details/DetailsLayoutEditor.qml, where they are moved, removed
    // and added. They are built again, with their entrance, when editing ends.
    property bool editMode: false
    onVisibleChanged: if (!visible)
        editMode = false
    Connections {
        target: root.weatherRoot
        ignoreUnknownSignals: true
        function onExpandedChanged() {
            if (!root.weatherRoot.expanded)
                root.editMode = false;
        }
    }

    // Implicit height based on content (ScrollView's contentHeight) or empty label
    implicitHeight: Math.max(editMode && editorLoader.item ? editorLoader.item.implicitHeight : (hasData ? detailsScroll.contentHeight : (emptyLabel.implicitHeight + 40)), 50)

    // Font for weather icons
    FontLoader {
        id: wiFont
        source: Qt.resolvedUrl("../../fonts/weathericons-regular-webfont.ttf")
    }
    // Handed to the extracted card components (an id is not reachable through `view`)
    readonly property var wiFontLoader: wiFont

    // ── Icon size from configuration ──────────────────────────────────────
    readonly property int iconSize: Cfg.of(Plasmoid.id).widgetIconSize || 16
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
        var t = Cfg.of(Plasmoid.id).widgetIconTheme || "symbolic";
        return (t === "wi-font") ? "symbolic" : t;
    }
    readonly property int iconSz: iconSize
    readonly property bool isList: (Cfg.of(Plasmoid.id).widgetDetailsLayout || "cards2") === "list"
    readonly property string sunTimesMode: Cfg.of(Plasmoid.id).widgetSunTimesMode || "both"
    readonly property string moonMode: Cfg.of(Plasmoid.id).widgetMoonMode || "full"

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
        var itemsStr = Cfg.of(Plasmoid.id).aqiExpandedItems;
        if (itemsStr === undefined || itemsStr === null)
            return ["pm2_5", "pm10", "no2", "o3", "so2", "co"].indexOf(key) >= 0;
        return itemsStr.split(",").indexOf(key) >= 0;
    }
    function _pollenItemVisible(key) {
        var itemsStr = Cfg.of(Plasmoid.id).pollenExpandedItems;
        if (itemsStr === undefined || itemsStr === null)
            return Pollen.isKey(key);
        var on = itemsStr.split(",");
        return Pollen.switchesFor(key).some(function (k) {
            return on.indexOf(k) >= 0;
        });
    }
    function _swItemVisible(key) {
        var itemsStr = Cfg.of(Plasmoid.id).spaceWeatherExpandedItems;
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

    // ── Parts of a card the user switched off (the options of an item in Settings) ──
    // "item.part" separated by commas; a part that is not listed is shown.
    readonly property var hiddenParts: {
        var out = {};
        String(Cfg.of(Plasmoid.id).detailsHiddenParts || "").split(",").forEach(function (token) {
            if (token)
                out[token] = true;
        });
        return out;
    }
    function partShown(id, part) {
        return hiddenParts[id + "." + part] !== true;
    }
    // how many past days the table of "Recent Days" shows (today comes on top)
    readonly property int pastDays: Math.max(2, Math.min(7, Cfg.of(Plasmoid.id).detailsPastDays || 5))
    /** The Date / Time value: date, time or both. */
    function dateTimeText() {
        if (!weatherRoot)
            return "--";
        var date = partShown("datetime", "date");
        var time = partShown("datetime", "time");
        if (date === time)
            return weatherRoot.formatDateTimeNow(false);
        return date ? weatherRoot.formatDateObj(new Date(), false) : weatherRoot.formatTimeObj(new Date());
    }

    // Auto-collapse expanded cards when their sub-items are all disabled
    Connections {
        target: Cfg.of(Plasmoid.id)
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
    // lives in Cfg.of(Plasmoid.id).detailsExpandedCards: a JSON map
    // { cardId: bool }. A card with no entry keeps its default below.
    function _loadExpanded(id, def) {
        try {
            var m = JSON.parse(Cfg.of(Plasmoid.id).detailsExpandedCards || "{}");
            if (m && typeof m[id] === "boolean")
                return m[id];
        } catch (e) {}
        return def;
    }
    function _saveExpanded(id, on) {
        var m = {};
        try {
            m = JSON.parse(Cfg.of(Plasmoid.id).detailsExpandedCards || "{}") || {};
        } catch (e) {
            m = {};
        }
        if (m[id] === on)
            return;
        m[id] = on;
        Cfg.of(Plasmoid.id).detailsExpandedCards = JSON.stringify(m);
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
            var m = JSON.parse(Cfg.of(Plasmoid.id).detailsExpandedCards || "{}");
            return (m && typeof m === "object") ? m : {};
        } catch (e) {
            return {};
        }
    }
    // Next Rain / Best Time Outside / Recent Days: expandable cards with their own content
    // (details/OutlookCard.qml); which are open is kept like for the gauge cards.
    readonly property var _outlookIds: ["nextrain", "outside", "yesterday"]
    function _isOutlookId(id) {
        return _outlookIds.indexOf(id) >= 0;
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
        return _isGaugeId(id) || _isOutlookId(id);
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
    readonly property bool canToggleAll: hasData && !editMode && _expandableIds.length > 0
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
            m = JSON.parse(Cfg.of(Plasmoid.id).detailsExpandedCards || "{}") || {};
        } catch (e) {
            m = {};
        }
        for (var i = 0; i < ids.length; i++)
            m[ids[i]] = on;
        Cfg.of(Plasmoid.id).detailsExpandedCards = JSON.stringify(m);
        for (var j = 0; j < ids.length; j++)
            _setCardProperty(ids[j], on);
    }
    function toggleAllExpanded() {
        setAllExpanded(!allExpanded);
    }

    // ── Pages of a card (wind: gusts, ...) ───────────────────────────────
    // The pages are built in details/DetailPages.qml. Which one a card is on is kept by key (not by
    // number, a page may be missing for a while) in Cfg.of(Plasmoid.id).detailsCardPages.
    OutlookData {
        id: outlookImpl
        view: root
    }
    readonly property alias outlook: outlookImpl
    DetailPages {
        id: detailPagesImpl
        view: root
    }
    readonly property var pageMap: detailPagesImpl.pages
    readonly property var _savedPages: {
        try {
            var m = JSON.parse(Cfg.of(Plasmoid.id).detailsCardPages || "{}");
            return (m && typeof m === "object") ? m : {};
        } catch (e) {
            return {};
        }
    }
    function pageCountFor(id) {
        var p = pageMap[id];
        return p ? p.length : 1;
    }
    function pageIndexFor(id) {
        var p = pageMap[id];
        if (p) {
            for (var i = 1; i < p.length; i++)
                if (p[i].key === _savedPages[id])
                    return i;
        }
        return 0;
    }
    /** The extra page a card is on, or null while it shows its own value. */
    function extraPage(id) {
        var i = pageIndexFor(id);
        return i > 0 ? pageMap[id][i] : null;
    }
    function setPageIndex(id, index) {
        var p = pageMap[id];
        if (!p || index < 0 || index >= p.length)
            return;
        var m = Object.assign({}, _savedPages);
        m[id] = p[index].key;
        Cfg.of(Plasmoid.id).detailsCardPages = JSON.stringify(m);
    }

    // Values, bands and texts of the gauge, wind and pressure cards (views/details/GaugeHelpers.qml).
    GaugeHelpers {
        id: gaugeHelpersImpl
        view: root
    }
    readonly property var gaugeHelpers: gaugeHelpersImpl
    property int _currentAlertIndex: 0

    /** Pressure card pages: 0 = sea level, 1 = station (ground level). The page is the persisted
     *  setting Cfg.of(Plasmoid.id).pressureMode (also set in Settings -> Appearance -> Misc), so
     *  the collapsed arrows, the expanded dots and the settings all show and change the same thing,
     *  and the choice is kept across restarts. */
    function _setPressureStationMode(on) {
        Cfg.of(Plasmoid.id).pressureMode = on ? "station" : "sea";
    }

    readonly property int regularCardHeight: Cfg.of(Plasmoid.id).widgetCardsHeightAuto ? 30 : (Cfg.of(Plasmoid.id).widgetCardsHeight || 30)

    // ── Resolved icons base URL ───────────────────────────────────────────
    readonly property string iconsBaseDir: Qt.resolvedUrl("../../icons/")

    // ── Icon resolution via IconResolver ──────────────────────────────────
    /** The icons the user chose, {itemId: icon name}; they win over every icon theme */
    readonly property var customIcons: ConfigUtils.parseConfigMap(Cfg.of(Plasmoid.id).widgetDetailsCustomIcons || "")
    function getDetailsCustomIcon(itemId) {
        return customIcons[itemId] || "";
    }
    /** Resolves an icon for the given detail card ID */
    function resolveIcon(itemId) {
        return IconResolver.resolveWithCustom(root.customIcons, itemId, root.iconSize, root.iconsBaseDir, root.iconTheme);
    }
    /** Resolves the current moon phase icon */
    function resolveMoonPhaseIcon() {
        void (root._nowTick);
        var stem = Moon.moonPhaseSvgStem(Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
        // Always use bundled SVG for moon phase (flat-color for KDE theme)
        var theme = (root.iconTheme === "kde") ? "flat-color" : root.iconTheme;
        return IconResolver.resolveMoonPhase(stem, root.iconSize, root.iconsBaseDir, theme);
    }
    /** Resolves the wind icon: the user's own, else the meteocons compass when
     *  dynamic, else the static one */
    function resolveWindIcon() {
        if (getDetailsCustomIcon("wind").length > 0)
            return resolveIcon("wind");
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
                datetime: root.accentGold,
                nextrain: root.accentBlue,
                outside: root.accentGold,
                yesterday: root.accentTeal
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
                datetime: i18n("Date / Time"),
                nextrain: i18n("Next Rain"),
                outside: i18n("Best Time Outside"),
                yesterday: i18n("Recent Days")
            })[id] || id;
    }

    // List of detail IDs in configured order
    readonly property var detailIds: (Cfg.of(Plasmoid.id).widgetDetailsOrder || "feelslike;humidity;pressure;wind;suntimes;dewpoint;visibility;moonphase").split(";").map(s => s.trim()).filter(s => s.length > 0)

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
        return root.dateTimeText();
    }

    function _detailValue(id) {
        switch (id) {
        case "nextrain":
            return outlookImpl.rainTexts.short;
        case "outside":
            // the first page; the other activities are pages of the card
            return outlookImpl.outsideTexts(outlookImpl.shownActivities[0]).short;
        case "yesterday":
            return outlookImpl.compareTexts.short;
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
    readonly property var iconShowMap: ConfigUtils.parseBoolMap(Cfg.of(Plasmoid.id).widgetDetailsItemIcons || "")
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
    PlasmaComponents3.Label {
        id: emptyLabel
        anchors.centerIn: parent
        visible: !root.hasData && !root.editMode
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
        visible: root.hasData && !root.editMode
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: detailsColumn.width
        contentHeight: detailsColumn.height

        PlasmaComponents3.ScrollBar.vertical: PlasmaComponents3.ScrollBar {
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }
        PlasmaComponents3.ScrollBar.horizontal: PlasmaComponents3.ScrollBar {
            policy: PlasmaComponents3.ScrollBar.AsNeeded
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
                model: root.editMode ? [] : root._cachedRows

                delegate: RowLayout {
                    id: rowItem
                    required property int index
                    required property var modelData   // array of 1 or 2 IDs
                    width: parent.width
                    spacing: root.isList ? 0 : 8

                    Repeater {
                        model: rowItem.modelData

                        delegate: Rectangle {
                            id: card
                            required property int index
                            required property string modelData   // the detail ID

                            // ── entrance: rises from below, grows from a slight shrink, fades in ──
                            opacity: stage.progress
                            transform: [
                                Translate {
                                    y: stage.dx
                                },
                                Scale {
                                    xScale: stage.s
                                    yScale: stage.s
                                    origin.x: card.width / 2
                                    origin.y: card.height / 2
                                }
                            ]
                            CardEntrance {
                                id: stage
                                // (the place of the card in the grid: two to a row, one in the list)
                                index: rowItem.index * (root.isList ? 1 : 2) + card.index
                                duration: root._motionMs
                                stagger: Math.round(root._motionMs * 0.14)
                                shift: root.isList ? 16 : 28
                                shrink: root.isList ? 1 : 0.9
                            }
                            // The cards in view take part; the rest are simply at rest (they are not seen coming)
                            function _deal() {
                                var top = detailsScroll.contentY;
                                var inView = rowItem.y < top + detailsScroll.height && rowItem.y + rowItem.height > top;
                                stage.start(inView && root.hasData, root.animationsEnabled);
                            }
                            // (hidden at once, so the card is not seen at rest for a frame before its row has a place)
                            Component.onCompleted: {
                                if (root.animationsEnabled && root.hasData)
                                    stage.progress = 0;
                                Qt.callLater(card._deal);
                            }
                            Connections {
                                target: root
                                function onDealRunChanged() {
                                    card._deal();
                                }
                            }

                            // Card height
                            readonly property bool isExpandedCard: card.modelData === "suntimes" || card.modelData === "moonphase" || (card.modelData === "alerts" && (!root.isList || (weatherRoot && weatherRoot.weatherAlerts && weatherRoot.weatherAlerts.length > 1))) || card.modelData === "airquality" || card.modelData === "pollen" || card.modelData === "spaceweather" || (card.modelData === "datetime" && !root.isList) || ((card.modelData === "wind" || card.modelData === "pressure") && !root.isList) || (!root.isList && (root._isGaugeId(card.modelData) || root._isOutlookId(card.modelData)))
                            // suntimes and moonphase: height scales with card width
                            // so the arc grows when the widget is stretched.
                            readonly property int autoHeight: {
                                var arcLikeHeight = Cfg.of(Plasmoid.id).widgetExpandedCardsHeightAuto ? Math.max(165, Math.round(card.width * detailsColumn._refScale * 0.55)) : Cfg.of(Plasmoid.id).widgetExpandedCardsHeight;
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
                                if (root._isOutlookId(card.modelData) && !root.isList)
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
                                if (root._isGaugeId(card.modelData) || root._isOutlookId(card.modelData))
                                    return root._gaugeExpanded[card.modelData] === true;
                                return true;
                            }
                            // The height the card comes to rest at; Layout.preferredHeight follows it, animated
                            readonly property real targetHeight: root.isList ? (card.isExpandedCard ? 44 : 38) : (card.isExpandedCard ? (card._isArcExpanded ? autoHeight : root.regularCardHeight) : (Cfg.of(Plasmoid.id).widgetCardsHeightAuto ? autoHeight : Cfg.of(Plasmoid.id).widgetCardsHeight))
                            Layout.preferredHeight: card.targetHeight
                            // While the card grows, what is in it is shown through its edge: it does not spill over the card below
                            clip: card.height < card.targetHeight - 0.5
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

                            // The content of the card. It has the height the card comes to rest at from the first
                            // moment of an expansion (the card grows over it and shows it little by little), so the
                            // gauges and arcs are sized, and drawn, ONCE - not on every frame of the 200 ms the card
                            // takes to grow. (Expand / collapse all used to draw every Canvas of every card ~12 times
                            // in a row, which was the lag.) While the card shrinks, the content follows it.
                            Item {
                                id: body
                                width: parent.width
                                height: Math.max(parent.height, card.targetHeight)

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
                                    id: standardRow
                                    readonly property var page: root.extraPage(card.modelData)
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
                                    PlasmaComponents3.Label {
                                        text: (standardRow.page ? standardRow.page.label : root.labelFor(card.modelData)) + ":"
                                        color: root.themeTextColor
                                        opacity: 0.55
                                        font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                                        elide: Text.ElideRight
                                        // takes the free room, and gives it up first when the arrows leave too little
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PageArrows {
                                        view: root
                                        cardId: card.modelData
                                        step: -1
                                    }
                                    // scalar value
                                    PlasmaComponents3.Label {
                                        visible: card.modelData !== "wind"
                                        text: standardRow.page ? standardRow.page.value : root._detailValue(card.modelData)
                                        color: root.valueColor
                                        font: weatherRoot ? weatherRoot.wf(13, true) : Qt.font({
                                            bold: true
                                        })
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PageArrows {
                                        view: root
                                        cardId: card.modelData
                                        step: 1
                                    }
                                }

                                // Wind special (icon + speed + arrow) - LIST MODE only.
                                // Cards mode uses the expandable compass card below.
                                RowLayout {
                                    id: windRow
                                    readonly property var page: root.extraPage("wind")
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
                                    PlasmaComponents3.Label {
                                        text: (windRow.page ? windRow.page.label : root.labelFor("wind")) + ":"
                                        color: root.themeTextColor
                                        opacity: 0.55
                                        font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                                        elide: Text.ElideRight
                                        // takes the free room, and gives it up first when the arrows leave too little
                                        Layout.fillWidth: true
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PageArrows {
                                        view: root
                                        cardId: "wind"
                                        step: -1
                                    }
                                    // Speed and arrow
                                    RowLayout {
                                        visible: card.modelData === "wind"
                                        spacing: 6
                                        PlasmaComponents3.Label {
                                            text: windRow.page ? windRow.page.value : (weatherRoot ? weatherRoot.windValue(weatherRoot.windKmh) : "--")
                                            color: root.valueColor
                                            font: weatherRoot ? weatherRoot.wf(13, true) : Qt.font({
                                                bold: true
                                            })
                                            Layout.alignment: Qt.AlignVCenter
                                        }
                                        Item {
                                            visible: weatherRoot && !isNaN(weatherRoot.windDirection) && root.partShown("wind", "direction")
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
                                    PageArrows {
                                        view: root
                                        cardId: "wind"
                                        step: 1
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

                                // ── Next rain / best time outside / recent days (cards mode) ───
                                Loader {
                                    anchors.fill: parent
                                    active: !root.isList && root._isOutlookId(card.modelData)
                                    sourceComponent: OutlookCard {
                                        view: root
                                        cardItem: card
                                        outlook: outlookImpl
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
                                    PlasmaComponents3.Label {
                                        text: root.labelFor("datetime") + ":"
                                        color: root.themeTextColor
                                        opacity: 0.55
                                        font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    Item {
                                        Layout.fillWidth: true
                                    }
                                    PlasmaComponents3.Label {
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
                            } // Item (body)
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

    Loader {
        id: editorLoader
        anchors.fill: parent
        active: root.editMode
        sourceComponent: DetailsLayoutEditor {
            view: root
            onDone: root.editMode = false
            onMoreOptions: {
                // (the editor goes with editMode: take what is needed first)
                var widget = root.weatherRoot;
                root.editMode = false;
                widget.openDetailsSettings();
            }
        }
    }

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
