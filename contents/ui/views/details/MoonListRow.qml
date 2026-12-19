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
 * MoonListRow.qml - List-mode moon row (compact)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasmoid
import "../../js/astronomy/suncalc.js" as SC
import "../../components"
import "../../store"

Item {
    id: listMoonRow
    required property var view
    required property var cardItem

    anchors.fill: parent
    visible: cardItem.modelData === "moonphase" && view.isList

    // Compute moon times directly here - moonCard.visible is
    // false in list mode so its Timer never fires.
    readonly property int _utcOffset: view.weatherRoot ? view.weatherRoot.locationUtcOffsetMins : 0
    property string _riseText: "--"
    property string _setText: "--"

    function _compute() {
        var lat = Cfg.of(Plasmoid.id).latitude;
        var lon = Cfg.of(Plasmoid.id).longitude;
        if (isNaN(lat) || isNaN(lon) || (lat === 0 && lon === 0)) {
            _riseText = "--";
            _setText = "--";
            return;
        }
        var t = SC.getMoonTimes(new Date(), lat, lon, listMoonRow._utcOffset);
        _riseText = t.rise;
        _setText = t.set;
    }

    Component.onCompleted: _compute()
    Timer {
        interval: 3600000   // refresh hourly
        running: listMoonRow.visible
        repeat: true
        onTriggered: listMoonRow._compute()
    }
    Connections {
        target: view.weatherRoot
        function onLocationUtcOffsetMinsChanged() {
            listMoonRow._compute();
        }
    }

    RowLayout {
        anchors {
            fill: parent
            leftMargin: 10
            rightMargin: 10
        }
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
                    return view.resolveIcon(view.upcomingMoonEvent(listMoonRow._riseText, listMoonRow._setText) === "moonrise" ? "moonrise" : "moonset");
                if (m === "upcoming")
                    return view.resolveMoonPhaseIcon();
                return view.resolveMoonPhaseIcon();
            }
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentViolet)
            Layout.alignment: Qt.AlignVCenter
        }

        // Label - mode-aware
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
                    var ev2 = view.upcomingMoonEvent(listMoonRow._riseText, listMoonRow._setText);
                    return (ev2 === "moonrise" ? i18n("Moonrise") : i18n("Moonset")) + ":";
                }
                if (m === "upcoming")
                    return view.labelFor("moonphase") + ":";
                return view.labelFor("moonphase") + ":";
            }
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }

        // ── Right side: mode-aware content ──────
        RowLayout {
            spacing: 8
            Layout.alignment: Qt.AlignVCenter

            // Phase icon + name (hidden in "times" mode)
            WeatherIcon {
                visible: view.showMoonPhase()
                iconInfo: view.resolveMoonPhaseIcon()
                iconSize: view.iconSize
                iconColor: view.iconColorFor(view.accentViolet)
                Layout.alignment: Qt.AlignVCenter
            }
            PlasmaComponents3.Label {
                visible: view.showMoonPhase()
                text: view.weatherRoot ? view.weatherRoot.moonPhaseLabel() : "--"
                color: view.accentViolet
                font: view.weatherRoot ? view.weatherRoot.wf(12, true) : Qt.font({
                    bold: true
                })
            }

            // Moonrise icon + time
            RowLayout {
                visible: view.showMoonrise(listMoonRow._riseText, listMoonRow._setText)
                spacing: 3
                Layout.alignment: Qt.AlignVCenter
                WeatherIcon {
                    iconInfo: view.resolveIcon("moonrise")
                    iconSize: view.iconSize
                    iconColor: view.iconColorFor(view.accentViolet)
                    Layout.alignment: Qt.AlignVCenter
                }
                PlasmaComponents3.Label {
                    text: view.weatherRoot ? view.weatherRoot.formatTimeForDisplay(listMoonRow._riseText) : "--"
                    color: view.accentViolet
                    font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
                }
            }
            // Separator
            PlasmaComponents3.Label {
                visible: view.showMoonrise(listMoonRow._riseText, listMoonRow._setText) && view.showMoonset(listMoonRow._riseText, listMoonRow._setText)
                text: "/"
                color: view.themeTextColor
                opacity: 0.30
                font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
                Layout.alignment: Qt.AlignVCenter
            }

            // Moonset icon + time
            RowLayout {
                visible: view.showMoonset(listMoonRow._riseText, listMoonRow._setText)
                spacing: 3
                Layout.alignment: Qt.AlignVCenter
                WeatherIcon {
                    iconInfo: view.resolveIcon("moonset")
                    iconSize: view.iconSize
                    iconColor: view.iconColorFor(view.accentViolet)
                    opacity: 0.75
                    Layout.alignment: Qt.AlignVCenter
                }
                PlasmaComponents3.Label {
                    text: view.weatherRoot ? view.weatherRoot.formatTimeForDisplay(listMoonRow._setText) : "--"
                    color: view.accentViolet
                    opacity: 0.75
                    font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
                }
            }
        }
    }
}
