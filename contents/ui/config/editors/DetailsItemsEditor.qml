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
 * DetailsItemsEditor - the list of the Details items (Appearance > Widget > Details), or of the
 * Simple mode items when `simple` is true: what they are, where they are saved and their options.
 * The list itself is ItemListEditor.qml.
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

ItemListEditor {
    id: editor

    property bool simple: false

    defs: simple ? configRoot.allSimpleDefs : configRoot.allDetailsDefs
    // An empty Simple mode list shows the default items in the widget (SimpleView.qml)
    order: simple ? (configRoot.st_widgetSimpleDetailsOrder || "humidity;pressure;preciprate;precipsum") : configRoot.st_widgetDetailsOrder
    itemIcons: (simple ? configRoot.st_widgetSimpleDetailsItemIcons : configRoot.st_widgetDetailsItemIcons) || ""
    iconInfo: function (id) {
        return configRoot.resolveDetailsIcon(id);
    }
    onEdited: (order, itemIcons) => {
        if (simple) {
            configRoot.st_widgetSimpleDetailsOrder = order;
            configRoot.st_widgetSimpleDetailsItemIcons = itemIcons;
        } else {
            configRoot.st_widgetDetailsOrder = order;
            configRoot.st_widgetDetailsItemIcons = itemIcons;
        }
    }
    onIconRequested: (key, name, fallback) => configRoot.openDetailsIconDialog(key, name, fallback)

    // ── Options of the items that have them ──────────────────────────────
    Component {
        id: suntimesOptions
        OptionCombo {
            label: i18n("Sun times mode:")
            current: editor.configRoot.st_widgetSunTimesMode
            onChosen: value => editor.configRoot.st_widgetSunTimesMode = value
            choices: [
                {
                    text: i18n("Both (sunrise & sunset)"),
                    value: "both"
                },
                {
                    text: i18n("Sunrise only"),
                    value: "sunrise"
                },
                {
                    text: i18n("Sunset only"),
                    value: "sunset"
                },
                {
                    text: i18n("Upcoming (auto)"),
                    value: "upcoming"
                }
            ]
        }
    }
    Component {
        id: moonphaseOptions
        OptionCombo {
            label: i18n("Moon mode:")
            current: editor.configRoot.st_widgetMoonMode
            onChosen: value => editor.configRoot.st_widgetMoonMode = value
            choices: [
                {
                    text: i18n("Phase + moonrise & moonset"),
                    value: "full"
                },
                {
                    text: i18n("Phase + upcoming rise/set"),
                    value: "upcoming"
                },
                {
                    text: i18n("Upcoming rise/set only"),
                    value: "upcoming-times"
                },
                {
                    text: i18n("Moon phase only"),
                    value: "phase"
                },
                {
                    text: i18n("Moonrise & moonset only"),
                    value: "times"
                },
                {
                    text: i18n("Moonrise only"),
                    value: "moonrise"
                },
                {
                    text: i18n("Moonset only"),
                    value: "moonset"
                }
            ]
        }
    }
    Component {
        id: airqualityOptions
        ExpandedItemsOptions {
            configRoot: editor.configRoot
            cfgKey: "st_aqiExpandedItems"
            headline: i18n("Show pollutants in expanded view:")
            choices: [
                {
                    key: "pm2_5",
                    text: i18n("PM2.5")
                },
                {
                    key: "pm10",
                    text: i18n("PM10")
                },
                {
                    key: "no2",
                    text: i18n("NO₂")
                },
                {
                    key: "o3",
                    text: i18n("O₃")
                },
                {
                    key: "so2",
                    text: i18n("SO₂")
                },
                {
                    key: "co",
                    text: i18n("CO")
                }
            ]
        }
    }
    Component {
        id: pollenOptions
        ExpandedItemsOptions {
            configRoot: editor.configRoot
            cfgKey: "st_pollenExpandedItems"
            headline: i18n("Show pollen types in expanded view:")
            choices: [
                {
                    key: "alder",
                    text: i18n("Alder")
                },
                {
                    key: "birch",
                    text: i18n("Birch")
                },
                {
                    key: "grass",
                    text: i18n("Grass")
                },
                {
                    key: "mugwort",
                    text: i18n("Mugwort")
                },
                {
                    key: "olive",
                    text: i18n("Olive")
                },
                {
                    key: "ragweed",
                    text: i18n("Ragweed")
                }
            ]
        }
    }
    Component {
        id: spaceweatherOptions
        ExpandedItemsOptions {
            configRoot: editor.configRoot
            cfgKey: "st_spaceWeatherExpandedItems"
            headline: i18n("Show space weather items in expanded view:")
            choices: [
                {
                    key: "gscale",
                    text: i18n("Geomagnetic Storm")
                },
                {
                    key: "kp",
                    text: i18n("Kp Index")
                },
                {
                    key: "solarwind",
                    text: i18n("Solar Wind")
                },
                {
                    key: "aurora",
                    text: i18n("Aurora Visibility")
                },
                {
                    key: "bz",
                    text: i18n("Magnetic Field (Bz)")
                },
                {
                    key: "xray",
                    text: i18n("X-ray Flare Class")
                }
            ]
        }
    }
    Component {
        id: datetimeOptions
        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing
            ExpandedItemsOptions {
                visible: !editor.simple
                Layout.fillWidth: true
                configRoot: editor.configRoot
                cfgKey: "st_detailsHiddenParts"
                hiddenPrefix: "datetime"
                headline: editor._partsHeadline("datetime")
                choices: editor._parts("datetime")
                keepOne: editor._keepOne("datetime")
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: i18n("Date and time formats are set in Misc → Date and Time.")
                font: Kirigami.Theme.smallFont
                opacity: 0.6
            }
            OptionCombo {
                Layout.fillWidth: true
                label: i18n("First day of week:")
                current: editor.configRoot.st_calendarFirstDayOfWeek
                onChosen: value => editor.configRoot.st_calendarFirstDayOfWeek = value
                choices: [
                    {
                        text: i18n("Use region defaults"),
                        value: -1
                    },
                    {
                        text: i18n("Sunday"),
                        value: 0
                    },
                    {
                        text: i18n("Monday"),
                        value: 1
                    },
                    {
                        text: i18n("Friday"),
                        value: 5
                    },
                    {
                        text: i18n("Saturday"),
                        value: 6
                    }
                ]
            }
        }
    }

    // ── What a card shows besides its value: pages and second lines ──────
    // The keys are the part names of DetailsView.partShown(); for a page it is the page's key
    // (views/details/DetailPages.qml). The widget's Simple mode chips show none of these.
    function _parts(key) {
        function p(k, text) {
            return {
                key: k,
                text: text
            };
        }
        switch (key) {
        case "feelslike":
            return [p("air", i18n("Air temperature line")), p("today", i18n("Feels like today")), p("ground", i18n("Ground temperature"))];
        case "humidity":
            return [p("vpd", i18n("Vapour deficit")), p("soil", i18n("Soil moisture"))];
        case "pressure":
            return [p("tendency", i18n("3-hour tendency")), p("switch", i18n("Sea level / station switch"))];
        case "wind":
            return [p("direction", i18n("Direction")), p("gusts", i18n("Wind gusts")), p("max", i18n("Peak gust today")), p("aloft", i18n("Wind at 80 m"))];
        case "dewpoint":
            return [p("air", i18n("Air temperature line")), p("wetbulb", i18n("Wet bulb"))];
        case "visibility":
            return [p("cloud", i18n("Cloud cover"))];
        case "preciprate":
            return [p("chance", i18n("Chance of precipitation")), p("cape", i18n("CAPE (storm energy)"))];
        case "precipsum":
            return [p("rain", i18n("Rain today")), p("hours", i18n("Wet hours")), p("et0", i18n("Evapotranspiration"))];
        case "uvindex":
            return [p("peak", i18n("Today's peak line")), p("clear", i18n("UV without clouds")), p("solar", i18n("Solar radiation")), p("sunshine", i18n("Sunshine today"))];
        case "snowcover":
            return [p("snowfall", i18n("New snow today")), p("freezing", i18n("Freezing level"))];
        case "alerts":
            return [p("time", i18n("Start and end time")), p("description", i18n("Description")), p("instruction", i18n("Instructions")), p("source", i18n("Provider and website"))];
        case "datetime":
            return [p("date", i18n("Date")), p("time", i18n("Time"))];
        case "nextrain":
            return [p("until", i18n("When it stops")), p("amount", i18n("Amount")), p("chance", i18n("Chance"))];
        case "outside":
            return [p("walk", i18n("Walking")), p("run", i18n("Running")), p("cycle", i18n("Cycling")), p("score", i18n("Score")), p("factors", i18n("Factors")), p("advice", i18n("Advice"))];
        case "yesterday":
            return [p("highlow", i18n("High and low line")), p("wind", i18n("Wind")), p("rain", i18n("Precipitation")), p("past", i18n("Past days page")), p("avg", i18n("Past days average"))];
        }
        return [];
    }
    // At least one of these stays on
    function _keepOne(key) {
        return key === "outside" ? ["walk", "run", "cycle"] : key === "datetime" ? ["date", "time"] : [];
    }
    // The line above the switches, and the note below them
    function _partsHeadline(key) {
        return key === "alerts" ? i18n("Show in the alert details:") : key === "datetime" ? i18n("Show in the value:") : i18n("Show on the card:");
    }
    function _partsHint(key) {
        switch (key) {
        case "feelslike":
        case "humidity":
        case "wind":
        case "dewpoint":
        case "visibility":
        case "preciprate":
        case "precipsum":
        case "uvindex":
        case "snowcover":
            return i18n("Extra pages appear only when your weather provider sends the data.");
        case "outside":
            return i18n("Factors and advice are in the card's info tooltip.");
        }
        return "";
    }
    Component {
        id: partsOptions
        ExpandedItemsOptions {
            // (set by the Loader that makes this)
            readonly property string itemKey: parent ? parent.itemKey : ""
            configRoot: editor.configRoot
            cfgKey: "st_detailsHiddenParts"
            hiddenPrefix: itemKey
            headline: editor._partsHeadline(itemKey)
            choices: editor._parts(itemKey)
            keepOne: editor._keepOne(itemKey)
            hint: editor._partsHint(itemKey)
        }
    }

    // Recent Days: its parts, and how many past days its table shows
    Component {
        id: yesterdayOptions
        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing
            ExpandedItemsOptions {
                Layout.fillWidth: true
                configRoot: editor.configRoot
                cfgKey: "st_detailsHiddenParts"
                hiddenPrefix: "yesterday"
                headline: editor._partsHeadline("yesterday")
                choices: editor._parts("yesterday")
            }
            RowLayout {
                spacing: Kirigami.Units.smallSpacing
                enabled: pastPage.indexOf("yesterday.past") < 0
                readonly property var pastPage: String(editor.configRoot.st_detailsHiddenParts).split(",")
                QQC2.Label {
                    text: i18n("Past days to show:")
                }
                PlasmaComponents3.SpinBox {
                    from: 2
                    to: 7
                    value: editor.configRoot.st_detailsPastDays
                    onValueModified: editor.configRoot.st_detailsPastDays = value
                }
            }
        }
    }

    optionsFor: function (key) {
        switch (key) {
        case "suntimes":
            return suntimesOptions;
        case "moonphase":
            return moonphaseOptions;
        case "airquality":
            return airqualityOptions;
        case "pollen":
            return pollenOptions;
        case "spaceweather":
            return spaceweatherOptions;
        case "datetime":
            return datetimeOptions;
        }
        // the parts of a card: Details mode only ("condition" is just its value)
        if (key === "yesterday" && !simple)
            return yesterdayOptions;
        return !simple && _parts(key).length > 0 ? partsOptions : null;
    }
}
