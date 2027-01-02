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
 * HistoryCompareView.qml - History > Compare: the same day, week, month, season
 * or whole year in up to five years side by side.
 *
 *   • Metric: temperature, precipitation, snow, wind, sunshine, humidity,
 *     pressure or cloud cover.
 *   • Lines (7-day average over longer periods, so that the years can be told
 *     apart; a single day hour by hour); totals as bars or a running total.
 *   • A table below: the newest year against the others.
 *
 * The maths is providers/historyCompare.js. The line chart is the History
 * chart (HistoryChartGraphs.qml / HistoryChartKQC.qml); unit conversion, fonts
 * and the error texts come from HistoryView (`hview`).
 */
import QtQuick
import QtQuick.Controls as QQC2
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
    property string metric: "temperature"     // see C.METRICS
    property string periodId: "summer"        // see historyCompare.js
    property string yearsText: ""             // "2026,2025"; empty = the latest three
    property string tempField: "maxC"         // maxC | minC | apparentMaxC
    property string windField: "windKmh"      // windKmh | gustKmh
    property bool runningTotal: false

    // ── Data ──────────────────────────────────────────────────────────────
    readonly property alias status: archive.status
    readonly property alias shown: archive.shown
    readonly property bool _hasLocation: archive.hasLocation
    readonly property bool _southern: archive.southern
    readonly property var years: C.resolveYears(yearsText, periodId, _southern, archive.latest)

    HistoryYearsLoader {
        id: archive
        weatherRoot: cmp.weatherRoot
        periodId: cmp.periodId
        years: cmp.years
        onReplaced: cmp._replay()
    }

    /** Everything derived from `shown`, worked out in one go so that the chart,
     *  the table and the labels can never disagree about the years. */
    readonly property var result: {
        if (!shown)
            return null;
        var aligned = C.align(shown.periodId, shown.southern, shown.years, shown.days, shown.latest);
        var stats = C.stats(aligned.slots, shown.years.length);
        return {
            slots: aligned.slots,
            // (a single day: what the chart draws)
            hours: shown.hours ? C.hourSlots(shown.hours) : null,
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
    readonly property var _colors: C.yearColors(_dark)
    readonly property color _warm: _colors[0]
    readonly property color _cool: _colors[1]

    // ── What the chart draws ──────────────────────────────────────────────
    // "week", "day" or "" - of what is on screen, and of what is picked.
    readonly property string _kind: C.anchorKind(shown ? shown.periodId : periodId)
    readonly property string _picked: C.anchorKind(periodId)
    readonly property bool _byHour: !!result && !!result.hours
    readonly property bool _isTotal: metric === "rain" || metric === "snow" || metric === "sun"
    readonly property bool _feels: tempField === "apparentMaxC"
    readonly property bool _bars: _isTotal && !runningTotal
    readonly property string _field: {
        switch (metric) {
        case "temperature":
            return _byHour ? (_feels ? "apparentC" : "tempC") : tempField;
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
    // A 7-day average of a few days says little: short periods show each day.
    readonly property bool _smoothed: !_isTotal && !_byHour && !!result && result.slots.length >= 21
    // Nothing fell, in any of the years.
    readonly property bool _dry: {
        if (!_hasData || (metric !== "rain" && metric !== "snow"))
            return false;
        var key = metric === "rain" ? "totalPrecipMm" : "totalSnowCm";
        return result.stats.every(function (s) {
            return !(s[key] > 0);
        });
    }

    readonly property var _lineDays: {
        if (!result || _bars)
            return [];
        // (from `result` itself: _byHour can still hold the previous answer)
        var slots = result.hours || result.slots;
        var n = result.labels.length;
        return _isTotal ? C.totalEntries(slots, n, _field) : C.lineEntries(slots, n, _field, _smoothed ? 7 : 1);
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
    // Bars by month; a week by day, and a day as one group.
    readonly property var _barGroups: {
        if (!result || !_bars)
            return [];
        if (_kind !== "")
            return C.dayTotals(result.slots, result.labels.length, _field).map(function (g) {
                return {
                    label: _shortDate(g.dateStr),
                    values: g.values
                };
            });
        return C.monthlyTotals(result.slots, result.labels.length, _field).map(function (g) {
            return {
                label: Qt.locale().standaloneMonthName(g.month - 1, Locale.ShortFormat),
                values: g.values
            };
        });
    }
    readonly property var _valueFormat: {
        var kind = _valueKind;
        return function (v) {
            return cmp.hview._quantity(v, kind);
        };
    }

    // Number written on a bar: the unit is in the heading.
    function _barText(v) {
        return hview._quantityShort(v, _valueKind);
    }

    function _shortDate(iso) {
        return H.isIso(iso) ? H.parseIso(iso).toLocaleDateString(Qt.locale(), "d MMM") : "--";
    }

    // "12 – 18 Jul" or "12 Jul": the picked week or day, without its year.
    readonly property string _dateText: {
        if (_picked === "" || years.length === 0)
            return "";
        var r = C.range(periodId, years[0], _southern);
        if (_picked === "day")
            return _shortDate(r.start);
        var first = r.start.substring(5, 7) === r.end.substring(5, 7) ? String(parseInt(r.start.substring(8), 10)) : _shortDate(r.start);
        return first + " – " + _shortDate(r.end);
    }

    // ── Lists ─────────────────────────────────────────────────────────────
    readonly property var _periodModel: {
        var seasons = {
            spring: i18n("Spring"),
            summer: i18n("Summer"),
            autumn: i18n("Autumn"),
            winter: i18n("Winter")
        };
        var out = [
            {
                value: "day",
                label: i18n("Day"),
                name: i18n("Day")
            },
            {
                value: "week",
                label: i18n("Week"),
                name: i18n("Week")
            },
            {
                value: "year",
                label: i18n("Whole year"),
                name: i18n("Whole year")
            }
        ];
        for (var s = 0; s < C.SEASONS.length; ++s) {
            var id = C.SEASONS[s];
            var m = C.months(id, _southern);
            var a = Qt.locale().standaloneMonthName(m.first - 1, Locale.ShortFormat);
            var b = Qt.locale().standaloneMonthName((m.first + 1) % 12, Locale.ShortFormat);
            out.push({
                value: id,
                label: i18nc("season (first month – last month)", "%1 (%2 – %3)", seasons[id], a, b),
                name: seasons[id]
            });
        }
        for (var i = 0; i < 12; ++i)
            out.push({
                value: "m" + (i + 1),
                label: Qt.locale().standaloneMonthName(i, Locale.LongFormat),
                name: Qt.locale().standaloneMonthName(i, Locale.LongFormat)
            });
        return out;
    }

    readonly property int _periodIndex: {
        var value = _picked !== "" ? _picked : periodId;
        for (var i = 0; i < _periodModel.length; ++i)
            if (_periodModel[i].value === value)
                return i;
        return 0;
    }

    // The switch beside the chart heading, different for every metric.
    readonly property var _variants: {
        var make = function (list, current) {
            return list.map(function (v) {
                return {
                    key: v[0],
                    label: v[1],
                    on: v[0] === current
                };
            });
        };
        if (metric === "temperature")
            return make(_byHour ? [["maxC", i18n("Temperature")], ["apparentMaxC", i18n("Feels like")]] : [["maxC", i18n("High")], ["minC", i18n("Low")], ["apparentMaxC", i18n("Feels like")]], _byHour && !_feels ? "maxC" : tempField);
        if (metric === "wind")
            return make([["windKmh", i18n("Wind")], ["gustKmh", i18n("Gusts")]], windField);
        if (!_isTotal)
            return [];
        var bars = _byHour ? i18n("Total") : (_kind === "week" ? i18n("Daily") : i18n("Monthly"));
        return make([["bars", bars], ["total", _byHour ? i18n("Hour by hour") : i18n("Running total")]], runningTotal ? "total" : "bars");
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
        var name = "";
        switch (metric) {
        case "temperature":
            if (_byHour)
                return _feels ? i18n("Feels like, hour by hour") : i18n("Temperature, hour by hour");
            name = _feels ? i18n("Daily feels-like high") : (tempField === "maxC" ? i18n("Daily high") : i18n("Daily low"));
            break;
        case "wind":
            if (_byHour)
                return windField === "windKmh" ? i18n("Wind, hour by hour") : i18n("Gusts, hour by hour");
            name = windField === "windKmh" ? i18n("Daily strongest wind") : i18n("Daily strongest gust");
            break;
        case "humidity":
            if (_byHour)
                return i18n("Humidity, hour by hour");
            name = i18n("Daily average humidity");
            break;
        case "pressure":
            if (_byHour)
                return i18n("Pressure, hour by hour");
            name = i18n("Daily average pressure");
            break;
        case "cloud":
            if (_byHour)
                return i18n("Cloud cover, hour by hour");
            name = i18n("Daily average cloud cover");
            break;
        default:
            var what = metric === "rain" ? i18n("Precipitation") : (metric === "snow" ? i18n("Snowfall") : i18n("Sunshine"));
            if (runningTotal)
                return i18n("%1, running total", what);
            var unit = hview._unitOf(_valueKind);
            if (_byHour)
                return i18n("%1 on the day · %2", what, unit);
            return _kind === "week" ? i18n("%1 per day · %2", what, unit) : i18n("%1 per month · %2", what, unit);
        }
        return _smoothed ? i18n("%1 · 7-day average", name) : name;
    }

    // ── Table ─────────────────────────────────────────────────────────────
    // [label, field of C.stats, kind of value]
    function _rowDefs() {
        var day = _byHour;
        switch (metric) {
        case "temperature":
            if (_feels)
                return (day ? [] : [[i18n("Average high"), "feelsHighC", "temp"], [i18n("Average low"), "feelsLowC", "temp"]]).concat([[i18n("Highest"), "feelsMaxC", "temp"], [i18n("Lowest"), "feelsMinC", "temp"]]);
            if (day)
                return [[i18n("Average"), "avgMeanC", "temp"], [i18n("High"), "warmestC", "temp"], [i18n("Low"), "coldestC", "temp"]];
            return [[i18n("Average"), "avgMeanC", "temp"], [i18n("Average high"), "avgMaxC", "temp"], [i18n("Average low"), "avgMinC", "temp"], [i18n("Warmest day"), "warmestC", "temp"], [i18n("Coldest night"), "coldestC", "temp"], [i18n("Days of %1 or more", hview._temp(C.HOT_C)), "hotDays", "count"], [i18n("Frost days"), "frostDays", "count"]];
        case "rain":
            if (day)
                return [[i18n("Total"), "totalPrecipMm", "precip"], [i18n("Hours with rain"), "wetHours", "count"], [i18n("Wettest hour"), "wettestHourMm", "precip"]];
            return [[i18n("Total"), "totalPrecipMm", "precip"], [i18n("Wet days"), "wetDays", "count"], [i18n("Wettest day"), "wettestMm", "precip"]];
        case "snow":
            if (day)
                return [[i18n("Total"), "totalSnowCm", "snow"]];
            return [[i18n("Total"), "totalSnowCm", "snow"], [i18n("Snow days"), "snowDays", "count"], [i18n("Biggest snowfall"), "snowiestCm", "snow"]];
        case "wind":
            return [[day ? i18n("Average") : i18n("Average daily strongest"), "avgWindKmh", "wind"], [i18n("Strongest wind"), "maxWindKmh", "wind"], [i18n("Strongest gust"), "maxGustKmh", "wind"]];
        case "sun":
            if (day)
                return [[i18n("Total"), "sunHours", "hours"]];
            return [[i18n("Total"), "sunHours", "hours"], [i18n("Per day"), "sunPerDay", "hours"]];
        case "humidity":
            return [[i18n("Average"), "avgHumidity", "percent"], [day ? i18n("Highest") : i18n("Most humid day"), "maxHumidity", "percent"], [day ? i18n("Lowest") : i18n("Driest day"), "minHumidity", "percent"]];
        case "pressure":
            return [[i18n("Average"), "avgPressureHpa", "pressure"], [i18n("Highest"), "maxPressureHpa", "pressure"], [i18n("Lowest"), "minPressureHpa", "pressure"]];
        }
        var cloud = [[i18n("Average"), "avgCloudPercent", "percent"]];
        return day ? cloud : cloud.concat([[i18n("Clear days"), "clearDays", "count"], [i18n("Overcast days"), "overcastDays", "count"]]);
    }

    function _differenceText(d, kind) {
        if (!hview._isNum(d))
            return "--";
        var amount = hview._gap(d, kind);
        return amount === "" ? "=" : (d > 0 ? "▲ " : "▼ ") + amount;
    }

    // Warm and cool for what has such a side: temperature, and what falls.
    function _differenceColor(d, key, kind) {
        if (!hview._isNum(d) || hview._gap(d, kind) === "")
            return Kirigami.Theme.textColor;
        if (metric === "temperature") {
            // More frost is colder, everything else that goes up is warmer.
            var warmer = key === "frostDays" ? d < 0 : d > 0;
            return warmer ? _warm : _cool;
        }
        if (metric === "rain" || metric === "snow")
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
                    text: hview._quantity(values[k], kind),
                    color: textColor,
                    bold: k === 0
                });
            if (n > 1) {
                var d = C.difference(values);
                out.push({
                    text: _differenceText(d, kind),
                    color: _differenceColor(d, key, kind)
                });
            }
        }
        return out;
    }

    // What the info button tells.
    readonly property string _info: {
        var notes = [i18n("The same period in up to %1 years, side by side. The table compares the newest year with the others.", C.MAX_YEARS)];
        if (result) {
            var labels = result.labels;
            if (result.hours)
                notes.push(i18n("A single day is drawn hour by hour."));
            if (labels.length > 2)
                notes.push(i18n("\"vs others\" is %1 against the average of the other years.", labels[0]));
            if (result.partial)
                notes.push(i18n("%1 is not over yet: every year is compared up to %2.", labels[0], _shortDate(result.until)));
            for (var i = 0; i < result.stats.length; ++i)
                if (result.stats[i].count === 0)
                    notes.push(i18n("No data for %1 yet.", labels[i]));
        }
        notes.push(i18n("Historical values are reanalysis data on a roughly 10 km grid, so they can differ from nearby station readings."));
        return notes.join("\n\n");
    }

    // ── Loading ───────────────────────────────────────────────────────────
    function reload() {
        archive.reload();
    }
    function reloadIfStale() {
        archive.reloadIfStale();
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

    Component.onCompleted: {
        var store = Cfg.of(Plasmoid.id);
        var m = store.historyCompareMetric;
        if (C.METRICS.indexOf(m) >= 0)
            metric = m;
        if (C.isPeriodId(store.historyComparePeriod))
            periodId = store.historyComparePeriod;
        yearsText = store.historyCompareYears || "";
        archive.load(false);
    }

    function _setMetric(value) {
        metric = value;
        Cfg.of(Plasmoid.id).historyCompareMetric = value;
    }
    function _setPeriod(value) {
        var id = value;
        if (value === "week" || value === "day") {
            // Keep the picked date; else a recent one the archive surely has.
            var iso = _picked !== "" ? C.range(periodId, years[0], _southern).start : H.addDays(archive.latest, value === "week" ? -12 : -6);
            id = C.anchorId(value, iso);
        }
        periodId = id;
        Cfg.of(Plasmoid.id).historyComparePeriod = id;
    }
    function _pickDate(iso) {
        _setPeriod(C.anchorId(_picked, iso));
    }
    function _toggleYear(year) {
        var at = years.indexOf(year);
        if (at >= 0 && years.length > 1)
            _setYears(years.filter(function (y) {
                return y !== year;
            }));
        else if (at < 0 && years.length < C.MAX_YEARS)
            _setYears(years.concat([year]).sort(function (a, b) {
                return b - a;
            }));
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
        // (the hours of a day are labelled with their time)
        function _date(iso) {
            return iso.length > 10 ? cmp.hview._time(iso) : cmp._shortDate(iso);
        }
        function _day(iso) {
            return _date(iso);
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

            HistoryMetricTabs {
                Layout.fillWidth: true
                hview: cmp.hview
                currentKey: cmp.metric
                info: cmp._info
                onActivated: function (key) {
                    cmp._setMetric(key);
                }
            }

            // Period, date (a week or a day), the years and "add", on one line;
            // when there is no room for all the years they scroll sideways.
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                Layout.maximumWidth: implicitWidth
                spacing: 4

                PlasmaComponents3.ComboBox {
                    Layout.preferredWidth: Kirigami.Units.gridUnit * (cmp._picked !== "" ? 4.6 : 6.4)
                    model: cmp._periodModel
                    textRole: "label"
                    font: cmp.hview._f(11, false)
                    currentIndex: cmp._periodIndex
                    // (the months of a season only in the open list)
                    displayText: cmp._periodModel[cmp._periodIndex].name
                    popup.width: Kirigami.Units.gridUnit * 10
                    onActivated: function (idx) {
                        cmp._setPeriod(cmp._periodModel[idx].value);
                    }
                }

                PlasmaComponents3.Button {
                    visible: cmp._picked !== ""
                    text: cmp._dateText
                    font: cmp.hview._f(11, false)
                    Accessible.name: i18n("Choose the date")
                    onClicked: datePopup.open()
                }

                ListView {
                    id: yearStrip
                    Layout.fillWidth: true
                    Layout.preferredWidth: contentWidth
                    Layout.maximumWidth: contentWidth
                    Layout.preferredHeight: Math.round(Kirigami.Units.gridUnit * 1.6)
                    orientation: ListView.Horizontal
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    spacing: 4
                    model: cmp.years
                    delegate: Rectangle {
                        id: chip
                        required property int index
                        required property var modelData
                        readonly property string label: C.yearLabel(cmp.periodId, modelData, cmp._southern)
                        width: chipRow.implicitWidth + 10
                        height: yearStrip.height
                        radius: 6
                        color: Qt.alpha(cmp._colors[index], 0.2)
                        border.width: 1
                        border.color: cmp._colors[index]

                        RowLayout {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 2
                            PlasmaComponents3.Label {
                                // "25/26" rather than "2025/26": the row is short
                                text: chip.label.indexOf("/") > 0 ? chip.label.substring(2) : chip.label
                                font: cmp.hview._f(11, false)
                            }
                            PlasmaComponents3.ToolButton {
                                visible: cmp.years.length > 1
                                Layout.preferredWidth: Math.round(Kirigami.Units.gridUnit * 0.8)
                                Layout.preferredHeight: Kirigami.Units.gridUnit
                                icon.name: "window-close"
                                icon.width: Math.round(Kirigami.Units.iconSizes.small * 0.65)
                                icon.height: Math.round(Kirigami.Units.iconSizes.small * 0.65)
                                padding: 0
                                display: PlasmaComponents3.AbstractButton.IconOnly
                                Accessible.name: i18n("Remove %1", chip.label)
                                onClicked: cmp._toggleYear(chip.modelData)
                            }
                        }
                    }
                }

                PlasmaComponents3.ToolButton {
                    icon.name: "list-add"
                    display: PlasmaComponents3.AbstractButton.IconOnly
                    Accessible.name: i18n("Choose years")
                    PlasmaComponents3.ToolTip.text: i18n("Choose years")
                    PlasmaComponents3.ToolTip.visible: hovered
                    onClicked: yearPopup.open()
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
                text: cmp.hview._errorMessage(archive.errorStatus, archive.errorText)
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

            PlasmaComponents3.Label {
                Layout.fillWidth: true
                visible: cmp._dry
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                opacity: 0.7
                font: cmp.hview._f(10, false)
                text: cmp.metric === "snow" ? i18n("No snow fell in this period in any of these years.") : i18n("No precipitation in this period in any of these years.")
            }

            // ── Chart ─────────────────────────────────────────────────
            Rectangle {
                Layout.fillWidth: true
                visible: cmp._hasData && !cmp._dry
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
                                        // running totals start at zero, the rest fits the data
                                        return cmp._isTotal ? 0 : NaN;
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
                    columnSpacing: cmp._shownLabels.length > 3 ? 5 : 8
                    rowSpacing: 5

                    Repeater {
                        model: cmp._cells
                        delegate: PlasmaComponents3.Label {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredWidth: modelData.first ? 150 : (cmp._shownLabels.length > 3 ? 62 : 80)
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

        }
    }

    // ── The date of a week or a day ───────────────────────────────────────
    PlasmaComponents3.Popup {
        id: datePopup
        anchors.centerIn: QQC2.Overlay.overlay
        modal: true
        dim: false
        padding: 10
        closePolicy: PlasmaComponents3.Popup.CloseOnEscape | PlasmaComponents3.Popup.CloseOnPressOutside
        width: 300
        onAboutToShow: {
            // The picked week or day in the latest year that has reached it
            // (the newest year of the comparison can be long ago).
            var last = parseInt(archive.latest.substring(0, 4), 10);
            var r = C.range(cmp.periodId, last, cmp._southern);
            if (r.start > archive.latest)
                r = C.range(cmp.periodId, last - 1, cmp._southern);
            datePicker.selectedDate = r.start;
            datePicker.rangeStart = cmp._picked === "week" ? r.start : "";
            datePicker.rangeEnd = cmp._picked === "week" ? r.end : "";
            datePicker.showMonthOf(r.start);
        }
        contentItem: ColumnLayout {
            spacing: 6
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: cmp._picked === "week" ? i18n("Select the first day of the week") : i18n("Select day")
                font: cmp.hview._f(11, true)
            }
            HistoryDatePicker {
                id: datePicker
                Layout.fillWidth: true
                // (only the month and the day count: five years back reach any of them)
                minDate: H.isoOf(parseInt(archive.latest.substring(0, 4), 10) - 4, 0, 1)
                maxDate: archive.latest
                onPicked: function (iso) {
                    cmp._pickDate(iso);
                    datePopup.close();
                }
            }
        }
    }

    // ── The years ─────────────────────────────────────────────────────────
    PlasmaComponents3.Popup {
        id: yearPopup
        anchors.centerIn: QQC2.Overlay.overlay
        modal: true
        dim: false
        padding: 10
        closePolicy: PlasmaComponents3.Popup.CloseOnEscape | PlasmaComponents3.Popup.CloseOnPressOutside
        width: 320
        onAboutToShow: yearChoice.positionViewAtBeginning()
        contentItem: ColumnLayout {
            spacing: 6
            PlasmaComponents3.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: i18n("Choose up to %1 years (%2 selected)", C.MAX_YEARS, cmp.years.length)
                font: cmp.hview._f(11, true)
            }
            GridView {
                id: yearChoice
                Layout.fillWidth: true
                Layout.preferredHeight: cellHeight * 7
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                cellWidth: Math.floor(width / 5)
                cellHeight: Math.round(Kirigami.Units.gridUnit * 1.8)
                model: C.availableYears(cmp.periodId, cmp._southern, archive.latest)
                PlasmaComponents3.ScrollBar.vertical: PlasmaComponents3.ScrollBar {}
                delegate: Item {
                    id: yearCell
                    required property var modelData
                    readonly property int at: cmp.years.indexOf(modelData)
                    width: yearChoice.cellWidth
                    height: yearChoice.cellHeight
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 2
                        radius: 5
                        color: yearCell.at >= 0 ? Qt.alpha(cmp._colors[yearCell.at], 0.3) : Qt.alpha(Kirigami.Theme.textColor, yearHover.hovered ? 0.14 : 0.06)
                        border.width: yearCell.at >= 0 ? 1 : 0
                        border.color: yearCell.at >= 0 ? cmp._colors[yearCell.at] : "transparent"
                        opacity: yearCell.at < 0 && cmp.years.length >= C.MAX_YEARS ? 0.4 : 1
                        PlasmaComponents3.Label {
                            anchors.centerIn: parent
                            text: C.yearLabel(cmp.periodId, yearCell.modelData, cmp._southern)
                            font: cmp.hview._f(10, yearCell.at >= 0)
                        }
                        HoverHandler {
                            id: yearHover
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            onTapped: cmp._toggleYear(yearCell.modelData)
                        }
                    }
                }
            }
        }
    }
}
