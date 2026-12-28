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
 * DetailsItemsEditor - the list of the Details items (Appearance > Widget > Details), or of the
 * Simple mode items when `simple` is true. Each item is one line that can be turned on or off,
 * dragged by its handle to a new place, and has its own options (prefix icon, custom icon, and for
 * some items a panel that opens under the line).
 *
 * A change is written straight to the st_ keys of `configRoot`; Apply / Cancel of the settings
 * window keeps or drops it. Only the order of the items that are on is saved, so the next time the
 * settings are opened the items that are off are listed after them.
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import "../../components"
import "../../js/core/configUtils.js" as ConfigUtils

Item {
    id: editor

    /** The settings page (configAppearance): owns the st_ keys and the item definitions */
    required property var configRoot
    property bool simple: false

    // One line of the list and the room between two lines
    readonly property real lineHeight: Kirigami.Units.gridUnit * 2.6
    readonly property real lineGap: Kirigami.Units.smallSpacing
    readonly property real step: lineHeight + lineGap

    // The item whose options are open ("" = none). One at a time.
    property string openKey: ""
    readonly property Item openCard: {
        for (var i = 0; i < rows.count; i++) {
            var card = rows.itemAt(i);
            if (card && card.key === editor.openKey)
                return card;
        }
        return null;
    }
    readonly property int openPlace: openCard ? openCard.place : -1
    readonly property real openExtra: openCard ? openCard.extraHeight : 0

    // What the list is built from. When it changes from outside (mode switched, settings
    // restored) the list is built again; changes made here are already in the list.
    readonly property string _source: simple ? "simple|" + configRoot.st_widgetSimpleDetailsOrder + "|" + configRoot.st_widgetSimpleDetailsItemIcons : "details|" + configRoot.st_widgetDetailsOrder + "|" + configRoot.st_widgetDetailsItemIcons
    property bool _internal: false

    // The scrolling page around the list, for scrolling while an item is dragged
    property Flickable _flickable: null

    implicitHeight: Math.max(0, items.count * step - lineGap) + openExtra

    Component.onCompleted: load()
    on_SourceChanged: if (!_internal)
        load()
    onSimpleChanged: openKey = ""

    ListModel {
        id: items
    }

    function _defs() {
        return simple ? configRoot.allSimpleDefs : configRoot.allDetailsDefs;
    }

    function load() {
        var defs = _defs();
        // An empty Simple mode list shows the default items in the widget (SimpleView.qml)
        var order = simple ? (configRoot.st_widgetSimpleDetailsOrder || "humidity;pressure;preciprate;precipsum") : configRoot.st_widgetDetailsOrder;
        var icons = ConfigUtils.parseBoolMap((simple ? configRoot.st_widgetSimpleDetailsItemIcons : configRoot.st_widgetDetailsItemIcons) || "");
        var byId = {};
        for (var d = 0; d < defs.length; d++)
            byId[defs[d].itemId] = defs[d];

        var list = [];
        var seen = {};
        function add(def, shown) {
            seen[def.itemId] = true;
            list.push({
                key: def.itemId,
                place: list.length,
                shown: shown,
                withIcon: icons[def.itemId] !== false,
                name: def.label,
                about: def.description,
                fallback: def.iconFallback
            });
        }
        order.split(";").forEach(function (token) {
            var id = token.trim();
            if (byId[id] && !seen[id])
                add(byId[id], true);
        });
        defs.forEach(function (def) {
            if (!seen[def.itemId])
                add(def, false);
        });

        // The same number of lines: change them where they are (no lines are torn down)
        if (items.count === list.length) {
            for (var i = 0; i < list.length; i++)
                items.set(i, list[i]);
            return;
        }
        items.clear();
        for (var k = 0; k < list.length; k++)
            items.append(list[k]);
    }

    // Put the line of model row `row` at `to`; the lines between move over by one.
    // The rows of the model never move (the lines would be made again, in the middle of
    // a drag): each has a place.
    function place(row, to) {
        var from = items.get(row).place;
        if (from === to)
            return;
        for (var i = 0; i < items.count; i++) {
            var at = items.get(i).place;
            if (i === row)
                items.setProperty(i, "place", to);
            else if (from < to && at > from && at <= to)
                items.setProperty(i, "place", at - 1);
            else if (from > to && at >= to && at < from)
                items.setProperty(i, "place", at + 1);
        }
    }

    function commit() {
        var byPlace = [];
        var withIcon = {};
        for (var n = 0; n < items.count; n++) {
            var row = items.get(n);
            byPlace[row.place] = row;
            withIcon[row.key] = row.withIcon;
        }
        var order = byPlace.filter(function (r) {
            return r.shown;
        }).map(function (r) {
            return r.key;
        }).join(";");
        var icons = _defs().map(function (def) {
            return def.itemId + "=" + (withIcon[def.itemId] !== false ? "1" : "0");
        }).join(";");

        _internal = true;
        if (simple) {
            configRoot.st_widgetSimpleDetailsOrder = order;
            configRoot.st_widgetSimpleDetailsItemIcons = icons;
        } else {
            configRoot.st_widgetDetailsOrder = order;
            configRoot.st_widgetDetailsItemIcons = icons;
        }
        _internal = false;
    }

    function _findFlickable() {
        var p = editor.parent;
        while (p && !(p instanceof Flickable))
            p = p.parent;
        return p;
    }

    // ── The icon of an item, as the widget draws it ──────────────────────
    // Sunrise / Sunset and the moon have two icons (rise and set).
    component ItemIcons: Item {
        id: itemIcons
        required property string key
        readonly property var ids: key === "suntimes" ? ["suntimes-sunrise", "suntimes-sunset"] : key === "moonphase" ? ["moonrise", "moonset"] : [key]

        implicitWidth: Kirigami.Units.iconSizes.smallMedium * 2 + Kirigami.Units.smallSpacing
        implicitHeight: Kirigami.Units.iconSizes.smallMedium

        Row {
            anchors.centerIn: parent
            spacing: Kirigami.Units.smallSpacing
            Repeater {
                model: itemIcons.ids
                delegate: WeatherIcon {
                    required property string modelData
                    iconInfo: editor.configRoot.resolveDetailsIcon(modelData)
                    iconSize: Kirigami.Units.iconSizes.smallMedium
                    glowEnabled: false
                }
            }
        }
    }

    // ── A "label: drop-down" line in the options of an item ──────────────
    component OptionCombo: RowLayout {
        id: option
        required property string label
        required property var choices // [{ text, value }]
        required property var current
        signal chosen(var value)

        spacing: Kirigami.Units.largeSpacing
        QQC2.Label {
            text: option.label
            font: Kirigami.Theme.smallFont
            opacity: 0.8
        }
        QQC2.ComboBox {
            Layout.fillWidth: true
            Layout.maximumWidth: Kirigami.Units.gridUnit * 18
            textRole: "text"
            model: option.choices
            currentIndex: Math.max(0, option.choices.findIndex(c => c.value === option.current))
            onActivated: index => option.chosen(option.choices[index].value)
        }
        Item {
            Layout.fillWidth: true
        }
    }

    // ── Options of the items that have them ──────────────────────────────
    Component {
        id: suntimesOptions
        OptionCombo {
            label: i18n("Sun times mode:")
            current: editor.configRoot.st_widgetSunTimesMode
            onChosen: value => editor.configRoot.st_widgetSunTimesMode = value
            choices: [
                {
                    text: i18n("Both (sunrise & sunset)"),
                    value: "both"
                },
                {
                    text: i18n("Sunrise only"),
                    value: "sunrise"
                },
                {
                    text: i18n("Sunset only"),
                    value: "sunset"
                },
                {
                    text: i18n("Upcoming (auto)"),
                    value: "upcoming"
                }
            ]
        }
    }
    Component {
        id: moonphaseOptions
        OptionCombo {
            label: i18n("Moon mode:")
            current: editor.configRoot.st_widgetMoonMode
            onChosen: value => editor.configRoot.st_widgetMoonMode = value
            choices: [
                {
                    text: i18n("Phase + moonrise & moonset"),
                    value: "full"
                },
                {
                    text: i18n("Phase + upcoming rise/set"),
                    value: "upcoming"
                },
                {
                    text: i18n("Upcoming rise/set only"),
                    value: "upcoming-times"
                },
                {
                    text: i18n("Moon phase only"),
                    value: "phase"
                },
                {
                    text: i18n("Moonrise & moonset only"),
                    value: "times"
                },
                {
                    text: i18n("Moonrise only"),
                    value: "moonrise"
                },
                {
                    text: i18n("Moonset only"),
                    value: "moonset"
                }
            ]
        }
    }
    Component {
        id: airqualityOptions
        ExpandedItemsOptions {
            configRoot: editor.configRoot
            cfgKey: "st_aqiExpandedItems"
            headline: i18n("Show pollutants in expanded view:")
            choices: [
                {
                    key: "pm2_5",
                    text: i18n("PM2.5")
                },
                {
                    key: "pm10",
                    text: i18n("PM10")
                },
                {
                    key: "no2",
                    text: i18n("NO₂")
                },
                {
                    key: "o3",
                    text: i18n("O₃")
                },
                {
                    key: "so2",
                    text: i18n("SO₂")
                },
                {
                    key: "co",
                    text: i18n("CO")
                }
            ]
        }
    }
    Component {
        id: pollenOptions
        ExpandedItemsOptions {
            configRoot: editor.configRoot
            cfgKey: "st_pollenExpandedItems"
            headline: i18n("Show pollen types in expanded view:")
            choices: [
                {
                    key: "alder",
                    text: i18n("Alder")
                },
                {
                    key: "birch",
                    text: i18n("Birch")
                },
                {
                    key: "grass",
                    text: i18n("Grass")
                },
                {
                    key: "mugwort",
                    text: i18n("Mugwort")
                },
                {
                    key: "olive",
                    text: i18n("Olive")
                },
                {
                    key: "ragweed",
                    text: i18n("Ragweed")
                }
            ]
        }
    }
    Component {
        id: spaceweatherOptions
        ExpandedItemsOptions {
            configRoot: editor.configRoot
            cfgKey: "st_spaceWeatherExpandedItems"
            headline: i18n("Show space weather items in expanded view:")
            choices: [
                {
                    key: "gscale",
                    text: i18n("Geomagnetic Storm")
                },
                {
                    key: "kp",
                    text: i18n("Kp Index")
                },
                {
                    key: "solarwind",
                    text: i18n("Solar Wind")
                },
                {
                    key: "aurora",
                    text: i18n("Aurora Visibility")
                },
                {
                    key: "bz",
                    text: i18n("Magnetic Field (Bz)")
                },
                {
                    key: "xray",
                    text: i18n("X-ray Flare Class")
                }
            ]
        }
    }
    Component {
        id: datetimeOptions
        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing
            ExpandedItemsOptions {
                visible: !editor.simple
                Layout.fillWidth: true
                configRoot: editor.configRoot
                cfgKey: "st_detailsHiddenParts"
                hiddenPrefix: "datetime"
                headline: editor._partsHeadline("datetime")
                choices: editor._parts("datetime")
                keepOne: editor._keepOne("datetime")
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: i18n("Date and time formats are set in Misc → Date and Time.")
                font: Kirigami.Theme.smallFont
                opacity: 0.6
            }
            OptionCombo {
                Layout.fillWidth: true
                label: i18n("First day of week:")
                current: editor.configRoot.st_calendarFirstDayOfWeek
                onChosen: value => editor.configRoot.st_calendarFirstDayOfWeek = value
                choices: [
                    {
                        text: i18n("Use region defaults"),
                        value: -1
                    },
                    {
                        text: i18n("Sunday"),
                        value: 0
                    },
                    {
                        text: i18n("Monday"),
                        value: 1
                    },
                    {
                        text: i18n("Friday"),
                        value: 5
                    },
                    {
                        text: i18n("Saturday"),
                        value: 6
                    }
                ]
            }
        }
    }

    // ── What a card shows besides its value: pages and second lines ──────
    // The keys are the part names of DetailsView.partShown(); for a page it is the page's key
    // (views/details/DetailPages.qml). The widget's Simple mode chips show none of these.
    function _parts(key) {
        function p(k, text) {
            return {
                key: k,
                text: text
            };
        }
        switch (key) {
        case "feelslike":
            return [p("air", i18n("Air temperature line")), p("today", i18n("Feels like today")), p("ground", i18n("Ground temperature"))];
        case "humidity":
            return [p("vpd", i18n("Vapour deficit")), p("soil", i18n("Soil moisture"))];
        case "pressure":
            return [p("tendency", i18n("3-hour tendency")), p("switch", i18n("Sea level / station switch"))];
        case "wind":
            return [p("direction", i18n("Direction")), p("gusts", i18n("Wind gusts")), p("max", i18n("Peak gust today")), p("aloft", i18n("Wind at 80 m"))];
        case "dewpoint":
            return [p("air", i18n("Air temperature line")), p("wetbulb", i18n("Wet bulb"))];
        case "visibility":
            return [p("cloud", i18n("Cloud cover"))];
        case "preciprate":
            return [p("chance", i18n("Chance of precipitation")), p("cape", i18n("CAPE (storm energy)"))];
        case "precipsum":
            return [p("rain", i18n("Rain today")), p("hours", i18n("Wet hours")), p("et0", i18n("Evapotranspiration"))];
        case "uvindex":
            return [p("peak", i18n("Today's peak line")), p("clear", i18n("UV without clouds")), p("solar", i18n("Solar radiation")), p("sunshine", i18n("Sunshine today"))];
        case "snowcover":
            return [p("snowfall", i18n("New snow today")), p("freezing", i18n("Freezing level"))];
        case "alerts":
            return [p("time", i18n("Start and end time")), p("description", i18n("Description")), p("instruction", i18n("Instructions")), p("source", i18n("Provider and website"))];
        case "datetime":
            return [p("date", i18n("Date")), p("time", i18n("Time"))];
        case "nextrain":
            return [p("until", i18n("When it stops")), p("amount", i18n("Amount")), p("chance", i18n("Chance"))];
        case "outside":
            return [p("walk", i18n("Walking")), p("run", i18n("Running")), p("cycle", i18n("Cycling")), p("score", i18n("Score")), p("factors", i18n("Factors")), p("advice", i18n("Advice"))];
        case "yesterday":
            return [p("highlow", i18n("High and low line")), p("wind", i18n("Wind")), p("rain", i18n("Precipitation")), p("past", i18n("Past days page")), p("avg", i18n("Past days average"))];
        }
        return [];
    }
    // At least one of these stays on
    function _keepOne(key) {
        return key === "outside" ? ["walk", "run", "cycle"] : key === "datetime" ? ["date", "time"] : [];
    }
    // The line above the switches, and the note below them
    function _partsHeadline(key) {
        return key === "alerts" ? i18n("Show in the alert details:") : key === "datetime" ? i18n("Show in the value:") : i18n("Show on the card:");
    }
    function _partsHint(key) {
        switch (key) {
        case "feelslike":
        case "humidity":
        case "wind":
        case "dewpoint":
        case "visibility":
        case "preciprate":
        case "precipsum":
        case "uvindex":
        case "snowcover":
            return i18n("Extra pages appear only when your weather provider sends the data.");
        case "outside":
            return i18n("Factors and advice are in the card's info tooltip.");
        }
        return "";
    }
    Component {
        id: partsOptions
        ExpandedItemsOptions {
            // (set by the Loader that makes this)
            readonly property string itemKey: parent ? parent.itemKey : ""
            configRoot: editor.configRoot
            cfgKey: "st_detailsHiddenParts"
            hiddenPrefix: itemKey
            headline: editor._partsHeadline(itemKey)
            choices: editor._parts(itemKey)
            keepOne: editor._keepOne(itemKey)
            hint: editor._partsHint(itemKey)
        }
    }

    // Recent Days: its parts, and how many past days its table shows
    Component {
        id: yesterdayOptions
        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing
            ExpandedItemsOptions {
                Layout.fillWidth: true
                configRoot: editor.configRoot
                cfgKey: "st_detailsHiddenParts"
                hiddenPrefix: "yesterday"
                headline: editor._partsHeadline("yesterday")
                choices: editor._parts("yesterday")
            }
            RowLayout {
                spacing: Kirigami.Units.smallSpacing
                enabled: pastPage.indexOf("yesterday.past") < 0
                readonly property var pastPage: String(editor.configRoot.st_detailsHiddenParts).split(",")
                QQC2.Label {
                    text: i18n("Past days to show:")
                }
                PlasmaComponents3.SpinBox {
                    from: 2
                    to: 7
                    value: editor.configRoot.st_detailsPastDays
                    onValueModified: editor.configRoot.st_detailsPastDays = value
                }
            }
        }
    }

    function _optionsFor(key) {
        switch (key) {
        case "suntimes":
            return suntimesOptions;
        case "moonphase":
            return moonphaseOptions;
        case "airquality":
            return airqualityOptions;
        case "pollen":
            return pollenOptions;
        case "spaceweather":
            return spaceweatherOptions;
        case "datetime":
            return datetimeOptions;
        }
        // the parts of a card: Details mode only ("condition" is just its value)
        if (key === "yesterday" && !simple)
            return yesterdayOptions;
        return !simple && _parts(key).length > 0 ? partsOptions : null;
    }

    // ── The lines ─────────────────────────────────────────────────────────
    // They lie at fixed places, so that the one being dragged can follow the pointer
    // while the others make room for it.
    Repeater {
        id: rows
        model: items

        delegate: QQC2.Frame {
            id: card

            required property int index
            required property string key
            required property int place
            required property bool shown
            required property bool withIcon
            required property string name
            required property string about
            required property string fallback

            readonly property bool hasOptions: editor._optionsFor(key) !== null
            readonly property bool open: editor.openKey === key && shown && hasOptions
            readonly property real extraHeight: open ? optionsLoader.implicitHeight + Kirigami.Units.largeSpacing : 0

            // While dragged the line follows the pointer instead of its place
            property bool dragging: false
            property real dragY: 0
            property real dragStartY: 0

            // Follow the pointer to `dragStartY + moved` and make room there
            function follow(moved) {
                var bottom = (items.count - 1) * editor.step;
                dragY = Math.max(0, Math.min(bottom, dragStartY + moved));
                editor.place(index, Math.round(dragY / editor.step));
            }

            width: editor.width
            height: editor.lineHeight + extraHeight
            y: dragging ? dragY : place * editor.step + (editor.openPlace >= 0 && place > editor.openPlace ? editor.openExtra : 0)
            z: dragging ? 10 : 0
            padding: 0
            leftPadding: Kirigami.Units.smallSpacing
            rightPadding: Kirigami.Units.largeSpacing
            // Lifted a little while it is dragged
            opacity: dragging ? 0.9 : 1

            Behavior on y {
                enabled: !card.dragging
                NumberAnimation {
                    duration: Kirigami.Units.shortDuration
                    easing.type: Easing.OutCubic
                }
            }

            contentItem: Item {
                clip: true

                RowLayout {
                    id: line
                    width: parent.width
                    height: editor.lineHeight
                    spacing: Kirigami.Units.smallSpacing

                    // The handle: drag it to move the item
                    Kirigami.Icon {
                        source: "handle-sort"
                        Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                        Layout.preferredHeight: Kirigami.Units.iconSizes.medium

                        HoverHandler {
                            cursorShape: card.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        }

                        DragHandler {
                            id: drag
                            target: null
                            xAxis.enabled: false
                            cursorShape: Qt.ClosedHandCursor
                            // the page around the list must not take the drag over
                            grabPermissions: PointerHandler.CanTakeOverFromAnything

                            onActiveChanged: {
                                if (active) {
                                    editor._flickable = editor._findFlickable();
                                    // where the line is now, before an open panel closes
                                    card.dragStartY = card.y;
                                    card.dragY = card.y;
                                    card.dragging = true;
                                    editor.openKey = "";
                                } else {
                                    card.dragging = false;
                                    editor.commit();
                                }
                            }
                            onActiveTranslationChanged: {
                                if (active)
                                    card.follow(activeTranslation.y);
                            }
                        }

                        // Scroll the page while the pointer is near its top or bottom edge
                        Timer {
                            interval: 16
                            repeat: true
                            running: card.dragging && editor._flickable !== null
                            onTriggered: {
                                var page = editor._flickable;
                                var y = page.mapFromItem(null, 0, drag.centroid.scenePosition.y).y;
                                var edge = Kirigami.Units.gridUnit * 3;
                                var by = y < edge ? -(edge - y) / 4 : (y > page.height - edge ? (y - page.height + edge) / 4 : 0);
                                if (by === 0)
                                    return;
                                var min = page.originY - page.topMargin;
                                var max = Math.max(min, page.originY + page.contentHeight + page.bottomMargin - page.height);
                                var to = Math.max(min, Math.min(max, page.contentY + Math.max(-16, Math.min(16, by))));
                                card.dragStartY += to - page.contentY;
                                page.contentY = to;
                                card.follow(drag.activeTranslation.y);
                            }
                        }
                    }

                    // Turn the item on or off
                    PlasmaComponents3.Switch {
                        checked: card.shown
                        Accessible.name: card.name
                        onToggled: {
                            items.setProperty(card.index, "shown", checked);
                            if (!checked && editor.openKey === card.key)
                                editor.openKey = "";
                            editor.commit();
                        }
                    }

                    ItemIcons {
                        key: card.key
                        opacity: card.shown ? 1.0 : 0.4
                    }

                    QQC2.Label {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 0
                        text: card.name
                        elide: Text.ElideRight
                        opacity: card.shown ? 1.0 : 0.6

                        HoverHandler {
                            id: nameHover
                        }
                        QQC2.ToolTip.text: card.about
                        QQC2.ToolTip.visible: nameHover.hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }

                    // The options, each in a column of its own (empty where an item has
                    // none) so they line up from line to line
                    QQC2.CheckBox {
                        enabled: card.shown
                        text: i18n("Icon")
                        checked: card.withIcon
                        onToggled: {
                            items.setProperty(card.index, "withIcon", checked);
                            editor.commit();
                        }
                        QQC2.ToolTip.text: i18n("Show prefix icon")
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }

                    // Choose an own icon
                    QQC2.ToolButton {
                        enabled: card.shown
                        icon.name: "color-picker"
                        Accessible.name: i18n("Configure icon\u2026")
                        onClicked: editor.configRoot.openDetailsIconDialog(card.key, card.name, card.fallback)
                        QQC2.ToolTip.text: i18n("Configure icon\u2026")
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }

                    // Opens the options of the item under its line
                    Item {
                        Layout.preferredWidth: optionsButton.implicitWidth
                        Layout.preferredHeight: optionsButton.implicitHeight

                        QQC2.ToolButton {
                            id: optionsButton
                            visible: card.hasOptions
                            enabled: card.shown
                            icon.name: "configure"
                            checkable: true
                            checked: card.open
                            Accessible.name: i18n("Options")
                            onClicked: editor.openKey = card.open ? "" : card.key
                            QQC2.ToolTip.text: i18n("Options")
                            QQC2.ToolTip.visible: hovered
                            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        }
                    }
                }

                Loader {
                    id: optionsLoader
                    readonly property string itemKey: card.key
                    anchors.top: line.bottom
                    x: Kirigami.Units.iconSizes.medium + Kirigami.Units.largeSpacing
                    width: parent.width - x
                    active: card.open
                    sourceComponent: editor._optionsFor(card.key)
                }
            }
        }
    }
}
