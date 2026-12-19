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
 * ItemOrderSubPage - the "choose and order the items" page that Panel Items and Tooltip Items share.
 * ConfigPanelSubPage.qml and ConfigTooltipSubPage.qml are thin wrappers that set `kind` and the texts.
 * Requires: configRoot (the settings page), workingModel (its ListModel for this list)
 * Reaches by name (declared in configAppearance.qml, found through the enclosing scope): stack, iconConfigDialog, conditionIconDialog
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: pageRoot
    required property var configRoot
    required property var workingModel          // panelWorkingModel / tooltipWorkingModel of configAppearance.qml
    required property string kind              // "panel" | "tooltip": picks the st_<kind>... keys and the apply / first-disabled helpers
    property string customIconFn: "getCustomIcon"   // name of the configRoot function that returns an item's custom icon
    required property string pageTitle          // texts and option lists come from the wrapper so they stay visible to string extraction
    required property string keepChangesText
    required property string showIconTip
    required property string enableTip
    required property var sunTimesModes
    spacing: 0

    readonly property string _cap: kind.charAt(0).toUpperCase() + kind.slice(1)
    function _cfg(name) { return configRoot["st_" + kind + name]; }
    function _setCfg(name, value) { configRoot["st_" + kind + name] = value; }
    function _apply() { configRoot["apply" + _cap + "Items"](); }
    function _firstDisabled() { return configRoot["first" + _cap + "DisabledIndex"](); }

    // Snapshot state captured when sub-page opens - used to restore on Discard
    property string _savedOrder: _cfg("ItemOrder")
    property string _savedIcons: _cfg("ItemIcons")

    QQC2.Dialog {
        id: leaveDialog
        title: i18n("Apply Settings?")
        modal: true
        parent: QQC2.Overlay.overlay
        anchors.centerIn: parent
        standardButtons: QQC2.Dialog.NoButton
        QQC2.Label {
            text: keepChangesText
            wrapMode: Text.WordWrap
        }
        footer: QQC2.DialogButtonBox {
            QQC2.Button {
                text: i18n("Keep Changes")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.AcceptRole
                onClicked: {
                    leaveDialog.accept();
                    stack.pop();
                }
            }
            QQC2.Button {
                text: i18n("Discard")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.DestructiveRole
                onClicked: {
                    _setCfg("ItemOrder", pageRoot._savedOrder);
                    _setCfg("ItemIcons", pageRoot._savedIcons);
                    leaveDialog.close();
                    stack.pop();
                }
            }
            QQC2.Button {
                text: i18n("Cancel")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.RejectRole
                onClicked: leaveDialog.close()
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
                // Show confirm if anything changed from the snapshot
                if (_cfg("ItemOrder") !== pageRoot._savedOrder || _cfg("ItemIcons") !== pageRoot._savedIcons)
                    leaveDialog.open();
                else
                    stack.pop();
            }
        }
        QQC2.Label {
            Layout.fillWidth: true
            text: pageTitle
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
            id: itemList
            width: parent.width
            implicitHeight: contentHeight
            clip: true
            spacing: 0
            model: workingModel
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
                width: itemList.width
                label: section === "true" ? i18n("Enabled") : i18n("Available")
            }
            delegate: Item {
                id: delegateRoot
                property bool settingsExpanded: false
                width: itemList.width
                implicitHeight: delegateCol.implicitHeight
                ColumnLayout {
                    id: delegateCol
                    spacing: 0
                    width: parent.width
                    QQC2.ItemDelegate {
                        id: rowDelegate
                        Layout.fillWidth: true
                        hoverEnabled: true
                        down: false
                        contentItem: RowLayout {
                            spacing: Kirigami.Units.smallSpacing
                            Kirigami.ListItemDragHandle {
                                listItem: rowDelegate
                                listView: itemList
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.0
                                onMoveRequested: function (oldIndex, newIndex) {
                                    var boundary = _firstDisabled();
                                    var clamped = (boundary < 0) ? newIndex : Math.min(newIndex, boundary - 1);
                                    if (clamped !== oldIndex)
                                        workingModel.move(oldIndex, clamped, 1);
                                }
                                onDropped: _apply()
                            }
                            // Icon - mirrors the active panel icon theme so
                            // the preview matches what appears on the panel.
                            Item {
                                visible: model.itemId !== "suntimes" && model.itemId !== "moonphase"
                                implicitWidth: Kirigami.Units.iconSizes.smallMedium
                                implicitHeight: Kirigami.Units.iconSizes.smallMedium
                                opacity: model.itemEnabled ? 1.0 : 0.35

                                // wi-font char (default theme)
                                Text {
                                    anchors.centerIn: parent
                                    text: model.itemWiChar
                                    font.family: configRoot.wiFontReady ? configRoot.wiFontFamily : ""
                                    font.pixelSize: Kirigami.Units.iconSizes.smallMedium - 2
                                    color: Kirigami.Theme.textColor
                                    visible: _cfg("IconTheme") === "wi-font" && model.itemWiChar.length > 0 && configRoot.wiFontReady
                                }
                                // Kirigami fallback for wi-font (no char) or KDE theme
                                Kirigami.Icon {
                                    anchors.fill: parent
                                    source: model.itemFallback
                                    visible: (_cfg("IconTheme") === "wi-font" && (model.itemWiChar.length === 0 || !configRoot.wiFontReady)) || _cfg("IconTheme") === "kde"
                                    // "custom" has its own preview block below
                                }
                                // SVG theme icon (symbolic / flat-color / 3d-oxygen / meteocons)
                                Kirigami.Icon {
                                    anchors.fill: parent
                                    visible: _cfg("IconTheme") !== "wi-font" && _cfg("IconTheme") !== "kde" && _cfg("IconTheme") !== "custom" && _cfg("IconTheme").length > 0
                                    source: {
                                        var th = _cfg("IconTheme");
                                        if (!th || th === "wi-font" || th === "kde" || th === "custom")
                                            return "";
                                        var b = configRoot.iconsBase + th + "/wi-";
                                        var id = model.itemId;
                                        if (id === "temperature" || id === "feelslike")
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
                                        if (id === "condition")
                                            return b + "day-cloudy.svg";
                                        if (id === "location")
                                            return b + "wind-deg.svg";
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
                                        return "";
                                    }
                                    isMask: _cfg("IconTheme") === "symbolic"
                                    color: Kirigami.Theme.textColor
                                }
                                // Custom theme: show the saved custom icon (falls back to KDE default)
                                // For condition: always show weather-clear (or saved condition-clear) as preview
                                Kirigami.Icon {
                                    anchors.fill: parent
                                    visible: _cfg("IconTheme") === "custom"
                                    source: {
                                        var _w = _cfg("CustomIcons");
                                        if (model.itemId === "condition") {
                                            var m = configRoot.parseCustomIcons(_cfg("CustomIcons"));
                                            return ("condition-clear" in m && m["condition-clear"].length > 0) ? m["condition-clear"] : "weather-clear";
                                        }
                                        var saved = configRoot[customIconFn](model.itemId);
                                        return saved.length > 0 ? saved : model.itemFallback;
                                    }
                                }
                            }
                            // ── Dual icons for suntimes (sunrise | sunset) ───────
                            Row {
                                visible: model.itemId === "suntimes"
                                spacing: 2
                                opacity: model.itemEnabled ? 1.0 : 0.35
                                Item {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    Text {
                                        anchors.centerIn: parent
                                        text: "\uF051"
                                        font.family: configRoot.wiFontReady ? configRoot.wiFontFamily : ""
                                        font.pixelSize: parent.width - 2
                                        color: Kirigami.Theme.textColor
                                        visible: _cfg("IconTheme") === "wi-font" && configRoot.wiFontReady
                                    }
                                    Kirigami.Icon {
                                        anchors.fill: parent
                                        visible: _cfg("IconTheme") !== "wi-font" || !configRoot.wiFontReady
                                        source: {
                                            var th = _cfg("IconTheme");
                                            if (th === "custom") {
                                                var _w = _cfg("CustomIcons");
                                                var s = configRoot[customIconFn]("suntimes-sunrise");
                                                return s.length > 0 ? s : "weather-sunrise";
                                            }
                                            if (th === "kde" || th === "wi-font")
                                                return "weather-sunrise";
                                            return configRoot.iconsBase + th + "/wi-sunrise.svg";
                                        }
                                        isMask: _cfg("IconTheme") === "symbolic"
                                        color: Kirigami.Theme.textColor
                                    }
                                }
                                Kirigami.Separator {
                                    width: 1
                                    height: Kirigami.Units.iconSizes.smallMedium
                                }
                                Item {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    Text {
                                        anchors.centerIn: parent
                                        text: "\uF052"
                                        font.family: configRoot.wiFontReady ? configRoot.wiFontFamily : ""
                                        font.pixelSize: parent.width - 2
                                        color: Kirigami.Theme.textColor
                                        visible: _cfg("IconTheme") === "wi-font" && configRoot.wiFontReady
                                    }
                                    Kirigami.Icon {
                                        anchors.fill: parent
                                        visible: _cfg("IconTheme") !== "wi-font" || !configRoot.wiFontReady
                                        source: {
                                            var th = _cfg("IconTheme");
                                            if (th === "custom") {
                                                var _w = _cfg("CustomIcons");
                                                var s = configRoot[customIconFn]("suntimes-sunset");
                                                return s.length > 0 ? s : "weather-sunset";
                                            }
                                            if (th === "kde" || th === "wi-font")
                                                return "weather-sunset";
                                            return configRoot.iconsBase + th + "/wi-sunset.svg";
                                        }
                                        isMask: _cfg("IconTheme") === "symbolic"
                                        color: Kirigami.Theme.textColor
                                    }
                                }
                            }
                            // ── Dual icons for moonphase (moonrise | moonset) ────
                            Row {
                                visible: model.itemId === "moonphase"
                                spacing: 2
                                opacity: model.itemEnabled ? 1.0 : 0.35
                                Item {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    Text {
                                        anchors.centerIn: parent
                                        text: "\uF0C9"
                                        font.family: configRoot.wiFontReady ? configRoot.wiFontFamily : ""
                                        font.pixelSize: parent.width - 2
                                        color: Kirigami.Theme.textColor
                                        visible: _cfg("IconTheme") === "wi-font" && configRoot.wiFontReady
                                    }
                                    Kirigami.Icon {
                                        anchors.fill: parent
                                        visible: _cfg("IconTheme") !== "wi-font" || !configRoot.wiFontReady
                                        source: {
                                            var th = _cfg("IconTheme");
                                            if (th === "custom") {
                                                var _w = _cfg("CustomIcons");
                                                var s = configRoot[customIconFn]("moonrise");
                                                return s.length > 0 ? s : "weather-clear-night";
                                            }
                                            if (th === "kde" || th === "wi-font")
                                                return "weather-clear-night";
                                            return configRoot.iconsBase + th + "/wi-moonrise.svg";
                                        }
                                        isMask: _cfg("IconTheme") === "symbolic"
                                        color: Kirigami.Theme.textColor
                                    }
                                }
                                Kirigami.Separator {
                                    width: 1
                                    height: Kirigami.Units.iconSizes.smallMedium
                                }
                                Item {
                                    width: Kirigami.Units.iconSizes.smallMedium
                                    height: Kirigami.Units.iconSizes.smallMedium
                                    Text {
                                        anchors.centerIn: parent
                                        text: "\uF0CA"
                                        font.family: configRoot.wiFontReady ? configRoot.wiFontFamily : ""
                                        font.pixelSize: parent.width - 2
                                        color: Kirigami.Theme.textColor
                                        visible: _cfg("IconTheme") === "wi-font" && configRoot.wiFontReady
                                    }
                                    Kirigami.Icon {
                                        anchors.fill: parent
                                        visible: _cfg("IconTheme") !== "wi-font" || !configRoot.wiFontReady
                                        source: {
                                            var th = _cfg("IconTheme");
                                            if (th === "custom") {
                                                var _w = _cfg("CustomIcons");
                                                var s = configRoot[customIconFn]("moonset");
                                                return s.length > 0 ? s : "weather-clear-night";
                                            }
                                            if (th === "kde" || th === "wi-font")
                                                return "weather-clear-night";
                                            return configRoot.iconsBase + th + "/wi-moonset.svg";
                                        }
                                        isMask: _cfg("IconTheme") === "symbolic"
                                        color: Kirigami.Theme.textColor
                                    }
                                }
                            }
                            // Labels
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
                            // Sun times / Moon phase configure button (all themes)
                            QQC2.ToolButton {
                                visible: model.itemId === "suntimes" || model.itemId === "moonphase"
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.3
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: "configure"
                                checkable: true
                                checked: delegateRoot.settingsExpanded
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: {
                                    if (model.itemId === "suntimes")
                                        return i18n("Sun times options");
                                    if (model.itemId === "moonphase")
                                        return i18n("Moon phase options");
                                    return i18n("Options");
                                }
                                onClicked: delegateRoot.settingsExpanded = !delegateRoot.settingsExpanded
                            }
                            // Configure icon button (custom theme, suntimes/moonphase) - opens icon-config dialog
                            QQC2.ToolButton {
                                visible: _cfg("IconTheme") === "custom" && (model.itemId === "suntimes" || model.itemId === "moonphase")
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.3
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: "color-picker"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: i18n("Configure icon\u2026")
                                onClicked: {
                                    iconConfigDialog.context = kind;
                                    iconConfigDialog.itemId = model.itemId;
                                    iconConfigDialog.itemLabel = model.itemLabel;
                                    iconConfigDialog.itemFallback = model.itemFallback;
                                    iconConfigDialog.isSuntimes = (model.itemId === "suntimes");
                                    iconConfigDialog.isMoonphase = (model.itemId === "moonphase");
                                    iconConfigDialog.open();
                                }
                            }
                            // Configure icon button (custom theme, other items) - opens condition or item dialog
                            QQC2.ToolButton {
                                visible: _cfg("IconTheme") === "custom" && model.itemId !== "suntimes" && model.itemId !== "moonphase"
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.3
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: "color-picker"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: i18n("Configure icon…")
                                onClicked: {
                                    if (model.itemId === "condition") {
                                        conditionIconDialog.openWithContext(kind);
                                    } else {
                                        iconConfigDialog.context = kind;
                                        iconConfigDialog.itemId = model.itemId;
                                        iconConfigDialog.itemLabel = model.itemLabel;
                                        iconConfigDialog.itemFallback = model.itemFallback;
                                        iconConfigDialog.isSuntimes = false;
                                        iconConfigDialog.isMoonphase = false;
                                        iconConfigDialog.open();
                                    }
                                }
                            }
                            // Eye toggle
                            QQC2.ToolButton {
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                enabled: model.itemEnabled
                                opacity: model.itemEnabled ? 1.0 : 0.25
                                icon.name: model.itemShowIcon ? "view-visible" : "view-hidden"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: model.itemShowIcon ? i18n("Hide prefix icon") : i18n("Show prefix icon")
                                onClicked: {
                                    workingModel.setProperty(model.index, "itemShowIcon", !model.itemShowIcon);
                                    _apply();
                                }
                            }
                            // Enable/disable (font-enable / font-disable)
                            QQC2.ToolButton {
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                icon.name: model.itemEnabled ? "font-enable" : "font-disable"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: model.itemEnabled ? i18n("Disable item") : i18n("Enable item")
                                onClicked: {
                                    var idx = model.index;
                                    var nowOn = !model.itemEnabled;
                                    if (!nowOn)
                                        delegateRoot.settingsExpanded = false;
                                    workingModel.setProperty(idx, "itemEnabled", nowOn);
                                    var boundary = _firstDisabled();
                                    if (nowOn) {
                                        if (boundary > 0 && idx >= boundary)
                                            workingModel.move(idx, boundary - 1, 1);
                                    } else {
                                        var lastEnabled = -1;
                                        for (var i = 0; i < workingModel.count; ++i)
                                            if (workingModel.get(i).itemEnabled)
                                                lastEnabled = i;
                                        if (lastEnabled >= 0 && idx <= lastEnabled)
                                            workingModel.move(idx, lastEnabled, 1);
                                        else if (lastEnabled < 0 && idx > 0)
                                            workingModel.move(idx, 0, 1);
                                    }
                                    _apply();
                                }
                            }
                        }
                    }
                    // Inline sun times options
                    RowLayout {
                        visible: model.itemId === "suntimes" && delegateRoot.settingsExpanded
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
                            Layout.fillWidth: true
                            model: sunTimesModes
                            textRole: "text"
                            Component.onCompleted: {
                                for (var i = 0; i < model.length; ++i)
                                    if (model[i].value === _cfg("SunTimesMode")) {
                                        currentIndex = i;
                                        break;
                                    }
                            }
                            onActivated: _setCfg("SunTimesMode", model[currentIndex].value)
                        }
                    }
                    // Inline moon phase options
                    RowLayout {
                        visible: model.itemId === "moonphase" && delegateRoot.settingsExpanded
                        Layout.fillWidth: true
                        Layout.leftMargin: Kirigami.Units.iconSizes.smallMedium * 2 + Kirigami.Units.largeSpacing * 2
                        Layout.rightMargin: Kirigami.Units.largeSpacing
                        Layout.bottomMargin: Kirigami.Units.smallSpacing
                        spacing: Kirigami.Units.largeSpacing
                        QQC2.Label {
                            text: i18n("Moon phase mode:")
                            font: Kirigami.Theme.smallFont
                            opacity: 0.8
                        }
                        QQC2.ComboBox {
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
                            textRole: "text"
                            Component.onCompleted: {
                                for (var i = 0; i < model.length; ++i)
                                    if (model[i].value === _cfg("MoonPhaseMode")) {
                                        currentIndex = i;
                                        break;
                                    }
                            }
                            onActivated: _setCfg("MoonPhaseMode", model[currentIndex].value)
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
    // ── Button guide ─────────────────────────────────────────────────────
    // Explains what each toolbar button on each row does.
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

            // Drag handle
            RowLayout {
                spacing: 4
                Kirigami.Icon {
                    source: "handle-sort"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: i18n("Drag to reorder enabled items")
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }

            // Configure icon (custom theme only)
            RowLayout {
                visible: _cfg("IconTheme") === "custom"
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

            // Eye toggle
            RowLayout {
                spacing: 4
                Kirigami.Icon {
                    source: "view-visible"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: showIconTip
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }

            // Enable / disable
            RowLayout {
                spacing: 4
                Kirigami.Icon {
                    source: "font-enable"
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                }
                QQC2.Label {
                    text: enableTip
                    font: Kirigami.Theme.smallFont
                    opacity: 0.75
                }
            }
        }
    }
}
