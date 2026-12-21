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
 * DayScroller.qml - a horizontally scrolling row for the daily Cards / Strip layouts
 *
 * Mouse wheel (a physical wheel scrolls the row sideways, a touchpad's vertical swipe goes on to
 * the page - the same rules as the hourly strip, see js/core/wheel.js), drag, and two chevron
 * buttons that page by one view width. `ensureVisible()` glides to a day that was picked.
 *
 * The children go into the scrolled area. Set `contentWidth` (and `contentHeight`) like on a
 * Flickable.
 */
import QtQuick
import QtQuick.Controls as QQC
import org.kde.kirigami as Kirigami

Item {
    id: scroller

    required property var fview
    // How far one wheel notch moves the row, per card / column
    property real stepWidth: 100
    // The room under the row for its scroll bar: the bar sits below the cards, never over them. The user of
    // the scroller adds it to the height it gives the content.
    readonly property real barSpace: 14

    default property alias content: flick.flickableData
    property alias contentWidth: flick.contentWidth
    property alias contentHeight: flick.contentHeight
    readonly property alias flickable: flick

    NumberAnimation {
        id: slide
        target: flick
        property: "contentX"
        duration: 180
        easing.type: Easing.OutCubic
    }

    function scrollTo(x) {
        var maxX = Math.max(0, flick.contentWidth - flick.width);
        slide.stop();
        if (!scroller.fview.animationsEnabled) {
            flick.contentX = Math.max(0, Math.min(maxX, x));
            return;
        }
        slide.to = Math.max(0, Math.min(maxX, x));
        slide.restart();
    }

    /** Scroll just far enough to show the span [x, x + w] (with a little air around it). */
    function ensureVisible(x, w) {
        var air = 12;
        if (x - air < flick.contentX)
            scrollTo(x - air);
        else if (x + w + air > flick.contentX + flick.width)
            scrollTo(x + w + air - flick.width);
    }

    Flickable {
        id: flick
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            bottom: parent.bottom
            bottomMargin: scroller.barSpace
        }
        clip: true
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        contentHeight: height
        // a slim bar that shows only when there is more to scroll to
        QQC.ScrollBar.horizontal: QQC.ScrollBar {
            parent: flick.parent
            anchors.top: flick.bottom
            anchors.left: flick.left
            anchors.right: flick.right
            policy: QQC.ScrollBar.AsNeeded
        }
    }

    // a wheel turn: sideways for a physical wheel / a horizontal swipe, else on to the page
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: function (wheel) {
            if (scroller.fview._hourlyWheelWantsHorizontal(wheel)) {
                var delta = wheel.angleDelta.x !== 0 ? wheel.angleDelta.x : scroller.fview._wheelDeltaX(wheel);
                var pixelDelta = wheel.angleDelta.x === 0 && wheel.pixelDelta.x !== 0;
                if (delta === 0) {
                    delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : scroller.fview._wheelDeltaY(wheel);
                    pixelDelta = wheel.angleDelta.y === 0 && wheel.pixelDelta.y !== 0;
                }
                var base = slide.running ? slide.to : flick.contentX;
                scroller.scrollTo(pixelDelta ? base - delta : base - (delta / 120) * scroller.stepWidth * 2);
                wheel.accepted = true;
            } else {
                wheel.accepted = scroller.fview._scrollParentVertically(wheel);
            }
        }
    }

    // ── chevrons: page left / right ─────────────────────────────────────
    Repeater {
        model: [-1, 1]
        delegate: Rectangle {
            id: chevron
            required property int modelData
            readonly property bool atEdge: modelData < 0 ? flick.atXBeginning : flick.atXEnd
            // slides in from the edge and fades while it is needed
            opacity: atEdge || flick.contentWidth <= flick.width + 1 ? 0 : (chevArea.containsMouse ? 0.75 : 0.45)
            visible: opacity > 0
            Behavior on opacity {
                enabled: scroller.fview.animationsEnabled
                NumberAnimation {
                    duration: 160
                    easing.type: Easing.OutCubic
                }
            }
            y: (flick.height - height) / 2
            x: modelData < 0 ? 4 : parent.width - width - 4
            width: 26
            height: 26
            radius: width / 2
            color: "black"
            Kirigami.Icon {
                anchors.centerIn: parent
                source: chevron.modelData < 0 ? "arrow-left" : "arrow-right"
                width: 14
                height: 14
                color: "white"
            }
            MouseArea {
                id: chevArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: scroller.scrollTo((slide.running ? slide.to : flick.contentX) + chevron.modelData * flick.width * 0.9)
            }
        }
    }
}
