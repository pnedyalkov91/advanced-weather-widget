/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleWheelArea.qml - turns the mouse wheel / touchpad over a horizontal Flickable into sideways scrolling
 *
 * A MouseArea laid over the Flickable that takes no buttons (clicks and drags go through), only the wheel.
 * The same rules as SimpleView's chips row: a classic wheel scrolls `step` pixels per notch (animated),
 * a touchpad follows the fingers, Shift+wheel and horizontal swipes scroll sideways; what the row cannot
 * use is left to the page behind.
 */
import QtQuick
import "../../js/core/wheel.js" as Wheel

MouseArea {
    id: area
    required property Flickable flickable
    property real step: 120

    anchors.fill: flickable
    acceptedButtons: Qt.NoButton

    NumberAnimation {
        id: anim
        target: area.flickable
        property: "contentX"
        duration: 160
        easing.type: Easing.OutCubic
    }

    onWheel: function (wheel) {
        var flick = area.flickable;
        var maxX = Math.max(0, flick.contentWidth - flick.width);
        if (maxX <= 0) {
            wheel.accepted = false;
            return;
        }
        var classic = Wheel.isClassicWheel(wheel);
        var dx = classic ? wheel.angleDelta.x : wheel.pixelDelta.x;
        var dy = classic ? wheel.angleDelta.y : wheel.pixelDelta.y;
        var sideways = (wheel.modifiers & Qt.ShiftModifier) || (Math.abs(dx) > 0 && Math.abs(dx) >= Math.abs(dy));
        if (!sideways && !classic) {
            wheel.accepted = false;
            return;
        }
        var delta = Math.abs(dx) >= Math.abs(dy) ? dx : dy;
        if (delta === 0) {
            wheel.accepted = false;
            return;
        }
        if (classic) {
            var base = anim.running ? anim.to : flick.contentX;
            anim.stop();
            anim.to = Math.max(0, Math.min(maxX, base - (delta / 120) * area.step));
            anim.restart();
        } else {
            anim.stop();
            flick.contentX = Math.max(0, Math.min(maxX, flick.contentX - delta));
        }
        wheel.accepted = true;
    }
}
