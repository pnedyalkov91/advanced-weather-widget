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
 * HourlyStrip.qml - Hourly strip of one expanded day: a horizontally scrolling row of time / icon / trend / temperature columns
 *
 * Was an inline block of ForecastView.qml; moved here unchanged except for the scope it used to inherit:
 *   fview      the ForecastView (was `forecastRoot`)
 *   dayItem   the day delegate this item sits in (dataIndex, _dayHourlyData, ... were bare names)
 *   fview.wiFontLoader  the weather-icon font loader (was `wiFont`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/core/weather.js" as W
import "../../js/core/debug.js" as Dbg
import "../../js/core/iconResolver.js" as IconResolver
import "../../js/core/tempColors.js" as TempColorsJS
import "../../components"
import "../../js/astronomy/sunpath.js" as SunPath

Item {
    required property var fview
    required property var dayItem

    anchors.fill: parent

    // ── STRIP LAYOUT ──────────────────────────────────
    Flickable {
        id: stripScrollView
        anchors.fill: parent
        anchors.margins: 4
        clip: true
        flickableDirection: Flickable.HorizontalFlick
        contentWidth: stripContent.width
        contentHeight: stripContent.height
        boundsBehavior: Flickable.StopAtBounds
        PlasmaComponents3.ScrollBar.horizontal: PlasmaComponents3.ScrollBar {
            id: stripHBar
            policy: PlasmaComponents3.ScrollBar.AsNeeded
            // Feed the real (theme-dependent) scrollbar thickness back to the
            // strip height calc so the reserve matches Breeze's always-visible
            // inline scrollbar as well as the slim default-theme overlay.
            onImplicitHeightChanged: {
                if (implicitHeight > 0)
                    fview._stripScrollbarHeight = implicitHeight;
            }
            Component.onCompleted: {
                if (implicitHeight > 0)
                    fview._stripScrollbarHeight = implicitHeight;
            }
        }

        NumberAnimation {
            id: stripWheelAnimation
            target: stripScrollView
            property: "contentX"
            duration: 140
            easing.type: Easing.OutCubic
        }

        // With "show past weather info" on, today's strip starts at midnight:
        // open it on the current hour instead (same as the cards layout).
        // Without it the past hours are not in the strip and nothing is needed.
        Timer {
            id: stripScrollTimer
            interval: 100
            running: true
            property int _tries: 0
            onTriggered: {
                if (!fview.showPastHoursGreyed || !fview._rowIsToday(dayItem.dataIndex))
                    return;
                var items = stripScrollView._hourlyWithSun;
                if (!items || !items.length)
                    return;
                // The strip is not laid out yet (built in advance, or just shown): wait
                if (stripScrollView.width <= 0 || stripScrollView.contentWidth <= 0) {
                    if (_tries < 20) {
                        _tries++;
                        restart();
                    }
                    return;
                }
                _tries = 0;
                var nowM = fview._nowMins();
                var target = -1;
                var minDiff = 86400;
                for (var i = 0; i < items.length; i++) {
                    var it = items[i];
                    if (it.isSunrise === true || it.isSunset === true || it.isNextDay === true || !it.hour)
                        continue;
                    var p = String(it.hour).split(":");
                    if (p.length < 2)
                        continue;
                    var diff = Math.abs(parseInt(p[0], 10) * 60 + parseInt(p[1], 10) - nowM);
                    if (diff < minDiff) {
                        minDiff = diff;
                        target = i;
                    }
                }
                if (target < 0)
                    return;
                var maxX = Math.max(0, stripScrollView.contentWidth - stripScrollView.width);
                stripScrollView.contentX = Math.min(maxX, target * (stripScrollView.colW + stripScrollView.colSpacing));
            }
        }
        Connections {
            target: fview.weatherRoot
            function onHourlyDataChanged() {
                stripScrollTimer._tries = 0;
                stripScrollTimer.restart();
            }
        }
        Connections {
            target: fview
            function onVisibleChanged() {
                if (fview.visible) {
                    stripScrollTimer._tries = 0;
                    stripScrollTimer.restart();
                }
            }
        }

        // Build combined model same as cards (with sun events)
        property var _hourlyWithSun: {
            if (!dayItem._dayHourlyData || !dayItem._dayHourlyData.length)
                return [];
            // For today (index 0), hours before "now" (minus a 1 hour buffer so
            // the current hour stays visible) are either dropped, or - when
            // forecastShowPastHours is enabled - kept at their normal position and
            // flagged isPast so the delegates can grey them out instead.
            // The appended closing entry (isNextDay - the following day's 00:00, see the provider
            // fetchers) reads as minutes=0 same as a just-past midnight hour, so it's exempted here -
            // otherwise it would always look "in the past" and get filtered/greyed out of "today".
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
            // Only insert sun markers if they are still in the future (for today)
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
                        isSunrise: false,
                        isSunset: true,
                        time: dayItem._daySunsetText
                    });
                    setInserted = true;
                }
                result.push(h);
            });
            return result;
        }

        readonly property int colSpacing: 0
        readonly property int _minColW: 100
        // Visual height of the curve's own band (where the line moves
        // between min/max temp). The canvas itself is taller than this
        // (it extends down to wash color through the rows below), but
        // rows are laid out as if it were still this height, and the
        // curve's y-values stay within it, so nothing shifts position.
        readonly property int _graphNominalHeight: 56
        // Fill the available width evenly across columns when there are
        // few enough hours that the fixed minimum would leave blank space
        // on the right; fall back to that minimum (and horizontal
        // scrolling, via the Flickable above) once more columns are
        // needed than fit at it.
        readonly property int colW: {
            var n = _hourlyWithSun.length;
            if (n <= 0 || width <= 0)
                return _minColW;
            var fitW = Math.floor(width / n) - colSpacing;
            return Math.max(_minColW, fitW);
        }

        // Column of rows
        Item {
            id: stripContent
            height: fview._hourlyStripContentHeight
            width: stripScrollView._hourlyWithSun.length * (stripScrollView.colW + stripScrollView.colSpacing)

            // Temps array for trend line (only regular hourly entries)
            property var _temps: {
                var arr = [];
                var items = stripScrollView._hourlyWithSun;
                for (var i = 0; i < items.length; i++) {
                    if (!items[i].isSunrise && !items[i].isSunset)
                        arr.push({
                            col: i,
                            tempC: items[i].tempC
                        });
                }
                return arr;
            }

            // ── Column dividers (GNOME Weather-style grid) ──
            // Thin lines at each interior column boundary, behind
            // everything else since they're declared first.
            Repeater {
                model: Math.max(0, stripScrollView._hourlyWithSun.length - 1)
                delegate: Rectangle {
                    required property int index
                    x: (index + 1) * (stripScrollView.colW + stripScrollView.colSpacing) - 1
                    y: 0
                    width: 1
                    height: stripContent.height
                    color: fview.themeTextColor
                    opacity: 0.1
                }
            }

            // ── Click layer: a click on an hour opens its page ──
            // (handlers, not MouseAreas: a drag along the strip still reaches the Flickable)
            Repeater {
                model: stripScrollView._hourlyWithSun
                delegate: Item {
                    id: hit
                    required property var modelData
                    required property int index
                    readonly property bool isSun: modelData.isSunrise === true || modelData.isSunset === true
                    x: index * (stripScrollView.colW + stripScrollView.colSpacing)
                    width: stripScrollView.colW
                    height: stripContent.height
                    Rectangle {
                        anchors.fill: parent
                        color: fview.themeTextColor
                        opacity: hitHover.hovered && !hit.isSun ? 0.07 : 0
                        Behavior on opacity {
                            NumberAnimation {
                                duration: 120
                            }
                        }
                    }
                    HoverHandler {
                        id: hitHover
                        enabled: !hit.isSun
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler {
                        enabled: !hit.isSun
                        onTapped: fview.openHour(hit.modelData)
                    }
                }
            }

            // ── Row 0: time labels ──────────────────────
            Row {
                id: stripTimeRow
                x: 0
                y: 4
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: Item {
                        required property var modelData
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        PlasmaComponents3.Label {
                            anchors.centerIn: parent
                            text: {
                                if (modelData.isSunrise || modelData.isSunset)
                                    return fview.weatherRoot ? fview.weatherRoot.formatTimeForDisplay(modelData.time) : "--";
                                if (!modelData.hour || modelData.hour === "--")
                                    return "--";
                                var parts = modelData.hour.split(":");
                                if (parts.length < 2)
                                    return modelData.hour;
                                var d = new Date();
                                d.setHours(parseInt(parts[0], 10), parseInt(parts[1], 10), 0, 0);
                                return fview.weatherRoot ? fview.weatherRoot.formatTimeObj(d) : "--";
                            }
                            color: fview.themeTextColor
                            font: fview.weatherRoot ? fview.weatherRoot.wf(9, modelData.isSunrise || modelData.isSunset) : Qt.font({})
                            opacity: (modelData.isSunrise || modelData.isSunset) ? 0.9 : 0.7
                        }
                    }
                }
            }

            // ── Row 1: icons ────────────────────────────
            Row {
                id: stripIconRow
                x: 0
                y: stripTimeRow.y + stripTimeRow.height + 2
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: Item {
                        required property var modelData
                        width: stripScrollView.colW
                        height: 60
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        WeatherIcon {
                            anchors.centerIn: parent
                            iconInfo: {
                                if (modelData.isSunrise)
                                    return IconResolver.resolve("sunrise", 32, fview.iconsBaseDir, fview.itemsIconTheme);
                                if (modelData.isSunset)
                                    return IconResolver.resolve("sunset", 32, fview.iconsBaseDir, fview.itemsIconTheme);
                                var isNight = false;
                                if (modelData.hour && modelData.hour !== "--") {
                                    var p2 = modelData.hour.split(":");
                                    if (p2.length >= 2) {
                                        var hm2 = parseInt(p2[0], 10) * 60 + parseInt(p2[1], 10);
                                        var rise2 = SunPath.parseMins(dayItem._daySunriseText);
                                        var set2 = SunPath.parseMins(dayItem._daySunsetText);
                                        if (rise2 >= 0 && set2 >= 0)
                                            isNight = hm2 < rise2 || hm2 >= set2;
                                    }
                                }
                                return fview.resolveConditionIcon(modelData.code || 0, isNight, fview.iconSz);
                            }
                            iconSize: 56
                            iconColor: fview.themeTextColor
                        }
                    }
                }
            }

            // ── Row 1b: the condition as text (two lines at most) ─────
            Row {
                id: stripCondRow
                x: 0
                y: stripIconRow.y + stripIconRow.height + 2
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: Item {
                        required property var modelData
                        width: stripScrollView.colW
                        height: 28
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        Text {
                            anchors {
                                left: parent.left
                                right: parent.right
                                leftMargin: 3
                                rightMargin: 3
                                verticalCenter: parent.verticalCenter
                            }
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            visible: !(modelData.isSunrise || modelData.isSunset)
                            text: {
                                if (!fview.weatherRoot || modelData.code === undefined || modelData.isSunrise || modelData.isSunset)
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
                        }
                    }
                }
            }

            // ── Trend line canvas ────────────────────────
            // Taller than just the curve's own band: it extends all the
            // way to the bottom of the strip so the temperature color
            // washes down through the rows below (fading with depth),
            // while the curve itself still only moves within the nominal
            // band at the top. Declared before those rows, so it paints
            // behind them.
            Canvas {
                id: trendCanvas
                x: 0
                y: stripCondRow.y + stripCondRow.height + 2
                width: stripContent.width
                height: stripContent.height - y
                property var temps: stripContent._temps
                onTempsChanged: requestPaint()
                onHeightChanged: requestPaint()

                // Detect light theme by background luminance
                readonly property bool darkTheme: {
                    var bg = fview.themeBackgroundColor;
                    return (0.299 * bg.r + 0.587 * bg.g + 0.114 * bg.b) < 0.5;
                }
                onDarkThemeChanged: requestPaint()

                // Map a temperature in °C to a CSS color string
                // (scale shared with the panel temperature, see js/core/tempColors.js)
                function tempColor(t) {
                    return TempColorsJS.cssForTemperature(t, darkTheme);
                }

                onPaint: {
                    var ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    var pts = temps;
                    if (!pts || pts.length < 2)
                        return;
                    var minT = pts[0].tempC, maxT = pts[0].tempC;
                    for (var i = 1; i < pts.length; i++) {
                        if (pts[i].tempC < minT)
                            minT = pts[i].tempC;
                        if (pts[i].tempC > maxT)
                            maxT = pts[i].tempC;
                    }
                    var range = maxT - minT;
                    var pad = 6;
                    var curveH = stripScrollView._graphNominalHeight;
                    var cw = stripScrollView.colW + stripScrollView.colSpacing;
                    // Each point sits at the center of its column, same as every
                    // label row above/below it (the divider lines mark the actual
                    // column boundaries, so every column - including the first and
                    // last - reads the same way).
                    function xOf(col) {
                        return col * cw + cw / 2;
                    }
                    function yOf(t) {
                        if (range < 0.01)
                            return curveH * 0.35;
                        return pad + (1 - (t - minT) / range) * (curveH - pad * 2);
                    }

                    var xs = [], ys = [];
                    for (var p = 0; p < pts.length; p++) {
                        xs.push(xOf(pts[p].col));
                        ys.push(yOf(pts[p].tempC));
                    }

                    // Catmull-Rom → bezier smoothing (same technique GNOME Weather-
                    // style graphs use) so the curve rounds through each point
                    // instead of joining them with straight segments.
                    function smoothTo(xs2, ys2) {
                        for (var s = 0; s < xs2.length - 1; s++) {
                            var sx0 = s > 0 ? xs2[s - 1] : xs2[s], sy0 = s > 0 ? ys2[s - 1] : ys2[s];
                            var sx1 = xs2[s], sy1 = ys2[s], sx2 = xs2[s + 1], sy2 = ys2[s + 1];
                            var sx3 = s + 2 < xs2.length ? xs2[s + 2] : sx2, sy3 = s + 2 < xs2.length ? ys2[s + 2] : sy2;
                            ctx.bezierCurveTo(sx1 + (sx2 - sx0) / 6, sy1 + (sy2 - sy0) / 6, sx2 - (sx3 - sx1) / 6, sy2 - (sy3 - sy1) / 6, sx2, sy2);
                        }
                    }

                    // Horizontal color gradient sampled from the same per-temperature
                    // scale used for the value labels below, so the curve's color
                    // matches what the numbers already say.
                    var gx0 = xs[0], gx1 = xs[xs.length - 1];
                    if (gx1 <= gx0)
                        gx1 = gx0 + 1;
                    var fillGrad = ctx.createLinearGradient(gx0, 0, gx1, 0);
                    var lineGrad = ctx.createLinearGradient(gx0, 0, gx1, 0);
                    var STOPS = Math.min(pts.length, 7);
                    for (var k = 0; k < STOPS; k++) {
                        var off = STOPS === 1 ? 0 : k / (STOPS - 1);
                        var c = tempColor(pts[Math.round(off * (pts.length - 1))].tempC);
                        fillGrad.addColorStop(off, c);
                        lineGrad.addColorStop(off, c);
                    }

                    // Filled area under the curve, flat-extended to the canvas'
                    // own left/right/bottom edges (not just the first/last point)
                    // so it always reaches the full width and washes all the way
                    // down behind the rows below.
                    ctx.beginPath();
                    ctx.moveTo(0, ys[0]);
                    ctx.lineTo(xs[0], ys[0]);
                    smoothTo(xs, ys);
                    ctx.lineTo(width, ys[ys.length - 1]);
                    ctx.lineTo(width, height);
                    ctx.lineTo(0, height);
                    ctx.closePath();
                    ctx.fillStyle = fillGrad;
                    ctx.fill();

                    // Fade the fill out with depth (destination-in mask) so the
                    // color is clearest right under the curve and dissolves away
                    // well before the bottom, instead of a flat wash competing
                    // with the rows of text.
                    ctx.globalCompositeOperation = "destination-in";
                    var vFade = ctx.createLinearGradient(0, 0, 0, height);
                    vFade.addColorStop(0, "rgba(255,255,255,0.4)");
                    vFade.addColorStop(Math.min(0.95, curveH / height + 0.15), "rgba(255,255,255,0.12)");
                    vFade.addColorStop(1, "rgba(255,255,255,0)");
                    ctx.fillStyle = vFade;
                    ctx.fillRect(0, 0, width, height);
                    ctx.globalCompositeOperation = "source-over";

                    // The curve itself, flat-extended to the true left/right
                    // edges too (matching the fill), drawn on top.
                    ctx.beginPath();
                    ctx.moveTo(0, ys[0]);
                    ctx.lineTo(xs[0], ys[0]);
                    smoothTo(xs, ys);
                    ctx.lineTo(width, ys[ys.length - 1]);
                    ctx.lineWidth = 2.5;
                    ctx.lineJoin = "round";
                    ctx.lineCap = "round";
                    ctx.strokeStyle = lineGrad;
                    ctx.stroke();
                }
            }

            // ── Row 2: temperature labels ────────────────
            Row {
                id: stripTempRow
                x: 0
                y: trendCanvas.y + stripScrollView._graphNominalHeight + 2
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: Item {
                        required property var modelData
                        width: stripScrollView.colW
                        height: 32
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        PlasmaComponents3.Label {
                            anchors.centerIn: parent
                            text: (modelData.isSunrise || modelData.isSunset) ? i18n(modelData.isSunrise ? "Sunrise" : "Sunset") : (fview.weatherRoot ? fview.weatherRoot.tempValue(modelData.tempC) : "--")
                            color: fview.themeTextColor
                            font: (modelData.isSunrise || modelData.isSunset) ? (fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})) : Qt.font({
                                family: Kirigami.Theme.defaultFont.family,
                                pixelSize: 20,
                                bold: true
                            })
                            opacity: (modelData.isSunrise || modelData.isSunset) ? 0.75 : 1.0
                        }
                    }
                }
            }

            // ── Row 3: precipitation ─────────────────────
            Row {
                id: stripPrecipRow
                visible: fview._hourlyShowPrecipProb
                x: 0
                y: stripTempRow.y + stripTempRow.height + 2
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: RowLayout {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        spacing: 2
                        Item {
                            Layout.fillWidth: true
                        }
                        WeatherIcon {
                            visible: !parent._isSun
                            iconInfo: IconResolver.resolve("umbrella", 16, fview.iconsBaseDir, fview.itemsIconTheme)
                            iconSize: 16
                            iconColor: fview.themeTextColor
                            Layout.alignment: Qt.AlignVCenter
                        }
                        PlasmaComponents3.Label {
                            visible: !parent._isSun
                            text: {
                                if (parent._isSun)
                                    return "";
                                var ppText = W.hourlyPrecipProbText(modelData.precipProb, modelData.code);
                                if (ppText !== null)
                                    return ppText;
                                var h = modelData.humidity;
                                return (!isNaN(h) && h !== undefined) ? Math.round(h) + "%" : "--";
                            }
                            color: fview.themeTextColor
                            font: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            // ── Row 4: wind ───────────────────────────────
            Row {
                id: stripWindRow
                x: 0
                y: stripPrecipRow.visible ? (stripPrecipRow.y + stripPrecipRow.height + 2) : stripPrecipRow.y
                height: 34
                visible: fview._hourlyShowWind
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: Item {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        width: stripScrollView.colW
                        height: 28
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 2
                            PlasmaComponents3.Label {
                                visible: !parent.parent._isSun
                                text: fview.weatherRoot && modelData.windKmh !== undefined ? fview.weatherRoot.windValue(modelData.windKmh) : "--"
                                color: fview.themeTextColor
                                font: fview.weatherRoot ? fview.weatherRoot.wf(9, false) : Qt.font({})
                                opacity: 0.7
                            }
                            Text {
                                visible: !parent.parent._isSun && fview.weatherRoot && !isNaN(modelData.windDeg)
                                text: W.windDirectionGlyph(modelData.windDeg)
                                font.family: fview.wiFontLoader.status === FontLoader.Ready ? fview.wiFontLoader.font.family : ""
                                font.pixelSize: 30
                                color: fview.themeTextColor
                                opacity: 0.7
                            }
                        }
                    }
                }
            }

            // ── Row 5: pressure ───────────────────────────
            Row {
                id: stripPressureRow
                x: 0
                y: stripWindRow.visible ? (stripWindRow.y + stripWindRow.height + 2) : stripWindRow.y
                visible: fview._hourlyShowPressure
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: RowLayout {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        spacing: 2
                        Item {
                            Layout.fillWidth: true
                        }
                        WeatherIcon {
                            visible: !parent._isSun
                            iconInfo: IconResolver.resolve("pressure", 16, fview.iconsBaseDir, fview.itemsIconTheme)
                            iconSize: 16
                            iconColor: fview.themeTextColor
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        PlasmaComponents3.Label {
                            visible: !parent._isSun
                            text: fview.weatherRoot ? fview.weatherRoot.pressureValue(modelData.pressureHpa) : "--"
                            color: fview.themeTextColor
                            font: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            // ── Row 6: Kp/G index ─────────────────────────
            Row {
                id: stripKpRow
                x: 0
                y: stripPressureRow.visible ? (stripPressureRow.y + stripPressureRow.height + 2) : stripPressureRow.y
                visible: fview._hourlyShowKpIndex
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: RowLayout {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        spacing: 2
                        Item {
                            Layout.fillWidth: true
                        }
                        WeatherIcon {
                            visible: !parent._isSun
                            iconInfo: IconResolver.resolve("spaceweather", 16, fview.iconsBaseDir, fview.itemsIconTheme)
                            iconSize: 16
                            iconColor: fview.themeTextColor
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        PlasmaComponents3.Label {
                            visible: !parent._isSun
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
                            font: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            // ── Row 7: UV index ────────────────────────────
            Row {
                id: stripUvRow
                x: 0
                y: stripKpRow.visible ? (stripKpRow.y + stripKpRow.height + 2) : stripKpRow.y
                visible: fview._hourlyShowUvIndex
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: RowLayout {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        spacing: 2
                        Item {
                            Layout.fillWidth: true
                        }
                        WeatherIcon {
                            visible: !parent._isSun
                            iconInfo: IconResolver.resolve("uvindex", 16, fview.iconsBaseDir, fview.itemsIconTheme)
                            iconSize: 16
                            iconColor: fview.themeTextColor
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        PlasmaComponents3.Label {
                            visible: !parent._isSun
                            text: {
                                var uv = modelData.uvIndex;
                                if (W.isNotSupported(uv))
                                    return i18n("N/A");
                                return (uv === undefined || isNaN(uv)) ? "--" : "UV " + uv.toFixed(1);
                            }
                            color: fview.themeTextColor
                            font: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            // ── Row 8: precipitation sum ──────────────────
            Row {
                id: stripPrecipSumRow
                x: 0
                y: stripUvRow.visible ? (stripUvRow.y + stripUvRow.height + 2) : stripUvRow.y
                visible: fview._hourlyShowPrecipSum
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: RowLayout {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        spacing: 2
                        Item {
                            Layout.fillWidth: true
                        }
                        WeatherIcon {
                            visible: !parent._isSun
                            iconInfo: IconResolver.resolve("precipsum", 16, fview.iconsBaseDir, fview.itemsIconTheme)
                            iconSize: 16
                            iconColor: fview.themeTextColor
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        PlasmaComponents3.Label {
                            visible: !parent._isSun
                            text: fview.weatherRoot ? fview.weatherRoot.precipSumText(modelData.precipMm) : "--"
                            color: fview.themeTextColor
                            font: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            // ── Row 9: visibility ──────────────────────────
            Row {
                id: stripVisibilityRow
                x: 0
                y: stripPrecipSumRow.visible ? (stripPrecipSumRow.y + stripPrecipSumRow.height + 2) : stripPrecipSumRow.y
                visible: fview._hourlyShowVisibility
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: RowLayout {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        spacing: 2
                        Item {
                            Layout.fillWidth: true
                        }
                        WeatherIcon {
                            visible: !parent._isSun
                            iconInfo: IconResolver.resolve("visibility", 16, fview.iconsBaseDir, fview.itemsIconTheme)
                            iconSize: 16
                            iconColor: fview.themeTextColor
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        PlasmaComponents3.Label {
                            visible: !parent._isSun
                            text: fview.weatherRoot ? fview.weatherRoot.visibilityValue(modelData.visibilityKm) : "--"
                            color: fview.themeTextColor
                            font: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                }
            }

            // ── Row 10: automatic precip amount ────────────
            // Mirrors the cards layout: shown only while an hour is
            // actively precipitating (trace amounts on a dry-coded hour
            // are skipped so it doesn't contradict a sunny icon at 0%),
            // and skipped row-wide when the explicit precip-sum stat is
            // on, since the two would show the same amount.
            Row {
                id: stripPrecipRateRow
                x: 0
                y: stripVisibilityRow.visible ? (stripVisibilityRow.y + stripVisibilityRow.height + 2) : stripVisibilityRow.y
                visible: !fview._hourlyShowPrecipSum
                spacing: stripScrollView.colSpacing
                Repeater {
                    model: stripScrollView._hourlyWithSun
                    delegate: RowLayout {
                        required property var modelData
                        readonly property bool _isSun: modelData.isSunrise === true || modelData.isSunset === true
                        readonly property bool _hasRate: modelData.precipMm !== undefined && !isNaN(modelData.precipMm) && modelData.precipMm > 0 && W.isPrecipCode(modelData.code)
                        width: stripScrollView.colW
                        height: 18
                        opacity: modelData.isPast === true ? fview._pastHourOpacity : 1.0
                        spacing: 2
                        Item {
                            Layout.fillWidth: true
                        }
                        WeatherIcon {
                            visible: !parent._isSun && parent._hasRate
                            iconInfo: IconResolver.resolve("preciprate", 16, fview.iconsBaseDir, fview.itemsIconTheme)
                            iconSize: 16
                            iconColor: fview.themeTextColor
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        PlasmaComponents3.Label {
                            visible: !parent._isSun && parent._hasRate
                            text: fview.weatherRoot ? fview.weatherRoot.precipValue(modelData.precipMm) : "--"
                            color: fview.themeTextColor
                            font: fview.weatherRoot ? fview.weatherRoot.wf(10, false) : Qt.font({})
                            opacity: 0.7
                            Layout.alignment: Qt.AlignVCenter
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                    }
                }
            }
        }
    }

    MouseArea {
        anchors.fill: stripScrollView
        acceptedButtons: Qt.NoButton
        onWheel: function (wheel) {
            if (typeof Dbg.wheel === "function" && Dbg.enabled())
                Dbg.wheel("Forecast", "hourly strip", wheel, fview._hourlyWheelWantsHorizontal(wheel) ? "→ scrolls the strip sideways" : "→ passed to the page (vertical)", fview._isClassicMouseWheel(wheel));
            if (fview._hourlyWheelWantsHorizontal(wheel)) {
                var delta = wheel.angleDelta.x !== 0 ? wheel.angleDelta.x : fview._wheelDeltaX(wheel);
                var pixelDelta = wheel.angleDelta.x === 0 && wheel.pixelDelta.x !== 0;
                if (delta === 0) {
                    delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : fview._wheelDeltaY(wheel);
                    pixelDelta = wheel.angleDelta.y === 0 && wheel.pixelDelta.y !== 0;
                }
                var maxX = Math.max(0, stripScrollView.contentWidth - stripScrollView.width);
                var targetX = pixelDelta ? Math.max(0, Math.min(maxX, stripScrollView.contentX - delta)) : Math.max(0, Math.min(maxX, stripScrollView.contentX - (delta / 120) * stripScrollView.colW * 2));
                stripWheelAnimation.to = targetX;
                stripWheelAnimation.restart();
                wheel.accepted = true;
            } else {
                wheel.accepted = fview._scrollParentVertically(wheel);
            }
        }
    }

    // ── Chevron paging buttons (GNOME Weather-style) ──
    // Siblings of the Flickable (not scrolled children of it), so
    // they stay put at the strip's edges while the content pans
    // underneath. Each pages by one viewport-width using the same
    // animation the wheel handler above already drives.
    Rectangle {
        id: stripLeftChevron
        visible: !stripScrollView.atXBeginning
        anchors.left: parent.left
        anchors.leftMargin: 4
        // (not anchored to stripIconRow: it lives inside the Flickable, and an anchor may only target a parent or a sibling)
        y: stripScrollView.y - stripScrollView.contentY + stripIconRow.y + stripIconRow.height + 2 + stripScrollView._graphNominalHeight / 2 - height / 2
        width: 26
        height: 26
        radius: width / 2
        color: "black"
        opacity: leftChevronArea.containsMouse ? 0.7 : 0.45
        Behavior on opacity {
            NumberAnimation {
                duration: 120
            }
        }
        Kirigami.Icon {
            anchors.centerIn: parent
            source: "arrow-left"
            width: 14
            height: 14
            color: "white"
        }
        MouseArea {
            id: leftChevronArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                var target = Math.max(0, stripScrollView.contentX - stripScrollView.width);
                stripWheelAnimation.to = target;
                stripWheelAnimation.restart();
            }
        }
    }
    Rectangle {
        id: stripRightChevron
        visible: !stripScrollView.atXEnd
        anchors.right: parent.right
        anchors.rightMargin: 4
        // (not anchored to stripIconRow: it lives inside the Flickable, and an anchor may only target a parent or a sibling)
        y: stripScrollView.y - stripScrollView.contentY + stripIconRow.y + stripIconRow.height + 2 + stripScrollView._graphNominalHeight / 2 - height / 2
        width: 26
        height: 26
        radius: width / 2
        color: "black"
        opacity: rightChevronArea.containsMouse ? 0.7 : 0.45
        Behavior on opacity {
            NumberAnimation {
                duration: 120
            }
        }
        Kirigami.Icon {
            anchors.centerIn: parent
            source: "arrow-right"
            width: 14
            height: 14
            color: "white"
        }
        MouseArea {
            id: rightChevronArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                var maxX = Math.max(0, stripScrollView.contentWidth - stripScrollView.width);
                var target = Math.min(maxX, stripScrollView.contentX + stripScrollView.width);
                stripWheelAnimation.to = target;
                stripWheelAnimation.restart();
            }
        }
    }
}
