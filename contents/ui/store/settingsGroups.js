/*
 * Copyright 2026  Petar Nedyalkov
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
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

.pragma library
.import "schema.js" as Schema

/*
 * The settings in groups, as the dialog shows them: Location, General, Appearance,
 * Notifications, each with its tabs (Appearance > Widget has one more level). The
 * Backup and Restore lists use these groups: a group can be ticked or not, and only
 * the ticked ones are saved or restored.
 *
 * A group is { id, children } or a leaf { id, keys }. The ids are dotted paths; the
 * texts shown for them are in GroupTree.qml. Only the settings and the place of the
 * widget are listed (what a backup holds, see settingsBackup.js). A setting that is
 * in no group (a new entry in main.xml that was not added here) goes into the last
 * group, "other", so that a backup never leaves a setting out.
 */

var TREE = [
    {
        id: "location",
        children: [
            {
                id: "location.place",
                keys: [
                    "autoDetectLocation",
                    "locationName",
                    "latitude",
                    "longitude",
                    "altitude",
                    "timezone",
                    "countryCode",
                    "activeLocation",
                ],
            },
            {
                id: "location.saved",
                keys: ["savedLocations"],
            },
        ],
    },
    {
        id: "general",
        children: [
            {
                id: "general.provider",
                keys: [
                    "weatherProvider",
                    "openMeteoModel",
                    "owApiKey",
                    "waApiKey",
                    "pwApiKey",
                    "vcApiKey",
                    "tioApiKey",
                    "sgApiKey",
                    "wbApiKey",
                    "qwApiKey",
                    "qwApiHost",
                    "aemetApiKey",
                    "refreshIntervalMinutes",
                    "autoRefresh",
                ],
            },
            {
                id: "general.maps",
                children: [
                    {
                        id: "general.maps.radar",
                        keys: [
                            "radarEnabled",
                            "radarProvider",
                            "radarLayer",
                            "mapBackground",
                            "librewxrCompat182",
                            "librewxrWindQuality",
                            "librewxrUserWebcams",
                            "librewxrWebcamSourcesOff",
                            "librewxrWebcamLists",
                            "librewxrMyWebcamsState",
                            "librewxrStreamScript",
                            "librewxrGlow",
                            "librewxrNightDepth",
                            "librewxrWindPalettes",
                            "librewxrWindPalette",
                            "librewxrTempPalette",
                            "librewxrTempPalettes",
                            "librewxrTempOpacity",
                            "librewxrTempStep",
                            "librewxrUrl",
                            "weatherMapControlStyle",
                            "weatherMapIconTheme",
                            "radarGpuWorkaround",
                            "radarKeepLoaded",
                            "weatherMapPrepareLayers",
                            "weatherMapCacheMB",
                            "weatherMapCacheAutoClearDays",
                            "weatherMapNoDiskCache",
                        ],
                    },
                    {
                        id: "general.maps.view",
                        keys: [
                            "librewxrLayer",
                            "librewxrWind",
                            "librewxrColorScheme",
                            "librewxrArrows",
                            "librewxrWindLevel",
                            "librewxrWindLineWidth",
                            "librewxrProjection",
                            "librewxrDayNight",
                            "librewxrWebcams",
                            "librewxrWebcamKinds",
                            "librewxrWindDensity",
                            "librewxrMapLines",
                            "librewxrMapLinesWidth",
                            "librewxrMapCities",
                            "librewxrMapSearch",
                            "librewxrMapScale",
                            "librewxrGlobeSky",
                            "librewxrRimGlow",
                            "librewxrMoonCustom",
                            "librewxrMoonDistance",
                            "librewxrMoonSize",
                            "librewxrNightLights",
                            "librewxrNightLightsDensity",
                            "librewxrTheme",
                            "librewxrCells",
                            "librewxrAlerts",
                            "librewxrSmooth",
                            "librewxrSnow",
                            "librewxrFormat",
                            "librewxrTileSize",
                            "weatherMapLayers",
                            "weatherMapOpacities",
                            "weatherMapLegendsHidden",
                            "weatherMapPanelOpacity",
                            "weatherMapPanelBlur",
                            "weatherMapLoadBox",
                            "weatherMapClickWeather",
                            "weatherMapFps",
                            "weatherMapResolution",
                            "weatherMapPastHours",
                            "weatherMapFutureHours",
                            "weatherMapRangeKind",
                            "weatherMapSpeed",
                            "weatherMapLoop",
                            "weatherMapInterpolate",
                            "weatherMapLightning",
                            "weatherMapPrecipKinds",
                            "weatherMapCloudLevels",
                            "weatherMapDisabledLayers",
                            "weatherMapLayerOrder",
                            "weatherMapPollutant",
                            "weatherMapIsobars",
                            "weatherMapRegionalOff",
                        ],
                    },
                ],
            },
            {
                id: "general.alerts",
                keys: ["alertsProvider", "fossAlertUrl", "alertsLanguageNative", "alertsLanguageByLocation"],
            },
        ],
    },
    {
        id: "appearance",
        children: [
            {
                id: "appearance.panel",
                keys: [
                    "panelInfoMode",
                    "panelItemOrder",
                    "panelItemIcons",
                    "panelSeparator",
                    "panelItemSpacing",
                    "panelFillWidth",
                    "panelSunTimesMode",
                    "panelMoonPhaseMode",
                    "panelWidth",
                    "panelMultiLines",
                    "panelMultiAnimate",
                    "panelMultilineIconStyle",
                    "panelMultilineIconSize",
                    "panelScrollSeconds",
                    "panelSimpleLayoutType",
                    "panelSimpleWidgetOrder",
                    "panelSimpleIconStyle",
                    "panelSimpleHorizontalContent",
                    "panelSimpleClickAreaMode",
                    "panelSimpleClickAreaSize",
                    "panelSimpleTempShadowEnabled",
                    "panelSimpleTempShadowIntensity",
                    "panelSimpleTempShadowColor",
                    "simpleTempColor",
                    "simpleTempColorDynamic",
                    "compressedBadgePosition",
                    "compressedBadgeSpacing",
                    "compressedBadgeColor",
                    "compressedBadgeOpacity",
                    "traySimpleIconStyle",
                    "trayCompressedBadgePosition",
                    "trayCompressedBadgeSpacing",
                    "trayCompressedBadgeColor",
                    "trayCompressedBadgeOpacity",
                    "simpleIconSizeMode",
                    "simpleIconSizeManual",
                    "simpleFontSizeMode",
                    "simpleFontSizeManual",
                    "panelIconTheme",
                    "panelIconSize",
                    "panelSymbolicVariant",
                    "panelCustomIcons",
                    "panelUseSystemFont",
                    "panelFontFamily",
                    "panelFontSize",
                    "panelFontBold",
                ],
            },
            {
                id: "appearance.widget",
                children: [
                    {
                        id: "appearance.widget.window",
                        keys: [
                            "keepOpen",
                            "iconGlowEnabled",
                            "iconGlowIntensity",
                            "widgetMinWidthMode",
                            "widgetMinWidth",
                            "widgetMinHeightMode",
                            "widgetMinHeight",
                            "widgetDefaultTab",
                            "widgetVisibleTabs",
                            "widgetTabsPosition",
                            "widgetTabOrder",
                            "widgetLayoutMode",
                            "popupKeepLoaded",
                            "widgetIconTheme",
                            "conditionIconTheme",
                            "widgetConditionCustomIcons",
                            "widgetIconSize",
                            "useSystemFont",
                            "fontFamily",
                            "fontSize",
                            "fontBold",
                            "calendarFirstDayOfWeek",
                            "showUpdateText",
                        ],
                    },
                    {
                        id: "appearance.widget.header",
                        keys: [
                            "headerShowLocation",
                            "headerShowSwitchLocation",
                            "headerShowPinButton",
                            "headerShowDetectButton",
                            "headerShowRefreshButton",
                            "headerShowExpandAllButton",
                            "headerShowEditDetailsButton",
                            "headerShowLayoutButton",
                            "headerShowDateTime",
                        ],
                    },
                    {
                        id: "appearance.widget.details",
                        keys: [
                            "widgetDetailsOrder",
                            "widgetDetailsItemIcons",
                            "widgetDetailsCustomIcons",
                            "widgetDetailsLayout",
                            "widgetSunTimesMode",
                            "widgetMoonMode",
                            "widgetCardsHeightAuto",
                            "widgetCardsHeight",
                            "widgetExpandedCardsHeightAuto",
                            "widgetExpandedCardsHeight",
                            "detailsAnimations",
                            "aqiExpandedItems",
                            "pollenExpandedItems",
                            "spaceWeatherExpandedItems",
                            "detailsHiddenParts",
                            "detailsPastDays",
                        ],
                    },
                    {
                        id: "appearance.widget.simple",
                        keys: [
                            "widgetSimpleDetailsOrder",
                            "widgetSimpleDetailsItemIcons",
                            "simpleShowForecast",
                            "simpleShowSunriseSunset",
                            "simpleShowForecastCompass",
                            "simpleShowStatsChips",
                            "simpleForecastLayout",
                            "simpleForecastShowWind",
                            "simpleForecastShowPressure",
                            "simpleForecastShowKpIndex",
                            "simpleForecastShowUvIndex",
                            "simpleForecastShowVisibility",
                        ],
                    },
                    {
                        id: "appearance.widget.forecast",
                        keys: [
                            "forecastLayout",
                            "forecastDays",
                            "forecastShowSunEvents",
                            "forecastShowToday",
                            "forecastHourlyLayout",
                            "forecastAutoOpen",
                            "forecastExpandAll",
                            "forecastShowLayoutTabs",
                            "forecastAnimations",
                            "forecastShowPastHours",
                            "forecastShowWind",
                            "forecastShowPressure",
                            "forecastShowKpIndex",
                            "forecastShowUvIndex",
                            "forecastShowPrecipSum",
                            "forecastShowVisibility",
                            "forecastShowTemp",
                            "forecastGraphOrder",
                            "forecastHourlyGraphOrder",
                            "forecastGraphColors",
                            "forecastHourlyGraphColors",
                            "forecastGraphsMode",
                            "forecastHourlyGraphsMode",
                            "forecastGraphDots",
                            "forecastHourlyGraphDots",
                            "forecastHourlyShowTemp",
                            "forecastHourlyShowPrecipProb",
                            "forecastHourlyShowWind",
                            "forecastHourlyShowPressure",
                            "forecastHourlyShowKpIndex",
                            "forecastHourlyShowUvIndex",
                            "forecastHourlyShowPrecipSum",
                            "forecastHourlyShowVisibility",
                        ],
                    },
                ],
            },
            {
                id: "appearance.tooltip",
                keys: [
                    "tooltipEnabled",
                    "tooltipItemOrder",
                    "tooltipItemIcons",
                    "tooltipSunTimesMode",
                    "tooltipMoonPhaseMode",
                    "tooltipIconTheme",
                    "tooltipIconSize",
                    "tooltipCustomIcons",
                    "tooltipUseIcons",
                    "tooltipWidthMode",
                    "tooltipWidthManual",
                    "tooltipHeightMode",
                    "tooltipHeightManual",
                    "tooltipLocationWrap",
                ],
            },
            {
                id: "appearance.misc",
                keys: [
                    "unitsMode",
                    "temperatureUnit",
                    "pressureUnit",
                    "pressureMode",
                    "windSpeedUnit",
                    "precipitationUnit",
                    "altitudeUnit",
                    "roundValues",
                    "showTempUnit",
                    "dualTempEnabled",
                    "dualTempSeparator",
                    "dualTempInWidget",
                    "dualTempInPanel",
                    "dualTempInTooltip",
                    "dualTempSwapOrder",
                    "headerDateFormat",
                    "headerTimeFormat",
                    "displayDateFormat",
                    "displayTimeFormat",
                    "aqiStandard",
                    "aqiShowUs",
                    "aqiShowEu",
                    "aqiShowCa",
                    "debugMode",
                ],
            },
        ],
    },
    {
        id: "notifications",
        children: [
            {
                id: "notifications.alerts",
                keys: [
                    "alertNotificationsEnabled",
                    "alertNotificationsYellowEnabled",
                    "alertNotificationsOrangeEnabled",
                    "alertNotificationsRedEnabled",
                    "alertNotificationsPurpleEnabled",
                    "alertNotificationsCriticalEnabled",
                    "alertNotificationsUpcomingEnabled",
                    "alertNotificationsRepeatEnabled",
                    "alertNotificationsRepeatMinutes",
                    "alertNotificationsTypeSettings",
                    "alertNotificationsSoundYellowEnabled",
                    "alertNotificationsSoundOrangeEnabled",
                    "alertNotificationsSoundRedEnabled",
                    "alertNotificationsSoundPurpleEnabled",
                    "alertNotificationsSoundFile",
                    "alertNotificationsIncludeTests",
                ],
            },
            {
                id: "notifications.forecast",
                keys: [
                    "notificationTodayEnabled",
                    "notificationTodayTime",
                    "notificationTomorrowEnabled",
                    "notificationTomorrowTime",
                ],
            },
            {
                id: "notifications.precip",
                keys: ["notificationRainEnabled", "notificationSnowEnabled"],
            },
            {
                id: "notifications.uv",
                keys: ["notificationUvEnabled", "notificationUvTime"],
            },
            {
                id: "notifications.space",
                keys: ["notificationSpaceWeatherEnabled", "notificationSpaceWeatherTime"],
            },
        ],
    },
];

