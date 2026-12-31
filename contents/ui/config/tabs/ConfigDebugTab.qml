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
 * ConfigDebugTab.qml - General > Debug: debug mode and what it logs
 *
 * The ids of the switches are the ones js/core/debug.js knows (AREAS, plus
 * "network" and "wheel"). The setting holds what is switched OFF, so everything is
 * logged by default, and so is an area added by a later version.
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../shared"

ColumnLayout {
    id: debugTab

    Layout.fillWidth: true
    Layout.alignment: Qt.AlignTop
    spacing: Kirigami.Units.smallSpacing

    /** Reference to the root KCM (configGeneral) for st_* properties */
    required property var configRoot

    readonly property var areas: [
        {
            id: "startup",
            text: i18n("Start-up and performance (timeline, popup, stalls)")
        },
        {
            id: "refresh",
            text: i18n("Refresh, caches and connectivity")
        },
        {
            id: "weather",
            text: i18n("Weather data and providers")
        },
        {
            id: "environment",
            text: i18n("Air quality, pollen and space weather")
        },
        {
            id: "alerts",
            text: i18n("Weather alerts and notifications")
        },
        {
            id: "location",
            text: i18n("Location and place search")
        },
        {
            id: "radar",
            text: i18n("Radar and Weather Maps")
        },
        {
            id: "interface",
            text: i18n("Popup views and settings dialog")
        }
    ]
    readonly property var details: [
        {
            id: "network",
            text: i18n("Network requests and answers")
        },
        {
            id: "wheel",
            text: i18n("Mouse wheel and touchpad events")
        }
    ]

    function offList() {
        return String(configRoot.st_debugFiltersOff || "").split(";").filter(function (id) {
            return id !== "";
        });
    }

    function setLogged(ids, on) {
        var off = offList().filter(function (id) {
            return ids.indexOf(id) < 0;
        });
        if (!on)
            off = off.concat(ids);
        // sorted: switching something off and on again leaves nothing to apply
        configRoot.st_debugFiltersOff = off.sort().join(";");
    }

    function setAll(on) {
        setLogged(areas.concat(details).map(function (entry) {
            return entry.id;
        }), on);
    }

    SectionHeader {
        title: i18n("Debug mode")
    }
    WrappingSwitch {
        text: i18n("Write a detailed log")
        checked: debugTab.configRoot.st_debugMode
        onToggled: debugTab.configRoot.st_debugMode = checked
    }
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: true
        type: Kirigami.MessageType.Information
        text: i18n("Please enable only when you experience issues with the widget. Warnings and errors are always logged, API keys never. Every line starts with [Advanced Weather Widget - <component>].\nView it with: journalctl --user -f | grep \"Advanced Weather Widget\"")
        showCloseButton: false
    }

    SectionHeader {
        title: i18n("What to log")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    ColumnLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        enabled: debugTab.configRoot.st_debugMode

        Repeater {
            model: debugTab.areas
            WrappingSwitch {
                required property var modelData
                text: modelData.text
                checked: debugTab.offList().indexOf(modelData.id) < 0
                onToggled: debugTab.setLogged([modelData.id], checked)
            }
        }

        SectionHeader {
            title: i18n("Detailed lines, in the areas above")
            Layout.topMargin: Kirigami.Units.largeSpacing
        }
        Repeater {
            model: debugTab.details
            WrappingSwitch {
                required property var modelData
                text: modelData.text
                checked: debugTab.offList().indexOf(modelData.id) < 0
                onToggled: debugTab.setLogged([modelData.id], checked)
            }
        }

        Flow {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.topMargin: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.smallSpacing
            QQC2.Button {
                text: i18n("Select all")
                icon.name: "edit-select-all"
                onClicked: debugTab.setAll(true)
            }
            QQC2.Button {
                text: i18n("Select none")
                icon.name: "edit-select-none"
                onClicked: debugTab.setAll(false)
            }
        }
    }
}
