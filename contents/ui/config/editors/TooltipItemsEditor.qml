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
 * TooltipItemsEditor - the list of the tooltip items (Appearance > Tooltip): what they are, where
 * they are saved and their options. The list itself is ItemListEditor.qml.
 */
import QtQuick

ItemListEditor {
    id: editor

    defs: configRoot.allTooltipDefs
    // An empty list shows the default items in the tooltip (TooltipContent.qml)
    order: configRoot.st_tooltipItemOrder || "temperature;wind;humidity;pressure;suntimes"
    itemIcons: configRoot.st_tooltipItemIcons || ""
    // "Text labels" draws no icons
    iconControls: configRoot.st_tooltipUseIcons
    iconInfo: function (id) {
        return configRoot.resolveTooltipIcon(id);
    }
    onEdited: (order, itemIcons) => {
        configRoot.st_tooltipItemOrder = order;
        configRoot.st_tooltipItemIcons = itemIcons;
    }
    onIconRequested: (key, name, fallback) => configRoot.openTooltipIconDialog(key, name, fallback)
    optionsFor: function (key) {
        return key === "suntimes" ? suntimesOptions : key === "moonphase" ? moonphaseOptions : null;
    }

    Component {
        id: suntimesOptions
        OptionCombo {
            label: i18n("Sun times mode:")
            current: editor.configRoot.st_tooltipSunTimesMode
            onChosen: value => editor.configRoot.st_tooltipSunTimesMode = value
            choices: [
                {
                    text: i18n("Both  07:17 / 18:03"),
                    value: "both"
                },
                {
                    text: i18n("Upcoming (next sunrise or sunset)"),
                    value: "upcoming"
                },
                {
                    text: i18n("Sunrise only  07:17"),
                    value: "sunrise"
                },
                {
                    text: i18n("Sunset only   18:03"),
                    value: "sunset"
                }
            ]
        }
    }
    Component {
        id: moonphaseOptions
        OptionCombo {
            label: i18n("Moon phase mode:")
            current: editor.configRoot.st_tooltipMoonPhaseMode
            onChosen: value => editor.configRoot.st_tooltipMoonPhaseMode = value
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
                    text: i18n("Moon phase only"),
                    value: "phase"
                },
                {
                    text: i18n("Moonrise & moonset only"),
                    value: "times"
                },
                {
                    text: i18n("Upcoming rise/set only"),
                    value: "upcoming-times"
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
}
