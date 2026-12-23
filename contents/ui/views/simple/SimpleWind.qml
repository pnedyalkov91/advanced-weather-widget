/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleWind.qml - the wind of one forecast entry in the Simple widget
 *
 *   compass  true: the speed above a small compass rose (the Canvas the day squares always had)
 *            false: one line, an arrow turned to where the wind blows to, then the speed.
 *                   The arrow has its own slot, so the speeds stay in line when a day has no direction.
 *   alignLeft  the line starts at the left edge (a column of a list), else it is centred
 *   glyphFont  the weather icons font: the arrow is its wind-direction glyph (without it, an arrow character)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/gauges/windCompass.js" as WindCompass
import "../../js/core/weather.js" as W

Item {
    id: wind

    property var weatherRoot: null
    property real windKmh: NaN
    // where the wind comes FROM, in degrees (NaN: unknown)
    property real windDeg: NaN
    property bool compass: false
    property bool alignLeft: false
    // family of the weather icons font (the arrows are its wind-direction glyphs, as in the Advanced mode)
    property string glyphFont: ""
    property int compassSize: 64
    property int fontPx: 9
    property bool bold: true
    readonly property bool isDark: Kirigami.Theme.textColor.r > 0.5
    readonly property bool valid: isFinite(windKmh)

    implicitWidth: compass ? Math.max(compassSize, speedText.implicitWidth) : line.implicitWidth
    implicitHeight: compass ? speedText.implicitHeight + 1 + compassSize : line.implicitHeight

    function _font() {
        return weatherRoot ? weatherRoot.wf(fontPx, bold) : Qt.font({
            bold: bold
        });
    }

    // ── compass: speed over the rose ────────────────────────────────────
    PlasmaComponents3.Label {
        id: speedText
        visible: wind.compass
        anchors.horizontalCenter: parent.horizontalCenter
        text: wind.valid && wind.weatherRoot ? wind.weatherRoot.windValue(wind.windKmh) : ""
        color: Kirigami.Theme.textColor
        font: wind._font()
    }
    Canvas {
        visible: wind.compass
        anchors.horizontalCenter: parent.horizontalCenter
        y: speedText.implicitHeight + 1
        width: wind.compassSize
        height: wind.compassSize
        readonly property color textCol: Kirigami.Theme.textColor
        onTextColChanged: requestPaint()
        Connections {
            target: wind
            function onWindDegChanged() {
                requestPaint();
            }
            function onWindKmhChanged() {
                requestPaint();
            }
        }
        Component.onCompleted: requestPaint()
        onPaint: {
            var ctx = getContext("2d");
            WindCompass.drawWindCompass(ctx, width, height, wind.windDeg, String(textCol), null, "", wind.isDark, wind.windKmh, true);
        }
    }

    // ── line: arrow + speed ─────────────────────────────────────────────
    Row {
        id: line
        visible: !wind.compass
        x: wind.alignLeft ? 0 : Math.max(0, (wind.width - width) / 2)
        anchors.verticalCenter: parent.verticalCenter
        spacing: 3
        Item {
            id: arrowSlot
            width: Math.round(wind.fontPx * 2.4)
            height: speedLine.implicitHeight
            Text {
                readonly property bool useFont: wind.glyphFont !== ""
                visible: isFinite(wind.windDeg)
                anchors.centerIn: parent
                text: useFont ? W.windDirectionGlyph(wind.windDeg) : "\u2191"
                color: Kirigami.Theme.textColor
                opacity: 0.85
                font.family: useFont ? wind.glyphFont : Qt.application.font.family
                // (the glyphs of the icon font are drawn small in their box: about 2.6 times the speed's size they match it)
                font.pixelSize: Math.round(wind.fontPx * (useFont ? 2.6 : 1.5))
                font.bold: !useFont
                // (an arrow character has to be turned to where the wind blows to; the glyphs are drawn turned)
                rotation: useFont ? 0 : (wind.windDeg + 180) % 360
            }
        }
        PlasmaComponents3.Label {
            id: speedLine
            text: wind.valid && wind.weatherRoot ? wind.weatherRoot.windValue(wind.windKmh) : ""
            color: Kirigami.Theme.textColor
            font: wind._font()
        }
    }
}
