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
 * MoonCard.qml - Moon-phase arc card
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "../../js/astronomy/moonphase.js" as Moon
import "../../js/astronomy/moonpath.js" as MoonPath
import "../../js/astronomy/suncalc.js" as SC
import "../../components"
import "../../store"

Item {
    id: moonCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true
    // Arc card hidden in list mode (compact row used instead)

    // ── Collapse / expand header ──────────────────────────
    RowLayout {
        id: moonHeader
        visible: !cardItem._isArcExpanded
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        height: cardItem._isArcExpanded ? 0 : view.regularCardHeight
        spacing: 8

        WeatherIcon {
            iconInfo: {
                if (!view.showIconFor("moonphase"))
                    return null;
                var m = view.moonMode;
                if (m === "moonrise")
                    return view.resolveIcon("moonrise");
                if (m === "moonset")
                    return view.resolveIcon("moonset");
                if (m === "times")
                    return view.resolveIcon("moonrise");
                if (m === "upcoming-times")
                    return view.resolveIcon(view.upcomingMoonEvent(moonCard._moonriseText, moonCard._moonsetText) === "moonrise" ? "moonrise" : "moonset");
                if (m === "upcoming")
                    return view.resolveMoonPhaseIcon();
                return view.resolveMoonPhaseIcon();
            }
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentViolet)
            Layout.alignment: Qt.AlignVCenter
        }
        // Dim label
        PlasmaComponents3.Label {
            text: {
                var m = view.moonMode;
                if (m === "times")
                    return i18n("Moonrise/Moonset") + ":";
                if (m === "moonrise")
                    return i18n("Moonrise") + ":";
                if (m === "moonset")
                    return i18n("Moonset") + ":";
                if (m === "upcoming-times") {
                    var ev2 = view.upcomingMoonEvent(moonCard._moonriseText, moonCard._moonsetText);
                    return (ev2 === "moonrise" ? i18n("Moonrise") : i18n("Moonset")) + ":";
                }
                if (m === "upcoming")
                    return view.labelFor("moonphase") + ":";
                return view.labelFor("moonphase") + ":";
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
        PlasmaComponents3.Label {
            text: {
                if (!view.weatherRoot)
                    return "--";
                var m = view.moonMode;
                var r = view.weatherRoot;
                if (m === "full") {
                    return r.moonPhaseLabel() + "  " + r.formatTimeForDisplay(moonCard._moonriseText) + " / " + r.formatTimeForDisplay(moonCard._moonsetText);
                }
                if (m === "times") {
                    return r.formatTimeForDisplay(moonCard._moonriseText) + " / " + r.formatTimeForDisplay(moonCard._moonsetText);
                }
                if (m === "moonrise")
                    return r.formatTimeForDisplay(moonCard._moonriseText);
                if (m === "moonset")
                    return r.formatTimeForDisplay(moonCard._moonsetText);
                if (m === "upcoming") {
                    var ev = view.upcomingMoonEvent(moonCard._moonriseText, moonCard._moonsetText);
                    return r.moonPhaseLabel() + "  " + r.formatTimeForDisplay(ev === "moonrise" ? moonCard._moonriseText : moonCard._moonsetText);
                }
                if (m === "upcoming-times") {
                    var ev3 = view.upcomingMoonEvent(moonCard._moonriseText, moonCard._moonsetText);
                    return r.formatTimeForDisplay(ev3 === "moonrise" ? moonCard._moonriseText : moonCard._moonsetText);
                }
                if (m === "phase")
                    return r.moonPhaseLabel();
                return r.moonPhaseLabel();
            }
            color: view.accentViolet
            font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                bold: false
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
    MouseArea {
        anchors.top: moonHeader.top
        anchors.left: moonHeader.left
        anchors.right: moonHeader.right
        height: moonHeader.height
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            view._moonExpanded = !cardItem._isArcExpanded;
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
            onClicked: view._moonExpanded = false
        }
    }

    // ── Location UTC offset ───────────────────────────────
    readonly property int _utcOffset: view.weatherRoot ? view.weatherRoot.locationUtcOffsetMins : 0

    // ── Computed moonrise / moonset ───────────────────────
    // Calculated astronomically from lat/lon - no API needed.
    // Recomputed once on load and whenever weather data updates.
    property string _moonriseText: "--"
    property string _moonsetText: "--"

    function _computeTimes() {
        var lat = Cfg.of(Plasmoid.id).latitude;
        var lon = Cfg.of(Plasmoid.id).longitude;
        if (isNaN(lat) || isNaN(lon) || (lat === 0 && lon === 0)) {
            _moonriseText = "--";
            _moonsetText = "--";
            return;
        }
        var t = SC.getMoonTimes(new Date(), lat, lon, moonCard._utcOffset);
        _moonriseText = t.rise;
        _moonsetText = t.set;
    }

    // ── Moon arc progress ─────────────────────────────────
    property real _prog: 0.5

    function _updateProg() {
        _prog = MoonPath.moonArcProgress(moonCard._moonriseText, moonCard._moonsetText, moonCard._utcOffset);
        moonCanvas.requestPaint();
    }

    Component.onCompleted: {
        _computeTimes();
        _updateProg();
    }

    // Recompute at midnight (times change each day)
    Timer {
        interval: 60000
        running: moonCard.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            moonCard._computeTimes();
            moonCard._updateProg();
        }
    }

    // Also recompute when a new location is set
    Connections {
        target: view.weatherRoot
        function onLocationUtcOffsetMinsChanged() {
            moonCard._computeTimes();
            moonCard._updateProg();
        }
    }

    // Glow pulse disabled: infinite animation caused 60fps
    // Canvas repaints (see perf) which compounded layout/render
    // stalls on NVIDIA EGL during location changes.
    readonly property real glowPulse: 0

    // ── Arc canvas ────────────────────────────────────────
    Canvas {
        id: moonCanvas
        // (drawn only while the card is open: not on every frame of its collapse; again, once, when it opens)
        visible: cardItem._isArcExpanded
        onVisibleChanged: if (visible)
            requestPaint()
        anchors.top: moonHeader.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: parent.height - moonHeader.height - 50
        antialiasing: true
        onWidthChanged: requestPaint()

        onPaint: {
            var ctx2d = getContext("2d");
            MoonPath.drawMoonArc(ctx2d, width, height, moonCard._prog, view.isDark, moonCard.glowPulse, Moon.moonAgeFromPhase(SC.getMoonIllumination(new Date()).phase));
        }
    } // Canvas

    // ── Arc geometry helpers for positioning time labels ──
    readonly property real _arcR: {
        var cx = moonCanvas.width / 2;
        var hY = moonCanvas.height - 14;
        return Math.min(cx - 28, hY - 12);
    }

    // ── Bottom info row ───────────────────────────────────
    // Centre only: [phase glyph + name]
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

        // ── Phase glyph + name (centre) ───────────────────
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            Layout.alignment: Qt.AlignVCenter
            Item {
                Layout.fillWidth: true
            }
            WeatherIcon {
                iconInfo: view.resolveMoonPhaseIcon()
                iconSize: view.iconSize
                iconColor: view.iconColorFor(view.accentViolet)
                Layout.alignment: Qt.AlignVCenter
            }
            PlasmaComponents3.Label {
                text: view.weatherRoot ? view.weatherRoot.moonPhaseLabel() : "--"
                color: view.accentViolet
                font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                    bold: false
                })
                elide: Text.ElideRight
                Layout.alignment: Qt.AlignVCenter
            }
            Item {
                Layout.fillWidth: true
            }
        }
    } // RowLayout (info row)

    // ── Time labels positioned under arc horizon dots ──
    PlasmaComponents3.Label {
        visible: cardItem._isArcExpanded
        x: moonCanvas.width / 2 - moonCard._arcR - implicitWidth / 2
        y: moonCanvas.y + moonCanvas.height - 14 + 8
        text: view.weatherRoot ? view.weatherRoot.formatTimeForDisplay(moonCard._moonriseText) : "--"
        color: view.accentViolet
        font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
            bold: true
        })
    }
    PlasmaComponents3.Label {
        visible: cardItem._isArcExpanded
        x: moonCanvas.width / 2 + moonCard._arcR - implicitWidth / 2
        y: moonCanvas.y + moonCanvas.height - 14 + 8
        text: view.weatherRoot ? view.weatherRoot.formatTimeForDisplay(moonCard._moonsetText) : "--"
        color: view.accentViolet
        opacity: 0.75
        font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
            bold: true
        })
    }
}
