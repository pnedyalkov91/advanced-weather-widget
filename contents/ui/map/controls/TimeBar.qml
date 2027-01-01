/*
 * Copyright 2026 rcspam
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import org.kde.ksvg as KSvg

// The time bar under the map: first picture, a step back, play or pause,
// a step ahead, last picture, the time line, the loop. While a webcam is
// shown in large, the same buttons go through its past pictures, with the
// full screen and the close. map: the WeatherMapView.
Rectangle {
    id: bar
    property var map
    readonly property alias timeLine: timeLine
    // The webcam shown in large, and its past pictures (map.camHist).
    readonly property bool cam: map.camViewer
    readonly property var hist: map.camHist
    readonly property bool camHas: !!(hist && hist.has)
    readonly property int camN: hist ? hist.n : 0
    // A video instead of past pictures, or live pictures that only pause.
    readonly property bool camVideo: !!(hist && hist.video)
    readonly property bool camStream: !!(hist && hist.stream)

    readonly property color fg: Kirigami.Theme.textColor
    readonly property color accent: Kirigami.Theme.highlightColor
    function tint(a) { return Qt.rgba(fg.r, fg.g, fg.b, a); }

    implicitHeight: 84
    // See-through as the widget's frame: the page blurs the map under it.
    // The Plasma look takes the theme's frame, its edge on the map's side;
    // the clean look a plain tint and a thin line.
    color: bar.map.ownControls ? Qt.rgba(Kirigami.Theme.backgroundColor.r, Kirigami.Theme.backgroundColor.g, Kirigami.Theme.backgroundColor.b, bar.map.panelAlpha / 100) : "transparent"
    KSvg.FrameSvgItem {
        visible: !bar.map.ownControls
        anchors.fill: parent
        imagePath: "widgets/background"
        enabledBorders: KSvg.FrameSvg.TopBorder
        opacity: bar.map.panelAlpha / 100
    }
    Rectangle { visible: bar.map.ownControls; width: parent.width; height: 1; color: bar.tint(0.10) }
    // The bar lies over the map: what nothing of the bar takes stops here.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onWheel: function (wheel) { wheel.accepted = true; }
    }

    // A button of the bar: a drawing of contents/icons/weathermap, kept
    // down while on (the loop).
    component BarIcon: PlasmaComponents.ToolButton {
        id: bi
        property string iconName
        property string tip
        property bool on: false
        property int iconSize: Kirigami.Units.iconSizes.smallMedium
        checked: on
        display: PlasmaComponents.ToolButton.IconOnly
        icon.source: Qt.resolvedUrl("../../../icons/weathermap/" + iconName + ".svg")
        icon.width: iconSize
        icon.height: iconSize
        icon.color: Kirigami.Theme.textColor
        readonly property bool own: bar.map.ownControls
        Layout.preferredWidth: own ? Math.max(30, iconSize + 8) : implicitWidth
        Layout.preferredHeight: own ? Math.max(26, iconSize + 4) : implicitHeight
        background.opacity: own ? 0 : 1
        contentItem.opacity: own ? 0 : 1
        // The own look: a drawing on a light square under the hand, or behind it while on.
        Rectangle {
            visible: bi.own
            anchors.fill: parent
            radius: 3
            color: bar.tint(bi.on ? 0.18 : bi.hovered ? 0.08 : 0)
            WmIcon {
                anchors.centerIn: parent
                width: bi.iconSize
                height: bi.iconSize
                name: bi.iconName
                mask: true
                opacity: bi.enabled ? (bi.on || bi.iconName !== "boucle-glyph" ? 1 : 0.6) : 0.4
            }
        }
        PlasmaComponents.ToolTip {
            text: bi.tip
            visible: bi.hovered
            delay: Kirigami.Units.toolTipDelay
        }
    }
    // -3 h, +3 h.
    component StepPill: PlasmaComponents.Button {
        id: pill
        property string tip
        property string widest        // the longest text it takes: its width does not jump while playing
        property bool on: false       // the one chosen of several (a webcam's 24 h or 30 days)
        checked: on
        TextMetrics { id: widestMetrics; font: pill.font; text: pill.widest }
        implicitWidth: Math.max(implicitContentWidth, widestMetrics.advanceWidth) + leftPadding + rightPadding
        readonly property bool own: bar.map.ownControls
        Layout.preferredWidth: own ? Math.max(62, Math.max(pillText.implicitWidth, ownMetrics.advanceWidth) + 20) : implicitWidth
        Layout.preferredHeight: own ? 30 : implicitHeight
        background.opacity: own ? 0 : 1
        contentItem.opacity: own ? 0 : 1
        TextMetrics { id: ownMetrics; font: pillText.font; text: pill.widest }
        // The own look: text on a light pill.
        Rectangle {
            visible: pill.own
            anchors.fill: parent
            radius: 8
            color: bar.tint(pill.on ? 0.22 : pill.hovered ? 0.13 : 0.07)
            opacity: pill.enabled ? 1 : 0.4
            PlasmaComponents.Label {
                id: pillText
                anchors.centerIn: parent
                text: pill.text
                color: bar.fg
                font.pixelSize: 14
            }
        }
        PlasmaComponents.ToolTip {
            text: pill.tip
            visible: pill.hovered
            delay: Kirigami.Units.toolTipDelay
        }
    }

    // Play or pause: the big round.
    component PlayRound: PlasmaComponents.RoundButton {
        id: playButton
        property bool playing: false
        property string tip
        readonly property bool own: bar.map.ownControls
        highlighted: true
        icon.name: playing ? "media-playback-pause" : "media-playback-start"
        Layout.preferredWidth: own ? 38 : implicitWidth
        Layout.preferredHeight: own ? 38 : implicitHeight
        background.opacity: own ? 0 : 1
        contentItem.opacity: own ? 0 : 1
        // The own look: a big round of the accent, drawn play or pause.
        Rectangle {
            visible: playButton.own
            anchors.fill: parent
            radius: width / 2
            color: playButton.hovered ? Qt.lighter(bar.accent, 1.15) : bar.accent
            opacity: playButton.enabled ? 1 : 0.4
            Canvas {
                anchors.fill: parent
                property bool playing: playButton.playing
                property color fill: Kirigami.Theme.highlightedTextColor
                onPlayingChanged: requestPaint()
                onFillChanged: requestPaint()
                onPaint: {
                    var c = getContext("2d");
                    c.reset();
                    c.fillStyle = fill;
                    if (playing) {
                        c.fillRect(13, 11, 4, 16);
                        c.fillRect(21, 11, 4, 16);
                    } else {
                        c.beginPath();
                        c.moveTo(15, 10);
                        c.lineTo(28, 19);
                        c.lineTo(15, 28);
                        c.closePath();
                        c.fill();
                    }
                }
            }
        }
        PlasmaComponents.ToolTip {
            text: playButton.tip
            visible: playButton.hovered
            delay: Kirigami.Units.toolTipDelay
        }
    }

    RowLayout {
        visible: !bar.cam
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 10
        spacing: 6

        BarIcon {
            iconName: "debut-glyph"
            iconSize: 28
            tip: i18n("First picture") + " (" + i18nc("@info keyboard key", "Home") + ")"
            enabled: bar.map.count > 0
            onClicked: bar.map.showIndex(0)
        }
        StepPill {
            text: "‹  −" + bar.map.stepLabel(bar.map.stepBackH)
            widest: "‹  −" + bar.map.stepLabel(1 / 6)
            tip: i18n("%1 back", bar.map.stepLabel(bar.map.stepBackH)) + " (←)"
            enabled: bar.map.count > 0
            onClicked: bar.map.call("animStepButton", -1)
        }
        // Play or pause: the big round.
        PlayRound {
            playing: bar.map.animState ? bar.map.animState.playing : false
            enabled: bar.map.readyCount > 1
            tip: i18n("Play or pause (Space)")
            onClicked: bar.map.toggle()
        }
        StepPill {
            text: "+" + bar.map.stepLabel(bar.map.stepAheadH) + "  ›"
            widest: "+" + bar.map.stepLabel(1 / 6) + "  ›"
            tip: i18n("%1 ahead", bar.map.stepLabel(bar.map.stepAheadH)) + " (→)"
            enabled: bar.map.count > 0
            onClicked: bar.map.call("animStepButton", 1)
        }
        BarIcon {
            iconName: "fin-glyph"
            iconSize: 28
            tip: i18n("Last picture") + " (" + i18nc("@info keyboard key", "End") + ")"
            enabled: bar.map.count > 0
            onClicked: bar.map.showIndex(bar.map.count - 1)
        }
        TimeLine {
            id: timeLine
            Layout.fillWidth: true
            Layout.leftMargin: 18
            Layout.rightMargin: 18
            Layout.preferredHeight: implicitHeight
            Layout.topMargin: -6
            times: bar.map.frameTimes
            ready: bar.map.frameReady
            failed: bar.map.frameFailed
            nowIndex: bar.map.nowIndex
            bounds: bar.map.frameBounds
            position: bar.map.animState ? bar.map.animState.index : -1
            fromFile: !!(bar.map.animState && bar.map.animState.fromFile)
            radar: bar.map.animState ? bar.map.animState.radar : null
            satellite: bar.map.animState ? bar.map.animState.satellite : null
            interpolate: bar.map.interpolate
            formatTime: bar.map.formatTime
            onPressedOn: bar.map.call("animPlay", false)
            onShowIndex: function (i) { bar.map.call("animShow", i); }
            onShowPosition: function (p) { bar.map.call("animShow", p); }
        }
        // Round again from the start at the end, or stop there.
        BarIcon {
            iconName: "boucle-glyph"
            on: bar.map.loop
            tip: (on ? i18n("Loop: on") : i18n("Loop: off, stops at the end")) + " (L)"
            enabled: bar.map.count > 0
            onClicked: bar.map.setLoop(!on)
        }
    }

    // A webcam shown in large: its past pictures or its video, the full screen, the close.
    RowLayout {
        visible: bar.cam
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 10
        spacing: 6

        BarIcon {
            visible: bar.camHas && !bar.camStream
            iconName: "debut-glyph"
            iconSize: 28
            tip: (bar.camVideo ? i18nc("@info:tooltip button over a webcam's video: go to its start", "Start") : i18n("First picture")) + " (" + i18nc("@info keyboard key", "Home") + ")"
            enabled: bar.camN > 0
            onClicked: bar.map.camAct("end", -1)
        }
        StepPill {
            visible: bar.camHas && !bar.camStream
            text: bar.camVideo ? "‹  −10 s" : "‹"
            widest: text
            tip: (bar.camVideo ? i18nc("@info:tooltip button over a webcam's video", "Back 10 seconds") : i18nc("@info:tooltip large webcam picture, goes back one picture in time", "Previous picture")) + " (←)"
            enabled: bar.camN > 0
            onClicked: bar.map.camAct("step", -1)
        }
        PlayRound {
            visible: bar.camHas
            playing: !!(bar.hist && bar.hist.playing)
            enabled: bar.camN > 1
            tip: (playing ? i18nc("@info:tooltip large webcam picture", "Pause") : i18nc("@info:tooltip large webcam picture, plays the past pictures one after the other", "Play")) + " (Space)"
            onClicked: bar.map.camAct("play")
        }
        StepPill {
            visible: bar.camHas && !bar.camStream
            text: bar.camVideo ? "+10 s  ›" : "›"
            widest: text
            tip: (bar.camVideo ? i18nc("@info:tooltip button over a webcam's video", "Forward 10 seconds") : i18nc("@info:tooltip large webcam picture, goes on one picture in time", "Next picture")) + " (→)"
            enabled: bar.camN > 0
            onClicked: bar.map.camAct("step", 1)
        }
        BarIcon {
            visible: bar.camHas && !bar.camStream
            iconName: "fin-glyph"
            iconSize: 28
            tip: (bar.camVideo ? i18nc("@info:tooltip button over a webcam's video: go to the latest picture", "Now") : i18n("Last picture")) + " (" + i18nc("@info keyboard key", "End") + ")"
            enabled: bar.camN > 0
            onClicked: bar.map.camAct("end", 1)
        }
        // Through the pictures: the theme's slider, or a thin line and a round of the accent.
        Item {
            Layout.fillWidth: true
            Layout.leftMargin: 18
            Layout.rightMargin: 18
            Layout.preferredHeight: 30
            // The Plasma look: the theme's slider.
            PlasmaComponents.Slider {
                visible: bar.camHas && !bar.camStream && !bar.map.ownControls
                anchors.fill: parent
                from: 0
                to: Math.max(1, bar.camN - 1)
                stepSize: 1
                snapMode: PlasmaComponents.Slider.SnapAlways
                enabled: bar.camN > 1
                value: bar.hist ? Math.max(0, bar.hist.at) : 0
                onMoved: bar.map.camAct("seek", Math.round(value))
            }
            // The own look: a thin line filled with the accent, and a round of it.
            QQC2.Slider {
                id: camSlider
                visible: bar.camHas && !bar.camStream && bar.map.ownControls
                anchors.fill: parent
                from: 0
                to: Math.max(1, bar.camN - 1)
                stepSize: 1
                snapMode: QQC2.Slider.SnapAlways
                enabled: bar.camN > 1
                value: bar.hist ? Math.max(0, bar.hist.at) : 0
                onMoved: bar.map.camAct("seek", Math.round(value))
                background: Rectangle {
                    x: camSlider.leftPadding
                    y: camSlider.topPadding + (camSlider.availableHeight - height) / 2
                    implicitHeight: 4
                    width: camSlider.availableWidth
                    height: 4
                    radius: 2
                    color: bar.tint(0.15)
                    Rectangle {
                        width: camSlider.visualPosition * parent.width
                        height: parent.height
                        radius: 2
                        color: bar.accent
                        opacity: camSlider.enabled ? 1 : 0.4
                    }
                }
                handle: Rectangle {
                    x: camSlider.leftPadding + camSlider.visualPosition * (camSlider.availableWidth - width)
                    y: camSlider.topPadding + (camSlider.availableHeight - height) / 2
                    implicitWidth: 16
                    implicitHeight: 16
                    radius: 8
                    color: camSlider.pressed || camSlider.hovered ? Qt.lighter(bar.accent, 1.15) : bar.accent
                    opacity: camSlider.enabled ? 1 : 0.4
                }
            }
            // Its time, or the wait for the pictures.
            PlasmaComponents.Label {
                visible: bar.camHas && bar.camN === 0
                anchors.centerIn: parent
                text: i18n("Loading…")
                color: bar.tint(0.7)
            }
        }
        StepPill {
            visible: bar.camHas && !bar.camVideo
            text: i18nc("@action:button large webcam picture, the pictures of the last 24 hours", "24 h")
            widest: text
            tip: i18nc("@info:tooltip", "The last 24 hours")
            on: !!(bar.hist && bar.hist.range === "day")
            onClicked: bar.map.camAct("range", "day")
        }
        StepPill {
            visible: bar.camHas && !bar.camVideo
            text: i18nc("@action:button large webcam picture, one picture a day over 30 days", "30 days")
            widest: text
            tip: i18nc("@info:tooltip", "One picture a day, the last 30 days")
            on: !!(bar.hist && bar.hist.range === "month")
            onClicked: bar.map.camAct("range", "month")
        }
    }

    // The full screen and the close of a webcam shown in large, or of an
    // embedded webcam's page (map.camPage, WebcamPage.qml), at the top
    // right of the map, in a small frame of the bar's look.
    Item {
        parent: bar.parent
        visible: bar.cam || bar.map.camPage !== ""
        anchors.top: parent ? parent.top : undefined
        anchors.right: parent ? parent.right : undefined
        anchors.topMargin: 6
        anchors.rightMargin: 8
        width: camTools.width + 8
        height: camTools.height + 8
        z: 3 // over WebcamPage
        Rectangle {
            visible: bar.map.ownControls
            anchors.fill: parent
            radius: 6
            color: Qt.rgba(Kirigami.Theme.backgroundColor.r, Kirigami.Theme.backgroundColor.g, Kirigami.Theme.backgroundColor.b, bar.map.panelAlpha / 100)
        }
        KSvg.FrameSvgItem {
            visible: !bar.map.ownControls
            anchors.fill: parent
            imagePath: "widgets/background"
            opacity: bar.map.panelAlpha / 100
        }
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            onWheel: function (wheel) { wheel.accepted = true; }
        }
        Row {
            id: camTools
            anchors.centerIn: parent
            spacing: 2
            BarIcon {
                visible: bar.map.camPage !== ""
                width: own ? 30 : implicitWidth
                height: own ? 28 : implicitHeight
                iconName: "globe-glyph"
                tip: i18n("Open in the browser")
                onClicked: {
                    Qt.openUrlExternally(bar.map.camPage);
                    bar.map.camPage = "";
                    bar.map.setFullScreen(false);
                }
            }
            BarIcon {
                width: own ? 30 : implicitWidth
                height: own ? 28 : implicitHeight
                iconName: bar.map.fullScreen ? "fullscreen-exit" : "fullscreen-enter"
                on: bar.map.fullScreen
                tip: (bar.map.fullScreen ? i18nc("@info:tooltip large webcam picture", "Leave full screen") : i18nc("@info:tooltip large webcam picture, shows the map in full screen", "Full screen")) + " (F11)"
                onClicked: bar.map.setFullScreen(!bar.map.fullScreen)
            }
            BarIcon {
                width: own ? 30 : implicitWidth
                height: own ? 28 : implicitHeight
                iconName: "close-glyph"
                tip: i18nc("@info:tooltip closes the large webcam picture", "Close") + " (Esc)"
                onClicked: {
                    if (bar.map.camPage !== "")
                        bar.map.camPage = "";
                    else
                        bar.map.camAct("close");
                }
            }
        }
    }
}
