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

import QtQuick
import QtQuick.Controls as QQC2
import org.kde.plasma.components as PlasmaComponents3
import QtQuick.Layouts
import QtQuick.Dialogs
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "shared"
import "../store"

KCM.SimpleKCM {
    id: root

    // Settings store (2.0.0). The settings are in the widget's database, not in
    // Plasmoid.configuration, so this page keeps them in st_<key> properties (the
    // dialog only handles cfg_<key>) and lets the bridge load them, report that
    // there is something to Apply, and save them. See store/SettingsBridge.qml.
    signal configurationChanged()
    SettingsBridge { id: bridge; page: root }
    SettingsJump {
        page: root
        settings: bridge
    }
    function saveConfig() { bridge.save() }

    property bool st_alertNotificationsEnabled: false
    property bool st_alertNotificationsYellowEnabled: false
    property bool st_alertNotificationsOrangeEnabled: true
    property bool st_alertNotificationsRedEnabled: true
    property bool st_alertNotificationsPurpleEnabled: true
    property bool st_alertNotificationsCriticalEnabled: true
    property bool st_alertNotificationsUpcomingEnabled: true
    property bool st_alertNotificationsRepeatEnabled: false
    property int st_alertNotificationsRepeatMinutes: 30
    property bool st_alertNotificationsIncludeTests: false
    property string st_alertNotificationsTypeSettings: "{}"

    // Per-severity sound toggle, independent from the visual severity
    // switches above (but only meaningful when the matching severity is
    // also enabled - see the "Sounds:" row's per-switch enabled binding).
    property bool st_alertNotificationsSoundYellowEnabled: false
    property bool st_alertNotificationsSoundOrangeEnabled: false
    property bool st_alertNotificationsSoundRedEnabled: true
    property bool st_alertNotificationsSoundPurpleEnabled: true
    // file:// URL of the user-chosen alert sound; empty means "use the
    // bundled default siren" (defaultAlertSoundUrl below, same file
    // NotificationManager.qml's _defaultAlertSoundUrl() falls back to).
    property string st_alertNotificationsSoundFile: ""

    // contents/ui/config/configNotifications.qml → contents/sounds/ is two
    // levels up. Keep in sync with NotificationManager.qml's _defaultAlertSoundUrl(),
    // which resolves the same file from contents/ui/service/ (also two levels up).
    readonly property string defaultAlertSoundUrl: Qt.resolvedUrl("../../sounds/alert-default.ogg")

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

    // Parsed working copy of the per-type settings JSON map: type -> { enabled }.
    property var alertTypeSettings: ({})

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
        alertTypeSettings = copy;
        st_alertNotificationsTypeSettings = JSON.stringify(copy);
    }

    property bool st_notificationTodayEnabled: false
    property string st_notificationTodayTime: "08:00"

    property bool st_notificationTomorrowEnabled: false
    property string st_notificationTomorrowTime: "20:00"

    property bool st_notificationRainEnabled: false

    property bool st_notificationSnowEnabled: false

    property bool st_notificationUvEnabled: false
    property string st_notificationUvTime: "08:00"

    property bool st_notificationSpaceWeatherEnabled: false
    property string st_notificationSpaceWeatherTime: "08:00"

    Component.onCompleted: {
        try {
            var o = JSON.parse(st_alertNotificationsTypeSettings || "{}");
            alertTypeSettings = (o && typeof o === "object") ? o : ({});
        } catch (e) {
            alertTypeSettings = ({});
        }
    }

    function normalizeTime(s, fallback) {
        var t = (s || "").trim();
        var m = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(t);
        if (!m)
            return fallback;
        var hh = ("0" + parseInt(m[1], 10)).slice(-2);
        var mm = ("0" + parseInt(m[2], 10)).slice(-2);
        return hh + ":" + mm;
    }

    function timeHour(hhmm) {
        var t = normalizeTime(hhmm, "08:00");
        return parseInt(t.substring(0, 2), 10);
    }

    function timeMinute(hhmm) {
        var t = normalizeTime(hhmm, "08:00");
        return parseInt(t.substring(3, 5), 10);
    }

    function timeFromParts(h, m) {
        var hh = ("0" + Math.max(0, Math.min(23, parseInt(h, 10) || 0))).slice(-2);
        var mm = ("0" + Math.max(0, Math.min(59, parseInt(m, 10) || 0))).slice(-2);
        return hh + ":" + mm;
    }

    // True when the locale (incl. KDE's 12/24-hour toggle) uses a 12-hour clock.
    // The AM/PM designator ("AP"/"ap") only appears in 12-hour format strings.
    readonly property bool use12HourClock: {
        var f = Qt.locale().timeFormat(Locale.ShortFormat);
        return /a/i.test(f);
    }
    // Convert between 24-hour storage (HH:mm) and 12-hour display.
    function hour24To12(h) {
        var x = h % 12;
        return x === 0 ? 12 : x;
    }
    function hour12To24(h12, isPm) {
        if (isPm)
            return (h12 === 12) ? 12 : h12 + 12;
        return (h12 === 12) ? 0 : h12;
    }

    component SingleTimeEditor: RowLayout {
        id: singleTimeEditor
        required property string time
        required property bool active
        signal timeEdited(string value)
        Layout.fillWidth: true
        spacing: 6
        enabled: active
        opacity: enabled ? 1.0 : 0.5

        // Storage is always 24-hour "HH:mm"; display follows the locale clock.
        readonly property bool use12h: root.use12HourClock
        readonly property int hour24: root.timeHour(time)
        readonly property int minute: root.timeMinute(time)

        QQC2.Label {
            text: i18n("Time:")
        }
        PlasmaComponents3.SpinBox {
            id: hourSpin
            from: singleTimeEditor.use12h ? 1 : 0
            to: singleTimeEditor.use12h ? 12 : 23
            editable: true
            value: singleTimeEditor.use12h ? root.hour24To12(singleTimeEditor.hour24) : singleTimeEditor.hour24
            textFromValue: function (v) {
                return singleTimeEditor.use12h ? ("" + v) : ("0" + v).slice(-2);
            }
            valueFromText: function (t) {
                var n = parseInt(t, 10) || 0;
                return singleTimeEditor.use12h ? Math.max(1, Math.min(12, n)) : Math.max(0, Math.min(23, n));
            }
            onValueModified: {
                var h24 = singleTimeEditor.use12h ? root.hour12To24(value, ampmCombo.currentIndex === 1) : value;
                singleTimeEditor.timeEdited(root.timeFromParts(h24, singleTimeEditor.minute));
            }
        }
        QQC2.Label {
            text: ":"
        }
        PlasmaComponents3.SpinBox {
            from: 0
            to: 59
            editable: true
            value: singleTimeEditor.minute
            textFromValue: function (v) {
                return ("0" + v).slice(-2);
            }
            valueFromText: function (t) {
                return Math.max(0, Math.min(59, parseInt(t, 10) || 0));
            }
            onValueModified: singleTimeEditor.timeEdited(root.timeFromParts(singleTimeEditor.hour24, value))
        }
        QQC2.ComboBox {
            id: ampmCombo
            visible: singleTimeEditor.use12h
            Layout.preferredWidth: implicitWidth
            model: [Qt.locale().amText, Qt.locale().pmText]
            currentIndex: singleTimeEditor.hour24 < 12 ? 0 : 1
            onActivated: {
                var h24 = root.hour12To24(root.hour24To12(singleTimeEditor.hour24), currentIndex === 1);
                singleTimeEditor.timeEdited(root.timeFromParts(h24, singleTimeEditor.minute));
            }
        }
    }

    // KCM.SimpleKCM is itself a Kirigami.ScrollablePage, so it already
    // provides mouse-wheel/touchpad scrolling for its content. Wrapping
    // this in a second, nested ScrollView (as a previous version did)
    // breaks wheel/touchpad scrolling: the outer page's flickable sees
    // the nested ScrollView's height (which fills the viewport) and never
    // detects an overflow, so it doesn't relay scroll events down - and
    // the page appears to not scroll at all. Just use a plain ColumnLayout.
    ColumnLayout {
        spacing: 14

        Kirigami.Heading {
            text: i18n("Notifications")
            level: 3
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            type: Kirigami.MessageType.Information
            showCloseButton: true
            visible: true
            text: i18n("Each notification type can be enabled independently, with its own daily time where applicable.")
        }

        // Alerts
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            SectionHeader {
                title: i18n("Weather alerts")
            }

            WrappingSwitch {
                text: i18n("Enable alert notifications")
                checked: root.st_alertNotificationsEnabled
                onToggled: root.st_alertNotificationsEnabled = checked
            }

            // Flow (not RowLayout) so the switches wrap onto a second line when
            // the window is narrow instead of running off the right edge.
            Flow {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: root.st_alertNotificationsEnabled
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
                    checked: root.st_alertNotificationsYellowEnabled
                    onToggled: root.st_alertNotificationsYellowEnabled = checked
                }
                PlasmaComponents3.Switch {
                    text: i18n("Orange")
                    checked: root.st_alertNotificationsOrangeEnabled
                    onToggled: root.st_alertNotificationsOrangeEnabled = checked
                }
                PlasmaComponents3.Switch {
                    text: i18n("Red")
                    checked: root.st_alertNotificationsRedEnabled
                    onToggled: root.st_alertNotificationsRedEnabled = checked
                }
                PlasmaComponents3.Switch {
                    text: i18n("Purple")
                    checked: root.st_alertNotificationsPurpleEnabled
                    onToggled: root.st_alertNotificationsPurpleEnabled = checked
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
                enabled: root.st_alertNotificationsEnabled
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
                    enabled: root.st_alertNotificationsYellowEnabled
                    opacity: enabled ? 1.0 : 0.5
                    checked: root.st_alertNotificationsSoundYellowEnabled
                    onToggled: root.st_alertNotificationsSoundYellowEnabled = checked
                }
                PlasmaComponents3.Switch {
                    text: i18n("Orange")
                    enabled: root.st_alertNotificationsOrangeEnabled
                    opacity: enabled ? 1.0 : 0.5
                    checked: root.st_alertNotificationsSoundOrangeEnabled
                    onToggled: root.st_alertNotificationsSoundOrangeEnabled = checked
                }
                PlasmaComponents3.Switch {
                    text: i18n("Red")
                    enabled: root.st_alertNotificationsRedEnabled
                    opacity: enabled ? 1.0 : 0.5
                    checked: root.st_alertNotificationsSoundRedEnabled
                    onToggled: root.st_alertNotificationsSoundRedEnabled = checked
                }
                PlasmaComponents3.Switch {
                    text: i18n("Purple")
                    enabled: root.st_alertNotificationsPurpleEnabled
                    opacity: enabled ? 1.0 : 0.5
                    checked: root.st_alertNotificationsSoundPurpleEnabled
                    onToggled: root.st_alertNotificationsSoundPurpleEnabled = checked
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
                enabled: root.st_alertNotificationsEnabled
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
                        text: root.soundFileDisplayPath(root.st_alertNotificationsSoundFile)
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
                            testSoundLoader.play(root.st_alertNotificationsSoundFile.length > 0 ? root.st_alertNotificationsSoundFile : root.defaultAlertSoundUrl);
                        }
                    }

                    QQC2.Button {
                        text: i18n("Reset")
                        icon.name: "edit-undo"
                        enabled: root.st_alertNotificationsSoundFile.length > 0
                        onClicked: root.st_alertNotificationsSoundFile = ""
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
                onAccepted: root.st_alertNotificationsSoundFile = selectedFile.toString()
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
                source: Qt.resolvedUrl("../components/AlertSoundPlayer.qml")

                function play(url) {
                    active = true;
                    if (item)
                        item.playUrl(url);
                }
            }

            WrappingSwitch {
                enabled: root.st_alertNotificationsEnabled
                opacity: enabled ? 1.0 : 0.5
                text: i18n("Treat alert notifications as critical")
                checked: root.st_alertNotificationsCriticalEnabled
                onToggled: root.st_alertNotificationsCriticalEnabled = checked
            }

            Kirigami.InlineMessage {
                Layout.fillWidth: true
                type: Kirigami.MessageType.Information
                showCloseButton: true
                visible: root.st_alertNotificationsEnabled && root.st_alertNotificationsCriticalEnabled
                text: i18n("Critical notifications are still shown even when Do Not Disturb is enabled, or while you're playing a game or watching a fullscreen video (if those options are enabled in System Settings → Notifications).")
            }

            WrappingSwitch {
                enabled: root.st_alertNotificationsEnabled
                opacity: enabled ? 1.0 : 0.5
                text: i18n("Notify about upcoming alerts before they start")
                checked: root.st_alertNotificationsUpcomingEnabled
                onToggled: root.st_alertNotificationsUpcomingEnabled = checked
            }

            Kirigami.InlineMessage {
                Layout.fillWidth: true
                type: Kirigami.MessageType.Information
                showCloseButton: true
                visible: root.st_alertNotificationsEnabled && root.st_alertNotificationsUpcomingEnabled
                text: i18n("Sends a single, low-priority heads-up as soon as a future alert is published (e.g. \"Heat warning starts tomorrow at 11:00\"). The normal alert notification above still fires separately once it actually becomes active.")
            }

            WrappingSwitch {
                enabled: root.st_alertNotificationsEnabled
                opacity: enabled ? 1.0 : 0.5
                text: i18n("Repeat reminder until dismissed")
                checked: root.st_alertNotificationsRepeatEnabled
                onToggled: root.st_alertNotificationsRepeatEnabled = checked
            }

            // One timer for every alert: it sets how often an alert is repeated
            // and how long the Postpone button waits.
            Flow {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: root.st_alertNotificationsRepeatEnabled
                enabled: root.st_alertNotificationsEnabled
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
                    value: root.st_alertNotificationsRepeatMinutes
                    onValueModified: root.st_alertNotificationsRepeatMinutes = value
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
                visible: root.st_alertNotificationsEnabled && !root.st_alertNotificationsRepeatEnabled
                text: i18n("Each alert is shown only once, without Dismiss and Postpone buttons.")
            }

            WrappingSwitch {
                enabled: root.st_alertNotificationsEnabled
                opacity: enabled ? 1.0 : 0.5
                text: i18n("Also notify about routine test alerts")
                checked: root.st_alertNotificationsIncludeTests
                onToggled: root.st_alertNotificationsIncludeTests = checked
            }

            Kirigami.InlineMessage {
                Layout.fillWidth: true
                type: Kirigami.MessageType.Information
                showCloseButton: true
                visible: root.st_alertNotificationsEnabled
                text: root.st_alertNotificationsIncludeTests ? i18n("Routine tests (for example \"Required Weekly Test\") will show a notification, but never play an alert sound.") : i18n("Routine tests (for example \"Required Weekly Test\") are ignored: no notification and no sound.")
            }

            // ── Per-type switches ──────────────────────────────────────────
            // One flat Flow (no groups): several types share a line and wrap
            // only when the page is too narrow, instead of one type per line.
            Kirigami.InlineMessage {
                Layout.fillWidth: true
                type: Kirigami.MessageType.Information
                showCloseButton: true
                visible: root.st_alertNotificationsEnabled
                text: i18n("Turn a type off to stop notifications for it. Alerts that cannot be told apart by type are always notified.")
            }

            Flow {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.topMargin: 4
                enabled: root.st_alertNotificationsEnabled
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
                    model: root.alertTypeList
                    delegate: PlasmaComponents3.Switch {
                        required property var modelData
                        text: modelData.name
                        checked: root.alertTypeEnabled(modelData.type)
                        onToggled: root.setAlertType(modelData.type, checked)
                    }
                }
                Repeater {
                    model: root.alertTypeListOthers
                    delegate: PlasmaComponents3.Switch {
                        required property var modelData
                        text: modelData.name
                        checked: root.alertTypeEnabled(modelData.type)
                        onToggled: root.setAlertType(modelData.type, checked)
                    }
                }
            }
        }

        // Today's weather
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            SectionHeader {
                title: i18n("Today's weather")
            }

            WrappingSwitch {
                text: i18n("Notify with today's forecast")
                checked: root.st_notificationTodayEnabled
                onToggled: root.st_notificationTodayEnabled = checked
            }

            SingleTimeEditor {
                active: root.st_notificationTodayEnabled
                time: root.st_notificationTodayTime
                onTimeEdited: function (value) {
                    root.st_notificationTodayTime = value;
                }
            }
        }

        // Tomorrow forecast
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            SectionHeader {
                title: i18n("Tomorrow forecast")
            }

            WrappingSwitch {
                text: i18n("Notify with tomorrow's forecast")
                checked: root.st_notificationTomorrowEnabled
                onToggled: root.st_notificationTomorrowEnabled = checked
            }

            SingleTimeEditor {
                active: root.st_notificationTomorrowEnabled
                time: root.st_notificationTomorrowTime
                onTimeEdited: function (value) {
                    root.st_notificationTomorrowTime = value;
                }
            }
        }

        // Rain/Storm
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            SectionHeader {
                title: i18n("Rain/Storm")
            }

            WrappingSwitch {
                text: i18n("Notify about upcoming rain/storms")
                checked: root.st_notificationRainEnabled
                onToggled: root.st_notificationRainEnabled = checked
            }
        }

        // Snow
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            SectionHeader {
                title: i18n("Snow")
            }

            WrappingSwitch {
                text: i18n("Notify about upcoming snow")
                checked: root.st_notificationSnowEnabled
                onToggled: root.st_notificationSnowEnabled = checked
            }
        }

        // UV index
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            SectionHeader {
                title: i18n("UV index")
            }

            WrappingSwitch {
                text: i18n("Notify with today's UV forecast")
                checked: root.st_notificationUvEnabled
                onToggled: root.st_notificationUvEnabled = checked
            }

            SingleTimeEditor {
                active: root.st_notificationUvEnabled
                time: root.st_notificationUvTime
                onTimeEdited: function (value) {
                    root.st_notificationUvTime = value;
                }
            }
        }

        // Geomagnetic activity
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 6

            SectionHeader {
                title: i18n("Geomagnetic activity")
            }

            WrappingSwitch {
                text: i18n("Notify with today's geomagnetic activity forecast")
                checked: root.st_notificationSpaceWeatherEnabled
                onToggled: root.st_notificationSpaceWeatherEnabled = checked
            }

            SingleTimeEditor {
                active: root.st_notificationSpaceWeatherEnabled
                time: root.st_notificationSpaceWeatherTime
                onTimeEdited: function (value) {
                    root.st_notificationSpaceWeatherTime = value;
                }
            }
        }

        Item {
            Layout.preferredHeight: 12
        }
    }
}