var OTHER = "other";

var _cache = null;

// { tree, leaves: {id: [keys]}, order: [leaf ids], byKey: {key: leaf id} }
function _index() {
    if (_cache) return _cache;
    var leaves = {};
    var order = [];
    var byKey = {};
    function walk(n) {
        if (n.children) {
            for (var i = 0; i < n.children.length; ++i) walk(n.children[i]);
            return;
        }
        leaves[n.id] = n.keys.slice();
        order.push(n.id);
        for (var j = 0; j < n.keys.length; ++j) byKey[n.keys[j]] = n.id;
    }
    for (var i = 0; i < TREE.length; ++i) walk(TREE[i]);
    var rest = [];
    for (var k = 0; k < Schema.NAMES.length; ++k) {
        var key = Schema.NAMES[k];
        var kind = Schema.kindOf(key);
        if ((kind === "setting" || kind === "place") && byKey[key] === undefined) {
            rest.push(key);
            byKey[key] = OTHER;
        }
    }
    var tree = TREE;
    if (rest.length > 0) {
        leaves[OTHER] = rest;
        order.push(OTHER);
        tree = TREE.concat([{ id: OTHER, keys: rest }]);
    }
    _cache = { tree: tree, leaves: leaves, order: order, byKey: byKey };
    return _cache;
}

