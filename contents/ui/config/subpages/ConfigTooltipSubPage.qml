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
 * ConfigTooltipSubPage - Appearance > Tooltip Items. The page itself is ItemOrderSubPage.qml; this file only says what is different.
 * Requires: configRoot, workingModel (tooltipWorkingModel of configAppearance.qml)
 */
import QtQuick

ItemOrderSubPage {
    kind: "tooltip"
    customIconFn: "getTooltipCustomIcon"
    pageTitle: i18n("Tooltip Items")
    keepChangesText: i18n("Keep the changes you made to Tooltip Items?")
    showIconTip: i18n("Show / hide the prefix icon")
    enableTip: i18n("Enable or disable this item")
    sunTimesModes: [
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
