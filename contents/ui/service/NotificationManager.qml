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
 * NotificationManager.qml - every desktop notification of the widget
 *
 * Was part of main.qml; moved here unchanged except for the scope it used to inherit:
 *   weatherRoot   main.qml's root (was bare: dailyData, weatherAlerts, tempValue(), isNightTime(), ...)
 *   manager       this item (was `root` in main.qml)
 *
 * Covers the alert notifications (dismiss / postpone / repeat / sound), the rain, snow, UV and space-weather
 * heads-ups and the today / tomorrow summaries, together with the state they persist.  main.qml owns one
 * instance (`notifier`) and calls _evaluateNotifications() when its data changes.
 */
import QtQuick
import org.kde.plasma.plasmoid
import "../js/core/weather.js" as W
import "../js/core/debug.js" as Dbg
import org.kde.notification

Item {
    id: manager
    required property var weatherRoot

    // Per-alert notification state, keyed by alert fingerprint (identity -
    // not location), so dismiss/postpone survive switching locations:
    //   fingerprint -> { dismissed: bool, nextDueMs: number, expiresMs: number }
    // Persisted to Plasmoid.configuration.alertNotificationState.
    property var _alertNotificationState: ({})
    // The fingerprint of the alert currently shown in weatherAlertNotification -
    // lets the Dismiss/Postpone actions know which entry to update.
    property string _activeAlertNotificationFingerprint: ""
    property var _notificationSentKeys: ({})
    // Keys older than this are pruned when persisting, so the stored map can't
    // grow without bound (e.g. time-based rain keys). 3 days covers "today" +
    // a buffer across DST / timezone shifts.
    readonly property int _notificationSentKeyMaxAgeMs: 3 * 24 * 60 * 60 * 1000
    property var _notificationHourlyWindow: []
    property int _notificationHourlyReqId: 0
    property real _notificationHourlyLastFetchMs: 0
    // Which provider the notification rain window was last fetched from. main.qml compares it with the
    // provider in use when a refresh finishes, to decide whether the window has to be re-fetched at once.
    property string _notificationHourlyProvUsed: ""

    // Each notification category gets its own Notification instance.
    // QML's Notification.sendEvent() updates the *same* underlying
    // notification (by id) on repeat calls rather than creating a new one -
    // sharing one instance across categories meant that when several were
    // due in the same evaluator tick, each sendEvent() silently replaced the
    // previous category's still-in-flight notification, so only the last
    // one evaluated (space weather) ever appeared on screen.
    Notification {
        id: todayNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: tomorrowNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: rainNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: uvNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }
    Notification {
        id: spaceWeatherNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }

    // Dedicated notification for weather alerts. When repeat is enabled it stays
    // open (no auto-timeout) and offers Dismiss / Postpone actions. When repeat is
    // disabled it is shown once as a normal auto-closing notification with no actions.
    Notification {
        id: weatherAlertNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: manager._alertNotificationRepeatEnabled() ? (Notification.Persistent | Notification.SkipGrouping | Notification.DefaultEvent) : (Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent)

        actions: manager._alertNotificationRepeatEnabled() ? [dismissAlertAction, postponeAlertAction] : []

        // Stop the alert sound whenever this notification goes away, no
        // matter how: Dismiss, Postpone, the notification's own close (×)
        // button, or - when repeat is disabled - CloseOnTimeout. Without
        // this, a long custom sound file (a multi-minute song, say) just
        // keeps playing after the notification itself is gone, since
        // nothing was ever telling the alert sound player to stop.
        onClosed: alertSoundLoader.stop()
    }

    // One-time, non-critical heads-up for an alert that hasn't started yet.
    // Separate instance from weatherAlertNotification (see comment above) so
    // it can't clobber, or be clobbered by, an in-flight active-alert
    // notification due in the same evaluator tick. Always auto-closing with
    // no actions - there is nothing to dismiss/postpone before it's active.
    Notification {
        id: upcomingAlertNotification
        componentName: "plasma_workspace"
        eventId: "notification"
        iconName: _bundledAlertIcon("storm-warning")
        flags: Notification.CloseOnTimeout | Notification.SkipGrouping | Notification.DefaultEvent
    }

    // Plays the (optional, per-severity) alert sound. A dedicated player
    // rather than relying on the desktop notification's own sound handling -
    // componentName is deliberately the generic "plasma_workspace" above (see
    // the comment further up), which has no per-severity concept, so a custom
    // sound choice has to be played by the applet itself.
    //
    // MediaPlayer, not SoundEffect: QSoundEffect only decodes uncompressed
    // WAV/PCM on Linux - mp3/ogg/etc. silently fail to play regardless of
    // which Qt Multimedia backend is installed (this is a hard limitation of
    // QSoundEffect itself, not a missing-codec/missing-package issue). Since
    // users can pick literally any audio file in the config UI, MediaPlayer
    // is the type that actually honours that - it decodes whatever the
    // installed FFmpeg/GStreamer backend supports, which in practice is
    // everything. `source` is set right before each play() call in
    // _playAlertSound() rather than bound, since the user can change the
    // sound file at any time in the config UI.
    //
    // Alert sounds are played by components/AlertSoundPlayer.qml, which hands
    // the file to an external player (pw-play/paplay) instead of using
    // QtMultimedia, so no multimedia backend is ever initialised inside
    // plasmashell. Loaded on first use.
    Loader {
        id: alertSoundLoader
        visible: false
        active: false
        asynchronous: false
        source: Qt.resolvedUrl("../components/AlertSoundPlayer.qml")

        function play(url) {
            active = true;          // synchronous load -> item is ready below
            if (item)
                item.playUrl(url);
        }
        function stop() {
            if (item)
                item.stop();
        }
    }

    Connections {
        target: alertSoundLoader.item
        function onFailed(message) {
            Dbg.warn("Alert sound", "alert sound failed to play:", message);
        }
    }

    NotificationAction {
        id: dismissAlertAction
        label: i18n("Dismiss")
        onActivated: manager._dismissAlertNotification()
    }

    NotificationAction {
        id: postponeAlertAction
        // No fixed "%1 min" label: the actual postpone delay is computed
        // per-alert (halfway to its expiry, capped by the repeat-interval
        // setting), so a static minute count here would often be wrong.
        label: i18n("Postpone")
        onActivated: manager._postponeAlertNotification()
    }

    /** Normalizes an alert's awareness type to one of the configurable types
     *  (folds rain-flood 12 → rain 10; everything unknown → 10/rain is NOT assumed,
     *  unknown stays 0 and is treated as always-allowed with the global interval). */
    function _alertConfigType(awarenessType) {
        var t = parseInt(awarenessType, 10);
        if (isNaN(t))
            return 0;
        if (t === 12)
            return 10;   // rain-flood → rain
        return t;
    }

    /** Default repeat interval (minutes) for alert types that haven't set
     *  their own - there is no global "Repeat reminder every" setting anymore;
     *  each alert type carries its own interval. */
    readonly property int _defaultAlertRepeatMinutes: 30

    /** Parsed JSON map: awareness type → { enabled, minutes }. */
    property var _alertTypeSettings: ({})
    function _loadAlertTypeSettings() {
        try {
            var o = JSON.parse(Plasmoid.configuration.alertNotificationsTypeSettings || "{}");
            _alertTypeSettings = (o && typeof o === "object") ? o : ({});
        } catch (e) {
            _alertTypeSettings = ({});
        }
    }

    /** Whether the given alert's type is enabled for notifications.
     *  Unknown types (0) and types with no stored setting default to enabled. */
    function _alertTypeEnabled(awarenessType) {
        var t = _alertConfigType(awarenessType);
        if (t === 0)
            return true;
        var s = _alertTypeSettings[t];
        if (!s || s.enabled === undefined)
            return true;
        return s.enabled === true;
    }

    /** Per-type repeat interval in minutes, falling back to the default. */
    function _alertTypeRepeatMinutes(awarenessType) {
        var t = _alertConfigType(awarenessType);
        var s = (t !== 0) ? _alertTypeSettings[t] : null;
        var m = (s && s.minutes !== undefined) ? parseInt(s.minutes, 10) : NaN;
        if (isNaN(m))
            m = _defaultAlertRepeatMinutes;
        return Math.max(1, Math.min(720, m));
    }

    function _resetAlertNotificationState() {
        _alertNotificationState = ({});
        Plasmoid.configuration.alertNotificationState = "{}";
    }

    /** Marks a once-per-day key as already sent (without actually sending a
     *  notification) - used when a category is toggled back on, so it stays
     *  silent for today/now instead of immediately firing, and only resumes
     *  notifying from its next natural occurrence (e.g. tomorrow). */
    function _markNotificationSentKey(key) {
        _notificationSentKeys[key] = Date.now();
        _persistNotificationSentKeys();
    }

    // Rain notifications are keyed by a dynamically-computed upcoming event
    // timestamp (no stable per-day key to pre-mark), so re-arming uses a
    // one-shot suppression flag instead: skip exactly the first evaluation
    // right after enabling, then resume normal firing.
    property bool _suppressRainNotificationOnce: false
    property bool _suppressSnowNotificationOnce: false

    function _notificationTimeToMinutes(raw, fallback) {
        var s = (raw || "").trim();
        var m = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(s);
        if (!m)
            return fallback;
        return parseInt(m[1], 10) * 60 + parseInt(m[2], 10);
    }

    function _notificationTypeEnabled(type) {
        switch (type) {
        case "alerts":
            return Plasmoid.configuration.alertNotificationsEnabled === true;
        case "today":
            return Plasmoid.configuration.notificationTodayEnabled === true;
        case "tomorrow":
            return Plasmoid.configuration.notificationTomorrowEnabled === true;
        case "rain":
            return Plasmoid.configuration.notificationRainEnabled === true;
        case "snow":
            return Plasmoid.configuration.notificationSnowEnabled === true;
        case "uv":
            return Plasmoid.configuration.notificationUvEnabled === true;
        case "space":
            return Plasmoid.configuration.notificationSpaceWeatherEnabled === true;
        default:
            return false;
        }
    }

    /** Allows a once-per-day notification any time at/after timeStr (and before midnight).
     *  The actual once-per-day limit is enforced by _sendNotificationOnce's per-day key,
     *  so a missed evaluator tick around the scheduled time (e.g. plasmashell restart,
     *  suspend) doesn't skip the notification entirely for that day. */
    function _dailyTimeAllows(timeStr, now) {
        var t = _notificationTimeToMinutes(timeStr, 8 * 60);
        var nowM = now.getHours() * 60 + now.getMinutes();
        return nowM >= t;
    }

    /** True when the alert is a routine/exercise/test message rather than a
     *  genuine warning. Structured provider fields are checked first (CAP
     *  `status`/`msgType`/`scope`, event codes such as the US EAS tests RWT/RMT/
     *  NPT/DMO/ADR, MeteoAlarm-style flags); the title is only a last-resort
     *  fallback for providers that don't pass those fields through. */
    function _isTestAlert(a) {
        if (!a)
            return false;
        function norm(v) {
            return (v === undefined || v === null) ? "" : String(v).trim().toLowerCase();
        }

        // 1. Explicit boolean flags, if a parser sets one.
        if (a.isTest === true || a.test === true)
            return true;

        // 2. CAP status / message type: "Test" and "Exercise" are never real warnings.
        var status = norm(a.status);
        if (status === "test" || status === "exercise" || status === "draft")
            return true;
        var msgType = norm(a.messageType || a.msgType);
        if (msgType === "test")
            return true;
        // CAP scope "Private"/"Restricted" is used for internal exercises.
        var scope = norm(a.scope);
        if (scope === "private" || scope === "restricted")
            return true;

        // 3. Event code (EAS/SAME-style test codes).
        var codes = [a.eventCode, a.code, a.event_code, a.sameCode];
        for (var i = 0; i < codes.length; i++) {
            var c = norm(codes[i]);
            if (c === "rwt" || c === "rmt" || c === "npt" || c === "dmo" || c === "adr" || c === "tst")
                return true;
        }

        // 4. Title fallback: whole-phrase match on the event/headline text,
        //    so e.g. "Required Weekly Test" or "Monthly Test of the Alert
        //    System" are caught, while real warnings that merely contain the
        //    word "test" somewhere are not (the phrase needs a routine-test
        //    shape, not just the word).
        var titles = [a.event, a.displayName, a.headline];
        var testRe = /\b(required\s+(weekly|monthly|annual)\s+test|(weekly|monthly|routine|national|periodic|scheduled)\s+(test|exercise|drill)|test\s+(alert|message|warning)|(alert|warning|emergency)\s+system\s+test|this\s+is\s+a\s+test|test\s+of\s+the\s+\w+(\s+\w+){0,3}\s+(system|network))\b/i;
        for (var j = 0; j < titles.length; j++) {
            var t = norm(titles[j]);
            if (t.length > 0 && testRe.test(t))
                return true;
        }
        return false;
    }

    /** Whether test/exercise alerts should be delivered at all (default: no). */
    function _alertTestsAllowed() {
        return Plasmoid.configuration.alertNotificationsIncludeTests === true;
    }

    function _alertColorAllowed(color, severity) {
        var c = (color || "").toLowerCase();
        var s = (severity || "").toLowerCase();
        // Extreme is its own "purple" tier - the parsers map it to color "red",
        // so distinguish it by severity here. When the purple switch is absent
        // (older config), fall through to the red switch so extreme alerts are
        // never silently dropped.
        if (s === "extreme" && Plasmoid.configuration.alertNotificationsPurpleEnabled !== undefined)
            return Plasmoid.configuration.alertNotificationsPurpleEnabled === true;
        if (c === "red")
            return Plasmoid.configuration.alertNotificationsRedEnabled === true;
        if (c === "orange")
            return Plasmoid.configuration.alertNotificationsOrangeEnabled === true;
        if (c === "yellow")
            return Plasmoid.configuration.alertNotificationsYellowEnabled === true;
        return true;
    }

    /** Whether the given alert's severity has its sound switch on. Callers
     *  are expected to have already run the alert through _alertColorAllowed()
     *  (the notification-visibility gate) - this only adds the separate,
     *  narrower "and also play a sound" gate on top, so it doesn't repeat
     *  the legacy minSeverity fallback that function has. Extreme is
     *  distinguished from Severe the same way as above: both map to color
     *  "red", so severity (not color) decides the purple case. */
    function _alertSoundAllowed(color, severity) {
        var c = (color || "").toLowerCase();
        var s = (severity || "").toLowerCase();
        if (s === "extreme")
            return Plasmoid.configuration.alertNotificationsSoundPurpleEnabled === true;
        if (c === "red")
            return Plasmoid.configuration.alertNotificationsSoundRedEnabled === true;
        if (c === "orange")
            return Plasmoid.configuration.alertNotificationsSoundOrangeEnabled === true;
        if (c === "yellow")
            return Plasmoid.configuration.alertNotificationsSoundYellowEnabled === true;
        return false;
    }

    /** Fallback alert sound when the user hasn't chosen one: a short siren
     *  bundled with the widget at contents/sounds/alert-default.ogg (a
     *  sibling of contents/icons/ - same package layout _iconsBaseDir below
     *  relies on), so it doesn't depend on any system sound theme being
     *  installed. MediaPlayer (unlike SoundEffect) decodes Ogg fine - see
     *  the MediaPlayer comment above. If this file is ever missing/
     *  unreadable, playback just fails silently (see the
     *  Connections on alertSoundLoader) - the notification itself is unaffected either way,
     *  since it's sent independently via KNotification. Keep this filename
     *  in sync with defaultAlertSoundUrl in configNotifications.qml, which
     *  uses the same bundled file for its "Test" button's fallback. */
    function _defaultAlertSoundUrl() {
        return Qt.resolvedUrl("../../sounds/alert-default.ogg");
    }

    /** Plays the alert sound for a single alert, if its severity has sound
     *  enabled. Only called for the main/active alert notification - the
     *  "upcoming" heads-up is deliberately silent (see its own comment). */
    function _playAlertSound(alert) {
        // A routine test must never sound the siren, even if the user opted in
        // to seeing test notifications.
        if (_isTestAlert(alert))
            return;
        if (!_alertSoundAllowed(alert.color, alert.severity))
            return;
        var file = Plasmoid.configuration.alertNotificationsSoundFile || "";
        alertSoundLoader.play(file.length > 0 ? file : _defaultAlertSoundUrl());
    }

    function _isAlertActiveNow(a, now) {
        var onset = a && a.onset ? new Date(a.onset) : null;
        var expires = a && a.expires ? new Date(a.expires) : null;
        return (!onset || onset <= now) && (!expires || expires >= now);
    }

    function _alertFingerprint(a) {
        var name = (a.displayName || a.headline || "").trim().toLowerCase();
        var src = (a.source || "").trim().toLowerCase();
        var onset = a.onset || "";
        var expires = a.expires || "";
        return [name, src, onset, expires].join("|");
    }

    /** Whether the persistent alert notification should repeat (and offer
     *  Dismiss/Postpone). When false, each alert is shown exactly once. */
    function _alertNotificationRepeatEnabled() {
        return Plasmoid.configuration.alertNotificationsRepeatEnabled !== false;
    }

    /** Looks up (or lazily creates) the per-alert state entry for a fingerprint. */
    function _alertEntry(fingerprint) {
        var entry = _alertNotificationState[fingerprint];
        if (!entry) {
            entry = {
                dismissed: false,
                nextDueMs: 0,
                expiresMs: 0
            };
            _alertNotificationState[fingerprint] = entry;
        }
        return entry;
    }

    function _dismissAlertNotification() {
        if (!_activeAlertNotificationFingerprint)
            return;
        var entry = _alertEntry(_activeAlertNotificationFingerprint);
        entry.dismissed = true;
        _persistAlertNotificationState();
    }

    /** Postpone duration: halfway between now and the alert's expiry, capped
     *  by the alert type's own repeat interval as a maximum - so a multi-day
     *  alert doesn't go silent for absurdly long, but a soon-to-expire alert
     *  gets a shorter, more relevant snooze instead of always waiting the
     *  full repeat interval. */
    function _alertPostponeMs(expiresMs, awarenessType) {
        var maxMs = _alertTypeRepeatMinutes(awarenessType) * 60000;
        if (!expiresMs)
            return maxMs;
        var untilExpiry = expiresMs - Date.now();
        if (untilExpiry <= 0)
            return maxMs;
        return Math.min(maxMs, Math.max(60000, Math.round(untilExpiry / 2)));
    }

    function _postponeAlertNotification() {
        if (!_activeAlertNotificationFingerprint)
            return;
        var entry = _alertEntry(_activeAlertNotificationFingerprint);
        entry.dismissed = false;
        entry.nextDueMs = Date.now() + _alertPostponeMs(entry.expiresMs, entry.awarenessType);
        _persistAlertNotificationState();
    }

    function _formatAlertTimestamp(raw) {
        if (!raw)
            return "";
        var d = new Date(raw);
        if (isNaN(d.getTime()))
            return "";
        return weatherRoot.formatDateObj(d, true) + " " + weatherRoot.formatTimeObj(d);
    }

    /** "<onset> - <expires>" / "until <expires>" / "from <onset>" / "". */
    function _alertEffectiveRangeText(a) {
        var onset = _formatAlertTimestamp(a.onset || a.effective);
        var expires = _formatAlertTimestamp(a.expires);
        if (onset && expires)
            return onset + " - " + expires;
        if (onset)
            return i18n("from %1", onset);
        if (expires)
            return i18n("until %1", expires);
        return "";
    }

    /** Notification title: "<Location>, <Region>" (region from the alert area, if known). */
    function _alertNotificationTitle(a, location) {
        var loc = (location || "").trim();
        if (loc.length === 0)
            loc = i18n("your location");
        var region = (a.area || "").trim();
        return region.length > 0 ? (loc + ", " + region) : loc;
    }

    /** Escapes HTML-significant characters so alert text can't break the
     *  notification body's <b> markup. */
    function _escapeHtml(s) {
        return (s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }

    /** Maps an alert severity/color to a colored-circle emoji - KDE notification
     *  bodies strip <font color>, but emoji glyphs keep their own color.
     *  Extreme gets its own purple marker so it's visually distinct from
     *  Severe (both of which the parsers map to color "red"). */
    function _alertSeverityEmoji(color, severity) {
        var s = (severity || "").toLowerCase();
        if (s === "extreme")
            return "🟣"; // 🟣 purple - Extreme
        var c = (color || "").toLowerCase();
        if (c === "red")
            return "🔴"; // 🔴
        if (c === "orange")
            return "🟠"; // 🟠
        if (c === "yellow")
            return "🟡"; // 🟡
        return "";
    }

    /** Translatable, uppercased severity label. Maps the CAP severity enum
     *  (Extreme/Severe/Moderate/Minor/Unknown) and the color fallbacks
     *  (red/orange/yellow/green) to localized strings; unknown values fall
     *  back to the raw string, uppercased. */
    function _alertSeverityLabel(severity) {
        var s = (severity || "").trim().toLowerCase();
        switch (s) {
        case "extreme":
            return i18nc("Alert severity", "EXTREME");
        case "severe":
        case "red":
            return i18nc("Alert severity", "SEVERE");
        case "moderate":
        case "orange":
            return i18nc("Alert severity", "MODERATE");
        case "minor":
        case "yellow":
            return i18nc("Alert severity", "MINOR");
        case "unknown":
            return i18nc("Alert severity", "UNKNOWN");
        case "green":
            return i18nc("Alert severity", "MINIMAL");
        }
        return (severity || "").toUpperCase();
    }

    /** Notification body: severity, headline, effective range, instruction, provider. */
    function _alertNotificationBody(a) {
        var lines = [];
        var severity = (a.severity || a.color || "").trim();
        var emoji = _alertSeverityEmoji(a.color, a.severity);
        if (severity.length > 0) {
            var marker = emoji.length > 0 ? (emoji + " ") : "";
            lines.push(i18n("<b>Severity:</b> %1%2", marker, _escapeHtml(_alertSeverityLabel(severity))));
        }
        lines.push(i18n("<b>Headline:</b> %1", _escapeHtml(a.displayName || a.headline || i18n("Weather alert"))));
        var range = _alertEffectiveRangeText(a);
        if (range.length > 0)
            lines.push(i18n("<b>Effective:</b> %1", range));
        var instruction = (a.instruction || "").trim();
        if (instruction.length > 0)
            lines.push(i18n("<b>Instruction:</b> %1", _escapeHtml(instruction)));
        var provider = (a.senderName || a.source || "").trim();
        if (provider.length > 0)
            lines.push(i18n("<b>Provider:</b> %1", _escapeHtml(provider)));
        return lines.join("\n");
    }

    /** Builds an absolute file path to a bundled flat-color weather icon. */
    function _bundledAlertIcon(stem) {
        return weatherRoot._iconsBaseDir + "flat-color/wi-" + stem + ".svg";
    }

    /**
     * Picks an icon for the alert notification matching the alert's weather
     * type. Rain, snow/ice, fog and thunderstorm use the KDE icon theme's
     * native weather icons; the remaining types use the bundled flat-color
     * icon set, falling back to a generic storm-warning icon when unknown.
     */
    function _alertNotificationIconName(a) {
        switch (a.awarenessType) {
        case 2:                                         // snow/ice
        case 9:
            return "weather-snow";                 // avalanche
        case 3:
            return "weather-storm";                // thunderstorm
        case 4:
            return "weather-fog";                  // fog
        case 10:
        case 12:
            return "weather-showers";              // rain / rain-flood
        }
        var stem = "storm-warning";
        switch (a.awarenessType) {
        case 1:
            stem = "strong-wind";
            break;          // wind
        case 5:
            stem = "hot";
            break;                  // high temperature
        case 6:
            stem = "snowflake-cold";
            break;       // low temperature
        case 7:
            stem = "small-craft-advisory";
            break; // coastal event
        case 8:
            stem = "fire";
            break;                 // forest fire
        case 11:
            stem = "flood";
            break;                // flooding
        }
        return _bundledAlertIcon(stem);
    }

    /** Sends (or refreshes) the persistent weather-alert notification for a
     *  single alert, and plays the alert sound if its severity has one enabled. */
    function _sendAlertNotification(alert) {
        var location = (weatherRoot._locName() || "").trim();
        _activeAlertNotificationFingerprint = _alertFingerprint(alert);
        weatherAlertNotification.title = _alertNotificationTitle(alert, location);
        weatherAlertNotification.text = _alertNotificationBody(alert);
        weatherAlertNotification.iconName = _alertNotificationIconName(alert);
        if (Plasmoid.configuration.alertNotificationsCriticalEnabled) {
            weatherAlertNotification.urgency = Notification.CriticalUrgency;
        } else {
            var p = weatherRoot.alertColorPriority(alert.color);
            weatherAlertNotification.urgency = (p >= 3) ? Notification.HighUrgency : (p >= 2) ? Notification.NormalUrgency : Notification.LowUrgency;
        }
        weatherAlertNotification.sendEvent();
        _playAlertSound(alert);
    }

    /** Body text for the upcoming-alert heads-up: same shape as
     *  _alertNotificationBody but "Starts:" instead of "Effective:", since
     *  the alert hasn't begun yet - and no Instruction line (advice like
     *  "avoid travel" doesn't apply until the alert is actually active). */
    function _upcomingAlertNotificationBody(a) {
        var lines = [];
        var severity = (a.severity || a.color || "").trim();
        var emoji = _alertSeverityEmoji(a.color, a.severity);
        if (severity.length > 0) {
            var marker = emoji.length > 0 ? (emoji + " ") : "";
            lines.push(i18n("<b>Severity:</b> %1%2", marker, _escapeHtml(_alertSeverityLabel(severity))));
        }
        lines.push(i18n("<b>Headline:</b> %1", _escapeHtml(a.displayName || a.headline || i18n("Weather alert"))));
        var starts = _formatAlertTimestamp(a.onset);
        if (starts.length > 0)
            lines.push(i18n("<b>Starts:</b> %1", starts));
        var provider = (a.senderName || a.source || "").trim();
        if (provider.length > 0)
            lines.push(i18n("<b>Provider:</b> %1", _escapeHtml(provider)));
        return lines.join("\n");
    }

    /** Sends the single, non-critical "this alert hasn't started yet" heads-up. */
    function _sendUpcomingAlertNotification(alert) {
        var location = (weatherRoot._locName() || "").trim();
        upcomingAlertNotification.title = i18n("Upcoming: %1", _alertNotificationTitle(alert, location));
        upcomingAlertNotification.text = _upcomingAlertNotificationBody(alert);
        upcomingAlertNotification.iconName = _alertNotificationIconName(alert);
        // Deliberately never Critical, regardless of the severity/critical
        // setting - this is an informational heads-up, not an active hazard.
        var p = weatherRoot.alertColorPriority(alert.color);
        upcomingAlertNotification.urgency = (p >= 2) ? Notification.NormalUrgency : Notification.LowUrgency;
        upcomingAlertNotification.sendEvent();
    }

    /** Picks the dedicated Notification instance for a dedup key's category,
     *  so simultaneously-due notifications don't clobber each other (see the
     *  comment above the Notification declarations). */
    function _notificationObjectForKey(key) {
        if (key.indexOf("today:") === 0)
            return todayNotification;
        if (key.indexOf("tomorrow:") === 0)
            return tomorrowNotification;
        if (key.indexOf("rain-") === 0)
            return rainNotification;
        if (key.indexOf("uv-") === 0)
            return uvNotification;
        if (key.indexOf("space-") === 0)
            return spaceWeatherNotification;
        return todayNotification;
    }

    function _sendNotification(title, text, urgency, iconName, notificationObj) {
        var n = notificationObj || todayNotification;
        Dbg.log("Notifications", "sending desktop notification: \"" + title + "\" (urgency " + urgency + ")");
        n.title = title;
        n.text = text;
        n.urgency = urgency;
        n.iconName = iconName || _bundledAlertIcon("storm-warning");
        n.sendEvent();
    }

    function _sendNotificationOnce(key, title, text, urgency, iconName) {
        var notificationObj = _notificationObjectForKey(key);
        if (!key || key.length === 0) {
            _sendNotification(title, text, urgency, iconName, notificationObj);
            return true;
        }
        if (_notificationSentKeys[key])
            return false;
        _notificationSentKeys[key] = Date.now();
        _persistNotificationSentKeys();
        _sendNotification(title, text, urgency, iconName, notificationObj);
        return true;
    }

    /** Load the persisted once-per-day keys so dedup survives a plasmashell restart. */
    function _loadNotificationSentKeys() {
        try {
            var o = JSON.parse(Plasmoid.configuration.notificationSentKeys || "{}");
            _notificationSentKeys = (o && typeof o === "object") ? o : ({});
        } catch (e) {
            _notificationSentKeys = ({});
        }
    }

    /** Load the persisted per-alert dismiss/postpone state so it survives a restart. */
    function _loadAlertNotificationState() {
        try {
            var o = JSON.parse(Plasmoid.configuration.alertNotificationState || "{}");
            _alertNotificationState = (o && typeof o === "object") ? o : ({});
        } catch (e) {
            _alertNotificationState = ({});
        }
    }

    /** Drop entries for alerts that have expired, then write the map back to config. */
    function _persistAlertNotificationState() {
        var now = Date.now();
        var pruned = {};
        for (var k in _alertNotificationState) {
            if (!_alertNotificationState.hasOwnProperty(k))
                continue;
            var entry = _alertNotificationState[k];
            if (!entry.expiresMs || entry.expiresMs >= now)
                pruned[k] = entry;
        }
        _alertNotificationState = pruned;
        Plasmoid.configuration.alertNotificationState = JSON.stringify(pruned);
    }

    /** Prune stale keys, then write the map back to config. */
    function _persistNotificationSentKeys() {
        var cutoff = Date.now() - _notificationSentKeyMaxAgeMs;
        var pruned = {};
        for (var k in _notificationSentKeys) {
            if (_notificationSentKeys.hasOwnProperty(k) && _notificationSentKeys[k] >= cutoff)
                pruned[k] = _notificationSentKeys[k];
        }
        _notificationSentKeys = pruned;
        Plasmoid.configuration.notificationSentKeys = JSON.stringify(pruned);
    }

    /**
     * Weather-alert notifications fire whenever a new alert becomes active
     * (no day/time schedule - alerts are checked on every weather refresh,
     * which polls every refreshIntervalMinutes). While an alert remains
     * active, the notification repeats every per-type interval
     * (_alertTypeRepeatMinutes, default 30) until the user dismisses it (no
     * repeat until a new alert appears) or postpones it (repeats again after
     * the postpone interval).
     *
     * State is tracked per alert *identity* (fingerprint: name+source+
     * onset+expires), not per location - so dismissing/postponing an alert
     * sticks even if the user switches to a different location and back
     * (or to a different location under the same regional warning).
     */
    function _processAlertNotifications(now) {
        if (!Plasmoid.configuration.alertNotificationsEnabled) {
            _resetAlertNotificationState();
            return;
        }

        var alerts = weatherRoot.weatherAlerts || [];
        if (alerts.length === 0)
            return;

        var nowMs = now.getTime();
        var repeatEnabled = _alertNotificationRepeatEnabled();
        var upcomingEnabled = Plasmoid.configuration.alertNotificationsUpcomingEnabled !== false;
        var didChange = false;

        for (var i = 0; i < alerts.length; i++) {
            var a = alerts[i];
            // Routine tests (e.g. "Required Weekly Test") are skipped unless the
            // user explicitly opted in. Checked first: they usually arrive as
            // "unknown" type/severity, which the filters below deliberately let
            // through.
            if (!_alertTestsAllowed() && _isTestAlert(a))
                continue;
            if (!_alertColorAllowed(a.color, a.severity))
                continue;
            if (!_alertTypeEnabled(a.awarenessType))
                continue;

            // Entry is created here (not inside the "active" branch below) so
            // upcomingNotified survives the whole not-yet-active period, right
            // up until the alert actually starts.
            var fp = _alertFingerprint(a);
            var entry = _alertNotificationState[fp];
            if (!entry) {
                entry = {
                    dismissed: false,
                    nextDueMs: 0,
                    expiresMs: 0,
                    shownOnce: false,
                    awarenessType: 0,
                    upcomingNotified: false
                };
                _alertNotificationState[fp] = entry;
                didChange = true;
            }
            // Keep the expiry fresh so pruning drops it once it truly expires.
            var expMs = a.expires ? new Date(a.expires).getTime() : 0;
            if (expMs !== entry.expiresMs) {
                entry.expiresMs = expMs;
                didChange = true;
            }
            // Track the type so Postpone can use the per-type interval as its cap.
            var awType = parseInt(a.awarenessType, 10) || 0;
            if (awType !== entry.awarenessType) {
                entry.awarenessType = awType;
                didChange = true;
            }

            if (!_isAlertActiveNow(a, now)) {
                // Not started yet - a single, non-critical heads-up, once.
                if (upcomingEnabled && !entry.upcomingNotified && a.onset && new Date(a.onset) > now) {
                    _sendUpcomingAlertNotification(a);
                    entry.upcomingNotified = true;
                    didChange = true;
                }
                continue;
            }

            var isNewAlert = !entry.shownOnce;
            if (isNewAlert) {
                _sendAlertNotification(a);
                entry.shownOnce = true;
                entry.nextDueMs = nowMs + _alertTypeRepeatMinutes(a.awarenessType) * 60000;
                didChange = true;
                continue;
            }

            // Repeat disabled: alert was already shown once; never re-fire while
            // it stays active (the user only wants a single, button-less alert).
            if (!repeatEnabled)
                continue;

            if (entry.dismissed)
                continue;

            if (nowMs >= entry.nextDueMs) {
                _sendAlertNotification(a);
                entry.nextDueMs = nowMs + _alertTypeRepeatMinutes(a.awarenessType) * 60000;
                didChange = true;
            }
        }

        if (didChange)
            _persistAlertNotificationState();
    }

    /** Lowercases the first character, for mid-sentence use (e.g. "Overcast" -> "overcast"). */
    function _lowercaseFirst(s) {
        if (!s || s.length === 0)
            return s;
        return s.charAt(0).toLowerCase() + s.slice(1);
    }

    /** "<Day> there will be <condition> with a low of <min> and a high of <max>." */
    function _highLowSummary(dayLabel, condition, d) {
        var hi = weatherRoot.tempValue(d.maxC);
        var lo = weatherRoot.tempValue(d.minC);
        return i18n("%1 there will be %2 with a low of %3 and a high of %4.", dayLabel, _lowercaseFirst(condition), lo, hi);
    }

    function _processTodayNotification(now) {
        if (!_notificationTypeEnabled("today"))
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationTodayTime, now))
            return;
        if (!weatherRoot.dailyData || weatherRoot.dailyData.length === 0)
            return;
        var d = weatherRoot.dailyData[0];
        var location = (weatherRoot._locName() || "").trim() || i18n("your location");
        var condition = weatherRoot.weatherCodeToText(d.code);
        var msg = _highLowSummary(i18n("Today"), condition, d);
        var title = i18n("%1 - Today", location);
        var icon = W.weatherCodeToIcon(d.code, weatherRoot.isNightTime());
        var dateKey = d.dateStr || Qt.formatDate(now, "yyyy-MM-dd");
        _sendNotificationOnce("today:" + dateKey, title, msg, Notification.NormalUrgency, icon);
    }

    function _conditionPriority(code) {
        code = W.wmoCanonicalCode(code);
        if (code === 95 || code === 96 || code === 97 || code === 98 || code === 99)
            return 6; // thunderstorm
        if (code === 19)
            return 6; // funnel cloud / tornado
        if ((code >= 71 && code <= 86) || code === 36 || code === 38 || code === 39)
            return 5;                  // snow / snow showers / blowing snow
        if ((code >= 51 && code <= 69) || (code >= 80 && code <= 90))
            return 4; // drizzle/rain/sleet/showers/hail
        if (code === 4 || code === 5 || code === 6 || code === 7 || code === 9 || code === 10 || code === 45 || code === 48)
            return 3;                // fog / mist / haze / smoke / dust
        if (code === 3)
            return 2;
        if (code === 2)
            return 1;
        return 0;
    }

    function _conditionPhrase(code) {
        code = W.wmoCanonicalCode(code);
        if (code === 96 || code === 99)
            return i18n("showers and thunderstorms");
        if (code === 95 || code === 97)
            return i18n("thunderstorms");
        if (code === 98)
            return i18n("a thunderstorm with dust storm");
        if (code === 13)
            return i18n("lightning");
        if (code === 19)
            return i18n("a funnel cloud or tornado");
        if (code === 18)
            return i18n("squalls");
        if (code === 85 || code === 86)
            return i18n("snow showers");
        if (code === 83 || code === 84)
            return i18n("rain and snow showers");
        if (code === 68 || code === 69)
            return i18n("rain and snow");
        if (code === 38 || code === 39)
            return i18n("blowing snow");
        if (code === 36)
            return i18n("drifting snow");
        if (code === 76 || code === 78)
            return i18n("ice crystals");
        if ((code >= 71 && code <= 77))
            return i18n("snow");
        if (code >= 80 && code <= 82)
            return i18n("showers");
        if (code === 14)
            return i18n("distant precipitation");
        if (code === 56 || code === 57 || code === 66 || code === 67)
            return i18n("freezing rain");
        if (code === 79)
            return i18n("ice pellets");
        if (code === 87 || code === 88)
            return i18n("snow pellet showers");
        if (code === 89 || code === 90)
            return i18n("hail");
        if (code === 6)
            return i18n("dust haze");
        if (code === 7 || code === 9)
            return i18n("dust or sand storms");
        if (code >= 61 && code <= 65)
            return i18n("rain");
        if (code === 51 || code === 53 || code === 55)
            return i18n("drizzle");
        if (code === 4)
            return i18n("smoke");
        if (code === 5)
            return i18n("haze");
        if (code === 10)
            return i18n("mist");
        if (code === 45 || code === 48)
            return i18n("fog");
        if (code === 3)
            return i18n("overcast skies");
        if (code === 2)
            return i18n("cloudy skies");
        if (code === 1)
            return i18n("a few clouds");
        return i18n("clear skies");
    }

    /** Picks the most notable part-of-day condition (morning/afternoon/tonight) for dateStr. */
    function _dayConditionSummary(dateStr, fallbackCode) {
        var segs = [
            {
                label: i18n("Morning"),
                startH: 6,
                endH: 12,
                best: -1,
                code: 0
            },
            {
                label: i18n("Afternoon"),
                startH: 12,
                endH: 18,
                best: -1,
                code: 0
            },
            {
                label: i18n("Tonight"),
                startH: 18,
                endH: 24,
                best: -1,
                code: 0
            }
        ];
        var arr = _notificationHourlyWindow || [];
        for (var i = 0; i < arr.length; i++) {
            var p = arr[i];
            if (p.dateStr !== dateStr)
                continue;
            var hour = new Date(p.timeMs).getHours();
            for (var s = 0; s < segs.length; s++) {
                if (hour >= segs[s].startH && hour < segs[s].endH) {
                    var pr = _conditionPriority(p.code);
                    if (pr > segs[s].best) {
                        segs[s].best = pr;
                        segs[s].code = p.code;
                    }
                }
            }
        }
        var winner = null;
        for (var k = 0; k < segs.length; k++) {
            if (segs[k].best >= 3 && (!winner || segs[k].best > winner.best))
                winner = segs[k];
        }
        if (winner)
            return i18n("%1 %2", winner.label, _conditionPhrase(winner.code));
        return weatherRoot.weatherCodeToText(fallbackCode);
    }

    function _processTomorrowNotification(now) {
        if (!_notificationTypeEnabled("tomorrow"))
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationTomorrowTime, now))
            return;
        if (!weatherRoot.dailyData || weatherRoot.dailyData.length < 2)
            return;
        var d = weatherRoot.dailyData[1];
        if (!d || !d.dateStr)
            return;
        var location = (weatherRoot._locName() || "").trim() || i18n("your location");
        var condition = _dayConditionSummary(d.dateStr, d.code);
        var msg = _highLowSummary(i18n("Tomorrow"), condition, d);
        var title = i18n("%1 - Tomorrow", location);
        var icon = W.weatherCodeToIcon(d.code, false);
        _sendNotificationOnce("tomorrow:" + d.dateStr, title, msg, Notification.NormalUrgency, icon);
    }

    function _isStormCode(code) {
        code = W.wmoCanonicalCode(code);
        return code === 95 || code === 96 || code === 97 || code === 98 || code === 99;
    }

    /** Snow fall / snow grains (71-77) and snow showers (85-86). */
    function _isSnowCode(code) {
        code = W.wmoCanonicalCode(code);
        return (code >= 71 && code <= 78) || code === 85 || code === 86 || code === 36 || code === 38 || code === 39;
    }

    function _isRainOrStormCode(code) {
        if (_isStormCode(code))
            return true;
        // Drizzle (51-57), rain & freezing rain (61-67), ice pellets (79),
        // rain showers (80-82). Deliberately excludes the snow band (71-77,
        // 85-86) so snowfall does not trigger a "Rain expected" notification.
        code = W.wmoCanonicalCode(code);
        return (code >= 51 && code <= 69) || code === 79 || (code >= 80 && code <= 84) || (code >= 87 && code <= 90);
    }

    /** Finds the next start/end transition for a boolean sample field ("wet" or "snow").
     *  Returns { timeMs, active, code, dateStr, prevCode } or null. */
    function _nextConditionTransition(nowMs, wantStart, field) {
        var arr = _notificationHourlyWindow || [];
        if (arr.length === 0)
            return null;
        var prevActive = false;
        var prevCode = NaN;
        var hadPast = false;
        for (var i = 0; i < arr.length; i++) {
            var p = arr[i];
            if (p.timeMs <= nowMs) {
                prevActive = p[field];
                prevCode = p.code;
                hadPast = true;
            } else {
                break;
            }
        }
        if (!hadPast) {
            prevActive = false;
            prevCode = NaN;
        }
        if (!wantStart && !prevActive)
            return null;
        for (var j = 0; j < arr.length; j++) {
            var c = arr[j];
            if (c.timeMs <= nowMs)
                continue;
            if (wantStart && !prevActive && c[field])
                return {
                    timeMs: c.timeMs,
                    active: c[field],
                    code: c.code,
                    dateStr: c.dateStr,
                    prevCode: prevCode
                };
            if (!wantStart && prevActive && !c[field])
                return {
                    timeMs: c.timeMs,
                    active: c[field],
                    code: c.code,
                    dateStr: c.dateStr,
                    prevCode: prevCode
                };
            prevActive = c[field];
            prevCode = c.code;
        }
        return null;
    }

    function _nextRainTransition(nowMs, wantStart) {
        return _nextConditionTransition(nowMs, wantStart, "wet");
    }

    function _nextSnowTransition(nowMs, wantStart) {
        return _nextConditionTransition(nowMs, wantStart, "snow");
    }

    /** "Thunderstorm" for storm codes (95/96/99), otherwise "Rain". */
    function _rainOrThunderLabel(code) {
        return _isStormCode(code) ? i18n("Thunderstorms") : i18n("Rain");
    }

    /** "in the next hours" / "this morning" / "this afternoon" / "tonight" for a target time. */
    function _dayPartLabel(targetMs, nowMs) {
        if ((targetMs - nowMs) <= 3 * 3600000)
            return i18n("in the next few hours");
        var h = new Date(targetMs).getHours();
        if (h >= 6 && h < 12)
            return i18n("this morning");
        if (h >= 12 && h < 18)
            return i18n("this afternoon");
        return i18n("tonight");
    }

    /** Rain/snow transitions are only notified when they happen "today": before
     *  tomorrow 06:00, so late-night rain still counts as "tonight" but
     *  _dayPartLabel's same-day wording stays truthful. The hourly window spans
     *  today + tomorrow (the tomorrow-outlook notification needs it), so without
     *  this cutoff a dry today would trigger "Rain expected this afternoon" for
     *  an event more than a day away.
     *
     *  Anchoring the +30h purely to today's midnight breaks right after midnight
     *  itself: at 00:05, "today 00:00 + 30h" is still ~30h in the future, so an
     *  event a full day out (e.g. 01:00 the next calendar day) slips under the
     *  cutoff and gets announced as "tonight". When "now" is already in the
     *  00:00-06:00 stretch, the boundary is today's own 06:00 instead, so the
     *  window reflects what's actually left of the current early morning rather
     *  than granting a fresh 30h on top of it. */
    function _conditionNotificationCutoffMs(nowMs) {
        var d = new Date(nowMs);
        var hourNow = d.getHours();
        d.setHours(0, 0, 0, 0);
        var windowHours = (hourNow < 6) ? 6 : 30;
        return d.getTime() + windowHours * 3600000;
    }

    function _processRainNotifications(now) {
        if (!Plasmoid.configuration.notificationRainEnabled)
            return;
        if ((_notificationHourlyWindow || []).length === 0)
            return;
        if (_suppressRainNotificationOnce) {
            _suppressRainNotificationOnce = false;
            return;
        }
        var nowMs = now.getTime();
        var startEv = _nextRainTransition(nowMs, true);
        var endEv = _nextRainTransition(nowMs, false);
        // Events past today are tomorrow-outlook territory, not "expected soon".
        var cutoffMs = _conditionNotificationCutoffMs(nowMs);
        if (startEv && startEv.timeMs >= cutoffMs)
            startEv = null;
        if (endEv && endEv.timeMs >= cutoffMs)
            endEv = null;
        if (startEv && (!endEv || startEv.timeMs <= endEv.timeMs)) {
            var label = _rainOrThunderLabel(startEv.code);
            var title = i18n("%1 is expected", label);
            var msg = i18n("%1 is possible %2.", label, _dayPartLabel(startEv.timeMs, nowMs));
            var icon = W.weatherCodeToIcon(startEv.code, weatherRoot.isNightTime());
            _sendNotificationOnce("rain-start:" + startEv.dateStr, title, msg, Notification.NormalUrgency, icon);
        } else if (endEv) {
            var label2 = _rainOrThunderLabel(endEv.prevCode);
            var title2 = i18n("%1 is ending", label2);
            var msg2 = i18n("%1 is expected to end %2.", label2, _dayPartLabel(endEv.timeMs, nowMs));
            var icon2 = W.weatherCodeToIcon(endEv.prevCode, weatherRoot.isNightTime());
            _sendNotificationOnce("rain-end:" + endEv.dateStr, title2, msg2, Notification.NormalUrgency, icon2);
        }
    }

    function _processSnowNotifications(now) {
        if (!Plasmoid.configuration.notificationSnowEnabled)
            return;
        if ((_notificationHourlyWindow || []).length === 0)
            return;
        if (_suppressSnowNotificationOnce) {
            _suppressSnowNotificationOnce = false;
            return;
        }
        var nowMs = now.getTime();
        var startEv = _nextSnowTransition(nowMs, true);
        var endEv = _nextSnowTransition(nowMs, false);
        // Events past today are tomorrow-outlook territory, not "expected soon".
        var cutoffMs = _conditionNotificationCutoffMs(nowMs);
        if (startEv && startEv.timeMs >= cutoffMs)
            startEv = null;
        if (endEv && endEv.timeMs >= cutoffMs)
            endEv = null;
        if (startEv && (!endEv || startEv.timeMs <= endEv.timeMs)) {
            var title = i18n("Snow is expected");
            var msg = i18n("Snow is possible %1.", _dayPartLabel(startEv.timeMs, nowMs));
            var icon = W.weatherCodeToIcon(startEv.code, weatherRoot.isNightTime());
            _sendNotificationOnce("snow-start:" + startEv.dateStr, title, msg, Notification.NormalUrgency, icon);
        } else if (endEv) {
            var title2 = i18n("Snow is ending");
            var msg2 = i18n("Snow is expected to end %1.", _dayPartLabel(endEv.timeMs, nowMs));
            var icon2 = W.weatherCodeToIcon(endEv.prevCode, weatherRoot.isNightTime());
            _sendNotificationOnce("snow-end:" + endEv.dateStr, title2, msg2, Notification.NormalUrgency, icon2);
        }
    }

    function _yesterdayDateStr(todayStr) {
        var d = new Date(todayStr + "T00:00:00");
        d.setDate(d.getDate() - 1);
        return Qt.formatDate(d, "yyyy-MM-dd");
    }

    /** "an increase/decrease/similar ... from yesterday", or "" if no valid prior value. */
    function _trendText(curr, prevVal, prevDateStr, todayStr) {
        if (prevDateStr !== _yesterdayDateStr(todayStr) || isNaN(prevVal) || prevVal < 0)
            return "";
        if (curr > prevVal + 0.05)
            return i18n("an increase from yesterday");
        if (curr < prevVal - 0.05)
            return i18n("a decrease from yesterday");
        return i18n("similar to yesterday");
    }

    function _uvLevelText(uv) {
        if (uv <= 2)
            return i18n("low");
        if (uv <= 5)
            return i18n("moderate");
        if (uv <= 7)
            return i18n("high");
        if (uv <= 10)
            return i18n("very high");
        return i18n("extreme");
    }

    function _processUvNotification(now) {
        if (!Plasmoid.configuration.notificationUvEnabled)
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationUvTime, now))
            return;
        if (!weatherRoot.dailyData || weatherRoot.dailyData.length === 0)
            return;
        var d = weatherRoot.dailyData[0];
        // isNaN(null) is false in JS (null coerces to 0), so it must be checked
        // explicitly here - otherwise a null uvMax reads as a real 0 UV index.
        var uvMax = (d.uvMax !== undefined && d.uvMax !== null && !isNaN(d.uvMax)) ? d.uvMax : weatherRoot.uvIndex;
        if (uvMax === null || isNaN(uvMax))
            return;
        var todayStr = d.dateStr || Qt.formatDate(now, "yyyy-MM-dd");
        var trend = _trendText(uvMax, Plasmoid.configuration.notificationUvLastValue, Plasmoid.configuration.notificationUvLastDate, todayStr);
        var valueText = (Math.round(uvMax * 10) / 10).toString();
        var msg = i18n("UV index will be %1 (%2)", _uvLevelText(uvMax), valueText);
        if (trend.length > 0)
            msg = msg + ", " + trend;
        msg = msg + ".";
        var title = i18n("UV index");
        var fired = _sendNotificationOnce("uv-today:" + todayStr, title, msg, Notification.NormalUrgency, "weather-clear");
        if (fired) {
            Plasmoid.configuration.notificationUvLastDate = todayStr;
            Plasmoid.configuration.notificationUvLastValue = uvMax;
        }
    }

    function _gScaleToNumber(g) {
        var s = (g || "G0").toString().toUpperCase().replace("G", "");
        var n = parseInt(s, 10);
        return isNaN(n) ? 0 : n;
    }

    function _kpLevelText(gScale) {
        switch (_gScaleToNumber(gScale || "G0")) {
        case 0:
            return i18n("quiet");
        case 1:
            return i18n("minor");
        case 2:
            return i18n("moderate");
        case 3:
            return i18n("strong");
        case 4:
            return i18n("severe");
        default:
            return i18n("extreme");
        }
    }

    function _processSpaceWeatherNotification(now) {
        if (!Plasmoid.configuration.notificationSpaceWeatherEnabled)
            return;
        if (!_dailyTimeAllows(Plasmoid.configuration.notificationSpaceWeatherTime, now))
            return;
        var sw = weatherRoot.spaceWeather;
        var todayStr = Qt.formatDate(now, "yyyy-MM-dd");
        // "Will be" = today's outlook, so prefer the NOAA daily forecast max;
        // the current observed Kp is only a fallback when the forecast feed failed.
        var fc = weatherRoot.kpForecastForDate(todayStr);
        var kpVal = (fc && !isNaN(fc.kp)) ? fc.kp : (sw && !isNaN(sw.kp) ? sw.kp : NaN);
        var gVal = (fc && fc.gScale) ? fc.gScale : ((sw && sw.gScale) ? sw.gScale : "G0");
        if (isNaN(kpVal))
            return;
        var trend = _trendText(kpVal, Plasmoid.configuration.notificationSpaceWeatherLastKp, Plasmoid.configuration.notificationSpaceWeatherLastDate, todayStr);
        var msg = i18n("Geomagnetic activity is expected to be %1 (Kp %2)", _kpLevelText(gVal), kpVal.toFixed(1));
        if (trend.length > 0)
            msg = msg + ", " + trend;
        msg = msg + ".";
        var title = i18n("Geomagnetic activity");
        var fired = _sendNotificationOnce("space-today:" + todayStr, title, msg, Notification.NormalUrgency, "weather-clear-night");
        if (fired) {
            Plasmoid.configuration.notificationSpaceWeatherLastDate = todayStr;
            Plasmoid.configuration.notificationSpaceWeatherLastKp = kpVal;
        }
    }

    /** Runs fn(now), logging (but not propagating) any exception so one
     *  failing notification type can't block the others. */
    function _safeNotificationStep(name, fn, now) {
        try {
            fn(now);
        } catch (e) {
            Dbg.warn("Notifications", "" + name + " failed: " + e);
        }
    }

    function _evaluateNotifications() {
        var now = new Date();
        _safeNotificationStep("alerts", _processAlertNotifications, now);
        _safeNotificationStep("today", _processTodayNotification, now);
        _safeNotificationStep("tomorrow", _processTomorrowNotification, now);
        _safeNotificationStep("rain", _processRainNotifications, now);
        _safeNotificationStep("snow", _processSnowNotifications, now);
        _safeNotificationStep("uv", _processUvNotification, now);
        _safeNotificationStep("space", _processSpaceWeatherNotification, now);
    }

    function _refreshNotificationRainWindowIfNeeded(force) {
        if (!weatherRoot.hasSelectedTown) {
            _notificationHourlyWindow = [];
            return;
        }
        if (!_notificationTypeEnabled("rain") && !_notificationTypeEnabled("snow") && !_notificationTypeEnabled("tomorrow")) {
            _notificationHourlyWindow = [];
            return;
        }
        var nowMs = Date.now();
        var pollMs = Math.max(5, Plasmoid.configuration.refreshIntervalMinutes || 15) * 60000;
        if (!force && (nowMs - _notificationHourlyLastFetchMs) < pollMs)
            return;
        _notificationHourlyLastFetchMs = nowMs;
        _notificationHourlyProvUsed = weatherRoot._effectiveHourlyProvider();

        var today = Qt.formatDate(new Date(), "yyyy-MM-dd");
        var tomorrowDate = new Date();
        tomorrowDate.setDate(tomorrowDate.getDate() + 1);
        var tomorrow = Qt.formatDate(tomorrowDate, "yyyy-MM-dd");
        var reqId = ++_notificationHourlyReqId;

        weatherRoot.fetchHourlyForDateDirect(today, function (a) {
            if (reqId !== _notificationHourlyReqId)
                return;
            weatherRoot.fetchHourlyForDateDirect(tomorrow, function (b) {
                if (reqId !== _notificationHourlyReqId)
                    return;
                var merged = [];
                function pushSamples(dateStr, rows) {
                    rows = rows || [];
                    for (var i = 0; i < rows.length; i++) {
                        var h = rows[i];
                        // the closing entry (the next day's 00:00) belongs to the next day's own list
                        if (h.isNextDay === true)
                            continue;
                        var tms = weatherRoot._hourSampleEpoch(dateStr, h.hour || "");
                        if (isNaN(tms))
                            continue;
                        var code = (h.code !== undefined) ? h.code : NaN;
                        var precip = (h.precipMm !== undefined && h.precipMm !== null) ? h.precipMm : NaN;
                        // Snow also reports precipitation (water equivalent), so it's excluded
                        // from the amount check below. The 0.2mm threshold applies whenever we
                        // have a precip figure (so a low-accumulation drizzle code doesn't count
                        // as wet); code-only classification is now just the fallback for when
                        // precip data is missing.
                        var wet = !isNaN(precip) ? (!_isSnowCode(code) && precip >= 0.2) : _isRainOrStormCode(code);
                        var snow = _isSnowCode(code);
                        merged.push({
                            timeMs: tms,
                            wet: wet,
                            snow: snow,
                            code: code,
                            dateStr: dateStr
                        });
                    }
                }
                pushSamples(today, a || []);
                pushSamples(tomorrow, b || []);
                merged.sort(function (x, y) {
                    return x.timeMs - y.timeMs;
                });
                _notificationHourlyWindow = merged;
                _evaluateNotifications();
            }, true); // reuse: with Open-Meteo, today's request has just brought tomorrow as well
        });
    }
}
