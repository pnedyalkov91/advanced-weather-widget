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
 * InfoToolTipContent.qml - mainItem of a PlasmaCore.ToolTipArea with long text:
 * fixed width, limited height with scrolling, selectable text, clickable links.
 *
 * The ToolTipArea must set `interactive: true`, otherwise the tooltip closes as
 * soon as the pointer leaves the area.
 *
 * The tooltip window is sized from implicitWidth / implicitHeight only (a `width`
 * on the mainItem is ignored), so both are set here. It also never takes keyboard
 * focus: Ctrl+C cannot work, hence the Copy button.
 */
import QtQuick
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

Item {
    id: tip

    /** Bold first line (plain text). */
    property string title: ""
    /** Rich text. */
    property string text: ""
    property font textFont: Kirigami.Theme.defaultFont
    property int preferredWidth: 600
    /** Taller content scrolls. Also limited to 60% of the screen height. */
    property int maximumHeight: Kirigami.Units.gridUnit * 22
    /** Shows a button that copies the selection, or everything if nothing is selected. */
    property bool copyable: false

    readonly property string _html: {
        var t = title.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
        if (!t)
            return text;
        return "<b>" + t + "</b>" + (text ? "<br>" + text : "");
    }
    // room for the scrollbar, always reserved so that the text width (and with it
    // the height) does not depend on whether the scrollbar is shown
    readonly property int _gutter: Kirigami.Units.gridUnit
    readonly property int _footerHeight: copyable ? copyButton.implicitHeight + Kirigami.Units.smallSpacing : 0
    readonly property int _heightLimit: Screen.height > 0 ? Math.min(maximumHeight, Math.round(Screen.height * 0.6)) : maximumHeight
    readonly property bool _onScreen: Window.visibility !== Window.Hidden
    property bool _copied: false

    implicitWidth: preferredWidth
    implicitHeight: Math.min(Math.ceil(body.implicitHeight) + _footerHeight, _heightLimit)

    // every time it opens, and on another alert, start at the top with nothing selected
    function _reset() {
        body.deselect();
        scroll.contentItem.contentY = 0;
        tip._copied = false;
    }
    on_OnScreenChanged: if (!_onScreen)
        _reset()
    on_HtmlChanged: _reset()

    function _copy() {
        var hadSelection = body.selectedText.length > 0;
        if (!hadSelection)
            body.selectAll();
        body.copy();
        if (!hadSelection)
            body.deselect();
        tip._copied = true;
        copiedTimer.restart();
    }
    Timer {
        id: copiedTimer
        interval: 1500
        onTriggered: tip._copied = false
    }

    PlasmaComponents3.ScrollView {
        id: scroll
        anchors.fill: parent
        anchors.bottomMargin: tip._footerHeight
        clip: true
        contentWidth: body.width
        // never needed, and the invisible bar would take the clicks of the last line
        QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff
        contentHeight: body.implicitHeight

        TextEdit {
            id: body
            width: tip.preferredWidth - tip._gutter
            text: tip._html
            textFormat: TextEdit.RichText
            wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
            font: tip.textFont
            color: Kirigami.Theme.textColor
            selectionColor: Kirigami.Theme.highlightColor
            selectedTextColor: Kirigami.Theme.highlightedTextColor
            readOnly: true
            selectByMouse: true
            persistentSelection: true
            // the text comes from a remote provider: open web addresses only
            onLinkActivated: function (link) {
                if (/^https?:\/\//i.test(link))
                    Qt.openUrlExternally(link);
            }
            HoverHandler {
                cursorShape: body.hoveredLink ? Qt.PointingHandCursor : Qt.IBeamCursor
            }
        }
    }

    PlasmaComponents3.ToolButton {
        id: copyButton
        visible: tip.copyable
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        focusPolicy: Qt.NoFocus
        icon.name: tip._copied ? "dialog-ok" : "edit-copy"
        text: tip._copied ? i18n("Copied") : (body.selectedText.length > 0 ? i18n("Copy selection") : i18n("Copy all"))
        onClicked: tip._copy()
    }
}
