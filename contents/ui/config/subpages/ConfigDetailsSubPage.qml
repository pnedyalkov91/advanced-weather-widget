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
 * ConfigDetailsSubPage - extracted from configAppearance.qml
 * Requires: required property var configRoot
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: detailsSubPageRoot
    required property var configRoot
    required property var workingModel   // pass detailsWorkingModel or simpleWorkingModel at push time
    property string mode: "details"   // "details" | "simple"
    spacing: 0

    readonly property bool isSimple: mode === "simple"

    // Redirect to the right config key / model / helpers based on mode
    property string _savedOrder: isSimple ? configRoot.st_widgetSimpleDetailsOrder : configRoot.st_widgetDetailsOrder
    property string _savedIcons: isSimple ? configRoot.st_widgetSimpleDetailsItemIcons : configRoot.st_widgetDetailsItemIcons
    property string _savedCustomIcons: isSimple ? "" : configRoot.st_widgetDetailsCustomIcons

    function _applyItems() {
        isSimple ? configRoot.applySimpleItems() : configRoot.applyDetailsItems();
    }
    function _firstDisabled() {
        return isSimple ? configRoot.firstSimpleDisabledIndex() : configRoot.firstDetailsDisabledIndex();
    }

    Component.onCompleted: isSimple ? configRoot.initSimpleModel() : configRoot.initDetailsModel()

    QQC2.Dialog {
        id: detailsLeaveDialog
        title: i18n("Apply Settings?")
        modal: true
        parent: QQC2.Overlay.overlay
        anchors.centerIn: parent
        standardButtons: QQC2.Dialog.NoButton
        QQC2.Label {
            text: i18n("Keep the changes you made to Details Items?")
            wrapMode: Text.WordWrap
        }
        footer: QQC2.DialogButtonBox {
            QQC2.Button {
                text: i18n("Keep Changes")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.AcceptRole
                onClicked: {
                    detailsLeaveDialog.accept();
                    stack.pop();
                }
            }
            QQC2.Button {
                text: i18n("Discard")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.DestructiveRole
                onClicked: {
                    if (detailsSubPageRoot.isSimple) {
                        configRoot.st_widgetSimpleDetailsOrder = detailsSubPageRoot._savedOrder;
                        configRoot.st_widgetSimpleDetailsItemIcons = detailsSubPageRoot._savedIcons;
                    } else {
                        configRoot.st_widgetDetailsOrder = detailsSubPageRoot._savedOrder;
                        configRoot.st_widgetDetailsItemIcons = detailsSubPageRoot._savedIcons;
                        configRoot.st_widgetDetailsCustomIcons = detailsSubPageRoot._savedCustomIcons;
                    }
                    detailsLeaveDialog.close();
                    stack.pop();
                }
            }
            QQC2.Button {
                text: i18n("Cancel")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.RejectRole
                onClicked: detailsLeaveDialog.close()
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 4
        Layout.leftMargin: 4
        Layout.rightMargin: 8
        Layout.bottomMargin: 4
        spacing: 4
        QQC2.Button {
            icon.name: "go-previous"
            text: i18n("Back")
            flat: true
            onClicked: {
                var curOrder = detailsSubPageRoot.isSimple ? configRoot.st_widgetSimpleDetailsOrder : configRoot.st_widgetDetailsOrder;
                var curIcons = detailsSubPageRoot.isSimple ? configRoot.st_widgetSimpleDetailsItemIcons : configRoot.st_widgetDetailsItemIcons;
                var curCustom = detailsSubPageRoot.isSimple ? "" : configRoot.st_widgetDetailsCustomIcons;
                if (curOrder !== detailsSubPageRoot._savedOrder || curIcons !== detailsSubPageRoot._savedIcons || curCustom !== detailsSubPageRoot._savedCustomIcons)
                    detailsLeaveDialog.open();
                else
                    stack.pop();
            }
        }
        QQC2.Label {
            Layout.fillWidth: true
            text: detailsSubPageRoot.isSimple ? i18n("Simple Mode Items") : i18n("Details Items")
            font.bold: true
        }
    }
    Kirigami.Separator {
        Layout.fillWidth: true
    }
    QQC2.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentWidth: availableWidth
        ListView {
            id: detailsList
            width: parent.width
            implicitHeight: contentHeight
            clip: true
            spacing: 0
            model: detailsSubPageRoot.workingModel
            highlightMoveDuration: Kirigami.Units.longDuration
            displaced: Transition {
                YAnimator {
                    duration: Kirigami.Units.longDuration
                }
            }
            section.property: "itemEnabled"
            section.criteria: ViewSection.FullString
            section.delegate: Kirigami.ListSectionHeader {
                required property string section
                width: detailsList.width
                label: section === "true" ? i18n("Shown") : i18n("Hidden")
            }
            delegate: Item {
                id: detailsDelegateRoot
                property bool settingsExpanded: false
                width: detailsList.width
                implicitHeight: detailsDelegateCol.implicitHeight
                ColumnLayout {
                    id: detailsDelegateCol
                    spacing: 0
                    width: parent.width
                    QQC2.ItemDelegate {
                        id: detailsRowDelegate
                        Layout.fillWidth: true
                        hoverEnabled: true
                        down: false
                        contentItem: RowLayout {
                            spacing: Kirigami.Units.smallSpacing
                            // ── Drag handle (only active for enabled items) ──────
                            Kirigami.ListItemDragHandle {
                                listItem: detailsRowDelegate
                                listView: detailsList
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.0
                                onMoveRequested: function (oldIndex, newIndex) {
                                    var boundary = detailsSubPageRoot._firstDisabled();
                                    var clamped = (boundary < 0) ? newIndex : Math.min(newIndex, boundary - 1);
                                    if (clamped !== oldIndex)
                                        detailsSubPageRoot.workingModel.move(oldIndex, clamped, 1);
                                }
                                onDropped: detailsSubPageRoot._applyItems()
                            }
                            // ── Item icon - mirrors the active widget icon theme ──
                            Item {
                                visible: !((model.itemId === "suntimes" || model.itemId === "moonphase") && configRoot.st_widgetIconTheme === "kde")
                                implicitWidth: Kirigami.Units.iconSizes.smallMedium
                                implicitHeight: Kirigami.Units.iconSizes.smallMedium
                                opacity: model.itemEnabled ? 1.0 : 0.35
                                // wi-font glyph
                                Text {
                                    anchors.centerIn: parent
                                    text: model.itemWiChar
                                    font.family: configRoot.wiFontReady ? configRoot.wiFontFamily : ""
                                    font.pixelSize: Kirigami.Units.iconSizes.smallMedium - 2
                                    color: Kirigami.Theme.textColor
                                    visible: configRoot.st_widgetIconTheme === "wi-font" && model.itemWiChar.length > 0 && configRoot.wiFontReady
                                }
                                // KDE / wi-font fallback
                                Kirigami.Icon {
                                    anchors.fill: parent
                                    source: model.itemFallback
                                    visible: (configRoot.st_widgetIconTheme === "wi-font" && (model.itemWiChar.length === 0 || !configRoot.wiFontReady)) || configRoot.st_widgetIconTheme === "kde"
                                    color: Kirigami.Theme.textColor
                                }
                                // KDE custom icon (overridden by the user)
                                Kirigami.Icon {
                                    anchors.fill: parent
                                    visible: configRoot.st_widgetIconTheme === "kde" && configRoot.getDetailsCustomIcon(model.itemId).length > 0
                                    source: {
                                        var _w = configRoot.st_widgetDetailsCustomIcons;
                                        var saved = configRoot.getDetailsCustomIcon(model.itemId);
                                        return saved.length > 0 ? saved : "";
                                    }
                                    color: Kirigami.Theme.textColor
                                }
                                // SVG theme icon (symbolic / flat-color / 3d-oxygen / meteocons)
                                Kirigami.Icon {
                                    anchors.fill: parent
                                    visible: configRoot.st_widgetIconTheme !== "wi-font" && configRoot.st_widgetIconTheme !== "kde" && configRoot.st_widgetIconTheme.length > 0
                                    source: {
                                        var th = configRoot.st_widgetIconTheme;
                                        if (!th || th === "wi-font" || th === "kde")
                                            return "";
                                        var b = configRoot.iconsBase + th + "/wi-";
                                        var id = model.itemId;
                                        if (id === "feelslike" || id === "dewpoint")
                                            return b + "thermometer.svg";
                                        if (id === "humidity")
                                            return b + "humidity.svg";
                                        if (id === "pressure")
                                            return b + "barometer.svg";
                                        if (id === "wind")
                                            return b + "strong-wind.svg";
                                        if (id === "suntimes")
                                            return b + "sunrise.svg";
                                        if (id === "moonphase")
                                            return b + "moon-alt-full.svg";
                                        if (id === "visibility")
                                            return b + "fog.svg";
                                        if (id === "condition")
                                            return b + "day-cloudy.svg";
                                        if (id === "preciprate")
                                            return b + "raindrop.svg";
                                        if (id === "precipsum")
                                            return b + "flood.svg";
                                        if (id === "uvindex")
                                            return b + "hot.svg";
                                        if (id === "airquality")
                                            return b + "smog.svg";
                                        if (id === "alerts")
                                            return b + "storm-warning.svg";
                                        if (id === "snowcover")
                                            return b + "snowflake-cold.svg";
                                        if (id === "pollen")
                                            return b + "sandstorm.svg";
                                        if (id === "spaceweather")
                                            return b + "stars.svg";
                                        if (id === "datetime")
                                            return b + "time-3.svg";
                                        if (id === "nextrain")
                                            return b + "umbrella.svg";
                                        if (id === "outside")
                                            return b + "day-sunny.svg";
                                        if (id === "yesterday")
                                            return b + "thermometer.svg";
                                        return "";
                                    }
                                    isMask: configRoot.st_widgetIconTheme === "symbolic"
                                    color: Kirigami.Theme.textColor
                                }
                            }
                            // ── Dual icons for suntimes (KDE themes) ─────────────
                            Row {
                                visible: model.itemId === "suntimes" && configRoot.st_widgetIconTheme === "kde"
                                spacing: 2
                                opacity: model.itemEnabled ? 1.0 : 0.35
                                Kirigami.Icon {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    source: {
                                        var _w = configRoot.st_widgetDetailsCustomIcons;
                                        var saved = configRoot.getDetailsCustomIcon("suntimes-sunrise");
                                        return saved.length > 0 ? saved : "weather-clear";
                                    }
                                    color: Kirigami.Theme.textColor
                                }
                                Kirigami.Separator {
                                    width: 1
                                    height: Kirigami.Units.iconSizes.smallMedium
                                }
                                Kirigami.Icon {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    source: {
                                        var _w = configRoot.st_widgetDetailsCustomIcons;
                                        var saved = configRoot.getDetailsCustomIcon("suntimes-sunset");
                                        return saved.length > 0 ? saved : "weather-clear";
                                    }
                                    color: Kirigami.Theme.textColor
                                }
                            }
                            // ── Dual icons for moonphase (KDE themes) ────────────
                            Row {
                                visible: model.itemId === "moonphase" && configRoot.st_widgetIconTheme === "kde"
                                spacing: 2
                                opacity: model.itemEnabled ? 1.0 : 0.35
                                Kirigami.Icon {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    source: {
                                        var _w = configRoot.st_widgetDetailsCustomIcons;
                                        var saved = configRoot.getDetailsCustomIcon("moonrise");
                                        return saved.length > 0 ? saved : "weather-clear-night";
                                    }
                                    color: Kirigami.Theme.textColor
                                }
                                Kirigami.Separator {
                                    width: 1
                                    height: Kirigami.Units.iconSizes.smallMedium
                                }
                                Kirigami.Icon {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    source: {
                                        var _w = configRoot.st_widgetDetailsCustomIcons;
                                        var saved = configRoot.getDetailsCustomIcon("moonset");
                                        return saved.length > 0 ? saved : "weather-clear-night";
                                    }
                                    color: Kirigami.Theme.textColor
                                }
                            }
                            // ── Labels ───────────────────────────────────────────
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: model.itemLabel
                                    elide: Text.ElideRight
                                    opacity: model.itemEnabled ? 1.0 : 0.55
                                }
                                QQC2.Label {
                                    Layout.fillWidth: true
                                    text: model.itemDesc
                                    font: Kirigami.Theme.smallFont
                                    elide: Text.ElideRight
                                    opacity: 0.55
                                }
                            }
                            // ── Configure button (suntimes / moonphase / airquality / pollen / spaceweather / datetime) ──────────
                            QQC2.ToolButton {
                                visible: model.itemId === "suntimes" || model.itemId === "moonphase" || model.itemId === "airquality" || model.itemId === "pollen" || model.itemId === "spaceweather" || model.itemId === "datetime"
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.3
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: "configure"
                                checkable: true
                                checked: detailsDelegateRoot.settingsExpanded
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: {
                                    if (model.itemId === "suntimes")
                                        return i18n("Sun times options");
                                    if (model.itemId === "moonphase")
                                        return i18n("Moon phase options");
                                    if (model.itemId === "airquality")
                                        return i18n("Air quality options");
                                    if (model.itemId === "pollen")
                                        return i18n("Pollen options");
                                    if (model.itemId === "spaceweather")
                                        return i18n("Space weather options");
                                    if (model.itemId === "datetime")
                                        return i18n("Date / Time options");
                                    return i18n("Options");
                                }
                                onClicked: detailsDelegateRoot.settingsExpanded = !detailsDelegateRoot.settingsExpanded
                            }
                            // ── Configure icon button (KDE themes, suntimes/moonphase) - opens shared iconConfigDialog ──
                            QQC2.ToolButton {
                                visible: configRoot.st_widgetIconTheme === "kde" && (model.itemId === "suntimes" || model.itemId === "moonphase")
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.3
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: "color-picker"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: i18n("Configure icon\u2026")
                                onClicked: {
                                    iconConfigDialog.context = "details";
                                    iconConfigDialog.itemId = model.itemId;
                                    iconConfigDialog.itemLabel = model.itemLabel;
                                    iconConfigDialog.itemFallback = model.itemFallback;
                                    iconConfigDialog.isSuntimes = (model.itemId === "suntimes");
                                    iconConfigDialog.isMoonphase = (model.itemId === "moonphase");
                                    iconConfigDialog.open();
                                }
                            }
                            // ── Icon picker button (KDE themes, non-suntimes/moonphase) ──
                            QQC2.ToolButton {
                                visible: configRoot.st_widgetIconTheme === "kde" && model.itemId !== "suntimes" && model.itemId !== "moonphase"
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.3
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: "color-picker"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: i18n("Configure icon\u2026")
                                onClicked: {
                                    iconConfigDialog.context = "details";
                                    iconConfigDialog.itemId = model.itemId;
                                    iconConfigDialog.itemLabel = model.itemLabel;
                                    iconConfigDialog.itemFallback = model.itemFallback;
                                    iconConfigDialog.isSuntimes = false;
                                    iconConfigDialog.isMoonphase = false;
                                    iconConfigDialog.open();
                                }
                            }
                            // ── Eye toggle - show/hide prefix icon ────────────────
                            QQC2.ToolButton {
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.25
                                icon.name: model.itemShowIcon ? "view-visible" : "view-hidden"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: model.itemShowIcon ? i18n("Hide prefix icon") : i18n("Show prefix icon")
                                onClicked: {
                                    detailsSubPageRoot.workingModel.setProperty(model.index, "itemShowIcon", !model.itemShowIcon);
                                    detailsSubPageRoot._applyItems();
                                }
                            }
                            // ── Enable / disable toggle ───────────────────────────
                            QQC2.ToolButton {
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: model.itemEnabled ? "font-enable" : "font-disable"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: model.itemEnabled ? i18n("Hide from details") : i18n("Show in details")
                                onClicked: {
                                    var idx = model.index;
                                    var nowOn = !model.itemEnabled;
                                    var wm = detailsSubPageRoot.workingModel;
                                    if (!nowOn)
                                        detailsDelegateRoot.settingsExpanded = false;
                                    wm.setProperty(idx, "itemEnabled", nowOn);
                                    var boundary = detailsSubPageRoot._firstDisabled();
                                    if (nowOn) {
                                        if (boundary > 0 && idx >= boundary)
                                            wm.move(idx, boundary - 1, 1);
                                    } else {
                                        var lastEnabled = -1;
                                        for (var i = 0; i < wm.count; ++i)
                                            if (wm.get(i).itemEnabled)
                                                lastEnabled = i;
                                        if (lastEnabled >= 0 && idx <= lastEnabled)
                                            wm.move(idx, lastEnabled, 1);
                                        else if (lastEnabled < 0 && idx > 0)
                                            wm.move(idx, 0, 1);
                                    }
                                    detailsSubPageRoot._applyItems();
                                }
                            }
                        }
                    }
                    // ── Inline suntimes options (non-KDE themes) ──────────
                    RowLayout {
                        visible: model.itemId === "suntimes" && detailsDelegateRoot.settingsExpanded
                        Layout.fillWidth: true
                        Layout.leftMargin: Kirigami.Units.iconSizes.smallMedium * 2 + Kirigami.Units.largeSpacing * 2
                        Layout.rightMargin: Kirigami.Units.largeSpacing
                        Layout.bottomMargin: Kirigami.Units.smallSpacing
                        spacing: Kirigami.Units.largeSpacing
                        QQC2.Label {
                            text: i18n("Sun times mode:")
                            font: Kirigami.Theme.smallFont
                            opacity: 0.8
                        }
                        QQC2.ComboBox {
                            id: sunTimesInlineCombo
                            Layout.fillWidth: true
                            model: [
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
                            textRole: "text"
                            Component.onCompleted: {
                                for (var i = 0; i < model.length; ++i)
                                    if (model[i].value === configRoot.st_widgetSunTimesMode) {
                                        currentIndex = i;
                                        break;
                                    }
                            }
                            onActivated: configRoot.st_widgetSunTimesMode = model[currentIndex].value
                        }
                    }
                    // ── Inline moonphase options (non-KDE themes) ─────────
                    RowLayout {
                        visible: model.itemId === "moonphase" && detailsDelegateRoot.settingsExpanded
                        Layout.fillWidth: true
                        Layout.leftMargin: Kirigami.Units.iconSizes.smallMedium * 2 + Kirigami.Units.largeSpacing * 2
                        Layout.rightMargin: Kirigami.Units.largeSpacing
                        Layout.bottomMargin: Kirigami.Units.smallSpacing
                        spacing: Kirigami.Units.largeSpacing
                        QQC2.Label {
                            text: i18n("Moon mode:")
                            font: Kirigami.Theme.smallFont
                            opacity: 0.8
                        }
                        QQC2.ComboBox {
                            id: moonModeInlineCombo
                            Layout.fillWidth: true
                            model: [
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
                            textRole: "text"
                            Component.onCompleted: {
                                for (var i = 0; i < model.length; ++i)
                                    if (model[i].value === configRoot.st_widgetMoonMode) {
                                        currentIndex = i;
                                        break;
                                    }
                            }
                            onActivated: configRoot.st_widgetMoonMode = model[currentIndex].value
                        }
                    }
                    // ── Inline air quality options ─────────────────────────
                    ExpandedItemsOptions {
                        visible: model.itemId === "airquality" && detailsDelegateRoot.settingsExpanded
                        configRoot: detailsSubPageRoot.configRoot
                        cfgKey: "st_aqiExpandedItems"
                        headline: i18n("Show pollutants in expanded view:")
                        choices: [
                            { key: "pm2_5", text: i18n("PM2.5") },
                            { key: "pm10", text: i18n("PM10") },
                            { key: "no2", text: i18n("NO₂") },
                            { key: "o3", text: i18n("O₃") },
                            { key: "so2", text: i18n("SO₂") },
                            { key: "co", text: i18n("CO") }
                        ]
                    }
                    // ── Inline pollen options ───────────────────────────────
                    ExpandedItemsOptions {
                        visible: model.itemId === "pollen" && detailsDelegateRoot.settingsExpanded
                        configRoot: detailsSubPageRoot.configRoot
                        cfgKey: "st_pollenExpandedItems"
                        headline: i18n("Show pollen types in expanded view:")
                        choices: [
                            { key: "alder", text: i18n("Alder") },
                            { key: "birch", text: i18n("Birch") },
                            { key: "grass", text: i18n("Grass") },
                            { key: "mugwort", text: i18n("Mugwort") },
                            { key: "olive", text: i18n("Olive") },
                            { key: "ragweed", text: i18n("Ragweed") }
                        ]
                    }
                    // ── Inline space weather options ────────────────────────
                    ExpandedItemsOptions {
                        visible: model.itemId === "spaceweather" && detailsDelegateRoot.settingsExpanded
                        configRoot: detailsSubPageRoot.configRoot
                        cfgKey: "st_spaceWeatherExpandedItems"
                        headline: i18n("Show space weather items in expanded view:")
                        choices: [
                            { key: "gscale", text: i18n("Geomagnetic Storm") },
                            { key: "kp", text: i18n("Kp Index") },
                            { key: "solarwind", text: i18n("Solar Wind") },
                            { key: "aurora", text: i18n("Aurora Visibility") },
                            { key: "bz", text: i18n("Magnetic Field (Bz)") },
                            { key: "xray", text: i18n("X-ray Flare Class") }
                        ]
                    }
                    // ── Inline datetime options ─────────────────────────────
                    ColumnLayout {
                        visible: model.itemId === "datetime" && detailsDelegateRoot.settingsExpanded
                        Layout.fillWidth: true
                        Layout.leftMargin: Kirigami.Units.iconSizes.smallMedium * 2 + Kirigami.Units.largeSpacing * 2
                        Layout.rightMargin: Kirigami.Units.largeSpacing
                        Layout.bottomMargin: Kirigami.Units.smallSpacing
                        spacing: Kirigami.Units.smallSpacing
                        QQC2.Label {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            text: i18n("Date and time formats are set in Misc → Date and Time.")
                            font: Kirigami.Theme.smallFont
                            opacity: 0.6
                        }
                        // First day of week row
                        RowLayout {
                            spacing: Kirigami.Units.smallSpacing
                            QQC2.Label {
                                text: i18n("First day of week:")
                                font: Kirigami.Theme.smallFont
                                opacity: 0.8
                            }
                            QQC2.ComboBox {
                                id: calFirstDowCombo
                                Layout.fillWidth: true
                                textRole: "text"
                                readonly property var _opts: [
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
                                model: _opts
                                currentIndex: {
                                    var v = configRoot.st_calendarFirstDayOfWeek;
                                    for (var i = 0; i < _opts.length; i++)
                                        if (_opts[i].value === v)
                                            return i;
                                    return 0;
                                }
                                onActivated: configRoot.st_calendarFirstDayOfWeek = _opts[currentIndex].value
                            }
                        }
                    }
                    Kirigami.Separator {
                        Layout.fillWidth: true
                        opacity: 0.4
                    }
                }
            }
        }
    }
    // ── Button guide ──────────────────────────────────────────────────
    Kirigami.Separator {
        Layout.fillWidth: true
    }
    ColumnLayout {
        Layout.fillWidth: true
        Layout.margins: Kirigami.Units.smallSpacing
        spacing: Kirigami.Units.smallSpacing
        QQC2.Label {
            text: i18n("Button guide")
            font.bold: true
            opacity: 0.85
        }
        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing
            RowLayout {
                spacing: 4
                Kirigami.Icon {
                    source: "handle-sort"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: i18n("Drag to reorder shown items")
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }
            RowLayout {
                spacing: 4
                Kirigami.Icon {
                    source: "view-visible"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: i18n("Show / hide the prefix icon")
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }
            RowLayout {
                visible: configRoot.st_widgetIconTheme === "kde"
                spacing: 4
                Kirigami.Icon {
                    source: "color-picker"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: i18n("Choose a custom icon for this item")
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }
            RowLayout {
                spacing: 4
                Kirigami.Icon {
                    source: "configure"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: i18n("Configure display mode options")
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }
            RowLayout {
                spacing: 4
                Kirigami.Icon {
                    source: "font-enable"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: i18n("Show or hide this detail item")
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }
        }
    }
}
