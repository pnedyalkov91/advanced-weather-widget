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
 * DetailSections.qml - the body of the day page and the hour page: the alerts that apply, then the sections
 * of detail tiles (Weather, Wind, Precipitation and snow, Sun and moon, Air quality, Pollen, Space weather).
 *
 *   fview    the ForecastView
 *   content  what DetailModel.daySections() / hourSections() returned: { sections, alerts }
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import "../../js/core/iconResolver.js" as IconResolver
import "../../components"

Item {
    id: root
    required property var fview
    property var content: ({
            sections: [],
            alerts: []
        })

    readonly property color _text: fview.themeTextColor
    implicitHeight: column.implicitHeight

    // The alerts and the sections come in one after the other (CardEntrance) when the page is new; "entering"
    // is true for its first moments only (sections that are built later, when more data arrives, just appear)
    property bool entering: true
    Timer {
        interval: 1200
        running: true
        onTriggered: root.entering = false
    }
    readonly property int _motion: fview._motionMs

    function _alertColor(name) {
        switch (String(name).toLowerCase()) {
        case "red":
            return "#e53935";
        case "orange":
            return "#fb8c00";
        }
        return "#fdd835";
    }

    // a title with a thin line after it, running to the right edge: "Weather Alerts ————"
    component SectionTitle: Item {
        id: titleRow
        property alias text: titleText.text
        x: 0
        width: column.width
        implicitHeight: titleText.implicitHeight + 6
        height: implicitHeight
        Text {
            id: titleText
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width - 28 - 20)
            elide: Text.ElideRight
            color: Qt.rgba(root._text.r, root._text.g, root._text.b, 0.75)
            font: root.fview.weatherRoot ? root.fview.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
        }
        Rectangle {
            anchors {
                left: titleText.right
                leftMargin: 10
                right: parent.right
                rightMargin: 14
                verticalCenter: parent.verticalCenter
            }
            height: 1
            color: Qt.rgba(root._text.r, root._text.g, root._text.b, 0.16)
        }
    }

    Column {
        id: column
        width: parent.width
        spacing: 0

        // ── alerts ───────────────────────────────────────────────────────
        Item {
            width: 1
            height: root.content.alerts.length > 0 ? 14 : 0
        }
        SectionTitle {
            visible: root.content.alerts.length > 0
            height: visible ? implicitHeight : 0
            text: i18n("Weather Alerts")
        }
        Repeater {
            model: root.content.alerts
            delegate: Item {
                id: alertSlot
                required property var modelData
                required property int index
                width: column.width
                height: alertCard.height + 8
                opacity: alertStage.progress
                transform: Translate {
                    x: alertStage.dx
                }
                CardEntrance {
                    id: alertStage
                    index: alertSlot.index
                    shift: 30
                    shrink: 1
                    progress: root.entering && root.fview.animationsEnabled ? 0 : 1
                    duration: Math.round(root._motion * 0.9)
                    stagger: Math.round(root._motion * 0.1)
                }
                Component.onCompleted: alertStage.start(root.entering, root.fview.animationsEnabled)

                Rectangle {
                    id: alertCard
                    readonly property var modelData: alertSlot.modelData
                    readonly property color accent: root._alertColor(modelData.color)
                    x: 10
                    width: column.width - 20
                    height: alertRow.implicitHeight + 20
                    radius: 10
                    color: Qt.rgba(accent.r, accent.g, accent.b, 0.14)
                    border.width: 1
                    border.color: Qt.rgba(accent.r, accent.g, accent.b, 0.45)

                    RowLayout {
                        id: alertRow
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: 10
                        }
                        spacing: 10
                        WeatherIcon {
                            Layout.alignment: Qt.AlignTop
                            iconInfo: IconResolver.resolve("alerts", 26, root.fview.iconsBaseDir, root.fview.itemsIconTheme)
                            iconSize: 26
                            iconColor: alertCard.accent
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2
                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                text: alertCard.modelData.title
                                color: root._text
                                font: root.fview.weatherRoot ? root.fview.weatherRoot.wf(12, true) : Qt.font({
                                    bold: true
                                })
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: text !== ""
                                wrapMode: Text.WordWrap
                                text: alertCard.modelData.when
                                color: Qt.rgba(root._text.r, root._text.g, root._text.b, 0.7)
                                font: root.fview.weatherRoot ? root.fview.weatherRoot.wf(9, false) : Qt.font({})
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: text !== ""
                                wrapMode: Text.WordWrap
                                text: alertCard.modelData.description
                                color: Qt.rgba(root._text.r, root._text.g, root._text.b, 0.85)
                                font: root.fview.weatherRoot ? root.fview.weatherRoot.wf(10, false) : Qt.font({})
                            }
                        }
                    }
                }
            }
        }
        Item {
            width: 1
            height: root.content.alerts.length > 0 ? 4 : 0
        }

        // ── sections ─────────────────────────────────────────────────────
        Repeater {
            model: root.content.sections
            delegate: Column {
                id: section
                required property var modelData
                required property int index
                width: column.width
                spacing: 0
                opacity: sectionStage.progress
                transform: Translate {
                    x: sectionStage.dx
                }
                CardEntrance {
                    id: sectionStage
                    index: section.index + root.content.alerts.length
                    shift: 30
                    shrink: 1
                    progress: root.entering && root.fview.animationsEnabled ? 0 : 1
                    duration: Math.round(root._motion * 0.9)
                    stagger: Math.round(root._motion * 0.1)
                }
                Component.onCompleted: sectionStage.start(root.entering, root.fview.animationsEnabled)

                Item {
                    width: 1
                    height: 10
                }
                SectionTitle {
                    text: section.modelData.title
                }
                Text {
                    x: 14
                    width: parent.width - 28
                    height: visible ? implicitHeight + 12 : 0
                    visible: section.modelData.tiles.length === 0 && section.modelData.note !== ""
                    verticalAlignment: Text.AlignVCenter
                    wrapMode: Text.WordWrap
                    text: section.modelData.note
                    color: Qt.rgba(root._text.r, root._text.g, root._text.b, 0.6)
                    font: root.fview.weatherRoot ? root.fview.weatherRoot.wf(10, false) : Qt.font({})
                }
                DetailGrid {
                    width: parent.width
                    visible: section.modelData.tiles.length > 0
                    fview: root.fview
                    tiles: section.modelData.tiles
                    // the title sits right above: a smaller top margin
                    topMargin: 6
                }
            }
        }
    }
}
