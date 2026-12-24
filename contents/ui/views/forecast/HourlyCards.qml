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
 * HourlyCards.qml - Hourly cards of one expanded day: scrollable row of per-hour cards
 *
 * Was an inline block of ForecastView.qml; moved here unchanged except for the scope it used to inherit:
 *   fview      the ForecastView (was `forecastRoot`)
 *   dayItem   the day delegate this item sits in (dataIndex, _dayHourlyData, ... were bare names)
 *   fview.wiFontLoader  the weather-icon font loader (was `wiFont`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import "../../js/core/weather.js" as W
import "../../js/core/debug.js" as Dbg
import "../../js/core/iconResolver.js" as IconResolver
import "../../components"
import "../../js/astronomy/sunpath.js" as SunPath

Item {
    required property var fview
    id: hourlyCards
    required property var dayItem

    anchors.fill: parent

    // an hour that has a rain-rate line (see the card below); if any hour of the day has one, every card keeps
    // the room for it, so that the lines of the cards stay level
    function hasRate(h) {
        return !fview._hourlyShowPrecipSum && !!h && h.precipMm !== undefined && !isNaN(h.precipMm) && h.precipMm > 0 && W.isPrecipCode(h.code);
    }
    readonly property bool dayHasRate: {
        var list = hourlyRow._hourlyWithSun;
        for (var i = 0; i < list.length; ++i)
            if (hasRate(list[i]))
                return true;
        return false;
    }
    // the cards are as tall as their content needs (never less than the usual height): DayPage sizes the panel
    readonly property real contentNeed: {
        var m = 0;
        for (var i = 0; i < cardRepeater.count; ++i) {
            var card = cardRepeater.itemAt(i);
            if (card && card.need > m)
                m = card.need;
        }
        return m;
    }
    readonly property real cardHeight: Math.max(fview._hourlyCardHeight, Math.ceil(contentNeed))

    // ── CARDS LAYOUT ───────────────────────────────────
    // (a Flickable, like the strip: it follows a drag of the mouse and the wheel alike)
    Flickable {
        id: hourlyScrollView
        anchors.fill: parent
        anchors.margins: 8
        // the room for the scroll bar under the cards (DayPage makes the panel that much taller)
        anchors.bottomMargin: 8 + fview._hourlyScrollbarSpace
        clip: true
        // Today's row stays invisible until it is scrolled to the current hour
        opacity: (fview._rowIsToday(dayItem.dataIndex) && !scrollTimer._placed) ? 0 : 1
        Behavior on opacity {
            NumberAnimation {
                duration: 120
            }
        }
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: hourlyRow.implicitWidth
        contentHeight: height
        PlasmaComponents3.ScrollBar.horizontal: PlasmaComponents3.ScrollBar {
            parent: hourlyScrollView.parent
            anchors.top: hourlyScrollView.bottom
            anchors.left: hourlyScrollView.left
            anchors.right: hourlyScrollView.right
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }

        NumberAnimation {
            id: hourlyWheelAnimation
            target: hourlyScrollView
            property: "contentX"
            duration: 140
            easing.type: Easing.OutCubic
        }

        // Auto-scroll to the current hour for today's row.
        // The position is computed on the cards that are really displayed
        // (hourlyRow._hourlyWithSun): past hours are dropped or greyed and the
        // sunrise/sunset cards are inserted, so an index into the raw hourly
        // list does not match what is on screen. Until the row is placed it
        // stays invisible (see the opacity above), so it never visibly jumps.
        Timer {
            id: scrollTimer
            interval: 30
            running: true
            property int _tries: 0
            property bool _placed: false
            // The layout (width, bar) or the data is not ready yet: try again shortly,
            // but never keep the row hidden for long.
            function _retry() {
                if (_tries >= 8)
                    _placed = true;
                if (_tries < 20) {
                    _tries++;
                    restart();
                } else {
                    _tries = 0;
                }
            }
            onTriggered: {
                if (!fview._rowIsToday(dayItem.dataIndex)) {
                    scrollTimer._placed = true;
                    return;
                }
                var items = hourlyRow._hourlyWithSun;
                if (!dayItem._dayHourlyData.length || !items || !items.length) {
                    scrollTimer._retry();
                    return;
                }
                var currentTotalMins = fview._nowMins();
                var closestIdx = -1;
                var minDiff = 86400;
                for (var i = 0; i < items.length; i++) {
                    var it = items[i];
                    if (it.isSunrise === true || it.isSunset === true || it.isNextDay === true || !it.hour)
                        continue;
                    var parts = String(it.hour).split(":");
                    if (parts.length < 2)
                        continue;
                    var hm = parseInt(parts[0], 10) * 60 + parseInt(parts[1], 10);
                    var diff = Math.abs(hm - currentTotalMins);
                    if (diff < minDiff) {
                        minDiff = diff;
                        closestIdx = i;
                    }
                }
                if (closestIdx < 0)
                    closestIdx = 0;
                var hourlyWidth = hourlyRow._stretchedCardWidth;
                var sunWidth = hourlyRow._sunCardWidth;
                var spacing = hourlyRow.spacing;
                var scrollPos = 0;
                for (var j = 0; j < closestIdx; j++)
                    scrollPos += ((items[j].isSunrise === true || items[j].isSunset === true) ? sunWidth : hourlyWidth) + spacing;
                var contentW = hourlyScrollView.contentWidth;
                var viewW = hourlyScrollView.width;
                if (contentW <= 0 || viewW <= 0) {
                    scrollTimer._retry();
                    return;
                }
                scrollTimer._tries = 0;
                if (contentW > viewW)
                    hourlyScrollView.contentX = Math.min(scrollPos, contentW - viewW);
                scrollTimer._placed = true;
            }
        }
        Connections {
            target: fview.weatherRoot
            function onHourlyDataChanged() {
                if (!fview._rowIsToday(dayItem.dataIndex) || !dayItem._dayHourlyData.length)
                    return;
                scrollTimer._tries = 0;
                scrollTimer.restart();
            }
        }
        // Place the row again once the layout settles, the popup is resized,
        // or the Forecast tab becomes visible again.
        Connections {
            target: hourlyRow
            function onImplicitWidthChanged() {
                if (fview._rowIsToday(dayItem.dataIndex)) {
                    scrollTimer._tries = 0;
                    scrollTimer.restart();
                }
            }
        }
        Connections {
            target: hourlyScrollView
            function onWidthChanged() {
                if (fview._rowIsToday(dayItem.dataIndex)) {
                    scrollTimer._tries = 0;
                    scrollTimer.restart();
                }
            }
        }
        Connections {
            target: fview
            function onVisibleChanged() {
                if (fview.visible && fview._rowIsToday(dayItem.dataIndex)) {
                    scrollTimer._tries = 0;
                    scrollTimer.restart();
                }
            }
        }

        Row {
            id: hourlyRow
            spacing: 6
            height: parent.height

            // Build combined model: hourly entries + sunrise/sunset marker cards
            // inserted between the hour that precedes each event.
            property var _hourlyWithSun: {
                if (!dayItem._dayHourlyData || !dayItem._dayHourlyData.length)
                    return [];
                // For today (index 0), hours before "now" (minus a 1 hour buffer so
                // the current hour stays visible) are either dropped, or - when
                // forecastShowPastHours is enabled - kept at their normal position and
                // flagged isPast so the delegate can grey them out instead.
                // The appended closing entry (isNextDay - the following day's 00:00,
                // see the provider fetchers) reads as minutes=0 same as a just-past
                // midnight hour, so it's exempted here - otherwise it would always
                // look "in the past" and get filtered/greyed out of "today".
                var nowMins = -1;
                if (fview._rowIsToday(dayItem.dataIndex)) {
                    nowMins = fview._nowMins() - 60;
                }
                var source;
                if (fview.showPastHoursGreyed) {
                    source = nowMins >= 0 ? dayItem._dayHourlyData.map(function (h) {
                        var m = SunPath.parseMins(h.hour);
                        var isPast = h.isNextDay !== true && m >= 0 && m < nowMins;
                        return isPast ? Object.assign({}, h, {
                            isPast: true
                        }) : h;
                    }) : dayItem._dayHourlyData;
                } else {
                    source = nowMins >= 0 ? dayItem._dayHourlyData.filter(function (h) {
                        var m = SunPath.parseMins(h.hour);
                        return h.isNextDay === true || m < 0 || m >= nowMins;
                    }) : dayItem._dayHourlyData;
                }
                if (!fview.showSunEvents)
                    return source;
                var rise = SunPath.parseMins(dayItem._daySunriseText);
                var set_ = SunPath.parseMins(dayItem._daySunsetText);
                var riseInserted = rise < 0 || (nowMins >= 0 && rise < nowMins);
                var setInserted = set_ < 0 || (nowMins >= 0 && set_ < nowMins);
                var result = [];
                source.forEach(function (h) {
                    var hm = SunPath.parseMins(h.hour);
                    if (!riseInserted && hm >= 0 && hm > rise) {
                        result.push({
                            isSunrise: true,
                            isSunset: false,
                            time: dayItem._daySunriseText
                        });
                        riseInserted = true;
                    }
                    if (!setInserted && hm >= 0 && hm > set_) {
                        result.push({
                            isSunset: true,
                            isSunrise: false,
                            time: dayItem._daySunsetText
                        });
                        setInserted = true;
                    }
                    result.push(h);
                });
                return result;
            }

            readonly property int _sunCardWidth: 70
            readonly property int _sunCount: {
                var c = 0;
                for (var i = 0; i < _hourlyWithSun.length; i++) {
                    if (_hourlyWithSun[i].isSunrise || _hourlyWithSun[i].isSunset)
                        c++;
                }
                return c;
            }
            readonly property int _regularCount: _hourlyWithSun.length - _sunCount
            // Fill the available width evenly across the regular hourly
            // cards when there are few enough hours that the fixed base
            // card width would leave blank space on the right; fall back
            // to that fixed minimum (and horizontal scrolling) once more
            // cards are needed than fit at it.
            readonly property int _stretchedCardWidth: {
                if (_regularCount <= 0 || hourlyScrollView.width <= 0)
                    return fview._hourlyCardWidth;
                var totalSpacing = spacing * Math.max(0, _hourlyWithSun.length - 1);
                var avail = hourlyScrollView.width - totalSpacing - (_sunCount * _sunCardWidth);
                var fitW = Math.floor(avail / _regularCount);
                return Math.max(fview._hourlyCardWidth, fitW);
            }

            // The cards far outside the view are built later: first only the ones in view (and a screen of them
            // on each side) are, so the layout comes up with a handful of cards instead of all of them; the rest
            // follow, a few at a time, once the layout is up (and what has been built stays).
            property bool warm: false
            Timer {
                interval: 700
                running: true
                onTriggered: hourlyRow.warm = true
            }
            // the cards come in one after the other (CardEntrance) once the row is in place; "entering" is
            // true for the first moments of the layout only (cards built later just appear)
            property bool entering: true
            Timer {
                interval: 1200
                running: true
                onTriggered: hourlyRow.entering = false
            }
            readonly property bool placed: scrollTimer._placed

            Repeater {
                id: cardRepeater
                model: parent._hourlyWithSun

                delegate: Rectangle {
                    id: hourCard
                    required property var modelData
                    required property int index
                    // (about where the card is: sunrise / sunset cards are slimmer, a screen of margin covers that)
                    readonly property real approxLeft: index * (hourlyRow._stretchedCardWidth + hourlyRow.spacing)
                    readonly property bool near: approxLeft + width > hourlyScrollView.contentX - hourlyScrollView.width && approxLeft < hourlyScrollView.contentX + 2 * hourlyScrollView.width
                    property bool built: false
                    // the height the content of this card asks for (0 until it is built, and for the sun cards)
                    readonly property real need: cardLoader.item && cardLoader.item.need !== undefined ? cardLoader.item.need : 0
                    // Sunrise/sunset cards are slim; hourly cards are full height
                    width: (modelData.isSunrise || modelData.isSunset) ? hourlyRow._sunCardWidth : hourlyRow._stretchedCardWidth
                    height: hourlyCards.cardHeight
                    radius: 8
                    // (a card far outside the view is not drawn: zero opacity, it keeps its place in the row)
                    opacity: hourCard.near ? stage.progress * (modelData.isPast === true ? fview._pastHourOpacity : 1.0) : 0
                    transform: [
                        Translate {
                            x: stage.dx
                        },
                        Scale {
                            xScale: stage.s
                            yScale: stage.s
                            origin.x: hourCard.width / 2
                            origin.y: hourCard.height / 2
                        }
                    ]
                    CardEntrance {
                        id: stage
                        index: hourCard.index
                        // hidden until the row is placed (today's row is scrolled to the current hour first)
                        progress: hourlyRow.entering && fview.animationsEnabled ? 0 : 1
                        duration: Math.round(fview._motionMs * 0.9)
                        stagger: Math.round(fview._motionMs * 0.1)
                    }
                    function _enter() {
                        stage.start(hourlyRow.entering && hourCard.near && hourCard.approxLeft < hourlyScrollView.contentX + hourlyScrollView.width, fview.animationsEnabled);
                    }
                    Component.onCompleted: if (hourlyRow.placed)
                        _enter()
                    Connections {
                        target: hourlyRow
                        function onPlacedChanged() {
                            if (hourlyRow.placed)
                                hourCard._enter();
                        }
                    }
                    color: (modelData.isSunrise || modelData.isSunset) ? Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.04) : Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.08)
                    border.color: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.12)
                    border.width: 1

                    // Only the branch this card needs is instantiated - a dormant
                    // twin layout used to double every card's item and icon count.
                    Loader {
                        id: cardLoader
                        anchors.fill: parent
                        active: hourCard.near || hourCard.built || hourlyRow.warm
                        asynchronous: !hourCard.near
                        onLoaded: hourCard.built = true
                        sourceComponent: (modelData.isSunrise === true || modelData.isSunset === true) ? sunCardComp : hourCardComp
                    }

                    // ── Sunrise / Sunset card ─────────────────────────────
                    Component {
                        id: sunCardComp
                        Item {
                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                WeatherIcon {
                                    Layout.alignment: Qt.AlignHCenter
                                    iconInfo: IconResolver.resolve(modelData.isSunrise ? "sunrise" : "sunset", 32, fview.iconsBaseDir, fview.itemsIconTheme)
                                    iconSize: 32
                                    iconColor: fview.themeTextColor
                                }
                                PlasmaComponents3.Label {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: fview.weatherRoot ? fview.weatherRoot.formatTimeForDisplay(modelData.time) : "--"
                                    color: fview.themeTextColor
                                    font: fview.weatherRoot ? fview.weatherRoot.wf(10, true) : Qt.font({
                                        bold: true
                                    })
                                }
                            }
                        }
                    }

                    // ── Regular hourly card ───────────────────────────────
                    Component {
                        id: hourCardComp
                        Item {
                            readonly property real need: cardColumn.implicitHeight + 12
                            // a click opens the page of the hour (handlers: a drag along the cards still scrolls them)
                            Rectangle {
                                anchors.fill: parent
                                radius: 8
                                color: fview.themeTextColor
                                opacity: cardHover.hovered ? 0.08 : 0
                                Behavior on opacity {
                                    NumberAnimation {
                                        duration: 120
                                    }
                                }
                            }
                            HoverHandler {
                                id: cardHover
                                cursorShape: Qt.PointingHandCursor
                            }
                            TapHandler {
                                onTapped: fview.openHour(modelData)
                            }
                            ColumnLayout {
                                id: cardColumn
                                anchors {
                                    fill: parent
                                    margins: 6
                                }
                                spacing: 4

                                PlasmaComponents3.Label {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: {
                                        if (!modelData.hour || modelData.hour === "--")
                                            return "--";
                                        var parts = modelData.hour.split(":");
                                        if (parts.length < 2)
                                            return modelData.hour;
                                        var h = parseInt(parts[0], 10);
                                        var m = parseInt(parts[1], 10);
                                        if (isNaN(h) || isNaN(m))
                                            return modelData.hour;
                                        var d = new Date();
                                        d.setHours(h, m, 0, 0);
                                        return fview.weatherRoot ? fview.weatherRoot.formatTimeObj(d) : "--";
                                    }
                                    color: fview.themeTextColor
                                    font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                }

                                WeatherIcon {
                                    Layout.alignment: Qt.AlignHCenter
                                    iconInfo: {
                                        // Derive night flag from the hour vs sunrise/sunset
                                        var isNight = false;
                                        if (modelData.hour && modelData.hour !== "--") {
                                            var parts = modelData.hour.split(":");
                                            if (parts.length >= 2) {
                                                var hMins = parseInt(parts[0], 10) * 60 + parseInt(parts[1], 10);
                                                var rise = SunPath.parseMins(dayItem._daySunriseText);
                                                var set_ = SunPath.parseMins(dayItem._daySunsetText);
                                                if (rise >= 0 && set_ >= 0)
                                                    isNight = hMins < rise || hMins >= set_;
                                            }
                                        }
                                        return fview.resolveConditionIcon(modelData.code || 0, isNight, fview.iconSz);
                                    }
                                    iconSize: 48
                                }

                                // the condition as text (two lines at most, always room for two)
                                Text {
                                    id: hourCond
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 2 * condMetrics.height
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    text: {
                                        if (!fview.weatherRoot || modelData.code === undefined)
                                            return "";
                                        var night = false;
                                        if (modelData.hour && modelData.hour !== "--") {
                                            var hm = SunPath.parseMins(modelData.hour);
                                            var rs = SunPath.parseMins(dayItem._daySunriseText);
                                            var st = SunPath.parseMins(dayItem._daySunsetText);
                                            if (hm >= 0 && rs >= 0 && st >= 0)
                                                night = hm < rs || hm >= st;
                                        }
                                        return fview.weatherRoot.weatherCodeToText(modelData.code, night);
                                    }
                                    color: fview.themeTextColor
                                    opacity: 0.8
                                    font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    FontMetrics {
                                        id: condMetrics
                                        font: hourCond.font
                                    }
                                }

                                PlasmaComponents3.Label {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: fview.weatherRoot ? fview.weatherRoot.tempValue(modelData.tempC) : "--"
                                    color: fview.themeTextColor
                                    font: fview.weatherRoot ? fview.weatherRoot.wf(11, true) : Qt.font({
                                        bold: true
                                    })
                                }

                                RowLayout {
                                    visible: fview._hourlyShowWind
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 4
                                    PlasmaComponents3.Label {
                                        text: fview.weatherRoot && modelData.windKmh !== undefined ? fview.weatherRoot.windValue(modelData.windKmh) : "--"
                                        color: fview.themeTextColor
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    }
                                    Text {
                                        visible: fview.weatherRoot && !isNaN(modelData.windDeg)
                                        text: W.windDirectionGlyph(modelData.windDeg)
                                        font.family: fview.wiFontLoader.status === FontLoader.Ready ? fview.wiFontLoader.font.family : ""
                                        font.pixelSize: 28
                                        color: fview.themeTextColor
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                }

                                RowLayout {
                                    visible: fview._hourlyShowPressure
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    WeatherIcon {
                                        iconInfo: IconResolver.resolve("pressure", 24, fview.iconsBaseDir, fview.itemsIconTheme)
                                        iconSize: 24
                                        iconColor: fview.themeTextColor
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PlasmaComponents3.Label {
                                        text: fview.weatherRoot ? fview.weatherRoot.pressureValue(modelData.pressureHpa) : "--"
                                        color: fview.themeTextColor
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    }
                                }

                                RowLayout {
                                    visible: fview._hourlyShowKpIndex
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    WeatherIcon {
                                        iconInfo: IconResolver.resolve("spaceweather", 24, fview.iconsBaseDir, fview.itemsIconTheme)
                                        iconSize: 24
                                        iconColor: fview.themeTextColor
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PlasmaComponents3.Label {
                                        text: {
                                            if (!fview.weatherRoot)
                                                return i18n("No info");
                                            var d = fview.weatherRoot.dailyData[dayItem.dataIndex].dateStr || "";
                                            var e = fview.weatherRoot.kpForecastForHour(d, modelData.hour || "") || fview.weatherRoot.kpForecastForDate(d);
                                            if (!e || isNaN(e.kp))
                                                return i18n("No info");
                                            return "Kp " + e.kp.toFixed(1) + " (" + (e.gScale || "G0") + ")";
                                        }
                                        color: fview.themeTextColor
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    }
                                }

                                RowLayout {
                                    visible: fview._hourlyShowUvIndex
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    WeatherIcon {
                                        iconInfo: IconResolver.resolve("uvindex", 24, fview.iconsBaseDir, fview.itemsIconTheme)
                                        iconSize: 24
                                        iconColor: fview.themeTextColor
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PlasmaComponents3.Label {
                                        text: {
                                            var uv = modelData.uvIndex;
                                            if (W.isNotSupported(uv))
                                                return i18n("N/A");
                                            return (uv === undefined || isNaN(uv)) ? "--" : "UV " + uv.toFixed(1);
                                        }
                                        color: fview.themeTextColor
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    }
                                }

                                RowLayout {
                                    visible: fview._hourlyShowPrecipSum
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    WeatherIcon {
                                        iconInfo: IconResolver.resolve("precipsum", 24, fview.iconsBaseDir, fview.itemsIconTheme)
                                        iconSize: 24
                                        iconColor: fview.themeTextColor
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PlasmaComponents3.Label {
                                        text: fview.weatherRoot ? fview.weatherRoot.precipSumText(modelData.precipMm) : "--"
                                        color: fview.themeTextColor
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    }
                                }

                                RowLayout {
                                    visible: fview._hourlyShowVisibility
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    WeatherIcon {
                                        iconInfo: IconResolver.resolve("visibility", 24, fview.iconsBaseDir, fview.itemsIconTheme)
                                        iconSize: 24
                                        iconColor: fview.themeTextColor
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PlasmaComponents3.Label {
                                        text: fview.weatherRoot ? fview.weatherRoot.visibilityValue(modelData.visibilityKm) : "--"
                                        color: fview.themeTextColor
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    }
                                }

                                RowLayout {
                                    visible: fview._hourlyShowPrecipProb
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: 3
                                    WeatherIcon {
                                        iconInfo: IconResolver.resolve("umbrella", 32, fview.iconsBaseDir, fview.itemsIconTheme)
                                        iconSize: 32
                                        iconColor: fview.themeTextColor
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PlasmaComponents3.Label {
                                        text: {
                                            var ppText = W.hourlyPrecipProbText(modelData.precipProb, modelData.code);
                                            if (ppText !== null)
                                                return ppText;
                                            var h = modelData.humidity;
                                            return (!isNaN(h) && h !== undefined) ? Math.round(h) + "%" : "--";
                                        }
                                        color: fview.themeTextColor
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                    }
                                }

                                RowLayout {
                                    Layout.alignment: Qt.AlignHCenter
                                    spacing: -5
                                    // Open-Meteo can report a trace precip amount (e.g. 0.1 mm)
                                    // for an hour whose weather code and probability are dry.
                                    // Only show the rate when the code itself implies precipitation,
                                    // so it doesn't contradict a clear/sunny icon at 0% probability.
                                    // Skipped entirely when the explicit precip-sum stat below is
                                    // already on, since the two show the same amount.
                                    visible: hourlyCards.dayHasRate
                                    opacity: hourlyCards.hasRate(modelData) ? 1 : 0
                                    WeatherIcon {
                                        iconInfo: IconResolver.resolve("preciprate", 32, fview.iconsBaseDir, fview.itemsIconTheme)
                                        iconSize: 32
                                        iconColor: fview.themeTextColor
                                        opacity: 0.6
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                    PlasmaComponents3.Label {
                                        text: fview.weatherRoot ? fview.weatherRoot.precipValue(modelData.precipMm) : "--"
                                        color: fview.themeTextColor
                                        opacity: 0.6
                                        font: fview.weatherRoot ? fview.weatherRoot.wf(8, false) : Qt.font({})
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    MouseArea {
        anchors.fill: hourlyScrollView
        acceptedButtons: Qt.NoButton
        onWheel: function (wheel) {
            if (typeof Dbg.wheel === "function" && Dbg.enabled())
                Dbg.wheel("Forecast", "hourly cards", wheel, fview._hourlyWheelWantsHorizontal(wheel) ? "→ scrolls the cards sideways" : "→ passed to the page (vertical)", fview._isClassicMouseWheel(wheel));
            if (fview._hourlyWheelWantsHorizontal(wheel)) {
                var delta = wheel.angleDelta.x !== 0 ? wheel.angleDelta.x : fview._wheelDeltaX(wheel);
                var pixelDelta = wheel.angleDelta.x === 0 && wheel.pixelDelta.x !== 0;
                if (delta === 0) {
                    delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : fview._wheelDeltaY(wheel);
                    pixelDelta = wheel.angleDelta.y === 0 && wheel.pixelDelta.y !== 0;
                }
                var maxX = Math.max(0, hourlyScrollView.contentWidth - hourlyScrollView.width);
                var base = hourlyWheelAnimation.running ? hourlyWheelAnimation.to : hourlyScrollView.contentX;
                hourlyWheelAnimation.to = Math.max(0, Math.min(maxX, pixelDelta ? base - delta : base - (delta / 120) * (hourlyRow._stretchedCardWidth + hourlyRow.spacing) * 2));
                hourlyWheelAnimation.restart();
                wheel.accepted = true;
            } else {
                wheel.accepted = fview._scrollParentVertically(wheel);
            }
        }
    }
}
