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
import QtQuick.Layouts
import Qt.labs.platform as Platform
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasmoid
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami
import org.kde.iconthemes as KIconThemes
import "../js/core/debug.js" as Dbg
import "../store"

KCM.AbstractKCM {
    id: root

    // Settings store (2.0.0). The settings are in the widget's database, not in
    // Plasmoid.configuration, so this page keeps them in st_<key> properties (the
    // dialog only handles cfg_<key>) and lets the bridge load them, report that
    // there is something to Apply, and save them. See store/SettingsBridge.qml.
    signal configurationChanged()
    SettingsBridge { id: bridge; page: root }
    function saveConfig() { bridge.save() }
    Kirigami.ColumnView.fillWidth: true

    // Debug mode (Settings -> Misc -> Debug). This dialog runs in its own QML
    // engine, so js/core/debug.js has to be told separately from the applet itself.
    QtObject {
        Component.onCompleted: Dbg.setEnabled(Cfg.of(Plasmoid.id).debugMode === true, "settings dialog")
    }

    FontLoader {
        id: wiFont
        source: "../../fonts/weathericons-regular-webfont.ttf"
    }

    // Resolved from this file's location (ui/config/) so sub-pages
    // can access the correct paths via configRoot without needing to
    // know their own directory depth.
    readonly property url iconsBase: Qt.resolvedUrl("../../icons/")
    readonly property bool wiFontReady: wiFont.status === FontLoader.Ready
    readonly property string wiFontFamily: wiFont.status === FontLoader.Ready ? wiFont.font.family : ""
    readonly property bool isSystemTrayConfig: _detectSystemTrayConfig()

    // Planar (0) is Plasma's form factor for a desktop-placed/floating widget,
    // as opposed to Horizontal/Vertical (2/3) for a panel. Same convention
    // FullView.qml already uses (_keepHiddenTabs, pin-button visible).
    // Used below to make the Panel tab's content read-only on desktop, since
    // it's all compact-representation display config the desktop never uses.
    readonly property bool isDesktopConfig: Plasmoid.formFactor === 0

    // Expose the condition icon dialog so external tabs (ConfigWidgetTab) can open it
    property alias conditionIconDialog: conditionIconDialog

    function _detectSystemTrayConfig() {
        try {
            if (Plasmoid.containment.containmentType == 129 && Plasmoid.formFactor == 2) {
                return true;
            }
        } catch (e) {}
        try {
            var pn = (Plasmoid.containment.pluginName || "").toLowerCase();
            if (pn.indexOf("systemtray") >= 0) {
                return true;
            }
        } catch (e) {}
        return false;
    }

    // ══════════════════════════════════════════════════════════════════════
    // ICON THEME SYNC - "Apply everywhere" / "Apply only here" / "Cancel"
    // ══════════════════════════════════════════════════════════════════════
    // Six settings pick an icon theme, each with its own stored values:
    //   Panel / System tray            st_panelIconTheme            (ConfigPanelTab)
    //   Panel Simple layout            st_panelSimpleIconStyle /
    //                                   st_traySimpleIconStyle       (ConfigPanelTab)
    //   Panel Multi-line main icon     st_panelMultilineIconStyle   (ConfigPanelTab)
    //   Widget > General               st_conditionIconTheme  "Weather icon theme"
    //   Widget > Details               st_widgetIconTheme     (both: ConfigWidgetTab)
    //   Tooltip                        st_tooltipIconTheme    (ConfigTooltipTab)
    //
    // Each combo calls requestIconTheme() instead of writing its st_ property
    // directly. If the chosen theme also exists in other settings whose value
    // would change, iconThemeScopeDialog asks where to apply it.
    //
    // Emitted after every decision so the combos re-read their st_ value.
    // The combos don't bind currentIndex to st_, so without this a change made
    // from another tab - or a Cancel - would leave the wrong entry displayed.
    signal iconThemesSynced

    // Set while the dialog is open:
    //   { sourceProp, sourceValue, themeName, rows: [ {prop,label,isSource,available,willChange,target} ] }
    property var _pendingIconTheme: null

    // Canonical theme ids: "font" | "symbolic" | "flat-color" | "3d-oxygen" |
    // "meteocons" | "kde".
    // `values` maps a canonical id to the value that setting stores for it. An id a
    // setting does not list is NOT available there and that setting is never touched.
    // "kde" is stored as "custom" by Panel/Panel-Simple/Panel-Multiline and Tooltip
    // (their "KDE Icon Theme" / "Custom" entry: KDE system icons + per-item
    // overrides), as "kde" by Widget > Details, and as "kde" or (via `legacy`)
    // "kde-symbolic" by Widget > General.
    // `legacy` maps other stored values that mean the same canonical theme onto the
    // one `values` uses, so a setting can offer color-mode variants (Panel
    // Simple/Multiline's "Colorful"/"Symbolic", Weather icon theme's "KDE Symbolic")
    // that still round-trip as canonical "kde" for sync purposes. A sync FROM
    // elsewhere only writes the representative value into a setting that was on a
    // genuinely different theme; a setting already on any kde-family flavour is left
    // exactly as the user had it (a sync never "upgrades" Colorful to Custom, or
    // Symbolic to Colorful, on its own).
    // Choices that exist in only ONE setting ("Custom…" on Weather icon theme, which
    // keeps its own separate per-condition storage instead of Panel's) appear in no
    // `values`/`legacy` entry, so they never trigger the dialog.
    function _iconThemeSettings() {
        return [
            {
                id: "panel",
                prop: "st_panelIconTheme",
                label: root.isSystemTrayConfig ? i18n("System tray \u203A Icon theme") : i18n("Panel \u203A Icon theme"),
                values: {
                    "font": "wi-font",
                    "symbolic": "symbolic",
                    "flat-color": "flat-color",
                    "3d-oxygen": "3d-oxygen",
                    "meteocons": "meteocons",
                    "kde": "custom"
                },
                legacy: {}
            },
            {
                id: "panel-simple",
                prop: root.isSystemTrayConfig ? "st_traySimpleIconStyle" : "st_panelSimpleIconStyle",
                label: root.isSystemTrayConfig ? i18n("System tray \u203A Simple layout \u203A Weather icon style") : i18n("Panel \u203A Simple layout \u203A Weather icon style"),
                values: {
                    "symbolic": "symbolic-bundled",
                    "flat-color": "flat-color",
                    "3d-oxygen": "3d-oxygen",
                    "meteocons": "meteocons",
                    "kde": "custom"
                },
                // "Colorful" and plain "Symbolic" are two automatic renderings of the
                // same KDE-system-icon source as "Custom…" (no per-condition override,
                // just a color treatment) - all three read as canonical "kde", matching
                // how this combo's own entries are now labelled ("KDE Icon theme
                // (Colorful)" / "(Symbolic)"). A sync FROM elsewhere only writes here
                // when this setting was on a genuinely different theme; if it's already
                // any kde flavour ("colorful"/"symbolic"/"custom"), requestIconTheme's
                // willChange check leaves it exactly as the user had it - a sync never
                // "upgrades" Colorful to Custom or vice versa on its own.
                legacy: {
                    "colorful": "custom",
                    "symbolic": "custom"
                },
                // KDE colour flavours this setting offers: flavour id -> stored value.
                flavors: {
                    "colorful": "colorful",
                    "symbolic": "symbolic"
                }
            },
            {
                id: "panel-multiline",
                prop: "st_panelMultilineIconStyle",
                label: i18n("Panel \u203A Multi-line layout \u203A Main icon style"),
                values: {
                    "kde": "custom"
                },
                // Same reasoning as panel-simple above: "Colorful"/"Symbolic" are
                // automatic KDE-icon renderings, not a separate icon source.
                legacy: {
                    "colorful": "custom",
                    "symbolic": "custom"
                },
                flavors: {
                    "colorful": "colorful",
                    "symbolic": "symbolic"
                }
            },
            {
                id: "condition",
                prop: "st_conditionIconTheme",
                label: i18n("Widget \u203A General \u203A Weather icon theme"),
                values: {
                    "symbolic": "symbolic",
                    "flat-color": "flat-color",
                    "3d-oxygen": "3d-oxygen",
                    "meteocons": "meteocons",
                    "kde": "kde"
                },
                // "KDE Icon Theme (Symbolic)" (stored as "kde-symbolic") is the same
                // KDE-system-icon source as "KDE Icon Theme (Colorful)" ("kde"), just
                // rendered monochrome - both read as canonical "kde". A sync FROM
                // elsewhere only writes plain "kde" here when this setting was on a
                // genuinely different theme; if it's already "kde" or "kde-symbolic",
                // requestIconTheme's willChange check leaves the user's color-mode pick
                // alone. "Custom…" keeps its own separate per-condition icon storage
                // here (st_widgetConditionCustomIcons, not shared with Panel's
                // st_panelCustomIcons) and stays unmapped/setting-specific.
                legacy: {
                    "wi-font": "symbolic",
                    "kde-symbolic": "kde"
                },
                flavors: {
                    "colorful": "kde",
                    "symbolic": "kde-symbolic"
                }
            },
            {
                id: "details",
                prop: "st_widgetIconTheme",
                label: i18n("Widget \u203A Details \u203A Icon theme"),
                values: {
                    "symbolic": "symbolic",
                    "flat-color": "flat-color",
                    "3d-oxygen": "3d-oxygen",
                    "meteocons": "meteocons",
                    "kde": "kde"
                },
                legacy: {
                    "wi-font": "symbolic"
                }
            },
            {
                id: "tooltip",
                prop: "st_tooltipIconTheme",
                label: i18n("Tooltip \u203A Icon theme"),
                values: {
                    "font": "wi-font",
                    "symbolic": "symbolic",
                    "flat-color": "flat-color",
                    "3d-oxygen": "3d-oxygen",
                    "meteocons": "meteocons",
                    "kde": "custom"
                },
                legacy: {}
            }
        ];
    }

    // Colour flavour ("colorful" | "symbolic") a setting currently stores, or ""
    // when the setting has no flavours or holds something else (e.g. "custom",
    // whose per-item overrides must never be overwritten by a flavour sync).
    function _kdeFlavor(setting, storedValue) {
        if (!setting.flavors)
            return "";
        for (var f in setting.flavors) {
            if (setting.flavors[f] === storedValue)
                return f;
        }
        return "";
    }

    function _iconThemeName(canonical, flavor) {
        if (canonical === "kde" && flavor === "colorful")
            return i18n("KDE Icon Theme (Colorful)");
        if (canonical === "kde" && flavor === "symbolic")
            return i18n("KDE Icon Theme (Symbolic)");
        switch (canonical) {
        case "font":
            return i18n("Font icons");
        case "symbolic":
            return i18n("Symbolic (Bundled)");
        case "flat-color":
            return i18n("Flat Color (Bundled)");
        case "3d-oxygen":
            return i18n("3D Oxygen (Bundled)");
        case "meteocons":
            return i18n("Meteocons (Bundled)");
        case "kde":
            return i18n("KDE Icon Theme");
        }
        return canonical;
    }

    // Stored value -> canonical id, or "" for a setting-specific value.
    function _canonicalIconTheme(setting, storedValue) {
        var v = storedValue;
        if (setting.legacy[v] !== undefined)
            v = setting.legacy[v];
        for (var k in setting.values) {
            if (setting.values[k] === v)
                return k;
        }
        return "";
    }

    // Entry point for all four combos.
    function requestIconTheme(sourceId, value) {
        var settings = _iconThemeSettings();
        var source = null;
        for (var i = 0; i < settings.length; ++i) {
            if (settings[i].id === sourceId)
                source = settings[i];
        }
        if (!source)
            return;

        var canonical = _canonicalIconTheme(source, value);
        // "Colorful" vs "Symbolic" both read as canonical "kde", so on their own
        // they never differ between settings and the dialog would be skipped
        // whenever everything is already on a KDE flavour. Track the flavour too.
        var flavor = (canonical === "kde") ? _kdeFlavor(source, value) : "";
        var rows = [];
        var changes = 0;
        if (canonical !== "") {
            for (var j = 0; j < settings.length; ++j) {
                var s = settings[j];
                var isSource = (s.id === source.id);
                var target = s.values[canonical];
                var available = (target !== undefined);
                var current = root[s.prop];
                var themeDiffers = available && _canonicalIconTheme(s, current) !== canonical;
                // Same KDE theme, but a different colour flavour. Settings on
                // "custom" (flavour "") are left alone.
                var flavorDiffers = false;
                if (flavor !== "" && s.flavors && s.flavors[flavor] !== undefined) {
                    target = s.flavors[flavor];
                    var curFlavor = _kdeFlavor(s, current);
                    flavorDiffers = available && !themeDiffers && curFlavor !== "" && curFlavor !== flavor;
                }
                var willChange = !isSource && (themeDiffers || flavorDiffers);
                if (willChange)
                    changes++;
                rows.push({
                    prop: s.prop,
                    label: s.label,
                    isSource: isSource,
                    available: available,
                    willChange: willChange,
                    target: target
                });
            }
        }

        // Nothing to offer - a setting-specific choice, or every other setting
        // that has this theme already uses it. Behave exactly as before.
        if (changes === 0) {
            root[source.prop] = value;
            root.iconThemesSynced();
            return;
        }

        _pendingIconTheme = {
            sourceProp: source.prop,
            sourceValue: value,
            themeName: _iconThemeName(canonical, flavor),
            rows: rows
        };
        // Deferred: the combo's own popup is still closing inside onActivated.
        Qt.callLater(function () {
            iconThemeScopeDialog.open();
        });
    }

    // "Apply everywhere": same mechanism as the Automatic-location dialog in
    // configLocation.qml - write Cfg.of(Plasmoid.id) FIRST, then set st_ to
    // the same value, so the KCM sees them equal (not dirty) and the change is
    // live without a manual Apply click. Settings where the theme is missing, or
    // that already use it, are not touched.
    function applyIconThemeEverywhere() {
        var p = _pendingIconTheme;
        if (!p)
            return;
        _pendingIconTheme = null;
        for (var i = 0; i < p.rows.length; ++i) {
            var r = p.rows[i];
            if (!r.isSource && !r.willChange)
                continue;
            var value = r.isSource ? p.sourceValue : r.target;
            var key = r.prop.substring(3);   // "st_panelIconTheme" -> "panelIconTheme"
            try {
                Cfg.of(Plasmoid.id)[key] = value;
            } catch (e) {}
            root[r.prop] = value;
        }
        iconThemesSynced();
    }

    // "Apply only here": same live-apply mechanism as applyIconThemeEverywhere
    // above, but scoped to just the source setting - every other setting is
    // left completely untouched (not even re-checked against the theme).
    function applyIconThemeHere() {
        var p = _pendingIconTheme;
        if (!p)
            return;
        _pendingIconTheme = null;
        var key = p.sourceProp.substring(3);   // "st_panelIconTheme" -> "panelIconTheme"
        try {
            Cfg.of(Plasmoid.id)[key] = p.sourceValue;
        } catch (e) {}
        root[p.sourceProp] = p.sourceValue;
        iconThemesSynced();
    }

    // "Cancel": leave every st_ untouched; the signal snaps the combo back.
    function cancelIconThemeChange() {
        _pendingIconTheme = null;
        iconThemesSynced();
    }

    Kirigami.Dialog {
        id: iconThemeScopeDialog
        title: i18n("Apply icon theme")
        standardButtons: Kirigami.Dialog.NoButton
        leftPadding: Kirigami.Units.gridUnit * 2
        rightPadding: Kirigami.Units.gridUnit * 2
        topPadding: Kirigami.Units.gridUnit
        bottomPadding: Kirigami.Units.gridUnit
        // Esc / the title-bar close button count as Cancel. The three buttons
        // clear _pendingIconTheme before closing, so this only fires for those.
        onClosed: {
            if (root._pendingIconTheme)
                root.cancelIconThemeChange();
        }

        contentItem: Item {
            implicitWidth: 540
            implicitHeight: scopeCol.implicitHeight
            ColumnLayout {
                id: scopeCol
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: Kirigami.Units.largeSpacing

                Kirigami.Icon {
                    Layout.alignment: Qt.AlignHCenter
                    source: "preferences-desktop-icons"
                    Layout.preferredWidth: Kirigami.Units.iconSizes.huge
                    Layout.preferredHeight: Kirigami.Units.iconSizes.huge
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                    textFormat: Text.RichText
                    text: root._pendingIconTheme ? i18n("You selected <b>%1</b>. Apply it to every icon theme setting where it is available?", root._pendingIconTheme.themeName) : ""
                }

                // Where this theme is available across the icon theme settings.
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing
                    Repeater {
                        model: root._pendingIconTheme ? root._pendingIconTheme.rows : []
                        delegate: RowLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing
                            opacity: modelData.available ? 1.0 : 0.6
                            Kirigami.Icon {
                                source: modelData.available ? "dialog-ok-apply" : "dialog-cancel"
                                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                            }
                            QQC2.Label {
                                Layout.fillWidth: true
                                text: modelData.label
                                elide: Text.ElideRight
                            }
                            QQC2.Label {
                                text: modelData.isSource ? i18n("selected here") : (!modelData.available ? i18n("not available - left unchanged") : (modelData.willChange ? i18n("will be changed") : i18n("already set")))
                                opacity: 0.7
                                font: Kirigami.Theme.smallFont
                            }
                        }
                    }
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                    opacity: 0.75
                    visible: {
                        var p = root._pendingIconTheme;
                        if (!p)
                            return false;
                        for (var i = 0; i < p.rows.length; ++i)
                            if (!p.rows[i].available)
                                return true;
                        return false;
                    }
                    text: i18n("Settings where this theme is not available keep their current theme.")
                }

                Item {
                    Layout.preferredHeight: Kirigami.Units.smallSpacing
                }
                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: Kirigami.Units.mediumSpacing
                    QQC2.Button {
                        text: i18n("Apply everywhere")
                        icon.name: "dialog-ok-apply"
                        onClicked: {
                            root.applyIconThemeEverywhere();
                            iconThemeScopeDialog.close();
                        }
                    }
                    QQC2.Button {
                        text: i18n("Apply only here")
                        icon.name: "dialog-ok"
                        onClicked: {
                            root.applyIconThemeHere();
                            iconThemeScopeDialog.close();
                        }
                    }
                    QQC2.Button {
                        text: i18n("Cancel")
                        icon.name: "dialog-cancel"
                        onClicked: {
                            root.cancelIconThemeChange();
                            iconThemeScopeDialog.close();
                        }
                    }
                }
                Item {
                    Layout.preferredHeight: Kirigami.Units.smallSpacing
                }
            }
        }
    }

    // ── Shared icon-config dialog for the Custom icon theme ─────────────────
    // Opens when the user clicks the configure button on a panel item.
    // For suntimes: shows separate sunrise + sunset icon pickers plus mode combo.
    // For other items: shows a single icon picker.
    // KIconThemes.IconDialog is still used to browse; changes apply immediately.

    property string _editingIconKey: ""   // key passed to setCustomIcon/getCustomIcon

    // Two separate KIconThemes dialogs so sunrise and sunset can each have one open
    KIconThemes.IconDialog {
        id: iconDialogMain
        onIconNameChanged: {
            if (iconName && root._editingIconKey.length > 0)
                root.setCustomIcon(root._editingIconKey, iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogRise
        onIconNameChanged: {
            if (iconName)
                root.setCustomIcon("suntimes-sunrise", iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogSet
        onIconNameChanged: {
            if (iconName)
                root.setCustomIcon("suntimes-sunset", iconName);
        }
    }
    // ── Tooltip icon dialogs (for Custom tooltip icon theme) ─────────────
    KIconThemes.IconDialog {
        id: iconDialogTooltipMain
        onIconNameChanged: {
            if (iconName && root._editingIconKey.length > 0)
                root.setTooltipCustomIcon(root._editingIconKey, iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogTooltipRise
        onIconNameChanged: {
            if (iconName)
                root.setTooltipCustomIcon("suntimes-sunrise", iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogTooltipSet
        onIconNameChanged: {
            if (iconName)
                root.setTooltipCustomIcon("suntimes-sunset", iconName);
        }
    }
    // ── Details icon dialogs (for KDE theme custom icon picking) ─────────────
    KIconThemes.IconDialog {
        id: iconDialogDetailsMain
        onIconNameChanged: {
            if (iconName && root._editingIconKey.length > 0)
                root.setDetailsCustomIcon(root._editingIconKey, iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogDetailsRise
        onIconNameChanged: {
            if (iconName)
                root.setDetailsCustomIcon("suntimes-sunrise", iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogDetailsSet
        onIconNameChanged: {
            if (iconName)
                root.setDetailsCustomIcon("suntimes-sunset", iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogDetailsMoonrise
        onIconNameChanged: {
            if (iconName)
                root.setDetailsCustomIcon("moonrise", iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogDetailsMoonset
        onIconNameChanged: {
            if (iconName)
                root.setDetailsCustomIcon("moonset", iconName);
        }
    }
    // ── Panel moonrise/moonset icon dialogs ──────────────────────────────
    KIconThemes.IconDialog {
        id: iconDialogMoonrise
        onIconNameChanged: {
            if (iconName)
                root.setCustomIcon("moonrise", iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogMoonset
        onIconNameChanged: {
            if (iconName)
                root.setCustomIcon("moonset", iconName);
        }
    }
    // ── Tooltip moonrise/moonset icon dialogs ────────────────────────────
    KIconThemes.IconDialog {
        id: iconDialogTooltipMoonrise
        onIconNameChanged: {
            if (iconName)
                root.setTooltipCustomIcon("moonrise", iconName);
        }
    }
    KIconThemes.IconDialog {
        id: iconDialogTooltipMoonset
        onIconNameChanged: {
            if (iconName)
                root.setTooltipCustomIcon("moonset", iconName);
        }
    }

    // ── Per-condition icon picker - single shared KIconThemes dialog ──────────
    // Feeds into conditionIconDialog._tempMap; only committed on OK.
    property string _editingConditionKey: ""

    KIconThemes.IconDialog {
        id: iconDialogCondition
        onIconNameChanged: {
            if (iconName && root._editingConditionKey.length > 0)
                conditionIconDialog._setTempIcon(root._editingConditionKey, iconName);
        }
    }

    // ── Condition icon dialog - redesigned ─────────────────────────────────────
    // KDE vs Custom switch + per-condition rows + OK / Cancel (temp-state pattern).
    QQC2.Dialog {
        id: conditionIconDialog
        property string context: "panel"   // "panel" | "tooltip"
        property bool useCustom: false
        property var _tempMap: ({})
        property string _tempMapStr: ""    // reactive trigger - updated alongside _tempMap

        // Weather-condition slots - one per distinct KDE icon from _conditionKdeIcon
        readonly property var conditionSlots: [
            // ── Clear ──
            {
                key: "condition-clear",
                label: i18n("Clear (day)"),
                defaultIcon: "weather-clear"
            },
            {
                key: "condition-clear-night",
                label: i18n("Clear (night)"),
                defaultIcon: "weather-clear-night"
            },
            // ── Mainly clear ──
            {
                key: "condition-few-clouds",
                label: i18n("Mainly clear (day)"),
                defaultIcon: "weather-few-clouds"
            },
            {
                key: "condition-few-clouds-night",
                label: i18n("Mainly clear (night)"),
                defaultIcon: "weather-few-clouds-night"
            },
            // ── Partly cloudy ──
            {
                key: "condition-cloudy-day",
                label: i18n("Partly cloudy (day)"),
                defaultIcon: "weather-clouds-day"
            },
            {
                key: "condition-cloudy-night",
                label: i18n("Partly cloudy (night)"),
                defaultIcon: "weather-clouds-night"
            },
            // ── Overcast ──
            {
                key: "condition-overcast",
                label: i18n("Overcast"),
                defaultIcon: "weather-many-clouds"
            },
            // ── Fog ──
            {
                key: "condition-fog",
                label: i18n("Fog"),
                defaultIcon: "weather-fog"
            },
            // ── Light rain / Drizzle ──
            {
                key: "condition-showers-scattered-day",
                label: i18n("Light rain / Drizzle (day)"),
                defaultIcon: "weather-showers-scattered-day"
            },
            {
                key: "condition-showers-scattered-night",
                label: i18n("Light rain / Drizzle (night)"),
                defaultIcon: "weather-showers-scattered-night"
            },
            // ── Rain ──
            {
                key: "condition-showers-day",
                label: i18n("Rain (day)"),
                defaultIcon: "weather-showers-day"
            },
            {
                key: "condition-showers-night",
                label: i18n("Rain (night)"),
                defaultIcon: "weather-showers-night"
            },
            // ── Freezing drizzle / Light freezing rain ──
            {
                key: "condition-freezing-scattered-rain-day",
                label: i18n("Freezing drizzle (day)"),
                defaultIcon: "weather-freezing-scattered-rain-day"
            },
            {
                key: "condition-freezing-scattered-rain-night",
                label: i18n("Freezing drizzle (night)"),
                defaultIcon: "weather-freezing-scattered-rain-night"
            },
            // ── Freezing rain ──
            {
                key: "condition-freezing-rain-day",
                label: i18n("Freezing rain (day)"),
                defaultIcon: "weather-freezing-rain-day"
            },
            {
                key: "condition-freezing-rain-night",
                label: i18n("Freezing rain (night)"),
                defaultIcon: "weather-freezing-rain-night"
            },
            // ── Light snow / Snow grains ──
            {
                key: "condition-snow-scattered-day",
                label: i18n("Light snow (day)"),
                defaultIcon: "weather-snow-scattered-day"
            },
            {
                key: "condition-snow-scattered-night",
                label: i18n("Light snow (night)"),
                defaultIcon: "weather-snow-scattered-night"
            },
            // ── Snow ──
            {
                key: "condition-snow-day",
                label: i18n("Snow (day)"),
                defaultIcon: "weather-snow-day"
            },
            {
                key: "condition-snow-night",
                label: i18n("Snow (night)"),
                defaultIcon: "weather-snow-night"
            },
            // ── Ice pellets ──
            {
                key: "condition-ice-pellets-day",
                label: i18n("Ice pellets (day)"),
                defaultIcon: "weather-hail"
            },
            {
                key: "condition-ice-pellets-night",
                label: i18n("Ice pellets (night)"),
                defaultIcon: "weather-hail"
            },
            // ── Sleet / rain and snow mixed ──
            {
                key: "condition-sleet-day",
                label: i18n("Sleet / rain and snow (day)"),
                defaultIcon: "weather-snow-rain"
            },
            {
                key: "condition-sleet-night",
                label: i18n("Sleet / rain and snow (night)"),
                defaultIcon: "weather-snow-rain"
            },
            // ── Wind ──
            {
                key: "condition-wind-day",
                label: i18n("Strong wind / squalls (day)"),
                defaultIcon: "weather-clouds-wind"
            },
            {
                key: "condition-wind-night",
                label: i18n("Strong wind / squalls (night)"),
                defaultIcon: "weather-clouds-wind-night"
            },
            // ── Thunderstorm ──
            {
                key: "condition-storm-day",
                label: i18n("Thunderstorm (day)"),
                defaultIcon: "weather-storm-day"
            },
            {
                key: "condition-storm-night",
                label: i18n("Thunderstorm (night)"),
                defaultIcon: "weather-storm-night"
            },
            // ── Thunderstorm with hail ──
            {
                key: "condition-hail-storm-rain-day",
                label: i18n("Thunderstorm with hail (day)"),
                defaultIcon: "weather-showers-scattered-storm-day"
            },
            {
                key: "condition-hail-storm-rain-night",
                label: i18n("Thunderstorm with hail (night)"),
                defaultIcon: "weather-showers-scattered-storm-night"
            },
            // ── Thunderstorm with heavy hail ──
            {
                key: "condition-hail-storm-snow-day",
                label: i18n("Thunderstorm, heavy hail (day)"),
                defaultIcon: "weather-snow-scattered-storm-day"
            },
            {
                key: "condition-hail-storm-snow-night",
                label: i18n("Thunderstorm, heavy hail (night)"),
                defaultIcon: "weather-snow-scattered-storm-night"
            }
        ]

        // Raw config string for the active context
        function _rawConfig() {
            if (context === "tooltip")
                return root.st_tooltipCustomIcons;
            if (context === "widget")
                return root.st_widgetConditionCustomIcons;
            return root.st_panelCustomIcons;
        }

        // Open and snapshot current saved state into _tempMap
        function openWithContext(ctx) {
            context = ctx;
            var m = root.parseCustomIcons(_rawConfig());
            // Deep-copy into a plain object so we don't alias the original
            var copy = {};
            for (var k in m)
                if (m.hasOwnProperty(k))
                    copy[k] = m[k];
            _tempMap = copy;
            useCustom = (copy["condition-custom"] === "1");
            _tempMapStr = JSON.stringify(copy);
            open();
        }

        // Write a key into the temp map and fire reactive update
        function _setTempIcon(key, name) {
            var m = {};
            for (var k in _tempMap)
                if (_tempMap.hasOwnProperty(k))
                    m[k] = _tempMap[k];
            if (name && name.length > 0)
                m[key] = name;
            else
                delete m[key];
            _tempMap = m;
            _tempMapStr = JSON.stringify(m);
        }

        // Read from temp map (binding must read _tempMapStr first to be reactive)
        function _getTempIcon(key) {
            var _t = _tempMapStr;   // reactive dependency
            return (_tempMap && key in _tempMap) ? _tempMap[key] : "";
        }

        // Commit temp state to the real config key
        function _commit() {
            var m = root.parseCustomIcons(_rawConfig());
            if (useCustom) {
                m["condition-custom"] = "1";
                conditionSlots.forEach(function (s) {
                    if (s.key in _tempMap && _tempMap[s.key].length > 0)
                        m[s.key] = _tempMap[s.key];
                    else
                        delete m[s.key];
                });
            } else {
                // KDE mode: strip condition-custom flag and all per-slot keys
                delete m["condition-custom"];
                conditionSlots.forEach(function (s) {
                    delete m[s.key];
                });
            }
            var serialized = root.serializeCustomIcons(m);
            if (context === "tooltip")
                root.st_tooltipCustomIcons = serialized;
            else if (context === "widget")
                root.st_widgetConditionCustomIcons = serialized;
            else
                root.st_panelCustomIcons = serialized;
        }

        title: i18n("Condition Icons")
        modal: true
        parent: QQC2.Overlay.overlay
        anchors.centerIn: parent
        standardButtons: QQC2.Dialog.NoButton
        width: 480
        height: Math.min(implicitHeight, 600)

        contentItem: ColumnLayout {
            spacing: Kirigami.Units.largeSpacing

            // ── Icon-source switch ─────────────────────────────────────────
            ColumnLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: i18n("Icon source:")
                    font.bold: true
                    opacity: 0.85
                }

                QQC2.RadioButton {
                    text: i18n("KDE System Icons (automatic, follows weather code)")
                    checked: !conditionIconDialog.useCustom
                    onClicked: conditionIconDialog.useCustom = false
                }
                QQC2.RadioButton {
                    text: i18n("Custom per-condition icons")
                    checked: conditionIconDialog.useCustom
                    onClicked: conditionIconDialog.useCustom = true
                }
            }

            Kirigami.Separator {
                Layout.fillWidth: true
            }

            // ── KDE mode: informational text ──────────────────────────────
            QQC2.Label {
                visible: !conditionIconDialog.useCustom
                Layout.fillWidth: true
                text: i18n("The condition icon will automatically reflect the current weather using your KDE system icon theme. No customisation is needed.")
                opacity: 0.65
                font: Kirigami.Theme.smallFont
                wrapMode: Text.WordWrap
                Layout.maximumWidth: 420
            }

            // ── Custom mode: scrollable per-condition rows ────────────────
            QQC2.ScrollView {
                visible: conditionIconDialog.useCustom
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth

                ColumnLayout {
                    width: parent.width
                    spacing: Kirigami.Units.smallSpacing

                    Repeater {
                        model: conditionIconDialog.conditionSlots

                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing

                            // Icon preview (custom if set, else KDE default for slot)
                            Kirigami.Icon {
                                source: {
                                    var _t = conditionIconDialog._tempMapStr;
                                    var saved = conditionIconDialog._getTempIcon(modelData.key);
                                    return saved.length > 0 ? saved : modelData.defaultIcon;
                                }
                                implicitWidth: Kirigami.Units.iconSizes.medium
                                implicitHeight: Kirigami.Units.iconSizes.medium
                                Layout.alignment: Qt.AlignVCenter
                            }

                            // Label + current icon name
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                QQC2.Label {
                                    text: modelData.label
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                }
                                QQC2.Label {
                                    text: {
                                        var _t = conditionIconDialog._tempMapStr;
                                        var saved = conditionIconDialog._getTempIcon(modelData.key);
                                        return saved.length > 0 ? saved : modelData.defaultIcon;
                                    }
                                    font: Kirigami.Theme.smallFont
                                    opacity: 0.55
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                }
                            }

                            // Browse button
                            QQC2.Button {
                                text: i18n("Browse…")
                                icon.name: "document-open"
                                onClicked: {
                                    root._editingConditionKey = modelData.key;
                                    iconDialogCondition.open();
                                }
                            }

                            // Reset button (reverts slot to its default)
                            QQC2.Button {
                                text: i18n("Reset")
                                icon.name: "edit-undo"
                                enabled: {
                                    var _t = conditionIconDialog._tempMapStr;
                                    return conditionIconDialog._getTempIcon(modelData.key).length > 0;
                                }
                                onClicked: conditionIconDialog._setTempIcon(modelData.key, "")
                            }
                        }
                    }

                    Kirigami.Separator {
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                    }

                    QQC2.Button {
                        text: i18n("Reset All to Defaults")
                        icon.name: "edit-clear-all"
                        onClicked: {
                            conditionIconDialog.conditionSlots.forEach(function (s) {
                                conditionIconDialog._setTempIcon(s.key, "");
                            });
                        }
                    }
                }
            }
        }

        footer: QQC2.DialogButtonBox {
            QQC2.Button {
                text: i18n("OK")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.AcceptRole
                onClicked: {
                    conditionIconDialog._commit();
                    conditionIconDialog.close();
                }
            }
            QQC2.Button {
                text: i18n("Cancel")
                QQC2.DialogButtonBox.buttonRole: QQC2.DialogButtonBox.RejectRole
                onClicked: conditionIconDialog.close()
            }
        }
    }

    // The configure dialog itself - shared between Panel, Tooltip and Details tabs.
    // Set context = "panel", "tooltip" or "details" before opening.
    QQC2.Dialog {
        id: iconConfigDialog
        property string itemId: ""
        property string itemLabel: ""
        property string itemFallback: ""
        property bool isSuntimes: false
        property bool isMoonphase: false
        property string context: "panel"   // "panel" | "tooltip" | "details"

        function getIcon(id) {
            if (context === "tooltip")
                return root.getTooltipCustomIcon(id);
            if (context === "details")
                return root.getDetailsCustomIcon(id);
            return root.getCustomIcon(id);
        }
        function setIcon(id, name) {
            if (context === "tooltip")
                root.setTooltipCustomIcon(id, name);
            else if (context === "details")
                root.setDetailsCustomIcon(id, name);
            else
                root.setCustomIcon(id, name);
        }
        // Which icon strings to watch for reactive re-evaluation
        function watchRaw() {
            if (context === "tooltip")
                return root.st_tooltipCustomIcons;
            if (context === "details")
                return root.st_widgetDetailsCustomIcons;
            return root.st_panelCustomIcons;
        }

        title: i18n("Configure icon - %1", itemLabel)
        modal: true
        parent: QQC2.Overlay.overlay
        anchors.centerIn: parent
        standardButtons: QQC2.Dialog.Ok | QQC2.Dialog.Close
        width: Math.min(implicitWidth + 40, 480)

        onOpened: {
            // Re-sync mode combos when dialog opens (may have different context)
            if (isSuntimes) {
                var sunCur = sunModeDialogCombo._currentMode();
                for (var i = 0; i < sunModeDialogCombo.model.length; ++i) {
                    if (sunModeDialogCombo.model[i].value === sunCur) {
                        sunModeDialogCombo.currentIndex = i;
                        break;
                    }
                }
            }
            if (isMoonphase) {
                var moonCur = moonModeDialogCombo._currentMode();
                for (var j = 0; j < moonModeDialogCombo.model.length; ++j) {
                    if (moonModeDialogCombo.model[j].value === moonCur) {
                        moonModeDialogCombo.currentIndex = j;
                        break;
                    }
                }
            }
        }

        contentItem: ColumnLayout {
            spacing: Kirigami.Units.largeSpacing

            // ── Single-item picker (all non-suntimes/moonphase items) ───────────────
            ColumnLayout {
                visible: !iconConfigDialog.isSuntimes && !iconConfigDialog.isMoonphase
                spacing: Kirigami.Units.smallSpacing
                Layout.fillWidth: true

                QQC2.Label {
                    text: i18n("Icon:")
                    font.bold: true
                    opacity: 0.85
                }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Layout.fillWidth: true

                    // Live preview
                    Kirigami.Icon {
                        source: {
                            var _w = iconConfigDialog.watchRaw();
                            var saved = iconConfigDialog.getIcon(iconConfigDialog.itemId);
                            return saved.length > 0 ? saved : iconConfigDialog.itemFallback;
                        }
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                        Layout.alignment: Qt.AlignVCenter
                    }

                    // Browse button
                    QQC2.Button {
                        text: i18n("Browse…")
                        icon.name: "document-open"
                        Layout.alignment: Qt.AlignVCenter
                        onClicked: {
                            root._editingIconKey = iconConfigDialog.itemId;
                            if (iconConfigDialog.context === "tooltip")
                                iconDialogTooltipMain.open();
                            else if (iconConfigDialog.context === "details")
                                iconDialogDetailsMain.open();
                            else
                                iconDialogMain.open();
                        }
                    }

                    // Reset button
                    QQC2.Button {
                        text: i18n("Reset to default")
                        icon.name: "edit-undo"
                        enabled: {
                            var _w = iconConfigDialog.watchRaw();
                            return iconConfigDialog.getIcon(iconConfigDialog.itemId).length > 0;
                        }
                        Layout.alignment: Qt.AlignVCenter
                        onClicked: iconConfigDialog.setIcon(iconConfigDialog.itemId, "")
                    }
                }
            }

            // ── Suntimes picker (sunrise + sunset + mode) ─────────────────
            ColumnLayout {
                visible: iconConfigDialog.isSuntimes
                spacing: Kirigami.Units.smallSpacing
                Layout.fillWidth: true

                // Mode selector
                QQC2.Label {
                    visible: false
                    text: i18n("Display mode:")
                    font.bold: true
                    opacity: 0.85
                }
                QQC2.ComboBox {
                    id: sunModeDialogCombo
                    visible: false
                    Layout.fillWidth: true
                    textRole: "text"
                    model: [
                        {
                            text: i18n("Upcoming (next sunrise or sunset)"),
                            value: "upcoming"
                        },
                        {
                            text: i18n("Both  07:17 / 18:03"),
                            value: "both"
                        },
                        {
                            text: i18n("Sunrise only  07:17"),
                            value: "sunrise"
                        },
                        {
                            text: i18n("Sunset only   18:03"),
                            value: "sunset"
                        }
                    ]
                    function _currentMode() {
                        if (iconConfigDialog.context === "details")
                            return root.st_widgetSunTimesMode;
                        if (iconConfigDialog.context === "tooltip")
                            return root.st_tooltipSunTimesMode;
                        return root.st_panelSunTimesMode;
                    }
                    Component.onCompleted: {
                        var cur = _currentMode();
                        for (var i = 0; i < model.length; ++i)
                            if (model[i].value === cur) {
                                currentIndex = i;
                                break;
                            }
                    }
                    onActivated: {
                        var v = model[currentIndex].value;
                        if (iconConfigDialog.context === "details")
                            root.st_widgetSunTimesMode = v;
                        else if (iconConfigDialog.context === "tooltip")
                            root.st_tooltipSunTimesMode = v;
                        else
                            root.st_panelSunTimesMode = v;
                    }
                }

                Kirigami.Separator {
                    visible: false
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    Layout.bottomMargin: 4
                }

                // Sunrise icon
                QQC2.Label {
                    text: i18n("Sunrise icon:")
                    font.bold: true
                    opacity: 0.85
                }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Layout.fillWidth: true

                    Kirigami.Icon {
                        source: {
                            var _w = iconConfigDialog.watchRaw();
                            var saved = iconConfigDialog.getIcon("suntimes-sunrise");
                            return saved.length > 0 ? saved : "weather-sunrise";
                        }
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                        Layout.alignment: Qt.AlignVCenter
                    }
                    QQC2.Button {
                        text: i18n("Browse…")
                        icon.name: "document-open"
                        onClicked: {
                            if (iconConfigDialog.context === "tooltip")
                                iconDialogTooltipRise.open();
                            else if (iconConfigDialog.context === "details")
                                iconDialogDetailsRise.open();
                            else
                                iconDialogRise.open();
                        }
                    }
                    QQC2.Button {
                        text: i18n("Reset")
                        icon.name: "edit-undo"
                        enabled: {
                            var _w = iconConfigDialog.watchRaw();
                            return iconConfigDialog.getIcon("suntimes-sunrise").length > 0;
                        }
                        onClicked: iconConfigDialog.setIcon("suntimes-sunrise", "")
                    }
                }

                // Sunset icon
                QQC2.Label {
                    text: i18n("Sunset icon:")
                    font.bold: true
                    opacity: 0.85
                }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Layout.fillWidth: true

                    Kirigami.Icon {
                        source: {
                            var _w = iconConfigDialog.watchRaw();
                            var saved = iconConfigDialog.getIcon("suntimes-sunset");
                            return saved.length > 0 ? saved : "weather-sunset";
                        }
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                        Layout.alignment: Qt.AlignVCenter
                    }
                    QQC2.Button {
                        text: i18n("Browse…")
                        icon.name: "document-open"
                        onClicked: {
                            if (iconConfigDialog.context === "tooltip")
                                iconDialogTooltipSet.open();
                            else if (iconConfigDialog.context === "details")
                                iconDialogDetailsSet.open();
                            else
                                iconDialogSet.open();
                        }
                    }
                    QQC2.Button {
                        text: i18n("Reset")
                        icon.name: "edit-undo"
                        enabled: {
                            var _w = iconConfigDialog.watchRaw();
                            return iconConfigDialog.getIcon("suntimes-sunset").length > 0;
                        }
                        onClicked: iconConfigDialog.setIcon("suntimes-sunset", "")
                    }
                }
            }

            // ── Moonphase picker (moonrise + moonset + mode) ────────────────
            ColumnLayout {
                visible: iconConfigDialog.isMoonphase
                spacing: Kirigami.Units.smallSpacing
                Layout.fillWidth: true

                // Mode selector
                QQC2.Label {
                    visible: false
                    text: i18n("Display mode:")
                    font.bold: true
                    opacity: 0.85
                }
                QQC2.ComboBox {
                    id: moonModeDialogCombo
                    visible: false
                    Layout.fillWidth: true
                    textRole: "text"
                    model: [
                        {
                            text: i18n("Phase + moonrise & moonset"),
                            value: "full"
                        },
                        {
                            text: i18n("Phase + upcoming rise/set"),
                            value: "upcoming"
                        },
                        {
                            text: i18n("Upcoming rise/set only"),
                            value: "upcoming-times"
                        },
                        {
                            text: i18n("Moon phase only"),
                            value: "phase"
                        },
                        {
                            text: i18n("Moonrise & moonset only"),
                            value: "times"
                        },
                        {
                            text: i18n("Moonrise only"),
                            value: "moonrise"
                        },
                        {
                            text: i18n("Moonset only"),
                            value: "moonset"
                        }
                    ]
                    function _currentMode() {
                        if (iconConfigDialog.context === "panel")
                            return root.st_panelMoonPhaseMode;
                        if (iconConfigDialog.context === "tooltip")
                            return root.st_tooltipMoonPhaseMode;
                        return root.st_widgetMoonMode;
                    }
                    Component.onCompleted: {
                        var cur = _currentMode();
                        for (var i = 0; i < model.length; ++i)
                            if (model[i].value === cur) {
                                currentIndex = i;
                                break;
                            }
                    }
                    onActivated: {
                        var v = model[currentIndex].value;
                        if (iconConfigDialog.context === "panel")
                            root.st_panelMoonPhaseMode = v;
                        else if (iconConfigDialog.context === "tooltip")
                            root.st_tooltipMoonPhaseMode = v;
                        else
                            root.st_widgetMoonMode = v;
                    }
                }

                Kirigami.Separator {
                    visible: false
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    Layout.bottomMargin: 4
                }

                // Moonrise icon
                QQC2.Label {
                    text: i18n("Moonrise icon:")
                    font.bold: true
                    opacity: 0.85
                }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Layout.fillWidth: true

                    Kirigami.Icon {
                        source: {
                            var _w = iconConfigDialog.watchRaw();
                            var saved = iconConfigDialog.getIcon("moonrise");
                            return saved.length > 0 ? saved : "weather-clear-night";
                        }
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                        Layout.alignment: Qt.AlignVCenter
                    }
                    QQC2.Button {
                        text: i18n("Browse…")
                        icon.name: "document-open"
                        onClicked: {
                            if (iconConfigDialog.context === "tooltip")
                                iconDialogTooltipMoonrise.open();
                            else if (iconConfigDialog.context === "details")
                                iconDialogDetailsMoonrise.open();
                            else
                                iconDialogMoonrise.open();
                        }
                    }
                    QQC2.Button {
                        text: i18n("Reset")
                        icon.name: "edit-undo"
                        enabled: {
                            var _w = iconConfigDialog.watchRaw();
                            return iconConfigDialog.getIcon("moonrise").length > 0;
                        }
                        onClicked: iconConfigDialog.setIcon("moonrise", "")
                    }
                }

                // Moonset icon
                QQC2.Label {
                    text: i18n("Moonset icon:")
                    font.bold: true
                    opacity: 0.85
                }
                RowLayout {
                    spacing: Kirigami.Units.smallSpacing
                    Layout.fillWidth: true

                    Kirigami.Icon {
                        source: {
                            var _w = iconConfigDialog.watchRaw();
                            var saved = iconConfigDialog.getIcon("moonset");
                            return saved.length > 0 ? saved : "weather-clear-night";
                        }
                        implicitWidth: Kirigami.Units.iconSizes.medium
                        implicitHeight: Kirigami.Units.iconSizes.medium
                        Layout.alignment: Qt.AlignVCenter
                    }
                    QQC2.Button {
                        text: i18n("Browse…")
                        icon.name: "document-open"
                        onClicked: {
                            if (iconConfigDialog.context === "tooltip")
                                iconDialogTooltipMoonset.open();
                            else if (iconConfigDialog.context === "details")
                                iconDialogDetailsMoonset.open();
                            else
                                iconDialogMoonset.open();
                        }
                    }
                    QQC2.Button {
                        text: i18n("Reset")
                        icon.name: "edit-undo"
                        enabled: {
                            var _w = iconConfigDialog.watchRaw();
                            return iconConfigDialog.getIcon("moonset").length > 0;
                        }
                        onClicked: iconConfigDialog.setIcon("moonset", "")
                    }
                }
            }
        }
    }

    // ── Panel config aliases ──────────────────────────────────────────────
    property string st_panelInfoMode: "single"
    property int st_panelScrollSeconds: 4
    property int st_panelMultiLines: 2
    property bool st_panelMultiAnimate: true
    property string st_panelMultilineIconStyle: "colorful"  // "symbolic" | "colorful"
    property int st_panelMultilineIconSize: 0      // 0 = auto; >0 = manual px
    property int st_panelIconSize: 22
    property int st_panelFontSize: 0
    property string st_panelItemOrder: "location;temperature;humidity"
    property string st_panelItemIcons: "location=1;condition=1;temperature=1;suntimes=1;wind=1;feelslike=1;humidity=1;pressure=1;moonphase=1;preciprate=1;uvindex=1;airquality=1;pollen=1;alerts=1;snowcover=1"
    property string st_panelSeparator: "\u2022"
    property string st_panelSunTimesMode: "upcoming"
    property string st_panelMoonPhaseMode: "full"   // "full" | "upcoming" | "upcoming-times" | "phase" | "times" | "moonrise" | "moonset"
    property int st_panelItemSpacing: 5
    property bool st_panelFillWidth: false
    property int st_panelWidth: 0      // 0 = auto; >0 = manual width (per-chip for single, text-col for multiline)

    // Simple mode sub‑options
    property int st_panelSimpleLayoutType: 0
    property string st_panelSimpleHorizontalContent: "both"
    property int st_panelSimpleWidgetOrder: 0
    property string st_panelSimpleIconStyle: "symbolic"
    property string st_panelSimpleClickAreaMode: "auto"
    property int st_panelSimpleClickAreaSize: 96
    property bool st_panelSimpleTempShadowEnabled: false
    property double st_panelSimpleTempShadowIntensity: 0.8
    property string st_panelSimpleTempShadowColor: ""   // empty = theme background
    property string st_simpleTempColor: ""              // empty = theme text color
    property bool st_simpleTempColorDynamic: false    // true = follow the forecast curve scale
    // Compressed badge options
    property string st_compressedBadgePosition: "bottom-right"
    property int st_compressedBadgeSpacing: 0
    property string st_compressedBadgeColor: ""
    property double st_compressedBadgeOpacity: 0.85
    property string st_traySimpleIconStyle: "symbolic"
    property string st_trayCompressedBadgePosition: "bottom-right"
    property int st_trayCompressedBadgeSpacing: 0
    property string st_trayCompressedBadgeColor: ""
    property double st_trayCompressedBadgeOpacity: 0.85

    // ── Widget config aliases ─────────────────────────────────────────────
    property string st_forecastLayout: "rows"
    property int st_forecastDays: 5
    property bool st_forecastShowSunEvents: true
    property bool st_forecastShowToday: true
    property string st_forecastHourlyLayout: "cards"
    property bool st_forecastAutoOpen: true
    property bool st_forecastExpandAll: false
    property bool st_forecastShowLayoutTabs: true
    property bool st_forecastAnimations: true
    property bool st_forecastShowPastHours: false
    property bool st_forecastShowTemp: true
    property bool st_forecastShowWind: true
    property bool st_forecastShowPressure: false
    property bool st_forecastShowKpIndex: false
    property bool st_forecastShowUvIndex: false
    property bool st_forecastShowPrecipSum: false
    property bool st_forecastShowVisibility: false
    property string st_forecastGraphOrder: "temp;wind;pressure;kp;uv;precip;vis"
    property string st_forecastHourlyGraphOrder: "temp;wind;pressure;kp;uv;precip;vis"
    property string st_forecastGraphColors: ""          // "wind=#66bb6a;uv=#ffb300": own colors of the daily graphs
    property string st_forecastHourlyGraphColors: ""    // the same for the hourly graphs
    property string st_forecastGraphsMode: "separate"       // daily "Graphs" layout: "separate" | "compact"
    property string st_forecastHourlyGraphsMode: "separate" // the same for the hourly graphs
    property bool st_forecastGraphDots: false               // show data-point dots on daily graphs
    property bool st_forecastHourlyGraphDots: false         // show data-point dots on hourly graphs
    property bool st_forecastHourlyShowTemp: true
    property bool st_forecastHourlyShowPrecipProb: true
    property bool st_forecastHourlyShowWind: true
    property bool st_forecastHourlyShowPressure: false
    property bool st_forecastHourlyShowKpIndex: false
    property bool st_forecastHourlyShowUvIndex: false
    property bool st_forecastHourlyShowPrecipSum: false
    property bool st_forecastHourlyShowVisibility: false
    property bool st_roundValues: true
    property bool st_showUpdateText: true
    // Issue #7: widgetDetailsOrder replaces individual booleans
    property string st_widgetDetailsOrder: "feelslike;humidity;pressure;wind;dewpoint;visibility;moonphase;suntimes"
    property string st_widgetDetailsItemIcons: "feelslike=1;humidity=1;pressure=1;wind=1;suntimes=1;dewpoint=1;visibility=1;moonphase=1;preciprate=1;uvindex=1;airquality=1;pollen=1;alerts=1;snowcover=1"
    property string st_widgetDetailsCustomIcons: ""
    property string st_widgetDetailsLayout: "cards2"  // "cards2" | "list"
    property bool st_detailsAnimations: false          // animated scenes in the expanded Details cards
    property string st_widgetSunTimesMode: "both"   // "both" | "sunrise" | "sunset" | "upcoming"
    property string st_widgetMoonMode: "full"        // "full" | "upcoming" | "times"
    property int st_widgetIconSize: 16
    property string st_widgetIconTheme: "symbolic"   // "kde" | "wi-font" | "flat-color" | "symbolic" | "3d-oxygen" | "meteocons"
    property string st_conditionIconTheme: "kde"      // controls main hero condition icon in widget popup
    property string st_widgetConditionCustomIcons: ""   // custom per-condition icons for the widget popup
    property bool st_iconGlowEnabled: false           // static glow behind weather icons
    property double st_iconGlowIntensity: 0.85        // glow strength 0.1-1.0
    property string st_widgetLayoutMode: "advanced"  // "advanced" | "simple"
    property string st_widgetSimpleDetailsOrder: "humidity;pressure;preciprate;precipsum"
    property string st_widgetSimpleDetailsItemIcons: "humidity=1;pressure=1;preciprate=1;precipsum=1"
    property bool st_headerShowLocation: true
    property bool st_headerShowSwitchLocation: true
    property bool st_headerShowPinButton: true
    property bool st_headerShowDetectButton: true
    property bool st_headerShowRefreshButton: true
    property bool st_headerShowLayoutButton: true
    property bool st_headerShowDateTime: false
    property string st_headerDateFormat: "locale-long"
    property string st_headerTimeFormat: "locale"
    property string st_displayDateFormat: ""
    property string st_displayTimeFormat: ""
    property bool st_simpleShowForecast: true
    property bool st_simpleShowSunriseSunset: true
    property bool st_simpleShowForecastCompass: true
    property bool st_simpleShowStatsChips: true
    property string st_simpleForecastLayout: "cards"  // Simple mode daily forecast: "rows" (List) | "cards" | "strip" | "graphs"
    // Simple mode, "Graphs" layout: the details shown under the pointer (all on by default)
    property bool st_simpleForecastShowWind: true
    property bool st_simpleForecastShowPressure: true
    property bool st_simpleForecastShowKpIndex: true
    property bool st_simpleForecastShowUvIndex: true
    property bool st_simpleForecastShowVisibility: true
    property string st_widgetDefaultTab: "details"  // "details" | "forecast" | "radar" | "history"
    // Semicolon-separated tab ids ("details;forecast;radar;history"), "none" = all hidden.
    // Legacy values "both" (= all) and a single tab id are still understood.
    property string st_widgetVisibleTabs: "details;forecast;radar;history"
    // Where the tab bar sits in the widget: "top" | "bottom"
    property string st_widgetTabsPosition: "top"
    // Keep Details / Forecast / History built in the background so the popup opens at once.
    property bool st_popupKeepLoaded: false
    // Order of ALL tab ids in the tab bar (drag-and-drop list in Widget > General).
    // Only the order matters here; which tabs are shown is st_widgetVisibleTabs.
    property string st_widgetTabOrder: "details;forecast;radar;history"
    property string st_widgetMinWidthMode: "auto"   // "auto" = 750, "manual" = user-set
    property int st_widgetMinWidth: 750
    property string st_widgetMinHeightMode: "auto"
    property int st_widgetMinHeight: 750

    // ✦ NEW: Cards height properties ✦
    property bool st_widgetCardsHeightAuto: true
    property int st_widgetCardsHeight: 44
    property bool st_widgetExpandedCardsHeightAuto: false
    property int st_widgetExpandedCardsHeight: 200

    // ✦ NEW: Expanded card items visibility ✦
    // Comma-separated lists of visible items in expanded views
    property string st_aqiExpandedItems: "pm2_5,pm10,no2,o3,so2,co"
    property string st_pollenExpandedItems: "alder,birch,grass,mugwort,olive,ragweed"
    property string st_spaceWeatherExpandedItems: "gscale,kp,solarwind,aurora,bz,xray"

    // ── Tooltip config aliases ────────────────────────────────────────────
    property string st_tooltipItemOrder: "temperature;wind;humidity;pressure;suntimes"
    property string st_tooltipItemIcons: "temperature=1;condition=1;feelslike=1;wind=1;humidity=1;pressure=1;suntimes=1;moonphase=1;preciprate=1;uvindex=1;airquality=1;pollen=1;alerts=1;snowcover=1"
    property string st_tooltipIconTheme: "symbolic"
    property int st_tooltipIconSize: 22
    property string st_tooltipCustomIcons: ""
    property bool st_tooltipEnabled: true
    property bool st_tooltipUseIcons: true
    property string st_tooltipSunTimesMode: "both" // "both" | "sunrise" | "sunset" | "upcoming"
    property string st_tooltipMoonPhaseMode: "full"  // "full" | "upcoming" | "upcoming-times" | "phase" | "times" | "moonrise" | "moonset"
    property string st_tooltipLocationWrap: "truncate"  // "truncate" | "wrap"
    property string st_tooltipWidthMode: "auto"
    property int st_tooltipWidthManual: 320
    property string st_tooltipHeightMode: "auto"
    property int st_tooltipHeightManual: 300

    // ── Calendar first day of week (-1 = region default) ─────────────────
    property int st_calendarFirstDayOfWeek: -1


    // ── Dual temperature display ──────────────────────────────────────────
    property bool st_dualTempEnabled: false
    property string st_dualTempSeparator: " / "
    property bool st_dualTempInWidget: true
    property bool st_dualTempInPanel: true
    property bool st_dualTempInTooltip: true
    property bool st_dualTempSwapOrder: false

    // ── Air pressure level: "sea" (sea level) | "station" (ground level) ──
    property string st_pressureMode: "sea"

    // ── Units config aliases (Issue #8) ──────────────────────────────────
    property string st_unitsMode: "metric"
    property string st_temperatureUnit: "C"
    property string st_pressureUnit: "hPa"
    property string st_windSpeedUnit: "kmh"
    property string st_precipitationUnit: "mm"
    property bool st_showTempUnit: false

    // ── Air quality standard override ──────────────────────────────────────
    // "auto" resolves US AQI / European CAQI / Canadian AQHI from the
    // location's country code; otherwise an explicit "us" | "eu" | "ca".
    property string st_aqiStandard: "auto"
    // Show more than one standard side by side instead of the single
    // resolved/overridden one above - any combination of the three. When
    // any of these is true, st_aqiStandard's UI control is read-only
    // (ConfigMiscTab.qml), since these switches take over what's shown.
    property bool st_aqiShowUs: false
    property bool st_aqiShowEu: false
    property bool st_aqiShowCa: false

    // Debug mode (Misc tab -> Debug), applied live so this dialog's own traces start/stop at once.
    property bool st_debugMode: false
    onSt_debugModeChanged: Dbg.setEnabled(st_debugMode, "toggled in this dialog")

    // ── Font config aliases ───────────────────────────────────────────────
    property bool st_useSystemFont: true
    property string st_fontFamily: "Noto Sans"
    property int st_fontSize: 11
    property bool st_fontBold: false

    // ── Panel font config aliases ─────────────────────────────────────────
    property bool st_panelUseSystemFont: true
    property string st_panelFontFamily: ""
    property bool st_panelFontBold: false

    // ── Panel icon theme ("wi-font" | "symbolic" | "flat-color" |
    //                     "3d-oxygen" | "meteocons" | "3d-adwaita" | "kde") ─────
    property string st_panelIconTheme: "symbolic"
    property string st_panelSymbolicVariant: "dark"  // "dark" | "light" for symbolic SVG theme
    property string st_panelCustomIcons: ""      // "id=iconName;id=iconName;..." for custom theme

    // Manual size properties for simple mode
    property string st_simpleIconSizeMode: "auto"
    property int st_simpleIconSizeManual: 32
    property string st_simpleFontSizeMode: "auto"
    property int st_simpleFontSizeManual: 14
    property int st_simpleIconAutoSz: 0   // written by CompactView; read-only here
    property int st_simpleFontAutoSz: 0   // written by CompactView; read-only here
    // Panel geometry written back by CompactView so the config page can
    // recompute auto/large sizes for the CURRENTLY SELECTED layout type even
    // before the user clicks Apply (config dialog buffers st_* values).
    property int st_simplePanelDim: 48        // geometry allocated by Plasma
    property int st_simplePanelLargeDim: 0    // reconstructed full panel thickness
    property bool st_simplePanelIsVertical: false

    // Compute auto/large icon size for a given layout type and mode using
    // the matching live panel dim.
    // Mirrors CompactView simpleIconSz formula exactly.
    function _autoIconSz(lt, mode) {
        var dim = mode === "large" && root.st_simplePanelLargeDim > 0 ? root.st_simplePanelLargeDim : (root.st_simplePanelDim > 0 ? root.st_simplePanelDim : 48);
        if (root.st_simplePanelIsVertical)
            return lt === 0 ? Math.max(16, Math.round(dim / 2)) : Math.max(16, dim);
        else
            return lt === 1 ? Math.max(16, Math.round(dim / 2)) : Math.max(16, dim);
    }
    // Compute auto/large font size for a given layout type and mode using
    // the matching live panel dim.
    // Mirrors CompactView simpleFontSz formula exactly.
    function _autoFontSz(lt, mode) {
        var dim = mode === "large" && root.st_simplePanelLargeDim > 0 ? root.st_simplePanelLargeDim : (root.st_simplePanelDim > 0 ? root.st_simplePanelDim : 48);
        if (root.st_simplePanelIsVertical)
            return Math.max(8, Math.round(dim / 3));
        else
            return lt === 1 || lt === 2 ? Math.max(8, Math.round(dim / 3)) : Math.max(8, Math.round(dim * 11 / 24));
    }

    // ── Custom icon map helpers ──────────────────────────────────────────
    function parseCustomIcons(raw) {
        var m = {};
        if (!raw || raw.length === 0)
            return m;
        raw.split(";").forEach(function (pair) {
            var kv = pair.split("=");
            if (kv.length === 2 && kv[0].trim().length > 0)
                m[kv[0].trim()] = kv[1].trim();
        });
        return m;
    }
    function serializeCustomIcons(map) {
        var parts = [];
        for (var k in map)
            if (map.hasOwnProperty(k) && map[k].length > 0)
                parts.push(k + "=" + map[k]);
        return parts.join(";");
    }
    function setCustomIcon(itemId, iconName) {
        var m = parseCustomIcons(root.st_panelCustomIcons);
        if (iconName.length > 0)
            m[itemId] = iconName;
        else
            delete m[itemId];
        root.st_panelCustomIcons = serializeCustomIcons(m);
    }
    function getCustomIcon(itemId) {
        var m = parseCustomIcons(root.st_panelCustomIcons);
        return (itemId in m) ? m[itemId] : "";
    }
    // ── Tooltip custom icon map helpers ──────────────────────────────────
    function setTooltipCustomIcon(itemId, iconName) {
        var m = parseCustomIcons(root.st_tooltipCustomIcons);
        if (iconName.length > 0)
            m[itemId] = iconName;
        else
            delete m[itemId];
        root.st_tooltipCustomIcons = serializeCustomIcons(m);
    }
    function getTooltipCustomIcon(itemId) {
        var m = parseCustomIcons(root.st_tooltipCustomIcons);
        return (itemId in m) ? m[itemId] : "";
    }
    // ── Details custom icon map helpers ──────────────────────────────────
    function setDetailsCustomIcon(itemId, iconName) {
        var m = parseCustomIcons(root.st_widgetDetailsCustomIcons);
        if (iconName.length > 0)
            m[itemId] = iconName;
        else
            delete m[itemId];
        root.st_widgetDetailsCustomIcons = serializeCustomIcons(m);
    }
    function getDetailsCustomIcon(itemId) {
        var m = parseCustomIcons(root.st_widgetDetailsCustomIcons);
        return (itemId in m) ? m[itemId] : "";
    }

    // ─────────────────────────────────────────────────────────────────────
    // Panel item definitions (Issue #3: feelslike uses F055, not F05D)
    // ─────────────────────────────────────────────────────────────────────
    readonly property var allPanelItemDefs: [
        {
            itemId: "condition",
            label: i18n("Condition"),
            description: i18n("Weather icon + condition text"),
            wiChar: "\uF00D",
            iconFallback: "weather-clear"
        },
        {
            itemId: "temperature",
            label: i18n("Temperature"),
            description: i18n("Current temperature"),
            wiChar: "\uF055",
            iconFallback: "thermometer"
        },
        {
            itemId: "suntimes",
            label: i18n("Sunrise/Sunset"),
            description: i18n("Sunrise and sunset times"),
            wiChar: "\uF051",
            iconFallback: "weather-clear-night"
        },
        {
            itemId: "wind",
            label: i18n("Wind"),
            description: i18n("Wind speed and direction"),
            wiChar: "\uF059",
            iconFallback: "weather-windy"
        },
        // Issue #3: feelslike now uses F055 (thermometer), not F05D
        {
            itemId: "feelslike",
            label: i18n("Feels Like"),
            description: i18n("Apparent (feels-like) temperature"),
            wiChar: "\uF055",
            iconFallback: "thermometer"
        },
        {
            itemId: "humidity",
            label: i18n("Humidity"),
            description: i18n("Relative humidity percentage"),
            wiChar: "\uF07A",
            iconFallback: "weather-showers"
        },
        {
            itemId: "pressure",
            label: i18n("Pressure"),
            description: i18n("Atmospheric pressure"),
            wiChar: "\uF079",
            iconFallback: "weather-overcast"
        },
        {
            itemId: "location",
            label: i18n("Location Name"),
            description: i18n("City / location name"),
            wiChar: "\uF0B1",
            iconFallback: "mark-location"
        },
        {
            itemId: "moonphase",
            label: i18n("Moon Phase"),
            description: i18n("Current moon phase"),
            wiChar: "\uF0D0",
            iconFallback: "weather-clear-night"
        },
        {
            itemId: "preciprate",
            label: i18n("Precipitation"),
            description: i18n("Precipitation rate (mm/h)"),
            wiChar: "\uF04E",
            iconFallback: "weather-showers"
        },
        {
            itemId: "precipsum",
            label: i18n("Precipitation Sum"),
            description: i18n("Today's total precipitation (mm/in)"),
            wiChar: "\uF07C",
            iconFallback: "flood"
        },
        {
            itemId: "uvindex",
            label: i18n("UV Index"),
            description: i18n("Ultraviolet index"),
            wiChar: "\uF072",
            iconFallback: "weather-clear"
        },
        {
            itemId: "airquality",
            label: i18n("Air Quality"),
            description: i18n("Air quality index"),
            wiChar: "\uF074",
            iconFallback: "weather-many-clouds"
        },
        {
            itemId: "pollen",
            label: i18n("Pollen"),
            description: i18n("Dominant pollen type and index"),
            wiChar: "\uF082",
            iconFallback: "sandstorm"
        },
        {
            itemId: "spaceweather",
            label: i18n("Space Weather"),
            description: i18n("NOAA Kp index and geomagnetic activity"),
            wiChar: "\uF06E",
            iconFallback: "weather-clear-night"
        },
        {
            itemId: "alerts",
            label: i18n("Alerts"),
            description: i18n("Weather alerts"),
            wiChar: "\uF0CE",
            iconFallback: "weather-storm"
        },
        {
            itemId: "snowcover",
            label: i18n("Snow Cover"),
            description: i18n("Snow depth (cm/in)"),
            wiChar: "\uF076",
            iconFallback: "weather-snow-scattered"
        },
        {
            itemId: "datetime",
            label: i18n("Date / Time"),
            description: i18n("Current date and/or time"),
            wiChar: "\uF08C",
            iconFallback: "clock"
        }
    ]

    // Widget details item definitions - with wi-font icons matching Panel items
    readonly property var allDetailsDefs: [
        {
            itemId: "feelslike",
            label: i18n("Feels Like"),
            description: i18n("Apparent temperature"),
            wiChar: "\uF055",
            iconFallback: "thermometer"
        },
        {
            itemId: "humidity",
            label: i18n("Humidity"),
            description: i18n("Relative humidity %"),
            wiChar: "\uF07A",
            iconFallback: "weather-showers"
        },
        {
            itemId: "pressure",
            label: i18n("Pressure"),
            description: i18n("Atmospheric pressure"),
            wiChar: "\uF079",
            iconFallback: "weather-overcast"
        },
        {
            itemId: "wind",
            label: i18n("Wind"),
            description: i18n("Wind speed + direction"),
            wiChar: "\uF050",
            iconFallback: "weather-windy"
        },
        {
            itemId: "suntimes",
            label: i18n("Sunrise/Sunset"),
            description: i18n("Sun rise & set times"),
            wiChar: "\uF051",
            iconFallback: "weather-clear"
        },
        {
            itemId: "dewpoint",
            label: i18n("Dew Point"),
            description: i18n("Dew point temperature"),
            wiChar: "\uF078",
            iconFallback: "raindrop"
        },
        {
            itemId: "visibility",
            label: i18n("Visibility"),
            description: i18n("Visibility distance"),
            wiChar: "\uF0B6",
            iconFallback: "weather-fog"
        },
        {
            itemId: "moonphase",
            label: i18n("Moon phase and moonrise/moonset"),
            description: i18n("Moon phase, moonrise & moonset"),
            wiChar: "\uF0D0",
            iconFallback: "weather-clear-night"
        },
        {
            itemId: "preciprate",
            label: i18n("Precipitation"),
            description: i18n("Precipitation rate (mm/h)"),
            wiChar: "\uF04E",
            iconFallback: "weather-showers"
        },
        {
            itemId: "precipsum",
            label: i18n("Precipitation Sum"),
            description: i18n("Today's total precipitation (mm/in)"),
            wiChar: "\uF07C",
            iconFallback: "flood"
        },
        {
            itemId: "uvindex",
            label: i18n("UV Index"),
            description: i18n("Ultraviolet index"),
            wiChar: "\uF072",
            iconFallback: "weather-clear"
        },
        {
            itemId: "airquality",
            label: i18n("Air Quality"),
            description: i18n("Air quality index"),
            wiChar: "\uF074",
            iconFallback: "weather-many-clouds"
        },
        {
            itemId: "pollen",
            label: i18n("Pollen"),
            description: i18n("Dominant pollen type and index"),
            wiChar: "\uF082",
            iconFallback: "sandstorm"
        },
        {
            itemId: "spaceweather",
            label: i18n("Space Weather"),
            description: i18n("NOAA Kp index and geomagnetic activity"),
            wiChar: "\uF06E",
            iconFallback: "weather-clear-night"
        },
        {
            itemId: "alerts",
            label: i18n("Alerts"),
            description: i18n("Weather alerts"),
            wiChar: "\uF0CE",
            iconFallback: "weather-storm"
        },
        {
            itemId: "snowcover",
            label: i18n("Snow Cover"),
            description: i18n("Snow depth (cm/in)"),
            wiChar: "\uF076",
            iconFallback: "weather-snow-scattered"
        },
        {
            itemId: "datetime",
            label: i18n("Date / Time"),
            description: i18n("Current date and/or time"),
            wiChar: "\uF08C",
            iconFallback: "clock"
        },
        {
            itemId: "nextrain",
            label: i18n("Next Rain"),
            description: i18n("When rain starts or stops (hourly forecast)"),
            wiChar: "\uF084",
            iconFallback: "weather-showers"
        },
        {
            itemId: "outside",
            label: i18n("Best Time Outside"),
            description: i18n("Best hours for walking, running or cycling"),
            wiChar: "\uF00D",
            iconFallback: "weather-clear"
        },
        {
            itemId: "yesterday",
            label: i18n("Recent Days"),
            description: i18n("Against yesterday, and a chart of the past days (not for every provider)"),
            wiChar: "\uF055",
            iconFallback: "thermometer"
        }
    ]

    // Tooltip item definitions - with wi-font icons matching Panel items
    readonly property var allTooltipDefs: [
        {
            itemId: "temperature",
            label: i18n("Temperature"),
            description: i18n("Current temperature"),
            wiChar: "\uF055",
            iconFallback: "thermometer"
        },
        {
            itemId: "condition",
            label: i18n("Condition"),
            description: i18n("Weather condition text"),
            wiChar: "\uF013",
            iconFallback: "weather-few-clouds"
        },
        {
            itemId: "feelslike",
            label: i18n("Feels Like"),
            description: i18n("Apparent temperature"),
            wiChar: "\uF055",
            iconFallback: "thermometer"
        },
        {
            itemId: "wind",
            label: i18n("Wind"),
            description: i18n("Wind speed + direction"),
            wiChar: "\uF050",
            iconFallback: "weather-windy"
        },
        {
            itemId: "humidity",
            label: i18n("Humidity"),
            description: i18n("Relative humidity %"),
            wiChar: "\uF07A",
            iconFallback: "weather-showers"
        },
        {
            itemId: "pressure",
            label: i18n("Pressure"),
            description: i18n("Atmospheric pressure"),
            wiChar: "\uF079",
            iconFallback: "weather-overcast"
        },
        {
            itemId: "suntimes",
            label: i18n("Sunrise/Sunset"),
            description: i18n("Sun rise & set times"),
            wiChar: "\uF051",
            iconFallback: "weather-clear"
        },
        {
            itemId: "moonphase",
            label: i18n("Moon phase and moonrise/moonset"),
            description: i18n("Moon phase, moonrise & moonset"),
            wiChar: "\uF0D0",
            iconFallback: "weather-clear-night"
        },
        {
            itemId: "preciprate",
            label: i18n("Precipitation"),
            description: i18n("Precipitation rate (mm/h)"),
            wiChar: "\uF04E",
            iconFallback: "weather-showers"
        },
        {
            itemId: "precipsum",
            label: i18n("Precipitation Sum"),
            description: i18n("Today's total precipitation (mm/in)"),
            wiChar: "\uF07C",
            iconFallback: "flood"
        },
        {
            itemId: "uvindex",
            label: i18n("UV Index"),
            description: i18n("Ultraviolet index"),
            wiChar: "\uF072",
            iconFallback: "weather-clear"
        },
        {
            itemId: "airquality",
            label: i18n("Air Quality"),
            description: i18n("Air quality index"),
            wiChar: "\uF074",
            iconFallback: "weather-many-clouds"
        },
        {
            itemId: "pollen",
            label: i18n("Pollen"),
            description: i18n("Dominant pollen type and index"),
            wiChar: "\uF082",
            iconFallback: "sandstorm"
        },
        {
            itemId: "spaceweather",
            label: i18n("Space Weather"),
            description: i18n("NOAA Kp index and geomagnetic activity"),
            wiChar: "\uF06E",
            iconFallback: "solar-eclipse"
        },
        {
            itemId: "alerts",
            label: i18n("Alerts"),
            description: i18n("Weather alerts"),
            wiChar: "\uF0CE",
            iconFallback: "weather-storm"
        },
        {
            itemId: "snowcover",
            label: i18n("Snow Cover"),
            description: i18n("Snow depth (cm/in)"),
            wiChar: "\uF076",
            iconFallback: "weather-snow-scattered"
        },
        {
            itemId: "datetime",
            label: i18n("Date / Time"),
            description: i18n("Current date and/or time"),
            wiChar: "\uF08C",
            iconFallback: "clock"
        }
    ]

    // ── Working models ────────────────────────────────────────────────────
    ListModel {
        id: panelWorkingModel
    }
    ListModel {
        id: detailsWorkingModel
    }
    ListModel {
        id: simpleWorkingModel
    }
    ListModel {
        id: tooltipWorkingModel
    }

    // ─────────────────────────────────────────────────────────────────────
    // Panel items helpers
    // ─────────────────────────────────────────────────────────────────────
    function parsePanelItemIcons() {
        var raw = st_panelItemIcons || "";
        var map = {};
        raw.split(";").forEach(function (pair) {
            var kv = pair.split("=");
            if (kv.length === 2)
                map[kv[0].trim()] = (kv[1].trim() === "1");
        });
        return map;
    }
    function serializePanelItemIcons(map) {
        return allPanelItemDefs.map(function (d) {
            var v = (d.itemId in map) ? map[d.itemId] : true;
            return d.itemId + "=" + (v !== false ? "1" : "0");
        }).join(";");
    }
    /**
     * _initItemModel - shared helper for panel / details / tooltip item lists.
     * model     : ListModel to populate
     * defs      : allPanelItemDefs / allDetailsDefs / allTooltipDefs
     * orderStr  : semicolon-separated enabled order string
     * extraFn   : optional function(def, tok, iconMap) → extra fields object
     */
    function _initItemModel(model, defs, orderStr, extraFn) {
        model.clear();
        var enabled = orderStr.split(";").map(function (t) {
            return t.trim();
        }).filter(function (t) {
            return t.length > 0;
        });
        enabled.forEach(function (tok) {
            for (var j = 0; j < defs.length; ++j) {
                if (defs[j].itemId === tok) {
                    var entry = {
                        itemId: defs[j].itemId,
                        itemLabel: defs[j].label,
                        itemDesc: defs[j].description,
                        itemEnabled: true,
                        itemWiChar: defs[j].wiChar,
                        itemFallback: defs[j].iconFallback
                    };
                    if (extraFn)
                        Object.assign(entry, extraFn(defs[j], tok));
                    model.append(entry);
                    break;
                }
            }
        });
        defs.forEach(function (def) {
            if (enabled.indexOf(def.itemId) < 0) {
                var entry = {
                    itemId: def.itemId,
                    itemLabel: def.label,
                    itemDesc: def.description,
                    itemEnabled: false,
                    itemWiChar: def.wiChar,
                    itemFallback: def.iconFallback
                };
                if (extraFn)
                    Object.assign(entry, extraFn(def, def.itemId));
                model.append(entry);
            }
        });
    }

    function initPanelModel() {
        var iconMap = parsePanelItemIcons();
        _initItemModel(panelWorkingModel, allPanelItemDefs, st_panelItemOrder, function (def, tok) {
            return {
                itemShowIcon: (tok in iconMap) ? iconMap[tok] : true
            };
        });
    }
    function firstPanelDisabledIndex() {
        for (var i = 0; i < panelWorkingModel.count; ++i)
            if (!panelWorkingModel.get(i).itemEnabled)
                return i;
        return -1;
    }
    function applyPanelItems() {
        var ids = [], iconMap = {};
        for (var i = 0; i < panelWorkingModel.count; ++i) {
            var item = panelWorkingModel.get(i);
            iconMap[item.itemId] = item.itemShowIcon;
            if (item.itemEnabled)
                ids.push(item.itemId);
        }
        st_panelItemOrder = ids.join(";");
        st_panelItemIcons = serializePanelItemIcons(iconMap);
    }

    // ─────────────────────────────────────────────────────────────────────
    // Simple mode items helpers  (chip-only subset - no wind/moonphase/condition)
    // ─────────────────────────────────────────────────────────────────────
    readonly property var allSimpleDefs: allDetailsDefs.filter(function (d) {
        return ["wind", "moonphase", "condition", "suntimes", "nextrain", "outside", "yesterday"].indexOf(d.itemId) < 0;
    })
    function parseSimpleItemIcons() {
        var raw = st_widgetSimpleDetailsItemIcons || "";
        var map = {};
        raw.split(";").forEach(function (pair) {
            var kv = pair.split("=");
            if (kv.length === 2)
                map[kv[0].trim()] = (kv[1].trim() === "1");
        });
        return map;
    }
    function serializeSimpleItemIcons(map) {
        return allSimpleDefs.map(function (d) {
            var v = (d.itemId in map) ? map[d.itemId] : true;
            return d.itemId + "=" + (v !== false ? "1" : "0");
        }).join(";");
    }
    function initSimpleModel() {
        var raw = (st_widgetSimpleDetailsOrder || "humidity;pressure;preciprate;precipsum").split(";").map(function (t) {
            return t.trim();
        }).filter(function (t) {
            return t.length > 0;
        });
        var iconMap = parseSimpleItemIcons();
        _initItemModel(simpleWorkingModel, allSimpleDefs, raw.join(";"), function (def, tok) {
            return {
                itemShowIcon: (tok in iconMap) ? iconMap[tok] : true
            };
        });
    }
    function applySimpleItems() {
        var ids = [], iconMap = {};
        for (var i = 0; i < simpleWorkingModel.count; ++i) {
            var item = simpleWorkingModel.get(i);
            iconMap[item.itemId] = item.itemShowIcon;
            if (item.itemEnabled)
                ids.push(item.itemId);
        }
        st_widgetSimpleDetailsOrder = ids.join(";");
        st_widgetSimpleDetailsItemIcons = serializeSimpleItemIcons(iconMap);
    }
    function firstSimpleDisabledIndex() {
        for (var i = 0; i < simpleWorkingModel.count; ++i)
            if (!simpleWorkingModel.get(i).itemEnabled)
                return i;
        return -1;
    }

    // ─────────────────────────────────────────────────────────────────────
    // Details items helpers
    // ─────────────────────────────────────────────────────────────────────
    function parseDetailsItemIcons() {
        var raw = st_widgetDetailsItemIcons || "";
        var map = {};
        raw.split(";").forEach(function (pair) {
            var kv = pair.split("=");
            if (kv.length === 2)
                map[kv[0].trim()] = (kv[1].trim() === "1");
        });
        return map;
    }
    function serializeDetailsItemIcons(map) {
        return allDetailsDefs.map(function (d) {
            var v = (d.itemId in map) ? map[d.itemId] : true;
            return d.itemId + "=" + (v !== false ? "1" : "0");
        }).join(";");
    }
    function initDetailsModel() {
        // Ensure arc cards always present (migrate old configs)
        var raw = st_widgetDetailsOrder.split(";").map(function (t) {
            return t.trim();
        }).filter(function (t) {
            return t.length > 0;
        });
        if (raw.indexOf("suntimes") < 0)
            raw.push("suntimes");
        if (raw.indexOf("moonphase") < 0)
            raw.push("moonphase");
        var iconMap = parseDetailsItemIcons();
        _initItemModel(detailsWorkingModel, allDetailsDefs, raw.join(";"), function (def, tok) {
            return {
                itemShowIcon: (tok in iconMap) ? iconMap[tok] : true
            };
        });
    }
    function applyDetailsItems() {
        var ids = [], iconMap = {};
        for (var i = 0; i < detailsWorkingModel.count; ++i) {
            var item = detailsWorkingModel.get(i);
            iconMap[item.itemId] = item.itemShowIcon;
            if (item.itemEnabled)
                ids.push(item.itemId);
        }
        st_widgetDetailsOrder = ids.join(";");
        st_widgetDetailsItemIcons = serializeDetailsItemIcons(iconMap);
    }
    function firstDetailsDisabledIndex() {
        for (var i = 0; i < detailsWorkingModel.count; ++i)
            if (!detailsWorkingModel.get(i).itemEnabled)
                return i;
        return -1;
    }

    // ─────────────────────────────────────────────────────────────────────
    // Tooltip items helpers
    // ─────────────────────────────────────────────────────────────────────
    function parseTooltipItemIcons() {
        var raw = st_tooltipItemIcons || "";
        var map = {};
        raw.split(";").forEach(function (pair) {
            var kv = pair.split("=");
            if (kv.length === 2)
                map[kv[0].trim()] = (kv[1].trim() === "1");
        });
        return map;
    }
    function serializeTooltipItemIcons(map) {
        return allTooltipDefs.map(function (d) {
            var v = (d.itemId in map) ? map[d.itemId] : true;
            return d.itemId + "=" + (v !== false ? "1" : "0");
        }).join(";");
    }
    function firstTooltipDisabledIndex() {
        for (var i = 0; i < tooltipWorkingModel.count; ++i)
            if (!tooltipWorkingModel.get(i).itemEnabled)
                return i;
        return -1;
    }
    function initTooltipModel() {
        var iconMap = parseTooltipItemIcons();
        _initItemModel(tooltipWorkingModel, allTooltipDefs, st_tooltipItemOrder, function (def, tok) {
            return {
                itemShowIcon: (tok in iconMap) ? iconMap[tok] : true
            };
        });
    }
    function applyTooltipItems() {
        var ids = [], iconMap = {};
        for (var i = 0; i < tooltipWorkingModel.count; ++i) {
            var item = tooltipWorkingModel.get(i);
            iconMap[item.itemId] = item.itemShowIcon;
            if (item.itemEnabled)
                ids.push(item.itemId);
        }
        st_tooltipItemOrder = ids.join(";");
        st_tooltipItemIcons = serializeTooltipItemIcons(iconMap);
    }

    // ─────────────────────────────────────────────────────────────────────
    // Combo init helper
    // ─────────────────────────────────────────────────────────────────────
    // Component.onCompleted intentionally removed:
    // Each ComboBox initialises itself via its own Component.onCompleted.
    // The root's onCompleted fires before the deferred mainPage Component is
    // instantiated by StackView, so any ID references (panelModeCombo etc.)
    // are undefined at that point - self-init inside each ComboBox is the fix.

    // ══════════════════════════════════════════════════════════════════════
    // TAB BAR - 4 tabs: Panel, Widget, Tooltip, Units
    // ══════════════════════════════════════════════════════════════════════
    header: PlasmaComponents3.TabBar {
        id: tabBar
        visible: stack.depth <= 1

        PlasmaComponents3.TabButton {
            icon.name: "view-list-details"
            text: root.isSystemTrayConfig ? i18n("System tray") : i18n("Panel")
        }
        PlasmaComponents3.TabButton {
            icon.name: "plasma-symbolic"
            text: i18n("Widget")
        }
        PlasmaComponents3.TabButton {
            icon.name: "preferences-desktop-feedback"
            text: i18n("Tooltip")
        }
        PlasmaComponents3.TabButton {
            icon.name: "preferences-desktop"
            text: i18n("Misc")
        }
    }

    QQC2.StackView {
        id: stack
        anchors.fill: parent
        initialItem: mainPage
    }

    // ════════════════════════════════════════════════════════════════════════
    // MAIN PAGE - StackLayout switches tabs
    // ════════════════════════════════════════════════════════════════════════
    Component {
        id: mainPage
        Kirigami.ScrollablePage {
            anchors.fill: parent
            // Tab pages live in a plain ColumnLayout and only the selected one is visible.
            // A StackLayout is as tall as its TALLEST page, which left empty space and a
            // permanent scrollbar under the shorter tabs; layouts ignore hidden items.
            ColumnLayout {
                Layout.fillWidth: true

                // TAB 0 - PANEL
                ColumnLayout {
                    visible: tabBar.currentIndex === 0
                    // The InlineMessage is a SIBLING of ConfigPanelTab, not a
                    // descendant - enabled: false cascades to all descendants
                    // of an item, and there's no way for a child to opt back
                    // out of that cascade, so the notice has to live outside
                    // the disabled subtree to stay fully legible itself.
                    spacing: Kirigami.Units.smallSpacing
                    Kirigami.InlineMessage {
                        Layout.fillWidth: true
                        visible: root.isDesktopConfig
                        type: Kirigami.MessageType.Information
                        text: i18n("These settings only apply when the widget is placed in a panel or the system tray - they have no effect on the desktop.")
                        showCloseButton: false
                    }
                    ConfigPanelTab {
                        Layout.fillWidth: true
                        configRoot: root
                        onPushSubPage: stack.push(panelSubPage)
                        // Read-only on desktop placement: everything here is
                        // compact-representation display config, which the
                        // desktop never uses (main.qml's preferredRepresentation
                        // only switches to compactRepresentation for
                        // Horizontal/Vertical form factors). enabled: false
                        // cascades to every control inside the FormLayout.
                        enabled: !root.isDesktopConfig
                    }
                }

                // ════════════════════════════════════════════════════════
                // TAB 1 - WIDGET
                // ════════════════════════════════════════════════════════
                ConfigWidgetTab {
                    visible: tabBar.currentIndex === 1
                    configRoot: root
                    onPushSubPage: stack.push(detailsSubPage)
                    onPushSimpleSubPage: stack.push(simpleSubPage)
                }

                // ════════════════════════════════════════════════════════
                // TAB 2 - TOOLTIP
                // ════════════════════════════════════════════════════════
                ColumnLayout {
                    visible: tabBar.currentIndex === 2
                    // Same reasoning as the Panel tab above: CompactView.qml
                    // (PlasmaCore.ToolTipArea, hosting TooltipContent) is only
                    // ever used as compactRepresentation, never shown on the
                    // desktop, so tooltip settings are equally irrelevant there.
                    spacing: Kirigami.Units.smallSpacing
                    Kirigami.InlineMessage {
                        Layout.fillWidth: true
                        visible: root.isDesktopConfig
                        type: Kirigami.MessageType.Information
                        text: i18n("These settings only apply when the widget is placed in a panel or the system tray - they have no effect on the desktop.")
                        showCloseButton: false
                    }
                    ConfigTooltipTab {
                        Layout.fillWidth: true
                        configRoot: root
                        onPushSubPage: stack.push(tooltipSubPage)
                        enabled: !root.isDesktopConfig
                    }
                }

                // TAB 3 - MISC (renamed from Units; includes Round Values)
                // ════════════════════════════════════════════════════════
                ConfigMiscTab {
                    visible: tabBar.currentIndex === 3
                    configRoot: root
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // SUB-PAGE: Panel Items
    // ════════════════════════════════════════════════════════════════════════
    // Panel items sub-page - extracted to ConfigPanelSubPage.qml
    Component {
        id: panelSubPage
        ConfigPanelSubPage {
            configRoot: root
            workingModel: panelWorkingModel
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // SUB-PAGE: Widget Details Items - full parity with Panel Items sub-page
    // ════════════════════════════════════════════════════════════════════════
    // Details items sub-page - extracted to ConfigDetailsSubPage.qml
    Component {
        id: detailsSubPage
        ConfigDetailsSubPage {
            configRoot: root
            workingModel: detailsWorkingModel
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // SUB-PAGE: Simple Mode Chip Items
    // ════════════════════════════════════════════════════════════════════════
    Component {
        id: simpleSubPage
        ConfigDetailsSubPage {
            configRoot: root
            workingModel: simpleWorkingModel
            mode: "simple"
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // SUB-PAGE: Tooltip Items - full parity with Panel Items sub-page
    // ════════════════════════════════════════════════════════════════════════
    // Tooltip items sub-page - extracted to ConfigTooltipSubPage.qml
    Component {
        id: tooltipSubPage
        ConfigTooltipSubPage {
            configRoot: root
            workingModel: tooltipWorkingModel
        }
    }
}
