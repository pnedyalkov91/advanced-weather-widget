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
 * ConfigTooltipTab.qml - Tooltip tab content
 *
 * Extracted from configAppearance.qml for readability.
 */
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.plasma.components as PlasmaComponents3
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../shared"

GridLayout {
    id: tooltipTab

    Layout.fillWidth: true
    // children with a maximum width would otherwise cap the grid itself and make
    // it flip between one and two columns
    Layout.maximumWidth: Number.POSITIVE_INFINITY
    Layout.alignment: Qt.AlignTop
    // Label and control on one line when there is room (like the wide mode of
    // Kirigami.FormLayout); the label goes above its control in a narrow window.
    columns: width >= Kirigami.Units.gridUnit * 30 ? 2 : 1
    columnSpacing: Kirigami.Units.largeSpacing
    rowSpacing: columns === 1 ? Kirigami.Units.smallSpacing : Kirigami.Units.smallSpacing * 2

    /** Reference to the root KCM (configAppearance) for st_* properties */
    required property var configRoot

    /** Emitted when the user clicks Configure… to push the tooltip sub-page */
    signal pushSubPage

    // Refresh the icon theme combo after the icon theme scope dialog
    // (configAppearance.qml) applied a theme from another tab or was cancelled.
    Connections {
        target: tooltipTab.configRoot
        function onIconThemesSynced() {
            ttIconThemeCombo.syncFromConfig();
        }
    }

    // ── Enable / Disable tooltip ──────────────────────────
    QQC2.Label {
        text: i18n("Tooltip:")
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 14
        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        Layout.topMargin: tooltipTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : 0
    }
    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        PlasmaComponents3.Switch {
            id: tooltipEnabledSwitch
            checked: tooltipTab.configRoot.st_tooltipEnabled
            onToggled: tooltipTab.configRoot.st_tooltipEnabled = checked
        }
        QQC2.Label {
            text: tooltipEnabledSwitch.checked ? i18n("Enabled") : i18n("Disabled")
            opacity: 0.8
        }
    }

    SectionHeader {
        title: i18n("Tooltip items settings")
        Layout.columnSpan: tooltipTab.columns
        visible: tooltipTab.configRoot.st_tooltipEnabled
    }

    // ── Location name style ──────────────────────────
    QQC2.Label {
        text: i18n("Location name:")
        visible: tooltipTab.configRoot.st_tooltipEnabled
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 14
        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        Layout.topMargin: tooltipTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : 0
    }
    RowLayout {
        visible: tooltipTab.configRoot.st_tooltipEnabled
        QQC2.ComboBox {
            id: ttLocationWrapCombo
            Layout.preferredWidth: 200
            textRole: "text"
            model: [
                {
                    text: i18n("Truncate (single line)"),
                    value: "truncate"
                },
                {
                    text: i18n("Wrap to next line"),
                    value: "wrap"
                }
            ]
            Component.onCompleted: {
                for (var i = 0; i < model.length; ++i)
                    if (model[i].value === tooltipTab.configRoot.st_tooltipLocationWrap) {
                        currentIndex = i;
                        break;
                    }
            }
            onActivated: tooltipTab.configRoot.st_tooltipLocationWrap = model[currentIndex].value
        }
    }

    // ── Tooltip size ─────────────────────────────────

    // Width
    QQC2.Label {
        text: i18n("Tooltip width:")
        visible: tooltipTab.configRoot.st_tooltipEnabled
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 14
        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        Layout.topMargin: tooltipTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : 0
    }
    RowLayout {
        visible: tooltipTab.configRoot.st_tooltipEnabled
        spacing: Kirigami.Units.smallSpacing
        QQC2.ComboBox {
            id: ttWidthModeCombo
            Layout.preferredWidth: 120
            textRole: "text"
            model: [
                {
                    text: i18n("Auto"),
                    value: "auto"
                },
                {
                    text: i18n("Manual"),
                    value: "manual"
                }
            ]
            Component.onCompleted: {
                for (var i = 0; i < model.length; ++i)
                    if (model[i].value === tooltipTab.configRoot.st_tooltipWidthMode) {
                        currentIndex = i;
                        break;
                    }
            }
            onActivated: tooltipTab.configRoot.st_tooltipWidthMode = model[currentIndex].value
        }
        PlasmaComponents3.SpinBox {
            visible: tooltipTab.configRoot.st_tooltipWidthMode === "manual"
            from: 200
            to: 800
            stepSize: 10
            value: tooltipTab.configRoot.st_tooltipWidthManual
            onValueModified: tooltipTab.configRoot.st_tooltipWidthManual = value
        }
        QQC2.Label {
            visible: tooltipTab.configRoot.st_tooltipWidthMode === "manual"
            text: i18n("px")
            opacity: 0.7
        }
    }

    // Height
    QQC2.Label {
        text: i18n("Tooltip height:")
        visible: tooltipTab.configRoot.st_tooltipEnabled
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 14
        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        Layout.topMargin: tooltipTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : 0
    }
    RowLayout {
        visible: tooltipTab.configRoot.st_tooltipEnabled
        spacing: Kirigami.Units.smallSpacing
        QQC2.ComboBox {
            id: ttHeightModeCombo
            Layout.preferredWidth: 120
            textRole: "text"
            model: [
                {
                    text: i18n("Auto"),
                    value: "auto"
                },
                {
                    text: i18n("Manual"),
                    value: "manual"
                }
            ]
            Component.onCompleted: {
                for (var i = 0; i < model.length; ++i)
                    if (model[i].value === tooltipTab.configRoot.st_tooltipHeightMode) {
                        currentIndex = i;
                        break;
                    }
            }
            onActivated: tooltipTab.configRoot.st_tooltipHeightMode = model[currentIndex].value
        }
        PlasmaComponents3.SpinBox {
            visible: tooltipTab.configRoot.st_tooltipHeightMode === "manual"
            from: 100
            to: 800
            stepSize: 10
            value: tooltipTab.configRoot.st_tooltipHeightManual
            onValueModified: tooltipTab.configRoot.st_tooltipHeightManual = value
        }
        QQC2.Label {
            visible: tooltipTab.configRoot.st_tooltipHeightMode === "manual"
            text: i18n("px")
            opacity: 0.7
        }
    }
    QQC2.Label {
        text: i18n("Prefix style:")
        visible: tooltipTab.configRoot.st_tooltipEnabled
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 14
        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        Layout.topMargin: tooltipTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : 0
    }
    RowLayout {
        visible: tooltipTab.configRoot.st_tooltipEnabled
        spacing: Kirigami.Units.smallSpacing
        PlasmaComponents3.Switch {
            id: ttUseIconsSwitch
            checked: tooltipTab.configRoot.st_tooltipUseIcons
            onToggled: tooltipTab.configRoot.st_tooltipUseIcons = checked
        }
        QQC2.Label {
            text: ttUseIconsSwitch.checked ? i18n("Icons") : i18n("Text labels (Temperature, Wind\u2026)")
            opacity: 0.8
        }
    }

    // ── Tooltip icon theme selector (hidden in Text mode or disabled tooltip) ──
    QQC2.Label {
        text: i18n("Icon theme:")
        visible: tooltipTab.configRoot.st_tooltipEnabled && tooltipTab.configRoot.st_tooltipUseIcons
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 14
        Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        Layout.topMargin: tooltipTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : 0
    }
    RowLayout {
        spacing: Kirigami.Units.largeSpacing
        visible: tooltipTab.configRoot.st_tooltipEnabled && tooltipTab.configRoot.st_tooltipUseIcons
        QQC2.ComboBox {
            id: ttIconThemeCombo
            Layout.preferredWidth: 200
            textRole: "text"
            model: [
                {
                    text: i18n("Font icons (default)"),
                    value: "wi-font"
                },
                {
                    text: i18n("Symbolic (Bundled)"),
                    value: "symbolic"
                },
                {
                    text: i18n("Flat Color (Bundled)"),
                    value: "flat-color"
                },
                {
                    text: i18n("3D Oxygen (Bundled)"),
                    value: "3d-oxygen"
                },
                {
                    text: i18n("Meteocons (Bundled)"),
                    value: "meteocons"
                },
                {
                    text: i18n("Custom"),
                    value: "custom"
                }
            ]
            // Re-read st_tooltipIconTheme. Also called via iconThemesSynced when
            // another tab applied a theme here, or the scope dialog was cancelled.
            function syncFromConfig() {
                var idx = 0;
                for (var i = 0; i < model.length; ++i)
                    if (model[i].value === tooltipTab.configRoot.st_tooltipIconTheme) {
                        idx = i;
                        break;
                    }
                currentIndex = idx;
            }
            Component.onCompleted: syncFromConfig()
            // Asks "Apply everywhere / only here / Cancel" when the theme also
            // exists in other icon theme settings (see configAppearance.qml).
            onActivated: tooltipTab.configRoot.requestIconTheme("tooltip", model[currentIndex].value)
        }
        QQC2.Label {
            text: i18n("Size:")
            visible: ttIconThemeCombo.model[ttIconThemeCombo.currentIndex].value !== "wi-font"
            opacity: 0.8
        }
        QQC2.ComboBox {
            id: ttIconSizeCombo
            visible: ttIconThemeCombo.model[ttIconThemeCombo.currentIndex].value !== "wi-font"
            Layout.preferredWidth: 90
            textRole: "text"
            model: [
                {
                    text: "16 px",
                    value: 16
                },
                {
                    text: "22 px",
                    value: 22
                },
                {
                    text: "24 px",
                    value: 24
                },
                {
                    text: "32 px",
                    value: 32
                }
            ]
            Component.onCompleted: {
                for (var i = 0; i < model.length; ++i)
                    if (model[i].value === tooltipTab.configRoot.st_tooltipIconSize) {
                        currentIndex = i;
                        break;
                    }
                if (currentIndex < 0)
                    currentIndex = 1;
            }
            onActivated: tooltipTab.configRoot.st_tooltipIconSize = model[currentIndex].value
        }
    }
    // Custom theme hint (hidden in Text mode or disabled tooltip)
    Item {
        // empty label cell: keeps the control in the second column
        visible: tooltipTab.columns === 2 && (tooltipTab.configRoot.st_tooltipEnabled && tooltipTab.configRoot.st_tooltipUseIcons && ttIconThemeCombo.model[ttIconThemeCombo.currentIndex].value === "custom")
        implicitWidth: 0
        implicitHeight: 0
    }
    RowLayout {
        Layout.fillWidth: true
        visible: tooltipTab.configRoot.st_tooltipEnabled && tooltipTab.configRoot.st_tooltipUseIcons && ttIconThemeCombo.model[ttIconThemeCombo.currentIndex].value === "custom"
        spacing: Kirigami.Units.largeSpacing
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: Kirigami.Units.smallSpacing
            QQC2.Label {
                text: i18n("Uses KDE system icons by default. Click the button to customise each item's icon.")
                opacity: 0.65
                font: Kirigami.Theme.smallFont
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.maximumWidth: 220
            }
        }
        QQC2.Button {
            text: i18n("Set your own icons\u2026")
            icon.name: "color-picker"
            onClicked: {
                tooltipTab.configRoot.initTooltipModel();
                tooltipTab.pushSubPage();
            }
        }
    }

    SectionHeader {
        title: i18n("Tooltip items")
        Layout.columnSpan: tooltipTab.columns
        Layout.topMargin: Kirigami.Units.largeSpacing
        visible: tooltipTab.configRoot.st_tooltipEnabled
    }
    QQC2.Label {
        text: i18n("Tooltip items:")
        visible: tooltipTab.configRoot.st_tooltipEnabled
        wrapMode: Text.Wrap
        Layout.maximumWidth: Kirigami.Units.gridUnit * 14
        Layout.alignment: Qt.AlignLeft | Qt.AlignTop
        Layout.topMargin: tooltipTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
    }
    Item {
        visible: tooltipTab.configRoot.st_tooltipEnabled
        implicitWidth: ttPreviewRow.implicitWidth
        implicitHeight: ttPreviewRow.implicitHeight
        RowLayout {
            id: ttPreviewRow
            spacing: 10
            Flow {
                spacing: 4
                Layout.maximumWidth: 260
                Repeater {
                    model: tooltipTab.configRoot.st_tooltipItemOrder.split(";").filter(function (t) {
                        return t.length > 0;
                    })
                    delegate: Rectangle {
                        radius: 3
                        color: Qt.rgba(1, 1, 1, 0.10)
                        border.color: Qt.rgba(1, 1, 1, 0.22)
                        border.width: 1
                        implicitWidth: ttChipLbl.implicitWidth + 10
                        implicitHeight: ttChipLbl.implicitHeight + 6
                        QQC2.Label {
                            id: ttChipLbl
                            anchors.centerIn: parent
                            text: {
                                var d = modelData.trim();
                                for (var i = 0; i < tooltipTab.configRoot.allTooltipDefs.length; ++i)
                                    if (tooltipTab.configRoot.allTooltipDefs[i].itemId === d)
                                        return tooltipTab.configRoot.allTooltipDefs[i].label;
                                return d;
                            }
                        }
                    }
                }
            }
            QQC2.Button {
                text: i18n("Configure\u2026")
                icon.name: "configure"
                onClicked: {
                    tooltipTab.configRoot.initTooltipModel();
                    tooltipTab.pushSubPage();
                }
            }
        }
    }

    // Invisible filler row: it lets the second column take ALL spare width, so the
    // label column keeps its width when rows are shown or hidden.
    Item {
        visible: tooltipTab.columns === 2
        implicitWidth: 0
        implicitHeight: 0
    }
    Item {
        visible: tooltipTab.columns === 2
        Layout.fillWidth: true
        implicitWidth: 0
        implicitHeight: 0
    }
}
