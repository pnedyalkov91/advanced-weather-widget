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
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

import "../../components"
import "../../js/core/weather.js" as W
import "../../js/core/configUtils.js" as ConfigUtils
import "../../js/core/iconResolver.js" as IconResolver
import "../../js/astronomy/sunpath.js" as SunPath
import "../../store"

Kirigami.ShadowedRectangle {
    id: card

    /** PickController.qml */
    required property var picker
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
    color: Kirigami.Theme.backgroundColor
    radius: Kirigami.Units.smallSpacing * 2
    border.width: 1
    border.color: Qt.alpha(Kirigami.Theme.textColor, 0.18)
    shadow.size: Kirigami.Units.gridUnit
    shadow.color: Qt.rgba(0, 0, 0, 0.45)
    shadow.yOffset: 3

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
    readonly property string iconTheme: {
        var t = config.conditionIconTheme || "kde";
        return t === "wi-font" ? "symbolic" : t;
    }
    readonly property var conditionIcon: wx && wx.weatherCode >= 0
        ? ConfigUtils.resolveCustomConditionIcon(wx.weatherCode, night, 64, Qt.resolvedUrl("../../../icons/"), iconTheme,
            config.widgetConditionCustomIcons || "", W.weatherCodeToIcon, IconResolver.resolveCondition)
        : null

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
    // "3 minutes ago", looked at again while the card stands.
    property int _tick: 0
    Timer {
        interval: 30000
        repeat: true
        running: card.visible
        onTriggered: card._tick++
    }
    readonly property string sourceText: {
        void (_tick);
        if (!wx || !weatherRoot)
            return "";
        var parts = [];
        if (picker.dataProvider)
            parts.push(weatherRoot.providerLabel(picker.dataProvider));
        if (picker.dataStamp > 0) {
            var mins = Math.max(0, Math.floor((Date.now() - picker.dataStamp) / 60000));
            parts.push(mins < 1 ? i18n("Updated just now")
                : mins < 60 ? i18np("Updated %1 minute ago", "Updated %1 minutes ago", mins)
                : i18np("Updated %1 hour ago", "Updated %1 hours ago", Math.floor(mins / 60)));
        }
        return parts.join(" · ");
    }

    // Clicks and the wheel stay on the card, off the map under it.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onWheel: function (wheel) { wheel.accepted = true; }
    }

    component Fact: RowLayout {
        property string icon
        property string label
        property string value
        spacing: Kirigami.Units.smallSpacing
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Kirigami.Icon {
            source: parent.icon
            isMask: true
            color: Kirigami.Theme.textColor
            opacity: 0.65
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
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
            Kirigami.Icon {
                source: card.picker.isHome ? "go-home" : "mark-location"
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
                icon.name: "window-close"
                display: PlasmaComponents3.ToolButton.IconOnly
                text: i18n("Close")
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
                    icon.name: "view-refresh"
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
            Fact { icon: "flag"; label: i18n("Wind"); value: card.windText() }
            Fact { icon: "speedometer"; label: i18n("Pressure"); value: card.pressureText() }
            Fact { icon: "go-up"; label: i18n("Sunrise"); value: card.wx ? card.sunText(card.wx.sunriseTimeText) : "--" }
            Fact { icon: "go-down"; label: i18n("Sunset"); value: card.wx ? card.sunText(card.wx.sunsetTimeText) : "--" }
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

        PlasmaComponents3.Label {
            visible: text.length > 0
            text: card.sourceText
            font: Kirigami.Theme.smallFont
            opacity: 0.55
            elide: Text.ElideRight
            Layout.fillWidth: true
        }

        RowLayout {
            visible: card.detailsShown || card.forecastShown
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents3.Button {
                visible: card.detailsShown
                enabled: card.picker.canOpen
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                icon.name: "view-list-details"
                text: i18n("More details")
                onClicked: card.picker.openTab(0)
            }
            PlasmaComponents3.Button {
                visible: card.forecastShown
                enabled: card.picker.canOpen
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                icon.name: "view-calendar"
                text: i18n("Forecast")
                onClicked: card.picker.openTab(1)
            }
        }
    }
}
