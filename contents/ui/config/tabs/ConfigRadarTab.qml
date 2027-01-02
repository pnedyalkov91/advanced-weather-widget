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
 * ConfigRadarTab.qml - Radar tab content, in sub-tabs: General, Display, Layers,
 * Webcams and Cache (Rain Viewer has General only, so no sub-tab bar).
 *
 * Extracted from configGeneral.qml for readability.
 */
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import QtQuick.Dialogs as QtDialogs
import QtCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.plasma.plasmoid
import "../../js/core/camOps.js" as CamOps
import "../../js/core/camPlaces.js" as CamPlaces
import "../../js/core/configUtils.js" as ConfigUtils
import "../../js/core/weather.js" as W
import "../../map/web/vendor/webcams-sources.js" as CamSources
import "../shared"
import "../../store"

ColumnLayout {
    id: radarTab

    Layout.fillWidth: true
    // children with a maximum width would otherwise cap the grid itself and make
    // it flip between one and two columns
    Layout.maximumWidth: Number.POSITIVE_INFINITY
    // The tab takes the width the window gives it, whatever its children would like:
    // otherwise the two-column mode (which needs more than the 30 grid units that
    // switch to it) keeps the tab wider than a window that was made narrower, and
    // the right side is cut.
    Layout.minimumWidth: 0
    Layout.alignment: Qt.AlignTop
    // Label and control on one line when there is room (like the wide mode of
    // Kirigami.FormLayout); the label goes above its control in a narrow window.
    readonly property int columns: width >= Kirigami.Units.gridUnit * 30 ? 2 : 1
    spacing: 0

    /** Reference to the root KCM (configGeneral) for st_* properties, functions and state */
    required property var configRoot
    /** The settings of the sub-tabs cannot be changed; the sub-tabs can still be opened */
    property bool readOnly: false

    /** One sub-tab: the label and control grid its settings are laid out in */
    component FormPage: GridLayout {
        Layout.fillWidth: true
        // children with a maximum width would otherwise cap the grid itself
        Layout.maximumWidth: Number.POSITIVE_INFINITY
        Layout.minimumWidth: 0
        Layout.alignment: Qt.AlignTop
        columnSpacing: Kirigami.Units.largeSpacing
        rowSpacing: columns === 1 ? Kirigami.Units.smallSpacing : Kirigami.Units.smallSpacing * 2
    }
    /** An invisible cell. Two of them make the last row of a page, which lets the second
        column take ALL spare width, so the label column keeps its width when rows are
        shown or hidden. */
    component FillerCell: Item {
        implicitWidth: 0
        implicitHeight: 0
    }

    /** The LibreWXR provider with the newer map. In LibreWXR 1.8.x compatibility mode
        the map of widget version 1.8.x is shown, so the settings only the newer map
        reads are hidden. */
    readonly property bool newMapSettings: configRoot.st_radarProvider === "librewxr" && !configRoot.st_librewxrCompat182

    /** The default wind palette (the Beaufort scale grouped), upper bounds in
        m/s as the map page has them; the last level is open. */
    readonly property var defaultWindPalette: [[5, "#ffffff"], [12, "#2ecc40"], [20, "#7fdbff"], [38, "#1e64ff"], [50, "#ffdc00"], [75, "#ff851b"], [118, "#ff2020"], [0, "#8a5cff"]].map(function (b, i) {
        return {
            max: i === 7 ? 0 : Math.round(b[0] / 3.6 * 1000) / 1000,
            color: b[1]
        };
    })
    /** The wind palettes made here: [{ name, levels: [{ max, color }] x 8 }]. */
    readonly property var windPalettes: {
        try {
            var list = JSON.parse(radarTab.configRoot.st_librewxrWindPalettes || "[]");
            return Array.isArray(list) ? list : [];
        } catch (e) {
            return [];
        }
    }
    readonly property string windUnit: Cfg.of(Plasmoid.id).windSpeedUnit || "kmh"

    /** A wind speed in m/s, in the wind unit of the settings; and back. */
    function windToUnit(ms) {
        return Number(W.formatWindValue(ms * 3.6, radarTab.windUnit));
    }
    function windFromUnit(value) {
        var perKmh = radarTab.windUnit === "mph" ? 0.621371 : (radarTab.windUnit === "ms" ? 1 / 3.6 : (radarTab.windUnit === "kn" ? 0.539957 : 1));
        return value / perKmh / 3.6;
    }
    /** The temperature palettes made here: [{ name, stops: [{ t (°C), color }] }]. */
    readonly property var tempPalettes: {
        try {
            var list = JSON.parse(radarTab.configRoot.st_librewxrTempPalettes || "[]");
            return Array.isArray(list) ? list : [];
        } catch (e) {
            return [];
        }
    }
    /** Names of the temperature palettes that come with the widget, in TEMP_BUILTINS order. */
    readonly property var tempBuiltinNames: [i18n("Vivid"), i18n("Muted"), i18n("Blue-red")]
    readonly property string tempUnit: ConfigUtils.effectiveTempUnit(Cfg.of(Plasmoid.id).unitsMode, Cfg.of(Plasmoid.id).temperatureUnit, Qt.locale().measurementSystem)
    function saveTempPalettes(list, selected) {
        radarTab.configRoot.st_librewxrTempPalettes = JSON.stringify(list);
        radarTab.configRoot.st_librewxrTempPalette = selected;
    }
    function saveWindPalettes(list, selected) {
        radarTab.configRoot.st_librewxrWindPalettes = JSON.stringify(list);
        radarTab.configRoot.st_librewxrWindPalette = selected;
    }

    // ── Map cache: the tiles the map keeps on disk (its web profile's HTTP
    // cache, see MapWebProfile.qml), LibreWXR only.
    readonly property bool cacheShown: radarTab.configRoot.st_radarEnabled && radarTab.newMapSettings
    // The size, the clearing and the space used mean nothing without a disk cache.
    readonly property bool diskCacheShown: radarTab.cacheShown && !radarTab.configRoot.st_weatherMapNoDiskCache
    readonly property var cacheSizes: [250, 500, 1024, 2048]
    // The size in force: the one the map's profile was made with in this
    // Plasma session, else (no map yet) the one chosen. The alert and the
    // space used go by it; a new choice waits for the next Plasma start.
    readonly property int cacheActiveMB: Cfg.of(Plasmoid.id).weatherMapCacheActiveMB || 0
    readonly property real cacheMaxBytes: (radarTab.cacheActiveMB > 0 ? radarTab.cacheActiveMB : radarTab.configRoot.st_weatherMapCacheMB) * 1048576
    readonly property bool cacheSizeWaits: radarTab.cacheActiveMB > 0 && radarTab.cacheActiveMB !== radarTab.configRoot.st_weatherMapCacheMB
    /** "" | "asked" (sent, no answer yet) | "done" (the map emptied it) |
        "waiting" (no map to empty it yet: done when it next opens) */
    property string cacheClearState: ""
    property string _cacheClearSent: ""
    readonly property string _cacheClearDone: Cfg.of(Plasmoid.id).weatherMapCacheClearDone || ""
    on_CacheClearDoneChanged: {
        if (radarTab._cacheClearSent !== "" && radarTab._cacheClearDone === radarTab._cacheClearSent) {
            radarTab.cacheClearState = "done";
            radarTab.configRoot.readMapCacheUsed();
            cacheSettled.restart();
        }
    }
    // The stored pictures go a moment later, as the map loads again.
    Timer {
        id: cacheSettled
        interval: 5000
        onTriggered: radarTab.configRoot.readMapCacheUsed()
    }
    // Read once the page is built: a command sent while the settings are
    // still being created is lost by the data source.
    function readCacheUsed() {
        if (radarTab.visible && radarTab.cacheShown)
            radarTab.configRoot.readMapCacheUsed();
    }
    onVisibleChanged: Qt.callLater(radarTab.readCacheUsed)
    onCacheShownChanged: Qt.callLater(radarTab.readCacheUsed)
    Component.onCompleted: Qt.callLater(radarTab.readCacheUsed)

    function sizeText(bytes) {
        var mb = bytes / 1048576;
        if (mb >= 1024)
            return i18nc("size on disk", "%1 GB", Number(mb / 1024).toLocaleString(Qt.locale(), "f", mb % 1024 ? 1 : 0));
        return i18nc("size on disk", "%1 MB", Math.round(mb));
    }

    // The map empties the cache: only it holds the profile. The request
    // is written at once, without waiting for Apply.
    function clearCache() {
        var at = new Date().toISOString();
        radarTab._cacheClearSent = at;
        radarTab.cacheClearState = "asked";
        Cfg.of(Plasmoid.id).weatherMapCacheClearAt = at;
        cacheClearWait.restart();
    }
    Timer {
        id: cacheClearWait
        interval: 2000
        onTriggered: {
            if (radarTab.cacheClearState !== "asked")
                return;
            radarTab.cacheClearState = "waiting";
            radarTab.configRoot.readMapCacheUsed();
        }
    }

    // ── Sub-tabs ─────────────────────────────────────────────────────
    // Which have settings for the chosen provider and mode, in the order of
    // the bar: General, Display, Layers, Webcams, Cache.
    readonly property var pagesAvailable: [true, radarTab.newMapSettings, radarTab.configRoot.st_radarProvider === "librewxr", radarTab.newMapSettings, radarTab.cacheShown]
    onPagesAvailableChanged: if (!radarTab.pagesAvailable[mapTabBar.currentIndex])
        mapTabBar.currentIndex = 0

    PlasmaComponents3.TabBar {
        id: mapTabBar
        objectName: "weatherMapSubTabs"
        Layout.fillWidth: true
        Layout.bottomMargin: Kirigami.Units.largeSpacing
        visible: radarTab.configRoot.st_radarProvider === "librewxr"

        PlasmaComponents3.TabButton {
            icon.name: "settings-configure"
            text: i18n("General")
        }
        PlasmaComponents3.TabButton {
            icon.name: "preferences-desktop-display"
            text: i18n("Display")
            enabled: radarTab.pagesAvailable[1]
        }
        PlasmaComponents3.TabButton {
            icon.name: "layer-visible-on"
            text: i18n("Layers")
            enabled: radarTab.pagesAvailable[2]
        }
        PlasmaComponents3.TabButton {
            icon.name: "camera-web"
            text: i18n("Webcams")
            enabled: radarTab.pagesAvailable[3]
        }
        PlasmaComponents3.TabButton {
            icon.name: "drive-harddisk"
            text: i18n("Cache")
            enabled: radarTab.pagesAvailable[4]
        }
    }

    // ── SUB-TAB 0: General ─────────────────────────────────────────────────
    FormPage {
        visible: mapTabBar.currentIndex === 0
        columns: radarTab.columns
        enabled: !radarTab.readOnly

        // ═══════════════════════════════════════════════════════════════
        // SECTION: Radar
        // ═══════════════════════════════════════════════════════════════
        SectionHeader {
            title: i18n("Radar Settings")
            Layout.columnSpan: radarTab.columns
        }

        Item {
            // empty label cell: keeps the control in the second column
            visible: radarTab.columns === 2
            implicitWidth: 0
            implicitHeight: 0
        }
        Item {
            Layout.preferredHeight: Kirigami.Units.smallSpacing
        }

        ColumnLayout {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            WrappingSwitch {
                objectName: "radarPrepareSwitch"
                text: i18n("Prepare the radar in advance")
                checked: radarTab.configRoot.st_radarKeepLoaded
                onToggled: radarTab.configRoot.st_radarKeepLoaded = checked
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("The Radar tab opens at once on the most recent radar image, and the animation plays at once. It uses about 200 MB more memory: leave it off on a computer with little memory.")
            }

            WrappingSwitch {
                objectName: "weatherMapPrepareLayersSwitch"
                visible: radarTab.newMapSettings
                enabled: radarTab.configRoot.st_radarKeepLoaded
                text: i18n("Download the forecast layers in the background")
                checked: radarTab.configRoot.st_weatherMapPrepareLayers
                onToggled: radarTab.configRoot.st_weatherMapPrepareLayers = checked
            }

            QQC2.Label {
                Layout.fillWidth: true
                visible: radarTab.newMapSettings
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("Each new forecast run is downloaded as it comes out, so the map opens without waiting. Useful on a slow connection; it downloads even if you never open the map, so leave it off on a metered one.")
            }
        }

        Item {
            // empty label cell: keeps the control in the second column
            visible: radarTab.columns === 2
            implicitWidth: 0
            implicitHeight: 0
        }
        Item {
            Layout.preferredHeight: Kirigami.Units.smallSpacing
        }

        WrappingSwitch {
            Layout.columnSpan: radarTab.columns
            text: i18n("Workaround radar map crashes on hybrid-GPU systems (EXPERIMENTAL)")
            checked: radarTab.configRoot.st_radarGpuWorkaround
            onToggled: {
                radarTab.configRoot.st_radarGpuWorkaround = checked;
                radarTab.configRoot.radarGpuWorkaroundExec.apply(checked);
                // Re-check either way: turning it on shows whether it needs a
                // logout to become active, turning it off shows whether it's
                // still live for the rest of this session (see the "Off -"
                // message below) rather than just disappearing silently.
                radarTab.configRoot.radarGpuWorkaroundExec.checkStatus();
            }
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.configRoot.st_radarGpuWorkaround
            showCloseButton: false
            type: Kirigami.MessageType.Warning
            text: i18n("<b>Hybrid-GPU / NVIDIA PRIME + Wayland crash workaround</b><br/><br/>" + "On some hybrid-GPU laptops running Wayland, the Radar tab's embedded browser view can crash the whole Plasma shell the moment it first paints, due to a driver-level conflict between the two GPUs. This option disables GPU-accelerated compositing inside that browser view to avoid it.<br/><br/>" + "Only enable this if you're actually experiencing that crash - it costs some rendering performance on the radar map.<br/><br/>" + `<b>This needs a log out and back in to take effect</b>, since it has to be set before Plasma starts. It also applies to the whole session, so any other app that embeds a Chromium-based browser view will pick up the same setting. Turning it back off later needs the same log out/in to fully clear it too.
        <br/><br/>` + "If you enable this option, the following file will be created in: ~/.config/plasma-workspace/env/advanced-weather-widget-radar-gpu-workaround.sh")
            actions: [
                Kirigami.Action {
                    text: i18n("Log Out Now…")
                    icon.name: "system-log-out"
                    onTriggered: radarTab.configRoot.radarGpuWorkaroundExec.logout()
                }
            ]
        }

        Item {
            // empty label cell: keeps the control in the second column
            visible: radarTab.columns === 2 && radarTab.configRoot.st_radarGpuWorkaround
            implicitWidth: 0
            implicitHeight: 0
        }
        RowLayout {
            visible: radarTab.configRoot.st_radarGpuWorkaround
            Layout.fillWidth: true

            QQC2.Button {
                text: radarTab.configRoot.radarGpuTestState === 1 ? i18n("Checking…") : i18n("Check Status")
                icon.name: "view-refresh"
                enabled: radarTab.configRoot.radarGpuTestState !== 1
                onClicked: radarTab.configRoot.radarGpuWorkaroundExec.checkStatus()
            }
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.configRoot.radarGpuTestState === 2
            type: Kirigami.MessageType.Positive
            text: radarTab.configRoot.radarGpuTestMessage
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.configRoot.radarGpuTestState === 3
            type: Kirigami.MessageType.Warning
            text: radarTab.configRoot.radarGpuTestMessage
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.configRoot.radarGpuTestState === 4
            type: Kirigami.MessageType.Error
            text: radarTab.configRoot.radarGpuTestMessage
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.configRoot.radarGpuTestState === 5
            showCloseButton: true
            type: Kirigami.MessageType.Information
            text: radarTab.configRoot.radarGpuTestMessage
            actions: [
                Kirigami.Action {
                    text: i18n("Log Out Now…")
                    icon.name: "system-log-out"
                    onTriggered: radarTab.configRoot.radarGpuWorkaroundExec.logout()
                }
            ]
        }

        Item {
            // empty label cell: keeps the control in the second column
            visible: radarTab.columns === 2
            implicitWidth: 0
            implicitHeight: 0
        }
        Item {
            Layout.preferredHeight: Kirigami.Units.smallSpacing
        }

        QQC2.Label {
            text: i18n("Radar provider:")
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : 0
        }
        QQC2.ComboBox {
            id: radarProviderCombo
            Layout.preferredWidth: 280
            model: [
                {
                    text: i18n("Rain Viewer"),
                    value: "rainviewer"
                },
                {
                    text: i18n("LibreWXR"),
                    value: "librewxr"
                }
            ]
            textRole: "text"
            currentIndex: radarTab.configRoot.st_radarProvider === "librewxr" ? 1 : 0
            onActivated: radarTab.configRoot.st_radarProvider = model[currentIndex].value
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.configRoot.st_radarProvider !== "librewxr"
            showCloseButton: true
            type: Kirigami.MessageType.Information
            text: i18n("Radar provider: <a href='https://www.rainviewer.com/'>Rain Viewer</a><br/><br/>" + "The widget uses the free RainViewer API, which provides the past 2 hours of weather radar data in 10-minute intervals. Radar forecast is not supported.<br/><br/>" + "Rain Viewer does not guarantee the availability of radar data. " + "They do not conclude contracts with owners of this data. " + "The reason is that the owners can ask them to remove their data from Rain Viewer, " + "change the format, or stop sharing the data. " + "They are trying to keep radar data for as long as possible, " + "but sometimes the owners just stop providing the images.")
            onLinkActivated: link => Qt.openUrlExternally(link)
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.configRoot.st_radarProvider === "librewxr"
            showCloseButton: true
            type: Kirigami.MessageType.Information
            text: i18n("Radar provider: <a href='https://librewxr.net/'>LibreWXR</a><br/><br/>" + "LibreWXR is a free, open-source weather radar API. It combines real radar composites from NOAA, Canadian, and European sources with a global model fallback, and provides the past 2 hours of radar data plus a short nowcast. It also offers a free satellite (infrared) layer.<br/><br/>" + "Layer mode, radar color scheme, and motion arrows are selected directly in the Radar tab. The map follows your Plasma light/dark theme automatically.")
            onLinkActivated: link => Qt.openUrlExternally(link)
        }

        // LibreWXR is self-hostable, so let the user point the radar and the
        // alerts provider at their own instance instead of the public API.
        QQC2.Label {
            text: i18n("LibreWXR server:")
            visible: radarTab.configRoot.st_radarProvider === "librewxr"
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.configRoot.st_radarProvider === "librewxr"

            QQC2.TextField {
                id: librewxrUrlField
                Layout.fillWidth: true
                placeholderText: "https://api.librewxr.net"
                text: radarTab.configRoot.st_librewxrUrl
                selectByMouse: true
                onTextEdited: radarTab.configRoot.st_librewxrUrl = text
                onEditingFinished: radarTab.configRoot.st_librewxrUrl = text.trim()
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("Leave this empty to use the public server. Set it to your own address if you run a self-hosted LibreWXR instance.")
            }
        }

        // LibreWXR 1.8.x compatibility mode: the Weather Maps as they were in
        // widget version 1.8.x. The newer map reads more files from more hosts
        // (vector base maps, the wind files, fallback libraries from unpkg.com...); on a
        // network where one of them is blocked it stays empty, while the 1.8.x map,
        // which needs fewer, keeps working.
        QQC2.Label {
            text: i18n("Compatibility:")
            visible: radarTab.configRoot.st_radarProvider === "librewxr"
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.configRoot.st_radarProvider === "librewxr"

            WrappingSwitch {
                objectName: "librewxrCompat182Switch"
                text: i18n("Advanced Weather Widget 1.8.x compatibility mode")
                checked: radarTab.configRoot.st_librewxrCompat182
                onToggled: radarTab.configRoot.st_librewxrCompat182 = checked
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("Shows the Weather Maps as they were in widget version 1.8.x. Turn it on if the map stays empty or does not load, for example because your internet provider or network blocks some of the sites the newer map uses.")
            }

            Kirigami.InlineMessage {
                Layout.fillWidth: true
                visible: radarTab.configRoot.st_librewxrCompat182
                showCloseButton: false
                type: Kirigami.MessageType.Information
                text: i18n("In this mode the map has the radar, satellite, wind, storm cell and alert layers of version 1.8.x. The forecast layers, the globe and the other settings of the newer map are not available, so their settings are hidden.")
            }
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            showCloseButton: true
            visible: radarTab.configRoot.st_radarProvider !== "librewxr" && (radarTab.configRoot.st_owApiKey || "").trim() === ""
            type: Kirigami.MessageType.Information
            text: i18n("To unlock additional map layers (Rain, Clouds, Temperature, Wind, Pressure): " + "disable Adaptive mode from the 'Provider' tab, select OpenWeatherMap as your weather provider, and enter your API key above. When you are ready, you can enable Adaptive mode again.")
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            showCloseButton: true
            visible: radarTab.configRoot.st_radarProvider !== "librewxr" && (radarTab.configRoot.st_owApiKey || "").trim() !== ""
            type: Kirigami.MessageType.Warning
            text: i18n("<b>Why OWM layers may not match RainViewer radar</b><br/><br/>" + "OWM precipitation/cloud layers are <b>static model tiles</b> - they show a smoothed NWP (Numerical Weather Prediction) output, not actual radar returns. " + "They represent where the model <i>thinks</i> it is raining based on interpolation between weather stations and model runs.<br/><br/>" + "RainViewer uses <b>real weather radar composites</b> from radar stations - actual measured reflectivity updated every 2-10 minutes. " + "This discrepancy is expected and known.")
        }

        FillerCell {
            visible: radarTab.columns === 2
        }
        FillerCell {
            visible: radarTab.columns === 2
            Layout.fillWidth: true
        }
    }

    // ── SUB-TAB 1: Display ─────────────────────────────────────────────────
    FormPage {
        visible: mapTabBar.currentIndex === 1
        columns: radarTab.columns
        enabled: !radarTab.readOnly

        SectionHeader {
            title: i18n("Map Display")
            Layout.columnSpan: radarTab.columns
            visible: radarTab.newMapSettings
        }

        // A left click on the map: a pin and a popup with the weather there.
        WrappingSwitch {
            objectName: "weatherMapClickWeatherSwitch"
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.newMapSettings
            text: i18n("Show the weather where you click the map")
            checked: radarTab.configRoot.st_weatherMapClickWeather
            onToggled: radarTab.configRoot.st_weatherMapClickWeather = checked
        }

        // How the Weather Maps' buttons, sliders and choices are drawn.
        QQC2.Label {
            text: i18n("Map controls:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        QQC2.ComboBox {
            readonly property var styles: ["plasma", "custom"]
            visible: radarTab.newMapSettings
            Layout.preferredWidth: 200
            model: [i18n("Plasma theme"), i18n("Clean style")]
            currentIndex: Math.max(0, styles.indexOf(radarTab.configRoot.st_weatherMapControlStyle))
            onActivated: radarTab.configRoot.st_weatherMapControlStyle = styles[currentIndex]
        }

        // Icons of the Weather Maps' layers and radar menu.
        QQC2.Label {
            text: i18n("Map icon theme:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        QQC2.ComboBox {
            readonly property var themes: ["weathermap", "symbolic", "flat-color", "3d-oxygen", "meteocons", "kde"]
            visible: radarTab.newMapSettings
            Layout.preferredWidth: 200
            model: [i18n("Weather Map (Bundled)"), i18n("Symbolic (Bundled)"), i18n("Flat Color (Bundled)"), i18n("3D Oxygen (Bundled)"), i18n("Meteocons (Bundled)"), i18n("KDE Icon Theme")]
            currentIndex: Math.max(0, themes.indexOf(radarTab.configRoot.st_weatherMapIconTheme))
            onActivated: radarTab.configRoot.st_weatherMapIconTheme = themes[currentIndex]
        }

        SectionHeader {
            title: i18n("Day, Night and Globe")
            Layout.columnSpan: radarTab.columns
            Layout.topMargin: Kirigami.Units.largeSpacing
            visible: radarTab.newMapSettings
        }

        // How dark the night gets on the map at its deepest, when day and night
        // are shown (the button on the map switches them).
        QQC2.Label {
            text: i18n("Night darkness:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.newMapSettings

            RowLayout {
                spacing: Kirigami.Units.smallSpacing

                QQC2.Slider {
                    objectName: "nightDepthSlider"
                    Layout.preferredWidth: 220
                    from: 10
                    to: 80
                    stepSize: 5
                    value: radarTab.configRoot.st_librewxrNightDepth
                    onMoved: radarTab.configRoot.st_librewxrNightDepth = Math.round(value)
                }
                QQC2.Label {
                    text: i18n("%1 %", radarTab.configRoot.st_librewxrNightDepth)
                }
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("How dark the deep night is on the radar map when day and night are shown (button on the map).")
            }
        }

        // The globe's atmosphere lights its day side; at full strength it washes
        // the map out.
        QQC2.Label {
            text: i18n("Globe glow:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.newMapSettings

            RowLayout {
                spacing: Kirigami.Units.smallSpacing

                QQC2.Slider {
                    objectName: "globeGlowSlider"
                    Layout.preferredWidth: 220
                    from: 0
                    to: 100
                    stepSize: 5
                    value: radarTab.configRoot.st_librewxrGlow
                    onMoved: radarTab.configRoot.st_librewxrGlow = Math.round(value)
                }
                QQC2.Label {
                    text: i18n("%1 %", radarTab.configRoot.st_librewxrGlow)
                }
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("Glow of the atmosphere around the globe (globe button on the map). Lower it if the day side looks washed out.")
            }
        }

        FillerCell {
            visible: radarTab.columns === 2
        }
        FillerCell {
            visible: radarTab.columns === 2
            Layout.fillWidth: true
        }
    }

    // ── SUB-TAB 2: Layers ──────────────────────────────────────────────────
    FormPage {
        visible: mapTabBar.currentIndex === 2
        columns: radarTab.columns
        enabled: !radarTab.readOnly

        SectionHeader {
            title: i18n("Wind")
            Layout.columnSpan: radarTab.columns
            visible: radarTab.configRoot.st_radarProvider === "librewxr"
        }

        // The animated wind layer of the LibreWXR map. Its data comes from
        // Open-Meteo, not from the LibreWXR server. It redraws the map at
        // every frame, so the frame-rate budget is what the CPU cost
        // depends on; the rate rises with the wind speed inside the range.
        QQC2.Label {
            text: i18n("Wind animation:")
            visible: radarTab.configRoot.st_radarProvider === "librewxr"
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.configRoot.st_radarProvider === "librewxr"

            QQC2.ComboBox {
                id: windQualityCombo
                Layout.preferredWidth: 280
                model: [
                    {
                        text: i18n("Economy (8 to 10 fps)"),
                        value: "economy"
                    },
                    {
                        text: i18n("Balanced (10 to 20 fps)"),
                        value: "balanced"
                    },
                    {
                        text: i18n("Smooth (20 to 30 fps)"),
                        value: "smooth"
                    }
                ]
                textRole: "text"
                currentIndex: radarTab.configRoot.st_librewxrWindQuality === "economy" ? 0 : (radarTab.configRoot.st_librewxrWindQuality === "smooth" ? 2 : 1)
                onActivated: radarTab.configRoot.st_librewxrWindQuality = model[currentIndex].value
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("The Radar tab can animate the wind as moving particles (switch it on there). The wind data comes from <a href='https://open-meteo.com/'>Open-Meteo</a>, independently of the LibreWXR server. This sets the frame rate: lower it on a slow computer, raise it if strong winds look jerky.")
                onLinkActivated: link => Qt.openUrlExternally(link)
            }
        }

        // Wind palettes: the default one, and the ones made here, kept by name.
        QQC2.Label {
            text: i18n("Wind palette:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        // A Flow, not a row: in a narrow window the buttons go under the list
        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            visible: radarTab.newMapSettings

            QQC2.ComboBox {
                id: windPaletteCombo
                width: Math.min(200, parent.width)
                model: [i18n("Default")].concat(radarTab.windPalettes.map(function (p) {
                    return p.name;
                }))
                currentIndex: {
                    var name = radarTab.configRoot.st_librewxrWindPalette;
                    for (var i = 0; i < radarTab.windPalettes.length; i++) {
                        if (radarTab.windPalettes[i].name === name)
                            return i + 1;
                    }
                    return 0;
                }
                onActivated: radarTab.configRoot.st_librewxrWindPalette = currentIndex === 0 ? "" : radarTab.windPalettes[currentIndex - 1].name
            }
            QQC2.Button {
                icon.name: "list-add"
                text: i18n("New…")
                onClicked: windPaletteDialog.openFor(-1)
            }
            QQC2.Button {
                icon.name: "document-edit"
                text: i18n("Edit…")
                enabled: windPaletteCombo.currentIndex > 0
                onClicked: windPaletteDialog.openFor(windPaletteCombo.currentIndex - 1)
            }
            QQC2.Button {
                icon.name: "edit-delete"
                text: i18n("Delete")
                enabled: windPaletteCombo.currentIndex > 0
                onClicked: {
                    var list = radarTab.windPalettes.slice();
                    list.splice(windPaletteCombo.currentIndex - 1, 1);
                    radarTab.saveWindPalettes(list, "");
                }
            }
        }

        SectionHeader {
            title: i18n("Temperature")
            Layout.columnSpan: radarTab.columns
            Layout.topMargin: Kirigami.Units.largeSpacing
            visible: radarTab.newMapSettings
        }

        // Temperature palettes: the three that come with the widget, and the ones
        // made here, kept by name.
        QQC2.Label {
            text: i18n("Temperature palette:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        // A Flow, not a row: in a narrow window the buttons go under the list
        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            visible: radarTab.newMapSettings

            QQC2.ComboBox {
                id: tempPaletteCombo
                readonly property int builtins: ConfigUtils.TEMP_BUILTINS.length
                width: Math.min(200, parent.width)
                model: radarTab.tempBuiltinNames.concat(radarTab.tempPalettes.map(function (p) {
                    return p.name;
                }))
                currentIndex: {
                    var sel = radarTab.configRoot.st_librewxrTempPalette || "";
                    for (var i = 0; i < builtins; i++) {
                        if (ConfigUtils.TEMP_BUILTINS[i].id === sel)
                            return i;
                    }
                    for (var k = 0; k < radarTab.tempPalettes.length; k++) {
                        if (radarTab.tempPalettes[k].name === sel)
                            return builtins + k;
                    }
                    return 0;
                }
                onActivated: radarTab.configRoot.st_librewxrTempPalette = currentIndex < builtins ? ConfigUtils.TEMP_BUILTINS[currentIndex].id : radarTab.tempPalettes[currentIndex - builtins].name
            }
            QQC2.Button {
                icon.name: "list-add"
                text: i18n("New…")
                onClicked: {
                    tempPaletteDialog.takenNames = radarTab.tempBuiltinNames.concat(radarTab.tempPalettes.map(function (p) {
                        return p.name;
                    }));
                    tempPaletteDialog.openFor(-1, "", ConfigUtils.tempPaletteStops(radarTab.configRoot.st_librewxrTempPalette, radarTab.configRoot.st_librewxrTempPalettes));
                }
            }
            QQC2.Button {
                icon.name: "document-edit"
                text: i18n("Edit…")
                enabled: tempPaletteCombo.currentIndex >= tempPaletteCombo.builtins
                onClicked: {
                    var k = tempPaletteCombo.currentIndex - tempPaletteCombo.builtins;
                    tempPaletteDialog.takenNames = radarTab.tempBuiltinNames.concat(radarTab.tempPalettes.filter(function (p, j) {
                        return j !== k;
                    }).map(function (p) {
                        return p.name;
                    }));
                    tempPaletteDialog.openFor(k, radarTab.tempPalettes[k].name, ConfigUtils.tempPaletteStops(radarTab.tempPalettes[k].name, radarTab.configRoot.st_librewxrTempPalettes));
                }
            }
            QQC2.Button {
                icon.name: "edit-delete"
                text: i18n("Delete")
                enabled: tempPaletteCombo.currentIndex >= tempPaletteCombo.builtins
                onClicked: {
                    var list = radarTab.tempPalettes.slice();
                    list.splice(tempPaletteCombo.currentIndex - tempPaletteCombo.builtins, 1);
                    radarTab.saveTempPalettes(list, "");
                }
            }
        }

        // A see-through layer leaves the base map and its names readable.
        QQC2.Label {
            text: i18n("Temperature opacity:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            visible: radarTab.newMapSettings

            QQC2.Slider {
                Layout.preferredWidth: 220
                from: 0
                to: 100
                stepSize: 5
                value: radarTab.configRoot.st_librewxrTempOpacity
                onMoved: radarTab.configRoot.st_librewxrTempOpacity = Math.round(value)
            }
            QQC2.Label {
                text: i18n("%1 %", radarTab.configRoot.st_librewxrTempOpacity)
            }
        }

        // Zones of one color every few degrees, or a smooth gradient.
        QQC2.Label {
            text: i18n("Temperature bands:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        QQC2.ComboBox {
            readonly property var steps: [0, 2, 2.5, 5, 10]
            visible: radarTab.newMapSettings
            Layout.preferredWidth: 200
            model: steps.map(function (n) {
                // 2.5 written the local way (2,5 in French)
                return n === 0 ? i18n("Smooth") : Number(n).toLocaleString(Qt.locale(), "f", n % 1 ? 1 : 0) + " °" + radarTab.tempUnit;
            })
            currentIndex: Math.max(0, steps.indexOf(radarTab.configRoot.st_librewxrTempStep))
            onActivated: radarTab.configRoot.st_librewxrTempStep = steps[currentIndex]
        }

        FillerCell {
            visible: radarTab.columns === 2
        }
        FillerCell {
            visible: radarTab.columns === 2
            Layout.fillWidth: true
        }
    }

    // ── SUB-TAB 3: Webcams ─────────────────────────────────────────────────
    FormPage {
        visible: mapTabBar.currentIndex === 3
        columns: radarTab.columns
        enabled: !radarTab.readOnly

        SectionHeader {
            title: i18n("Webcams")
            Layout.columnSpan: radarTab.columns
            visible: radarTab.newMapSettings
        }

        // The sources of the webcams button of the map, by continent, each one
        // to show or hide. Saved as "continent:number" ("na:0"), the numbers
        // being the sources' numbers in the list file (SOURCES in
        // glue-webcams.js); a number alone, as saved before, hides that source
        // on every continent.
        QQC2.Label {
            text: i18n("Webcam sources:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            id: webcamSources
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.newMapSettings

            readonly property var sources: [
                { n: 0, name: "OpenStreetMap" },
                { n: 12, name: "Windy.com" },
                { n: 7, name: i18n("Finnish roads (Digitraffic)") },
                { n: 9, name: i18n("Spanish roads (DGT)") },
                { n: 10, name: i18n("London roads (TfL)") },
                { n: 13, name: i18n("Slovenian roads (promet.si)") },
            { n: 21, name: i18n("Luxembourg roads (CITA)") },
            { n: 22, name: i18n("Geneva roads (SITG)") },
            { n: 28, name: i18n("Lyon roads (Grand Lyon)") },
            { n: 23, name: i18n("Basque Country roads (Open Data Euskadi)") },
            { n: 24, name: i18n("Galicia (MeteoGalicia)") },
            { n: 25, name: i18n("Madrid M-30 (Calle 30)") },
            { n: 26, name: i18n("Málaga roads (City of Málaga)") },
            { n: 27, name: i18n("Vigo roads (City of Vigo)") },
                { n: 14, name: i18n("Hungarian roads (Útinform)") },
                { n: 8, name: i18n("Icelandic roads (Vegagerðin)") },
                { n: 11, name: i18n("Lithuanian roads (eismoinfo)") },
                { n: 18, name: i18n("British Columbia roads (DriveBC)") },
                { n: 19, name: i18n("California roads (Caltrans)") },
                { n: 20, name: i18n("Hong Kong roads (Transport Department)") },
                { n: 1, name: "foto-webcam.eu" },
                { n: 2, name: "Panomax" },
                { n: 16, name: "Roundshot" },
                { n: 3, name: "Skaping" },
                { n: 15, name: "Vision-Environnement" },
                { n: 17, name: "WhatsUpCams" },
                { n: 4, name: "meter.ac" },
                { n: 5, name: "airport-bg.com" },
                { n: 6, name: "bulgaria-hotels.com" }
            ]
            readonly property var continents: [
                { ct: "eu", name: i18n("Europe") },
                { ct: "na", name: i18n("North America") },
                { ct: "sa", name: i18n("South America") },
                { ct: "as", name: i18n("Asia") },
                { ct: "af", name: i18n("Africa") },
                { ct: "oc", name: i18n("Oceania") },
                { ct: "an", name: i18n("Antarctica") }
            ]
            readonly property var off: (radarTab.configRoot.st_librewxrWebcamSourcesOff || "").split(",").filter(function (s) {
                return s !== "";
            })
            function count(ct, n) {
                var c = CamSources.counts[ct];
                return c ? (c[String(n)] || 0) : 0;
            }
            // The sources the widget's list has on a continent.
            function listed(ct) {
                return sources.filter(function (s) {
                    return count(ct, s.n) > 0;
                });
            }
            function total(ct) {
                return listed(ct).reduce(function (t, s) {
                    return t + count(ct, s.n);
                }, 0);
            }
            function isShown(ct, n) {
                return off.indexOf(String(n)) < 0 && off.indexOf(ct + ":" + n) < 0;
            }
            // Shows or hides sources on a continent. A source hidden everywhere
            // (saved before the continents) is first split by continent.
            function setShown(ct, numbers, shown) {
                var next = [];
                off.forEach(function (t) {
                    if (t.indexOf(":") >= 0) {
                        next.push(t);
                        return;
                    }
                    continents.forEach(function (c) {
                        if (count(c.ct, t) > 0)
                            next.push(c.ct + ":" + t);
                    });
                });
                numbers.forEach(function (n) {
                    var t = ct + ":" + n, i = next.indexOf(t);
                    if (shown && i >= 0)
                        next.splice(i, 1);
                    else if (!shown && i < 0)
                        next.push(t);
                });
                radarTab.configRoot.st_librewxrWebcamSourcesOff = next.sort().join(",");
            }

            Repeater {
                model: webcamSources.continents
                delegate: ColumnLayout {
                    id: continentBox
                    required property var modelData
                    readonly property var listed: webcamSources.listed(modelData.ct)
                    readonly property int shownCount: listed.filter(function (s) {
                        return webcamSources.isShown(modelData.ct, s.n);
                    }).length
                    // Folded at first: the arrow shows the continent's sources.
                    property bool expanded: false
                    Layout.fillWidth: true
                    spacing: 0
                    visible: listed.length > 0

                    RowLayout {
                        spacing: 0

                        QQC2.ToolButton {
                            icon.name: continentBox.expanded ? "arrow-down" : (Qt.application.layoutDirection === Qt.RightToLeft ? "arrow-left" : "arrow-right")
                            display: QQC2.AbstractButton.IconOnly
                            text: continentBox.expanded ? i18n("Hide the sources") : i18n("Show the sources")
                            QQC2.ToolTip.text: text
                            QQC2.ToolTip.visible: hovered
                            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                            onClicked: continentBox.expanded = !continentBox.expanded
                        }
                        QQC2.CheckBox {
                            text: i18nc("@option:check continent and its number of webcams", "%1 (%2)", continentBox.modelData.name, webcamSources.total(continentBox.modelData.ct).toLocaleString(Qt.locale(), "f", 0))
                            checkState: continentBox.shownCount === 0 ? Qt.Unchecked : continentBox.shownCount === continentBox.listed.length ? Qt.Checked : Qt.PartiallyChecked
                            // All shown: hide them all; otherwise show them all.
                            // (Read from the sources: the box's own state is
                            // already the next one when it is clicked.)
                            onClicked: webcamSources.setShown(continentBox.modelData.ct, continentBox.listed.map(function (s) {
                                return s.n;
                            }), continentBox.shownCount < continentBox.listed.length)
                        }
                    }

                    GridLayout {
                        visible: continentBox.expanded
                        Layout.leftMargin: Kirigami.Units.gridUnit * 3
                        columns: radarTab.columns === 2 ? 2 : 1
                        columnSpacing: Kirigami.Units.largeSpacing
                        rowSpacing: 0

                        Repeater {
                            model: continentBox.listed
                            delegate: QQC2.CheckBox {
                                required property var modelData
                                text: i18nc("@option:check webcam source and its number of cameras", "%1 (%2)", modelData.name, webcamSources.count(continentBox.modelData.ct, modelData.n).toLocaleString(Qt.locale(), "f", 0))
                                checked: webcamSources.isShown(continentBox.modelData.ct, modelData.n)
                                onToggled: webcamSources.setShown(continentBox.modelData.ct, [modelData.n], checked)
                            }
                        }
                    }
                }
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("The cameras shown by the webcams button on the map. Your own cameras can be filtered by place in My webcams.")
            }
        }

        // The user's own webcams, one by one: the same as a right click on the
        // map adds (JSON [{lon, lat, name, url}]), at most 20000.
        QQC2.Label {
            text: i18n("My webcams:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            id: myWebcams
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.newMapSettings

            // Kept in a file (my-webcams.sh), read and changed here; the map
            // reads it again when it shows.
            property string fileText: ""
            // Where it is, shown in the tree.
            readonly property string path: decodeURIComponent(String(StandardPaths.writableLocation(StandardPaths.GenericDataLocation)).replace(/^file:\/\//, "")) + "/advanced-weather-widget/my-webcams.json"
            // The cameras of the setting (older versions, a backup restored)
            // first go into the file, but for those already in it; the setting
            // is emptied once they are saved there, as the map does.
            property string takeCommand: ""
            Component.onCompleted: {
                var given = [];
                try {
                    given = JSON.parse(radarTab.configRoot.st_librewxrUserWebcams || "[]");
                } catch (e) {}
                if (!Array.isArray(given) || given.length === 0) {
                    placer.connectSource("sh " + quote(tool) + " read");
                    return;
                }
                takeCommand = "sh " + quote(tool) + " ops " + quote(JSON.stringify(given.map(function (c) {
                    return {
                        op: "new",
                        cam: c
                    };
                })));
                placer.connectSource(takeCommand);
            }
            readonly property var cams: {
                var l = [];
                try {
                    l = JSON.parse(myWebcams.fileText || radarTab.configRoot.st_librewxrUserWebcams || "[]");
                } catch (e) {
                    l = [];
                }
                return Array.isArray(l) ? l.filter(function (c) {
                    return c && typeof c.url === "string";
                }) : [];
            }
            // Saved into the file at once, only what changed (camOps.js: a
            // whole list of thousands of cameras is too long for a command);
            // each camera then gets its continent and country (my-webcams.sh
            // ops), for the tree.
            // index: one of the lists added to My webcams (webcamLists.lists), its
            // own file then changed, else the user's own.
            function save(next, index) {
                var ops = CamOps.camOps(camsOf(index), next);
                if (index >= 0) {
                    var url = webcamLists.lists[index].url;
                    webcamLists.setCams(url, next);
                    if (ops.length === 0)
                        return;
                    var cmd = "sh " + quote(tool) + " ops " + quote(JSON.stringify(ops)) + " " + quote(webcamLists.pathOf(url));
                    listChanges[cmd] = url;
                    placer.connectSource(cmd);
                    webcamLists.setRev(index);
                    return;
                }
                fileText = JSON.stringify(next);
                if (ops.length > 0)
                    placer.connectSource("sh " + quote(tool) + " ops " + quote(JSON.stringify(ops)));
            }
            // The commands changing a list's file, with its address.
            property var listChanges: ({})
            // The cameras of the user's own list (-1), or of one added to it.
            function camsOf(index) {
                return index >= 0 ? (webcamLists.lists[index] && webcamLists.fileCams[webcamLists.lists[index].url]) || [] : cams;
            }
            function quote(t) {
                return "'" + String(t).replace(/'/g, "'\\''") + "'";
            }
            readonly property string tool: decodeURIComponent(String(Qt.resolvedUrl("../../../scripts/my-webcams.sh")).replace(/^file:\/\//, ""))
            Plasma5Support.DataSource {
                id: placer
                engine: "executable"
                connectedSources: []
                onNewData: (sourceName, data) => {
                    disconnectSource(sourceName);
                    var out = String(data["stdout"] || "");
                    if (sourceName === myWebcams.takeCommand) {
                        myWebcams.takeCommand = "";
                        if (out.indexOf("FILE\n") !== 0)
                            return;
                        myWebcams.fileText = out.slice(5);
                        Cfg.of(Plasmoid.id).librewxrUserWebcams = "";
                        radarTab.configRoot.st_librewxrUserWebcams = "";
                        return;
                    }
                    var listUrl = myWebcams.listChanges[sourceName];
                    if (listUrl) {
                        delete myWebcams.listChanges[sourceName];
                        // Changes that did not fit the file: read as it is.
                        if (out.indexOf("FILE\n") !== 0)
                            webcamLists.readAgain(listUrl);
                        else if (!Object.keys(myWebcams.listChanges).some(function (k) {
                            return myWebcams.listChanges[k] === listUrl;
                        }))
                            webcamLists.setFile(listUrl, out.slice(5));
                        return;
                    }
                    if (out.indexOf("FILE\n") !== 0) {
                        // Changes that no longer fit the file (changed on the
                        // map meanwhile): the file as it is.
                        if (sourceName.indexOf(" ops ") >= 0)
                            connectSource("sh " + myWebcams.quote(myWebcams.tool) + " read");
                        return;
                    }
                    var placed;
                    try {
                        placed = JSON.parse(out.slice(5));
                    } catch (e) {
                        return;
                    }
                    // Only if nothing changed meanwhile.
                    if (Array.isArray(placed) && (sourceName.indexOf(" read") >= 0 || placed.length === myWebcams.cams.length)) {
                        var text = JSON.stringify(placed);
                        myWebcams.fileText = text;
                    }
                }
            }

            // The list itself, to show or hide it whole, as one of Webcam lists;
            // under it, unfolded, the cameras by category (if they have any),
            // continent and country, each with a box of its own.
            readonly property var treeRows: {
                var off = webcamLists.mine.off, open = webcamLists.openDirs, cams = myWebcams.cams;
                // First, even with no camera yet: those added by hand go there.
                var out = [{
                        kind: "list",
                        index: -1,
                        depth: 0,
                        key: webcamLists.mine.key,
                        name: webcamLists.nameOf(webcamLists.mine.url),
                        path: path,
                        count: cams.length,
                        on: webcamLists.mine.on && !CamPlaces.allOff(off, webcamLists.mineInfo),
                        offCount: cams.length ? off.length : 0
                    }];
                if (cams.length && open[webcamLists.mine.key])
                    out = out.concat(webcamLists.placeRows({
                        url: webcamLists.mine.url,
                        index: -1,
                        on: webcamLists.mine.on,
                        off: off,
                        mine: true
                    }, 1));
                // The lists added here ("my"), as Webcam lists shows its own.
                webcamLists.lists.forEach(function (l, i) {
                    if (l.my !== true)
                        return;
                    var listOff = Array.isArray(l.off) ? l.off : [], file = webcamLists.fileInfo[l.url];
                    var key = "#my#" + l.url;
                    out.push({
                        kind: "list",
                        index: i,
                        depth: 0,
                        key: key,
                        name: webcamLists.nameOf(l.url),
                        path: decodeURIComponent(l.url.replace(/^file:\/\//, "")),
                        count: file && typeof file === "object" ? file.count : -1,
                        note: typeof file === "string" && file !== "reading" ? file : "",
                        on: l.on !== false && !(file && typeof file === "object" && CamPlaces.allOff(listOff, file)),
                        offCount: listOff.length,
                        script: l.script === true
                    });
                    if (open[key])
                        webcamLists.placeRows({
                            url: l.url,
                            index: i,
                            my: true,
                            on: l.on !== false,
                            off: listOff
                        }, 1).forEach(function (row) {
                            out.push(row);
                        });
                });
                return out;
            }

            Repeater {
                model: myWebcams.treeRows
                delegate: RowLayout {
                    id: myRow
                    required property var modelData
                    readonly property string kind: modelData.kind
                    // A country unfolds into its cameras where they can be changed.
                    readonly property bool unfolds: (kind === "list" && modelData.count !== 0) || ((kind === "branch" || kind === "category" || kind === "continent") && modelData.unfolds) || (kind === "country" && myWebcams.camsOf(modelData.index).length > 0)
                    readonly property bool expanded: unfolds && !!webcamLists.openDirs[modelData.key]
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.gridUnit * 1.5 * modelData.depth
                    spacing: 0

                    QQC2.ToolButton {
                        // A row that does not unfold keeps the room of the arrow.
                        opacity: myRow.unfolds ? 1 : 0
                        enabled: myRow.unfolds
                        icon.name: myRow.expanded ? "arrow-down" : (Qt.application.layoutDirection === Qt.RightToLeft ? "arrow-left" : "arrow-right")
                        display: QQC2.AbstractButton.IconOnly
                        text: myRow.kind === "country" ? (myRow.expanded ? i18n("Hide the webcams") : i18n("Show the webcams")) : (myRow.expanded ? i18n("Hide the places") : i18n("Show the places"))
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered && enabled
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        onClicked: {
                            var open = Object.assign({}, webcamLists.openDirs);
                            open[myRow.modelData.key] = !myRow.expanded;
                            webcamLists.openDirs = open;
                        }
                    }
                    QQC2.Label {
                        visible: myRow.kind === "note"
                        Layout.fillWidth: true
                        opacity: 0.7
                        text: visible ? myRow.modelData.name : ""
                    }
                    QQC2.CheckBox {
                        visible: myRow.kind !== "cam" && myRow.kind !== "note"
                        Layout.fillWidth: true
                        text: !visible ? "" : myRow.kind === "branch" ? myRow.modelData.name : myRow.kind === "list" && myRow.modelData.count === 0 ? i18nc("@option:check name of a webcam list with no camera", "%1 (empty)", myRow.modelData.name) : myRow.modelData.count < 0 ? myRow.modelData.name + (myRow.modelData.note ? " (" + myRow.modelData.note + ")" : "") : i18nc("@option:check place of a webcam list and its number of cameras", "%1 (%2)", myRow.modelData.name, myRow.modelData.count.toLocaleString(Qt.locale(), "f", 0))
                        checkState: {
                            var m = myRow.modelData;
                            if (myRow.kind === "list")
                                return !m.on ? Qt.Unchecked : m.offCount ? Qt.PartiallyChecked : Qt.Checked;
                            if (!m.tokens)
                                return Qt.Unchecked;
                            return m.offCount === m.tokens.length ? Qt.Unchecked : m.offCount ? Qt.PartiallyChecked : Qt.Checked;
                        }
                        // Read from the settings: the box's own state is already
                        // the next one when it is clicked.
                        onClicked: {
                            var m = myRow.modelData;
                            if (myRow.kind === "list")
                                webcamLists.setOn([m.index], !m.on);
                            else
                                webcamLists.setPlaces(m.index, m.tokens, webcamLists.turnsOn(m));
                        }
                        QQC2.ToolTip.text: myRow.kind === "list" ? myRow.modelData.path : ""
                        QQC2.ToolTip.visible: hovered && QQC2.ToolTip.text !== ""
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    // A list added: all its cameras through the stream script,
                    // or only those its file marks.
                    QQC2.CheckBox {
                        visible: myRow.kind === "list" && myRow.modelData.index >= 0 && radarTab.configRoot.st_librewxrStreamScript !== ""
                        text: i18nc("@option:check", "Use the stream script")
                        checked: myRow.modelData.script === true
                        onClicked: webcamLists.setScript(myRow.modelData.index, !myRow.modelData.script)
                    }
                    QQC2.ToolButton {
                        visible: myRow.kind === "list" && myRow.modelData.index >= 0
                        icon.name: "list-remove"
                        display: QQC2.AbstractButton.IconOnly
                        text: i18n("Remove this list")
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        onClicked: webcamLists.remove([myRow.modelData.index])
                    }
                    QQC2.Label {
                        visible: myRow.kind === "cam"
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: myRow.kind === "cam" ? (myRow.modelData.cam.name || myRow.modelData.cam.url) : ""
                        QQC2.ToolTip.text: myRow.kind === "cam" ? myRow.modelData.cam.url + "\n" + Number(myRow.modelData.cam.lat).toFixed(4) + ", " + Number(myRow.modelData.cam.lon).toFixed(4) : ""
                        QQC2.ToolTip.visible: camHover.hovered && myRow.kind === "cam"
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        HoverHandler {
                            id: camHover
                        }
                    }
                    QQC2.ToolButton {
                        visible: myRow.kind === "cam"
                        icon.name: "document-edit"
                        display: QQC2.AbstractButton.IconOnly
                        text: i18n("Edit this webcam")
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        onClicked: webcamDialog.openFor(myRow.modelData.camIndex, myRow.modelData.index)
                    }
                    QQC2.ToolButton {
                        visible: myRow.kind === "cam"
                        icon.name: "list-remove"
                        display: QQC2.AbstractButton.IconOnly
                        text: i18n("Remove this webcam")
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        onClicked: {
                            var next = myWebcams.camsOf(myRow.modelData.index).slice();
                            next.splice(myRow.modelData.camIndex, 1);
                            myWebcams.save(next, myRow.modelData.index);
                        }
                    }
                }
            }

            QQC2.Button {
                icon.name: "list-add"
                text: i18n("Add a webcam…")
                enabled: myWebcams.cams.length < 20000
                onClicked: webcamDialog.openFor(-1, -1)
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("A webcam of your own: the address of its picture (JPEG, PNG, WebP) or of its MJPEG stream, or the embed code its site gives, and where it is. A right click on the map adds one there too.")
            }

            // A script of the user's that finds the stream of a page: the widget
            // runs it and plays the stream itself (stream-from-script.sh).
            RowLayout {
                Layout.fillWidth: true
                QQC2.Label {
                    text: i18nc("@label:textbox", "Stream script:")
                }
                QQC2.TextField {
                    Layout.fillWidth: true
                    placeholderText: i18n("Path of a script, e.g. /home/me/bin/camera.sh")
                    text: radarTab.configRoot.st_librewxrStreamScript
                    onTextEdited: radarTab.configRoot.st_librewxrStreamScript = text.trim()
                }
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("Optional. For a webcam marked \"Use the stream script\", the widget runs this script with the address of its page, and plays the video stream it prints. Only enter a script you trust. It is not saved in the backups.") + " <a href=\"https://github.com/pnedyalkov91/advanced-weather-widget/blob/main/docs/webcam-lists.md#a-stream-script\">" + i18n("How to write one") + "</a>"
                onLinkActivated: link => Qt.openUrlExternally(link)
                HoverHandler {
                    enabled: parent.hoveredLink !== ""
                    cursorShape: Qt.PointingHandCursor
                }
            }

            // Lists added to My webcams, from the editor below: files of the
            // user's, kept where they are.
            QtDialogs.FileDialog {
                id: myListDialog
                title: i18n("Add a list to My webcams")
                fileMode: QtDialogs.FileDialog.OpenFiles
                nameFilters: [i18n("Webcam lists (*.json *.json.gz *.gz *.tgz)"), i18n("All files (*)")]
                onAccepted: {
                    webcamDialog.close();
                    webcamLists.addMine(selectedFiles.map(function (f) {
                        return f.toString();
                    }));
                }
            }

            // Editor of one webcam: name, picture address, place as
            // "latitude, longitude" (as copied from most maps).
            QQC2.Dialog {
                id: webcamDialog

                property int index: -1   // webcam edited; -1 for a new one
                property var embed: null // { url, page } of the embed code pasted
                readonly property var place: {
                    var m = /^\s*(-?\d+(?:[.,]\d+)?)\s*[,; ]\s*(-?\d+(?:[.,]\d+)?)\s*$/.exec(camPlaceField.text);
                    if (!m)
                        return null;
                    var lat = Number(m[1].replace(",", ".")), lon = Number(m[2].replace(",", "."));
                    return Math.abs(lat) <= 90 && Math.abs(lon) <= 180 ? [lat, lon] : null;
                }
                readonly property bool urlOk: /^https?:\/\/[^\s\/]+\S*$/i.test(camUrlField.text.trim())

                // The code a webcam site gives to show a camera elsewhere, a
                // picture in a link, or null (embedOf in glue-webcams.js).
                function embedOf(text) {
                    var tube = /(?:youtube(?:-nocookie)?\.com\/(?:watch\?(?:[^\s\"'<>]*&)?v=|live\/|embed\/|shorts\/)|youtu\.be\/)([\w-]{11})(?![\w-])/i.exec(text);
                    if (tube)
                        return {
                            url: "https://i.ytimg.com/vi/" + tube[1] + "/hqdefault.jpg",
                            page: "https://www.youtube.com/watch?v=" + tube[1],
                            name: ""
                        };
                    var a = /<a\b[^>]*>/i.exec(text), img = /<img\b[^>]*>/i.exec(text);
                    if (!a || !img)
                        return null;
                    function attr(tag, key) {
                        var m = new RegExp("\\s" + key + "\\s*=\\s*([\"'])(.*?)\\1", "i").exec(tag);
                        return m ? m[2].replace(/&quot;/g, "\"").replace(/&#0?39;/g, "'").replace(/&amp;/g, "&").trim() : "";
                    }
                    var url = attr(img[0], "src"), page = attr(a[0], "href");
                    return /^https?:\/\//i.test(url) && /^https?:\/\//i.test(page) ? {
                        url: url,
                        page: page,
                        name: attr(img[0], "alt").slice(0, 80)
                    } : null;
                }

                // Its page, or its address, is a YouTube video.
                readonly property bool onTube: {
                    var u = camUrlField.text.trim(), code = embedOf(embed && embed.url === u ? embed.page : u);
                    return !!code && code.page.indexOf("https://www.youtube.com/") === 0;
                }
                // The list of the camera, as myWebcams.camsOf takes it.
                property int list: -1
                function openFor(i, inList) {
                    index = i;
                    list = inList;
                    var c = i >= 0 ? myWebcams.camsOf(inList)[i] : null;
                    embed = c && c.page ? {
                        url: c.url,
                        page: c.page
                    } : null;
                    camNameField.text = c ? (c.name || "") : "";
                    camUrlField.text = c ? c.url : "";
                    camPlaceField.text = c ? Number(c.lat).toFixed(5) + ", " + Number(c.lon).toFixed(5) : "";
                    camControlsBox.checked = !(c && c.controls === 0);
                    camScriptBox.checked = !!(c && c.script);
                    cats = CamPlaces.catsOf(c ? c.cat : null);
                    // Its continent and country as saved; a new place fills
                    // them again (placeOf), the user may change them then.
                    placedAt = place ? place.join(",") : "";
                    setPlace(c && typeof c.ct === "string" ? c.ct : "", c && typeof c.co === "string" ? c.co : "");
                    typeSet = !!(c && (c.type === "video" || c.type === "picture"));
                    camTypeBox.currentIndex = typeSet ? (c.type === "video" ? 1 : 0) : (guessVideo(camUrlField.text) ? 1 : 0);
                    open();
                }

                // Its categories, and those offered: known by name, then those the
                // user's lists have besides. [{ cat, name }]
                property var cats: []
                readonly property var catChoices: {
                    var ids = Object.keys(webcamLists.catNames), more = [];
                    [webcamLists.mineInfo].concat(webcamLists.lists.filter(function (l) {
                        return l.my === true;
                    }).map(function (l) {
                        return webcamLists.fileInfo[l.url];
                    })).forEach(function (info) {
                        Object.keys(info && info.cats || {}).forEach(function (k) {
                            if (k !== "" && ids.indexOf(k) < 0 && more.indexOf(k) < 0)
                                more.push(k);
                        });
                    });
                    return ids.concat(more.sort()).filter(function (k) {
                        return cats.indexOf(k) < 0;
                    }).map(function (k) {
                        return {
                            cat: k,
                            name: webcamLists.catName(k)
                        };
                    });
                }
                // Where a new one is saved: the user's own file, or a list added
                // to it whose cameras can be changed. [{ index, name }]
                readonly property var targets: [{
                        index: -1,
                        name: webcamLists.nameOf(webcamLists.mine.url)
                    }].concat(webcamLists.lists.map(function (l, i) {
                    return {
                        index: i,
                        name: webcamLists.nameOf(l.url),
                        can: l.my === true && !!webcamLists.fileCams[l.url]
                    };
                }).filter(function (t) {
                    return t.can;
                }))

                // The continents offered, the last for none.
                readonly property var continents: webcamSources.continents.concat([{
                    ct: "",
                    name: i18n("Unknown place")
                }])
                function setPlace(ct, co) {
                    var k = continents.findIndex(function (c) {
                        return c.ct === ct;
                    });
                    camContinentBox.currentIndex = k >= 0 ? k : continents.length - 1;
                    camCountryField.text = co;
                }
                // The place whose continent and country are shown, so that
                // only a new one asks for them.
                property string placedAt: ""
                onPlaceChanged: {
                    if (visible && place && place.join(",") !== placedAt)
                        placeTimer.restart();
                }
                Timer {
                    id: placeTimer
                    interval: 400
                    onTriggered: {
                        var pl = webcamDialog.place;
                        if (!pl)
                            return;
                        webcamDialog.placedAt = pl.join(",");
                        placeFinder.connectSource("python3 -I " + myWebcams.quote(myWebcams.tool.replace(/my-webcams\.sh$/, "place-cams.py")) + " " + Number(pl[0]) + " " + Number(pl[1]));
                    }
                }
                Plasma5Support.DataSource {
                    id: placeFinder
                    engine: "executable"
                    connectedSources: []
                    onNewData: (sourceName, data) => {
                        disconnectSource(sourceName);
                        var m = /^([a-z]*)\|(.*)$/.exec(String(data["stdout"] || "").trim());
                        // Only for the place still in the field.
                        if (m && sourceName.endsWith(" " + webcamDialog.placedAt.replace(",", " ")))
                            webcamDialog.setPlace(m[1], m[2]);
                    }
                }

                // Picture or video: guessed from the address (as the map does)
                // until chosen.
                property bool typeSet: false
                function guessVideo(u) {
                    var path = String(u).trim().split(/[?#]/)[0];
                    return /\.(mp4|m4v|webm|m3u8)$/i.test(path) || /mjpg|mjpeg|video\.cgi|faststream/i.test(u) || /^https?:\/\/([^\/?#:]+\.)?skaping\.com\/.*\/video(pano|-|\/|$)/i.test(String(u).trim());
                }
                parent: QQC2.Overlay.overlay
                anchors.centerIn: parent
                modal: true
                width: Math.min(parent ? parent.width - Kirigami.Units.gridUnit * 2 : 600, Kirigami.Units.gridUnit * 30)
                title: index >= 0 ? i18n("Edit a webcam") : i18n("Add a webcam")
                // Rows come and go: the height follows them.
                contentHeight: camGrid.implicitHeight
                standardButtons: QQC2.Dialog.Ok | QQC2.Dialog.Cancel
                onOpened: okButton().enabled = Qt.binding(function () {
                    return webcamDialog.urlOk && webcamDialog.place !== null;
                })
                function okButton() {
                    return standardButton(QQC2.Dialog.Ok);
                }
                onAccepted: {
                    if (!urlOk || !place)
                        return;
                    var cam = {
                        lon: place[1],
                        lat: place[0],
                        name: camNameField.text.trim().slice(0, 80),
                        url: camUrlField.text.trim()
                    };
                    if (embed && embed.url === cam.url)
                        cam.page = embed.page;
                    if (camScriptBox.checked)
                        cam.script = 1;
                    if (onTube && !camControlsBox.checked)
                        cam.controls = 0;
                    cam.type = camTypeBox.currentIndex === 1 ? "video" : "picture";
                    // Its place as shown: "at" tells my-webcams.sh it is placed.
                    cam.ct = continents[camContinentBox.currentIndex] ? continents[camContinentBox.currentIndex].ct : "";
                    cam.co = camCountryField.text.trim().slice(0, 60);
                    cam.at = [cam.lon, cam.lat];
                    var next = myWebcams.camsOf(list).slice();
                    if (cats.length)
                        cam.cat = cats.slice();
                    if (index >= 0)
                        next[index] = cam;
                    else
                        next.push(cam);
                    myWebcams.save(next, list);
                }

                GridLayout {
                    id: camGrid
                    anchors.fill: parent
                    columns: 2

                    // Or a whole list at once, kept in its own file.
                    QQC2.Button {
                        visible: webcamDialog.index < 0
                        Layout.columnSpan: 2
                        icon.name: "document-open"
                        text: i18n("Choose a list…")
                        enabled: webcamLists.lists.length < 200
                        onClicked: myListDialog.open()
                    }
                    QQC2.Label {
                        visible: webcamDialog.index < 0
                        Layout.columnSpan: 2
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                        opacity: 0.7
                        text: i18n("A file of several webcams, shown under My webcams. Or a single one:")
                    }
                    QQC2.Label {
                        text: i18n("Name:")
                    }
                    QQC2.TextField {
                        id: camNameField
                        Layout.fillWidth: true
                        placeholderText: i18n("Optional")
                    }
                    QQC2.Label {
                        text: i18n("Picture or stream:")
                    }
                    QQC2.TextField {
                        id: camUrlField
                        Layout.fillWidth: true
                        placeholderText: "https://…/webcam.jpg"
                        onTextEdited: {
                            var code = webcamDialog.embedOf(text);
                            if (!code)
                                return;
                            webcamDialog.embed = code;
                            if (!camNameField.text.trim())
                                camNameField.text = code.name;
                            text = code.url;
                        }
                        onTextChanged: {
                            if (!webcamDialog.typeSet)
                                camTypeBox.currentIndex = webcamDialog.guessVideo(text) ? 1 : 0;
                        }
                    }
                    QQC2.Label {
                        text: i18n("Type:")
                    }
                    QQC2.ComboBox {
                        id: camTypeBox
                        model: [i18n("Picture"), i18n("Video")]
                        onActivated: webcamDialog.typeSet = true
                    }
                    QQC2.Label {
                        text: i18nc("@label of a webcam", "Category:")
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        QQC2.ComboBox {
                            // Always on its first line: what is picked goes beside it.
                            model: [webcamDialog.cats.length ? i18nc("@item adds a webcam category to those chosen", "Add another…") : i18nc("@item no webcam category", "None")].concat(webcamDialog.catChoices.map(function (c) {
                                return c.name;
                            }))
                            onActivated: at => {
                                if (at > 0)
                                    webcamDialog.cats = webcamDialog.cats.concat([webcamDialog.catChoices[at - 1].cat]);
                                currentIndex = 0;
                            }
                        }
                        Repeater {
                            model: webcamDialog.cats
                            delegate: QQC2.Button {
                                required property string modelData
                                text: webcamLists.catName(modelData)
                                icon.name: "list-remove"
                                QQC2.ToolTip.text: i18nc("@action:button removes the user's webcam", "Remove")
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                                onClicked: {
                                    var gone = modelData;
                                    webcamDialog.cats = webcamDialog.cats.filter(function (c) {
                                        return c !== gone;
                                    });
                                }
                            }
                        }
                    }
                    QQC2.Label {
                        visible: camListBox.visible
                        text: i18nc("@label the file a webcam is saved in", "List:")
                    }
                    QQC2.ComboBox {
                        id: camListBox
                        visible: webcamDialog.index < 0 && webcamDialog.targets.length > 1
                        Layout.fillWidth: true
                        model: webcamDialog.targets.map(function (t) {
                            return t.name;
                        })
                        currentIndex: Math.max(0, webcamDialog.targets.findIndex(function (t) {
                            return t.index === webcamDialog.list;
                        }))
                        onActivated: at => webcamDialog.list = webcamDialog.targets[at].index
                    }
                    QQC2.Label {
                        text: i18n("Latitude, longitude:")
                    }
                    QQC2.TextField {
                        id: camPlaceField
                        Layout.fillWidth: true
                        placeholderText: "48.58, 7.75"
                    }
                    QQC2.Label {
                        text: i18n("Continent:")
                    }
                    QQC2.ComboBox {
                        id: camContinentBox
                        model: webcamDialog.continents.map(function (c) {
                            return c.name;
                        })
                    }
                    QQC2.Label {
                        text: i18n("Country:")
                    }
                    QQC2.TextField {
                        id: camCountryField
                        Layout.fillWidth: true
                        placeholderText: i18n("None, found from the place")
                    }
                    Item {
                        visible: camScriptBox.visible
                    }
                    QQC2.CheckBox {
                        id: camScriptBox
                        visible: radarTab.configRoot.st_librewxrStreamScript !== ""
                        text: i18nc("@option:check", "Use the stream script")
                    }
                    Item {
                        visible: camControlsBox.visible
                    }
                    QQC2.CheckBox {
                        id: camControlsBox
                        visible: webcamDialog.onTube
                        text: i18nc("@option:check", "Show the YouTube controls")
                    }
                }
            }
        }

        // The user's own lists of webcams, in the format of the widget's list
        // (vendor/webcams.json.gz), gzipped or not. They stay on the user's
        // computer, so a list made for oneself can hold any camera.
        QQC2.Label {
            text: i18n("Webcam lists:")
            visible: radarTab.newMapSettings
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 1 ? Kirigami.Units.smallSpacing * 2 : Kirigami.Units.smallSpacing
        }
        ColumnLayout {
            id: webcamLists
            Layout.fillWidth: true
            spacing: 8
            visible: radarTab.newMapSettings

            readonly property var lists: {
                var l = [];
                try {
                    l = JSON.parse(radarTab.configRoot.st_librewxrWebcamLists || "[]");
                } catch (e) {
                    l = [];
                }
                return Array.isArray(l) ? l.filter(function (x) {
                    return x && typeof x.url === "string";
                }) : [];
            }
            function save(next) {
                radarTab.configRoot.st_librewxrWebcamLists = JSON.stringify(next);
            }
            // The user's own webcams (my-webcams.json), shown in My webcams by
            // place, hidden whole or by place as a list is: { on, off: ["eu|France"] }.
            readonly property var mine: {
                var st = {};
                try {
                    st = JSON.parse(radarTab.configRoot.st_librewxrMyWebcamsState || "{}") || {};
                } catch (e) {
                    st = {};
                }
                return {
                    kind: "list",
                    mine: true,
                    key: "#mine",
                    depth: 0,
                    url: "my-webcams.json",
                    on: st.on !== false,
                    off: Array.isArray(st.off) ? st.off.filter(function (t) {
                        return typeof t === "string";
                    }) : [],
                    index: -1
                };
            }
            function saveMine(on, off) {
                var st = {};
                if (!on)
                    st.on = false;
                if (off.length)
                    st.off = off.slice().sort();
                radarTab.configRoot.st_librewxrMyWebcamsState = JSON.stringify(st);
            }
            // Its places, as placesOf gives a list's, from each camera's own.
            readonly property var mineInfo: CamPlaces.infoOf(myWebcams.cams.map(CamPlaces.placeOf))
            function nameOf(url) {
                return decodeURIComponent(url.split(/[?#]/)[0].split("/").pop() || url);
            }
            function dirOf(url) {
                var path = url.split(/[?#]/)[0];
                return path.substring(0, path.lastIndexOf("/"));
            }
            // The lists as a tree of folders, from the folder each one was added
            // with (its "root": the folder picked with "Add a folder…", or its own
            // folder), flattened into the rows shown: the folders unfolded show
            // their subfolders, then their lists. A row: { kind: "folder", key, depth,
            // name, indexes, onCount }, { kind: "list", depth, url, on, off,
            // index }, and under a list unfolded, the rows of placeRows.
            readonly property var rows: {
                var top = [], nodes = {};
                function node(key, name, parentNode) {
                    if (!nodes[key]) {
                        nodes[key] = {
                            key: key,
                            name: name,
                            folders: [],
                            lists: [],
                            indexes: [],
                            onCount: 0
                        };
                        (parentNode ? parentNode.folders : top).push(nodes[key]);
                    }
                    return nodes[key];
                }
                lists.forEach(function (l, i) {
                // Shown in My webcams.
                if (l.my === true)
                    return;
                var dir = realDir(dirOf(l.url)), from = typeof l.root === "string" ? realDir(l.root) : "";
                var root = from && (dir === from || dir.indexOf(from + "/") === 0) ? from : dir;
                    var n = node(root, decodeURIComponent(root.split("/").pop() || root), null), path = [n];
                    dir.substring(root.length).split("/").filter(function (s) {
                        return s !== "";
                    }).forEach(function (part) {
                        n = node(n.key + "/" + part, decodeURIComponent(part), n);
                        path.push(n);
                    });
                    n.lists.push({
                        kind: "list",
                        url: l.url,
                        on: l.on !== false && !(Array.isArray(l.off) && CamPlaces.allOff(l.off, fileInfo[l.url])),
                        off: Array.isArray(l.off) ? l.off : [],
                        index: i
                    });
                    path.forEach(function (p) {
                        p.indexes.push(i);
                        if (l.on !== false)
                            p.onCount++;
                    });
                });
                var out = [];
                function walk(n, depth) {
                    out.push({
                        kind: "folder",
                        key: n.key,
                        depth: depth,
                        name: n.name,
                        indexes: n.indexes,
                        onCount: n.onCount
                    });
                    if (!openDirs[n.key])
                        return;
                    n.folders.forEach(function (f) {
                        walk(f, depth + 1);
                    });
                    n.lists.forEach(function (l) {
                        out.push(Object.assign({
                            depth: depth + 1,
                            key: l.url
                        }, l));
                        if (openDirs[l.url])
                            placeRows(l, depth + 2).forEach(function (r) {
                                out.push(r);
                            });
                    });
                }
                top.forEach(function (n) {
                    walk(n, 0);
                });
                return out;
            }
            // The categories known by name; another one is shown as it is written.
            readonly property var catNames: ({
                    landscape: i18nc("webcam category", "Landscapes"),
                    beach: i18nc("webcam category", "Beaches"),
                    city: i18nc("webcam category", "Cities"),
                    harbour: i18nc("webcam category", "Harbours"),
                    lake: i18nc("webcam category", "Lakes"),
                    ski: i18nc("webcam category", "Ski slopes"),
                    mountain: i18nc("webcam category", "Mountains"),
                    volcano: i18nc("webcam category", "Volcanoes"),
                    unesco: i18nc("webcam category", "UNESCO sites"),
                    animals: i18nc("webcam category", "Animals"),
                    christmas: i18nc("webcam category", "Christmas"),
                    traffic: i18nc("webcam category", "Traffic"),
                    top: i18nc("webcam category", "Top webcams"),
                    "new": i18nc("webcam category", "New webcams"),
                    web: i18nc("webcam category", "From the web")
                })
            function catName(cat) {
                return cat === "" ? i18n("No category") : catNames[cat] || cat.charAt(0).toUpperCase() + cat.slice(1);
            }
            // The rows of a list's places: its categories if it has any, its
            // continents, then, unfolded, their countries, with their number of
            // cameras (read from the file).
            function placeRows(l, depth) {
                var info = l.mine ? mineInfo : fileInfo[l.url];
                if (info === undefined || typeof info === "string")
                    return [{
                        kind: "note",
                        depth: depth,
                        key: l.url + "#note",
                        name: info === undefined || info === "reading" ? i18n("Reading the list…") : info
                    }];
                var out = CamPlaces.rows(l, info, {
                    depth: depth,
                    open: openDirs,
                    continents: webcamSources.continents.concat([{
                        ct: "",
                        name: i18n("Unknown place")
                    }]),
                    noCountry: i18n("No country"),
                    byCountry: i18n("By country"),
                    byCategory: i18n("By category"),
                    catName: catName,
                    catOrder: Object.keys(catNames),
                    cams: l.mine ? myWebcams.cams : l.my ? fileCams[l.url] || null : null
                });
                return out.length ? out : [{
                    kind: "note",
                    depth: depth,
                    key: l.url + "#note",
                    name: i18n("No places in this list")
                }];
            }
            // What each list file holds, by its address (CamPlaces.infoOf), or a
            // text while it is read or when it cannot be.
            property var fileInfo: ({})
            // The cameras of those that can be changed one by one: a plain list,
            // as my-webcams.json, in a file that is not compressed.
            property var fileCams: ({})
            property var reading: ({})
            function pathOf(url) {
                return decodeURIComponent(url.replace(/^file:\/\//, "").split(/[?#]/)[0]);
            }
            function setFile(url, text) {
                var data = null;
                if (!/\.(gz|tgz)$/i.test(pathOf(url)))
                    try {
                        data = JSON.parse(text);
                    } catch (e) {}
                var all = Object.assign({}, fileCams);
                if (Array.isArray(data) && data.every(function (c) {
                    return c && typeof c.url === "string";
                }))
                    all[url] = data;
                else
                    delete all[url];
                fileCams = all;
                var info = Object.assign({}, fileInfo);
                info[url] = placesOf(text);
                fileInfo = info;
            }
            function setCams(url, cams) {
                setFile(url, JSON.stringify(cams));
            }
            function readAgain(url) {
                var info = Object.assign({}, fileInfo);
                delete info[url];
                fileInfo = info;
                readFile(url);
            }
            // Its file changed: the map reads it again.
            function setRev(index) {
                var next = lists.slice();
                next[index] = Object.assign({}, next[index], {
                    rev: Date.now()
                });
                save(next);
            }
            function readFile(url) {
                if (fileInfo[url] !== undefined || url.indexOf("file://") !== 0)
                    return;
                var info = Object.assign({}, fileInfo);
                info[url] = "reading";
                fileInfo = info;
                var path = pathOf(url);
                var cmd = "zcat -f -- '" + path.replace(/'/g, "'\\''") + "'";
                reading[cmd] = url;
                fileReader.connectSource(cmd);
            }
            function placesOf(text) {
                var data;
                try {
                    data = JSON.parse(text);
                } catch (e) {
                    return i18n("This list cannot be read");
                }
                // A list of cameras as my-webcams.json, or the lists' format.
                var plain = Array.isArray(data);
                if (!plain && (!data || !Array.isArray(data.c)))
                    return i18n("This list cannot be read");
                return CamPlaces.infoOf((plain ? data : data.c).filter(function (c) {
                    return plain ? c && typeof c.url === "string" : Array.isArray(c);
                }).map(function (c) {
                    var p = CamPlaces.placeOf(plain ? c : {
                        ct: c[9],
                        co: c[10],
                        cat: c[12]
                    });
                    if (!webcamSources.continents.some(function (k) {
                        return k.ct === p.ct;
                    }))
                        p.ct = "";
                    return p;
                }));
            }
            // The files of the lists added to My webcams, for their numbers.
            function readMine() {
                lists.forEach(function (l) {
                    if (l.my === true)
                        readFile(l.url);
                });
            }
            function setScript(index, on) {
                var next = lists.slice();
                next[index] = Object.assign({}, next[index], {
                    script: on
                });
                save(next);
            }
            // Adds lists to My webcams, 200 lists at most in all; one that was
            // in Webcam lists moves there. Through the stream script at first,
            // when there is one.
            function addMine(urls) {
                readDirs(urls.map(dirOf), function () {
                    var next = lists.slice();
                    urls.map(realUrl).forEach(function (url) {
                        var at = next.findIndex(function (l) {
                            return decodeURIComponent(realUrl(l.url)) === decodeURIComponent(url);
                        });
                        var l = {
                            url: url,
                            on: true,
                            my: true,
                            script: radarTab.configRoot.st_librewxrStreamScript !== ""
                        };
                        if (at >= 0 && next[at].my !== true)
                            next[at] = l;
                        else if (at < 0 && next.length < 200)
                            next.push(l);
                    });
                    save(next);
                });
            }
            // What a click on a row's box does: a place partly on is turned all
            // on; a branch partly on is emptied, as its list is.
            function turnsOn(row) {
                return row.kind === "branch" ? row.offCount === row.tokens.length : row.offCount > 0;
            }
            // Turns places of a list on or off (their tokens, see camPlaces.js).
            function setPlaces(index, tokens, on) {
                if (index < 0) {
                    var st = CamPlaces.turnIn(mine, tokens, on, mineInfo);
                    saveMine(st.on, st.off);
                    return;
                }
                var next = lists.slice(), l = next[index];
                next[index] = Object.assign({}, l, CamPlaces.turnIn({
                    on: l.on !== false,
                    off: Array.isArray(l.off) ? l.off : []
                }, tokens, on, fileInfo[l.url]));
                save(next);
            }

            Plasma5Support.DataSource {
                id: fileReader
                engine: "executable"
                connectedSources: []
                onNewData: function (sourceName, data) {
                    disconnectSource(sourceName);
                    var url = webcamLists.reading[sourceName];
                    delete webcamLists.reading[sourceName];
                    if (!url)
                        return;
                    webcamLists.setFile(url, data["exit code"] === 0 ? (data["stdout"] || "").toString() : "");
                }
            }
            // The folders unfolded, kept here since a change rebuilds the rows.
            property var openDirs: ({})
        // The real address of each folder, its symbolic links followed, so
        // that a folder reached by two paths is shown once. Read by realpath.
        property var realDirs: ({})
        property var waiting: ({})
        function plainDir(dir) {
            return dir.split("/").map(function (s) {
                try {
                    return encodeURIComponent(decodeURIComponent(s)).replace(/^file%3A$/, "file:");
                } catch (e) {
                    return s;
                }
            }).join("/");
        }
        function realDir(dir) {
            return dir.indexOf("file://") === 0 ? realDirs[dir] || plainDir(dir) : dir;
        }
        // Reads the real addresses of the folders not known yet, then calls
        // done (if any).
        function readDirs(dirs, done) {
            var todo = dirs.filter(function (d, i) {
                return d.indexOf("file:///") === 0 && realDirs[d] === undefined && dirs.indexOf(d) === i;
            });
            if (!todo.length) {
                if (done)
                    done();
                return;
            }
            var cmd = "realpath -mz -- " + todo.map(function (d) {
                return "'" + decodeURIComponent(d.substring(7)).replace(/'/g, "'\\''") + "'";
            }).join(" ") + " | tr '\\n\\0' '?\\n'";
            var w = waiting[cmd] = waiting[cmd] || {
                dirs: todo,
                done: []
            };
            if (done)
                w.done.push(done);
            dirReader.connectSource(cmd);
        }
        function readListDirs() {
            var dirs = [];
            lists.forEach(function (l) {
                dirs.push(dirOf(l.url));
                if (typeof l.root === "string")
                    dirs.push(l.root);
            });
            readDirs(dirs);
        }
            // Nothing is read before the page is complete: the readers are still
        // being set up then, which would stop a file half read.
        property bool ready: false
        onListsChanged: {
            if (!ready)
                return;
            readListDirs();
            readMine();
        }
        Component.onCompleted: {
            ready = true;
            readListDirs();
            readMine();
        }

        Plasma5Support.DataSource {
            id: dirReader
            engine: "executable"
            connectedSources: []
            onNewData: function (sourceName, data) {
                disconnectSource(sourceName);
                var w = webcamLists.waiting[sourceName];
                delete webcamLists.waiting[sourceName];
                if (!w)
                    return;
                var paths = (data["stdout"] || "").toString().split("\n"), known = Object.assign({}, webcamLists.realDirs);
                w.dirs.forEach(function (d, i) {
                    known[d] = paths[i] && paths[i].charAt(0) === "/" ? webcamLists.plainDir("file://" + paths[i].split("/").map(encodeURIComponent).join("/")) : webcamLists.plainDir(d);
                });
                webcamLists.realDirs = known;
                w.done.forEach(function (f) {
                    f();
                });
            }
        }
        // A list's address, by the real address of its folder.
        function realUrl(url) {
            return url.indexOf("file://") === 0 ? realDir(dirOf(url)) + url.split(/[?#]/)[0].substring(dirOf(url).length) : url;
        }
            // Adds lists at the end, 200 at most. root: the folder they were
            // added with; a list already there is filed under it too.
            function add(urls, root) {
            readDirs(urls.map(dirOf).concat(root ? [root] : []), function () {
                addRead(urls.map(realUrl), root ? realDir(root) : root);
            });
        }
        function addRead(urls, root) {
                var next = lists.slice();
                urls.forEach(function (url) {
                    var at = -1;
                    next.forEach(function (l, i) {
                    if (decodeURIComponent(realUrl(l.url)) === decodeURIComponent(url))
                            at = i;
                    });
                    if (at >= 0) {
                        if (root)
                            next[at] = Object.assign({}, next[at], {
                                root: root
                            });
                    } else if (next.length < 200) {
                        var l = {
                            url: url,
                            on: true
                        };
                        if (root)
                            l.root = root;
                        next.push(l);
                    }
                });
                save(next);
            }
            // Adds every list file of a folder and of its subfolders (a list per
            // country in a folder per continent, say), read by find.
            property string findingRoot: ""
            function addFolder(folderUrl) {
                var path = decodeURIComponent(folderUrl.toString().replace(/^file:\/\//, "")).replace(/\/+$/, "");
                if (!path)
                    return;
                findingRoot = "file://" + path.split("/").map(encodeURIComponent).join("/");
                listFinder.connectSource("find '" + path.replace(/'/g, "'\\''") + "' -maxdepth 4 -type f \\( -name '*.json' -o -name '*.gz' -o -name '*.tgz' \\) | sort");
            }
            function setOn(indexes, on) {
                if (indexes.length === 1 && indexes[0] < 0) {
                    var st = CamPlaces.turnList(mine, on, mineInfo);
                    saveMine(st.on, st.off);
                    return;
                }
                var next = lists.slice();
                indexes.forEach(function (i) {
                    next[i] = Object.assign({}, next[i], CamPlaces.turnList({
                        off: Array.isArray(next[i].off) ? next[i].off : []
                    }, on, fileInfo[next[i].url]));
                });
                save(next);
            }
            function remove(indexes) {
                save(lists.filter(function (l, i) {
                    return indexes.indexOf(i) < 0;
                }));
            }

            Repeater {
                model: webcamLists.rows
                delegate: RowLayout {
                    id: listRow
                    required property var modelData
                    readonly property string kind: modelData.kind
                    readonly property bool folder: kind === "folder"
                    readonly property bool unfolds: folder || (kind === "list" && (modelData.mine || modelData.url.indexOf("file://") === 0)) || ((kind === "branch" || kind === "category" || kind === "continent") && modelData.unfolds)
                    readonly property bool expanded: unfolds && !!webcamLists.openDirs[modelData.key]
                    readonly property int total: folder ? modelData.indexes.length : 1
                    Layout.fillWidth: true
                    Layout.leftMargin: Kirigami.Units.gridUnit * 1.5 * modelData.depth
                    spacing: 0

                    QQC2.ToolButton {
                        // A row that does not unfold keeps the room of the arrow.
                        opacity: listRow.unfolds ? 1 : 0
                        enabled: listRow.unfolds
                        icon.name: listRow.expanded ? "arrow-down" : (Qt.application.layoutDirection === Qt.RightToLeft ? "arrow-left" : "arrow-right")
                        display: QQC2.AbstractButton.IconOnly
                        text: listRow.kind === "list" ? (listRow.expanded ? i18n("Hide the places") : i18n("Show the places")) : (listRow.expanded ? i18n("Hide the lists") : i18n("Show the lists"))
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered && listRow.unfolds
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        // Everything read first: a change of openDirs or fileInfo
                        // rebuilds the rows, this one with them.
                        onClicked: {
                            var lists = webcamLists, m = listRow.modelData, opening = !listRow.expanded, isList = listRow.kind === "list";
                            var open = Object.assign({}, lists.openDirs);
                            open[m.key] = opening;
                            lists.openDirs = open;
                            if (isList && opening && !m.mine)
                                lists.readFile(m.url);
                        }
                    }
                    QQC2.Label {
                        visible: listRow.kind === "note"
                        Layout.fillWidth: true
                        opacity: 0.7
                        text: listRow.modelData.name || ""
                    }
                    QQC2.CheckBox {
                        visible: listRow.kind !== "note"
                        Layout.fillWidth: true
                        text: {
                            var m = listRow.modelData;
                            if (listRow.folder)
                                return i18ncp("@option:check folder of webcam lists", "%2 (%1 list)", "%2 (%1 lists)", listRow.total, m.name);
                            if (listRow.kind === "list")
                                return webcamLists.nameOf(m.url);
                            if (listRow.kind === "branch")
                                return m.name;
                            if (listRow.kind === "category" || listRow.kind === "continent" || listRow.kind === "country")
                                return i18nc("@option:check place of a webcam list and its number of cameras", "%1 (%2)", m.name, m.count.toLocaleString(Qt.locale(), "f", 0));
                            return "";
                        }
                        checkState: {
                            var m = listRow.modelData;
                            if (listRow.folder)
                                return m.onCount === 0 ? Qt.Unchecked : m.onCount === listRow.total ? Qt.Checked : Qt.PartiallyChecked;
                            if (listRow.kind === "list")
                                return !m.on ? Qt.Unchecked : m.off.length ? Qt.PartiallyChecked : Qt.Checked;
                            if (m.tokens)
                                return m.offCount === m.tokens.length ? Qt.Unchecked : m.offCount ? Qt.PartiallyChecked : Qt.Checked;
                            return Qt.Unchecked;
                        }
                        // Read from the lists: the box's own state is already the
                        // next one when it is clicked. A row all on is turned all
                        // off, otherwise all on.
                        onClicked: {
                            var m = listRow.modelData;
                            if (listRow.folder)
                                webcamLists.setOn(m.indexes, m.onCount < listRow.total);
                            else if (listRow.kind === "list")
                                webcamLists.setOn([m.index], !m.on);
                            else if (m.tokens)
                                webcamLists.setPlaces(m.index, m.tokens, webcamLists.turnsOn(m));
                        }
                        QQC2.ToolTip.text: listRow.folder ? decodeURIComponent(listRow.modelData.key) : (listRow.kind === "list" ? (listRow.modelData.mine ? i18n("Your own webcams, added on the map with a right click or here:\n%1", myWebcams.path) : listRow.modelData.url) : "")
                        QQC2.ToolTip.visible: hovered && QQC2.ToolTip.text !== ""
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                    }
                    QQC2.ToolButton {
                        opacity: listRow.folder || (listRow.kind === "list" && !listRow.modelData.mine) ? 1 : 0
                        enabled: listRow.folder || (listRow.kind === "list" && !listRow.modelData.mine)
                        icon.name: "list-remove"
                        display: QQC2.AbstractButton.IconOnly
                        text: listRow.folder ? i18n("Remove these lists") : i18n("Remove this list")
                        QQC2.ToolTip.text: text
                        QQC2.ToolTip.visible: hovered && enabled
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        onClicked: webcamLists.remove(listRow.folder ? listRow.modelData.indexes : [listRow.modelData.index])
                    }
                }
            }

            RowLayout {
                QQC2.Button {
                    icon.name: "list-add"
                    text: i18n("Add lists…")
                    enabled: webcamLists.lists.length < 200
                    onClicked: webcamListDialog.open()
                }
                QQC2.Button {
                    icon.name: "folder-add"
                    text: i18n("Add a folder…")
                    enabled: webcamLists.lists.length < 200
                    onClicked: webcamFolderDialog.open()
                    QQC2.ToolTip.text: i18n("Adds every list of the folder and of its subfolders")
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                }
            }

            QtDialogs.FolderDialog {
                id: webcamFolderDialog
                title: i18n("Add the webcam lists of a folder")
                onAccepted: webcamLists.addFolder(selectedFolder)
            }

            Plasma5Support.DataSource {
                id: listFinder
                engine: "executable"
                connectedSources: []
                onNewData: function (sourceName, data) {
                    disconnectSource(sourceName);
                    var files = (data["stdout"] || "").toString().split("\n").filter(function (f) {
                        return f !== "";
                    });
                    webcamLists.add(files.map(function (f) {
                        return "file://" + f.split("/").map(encodeURIComponent).join("/");
                    }), webcamLists.findingRoot);
                }
            }

            QtDialogs.FileDialog {
                id: webcamListDialog
                title: i18n("Add webcam lists")
                fileMode: QtDialogs.FileDialog.OpenFiles
                nameFilters: [i18n("Webcam lists (*.json *.json.gz *.gz *.tgz)"), i18n("All files (*)")]
                // Several files at once (a country's list each, say); those
                // already there are skipped, and 200 lists at most are kept.
                onAccepted: webcamLists.add(selectedFiles.map(function (f) {
                    return f.toString();
                }))
            }

            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                textFormat: Text.RichText
                text: i18n("Lists of your own, in the format of the widget's list (JSON, gzipped or not). They stay on your computer. <a href='%1'>How to make one</a>", "https://github.com/rcspam/advanced-weather-widget/blob/feature/webcams/docs/webcam-lists.md")
                onLinkActivated: link => Qt.openUrlExternally(link)
            }
        }

        FillerCell {
            visible: radarTab.columns === 2
        }
        FillerCell {
            visible: radarTab.columns === 2
            Layout.fillWidth: true
        }
    }

    // ── SUB-TAB 4: Cache ───────────────────────────────────────────────────
    FormPage {
        visible: mapTabBar.currentIndex === 4
        columns: radarTab.columns
        enabled: !radarTab.readOnly

        SectionHeader {
            title: i18n("Map Cache")
            Layout.columnSpan: radarTab.columns
            visible: radarTab.cacheShown
        }

        Item {
            visible: radarTab.cacheShown && radarTab.columns === 2
        }
        ColumnLayout {
            visible: radarTab.cacheShown
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            WrappingSwitch {
                objectName: "weatherMapNoDiskCacheSwitch"
                text: i18n("Do not keep a cache on disk")
                checked: radarTab.configRoot.st_weatherMapNoDiskCache
                onToggled: radarTab.configRoot.st_weatherMapNoDiskCache = checked
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("The map keeps what it downloads in memory only, and downloads it again after Plasma restarts: more network traffic. What is already saved on disk is deleted.")
            }
        }

        QQC2.Label {
            text: i18n("Maximum size:")
            visible: radarTab.diskCacheShown
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 2 ? Kirigami.Units.smallSpacing : 0
        }
        ColumnLayout {
            visible: radarTab.diskCacheShown
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            QQC2.ComboBox {
                Layout.preferredWidth: 200
                model: radarTab.cacheSizes.map(function (mb) {
                    return radarTab.sizeText(mb * 1048576);
                })
                currentIndex: Math.max(0, radarTab.cacheSizes.indexOf(radarTab.configRoot.st_weatherMapCacheMB))
                onActivated: radarTab.configRoot.st_weatherMapCacheMB = radarTab.cacheSizes[currentIndex]
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("Map tiles and forecast pictures already seen stay on disk, so they are not downloaded a second time. A new size applies the next time Plasma starts.")
            }
            QQC2.Label {
                Layout.fillWidth: true
                visible: radarTab.cacheSizeWaits
                wrapMode: Text.WordWrap
                text: i18nc("the cache size in force until Plasma restarts", "In force until then: %1.", radarTab.sizeText(radarTab.cacheMaxBytes))
            }
        }

        QQC2.Label {
            text: i18n("Clear automatically:")
            visible: radarTab.diskCacheShown
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        QQC2.ComboBox {
            readonly property var days: [0, 1, 7, 30]
            visible: radarTab.diskCacheShown
            Layout.preferredWidth: 200
            model: [i18n("Never"), i18n("Every day"), i18n("Every week"), i18n("Every month")]
            currentIndex: Math.max(0, days.indexOf(radarTab.configRoot.st_weatherMapCacheAutoClearDays))
            onActivated: radarTab.configRoot.st_weatherMapCacheAutoClearDays = days[currentIndex]
        }

        QQC2.Label {
            text: i18n("Used:")
            visible: radarTab.diskCacheShown
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
        }
        RowLayout {
            visible: radarTab.diskCacheShown
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing
            // The Plasma bar: the system-style one (QQC2) took its space but drew
            // nothing, and KCapacityBar is a QWidget, which QML cannot show.
            PlasmaComponents3.ProgressBar {
                objectName: "weatherMapCacheBar"
                // (narrower when the window is)
                Layout.fillWidth: true
                Layout.minimumWidth: Kirigami.Units.gridUnit * 3
                Layout.preferredWidth: Kirigami.Units.gridUnit * 7
                Layout.maximumWidth: Kirigami.Units.gridUnit * 7
                from: 0
                to: radarTab.cacheMaxBytes
                // (-1 while the size is being checked: drawn as empty)
                value: Math.max(0, radarTab.configRoot.mapCacheUsedBytes)
            }
            QQC2.Label {
                text: radarTab.configRoot.mapCacheUsedBytes < 0 ? i18n("Checking…") : i18nc("cache space used, of its maximum size", "%1 of %2", radarTab.sizeText(radarTab.configRoot.mapCacheUsedBytes), radarTab.sizeText(radarTab.cacheMaxBytes))
            }
            QQC2.Button {
                icon.name: "edit-clear-all"
                text: i18n("Clear Cache")
                enabled: radarTab.cacheClearState !== "asked"
                onClicked: radarTab.clearCache()
            }
            QQC2.Label {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                opacity: 0.7
                visible: text !== ""
                text: radarTab.cacheClearState === "asked" ? i18n("Clearing…") : radarTab.cacheClearState === "done" ? i18n("Cache cleared.") : radarTab.cacheClearState === "waiting" ? i18n("The cache will be cleared the next time the map opens.") : ""
            }
        }

        QQC2.Label {
            text: i18n("Cache folder:")
            visible: radarTab.diskCacheShown
            wrapMode: Text.Wrap
            Layout.maximumWidth: Kirigami.Units.gridUnit * 14
            Layout.alignment: Qt.AlignLeft | Qt.AlignTop
            Layout.topMargin: radarTab.columns === 2 ? Kirigami.Units.smallSpacing : 0
        }
        ColumnLayout {
            visible: radarTab.diskCacheShown
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            // The size read finds 0 bytes when there is no folder yet
            readonly property bool folderExists: radarTab.configRoot.mapCacheUsedBytes > 0
            RowLayout {
                Layout.fillWidth: true
                QQC2.TextField {
                    objectName: "weatherMapCacheFolderField"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    readOnly: true
                    selectByMouse: true
                    text: radarTab.configRoot.mapCachePath
                }
                QQC2.Button {
                    objectName: "weatherMapCacheFolderButton"
                    icon.name: "folder-open"
                    text: i18n("Open Folder")
                    enabled: parent.parent.folderExists
                    onClicked: Qt.openUrlExternally("file://" + encodeURI(radarTab.configRoot.mapCachePath).replace(/#/g, "%23").replace(/\?/g, "%3F"))
                }
            }
            QQC2.Label {
                Layout.fillWidth: true
                visible: radarTab.configRoot.mapCacheUsedBytes === 0
                wrapMode: Text.WordWrap
                opacity: 0.7
                text: i18n("The folder is made the first time the map opens.")
            }
        }

        Kirigami.InlineMessage {
            Layout.columnSpan: radarTab.columns
            Layout.fillWidth: true
            visible: radarTab.diskCacheShown && radarTab.configRoot.mapCacheUsedBytes >= 0.85 * radarTab.cacheMaxBytes
            type: Kirigami.MessageType.Information
            text: i18n("The cache is full: the oldest images make room for the new ones. If the map downloads areas it has already shown again, choose a larger size.")
        }

        FillerCell {
            visible: radarTab.columns === 2
        }
        FillerCell {
            visible: radarTab.columns === 2
            Layout.fillWidth: true
        }
    }

    // ── Dialogs ────────────────────────────────────────────────────
    TempPaletteDialog {
        id: tempPaletteDialog
        unit: radarTab.tempUnit
        onSaved: function (palette) {
            var list = radarTab.tempPalettes.slice();
            if (index >= 0)
                list[index] = palette;
            else
                list.push(palette);
            radarTab.saveTempPalettes(list, palette.name);
        }
    }

    // Editor of one palette: its name, then 8 levels, each a color and the
    // speed it goes up to (the last one has no limit).
    QQC2.Dialog {
        id: windPaletteDialog

        property int index: -1       // palette edited; -1 for a new one
        property var levels: []
        readonly property string unitLabel: i18n(W.windUnitLabel(radarTab.windUnit))

        function openFor(i) {
            index = i;
            var from = i >= 0 ? radarTab.windPalettes[i].levels : (windPaletteCombo.currentIndex > 0 ? radarTab.windPalettes[windPaletteCombo.currentIndex - 1].levels : radarTab.defaultWindPalette);
            levels = from.map(function (l) {
                return {
                    max: Number(l.max),
                    color: String(l.color)
                };
            });
            nameField.text = i >= 0 ? radarTab.windPalettes[i].name : "";
            check();
            open();
        }
        function setLevel(i, key, value) {
            var list = levels.slice(), level = {
                max: list[i].max,
                color: list[i].color
            };
            level[key] = value;
            list[i] = level;
            levels = list;
            check();
        }

        // Colors go through the clipboard as "#rrggbb" text, readable by
        // other applications and from them, by way of a hidden text field
        // (clipboardText below). clipboardColor is read when the menu opens.
        property string clipboardColor: ""
        function readClipboardColor() {
            clipboardText.text = "";
            clipboardText.paste();
            clipboardColor = ConfigUtils.colorFromText(clipboardText.text);
            return clipboardColor;
        }
        function copyColor(i) {
            clipboardText.text = levels[i].color;
            clipboardText.selectAll();
            clipboardText.copy();
        }
        function pasteColor(i) {
            var c = readClipboardColor();
            if (c)
                setLevel(i, "color", c);
        }
        // The color a drag carries: a color (KDE color buttons and
        // pickers) or a text such as "#1e64ff"; "" when it has none.
        function droppedColor(event) {
            if (event.hasColor) {
                var c = event.colorData;
                return ConfigUtils.colorFromText(Qt.rgba(c.r, c.g, c.b, 1).toString());
            }
            return event.hasText ? ConfigUtils.colorFromText(event.text) : "";
        }
        // A dropped color goes to level i; false when the drop has none.
        function dropColor(i, event) {
            var c = droppedColor(event);
            if (!c)
                return false;
            setLevel(i, "color", c);
            quietColorButtons();
            return true;
        }
        // Qt follows a drag and drop with a click on a color button, which
        // would open the color window for nothing: the buttons ignore
        // clicks for a moment after a drag or a drop.
        property real _colorClicksFrom: 0
        function quietColorButtons() {
            _colorClicksFrom = Date.now() + 500;
        }
        // The OK button waits for a free name and limits that go up.
        function check() {
            var name = nameField.text.trim(), problem = "";
            if (!name)
                problem = i18n("Give the palette a name.");
            for (var k = 0; k < radarTab.windPalettes.length && !problem; k++) {
                if (k !== index && radarTab.windPalettes[k].name === name)
                    problem = i18n("Another palette has this name.");
            }
            for (var j = 0; j < 7 && !problem; j++) {
                if (!(levels[j].max > (j > 0 ? levels[j - 1].max : 0)))
                    problem = i18n("Each level must go higher than the one before.");
            }
            errorLabel.text = problem;
            var ok = standardButton(QQC2.Dialog.Ok);
            if (ok)
                ok.enabled = problem === "";
        }

        parent: QQC2.Overlay.overlay
        anchors.centerIn: parent
        modal: true
        title: index < 0 ? i18n("New wind palette") : i18n("Edit wind palette")
        standardButtons: QQC2.Dialog.Ok | QQC2.Dialog.Cancel
        onAccepted: {
            var entry = {
                name: nameField.text.trim(),
                levels: levels.map(function (l, i) {
                    return {
                        max: i === 7 ? 0 : Math.round(l.max * 1000) / 1000,
                        color: l.color
                    };
                })
            };
            var list = radarTab.windPalettes.slice();
            if (index >= 0)
                list[index] = entry;
            else
                list.push(entry);
            radarTab.saveWindPalettes(list, entry.name);
        }

        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            QQC2.TextField {
                id: nameField
                Layout.fillWidth: true
                placeholderText: i18n("Palette name")
                onTextChanged: windPaletteDialog.check()
            }
            TextEdit {
                id: clipboardText
                visible: false
            }
            Repeater {
                model: 8
                delegate: RowLayout {
                    id: levelRow
                    required property int index
                    readonly property string levelColor: windPaletteDialog.levels.length ? windPaletteDialog.levels[levelRow.index].color : "#ffffff"
                    property url dragImage
                    spacing: Kirigami.Units.smallSpacing

                    // The color button of KQuickControls, plus: right-click
                    // copies or pastes the color, and so do Ctrl+C and Ctrl+V
                    // on the focused button. A color dragged onto another
                    // level, or dropped from another application, becomes
                    // that level's color. A click opens the color window,
                    // except the one Qt sends at the end of a drag.
                    QQC2.Button {
                        id: levelColorButton
                        objectName: "windLevelColor"
                        property bool dragged: false   // a drag left from this press
                        implicitWidth: 48
                        Accessible.name: i18n("Wind color")

                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 4
                            color: levelRow.levelColor
                        }
                        QtDialogs.ColorDialog {
                            id: levelColorDialog
                            title: i18n("Wind color")
                            parentWindow: levelColorButton.Window.window
                            onAccepted: windPaletteDialog.setLevel(levelRow.index, "color", ConfigUtils.colorFromText(selectedColor.toString()) || levelRow.levelColor)
                        }
                        onPressed: dragged = false
                        onClicked: {
                            if (dragged || Date.now() < windPaletteDialog._colorClicksFrom)
                                return;
                            levelColorDialog.selectedColor = levelRow.levelColor;
                            levelColorDialog.open();
                        }

                        QQC2.ToolTip.visible: hovered && !levelColorDrag.active && !levelColorMenu.visible
                        QQC2.ToolTip.text: i18n("%1. Right-click to copy or paste it, drag it onto another level.", levelRow.levelColor)
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay

                        Keys.onPressed: event => {
                            if (event.matches(StandardKey.Copy)) {
                                windPaletteDialog.copyColor(levelRow.index);
                                event.accepted = true;
                            } else if (event.matches(StandardKey.Paste)) {
                                windPaletteDialog.pasteColor(levelRow.index);
                                event.accepted = true;
                            }
                        }

                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: levelColorMenu.popup()
                        }
                        // The picture under the pointer while dragging, taken
                        // beforehand: the drag starts at once.
                        HoverHandler {
                            onHoveredChanged: {
                                if (hovered)
                                    levelColorButton.grabToImage(result => levelRow.dragImage = result.url);
                            }
                        }
                        DragHandler {
                            id: levelColorDrag
                            target: null
                            onActiveChanged: {
                                if (active)
                                    levelColorButton.dragged = true;
                            }
                        }
                        Drag.active: levelColorDrag.active
                        Drag.dragType: Drag.Automatic
                        Drag.supportedActions: Qt.CopyAction
                        Drag.mimeData: ({
                                "text/plain": levelRow.levelColor
                            })
                        Drag.imageSource: levelRow.dragImage
                        Drag.onDragFinished: windPaletteDialog.quietColorButtons()

                        DropArea {
                            anchors.fill: parent
                            onEntered: drag => drag.accepted = windPaletteDialog.droppedColor(drag) !== ""
                            onDropped: drop => {
                                if (windPaletteDialog.dropColor(levelRow.index, drop))
                                    drop.accept(Qt.CopyAction);
                            }
                        }

                        QQC2.Menu {
                            id: levelColorMenu
                            onAboutToShow: windPaletteDialog.readClipboardColor()
                            QQC2.MenuItem {
                                icon.name: "edit-copy"
                                text: i18n("Copy color")
                                onTriggered: windPaletteDialog.copyColor(levelRow.index)
                            }
                            QQC2.MenuItem {
                                icon.name: "edit-paste"
                                text: i18n("Paste color")
                                enabled: windPaletteDialog.clipboardColor !== ""
                                onTriggered: windPaletteDialog.pasteColor(levelRow.index)
                            }
                        }
                    }
                    QQC2.Label {
                        text: levelRow.index < 7 ? i18n("up to") : (windPaletteDialog.levels.length ? i18n("above %1 %2", radarTab.windToUnit(windPaletteDialog.levels[6].max), windPaletteDialog.unitLabel) : "")
                    }
                    QQC2.TextField {
                        visible: levelRow.index < 7
                        Layout.preferredWidth: Kirigami.Units.gridUnit * 4
                        text: windPaletteDialog.levels.length && levelRow.index < 7 ? String(radarTab.windToUnit(windPaletteDialog.levels[levelRow.index].max)) : ""
                        validator: DoubleValidator {
                            bottom: 0
                            decimals: 1
                            notation: DoubleValidator.StandardNotation
                        }
                        inputMethodHints: Qt.ImhFormattedNumbersOnly
                        onEditingFinished: windPaletteDialog.setLevel(levelRow.index, "max", radarTab.windFromUnit(Number(text.replace(",", "."))))
                    }
                    QQC2.Label {
                        visible: levelRow.index < 7
                        text: windPaletteDialog.unitLabel
                    }
                }
            }
            QQC2.Button {
                icon.name: "edit-reset"
                text: i18n("Default colors and limits")
                onClicked: {
                    windPaletteDialog.levels = radarTab.defaultWindPalette.map(function (l) {
                        return {
                            max: l.max,
                            color: l.color
                        };
                    });
                    windPaletteDialog.check();
                }
            }
            QQC2.Label {
                id: errorLabel
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: Kirigami.Theme.negativeTextColor
                visible: text !== ""
            }
        }
    }
}
