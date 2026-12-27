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
 * PageArrows.qml - one "<" or ">" of a card with several pages, for the one-line rows (collapsed card,
 * list layout). Dimmed at the end of the pages, gone when the card has only one.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Item {
    id: arrow
    required property var view
    required property string cardId
    /** -1: previous page, +1: next page */
    required property int step

    readonly property int count: view.pageCountFor(cardId)
    readonly property int target: view.pageIndexFor(cardId) + step
    readonly property bool usable: target >= 0 && target < count

    visible: count > 1
    implicitWidth: 16
    implicitHeight: 16
    Layout.alignment: Qt.AlignVCenter
    // closer to the value it pages than the row's own spacing
    Layout.rightMargin: step < 0 ? -4 : 0
    Layout.leftMargin: step > 0 ? -4 : 0
    opacity: usable ? 0.75 : 0.20

    Kirigami.Icon {
        anchors.fill: parent
        source: arrow.step < 0 ? "arrow-left" : "arrow-right"
    }
    MouseArea {
        anchors.fill: parent
        anchors.margins: -3
        cursorShape: arrow.usable ? Qt.PointingHandCursor : Qt.ArrowCursor
        // stays enabled at the ends: a click on a dimmed arrow must not reach the card under it
        onClicked: if (arrow.usable)
            arrow.view.setPageIndex(arrow.cardId, arrow.target)
    }
}
