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
 * SettingsJump.qml - "More item options" in the Details edit mode: take the settings
 * dialog to Appearance > Widget > Details.
 *
 * Plasma's dialog always opens on its first page and has no call to open another, so the
 * widget leaves a request in Plasmoid.configuration.settingsPageRequest and the page that
 * is showing acts on it:
 *   - a page other than Appearance asks the dialog to open Appearance,
 *   - the Widget tab of Appearance (target) takes the request and shows the place.
 * Every page of the dialog has one, for a dialog that is open already. If a later Plasma
 * changes its dialog, the dialog just stays on the page it opened.
 */
import QtQuick
import org.kde.plasma.plasmoid

QtObject {
    id: jump

    /** The settings page (for the pages that are not the target) */
    property Item page: null
    /** The page's SettingsBridge: a page with something to Apply is not left */
    property var settings: null
    /** True on the tab the request is for */
    property bool target: false

    signal arrived

    // "details:<time>"
    readonly property string request: String(Plasmoid.configuration.settingsPageRequest || "")
    property bool _opening: true

    // (an old request, left because no page took it, does nothing)
    function _pending() {
        var parts = request.split(":");
        return parts[0] === "details" && Math.abs(Date.now() - Number(parts[1])) < 10000;
    }

    function _act() {
        var opening = _opening;
        _opening = false;
        if (!_pending())
            return;
        if (target) {
            Plasmoid.configuration.settingsPageRequest = "";
            arrived();
            return;
        }
        // (a page that has just been opened holds nothing the user changed)
        if (!opening && settings && settings.changes().length > 0)
            return;
        _openAppearance();
    }

    function _openAppearance() {
        var dialog = page ? page.parent : null;
        while (dialog && !(typeof dialog.open === "function" && dialog.currentSource !== undefined))
            dialog = dialog.parent;
        if (!dialog)
            return;
        var model = typeof configDialog !== "undefined" && configDialog ? configDialog.configModel : null;
        for (var i = 0; model && i < model.count; ++i) {
            var item = model.get(i);
            if (String(item.source).indexOf("configAppearance.qml") >= 0) {
                dialog.open(item);
                return;
            }
        }
    }

    // A moment later: the dialog is still putting the page in place
    readonly property Timer _later: Timer {
        interval: 0
        onTriggered: jump._act()
    }
    Component.onCompleted: _later.start()
    onRequestChanged: if (request !== "")
        _later.restart()
}
