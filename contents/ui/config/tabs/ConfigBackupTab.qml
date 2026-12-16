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

    // The database file, found by asking the shell (see locateDatabase)
    property string dbFileName: ""
    property string dbPath: ""
    property string dbFolder: ""
    property real dbSize: 0
    property bool dbLocated: false

    function refresh() {
        storage = Cfg.status(appletId);
        others = Cfg.otherInstances(appletId);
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
                backupTab.showMessage(Kirigami.MessageType.Positive, checked ? i18n("All widgets use the same settings now.") : i18n("Each widget has its own settings now."));
            else
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The setting could not be changed."));
            backupTab.refresh();
        }
    }
    Label {
        Layout.fillWidth: true
        visible: backupTab.inDatabase
        wrapMode: Text.WordWrap
        color: Kirigami.Theme.disabledTextColor
        text: backupTab.storage.shared === true ? i18n("The location, provider, appearance and the other settings are the same in every widget, and a widget you add starts with them. What belongs to one widget (popup size, open cards, notifications already sent) is kept for each.") : i18n("Each widget has its own settings. A widget that has none yet starts as a copy of the shared ones.")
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
                backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were replaced."));
            else
                backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be replaced."));
            backupTab.refresh();
        })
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
            onClicked: confirm.ask(i18n("Clear the cache?"), i18n("Weather and history data kept for faster start, and remembered items such as the popup size and the notifications already sent, are removed. Your settings stay. The widget fetches the data again, and a notification that was already shown may be shown once more."), function () {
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
            onClicked: confirm.ask(i18n("Delete all data of this widget?"), backupTab.storage.shared === true ? i18n("The settings that all widgets share, the remembered items of this widget and the cache are removed from the database. Every widget starts again with the defaults.") : i18n("The settings, remembered items and cache of this widget are removed from the database. The widget starts again with the defaults."), function () {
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
        text: backupTab.storage.shared === true ? i18n("The database also knows these other widgets. They use the shared settings; what is listed with them is what they keep of their own. Data left by a widget you removed can be deleted here.") : i18n("The database also holds the data of these other widgets. Data left by a widget you removed can be deleted here.")
    }
    Repeater {
        model: backupTab.others
        delegate: ColumnLayout {
            id: row
            required property var modelData
            Layout.fillWidth: true
            spacing: 0
            RowLayout {
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: i18n("%1 — last used %2", backupTab.widgetName(row.modelData.place, row.modelData.label), backupTab.formatTime(row.modelData.lastSeen))
                }
                Button {
                    icon.name: "edit-delete"
                    text: i18n("Delete")
                    onClicked: confirm.ask(i18n("Delete the data of this widget?"), i18n("The data of “%1” is removed from the database.", backupTab.widgetName(row.modelData.place, row.modelData.label)), function () {
                        Cfg.deleteInstance(backupTab.appletId, row.modelData.uid);
                        backupTab.refresh();
                    })
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: row.modelData.settingRows > 0
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    color: Kirigami.Theme.disabledTextColor
                    text: backupTab.storage.shared === true ? i18n("Has %1 settings of its own, not used while the settings are shared.", row.modelData.settingRows) : i18n("Has %1 settings of its own.", row.modelData.settingRows)
                }
                Button {
                    visible: backupTab.storage.shared === true
                    icon.name: "edit-copy"
                    text: i18n("Use for all widgets")
                    onClicked: confirm.ask(i18n("Replace the shared settings?"), i18n("The settings that all widgets use are replaced by the %1 settings of “%2”.", row.modelData.settingRows, backupTab.widgetName(row.modelData.place, row.modelData.label)), function () {
                        if (Cfg.adoptInstance(backupTab.appletId, row.modelData.uid))
                            backupTab.showMessage(Kirigami.MessageType.Positive, i18n("The settings were replaced."));
                        else
                            backupTab.showMessage(Kirigami.MessageType.Error, i18n("The settings could not be replaced."));
                        backupTab.refresh();
                    })
                }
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
