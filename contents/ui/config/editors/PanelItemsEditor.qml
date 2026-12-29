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
 * PanelItemsEditor - the list of the panel items (Appearance > Panel): what they are, where they are
 * saved and their options. The list itself is ItemListEditor.qml.
 */
import QtQuick

ItemListEditor {
    id: editor

    defs: configRoot.allPanelItemDefs
    // An empty list shows these two on the panel (CompactView.qml)
    order: configRoot.st_panelItemOrder || "condition;temperature"
    itemIcons: configRoot.st_panelItemIcons || ""
    iconInfo: function (id) {
        return configRoot.resolvePanelIcon(id);
    }
    onEdited: (order, itemIcons) => {
        configRoot.st_panelItemOrder = order;
        configRoot.st_panelItemIcons = itemIcons;
    }
    onIconRequested: (key, name) => configRoot.openItemIconDialog("panel", key, name)
    optionsFor: function (key) {
        return key === "suntimes" ? suntimesOptions : key === "moonphase" ? moonphaseOptions : null;
    }

    Component {
        id: suntimesOptions
        OptionCombo {
            label: i18n("Sun times mode:")
            current: editor.configRoot.st_panelSunTimesMode
            onChosen: value => editor.configRoot.st_panelSunTimesMode = value
            choices: [
                {
                    text: i18n("Upcoming (next sunrise or sunset)"),
                    value: "upcoming"
                },
                {
                    text: i18n("Both  07:17 / 18:03"),
                    value: "both"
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
            current: editor.configRoot.st_panelMoonPhaseMode
            onChosen: value => editor.configRoot.st_panelMoonPhaseMode = value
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
