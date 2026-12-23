/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * SimpleLayoutMenu.qml - the forecast layout button of the Simple widget's header
 *
 * A button showing the pictogram of the layout in use; it opens a menu with the four layouts (List, Cards,
 * Strip, Graphs). The layout is the one of the daily forecast and of the hours of a day alike. The choice
 * is written to the setting simpleForecastLayout, so it is kept after a restart and shows in Settings too.
 */
import QtQuick
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "../forecast"
import "../../store"

PlasmaComponents3.ToolButton {
    id: button

    readonly property string settingKey: "simpleForecastLayout"
    readonly property var layouts: [
        {
            key: "rows",
            label: i18nc("@item forecast layout, one row per day / hour", "List")
        },
        {
            key: "cards",
            label: i18n("Cards")
        },
        {
            key: "strip",
            label: i18n("Strip")
        },
        {
            key: "graphs",
            label: i18n("Graphs")
        }
    ]
    // (a value that is not one of the four, e.g. an old one, counts as the default)
    readonly property string current: {
        var v = Cfg.of(Plasmoid.id)[settingKey];
        for (var i = 0; i < layouts.length; ++i)
            if (layouts[i].key === v)
                return v;
        return "cards";
    }

    flat: true
    width: Math.round(Kirigami.Units.gridUnit * 2.6)
    height: 26
    checkable: false
    down: menu.visible || pressed

    contentItem: Row {
        spacing: 3
        LayoutGlyph {
            anchors.verticalCenter: parent.verticalCenter
            kind: button.current
            color: Kirigami.Theme.textColor
        }
        Kirigami.Icon {
            anchors.verticalCenter: parent.verticalCenter
            width: Kirigami.Units.iconSizes.small * 0.7
            height: width
            source: "arrow-down"
            isMask: true
            color: Kirigami.Theme.textColor
            opacity: 0.7
        }
    }

    PlasmaComponents3.ToolTip.visible: hovered && !menu.visible
    PlasmaComponents3.ToolTip.text: i18n("Forecast layout")
    Accessible.name: PlasmaComponents3.ToolTip.text

    onClicked: menu.open()

    PlasmaComponents3.Menu {
        id: menu
        y: button.height

        PlasmaComponents3.MenuItem {
            enabled: false
            text: i18n("Forecast layout")
        }
        PlasmaComponents3.MenuSeparator {}

        Repeater {
            model: button.layouts
            delegate: PlasmaComponents3.MenuItem {
                id: item
                required property var modelData
                text: modelData.label
                checkable: true
                checked: button.current === modelData.key
                // (the check mark marks the layout in use; choosing it again keeps it)
                onTriggered: {
                    Cfg.of(Plasmoid.id)[button.settingKey] = modelData.key;
                    checked = Qt.binding(function () {
                        return button.current === modelData.key;
                    });
                }
            }
        }
    }
}
