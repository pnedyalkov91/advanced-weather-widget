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
 * DetailsLayoutEditor.qml - edit mode of the Details tab (the pencil button in the popup header).
 *
 * The cards are shown as small tiles in the same places as the cards themselves (two to a row,
 * one in the list layout). A tile is dragged to another place, or moved a step with its arrows,
 * removed from the tab, and added again from the list below. Every finished change is saved at
 * once to widgetDetailsOrder, the setting the Details Items list in Settings uses; Cancel puts
 * back the order editing began with.
 */
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasmoid

import "../../components"
import "../../store"
import "../../store/schema.js" as Schema

Item {
    id: editor

    /** The DetailsView */
    required property var view

    signal done
    /** Done, and on to the settings of the items */
    signal moreOptions

    // the setting as it was when editing began, for Cancel
    property string _before: ""

    // every item the tab can show, in the order of the Details Items list in Settings
    readonly property var allIds: ["feelslike", "humidity", "pressure", "wind", "suntimes", "dewpoint", "visibility", "moonphase", "preciprate", "precipsum", "uvindex", "airquality", "pollen", "spaceweather", "alerts", "snowcover", "datetime", "nextrain", "outside", "yesterday", "condition"]

    readonly property int columns: view.isList ? 1 : 2
    readonly property real gap: 8
    readonly property real tileHeight: Kirigami.Units.gridUnit * 2.4
    readonly property real tileWidth: (grid.width - gap * (columns - 1)) / columns

    // the items that are not on the tab
    property var removed: []
    // the order as it is saved, to tell a change from outside (Settings) from our own
    readonly property string savedOrder: view.detailIds.join(";")
    property string _written: ""
    readonly property bool isDefault: savedOrder === String(Schema.defaultOf("widgetDetailsOrder"))

    // Tiles glide to their places; off while they are being made
    property bool settled: false

    // a small button of a tile
    component TileButton: PlasmaComponents3.ToolButton {
        property string tip: ""
        display: PlasmaComponents3.AbstractButton.IconOnly
        icon.width: Kirigami.Units.iconSizes.small
        icon.height: Kirigami.Units.iconSizes.small
        Layout.preferredWidth: Kirigami.Units.gridUnit * 1.5
        Layout.preferredHeight: Kirigami.Units.gridUnit * 1.5
        Accessible.name: tip
        PlasmaComponents3.ToolTip.text: tip
        PlasmaComponents3.ToolTip.visible: hovered
        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
    }

    implicitHeight: page.contentHeight

    onSavedOrderChanged: if (savedOrder !== _written)
        load()
    Component.onCompleted: {
        _before = String(Cfg.of(Plasmoid.id).widgetDetailsOrder);
        load();
    }

    // The rows of the model never move (the tiles would be made again, in the middle of a
    // drag): each has a place.
    ListModel {
        id: items
    }

    function load() {
        editor.settled = false;
        var on = view.detailIds.filter(function (id, i, all) {
            return allIds.indexOf(id) >= 0 && all.indexOf(id) === i;
        });
        items.clear();
        for (var i = 0; i < on.length; i++)
            items.append({
                key: on[i],
                place: i
            });
        // "condition" is not one of the Details Items in Settings, so it is not offered; an
        // old setting that still has it keeps its tile
        removed = allIds.filter(function (id) {
            return id !== "condition" && on.indexOf(id) < 0;
        });
        _written = savedOrder;
        Qt.callLater(function () {
            editor.settled = true;
        });
    }

    /** The ids on the tab, in their places. */
    function order() {
        var out = [];
        for (var i = 0; i < items.count; i++) {
            var row = items.get(i);
            out[row.place] = row.key;
        }
        return out;
    }

    function write(text) {
        _written = text;
        Cfg.of(Plasmoid.id).widgetDetailsOrder = text;
    }
    function save() {
        var text = order().join(";");
        if (text !== savedOrder)
            write(text);
    }

    // Put the tile of model row `row` at `to`; the tiles between move over by one
    function place(row, to) {
        var from = items.get(row).place;
        to = Math.max(0, Math.min(items.count - 1, to));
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

    // The last item stays: an empty setting would bring the default items back
    function remove(key) {
        var ids = order();
        if (ids.length <= 1)
            return;
        write(ids.filter(function (id) {
            return id !== key;
        }).join(";"));
        load();
    }

    function add(key) {
        var ids = order();
        if (ids.indexOf(key) >= 0)
            return;
        ids.push(key);
        write(ids.join(";"));
        load();
        // (it is the last tile; once the page has made room for it)
        reveal.restart();
    }

    function cancel() {
        if (String(Cfg.of(Plasmoid.id).widgetDetailsOrder) !== _before)
            write(_before);
        done();
    }

    function reset() {
        write(String(Schema.defaultOf("widgetDetailsOrder")));
        load();
    }

    Timer {
        id: reveal
        interval: 80
        onTriggered: page.contentY = Math.max(0, Math.min(page.contentHeight - page.height, grid.y + grid.height - page.height + editor.gap))
    }

    function iconFor(id) {
        switch (id) {
        case "moonphase":
            return view.resolveMoonPhaseIcon();
        case "wind":
            return view.resolveWindIcon();
        case "suntimes":
            return view.resolveIcon("suntimes-sunrise");
        }
        return view.resolveIcon(id);
    }

    // The tile being dragged ("" = none)
    property string dragKey: ""

    Flickable {
        id: page
        anchors.fill: parent
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: column.implicitHeight + 4
        // the page must not scroll under a tile being dragged
        interactive: editor.dragKey === ""

        PlasmaComponents3.ScrollBar.vertical: PlasmaComponents3.ScrollBar {
            id: bar
            policy: PlasmaComponents3.ScrollBar.AsNeeded
        }

        ColumnLayout {
            id: column
            // (the room for the scroll bar is kept all the time, so the tiles do not change width)
            width: page.width - 16
            spacing: editor.gap

            // The hint and the buttons on one line; the hint goes above them only in a popup
            // too narrow for both (the system tray, or a small minimum width)
            GridLayout {
                id: topRow
                Layout.fillWidth: true
                columns: width - actions.fullWidth - columnSpacing >= Kirigami.Units.gridUnit * 8 ? 2 : 1
                columnSpacing: Kirigami.Units.largeSpacing
                rowSpacing: editor.gap

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 0
                    text: i18n("Drag a card to move it, or use its arrows.")
                    wrapMode: Text.WordWrap
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    opacity: 0.8
                }
                // (the buttons wrap when even a line of their own is too short)
                Flow {
                    id: actions
                    readonly property real fullWidth: Math.ceil(moreButton.implicitWidth + resetButton.implicitWidth + cancelButton.implicitWidth + doneButton.implicitWidth + 3 * spacing) + 1
                    Layout.fillWidth: topRow.columns === 1
                    Layout.preferredWidth: fullWidth
                    spacing: Kirigami.Units.smallSpacing

                    PlasmaComponents3.Button {
                        id: moreButton
                        text: i18n("More item options")
                        icon.name: "configure"
                        onClicked: editor.moreOptions()
                        PlasmaComponents3.ToolTip.text: i18n("Open the Details Items settings")
                        PlasmaComponents3.ToolTip.visible: hovered
                        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    PlasmaComponents3.Button {
                        id: resetButton
                        text: i18n("Reset")
                        icon.name: "edit-undo"
                        enabled: !editor.isDefault
                        onClicked: editor.reset()
                        PlasmaComponents3.ToolTip.text: i18n("Back to the default cards and order")
                        PlasmaComponents3.ToolTip.visible: hovered
                        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    PlasmaComponents3.Button {
                        id: cancelButton
                        text: i18n("Cancel")
                        icon.name: "dialog-cancel"
                        onClicked: editor.cancel()
                        PlasmaComponents3.ToolTip.text: i18n("Undo the changes and finish")
                        PlasmaComponents3.ToolTip.visible: hovered
                        PlasmaComponents3.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    PlasmaComponents3.Button {
                        id: doneButton
                        text: i18n("Done")
                        icon.name: "dialog-ok-apply"
                        onClicked: editor.done()
                    }
                }
            }

            // ── The cards on the tab ─────────────────────────────────────
            Item {
                id: grid
                Layout.fillWidth: true
                implicitHeight: Math.ceil(items.count / editor.columns) * (editor.tileHeight + editor.gap) - editor.gap

                Repeater {
                    model: items

                    delegate: Rectangle {
                        id: tile

                        required property int index
                        required property string key
                        required property int place

                        readonly property bool dragging: editor.dragKey === key
                        // where the dragged tile is, and where in it the pointer took hold
                        property real dragX: 0
                        property real dragY: 0
                        property real grabX: 0
                        property real grabY: 0
                        // the pointer, in the view (kept while the page scrolls under it)
                        property point pointer

                        width: editor.tileWidth
                        height: editor.tileHeight
                        x: dragging ? dragX : (place % editor.columns) * (editor.tileWidth + editor.gap)
                        y: dragging ? dragY : Math.floor(place / editor.columns) * (editor.tileHeight + editor.gap)
                        z: dragging ? 10 : 0

                        radius: 10
                        color: dragging ? Qt.tint(view.themeBackgroundColor, Qt.alpha(view.themeHighlightColor, 0.35)) : view.cardBg
                        border.width: 1
                        border.color: dragging || grab.containsMouse ? view.themeHighlightColor : view.cardBorder

                        Behavior on x {
                            enabled: editor.settled && !tile.dragging
                            NumberAnimation {
                                duration: Kirigami.Units.shortDuration
                                easing.type: Easing.OutCubic
                            }
                        }
                        Behavior on y {
                            enabled: editor.settled && !tile.dragging
                            NumberAnimation {
                                duration: Kirigami.Units.shortDuration
                                easing.type: Easing.OutCubic
                            }
                        }

                        // Follow the pointer and make room under the tile's middle
                        function follow() {
                            var p = grid.mapFromItem(editor, pointer.x, pointer.y);
                            dragX = Math.max(0, Math.min(grid.width - width, p.x - grabX));
                            dragY = Math.max(0, Math.min(grid.height - height, p.y - grabY));
                            var col = Math.max(0, Math.min(editor.columns - 1, Math.floor((dragX + width / 2) / (editor.tileWidth + editor.gap))));
                            var row = Math.max(0, Math.floor((dragY + height / 2) / (editor.tileHeight + editor.gap)));
                            editor.place(index, row * editor.columns + col);
                        }
                        function drop() {
                            if (!dragging)
                                return;
                            editor.dragKey = "";
                            editor.save();
                        }

                        // The whole tile is the handle (the buttons lie above this)
                        MouseArea {
                            id: grab
                            anchors.fill: parent
                            hoverEnabled: true
                            preventStealing: true
                            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                            onPressed: mouse => {
                                tile.grabX = mouse.x;
                                tile.grabY = mouse.y;
                                tile.dragX = tile.x;
                                tile.dragY = tile.y;
                                tile.pointer = mapToItem(editor, mouse.x, mouse.y);
                                editor.dragKey = tile.key;
                            }
                            onPositionChanged: mouse => {
                                if (!tile.dragging)
                                    return;
                                tile.pointer = mapToItem(editor, mouse.x, mouse.y);
                                tile.follow();
                            }
                            onReleased: tile.drop()
                            onCanceled: tile.drop()
                        }

                        // Scroll the page while the pointer is near its top or bottom edge
                        Timer {
                            interval: 16
                            repeat: true
                            running: tile.dragging
                            onTriggered: {
                                var edge = Kirigami.Units.gridUnit * 2.5;
                                var y = tile.pointer.y;
                                var by = y < edge ? -(edge - y) / 4 : (y > page.height - edge ? (y - page.height + edge) / 4 : 0);
                                if (by === 0)
                                    return;
                                var to = Math.max(0, Math.min(page.contentHeight - page.height, page.contentY + Math.max(-14, Math.min(14, by))));
                                if (to === page.contentY)
                                    return;
                                page.contentY = to;
                                tile.follow();
                            }
                        }

                        RowLayout {
                            anchors {
                                fill: parent
                                leftMargin: 8
                                rightMargin: 4
                            }
                            spacing: 6

                            Kirigami.Icon {
                                source: "handle-sort"
                                fallback: "transform-move"
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                                opacity: 0.6
                            }
                            WeatherIcon {
                                iconInfo: editor.iconFor(tile.key)
                                iconSize: editor.view.iconSize
                                iconColor: editor.view.iconColorFor(editor.view.accentFor(tile.key))
                                Layout.alignment: Qt.AlignVCenter
                            }
                            PlasmaComponents3.Label {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 0
                                text: editor.view.labelFor(tile.key)
                                elide: Text.ElideRight
                                maximumLineCount: 2
                                wrapMode: Text.WordWrap
                                font: editor.view.weatherRoot ? editor.view.weatherRoot.wf(11, false) : Qt.font({})
                                color: editor.view.themeTextColor
                            }

                            TileButton {
                                tip: i18n("Move earlier")
                                icon.name: editor.columns > 1 ? "go-previous" : "go-up"
                                enabled: tile.place > 0
                                onClicked: {
                                    editor.place(tile.index, tile.place - 1);
                                    editor.save();
                                }
                            }
                            TileButton {
                                tip: i18n("Move later")
                                icon.name: editor.columns > 1 ? "go-next" : "go-down"
                                enabled: tile.place < items.count - 1
                                onClicked: {
                                    editor.place(tile.index, tile.place + 1);
                                    editor.save();
                                }
                            }
                            TileButton {
                                tip: i18n("Remove from the Details tab")
                                icon.name: "list-remove"
                                enabled: items.count > 1
                                // (later: removing makes the tiles anew, this button with them)
                                onClicked: Qt.callLater(editor.remove, tile.key)
                            }
                        }
                    }
                }
            }

            // ── Removed cards, to add again ──────────────────────────────
            PlasmaComponents3.Label {
                text: i18n("Removed cards")
                font.bold: true
                Layout.topMargin: Kirigami.Units.smallSpacing
            }
            PlasmaComponents3.Label {
                visible: editor.removed.length === 0
                text: i18n("Every card is on the tab.")
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                opacity: 0.7
            }
            Flow {
                Layout.fillWidth: true
                spacing: editor.gap

                Repeater {
                    model: editor.removed

                    delegate: PlasmaComponents3.Button {
                        required property string modelData
                        text: editor.view.labelFor(modelData)
                        icon.name: "list-add"
                        onClicked: Qt.callLater(editor.add, modelData)
                    }
                }
            }
        }
    }
}
