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
 * GroupTree.qml - the settings in groups, each with a tick and an expand button
 *
 * Used by the Backup and Restore lists. The groups are those of
 * store/settingsGroups.js (Location, General, Appearance, Notifications and their
 * tabs). A tick on a group ticks everything under it; a group with only some of
 * its parts ticked shows the "partly" state.
 *
 *   selected   {leaf group id: true}   what is ticked (read it after selectionEdited)
 *   counts     {leaf group id: n}      the number shown behind a group
 *   available  {leaf group id: true}   the groups that can be ticked (null: all)
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "../../store/settingsGroups.js" as Groups

ColumnLayout {
    id: tree

    property var selected: ({})
    property var counts: ({})
    property var available: null
    // group id -> true for the groups that are opened
    property var expanded: ({})

    /** The ids of the leaf groups that are ticked */
    readonly property var tickedIds: Groups.ticked(selected)
    readonly property int tickedCount: tickedIds.length

    signal selectionEdited

    spacing: 0
    Layout.fillWidth: true

    // The texts for the group ids (literal strings, so they can be translated)
    function title(id) {
        switch (id) {
        case "location":
            return i18n("Location");
        case "location.place":
            return i18n("Location of this widget");
        case "location.saved":
            return i18n("Saved locations");
        case "general":
            return i18n("General");
        case "general.provider":
            return i18n("Provider, API keys and refresh");
        case "general.maps":
            return i18n("Weather maps / Radar");
        case "general.maps.radar":
            return i18n("Map provider and options");
        case "general.maps.view":
            return i18n("Map view and layers");
        case "general.alerts":
            return i18n("Weather alerts");
        case "general.debug":
            return i18n("Debug");
        case "appearance":
            return i18n("Appearance");
        case "appearance.panel":
            return i18n("Panel / System tray");
        case "appearance.widget":
            return i18n("Widget");
        case "appearance.widget.window":
            return i18n("Window, tabs, icons and font");
        case "appearance.widget.header":
            return i18n("Header buttons");
        case "appearance.widget.details":
            return i18n("Details");
        case "appearance.widget.simple":
            return i18n("Simple view");
        case "appearance.widget.forecast":
            return i18n("Forecast");
        case "appearance.tooltip":
            return i18n("Tooltip");
        case "appearance.misc":
            return i18n("Units, formats and misc");
        case "notifications":
            return i18n("Notifications");
        case "notifications.alerts":
            return i18n("Weather alerts");
        case "notifications.forecast":
            return i18n("Today and tomorrow");
        case "notifications.precip":
            return i18n("Rain and snow");
        case "notifications.uv":
            return i18n("UV index");
        case "notifications.space":
            return i18n("Geomagnetic activity");
        default:
            return i18n("Other settings");
        }
    }

    function _countOf(node) {
        var ids = Groups.leavesOf(node);
        var n = 0;
        for (var i = 0; i < ids.length; ++i) {
            if (!available || available[ids[i]])
                n += counts[ids[i]] || 0;
        }
        return n;
    }

    // The rows that are shown now: [{id, node, depth, open, hasChildren, state, count}]
    function rows() {
        var out = [];
        function walk(node, depth) {
            if (available) {
                var any = false;
                var ids = Groups.leavesOf(node);
                for (var i = 0; i < ids.length; ++i)
                    any = any || available[ids[i]] === true;
                if (!any)
                    return;
            }
            var has = node.children !== undefined;
            var open = has && expanded[node.id] === true;
            out.push({
                id: node.id,
                node: node,
                depth: depth,
                open: open,
                hasChildren: has,
                state: Groups.tickState(node, selected, available),
                count: _countOf(node)
            });
            if (open) {
                for (var c = 0; c < node.children.length; ++c)
                    walk(node.children[c], depth + 1);
            }
        }
        var top = Groups.tree();
        for (var t = 0; t < top.length; ++t)
            walk(top[t], 0);
        return out;
    }

    function toggleOpen(id) {
        var e = {};
        for (var k in expanded)
            e[k] = expanded[k];
        e[id] = !expanded[id];
        expanded = e;
    }

    function setOpenAll(open) {
        var e = {};
        function walk(node) {
            if (node.children) {
                e[node.id] = open;
                for (var i = 0; i < node.children.length; ++i)
                    walk(node.children[i]);
            }
        }
        var top = Groups.tree();
        for (var t = 0; t < top.length; ++t)
            walk(top[t]);
        expanded = e;
    }

    function tick(node, on) {
        selected = Groups.tickNode(node, selected, on, available);
        selectionEdited();
    }

    function selectAll(on) {
        selected = on ? Groups.allSelected(available) : ({});
        selectionEdited();
    }

    // A Flow, not a row: in a narrow window the buttons wrap instead of cutting the page
    Flow {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        QQC2.Button {
            icon.name: "edit-select-all"
            text: i18n("Select all")
            onClicked: tree.selectAll(true)
        }
        QQC2.Button {
            icon.name: "edit-select-none"
            text: i18n("Select none")
            onClicked: tree.selectAll(false)
        }
        QQC2.Button {
            icon.name: "arrow-down-double"
            text: i18n("Expand all")
            onClicked: tree.setOpenAll(true)
        }
        QQC2.Button {
            icon.name: "arrow-up-double"
            text: i18n("Collapse all")
            onClicked: tree.setOpenAll(false)
        }
    }

    Repeater {
        model: tree.rows()

        delegate: RowLayout {
            id: row
            required property var modelData

            Layout.fillWidth: true
            Layout.leftMargin: row.modelData.depth * Kirigami.Units.gridUnit
            spacing: 0

            // The expand button; a group with nothing under it gets the same space
            QQC2.ToolButton {
                id: opener
                Layout.preferredWidth: Kirigami.Units.gridUnit * 1.5
                Layout.preferredHeight: Kirigami.Units.gridUnit * 1.5
                enabled: row.modelData.hasChildren
                opacity: row.modelData.hasChildren ? 1 : 0
                icon.name: row.modelData.open ? "arrow-down" : "arrow-right"
                display: QQC2.AbstractButton.IconOnly
                text: row.modelData.open ? i18n("Collapse") : i18n("Expand")
                onClicked: tree.toggleOpen(row.modelData.id)
            }

            QQC2.CheckBox {
                id: box
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: tree.title(row.modelData.id) + (tree.counts && row.modelData.count > 0 ? "  (" + row.modelData.count + ")" : "")
                tristate: true
                checkState: row.modelData.state === 2 ? Qt.Checked : (row.modelData.state === 1 ? Qt.PartiallyChecked : Qt.Unchecked)
                // The ticks are drawn from `selected` only. A click does not flip the box
                // by itself (nextCheckState gives the state it has); it ticks everything
                // under the group, or clears it when all of it was ticked. ("toggled" is
                // not used: with a custom nextCheckState it is not always emitted.)
                nextCheckState: function () {
                    return checkState;
                }
                onClicked: tree.tick(row.modelData.node, row.modelData.state !== 2)
            }
        }
    }
}
