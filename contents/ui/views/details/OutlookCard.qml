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
 * other cards use (dial, animated background, info tooltip, pages) at the same height; where there are
 * more values than the dial holds, they are in the tooltip.
 *
 *   Next Rain          the next 12 hours on the dial's arc
 *   Best Time Outside  a score dial; factors and advice in the tooltip; pages = walking / running / cycling
 *   Recent Days        page 1: against yesterday; page 2: table of the past days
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
    readonly property string activity: outlook.shownActivities[view.pageIndexFor("outside")] || outlook.shownActivities[0]
    readonly property var outsideNow: gid === "outside" ? outlook.outsideTexts(activity) : null
    readonly property var rainTexts: gid === "nextrain" ? outlook.rainTexts : null
    readonly property var compareTexts: gid === "yesterday" ? outlook.compareTexts : null
    readonly property bool chart: gid === "yesterday" && page === 1
    readonly property var trend: chart ? outlook.trend : null

    readonly property string cardTitle: gid === "outside" && (page > 0 || activity !== "walk") ? outlook.activityLabel(activity) : chart ? i18n("Past Days") : view.labelFor(gid)
    readonly property string shortText: gid === "nextrain" ? rainTexts.short : gid === "outside" ? outsideNow.short : chart ? trend.short : compareTexts.short

    // a narrow card: the middle of the dial only holds the short texts
    readonly property bool narrow: width < 360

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

    // ── The tooltips ──────────────────────────────────────────────────────
    function _cell(text, faint, colour) {
        var t = outlook._escape(String(text));
        if (colour)
            t = "<font color=\"" + colour + "\">" + t + "</font>";
        return "<td style=\"white-space: nowrap; padding-right: " + (faint ? 6 : 14) + "px;\">" + (faint ? t : "<b>" + t + "</b>") + "</td>";
    }
    /** The factors of the score, two to a line. */
    function _factorTable(a) {
        var list = outlook.factorTiles(a);
        var html = "";
        for (var i = 0; i < list.length; i++) {
            var f = list[i];
            // (the advice below names the alert; its name would not fit here)
            var value = f.key === "alert" && f.level > 0 ? i18n("Active") : f.value;
            var tint = f.known && f.level > 0 ? String(levelTint(f.level)) : "";
            html += (i % 2 === 0 ? "<tr>" : "") + _cell(f.label + ":", true, "") + _cell(value, false, tint) + (i % 2 === 1 ? "</tr>" : "");
        }
        return "<table style=\"margin-bottom: 8px;\">" + html + "</table>";
    }
    /** Yesterday and today side by side. */
    function _compareTable(rows) {
        if (!rows.length)
            return "";
        var html = "<tr>" + _cell("", true, "") + _cell(i18n("Yesterday"), true, "") + _cell(i18n("Today"), true, "") + "</tr>";
        rows.forEach(function (r) {
            var tint = !r.delta || !r.sign ? "" : String(self.colour(r.sign > 0 ? "orange" : "blue"));
            html += "<tr>" + self._cell(r.label, true, "") + self._cell(r.before, false, "") + self._cell(r.now, false, tint) + "</tr>";
        });
        return "<table style=\"margin-bottom: 8px;\">" + html + "</table>";
    }
    /** "High 11 → 6 °C · Low 4 → 3 °C" under the difference. */
    function _highLow(c) {
        // (with "this hour" first, high and low are the next two)
        return c.rows.slice(c.hourly ? 1 : 0, c.hourly ? 3 : 2).filter(function (r) {
            return r.delta !== "";
        }).map(function (r) {
            return r.label + " " + self._bare(r.before, r.now) + " → " + r.now;
        }).join(" · ");
    }
    /** "14 km/h" before "19 km/h" is just "14": the unit is said once. */
    function _bare(before, now) {
        var m = String(before).match(/^(-?\d+(?:[.,]\d+)?)(\D*)$/);
        return m && m[2].length && String(now).slice(-m[2].length) === m[2] ? m[1] : before;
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
                // (a narrow card: the chance, last of the three, goes to the tooltip)
                sub: narrow ? rainTexts.detail.split(" · ").slice(0, 2).join(" · ") : rainTexts.detail,
                colour: colour("blue"),
                infoTitle: i18n("The next 12 hours"),
                info: i18n("Each piece of the arc is one hour, from now on the left. Blue means rain or snow; the thicker, the more falls.") + (narrow && rainTexts.detail ? "<br><br>" + outlook._escape(rainTexts.detail) : "")
            };
        }
        if (gid === "outside") {
            var w = outsideNow;
            var known = !isNaN(w.score);
            var tone = !known ? "grey" : ScaleGauge.zoneAt(scoreZones, w.score)[1];
            return {
                title: narrow ? outlook.activityLabel(activity) : i18n("%1 · best time", outlook.activityLabel(activity)),
                value: known ? (w.tomorrow ? i18n("Tomorrow %1", w.span) : w.span) : "--",
                band: known ? w.verdict : w.headline,
                bandColour: known ? colour(tone) : view.themeTextColor,
                sub: known && view.partShown("outside", "score") ? i18n("Score %1 of 100", w.score) : "",
                colour: colour(tone),
                infoTitle: !known ? "" : view.partShown("outside", "advice") ? i18n("Advice: %1", outlook.activityLabel(activity)) : view.partShown("outside", "factors") ? outlook.activityLabel(activity) : "",
                info: !known ? "" : (view.partShown("outside", "factors") ? _factorTable(activity) : "") + (view.partShown("outside", "advice") ? outlook.advice(activity) : "")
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
                info: i18n("The highest, average and lowest temperature of each day, and its rain and snow.") + (trend.note ? "<br><br>" + trend.note : "")
            };
        var c = compareTexts;
        var d = c.diffC;
        var zone = isNaN(d) ? "grey" : ScaleGauge.zoneAt(diffZones, d)[1];
        var known = !isNaN(d);
        return {
            title: cardTitle,
            value: known ? c.short : "--",
            band: !known ? c.headline : c.hourly && !narrow ? i18n("vs. yesterday, this hour") : i18n("vs. yesterday"),
            bandColour: isNaN(d) ? view.themeTextColor : colour(zone),
            sub: known && !narrow && view.partShown("yesterday", "highlow") ? _highLow(c) : "",
            colour: colour(zone),
            infoTitle: i18n("Against yesterday"),
            info: _compareTable(c.rows) + i18n("The dial shows how much warmer (right) or colder (left) it is than at this hour yesterday. The next page shows the past days.")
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
            data = JSON.stringify(trend.days) + "|" + table.firstColumn + "|" + table.dayWidth + "|" + view.partShown("yesterday", "rain");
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
            // (rain switched off: no drops behind the table either)
            args.days = view.partShown("yesterday", "rain") ? trend.days : [];
            args.left = table.firstColumn;
            args.col = table.dayWidth;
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
        anchors.bottom: parent.bottom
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
        infoWidth: 340
        // after the time / the difference, where there is one
        infoNextToValue: self.gid === "outside" || (self.gid === "yesterday" && !self.chart)
        overlayMaxWidth: 230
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

    // ── The table of the past days ────────────────────────────────────────
    Item {
        id: table
        visible: self.expanded && self.chart
        opacity: gauge._pageProgress
        anchors.fill: parent
        // below the corner buttons, above the page dots
        anchors.topMargin: 30
        anchors.bottomMargin: 20
        anchors.leftMargin: self.narrow ? 4 : 8
        anchors.rightMargin: self.narrow ? 4 : 8

        readonly property var days: self.chart ? self.trend.days : []
        readonly property bool hasNote: self.chart && self.trend.note !== "" && days.length > 0
        readonly property int rowHeight: Math.max(15, Math.min(24, Math.floor((height - (hasNote ? 14 : 0)) / rows.length)))
        // few days do not spread over the whole card
        readonly property real dayWidth: Math.min(64, (width - names.width) / Math.max(1, days.length))
        readonly property bool narrow: dayWidth < 34
        /** Where the first day's column starts, from the left of the card. */
        readonly property real firstColumn: anchors.leftMargin + cells.x + names.width
        readonly property var allRows: [
            {
                key: "day",
                label: "",
                colour: ""
            },
            {
                key: "hiText",
                label: i18n("High"),
                colour: "orange"
            },
            {
                key: "avgText",
                label: i18n("Avg"),
                colour: "gold"
            },
            {
                key: "loText",
                label: i18n("Low"),
                colour: "blue"
            },
            {
                key: "mmText",
                // (a narrow card needs the room for the dates: the unit alone)
                label: !self.chart ? "" : self.narrow ? self.trend.rainUnit || "" : i18n("Rain, %1", self.trend.rainUnit || ""),
                colour: ""
            }
        ]
        // the rows the user left on
        readonly property var rows: allRows.filter(function (r) {
            return r.key === "avgText" ? view.partShown("yesterday", "avg") : r.key === "mmText" ? view.partShown("yesterday", "rain") : true;
        })

        Row {
            id: cells
            visible: table.days.length > 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(0, Math.round((table.height - height - (table.hasNote ? 14 : 0)) / 2))

            Column {
                id: names
                Repeater {
                    model: table.rows
                    PlasmaComponents3.Label {
                        required property var modelData
                        height: table.rowHeight
                        rightPadding: table.narrow ? 2 : 8
                        verticalAlignment: Text.AlignVCenter
                        text: modelData.label
                        color: modelData.colour ? self.colour(modelData.colour) : view.themeTextColor
                        opacity: modelData.colour ? 1 : 0.6
                        font: self.font(table.narrow ? 8 : 10, false)
                    }
                }
            }
            Repeater {
                model: table.days.length
                Rectangle {
                    id: column
                    required property int index
                    readonly property var day: table.days[index] || ({})
                    width: table.dayWidth
                    height: table.rowHeight * table.rows.length
                    radius: 6
                    color: day.today ? Qt.rgba(view.themeTextColor.r, view.themeTextColor.g, view.themeTextColor.b, 0.09) : "transparent"
                    Column {
                        width: parent.width
                        Repeater {
                            model: table.rows
                            PlasmaComponents3.Label {
                                required property var modelData
                                readonly property bool heading: modelData.key === "day"
                                width: column.width
                                height: table.rowHeight
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                // ("Today" does not fit a narrow column: its date, in bold)
                                text: heading ? (column.day.today && !table.narrow ? column.day.label : column.day.date || "") : column.day[modelData.key] || "–"
                                color: modelData.key === "mmText" && column.day.mm >= 0.05 ? self.colour("blue") : view.valueColor
                                opacity: heading && !column.day.today ? 0.6 : 1
                                font: self.font(table.narrow ? (heading ? 8 : 9) : 10, column.day.today === true)
                            }
                        }
                    }
                }
            }
        }
        PlasmaComponents3.Label {
            // why there are fewer days than asked for
            visible: table.hasNote
            anchors.top: cells.bottom
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: table.hasNote ? self.trend.note : ""
            color: view.themeTextColor
            opacity: 0.5
            font: self.font(8, false)
        }
        PlasmaComponents3.Label {
            visible: self.chart && table.days.length === 0
            anchors.centerIn: parent
            width: parent.width - 16
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: self.chart ? self.trend.message : ""
            color: view.valueColor
            font: self.font(11, true)
        }
    }
}
