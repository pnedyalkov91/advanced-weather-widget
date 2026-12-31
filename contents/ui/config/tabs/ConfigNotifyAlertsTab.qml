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
 * ConfigNotifyAlertsTab.qml - Notifications > Alerts tab content
 */
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.plasma.components as PlasmaComponents3
import QtQuick.Layouts
import QtQuick.Dialogs
import org.kde.kirigami as Kirigami
import "../shared"

ColumnLayout {
    id: alertsTab

    Layout.fillWidth: true
    spacing: 6

    /** Reference to the root KCM (configNotifications) for st_* properties */
    required property var configRoot

    // contents/ui/config/tabs/ConfigNotifyAlertsTab.qml → contents/sounds/ is
    // three levels up. Keep in sync with NotificationManager.qml's
    // _defaultAlertSoundUrl(), which resolves the same file from contents/ui/service/.
    readonly property string defaultAlertSoundUrl: Qt.resolvedUrl("../../../sounds/alert-default.ogg")

    /** Strips the file:// scheme (and percent-decodes) from a stored sound
     *  file URL, for display in the read-only text field. Empty in ⇒ empty
     *  out, which the field shows as its "Default (built-in siren)" placeholder. */
    function soundFileDisplayPath(u) {
        if (!u || u.length === 0)
            return "";
        try {
            return decodeURIComponent(u.replace(/^file:\/\//, ""));
        } catch (e) {
            return u;
        }
    }

    // Parsed copy of the per-type settings JSON map: type -> { enabled }. A
    // binding, so it also follows a restore or reset made while the page is open.
    readonly property var alertTypeSettings: {
        try {
            var o = JSON.parse(alertsTab.configRoot.st_alertNotificationsTypeSettings || "{}");
            return (o && typeof o === "object") ? o : ({});
        } catch (e) {
            return ({});
        }
    }

    // The MeteoAlarm awareness types (numbers 1-11).
    // Keep both lists in step with providers/alerts/alertTypes.js.
    readonly property var alertTypeList: [
        {
            type: 1,
            name: i18n("Wind")
        },
        {
            type: 2,
            name: i18n("Snow/Ice")
        },
        {
            type: 3,
            name: i18n("Thunderstorm")
        },
        {
            type: 4,
            name: i18n("Fog")
        },
        {
            type: 5,
            name: i18n("High temperature")
        },
        {
            type: 6,
            name: i18n("Low temperature")
        },
        {
            type: 7,
            name: i18n("Coastal event")
        },
        {
            type: 8,
            name: i18n("Forest fire")
        },
        {
            type: 9,
            name: i18n("Avalanche")
        },
        {
            type: 10,
            name: i18n("Rain")
        },
        {
            type: 11,
            name: i18n("Flood")
        }
    ]

    // More types: hazards MeteoAlarm has no number for, mostly US / non-European
    // events (NWS, JMA, BoM, ...). Shown in the same list as the ones above.
    // Numbers start at 101 so they can never clash with a number a feed sends itself.
    readonly property var alertTypeListOthers: [
        {
            type: 101,
            name: i18n("Tornado")
        },
        {
            type: 102,
            name: i18n("Hurricane/Typhoon/Cyclone")
        },
        {
            type: 103,
            name: i18n("Tsunami")
        },
        {
            type: 104,
            name: i18n("Earthquake")
        },
        {
            type: 105,
            name: i18n("Volcano")
        },
        {
            type: 106,
            name: i18n("Dust/Sandstorm")
        },
        {
            type: 107,
            name: i18n("Hail")
        },
        {
            type: 108,
            name: i18n("Air quality/Smoke")
        },
        {
            type: 109,
            name: i18n("Marine/Gale")
        }
    ]

    function alertTypeEnabled(t) {
        var s = alertTypeSettings[t];
        return (!s || s.enabled === undefined) ? true : s.enabled === true;
    }
    // Only the switched-off types are stored (on is the default), so the map
    // stays small and an old per-type "minutes" value is dropped on the next save.
    function setAlertType(t, enabled) {
        var copy = {};
        for (var k in alertTypeSettings) {
            var e = alertTypeSettings[k];
            if (e && e.enabled === false)
                copy[k] = {
                    enabled: false
                };
        }
        if (enabled)
            delete copy[t];
        else
            copy[t] = {
                enabled: false
            };
        alertsTab.configRoot.st_alertNotificationsTypeSettings = JSON.stringify(copy);
    }

    SectionHeader {
        title: i18n("Weather alerts")
    }

    WrappingSwitch {
        text: i18n("Enable alert notifications")
        checked: alertsTab.configRoot.st_alertNotificationsEnabled
        onToggled: alertsTab.configRoot.st_alertNotificationsEnabled = checked
    }

    // Flow (not RowLayout) so the switches wrap onto a second line when
    // the window is narrow instead of running off the right edge.
    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        spacing: 10
        QQC2.Label {
            text: i18n("Severities:")
            height: severityYellowSwitch.height
            verticalAlignment: Text.AlignVCenter
        }
        PlasmaComponents3.Switch {
            id: severityYellowSwitch
            text: i18n("Yellow")
            checked: alertsTab.configRoot.st_alertNotificationsYellowEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsYellowEnabled = checked
        }
        PlasmaComponents3.Switch {
            text: i18n("Orange")
            checked: alertsTab.configRoot.st_alertNotificationsOrangeEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsOrangeEnabled = checked
        }
        PlasmaComponents3.Switch {
            text: i18n("Red")
            checked: alertsTab.configRoot.st_alertNotificationsRedEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsRedEnabled = checked
        }
        PlasmaComponents3.Switch {
            text: i18n("Purple")
            checked: alertsTab.configRoot.st_alertNotificationsPurpleEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsPurpleEnabled = checked
        }

        // Info button - explains what each severity color means.
        Kirigami.Icon {
            source: "help-about"
            implicitWidth: Kirigami.Units.iconSizes.small
            implicitHeight: Kirigami.Units.iconSizes.small
            opacity: severityInfoHover.hovered ? 1.0 : 0.7

            HoverHandler {
                id: severityInfoHover
            }

            QQC2.ToolTip.visible: severityInfoHover.hovered
            QQC2.ToolTip.text: i18n("Weather-alert severity levels, from lowest to highest:\n\n🟡 Yellow - Minor: be aware of the conditions.\n🟠 Orange - Moderate: be prepared.\n🔴 Red - Severe: take action.\n🟣 Purple - Extreme: extraordinarily dangerous, take action immediately.\n\nTurn a level off to stop receiving notifications for alerts of that severity.")
        }
    }

    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        spacing: 10
        QQC2.Label {
            text: i18n("Sounds:")
            height: soundYellowSwitch.height
            verticalAlignment: Text.AlignVCenter
        }
        PlasmaComponents3.Switch {
            id: soundYellowSwitch
            text: i18n("Yellow")
            enabled: alertsTab.configRoot.st_alertNotificationsYellowEnabled
            opacity: enabled ? 1.0 : 0.5
            checked: alertsTab.configRoot.st_alertNotificationsSoundYellowEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsSoundYellowEnabled = checked
        }
        PlasmaComponents3.Switch {
            text: i18n("Orange")
            enabled: alertsTab.configRoot.st_alertNotificationsOrangeEnabled
            opacity: enabled ? 1.0 : 0.5
            checked: alertsTab.configRoot.st_alertNotificationsSoundOrangeEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsSoundOrangeEnabled = checked
        }
        PlasmaComponents3.Switch {
            text: i18n("Red")
            enabled: alertsTab.configRoot.st_alertNotificationsRedEnabled
            opacity: enabled ? 1.0 : 0.5
            checked: alertsTab.configRoot.st_alertNotificationsSoundRedEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsSoundRedEnabled = checked
        }
        PlasmaComponents3.Switch {
            text: i18n("Purple")
            enabled: alertsTab.configRoot.st_alertNotificationsPurpleEnabled
            opacity: enabled ? 1.0 : 0.5
            checked: alertsTab.configRoot.st_alertNotificationsSoundPurpleEnabled
            onToggled: alertsTab.configRoot.st_alertNotificationsSoundPurpleEnabled = checked
        }

        // Info button - explains the sound switches and how they relate
        // to the severity switches above.
        Kirigami.Icon {
            source: "help-about"
            implicitWidth: Kirigami.Units.iconSizes.small
            implicitHeight: Kirigami.Units.iconSizes.small
            opacity: soundInfoHover.hovered ? 1.0 : 0.7

            HoverHandler {
                id: soundInfoHover
            }

            QQC2.ToolTip.visible: soundInfoHover.hovered
            QQC2.ToolTip.text: i18n("Plays a sound alongside the notification for alerts of that severity. A switch greyed out here means that severity is turned off above, so it never notifies - with or without sound. By default only Red and Purple play a sound.")
        }
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            QQC2.Label {
                text: i18n("Alert sound:")
            }

            QQC2.TextField {
                id: soundFileField
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                readOnly: true
                placeholderText: i18n("Default (built-in siren)")
                text: alertsTab.soundFileDisplayPath(alertsTab.configRoot.st_alertNotificationsSoundFile)
            }
        }

        // Buttons wrap onto extra lines when the window is narrow.
        Flow {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 6

            QQC2.Button {
                text: i18n("Browse…")
                icon.name: "document-open"
                onClicked: soundFileDialog.open()
            }

            QQC2.Button {
                text: i18n("Test")
                icon.name: "media-playback-start"
                onClicked: {
                    testSoundLoader.play(alertsTab.configRoot.st_alertNotificationsSoundFile.length > 0 ? alertsTab.configRoot.st_alertNotificationsSoundFile : alertsTab.defaultAlertSoundUrl);
                }
            }

            QQC2.Button {
                text: i18n("Reset")
                icon.name: "edit-undo"
                enabled: alertsTab.configRoot.st_alertNotificationsSoundFile.length > 0
                onClicked: alertsTab.configRoot.st_alertNotificationsSoundFile = ""
            }
        }
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Warning
        showCloseButton: false
        visible: testSoundLoader.item ? testSoundLoader.item.hasError : false
        text: i18n("Couldn't play that sound file: %1", testSoundLoader.item ? testSoundLoader.item.errorString : "")
    }

    FileDialog {
        id: soundFileDialog
        title: i18n("Choose Alert Sound")
        nameFilters: [i18n("Audio files (*.wav *.ogg *.oga *.mp3 *.flac)"), i18n("All files (*)")]
        onAccepted: alertsTab.configRoot.st_alertNotificationsSoundFile = selectedFile.toString()
    }

    // Mirrors NotificationManager.qml's alertSoundLoader: MediaPlayer rather than
    // SoundEffect, since SoundEffect only supports uncompressed WAV
    // on Linux and this "Test" button needs to preview whatever
    // format the user picked (mp3/ogg included).
    //
    // Loaded on the first click of "Test". See
    // components/AlertSoundPlayer.qml for how the sound is played.
    Loader {
        id: testSoundLoader
        visible: false
        active: false
        asynchronous: false
        source: Qt.resolvedUrl("../../components/AlertSoundPlayer.qml")

        function play(url) {
            active = true;
            if (item)
                item.playUrl(url);
        }
    }

    WrappingSwitch {
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        text: i18n("Treat alert notifications as critical")
        checked: alertsTab.configRoot.st_alertNotificationsCriticalEnabled
        onToggled: alertsTab.configRoot.st_alertNotificationsCriticalEnabled = checked
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Information
        showCloseButton: true
        visible: alertsTab.configRoot.st_alertNotificationsEnabled && alertsTab.configRoot.st_alertNotificationsCriticalEnabled
        text: i18n("Critical notifications are still shown even when Do Not Disturb is enabled, or while you're playing a game or watching a fullscreen video (if those options are enabled in System Settings → Notifications).")
    }

    WrappingSwitch {
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        text: i18n("Notify about upcoming alerts before they start")
        checked: alertsTab.configRoot.st_alertNotificationsUpcomingEnabled
        onToggled: alertsTab.configRoot.st_alertNotificationsUpcomingEnabled = checked
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Information
        showCloseButton: true
        visible: alertsTab.configRoot.st_alertNotificationsEnabled && alertsTab.configRoot.st_alertNotificationsUpcomingEnabled
        text: i18n("Sends a single, low-priority heads-up as soon as a future alert is published (e.g. \"Heat warning starts tomorrow at 11:00\"). The normal alert notification above still fires separately once it actually becomes active.")
    }

    WrappingSwitch {
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        text: i18n("Repeat reminder until dismissed")
        checked: alertsTab.configRoot.st_alertNotificationsRepeatEnabled
        onToggled: alertsTab.configRoot.st_alertNotificationsRepeatEnabled = checked
    }

    // One timer for every alert: it sets how often an alert is repeated
    // and how long the Postpone button waits.
    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: alertsTab.configRoot.st_alertNotificationsRepeatEnabled
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        spacing: 8
        QQC2.Label {
            text: i18n("Repeat and postpone every:")
            height: repeatMinutesSpin.height
            verticalAlignment: Text.AlignVCenter
        }
        PlasmaComponents3.SpinBox {
            id: repeatMinutesSpin
            from: 1
            to: 720
            stepSize: 1
            value: alertsTab.configRoot.st_alertNotificationsRepeatMinutes
            onValueModified: alertsTab.configRoot.st_alertNotificationsRepeatMinutes = value
        }
        QQC2.Label {
            text: i18n("minutes")
            height: repeatMinutesSpin.height
            verticalAlignment: Text.AlignVCenter
        }
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Information
        showCloseButton: true
        visible: alertsTab.configRoot.st_alertNotificationsEnabled && !alertsTab.configRoot.st_alertNotificationsRepeatEnabled
        text: i18n("Each alert is shown only once, without Dismiss and Postpone buttons.")
    }

    WrappingSwitch {
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        text: i18n("Also notify about routine test alerts")
        checked: alertsTab.configRoot.st_alertNotificationsIncludeTests
        onToggled: alertsTab.configRoot.st_alertNotificationsIncludeTests = checked
    }

    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Information
        showCloseButton: true
        visible: alertsTab.configRoot.st_alertNotificationsEnabled
        text: alertsTab.configRoot.st_alertNotificationsIncludeTests ? i18n("Routine tests (for example \"Required Weekly Test\") will show a notification, but never play an alert sound.") : i18n("Routine tests (for example \"Required Weekly Test\") are ignored: no notification and no sound.")
    }

    // ── Per-type switches ──────────────────────────────────────────
    // One flat Flow (no groups): several types share a line and wrap
    // only when the page is too narrow, instead of one type per line.
    Kirigami.InlineMessage {
        Layout.fillWidth: true
        type: Kirigami.MessageType.Information
        showCloseButton: true
        visible: alertsTab.configRoot.st_alertNotificationsEnabled
        text: i18n("Turn a type off to stop notifications for it. Alerts that cannot be told apart by type are always notified.")
    }

    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.topMargin: 4
        enabled: alertsTab.configRoot.st_alertNotificationsEnabled
        opacity: enabled ? 1.0 : 0.5
        spacing: 10
        // Never shown: only gives the label the height of a switch.
        PlasmaComponents3.Switch {
            id: typeSwitchMetrics
            visible: false
        }
        QQC2.Label {
            text: i18n("Alert types:")
            font.bold: true
            height: typeSwitchMetrics.implicitHeight
            verticalAlignment: Text.AlignVCenter
        }
        Repeater {
            model: alertsTab.alertTypeList
            delegate: PlasmaComponents3.Switch {
                required property var modelData
                text: modelData.name
                checked: alertsTab.alertTypeEnabled(modelData.type)
                onToggled: alertsTab.setAlertType(modelData.type, checked)
            }
        }
        Repeater {
            model: alertsTab.alertTypeListOthers
            delegate: PlasmaComponents3.Switch {
                required property var modelData
                text: modelData.name
                checked: alertsTab.alertTypeEnabled(modelData.type)
                onToggled: alertsTab.setAlertType(modelData.type, checked)
            }
        }
    }
}
