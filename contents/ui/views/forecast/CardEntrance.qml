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
 * CardEntrance.qml - the entrance of one card / column: it slides in from the side, grows from a slight
 * shrink and fades in, one card after the other (the same curve and proportions as KlimeWeather's cards).
 * It is the live card that moves (no picture of it is taken), so its text is sharp all along.
 *
 * Put one in the delegate and bind the delegate to its values:
 *
 *     opacity: stage.progress
 *     transform: [Translate { x: stage.dx }, Scale { xScale: stage.s; yScale: stage.s; origin.x: width / 2; origin.y: height / 2 }]
 *     CardEntrance { id: stage; index: index; ... }
 *     Component.onCompleted: stage.start(takesPart, animate)
 *
 *   index      the place of the card in the row: the delay is `stagger` per place (at most 10 places)
 *   duration   of the motion of one card
 *   stagger    the delay between two cards
 *   progress   0 (not there) ... 1 (at rest)
 */
import QtQuick

Item {
    id: stage

    property int index: 0
    property int duration: 330
    property int stagger: 45
    property real shift: 60
    property real shrink: 0.75
    property real progress: 1

    readonly property real dx: (1 - progress) * shift
    readonly property real s: shrink + (1 - shrink) * progress

    /** Play the entrance (`takesPart` false: the card is off screen, it is simply at rest) */
    function start(takesPart, animate) {
        anim.stop();
        if (!takesPart || !animate || duration <= 0) {
            progress = 1;
            return;
        }
        progress = 0;
        anim.restart();
    }

    /** Put the card at the start of its entrance, to be started a moment later */
    function hold(takesPart, animate) {
        anim.stop();
        progress = takesPart && animate && duration > 0 ? 0 : 1;
    }

    SequentialAnimation {
        id: anim
        PauseAnimation {
            duration: Math.min(stage.index, 10) * stage.stagger
        }
        NumberAnimation {
            target: stage
            property: "progress"
            to: 1
            duration: stage.duration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.2, 0.7, 0.25, 1, 1, 1]
        }
    }
}
