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
 * ReorderCard - one card of a ReorderList: the drag handle, then the controls given to it in one
 * line. `extra` is shown under the line and is `extraHeight` high.
 * While it is dragged the card follows the pointer and the other cards make room for it.
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

QQC2.Frame {
    id: card

    /** The ReorderList the card belongs to */
    required property var reorder
    required property int index
    required property int place

    /** The controls of the line, after the handle */
    default property alias content: line.data
    /** Shown under the line */
    property alias extra: below.data
    property real extraHeight: 0
    /** false: no handle (its room is kept, so the lines stay aligned) */
    property bool draggable: true
    /** Marks the card as the one in use */
    property bool highlighted: false
    /** true: a click beside the controls emits `clicked` */
    property bool clickable: false

    signal clicked
    signal dragStarted

    // The line grows with its content (a name that wraps onto a second line)
    readonly property real lineHeight: Math.max(reorder.lineHeight, line.implicitHeight + Kirigami.Units.smallSpacing * 2)
    readonly property real handleRoom: Kirigami.Units.iconSizes.medium + line.spacing

    // While dragged the card follows the pointer instead of its place
    property bool dragging: false
    property real dragY: 0
    property real dragStartY: 0

    // The scrolling page around the list, for scrolling while a card is dragged
    property Flickable _flickable: null

    function _findFlickable() {
        var p = card.reorder.parent;
        while (p && !(p instanceof Flickable))
            p = p.parent;
        return p;
    }

    // Follow the pointer to `dragStartY + moved` and make room there
    function _follow(moved) {
        var bottom = card.reorder.implicitHeight - card.height;
        dragY = Math.max(0, Math.min(bottom, dragStartY + moved));
        card.reorder._move(index, card.reorder._placeAt(index, dragY, card.height));
    }

    width: reorder.width
    height: lineHeight + extraHeight
    y: dragging ? dragY : (reorder._layout.tops[place] || 0)
    z: dragging ? 10 : 0
    padding: 0
    leftPadding: Kirigami.Units.smallSpacing
    rightPadding: Kirigami.Units.largeSpacing
    // Lifted a little while it is dragged
    opacity: dragging ? 0.9 : 1

    Behavior on y {
        enabled: !card.dragging
        NumberAnimation {
            duration: Kirigami.Units.shortDuration
            easing.type: Easing.OutCubic
        }
    }

    HoverHandler {
        id: cardHover
        enabled: card.clickable
    }

    contentItem: Item {
        // The card in use, and the one under the pointer
        Rectangle {
            anchors.fill: parent
            anchors.leftMargin: -card.leftPadding
            anchors.rightMargin: -card.rightPadding
            visible: card.highlighted || cardHover.hovered
            radius: Kirigami.Units.cornerRadius
            color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, card.highlighted ? 0.20 : 0.10)
            border.width: card.highlighted ? 1 : 0
            border.color: Kirigami.Theme.highlightColor
        }

        Item {
            anchors.fill: parent
            clip: true

            // (under the controls: they take their own clicks)
            MouseArea {
                anchors.fill: line
                anchors.leftMargin: card.handleRoom
                enabled: card.clickable
                onClicked: card.clicked()
            }

            RowLayout {
                id: line
                width: parent.width
                height: card.lineHeight
                spacing: Kirigami.Units.smallSpacing

                // The handle: drag it to move the card
                Kirigami.Icon {
                    source: "handle-sort"
                    enabled: card.draggable
                    opacity: card.draggable ? 1.0 : 0.0
                    Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.medium

                    HoverHandler {
                        cursorShape: card.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    }

                    DragHandler {
                        id: drag
                        target: null
                        xAxis.enabled: false
                        cursorShape: Qt.ClosedHandCursor
                        // the page around the list must not take the drag over
                        grabPermissions: PointerHandler.CanTakeOverFromAnything

                        onActiveChanged: {
                            if (active) {
                                card._flickable = card._findFlickable();
                                // where the card is now, before an open panel closes
                                card.dragStartY = card.y;
                                card.dragY = card.y;
                                card.dragging = true;
                                card.dragStarted();
                            } else {
                                card.dragging = false;
                                // after this handler is done: sorting the rows moves the card
                                Qt.callLater(card.reorder._settle);
                            }
                        }
                        onActiveTranslationChanged: {
                            if (active)
                                card._follow(activeTranslation.y);
                        }
                    }

                    // Scroll the page while the pointer is near its top or bottom edge
                    Timer {
                        interval: 16
                        repeat: true
                        running: card.dragging && card._flickable !== null
                        onTriggered: {
                            var page = card._flickable;
                            var y = page.mapFromItem(null, 0, drag.centroid.scenePosition.y).y;
                            var edge = Kirigami.Units.gridUnit * 3;
                            var by = y < edge ? -(edge - y) / 4 : (y > page.height - edge ? (y - page.height + edge) / 4 : 0);
                            if (by === 0)
                                return;
                            var min = page.originY - page.topMargin;
                            var max = Math.max(min, page.originY + page.contentHeight + page.bottomMargin - page.height);
                            var to = Math.max(min, Math.min(max, page.contentY + Math.max(-16, Math.min(16, by))));
                            card.dragStartY += to - page.contentY;
                            page.contentY = to;
                            card._follow(drag.activeTranslation.y);
                        }
                    }
                }
            }

            Item {
                id: below
                anchors.top: line.bottom
                width: parent.width
                height: card.extraHeight
            }
        }
    }
}
