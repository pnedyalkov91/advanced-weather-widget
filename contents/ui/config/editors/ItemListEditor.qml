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
 * that is dragged by its handle (ReorderList.qml), with its own options (prefix icon, custom icon,
 * and for some items a panel that opens under the line). Used by PanelItemsEditor.qml, TooltipItemsEditor.qml and
 * DetailsItemsEditor.qml (the Panel, Tooltip and Widget tabs), which say what is listed and where
 * it is saved.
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

ReorderList {
    id: editor

    /** The settings page (configAppearance) */
    required property var configRoot
    /** [{ itemId, label, description }] */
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
    signal iconRequested(string key, string name)

    // The item whose options are open ("" = none). One at a time.
    property string openKey: ""

    // What the list is built from. When it changes from outside (mode switched, settings
    // restored) the list is built again; changes made here are already in the list.
    readonly property string _source: defs.length + "|" + order + "|" + itemIcons
    property bool _internal: false

    Component.onCompleted: load()
    on_SourceChanged: if (!_internal)
        load()
    onDefsChanged: openKey = ""
    onReordered: commit()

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
                shown: shown,
                withIcon: icons[def.itemId] !== false,
                name: def.label,
                about: def.description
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

        editor.setItems(list);
    }

    function commit() {
        var byPlace = editor.itemsInOrder();
        var withIcon = {};
        byPlace.forEach(function (row) {
            withIcon[row.key] = row.withIcon;
        });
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
    delegate: ReorderCard {
        id: card

        required property string key
        required property bool shown
        required property bool withIcon
        required property string name
        required property string about

        readonly property bool hasOptions: editor.optionsFor(key) !== null
        readonly property bool open: editor.openKey === key && shown && hasOptions

        reorder: editor
        extraHeight: open ? optionsLoader.implicitHeight + Kirigami.Units.largeSpacing : 0
        onDragStarted: editor.openKey = ""

        // Turn the item on or off
        PlasmaComponents3.Switch {
            checked: card.shown
            Accessible.name: card.name
            onToggled: {
                editor.setValue(card.index, "shown", checked);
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
                editor.setValue(card.index, "withIcon", checked);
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
            onClicked: editor.iconRequested(card.key, card.name)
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

        extra: Loader {
            id: optionsLoader
            readonly property string itemKey: card.key
            x: Kirigami.Units.iconSizes.medium + Kirigami.Units.largeSpacing
            width: parent.width - x
            active: card.open
            sourceComponent: editor.optionsFor(card.key)
        }
    }
}
