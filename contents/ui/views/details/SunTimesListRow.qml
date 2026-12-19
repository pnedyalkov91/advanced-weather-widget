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
 * SunTimesListRow.qml - List-mode sunrise / sunset row (compact)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import "../../components"

RowLayout {
    required property var view
    required property var cardItem

    anchors {
        fill: parent
        leftMargin: 10
        rightMargin: 10
    }
    visible: cardItem.modelData === "suntimes" && view.isList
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
        Layout.alignment: Qt.AlignVCenter
    }
    Item {
        Layout.fillWidth: true
    }
    // Sunrise / Sunset - mode-aware right side
    RowLayout {
        spacing: 6
        Layout.alignment: Qt.AlignVCenter

        // Sunrise icon + time
        WeatherIcon {
            visible: view.showSunrise()
            iconInfo: view.resolveIcon("suntimes-sunrise")
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentGold)
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            visible: view.showSunrise()
            text: view.weatherRoot ? view.weatherRoot.formatTimeForDisplay(view.weatherRoot.sunriseTimeText) : "--"
            color: view.accentGold
            font: view.weatherRoot ? view.weatherRoot.wf(12, true) : Qt.font({
                bold: true
            })
        }
        // Separator
        PlasmaComponents3.Label {
            visible: view.sunTimesMode === "both"
            text: "/"
            color: view.themeTextColor
            opacity: 0.30
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
        }
        // Sunset icon + time
        WeatherIcon {
            visible: view.showSunset()
            iconInfo: view.resolveIcon("suntimes-sunset")
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentOrange)
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            visible: view.showSunset()
            text: view.weatherRoot ? view.weatherRoot.formatTimeForDisplay(view.weatherRoot.sunsetTimeText) : "--"
            color: view.accentOrange
            font: view.weatherRoot ? view.weatherRoot.wf(12, true) : Qt.font({
                bold: true
            })
        }
    }
}
