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
 * HistoryCompareView.qml - History > Compare: the same season, month or whole
 * year in up to three years side by side.
 *
 *   • Metric: temperature, precipitation, wind or sunshine.
 *   • Temperature and wind are lines (7-day average, so that the years can be
 *     told apart); precipitation and sunshine are monthly bars or a running
 *     total.
 *   • A table below: the newest year against the others.
 *
 * The maths is providers/historyCompare.js. The line chart is the History
 * chart (HistoryChartGraphs.qml / HistoryChartKQC.qml); unit conversion, fonts
 * and the error texts come from HistoryView (`hview`).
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
    id: cmp

    property var weatherRoot
    /** The HistoryView this sits in. */
    property var hview

    // ── Choices (the first three are remembered) ──────────────────────────
    property string metric: "temperature"     // temperature | rain | wind | sun
    property string periodId: "summer"        // see historyCompare.js
    property string yearsText: ""             // "2026,2025"; empty = the latest three
    property string tempField: "maxC"         // maxC | minC
    property string windField: "windKmh"      // windKmh | gustKmh
    property bool runningTotal: false

    // ── Data ──────────────────────────────────────────────────────────────
    property string status: "idle"            // idle | loading | ok | error
    property int errorStatus: 0
    property string errorText: ""
    /** What is on screen: { key, periodId, southern, years, days, latest }.
     *  Replaced as a whole, so the chart and the table never mix two answers. */
    property var shown: null
    property double _loadedAt: 0
    property int _gen: 0
    property var _handle: null
    property string _latest: H.latestAvailable()

    readonly property bool _hasLocation: !!weatherRoot && weatherRoot.hasSelectedTown === true
    readonly property string _locKey: _hasLocation ? (weatherRoot._locLat() + "," + weatherRoot._locLon()) : ""
    readonly property bool _southern: _hasLocation && Number(weatherRoot._locLat()) < 0
    readonly property var years: C.resolveYears(yearsText, periodId, _southern, _latest)

    /** Everything derived from `shown`, worked out in one go so that the chart,
     *  the table and the labels can never disagree about the years. */
    readonly property var result: {
        if (!shown)
            return null;
        var aligned = C.align(shown.periodId, shown.southern, shown.years, shown.days, shown.latest);
        var stats = C.stats(aligned.slots, shown.years.length);
        return {
            slots: aligned.slots,
            partial: aligned.partial,
            until: aligned.until,
            stats: stats,
            hasData: stats.some(function (s) {
                return s.count > 0;
            }),
            labels: shown.years.map(function (y) {
                return C.yearLabel(shown.periodId, y, shown.southern);
            })
        };
    }
    readonly property bool _hasData: !!result && result.hasData
    readonly property var _shownLabels: result ? result.labels : []

    // ── Colours: by position, the newest year first ───────────────────────
    readonly property bool _dark: Kirigami.Theme.backgroundColor.hslLightness < 0.5
    readonly property var _colors: _dark ? ["#ff8a65", "#4fc3f7", "#b39ddb"] : ["#d84315", "#0277bd", "#7b1fa2"]
    readonly property color _warm: _colors[0]
    readonly property color _cool: _colors[1]

    // ── What the chart draws ──────────────────────────────────────────────
    readonly property bool _bars: (metric === "rain" || metric === "sun") && !runningTotal
    readonly property string _field: metric === "temperature" ? tempField : (metric === "wind" ? windField : (metric === "rain" ? "precipMm" : "sunshineSec"))
    readonly property bool _lineMetric: metric === "temperature" || metric === "wind"
    // A 7-day average of a few days says little: short periods show each day.
    readonly property bool _smoothed: _lineMetric && !!result && result.slots.length >= 21

    readonly property var _lineDays: {
        if (!result || _bars)
            return [];
        var n = result.labels.length;
        return _lineMetric ? C.lineEntries(result.slots, n, _field, _smoothed ? 7 : 1) : C.totalEntries(result.slots, n, _field);
    }
    // Oldest first: the chart draws in this order, so the newest year ends up on top.
    readonly property var _seriesDefs: {
        var out = [];
        for (var i = _shownLabels.length - 1; i >= 0; --i)
            out.push({
                key: "y" + i,
                color: _colors[i],
                label: _shownLabels[i],
                width: i === 0 ? 3 : 2
            });
        return out;
    }
    readonly property var _barGroups: {
        if (!result || !_bars)
            return [];
        return C.monthlyTotals(result.slots, result.labels.length, _field).map(function (g) {
            return {
                label: Qt.locale().standaloneMonthName(g.month - 1, Locale.ShortFormat),
                values: g.values
            };
        });
    }
    readonly property var _valueFormat: {
        var m = metric;
        return function (v) {
            if (m === "temperature")
                return cmp.hview._temp(v);
            if (m === "rain")
                return cmp.hview._precip(v);
            if (m === "wind")
                return cmp.hview._wind(v);
            return cmp.hview._hours(v);
        };
    }

    // Number written on a bar: the unit is in the heading.
    function _barText(v) {
        if (metric === "rain" && weatherRoot && weatherRoot._isImperial())
            return (v / 25.4).toFixed(1);
        return String(Math.round(v));
    }

    function _shortDate(iso) {
        return H.isIso(iso) ? H.parseIso(iso).toLocaleDateString(Qt.locale(), "d MMM") : "--";
    }

    // ── Lists ─────────────────────────────────────────────────────────────
    readonly property var _metrics: [
        {
            value: "temperature",
            label: i18n("Temperature")
        },
        {
            value: "rain",
            label: i18n("Precipitation")
        },
        {
            value: "wind",
            label: i18n("Wind")
        },
        {
            value: "sun",
            label: i18n("Sunshine")
        }
    ]

    readonly property var _periodModel: {
        var seasons = {
            spring: i18n("Spring"),
            summer: i18n("Summer"),
            autumn: i18n("Autumn"),
            winter: i18n("Winter")
        };
        var out = [
            {
                value: "year",
                label: i18n("Whole year")
            }
        ];
        for (var s = 0; s < C.SEASONS.length; ++s) {
            var id = C.SEASONS[s];
            var m = C.months(id, _southern);
            var a = Qt.locale().standaloneMonthName(m.first - 1, Locale.ShortFormat);
            var b = Qt.locale().standaloneMonthName((m.first + 1) % 12, Locale.ShortFormat);
            out.push({
                value: id,
                label: i18nc("season (first month – last month)", "%1 (%2 – %3)", seasons[id], a, b)
            });
        }
        for (var i = 0; i < 12; ++i)
            out.push({
                value: "m" + (i + 1),
                label: Qt.locale().standaloneMonthName(i, Locale.LongFormat)
            });
        return out;
    }

    readonly property var _addableYears: C.availableYears(periodId, _southern, _latest).filter(function (y) {
        return cmp.years.indexOf(y) < 0;
    })

    // The switch beside the chart heading, different for every metric.
    readonly property var _variants: {
        if (metric === "temperature")
            return [
                {
                    label: i18n("High"),
                    on: tempField === "maxC",
                    key: "maxC"
                },
                {
                    label: i18n("Low"),
                    on: tempField === "minC",
                    key: "minC"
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
        return [
            {
                label: i18n("Monthly"),
                on: !runningTotal,
                key: "monthly"
            },
            {
                label: i18n("Running total"),
                on: runningTotal,
                key: "total"
            }
        ];
    }

    function _pickVariant(key) {
        if (metric === "temperature")
            tempField = key;
        else if (metric === "wind")
            windField = key;
        else
            runningTotal = key === "total";
    }

    readonly property string _chartTitle: {
        if (metric === "temperature") {
            var t = tempField === "maxC" ? i18n("Daily high") : i18n("Daily low");
            return _smoothed ? i18n("%1 · 7-day average", t) : t;
        }
        if (metric === "wind") {
            var w = windField === "windKmh" ? i18n("Daily strongest wind") : i18n("Daily strongest gust");
            return _smoothed ? i18n("%1 · 7-day average", w) : w;
        }
        if (metric === "rain") {
            var unit = weatherRoot && weatherRoot._isImperial() ? i18n("in") : i18n("mm");
            return runningTotal ? i18n("Precipitation, running total") : i18n("Precipitation per month · %1", unit);
        }
        return runningTotal ? i18n("Sunshine, running total") : i18n("Sunshine per month · %1", i18n("h"));
    }

    // ── Table ─────────────────────────────────────────────────────────────
    // kind: how a value and a difference are written.
    function _rowDefs() {
        if (metric === "temperature")
            return [[i18n("Average"), "avgMeanC", "temp"], [i18n("Average high"), "avgMaxC", "temp"], [i18n("Average low"), "avgMinC", "temp"], [i18n("Warmest day"), "warmestC", "temp"], [i18n("Coldest night"), "coldestC", "temp"], [i18n("Days of %1 or more", hview._temp(C.HOT_C)), "hotDays", "count"], [i18n("Frost days"), "frostDays", "count"]];
        if (metric === "rain")
            return [[i18n("Total"), "totalPrecipMm", "precip"], [i18n("Wet days"), "wetDays", "count"], [i18n("Wettest day"), "wettestMm", "precip"]];
        if (metric === "wind")
            return [[i18n("Average daily strongest"), "avgWindKmh", "wind"], [i18n("Strongest wind"), "maxWindKmh", "wind"], [i18n("Strongest gust"), "maxGustKmh", "wind"]];
        return [[i18n("Total"), "sunHours", "hours"], [i18n("Per day"), "sunPerDay", "hours"]];
    }

    function _valueText(v, kind) {
        if (!hview._isNum(v))
            return "--";
        if (kind === "temp")
            return hview._temp(v);
        if (kind === "precip")
            return hview._precip(v);
        if (kind === "wind")
            return hview._wind(v);
        if (kind === "hours")
            return hview._hours(v);
        return String(Math.round(v));
    }

    function _differenceText(d, kind) {
        if (!hview._isNum(d))
            return "--";
        var size = Math.abs(d);
        var text;
        if (kind === "temp") {
            // A difference, not a temperature: no 32° offset in Fahrenheit.
            var t = (weatherRoot._tempUnit() === "F" ? size * 1.8 : size).toFixed(1);
            if (Number(t) === 0)
                return "=";
            text = t + "°";
        } else if (kind === "count") {
            var c = Math.round(size * 10) / 10;
            if (c === 0)
                return "=";
            text = String(c);
        } else {
            text = _valueText(size, kind);
            // "▲ 0 km/h" says nothing: what rounds away to zero is equal.
            if (size < 0.05 || text === _valueText(0, kind))
                return "=";
        }
        return (d > 0 ? "▲ " : "▼ ") + text;
    }

    function _differenceColor(d, key) {
        if (!hview._isNum(d) || Math.abs(d) < 0.05 || (metric === "rain" && _differenceText(d, key === "wetDays" ? "count" : "precip") === "="))
            return Kirigami.Theme.textColor;
        if (metric === "temperature") {
            // More frost is colder, everything else that goes up is warmer.
            var warmer = key === "frostDays" ? d < 0 : d > 0;
            return warmer ? _warm : _cool;
        }
        if (metric === "rain")
            return d > 0 ? _cool : _warm;
        return Kirigami.Theme.textColor;
    }

    /** The table as one flat list of cells, row after row. */
    readonly property var _cells: {
        if (!_hasData)
            return [];
        var labels = result.labels, stats = result.stats;
        var n = labels.length;
        var textColor = Kirigami.Theme.textColor;
        var out = [
            {
                text: "",
                color: textColor,
                first: true
            }
        ];
        for (var y = 0; y < n; ++y)
            out.push({
                text: labels[y],
                color: _colors[y],
                bold: true
            });
        if (n > 1)
            out.push({
                text: n === 2 ? i18nc("compared with a year", "vs %1", labels[1]) : i18n("vs others"),
                color: textColor,
                dim: true
            });

        var defs = _rowDefs();
        for (var r = 0; r < defs.length; ++r) {
            var key = defs[r][1], kind = defs[r][2];
            var values = stats.map(function (s) {
                return s[key];
            });
            // A row of nothing but zeros (frost in summer) is left out.
            if ((key === "hotDays" || key === "frostDays") && !values.some(function (v) {
                return v > 0;
            }))
                continue;
            out.push({
                text: defs[r][0],
                color: textColor,
                first: true,
                dim: true
            });
            for (var k = 0; k < n; ++k)
                out.push({
                    text: _valueText(values[k], kind),
                    color: textColor,
                    bold: k === 0
                });
            if (n > 1) {
                var d = C.difference(values);
                out.push({
                    text: _differenceText(d, kind),
                    color: _differenceColor(d, key)
                });
            }
        }
        return out;
    }

    readonly property string _note: {
        if (!result)
            return "";
        var labels = result.labels;
        var notes = [];
        if (result.partial)
            notes.push(i18n("%1 is not over yet: every year is compared up to %2.", labels[0], _shortDate(result.until)));
        for (var i = 0; i < result.stats.length; ++i)
            if (result.stats[i].count === 0)
                notes.push(i18n("No data for %1 yet.", labels[i]));
        if (labels.length > 2)
            notes.push(i18n("\"vs others\" is %1 against the average of the other years.", labels[0]));
        notes.push(i18n("Historical values are reanalysis data on a roughly 10 km grid, so they can differ from nearby station readings."));
        return notes.join(" ");
    }

    // ── Loading ───────────────────────────────────────────────────────────
    function _abortPending() {
        if (_handle) {
            _handle.abort();
            _handle = null;
        }
    }

    function load(force) {
        _latest = H.latestAvailable();
        if (!_hasLocation) {
            _abortPending();
            _gen++;
            shown = null;
            status = "idle";
            return;
        }
        var lat = weatherRoot._locLat();
        var lon = weatherRoot._locLon();
        var wanted = years, id = periodId, southern = _southern, latest = _latest;
        var key = [lat, lon, id, wanted.join(","), latest].join("|");
        if (!force && shown && key === shown.key && status === "ok")
            return;

        _abortPending();
        var my = ++_gen;
        status = "loading";
        _handle = C.fetchYears({
            latitude: lat,
            longitude: lon,
            timezone: weatherRoot._activeLocTz || "",
            force: force === true
        }, id, southern, wanted, latest, function (err, days) {
            if (my !== cmp._gen)
                return;
            cmp._handle = null;
            if (err || !days) {
                cmp.errorStatus = err ? err.status : 0;
                cmp.errorText = err ? err.message : "";
                cmp.shown = null;
                cmp.status = "error";
                return;
            }
            var other = !cmp.shown || cmp.shown.key !== key;
            cmp.shown = {
                key: key,
                periodId: id,
                southern: southern,
                years: wanted,
                days: days,
                latest: latest
            };
            cmp._loadedAt = Date.now();
            cmp.status = "ok";
            if (other)
                cmp._replay();
        });
    }

    function reload() {
        load(true);
    }
    function reloadIfStale() {
        if (status === "loading")
            return;
        load(status !== "ok" || Date.now() - _loadedAt > 30 * 60 * 1000);
    }

    // ── Entrance: the chart is drawn in, the table rises ──────────────────
    property int run: 0
    function _replay() {
        run++;
        if (chartLoader.item)
            chartLoader.item.resetZoom();
        chartStage.start(true, hview.animationsEnabled);
        tableStage.start(true, hview.animationsEnabled);
    }
    onMetricChanged: _replay()

    Timer {
        id: reloadTimer
        interval: 250
        onTriggered: cmp.load(false)
    }
    onYearsChanged: reloadTimer.restart()
    on_LocKeyChanged: reloadTimer.restart()

    Component.onCompleted: {
        var store = Cfg.of(Plasmoid.id);
        var m = store.historyCompareMetric;
        if (m === "rain" || m === "wind" || m === "sun")
            metric = m;
        if (C.isPeriodId(store.historyComparePeriod))
            periodId = store.historyComparePeriod;
        yearsText = store.historyCompareYears || "";
        load(false);
    }
    Component.onDestruction: {
        _gen++;
        _abortPending();
    }

    function _setMetric(value) {
        metric = value;
        Cfg.of(Plasmoid.id).historyCompareMetric = value;
    }
    function _setPeriod(value) {
        periodId = value;
        Cfg.of(Plasmoid.id).historyComparePeriod = value;
        reloadTimer.restart();
    }
    function _setYears(list) {
        yearsText = list.join(",");
        Cfg.of(Plasmoid.id).historyCompareYears = yearsText;
    }

    // Where the chart takes its formatting from (see HistoryChartBase `view`).
    QtObject {
        id: chartView
        function _temp(c) {
            return cmp.hview._temp(c);
        }
        function _precip(mm) {
            return cmp.hview._precip(mm);
        }
        function _date(iso) {
            return cmp._shortDate(iso);
        }
        function _day(iso) {
            return cmp._shortDate(iso);
        }
    }

    // ══════════════════════════════════════════════════════════════════════
    // UI
    // ══════════════════════════════════════════════════════════════════════
    Kirigami.PlaceholderMessage {
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.gridUnit * 2
        visible: !cmp._hasLocation
        text: i18n("Select a location to see its weather history")
        icon.name: "mark-location"
    }

    Flickable {
        id: flick
        anchors.fill: parent
        visible: cmp._hasLocation
        clip: true
        contentWidth: width
        contentHeight: column.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        // Another metric can be shorter than the one that was scrolled down.
        onContentHeightChanged: returnToBounds()

        PlasmaComponents3.ScrollBar.vertical: PlasmaComponents3.ScrollBar {
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }

        ColumnLayout {
            id: column
            // (the same room for the scroll bar as the Period view keeps)
            width: Math.max(0, flick.width - 24)
            spacing: 8

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                Layout.maximumWidth: implicitWidth
                spacing: 4
                Repeater {
                    model: cmp._metrics
                    delegate: PlasmaComponents3.Button {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: modelData.label
                        font: cmp.hview._f(11, false)
                        checkable: true
                        autoExclusive: true
                        checked: cmp.metric === modelData.value
                        onClicked: cmp._setMetric(modelData.value)
                    }
                }
            }

            // The period and the years: side by side, or one above the other
            // when the popup is too narrow for that.
            GridLayout {
                Layout.alignment: Qt.AlignHCenter
                columns: column.width >= 166 + yearRow.implicitWidth ? 2 : 1
                columnSpacing: 6
                rowSpacing: 6

                PlasmaComponents3.ComboBox {
                    Layout.preferredWidth: 160
                    Layout.alignment: Qt.AlignHCenter
                    model: cmp._periodModel
                    textRole: "label"
                    font: cmp.hview._f(11, false)
                    currentIndex: {
                        for (var i = 0; i < cmp._periodModel.length; ++i)
                            if (cmp._periodModel[i].value === cmp.periodId)
                                return i;
                        return 0;
                    }
                    onActivated: function (idx) {
                        cmp._setPeriod(cmp._periodModel[idx].value);
                    }
                }

                RowLayout {
                    id: yearRow
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 6

                    Repeater {
                        model: cmp.years
                        delegate: Rectangle {
                            id: chip
                            required property int index
                            required property var modelData
                            readonly property string label: C.yearLabel(cmp.periodId, modelData, cmp._southern)
                            implicitWidth: chipRow.implicitWidth + 12
                            implicitHeight: Math.max(chipRow.implicitHeight + 4, Kirigami.Units.gridUnit * 1.6)
                            radius: 6
                            color: Qt.alpha(Kirigami.Theme.textColor, 0.08)

                            RowLayout {
                                id: chipRow
                                anchors.centerIn: parent
                                spacing: 4
                                Rectangle {
                                    Layout.preferredWidth: 9
                                    Layout.preferredHeight: 9
                                    radius: 5
                                    color: cmp._colors[chip.index]
                                }
                                PlasmaComponents3.Label {
                                    text: chip.label
                                    font: cmp.hview._f(11, false)
                                }
                                PlasmaComponents3.ToolButton {
                                    visible: cmp.years.length > 1
                                    Layout.preferredWidth: Kirigami.Units.gridUnit
                                    Layout.preferredHeight: Kirigami.Units.gridUnit
                                    icon.name: "window-close"
                                    icon.width: Kirigami.Units.iconSizes.small * 0.75
                                    icon.height: Kirigami.Units.iconSizes.small * 0.75
                                    padding: 0
                                    display: PlasmaComponents3.AbstractButton.IconOnly
                                    Accessible.name: i18n("Remove %1", chip.label)
                                    onClicked: cmp._setYears(cmp.years.filter(function (y) {
                                        return y !== chip.modelData;
                                    }))
                                }
                            }
                        }
                    }

                    PlasmaComponents3.ComboBox {
                        Layout.preferredWidth: 110
                        visible: cmp.years.length < C.MAX_YEARS
                        model: cmp._addableYears.map(function (y) {
                            return C.yearLabel(cmp.periodId, y, cmp._southern);
                        })
                        currentIndex: -1
                        displayText: i18n("Add year")
                        font: cmp.hview._f(11, false)
                        onActivated: function (idx) {
                            var y = cmp._addableYears[idx];
                            currentIndex = -1;
                            cmp._setYears(cmp.years.concat([y]));
                        }
                    }
                }
            }

            PlasmaComponents3.BusyIndicator {
                Layout.alignment: Qt.AlignHCenter
                visible: cmp.status === "loading" && !cmp.shown
                running: visible
            }

            Kirigami.PlaceholderMessage {
                Layout.fillWidth: true
                visible: cmp.status === "error"
                icon.name: "dialog-warning"
                text: cmp.hview._errorMessage(cmp.errorStatus, cmp.errorText)
                helpfulAction: Kirigami.Action {
                    icon.name: "view-refresh"
                    text: i18n("Try again")
                    onTriggered: cmp.reload()
                }
            }

            Kirigami.PlaceholderMessage {
                Layout.fillWidth: true
                visible: cmp.status === "ok" && !cmp._hasData
                icon.name: "weather-none-available"
                text: i18n("No data is available for this period yet. The most recent days can take up to about five days to appear.")
            }

            // ── Chart ─────────────────────────────────────────────────
            Rectangle {
                Layout.fillWidth: true
                visible: cmp._hasData
                implicitHeight: chartColumn.implicitHeight + 16
                radius: 8
                color: Qt.alpha(Kirigami.Theme.textColor, 0.05)
                // Dim while other years are loading behind the old ones.
                opacity: cmp.status === "loading" ? 0.5 : 1

                ColumnLayout {
                    id: chartColumn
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
                            text: cmp._chartTitle
                            elide: Text.ElideRight
                            font: cmp.hview._f(11, true)
                        }
                        Repeater {
                            model: cmp._variants
                            delegate: PlasmaComponents3.ToolButton {
                                required property var modelData
                                text: modelData.label
                                font: cmp.hview._f(9, false)
                                checkable: true
                                autoExclusive: true
                                checked: modelData.on
                                onClicked: cmp._pickVariant(modelData.key)
                            }
                        }
                    }

                    Item {
                        id: chartBox
                        Layout.fillWidth: true
                        implicitHeight: cmp._bars ? barsChart.implicitHeight : (cmp._lineDays.length > 1 ? chartLoader.height : 0)

                        CardEntrance {
                            id: chartStage
                            duration: Math.round(cmp.hview._motionMs * 1.6)
                        }

                        HistoryCompareBars {
                            id: barsChart
                            width: chartBox.width
                            height: implicitHeight
                            visible: cmp._bars
                            groups: cmp._barGroups
                            colors: cmp._colors.slice(0, cmp._shownLabels.length)
                            seriesLabels: cmp._shownLabels
                            shortText: function (v) {
                                return cmp._barText(v);
                            }
                            longText: cmp._valueFormat
                            animate: cmp.hview.animationsEnabled
                            run: cmp.run
                        }

                        Item {
                            visible: !cmp._bars
                            width: chartBox.width * chartStage.progress
                            height: chartBox.height
                            clip: chartStage.progress < 1

                            Loader {
                                id: chartLoader
                                width: chartBox.width
                                active: !cmp._bars && cmp._lineDays.length > 1 && cmp.hview._chartSource !== ""
                                // (_chartSource is relative to this folder, views/)
                                source: cmp.hview._chartSource
                                onLoaded: {
                                    item.view = chartView;
                                    item.showPrecip = false;
                                    item.outerFlickable = flick;
                                    item.seriesDefs = Qt.binding(function () {
                                        return cmp._seriesDefs;
                                    });
                                    item.valueFormat = Qt.binding(function () {
                                        return cmp._valueFormat;
                                    });
                                    item.scaleMin = Qt.binding(function () {
                                        return cmp._lineMetric ? NaN : 0;
                                    });
                                    item.tempPlotH = Kirigami.Units.gridUnit * 8;
                                    item.days = Qt.binding(function () {
                                        return cmp._lineDays;
                                    });
                                }
                                onStatusChanged: {
                                    if (status === Loader.Error)
                                        cmp.hview._chartFailed();
                                }
                            }
                        }
                    }

                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        visible: !cmp._bars && cmp._lineDays.length < 2
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        opacity: 0.7
                        font: cmp.hview._f(9, false)
                        text: i18n("The line appears once there are two days of data.")
                    }

                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        visible: !cmp._bars && cmp.hview._chartSource === ""
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        opacity: 0.7
                        font: cmp.hview._f(9, false)
                        text: i18n("The chart needs the Qt Graphs or the KDE Quick Charts QML module.")
                    }
                }
            }

            // ── Table ─────────────────────────────────────────────────
            Rectangle {
                id: tableCard
                Layout.fillWidth: true
                visible: cmp._hasData
                implicitHeight: grid.implicitHeight + 16
                radius: 8
                color: Qt.alpha(Kirigami.Theme.textColor, 0.07)
                opacity: tableStage.progress * (cmp.status === "loading" ? 0.5 : 1)
                transform: Translate {
                    y: tableStage.dx
                }
                CardEntrance {
                    id: tableStage
                    index: 2
                    duration: cmp.hview._motionMs
                    stagger: cmp.hview._staggerMs
                    shift: 24
                }

                GridLayout {
                    id: grid
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 8
                    }
                    columns: cmp._shownLabels.length > 1 ? cmp._shownLabels.length + 2 : 2
                    columnSpacing: 8
                    rowSpacing: 5

                    Repeater {
                        model: cmp._cells
                        delegate: PlasmaComponents3.Label {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: modelData.first ? 150 : 80
                            horizontalAlignment: modelData.first ? Text.AlignLeft : Text.AlignRight
                            text: modelData.text
                            color: modelData.color
                            opacity: modelData.dim ? 0.7 : 1
                            font: cmp.hview._f(10, modelData.bold === true)
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 7
                        }
                    }
                }
            }

            PlasmaComponents3.Label {
                Layout.fillWidth: true
                Layout.bottomMargin: 4
                visible: cmp._hasData
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                text: cmp._note
                opacity: 0.7
                font: cmp.hview._f(8, false)
            }
        }
    }
}
