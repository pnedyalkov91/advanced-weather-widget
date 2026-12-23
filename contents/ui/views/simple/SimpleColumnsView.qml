/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleColumnsView.qml - the "Cards" and "Strip" layouts of the Simple widget (daily and hourly)
 *
 * One column for every entry of `items`, side by side. The columns have a fixed minimum width; with few
 * of them they grow to fill the row, with many the row scrolls sideways (wheel, touchpad, drag, scrollbar).
 *   strip: false  separate rounded cards (condition text, big icon, optionally the compass rose)
 *   strip: true   one joined band cut into columns, more compact
 *
 * An entry (see SimpleDaily.qml / SimpleHourlyPage.qml):
 *   { title, sub, iconInfo, cond, windKmh, windDeg, tempMain, tempLow, tempHigh, past, highlight }
 *   tempLow / tempHigh given: "low high" in the colors of the day squares; else tempMain, bold.
 *
 * The columns come in one after the other (CardEntrance) while the layout is new, and a column far
 * outside the row is not drawn at all.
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
    property bool strip: false
    property bool showWind: true
    // cards: the compass rose (else arrow + speed on one line)
    property bool showCompass: true
    property int compassSize: 64
    property int iconSize: strip ? 32 : 48
    property real minItemW: Kirigami.Units.gridUnit * (strip ? 4.4 : 6)
    property bool animate: true
    property int motionMs: 330
    property bool clickable: true
    property string glyphFont: ""
    // taller than this the cards are not made (0: they fill the height); they sit in the middle then
    property real maxItemH: 0
    readonly property real spacing: strip ? 0 : 4

    signal activated(int index)

    readonly property int count: items.length
    readonly property real itemW: count > 0 ? Math.max(minItemW, (flick.width - (count - 1) * spacing) / count) : minItemW
    readonly property real rowWidth: count > 0 ? count * itemW + (count - 1) * spacing : 0
    readonly property bool overflow: rowWidth > flick.width + 1

    // the entrance plays when the layout has just been built, not each time the data refreshes
    property bool entering: true
    Timer {
        interval: 900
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
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            bottom: parent.bottom
            bottomMargin: root.overflow ? bar.implicitHeight + 2 : 0
        }
        contentWidth: Math.max(width, root.rowWidth)
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        PlasmaComponents3.ScrollBar.horizontal: PlasmaComponents3.ScrollBar {
            id: bar
            parent: flick.parent
            anchors.left: flick.left
            anchors.right: flick.right
            anchors.top: flick.bottom
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }

        // (centred when the columns fit; the strip is as tall as its content, in the middle)
        Item {
            id: band
            x: Math.max(0, (flick.width - width) / 2)
            width: root.rowWidth
            readonly property real wanted: root.strip ? root.stripH : (root.maxItemH > 0 ? root.maxItemH : flick.height)
            height: Math.min(flick.height, wanted)
            y: Math.max(0, (flick.height - height) / 2)

            // the strip's one background
            Rectangle {
                visible: root.strip
                anchors.fill: parent
                radius: 10
                color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.06)
                border.width: 1
                border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)
            }

            Repeater {
                model: root.items
                delegate: Item {
                    id: col
                    required property var modelData
                    required property int index

                    readonly property var e: modelData
                    readonly property color text: Kirigami.Theme.textColor
                    readonly property real slotX: index * (root.itemW + root.spacing)
                    readonly property bool onScreen: slotX + width > flick.contentX - width && slotX < flick.contentX + flick.width + width
                    readonly property bool hasRange: e.tempLow !== undefined && e.tempLow !== ""
                    readonly property bool hasWind: root.showWind && isFinite(e.windKmh)

                    x: slotX
                    width: root.itemW
                    height: band.height

                    // ── entrance ─────────────────────────────────────────────
                    opacity: onScreen ? stage.progress * (e.past ? 0.55 : 1) : 0
                    transform: [
                        Translate {
                            x: stage.dx
                        },
                        Scale {
                            xScale: stage.s
                            yScale: stage.s
                            origin.x: col.width / 2
                            origin.y: col.height / 2
                        }
                    ]
                    CardEntrance {
                        id: stage
                        index: col.index
                        duration: Math.round(root.motionMs * 0.9)
                        stagger: Math.round(root.motionMs * 0.12)
                    }
                    Component.onCompleted: stage.start(root.entering && (flick.width <= 0 || col.slotX < flick.width), root.animate)

                    // ── the card / the strip's divider ───────────────────────
                    Rectangle {
                        visible: !root.strip
                        anchors.fill: parent
                        radius: 8
                        color: Qt.rgba(col.text.r, col.text.g, col.text.b, col.e.highlight ? 0.12 : (hover.hovered && root.clickable ? 0.10 : 0.06))
                        scale: tap.pressed ? 0.97 : 1.0
                        Behavior on color {
                            ColorAnimation {
                                duration: 140
                            }
                        }
                        Behavior on scale {
                            NumberAnimation {
                                duration: 110
                                easing.type: Easing.OutQuad
                            }
                        }
                    }
                    Rectangle {
                        visible: root.strip
                        anchors.fill: parent
                        anchors.margins: 1
                        radius: 9
                        color: Qt.rgba(col.text.r, col.text.g, col.text.b, col.e.highlight ? 0.12 : (hover.hovered && root.clickable ? 0.10 : 0))
                        Behavior on color {
                            ColorAnimation {
                                duration: 140
                            }
                        }
                    }
                    Rectangle {
                        visible: root.strip && col.index > 0
                        x: 0
                        y: 8
                        width: 1
                        height: parent.height - 16
                        color: Qt.rgba(col.text.r, col.text.g, col.text.b, 0.14)
                    }

                    ColumnLayout {
                        anchors {
                            fill: parent
                            topMargin: 8
                            bottomMargin: 8
                            leftMargin: 4
                            rightMargin: 4
                        }
                        spacing: 1

                        PlasmaComponents3.Label {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.maximumWidth: parent.width - 4
                            text: (root.strip ? col.e.titleShort : "") || col.e.title || ""
                            color: col.text
                            font: root._font(root.strip ? 9 : 10, true)
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                        }
                        PlasmaComponents3.Label {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.maximumWidth: parent.width - 4
                            visible: (col.e.sub || "") !== ""
                            text: col.e.sub || ""
                            color: col.text
                            opacity: 0.5
                            font: root._font(8, false)
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                        }

                        // the icon (and, in the cards, the condition under it), centred in what is left
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: root.iconSize
                            Column {
                                anchors.centerIn: parent
                                spacing: 2
                                WeatherIcon {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    iconInfo: col.e.iconInfo
                                    iconSize: root.iconSize
                                }
                                PlasmaComponents3.Label {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.min(implicitWidth, col.width - 12)
                                    visible: !root.strip && (col.e.cond || "") !== ""
                                    text: col.e.cond || ""
                                    color: col.text
                                    opacity: 0.7
                                    font: root._font(8, false)
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        // the temperature of an hour: right after the icon and the condition, above the wind
                        PlasmaComponents3.Label {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 2
                            Layout.bottomMargin: 4
                            visible: !col.hasRange
                            text: col.e.tempMain || ""
                            color: col.text
                            font: root._font(root.strip ? 11 : 12, true)
                        }

                        SimpleWind {
                            Layout.alignment: Qt.AlignHCenter
                            visible: col.hasWind
                            weatherRoot: root.weatherRoot
                            windKmh: col.e.windKmh
                            windDeg: col.e.windDeg
                            compass: root.showCompass && !root.strip
                            compassSize: root.compassSize
                            glyphFont: root.glyphFont
                            fontPx: 8
                        }

                        // the temperatures of a day: low / high
                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 6
                            visible: col.hasRange && !root.strip
                            spacing: 4
                            PlasmaComponents3.Label {
                                text: "\u2193"
                                color: "#42a5f5"
                                font: root._font(10, false)
                            }
                            PlasmaComponents3.Label {
                                text: col.e.tempLow || ""
                                color: "#42a5f5"
                                font: root._font(10, false)
                            }
                            PlasmaComponents3.Label {
                                text: "\u2191"
                                color: "#ff6e40"
                                font: root._font(10, true)
                            }
                            PlasmaComponents3.Label {
                                text: col.e.tempHigh || ""
                                color: "#ff6e40"
                                font: root._font(10, true)
                            }
                        }
                        ColumnLayout {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 4
                            visible: col.hasRange && root.strip
                            spacing: 0
                            PlasmaComponents3.Label {
                                Layout.alignment: Qt.AlignHCenter
                                text: col.e.tempHigh || ""
                                color: "#ff6e40"
                                font: root._font(10, true)
                            }
                            PlasmaComponents3.Label {
                                Layout.alignment: Qt.AlignHCenter
                                text: col.e.tempLow || ""
                                color: "#42a5f5"
                                font: root._font(9, false)
                            }
                        }
                    }

                    // (handlers, not a MouseArea: a drag along the row still reaches the Flickable)
                    HoverHandler {
                        id: hover
                        enabled: root.clickable
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler {
                        id: tap
                        enabled: root.clickable
                        onTapped: root.activated(col.index)
                    }
                }
            }
        }
    }

    // height of the strip band: its tallest content
    readonly property real stripH: Kirigami.Units.gridUnit * 12

    SimpleWheelArea {
        flickable: flick
        step: root.itemW + root.spacing
    }
}
