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
import QtQuick.Controls as QQC2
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
    // The storage asked for and not yet there ("" when nothing is asked)
    property string awaitedStorage: ""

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

    function formatSize(bytes) {
        if (bytes >= 1048576)
            return i18n("%1 MB", (bytes / 1048576).toFixed(1));
        return i18n("%1 KB", Math.max(1, Math.round(bytes / 1024)));
    }

    // The question before the settings are moved. target: "database" or "config"
    function askStorage(target) {
        var toConfig = target === "config";
        var rows = [{kind: "ok", label: i18n("Settings, location and saved locations"), note: toConfig ? i18n("copied to the configuration file") : i18n("moved to the database")}];
        if (toConfig) {
            rows.push({kind: "warn", label: i18n("API keys"), note: i18n("written to appletsrc as plain text")});
            rows.push({kind: "off", label: i18n("Other widgets"), note: i18n("not changed")});
        } else if (storage.databaseShared === true) {
            rows.push({kind: "warn", label: i18n("Settings that all widgets share"), note: i18n("replaced by the ones of this widget")});
        }
        rows.push({kind: "warn", label: i18n("Changes here that are not applied yet"), note: i18n("dropped")});
        confirm.ask({
            title: i18n("Change storage"),
            icon: "document-save",
            text: toConfig ? i18n("Keep the settings of this widget in the <b>Plasma configuration file</b>?") : i18n("Keep the settings of this widget in the <b>database</b>?"),
            rows: rows,
            hint: i18n("You can change this again at any time."),
            okText: i18n("Change storage"),
            okIcon: "dialog-ok-apply",
            action: function () {
                backupTab.requestStorage(target);
            }
        });
    }

    // Only ask: the widget moves the data and then changes storageMode
    function requestStorage(target) {
        Cfg.flush(appletId);
        awaitedStorage = target;
        switchWait.restart();
        Plasmoid.configuration.storagePreference = target;
    }

    function applyStorageSwitch() {
        Cfg.followStorage(appletId);
        if (awaitedStorage !== "" && Plasmoid.configuration.storageMode === awaitedStorage) {
            showMessage(Kirigami.MessageType.Positive, awaitedStorage === "database" ? i18n("The settings are now kept in the database.") : i18n("The settings are now kept in the Plasma configuration."), "storage");
            awaitedStorage = "";
            switchWait.stop();
        }
        refresh();
    }

    // How the migration message looks: done, not finished, or nothing to do
    function migrationType() {
        var m = storage.migration || ({});
        if (m.state === "moved")
            return Kirigami.MessageType.Positive;
        if (m.state === "failed")
            return Kirigami.MessageType.Warning;
        return Kirigami.MessageType.Information;
    }

    function migrationText() {
        if (storage.chosen === true)
            return i18n("The settings are in the Plasma configuration, as you chose.");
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

    // An explanation: an inline message the user can close
    component InfoMessage: Kirigami.InlineMessage {
        Layout.fillWidth: true
        showCloseButton: true
        type: Kirigami.MessageType.Information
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
        target: Plasmoid.configuration
        function onStorageModeChanged() {
            Qt.callLater(backupTab.applyStorageSwitch);
        }
    }

    // No answer from the widget (it could not move the data)
    Timer {
        id: switchWait
        interval: 4000
        onTriggered: {
            backupTab.awaitedStorage = "";
            backupTab.showMessage(Kirigami.MessageType.Error, i18n("The storage could not be changed. The settings stay where they are."), "storage");
            backupTab.refresh();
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
        var rows = [];
        if (hasPlace)
            rows.push({kind: "ok", label: i18n("Location of this widget"), note: i18n("replaced - other widgets keep theirs")});
        if (hasSaved && info.locations > 0)
            rows.push({kind: "ok", label: i18n("Saved locations"), note: String(info.locations)});
        if (ids.indexOf("general.provider") >= 0)
            rows.push(info.includesApiKeys ? {kind: "ok", label: i18n("API keys"), note: i18n("replaced by the ones in the file")} : {kind: "off", label: i18n("API keys"), note: i18n("not in the file - left unchanged")});
        rows.push({kind: "warn", label: i18n("Changes here that are not applied yet"), note: i18n("dropped")});
        var hint = i18n("The settings in the other groups stay as they are.");
        if (info.exportedAt !== "") {
            var when = new Date(info.exportedAt);
            if (!isNaN(when.getTime()))
                hint = i18n("Saved on %1.", when.toLocaleString(Qt.locale(), Locale.ShortFormat)) + " " + hint;
        }
        confirm.ask({
            title: i18n("Restore settings"),
            icon: "document-revert",
            text: i18n("Restore <b>%1</b> groups of settings from the file? <b>%2</b> of their settings differ from the default.", ids.length, n),
            rows: rows,
            hint: hint,
            okText: i18n("Restore"),
            okIcon: "document-revert",
            action: function () {
                if (Cfg.restoreSettings(backupTab.appletId, backupTab.pendingRestore, restoreTree.tickedIds))
                    backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were restored."), "restore");
                else
                    backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be restored."), "restore");
                backupTab.pendingRestore = null;
                backupTab.refresh();
            }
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

    // One question for all the things that need a yes (design of the Apply icon theme dialog)
    ConfirmDialog {
        id: confirm
    }

    // ── Storage ─────────────────────────────────────────────────────────
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: !backupTab.inDatabase && backupTab.storage.chosen !== true
        type: Kirigami.MessageType.Warning
        showCloseButton: false
        text: backupTab.storage.databaseAvailable === false ? i18n("The settings database is not available, so the widget keeps its settings in Plasma's configuration file, as before. Install the QtQuick LocalStorage module of Qt 6 (on Debian and Ubuntu: qml6-module-qtquick-localstorage), then restart Plasma. Backup, restore and reset still work.") : i18n("The settings database could not be used (%1), so the widget keeps its settings in Plasma's configuration file. Backup, restore and reset still work.", backupTab.storage.error || i18n("unknown error"))
    }

    SectionHeader {
        title: i18n("Storage")
    }
    RowLayout {
        Layout.fillWidth: true
        QQC2.Label {
            text: i18n("Keep settings in:")
        }
        QQC2.ComboBox {
            id: storageChoice
            readonly property int current: backupTab.inDatabase ? 0 : 1
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.maximumWidth: Kirigami.Units.gridUnit * 18
            // Without the database module there is nothing to choose
            enabled: backupTab.storage.databaseAvailable === true && backupTab.awaitedStorage === ""
            model: [i18n("SQLite database (recommended)"), i18n("Plasma configuration file")]
            currentIndex: current
            onActivated: index => {
                // Show what is in use until the change is made
                currentIndex = Qt.binding(() => storageChoice.current);
                if (index !== current)
                    backupTab.askStorage(index === 0 ? "database" : "config");
            }
        }
    }
    InfoMessage {
        text: i18n("SQLite database: the widget keeps its settings in its own database file, widgets can share them, and Plasma's configuration file stays small.\nPlasma configuration file: the settings are kept in plasma-org.kde.plasma.desktop-appletsrc, as in version 1.9. Each widget has its own settings there.\nThis choice is for this widget only. API keys are plain text in both.")
    }
    InfoMessage {
        text: backupTab.inDatabase ? (backupTab.storage.shared === true ? i18n("The settings are kept in a database, not in plasma-org.kde.plasma.desktop-appletsrc.\nThe provider, API keys, appearance, notification settings and the list of saved places are the same in every widget. The place each widget shows is its own, so a panel and the desktop can show different places; a new widget starts with the place of another one. The popup size, open cards, notifications already sent and the weather data are also kept for each widget.") : i18n("The settings are kept in a database, not in plasma-org.kde.plasma.desktop-appletsrc.\nEach widget has its own settings. A widget that has none yet starts as a copy of the shared ones.")) : i18n("The settings are kept in plasma-org.kde.plasma.desktop-appletsrc.")
    }
    RowLayout {
        Layout.fillWidth: true
        visible: backupTab.inDatabase
        QQC2.Label {
            text: i18n("Database file:")
        }
        QQC2.TextField {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            readOnly: true
            selectByMouse: true
            text: backupTab.dbLocated ? (backupTab.dbPath !== "" ? backupTab.dbPath : i18n("%1 (not found; it is in the QML/OfflineStorage/Databases folder of the Plasma data folder)", backupTab.dbFileName)) : ""
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: backupTab.inDatabase
        QQC2.Button {
            icon.name: "folder-open"
            text: i18n("Open the folder")
            enabled: backupTab.dbFolder !== ""
            onClicked: Qt.openUrlExternally("file://" + encodeURI(backupTab.dbFolder))
        }
        QQC2.Label {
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
    SectionMessage {
        id: msgStorage
    }

    // ── Status ──────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Where the data is")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    InfoMessage {
        type: backupTab.migrationType()
        text: backupTab.migrationText()
    }
    SectionMessage {
        id: msgStatus
    }
    GridLayout {
        Layout.fillWidth: true
        columns: 3
        columnSpacing: Kirigami.Units.largeSpacing
        rowSpacing: Kirigami.Units.smallSpacing

        QQC2.Label {
            font.bold: true
            text: ""
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            font.bold: true
            text: i18n("Database")
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            font.bold: true
            text: i18n("appletsrc")
        }

        QQC2.Label {
            Layout.fillWidth: true
            text: i18n("Settings that differ from the default")
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.inDatabase ? backupTab.storage.settings : 0
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.storage.legacy ? backupTab.storage.legacy.settings : 0
        }

        QQC2.Label {
            Layout.fillWidth: true
            leftPadding: Kirigami.Units.largeSpacing
            color: Kirigami.Theme.disabledTextColor
            text: i18n("of them API keys")
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            color: Kirigami.Theme.disabledTextColor
            text: backupTab.inDatabase ? backupTab.storage.secrets : 0
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            color: Kirigami.Theme.disabledTextColor
            text: backupTab.storage.legacy ? backupTab.storage.legacy.secrets : 0
        }

        QQC2.Label {
            Layout.fillWidth: true
            text: i18n("Remembered items (popup size, open cards, …)")
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.inDatabase ? backupTab.storage.state : 0
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.storage.legacy ? backupTab.storage.legacy.state : 0
        }

        QQC2.Label {
            Layout.fillWidth: true
            text: i18n("Cache (weather, history)")
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.inDatabase ? backupTab.storage.cache : 0
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.storage.legacy ? backupTab.storage.legacy.cache : 0
        }

        QQC2.Label {
            Layout.fillWidth: true
            text: i18n("Widget id, storage mode, change counter")
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: "–"
        }
        QQC2.Label {
            Layout.alignment: Qt.AlignRight
            text: backupTab.storage.bootstrap || 0
        }
    }
    InfoMessage {
        text: backupTab.inDatabase ? i18n("After the move the appletsrc column should be 0 except for the three entries the widget needs to find its data (instanceUid, storageMode, settingsRevision).") : i18n("The database is not used, so the settings are all in appletsrc.")
    }
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: backupTab.inDatabase && backupTab.storage.legacy && backupTab.storage.legacy.keys.length > 0
        type: Kirigami.MessageType.Warning
        text: backupTab.storage.legacy ? i18n("Still in appletsrc: %1", backupTab.storage.legacy.keys.join(", ")) : ""
    }
    QQC2.Button {
        icon.name: "view-refresh"
        text: i18n("Check again")
        onClicked: backupTab.refresh()
    }

    // ── Backup ──────────────────────────────────────────────────────────
    SectionHeader {
        title: i18n("Backup")
        Layout.topMargin: Kirigami.Units.largeSpacing
    }
    InfoMessage {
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
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        visible: backupTab.includeApiKeys
        type: Kirigami.MessageType.Warning
        text: i18n("API keys are saved as plain text. Keep the file private and do not share it.")
    }
    QQC2.Button {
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
    InfoMessage {
        text: i18n("Read the settings from a backup file. You choose which groups to restore, and are asked before anything changes. What you do not tick stays as it is.")
    }
    QQC2.Button {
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

        QQC2.Label {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: backupTab.pendingRestore ? i18n("The file holds %1 settings (%2 differ from the default). Tick what to restore:", backupTab.pendingRestore.info.total, backupTab.pendingRestore.info.changed) : ""
        }
        GroupTree {
            id: restoreTree
        }
        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            QQC2.Button {
                icon.name: "document-revert"
                text: i18n("Restore the ticked groups…")
                enabled: restoreTree.tickedCount > 0
                onClicked: backupTab.askRestore()
            }
            QQC2.Button {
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
    InfoMessage {
        type: Kirigami.MessageType.Warning
        text: i18n("These act at once and cannot be undone. Save a backup first if you may want the settings again.")
    }
    // One line when there is room; in a narrow window the buttons wrap
    Flow {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        QQC2.Button {
            icon.name: "edit-clear-history"
            text: i18n("Clear cache and remembered items")
            onClicked: confirm.ask({
                title: i18n("Clear cache"),
                icon: "edit-clear-history",
                text: i18n("Clear the cache and the remembered items of this widget?"),
                rows: [
                    {kind: "ok", label: i18n("Weather and history data"), note: i18n("will be removed")},
                    {kind: "ok", label: i18n("Popup size, open cards, notifications already sent"), note: i18n("will be removed")},
                    {kind: "ok", label: i18n("Weather Maps cache on disk"), note: i18n("will be removed")},
                    {kind: "off", label: i18n("Settings, location and API keys"), note: i18n("stay as they are")}
                ],
                hint: i18n("The widget fetches the data again, and a notification that was already shown may be shown once more."),
                okText: i18n("Clear cache"),
                okIcon: "edit-clear-history",
                action: function () {
                    if (Cfg.clearCache(backupTab.appletId)) {
                        // Only the map can empty its cache: ask it (after
                        // clearCache, which forgets earlier requests).
                        Cfg.of(backupTab.appletId).weatherMapCacheClearAt = new Date().toISOString();
                        backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The cache was cleared."), "reset");
                    } else
                        backupTab.showMessage(Kirigami.MessageType.Error, i18n("The cache could not be cleared."), "reset");
                    backupTab.refresh();
                }
            })
        }
        QQC2.Button {
            icon.name: "edit-undo"
            text: i18n("Reset all settings to defaults")
            onClicked: confirm.ask({
                title: i18n("Reset settings"),
                icon: "edit-undo",
                text: i18n("Set <b>every setting</b> of this widget back to its default?"),
                rows: [
                    {kind: "warn", label: i18n("Location and saved locations"), note: i18n("will be reset")},
                    {kind: "warn", label: i18n("API keys"), note: i18n("will be removed")},
                    {kind: "warn", label: i18n("Provider, appearance and notification settings"), note: i18n("will be reset")},
                    {kind: "off", label: i18n("Weather data and remembered items"), note: i18n("stay as they are")}
                ],
                hint: i18n("This cannot be undone. Save a backup first if you may want the settings again."),
                okText: i18n("Reset settings"),
                okIcon: "edit-undo",
                action: function () {
                    if (Cfg.resetSettings(backupTab.appletId))
                        backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were reset."), "reset");
                    else
                        backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be reset."), "reset");
                    backupTab.refresh();
                }
            })
        }
        QQC2.Button {
            icon.name: "edit-delete"
            text: i18n("Delete all data of this widget")
            onClicked: {
                var shared = backupTab.storage.shared === true;
                var rows = [];
                if (shared)
                    rows.push({kind: "warn", label: i18n("Settings that all widgets share"), note: i18n("will be deleted")});
                else
                    rows.push({kind: "warn", label: i18n("Settings of this widget"), note: i18n("will be deleted")});
                rows.push({kind: "warn", label: i18n("Location of this widget"), note: i18n("will be deleted")});
                rows.push({kind: "warn", label: i18n("Remembered items and cache"), note: i18n("will be deleted")});
                confirm.ask({
                    title: i18n("Delete all data"),
                    icon: "edit-delete",
                    text: i18n("Delete <b>all data</b> of this widget from the database?"),
                    rows: rows,
                    hint: shared ? i18n("Every widget starts again with the shared defaults. This cannot be undone.") : i18n("The widget starts again with the defaults. This cannot be undone."),
                    okText: i18n("Delete all data"),
                    okIcon: "edit-delete",
                    action: function () {
                        if (Cfg.deleteAll(backupTab.appletId))
                            backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The data of this widget was deleted."), "reset");
                        else
                            backupTab.showMessage(Kirigami.MessageType.Error, i18n("The data could not be deleted."), "reset");
                        backupTab.refresh();
                    }
                });
            }
        }
    }

    SectionMessage {
        id: msgReset
    }
}
