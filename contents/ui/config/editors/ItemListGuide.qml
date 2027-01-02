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
 * ItemListGuide - the legend of the buttons on each card of a ReorderList.qml. The defaults are
 * those of ItemListEditor.qml.
 * The controls drawn here are pictures of those: they do nothing.
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

ColumnLayout {
    id: guide
    spacing: Kirigami.Units.smallSpacing

    /** false: the lines have no icon controls (ItemListEditor.iconControls) */
    property bool iconControls: true
    /** What the switch of a card does ("" = the cards have no switch) */
    property string toggleText: i18n("Show / hide item")
    /** false: no card has options of its own */
    property bool optionsEntry: true
    /** The other buttons of a card: [{ icon, text }] */
    property var actions: []

    // the pictures are the controls of a line, drawn small
    readonly property int pictureSize: Kirigami.Units.iconSizes.small

    component Entry: Row {
        id: entry
        required property string text
        default property alias picture: holder.data
        property alias pictureWidth: holder.width
        spacing: Kirigami.Units.smallSpacing

        Item {
            id: holder
            width: guide.pictureSize
            height: guide.pictureSize
            anchors.verticalCenter: parent.verticalCenter
        }
        QQC2.Label {
            anchors.verticalCenter: parent.verticalCenter
            text: entry.text
            font: Kirigami.Theme.smallFont
            opacity: 0.8
        }
    }

    QQC2.Label {
        text: i18n("Button guide")
        font.bold: true
    }
    // one line; a narrow window wraps it
    Flow {
        Layout.fillWidth: true
        // (its own width must not widen the page)
        Layout.preferredWidth: 1
        spacing: Kirigami.Units.largeSpacing

        Entry {
            text: i18n("Reorder")
            Kirigami.Icon {
                anchors.fill: parent
                source: "handle-sort"
            }
        }
        Entry {
            visible: guide.toggleText.length > 0
            text: guide.toggleText
            pictureWidth: toggle.width * toggle.scale
            PlasmaComponents3.Switch {
                id: toggle
                anchors.centerIn: parent
                scale: implicitHeight > 0 ? Math.min(1, guide.pictureSize / implicitHeight) : 1
                checked: true
                focusPolicy: Qt.NoFocus
                Accessible.ignored: true
                // a picture: it takes no clicks
                MouseArea {
                    anchors.fill: parent
                }
            }
        }
        Entry {
            visible: guide.iconControls
            text: i18n("Show / hide icon")
            QQC2.CheckBox {
                anchors.centerIn: parent
                padding: 0
                scale: implicitHeight > 0 ? Math.min(1, guide.pictureSize / implicitHeight) : 1
                checked: true
                focusPolicy: Qt.NoFocus
                Accessible.ignored: true
                MouseArea {
                    anchors.fill: parent
                }
            }
        }
        Entry {
            visible: guide.iconControls
            text: i18n("Own icon")
            Kirigami.Icon {
                anchors.fill: parent
                source: "color-picker"
            }
        }
        Entry {
            visible: guide.optionsEntry
            text: i18n("What it shows")
            Kirigami.Icon {
                anchors.fill: parent
                source: "configure"
            }
        }
        Repeater {
            model: guide.actions
            delegate: Entry {
                id: action
                required property var modelData
                text: action.modelData.text
                Kirigami.Icon {
                    anchors.fill: parent
                    source: action.modelData.icon
                }
            }
        }
    }
    Kirigami.Separator {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
    }
}
