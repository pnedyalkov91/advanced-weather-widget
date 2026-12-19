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
 * ConfirmDialog.qml - the question before something is changed or removed
 *
 * Same design as the "Apply icon theme" dialog of the Appearance settings: a big icon,
 * a sentence that says what is about to happen, a list of what it does (a mark in front,
 * a short note behind), a hint, and the buttons in the middle.
 *
 *   ask({title, icon, text, rows, hint, okText, okIcon, action})
 *
 *   title    the title of the dialog window
 *   icon     the icon name shown above the text
 *   text     the question (rich text: <b> is fine)
 *   rows     [{kind: "ok" | "off" | "warn", label, note}] ("off": left as it is, shown dimmed)
 *   hint     a sentence below the list
 *   okText / okIcon   the button that does it (the other button is Cancel)
 *   action   called after the button is clicked
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Kirigami.Dialog {
    id: dlg

    property var confirmedAction: null
    property string iconName: "dialog-question"
    property string text: ""
    property var rows: []
    property string hint: ""
    property string okText: ""
    property string okIcon: "dialog-ok-apply"

    // The whole question as plain text (also what a screen reader finds)
    readonly property string subtitle: {
        var parts = [text.replace(/<[^>]*>/g, "")];
        for (var i = 0; i < rows.length; ++i)
            parts.push(rows[i].label + (rows[i].note ? " - " + rows[i].note : ""));
        if (hint !== "")
            parts.push(hint);
        return parts.join("\n");
    }

    function ask(o) {
        title = o.title || "";
        iconName = o.icon || "dialog-question";
        text = o.text || "";
        rows = o.rows || [];
        hint = o.hint || "";
        okText = o.okText || i18n("OK");
        okIcon = o.okIcon || "dialog-ok-apply";
        confirmedAction = o.action || null;
        open();
    }

    function _iconFor(kind) {
        return kind === "off" ? "dialog-cancel" : (kind === "warn" ? "dialog-warning" : "dialog-ok-apply");
    }

    standardButtons: Kirigami.Dialog.NoButton
    leftPadding: Kirigami.Units.gridUnit * 2
    rightPadding: Kirigami.Units.gridUnit * 2
    topPadding: Kirigami.Units.gridUnit
    bottomPadding: Kirigami.Units.gridUnit
    // Esc and the close button of the title bar count as Cancel
    onClosed: confirmedAction = null

    contentItem: Item {
        implicitWidth: 540
        implicitHeight: col.implicitHeight

        ColumnLayout {
            id: col
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: Kirigami.Units.largeSpacing

            Kirigami.Icon {
                Layout.alignment: Qt.AlignHCenter
                source: dlg.iconName
                Layout.preferredWidth: Kirigami.Units.iconSizes.huge
                Layout.preferredHeight: Kirigami.Units.iconSizes.huge
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                textFormat: Text.RichText
                text: dlg.text
            }
            ColumnLayout {
                Layout.fillWidth: true
                visible: dlg.rows.length > 0
                spacing: Kirigami.Units.smallSpacing
                Repeater {
                    model: dlg.rows
                    delegate: RowLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        opacity: modelData.kind === "off" ? 0.6 : 1.0
                        Kirigami.Icon {
                            source: dlg._iconFor(modelData.kind)
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                        }
                        QQC2.Label {
                            Layout.fillWidth: true
                            text: modelData.label
                            elide: Text.ElideRight
                        }
                        QQC2.Label {
                            visible: (modelData.note || "") !== ""
                            text: modelData.note || ""
                            opacity: 0.7
                            font: Kirigami.Theme.smallFont
                        }
                    }
                }
            }
            QQC2.Label {
                Layout.fillWidth: true
                visible: dlg.hint !== ""
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                opacity: 0.75
                text: dlg.hint
            }
            Item {
                Layout.preferredHeight: Kirigami.Units.smallSpacing
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: Kirigami.Units.mediumSpacing
                QQC2.Button {
                    text: dlg.okText
                    icon.name: dlg.okIcon
                    onClicked: {
                        var action = dlg.confirmedAction;
                        dlg.confirmedAction = null;
                        dlg.close();
                        if (action)
                            action();
                    }
                }
                QQC2.Button {
                    text: i18n("Cancel")
                    icon.name: "dialog-cancel"
                    onClicked: {
                        dlg.confirmedAction = null;
                        dlg.close();
                    }
                }
            }
            Item {
                Layout.preferredHeight: Kirigami.Units.smallSpacing
            }
        }
    }
}
