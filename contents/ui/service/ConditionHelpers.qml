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
 * ConditionHelpers.qml - weather code -> text / icon / glyph (day or night), today's date, the moon phase and times
 *
 * Was part of main.qml; moved here unchanged except for the scope it used to inherit:
 *   weatherRoot   main.qml's root (was bare: weatherCode, isDay, dailyData, sunriseTimeText, locationUtcOffsetMins, ...)
 *   self          this item (was `root` in the once-a-minute timer)
 * and the icons folder, which is one level further up from service/.
 *
 * main.qml owns one instance (`conditions`) and keeps every function as a one-line forwarder, because the views,
 * the panel and the icon resolver call them on the root.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../js/core/weather.js" as W
import "../js/astronomy/moonphase.js" as Moon
import "../js/astronomy/suncalc.js" as SC
import "../js/astronomy/sunpath.js" as SunPath
import "../js/core/iconResolver.js" as IconResolver
import "../store"

Item {
    id: self
    required property var weatherRoot

    // ══════════════════════════════════════════════════════════════════════
    // Weather code / condition helpers  (need i18n - must stay in QML)
    // ══════════════════════════════════════════════════════════════════════

    /**
     * Returns the human-readable condition string for a WMO weather code (WW).
     * Uses the full Open-Meteo / WMO WW code table.
     * Pass night=true (or call isNightTime()) to get "Clear night" for code 0.
     * Forecast rows pass no night argument - daytime descriptions are used.
     */
    function weatherCodeToText(code, night) {
        var n = (night === true);
        // Any WMO 4677 code (0-99) is folded onto one that has text below.
        code = W.wmoCanonicalCode(code);
        switch (code) {
        case 0:
            return n ? i18n("Clear night") : i18n("Clear sky");
        case 1:
            return i18n("Mainly clear");
        case 2:
            return i18n("Partly cloudy");
        case 3:
            return i18n("Overcast");
        case 4:
            return i18n("Smoke");
        case 5:
            return i18n("Haze");
        case 6:
            return i18n("Dust haze");
        case 7:
            return i18n("Blowing dust or sand");
        case 9:
            return i18n("Dust or sandstorm");
        case 10:
            return i18n("Mist");
        case 13:
            return i18n("Lightning, no thunder");
        case 14:
            return i18n("Distant precipitation");
        case 18:
            return i18n("Squalls");
        case 19:
            return i18n("Funnel cloud or tornado");
        case 36:
            return i18n("Drifting snow");
        case 38:
            return i18n("Blowing snow");
        case 39:
            return i18n("Heavy blowing snow");
        case 45:
            return i18n("Fog");
        case 48:
            return i18n("Rime fog");
        case 51:
            return i18n("Light drizzle");
        case 53:
            return i18n("Drizzle");
        case 55:
            return i18n("Heavy drizzle");
        case 56:
            return i18n("Light freezing drizzle");
        case 57:
            return i18n("Freezing drizzle");
        case 61:
            return i18n("Light rain");
        case 63:
            return i18n("Rain");
        case 65:
            return i18n("Heavy rain");
        case 66:
            return i18n("Light freezing rain");
        case 67:
            return i18n("Freezing rain");
        case 68:
            return i18n("Light rain and snow");
        case 69:
            return i18n("Rain and snow");
        case 71:
            return i18n("Light snow");
        case 73:
            return i18n("Snow");
        case 75:
            return i18n("Heavy snow");
        case 77:
            return i18n("Snow grains");
        case 76:
            return i18n("Ice crystals");
        case 78:
            return i18n("Snow crystals");
        case 79:
            return i18n("Ice pellets");
        case 80:
            return i18n("Light showers");
        case 81:
            return i18n("Showers");
        case 82:
            return i18n("Heavy showers");
        case 83:
            return i18n("Light rain and snow showers");
        case 84:
            return i18n("Rain and snow showers");
        case 85:
            return i18n("Light snow showers");
        case 86:
            return i18n("Snow showers");
        case 87:
            return i18n("Light snow pellet showers");
        case 88:
            return i18n("Snow pellet showers");
        case 89:
            return i18n("Light hail showers");
        case 90:
            return i18n("Hail showers");
        case 95:
            return i18n("Thunderstorm");
        case 97:
            return i18n("Heavy thunderstorm");
        case 98:
            return i18n("Thunderstorm with dust storm");
        case 96:
            return i18n("Thunderstorm with hail");
        case 99:
            return i18n("Heavy thunderstorm with hail");
        default:
            return i18n("Partly cloudy");
        }
    }

    /** Returns the condition icon SVG stem for a weather code + night flag. */
    function _conditionSvgStem(code, night) {
        return IconResolver._conditionSvgStem(code, night);
    }

    // Icons base directory - resolved once so it works in all contexts
    readonly property string _iconsBaseDir: Qt.resolvedUrl("../../icons/") + ""

    // Ticks once a minute. moonPhaseLabel()/moonPhaseGlyph()/_moonUpcoming()
    // below depend only on new Date() - unlike isNightTime() they don't
    // even have sunrise/sunset text to fall back on for a once-a-day
    // self-heal, so a live binding built directly on one of them (e.g. a
    // panel chip in CompactView.qml, or DetailsView.qml's moon phase card)
    // would otherwise freeze at whatever value was first evaluated and
    // never change again for the rest of the session. Referencing this
    // property first gives such bindings a real, changing QML dependency.
    property int _nowTick: 0
    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: self._nowTick = (new Date()).getTime()
    }

    /** True when `ds` ("yyyy-MM-dd") is today's date - on this computer's calendar, or on the
     *  forecast location's calendar when its UTC offset is known. Providers disagree on which
     *  calendar their day keys use (OpenWeather groups by the computer's local date, Open-Meteo
     *  by the location's), so either one counts. An offset of 0 may just mean "not supplied"
     *  (several providers emit 0 as a placeholder), so it is not used to build a second date. */
    function isTodayDateStr(ds) {
        void (_nowTick);   // re-evaluate bindings as the clock passes midnight
        if (!ds)
            return false;
        var key = String(ds).substring(0, 10);
        var now = new Date();
        if (key === Qt.formatDate(now, "yyyy-MM-dd"))
            return true;
        var off = weatherRoot.locationUtcOffsetMins;
        if (off) {
            var l = new Date(now.getTime() + off * 60000);
            var lk = l.getUTCFullYear() + "-" + ("0" + (l.getUTCMonth() + 1)).slice(-2) + "-" + ("0" + l.getUTCDate()).slice(-2);
            if (key === lk)
                return true;
        }
        return false;
    }

    /** True when daily forecast row `di` really is today's. Row 0 is normally today, but it can be
     *  tomorrow (OpenWeather has no slot left for today in the late evening) or yesterday
     *  (StormGlass starts at midnight UTC). An undated row 0 keeps the old "first row = today". */
    function isDailyRowToday(di) {
        var row = weatherRoot.dailyData ? weatherRoot.dailyData[di] : null;
        if (!row)
            return false;
        return row.dateStr ? isTodayDateStr(row.dateStr) : di === 0;
    }

    function getSimpleModeIconSource() {
        var theme = Cfg.of(Plasmoid.id).panelIconTheme || "wi-font";
        var code = weatherRoot.weatherCode;
        var night = isNightTime();
        var style = Cfg.of(Plasmoid.id).panelSimpleIconStyle || "symbolic";
        // Custom style: use per-condition custom icons from panelCustomIcons
        if (style === "custom") {
            var customMap = {};
            var raw = Cfg.of(Plasmoid.id).panelCustomIcons || "";
            if (raw.length > 0) {
                raw.split(";").forEach(function (pair) {
                    var kv = pair.split("=");
                    if (kv.length === 2 && kv[0].trim().length > 0)
                        customMap[kv[0].trim()] = kv[1].trim();
                });
            }
            if (customMap["condition-custom"] === "1") {
                var condKey = weatherRoot._resolveConditionKey(code, night);
                if (condKey in customMap && customMap[condKey].length > 0)
                    return customMap[condKey];
            }
            return W.weatherCodeToIcon(code, night);
        }
        // Bundled SVG themes: the style itself names the folder under contents/icons/.
        // There is one SVG per icon (no size folders): it is vector artwork and
        // Kirigami.Icon sizes the result itself.
        if (style === "symbolic-bundled" || style === "flat-color" || style === "3d-oxygen" || style === "meteocons") {
            var bundledTheme = (style === "symbolic-bundled") ? "symbolic" : style;
            return IconResolver.svgUrl(IconResolver._conditionSvgStem(code, night), 32, _iconsBaseDir, bundledTheme);
        }
        if (style === "colorful" || theme === "kde" || theme === "custom")
            return W.weatherCodeToIcon(code, night);
        var iconSz = Cfg.of(Plasmoid.id).panelIconSize || 22;
        var resolvedTheme = (theme === "symbolic" && Cfg.of(Plasmoid.id).panelSymbolicVariant === "light") ? "symbolic-light" : theme;
        return IconResolver.svgUrl(IconResolver._conditionSvgStem(code, night), iconSz, _iconsBaseDir, resolvedTheme);
    }

    function getMultilineModeIconSource() {
        var code = weatherRoot.weatherCode;
        var night = isNightTime();
        var style = Cfg.of(Plasmoid.id).panelMultilineIconStyle || "colorful";
        if (style === "custom") {
            var customMap = {};
            var raw = Cfg.of(Plasmoid.id).panelCustomIcons || "";
            if (raw.length > 0) {
                raw.split(";").forEach(function (pair) {
                    var kv = pair.split("=");
                    if (kv.length === 2 && kv[0].trim().length > 0)
                        customMap[kv[0].trim()] = kv[1].trim();
                });
            }
            if (customMap["condition-custom"] === "1") {
                var condKey = weatherRoot._resolveConditionKey(code, night);
                if (condKey in customMap && customMap[condKey].length > 0)
                    return customMap[condKey];
            }
            return W.weatherCodeToIcon(code, night);
        }
        return W.weatherCodeToIcon(code, night);
    }

    /**
     * Weather Icons font glyph for a condition. Any WMO 4677 code (0-99) is
     * folded onto the codes the widget knows first (W.wmoCanonicalCode).
     */
    function _conditionGlyph(code, night) {
        var c = W.wmoCanonicalCode(code);
        if (c === 0)
            return night ? "\uF02E" : "\uF00D";
        if (c === 1 || c === 2)
            return night ? "\uF086" : "\uF002";
        if (c === 3)
            return "\uF013";
        if (c === 4)
            return "\uF062";                   // wi-smoke
        if (c === 5 || c === 10 || c === 45 || c === 48)
            return "\uF014";                   // wi-fog (haze, mist, fog, rime fog)
        if (c === 6)
            return "\uF063";                   // wi-dust
        if (c === 7 || c === 9)
            return "\uF082";                   // wi-sandstorm
        if (c === 13)
            return "\uF016";                   // wi-lightning
        if (c === 14)
            return "\uF01C";                   // wi-sprinkle
        if (c === 18)
            return "\uF050";                   // wi-strong-wind
        if (c === 19)
            return "\uF056";                   // wi-tornado
        if (c === 76 || c === 78)
            return "\uF076";                   // wi-snowflake-cold
        if (c === 36 || c === 38 || c === 39 || c === 71 || c === 73 || c === 75 || c === 77 || c === 85 || c === 86)
            return "\uF064";                   // snow
        if (c === 56 || c === 57 || c === 66 || c === 67 || c === 68 || c === 69 || c === 83 || c === 84)
            return "\uF017";                   // wi-rain-mix (freezing rain, rain and snow)
        if (c === 79)
            return "\uF0B5";                   // wi-sleet (ice pellets)
        if (c === 87 || c === 88 || c === 89 || c === 90)
            return "\uF015";                   // wi-hail
        if (c >= 95 && c <= 99)
            return "\uF01E";                   // wi-thunderstorm
        if ((c >= 51 && c <= 65) || (c >= 80 && c <= 82))
            return night ? "\uF028" : "\uF019";
        return "\uF041";
    }

    function isNightTime() {
        // _nowTick (added alongside the fix below): the comment beneath
        // this already correctly diagnosed "this only runs when something
        // explicitly triggers a recompute rather than continuously" as the
        // cause of the stuck-until-refresh symptom - but treated it as
        // unfixable overhead. Referencing _nowTick here fixes that: any
        // live binding that calls isNightTime() directly (several exist in
        // CompactView.qml's panel/tray icons) now gets new Date() as a
        // real, continuously-ticking QML dependency instead of only the
        // sunrise/sunset text's once-a-day one.
        void (_nowTick);
        // Derive from sunrise/sunset first. This is what the forecast strip
        // already does when it picks its own icons (ForecastView.qml), so
        // going through the same route keeps the condition icon and the
        // forecast below it in agreement. Trusting the provider's day/night
        // flag ahead of these is what let BBC's `isNight` put a moon on a
        // sunny afternoon while the forecast right underneath showed suns.
        //
        // "now" has to be the TARGET LOCATION's own local clock, not the
        // device's - sunriseTimeText/sunsetTimeText are already
        // location-local "HH:mm" strings (WeatherService fetches them with
        // an explicit timezone= param), so comparing them against the
        // device's own system time silently breaks the moment the two
        // zones diverge. Barely noticeable switching between nearby
        // cities, but badly wrong for far-away ones (e.g. Sofia →
        // Antarctica, ~10-13h apart) - it can flip day/night outright.
        // And because this only runs when something explicitly triggers a
        // recompute rather than continuously, the wrong result then sits
        // there looking "stuck" until a manual refresh happens to be
        // issued at a moment where the mismatch is less visible, giving
        // the impression that only the refresh button "fixes" it.
        // DetailsView already solves this the same way for its sun/moon
        // widgets via SunPath.nowMinsAt(locationUtcOffsetMins); reuse that
        // here instead of re-deriving the math.
        var nowMins = SunPath.nowMinsAt(weatherRoot.locationUtcOffsetMins);
        var rise = SunPath.parseMins(weatherRoot.sunriseTimeText);
        var set_ = SunPath.parseMins(weatherRoot.sunsetTimeText);
        if (rise >= 0 && set_ >= 0)
            return nowMins < rise || nowMins >= set_;
        // Fallback: the API-reported is_day flag, which is still the only
        // thing available on first load, before the sunrise/sunset strings
        // have been populated.
        if (weatherRoot.isDay >= 0)
            return weatherRoot.isDay === 0;
        return false;
    }

    // ══════════════════════════════════════════════════════════════════════
    // Moon phase helpers  (i18n wrapping for labels done here)
    // ══════════════════════════════════════════════════════════════════════

    /** `date` (optional): the phase on that day, instead of now (the forecast's day / hour pages) */
    function moonPhaseLabel(date) {
        void (_nowTick);
        // Each string is a literal so xgettext can extract all 8 translations.
        // moonPhaseNameKey() returns the English key; we map it here.
        var key = Moon.moonPhaseNameKey(Moon.moonAgeFromPhase(SC.getMoonIllumination(date || new Date()).phase));
        if (key === "New Moon")
            return i18n("New Moon");
        if (key === "Waxing Crescent")
            return i18n("Waxing Crescent");
        if (key === "First Quarter")
            return i18n("First Quarter");
        if (key === "Waxing Gibbous")
            return i18n("Waxing Gibbous");
        if (key === "Full Moon")
            return i18n("Full Moon");
        if (key === "Waning Gibbous")
            return i18n("Waning Gibbous");
        if (key === "Last Quarter")
            return i18n("Last Quarter");
        if (key === "Waning Crescent")
            return i18n("Waning Crescent");
        return key; // fallback: untranslated (should never be reached)
    }

    function moonPhaseGlyph(date) {
        void (_nowTick);
        return Moon.moonPhaseFontIcon(Moon.moonAgeFromPhase(SC.getMoonIllumination(date || new Date()).phase));
    }

    /** Compute moonrise / moonset using suncalc.js and update root properties */
    function _computeMoonTimes() {
        var lat = Cfg.of(Plasmoid.id).latitude;
        var lon = Cfg.of(Plasmoid.id).longitude;
        if (isNaN(lat) || isNaN(lon) || (lat === 0 && lon === 0)) {
            weatherRoot.moonriseTimeText = "--";
            weatherRoot.moonsetTimeText = "--";
            return;
        }
        var t = SC.getMoonTimes(new Date(), lat, lon, weatherRoot.locationUtcOffsetMins);
        weatherRoot.moonriseTimeText = t.rise || "--";
        weatherRoot.moonsetTimeText = t.set || "--";
    }
}
