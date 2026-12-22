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
 * AnimatedLayoutHost.qml - switches between layouts with a slide + fade, without building both
 *
 * The children of the host are the "page". When `targetKey` changes the host
 *   1. takes a picture of the page as it is (one frame),
 *   2. lets the owner switch layouts: `shownKey` now follows `targetKey`, and the owner builds
 *      the new layout from `shownKey` (so the new layout is created only once, never next
 *      to the old one),
 *   3. slides the picture out and fades it away while the new page slides in from the other
 *      side, fading and settling from a slight shrink - the direction follows the order of the
 *      tabs (`order`), so going to the tab on the right moves the page to the left.
 * Heavy pages (graphs) therefore cost nothing extra: the outgoing page is only a texture.
 *
 *   targetKey      what the user chose (bind it to the setting)
 *   shownKey       what the page should show right now: it lags targetKey by the frame it takes
 *                  to grab the picture. Build the layouts from this, not from targetKey.
 *   transitioning  true from the moment the picture is requested until the new page has settled;
 *                  owners use it to animate the height of what they lay out around the host
 *   contentHeight  when >= 0 the host takes this height (the height of the page) and glides to it
 *                  while a transition runs; leave it at -1 to size the host yourself (anchors)
 *   contentReady   bind it to "the page that is shown has been built" when building takes a moment
 *                  (an asynchronous Loader, charts). The picture of the old page stays up and the
 *                  motion waits for it (at most `maxWait` ms), so the new page never fades in empty.
 *
 * With `animate` off, or when the host cannot be seen (collapsed, hidden tab) the layouts
 * simply switch.
 */
import QtQuick