// The groups, with the group of settings that are in none of them at the end
function tree() {
    return _index().tree;
}

// The ids of all the leaf groups, in the order shown
function leafIds() {
    return _index().order.slice();
}

function keysOf(leafId) {
    var k = _index().leaves[leafId];
    return k ? k.slice() : [];
}

function groupOf(key) {
    return _index().byKey[key] || "";
}

// The leaf ids under a node of the tree (the node itself when it is a leaf)
function leavesOf(node) {
    if (!node.children) return [node.id];
    var out = [];
    for (var i = 0; i < node.children.length; ++i) out = out.concat(leavesOf(node.children[i]));
    return out;
}

// How many settings in each leaf differ from their default: {leaf id: count}
// values: {key: value}; secrets: false leaves the API keys out
function countChanged(values, withKeys) {
    var out = {};
    var ids = _index().order;
    for (var i = 0; i < ids.length; ++i) out[ids[i]] = 0;
    for (var key in values) {
        if (!Schema.has(key)) continue;
        var g = groupOf(key);
        if (g === "" || (Schema.isSecret(key) && !withKeys)) continue;
        if (Schema.normalize(key, values[key]) !== Schema.defaultOf(key)) out[g]++;
    }
    return out;
}

// The settings of the ticked leaves: `leafIds` an array, or null for all
function keysFor(leafIds) {
    var idx = _index();
    var ids = leafIds || idx.order;
    var out = {};
    for (var i = 0; i < ids.length; ++i) {
        var k = idx.leaves[ids[i]] || [];
        for (var j = 0; j < k.length; ++j) out[k[j]] = true;
    }
    return out;
}

