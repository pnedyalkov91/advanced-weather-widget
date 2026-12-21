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
 *
 * Drawn from plain rectangles in one colour, so it matches the text next to it in
 * every colour scheme and does not depend on an icon theme having a fitting icon.
 */
import QtQuick

Item {
    id: glyph

    // "rows" | "cards" | "strip" | "graphs"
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
}
