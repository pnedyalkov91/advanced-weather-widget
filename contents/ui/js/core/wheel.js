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
 * wheel.js - one shared answer to "is this a physical mouse wheel or a touchpad?".
 *
 * The widget scrolls its horizontal rows (hourly strip / cards, daily cards, the chart) with a
 * MouseArea laid over them. A physical wheel notch has to scroll such a row sideways, while a
 * vertical touchpad swipe has to go on to the page behind it. The old test was
 * "pixelDelta is zero => mouse wheel", which stopped working with Qt 6.12 on Wayland
 * (QTBUG-150280 and its follow-ups): there a physical wheel can arrive with a non-zero
 * pixelDelta, and the value is the wheel's *degrees* (15 per notch) rather than real pixels.
 *
 * Qt keeps angleDelta at 120 per notch, so such an event has angleDelta == 8 * pixelDelta
 * (60 <-> 7.5, 120 <-> 15). Touchpads report real pixel movement whose angleDelta is not that
 * 8:1 multiple. isClassicWheel() recognises both forms of wheel.
 *
 * Usage (QML):   import "../js/core/wheel.js" as Wheel      // views/, components/history/: "../../js/core/wheel.js"
 *                var classic = Wheel.isClassicWheel(wheel);
 */
.pragma library

/** True when `ev` (the `wheel` of a MouseArea's onWheel) comes from a physical mouse wheel. */
function isClassicWheel(ev) {
    var ax = ev.angleDelta.x, ay = ev.angleDelta.y;
    var px = ev.pixelDelta.x, py = ev.pixelDelta.y;
    if (ax === 0 && ay === 0)
        return false;                       // nothing to scroll by
    if (px === 0 && py === 0)
        return true;                        // the usual case: angleDelta only
    // pixelDelta is set. A touchpad gesture carries a scroll phase; a wheel does not.
    // (Not every Qt version exposes `phase`: when it is missing, the 8:1 test decides alone.)
    if (ev.phase !== undefined && ev.phase !== 0)
        return false;
    return _isWheelDegrees(ax, px) && _isWheelDegrees(ay, py);
}

// 120 angle units per notch == 15 degrees; the pixel value is that, rounded or truncated
// (60 units arrive as 7 or 8), so allow a difference of less than one pixel (8 units).
// A real touchpad whose slow, one-pixel movements happen to line up on every axis would also
// pass; the effect is only that such a nudge scrolls the row by one small step.
function _isWheelDegrees(angle, pixel) {
    return Math.abs(angle - pixel * 8) < 8;
}