// 0 nothing ticked under the node, 1 some, 2 all (of the leaves in `available`, when given)
function tickState(node, selected, available) {
    var all = leavesOf(node);
    var n = 0,
        on = 0;
    for (var i = 0; i < all.length; ++i) {
        if (available && !available[all[i]]) continue;
        n++;
        if (selected[all[i]]) on++;
    }
    return on === 0 ? 0 : on === n ? 2 : 1;
}

// The selection with the node ticked or cleared: a new object
function tickNode(node, selected, on, available) {
    var out = {};
    for (var k in selected) out[k] = selected[k];
    var all = leavesOf(node);
    for (var i = 0; i < all.length; ++i) {
        if (available && !available[all[i]]) continue;
        out[all[i]] = on;
    }
    return out;
}

// The leaf ids ticked in `selected`, in the order shown
function ticked(selected) {
    var ids = _index().order;
    var out = [];
    for (var i = 0; i < ids.length; ++i) {
        if (selected[ids[i]]) out.push(ids[i]);
    }
    return out;
}

// Every leaf ticked ({id: true}), or those in `available`
function allSelected(available) {
    var out = {};
    var ids = _index().order;
    for (var i = 0; i < ids.length; ++i) {
        if (!available || available[ids[i]]) out[ids[i]] = true;
    }
    return out;
}
