/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleRowsView.qml - the "List" layout of the Simple widget (daily and hourly): one row per entry
 *
 * Each row: the icon, the title (day / time) with its date, the condition, the wind and the temperature(s).
 * The list scrolls vertically. The rows come in one after the other (CardEntrance) while the layout is new.
 * The entries are the ones SimpleColumnsView describes.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../components"
import "../forecast"

Item {
    id: root

    property var weatherRoot: null
    property var items: []
    property bool showWind: true
    property bool animate: true
    property int motionMs: 330
    property bool clickable: true
    property string glyphFont: ""
    readonly property real rowH: Kirigami.Units.gridUnit * 2.6

    signal activated(int index)

    property bool entering: true
    Timer {
        interval: 1200
        running: true
        onTriggered: root.entering = false
    }

    function _font(px, bold) {
        return root.weatherRoot ? root.weatherRoot.wf(px, bold) : Qt.font({
            bold: bold
        });
    }

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: list.height + 4
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        clip: true

        PlasmaComponents3.ScrollBar.vertical: PlasmaComponents3.ScrollBar {
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }

        Column {
            id: list
            x: 0
            y: 2
            width: flick.width - (flick.contentHeight > flick.height ? Kirigami.Units.gridUnit * 0.8 : 0)
            spacing: 3

            Repeater {
                model: root.items
                delegate: Item {
                    id: row
                    required property var modelData
                    required property int index

                    readonly property var e: modelData
                    readonly property color text: Kirigami.Theme.textColor
                    readonly property bool hasRange: e.tempLow !== undefined && e.tempLow !== ""
                    readonly property bool hasWind: root.showWind && isFinite(e.windKmh)
                    // off screen: not drawn
                    readonly property bool onScreen: y + height > flick.contentY - height && y < flick.contentY + flick.height + height

                    width: list.width
                    height: root.rowH

                    opacity: onScreen ? stage.progress * (e.past ? 0.55 : 1) : 0
                    transform: Translate {
                        x: stage.dx
                    }
                    CardEntrance {
                        id: stage
                        index: row.index
                        duration: Math.round(root.motionMs * 0.9)
                        stagger: Math.round(root.motionMs * 0.08)
                        shift: 40
                        shrink: 1
                    }
                    Component.onCompleted: stage.start(root.entering && row.y < flick.height, root.animate)

                    Rectangle {
                        anchors.fill: parent
                        radius: 8
                        color: Qt.rgba(row.text.r, row.text.g, row.text.b, row.e.highlight ? 0.12 : (hover.hovered && root.clickable ? 0.10 : 0.06))
                        Behavior on color {
                            ColorAnimation {
                                duration: 140
                            }
                        }
                    }

                    RowLayout {
                        anchors {
                            fill: parent
                            leftMargin: 10
                            rightMargin: 12
                        }
                        spacing: 10

                        WeatherIcon {
                            Layout.alignment: Qt.AlignVCenter
                            iconInfo: row.e.iconInfo
                            iconSize: 32
                        }
                        ColumnLayout {
                            // (the columns have one fixed width each, so the rows line up whatever the text)
                            Layout.minimumWidth: Kirigami.Units.gridUnit * 7
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 7
                            Layout.maximumWidth: Kirigami.Units.gridUnit * 7
                            spacing: 0
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                text: row.e.title || ""
                                color: row.text
                                font: root._font(10, true)
                                elide: Text.ElideRight
                            }
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                visible: (row.e.sub || "") !== ""
                                text: row.e.sub || ""
                                color: row.text
                                opacity: 0.5
                                font: root._font(8, false)
                                elide: Text.ElideRight
                            }
                        }
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: row.e.cond || ""
                            color: row.text
                            opacity: 0.7
                            font: root._font(9, false)
                            elide: Text.ElideRight
                        }
                        SimpleWind {
                            Layout.minimumWidth: Kirigami.Units.gridUnit * 5.5
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 5.5
                            Layout.maximumWidth: Kirigami.Units.gridUnit * 5.5
                            Layout.preferredHeight: implicitHeight
                            visible: row.hasWind
                            weatherRoot: root.weatherRoot
                            windKmh: row.e.windKmh
                            windDeg: row.e.windDeg
                            compass: false
                            alignLeft: true
                            glyphFont: root.glyphFont
                            fontPx: 9
                            bold: false
                        }
                        RowLayout {
                            Layout.minimumWidth: Kirigami.Units.gridUnit * 7
                            Layout.preferredWidth: Kirigami.Units.gridUnit * 7
                            Layout.maximumWidth: Kirigami.Units.gridUnit * 7
                            Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
                            spacing: 4
                            Item {
                                Layout.fillWidth: true
                            }
                            PlasmaComponents3.Label {
                                visible: row.hasRange
                                text: "\u2193"
                                color: "#42a5f5"
                                font: root._font(10, false)
                            }
                            PlasmaComponents3.Label {
                                visible: row.hasRange
                                text: row.e.tempLow || ""
                                color: "#42a5f5"
                                font: root._font(10, false)
                            }
                            PlasmaComponents3.Label {
                                visible: row.hasRange
                                text: "\u2191"
                                color: "#ff6e40"
                                font: root._font(10, true)
                            }
                            PlasmaComponents3.Label {
                                visible: row.hasRange
                                text: row.e.tempHigh || ""
                                color: "#ff6e40"
                                font: root._font(10, true)
                            }
                            PlasmaComponents3.Label {
                                visible: !row.hasRange
                                text: row.e.tempMain || ""
                                color: row.text
                                font: root._font(12, true)
                            }
                        }
                    }

                    HoverHandler {
                        id: hover
                        enabled: root.clickable
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler {
                        enabled: root.clickable
                        onTapped: root.activated(row.index)
                    }
                }
            }
        }
    }
}
