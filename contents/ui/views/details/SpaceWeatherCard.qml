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
 * SpaceWeatherCard.qml - Space-weather card (Kp, solar wind, X-ray, aurora; cards mode, expandable)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import "../../js/gauges/spaceWeatherGauge.js" as SwGauge
import "../../js/environment/spaceWeather.js" as SW
import "../../components"

Item {
    id: swCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    readonly property var sw: view.weatherRoot ? view.weatherRoot.spaceWeather : null
    readonly property real kp: sw && !isNaN(sw.kp) ? sw.kp : NaN
    readonly property string gScale: sw ? (sw.gScale || "G0") : "G0"
    readonly property color gColor: Qt.color((view.isDark ? SW.gScaleColor(gScale) : SW.gScaleTextColor(gScale)) || "#4CAF50")
    readonly property color kpColor: kp >= 5 ? gColor : (kp >= 3 ? Qt.color(view.isDark ? "#FFEB3B" : "#5D4800") : Qt.color(view.isDark ? "#4CAF50" : "#1B5E20"))
    // Vivid variants for progress bar fills (always use bright colors)
    readonly property color gColorVivid: Qt.color(SW.gScaleColor(gScale) || "#4CAF50")
    readonly property color kpColorVivid: kp >= 5 ? gColorVivid : (kp >= 3 ? Qt.color("#FFEB3B") : Qt.color("#4CAF50"))

    // ── Collapsed header ─────────────────────────────────
    RowLayout {
        anchors {
            fill: parent
            leftMargin: 10
            rightMargin: 10
        }
        height: view.regularCardHeight
        spacing: 8
        visible: !cardItem._isArcExpanded

        WeatherIcon {
            iconInfo: view.showIconFor("spaceweather") ? view.resolveIcon("spaceweather") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("spaceweather"))
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaComponents3.Label {
            text: view.labelFor("spaceweather") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }
        PlasmaComponents3.Label {
            text: view.weatherRoot ? view.weatherRoot.spaceWeatherText() : "--"
            color: swCard.kpColor
            font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            visible: !view.isList && view._anySwVisible()
            implicitWidth: 14
            implicitHeight: 14
            Layout.alignment: Qt.AlignVCenter
            Kirigami.Icon {
                anchors.fill: parent
                source: "arrow-down"
                opacity: 0.45
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: view._swExpanded = true
            }
        }
    }

    // ── Expanded view: one dial per metric, switched with < > ──
    // Pages = the metrics enabled in the settings. The scales are
    // worked out here from spaceWeather.js; spaceWeatherGauge.js draws.
    readonly property var pages: ["gscale", "kp", "solarwind", "aurora", "bz", "xray"].filter(function (k) {
        return view._swItemVisible(k);
    })
    property int page: 0
    readonly property int safePage: Math.min(Math.max(0, page), Math.max(0, pages.length - 1))
    readonly property string curKey: pages.length > 0 ? pages[safePage] : ""

    readonly property real solarWind: sw && !isNaN(sw.solarWind) ? sw.solarWind : NaN
    readonly property real auroraPct: sw && !isNaN(sw.auroraPercent) ? sw.auroraPercent : NaN
    readonly property real bzValue: sw && !isNaN(sw.bz) ? sw.bz : NaN
    readonly property string xCls: sw ? (sw.xrayClass || "--") : "--"
    readonly property string xFull: (sw && sw.xrayClassFull && sw.xrayClassFull !== "--") ? sw.xrayClassFull : "--"

    function _col(c) {
        return String(Qt.color(c));
    }
    function _zones(spec) {
        var out = [], from = 0;
        for (var i = 0; i < spec.length; i++) {
            out.push({
                from: from,
                to: spec[i][0],
                color: spec[i][1]
            });
            from = spec[i][0];
        }
        return out;
    }
    function _ticks(spec) {
        var out = [];
        for (var i = 0; i < spec.length; i++)
            out.push({
                t: spec[i][0],
                label: spec[i][1]
            });
        return out;
    }
    // Everything one page needs: reading position, zones, ticks, texts, colours
    function _pageData(key) {
        var dark = view.isDark;
        var d = {
            kind: key,
            t: NaN,
            valueText: "--",
            bandText: "",
            title: "",
            color: view.themeTextColor,
            vivid: "#8E9BAE",
            zones: [],
            ticks: [],
            south: false,
            hint: ""
        };
        var i;
        if (key === "gscale") {
            var n = parseInt(String(gScale).substring(1), 10);
            if (isNaN(n))
                n = 0;
            n = Math.min(5, Math.max(0, n));
            var gz = [], gt = [];
            for (i = 0; i <= 5; i++) {
                gz.push([(i + 1) / 6, _col(SW.gScaleColor("G" + i) || "#4CAF50")]);
                gt.push([(i + 0.5) / 6, "G" + i]);
            }
            d.zones = _zones(gz);
            d.ticks = _ticks(gt);
            d.t = (n + 0.5) / 6;
            d.valueText = gScale;
            d.bandText = i18n(SW.gScaleDescription(gScale));
            d.title = i18n("Geomagnetic Storm");
            d.color = gColor;
            d.vivid = _col(gColorVivid);
        } else if (key === "kp") {
            d.zones = _zones([[3 / 9, "#4CAF50"], [5 / 9, "#FFEB3B"], [6 / 9, _col(SW.gScaleColor("G1"))], [7 / 9, _col(SW.gScaleColor("G2"))], [8 / 9, _col(SW.gScaleColor("G3"))], [1, _col(SW.gScaleColor("G4"))]]);
            d.ticks = _ticks([[0, "0"], [3 / 9, "3"], [5 / 9, "5"], [7 / 9, "7"], [1, "9"]]);
            d.t = isNaN(kp) ? NaN : kp / 9;
            d.valueText = isNaN(kp) ? "--" : kp.toFixed(1);
            d.bandText = isNaN(kp) ? "" : i18n(SW.kpTextLevel(kp));
            d.title = i18n("Kp Index");
            d.color = kpColor;
            d.vivid = _col(kpColorVivid);
        } else if (key === "solarwind") {
            var v = solarWind;
            d.zones = _zones([[0.5, "#4CAF50"], [0.7, "#FF9800"], [1, "#D32F2F"]]);
            d.ticks = _ticks([[0, "0"], [0.3, "300"], [0.5, "500"], [0.7, "700"], [1, "1000"]]);
            d.t = isNaN(v) ? NaN : v / 1000;
            d.valueText = isNaN(v) ? "--" : Math.round(v) + " " + i18n("km/s");
            d.bandText = isNaN(v) ? "" : i18n(SW.solarWindTextLevel(v));
            d.title = i18n("Solar Wind");
            var wv = isNaN(v) ? 0 : v;
            d.color = wv < 500 ? (dark ? "#4CAF50" : "#1B5E20") : (wv < 700 ? (dark ? "#FF9800" : "#7A3500") : (dark ? "#D32F2F" : "#7F0000"));
            d.vivid = wv < 500 ? "#4CAF50" : (wv < 700 ? "#FF9800" : "#D32F2F");
        } else if (key === "aurora") {
            var a = auroraPct;
            d.zones = _zones([[0.1, "#4CAF50"], [0.3, "#FFEB3B"], [0.7, "#FF9800"], [1, "#D32F2F"]]);
            d.ticks = _ticks([[0, "0"], [0.1, "10"], [0.3, "30"], [0.7, "70"], [1, "100"]]);
            d.t = isNaN(a) ? NaN : a / 100;
            d.valueText = isNaN(a) ? "--" : Math.round(a) + "%";
            d.bandText = isNaN(a) ? "" : i18n(SW.auroraTextLevel(a));
            d.title = i18n("Aurora Visibility");
            var av = isNaN(a) ? 0 : a;
            d.color = av < 10 ? (dark ? "#4CAF50" : "#1B5E20") : (av < 30 ? (dark ? "#FFEB3B" : "#5D4800") : (av < 70 ? (dark ? "#FF9800" : "#7A3500") : (dark ? "#D32F2F" : "#7F0000")));
            d.vivid = av < 10 ? "#4CAF50" : (av < 30 ? "#FFEB3B" : (av < 70 ? "#FF9800" : "#D32F2F"));
        } else if (key === "bz") {
            var b = bzValue;
            var active = !isNaN(b) && b < 0;
            d.zones = _zones([[0.25, "#D32F2F"], [0.5, "#FF9800"], [1, _col(view.accentViolet)]]);
            d.ticks = _ticks([[0, "-20"], [0.25, "-10"], [0.5, "0"], [0.75, "+10"], [1, "+20"]]);
            d.t = isNaN(b) ? NaN : Math.min(1, Math.max(0, (b + 20) / 40));
            d.valueText = isNaN(b) ? "--" : (b >= 0 ? "+" : "") + b.toFixed(1) + " nT";
            d.bandText = isNaN(b) ? "" : (active ? i18n("Active") : i18n("Quiet"));
            d.title = i18n("Bz (Magnetic Field)");
            d.color = active ? (dark ? "#FF9800" : "#7A3500") : view.accentViolet;
            d.vivid = active ? "#FF9800" : _col(view.accentViolet);
            d.south = active;
            d.hint = i18n("A southward field (negative Bz) lets the solar wind couple with Earth's magnetic field.");
        } else if (key === "xray") {
            var idx = ["A", "B", "C", "M", "X"].indexOf(xCls);
            var cc = ["A", "B", "C", "M", "X"];
            var xz = [], xt = [];
            for (i = 0; i < 5; i++) {
                xz.push([(i + 1) / 5, _col(SW.xrayClassColor(cc[i]))]);
                xt.push([(i + 0.5) / 5, cc[i]]);
            }
            d.zones = _zones(xz);
            d.ticks = _ticks(xt);
            if (idx >= 0) {
                // each class is a decade: C1.0 .. C9.9 fills one fifth of the scale
                var m = /^[ABCMX]\s*([0-9]+(\.[0-9]+)?)/.exec(xFull);
                var frac = m ? Math.min(0.999, Math.max(0, Math.log(parseFloat(m[1])) / Math.LN10)) : 0.5;
                d.t = (idx + frac) / 5;
            }
            d.valueText = xFull;
            d.bandText = idx < 0 ? "" : (idx <= 1 ? i18n("Quiet") : (idx === 2 ? i18n("Minor") : i18n("Flare Warning")));
            d.title = i18n("X-ray Flare Class");
            d.color = Qt.color(dark ? SW.xrayClassColor(xCls) : SW.xrayClassTextColor(xCls));
            d.vivid = _col(SW.xrayClassColor(xCls));
        }
        return d;
    }
    readonly property var pd: _pageData(curKey)

    ExpandedGauge {
        visible: cardItem._isArcExpanded
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: view.labelFor("spaceweather")
        iconInfo: view.showIconFor("spaceweather") ? view.resolveIcon("spaceweather") : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(view.accentFor("spaceweather"))
        valueText: swCard.pd.valueText
        valueColor: view.valueColor
        bandText: swCard.pd.bandText
        bandColor: swCard.pd.color
        subText: swCard.pd.title
        subColor: view.themeTextColor
        pageCount: swCard.pages.length
        pageIndex: swCard.safePage
        onPreviousRequested: swCard.page = swCard.safePage - 1
        onNextRequested: swCard.page = swCard.safePage + 1
        onPageSelected: function (i) {
            swCard.page = i;
        }
        infoText: (swCard.pd.hint.length > 0 ? swCard.pd.hint + "<br>" : "") + i18n("Provider:") + " NOAA SWPC (swpc.noaa.gov)"
        infoWidth: 280
        paintKey: swCard.curKey + "|" + swCard.pd.t + "|" + swCard.pd.vivid + "|" + swCard.pd.south + "|" + view.isDark + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            SwGauge.draw(ctx, w, h, {
                kind: swCard.curKey,
                t: swCard.pd.t,
                bandColor: swCard.pd.vivid,
                zones: swCard.pd.zones,
                ticks: swCard.pd.ticks,
                south: swCard.pd.south,
                isDark: view.isDark,
                text: String(view.themeTextColor)
            });
        }
        onCollapseRequested: view._swExpanded = false
    }
}
