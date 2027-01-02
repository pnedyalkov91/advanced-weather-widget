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
 * ReorderList - cards the user puts in order by dragging them by their handle (ReorderCard.qml).
 * Used for every list that is put in order in the settings: the Panel, Tooltip and Details items,
 * the saved locations, the tabs and the graphs.
 *
 * Give it a `delegate` that is a ReorderCard, and the rows with `source` or setItems(). The rows
 * of the model do not move while a card is dragged (the card would be made again, in the middle
 * of the drag): each row has a `place`. After the drop the rows are sorted by their places.
 */
import QtQuick
import org.kde.kirigami as Kirigami

Item {
    id: list

    property alias delegate: rows.delegate
    readonly property int count: items.count
    /** The height of a card with one line, and the room between two cards */
    readonly property real lineHeight: Kirigami.Units.gridUnit * 2.6
    readonly property real lineGap: Kirigami.Units.smallSpacing
    /** [{ role: value }] in the order shown; null = the rows are given with setItems() */
    property var source: null

    /** The user dropped a card at another place; the rows are in the new order */
    signal reordered

    // Counts the cards as they are made and removed, so the places are worked out again
    property int _made: 0

    // The top of the card at every place, and the height of the list. Each card has its own
    // height (wrapped text, options that are open).
    readonly property var _layout: {
        var made = list._made;
        var heights = [];
        for (var i = 0; i < rows.count; i++) {
            var card = rows.itemAt(i);
            if (card)
                heights[card.place] = card.height;
        }
        var tops = [];
        var y = 0;
        for (var p = 0; p < heights.length; p++) {
            tops[p] = y;
            y += (heights[p] || 0) + list.lineGap;
        }
        return {
            tops: tops,
            height: Math.max(0, y - list.lineGap)
        };
    }

    implicitHeight: _layout.height

    onSourceChanged: if (source !== null)
        setItems(source)
    Component.onCompleted: if (source !== null)
        setItems(source)

    ListModel {
        id: items
    }

    /** Show these rows, in this order */
    function setItems(entries) {
        var i;
        // The same number of lines: change them where they are (no lines are torn down)
        if (items.count === entries.length) {
            for (i = 0; i < entries.length; i++)
                items.set(i, Object.assign({
                    place: i
                }, entries[i]));
            return;
        }
        items.clear();
        for (i = 0; i < entries.length; i++)
            items.append(Object.assign({
                place: i
            }, entries[i]));
    }

    /** The rows, in the order shown */
    function itemsInOrder() {
        var out = [];
        for (var i = 0; i < items.count; i++) {
            var row = items.get(i);
            out[row.place] = row;
        }
        return out;
    }

    /** Change one value of model row `row` (a card's `index`) */
    function setValue(row, role, value) {
        items.setProperty(row, role, value);
    }

    // Put the card of model row `row` at place `to`; the cards between move over by one
    function _move(row, to) {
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

    // The place a card of height `height` belongs to when its top is at `top`: after every
    // card whose middle it has passed
    function _placeAt(row, top, height) {
        var others = [];
        for (var i = 0; i < rows.count; i++) {
            var card = rows.itemAt(i);
            if (card && i !== row)
                others[card.place] = card.height;
        }
        var to = 0;
        var y = 0;
        others.forEach(function (h) {
            if (top > y + (h + list.lineGap) / 2)
                to++;
            y += h + list.lineGap;
        });
        return to;
    }

    // Sort the rows of the model by place (the cards move along with their rows)
    function _settle() {
        var changed = false;
        for (var p = 0; p < items.count; p++) {
            for (var i = p; i < items.count; i++) {
                if (items.get(i).place !== p)
                    continue;
                if (i !== p) {
                    items.move(i, p, 1);
                    changed = true;
                }
                break;
            }
        }
        if (changed)
            list.reordered();
    }

    Repeater {
        id: rows
        model: items
        onItemAdded: list._made++
        onItemRemoved: list._made++
    }
}
