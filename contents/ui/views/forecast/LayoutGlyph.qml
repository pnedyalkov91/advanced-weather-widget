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
 * LayoutGlyph.qml - the little pictogram of a forecast layout (rows / cards / strip / graphs)
 * or of a History metric (temp / rain / snow / wind / sun / humidity /
 * pressure / cloud)
 *
 * Drawn from plain shapes in one colour, so it matches the text next to it in
 * every colour scheme and does not depend on an icon theme having a fitting icon.
 */
import QtQuick

Item {
    id: glyph

    // "rows" | "cards" | "strip" | "graphs" | "temp" | "rain" | "snow" | "wind"
    // | "sun" | "humidity" | "pressure" | "cloud"
    property string kind: "rows"
    property color color: "white"

    implicitWidth: 14
    implicitHeight: 14
    width: implicitWidth
    height: implicitHeight

    // ── rows: three lines ───────────────────────────────────────────────
    Repeater {
        model: glyph.kind === "rows" ? 3 : 0
        delegate: Rectangle {
            required property int index
            x: 0
            y: 1.5 + index * 4.5
            width: glyph.width
            height: 2
            radius: 1
            color: glyph.color
        }
    }

    // ── cards: two tall tiles ───────────────────────────────────────────
    Repeater {
        model: glyph.kind === "cards" ? 2 : 0
        delegate: Rectangle {
            required property int index
            x: index * 7.5
            y: 1
            width: 6.5
            height: 12
            radius: 2
            color: glyph.color
        }
    }

    // ── strip: one band cut into columns ────────────────────────────────
    Rectangle {
        visible: glyph.kind === "strip"
        x: 0
        y: 3
        width: glyph.width
        height: 8
        radius: 2
        color: "transparent"
        border.width: 1.5
        border.color: glyph.color
    }
    Repeater {
        model: glyph.kind === "strip" ? 2 : 0
        delegate: Rectangle {
            required property int index
            x: 4.75 + index * 4.25
            y: 3
            width: 1.25
            height: 8
            color: glyph.color
        }
    }

    // ── graphs: three bars of different height on a baseline ────────────
    Repeater {
        model: glyph.kind === "graphs" ? [6, 11, 8] : []
        delegate: Rectangle {
            required property int index
            required property var modelData
            x: 1 + index * 4.5
            y: 12 - modelData
            width: 3
            height: modelData
            radius: 1
            color: glyph.color
        }
    }
    Rectangle {
        visible: glyph.kind === "graphs"
        x: 0
        y: 12.5
        width: glyph.width
        height: 1.5
        radius: 0.75
        color: glyph.color
    }

    // ── the History metrics: curves, so drawn on a canvas (overlapping
    // rectangles would darken where they meet once the tab is faded) ────
    Loader {
        anchors.fill: parent
        active: ["temp", "rain", "snow", "wind", "sun", "humidity", "pressure", "cloud"].indexOf(glyph.kind) >= 0
        sourceComponent: Canvas {
            id: ink
            property color color: glyph.color
            onColorChanged: requestPaint()
            onPaint: {
                var c = getContext("2d");
                c.reset();
                c.strokeStyle = ink.color;
                c.fillStyle = ink.color;
                c.lineWidth = 1.4;
                c.lineCap = "round";
                c.lineJoin = "round";
                c.beginPath();
                if (glyph.kind === "temp") {
                    // tube and bulb outline, then the mercury
                    c.moveTo(5, 8);
                    c.lineTo(5, 2.8);
                    c.arc(7, 2.8, 2, Math.PI, 0, false);
                    c.lineTo(9, 8);
                    c.arc(7, 10.3, 3, -0.85, Math.PI + 0.85, false);
                    c.closePath();
                    c.stroke();
                    c.beginPath();
                    c.arc(7, 10.3, 1.5, 0, 2 * Math.PI, false);
                    c.fill();
                    c.beginPath();
                    c.moveTo(7, 10);
                    c.lineTo(7, 5);
                    c.stroke();
                } else if (glyph.kind === "rain") {
                    c.moveTo(7, 0.8);
                    c.bezierCurveTo(9.5, 4.2, 11.8, 6.6, 11.8, 8.8);
                    c.arc(7, 8.8, 4.8, 0, Math.PI, false);
                    c.bezierCurveTo(2.2, 6.6, 4.5, 4.2, 7, 0.8);
                    c.fill();
                } else if (glyph.kind === "wind") {
                    c.moveTo(0.8, 4.5);
                    c.lineTo(7, 4.5);
                    c.arc(7, 2.7, 1.8, Math.PI / 2, -Math.PI, true);
                    c.moveTo(0.8, 7.5);
                    c.lineTo(11, 7.5);
                    c.arc(11, 5.7, 1.8, Math.PI / 2, -Math.PI, true);
                    c.moveTo(0.8, 10.5);
                    c.lineTo(8, 10.5);
                    c.arc(8, 12.1, 1.6, -Math.PI / 2, Math.PI, false);
                    c.stroke();
                } else if (glyph.kind === "snow") {
                    for (var k = 0; k < 3; ++k) {
                        var angle = k * Math.PI / 3 + Math.PI / 2;
                        var dx = Math.cos(angle) * 6, dy = Math.sin(angle) * 6;
                        c.moveTo(7 - dx, 7 - dy);
                        c.lineTo(7 + dx, 7 + dy);
                    }
                    c.stroke();
                } else if (glyph.kind === "humidity") {
                    // an open drop with a level in it
                    c.moveTo(7, 1.2);
                    c.bezierCurveTo(9.3, 4.4, 11.4, 6.7, 11.4, 8.8);
                    c.arc(7, 8.8, 4.4, 0, Math.PI, false);
                    c.bezierCurveTo(2.6, 6.7, 4.7, 4.4, 7, 1.2);
                    c.stroke();
                    c.beginPath();
                    c.arc(7, 8.8, 3, 0, Math.PI, false);
                    c.closePath();
                    c.fill();
                } else if (glyph.kind === "pressure") {
                    // a gauge and its needle
                    c.arc(7, 7, 6, Math.PI * 0.75, Math.PI * 2.25, false);
                    c.stroke();
                    c.beginPath();
                    c.moveTo(7, 7);
                    c.lineTo(10, 4);
                    c.stroke();
                    c.beginPath();
                    c.arc(7, 7, 1.5, 0, 2 * Math.PI, false);
                    c.fill();
                } else if (glyph.kind === "cloud") {
                    c.moveTo(3.5, 11.5);
                    c.arc(3.8, 8.9, 2.6, Math.PI / 2, Math.PI * 1.45, false);
                    c.arc(7.2, 6.4, 3.3, Math.PI * 1.08, Math.PI * 1.92, false);
                    c.arc(10.4, 8.7, 2.8, Math.PI * 1.55, Math.PI / 2, false);
                    c.closePath();
                    c.fill();
                } else {
                    c.arc(7, 7, 2.8, 0, 2 * Math.PI, false);
                    c.fill();
                    c.beginPath();
                    for (var i = 0; i < 8; ++i) {
                        var a = i * Math.PI / 4;
                        c.moveTo(7 + Math.cos(a) * 4.7, 7 + Math.sin(a) * 4.7);
                        c.lineTo(7 + Math.cos(a) * 6.3, 7 + Math.sin(a) * 6.3);
                    }
                    c.stroke();
                }
            }
        }
    }
}
