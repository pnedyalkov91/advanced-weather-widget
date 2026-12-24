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
 * SunTimesCard.qml - Sunrise / sunset arc card
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/astronomy/sunpath.js" as SunPath
import "../../components"

Item {
    id: suntimesCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true
    // Arc card hidden in list mode (compact row used instead)

    // ── Collapse / expand header ──────────────────────────
    // Styled like a standard item row so it blends when collapsed.
    RowLayout {
        id: sunHeader
        visible: !cardItem._isArcExpanded
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        // height=0 when expanded so canvas anchors to parent.top
        height: cardItem._isArcExpanded ? 0 : view.regularCardHeight
        spacing: 8

        WeatherIcon {
            iconInfo: {
                if (!view.showIconFor("suntimes"))
                    return null;
                var m = view.sunTimesMode;
                if (m === "sunrise")
                    return view.resolveIcon("suntimes-sunrise");
                if (m === "sunset")
                    return view.resolveIcon("suntimes-sunset");
                if (m === "upcoming")
                    return view.resolveIcon(view.upcomingSunEvent() === "sunrise" ? "suntimes-sunrise" : "suntimes-sunset");
                // "both" - prefer custom sunrise icon if set
                var custom = view.getDetailsCustomIcon("suntimes-sunrise");
                if (custom.length > 0 && view.iconTheme === "kde")
                    return {
                        type: "kde",
                        source: custom,
                        svgFallback: "",
                        isMask: false
                    };
                return view.resolveIcon("suntimes");
            }
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("suntimes"))
            Layout.alignment: Qt.AlignVCenter
        }
        // Dim label - matches standard row style
        PlasmaComponents3.Label {
            text: {
                var m = view.sunTimesMode;
                if (m === "sunrise")
                    return i18n("Sunrise") + ":";
                if (m === "sunset")
                    return i18n("Sunset") + ":";
                if (m === "upcoming")
                    return (view.upcomingSunEvent() === "sunrise" ? i18n("Sunrise") : i18n("Sunset")) + ":";
                return view.labelFor("suntimes") + ":";
            }
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            elide: Text.ElideRight
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }
        // Bold value - sunrise / sunset times
        PlasmaComponents3.Label {
            text: {
                if (!view.weatherRoot)
                    return "--";
                var m = view.sunTimesMode, r = view.weatherRoot;
                if (m === "sunrise")
                    return r.formatTimeForDisplay(r.sunriseTimeText);
                if (m === "sunset")
                    return r.formatTimeForDisplay(r.sunsetTimeText);
                if (m === "upcoming") {
                    var nowM = (new Date()).getHours() * 60 + (new Date()).getMinutes();
                    var riseM = SunPath.parseMins(r.sunriseTimeText);
                    var setM = SunPath.parseMins(r.sunsetTimeText);
                    if (riseM >= 0 && nowM < riseM)
                        return r.formatTimeForDisplay(r.sunriseTimeText);
                    if (setM >= 0 && nowM < setM)
                        return r.formatTimeForDisplay(r.sunsetTimeText);
                    return r.formatTimeForDisplay(r.sunriseTimeText);
                }
                return r.formatTimeForDisplay(r.sunriseTimeText) + " / " + r.formatTimeForDisplay(r.sunsetTimeText);
            }
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(13, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
        }
        // Chevron
        Kirigami.Icon {
            source: cardItem._isArcExpanded ? "arrow-up" : "arrow-down"
            implicitWidth: 14
            implicitHeight: 14
            opacity: 0.45
            Layout.alignment: Qt.AlignVCenter
        }
    }
    // MouseArea must be a sibling of the RowLayout, not a child.
    // Inside a RowLayout, anchors.fill is ignored so the area gets 0 size.
    MouseArea {
        anchors.top: sunHeader.top
        anchors.left: sunHeader.left
        anchors.right: sunHeader.right
        height: sunHeader.height
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            view._sunExpanded = !cardItem._isArcExpanded;
        }
    }

    // ── Collapse button (expanded state only) ─────────
    Item {
        visible: cardItem._isArcExpanded
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.topMargin: 6
        anchors.rightMargin: 8
        width: 24
        height: 24
        Kirigami.Icon {
            anchors.fill: parent
            source: "arrow-up"
            opacity: 0.50
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: view._sunExpanded = false
        }
    }

    // ── Day / night flag ──────────────────────────────────
    // Use weatherRoot.isNightTime() which reads the API's own
    // is_day field (0=night, 1=day).  This is correct for ANY
    // location regardless of the machine's local timezone.
    // All previous attempts computed this from sunrise/sunset vs
    // new Date().getHours() - which is always machine-local time,
    // not location-local time - and therefore always failed for
    // users checking a location in a different timezone.
    //
    // Must be a plain property recomputed from _updateProg(), NOT
    // a QML binding (see the header comment above this Loader) -
    // isNightTime() calls new Date() internally, which is not a
    // QML dependency, so a binding here only re-evaluates when
    // sunriseTimeText/sunsetTimeText actually change VALUE (i.e.
    // once a day). Confirmed via [SunArc-debug] logging 2026-09-11:
    // it flipped true at 00:05 local (correct for night) and then
    // silently stayed true straight through the 06:06 sunrise and
    // for 2.5+ hours into broad daylight, freezing the arc dot at
    // moonProgress()'s clamped endpoint (mProg=1) since drawSunArc
    // kept using the moon path while _prog kept climbing normally.
    property bool _isNight: false

    // ── Arc position (_prog) ───────────────────────────────
    // Uses UTC + location UTC-offset (from API) for reliable
    // local-time computation in Qt's V4 engine.
    // toLocaleTimeString/Intl with timeZone is NOT supported.
    readonly property int _utcOffset: view.weatherRoot ? view.weatherRoot.locationUtcOffsetMins : 0
    property real _prog: 0.5

    // _now is updated every minute and on every weather refresh.
    // The two centre Labels reference it so QML treats it as a
    // dependency and re-evaluates their text: bindings automatically.
    // Without this, SunPath helpers call new Date() internally which
    // is NOT a QML property - bindings would freeze on first eval.
    property int _now: 0
    function _refreshNow() {
        _now = (new Date()).getTime(); // ms timestamp - just needs to change
    }

    function _updateProg() {
        _refreshNow();
        if (view.weatherRoot) {
            _prog = SunPath.sunProgress(view.weatherRoot.sunriseTimeText, view.weatherRoot.sunsetTimeText, suntimesCard._utcOffset);
            _isNight = view.weatherRoot.isNightTime();
        } else {
            _prog = 0.5;
            _isNight = false;
        }
        sunCanvas.requestPaint();
    }

    Component.onCompleted: _updateProg()

    Timer {
        interval: 60000
        running: suntimesCard.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: suntimesCard._updateProg()
    }

    Connections {
        target: view.weatherRoot
        // weatherData changes once per provider response - covers
        // sunrise, sunset, and all other weather field updates.
        function onWeatherDataChanged() {
            suntimesCard._updateProg();
        }
        // Recompute when is_day flag changes (separate signal path).
        // _isNight is now a plain property (see above), so this must
        // go through _updateProg() too, not just requestPaint() - a
        // bare repaint would redraw with the last computed value.
        function onIsDayChanged() {
            suntimesCard._updateProg();
        }
    }

    // Glow pulse disabled: infinite animation caused 60fps
    // Canvas repaints (see perf) which compounded layout/render
    // stalls on NVIDIA EGL during location changes.
    readonly property real glowPulse: 0

    // ── Arc canvas ────────────────────────────────────────
    Canvas {
        id: sunCanvas
        // (drawn only while the card is open: not on every frame of its collapse; again, once, when it opens)
        visible: cardItem._isArcExpanded
        onVisibleChanged: if (visible)
            requestPaint()
        anchors.top: sunHeader.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: parent.height - sunHeader.height - 50
        antialiasing: true
        onWidthChanged: requestPaint()

        onPaint: {
            var ctx2d = getContext("2d");
            // _prog drives arc dot position (visual).
            // _isNight drives sun vs moon - from API is_day flag.
            SunPath.drawSunArc(ctx2d, width, height, suntimesCard._prog, view.isDark, suntimesCard.glowPulse, view.weatherRoot ? view.weatherRoot.sunriseTimeText : "--", view.weatherRoot ? view.weatherRoot.sunsetTimeText : "--", suntimesCard._utcOffset, suntimesCard._isNight);
        }
    } // Canvas

    // ── Night colour: soft pink/rose ──────────────────────
    readonly property color _nightLeft: view.isDark ? "#f0a0c0" : "#c0406a"
    readonly property color _nightRight: view.isDark ? "#c090f0" : "#8030b0"
    readonly property color _nightCentre: view.isDark ? "#d8a0e0" : "#9040c0"

    // ── Arc geometry helpers for positioning time labels ──
    readonly property real _arcR: {
        var cx = sunCanvas.width / 2;
        var hY = sunCanvas.height - 14;
        return Math.min(cx - 28, hY - 12);
    }

    // ── Bottom info row ───────────────────────────────────
    // Centre only: day/night length + remaining time
    RowLayout {
        visible: cardItem._isArcExpanded
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        anchors.bottomMargin: 4
        height: 38
        spacing: 4

        // ── Centre column ─────────────────────────────────
        Column {
            Layout.fillWidth: true
            spacing: 2
            Layout.alignment: Qt.AlignVCenter

            PlasmaComponents3.Label {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: {
                    void (suntimesCard._now); // reactive - re-evals every minute
                    if (!view.weatherRoot)
                        return "--";
                    if (suntimesCard._isNight) {
                        var nl = SunPath.nightLengthMins(view.weatherRoot.sunriseTimeText, view.weatherRoot.sunsetTimeText);
                        return i18n("Night") + ": " + view.durationText(nl);
                    }
                    var dl = SunPath.dayLengthMins(view.weatherRoot.sunriseTimeText, view.weatherRoot.sunsetTimeText);
                    return i18n("Day") + ": " + view.durationText(dl);
                }
                color: view.themeTextColor
                opacity: 0.65
                font: view.weatherRoot ? view.weatherRoot.wf(10, false) : Qt.font({})
                elide: Text.ElideRight
            }

            PlasmaComponents3.Label {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: {
                    void (suntimesCard._now); // reactive - re-evals every minute
                    if (!view.weatherRoot)
                        return "--";
                    if (suntimesCard._isNight) {
                        var until = SunPath.minsUntilSunrise(view.weatherRoot.sunriseTimeText, view.weatherRoot.sunsetTimeText, suntimesCard._utcOffset);
                        var mp = SunPath.moonProgress(view.weatherRoot.sunriseTimeText, view.weatherRoot.sunsetTimeText, suntimesCard._utcOffset);
                        var phase = SunPath.nightPhaseLabel(mp, until);
                        if (phase === "approaching")
                            return i18n("Dawn approaching - ") + view.durationText(until);
                        if (phase === "evening")
                            return i18n("Evening - ") + view.durationText(until) + i18n(" until dawn");
                        if (phase === "midnight")
                            return i18n("Around midnight - ") + view.durationText(until) + i18n(" until dawn");
                        return view.durationText(until) + " " + i18n("until dawn");
                    }
                    var rem = SunPath.remainingMins(view.weatherRoot.sunriseTimeText, view.weatherRoot.sunsetTimeText, suntimesCard._utcOffset);
                    return rem > 0 ? view.durationText(rem) + " " + i18n("left") : i18n("Daylight over");
                }
                color: suntimesCard._isNight ? suntimesCard._nightCentre : view.accentOrange
                font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                    bold: true
                })
                elide: Text.ElideRight
            }
        }
    } // RowLayout (info row)

    // ── Time labels positioned under arc horizon dots ──
    PlasmaComponents3.Label {
        visible: cardItem._isArcExpanded
        x: sunCanvas.width / 2 - suntimesCard._arcR - implicitWidth / 2
        y: sunCanvas.y + sunCanvas.height - 14 + 8
        text: {
            if (!view.weatherRoot)
                return "--";
            var t = view.weatherRoot.sunriseTimeText;
            return view.weatherRoot.formatTimeForDisplay(t);
        }
        color: suntimesCard._isNight ? suntimesCard._nightLeft : view.accentGold
        font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
            bold: true
        })
    }
    PlasmaComponents3.Label {
        visible: cardItem._isArcExpanded
        x: sunCanvas.width / 2 + suntimesCard._arcR - implicitWidth / 2
        y: sunCanvas.y + sunCanvas.height - 14 + 8
        text: {
            if (!view.weatherRoot)
                return "--";
            var t = view.weatherRoot.sunsetTimeText;
            return view.weatherRoot.formatTimeForDisplay(t);
        }
        color: suntimesCard._isNight ? suntimesCard._nightRight : view.accentOrange
        font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
            bold: true
        })
    }
}
