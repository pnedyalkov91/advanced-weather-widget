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
import org.kde.plasma.plasma5support as P5Support
import "../shared"
import "../backup"
import "../../js/core/fileTransfer.js" as Transfer
import "../../store"
import "../../store/settingsGroups.js" as Groups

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
    property bool includeApiKeys: false
    // The groups of settings to save: {group id: count of settings that differ from the default}
    property var summary: ({})
    // The two lists of groups (what to save, what to restore)
    property alias backupList: backupTree
    property alias restoreList: restoreTree
    // The parsed backup waiting for the user's yes
    property var pendingRestore: null

    readonly property bool inDatabase: storage.mode === "database"

    // The database file, found by asking the shell (see locateDatabase)
    property string dbFileName: ""
    property string dbPath: ""
    property string dbFolder: ""
    property real dbSize: 0
    property bool dbLocated: false

    function refresh() {
        storage = Cfg.status(appletId);
        summary = Cfg.backupSummary(appletId, includeApiKeys);
        locateDatabase();
    }

    // QtQuick.LocalStorage names the file after the MD5 of the database name, in the
    // Databases folder of the application's QML/OfflineStorage. QML cannot ask for the
    // path, so the shell looks for that file in the user's data folder.
    function locateDatabase() {
        if (!inDatabase)
            return;
        var script = "n=" + Transfer.shellQuote(Cfg.databaseName()) + "; h=$(printf %s \"$n\" | md5sum | cut -d' ' -f1); " + "f=$(find \"${XDG_DATA_HOME:-$HOME/.local/share}\" -maxdepth 7 -type f -name \"$h.sqlite\" 2>/dev/null | head -n 1); " + "printf '%s\\n%s\\n%s\\n' \"$h.sqlite\" \"$f\" \"$(stat -c %s \"$f\" 2>/dev/null)\"";
        locator.connectSource(script);
    }

    function placeName(place) {
        switch (place) {
        case "desktop":
            return i18n("Desktop");
        case "panel-horizontal":
            return i18n("Horizontal panel");
        case "panel-vertical":
            return i18n("Vertical panel");
        case "tray":
            return i18n("System tray");
        default:
            return i18n("Unknown place");
        }
    }

    // "Horizontal panel · Sofia"
    function widgetName(place, label) {
        return placeName(place) + (label ? " \u00B7 " + label : "");
    }

    function formatSize(bytes) {
        if (bytes >= 1048576)
            return i18n("%1 MB", (bytes / 1048576).toFixed(1));
        return i18n("%1 KB", Math.max(1, Math.round(bytes / 1024)));
    }

    function migrationText() {
        var m = storage.migration || ({});
        if (m.state === "moved") {
            var t = i18n("Moved from the Plasma configuration (version 1.9.2 or older) to the database on %1: %2 settings.", formatTime(m.at), m.count);
            if (m.kept > 0)
                t += "\n" + i18n("This widget uses the settings that all widgets share, so %1 of its own settings from before were not used; they are kept in its record.", m.kept);
            return t;
        }
        if (m.state === "failed") {
            if (!inDatabase)
                return i18n("Not moved: %1. The settings stay in the Plasma configuration, as in 1.9.2.", m.error || storage.error || i18n("the database cannot be used"));
            return i18n("Not finished: %1 settings are still in the Plasma configuration (listed below). Restart Plasma to try again.", storage.legacy.keys.length);
        }
        return i18n("Nothing to move: the widget is new, or its settings were moved earlier.");
    }

    // The message is shown next to the section whose button was pressed, so it is in
    // view (the page is long). Only one is shown at a time.
    function showMessage(type, text, where) {
        var all = [msgStorage, msgStatus, msgBackup, msgRestore, msgReset];
        var target = where === "storage" ? msgStorage : where === "status" ? msgStatus : where === "backup" ? msgBackup : where === "restore" ? msgRestore : msgReset;
        for (var i = 0; i < all.length; ++i) {
            if (all[i] !== target)
                all[i].visible = false;
        }
        target.type = type;
        target.text = text;
        target.visible = true;
    }

    component SectionMessage: Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: false
        showCloseButton: true
    }

    // The file's text: the settings of the groups that are ticked
    function backupText() {
        return Cfg.exportSettings(appletId, includeApiKeys, backupTree.tickedIds);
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

    // Runs the shell script above and takes the three lines it prints
    P5Support.DataSource {
        id: locator
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            var lines = String(data["stdout"] || "").split("\n");
            backupTab.dbFileName = lines[0] || "";
            backupTab.dbPath = lines[1] || "";
            backupTab.dbSize = parseInt(lines[2]) || 0;
            var i = backupTab.dbPath.lastIndexOf("/");
            backupTab.dbFolder = i > 0 ? backupTab.dbPath.substring(0, i) : "";
            backupTab.dbLocated = true;
        }
    }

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
                backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The backup was saved."), "backup");
            else
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The backup could not be saved: %1", backupTab.failureText(error)), "backup");
        }
        onReadFinished: (ok, text, error) => {
            if (!ok) {
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The backup could not be read: %1", backupTab.failureText(error)), "restore");
                return;
            }
            var parsed = Cfg.parseBackup(text);
            if (!parsed.ok) {
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The backup could not be used: %1", backupTab.failureText(parsed.error)), "restore");
                return;
            }
            backupTab.pendingRestore = parsed;
            var available = {};
            for (var i = 0; i < parsed.info.groups.length; ++i)
                available[parsed.info.groups[i]] = true;
            restoreTree.available = available;
            restoreTree.counts = parsed.info.counts;
            restoreTree.selected = Groups.allSelected(available);
            restoreTree.expanded = ({});
        }
    }

    // The question before a restore: what is replaced, from the groups that are ticked
    function askRestore() {
        var parsed = pendingRestore;
        if (!parsed)
            return;
        var info = parsed.info;
        var ids = restoreTree.tickedIds;
        var n = 0;
        var hasPlace = false;
        var hasSaved = false;
        for (var i = 0; i < ids.length; ++i) {
            n += info.counts[ids[i]] || 0;
            hasPlace = hasPlace || ids[i] === "location.place";
            hasSaved = hasSaved || ids[i] === "location.saved";
        }
        var lines = [i18n("Groups of settings to restore from the file: %1. Settings in them that differ from the default: %2. The settings in the other groups stay as they are.", ids.length, n)];
        if (hasPlace)
            lines.push(i18n("The location of this widget is replaced; other widgets keep theirs."));
        if (hasSaved && info.locations > 0)
            lines.push(i18n("Saved locations: %1.", info.locations));
        if (info.exportedAt !== "") {
            var when = new Date(info.exportedAt);
            if (!isNaN(when.getTime()))
                lines.push(i18n("Saved on %1.", when.toLocaleString(Qt.locale(), Locale.ShortFormat)));
        }
        var keysInGroup = ids.indexOf("general.provider") >= 0;
        if (keysInGroup)
            lines.push(info.includesApiKeys ? i18n("The file contains API keys; they replace the ones now in use.") : i18n("The file has no API keys; the ones now in use stay."));
        lines.push(i18n("Changes in this dialog that are not applied yet are dropped."));
        confirm.ask(i18n("Restore the chosen settings?"), lines.join("\n"), function () {
            if (Cfg.restoreSettings(backupTab.appletId, backupTab.pendingRestore, restoreTree.tickedIds))
                backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were restored."), "restore");
            else
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be restored."), "restore");
            backupTab.pendingRestore = null;
            backupTab.refresh();
        });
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
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("Only files on this computer can be used."), "backup");
                return;
            }
            io.write(path, backupTab.backupText());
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
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("Only files on this computer can be used."), "restore");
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
        text: backupTab.inDatabase ? i18n("This widget (%1) keeps its settings in a database, not in plasma-org.kde.plasma.desktop-appletsrc.", backupTab.widgetName(backupTab.storage.place, Cfg.of(backupTab.appletId).locationName)) : i18n("This widget (%1) keeps its settings in plasma-org.kde.plasma.desktop-appletsrc.", backupTab.widgetName(backupTab.storage.place, Cfg.of(backupTab.appletId).locationName))
    }
    RowLayout {
        Layout.fillWidth: true
        visible: backupTab.inDatabase
        Label {
            text: i18n("Database file:")
        }
        TextField {
            Layout.fillWidth: true
            readOnly: true
            selectByMouse: true
            text: backupTab.dbLocated ? (backupTab.dbPath !== "" ? backupTab.dbPath : i18n("%1 (not found; it is in the QML/OfflineStorage/Databases folder of the Plasma data folder)", backupTab.dbFileName)) : ""
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: backupTab.inDatabase
        Button {
            icon.name: "folder-open"
            text: i18n("Open the folder")
            enabled: backupTab.dbFolder !== ""
            onClicked: Qt.openUrlExternally("file://" + encodeURI(backupTab.dbFolder))
        }
        Label {
            visible: backupTab.dbSize > 0
            color: Kirigami.Theme.disabledTextColor
            text: backupTab.formatSize(backupTab.dbSize)
        }
    }
    WrappingSwitch {
        Layout.fillWidth: true
        visible: backupTab.inDatabase
        text: i18n("Use the same settings in all widgets")
        checked: backupTab.storage.shared === true
        onToggled: {
            if (Cfg.setSharing(backupTab.appletId, checked))
                backupTab.showMessage(Kirigami.MessageType.Positive, checked ? i18n("All widgets use the same settings now.") : i18n("Each widget has its own settings now."), "storage");
            else
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The setting could not be changed."), "storage");
            backupTab.refresh();
        }
    }
    Label {
        Layout.fillWidth: true
        visible: backupTab.inDatabase
        wrapMode: Text.WordWrap
        color: Kirigami.Theme.disabledTextColor
        text: backupTab.storage.shared === true ? i18n("The provider, API keys, appearance, notification settings and the list of saved places are the same in every widget. The place each widget shows is its own, so a panel and the desktop can show different places; a new widget starts with the place of another one. The popup size, open cards, notifications already sent and the weather data are also kept for each widget.") : i18n("Each widget has its own settings. A widget that has none yet starts as a copy of the shared ones.")
    }

    SectionMessage {
        id: msgStorage
    }

    // ── Status ──────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Where the data is")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: backupTab.migrationText()
    }
    Button {
        visible: backupTab.inDatabase && backupTab.storage.shared === true && (backupTab.storage.ownSettings || 0) > 0
        icon.name: "edit-copy"
        text: i18n("Use this widget's own settings for all widgets")
        onClicked: confirm.ask(i18n("Replace the shared settings?"), i18n("The settings that all widgets use are replaced by the %1 settings this widget had before.", backupTab.storage.ownSettings), function () {
            if (Cfg.adoptInstance(backupTab.appletId, backupTab.storage.uid))
                backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were replaced."), "status");
            else
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be replaced."), "status");
            backupTab.refresh();
        })
    }
    SectionMessage {
        id: msgStatus
    }
    GridLayout {
        Layout.fillWidth: true
        columns: 3
        columnSpacing: Kirigami.Units.largeSpacing
        rowSpacing: Kirigami.Units.smallSpacing

        Label {
            font.bold: true
            text: ""
        }
        Label {
            Layout.alignment: Qt.AlignRight
            font.bold: true
            text: i18n("Database")
        }
        Label {
            Layout.alignment: Qt.AlignRight
            font.bold: true
            text: i18n("appletsrc")
        }

        Label {
            Layout.fillWidth: true
            text: i18n("Settings that differ from the default")
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.inDatabase ? backupTab.storage.settings : 0
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.storage.legacy ? backupTab.storage.legacy.settings : 0
        }

        Label {
            Layout.fillWidth: true
            leftPadding: Kirigami.Units.largeSpacing
            color: Kirigami.Theme.disabledTextColor
            text: i18n("of them API keys")
        }
        Label {
            Layout.alignment: Qt.AlignRight
            color: Kirigami.Theme.disabledTextColor
            text: backupTab.inDatabase ? backupTab.storage.secrets : 0
        }
        Label {
            Layout.alignment: Qt.AlignRight
            color: Kirigami.Theme.disabledTextColor
            text: backupTab.storage.legacy ? backupTab.storage.legacy.secrets : 0
        }

        Label {
            Layout.fillWidth: true
            text: i18n("Remembered items (popup size, open cards, …)")
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.inDatabase ? backupTab.storage.state : 0
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.storage.legacy ? backupTab.storage.legacy.state : 0
        }

        Label {
            Layout.fillWidth: true
            text: i18n("Cache (weather, history)")
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.inDatabase ? backupTab.storage.cache : 0
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.storage.legacy ? backupTab.storage.legacy.cache : 0
        }

        Label {
            Layout.fillWidth: true
            text: i18n("Widget id, storage mode, change counter")
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: "–"
        }
        Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.inDatabase ? "3" : "0"
        }
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: Kirigami.Theme.disabledTextColor
        text: backupTab.inDatabase ? i18n("After the move the appletsrc column should be 0 except for the three entries the widget needs to find its data (instanceUid, storageMode, settingsRevision).") : i18n("The database is not used, so the settings are all in appletsrc.")
    }
    Label {
        Layout.fillWidth: true
        visible: backupTab.inDatabase && backupTab.storage.legacy && backupTab.storage.legacy.keys.length > 0
        wrapMode: Text.WrapAnywhere
        color: Kirigami.Theme.neutralTextColor
        text: backupTab.storage.legacy ? i18n("Still in appletsrc: %1", backupTab.storage.legacy.keys.join(", ")) : ""
    }
    Button {
        icon.name: "view-refresh"
        text: i18n("Check again")
        onClicked: backupTab.refresh()
    }

    // ── Backup ──────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Backup")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: i18n("Save the settings of this widget to a file. Tick what to save: whole groups such as General, Appearance or Notifications, or only some of their parts (open a group with its arrow). Weather data and remembered items are not part of it.")
    }
    GroupTree {
        id: backupTree
        counts: backupTab.summary
        Component.onCompleted: selected = Groups.allSelected(null)
    }
    WrappingSwitch {
        Layout.fillWidth: true
        text: i18n("Include API keys")
        checked: backupTab.includeApiKeys
        onToggled: {
            backupTab.includeApiKeys = checked;
            backupTab.summary = Cfg.backupSummary(backupTab.appletId, checked);
        }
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
        enabled: !io.busy && backupTree.tickedCount > 0
        onClicked: {
            saveDialog.currentFile = StandardPaths.writableLocation(StandardPaths.DocumentsLocation) + "/" + Cfg.backupFileName();
            saveDialog.open();
        }
    }
    SectionMessage {
        id: msgBackup
    }

    // ── Restore ─────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Restore")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: i18n("Read the settings from a backup file. You choose which groups to restore, and are asked before anything changes. What you do not tick stays as it is.")
    }
    Button {
        icon.name: "document-open"
        text: i18n("Restore from file…")
        enabled: !io.busy
        onClicked: openDialog.open()
    }
    ColumnLayout {
        id: restoreChoice
        Layout.fillWidth: true
        visible: backupTab.pendingRestore !== null
        spacing: Kirigami.Units.smallSpacing

        Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: backupTab.pendingRestore ? i18n("The file holds %1 settings (%2 differ from the default). Tick what to restore:", backupTab.pendingRestore.info.total, backupTab.pendingRestore.info.changed) : ""
        }
        GroupTree {
            id: restoreTree
        }
        RowLayout {
            Layout.fillWidth: true
            Button {
                icon.name: "document-revert"
                text: i18n("Restore the ticked groups…")
                enabled: restoreTree.tickedCount > 0
                onClicked: backupTab.askRestore()
            }
            Button {
                icon.name: "dialog-cancel"
                text: i18n("Cancel")
                onClicked: backupTab.pendingRestore = null
            }
        }
    }
    SectionMessage {
        id: msgRestore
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
            onClicked: confirm.ask(i18n("Clear the cache?"), i18n("Weather and history data kept for faster start, and remembered items such as the popup size and the notifications already sent, are removed. Your settings stay. The widget fetches the data again, and a notification that was already shown may be shown once more."), function () {
                if (Cfg.clearCache(backupTab.appletId))
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The cache was cleared."), "reset");
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The cache could not be cleared."), "reset");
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
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were reset."), "reset");
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be reset."), "reset");
                backupTab.refresh();
            })
        }
    }
    RowLayout {
        Layout.fillWidth: true
        Button {
            icon.name: "edit-delete"
            text: i18n("Delete all data of this widget")
            onClicked: confirm.ask(i18n("Delete all data of this widget?"), backupTab.storage.shared === true ? i18n("The settings that all widgets share, and the place, remembered items and cache of this widget, are removed from the database. Every widget starts again with the shared defaults.") : i18n("The settings, place, remembered items and cache of this widget are removed from the database. The widget starts again with the defaults."), function () {
                if (Cfg.deleteAll(backupTab.appletId))
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The data of this widget was deleted."), "reset");
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The data could not be deleted."), "reset");
                backupTab.refresh();
            })
        }
    }

    SectionMessage {
        id: msgReset
    }
}
