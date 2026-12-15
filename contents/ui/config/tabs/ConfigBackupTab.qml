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
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

/**
 * ConfigBackupTab.qml - Backup, restore and delete of the widget's data
 *
 * The General settings tab for the database (store/): save the settings to a file,
 * read them back, and remove what the widget keeps. Everything here acts at once;
 * it does not wait for Apply.
 */
import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs as QtDialogs
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "../shared"
import "../backup"
import "../../js/core/fileTransfer.js" as Transfer
import "../../store"

ColumnLayout {
    id: backupTab

    Layout.fillWidth: true
    Layout.alignment: Qt.AlignTop
    spacing: Kirigami.Units.smallSpacing

    /** Reference to the root KCM (configGeneral); not used for values, kept like the other tabs */
    required property var configRoot

    readonly property int appletId: Plasmoid.id

    // Cfg.status(): { mode, databaseAvailable, error, settings, state, cache, others, ... }
    property var storage: ({})
    // The other widgets in the database
    property var others: []
    property bool includeApiKeys: false
    // The parsed backup waiting for the user's yes
    property var pendingRestore: null

    readonly property bool inDatabase: storage.mode === "database"

    function refresh() {
        storage = Cfg.status(appletId);
        others = Cfg.otherInstances(appletId);
    }

    function showMessage(type, text) {
        result.type = type;
        result.text = text;
        result.visible = true;
    }

    function failureText(error) {
        switch (error) {
        case "notJson":
            return i18n("The file is not a backup of this widget (it is not valid JSON).");
        case "notBackup":
            return i18n("The file is not a backup of Advanced Weather Widget.");
        case "newer":
            return i18n("The backup was made by a newer version of the widget. Update the widget and try again.");
        case "empty":
            return i18n("The backup holds no settings.");
        case "unreadable":
            return i18n("The file cannot be read.");
        case "notText":
            return i18n("The file is not a text file.");
        default:
            return String(error);
        }
    }

    function formatTime(seconds) {
        return seconds > 0 ? new Date(seconds * 1000).toLocaleDateString(Qt.locale(), Locale.ShortFormat) : i18n("never");
    }

    Component.onCompleted: refresh()

    Connections {
        target: Cfg
        function onRestaged(id) {
            backupTab.refresh();
        }
    }

    FileTransfer {
        id: io
        onWriteFinished: (ok, error) => {
            if (ok)
                backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The backup was saved."));
            else
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The backup could not be saved: %1", backupTab.failureText(error)));
        }
        onReadFinished: (ok, text, error) => {
            if (!ok) {
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The backup could not be read: %1", backupTab.failureText(error)));
                return;
            }
            var parsed = Cfg.parseBackup(text);
            if (!parsed.ok) {
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The backup could not be used: %1", backupTab.failureText(parsed.error)));
                return;
            }
            backupTab.pendingRestore = parsed;
            var info = parsed.info;
            var lines = [i18n("%1 settings will be replaced by the ones in the file.", info.total)];
            if (info.locations > 0)
                lines.push(i18n("Saved locations: %1.", info.locations));
            if (info.exportedAt !== "") {
                var when = new Date(info.exportedAt);
                if (!isNaN(when.getTime()))
                    lines.push(i18n("Saved on %1.", when.toLocaleString(Qt.locale(), Locale.ShortFormat)));
            }
            lines.push(info.includesApiKeys ? i18n("The file contains API keys; they replace the ones now in use.") : i18n("The file has no API keys; the ones now in use stay."));
            lines.push(i18n("Changes in this dialog that are not applied yet are dropped."));
            confirm.ask(i18n("Restore settings from this file?"), lines.join("\n"), function () {
                if (Cfg.restoreSettings(backupTab.appletId, backupTab.pendingRestore))
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were restored."));
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be restored."));
                backupTab.pendingRestore = null;
                backupTab.refresh();
            });
        }
    }

    QtDialogs.FileDialog {
        id: saveDialog
        title: i18n("Save backup")
        fileMode: QtDialogs.FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [i18n("Backup files (*.json)"), i18n("All files (*)")]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        onAccepted: {
            var path = Transfer.pathFromUrl(selectedFile);
            if (path === "") {
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("Only files on this computer can be used."));
                return;
            }
            io.write(path, Cfg.exportSettings(backupTab.appletId, backupTab.includeApiKeys));
        }
    }

    QtDialogs.FileDialog {
        id: openDialog
        title: i18n("Restore backup")
        fileMode: QtDialogs.FileDialog.OpenFile
        nameFilters: [i18n("Backup files (*.json)"), i18n("All files (*)")]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        onAccepted: {
            var path = Transfer.pathFromUrl(selectedFile);
            if (path === "") {
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("Only files on this computer can be used."));
                return;
            }
            io.read(path);
        }
    }

    // One question for all the things that need a yes
    Kirigami.PromptDialog {
        id: confirm
        property var confirmedAction: null
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel
        onAccepted: {
            var action = confirmedAction;
            confirmedAction = null;
            if (action)
                action();
        }
        onRejected: confirmedAction = null
        function ask(heading, text, action) {
            title = heading;
            subtitle = text;
            confirmedAction = action;
            open();
        }
    }

    Kirigami.InlineMessage {
        id: result
        Layout.fillWidth: true
        visible: false
        showCloseButton: true
    }

    // ── Storage ─────────────────────────────────────────────────────────
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: !backupTab.inDatabase
        type: Kirigami.MessageType.Warning
        showCloseButton: false
        text: backupTab.storage.databaseAvailable === false ? i18n("The settings database is not available, so the widget keeps its settings in Plasma's configuration file, as before. Install the QtQuick LocalStorage module of Qt 6 (on Debian and Ubuntu: qml6-module-qtquick-localstorage), then restart Plasma. Backup, restore and reset still work.") : i18n("The settings database could not be used (%1), so the widget keeps its settings in Plasma's configuration file. Backup, restore and reset still work.", backupTab.storage.error || i18n("unknown error"))
    }

    SectionHeader {
        title: i18n("Storage")
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: backupTab.inDatabase ? i18n("The settings of this widget are kept in a database in the Plasma data folder (QML/OfflineStorage), not in plasma-org.kde.plasma.desktop-appletsrc. It holds %1 changed settings, %2 remembered items (popup size, open cards, notifications already sent) and %3 cached items (weather and history, fetched again when needed).", backupTab.storage.settings || 0, backupTab.storage.state || 0, backupTab.storage.cache || 0) : i18n("The settings of this widget are kept in plasma-org.kde.plasma.desktop-appletsrc.")
    }

    // ── Backup ──────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Backup")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: i18n("Save the settings of this widget (location, provider, appearance, saved locations and so on) to a file. Weather data and remembered items are not part of it.")
    }
    WrappingSwitch {
        Layout.fillWidth: true
        text: i18n("Include API keys")
        checked: backupTab.includeApiKeys
        onToggled: backupTab.includeApiKeys = checked
    }
    Label {
        Layout.fillWidth: true
        visible: backupTab.includeApiKeys
        wrapMode: Text.WordWrap
        color: Kirigami.Theme.neutralTextColor
        text: i18n("API keys are saved as plain text. Keep the file private and do not share it.")
    }
    Button {
        icon.name: "document-save"
        text: i18n("Save backup to file…")
        enabled: !io.busy
        onClicked: {
            saveDialog.currentFile = StandardPaths.writableLocation(StandardPaths.DocumentsLocation) + "/" + Cfg.backupFileName();
            saveDialog.open();
        }
    }

    // ── Restore ─────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Restore")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: i18n("Read the settings from a backup file. You are shown what it holds and asked before anything changes.")
    }
    Button {
        icon.name: "document-open"
        text: i18n("Restore from file…")
        enabled: !io.busy
        onClicked: openDialog.open()
    }

    // ── Delete ──────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Reset and delete")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: i18n("These act at once and cannot be undone. Save a backup first if you may want the settings again.")
    }
    RowLayout {
        Layout.fillWidth: true
        Button {
            icon.name: "edit-clear-history"
            text: i18n("Clear cache and remembered items")
            onClicked: confirm.ask(i18n("Clear the cache?"), i18n("Weather and history data kept for faster start, and remembered items such as the popup size, are removed. Your settings stay. The widget fetches the data again."), function () {
                if (Cfg.clearCache(backupTab.appletId))
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The cache was cleared."));
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The cache could not be cleared."));
                backupTab.refresh();
            })
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Button {
            icon.name: "edit-undo"
            text: i18n("Reset all settings to defaults")
            onClicked: confirm.ask(i18n("Reset all settings?"), i18n("Every setting of this widget goes back to its default, including the location, saved locations and API keys."), function () {
                if (Cfg.resetSettings(backupTab.appletId))
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were reset."));
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be reset."));
                backupTab.refresh();
            })
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Button {
            icon.name: "edit-delete"
            text: i18n("Delete all data of this widget")
            onClicked: confirm.ask(i18n("Delete all data of this widget?"), i18n("The settings, remembered items and cache of this widget are removed from the database. The widget starts again with the defaults."), function () {
                if (Cfg.deleteAll(backupTab.appletId))
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The data of this widget was deleted."));
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The data could not be deleted."));
                backupTab.refresh();
            })
        }
    }

    // ── Other widgets ───────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Other widgets")
        Layout.topMargin: Kirigami.Units.largeSpacing
        visible: backupTab.others.length > 0
    }
    Label {
        Layout.fillWidth: true
        visible: backupTab.others.length > 0
        wrapMode: Text.WordWrap
        text: i18n("The database also holds the data of other copies of this widget. Data left by a widget you removed can be deleted here.")
    }
    Repeater {
        model: backupTab.others
        delegate: RowLayout {
            id: row
            required property var modelData
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: i18n("%1 — last used %2, %3 items", row.modelData.label || i18n("Unnamed widget"), backupTab.formatTime(row.modelData.lastSeen), row.modelData.rows)
            }
            Button {
                icon.name: "edit-delete"
                text: i18n("Delete")
                onClicked: confirm.ask(i18n("Delete the data of this widget?"), i18n("The data of “%1” is removed from the database.", row.modelData.label || i18n("Unnamed widget")), function () {
                    Cfg.deleteInstance(backupTab.appletId, row.modelData.uid);
                    backupTab.refresh();
                })
            }
        }
    }
    Button {
        visible: backupTab.others.length > 0
        icon.name: "edit-clear-all"
        text: i18n("Delete data of widgets not used for 90 days")
        onClicked: confirm.ask(i18n("Delete old data?"), i18n("The data of the other widgets that were not started for 90 days is removed from the database."), function () {
            var n = Cfg.pruneStale(backupTab.appletId, 90);
            backupTab.showMessage(Kirigami.MessageType.Information, n > 0 ? i18n("The data of %1 widgets was deleted.", n) : i18n("There was no old data."));
            backupTab.refresh();
        })
    }
}
