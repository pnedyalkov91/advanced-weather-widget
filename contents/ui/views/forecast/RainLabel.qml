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
 * RainLabel.qml - the rain of a day: [umbrella] 90% · [drop] 50.0 mm
 *
 * The chance of rain with an umbrella and, when rain is expected to fall, the amount with its own icon,
 * a dot between the two. The provider may give only one of them. `stacked` puts the amount under
 * the chance (the narrow columns of the strip). The label is as wide as its content (nothing is
 * truncated); widthFor() tells the width a day needs, so a layout can make all its cards equally wide.
 *
 *   fview    the ForecastView
 *   prob     chance of rain in percent (anything else: none given)
 *   mm       amount of rain in mm (anything else or 0: none)
 */
import QtQuick
import QtQuick.Layouts
import "../../components"
import "../../js/core/iconResolver.js" as IconResolver

Item {
    id: rain
    required property var fview
    property var prob: null
    property var mm: null
    property int iconSize: 14
    property int fontPx: 9
    property color textColor: Qt.rgba(fview.themeTextColor.r, fview.themeTextColor.g, fview.themeTextColor.b, 0.72)
    property real iconOpacity: 0.8
    /** the amount under the chance */
    property bool stacked: false
    /** false: the amount is left out (the precipitation sum is shown as a detail of its own) */
    property bool showAmount: true

    readonly property font labelFont: fview.weatherRoot ? fview.weatherRoot.wf(fontPx, false) : Qt.font({})
    readonly property string chanceText: fview._isNum(prob) ? Math.round(prob) + "%" : ""
    readonly property string amountText: (showAmount && fview._isNum(mm) && mm > 0 && fview.weatherRoot) ? fview.weatherRoot.precipSumText(mm) : ""
    readonly property real gap: 3

    implicitWidth: stacked ? Math.max(chanceRow.implicitWidth, amountRow.implicitWidth) : flow.implicitWidth
    implicitHeight: stacked ? col.implicitHeight : flow.implicitHeight

    FontMetrics {
        id: fm
        font: rain.labelFont
    }

    /** The width the rain of a day needs in this label's font and layout */
    function widthFor(p, m) {
        var c = fview._isNum(p) ? Math.round(p) + "%" : "";
        var a = (showAmount && fview._isNum(m) && m > 0 && fview.weatherRoot) ? fview.weatherRoot.precipSumText(m) : "";
        var cw = iconSize + gap + fm.advanceWidth(c !== "" ? c : "--");
        var aw = a !== "" ? iconSize + gap + fm.advanceWidth(a) : 0;
        if (stacked)
            return Math.max(cw, aw);
        return a !== "" && c !== "" ? cw + 8 + fm.advanceWidth("·") + aw : (a !== "" ? aw : cw);
    }

    component Part: RowLayout {
        id: part
        property string iconName: "umbrella"
        property string label: ""
        spacing: rain.gap
        WeatherIcon {
            Layout.alignment: Qt.AlignVCenter
            iconInfo: IconResolver.resolve(part.iconName, rain.iconSize, rain.fview.iconsBaseDir, rain.fview.itemsIconTheme)
            iconSize: rain.iconSize
            iconColor: rain.fview.themeTextColor
            opacity: rain.iconOpacity
        }
        Text {
            Layout.alignment: Qt.AlignVCenter
            text: part.label
            color: rain.textColor
            font: rain.labelFont
        }
    }

    // side by side: [umbrella] 90% · [drop] 50.0 mm
    RowLayout {
        id: flow
        visible: !rain.stacked
        anchors.centerIn: parent
        spacing: 4
        Part {
            iconName: "umbrella"
            label: rain.chanceText !== "" || rain.amountText === "" ? (rain.chanceText !== "" ? rain.chanceText : "--") : ""
            visible: rain.chanceText !== "" || rain.amountText === ""
        }
        Text {
            visible: rain.chanceText !== "" && rain.amountText !== ""
            text: "·"
            color: rain.textColor
            font: rain.labelFont
        }
        Part {
            iconName: "precipsum"
            label: rain.amountText
            visible: rain.amountText !== ""
        }
    }

    // one under the other
    ColumnLayout {
        id: col
        visible: rain.stacked
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: 1
        Part {
            id: chanceRow
            Layout.alignment: Qt.AlignHCenter
            iconName: "umbrella"
            label: rain.chanceText !== "" ? rain.chanceText : "--"
        }
        Part {
            id: amountRow
            Layout.alignment: Qt.AlignHCenter
            iconName: "precipsum"
            label: rain.amountText
            visible: rain.amountText !== ""
        }
    }
}
