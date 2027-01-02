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
 * HistoryCompareBars.qml - monthly totals side by side, one bar per year in
 * every month. The numbers are written on the bars while there is room for
 * them; pointing at a month shows them all in a tooltip.
 */
import QtQuick
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

Item {
    id: root

    /** [{ label: "Jun", values: [newest, ..., oldest] }] */
    property var groups: []
    property var colors: []
    property var seriesLabels: []
    /** function(v) -> number written on a bar and on the axis */
    property var shortText: function (v) {
        return String(Math.round(v));
    }
    /** function(v) -> value with its unit (tooltip) */
    property var longText: shortText
    property bool animate: true
    /** Bars grow again whenever this changes. */
    property int run: 0

    implicitHeight: Kirigami.Units.gridUnit * 10

    readonly property int _n: colors.length
    readonly property real _max: {
        var m = 0;
        for (var i = 0; i < groups.length; ++i)
            for (var k = 0; k < groups[i].values.length; ++k)
                if (isFinite(groups[i].values[k]))
                    m = Math.max(m, groups[i].values[k]);
        if (m <= 0)
            return 1;
        var p = Math.pow(10, Math.floor(Math.log(m) / Math.LN10));
        var f = m / p;
        return (f <= 1 ? 1 : (f <= 2 ? 2 : (f <= 2.5 ? 2.5 : (f <= 5 ? 5 : 10)))) * p;
    }
    readonly property real _lineH: Math.ceil(metrics.height)
    readonly property real _left: Math.ceil(metrics.width) + Kirigami.Units.largeSpacing
    readonly property real _top: _lineH + 2
    readonly property real _plotH: Math.max(1, height - _top - _lineH - Kirigami.Units.smallSpacing)
    readonly property real _groupW: groups.length > 0 ? Math.max(0, width - _left) / groups.length : 0
    readonly property real _barW: Math.max(2, Math.min(Kirigami.Units.gridUnit * 1.8, _groupW * 0.82 / Math.max(1, _n)))
    readonly property bool _labelled: _barW >= Kirigami.Units.gridUnit * 1.25

    property real _grow: 1
    NumberAnimation {
        id: growAnim
        target: root
        property: "_grow"
        from: 0
        to: 1
        duration: 450
        easing.type: Easing.OutCubic
    }
    onRunChanged: {
        if (animate)
            growAnim.restart();
    }
    Component.onCompleted: {
        if (animate)
            growAnim.restart();
    }

    TextMetrics {
        id: metrics
        font: Kirigami.Theme.smallFont
        text: root.shortText(root._max)
    }

    // Grid: nothing, half, full.
    Repeater {
        model: 3
        delegate: Item {
            id: line
            required property int index
            readonly property real v: root._max * index / 2
            y: root._top + root._plotH * (1 - index / 2)
            width: root.width
            Rectangle {
                x: root._left
                width: Math.max(0, root.width - root._left)
                height: 1
                color: Kirigami.Theme.textColor
                opacity: line.index === 0 ? 0.25 : 0.12
            }
            PlasmaComponents3.Label {
                x: root._left - width - Kirigami.Units.smallSpacing
                y: -height / 2
                text: root.shortText(line.v)
                font: Kirigami.Theme.smallFont
                opacity: 0.7
            }
        }
    }

    Repeater {
        model: root.groups
        delegate: Item {
            id: group
            required property int index
            required property var modelData
            x: root._left + index * root._groupW
            width: root._groupW
            height: root.height

            Rectangle {
                anchors.fill: parent
                color: Kirigami.Theme.textColor
                opacity: hover.hovered ? 0.06 : 0
            }

            Row {
                id: bars
                x: (group.width - width) / 2
                y: root._top
                height: root._plotH

                Repeater {
                    model: group.modelData.values
                    delegate: Item {
                        id: slot
                        required property int index
                        required property real modelData
                        readonly property bool has: isFinite(modelData)
                        width: root._barW
                        height: root._plotH

                        Rectangle {
                            id: bar
                            anchors.bottom: parent.bottom
                            x: 1
                            width: parent.width - 2
                            height: slot.has && slot.modelData > 0 ? Math.max(1, slot.modelData / root._max * root._plotH * root._grow) : 0
                            radius: Math.min(2, width / 2)
                            color: root.colors[slot.index] || Kirigami.Theme.highlightColor
                        }
                        PlasmaComponents3.Label {
                            visible: root._labelled && slot.has
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: bar.top
                            text: slot.has ? root.shortText(slot.modelData) : ""
                            font: Kirigami.Theme.smallFont
                        }
                    }
                }
            }

            PlasmaComponents3.Label {
                x: (group.width - width) / 2
                y: root._top + root._plotH + Kirigami.Units.smallSpacing
                width: Math.min(implicitWidth, group.width)
                elide: Text.ElideRight
                text: group.modelData.label
                font: Kirigami.Theme.smallFont
                opacity: 0.75
            }

            HoverHandler {
                id: hover
            }
            PlasmaComponents3.ToolTip.visible: hover.hovered
            PlasmaComponents3.ToolTip.text: {
                var out = [group.modelData.label];
                for (var i = 0; i < group.modelData.values.length; ++i) {
                    var v = group.modelData.values[i];
                    out.push(root.seriesLabels[i] + ": " + (isFinite(v) ? root.longText(v) : "--"));
                }
                return out.join("\n");
            }
        }
    }
}
