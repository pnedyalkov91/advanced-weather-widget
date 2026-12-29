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
 * ItemListEditor - a list of items the user turns on or off and puts in order. Each item is one card
 * that is dragged by its handle, with its own options (prefix icon, custom icon, and for some items
 * a panel that opens under the line). Used by DetailsItemsEditor.qml (Appearance > Widget) and
 * TooltipItemsEditor.qml (Appearance > Tooltip), which say what is listed and where it is saved.
 *
 * Every change is reported at once with `edited`; Apply / Cancel of the settings window keeps or
 * drops it. Only the order of the items that are on is saved, so the next time the settings are
 * opened the items that are off are listed after them.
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

    /** The settings page (configAppearance) */
    required property var configRoot
    /** [{ itemId, label, description, iconFallback }] */
    property var defs: []
    /** The saved order of the items that are on, ";" separated */
    property string order: ""
    /** The saved "id=1;id=0" map: which items have their prefix icon */
    property string itemIcons: ""
    /** false: the lines have no "Icon" box and no icon button (nothing draws icons) */
    property bool iconControls: true
    /** function(id): the icon the widget draws for `id` (WeatherIcon.iconInfo) */
    property var iconInfo: function (id) {
        return null;
    }
    /** function(key): the Component with the options of an item, or null */
    property var optionsFor: function (key) {
        return null;
    }

    /** The user changed the list; the new values of `order` and `itemIcons` */
    signal edited(string order, string itemIcons)
    /** The user asked for another icon for an item */
    signal iconRequested(string key, string name, string fallback)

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
    readonly property string _source: defs.length + "|" + order + "|" + itemIcons
    property bool _internal: false

    // The scrolling page around the list, for scrolling while an item is dragged
    property Flickable _flickable: null

    implicitHeight: Math.max(0, items.count * step - lineGap) + openExtra

    Component.onCompleted: load()
    on_SourceChanged: if (!_internal)
        load()
    onDefsChanged: openKey = ""

    ListModel {
        id: items
    }

    function load() {
        var icons = ConfigUtils.parseBoolMap(itemIcons);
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
        var on = byPlace.filter(function (r) {
            return r.shown;
        }).map(function (r) {
            return r.key;
        }).join(";");
        var icons = defs.map(function (def) {
            return def.itemId + "=" + (withIcon[def.itemId] !== false ? "1" : "0");
        }).join(";");

        _internal = true;
        editor.edited(on, icons);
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
                delegate: Item {
                    id: cell
                    required property string modelData
                    width: Kirigami.Units.iconSizes.smallMedium
                    height: width
                    WeatherIcon {
                        anchors.centerIn: parent
                        iconInfo: editor.iconInfo(cell.modelData)
                        wiFontFamily: editor.configRoot.wiFontFamily
                        wiFontReady: editor.configRoot.wiFontReady
                        // the font's glyphs are wider than their size: drawn smaller to keep apart
                        iconSize: iconType === "wi" ? cell.width - 5 : cell.width
                        glowEnabled: false
                    }
                }
            }
        }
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

            readonly property bool hasOptions: editor.optionsFor(key) !== null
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
                        visible: editor.iconControls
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
                        visible: editor.iconControls
                        enabled: card.shown
                        icon.name: "color-picker"
                        Accessible.name: i18n("Configure icon\u2026")
                        onClicked: editor.iconRequested(card.key, card.name, card.fallback)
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
                    sourceComponent: editor.optionsFor(card.key)
                }
            }
        }
    }
}
