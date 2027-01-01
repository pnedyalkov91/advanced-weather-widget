/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * PickCard.qml - the popup over the Weather Map with the weather of the clicked
 * place. It follows the pin: above it where there is room, else below or beside
 * it, and always inside `area`, the map left free by the column and the time bar.
 *
 * Its background is the one of the map's menus, so it follows "Panel opacity"
 * and "Blur under panels". Its icons follow the widget's own settings: the
 * condition as "Weather icon theme", the rest as the Details "Icon theme".
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

import "../../components"
import "../controls"
import "../../js/core/weather.js" as W
import "../../js/core/configUtils.js" as ConfigUtils
import "../../js/core/iconResolver.js" as IconResolver
import "../../js/astronomy/sunpath.js" as SunPath
import "../../store"

Item {
    id: card

    /** PickController.qml */
    required property var picker
    /** WeatherMapView: panelBlur, panelAlpha, ownControls */
    property var map
    /** The item under the card that is blurred: the map without its panels. */
    property Item stage
    /** Which of the tabs the widget shows. */
    property bool detailsShown: true
    property bool forecastShown: true
    /** The part of the map the card may cover. */
    property rect area

    readonly property var weatherRoot: picker.weatherRoot
    readonly property var wx: picker.weather
    readonly property var config: Cfg.of(Plasmoid.id)
    // The pin's height over its point.
    readonly property int pinHeight: 42

    readonly property real fit: Math.min(1, area.width / Math.max(1, width), area.height / Math.max(1, height))
    readonly property real drawnWidth: width * fit
    readonly property real drawnHeight: height * fit
    function _clampX(v) { return Math.max(area.x, Math.min(area.x + area.width - drawnWidth, v)); }
    function _clampY(v) { return Math.max(area.y, Math.min(area.y + area.height - drawnHeight, v)); }
    readonly property point spot: {
        var ax = picker.anchorX, ay = picker.anchorY, gap = 8;
        var above = ay - pinHeight - gap - drawnHeight;
        if (above >= area.y)
            return Qt.point(_clampX(ax - drawnWidth / 2), _clampY(above));
        if (ay + gap + drawnHeight <= area.y + area.height)
            return Qt.point(_clampX(ax - drawnWidth / 2), _clampY(ay + gap));
        var right = ax + 24;
        var x = right + drawnWidth <= area.x + area.width ? right : ax - 24 - drawnWidth;
        return Qt.point(_clampX(x), _clampY(ay - drawnHeight / 2));
    }
    x: Math.round(spot.x)
    y: Math.round(spot.y)
    transformOrigin: Item.TopLeft

    width: Kirigami.Units.gridUnit * 17
    height: content.implicitHeight + 2 * Kirigami.Units.largeSpacing

    readonly property bool wanted: picker.open && picker.anchorSeen
    visible: opacity > 0
    enabled: wanted
    opacity: wanted ? 1 : 0
    scale: fit * (wanted ? 1 : 0.94)
    Behavior on opacity { NumberAnimation { duration: Kirigami.Units.shortDuration * 1.5 } }
    Behavior on scale { NumberAnimation { duration: Kirigami.Units.shortDuration * 1.5; easing.type: Easing.OutCubic } }

    Kirigami.Theme.colorSet: Kirigami.Theme.Window
    Kirigami.Theme.inherit: false

    MenuBackdrop {
        anchors.fill: parent
        map: card.map
        stage: card.stage
        popup: card
    }

    // ── What is shown ────────────────────────────────────────────────────
    readonly property int offsetMins: wx && wx.locationUtcOffsetMins !== undefined ? wx.locationUtcOffsetMins : 0
    readonly property bool night: {
        if (!wx)
            return false;
        var rise = SunPath.parseMins(wx.sunriseTimeText), set = SunPath.parseMins(wx.sunsetTimeText);
        if (rise >= 0 && set >= 0 && rise !== set) {
            var now = SunPath.nowMinsAt(offsetMins);
            return rise < set ? (now < rise || now >= set) : (now < rise && now >= set);
        }
        return wx.isDay === 0;
    }
    readonly property string iconsBase: Qt.resolvedUrl("../../../icons/")
    function _theme(value, fallback) {
        var t = value || fallback;
        return t === "wi-font" ? "symbolic" : t;
    }
    // Details "Icon theme", with its custom icons, as on the Details tab.
    readonly property string iconTheme: _theme(config.widgetIconTheme, "symbolic")
    readonly property var customIcons: ConfigUtils.parseConfigMap(config.widgetDetailsCustomIcons || "")
    function itemIcon(id) {
        return IconResolver.resolveWithCustom(customIcons, id, 22, iconsBase, iconTheme);
    }
    // "Weather icon theme", as the widget's large condition icon.
    readonly property var conditionIcon: wx && wx.weatherCode >= 0
        ? ConfigUtils.resolveCustomConditionIcon(wx.weatherCode, night, 64, iconsBase, _theme(config.conditionIconTheme, "kde"),
              config.widgetConditionCustomIcons || "", W.weatherCodeToIcon, IconResolver.resolveCondition)
        : null

    // ── The two clocks ───────────────────────────────────────────────────
    property date now: new Date()
    Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: card.visible
        onTriggered: card.now = new Date()
    }
    // This computer's offset from UTC, in minutes.
    readonly property int ownOffsetMins: -now.getTimezoneOffset()
    /** Date and time, as the widget writes them, at an offset from UTC. */
    function clockText(offsetMins) {
        var wall = new Date(now.getTime() + (offsetMins - ownOffsetMins) * 60000);
        return picker.weatherRoot ? picker.weatherRoot.formatDateTimeObj(wall, true) : "";
    }
    function utcText(offsetMins) {
        var m = Math.abs(offsetMins) % 60;
        return "UTC" + (offsetMins < 0 ? "\u2212" : "+") + Math.floor(Math.abs(offsetMins) / 60) + (m ? ":" + (m < 10 ? "0" : "") + m : "");
    }

    function sunText(text) {
        return text && text !== "--" && weatherRoot ? weatherRoot.formatTimeForDisplay(text) : "--";
    }
    function windText() {
        if (!wx || isNaN(wx.windKmh))
            return "--";
        var text = weatherRoot.windValue(wx.windKmh);
        if (isNaN(wx.windDirection))
            return text;
        var points = [i18n("N"), i18n("NE"), i18n("E"), i18n("SE"), i18n("S"), i18n("SW"), i18n("W"), i18n("NW")];
        return text + " " + points[Math.round(((wx.windDirection % 360) + 360) % 360 / 45) % 8];
    }
    // The "station pressure" switch belongs to the widget's own altitude: another place is at sea level.
    function pressureText() {
        if (!wx || isNaN(wx.pressureHpa))
            return "--";
        if (picker.isHome)
            return weatherRoot.pressureValue(wx.pressureHpa);
        var unit = weatherRoot._pressureUnit();
        return W.formatPressureValue(wx.pressureHpa, unit) + " " + i18n(W.pressureUnitLabel(unit));
    }
    function altitudeText() {
        var m = picker.altitude;
        if (isNaN(m))
            return "--";
        var feet = config.unitsMode === "kde" ? Qt.locale().measurementSystem === 1 : config.altitudeUnit === "ft";
        return feet ? Math.round(m * 3.28084) + " " + i18n("ft") : Math.round(m) + " " + i18n("m");
    }
    function degrees(value, positive, negative) {
        return Math.abs(value).toFixed(4) + "° " + (value >= 0 ? positive : negative);
    }
    // Clicks and the wheel stay on the card, off the map under it.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onWheel: function (wheel) { wheel.accepted = true; }
    }

    component Fact: RowLayout {
        property var icon
        property string label
        property string value
        spacing: Kirigami.Units.smallSpacing
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        WeatherIcon {
            iconInfo: parent.icon
            iconSize: Kirigami.Units.iconSizes.smallMedium
            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
        }
        ColumnLayout {
            spacing: 0
            Layout.fillWidth: true
            PlasmaComponents3.Label {
                text: parent.parent.label
                font: Kirigami.Theme.smallFont
                opacity: 0.65
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            PlasmaComponents3.Label {
                text: parent.parent.value
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
        }
    }

    // A theme button with a bundled icon: its own icon.source would not tint
    // the monochrome drawings.
    component PickButton: PlasmaComponents3.Button {
        id: button
        property var bundled
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        contentItem: RowLayout {
            spacing: Kirigami.Units.smallSpacing
            Item { Layout.fillWidth: true }
            WeatherIcon {
                iconInfo: button.bundled
                iconSize: Kirigami.Units.iconSizes.smallMedium
                Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
            }
            PlasmaComponents3.Label {
                text: button.text
                elide: Text.ElideRight
            }
            Item { Layout.fillWidth: true }
        }
    }

    component Clock: ColumnLayout {
        id: clock
        property string label
        property string value
        property string zone
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        spacing: 0
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            text: clock.label
            opacity: 0.65
            font: Kirigami.Theme.smallFont
            elide: Text.ElideRight
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            text: clock.value
            elide: Text.ElideRight
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            text: clock.zone
            opacity: 0.65
            font: Kirigami.Theme.smallFont
            elide: Text.ElideRight
        }
    }

    ColumnLayout {
        id: content
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: Kirigami.Units.largeSpacing
        }
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            WeatherIcon {
                iconInfo: card.itemIcon("location")
                iconSize: Kirigami.Units.iconSizes.smallMedium
                Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Kirigami.Heading {
                    level: 4
                    text: card.picker.name || i18n("Loading…")
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
                PlasmaComponents3.Label {
                    visible: text.length > 0
                    text: card.picker.area
                    font: Kirigami.Theme.smallFont
                    opacity: 0.65
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }
            PlasmaComponents3.ToolButton {
                display: PlasmaComponents3.ToolButton.IconOnly
                text: i18n("Close")
                contentItem: Item {
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                    // (the system theme has its own close icon, the bundled ones use the map's)
                    Kirigami.Icon {
                        anchors.fill: parent
                        visible: card.iconTheme === "kde"
                        source: "window-close"
                    }
                    WmIcon {
                        visible: card.iconTheme !== "kde"
                        anchors.centerIn: parent
                        width: Kirigami.Units.iconSizes.small
                        height: Kirigami.Units.iconSizes.small
                        name: "close-glyph"
                        mask: true
                    }
                }
                Layout.alignment: Qt.AlignTop
                onClicked: card.picker.close()
            }
        }

        Kirigami.Separator { Layout.fillWidth: true }

        // Waiting, or nothing to show.
        Item {
            visible: !card.wx
            Layout.fillWidth: true
            Layout.preferredHeight: Kirigami.Units.gridUnit * 4
            PlasmaComponents3.BusyIndicator {
                anchors.centerIn: parent
                visible: card.picker.loading
                running: card.picker.loading && card.visible
            }
            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width
                visible: card.picker.failed
                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: i18n("The weather provider has no data for this place.")
                }
                PlasmaComponents3.Button {
                    Layout.alignment: Qt.AlignHCenter
                    text: i18n("Retry")
                    onClicked: card.picker.retry()
                }
            }
        }

        RowLayout {
            visible: !!card.wx
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing
            WeatherIcon {
                iconInfo: card.conditionIcon
                iconSize: Kirigami.Units.iconSizes.huge
                Layout.preferredWidth: Kirigami.Units.iconSizes.huge
                Layout.preferredHeight: Kirigami.Units.iconSizes.huge
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                PlasmaComponents3.Label {
                    text: card.wx ? card.weatherRoot.tempValue(card.wx.temperatureC, "widget") : ""
                    font.pointSize: Kirigami.Theme.defaultFont.pointSize * 2
                    font.weight: Font.DemiBold
                }
                PlasmaComponents3.Label {
                    text: card.wx && card.wx.weatherCode >= 0 ? card.weatherRoot.weatherCodeToText(card.wx.weatherCode, card.night) : "--"
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }

        GridLayout {
            visible: !!card.wx
            Layout.fillWidth: true
            columns: 2
            columnSpacing: Kirigami.Units.largeSpacing
            rowSpacing: Kirigami.Units.smallSpacing
            Fact { icon: card.itemIcon("wind"); label: i18n("Wind"); value: card.windText() }
            Fact { icon: card.itemIcon("pressure"); label: i18n("Pressure"); value: card.pressureText() }
            Fact { icon: card.itemIcon("sunrise"); label: i18n("Sunrise"); value: card.wx ? card.sunText(card.wx.sunriseTimeText) : "--" }
            Fact { icon: card.itemIcon("sunset"); label: i18n("Sunset"); value: card.wx ? card.sunText(card.wx.sunsetTimeText) : "--" }
        }

        Kirigami.Separator { Layout.fillWidth: true }

        GridLayout {
            Layout.fillWidth: true
            columns: 3
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: 0
            Repeater {
                model: [i18n("Latitude"), i18n("Longitude"), i18n("Altitude")]
                PlasmaComponents3.Label {
                    required property string modelData
                    text: modelData
                    font: Kirigami.Theme.smallFont
                    opacity: 0.65
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                }
            }
            Repeater {
                model: [card.degrees(card.picker.lat, i18n("N"), i18n("S")), card.degrees(card.picker.lon, i18n("E"), i18n("W")), card.altitudeText()]
                PlasmaComponents3.Label {
                    required property string modelData
                    text: modelData
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                }
            }
        }

        // ── Date and time there and here ─────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing
            Clock {
                visible: !isNaN(card.picker.offsetMins)
                label: i18n("Local time")
                value: visible ? card.clockText(card.picker.offsetMins) : ""
                zone: visible ? (card.picker.timezone ? card.picker.timezone + " · " : "") + card.utcText(card.picker.offsetMins) : ""
            }
            Clock {
                label: i18n("Your time")
                value: card.clockText(card.ownOffsetMins)
                zone: card.utcText(card.ownOffsetMins)
            }
        }

        PickButton {
            Layout.fillWidth: true
            enabled: card.picker.canOpen && !card.picker.saved
            bundled: card.itemIcon("location")
            text: card.picker.saved ? i18n("In your locations") : i18n("Add to locations")
            onClicked: card.picker.addToLocations()
        }

        RowLayout {
            visible: card.detailsShown || card.forecastShown
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing
            PickButton {
                visible: card.detailsShown
                enabled: card.picker.canOpen
                bundled: card.itemIcon("temperature")
                text: i18n("More details")
                onClicked: card.picker.openTab(0)
            }
            PickButton {
                visible: card.forecastShown
                enabled: card.picker.canOpen
                bundled: card.itemIcon("condition")
                text: i18n("Forecast")
                onClicked: card.picker.openTab(1)
            }
        }
    }
}
