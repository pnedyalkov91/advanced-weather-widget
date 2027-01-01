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
 * FullView.qml - Main widget popup
 */
import QtQuick
import QtQuick.Layouts
import QtQuick.Window          // for Screen
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras

import "../js/core/weather.js" as W
import "../js/core/iconResolver.js" as IconResolver
import "../js/core/configUtils.js" as ConfigUtils
import "../components"
import "../js/core/debug.js" as Dbg
import "../store"
import "simple"
import "forecast"

Rectangle {
    id: fullView
    property var weatherRoot
    property bool inSystemTray: false

    // Layout.preferred* is what Plasma reads to size the panel popup window.
    // width/height are used when the widget sits on the desktop.
    // Compact size when no location is set to avoid overlapping other widgets.
    //
    // NOTE: Layout.minimumWidth/Height are intentionally NOT set here. This
    // component is only ever instantiated once, as main.qml's
    // `fullRepresentation`, and main.qml sets Layout.minimumWidth/Height on
    // that instance from the outside - an outer instantiation-site binding
    // always overrides a type's own internal binding for the same attached
    // property, so any value set here would be dead code. main.qml is the
    // single source of truth for minimum popup size; see it for the actual
    // auto/manual/simple/advanced/tray logic.
    readonly property bool _hasLocation: weatherRoot && weatherRoot.hasSelectedTown
    readonly property bool _isRadarTab: _hasLocation && activeTab === 2 && showRadarTab
    readonly property bool _isHistoryTab: _hasLocation && activeTab === 3 && showHistoryTab
    readonly property bool isSimpleMode: (Cfg.of(Plasmoid.id).widgetLayoutMode || "advanced") === "simple"
    Layout.preferredWidth: _hasLocation ? (isSimpleMode ? 800 : 540) : 280
    Layout.preferredHeight: _hasLocation ? (isSimpleMode ? 550 : ((_isRadarTab || _isHistoryTab) ? 680 : 550)) : 220
    width: _hasLocation ? (isSimpleMode ? 800 : 540) : 280
    height: _hasLocation ? (isSimpleMode ? 550 : ((_isRadarTab || _isHistoryTab) ? 680 : 550)) : 220
    clip: true

    // Maximum height: 90% of screen height, but no more than 40 grid units
    readonly property int maxHeight: Math.min(Screen.desktopAvailableHeight * 0.9, Kirigami.Units.gridUnit * 40)

    // Condition icon theme for the hero icon - "kde" uses system icons, others use SVGs
    readonly property string conditionIconTheme: {
        var t = Cfg.of(Plasmoid.id).conditionIconTheme || "kde";
        return (t === "wi-font") ? "symbolic" : t;
    }
    readonly property url iconsBaseDir: Qt.resolvedUrl("../../icons/")

    /** Resolve a condition icon, handling the "custom" theme with per-condition overrides.
     *  Delegates to ConfigUtils.resolveCustomConditionIcon() - single source of truth. */
    function resolveConditionIcon(code, isNight, iconSize) {
        return ConfigUtils.resolveCustomConditionIcon(code, isNight, iconSize, fullView.iconsBaseDir, fullView.conditionIconTheme, Cfg.of(Plasmoid.id).widgetConditionCustomIcons || "", W.weatherCodeToIcon, IconResolver.resolveCondition);
    }

    // Always transparent - Plasma draws the background via backgroundHints
    // (DefaultBackground | ConfigurableBackground set in main.qml).
    // On the desktop the standard Plasma frame is used; in the panel the
    // popup dialog shell provides its own background.  The user can toggle
    // the background on/off with the button that appears in desktop edit mode.
    color: "transparent"

    // Header summary cached once per weatherData change - avoids N separate Label
    // bindings each subscribing to individual weatherRoot accessor properties.
    readonly property string _fvTemp: weatherRoot ? weatherRoot.tempValue(weatherRoot.temperatureC) : "--"
    readonly property string _fvCondition: weatherRoot ? weatherRoot.weatherCodeToText(weatherRoot.weatherCode, weatherRoot.isNightTime()) : ""
    readonly property string _fvFeelsLike: weatherRoot ? i18n("Feels like: %1", weatherRoot.tempValue(weatherRoot.apparentC)) : ""
    readonly property string _fvHigh: (weatherRoot && weatherRoot.dailyData && weatherRoot.dailyData.length > 0) ? weatherRoot.tempValue(weatherRoot.dailyData[0].maxC) : "--"
    readonly property string _fvLow: (weatherRoot && weatherRoot.dailyData && weatherRoot.dailyData.length > 0) ? weatherRoot.tempValue(weatherRoot.dailyData[0].minC) : "--"
    readonly property var _fvCondIcon: weatherRoot ? fullView.resolveConditionIcon(weatherRoot.weatherCode, weatherRoot.isNightTime(), 128) : null

    // Per-tab visibility flags (all visible by default).
    // widgetVisibleTabs is a semicolon-separated list ("details;forecast;radar;history").
    // Legacy values are still understood: "both" = all tabs, "none" = no tabs,
    // and a single tab id ("details", "forecast", ...) = just that tab.
    readonly property string visibleTabs: Cfg.of(Plasmoid.id).widgetVisibleTabs || "both"
    readonly property var _visibleTabList: {
        var v = visibleTabs;
        if (v === "both")
            return ["details", "forecast", "radar", "history"];
        if (v === "none")
            return [];
        return v.split(";").map(function (t) {
            return t.trim();
        });
    }
    readonly property bool showDetailsTab: _visibleTabList.indexOf("details") >= 0
    readonly property bool showForecastTab: _visibleTabList.indexOf("forecast") >= 0
    readonly property bool showRadarTab: (Cfg.of(Plasmoid.id).radarEnabled !== false) && _visibleTabList.indexOf("radar") >= 0
    readonly property bool showHistoryTab: _visibleTabList.indexOf("history") >= 0
    readonly property bool showAnyTab: showDetailsTab || showForecastTab || showRadarTab || showHistoryTab

    // ── Tab bar order and position (Widget > General > Tabs & Header Behavior) ──
    // widgetTabOrder is a semicolon-separated list of ALL tab ids in the order the
    // tab bar shows them ("details;forecast;radar;history"). It only reorders the
    // BUTTONS: the StackLayout below keeps its fixed children order (index ==
    // logicalIdx), so activeTab still means 0 = Details ... 3 = History.
    // Unknown ids are dropped and missing ones appended in the default order, so
    // an empty or partial value still gives a complete list.
    readonly property var _tabLogicalIdx: ({
            "details": 0,
            "forecast": 1,
            "radar": 2,
            "history": 3
        })
    readonly property var _tabOrder: {
        var all = ["details", "forecast", "radar", "history"];
        var raw = String(Cfg.of(Plasmoid.id).widgetTabOrder || "").split(";");
        var out = [];
        for (var i = 0; i < raw.length; ++i) {
            var k = raw[i].trim();
            if (all.indexOf(k) >= 0 && out.indexOf(k) < 0)
                out.push(k);
        }
        for (var j = 0; j < all.length; ++j)
            if (out.indexOf(all[j]) < 0)
                out.push(all[j]);
        return out;
    }
    // While a place of the map is looked at only its Details and Forecast are
    // offered: the map and History belong to the own place, and going to the
    // map (the bar above) goes back there.
    readonly property bool _visiting: !!weatherRoot && !!weatherRoot.mapReturn

    // The visible tabs, in that order: [{label, logicalIdx}]
    readonly property var _tabBarModel: {
        var shown = [showDetailsTab, showForecastTab, showRadarTab && !_visiting, showHistoryTab && !_visiting];
        // LibreWXR's map plays the weather's layers: the Weather Map.
        var mapLabel = (Cfg.of(Plasmoid.id).radarProvider || "rainviewer") === "librewxr" ? i18n("Weather Maps") : i18n("Radar");
        var labels = [i18n("Details"), i18n("Forecast"), mapLabel, i18n("History")];
        var tabs = [];
        for (var i = 0; i < _tabOrder.length; ++i) {
            var idx = _tabLogicalIdx[_tabOrder[i]];
            if (shown[idx])
                tabs.push({
                    label: labels[idx],
                    logicalIdx: idx
                });
        }
        return tabs;
    }
    // The bar is only worth showing when there is something to switch between.
    readonly property bool _showTabBar: !isSimpleMode && _tabBarModel.length > 1
    // "top" (default) or "bottom"; anything else reads as "top".
    readonly property bool _tabsAtBottom: (Cfg.of(Plasmoid.id).widgetTabsPosition || "top") === "bottom"

    // Resolve the default tab, falling back if the preferred tab is hidden.
    // Returns 0 = Details, 1 = Forecast, 2 = Radar, 3 = History
    function _resolvedDefaultTab() {
        var shown = [fullView.showDetailsTab, fullView.showForecastTab, fullView.showRadarTab && !fullView._visiting, fullView.showHistoryTab && !fullView._visiting];
        var want = 0;
        var pref = Cfg.of(Plasmoid.id).widgetDefaultTab || "details";
        if (pref === "forecast")
            want = 1;
        else if (pref === "radar")
            want = 2;
        else if (pref === "history")
            want = 3;
        if (shown[want])
            return want;
        // The preferred tab is hidden: first visible tab in the tab bar's order.
        if (fullView._tabBarModel.length > 0)
            return fullView._tabBarModel[0].logicalIdx;
        return 0;
    }

    // ── Header element visibility (Widget > General > Header) ─────────────
    // Each element can be switched off in the settings; the existing
    // placement rules (tray / desktop / saved locations) still apply on top.
    readonly property bool _hasMultipleLocations: {
        try {
            var locs = JSON.parse(Cfg.of(Plasmoid.id).savedLocations || "[]");
            return Array.isArray(locs) && locs.length > 1;
        } catch (e) {
            return false;
        }
    }
    readonly property bool _hdrShowLocation: Cfg.of(Plasmoid.id).headerShowLocation !== false
    readonly property bool _hdrShowDateTime: Cfg.of(Plasmoid.id).headerShowDateTime === true
    readonly property bool _hdrShowSwitcher: Cfg.of(Plasmoid.id).headerShowSwitchLocation !== false && _hasMultipleLocations
    readonly property bool _hdrShowPin: Cfg.of(Plasmoid.id).headerShowPinButton !== false && !inSystemTray && Plasmoid.formFactor !== 0
    readonly property bool _hdrShowDetect: Cfg.of(Plasmoid.id).headerShowDetectButton !== false && !inSystemTray
    readonly property bool _hdrShowRefresh: Cfg.of(Plasmoid.id).headerShowRefreshButton !== false && !inSystemTray
    readonly property bool _hdrShowLayout: Cfg.of(Plasmoid.id).headerShowLayoutButton !== false && !inSystemTray
    // ── Popup size per layout mode ───────────────────────────────────
    // Plasma keeps one popup size for the applet. The two layouts need
    // different room, so each one keeps its own size: saved while the user
    // resizes, put back when the mode changes and when the popup opens.
    // Only for the panel popup: on the desktop or in the system tray the
    // window is not ours to resize.
    readonly property bool _ownsPopupWindow: !inSystemTray && (Plasmoid.formFactor === 2 || Plasmoid.formFactor === 3)  // Horizontal, Vertical panel
    readonly property var _popupWindow: _ownsPopupWindow ? fullView.Window.window : null

    function _popupSizeKey(simple) {
        return simple ? "widgetPopupSizeSimple" : "widgetPopupSizeAdvanced";
    }
    function _savePopupSize(simple) {
        var w = fullView._popupWindow;
        if (!w || !w.visible || w.width <= 0 || w.height <= 0)
            return;
        Cfg.of(Plasmoid.id)[_popupSizeKey(simple)] = Math.round(w.width) + "x" + Math.round(w.height);
    }
    function _applyPopupSize() {
        var w = fullView._popupWindow;
        if (!w)
            return;
        var m = /^(\d+)x(\d+)$/.exec(String(Cfg.of(Plasmoid.id)[_popupSizeKey(isSimpleMode)] || ""));
        if (!m)
            return;
        var pw = parseInt(m[1], 10), ph = parseInt(m[2], 10);
        if (pw !== w.width)
            w.width = pw;
        if (ph !== w.height)
            w.height = ph;
    }
    // Header button and the Plasma action both come through here, so the
    // size of the mode being left is saved before the layout changes it.
    function switchLayoutMode() {
        _popupSizeSaveTimer.stop();
        _savePopupSize(isSimpleMode);
        Cfg.of(Plasmoid.id).widgetLayoutMode = isSimpleMode ? "advanced" : "simple";
    }
    onIsSimpleModeChanged: {
        if (_detailsView)
            _detailsView.editMode = false;
        _popupSizeSaveTimer.stop();
        Qt.callLater(_applyPopupSize);
    }

    Timer {
        id: _popupSizeSaveTimer
        interval: 600
        onTriggered: fullView._savePopupSize(fullView.isSimpleMode)
    }
    Connections {
        target: fullView._popupWindow
        ignoreUnknownSignals: true
        function onWidthChanged() {
            _popupSizeSaveTimer.restart();
        }
        function onHeightChanged() {
            _popupSizeSaveTimer.restart();
        }
    }
    Connections {
        target: fullView.weatherRoot
        ignoreUnknownSignals: true
        function onExpandedChanged() {
            if (fullView.weatherRoot.expanded)
                Qt.callLater(fullView._applyPopupSize);
        }
    }

    // The hero while data is on its way: a spinner over the condition icon. After
    // another place was chosen the values shown are still the old one's (dimmed).
    readonly property bool _heroStale: !!weatherRoot && weatherRoot.switchingLocation === true
    readonly property bool _heroBusy: _heroStale || (!!weatherRoot && weatherRoot.loading === true)
    readonly property bool _hdrShowUpdating: !inSystemTray && !!weatherRoot && weatherRoot.loading === true
    // Expand / collapse all cards: only on the Details tab of the Advanced layout,
    // and only while the (lazily-built) Details view has expandable cards.
    readonly property var _detailsView: detailsLoader.item
    readonly property bool _hdrShowToggleAll: Cfg.of(Plasmoid.id).headerShowExpandAllButton !== false && !isSimpleMode && showDetailsTab && activeTab === 0 && !!_detailsView && _detailsView.canToggleAll === true
    readonly property bool _detailsAllExpanded: !!_detailsView && _detailsView.allExpanded === true
    // Edit the Details cards: same place; stays while editing, so there is a way back
    readonly property bool _detailsEditing: !!_detailsView && _detailsView.editMode === true
    readonly property bool _hdrShowEditDetails: !isSimpleMode && showDetailsTab && activeTab === 0 && !!_detailsView && (_detailsEditing || (Cfg.of(Plasmoid.id).headerShowEditDetailsButton !== false && _detailsView.hasData === true))
    // Simple mode: the forecast layout button (a menu with List / Cards / Strip / Graphs), while the forecast is shown
    readonly property bool _hdrShowForecastLayouts: isSimpleMode && Cfg.of(Plasmoid.id).simpleShowForecast !== false
    // Details or Forecast was opened from the map's popup: a way back to the
    // map, until it is shown again.
    property bool _cameFromMap: false
    readonly property bool _hdrShowBackToMap: (_cameFromMap || _visiting) && !isSimpleMode && showRadarTab && activeTab !== 2
    readonly property bool _headerHasContent: _hdrShowForecastLayouts || _hdrShowLocation || _hdrShowDateTime || _hdrShowSwitcher || _hdrShowToggleAll || _hdrShowEditDetails || _hdrShowPin || _hdrShowDetect || _hdrShowRefresh || _hdrShowLayout || _hdrShowUpdating

    // Whether not-currently-shown tabs stay instantiated. True while the
    // popup is open and always on the desktop (Planar), which has no popup.
    readonly property bool _keepHiddenTabsOpen: (weatherRoot && weatherRoot.expanded === true) || Plasmoid.formFactor === 0

    // "Keep the popup ready" (opt-in): Details, Forecast and History are built in the background
    // once main.qml says startup is over, and stay built when the popup is closed - the popup then
    // opens at once, at the cost of the memory those tabs use.
    readonly property bool _keepPopupLoaded: !!weatherRoot && weatherRoot.popupKeepLoaded === true && _hasLocation && !isSimpleMode
    readonly property bool _preloadPopup: _keepPopupLoaded && weatherRoot.radarBackgroundReady === true
    readonly property bool _keepHiddenTabs: _keepHiddenTabsOpen || _keepPopupLoaded

    // "Keep the radar loaded": the Radar tab is built in the background once
    // main.qml says startup is over, and is never unloaded afterwards,
    // popup closed or not.
    readonly property bool _keepRadarLoaded: !!weatherRoot && weatherRoot.radarKeepLoaded === true && _hasLocation && showRadarTab && !isSimpleMode
    readonly property bool _preloadRadar: _keepRadarLoaded && weatherRoot.radarBackgroundReady === true

    // Reset to the configured default tab every time the popup opens
    property int activeTab: _resolvedDefaultTab()

    // ── Tab transitions ───────────────────────────────────────────────────
    // (DetailsView). The Weather Maps only slide: a map is not faded. Off with the Forecast animations switch
    // (forecastAnimations) or when the desktop has animations off.
    readonly property bool _tabAnimations: Cfg.of(Plasmoid.id).forecastAnimations !== false && Kirigami.Units.longDuration > 0
    readonly property int _tabMs: Math.round(Kirigami.Units.veryLongDuration * 0.85)
    property int _prevTab: activeTab

    // place of a tab (0 = Details ...) in the tab bar
    function _tabPos(logicalIdx) {
        for (var i = 0; i < _tabBarModel.length; ++i)
            if (_tabBarModel[i].logicalIdx === logicalIdx)
                return i;
        return logicalIdx;
    }
    function _playStage(stage, dir) {
        stage.shift = dir * Kirigami.Units.gridUnit * 1.5;
        stage.start(true, fullView._tabAnimations);
    }
    // dir: 1 = the tab lies to the right of the one left, -1 = to the left
    function _playTab(logicalIdx, dir) {
        if (logicalIdx === 0) {
            if (detailsLoader.item && detailsLoader.item.replayEntrance)
                detailsLoader.item.replayEntrance();
            return;
        }
        if (logicalIdx === 3) {
            // (its tiles, graph and days come in one by one, as the Details cards do)
            if (historyLoader.item && historyLoader.item.replayEntrance)
                historyLoader.item.replayEntrance(0);
            return;
        }
        if (logicalIdx === 1) {
            // (the days come in one by one, as the Details cards do)
            var sv = forecastLoader.item;
            if (sv && sv.forecastViewItem)
                sv.forecastViewItem.replayEntrance();
            return;
        }
        _playStage(radarStage, dir);
    }
    onActiveTabChanged: {
        var dir = _tabPos(activeTab) >= _tabPos(_prevTab) ? 1 : -1;
        _prevTab = activeTab;
        if (activeTab === 2) {
            _cameFromMap = false;
            if (_visiting)
                weatherRoot.returnFromMapLocation();
        }
        Qt.callLater(function () {
            fullView._playTab(fullView.activeTab, dir);
        });
    }

    // Reset to default tab each time the popup is opened.
    // Plasmoid.expanded is not a signal in Plasma 6; watch it via onExpandedChanged
    // on the root PlasmoidItem (weatherRoot) which IS a PlasmoidItem property.
    Connections {
        target: weatherRoot
        function onExpandedChanged() {
            if (weatherRoot.expanded) {
                fullView._cameFromMap = false;
                var _before = fullView.activeTab;
                fullView.activeTab = fullView._resolvedDefaultTab();
                // (a change of tab plays its own entrance; opening on the same one plays it here.
                // The map is left alone: it keeps what it shows)
                if (_before === fullView.activeTab && fullView.activeTab !== 2)
                    Qt.callLater(function () {
                        fullView._playTab(fullView.activeTab, 1);
                    });
                Qt.callLater(function () {
                    // Re-activate when reopening directly onto an already-built
                    // Forecast tab (ForecastView.onVisibleChanged covers the
                    // first build, but not a reopen where it stays visible).
                    var fv = tabContent.forecastViewItem;
                    if (fullView.activeTab === 1 && fv && !fv._autoOpenDone)
                        fv.activateForecast();
                    // Reopening straight onto a radar kept loaded: refresh
                    // it only if it has gone stale.
                    if (fullView.activeTab === 2 && radarLoader.item)
                        radarLoader.item.reloadIfStale();
                    // Same for History: pick up a new day / location.
                    if (fullView.activeTab === 3 && historyLoader.item)
                        historyLoader.item.reloadIfStale();
                });
            }
        }
    }

    // The map's popup asks for a tab ("More details", "Forecast").
    Connections {
        target: weatherRoot
        ignoreUnknownSignals: true
        function onOpenTabRequested(tab) {
            if ((tab === 0 && fullView.showDetailsTab) || (tab === 1 && fullView.showForecastTab)) {
                fullView.activeTab = tab;
                fullView._cameFromMap = true;
            }
        }
    }

    // ── Restore default (starred) location on startup ─────────────────────
    // Runs once after the widget initialises. If the currently active location
    // differs from the starred entry in savedLocations, it switches back.
    property bool _startupRestoreDone: false

    function _restoreDefaultLocation() {
        if (_startupRestoreDone)
            return;
        _startupRestoreDone = true;

        var locs;
        try {
            locs = JSON.parse(Cfg.of(Plasmoid.id).savedLocations || "[]");
            if (!Array.isArray(locs))
                locs = [];
        } catch (e) {
            return;
        }

        var starred = null;
        for (var i = 0; i < locs.length; i++) {
            if (locs[i].starred) {
                starred = locs[i];
                break;
            }
        }
        if (!starred)
            return;

        var curLat = Cfg.of(Plasmoid.id).latitude || 0;
        var curLon = Cfg.of(Plasmoid.id).longitude || 0;
        if (Math.abs(starred.lat - curLat) < 0.01 && Math.abs(starred.lon - curLon) < 0.01)
            return; // already on the default location

        if (weatherRoot)
            weatherRoot.applyLocation(starred);
    }

    // Small delay lets weatherRoot and Cfg.of(Plasmoid.id) fully initialise
    // before the restore runs.
    Timer {
        id: _startupRestoreTimer
        interval: 300
        repeat: false
        onTriggered: fullView._restoreDefaultLocation()
    }

    Component.onCompleted: {
        Dbg.mark("Popup", "popup content (FullView) created", "the Details/Forecast/History pages are being built; this is GUI-thread work");
        _startupRestoreTimer.start();
    }

    // ── Catch-all background ────────────────────────────────────────────
    // Swallows clicks (including right-clicks) on any gap not covered by an
    // interactive child, so they don't bubble up to Plasma's applet-level
    // context menu (Configure/Add Widgets/...), which shouldn't appear
    // inside the widget's full representation.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: {}
    }

    // ── No-location placeholder ───────────────────────────────────────────
    Item {
        anchors.fill: parent
        visible: !weatherRoot || !weatherRoot.hasSelectedTown
        z: 1

        MouseArea {
            anchors.fill: parent
            onClicked: if (weatherRoot)
                weatherRoot.openLocationSettings()
            cursorShape: Qt.PointingHandCursor
        }

        ColumnLayout {
            anchors.centerIn: parent
            spacing: 14

            Kirigami.Icon {
                Layout.alignment: Qt.AlignHCenter
                source: "mark-location"
                width: 64
                height: 64
                opacity: 0.4
            }
            PlasmaComponents3.Label {
                Layout.alignment: Qt.AlignHCenter
                text: i18n("No location set")
                // #2: textColor instead of hardcoded white
                color: Qt.tint(Kirigami.Theme.textColor, Qt.rgba(0, 0, 0, 0))
                font: weatherRoot ? weatherRoot.wf(14, true) : Qt.font({
                    bold: true
                })
            }
            PlasmaComponents3.Button {
                Layout.alignment: Qt.AlignHCenter
                text: i18n("Set Location…")
                icon.name: "mark-location"
                onClicked: if (weatherRoot)
                    weatherRoot.openLocationSettings()
            }
        }
    }

    // ── Main content ──────────────────────────────────────────────────────
    ColumnLayout {
        id: mainContent
        anchors {
            fill: parent
            topMargin: fullView.inSystemTray ? 4 : 14
            leftMargin: 16
            rightMargin: 16
            bottomMargin: 8
        }
        spacing: 0
        visible: weatherRoot && weatherRoot.hasSelectedTown

        // ── A place picked on the map: the ways back ─────────────────────
        Rectangle {
            id: mapBackBar
            readonly property var back: weatherRoot ? weatherRoot.mapReturn : null
            // (no map tab in the Simple layout: the button names the place then)
            readonly property bool toMap: fullView._hdrShowBackToMap
            visible: !!back || toMap
            Layout.fillWidth: true
            Layout.preferredHeight: backRow.implicitHeight + Kirigami.Units.smallSpacing * 2
            Layout.bottomMargin: Kirigami.Units.smallSpacing * 2
            radius: Kirigami.Units.smallSpacing * 2
            color: Qt.alpha(Kirigami.Theme.highlightColor, 0.16)
            border.width: 1
            border.color: Qt.alpha(Kirigami.Theme.highlightColor, 0.45)

            RowLayout {
                id: backRow
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: Kirigami.Units.largeSpacing
                    rightMargin: Kirigami.Units.smallSpacing
                }
                Kirigami.Icon {
                    visible: !!mapBackBar.back
                    source: "mark-location"
                    Layout.preferredWidth: Kirigami.Units.iconSizes.small
                    Layout.preferredHeight: Kirigami.Units.iconSizes.small
                }
                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: mapBackBar.back ? i18n("Showing a place picked on the map") : ""
                }
                // To the map, and with it back to the own place
                PlasmaComponents3.Button {
                    enabled: !fullView._detailsEditing
                    icon.name: "go-previous"
                    text: mapBackBar.toMap ? i18n("Weather Maps") : mapBackBar.back && mapBackBar.back.name ? i18n("Back to %1", mapBackBar.back.name) : i18n("Back")
                    onClicked: {
                        if (mapBackBar.toMap)
                            fullView.activeTab = 2;
                        else
                            weatherRoot.returnFromMapLocation();
                    }
                }
            }
        }

        // ── Header: location pin + name + switcher + detect + refresh ────────────
        // Every element can be switched off in Widget > General > Header.
        RowLayout {
            Layout.fillWidth: true
            visible: fullView._headerHasContent
            // while the Details cards are edited: Done or Cancel first
            enabled: !fullView._detailsEditing
            spacing: 4

            Kirigami.Icon {
                source: "mark-location"
                width: 13
                height: 13
                Layout.alignment: Qt.AlignVCenter
                visible: fullView._hdrShowLocation
            }

            PlasmaComponents3.Label {
                id: headerLocationLabel
                visible: fullView._hdrShowLocation
                Layout.fillWidth: !headerDateTimeLabel.visible
                text: weatherRoot ? (weatherRoot._activeLocName, weatherRoot._locName()) : (Cfg.of(Plasmoid.id).locationName || "")
                // #2
                color: Kirigami.Theme.textColor
                font: weatherRoot ? weatherRoot.wf(11, false) : Qt.font({})
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
            }

            // ── Header date / time ────────────────────────────────────────
            PlasmaComponents3.Label {
                id: headerDateTimeLabel
                Layout.fillWidth: true
                visible: fullView._hdrShowDateTime
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                color: Kirigami.Theme.textColor
                opacity: 1
                font: weatherRoot ? weatherRoot.wf(10, false) : Qt.font({})

                // Format comes from Settings → Misc → Date and Time (weatherRoot.formatDateTimeNow).

                Timer {
                    id: _dtTimer
                    interval: 1000
                    repeat: true
                    running: headerDateTimeLabel.visible
                    triggeredOnStart: true
                    onTriggered: headerDateTimeLabel.text = fullView.weatherRoot ? fullView.weatherRoot.formatDateTimeNow(false) : ""
                }
            }

            // Spacer: keeps the buttons right-aligned when neither the location
            // name nor the date/time label is there to take up the free width.
            Item {
                Layout.fillWidth: true
                visible: !headerLocationLabel.visible && !headerDateTimeLabel.visible
            }

            // ── Expand / collapse all Details cards ───────────────────────
            // Leftmost of the buttons, so it appearing / disappearing on tab
            // change does not move the ones that are always there.
            PlasmaComponents3.ToolButton {
                id: toggleAllCardsBtn
                icon.name: fullView._detailsAllExpanded ? "arrow-up-double" : "arrow-down-double"
                flat: true
                display: PlasmaComponents3.AbstractButton.IconOnly
                width: 22
                height: 22
                visible: fullView._hdrShowToggleAll
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: fullView._detailsAllExpanded ? i18n("Collapse all cards") : i18n("Expand all cards")
                onClicked: if (fullView._detailsView)
                    fullView._detailsView.toggleAllExpanded()
            }

            // ── Edit the Details cards (move, remove, add) ────────────────
            PlasmaComponents3.ToolButton {
                icon.name: "edit-entry"
                flat: true
                display: PlasmaComponents3.AbstractButton.IconOnly
                width: 22
                height: 22
                checkable: true
                checked: fullView._detailsEditing
                visible: fullView._hdrShowEditDetails
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: i18n("Edit the Details cards")
                onClicked: if (fullView._detailsView)
                    fullView._detailsView.editMode = true
            }

            // ── Location switcher dropdown ────────────────────────────────
            PlasmaComponents3.ToolButton {
                id: locationSwitcherBtn
                icon.name: "go-down"
                flat: true
                display: PlasmaComponents3.AbstractButton.IconOnly
                width: 20
                height: 20
                visible: fullView._hdrShowSwitcher
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: i18n("Switch location")
                onClicked: locationMenu.open()

                PlasmaComponents3.Menu {
                    id: locationMenu
                    y: locationSwitcherBtn.height

                    // Saved locations only - header, separators, and "Save current location"
                    // were removed for a cleaner switcher (manage entries via the config page).
                    Repeater {
                        model: {
                            try {
                                var locs = JSON.parse(Cfg.of(Plasmoid.id).savedLocations || "[]");
                                return Array.isArray(locs) ? locs : [];
                            } catch (e) {
                                return [];
                            }
                        }
                        delegate: PlasmaComponents3.MenuItem {
                            required property var modelData
                            required property int index
                            readonly property bool isActive: {
                                var dLat = Math.abs((modelData.lat || 0) - (Cfg.of(Plasmoid.id).latitude || 0));
                                var dLon = Math.abs((modelData.lon || 0) - (Cfg.of(Plasmoid.id).longitude || 0));
                                return dLat < 0.01 && dLon < 0.01;
                            }
                            text: modelData.name || i18n("Unknown")
                            icon.name: modelData.starred ? "starred-symbolic" : (isActive ? "dialog-ok-apply" : "go-next")
                            font.bold: isActive
                            onTriggered: {
                                if (weatherRoot)
                                    weatherRoot.applyLocation(modelData);
                            }
                        }
                    }
                }
            }

            PlasmaComponents3.ToolButton {
                id: pinButton
                checkable: true
                checked: Cfg.of(Plasmoid.id).keepOpen || false
                icon.name: "window-pin"
                flat: true
                display: PlasmaComponents3.AbstractButton.IconOnly
                width: 26
                height: 26
                visible: fullView._hdrShowPin  // never on desktop (Planar) or in tray (Plasma's own pin is in native header)
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: checked ? i18n("Unpin widget") : i18n("Keep widget open")
                onToggled: {
                    Cfg.of(Plasmoid.id).keepOpen = checked;
                }
            }

            PlasmaComponents3.ToolButton {
                icon.name: "find-location"
                flat: true
                display: PlasmaComponents3.AbstractButton.IconOnly
                width: 22
                height: 22
                visible: fullView._hdrShowDetect
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: i18n("Detect / change location…")
                onClicked: if (weatherRoot)
                    weatherRoot.openLocationSettings()
            }

            // Simple mode: the layout of the forecast (daily and hourly).
            // The choice is a setting, so it is kept after a restart.
            SimpleLayoutMenu {
                visible: fullView._hdrShowForecastLayouts
            }

            // Toggles the popup between the simple and the advanced layout
            // (same setting as Widget > General > Layout mode).
            PlasmaComponents3.ToolButton {
                flat: true
                display: PlasmaComponents3.AbstractButton.IconOnly
                // Drawn for the widget: it shows the view a click switches to (framed curve = advanced, three columns = simple).
                // Drawn as a mask so it takes the theme text colour (icon.color does not
                // tint a file icon here, it stayed dark on dark themes).
                // The icon sits centred at its own size: a bare contentItem is
                // stretched to the whole button.
                contentItem: Item {
                    implicitWidth: Kirigami.Units.iconSizes.small
                    implicitHeight: Kirigami.Units.iconSizes.small
                    Kirigami.Icon {
                        anchors.centerIn: parent
                        width: Kirigami.Units.iconSizes.small
                        height: Kirigami.Units.iconSizes.small
                        source: Qt.resolvedUrl(fullView.isSimpleMode ? "../../icons/header/layout-advanced.svg" : "../../icons/header/layout-simple.svg")
                        isMask: true
                        color: Kirigami.Theme.textColor
                    }
                }
                width: 26
                height: 26
                visible: fullView._hdrShowLayout
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: fullView.isSimpleMode ? i18n("Switch to advanced view") : i18n("Switch to simple view")
                onClicked: fullView.switchLayoutMode()
            }

            PlasmaComponents3.Label {
                visible: fullView._hdrShowUpdating
                text: i18n("Updating…")
                // #2
                color: Kirigami.Theme.textColor
                font: weatherRoot ? weatherRoot.wf(10, false) : Qt.font({})
            }

            PlasmaComponents3.ToolButton {
                icon.name: "view-refresh"
                enabled: weatherRoot && !weatherRoot.loading
                opacity: enabled ? 0.6 : 0.25
                flat: true
                display: PlasmaComponents3.AbstractButton.IconOnly
                width: 26
                height: 26
                visible: fullView._hdrShowRefresh
                PlasmaComponents3.ToolTip.visible: hovered
                PlasmaComponents3.ToolTip.text: i18n("Refresh")
                onClicked: {
                    if (weatherRoot)
                        weatherRoot.refreshWeather(true);
                    // On the Radar tab, also flush and reload the radar tiles so the
                    // Refresh button is consistent across all tabs.
                    if (fullView.activeTab === 2 && radarLoader.item)
                        radarLoader.item.reload();
                    // ...and the History tab refetches its archive data.
                    if (fullView.activeTab === 3 && historyLoader.item)
                        historyLoader.item.reload();
                }
            }
        }

        Item {
            Layout.preferredHeight: 8
            visible: !fullView.isSimpleMode && fullView._headerHasContent
        }

        // ── Simple mode ───────────────────────────────────────────────
        SimpleView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: fullView.isSimpleMode && weatherRoot && !isNaN(weatherRoot.temperatureC)
            weatherRoot: fullView.weatherRoot
            resolveConditionIconFn: fullView.resolveConditionIcon
        }

        // ── Advanced mode hero: three-column layout ───────────────────
        //   LEFT  - current temperature stack
        //   CENTRE- condition icon 120 px centred  (#6)
        //   RIGHT - today's High / Low             (#7)
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 120
            visible: !fullView.isSimpleMode

            // LEFT - temp + condition + feels-like
            ColumnLayout {
                anchors {
                    left: parent.left
                    verticalCenter: parent.verticalCenter
                }
                spacing: 1
                width: 130
                opacity: fullView._heroStale ? 0.3 : 1
                Behavior on opacity {
                    NumberAnimation {
                        duration: 200
                    }
                }

                PlasmaComponents3.Label {
                    text: fullView._fvTemp
                    // #2
                    color: Kirigami.Theme.textColor
                    font {
                        pixelSize: Math.round(Kirigami.Units.gridUnit * 3.6)
                        bold: true
                    }
                    minimumPixelSize: 26
                    fontSizeMode: Text.HorizontalFit
                    Layout.maximumWidth: 130
                }
                PlasmaComponents3.Label {
                    text: fullView._fvCondition
                    color: Kirigami.Theme.textColor
                    font: weatherRoot ? weatherRoot.wf(15, true) : Qt.font({})
                    wrapMode: Text.WordWrap
                    Layout.maximumWidth: 130
                }
                PlasmaComponents3.Label {
                    text: fullView._fvFeelsLike
                    color: Kirigami.Theme.textColor
                    font: weatherRoot ? weatherRoot.wf(10, false) : Qt.font({})
                }
            }

            // CENTRE - condition icon enlarged to 120 px (#6)
            WeatherIcon {
                anchors.centerIn: parent
                iconInfo: fullView._fvCondIcon
                iconSize: 120
                opacity: fullView._heroBusy ? 0.2 : 1
                Behavior on opacity {
                    NumberAnimation {
                        duration: 200
                    }
                }
            }
            PlasmaComponents3.BusyIndicator {
                anchors.centerIn: parent
                width: Kirigami.Units.iconSizes.huge
                height: width
                running: fullView._heroBusy
                visible: running
            }

            // RIGHT - today's High / Low (#7)
            ColumnLayout {
                anchors {
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                }
                spacing: 8
                opacity: fullView._heroStale ? 0.3 : 1
                Behavior on opacity {
                    NumberAnimation {
                        duration: 200
                    }
                }

                // High
                ColumnLayout {
                    spacing: 1
                    Layout.alignment: Qt.AlignHCenter
                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: i18nc("@label daily maximum temperature", "High")
                        color: Kirigami.Theme.textColor
                        font: weatherRoot ? weatherRoot.wf(9, false) : Qt.font({})
                    }
                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: fullView._fvHigh
                        color: "#ff6e40"
                        font: weatherRoot ? weatherRoot.wf(15, true) : Qt.font({
                            bold: true
                        })
                    }
                }

                // Low
                ColumnLayout {
                    spacing: 1
                    Layout.alignment: Qt.AlignHCenter
                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: i18nc("@label daily minimum temperature", "Low")
                        color: Kirigami.Theme.textColor
                        font: weatherRoot ? weatherRoot.wf(9, false) : Qt.font({})
                    }
                    PlasmaComponents3.Label {
                        Layout.alignment: Qt.AlignHCenter
                        text: fullView._fvLow
                        color: "#42a5f5"
                        font: weatherRoot ? weatherRoot.wf(15, true) : Qt.font({
                            bold: true
                        })
                    }
                }
            }
        }

        Item {
            Layout.preferredHeight: fullView.showAnyTab ? 12 : 0
            visible: !fullView.isSimpleMode
        }

        // ── Tab bar, top slot ─────────────────────────────────────────
        // The bar itself is defined once (tabBarComponent below) and shown in
        // this slot or in the bottom slot, depending on Widget > General >
        // Tabs & Header Behavior > Tabs position. Only one slot is ever active.
        Loader {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            active: fullView._showTabBar && !fullView._tabsAtBottom
            visible: active
            sourceComponent: tabBarComponent
        }

        // The tab bar: shown when more than one tab is enabled, in the order
        // of fullView._tabBarModel.
        Component {
            id: tabBarComponent
            Rectangle {
                anchors.fill: parent
                radius: 17
                enabled: !fullView._detailsEditing
                opacity: enabled ? 1 : 0.45
                // #2: tab bar background adapts to theme
                color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.07)

                // One highlight that slides to the tab chosen the tabs
                // only paint their hover.
                Rectangle {
                    id: tabHighlight
                    readonly property int pos: fullView._tabPos(fullView.activeTab)
                    readonly property Item sel: tabRep.count > pos && pos >= 0 ? tabRep.itemAt(pos) : null
                    // (not slid while the bar is being resized: the tabs would be followed late)
                    property bool settled: false
                    visible: sel !== null
                    x: sel ? tabRow.x + sel.x : 0
                    y: sel ? tabRow.y + sel.y : 0
                    width: sel ? sel.width : 0
                    height: sel ? sel.height : 0
                    radius: 14
                    color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.17)
                    Behavior on x {
                        enabled: tabHighlight.settled && fullView._tabAnimations
                        NumberAnimation {
                            duration: 250
                            easing.type: Easing.InOutQuad
                        }
                    }
                    Behavior on width {
                        enabled: tabHighlight.settled && fullView._tabAnimations
                        NumberAnimation {
                            duration: 250
                            easing.type: Easing.InOutQuad
                        }
                    }
                    Timer {
                        id: settleTimer
                        interval: 200
                        running: true
                        onTriggered: tabHighlight.settled = true
                    }
                }
                onWidthChanged: {
                    tabHighlight.settled = false;
                    settleTimer.restart();
                }

                RowLayout {
                    id: tabRow
                    anchors {
                        fill: parent
                        margins: 3
                    }
                    spacing: 0

                    Repeater {
                        id: tabRep
                        model: fullView._tabBarModel
                        delegate: Rectangle {
                            required property var modelData
                            required property int index
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 14
                            readonly property bool isActive: fullView.activeTab === modelData.logicalIdx
                            color: !isActive && tabHover.hovered ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.07) : "transparent"
                            Behavior on color {
                                ColorAnimation {
                                    duration: 140
                                }
                            }
                            HoverHandler {
                                id: tabHover
                            }
                            PlasmaComponents3.Label {
                                anchors.centerIn: parent
                                text: parent.modelData.label
                                // #2
                                color: Kirigami.Theme.textColor
                                opacity: parent.isActive ? 1.0 : 0.42
                                font: weatherRoot ? weatherRoot.wf(11, parent.isActive) : Qt.font({
                                    bold: parent.isActive
                                })
                                Behavior on opacity {
                                    NumberAnimation {
                                        duration: 140
                                    }
                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: fullView.activeTab = modelData.logicalIdx
                            }
                        }
                    }
                }
            }
        }

        Item {
            Layout.preferredHeight: fullView.showAnyTab ? 10 : 0
        }

        // ── Tab content ───────────────────────────────────────────────
        // Each tab is wrapped in an async Loader that activates only when its
        // tab is first shown (and stays loaded afterwards - the `|| item`
        // latch keeps it alive once built). This makes the popup open instantly
        // showing only the default tab, and switching to a not-yet-built tab is
        // instant with a spinner while its view streams in on background ticks
        // instead of freezing the UI thread.
        StackLayout {
            id: tabContent
            Layout.fillWidth: true
            visible: !fullView.isSimpleMode && fullView.showAnyTab
            currentIndex: fullView.activeTab
            // (a page that slides in does not spill over the edges)
            clip: radarStage.progress < 1
            // Explicitly follow the current child's implicitHeight
            implicitHeight: (children && children[currentIndex]) ? children[currentIndex].implicitHeight : 0

            // Reach the (lazily-loaded) ForecastView for external activation.
            readonly property var forecastViewItem: forecastLoader.item ? forecastLoader.item.forecastViewItem : null

            onCurrentIndexChanged: {
                // ForecastView.onVisibleChanged already triggers activateForecast()
                // when it is first built/shown, so we intentionally do NOT call it
                // here too - doing so caused the first switch to Forecast to reset
                // state and fetch the hourly data twice.
                if (currentIndex === 2 && radarLoader.item)
                    radarLoader.item.reloadIfStale();
                // A History tab that is still alive may be showing an old day
                // or another location; a fresh one loads itself on creation.
                if (currentIndex === 3 && historyLoader.item)
                    historyLoader.item.reloadIfStale();
            }

            // ── Details tab ───────────────────────────────────────────
            Item {
                id: detailsTab
                implicitHeight: detailsLoader.item ? detailsLoader.item.implicitHeight : 220
                Loader {
                    id: detailsLoader
                    anchors.fill: parent
                    asynchronous: true
                    // Latch only while the popup is open (always on desktop, where
                    // there is no popup): hidden tabs unload on close, so the
                    // expose-time PlasmaTheme sync storm on reopen only covers
                    // one tab's items instead of every tab ever visited.
                    // `active` must not read this Loader's own `item`: the item changes when `active` does, which is a
                    // binding loop (Qt warns "Binding loop detected for property active"). The loaded state is kept in
                    // `_loaded` instead, refreshed a moment later (not inside the binding's own evaluation).
                    property bool _loaded: false
                    onItemChanged: Qt.callLater(function () {
                        detailsLoader._loaded = detailsLoader.item !== null;
                    })
                    active: detailsTab.StackLayout.isCurrentItem || fullView._preloadPopup || (_loaded && fullView._keepHiddenTabs)
                    sourceComponent: DetailsView {
                        weatherRoot: fullView.weatherRoot
                    }
                }
                PlasmaComponents3.BusyIndicator {
                    anchors.centerIn: parent
                    running: detailsLoader.status === Loader.Loading
                    visible: running
                }
            }

            // ── Forecast tab ──────────────────────────────────────────
            Item {
                id: forecastTab
                implicitHeight: forecastLoader.item ? forecastLoader.item.implicitHeight : 220
                Loader {
                    id: forecastLoader
                    anchors.fill: parent
                    asynchronous: true
                    // the days come in when the tab is shown (fullView._playTab) and when the view is built while shown
                    onLoaded: if (forecastTab.StackLayout.isCurrentItem)
                        fullView._playTab(1, 1)
                    // (`_loaded` instead of `item`: see detailsLoader)
                    property bool _loaded: false
                    onItemChanged: Qt.callLater(function () {
                        forecastLoader._loaded = forecastLoader.item !== null;
                    })
                    active: forecastTab.StackLayout.isCurrentItem || fullView._preloadPopup || (_loaded && fullView._keepHiddenTabs)
                    sourceComponent: PlasmaComponents3.ScrollView {
                        id: forecastScrollView
                        clip: true
                        // Expose the inner ForecastView for external activation
                        property alias forecastViewItem: forecastView
                        PlasmaComponents3.ScrollBar.vertical.policy: PlasmaComponents3.ScrollBar.AsNeeded
                        PlasmaComponents3.ScrollBar.horizontal.policy: PlasmaComponents3.ScrollBar.AlwaysOff
                        implicitHeight: forecastView.implicitHeight
                        // No contentWidth binding: availableWidth depends on the
                        // scrollbar, which depends on implicitWidth, which depends
                        // on contentWidth - a binding loop. ForecastView.width is
                        // bound to availableWidth below, which is all we need.

                        ForecastView {
                            id: forecastView
                            weatherRoot: fullView.weatherRoot
                            verticalScrollView: forecastScrollView.contentItem
                            width: forecastScrollView.availableWidth
                        }
                    }
                }
                PlasmaComponents3.BusyIndicator {
                    anchors.centerIn: parent
                    running: forecastLoader.status === Loader.Loading
                    visible: running
                }
            }

            // ── Radar tab ─────────────────────────────────────────────
            Item {
                id: radarTab
                CardEntrance {
                    id: radarStage
                    duration: fullView._tabMs
                    shrink: 1
                }
                implicitHeight: radarLoader.item ? radarLoader.item.implicitHeight : 380
                Loader {
                    id: radarLoader
                    anchors.fill: parent
                    asynchronous: true
                    // the page comes in when its tab is shown (fullView._playTab) and when it is built while shown
                    // (no fade: a map is not faded)
                    transform: Translate {
                        x: radarStage.dx
                    }
                    onLoaded: if (radarTab.StackLayout.isCurrentItem)
                        fullView._playStage(radarStage, 1)
                    // (`_loaded` instead of `item`: see detailsLoader)
                    property bool _loaded: false
                    onItemChanged: Qt.callLater(function () {
                        radarLoader._loaded = radarLoader.item !== null;
                    })
                    active: radarTab.StackLayout.isCurrentItem || fullView._preloadRadar || (_loaded && (fullView._keepHiddenTabsOpen || fullView._keepRadarLoaded))
                    sourceComponent: RadarView {
                        weatherRoot: fullView.weatherRoot
                        keepLoaded: fullView._keepRadarLoaded
                    }
                }
                PlasmaComponents3.BusyIndicator {
                    anchors.centerIn: parent
                    running: radarLoader.status === Loader.Loading
                    visible: running
                }
            }

            // ── History tab ───────────────────────────────────────────
            // Open-Meteo archive data for the active location. Index 3 -
            // keep this the LAST child: StackLayout index == logicalIdx.
            Item {
                id: historyTab
                // The view scrolls internally, so give it the room the popup has
                // (popup height minus the hero/tab-bar chrome above and the footer below).
                implicitHeight: Math.max(300, fullView.height - 260)
                Loader {
                    id: historyLoader
                    anchors.fill: parent
                    asynchronous: true
                    // (`_loaded` instead of `item`: see detailsLoader)
                    property bool _loaded: false
                    onItemChanged: Qt.callLater(function () {
                        historyLoader._loaded = historyLoader.item !== null;
                    })
                    active: !fullView._visiting && (historyTab.StackLayout.isCurrentItem || (fullView._preloadPopup && fullView.showHistoryTab) || (_loaded && fullView._keepHiddenTabs))
                    sourceComponent: HistoryView {
                        weatherRoot: fullView.weatherRoot
                        resolveConditionIconFn: fullView.resolveConditionIcon
                    }
                }
                PlasmaComponents3.BusyIndicator {
                    anchors.centerIn: parent
                    running: historyLoader.status === Loader.Loading
                    visible: running
                }
            }
        }

        // ── Footer: "Updated X ago · Weather provider: <link>" ─────────
        Item {
            Layout.preferredHeight: 6
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            // (an API key problem is shown even with the update line switched off: nothing else explains the missing data)
            visible: weatherRoot && (Cfg.of(Plasmoid.id).showUpdateText !== false || weatherRoot.aemetKeyProblem.length > 0) && !weatherRoot.loading && (weatherRoot.updateText || "").length > 0
            text: {
                var t = weatherRoot ? weatherRoot.updateText : "";
                if (fullView._isRadarTab) {
                    if ((Cfg.of(Plasmoid.id).radarProvider || "rainviewer") === "librewxr")
                        t += " · " + i18n("Radar:") + " <a href='https://librewxr.net/'>LibreWXR</a>";
                    else
                        t += " · " + i18n("Radar:") + " <a href='https://www.rainviewer.com/'>Rain Viewer</a>";
                }
                if (fullView._isHistoryTab)
                    t += " · " + i18n("History:") + " <a href='https://open-meteo.com/'>Open-Meteo.com</a>";
                return t;
            }
            textFormat: Text.RichText
            onLinkActivated: function (link) {
                Qt.openUrlExternally(link);
            }
            // #2
            color: Kirigami.Theme.textColor
            font: weatherRoot ? weatherRoot.wf(9, false) : Qt.font({})
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            HoverHandler {
                cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.ArrowCursor
            }
        }

        // ── Tab bar, bottom slot ──────────────────────────────────────
        // Last item of the popup, below the footer (see the top slot above).
        Item {
            Layout.preferredHeight: 8
            visible: fullView._showTabBar && fullView._tabsAtBottom
        }
        Loader {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            active: fullView._showTabBar && fullView._tabsAtBottom
            visible: active
            sourceComponent: tabBarComponent
        }
    }
}
