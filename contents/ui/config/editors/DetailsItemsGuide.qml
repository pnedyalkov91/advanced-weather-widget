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
 * DetailsItemsGuide - the legend of the buttons on each line of DetailsItemsEditor.qml.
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

    component Entry: RowLayout {
        id: entry
        required property string text
        default property alias picture: holder.data
        spacing: Kirigami.Units.largeSpacing

        Item {
            id: holder
            Layout.preferredWidth: Kirigami.Units.gridUnit * 2.5
            Layout.preferredHeight: Kirigami.Units.iconSizes.medium
        }
        QQC2.Label {
            Layout.fillWidth: true
            text: entry.text
            wrapMode: Text.WordWrap
            font: Kirigami.Theme.smallFont
            opacity: 0.8
        }
    }

    QQC2.Label {
        text: i18n("Button guide")
        font.bold: true
    }
    Entry {
        text: i18n("Drag to reorder the items")
        Kirigami.Icon {
            anchors.centerIn: parent
            width: Kirigami.Units.iconSizes.smallMedium
            height: width
            source: "handle-sort"
        }
    }
    Entry {
        text: i18n("Show or hide the item")
        PlasmaComponents3.Switch {
            anchors.centerIn: parent
            scale: 0.8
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
        text: i18n("Show or hide the icon of the item")
        QQC2.CheckBox {
            anchors.centerIn: parent
            checked: true
            focusPolicy: Qt.NoFocus
            Accessible.ignored: true
            MouseArea {
                anchors.fill: parent
            }
        }
    }
    Entry {
        text: i18n("Choose your own icon")
        Kirigami.Icon {
            anchors.centerIn: parent
            width: Kirigami.Units.iconSizes.smallMedium
            height: width
            source: "color-picker"
        }
    }
    Entry {
        text: i18n("Choose what the item shows")
        Kirigami.Icon {
            anchors.centerIn: parent
            width: Kirigami.Units.iconSizes.smallMedium
            height: width
            source: "configure"
        }
    }
    Kirigami.Separator {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
    }
}
