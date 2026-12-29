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
 * itemIcons.js - the icon of a panel or tooltip item. PanelItems.qml and TooltipContent.qml draw
 * with it and the settings (Appearance > Panel / Tooltip) preview with it, so they cannot differ.
 *
 * An icon the user chose for an item wins over every icon theme.
 *
 * .pragma library - no Qt globals, pure JS.
 */
.pragma library
.import "iconResolver.js" as IconResolver
.import "configUtils.js" as ConfigUtils
.import "weather.js" as W

// "Font icons" theme (Weather Icons font)
var _glyphs = {
    temperature: "\uF055",
    feelslike: "\uF053",
    wind: "\uF050",
    humidity: "\uF07A",
    pressure: "\uF079",
    dewpoint: "\uF078",
    visibility: "\uF0B6",
    "moonphase-moonrise": "\uF0C9",
    "moonphase-moonset": "\uF0CA",
    "suntimes-sunrise": "\uF051",
    "suntimes-sunset": "\uF052",
    preciprate: "\uF04E",
    precipsum: "\uF07C",
    uvindex: "\uF072",
    airquality: "\uF074",
    pollen: "\uF082",
    spaceweather: "\uF06E",
    alerts: "\uF0CE",
    snowcover: "\uF076",
    datetime: "\uF08C",
    location: "\uF0B1"
};

// "KDE Icon Theme" (stored as "custom")
var _kdeNames = {
    temperature: "thermometer",
    feelslike: "thermometer",
    wind: "weather-windy",
    humidity: "weather-showers",
    pressure: "weather-overcast",
    dewpoint: "raindrop",
    visibility: "weather-fog",
    "moonphase-moonrise": "weather-clear-night",
    "moonphase-moonset": "weather-clear-night",
    "suntimes-sunrise": "weather-sunrise",
    "suntimes-sunset": "weather-sunset",
    preciprate: "weather-showers",
    precipsum: "flood",
    uvindex: "weather-clear",
    airquality: "weather-many-clouds",
    pollen: "sandstorm",
    spaceweather: "solar-eclipse",
    alerts: "weather-storm",
    snowcover: "weather-snow-scattered",
    datetime: "clock",
    location: "mark-location"
};

// Where the panel has always drawn something else than the tooltip
var _panelGlyphs = {
    feelslike: "\uF055"
};
var _panelKdeNames = {
    spaceweather: "stars"
};

/** The name the user's own icon of `tok` is saved under (panelCustomIcons / tooltipCustomIcons) */
function customKey(tok) {
    if (tok === "moonphase-moonrise")
        return "moonrise";
    if (tok === "moonphase-moonset")
        return "moonset";
    return tok;
}

// The user's icon, "" when there is none
function _ownIcon(tok, ctx) {
    var own = ctx.custom || {};
    // the moon picture follows the real phase
    if (tok === "moonphase")
        return "";
    // the condition has one icon per kind of weather
    if (tok === "condition") {
        if (own["condition-custom"] !== "1" || !(ctx.code >= 0))
            return "";
        return own[ConfigUtils.resolveConditionKey(ctx.code, ctx.night)] || "";
    }
    return own[customKey(tok)] || "";
}

function _icon(type, source) {
    return { type: type, source: source, svgFallback: "", isMask: false };
}

/**
 * @param {string} tok - item id; "suntimes-sunrise" / "-sunset", "moonphase-moonrise" / "-moonset"
 * @param {object} ctx - { theme, size, iconsBase, custom: {name: icon}, code, night,
 *                         windDirection, conditionGlyph, moonStem, moonGlyph,
 *                         panel: true for the panel, alertGlyph: the glyph of the active alert }
 * @returns {object} - { type, source, svgFallback, isMask } for WeatherIcon
 */
function resolve(tok, ctx) {
    var own = _ownIcon(tok, ctx);
    if (own.length > 0)
        return _icon("kde", own);

    var theme = ctx.theme || "wi-font";
    if (theme === "wi-font") {
        if (tok === "condition")
            return _icon("wi", ctx.conditionGlyph || "\uF013");
        if (tok === "moonphase")
            return _icon("wi", ctx.moonGlyph || "");
        if (tok === "wind" && !isNaN(ctx.windDirection))
            return _icon("wi", W.windDirectionGlyph(ctx.windDirection));
        if (tok === "alerts" && ctx.alertGlyph)
            return _icon("wi", ctx.alertGlyph);
        return _icon("wi", (ctx.panel && _panelGlyphs[tok]) || _glyphs[tok] || "");
    }

    if (theme === "custom") {
        if (tok === "condition")
            return _icon("kde", W.weatherCodeToIcon(ctx.code, ctx.night));
        if (tok === "moonphase")
            return IconResolver.resolveMoonPhase(ctx.moonStem, ctx.size, ctx.iconsBase, "flat-color");
        return _icon("kde", (ctx.panel && _panelKdeNames[tok]) || _kdeNames[tok] || "");
    }

    if (tok === "condition")
        return IconResolver.resolveCondition(ctx.code, ctx.night, ctx.size, ctx.iconsBase, theme);
    if (tok === "moonphase")
        return IconResolver.resolveMoonPhase(ctx.moonStem, ctx.size, ctx.iconsBase, theme);
    if (tok === "moonphase-moonrise" || tok === "moonphase-moonset")
        return IconResolver.resolve(customKey(tok), ctx.size, ctx.iconsBase, theme);
    // Meteocons has artwork for each wind direction
    if (tok === "wind")
        return IconResolver.resolveWindDirection(W.windDirectionCompassStem(ctx.windDirection), ctx.size, ctx.iconsBase, theme);
    return IconResolver.resolve(tok, ctx.size, ctx.iconsBase, theme);
}
