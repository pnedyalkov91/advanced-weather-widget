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
 * LayoutTabs.qml - a small segmented tab bar with a sliding highlight
 *
 * Used in the header of the Forecast tab to switch the daily / hourly layout. The
 * highlight is one pill that glides from tab to tab (position with a slight spring,
 * width with a softer curve, so it "stretches" on its way) while the labels fade.
 *
 * Plain QtQuick but for the tooltip of a tab without a name: colours and fonts come
 * in as properties, so the bar costs no Kirigami.Theme attachments (see the note at the top of ForecastView.qml).
 *
 *   model        [{ key: "cards", label: "Cards", glyph: "cards" }, ...]
 *   currentKey   the key of the selected tab
 *   activated    emitted with the key of the tab the user picked
 */
import QtQuick
import org.kde.plasma.components as PlasmaComponents3

Item {
    id: tabs

    property var model: []
    property string currentKey: ""
    property color textColor: "white"
    property font labelFont
    // false: the pill jumps and the labels switch at once (animations off)
    property bool animate: true
    // false: pictograms only (a narrow popup)
    property bool showLabels: true
    // true: only the chosen tab shows its name, the others say it in a tooltip
    // (for a bar with more tabs than there is room for)
    property bool labelCurrentOnly: false
    // short text shown by a screen reader / as tooltip-less hint for the whole bar
    property string accessibleName: ""

    signal activated(string key)

    readonly property int barHeight: 28
    readonly property int _pad: 3

    implicitHeight: barHeight
    implicitWidth: strip.implicitWidth + _pad * 2
    height: barHeight

    Accessible.role: Accessible.PageTabList
    Accessible.name: tabs.accessibleName

    // The tab the pill sits on (set by the tab that becomes the current one)
    property Item _currentItem: null
    // The pill only glides once the bar has been laid out; before that it just appears in place
    property bool _settled: false
    Component.onCompleted: Qt.callLater(function () {
        tabs._settled = true;
    })

    function _indexOfKey(k) {
        for (var i = 0; i < model.length; ++i)
            if (model[i].key === k)
                return i;
        return -1;
    }
    function _step(delta) {
        var n = model.length;
        if (n < 2)
            return;
        var i = _indexOfKey(currentKey);
        i = i < 0 ? 0 : (i + delta + n) % n;
        activated(model[i].key);
    }

    // The track
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Qt.rgba(tabs.textColor.r, tabs.textColor.g, tabs.textColor.b, 0.07)
    }

    // The sliding pill
    Rectangle {
        id: pill
        visible: tabs._currentItem !== null
        y: tabs._pad
        height: tabs.height - tabs._pad * 2
        x: tabs._currentItem ? tabs._currentItem.x + tabs._pad : 0
        width: tabs._currentItem ? tabs._currentItem.width : 0
        radius: height / 2
        color: Qt.rgba(tabs.textColor.r, tabs.textColor.g, tabs.textColor.b, 0.17)

        Behavior on x {
            enabled: tabs.animate && tabs._settled
            NumberAnimation {
                duration: 340
                easing.type: Easing.OutBack
                easing.overshoot: 1.05
            }
        }
        Behavior on width {
            enabled: tabs.animate && tabs._settled
            NumberAnimation {
                duration: 300
                easing.type: Easing.OutCubic
            }
        }
    }

    Row {
        id: strip
        x: tabs._pad
        y: tabs._pad
        height: tabs.height - tabs._pad * 2
        spacing: 0

        Repeater {
            model: tabs.model
            delegate: Item {
                id: tab
                required property var modelData
                required property int index

                readonly property bool current: tabs.currentKey === modelData.key
                readonly property bool pressed: tap.pressed
                readonly property bool named: tabs.showLabels && (!tabs.labelCurrentOnly || current)
                height: strip.height
                width: content.implicitWidth + (named ? 22 : (tabs.labelCurrentOnly ? 14 : 18))

                onCurrentChanged: if (current)
                    tabs._currentItem = tab
                Component.onCompleted: if (current)
                    tabs._currentItem = tab

                Accessible.role: Accessible.PageTab
                Accessible.name: modelData.label
                Accessible.selected: current
                Accessible.onPressAction: tabs.activated(modelData.key)

                Row {
                    id: content
                    anchors.centerIn: parent
                    spacing: 6
                    scale: tab.pressed ? 0.94 : 1.0
                    Behavior on scale {
                        enabled: tabs.animate
                        NumberAnimation {
                            duration: 110
                            easing.type: Easing.OutQuad
                        }
                    }
                    opacity: tab.current ? 1.0 : (hover.hovered ? 0.72 : 0.45)
                    Behavior on opacity {
                        enabled: tabs.animate
                        NumberAnimation {
                            duration: 180
                            easing.type: Easing.OutCubic
                        }
                    }

                    LayoutGlyph {
                        anchors.verticalCenter: parent.verticalCenter
                        kind: tab.modelData.glyph || tab.modelData.key
                        color: tabs.textColor
                    }
                    Text {
                        visible: tab.named
                        anchors.verticalCenter: parent.verticalCenter
                        text: tab.modelData.label
                        color: tabs.textColor
                        font: tabs.labelFont
                        renderType: Text.NativeRendering
                    }
                }

                HoverHandler {
                    id: hover
                    cursorShape: Qt.PointingHandCursor
                }
                Loader {
                    anchors.fill: parent
                    active: tabs.labelCurrentOnly && !tab.named && hover.hovered
                    sourceComponent: Item {
                        PlasmaComponents3.ToolTip.visible: true
                        PlasmaComponents3.ToolTip.delay: 300
                        PlasmaComponents3.ToolTip.text: tab.modelData.label
                    }
                }
                TapHandler {
                    id: tap
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onTapped: tabs.activated(tab.modelData.key)
                }
            }
        }
    }

    // Keyboard: Left / Right move between the tabs once the bar has the focus (Tab key)
    activeFocusOnTab: true
    Keys.onLeftPressed: tabs._step(-1)
    Keys.onRightPressed: tabs._step(1)
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(tabs.textColor.r, tabs.textColor.g, tabs.textColor.b, 0.55)
        // (a click does not focus the bar, so this only shows for keyboard navigation)
        visible: tabs.activeFocus
    }
}
