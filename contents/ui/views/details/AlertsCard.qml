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
 * AlertsCard.qml - Weather-alerts card (cards mode, expandable, one page per alert)
 *
 * Was an inline block of DetailsView.qml; moved here unchanged except for the scope it used to inherit:
 *   view      the DetailsView (was `root`)
 *   cardItem  the card delegate this item sits in (was `card`)
 *   view.wiFontLoader  the weather-icon font loader (was `wiFont`)
 */
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import "../../js/gauges/alertGauge.js" as AlertGauge
import "../../components"

Item {
    id: alertsCard
    required property var view
    required property var cardItem

    anchors.fill: parent
    clip: true

    readonly property var alerts: view.weatherRoot ? (view.weatherRoot.weatherAlerts || []) : []
    readonly property bool hasMultiple: alerts.length > 1
    // No alerts at all: a compact "None" row that expands to the "all clear" view
    readonly property bool clear: alerts.length === 0

    // todayAlerts/activeAlerts/futureAlerts compare each alert's
    // onset/expires against new Date() ("now"). new Date() is not a
    // QML dependency, so as readonly bindings these only re-evaluate
    // when `alerts` itself changes (a fresh API fetch) - not when
    // wall-clock time actually crosses an alert's onset or expiry.
    // Same bug as suntimesCard._isNight; same fix: plain properties,
    // recomputed on a timer and whenever `alerts` changes.
    property var todayAlerts: []
    property var activeAlerts: []
    property var futureAlerts: []
    readonly property int safeIndex: Math.min(Math.max(0, view._currentAlertIndex), Math.max(0, todayAlerts.length - 1))
    readonly property bool todayHasMultiple: todayAlerts.length > 1

    // All alerts sorted by onset date (for expanded view).
    // Only depends on `alerts` (no "now" comparison), so this one
    // was never affected by the staleness bug above.
    readonly property var sortedAlerts: {
        var copy = alerts.slice();
        copy.sort(function (a, b) {
            var da = a.onset ? new Date(a.onset).getTime() : 0;
            var db = b.onset ? new Date(b.onset).getTime() : 0;
            return da - db;
        });
        return copy;
    }

    function _updateAlertWindows() {
        var now = new Date();

        // Alerts active right now (onset <= now <= expires)
        var current = [];
        for (var i = 0; i < alerts.length; i++) {
            var a = alerts[i];
            var onset = a.onset ? new Date(a.onset) : null;
            var expires = a.expires ? new Date(a.expires) : null;
            var started = !onset || onset <= now;
            var notExpired = !expires || expires >= now;
            if (started && notExpired)
                current.push(a);
        }

        // todayAlerts: the active set, or (if none active yet) the
        // earliest-future one
        var today = current.slice();
        if (today.length === 0 && alerts.length > 0) {
            var best = alerts[0];
            for (var j = 1; j < alerts.length; j++) {
                if (alerts[j].onset && (!best.onset || alerts[j].onset < best.onset))
                    best = alerts[j];
            }
            today.push(best);
        }

        // activeAlerts: the same active set, sorted by onset
        var active = current.slice();
        active.sort(function (a, b) {
            var da = a.onset ? new Date(a.onset).getTime() : 0;
            var db = b.onset ? new Date(b.onset).getTime() : 0;
            return da - db;
        });

        // futureAlerts: onset strictly in the future, sorted by onset
        var future = [];
        for (var k = 0; k < alerts.length; k++) {
            var af = alerts[k];
            var onsetF = af.onset ? new Date(af.onset) : null;
            if (onsetF && onsetF > now)
                future.push(af);
        }
        future.sort(function (a, b) {
            return new Date(a.onset).getTime() - new Date(b.onset).getTime();
        });

        todayAlerts = today;
        activeAlerts = active;
        futureAlerts = future;
    }

    Component.onCompleted: _updateAlertWindows()
    onAlertsChanged: _updateAlertWindows()
    Timer {
        interval: 60000
        running: alertsCard.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: alertsCard._updateAlertWindows()
    }

    // Map MeteoAlarm awareness_type number to Weather Icons glyph
    // 1=Wind, 2=Snow/Ice, 3=Thunderstorm, 4=Fog,
    // 5=High temp, 6=Low temp, 7=Coastal, 8=Fire,
    // 9=Avalanche, 10=Rain, 11=Flooding, 12=Rain-Flood
    function alertTypeIcon(typeNum) {
        return view.weatherRoot ? view.weatherRoot.alertTypeGlyph(typeNum) : "\uf0ce";
    }
    function alertColorText(c) {
        c = (c || "").toLowerCase();
        if (c === "yellow")
            return view.isDark ? "#ffc107" : "#9a7b00";
        if (c === "orange")
            return view.isDark ? "#ff8c00" : "#c04000";
        if (c === "red")
            return view.isDark ? "#ff4444" : "#cc0000";
        return view.themeTextColor;
    }
    // Map alert source string to a clickable provider link
    function alertProviderLink(src) {
        src = (src || "").trim();
        if (src === "NWS")
            return "<a href='https://www.weather.gov/'>NOAA NWS</a>";
        if (src === "MET Norway")
            return "<a href='https://www.met.no/'>MET Norway</a>";
        if (src === "MeteoAlarm")
            return "<a href='https://www.meteoalarm.org/'>EUMETNET MeteoAlarm</a>";
        if (src === "PirateWeather")
            return "<a href='https://pirateweather.net/'>Pirate Weather</a>";
        if (src === "VisualCrossing")
            return "<a href='https://www.visualcrossing.com/'>Visual Crossing</a>";
        if (src === "WeatherAPI")
            return "<a href='https://www.weatherapi.com/'>WeatherAPI.com</a>";
        if (src === "LibreWXR")
            return "<a href='https://librewxr.net/'>LibreWXR</a>";
        if (src === "FOSS Public Alert Server")
            return "<a href='https://alerts.kde.org/'>FOSS Public Alert Server</a>";
        // Unknown source - show as plain text
        if (src.length > 0)
            return src;
        return "<a href='https://www.meteoalarm.org/'>EUMETNET MeteoAlarm</a>";
    }
    // Uses the selected date and time formats for both endpoints.
    function alertTimeRange(a) {
        if (!a)
            return "";
        var f = a.onset || a.effective ? new Date(a.onset || a.effective) : null;
        var t = a.expires ? new Date(a.expires) : null;
        if (f && isNaN(f.getTime()))
            f = null;
        if (t && isNaN(t.getTime()))
            t = null;
        var wr = view.weatherRoot;
        function dt(d) {
            return wr ? (wr.formatDateObj(d, false) + ", " + wr.formatTimeObj(d)) : Qt.formatDateTime(d, "MMM d, hh:mm");
        }
        function tm(d) {
            return wr ? wr.formatTimeObj(d) : Qt.formatTime(d, "hh:mm");
        }
        if (f && t)
            return f.toDateString() === t.toDateString() ? (dt(f) + " \u2013 " + tm(t)) : (dt(f) + " \u2013 " + dt(t));
        if (f)
            return dt(f);
        if (t)
            return i18n("Until") + " " + dt(t);
        return "";
    }
    function formatAlertDateTime(iso) {
        if (!iso)
            return "";
        var d = new Date(iso);
        if (isNaN(d.getTime()))
            return "";
        return view.weatherRoot ? (view.weatherRoot.formatDateObj(d, false) + ", " + view.weatherRoot.formatTimeObj(d)) : Qt.formatDateTime(d, "MMM d, hh:mm");
    }
    function alertTooltipTitle(a) {
        var town = (Plasmoid.configuration.locationName || "").split(",")[0].trim();
        var area = a ? (a.area || "") : "";
        if (town && area)
            return town + ", " + area;
        return town || area;
    }
    function _formatNwsDescription(desc) {
        if (!desc)
            return "";
        var text = desc.replace(/\r?\n/g, "<br>");
        text = text.replace(/\*\s+WHAT\s*\.{3}/gi, "<br><b>WHAT:</b> ");
        text = text.replace(/\*\s+WHERE\s*\.{3}/gi, "<br><b>WHERE:</b> ");
        text = text.replace(/\*\s+WHEN\s*\.{3}/gi, "<br><b>WHEN:</b> ");
        text = text.replace(/\*\s+IMPACTS?\s*\.{3}/gi, "<br><b>IMPACTS:</b> ");
        text = text.replace(/\*\s+ADDITIONAL\s+DETAILS\s*\.{3}/gi, "<br><b>ADDITIONAL DETAILS:</b> ");
        text = text.replace(/\*\s+HAZARD\s*\.{3}/gi, "<br><b>HAZARD:</b> ");
        text = text.replace(/\*\s+SOURCE\s*\.{3}/gi, "<br><b>SOURCE:</b> ");
        text = text.replace(/\*\s+IMPACT\s*\.{3}/gi, "<br><b>IMPACT:</b> ");
        text = text.replace(/\*\s+PRECAUTIONARY\/PREPAREDNESS\s+ACTIONS\s*\.{3}/gi, "<br><b>PRECAUTIONARY ACTIONS:</b> ");
        text = text.replace(/(<br>\s*){3,}/g, "<br><br>");
        text = text.replace(/^(<br>)+/, "");
        return text;
    }
    function alertTooltipSub(a) {
        var lines = [];
        if (a.headline)
            lines.push("<b>" + i18n("Headline") + ":</b> " + a.headline);
        if (a.description) {
            if (a.source === "NWS")
                lines.push("<b>" + i18n("Description") + ":</b><br>" + _formatNwsDescription(a.description));
            else
                lines.push("<b>" + i18n("Description") + ":</b><br>" + a.description);
        }
        if (a.effective)
            lines.push("<b>" + i18n("Effective") + ":</b> " + formatAlertDateTime(a.effective));
        if (a.expires)
            lines.push("<b>" + i18n("Expires") + ":</b> " + formatAlertDateTime(a.expires));
        if (a.instruction)
            lines.push("<b>" + i18n("Instruction") + ":</b><br>" + a.instruction);
        if (a.source || a.senderName)
            lines.push("<b>" + i18n("Provider") + ":</b> " + alertProviderLink(a.source));
        if (a.web)
            lines.push("<b>" + i18n("Website") + ":</b> <a href='" + a.web + "'>" + a.web + "</a>");
        return lines.join("<br>");
    }

    // ── No alerts: compact row (expands to the "all clear" view) ──
    RowLayout {
        anchors {
            fill: parent
            leftMargin: 10
            rightMargin: 10
        }
        spacing: 8
        visible: alertsCard.clear && !alertsCard.open

        WeatherIcon {
            iconInfo: view.showIconFor("alerts") ? view.resolveIcon("alerts") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("alerts"))
            Layout.alignment: Qt.AlignVCenter
        }
        Label {
            text: view.labelFor("alerts") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }
        Label {
            text: view.weatherRoot ? view.weatherRoot.alertsText() : "--"
            color: view.valueColor
            font: view.weatherRoot ? view.weatherRoot.wf(13, true) : Qt.font({
                bold: true
            })
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            visible: !view.isList
            implicitWidth: 14
            implicitHeight: 14
            Layout.alignment: Qt.AlignVCenter
            Kirigami.Icon {
                anchors.fill: parent
                source: "arrow-down"
                opacity: 0.45
            }
        }
    }
    MouseArea {
        anchors.fill: parent
        visible: alertsCard.clear && !alertsCard.open && !view.isList
        cursorShape: Qt.PointingHandCursor
        onClicked: view._alertsExpanded = true
    }

    // ── Single alert ────────────────────────────────────────
    RowLayout {
        anchors {
            fill: parent
            leftMargin: 10
            rightMargin: 10
        }
        spacing: 8
        visible: !alertsCard.hasMultiple && !alertsCard.clear && !alertsCard.open

        WeatherIcon {
            iconInfo: view.showIconFor("alerts") ? view.resolveIcon("alerts") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("alerts"))
            Layout.alignment: Qt.AlignVCenter
        }
        Label {
            text: view.labelFor("alerts") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }
        Item {
            Layout.fillWidth: true
        }
        Text {
            text: alertsCard.alerts.length > 0 ? alertsCard.alertTypeIcon(alertsCard.alerts[0].awarenessType || 0) : ""
            font.family: view.wiFontLoader.status === FontLoader.Ready ? view.wiFontLoader.font.family : ""
            font.pixelSize: 14
            color: alertsCard.alerts.length > 0 ? alertsCard.alertColorText(alertsCard.alerts[0].color) : "#999"
            Layout.alignment: Qt.AlignVCenter
        }
        Label {
            text: alertsCard.alerts.length > 0 ? (alertsCard.alerts[0].displayName || alertsCard.alerts[0].headline || "") : ""
            color: alertsCard.alerts.length > 0 ? alertsCard.alertColorText(alertsCard.alerts[0].color) : view.themeTextColor
            font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
            elide: Text.ElideRight
            Layout.alignment: Qt.AlignVCenter
        }
        PlasmaCore.ToolTipArea {
            Layout.preferredWidth: 26
            Layout.preferredHeight: 26
            Layout.alignment: Qt.AlignVCenter
            active: true
            mainItem: ColumnLayout {
                width: 380
                spacing: 6
                Label {
                    text: alertsCard.alerts.length > 0 ? alertsCard.alertTooltipTitle(alertsCard.alerts[0]) : ""
                    font.bold: true
                    wrapMode: Text.Wrap
                    width: parent.width
                    Layout.fillWidth: true
                }
                Label {
                    text: alertsCard.alerts.length > 0 ? alertsCard.alertTooltipSub(alertsCard.alerts[0]) : ""
                    textFormat: Text.RichText
                    wrapMode: Text.Wrap
                    width: parent.width
                    Layout.fillWidth: true
                }
            }
            Kirigami.Icon {
                anchors.centerIn: parent
                width: 18
                height: 18
                source: "help-about"
            }
        }

        // Expand chevron (cards mode)
        Item {
            visible: !view.isList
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
                anchors.margins: -6
                cursorShape: Qt.PointingHandCursor
                onClicked: view._alertsExpanded = true
            }
        }
    }

    // ── Collapsed header (multiple alerts) ───────────────
    RowLayout {
        id: alertsHeader
        visible: alertsCard.hasMultiple && !alertsCard.open
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            leftMargin: 10
            rightMargin: 10
        }
        height: alertsCard.open ? 0 : view.regularCardHeight
        spacing: 8

        WeatherIcon {
            iconInfo: view.showIconFor("alerts") ? view.resolveIcon("alerts") : null
            iconSize: view.iconSize
            iconColor: view.iconColorFor(view.accentFor("alerts"))
            Layout.alignment: Qt.AlignVCenter
        }
        Label {
            text: view.labelFor("alerts") + ":"
            color: view.themeTextColor
            opacity: 0.55
            font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
            Layout.alignment: Qt.AlignVCenter
        }

        // Left arrow (only when multiple today alerts)
        Item {
            visible: alertsCard.todayHasMultiple
            implicitWidth: 16
            implicitHeight: 16
            Layout.alignment: Qt.AlignVCenter
            opacity: alertsCard.safeIndex > 0 ? 0.75 : 0.20
            Kirigami.Icon {
                anchors.fill: parent
                source: "arrow-left"
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                enabled: alertsCard.safeIndex > 0
                onClicked: view._currentAlertIndex = alertsCard.safeIndex - 1
            }
        }

        // Icon for the currently displayed warning
        Text {
            text: {
                var a = alertsCard.todayAlerts[alertsCard.safeIndex];
                return a ? alertsCard.alertTypeIcon(a.awarenessType || 0) : "";
            }
            font.family: view.wiFontLoader.status === FontLoader.Ready ? view.wiFontLoader.font.family : ""
            font.pixelSize: 14
            color: {
                var a = alertsCard.todayAlerts[alertsCard.safeIndex];
                return a ? alertsCard.alertColorText(a.color) : "#999";
            }
            Layout.alignment: Qt.AlignVCenter
        }
        Label {
            text: {
                var a = alertsCard.todayAlerts[alertsCard.safeIndex];
                return a ? (a.displayName || a.headline || "") : "";
            }
            color: {
                var a = alertsCard.todayAlerts[alertsCard.safeIndex];
                return a ? alertsCard.alertColorText(a.color) : view.themeTextColor;
            }
            font: view.weatherRoot ? view.weatherRoot.wf(11, true) : Qt.font({
                bold: true
            })
            elide: Text.ElideRight
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
        }

        // Right arrow (only when multiple today alerts)
        Item {
            visible: alertsCard.todayHasMultiple
            implicitWidth: 16
            implicitHeight: 16
            Layout.alignment: Qt.AlignVCenter
            opacity: alertsCard.safeIndex < alertsCard.todayAlerts.length - 1 ? 0.75 : 0.20
            Kirigami.Icon {
                anchors.fill: parent
                source: "arrow-right"
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                enabled: alertsCard.safeIndex < alertsCard.todayAlerts.length - 1
                onClicked: view._currentAlertIndex = alertsCard.safeIndex + 1
            }
        }

        // Info tooltip for current alert
        PlasmaCore.ToolTipArea {
            Layout.preferredWidth: 26
            Layout.preferredHeight: 26
            Layout.alignment: Qt.AlignVCenter
            active: true
            mainItem: ColumnLayout {
                width: 380
                spacing: 6
                Label {
                    text: {
                        var a = alertsCard.todayAlerts[alertsCard.safeIndex];
                        return alertsCard.alertTooltipTitle(a);
                    }
                    font: view.weatherRoot ? view.weatherRoot.wf(12, true) : Qt.font({
                        bold: true
                    })
                    wrapMode: Text.Wrap
                    width: parent.width
                    Layout.fillWidth: true
                }
                Label {
                    text: {
                        var a = alertsCard.todayAlerts[alertsCard.safeIndex];
                        return a ? alertsCard.alertTooltipSub(a) : "";
                    }
                    font: view.weatherRoot ? view.weatherRoot.wf(11, false) : Qt.font({})
                    textFormat: Text.RichText
                    wrapMode: Text.Wrap
                    width: parent.width
                    Layout.fillWidth: true
                }
            }
            Kirigami.Icon {
                anchors.centerIn: parent
                width: 18
                height: 18
                source: "help-about"
            }
        }

        // Expand chevron
        Item {
            visible: !view.isList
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
                onClicked: view._alertsExpanded = true
            }
        }
    }

    // ── Expanded view: severity dial + hazard scene, switched with < > ──
    // One page per alert: the ones in force first, then the upcoming
    // ones (the order the old list used). One alert = one page, no pager.
    readonly property bool open: !view.isList && cardItem._isArcExpanded
    readonly property var pages: {
        var p = alertsCard.activeAlerts.concat(alertsCard.futureAlerts);
        return p.length > 0 ? p : alertsCard.todayAlerts;
    }
    property int page: 0
    readonly property int safePage: Math.min(Math.max(0, page), Math.max(0, pages.length - 1))
    readonly property var cur: pages.length > 0 ? pages[safePage] : null
    readonly property string curColor: cur ? (cur.color || "") : ""
    readonly property var curInfo: AlertGauge.info(curColor)
    readonly property var levelLabels: [i18n("Yellow"), i18n("Orange"), i18n("Red")]
    readonly property color clearColor: view.isDark ? "#4CAF50" : "#2E7D32"

    ExpandedGauge {
        visible: alertsCard.open
        anchors.fill: parent
        weatherRoot: view.weatherRoot
        title: view.labelFor("alerts")
        iconInfo: view.showIconFor("alerts") ? view.resolveIcon("alerts") : null
        iconSize: view.iconSize
        iconColor: view.iconColorFor(alertsCard.clear ? alertsCard.clearColor : alertsCard.curInfo.color)
        valueText: alertsCard.clear ? i18n("No active alerts") : (alertsCard.cur ? (alertsCard.cur.displayName || alertsCard.cur.headline || "--") : "--")
        valueColor: alertsCard.clear ? view.valueColor : alertsCard.alertColorText(alertsCard.curColor)
        bandText: alertsCard.clear ? i18n("All clear") : ""
        bandColor: alertsCard.clear ? alertsCard.clearColor : alertsCard.alertColorText(alertsCard.curColor)
        subText: alertsCard.clear ? i18n("No warnings in effect") : (alertsCard.cur ? alertsCard.alertTimeRange(alertsCard.cur) : "")
        subColor: view.themeTextColor
        infoNextToValue: true
        overlayMaxWidth: 240
        pageCount: alertsCard.pages.length
        pageIndex: alertsCard.safePage
        onPreviousRequested: alertsCard.page = alertsCard.safePage - 1
        onNextRequested: alertsCard.page = alertsCard.safePage + 1
        onPageSelected: function (i) {
            alertsCard.page = i;
        }
        infoTitle: alertsCard.cur ? alertsCard.alertTooltipTitle(alertsCard.cur) : ""
        infoText: alertsCard.cur ? alertsCard.alertTooltipSub(alertsCard.cur) : ""
        infoWidth: 380
        paintKey: alertsCard.clear + "|" + alertsCard.safePage + "|" + alertsCard.pages.length + "|" + alertsCard.curColor + "|" + (alertsCard.cur ? (alertsCard.cur.awarenessType || 0) : 0) + "|" + view.isDark + "|" + view.themeTextColor
        onDraw: function (ctx, w, h) {
            AlertGauge.draw(ctx, w, h, {
                clear: alertsCard.clear,
                okLabel: i18n("Clear"),
                color: alertsCard.curColor,
                type: alertsCard.cur ? (alertsCard.cur.awarenessType || 0) : 0,
                labels: alertsCard.levelLabels,
                isDark: view.isDark,
                text: String(view.themeTextColor)
            });
        }
        onCollapseRequested: view._alertsExpanded = false
    }
}
