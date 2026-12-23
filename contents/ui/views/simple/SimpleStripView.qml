/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleStripView.qml - the "Strip" layout of the Simple widget (daily and hourly), as in the Advanced mode
 *
 * One slim column per entry, side by side, with no card behind them (a column is lit when the pointer is
 * over it). With few columns they fill the row, with many the row scrolls sideways.
 *   days   (entries with minC / maxC)  weekday, date, icon, the high, a bar that shows where the day's low-to-high
 *          span sits within the temperatures of all the days (coloured like the temperature scale), the low, the wind
 *   hours  (entries with tempC)        time, icon, a smooth curve through the temperatures of the hours (filled
 *          below it, coloured like the temperature scale), the temperature, the wind; thin lines between the columns
 *
 * An entry: { title, titleShort, sub, iconInfo, windKmh, windDeg, minC, maxC | tempC, tempMain, tempLow, tempHigh, past }
 * The columns come in one after the other (CardEntrance) while the layout is new; a column far outside the row is not drawn.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../components"
import "../../js/core/tempColors.js" as TempColors
import "../forecast"

Item {
    id: root

    property var weatherRoot: null
    property var items: []
    property bool showWind: true
    property bool animate: true
    property int motionMs: 330
    property bool clickable: true
    property string glyphFont: ""

    signal activated(int index)

    readonly property int count: items.length
    readonly property bool bars: count > 0 && items[0].minC !== undefined
    readonly property real avail: flick.width - 16
    // A column is as wide as its longest text (the date, the wind, the time), so that nothing overlaps;
    // the row scrolls when that is more than fits
    FontMetrics {
        id: fmDate
        font: root._font(8, false)
    }
    FontMetrics {
        id: fmTitle
        font: root._font(11, true)
    }
    FontMetrics {
        id: fmWind
        font: root._font(8, true)
    }
    FontMetrics {
        id: fmTemp
        font: root._font(12, true)
    }
    readonly property real minColW: {
        var m = bars ? 58 : 50;
        var wr = root.weatherRoot;
        for (var i = 0; i < items.length; ++i) {
            var e = items[i];
            m = Math.max(m, fmDate.advanceWidth(e.sub || "") + 10, fmTitle.advanceWidth((bars ? e.titleShort : "") || e.title || "") + 10, fmTemp.advanceWidth(e.tempMain || e.tempHigh || "") + 10);
            // (the arrow's slot, the gap and the speed)
            if (showWind && wr && isFinite(e.windKmh))
                m = Math.max(m, Math.round(8 * 2.4) + 3 + fmWind.advanceWidth(wr.windValue(e.windKmh)) + 12);
        }
        return Math.ceil(m);
    }
    readonly property real colW: count > 0 ? Math.max(minColW, Math.floor(avail / count)) : minColW
    readonly property bool dark: TempColors.isDarkBackground(Kirigami.Theme.backgroundColor)
    readonly property real stripH: Kirigami.Units.gridUnit * (bars ? 12 : 11.5)
    // where the hours' curve is (the slot in the first column) and how tall it is
    property real _curveY: 0
    property real _curveH: 0

    // the span of all the entries: the bars / the curve are placed on it
    function _isNum(v) {
        return typeof v === "number" && isFinite(v);
    }
    readonly property real lo: {
        var m = Infinity;
        for (var i = 0; i < items.length; ++i) {
            var v = bars ? items[i].minC : items[i].tempC;
            if (_isNum(v))
                m = Math.min(m, v);
        }
        return isFinite(m) ? m : 0;
    }
    readonly property real hi: {
        var m = -Infinity;
        for (var i = 0; i < items.length; ++i) {
            var v = bars ? items[i].maxC : items[i].tempC;
            if (_isNum(v))
                m = Math.max(m, v);
        }
        return isFinite(m) ? Math.max(m, lo + 1) : lo + 1;
    }
    // the temperature of the neighbours of an hour (the curve runs on through the middle between two hours)
    function _tempAt(i) {
        var k = Math.max(0, Math.min(items.length - 1, i));
        var v = items[k].tempC;
        return _isNum(v) ? v : lo;
    }

    property bool entering: true
    // the curve fades in a moment after the columns have started to come in
    property bool _curveShown: !animate
    Timer {
        interval: 900
        running: true
        onTriggered: root.entering = false
    }
    Timer {
        interval: 250
        running: root.animate
        onTriggered: root._curveShown = true
    }

    function _font(px, bold) {
        return root.weatherRoot ? root.weatherRoot.wf(px, bold) : Qt.font({
            bold: bold
        });
    }

    Flickable {
        id: flick
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            bottom: parent.bottom
            bottomMargin: contentWidth > width + 1 ? bar.implicitHeight + 2 : 0
        }
        contentWidth: Math.max(width, root.count * root.colW + 16)
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        PlasmaComponents3.ScrollBar.horizontal: PlasmaComponents3.ScrollBar {
            id: bar
            parent: flick.parent
            anchors.left: flick.left
            anchors.right: flick.right
            anchors.top: flick.bottom
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }

        Item {
            id: band
            // (centred when the columns fit, the strip as tall as its content, in the middle)
            x: Math.max(8, (flick.width - root.count * root.colW) / 2)
            readonly property real h: Math.min(flick.height, root.stripH)
            y: Math.max(0, (flick.height - h) / 2)
            width: root.count * root.colW
            height: h

            // ── hours: one smooth curve through the temperatures of all the hours, filled below it ──
            Canvas {
                id: trend
                visible: !root.bars && root.count > 1 && root._curveH > 8
                x: 0
                y: root._curveY
                width: band.width
                height: root._curveH
                opacity: root._curveShown ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        duration: 520
                        easing.type: Easing.OutCubic
                    }
                }
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onVisibleChanged: requestPaint()
                Connections {
                    target: root
                    function onItemsChanged() {
                        trend.requestPaint();
                    }
                    function onColWChanged() {
                        trend.requestPaint();
                    }
                    function onDarkChanged() {
                        trend.requestPaint();
                    }
                }
                onPaint: {
                    var ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    var n = root.items.length;
                    if (n < 2 || height <= 8)
                        return;
                    var pad = 8, cw = root.colW;
                    // a day that is almost flat is not blown up: at least 4 degrees fill the height
                    var mid = (root.lo + root.hi) / 2, span = Math.max(root.hi - root.lo, 4);
                    var xs = [], ys = [], temps = [];
                    for (var i = 0; i < n; ++i) {
                        var t = root._isNum(root.items[i].tempC) ? root.items[i].tempC : mid;
                        temps.push(t);
                        xs.push(i * cw + cw / 2);
                        ys.push(pad + (1 - (t - (mid - span / 2)) / span) * (height - pad * 2));
                    }
                    // Catmull-Rom to bezier: the curve rounds through every point
                    function smoothTo() {
                        for (var s2 = 0; s2 < n - 1; ++s2) {
                            var x0 = s2 > 0 ? xs[s2 - 1] : xs[s2], y0 = s2 > 0 ? ys[s2 - 1] : ys[s2];
                            var x1 = xs[s2], y1 = ys[s2], x2 = xs[s2 + 1], y2 = ys[s2 + 1];
                            var x3 = s2 + 2 < n ? xs[s2 + 2] : x2, y3 = s2 + 2 < n ? ys[s2 + 2] : y2;
                            ctx.bezierCurveTo(x1 + (x2 - x0) / 6, y1 + (y2 - y0) / 6, x2 - (x3 - x1) / 6, y2 - (y3 - y1) / 6, x2, y2);
                        }
                    }
                    // the colour follows the temperature scale along the curve
                    var g = ctx.createLinearGradient(xs[0], 0, Math.max(xs[n - 1], xs[0] + 1), 0);
                    var stops = Math.min(n, 9);
                    for (var k = 0; k < stops; ++k) {
                        var off = k / (stops - 1);
                        g.addColorStop(off, TempColors.cssForTemperature(temps[Math.round(off * (n - 1))], root.dark));
                    }
                    // the area under the curve, fading downwards
                    ctx.beginPath();
                    ctx.moveTo(0, ys[0]);
                    ctx.lineTo(xs[0], ys[0]);
                    smoothTo();
                    ctx.lineTo(width, ys[n - 1]);
                    ctx.lineTo(width, height);
                    ctx.lineTo(0, height);
                    ctx.closePath();
                    ctx.fillStyle = g;
                    ctx.fill();
                    ctx.globalCompositeOperation = "destination-in";
                    var fade = ctx.createLinearGradient(0, 0, 0, height);
                    fade.addColorStop(0, "rgba(255,255,255,0.38)");
                    fade.addColorStop(1, "rgba(255,255,255,0)");
                    ctx.fillStyle = fade;
                    ctx.fillRect(0, 0, width, height);
                    ctx.globalCompositeOperation = "source-over";
                    // the curve, and a dot on every hour
                    ctx.beginPath();
                    ctx.moveTo(0, ys[0]);
                    ctx.lineTo(xs[0], ys[0]);
                    smoothTo();
                    ctx.lineTo(width, ys[n - 1]);
                    ctx.lineWidth = 2.5;
                    ctx.lineJoin = "round";
                    ctx.lineCap = "round";
                    ctx.strokeStyle = g;
                    ctx.stroke();
                    ctx.fillStyle = g;
                    for (var d = 0; d < n; ++d) {
                        ctx.beginPath();
                        ctx.arc(xs[d], ys[d], 3, 0, 2 * Math.PI);
                        ctx.fill();
                    }
                }
            }

            Repeater {
                model: root.items
                delegate: Item {
                    id: col
                    required property var modelData
                    required property int index

                    readonly property var e: modelData
                    readonly property color text: Kirigami.Theme.textColor
                    readonly property color accent: Kirigami.Theme.highlightColor
                    readonly property real posLow: root._isNum(e.minC) ? (e.minC - root.lo) / (root.hi - root.lo) : 0
                    readonly property real posHigh: root._isNum(e.maxC) ? (e.maxC - root.lo) / (root.hi - root.lo) : 0
                    readonly property real slotX: band.x + index * root.colW
                    readonly property bool onScreen: slotX + width > flick.contentX - width && slotX < flick.contentX + flick.width + width
                    readonly property bool hasWind: root.showWind && isFinite(e.windKmh)
                    // the temperature bar grows in once the column has come in
                    property bool grown: false

                    x: index * root.colW
                    width: root.colW
                    height: band.height

                    opacity: onScreen ? stage.progress * (e.past ? 0.55 : 1) : 0
                    transform: [
                        Translate {
                            x: stage.dx
                        },
                        Scale {
                            xScale: stage.s
                            yScale: stage.s
                            origin.x: col.width / 2
                            origin.y: col.height / 2
                        }
                    ]
                    CardEntrance {
                        id: stage
                        index: col.index
                        duration: Math.round(root.motionMs * 0.9)
                        stagger: Math.round(root.motionMs * 0.1)
                    }
                    Connections {
                        target: stage
                        function onProgressChanged() {
                            if (stage.progress >= 0.85)
                                col.grown = true;
                        }
                    }
                    Component.onCompleted: {
                        stage.start(root.entering && (flick.width <= 0 || col.slotX < flick.width), root.animate);
                        if (stage.progress >= 1)
                            col.grown = true;
                    }

                    // the highlight under the pointer
                    Rectangle {
                        anchors {
                            fill: parent
                            leftMargin: 2
                            rightMargin: 2
                        }
                        radius: 12
                        color: Qt.rgba(col.text.r, col.text.g, col.text.b, col.e.highlight ? 0.12 : (hover.hovered && root.clickable ? 0.08 : 0.0))
                        Behavior on color {
                            ColorAnimation {
                                duration: 160
                            }
                        }
                    }
                    // the thin line between two hours
                    Rectangle {
                        visible: !root.bars && col.index > 0
                        x: 0
                        y: 10
                        width: 1
                        height: parent.height - 20
                        color: Qt.rgba(col.text.r, col.text.g, col.text.b, 0.14)
                    }

                    ColumnLayout {
                        anchors {
                            fill: parent
                            topMargin: 8
                            bottomMargin: 8
                        }
                        spacing: 3

                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: (root.bars ? col.e.titleShort : "") || col.e.title || ""
                            color: col.text
                            font: root._font(11, true)
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: (col.e.sub || "") !== ""
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: col.e.sub || ""
                            color: col.text
                            opacity: 0.6
                            font: root._font(8, false)
                        }
                        WeatherIcon {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 2
                            iconInfo: col.e.iconInfo
                            iconSize: 30
                            // the weather condition, as a tip when the pointer rests on the icon
                            HoverHandler {
                                id: iconHover
                            }
                            PlasmaComponents3.ToolTip {
                                visible: iconHover.hovered && (col.e.cond || "") !== ""
                                text: col.e.cond || ""
                                delay: Kirigami.Units.toolTipDelay
                            }
                        }

                        // ── days: the high, the span bar, the low ──
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            visible: root.bars
                            text: col.e.tempHigh || ""
                            color: "#ff6e40"
                            font: root._font(11, true)
                        }
                        Item {
                            id: barBox
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: 8
                            Layout.fillHeight: true
                            Layout.minimumHeight: 24
                            Layout.maximumHeight: 64
                            visible: root.bars

                            Rectangle {
                                anchors.fill: parent
                                radius: width / 2
                                color: Qt.rgba(col.text.r, col.text.g, col.text.b, 0.10)
                            }
                            Rectangle {
                                width: parent.width
                                radius: width / 2
                                // from the warmest end (top) down to the coldest; at least a dot tall
                                readonly property real fullH: Math.max(width, (col.posHigh - col.posLow) * barBox.height)
                                readonly property real fullY: Math.min(barBox.height - fullH, (1 - col.posHigh) * barBox.height)
                                // grows out of its centre
                                height: col.grown ? fullH : 0
                                y: col.grown ? fullY : fullY + fullH / 2
                                Behavior on height {
                                    enabled: root.animate
                                    NumberAnimation {
                                        duration: 480
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                Behavior on y {
                                    enabled: root.animate
                                    NumberAnimation {
                                        duration: 480
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                gradient: Gradient {
                                    GradientStop {
                                        position: 0.0
                                        color: TempColors.colorForTemperature(col.e.maxC, root.dark)
                                    }
                                    GradientStop {
                                        position: 1.0
                                        color: TempColors.colorForTemperature(col.e.minC, root.dark)
                                    }
                                }
                            }
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            visible: root.bars
                            text: col.e.tempLow || ""
                            color: "#42a5f5"
                            font: root._font(11, false)
                        }

                        // ── hours: the curve through the temperatures, then the temperature ──
                        // (the room of the curve, which is drawn behind the columns in one piece)
                        Item {
                            id: curveSlot
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 36
                            Layout.maximumHeight: 72
                            visible: !root.bars
                            function sync() {
                                if (col.index !== 0 || !visible)
                                    return;
                                root._curveY = curveSlot.mapToItem(band, 0, 0).y;
                                root._curveH = curveSlot.height;
                            }
                            onYChanged: sync()
                            onHeightChanged: sync()
                            onVisibleChanged: sync()
                            Component.onCompleted: sync()
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            visible: !root.bars
                            text: col.e.tempMain || ""
                            color: col.text
                            font: root._font(12, true)
                        }

                        SimpleWind {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredHeight: implicitHeight
                            Layout.preferredWidth: implicitWidth
                            visible: col.hasWind
                            weatherRoot: root.weatherRoot
                            windKmh: col.e.windKmh
                            windDeg: col.e.windDeg
                            compass: false
                            glyphFont: root.glyphFont
                            fontPx: 8
                        }
                    }

                    HoverHandler {
                        id: hover
                        enabled: root.clickable
                        cursorShape: Qt.PointingHandCursor
                    }
                    TapHandler {
                        enabled: root.clickable
                        onTapped: root.activated(col.index)
                    }
                }
            }
        }
    }

    SimpleWheelArea {
        flickable: flick
        step: root.colW
    }
}
