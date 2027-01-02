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
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import "tabs"
import "shared"
import "../store"

KCM.AbstractKCM {
    id: root

    // Settings store (2.0.0). The settings are in the widget's database, not in
    // Plasmoid.configuration, so this page keeps them in st_<key> properties (the
    // dialog only handles cfg_<key>) and lets the bridge load them, report that
    // whether there is something to Apply, and save them. See store/SettingsBridge.qml.
    property bool unsavedChanges: false
    signal cfg_storagePreferenceChanged
    SettingsBridge { id: bridge; page: root }
    SettingsJump {
        page: root
        settings: bridge
    }
    function saveConfig() { bridge.save() }

    Kirigami.ColumnView.fillWidth: true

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
    // bundled default siren" (defaultAlertSoundUrl in ConfigNotifyAlertsTab.qml, same file
    // NotificationManager.qml's _defaultAlertSoundUrl() falls back to).
    property string st_alertNotificationsSoundFile: ""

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

    // TAB BAR - one tab per group, the same groups as in the Backup tab
    // (store/settingsGroups.js, "notifications.*")
    header: PlasmaComponents3.TabBar {
        id: tabBar

        PlasmaComponents3.TabButton {
            icon.name: "dialog-warning"
            text: i18n("Alerts")
        }
        PlasmaComponents3.TabButton {
            icon.name: "view-calendar-day"
            text: i18n("Forecast")
        }
        PlasmaComponents3.TabButton {
            icon.name: "weather-showers"
            text: i18n("Rain and snow")
        }
        PlasmaComponents3.TabButton {
            icon.name: "weather-clear"
            text: i18n("UV index")
        }
        PlasmaComponents3.TabButton {
            icon.name: "kstars_satellites"
            text: i18n("Geomagnetic activity")
        }
    }

    // The page scrolls by itself: no ScrollView inside, a nested one stops the
    // mouse wheel and touchpad from scrolling.
    Kirigami.ScrollablePage {
        anchors.fill: parent

        // Only the selected tab is visible; layouts ignore hidden items, so each
        // tab is as tall as its own content.
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 14

            Kirigami.InlineMessage {
                Layout.fillWidth: true
                type: Kirigami.MessageType.Information
                showCloseButton: true
                visible: true
                text: i18n("Each notification type can be enabled independently, with its own daily time where applicable.")
            }

            // TAB 0 - WEATHER ALERTS
            ConfigNotifyAlertsTab {
                visible: tabBar.currentIndex === 0
                configRoot: root
            }

            // TAB 1 - TODAY AND TOMORROW
            ColumnLayout {
                visible: tabBar.currentIndex === 1
                Layout.fillWidth: true
                spacing: 14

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
            }

            // TAB 2 - RAIN AND SNOW
            ColumnLayout {
                visible: tabBar.currentIndex === 2
                Layout.fillWidth: true
                spacing: 14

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
            }

            // TAB 3 - UV INDEX
            ColumnLayout {
                visible: tabBar.currentIndex === 3
                Layout.fillWidth: true
                spacing: 14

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
            }

            // TAB 4 - GEOMAGNETIC ACTIVITY
            ColumnLayout {
                visible: tabBar.currentIndex === 4
                Layout.fillWidth: true
                spacing: 14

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
            }

            Item {
                Layout.preferredHeight: 12
            }
        }
    }
}
