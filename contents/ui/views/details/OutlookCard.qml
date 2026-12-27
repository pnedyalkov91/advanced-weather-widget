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
 * OutlookCard.qml - one of the "Next Rain", "Best Time Outside" and "Recent Days" cards of the
 * Details tab. Collapsed it is a regular row with a chevron; expanded it is the same ExpandedGauge the
 * other cards use (dial, animated background, info tooltip, pages), with value tiles under the dial
 * where there are several values to show.
 *
 *   Next Rain          the next 12 hours on the dial's arc
 *   Best Time Outside  a score dial and its factors; pages = walking / running / cycling
 *   Recent Days        page 1: against yesterday; page 2: chart of the past days
 *
 * Data and texts: OutlookData.qml.
 *
 *   view      the DetailsView
 *   cardItem  the card delegate this item sits in
 *   outlook   the OutlookData of the view
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../components"
import "../../js/gauges/scaleGauge.js" as ScaleGauge
import "../../js/gauges/outlookGauge.js" as OutlookGauge

Item {
    id: self
    required property var view
    required property var cardItem
    required property var outlook

    anchors.fill: parent
    clip: true

    readonly property string gid: cardItem.modelData
    readonly property bool expanded: cardItem._isArcExpanded
    readonly property int page: view.pageIndexFor(gid)
    readonly property string activity: outlook.activities[view.pageIndexFor("outside")] || "walk"
    readonly property var outsideNow: gid === "outside" ? outlook.outsideTexts(activity) : null
    readonly property var rainTexts: gid === "nextrain" ? outlook.rainTexts : null
    readonly property var compareTexts: gid === "yesterday" ? outlook.compareTexts : null
    readonly property bool chart: gid === "yesterday" && page === 1
    readonly property var trend: chart ? outlook.trend : null

    readonly property string cardTitle: gid === "outside" && page > 0 ? outlook.activityLabel(activity) : chart ? i18n("Past Days") : view.labelFor(gid)
    readonly property string shortText: gid === "nextrain" ? rainTexts.short : gid === "outside" ? outsideNow.short : chart ? trend.short : compareTexts.short

    function font(size, bold) {
        return view.weatherRoot ? view.weatherRoot.wf(size, bold) : Qt.font({
            bold: bold
        });
    }
    function colour(name) {
        return ScaleGauge.colour(name, view.isDark);
    }
    /** 0 fine, 1 watch, 2 poor, 3 bad */
    function levelTint(level) {
        return level >= 3 ? colour("red") : level === 2 ? colour("orange") : level === 1 ? colour("gold") : view.valueColor;
    }

    // ── The dial of each card ─────────────────────────────────────────────
    readonly property var scoreZones: [[40, "orange"], [60, "gold"], [80, "teal"], [101, "green"]]
    readonly property var diffZones: [[-5, "blue"], [-1.5, "teal"], [1.5, "green"], [5, "gold"], [11, "orange"]]
    function _diffTick(c) {
        var v = view.weatherRoot && view.weatherRoot._tempUnit() === "F" ? Math.round(c * 1.8) : c;
        return {
            v: c,
            label: Math.abs(c) < 10 ? "" : (v > 0 ? "+" : "") + v + "°"
        };
    }

    /** { title, value, band, bandColour, sub, info, infoTitle, colour } */
    readonly property var dial: {
        if (gid === "nextrain") {
            var rain = outlook.rain;
            var coming = !!rain && (rain.state === "now" || rain.state === "later");
            return {
                title: cardTitle,
                value: rainTexts.short,
                band: rainTexts.band,
                bandColour: coming ? colour("blue") : view.themeTextColor,
                sub: rainTexts.detail,
                colour: colour("blue"),
                infoTitle: i18n("The next 12 hours"),
                info: i18n("Each piece of the arc is one hour, from now on the left. Blue means rain or snow; the thicker, the more falls.")
            };
        }
        if (gid === "outside") {
            var w = outsideNow;
            var known = !isNaN(w.score);
            var tone = !known ? "grey" : ScaleGauge.zoneAt(scoreZones, w.score)[1];
            return {
                title: i18n("%1 · best time", outlook.activityLabel(activity)),
                value: known ? (w.tomorrow ? i18n("Tomorrow %1", w.span) : w.span) : "--",
                band: known ? w.verdict : w.headline,
                bandColour: known ? colour(tone) : view.themeTextColor,
                sub: known ? i18n("Score %1 of 100", w.score) : "",
                colour: colour(tone),
                infoTitle: known ? i18n("Advice: %1", outlook.activityLabel(activity)) : "",
                info: known ? outlook.advice(activity) : ""
            };
        }
        if (chart)
            return {
                title: "",
                value: "",
                band: "",
                bandColour: view.themeTextColor,
                sub: "",
                colour: colour("blue"),
                infoTitle: i18n("Past days"),
                info: i18n("A column per day, from its lowest to its highest temperature, with lines through the highs (orange), averages (gold) and lows (blue). Below: rain and snow of the day.") + (trend.note ? "<br><br>" + trend.note : "")
            };
        var c = compareTexts;
        var d = c.diffC;
        var zone = isNaN(d) ? "grey" : ScaleGauge.zoneAt(diffZones, d)[1];
        var first = c.rows.length && c.hourly ? c.rows[0] : null;
        var known = !isNaN(d);
        return {
            title: cardTitle,
            value: known ? c.short : "--",
            band: !known ? c.headline : c.hourly ? i18n("vs. yesterday, this hour") : i18n("vs. yesterday"),
            bandColour: isNaN(d) ? view.themeTextColor : colour(zone),
            sub: first ? first.before + " → " + first.now : "",
            colour: colour(zone),
            infoTitle: i18n("Against yesterday"),
            info: i18n("The dial shows how much warmer (right) or colder (left) it is than at this hour yesterday. The next page shows the past days.")
        };
    }

    // what the drawing depends on; a repaint follows every change of it
    readonly property string drawKey: {
        var data = "";
        if (gid === "nextrain")
            data = JSON.stringify(outlook.rain ? outlook.rain.bars : null);
        else if (gid === "outside")
            data = activity + "|" + outsideNow.score + "|" + outsideNow.wet + "|" + outsideNow.snow;
        else if (chart)
            data = JSON.stringify(trend.days);
        else
            data = String(compareTexts.diffC);
        return gid + "|" + page + "|" + data + "|" + view.isDark + "|" + view.themeTextColor;
    }

    function paint(ctx, w, h) {
        var args = {
            isDark: view.isDark,
            text: String(view.themeTextColor)
        };
        if (gid === "nextrain") {
            var rain = outlook.rain;
            var bars = rain ? rain.bars : [];
            var top = bars.reduce(function (m, b) {
                return b.mm > m ? b.mm : m;
            }, 2);
            args.bars = bars.map(function (b) {
                return {
                    known: b.known,
                    wet: b.wet,
                    // (a provider without amounts: half)
                    frac: b.wet ? (b.mm >= 0 ? Math.min(1, b.mm / top) : 0.5) : 0
                };
            });
            args.ticks = [];
            if (bars.length === 12)
                // (no label at the top, the title is there; a narrow card only has room for the ends)
                (w >= 330 ? [0, 3, 9, 12] : [0, 12]).forEach(function (k) {
                    args.ticks.push({
                        at: k,
                        label: outlook.clock(k < 12 ? bars[k].t : bars[11].t + 3600000)
                    });
                });
            OutlookGauge.drawRain(ctx, w, h, args);
        } else if (chart) {
            args.days = trend.days;
            args.note = trend.note !== "";
            OutlookGauge.drawPast(ctx, w, h, args);
        } else if (gid === "outside") {
            args.v = isNaN(outsideNow.score) ? NaN : outsideNow.score;
            args.text = String(view.themeTextColor);
            args.min = 0;
            args.max = 100;
            args.zones = scoreZones;
            // numbers at the ends only: the middle of the dial is the text's
            args.ticks = [0, 40, 60, 80, 100].map(function (v) {
                return {
                    v: v,
                    label: v === 0 || v === 100 ? String(v) : ""
                };
            });
            args.scene = "outdoors";
            args.activity = activity;
            args.wet = outsideNow.wet === true;
            args.snow = outsideNow.snow === true;
            ScaleGauge.draw(ctx, w, h, args);
        } else {
            var d = compareTexts.diffC;
            args.v = isNaN(d) ? NaN : d;
            args.min = -10;
            args.max = 10;
            args.zones = diffZones;
            args.ticks = [-10, -5, 0, 5, 10].map(_diffTick);
            args.scene = "compare";
            ScaleGauge.draw(ctx, w, h, args);
        }
    }

    // ── The tiles under the dial ──────────────────────────────────────────
    /** "14 km/h" before "19 km/h" is just "14": the unit is said once. */
    function _bare(before, now) {
        var m = String(before).match(/^(-?\d+(?:[.,]\d+)?)(\D*)$/);
        return m && m[2].length && String(now).slice(-m[2].length) === m[2] ? m[1] : before;
    }
    /** [{ label, value, level } | { label, value, sign }] */
    readonly property var tiles: {
        if (gid === "outside")
            return outlook.factorTiles(activity);
        if (gid === "yesterday" && !chart)
            return compareTexts.rows.slice(compareTexts.hourly ? 1 : 0).map(function (r) {
                // temperatures also say by how much; for the others the two numbers are enough
                var arrow = !r.delta ? "" : r.sign > 0 ? " ▲" : r.sign < 0 ? " ▼" : "";
                return {
                    label: r.short,
                    value: _bare(r.before, r.now) + " → " + r.now + (arrow ? arrow + r.delta : ""),
                    sign: r.delta ? r.sign : 0,
                    level: 0,
                    known: true
                };
            });
        return [];
    }

    // ── Collapsed: a regular row + chevron ────────────────────────────────
    RowLayout {
        id: header
        visible: !self.expanded
        // above the click area below, so the arrows get their own clicks
        z: 1
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        height: self.expanded ? 0 : view.regularCardHeight
        spacing: 8

        WeatherIcon {
            iconInfo: view.showIconFor(self.gid) ? view.resolveIcon(self.gid) : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor(self.gid))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: self.cardTitle + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: self.font(11, false)
            elide: Text.ElideRight
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
        }
        PageArrows {
            view: self.view
            cardId: self.gid
            step: -1
        }
        PlasmaComponents3.Label {
            text: self.shortText
            color: view.valueColor
            font: self.font(13, true)
            elide: Text.ElideRight
            Layout.maximumWidth: header.width * 0.6
            Layout.alignment: Qt.AlignVCenter
        }
        PageArrows {
            view: self.view
            cardId: self.gid
            step: 1
        }
        Kirigami.Icon {
            source: "arrow-down"
            implicitWidth: 14
            implicitHeight: 14
            opacity: 0.45
            Layout.alignment: Qt.AlignVCenter
        }
    }
    MouseArea {
        visible: !self.expanded
        anchors.top: header.top
        anchors.left: header.left
        anchors.right: header.right
        height: header.height
        cursorShape: Qt.PointingHandCursor
        onClicked: view._setGaugeExpanded(self.gid, true)
    }

    // ── Expanded ──────────────────────────────────────────────────────────
    ExpandedGauge {
        id: gauge
        visible: self.expanded
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: tileGrid.visible ? tileGrid.top : parent.bottom
        weatherRoot: view.weatherRoot
        title: self.dial.title
        iconInfo: view.showIconFor(self.gid) ? view.resolveIcon(self.gid) : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(self.dial.colour)
        overlayVisible: !self.chart
        valueText: self.dial.value
        valueColor: view.valueColor
        bandText: self.dial.band
        bandColor: self.dial.bandColour
        subText: self.dial.sub
        subColor: view.themeTextColor
        infoTitle: self.dial.infoTitle
        infoText: self.dial.info
        infoWidth: 300
        pageCount: view.pageCountFor(self.gid)
        pageIndex: view.pageIndexFor(self.gid)
        onPreviousRequested: view.setPageIndex(self.gid, pageIndex - 1)
        onNextRequested: view.setPageIndex(self.gid, pageIndex + 1)
        onPageSelected: function (i) {
            view.setPageIndex(self.gid, i);
        }
        paintKey: self.drawKey
        onDraw: function (ctx, w, h) {
            self.paint(ctx, w, h);
        }
        onCollapseRequested: view._setGaugeExpanded(self.gid, false)
    }

    GridLayout {
        id: tileGrid
        visible: self.expanded && self.tiles.length > 0
        opacity: gauge._pageProgress
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        anchors.bottomMargin: 7
        columns: 2
        columnSpacing: 4
        rowSpacing: 3
        uniformCellWidths: true

        Repeater {
            model: self.tiles.length
            Rectangle {
                id: tile
                required property int index
                readonly property var item: self.tiles[index] || ({})
                Layout.fillWidth: true
                implicitHeight: tileRow.implicitHeight + 4
                radius: 5
                color: Qt.rgba(view.themeTextColor.r, view.themeTextColor.g, view.themeTextColor.b, 0.06)
                RowLayout {
                    id: tileRow
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 4
                    PlasmaComponents3.Label {
                        id: tileLabel
                        text: tile.item.label || ""
                        color: view.themeTextColor
                        opacity: 0.55
                        font: self.font(9, false)
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    PlasmaComponents3.Label {
                        text: tile.item.value || ""
                        color: tile.item.sign > 0 ? self.colour("orange") : tile.item.sign < 0 ? self.colour("blue") : self.levelTint(tile.item.level)
                        opacity: tile.item.known === false ? 0.45 : 1
                        font: self.font(9, tile.item.known !== false)
                        elide: Text.ElideRight
                        // what the label leaves, and at least half
                        Layout.maximumWidth: Math.round(Math.max(tile.width * 0.5, tile.width - tileLabel.implicitWidth - 18))
                    }
                }
            }
        }
    }

    // ── Title and legend over the chart ───────────────────────────────────
    Item {
        visible: self.expanded && self.chart
        anchors.fill: parent

        RowLayout {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 9
            anchors.leftMargin: 36
            anchors.rightMargin: 36
            spacing: 5
            WeatherIcon {
                iconInfo: view.showIconFor(self.gid) ? view.resolveIcon(self.gid) : null
                iconSize: view.iconSize
                iconColor: view.iconColorFor(view.accentFor(self.gid))
            }
            PlasmaComponents3.Label {
                text: i18n("Past Days")
                color: view.themeTextColor
                opacity: 0.65
                font: self.font(11, false)
                elide: Text.ElideRight
                Layout.fillWidth: true
            }
            Repeater {
                // left out where the card is narrow: the colours are explained in the tooltip
                model: self.width >= 330 ? [
                    {
                        name: i18n("High"),
                        colour: "orange"
                    },
                    {
                        name: i18n("Avg"),
                        colour: "gold"
                    },
                    {
                        name: i18n("Low"),
                        colour: "blue"
                    }
                ] : []
                Row {
                    id: legend
                    required property var modelData
                    spacing: 3
                    Rectangle {
                        width: 7
                        height: 7
                        radius: 4
                        color: self.colour(legend.modelData.colour)
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    PlasmaComponents3.Label {
                        text: legend.modelData.name
                        color: view.themeTextColor
                        opacity: 0.55
                        font: self.font(8, false)
                    }
                }
            }
        }
        PlasmaComponents3.Label {
            // why there are fewer days than asked for
            visible: self.chart && self.trend.note !== "" && self.trend.days.length > 0
            anchors.top: parent.top
            anchors.topMargin: 26
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width - 24
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: self.chart ? self.trend.note : ""
            color: view.themeTextColor
            opacity: 0.5
            font: self.font(8, false)
        }
        PlasmaComponents3.Label {
            visible: self.chart && self.trend.days.length === 0
            anchors.centerIn: parent
            width: parent.width - 24
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: self.chart ? self.trend.message : ""
            color: view.valueColor
            font: self.font(11, true)
        }
    }
}
