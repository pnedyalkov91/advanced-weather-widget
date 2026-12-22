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
 * ForecastHeader.qml - the header of the Forecast tab
 *
 *   Days page        a tab bar that switches the layout of the days: List | Cards | Strip | Graphs
 *   Day / hour page  a "back" button and the title of the page; on the day page also the layout tabs of the
 *                    hours (List | Cards | Strip | Graphs, at the right of the title) and the days, to switch day in place (DayChooser),
 *                    on the hour page the hours of the day, to switch hour in place (HourChooser)
 *
 * A tab writes the same setting the settings page does, so the choice is kept. The header sticks to
 * the top of the popup while the forecast scrolls under it (ForecastView places it, see `stuck`).
 *
 *   fview   the ForecastView
 */
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasmoid
import "../../store"
import "../../components"

Item {
    id: header
    required property var fview

    // true while the forecast is scrolled under the header: it then gets a background
    property bool stuck: false
    // the item that scrolls under the header (the page): its part behind the header shows blurred
    property Item blurSource: null

    readonly property bool onDays: fview.page === "days"
    readonly property bool wanted: !!fview.weatherRoot && fview.weatherRoot.dailyData.length > 0 && (!onDays || Cfg.of(Plasmoid.id).forecastShowLayoutTabs !== false)
    visible: wanted
    // on the day page the days to choose from sit under the back button
    // true while the page moves, and a moment after
    readonly property bool pageMoving: movingTimer.running
    Timer {
        id: movingTimer
        interval: 350
    }
    Connections {
        target: header.fview._outerFlickable
        ignoreUnknownSignals: true
        function onContentYChanged() {
            movingTimer.restart();
        }
    }
    Connections {
        target: header.fview
        function onHeightChanged() {
            movingTimer.restart();
        }
        function onPageChanged() {
            movingTimer.restart();
        }
    }
    readonly property bool onDay: fview.page === "day"
    // ... and on the hour page the hours of the day (00:00 to 00:00)
    readonly property bool onHour: fview.page === "hour"
    implicitHeight: wanted ? (onDays ? tabsBar.height : backRow.implicitHeight + (onDay ? dayChooser.height + 2 : (onHour ? hourChooser.height + 2 : 0))) + 12 : 0
    height: implicitHeight

    readonly property color textColor: fview.themeTextColor
    readonly property font labelFont: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({
        pixelSize: 11
    })
    readonly property font captionFont: fview.weatherRoot ? fview.weatherRoot.wf(9, true) : Qt.font({
        pixelSize: 10,
        bold: true
    })
    // pictograms only in a narrow popup
    readonly property bool showLabels: width >= 400

    readonly property var dailyModel: [
        {
            key: "rows",
            label: i18nc("@item forecast layout, one row per day", "List")
        },
        {
            key: "cards",
            label: i18n("Cards")
        },
        {
            key: "strip",
            label: i18n("Strip")
        },
        {
            key: "graphs",
            label: i18n("Graphs")
        }
    ]
    // What a click does here: a hint for whoever does not know the pages (the info button of the header)
    readonly property string hintText: {
        if (onDays)
            return i18n("Click a day to see its details: the weather, wind, rain and snow, sun and moon, air quality, pollen and more, and its hours.");
        if (onDay)
            return i18n("Click an hour to see its details. Choose another day above to see it here, and the layout of the hours with the tabs.");
        return i18n("Use the arrows or the hours above to go from one hour to another. Click Day to go back to the day.");
    }

    // The info button: it shows the hint of the page when the pointer rests on it (or when it is clicked)
    component InfoButton: PlasmaComponents3.ToolButton {
        id: info
        icon.name: "dialog-information"
        display: PlasmaComponents3.AbstractButton.IconOnly
        property bool pinned: false
        Accessible.name: i18n("Hint")
        Accessible.description: header.hintText
        onClicked: {
            pinned = true;
            pinTimer.restart();
        }
        onHoveredChanged: if (hovered)
            pinned = false
        Timer {
            id: pinTimer
            interval: 5000
            onTriggered: info.pinned = false
        }
        PlasmaComponents3.ToolTip.visible: hovered || pinned
        PlasmaComponents3.ToolTip.delay: pinned ? 0 : 250
        PlasmaComponents3.ToolTip.text: header.hintText
    }

    // The background shows once the forecast scrolls under the header: the part of the page behind it,
    // blurred, under a light tint of the theme background - translucent, never a solid slab. (The
    // blurred copy exists only while the header is stuck.)
    Item {
        id: backdrop
        anchors.fill: parent
        opacity: header.stuck ? 1 : 0
        visible: opacity > 0
        Behavior on opacity {
            NumberAnimation {
                duration: 140
            }
        }

        Loader {
            anchors.fill: parent
            active: header.stuck && header.blurSource !== null
            sourceComponent: Item {
                ShaderEffectSource {
                    id: behind
                    width: header.width
                    height: header.height
                    visible: false
                    sourceItem: header.blurSource
                    // the part of the page that is under the header: the page starts one header height down
                    // (the header is that much further down, by its own y, when it is stuck)
                    sourceRect: Qt.rect(0, header.y - header.height, header.width, header.height)
                    // The blurred copy only has to follow the page while it moves (scrolling, a change of
                    // layout or page); rendering the whole page a second time every frame, for nothing, is
                    // what makes a big page slow
                    live: header.pageMoving
                    hideSource: false
                    onLiveChanged: if (!live)
                        scheduleUpdate()
                    Component.onCompleted: scheduleUpdate()
                }
                MultiEffect {
                    width: header.width
                    height: header.height
                    source: behind
                    blurEnabled: true
                    blur: 1.0
                    blurMax: 40
                    autoPaddingEnabled: false
                    saturation: 0.1
                }
            }
        }
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(fview.themeBackgroundColor.r, fview.themeBackgroundColor.g, fview.themeBackgroundColor.b, 0.38)
        }
        Rectangle {
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
            }
            height: 1
            color: Qt.rgba(header.textColor.r, header.textColor.g, header.textColor.b, 0.12)
        }
    }

    // the layout tabs, centered
    Item {
        id: tabsBar
        x: 10
        y: 6
        width: parent.width - 20
        height: Math.max(dailyTabs.height, daysInfo.implicitHeight)
        visible: header.onDays

        LayoutTabs {
            id: dailyTabs
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width)
            accessibleName: i18n("Daily forecast layout")
            model: header.dailyModel
            currentKey: fview.dailyLayout
            textColor: header.textColor
            labelFont: header.labelFont
            showLabels: header.showLabels
            animate: fview.animationsEnabled
            onActivated: function (key) {
                Cfg.of(Plasmoid.id).forecastLayout = key;
            }
        }
    }

    InfoButton {
        id: daysInfo
        visible: header.onDays
        x: parent.width - width - 8
        y: 6 + Math.round((tabsBar.height - height) / 2)
    }

    DayChooser {
        id: dayChooser
        fview: header.fview
        x: 0
        y: backRow.y + backRow.implicitHeight + 2
        width: parent.width
        visible: header.onDay
    }

    HourChooser {
        id: hourChooser
        fview: header.fview
        x: 0
        y: backRow.y + backRow.implicitHeight + 2
        width: parent.width
        visible: header.onHour
    }

    RowLayout {
        id: backRow
        x: 6
        y: 6
        width: parent.width - 12
        spacing: 6
        visible: !header.onDays

        PlasmaComponents3.ToolButton {
            icon.name: "go-previous"
            text: fview.page === "hour" ? i18n("Day") : i18n("Forecast")
            display: header.showLabels ? PlasmaComponents3.AbstractButton.TextBesideIcon : PlasmaComponents3.AbstractButton.IconOnly
            onClicked: fview.goBack()
            PlasmaComponents3.ToolTip.visible: hovered
            PlasmaComponents3.ToolTip.text: i18n("Back")
            Accessible.name: i18n("Back")
        }
        Text {
            Layout.fillWidth: true
            // (on the hour page the title takes the room it needs, the condition follows it)
            Layout.maximumWidth: header.onHour ? Math.ceil(titleMetrics.advanceWidth) + 2 : 100000
            Layout.minimumWidth: header.onHour ? 60 : 0
            elide: Text.ElideRight
            text: fview.pageTitle
            color: header.textColor
            // an hour that has passed (today) is a little fainter
            opacity: header.onHour && fview.hourIsPast(fview.hourEntry) ? 0.6 : 1
            font: fview.weatherRoot ? fview.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
        }
        TextMetrics {
            id: titleMetrics
            font: fview.weatherRoot ? fview.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
            text: fview.pageTitle
        }
        // on the hour page: the weather of the hour
        WeatherIcon {
            visible: header.onHour
            Layout.alignment: Qt.AlignVCenter
            iconInfo: fview.hourEntry ? fview.resolveConditionIcon(fview.hourEntry.code || 0, fview.hourIsNight, fview.iconSz) : null
            iconSize: 28
        }
        Text {
            visible: header.onHour
            Layout.fillWidth: true
            Layout.maximumWidth: Math.ceil(conditionMetrics.advanceWidth) + 2
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            elide: Text.ElideRight
            text: fview.hourEntry && fview.weatherRoot && fview.hourEntry.code !== undefined ? fview.weatherRoot.weatherCodeToText(fview.hourEntry.code, fview.hourIsNight) : ""
            color: header.textColor
            opacity: 0.85
            font: fview.weatherRoot ? fview.weatherRoot.wf(11, false) : Qt.font({})
        }
        // (the natural widths of the title and of the condition: they take that much room, and give way when it is short)
        TextMetrics {
            id: conditionMetrics
            font: fview.weatherRoot ? fview.weatherRoot.wf(11, false) : Qt.font({})
            text: fview.hourEntry && fview.weatherRoot && fview.hourEntry.code !== undefined ? fview.weatherRoot.weatherCodeToText(fview.hourEntry.code, fview.hourIsNight) : ""
        }
        // the temperature of the hour, after its condition
        Text {
            visible: header.onHour
            Layout.alignment: Qt.AlignVCenter
            text: fview.hourEntry && fview.weatherRoot ? fview.weatherRoot.tempValue(fview.hourEntry.tempC) : ""
            color: header.textColor
            font: fview.weatherRoot ? fview.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
        }
        // (the room that is left)
        Item {
            visible: header.onHour
            Layout.fillWidth: true
            Layout.minimumWidth: 0
        }
        // on the day page: the layout of the hours (it writes the same setting the settings page does)
        LayoutTabs {
            id: hourlyTabs
            visible: header.onDay
            Layout.alignment: Qt.AlignVCenter
            Layout.preferredWidth: implicitWidth
            accessibleName: i18n("Hourly forecast layout")
            model: fview.hourlyTabModel
            currentKey: fview.hourlyLayout
            textColor: header.textColor
            labelFont: header.labelFont
            showLabels: header.showLabels
            animate: fview.animationsEnabled
            onActivated: function (key) {
                Cfg.of(Plasmoid.id).forecastHourlyLayout = key;
            }
        }
        InfoButton {
            Layout.alignment: Qt.AlignVCenter
        }
    }
}
