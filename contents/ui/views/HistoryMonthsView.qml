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

/**
 * HistoryMonthsView.qml - History > Months: the latest five years as a grid of
 * years × months, and one month compared across them.
 *
 * A cell is a month's temperature, precipitation or snow total, wind, sunshine
 * hours, humidity, pressure or cloud cover; a click on a month shows it year by year underneath. The
 * maths is providers/historyCompare.js, the data the same whole-year requests
 * as History > Compare (so the two share the cache).
 */
import QtQuick
import org.kde.plasma.components as PlasmaComponents3
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

import "../providers/openMeteoHistory.js" as H
import "../providers/historyCompare.js" as C
import "../components/history"
import "forecast"
import "../store"

Item {
    id: months

    property var weatherRoot
    /** The HistoryView this sits in. */
    property var hview

    property string metric: "temperature"     // see C.METRICS
    property string tempField: "meanC"        // meanC | maxC | minC | apparentMaxC
    property string windField: "windKmh"      // windKmh | gustKmh
    property int selectedMonth: 0             // 1-12; 0 until data is there

    readonly property var years: C.gridYears(archive.southern, archive.latest)
    readonly property alias status: archive.status
    readonly property alias shown: archive.shown

    HistoryYearsLoader {
        id: archive
        weatherRoot: months.weatherRoot
        periodId: "year"
        years: months.years
        onReplaced: {
            if (months.selectedMonth === 0)
                months._pickMonth();
            months._replay();
        }
    }

    readonly property string _field: {
        switch (metric) {
        case "temperature":
            return tempField;
        case "rain":
            return "precipMm";
        case "snow":
            return "snowCm";
        case "wind":
            return windField;
        case "sun":
            return "sunshineSec";
        case "humidity":
            return "humidity";
        case "pressure":
            return "pressureHpa";
        }
        return "cloudPercent";
    }
    readonly property string _valueKind: ({
            temperature: "temp",
            rain: "precip",
            snow: "snow",
            wind: "wind",
            sun: "hours",
            humidity: "percent",
            pressure: "pressure",
            cloud: "percent"
        })[metric]
    readonly property bool _isTotal: metric === "rain" || metric === "snow" || metric === "sun"
    // No zero to start a bar at: these are dots between the lowest and the highest.
    readonly property bool _dots: metric === "temperature" || metric === "pressure"
    // How the days of a month become one number.
    readonly property string _how: _isTotal ? "sum" : (metric === "wind" && windField === "gustKmh" ? "max" : "avg")

    readonly property var grid: shown ? C.monthGrid(shown.years, shown.days, _field, _how, shown.latest) : null
    readonly property var across: shown && selectedMonth > 0 ? C.monthAcross(shown.years, shown.days, selectedMonth, _field, _how, shown.latest) : null
    readonly property bool _hasData: !!grid && isFinite(grid.max)

    // Opens on the newest month that is over.
    function _pickMonth() {
        var d = archive.shown;
        var until = C.unfinishedUntil(d.years[0], d.days[0], d.latest);
        var month = until !== "" ? parseInt(until.substring(5, 7), 10) : 12;
        if (until !== "" && month > 1 && parseInt(until.substring(8, 10), 10) < C.daysInMonth(d.years[0], month))
            month--;
        selectedMonth = month;
    }

    // ── Colours ───────────────────────────────────────────────────────────
    readonly property bool _dark: Kirigami.Theme.backgroundColor.hslLightness < 0.5
    readonly property var _yearColors: C.yearColors(_dark)
    readonly property color _accent: _yearColors[0]
    readonly property color _muted: Qt.alpha(Kirigami.Theme.textColor, 0.35)

    /** The stronger the colour, the more of it; temperature runs from blue to orange. */
    function _cellColor(v) {
        if (!isFinite(v))
            return Qt.alpha(Kirigami.Theme.textColor, 0.04);
        var span = grid.max - grid.min;
        var t = span > 0 ? (v - grid.min) / span : 0.5;
        if (metric === "temperature")
            return Qt.alpha(t < 0.5 ? _yearColors[1] : _yearColors[0], 0.08 + Math.abs(t - 0.5) * 0.9);
        var hue = _yearColors[2];
        if (metric === "rain" || metric === "snow")
            hue = _yearColors[1];
        else if (metric === "sun")
            hue = _yearColors[3];
        else if (metric === "pressure")
            hue = _yearColors[4];
        else if (metric === "cloud")
            hue = Kirigami.Theme.textColor;
        return Qt.alpha(hue, 0.08 + t * (metric === "cloud" ? 0.28 : 0.48));
    }

    // ── Texts ─────────────────────────────────────────────────────────────
    function _valueText(v) {
        return hview._quantity(v, _valueKind);
    }

    /** A number for a cell: the unit is in the heading. */
    function _cellText(v) {
        return hview._quantityShort(v, _valueKind);
    }

    readonly property string _unit: hview ? hview._unitOf(_valueKind) : ""

    readonly property string _title: {
        switch (metric) {
        case "temperature":
            if (tempField === "apparentMaxC")
                return i18n("Average feels-like high per month");
            return tempField === "meanC" ? i18n("Average temperature per month") : (tempField === "maxC" ? i18n("Average daily high per month") : i18n("Average daily low per month"));
        case "rain":
            return i18n("Precipitation per month · %1", _unit);
        case "snow":
            return i18n("Snowfall per month · %1", _unit);
        case "wind":
            return windField === "windKmh" ? i18n("Daily strongest wind, monthly average · %1", _unit) : i18n("Strongest gust of the month · %1", _unit);
        case "sun":
            return i18n("Sunshine per month · %1", _unit);
        case "humidity":
            return i18n("Average humidity per month");
        case "pressure":
            return i18n("Average pressure per month · %1", _unit);
        }
        return i18n("Average cloud cover per month");
    }

    // The switch beside the heading (temperature and wind only).
    readonly property var _variants: {
        if (metric === "temperature")
            return [
                {
                    label: i18n("Average"),
                    on: tempField === "meanC",
                    key: "meanC"
                },
                {
                    label: i18n("High"),
                    on: tempField === "maxC",
                    key: "maxC"
                },
                {
                    label: i18n("Low"),
                    on: tempField === "minC",
                    key: "minC"
                },
                {
                    label: i18n("Feels like"),
                    on: tempField === "apparentMaxC",
                    key: "apparentMaxC"
                }
            ];
        if (metric === "wind")
            return [
                {
                    label: i18n("Wind"),
                    on: windField === "windKmh",
                    key: "windKmh"
                },
                {
                    label: i18n("Gusts"),
                    on: windField === "gustKmh",
                    key: "gustKmh"
                }
            ];
        return [];
    }

    function _pickVariant(key) {
        if (metric === "temperature")
            tempField = key;
        else
            windField = key;
    }

    function _shortDate(iso) {
        return H.isIso(iso) ? H.parseIso(iso).toLocaleDateString(Qt.locale(), "d MMM") : "--";
    }

    // The line under the bars: the newest year against the others.
    readonly property string _verdict: {
        if (!across || !shown)
            return "";
        var list = shown.years;
        var year = String(list[0]);
        if (!isFinite(across.values[0]))
            return i18n("No data for this month in %1 yet.", year);
        if (!isFinite(across.difference))
            return "";
        var span = list[list.length - 1] + "–" + list[1];
        var average = _valueText(across.average);
        var amount = hview._gap(across.difference, _valueKind);
        if (amount === "")
            return i18n("%1 was about the same as %2 (average %3).", year, span, average);
        var more = across.difference > 0;
        switch (metric) {
        case "temperature":
            return more ? i18n("%1 was %2 warmer than %3 (average %4).", year, amount, span, average) : i18n("%1 was %2 colder than %3 (average %4).", year, amount, span, average);
        case "rain":
            return more ? i18n("%1 was %2 wetter than %3 (average %4).", year, amount, span, average) : i18n("%1 was %2 drier than %3 (average %4).", year, amount, span, average);
        case "snow":
            return more ? i18n("%1 had %2 more snow than %3 (average %4).", year, amount, span, average) : i18n("%1 had %2 less snow than %3 (average %4).", year, amount, span, average);
        case "wind":
            return more ? i18n("%1 was %2 windier than %3 (average %4).", year, amount, span, average) : i18n("%1 was %2 calmer than %3 (average %4).", year, amount, span, average);
        case "sun":
            return more ? i18n("%1 had %2 more sunshine than %3 (average %4).", year, amount, span, average) : i18n("%1 had %2 less sunshine than %3 (average %4).", year, amount, span, average);
        case "humidity":
            return more ? i18n("%1 was %2 more humid than %3 (average %4).", year, amount, span, average) : i18n("%1 was %2 less humid than %3 (average %4).", year, amount, span, average);
        case "pressure":
            return more ? i18n("%1 had %2 higher pressure than %3 (average %4).", year, amount, span, average) : i18n("%1 had %2 lower pressure than %3 (average %4).", year, amount, span, average);
        }
        return more ? i18n("%1 was %2 cloudier than %3 (average %4).", year, amount, span, average) : i18n("%1 was %2 clearer than %3 (average %4).", year, amount, span, average);
    }

    // What the info button tells.
    readonly property string _info: {
        var notes = [i18n("Each cell is one month of one year, for the latest %1 years. Click a month to compare it across them.", C.GRID_YEARS)];
        if (grid && grid.until !== "")
            notes.push(i18n("* %1 is not over yet: its data ends on %2, and that month is compared up to the same day in every year.", String(shown.years[0]), _shortDate(grid.until)));
        notes.push(i18n("Historical values are reanalysis data on a roughly 10 km grid, so they can differ from nearby station readings."));
        return notes.join("\n\n");
    }

    /** The grid as one flat list of cells, row after row. */
    readonly property var _cells: {
        if (!_hasData)
            return [];
        var out = [
            {
                type: "corner",
                text: ""
            }
        ];
        for (var m = 1; m <= 12; ++m)
            out.push({
                type: "month",
                month: m,
                text: Qt.locale().standaloneMonthName(m - 1, Locale.NarrowFormat)
            });
        out.push({
            type: "head",
            text: _isTotal ? i18nc("@title:column sum of the year", "Total") : i18nc("@title:column the whole year", "Year")
        });
        for (var r = 0; r < grid.rows.length; ++r) {
            var row = grid.rows[r];
            out.push({
                type: "year",
                text: String(row.year),
                row: r
            });
            for (var k = 0; k < 12; ++k)
                out.push({
                    type: "cell",
                    month: k + 1,
                    row: r,
                    value: row.values[k],
                    text: _cellText(row.values[k]) + (row.partial[k] ? "*" : "")
                });
            out.push({
                type: "total",
                row: r,
                text: _cellText(row.total) + (row.totalPartial ? "*" : "")
            });
        }
        return out;
    }

    // ── Loading (the data part is HistoryYearsLoader) ─────────────────────
    function reload() {
        archive.reload();
    }
    function reloadIfStale() {
        archive.reloadIfStale();
    }

    // ── Entrance ──────────────────────────────────────────────────────────
    property real _grow: 1
    NumberAnimation {
        id: growAnim
        target: months
        property: "_grow"
        from: 0
        to: 1
        duration: 450
        easing.type: Easing.OutCubic
    }
    function _growBars() {
        if (hview.animationsEnabled)
            growAnim.restart();
    }
    function _replay() {
        gridStage.start(true, hview.animationsEnabled);
        detailStage.start(true, hview.animationsEnabled);
        _growBars();
    }
    onMetricChanged: _replay()
    onSelectedMonthChanged: _growBars()

    // (the metric is the one Compare uses, so switching between the two keeps it)
    Component.onCompleted: {
        var m = Cfg.of(Plasmoid.id).historyCompareMetric;
        if (C.METRICS.indexOf(m) >= 0)
            metric = m;
        archive.load(false);
    }

    function _setMetric(value) {
        metric = value;
        Cfg.of(Plasmoid.id).historyCompareMetric = value;
    }

    // ══════════════════════════════════════════════════════════════════════
    // UI
    // ══════════════════════════════════════════════════════════════════════
    Kirigami.PlaceholderMessage {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 2
        visible: !archive.hasLocation
        text: i18n("Select a location to see its weather history")
        icon.name: "mark-location"
    }

    Flickable {
        id: flick
        anchors.fill: parent
        visible: archive.hasLocation
        clip: true
        contentWidth: width
        contentHeight: column.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        onContentHeightChanged: returnToBounds()

        PlasmaComponents3.ScrollBar.vertical: PlasmaComponents3.ScrollBar {
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }

        ColumnLayout {
            id: column
            width: Math.max(0, flick.width - 24)
            spacing: 8

            HistoryMetricTabs {
                Layout.fillWidth: true
                hview: months.hview
                currentKey: months.metric
                info: months._info
                onActivated: function (key) {
                    months._setMetric(key);
                }
            }

            PlasmaComponents3.BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                visible: months.status === "loading" && !months.shown
                running: visible
            }

            Kirigami.PlaceholderMessage {
                Layout.fillWidth: true
                visible: months.status === "error"
                icon.name: "dialog-warning"
                text: months.hview._errorMessage(archive.errorStatus, archive.errorText)
                helpfulAction: Kirigami.Action {
                    icon.name: "view-refresh"
                    text: i18n("Try again")
                    onTriggered: months.reload()
                }
            }

            Kirigami.PlaceholderMessage {
                Layout.fillWidth: true
                visible: months.status === "ok" && !months._hasData
                icon.name: "weather-none-available"
                text: i18n("No data is available for this period yet. The most recent days can take up to about five days to appear.")
            }

            // ── Grid ──────────────────────────────────────────────────
            Rectangle {
                Layout.fillWidth: true
                visible: months._hasData
                implicitHeight: gridColumn.implicitHeight + 16
                radius: 8
                color: Qt.alpha(Kirigami.Theme.textColor, 0.05)
                opacity: gridStage.progress * (months.status === "loading" ? 0.5 : 1)

                CardEntrance {
                    id: gridStage
                    duration: months.hview._motionMs
                }

                ColumnLayout {
                    id: gridColumn
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 8
                    }
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 2
                        PlasmaComponents3.Label {
                            Layout.fillWidth: true
                            text: months._title
                            wrapMode: Text.WordWrap
                            font: months.hview._f(11, true)
                        }
                        Repeater {
                            model: months._variants
                            delegate: PlasmaComponents3.ToolButton {
                                required property var modelData
                                text: modelData.label
                                font: months.hview._f(9, false)
                                checkable: true
                                autoExclusive: true
                                checked: modelData.on
                                onClicked: months._pickVariant(modelData.key)
                            }
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 14
                        columnSpacing: 2
                        rowSpacing: 2

                        Repeater {
                            model: months._cells
                            delegate: Rectangle {
                                id: cell
                                required property var modelData
                                readonly property bool isCell: modelData.type === "cell"
                                readonly property bool isMonth: modelData.type === "month"
                                readonly property bool picked: (isCell || isMonth) && modelData.month === months.selectedMonth

                                Layout.fillWidth: isCell || isMonth
                                Layout.preferredWidth: isCell || isMonth ? 20 : (modelData.type === "total" || modelData.type === "head" ? Kirigami.Units.gridUnit * 2.4 : Kirigami.Units.gridUnit * 2.1)
                                implicitHeight: Math.round(Kirigami.Units.gridUnit * 1.5)
                                radius: 4
                                color: isCell ? months._cellColor(modelData.value) : (isMonth ? Qt.alpha(picked ? Kirigami.Theme.highlightColor : Kirigami.Theme.textColor, picked ? 0.45 : 0.07) : "transparent")
                                border.width: isCell && picked ? 1 : 0
                                border.color: Kirigami.Theme.textColor

                                PlasmaComponents3.Label {
                                    anchors.fill: parent
                                    anchors.margins: 1
                                    text: cell.modelData.text
                                    horizontalAlignment: cell.modelData.type === "year" ? Text.AlignLeft : (cell.modelData.type === "total" || cell.modelData.type === "head" ? Text.AlignRight : Text.AlignHCenter)
                                    verticalAlignment: Text.AlignVCenter
                                    opacity: cell.modelData.type === "head" ? 0.7 : 1
                                    font: months.hview._f(9, cell.modelData.type === "year" || cell.modelData.type === "total")
                                    fontSizeMode: Text.HorizontalFit
                                    minimumPixelSize: 6
                                }

                                HoverHandler {
                                    enabled: cell.isCell || cell.isMonth
                                    cursorShape: Qt.PointingHandCursor
                                }
                                TapHandler {
                                    enabled: cell.isCell || cell.isMonth
                                    onTapped: months.selectedMonth = cell.modelData.month
                                }
                            }
                        }
                    }
                }
            }

            // ── One month across the years ────────────────────────────
            Rectangle {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                visible: months._hasData && !!months.across
                implicitHeight: detail.implicitHeight + 16
                radius: 8
                color: Qt.alpha(Kirigami.Theme.textColor, 0.07)
                opacity: detailStage.progress * (months.status === "loading" ? 0.5 : 1)
                transform: Translate {
                    y: detailStage.dx
                }
                CardEntrance {
                    id: detailStage
                    index: 2
                    duration: months.hview._motionMs
                    stagger: months.hview._staggerMs
                    shift: 24
                }

                ColumnLayout {
                    id: detail
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 8
                    }
                    spacing: 5

                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: {
                            if (months.selectedMonth === 0)
                                return "";
                            var name = Qt.locale().standaloneMonthName(months.selectedMonth - 1, Locale.LongFormat);
                            return months.across && months.across.until !== "" ? i18n("%1 across the years, up to day %2", name, parseInt(months.across.until.substring(8, 10), 10)) : i18n("%1 across the years", name);
                        }
                        wrapMode: Text.WordWrap
                        font: months.hview._f(11, true)
                    }

                    Repeater {
                        model: months.across ? months.across.values.length : 0
                        delegate: RowLayout {
                            id: line
                            required property int index
                            readonly property real v: months.across && index < months.across.values.length ? months.across.values[index] : NaN
                            Layout.fillWidth: true
                            spacing: 8

                            PlasmaComponents3.Label {
                                Layout.preferredWidth: Kirigami.Units.gridUnit * 2.1
                                text: months.shown && line.index < months.shown.years.length ? months.shown.years[line.index] : ""
                                font: months.hview._f(10, line.index === 0)
                            }
                            // Bars start at zero. Temperatures have no such start: a dot on a
                            // line that runs from the coldest to the warmest of these years.
                            Item {
                                id: track
                                Layout.fillWidth: true
                                implicitHeight: 12
                                readonly property var _finite: months.across ? months.across.values.filter(function (x) {
                                    return isFinite(x);
                                }) : []
                                readonly property real _hi: _finite.length ? Math.max.apply(null, _finite) : 1
                                readonly property real _lo: _finite.length ? Math.min.apply(null, _finite) : 0

                                Rectangle {
                                    visible: !months._dots && isFinite(line.v) && line.v > 0
                                    height: parent.height
                                    width: track._hi > 0 && isFinite(line.v) ? Math.max(2, parent.width * line.v / track._hi * months._grow) : 0
                                    radius: 3
                                    color: line.index === 0 ? months._accent : months._muted
                                }
                                Rectangle {
                                    visible: months._dots
                                    y: parent.height / 2
                                    width: parent.width
                                    height: 1
                                    color: Kirigami.Theme.textColor
                                    opacity: 0.18
                                }
                                Rectangle {
                                    visible: months._dots && isFinite(line.v)
                                    width: 11
                                    height: 11
                                    radius: 6
                                    y: (parent.height - height) / 2
                                    x: {
                                        var span = track._hi - track._lo;
                                        var t = span > 0 ? (line.v - track._lo) / span : 0.5;
                                        return isFinite(t) ? (parent.width - width) * t * months._grow : 0;
                                    }
                                    color: line.index === 0 ? months._accent : months._muted
                                }
                            }
                            PlasmaComponents3.Label {
                                Layout.preferredWidth: Kirigami.Units.gridUnit * 4
                                horizontalAlignment: Text.AlignRight
                                text: months._valueText(line.v)
                                font: months.hview._f(10, line.index === 0)
                                fontSizeMode: Text.HorizontalFit
                                minimumPixelSize: 7
                            }
                        }
                    }

                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        text: months._verdict
                        wrapMode: Text.WordWrap
                        opacity: 0.8
                        font: months.hview._f(10, false)
                    }
                }
            }
        }
    }
}