Item {
    id: host

    property string targetKey: ""
    property var order: []
    property bool animate: true
    // Length of the whole motion in ms (the system's animation speed is applied by the owner)
    property int duration: 360
    // How far the pages travel sideways
    property real slideDistance: Math.min(56, width * 0.12)
    property real contentHeight: -1
    property bool contentReady: true
    property int maxWait: 900
    // The pages that arrive WITHOUT a picture of the old page: the old page is gone at once and the new one
    // is the live page, which comes in (its text is sharp all along, nothing is copied). A page that is
    // built asynchronously (charts) needs the picture to keep something on screen while it is built: list
    // its keys here. By default every page goes through a picture (as before).
    property var liveKeys: []
    // The live pages whose items come in one after the other themselves (CardEntrance): the page then only
    // fades in a little, it does not slide
    property var itemKeys: []

    readonly property string shownKey: _shown
    readonly property bool transitioning: _grabbing || _animating
    // The page: put the layouts in here
    default property alias content: core.data

    // Emitted when the layout is switched (shownKey has just changed)
    signal switched(string fromKey, string toKey)

    property string _shown: targetKey
    property bool _grabbing: false
    property bool _animating: false
    // the motion that runs now has no picture of an old page
    property bool _live: false
    property bool _liveItems: false
    // the new page is not built yet: the motion waits for contentReady
    property bool _waiting: false
    // The size the page had when its picture was taken (the page itself is resized to the
    // new layout right after, the picture must keep its own proportions)
    property real _grabW: 0
    property real _grabH: 0

    clip: true

    onTargetKeyChanged: _begin()

    function _directionOf(from, to) {
        var a = order.indexOf(from), b = order.indexOf(to);
        if (a < 0 || b < 0 || a === b)
            return 1;
        return b > a ? 1 : -1;
    }

    // Put everything back in its place and drop the picture
    function _finishNow() {
        motion.stop();
        _waiting = false;
        waitTimer.stop();
        _animating = false;
        snapshot.visible = false;
        snapshot.source = "";
        page.x = 0;
        page.opacity = 1;
        page.scale = 1;
    }

    function _canAnimate() {
        return animate && duration > 0 && visible && width > 0 && core.height > 0 && height > 0 && Window.window !== null;
    }

    function _begin() {
        if (_grabbing)
            return; // the grab that is under way reads the latest targetKey when it is done
        if (targetKey === _shown)
            return;
        if (!_canAnimate()) {
            _finishNow();
            _swap(false, 1);
            return;
        }
        _finishNow();
        if (liveKeys.indexOf(targetKey) >= 0) {
            _swap(true, _directionOf(_shown, targetKey), true);
            return;
        }
        _grabbing = true;
        _grabW = core.width;
        _grabH = core.height;
        var started = core.grabToImage(function (result) {
                host._grabbing = false;
                if (host.targetKey === host._shown)
                    return; // the user went back to where they were
                snapshot.source = result.url;
                host._swap(true, host._directionOf(host._shown, host.targetKey));
            });
        if (!started) {
            _grabbing = false;
            _swap(false, 1);
        }
    }

    /**
     * Runs `change` (a function that changes what the page shows: another day, say) with the same motion as
     * a change of `targetKey`: the picture of the page as it is now slides out, the changed page slides in.
     * `dir` is 1 when the new page comes from the right (the next one), -1 from the left.
     * Without motion (animations off, host hidden, another change under way) `change` just runs.
     */
    function transitionWith(dir, change) {
        if (_grabbing || _animating || !_canAnimate()) {
            _finishNow();
            change();
            return;
        }
        _grabbing = true;
        _live = false;
        _liveItems = false;
        _grabW = core.width;
        _grabH = core.height;
        var started = core.grabToImage(function (result) {
                host._grabbing = false;
                snapshot.source = result.url;
                host._animating = true;
                snapshot.x = 0;
                snapshot.opacity = 1;
                snapshot.visible = true;
                page.x = dir * host.slideDistance;
                page.opacity = 0;
                page.scale = 0.985;
                outSlide.to = -dir * host.slideDistance * 0.6;
                change();
                Qt.callLater(host._checkReady);
            });
        if (!started) {
            _grabbing = false;
            change();
        }
    }

    function _swap(withMotion, dir, live) {
        var from = _shown;
        var to = targetKey;
        _live = withMotion && live === true;
        _liveItems = _live && itemKeys.indexOf(to) >= 0;
        if (withMotion) {
            // set the start of the motion first, so the new page never shows at rest for a frame
            _animating = true;
            snapshot.x = 0;
            snapshot.opacity = 1;
            snapshot.visible = !_live;
            page.x = _liveItems ? 0 : dir * slideDistance;
            page.opacity = 0;
            page.scale = _liveItems ? 1 : 0.985;
            outSlide.to = -dir * slideDistance * 0.6;
        }
        _shown = to;
        switched(from, to);
        // (one event-loop turn later, when whatever builds the new page has started: a Loader
        // that has just been given another component only then reports that it is loading)
        if (withMotion)
            Qt.callLater(_checkReady);
        // A second change that came in while the picture was taken
        if (targetKey !== _shown)
            Qt.callLater(_begin);
    }

    function _checkReady() {
        if (!_animating)
            return;
        if (contentReady) {
            _startMotion();
        } else {
            _waiting = true;
            waitTimer.restart();
        }
    }
    function _startMotion() {
        _waiting = false;
        waitTimer.stop();
        motion.restart();
    }
    onContentReadyChanged: if (_waiting && contentReady)
        _startMotion()
    Timer {
        id: waitTimer
        interval: host.maxWait
        onTriggered: if (host._waiting)
            host._startMotion()
    }

    // ── the page ────────────────────────────────────────────────────────
    Item {
        id: page
        width: host.width
        height: host.height
        transformOrigin: Item.Top

        // What is grabbed: no motion of its own, so the picture is always the page at rest
        Item {
            id: core
            width: parent.width
            height: host.contentHeight >= 0 ? host.contentHeight : parent.height
        }
    }

    // ── the picture of the page that is leaving ─────────────────────────
    Image {
        id: snapshot
        visible: false
        cache: false
        asynchronous: false
        smooth: true
        fillMode: Image.Stretch
        width: host._grabW
        height: host._grabH
        y: 0
    }

    // ── motion ──────────────────────────────────────────────────────────
    ParallelAnimation {
        id: motion
        onFinished: {
            host._animating = false;
            snapshot.visible = false;
            snapshot.source = "";
        }

        // out: gone quickly, a little further than it came
        NumberAnimation {
            id: outSlide
            target: snapshot
            property: "x"
            duration: host.duration * 0.6
            easing.type: Easing.InCubic
        }
        NumberAnimation {
            target: snapshot
            property: "opacity"
            to: 0
            duration: host.duration * 0.5
            easing.type: Easing.InQuad
        }

        // in: starts when the old page is half gone, and settles softly
        SequentialAnimation {
            PauseAnimation {
                duration: host._live ? 0 : host.duration * 0.14
            }
            ParallelAnimation {
                NumberAnimation {
                    target: page
                    property: "x"
                    to: 0
                    duration: host.duration * 0.86
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: page
                    property: "opacity"
                    to: 1
                    duration: host._liveItems ? host.duration * 0.3 : host.duration * 0.7
                    easing.type: Easing.OutQuad
                }
                NumberAnimation {
                    target: page
                    property: "scale"
                    to: 1
                    duration: host.duration * 0.86
                    easing.type: Easing.OutCubic
                }
            }
        }
    }

    // ── height ──────────────────────────────────────────────────────────
    Binding {
        target: host
        property: "height"
        value: host.contentHeight
        when: host.contentHeight >= 0
    }
    Behavior on height {
        enabled: host.animate && host.contentHeight >= 0 && host.transitioning
        NumberAnimation {
            duration: host.duration * 0.9
            easing.type: Easing.OutCubic
        }
    }
}
