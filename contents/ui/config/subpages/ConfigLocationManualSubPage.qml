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
 * ConfigLocationManualSubPage - Enter a location manually by name + coordinates.
 * Requires: required property var configRoot
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Item {
    id: manualSubPageRoot
    required property var configRoot

    // ── Form state ─────────────────────────────────────────────────────
    property string mName: ""
    property string mLat: ""
    property string mLon: ""
    property string mAlt: ""
    property string mTimezone: ""

    // ── Edit mode ──────────────────────────────────────────────────────
    // When >= 0, the form is editing an existing saved-location entry at
    // that index in st_savedLocations. `_applyToConfig()` then updates
    // that entry in place instead of creating a new pending entry.
    // -1 = "Add new location" mode (default).
    property int editingIndex: -1
    readonly property bool isEditMode: editingIndex >= 0

    // Numeric validity - normalize "," to "." so users in locales like
    // Bulgarian/German (where the keyboard decimal is ",") still parse correctly.
    readonly property real _latNum: parseFloat(String(mLat).replace(",", "."))
    readonly property real _lonNum: parseFloat(String(mLon).replace(",", "."))
    readonly property int _altNum: parseInt(mAlt, 10)
    readonly property bool _latValid: !isNaN(_latNum) && _latNum >= -90 && _latNum <= 90
    readonly property bool _lonValid: !isNaN(_lonNum) && _lonNum >= -180 && _lonNum <= 180
    readonly property bool _altValid: mAlt.length === 0 || !isNaN(_altNum)
    readonly property bool _formValid: _latValid && _lonValid && _altValid && mName.trim().length > 0

    // ── Auto-stage to st_* - KCM Apply handles the final commit ───────
    // Debounced so we don't thrash on every keystroke.
    Timer {
        id: stageTimer
        interval: 250
        repeat: false
        onTriggered: manualSubPageRoot._applyToConfig()
    }
    onMNameChanged: stageTimer.restart()
    onMLatChanged: stageTimer.restart()
    onMLonChanged: stageTimer.restart()
    onMAltChanged: stageTimer.restart()
    onMTimezoneChanged: stageTimer.restart()

    // ── IANA timezone list (commonly-used subset) ──────────────────────
    readonly property var _timezoneList: ["UTC", "Africa/Abidjan", "Africa/Algiers", "Africa/Cairo", "Africa/Casablanca", "Africa/Johannesburg", "Africa/Lagos", "Africa/Nairobi", "Africa/Tunis", "America/Anchorage", "America/Argentina/Buenos_Aires", "America/Bogota", "America/Caracas", "America/Chicago", "America/Denver", "America/Halifax", "America/Havana", "America/Lima", "America/Los_Angeles", "America/Mexico_City", "America/New_York", "America/Noronha", "America/Phoenix", "America/Santiago", "America/Sao_Paulo", "America/St_Johns", "America/Toronto", "America/Vancouver", "Antarctica/McMurdo", "Asia/Almaty", "Asia/Baghdad", "Asia/Bangkok", "Asia/Beirut", "Asia/Dhaka", "Asia/Dubai", "Asia/Ho_Chi_Minh", "Asia/Hong_Kong", "Asia/Jakarta", "Asia/Jerusalem", "Asia/Kabul", "Asia/Karachi", "Asia/Kathmandu", "Asia/Kolkata", "Asia/Kuala_Lumpur", "Asia/Manila", "Asia/Riyadh", "Asia/Seoul", "Asia/Shanghai", "Asia/Singapore", "Asia/Taipei", "Asia/Tashkent", "Asia/Tehran", "Asia/Tokyo", "Asia/Yangon", "Asia/Yekaterinburg", "Asia/Yerevan", "Atlantic/Azores", "Atlantic/Cape_Verde", "Atlantic/Reykjavik", "Australia/Adelaide", "Australia/Brisbane", "Australia/Darwin", "Australia/Hobart", "Australia/Melbourne", "Australia/Perth", "Australia/Sydney", "Europe/Amsterdam", "Europe/Athens", "Europe/Belgrade", "Europe/Berlin", "Europe/Brussels", "Europe/Bucharest", "Europe/Budapest", "Europe/Chisinau", "Europe/Copenhagen", "Europe/Dublin", "Europe/Helsinki", "Europe/Istanbul", "Europe/Kyiv", "Europe/Lisbon", "Europe/London", "Europe/Luxembourg", "Europe/Madrid", "Europe/Minsk", "Europe/Moscow", "Europe/Oslo", "Europe/Paris", "Europe/Prague", "Europe/Riga", "Europe/Rome", "Europe/Sofia", "Europe/Stockholm", "Europe/Tallinn", "Europe/Vienna", "Europe/Vilnius", "Europe/Warsaw", "Europe/Zurich", "Pacific/Auckland", "Pacific/Chatham", "Pacific/Fiji", "Pacific/Guam", "Pacific/Honolulu", "Pacific/Midway", "Pacific/Noumea", "Pacific/Pago_Pago", "Pacific/Port_Moresby", "Pacific/Tahiti", "Pacific/Tongatapu"]
    readonly property var _timezoneListWithAuto: {
        var out = [i18n("Auto (detect on save)")];
        return out.concat(_timezoneList);
    }

    function _applyToConfig() {
        if (!_formValid)
            return;
        var lat = _latNum;
        var lon = _lonNum;
        var alt = (mAlt.length > 0 && !isNaN(_altNum)) ? _altNum : 0;
        var name = mName.trim();
        // Empty mTimezone means "Auto" - leave st_timezone unchanged so the
        // existing auto-detect flow on refresh fills it in.
        var tz = mTimezone;

        var locs;
        try {
            locs = JSON.parse(configRoot.st_savedLocations || "[]");
            if (!Array.isArray(locs))
                locs = [];
        } catch (e) {
            locs = [];
        }

        // ── EDIT MODE ─────────────────────────────────────────────────
        // When editing an existing saved location, update that entry in
        // place (preserving its star flag and list position) instead of
        // creating a new _pendingEntry. The entry's lat/lon may also be
        // changed - that's fine, we just overwrite in place.
        if (isEditMode && editingIndex >= 0 && editingIndex < locs.length) {
            var prev = locs[editingIndex] || {};
            var wasActive = Math.abs(configRoot.st_latitude - (prev.lat || 0)) < 0.01 && Math.abs(configRoot.st_longitude - (prev.lon || 0)) < 0.01;
            var updated = {
                name: name,
                lat: lat,
                lon: lon
            };
            if (alt !== 0)
                updated.altitude = alt;
            if (tz && tz.length > 0)
                updated.timezone = tz;
            else if (prev.timezone)
                updated.timezone = prev.timezone;
            if (prev.countryCode)
                updated.countryCode = prev.countryCode;
            if (prev.starred)
                updated.starred = true;
            locs[editingIndex] = updated;
            configRoot.st_savedLocations = JSON.stringify(locs);

            // If the edited entry is the currently-active location, also
            // update the live st_* so KCM Apply syncs it to Plasmoid.
            if (wasActive) {
                configRoot.st_autoDetectLocation = false;
                configRoot.st_locationName = name;
                configRoot.st_latitude = lat;
                configRoot.st_longitude = lon;
                configRoot.st_altitude = alt;
                if (tz && tz.length > 0)
                    configRoot.st_timezone = tz;
            }
            configRoot._pendingEntry = null;
            return;
        }

        // ── ADD-NEW MODE (original behaviour) ─────────────────────────
        var isNew = !locs.some(function (l) {
            return Math.abs(l.lat - lat) < 0.01 && Math.abs(l.lon - lon) < 0.01;
        });

        configRoot.st_autoDetectLocation = false;
        configRoot.st_locationName = name;
        configRoot.st_latitude = lat;
        configRoot.st_longitude = lon;
        configRoot.st_altitude = alt;
        if (tz.length > 0)
            configRoot.st_timezone = tz;

        if (isNew) {
            configRoot._pendingEntry = {
                name: name,
                lat: lat,
                lon: lon,
                altitude: alt,
                timezone: tz.length > 0 ? tz : (configRoot.st_timezone || ""),
                countryCode: configRoot.st_countryCode || ""
            };
        } else {
            configRoot._pendingEntry = null;
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ── Header ──────────────────────────────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            Layout.leftMargin: 4
            Layout.rightMargin: 8
            Layout.bottomMargin: 4
            spacing: 4

            QQC2.Button {
                icon.name: "go-previous"
                text: i18n("Back")
                flat: true
                onClicked: {
                    // Leaving the page exits edit mode so the next "Enter Manually"
                    // starts a fresh "Add Location" flow.
                    manualSubPageRoot.editingIndex = -1;
                    configRoot._goBack();
                }
            }
            QQC2.Label {
                Layout.fillWidth: true
                text: manualSubPageRoot.isEditMode ? i18n("Edit Saved Location") : i18n("Add Location Manually")
                font.bold: true
            }
        }

        // ── Form ────────────────────────────────────────────────────────────
        QQC2.ScrollView {
            id: formScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth

            ColumnLayout {
                width: formScroll.availableWidth
                spacing: Kirigami.Units.largeSpacing

                Kirigami.InlineMessage {
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.largeSpacing
                    Layout.rightMargin: Kirigami.Units.largeSpacing
                    Layout.topMargin: Kirigami.Units.smallSpacing
                    type: Kirigami.MessageType.Information
                    visible: true
                    text: i18n("Need the coordinates for a place? You can look them up at <a href=\"https://www.mapcoordinates.net/\">mapcoordinates.net</a>.")
                    onLinkActivated: Qt.openUrlExternally(link)
                }

                Kirigami.FormLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.largeSpacing
                    Layout.rightMargin: Kirigami.Units.largeSpacing
                    Layout.topMargin: Kirigami.Units.smallSpacing

                    QQC2.TextField {
                        Kirigami.FormData.label: i18n("Location name:")
                        Layout.fillWidth: true
                        Layout.preferredWidth: 320
                        placeholderText: i18n("e.g. Sofia, Bulgaria")
                        text: manualSubPageRoot.mName
                        onTextEdited: manualSubPageRoot.mName = text
                        selectByMouse: true
                    }

                    QQC2.TextField {
                        id: latField
                        Kirigami.FormData.label: i18n("Latitude:")
                        Layout.fillWidth: true
                        Layout.preferredWidth: 320
                        placeholderText: i18n("-90 to 90 (e.g. 42.6977)")
                        text: manualSubPageRoot.mLat
                        onTextEdited: manualSubPageRoot.mLat = text
                        selectByMouse: true
                        inputMethodHints: Qt.ImhFormattedNumbersOnly
                        // Locale-independent: accept both "." and "," as decimal.
                        // The numeric parser (_latNum) normalizes "," → ".".
                        validator: RegularExpressionValidator {
                            regularExpression: /^-?(\d{1,2}([.,]\d{0,7})?)?$/
                        }
                    }

                    QQC2.TextField {
                        id: lonField
                        Kirigami.FormData.label: i18n("Longitude:")
                        Layout.fillWidth: true
                        Layout.preferredWidth: 320
                        placeholderText: i18n("-180 to 180 (e.g. 23.3219)")
                        text: manualSubPageRoot.mLon
                        onTextEdited: manualSubPageRoot.mLon = text
                        selectByMouse: true
                        inputMethodHints: Qt.ImhFormattedNumbersOnly
                        validator: RegularExpressionValidator {
                            regularExpression: /^-?(\d{1,3}([.,]\d{0,7})?)?$/
                        }
                    }

                    QQC2.TextField {
                        id: altField
                        Kirigami.FormData.label: i18n("Altitude (%1):", configRoot.st_altitudeUnit === "ft" ? i18n("feet") : i18n("meters"))
                        Layout.fillWidth: true
                        Layout.preferredWidth: 320
                        placeholderText: i18n("Recommended - e.g. 560")
                        text: manualSubPageRoot.mAlt
                        onTextEdited: manualSubPageRoot.mAlt = text
                        selectByMouse: true
                        inputMethodHints: Qt.ImhDigitsOnly
                        validator: IntValidator {
                            bottom: -500
                            top: 9000
                        }
                    }

                    QQC2.Label {
                        Kirigami.FormData.label: " "
                        Layout.fillWidth: true
                        Layout.preferredWidth: 320
                        wrapMode: Text.WordWrap
                        opacity: 0.7
                        font: Kirigami.Theme.smallFont
                        text: i18n("Altitude is optional, but strongly recommended for accurate forecasts. MET Norway (met.no) uses it to correct temperature and pressure for elevation; leaving it at 0 for a mountain location will return sea-level values.")
                    }

                    QQC2.ComboBox {
                        id: timezoneCombo
                        Kirigami.FormData.label: i18n("Timezone:")
                        Layout.fillWidth: true
                        Layout.preferredWidth: 320
                        editable: true
                        model: manualSubPageRoot._timezoneListWithAuto
                        // Index 0 = "Auto" placeholder → maps to empty mTimezone
                        currentIndex: {
                            if (!manualSubPageRoot.mTimezone || manualSubPageRoot.mTimezone.length === 0)
                                return 0;
                            var idx = manualSubPageRoot._timezoneList.indexOf(manualSubPageRoot.mTimezone);
                            return idx >= 0 ? (idx + 1) : -1;
                        }
                        onActivated: function (index) {
                            manualSubPageRoot.mTimezone = (index <= 0) ? "" : manualSubPageRoot._timezoneList[index - 1];
                        }
                        // Editable: let the user type a custom IANA id
                        onEditTextChanged: {
                            if (!activeFocus)
                                return;
                            var t = editText.trim();
                            if (t.length === 0 || t === manualSubPageRoot._timezoneListWithAuto[0]) {
                                manualSubPageRoot.mTimezone = "";
                            } else if (manualSubPageRoot._timezoneList.indexOf(t) >= 0) {
                                manualSubPageRoot.mTimezone = t;
                            } else {
                                // Accept custom input - user may know a valid IANA id not in our list
                                manualSubPageRoot.mTimezone = t;
                            }
                        }
                    }
                }

                QQC2.Label {
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.largeSpacing
                    Layout.rightMargin: Kirigami.Units.largeSpacing
                    wrapMode: Text.WordWrap
                    opacity: 0.75
                    text: manualSubPageRoot._formValid ? (manualSubPageRoot.isEditMode ? i18n("Changes staged. Click the main Apply button to save.") : i18n("Location staged. Click the main Apply button to save.")) : i18n("Enter a location name and valid coordinates, then click the main Apply button.")
                }
            }
        } // ScrollView
    } // ColumnLayout (page layout)
}
