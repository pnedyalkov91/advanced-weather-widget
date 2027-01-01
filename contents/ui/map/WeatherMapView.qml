/*
 * Copyright 2026  Petar Nedyalkov
 * Copyright 2026  rcspam
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * WeatherMapView.qml - the Weather Map tab: the LibreWXR map page
 * (map/web/librewxr-map.html, MapLibre) playing the weather from days
 * before to days ahead, with its layers in a column at the right
 * (weathermap/LayerPanel.qml) and the time bar under it
 * (weathermap/TimeBar.qml).
 *
 * The page draws the pictures (window.anim*, glue-controls.js); this file
 * reads window.animState() ten times a second for the bar, and keeps the
 * user's choices in Cfg.of(Plasmoid.id) (weatherMap* and librewxr* keys).
 * Radar and satellite are layers of the animation, shown while the time is
 * in their range; a double click on one of their icons shows that source
 * alone, on its own range (the "solo" views below).
 *
 * The page also reports through document.title: "ready:" (awaitReady),
 * "zoom:", "proj:", "night:" and "bg:" (changes made on the map itself),
 * and through its console: "[keys] escape", "[readout] ctrl:<0|1>", and
 * "[ui] <name>" (opens a menu, for captures: see testUi()).
 */
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents
import QtWebEngine
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as Plasma5Support
import "../js/core/camOps.js" as CamOps
import "../js/core/camPlaces.js" as CamPlaces
import "../js/core/streamAnswer.js" as StreamAnswer
import "../js/core/configUtils.js" as ConfigUtils
import "../js/core/debug.js" as Dbg
import "mapProfile.js" as MapProfile
import "controls"
import "pick"
import "../store"

Item {
    id: radarRoot

    property var weatherRoot

    readonly property double lat: weatherRoot ? (Cfg.of(Plasmoid.id).latitude || 0) : 0
    readonly property double lon: weatherRoot ? (Cfg.of(Plasmoid.id).longitude || 0) : 0
    readonly property int initialZoom: Math.min(13, Cfg.of(Plasmoid.id).radarZoom || 7)
    readonly property int colorScheme: Cfg.of(Plasmoid.id).librewxrColorScheme !== undefined ? Cfg.of(Plasmoid.id).librewxrColorScheme : 10
    readonly property bool arrowsOn: Cfg.of(Plasmoid.id).librewxrArrows === true
    // Frame-rate budget of the wind from the settings: [base fps, ceiling fps].
    readonly property var windRate: {
        var q = Cfg.of(Plasmoid.id).librewxrWindQuality || "balanced";
        if (q === "economy")
            return [8, 10];
        if (q === "smooth")
            return [20, 30];
        return [10, 20];
    }
    // Particle width, in CSS px (the page clamps it to 0.5-2), set from the
    // wind layer's options: the map follows the slider, the setting is saved
    // when it is let go.
    property real windLineWidth: Cfg.of(Plasmoid.id).librewxrWindLineWidth > 0 ? Cfg.of(Plasmoid.id).librewxrWindLineWidth : 1
    function setWindLineWidth(v, save) {
        windLineWidth = v;
        if (save)
            Cfg.of(Plasmoid.id).librewxrWindLineWidth = v;
    }
    // Particle density factor (0.5-2), from the wind layer's options. A new
    // density starts the particles over, so it is only set once the slider
    // is let go.
    readonly property real windDensity: Cfg.of(Plasmoid.id).librewxrWindDensity > 0 ? Cfg.of(Plasmoid.id).librewxrWindDensity : 1
    function setWindDensity(v) { Cfg.of(Plasmoid.id).librewxrWindDensity = v; }
    // Flat map or globe, switched from the globe button on the map.
    readonly property string projection: Cfg.of(Plasmoid.id).librewxrProjection === "globe" ? "globe" : "flat"
    // Day and night on the map, switched from the button under the globe one.
    readonly property bool dayNight: Cfg.of(Plasmoid.id).librewxrDayNight !== false
    // Webcams on the map, switched from the button under the day and night one.
    readonly property bool webcamsOn: Cfg.of(Plasmoid.id).librewxrWebcams === true
    readonly property string webcamSourcesOff: Cfg.of(Plasmoid.id).librewxrWebcamSourcesOff || ""
    // Photo webcams, video ones, or both (""), from the halves of the webcam button.
    readonly property string webcamKinds: Cfg.of(Plasmoid.id).librewxrWebcamKinds || ""
    // The user's own webcams (right click on the map, or the settings), as
    // JSON: kept in a file of theirs (my-webcams.sh), read again each time
    // the map shows. The setting librewxrUserWebcams only brings a list
    // saved in the settings (or one from before the file): it goes into
    // the file, and the setting is emptied.
    property string userWebcams: "[]"
    readonly property string myCamsTool: decodeURIComponent(String(Qt.resolvedUrl("../../scripts/my-webcams.sh")).replace(/^file:\/\//, ""))
    readonly property string myCamsGiven: Cfg.of(Plasmoid.id).librewxrUserWebcams || ""
    // Nothing is run before the item is complete.
    property bool camsReady: false
    onMyCamsGivenChanged: if (camsReady) takeMyCams()
    function camList(text) {
        try {
            var l = JSON.parse(text);
            return Array.isArray(l) ? l : null;
        } catch (e) {
            return null;
        }
    }
    function readMyCams() {
        myCamsTool_.connectSource("sh " + shellQuote(myCamsTool) + " read");
    }
    // The map's list after a camera was added, changed or removed: only
    // the change goes to the file (camOps.js), the whole list being too
    // long for a command once there are thousands of cameras.
    function saveMyCams(list) {
        var ops = CamOps.camOps(camList(userWebcams) || [], list);
        userWebcams = JSON.stringify(list);
        if (ops.length === 0)
            return;
        var text = JSON.stringify(ops);
        if (text.length > 100000) {
            // Not a change made by hand: the file is read again instead.
            console.warn("[webcams] too many changes at once, my-webcams.json left as it is");
            readMyCams();
            return;
        }
        myCamsTool_.connectSource("sh " + shellQuote(myCamsTool) + " ops " + shellQuote(text));
    }
    // The cameras of the setting (older versions, a backup restored), at
    // most 200: added to the file, but for those already in it. The setting
    // is emptied once they are saved there.
    property string takeCommand: ""
    function takeMyCams() {
        var l = myCamsGiven !== "" ? camList(myCamsGiven) : null;
        if (!l)
            return false;
        takeCommand = "sh " + shellQuote(myCamsTool) + " ops " + shellQuote(JSON.stringify(l.map(function (c) {
            return {
                op: "new",
                cam: c
            };
        })));
        myCamsTool_.connectSource(takeCommand);
        return true;
    }
    function shellQuote(s) {
        return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }
    Plasma5Support.DataSource {
        id: myCamsTool_
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName);
            var out = String(data["stdout"] || "");
            var change = radarRoot.listChanges[sourceName];
            if (change) {
                delete radarRoot.listChanges[sourceName];
                radarRoot.listChanged(change, out.indexOf("FILE\n") === 0 ? radarRoot.camList(out.slice(5)) : null);
                return;
            }
            if (sourceName === radarRoot.takeCommand) {
                radarRoot.takeCommand = "";
                if (out.indexOf("FILE\n") !== 0) {
                    // Not saved: shown from the setting, which keeps them.
                    radarRoot.userWebcams = radarRoot.myCamsGiven;
                    return;
                }
                Cfg.of(Plasmoid.id).librewxrUserWebcams = "";
            }
            if (out.indexOf("FILE\n") !== 0) {
                // Changes that no longer fit the file (changed in the
                // settings meanwhile): the map takes the file as it is.
                if (sourceName.indexOf(" ops ") >= 0)
                    radarRoot.readMyCams();
                return;
            }
            var l = radarRoot.camList(out.slice(5));
            if (l && sourceName.indexOf(" ops ") >= 0)
                radarRoot.showMine(l);
            if (l && JSON.stringify(l) !== radarRoot.userWebcams)
                radarRoot.userWebcams = JSON.stringify(l);
        }
    }
    // ---- The lists of My webcams, changed from the map ----
    function configLists() {
        try {
            var l = JSON.parse(Cfg.of(Plasmoid.id).librewxrWebcamLists || "[]");
            return Array.isArray(l) ? l : [];
        } catch (e) {
            return [];
        }
    }
    // Those a camera can be added to: local files, not compressed.
    function isTarget(l) {
        return l && l.my === true && /^file:\/\/\//.test(l.url) && !/\.(gz|tgz)$/i.test(l.url.split(/[?#]/)[0]);
    }
    readonly property string webcamTargets: JSON.stringify(configLists().filter(isTarget).map(function (l) {
        var url = l.url.split(/[?#]/)[0];
        return {
            url: url,
            name: decodeURIComponent(url.split("/").pop()),
            on: l.on !== false,
            part: Array.isArray(l.off) && l.off.length > 0
        };
    }))
    // The changes under way, by command: { list, show, cam }.
    property var listChanges: ({})
    function changeList(change) {
        var known = change && configLists().some(function (l) {
            return isTarget(l) && l.url.split(/[?#]/)[0] === change.list;
        });
        if (!known || ["add", "set", "del"].indexOf(change.op) < 0) {
            call("webcamSaved", false);
            return;
        }
        var op = {
            op: change.op,
            i: change.i,
            url: change.url,
            cam: change.cam
        };
        var cmd = "sh " + shellQuote(myCamsTool) + " ops " + shellQuote(JSON.stringify([op])) + " " + shellQuote(decodeURIComponent(change.list.replace(/^file:\/\//, "")));
        listChanges[cmd] = change;
        myCamsTool_.connectSource(cmd);
    }
    // cams: the list as it now is, null when it could not be changed. Its
    // new rev has the map read it again, as it is, either way.
    function listChanged(change, cams) {
        call("webcamSaved", cams !== null);
        var next = configLists();
        next.forEach(function (l, i) {
            if (!isTarget(l) || l.url.split(/[?#]/)[0] !== change.list)
                return;
            var to = Object.assign({}, l, {
                rev: Date.now()
            });
            if (cams && change.show && change.cam)
                Object.assign(to, shownIn(l, cams, change.cam.url));
            next[i] = to;
        });
        Cfg.of(Plasmoid.id).librewxrWebcamLists = JSON.stringify(next);
    }
    // A list's { on, off } with its last camera at that address showing.
    function shownIn(l, cams, url) {
        var st = {
            on: l.on !== false,
            off: Array.isArray(l.off) ? l.off : []
        };
        var cam = cams.filter(function (c) {
            return c && c.url === url;
        }).pop();
        return cam ? CamPlaces.showCam(st, cam, CamPlaces.infoOf(cams.map(CamPlaces.placeOf))) : st;
    }
    // The address of a camera just added to the user's own, to be shown.
    property string showUrl: ""
    function showMine(cams) {
        if (showUrl === "")
            return;
        var st = {};
        try {
            st = JSON.parse(myWebcamsState) || {};
        } catch (e) {}
        var to = shownIn(st, cams, showUrl), out = {};
        showUrl = "";
        if (!to.on)
            out.on = false;
        if (to.off.length)
            out.off = to.off;
        Cfg.of(Plasmoid.id).librewxrMyWebcamsState = JSON.stringify(out);
    }
    // Which of the user's own webcams the settings hide (JSON {on, off}).
    readonly property string myWebcamsState: Cfg.of(Plasmoid.id).librewxrMyWebcamsState || "{}"
    // The addresses of the user's webcam lists that are on, as JSON.
    readonly property string webcamLists: {
        var lists = [];
        try {
            lists = JSON.parse(Cfg.of(Plasmoid.id).librewxrWebcamLists || "[]");
        } catch (e) {
            lists = [];
        }
        if (!Array.isArray(lists))
            return "[]";
        // A list with places turned off in it goes with them ({ url, off });
        // one of My webcams says so, and whether the stream script plays it.
        return JSON.stringify(lists.filter(function (l) {
            return l && l.on !== false && typeof l.url === "string";
        }).map(function (l) {
            var off = Array.isArray(l.off) ? l.off : [];
            // rev: a camera of it was changed in the settings, the map
            // then sees another address and reads the file again.
            if (l.my === true)
                return {
                    url: l.url + (l.rev ? "#" + l.rev : ""),
                    off: off,
                    my: true,
                    script: l.script === true
                };
            return off.length ? {
                url: l.url,
                off: off
            } : l.url;
        }));
    }
    // A webcam's picture shown in large over the whole map: the time bar, the
    // layer column and the badges step aside, the picture takes the tab.
    property bool camViewer: false
    // The page of an embedded webcam, shown over the map (WebcamPage.qml).
    property string camPage: ""
    // Its video's own controls shown (YouTube): the camera says so.
    property bool camControls: true
    // It goes through the user's stream script, and its name, shown with the time.
    property bool camScript: false
    property string camTitle: ""
    // The user's stream script (settings), run for the cameras marked for it
    // (stream-from-script.sh).
    readonly property string streamScript: Cfg.of(Plasmoid.id).librewxrStreamScript || ""
    readonly property string streamRunner: decodeURIComponent(String(Qt.resolvedUrl("../../scripts/stream-from-script.sh")).replace(/^file:\/\//, ""))
    // The camera going through the script now: { page, url, time, error, group,
    // done }, group being the processes still serving it, stopped with the
    // camera and with the widget, done: the script has answered. The popup asks for it ("[cam-stream] " page; an empty
    // page: it is closed), or the large view, which plays the popup's.
    property var camStream: null
    property bool camStreamInPopup: false
    function askStream(page) {
        dropStream();
        if (streamScript === "" || !/^https?:\/\//i.test(page))
            return;
        camStream = {
            page: page,
            url: "",
            time: "",
            error: "",
            group: 0
        };
        streamRun.connectSource("sh " + shellQuote(streamRunner) + " " + shellQuote(streamScript) + " " + shellQuote(page) + " cors");
    }
    function dropStream() {
        if (camStream)
            stopGroup(camStream.group);
        camStream = null;
    }
    function stopGroup(group) {
        if (group > 1)
            relayStopper.connectSource("kill -- -" + group);
    }
    // Neither the popup nor the large view shows it any more.
    function dropUnseenStream() {
        if (camStream && !camStreamInPopup && camStream.page !== camPage)
            dropStream();
    }
    onCamPageChanged: {
        dropUnseenStream();
        // The webcam page covers the map: the clicked place's card closes.
        if (camPage !== "" && pickController.open)
            pickController.close();
    }
    Component.onDestruction: dropStream()
    Plasma5Support.DataSource {
        id: relayStopper
        engine: "executable"
        connectedSources: []
        onNewData: sourceName => disconnectSource(sourceName)
    }
    Plasma5Support.DataSource {
        id: streamRun
        engine: "executable"
        connectedSources: []
        onNewData: (sourceName, data) => {
            disconnectSource(sourceName);
            var got = StreamAnswer.read(String(data["stdout"] || ""));
            var s = radarRoot.camStream;
            // Closed, or another camera asked meanwhile: its script stopped.
            if (!s || !sourceName.endsWith(" " + radarRoot.shellQuote(s.page) + " cors")) {
                radarRoot.stopGroup(got.group);
                return;
            }
            got.page = s.page;
            got.done = true;
            radarRoot.camStream = got;
            radarRoot.call("webcamStream", got.page, got.url, got.time, got.error);
            // The large view waits for the same answer.
            if (camPageLoader.item && camPageLoader.item.waiting && radarRoot.camPage === got.page)
                camPageLoader.item.take(got);
        }
    }
    // Its past pictures, told by the page ("[camhist] "): { has, loading,
    // n, at, playing, range, time }; the time bar goes through them.
    property var camHist: null
    function camAct(what, value) { call("camHist", what, value === undefined ? null : value); }
    // Glow of the globe's atmosphere, in percent of full strength (Radar settings).
    readonly property int glow: Cfg.of(Plasmoid.id).librewxrGlow
    // Darkness of the deep night, in percent of black (Radar settings).
    readonly property int nightDepth: Cfg.of(Plasmoid.id).librewxrNightDepth
    // "Prepare the radar in advance" (Radar settings): kept loaded, the
    // hidden page prepares the latest image.
    readonly property string prepareMode: Cfg.of(Plasmoid.id).radarKeepLoaded === true ? "all" : "none"
    // "Download the forecast layers in the background" (Radar settings): while
    // the map is kept loaded out of sight, the page reads each new run of
    // its layers as it comes out (window.animSetPrepare).
    readonly property bool prepareLayers: started && !shown && Cfg.of(Plasmoid.id).radarKeepLoaded === true
        && Cfg.of(Plasmoid.id).weatherMapPrepareLayers === true
    onPrepareLayersChanged: call("animSetPrepare", prepareLayers)
    // With it, the layers switched off are read ahead too, as soon as the
    // map starts, so switching one on shows it at once (window.animSetPreload).
    // Its switch is greyed out, still ticked, without "Prepare the radar in
    // advance": it counts only with it.
    readonly property var preloadIds: Cfg.of(Plasmoid.id).radarKeepLoaded === true && Cfg.of(Plasmoid.id).weatherMapPrepareLayers === true
        ? animLayerIds.filter(function (id) { return layerEnabled(id); }) : []
    onPreloadIdsChanged: if (started) call("animSetPreload", preloadIds)
    // The wind palette in use, in the page's form: 8 "max:rrggbb" (max in
    // m/s, "inf" for the last level). Empty for the default palette, and for
    // an entry that does not read: the page then uses the default one.
    readonly property string windPalette: {
        var name = Cfg.of(Plasmoid.id).librewxrWindPalette || "";
        if (!name)
            return "";
        var list = radarRoot.jsonOf(Cfg.of(Plasmoid.id).librewxrWindPalettes, []);
        for (var i = 0; i < list.length; i++) {
            var levels = list[i].levels;
            if (list[i].name !== name || !levels || levels.length !== 8)
                continue;
            return levels.map(function (l, k) {
                return (k === 7 ? "inf" : String(Math.round(Number(l.max) * 1000) / 1000)) + ":" + String(l.color).replace("#", "");
            }).join(",");
        }
        return "";
    }
    // The temperature palette in use, in the page's form: "t:rrggbb" points,
    // t in °C; the vivid palette for an entry that does not read.
    readonly property string tempPalette: ConfigUtils.formatTempPalette(ConfigUtils.tempPaletteStops(Cfg.of(Plasmoid.id).librewxrTempPalette || "", Cfg.of(Plasmoid.id).librewxrTempPalettes || "[]"))
    // Coasts and borders drawn over the color layers (the settings of the column).
    readonly property bool mapLinesOn: Cfg.of(Plasmoid.id).librewxrMapLines !== false
    // The names of the big cities over the color layers.
    readonly property bool mapCitiesOn: Cfg.of(Plasmoid.id).librewxrMapCities !== false
    // The place search's button on the map.
    readonly property bool mapSearchOn: Cfg.of(Plasmoid.id).librewxrMapSearch !== false
    // The distance scale at the bottom of the map, in miles where the wind is in mph.
    readonly property bool mapScaleOn: Cfg.of(Plasmoid.id).librewxrMapScale !== false
    readonly property string mapScale: !mapScaleOn ? "off" : windUnit === "mph" ? "imperial" : "metric"
    // The stars, the Sun and the Moon around the globe (one setting of the column).
    readonly property bool globeSkyOn: Cfg.of(Plasmoid.id).librewxrGlobeSky !== false
    // The box of the layers still loading (LoadBox), at the bottom left.
    readonly property bool loadBoxOn: Cfg.of(Plasmoid.id).weatherMapLoadBox !== false
    readonly property int tempOpacity: Cfg.of(Plasmoid.id).librewxrTempOpacity >= 0 ? Cfg.of(Plasmoid.id).librewxrTempOpacity : 45
    readonly property real tempStep: Cfg.of(Plasmoid.id).librewxrTempStep
    // The widget's temperature unit, which the bands and the legend follow.
    readonly property string tempUnit: ConfigUtils.effectiveTempUnit(Cfg.of(Plasmoid.id).unitsMode, Cfg.of(Plasmoid.id).temperatureUnit, Qt.locale().measurementSystem)
    // The widget's wind unit and its label, for the readout under the pointer (Ctrl).
    readonly property string windUnit: Cfg.of(Plasmoid.id).windSpeedUnit || "kmh"
    readonly property string windUnitLabel: ({
            "kmh": i18n("km/h"),
            "ms": i18n("m/s"),
            "kn": i18n("kn"),
            "mph": i18n("mph")
        })[windUnit] || i18n("km/h")
    readonly property string activeCells: Cfg.of(Plasmoid.id).librewxrCells || ""
    readonly property bool alertsOn: Cfg.of(Plasmoid.id).librewxrAlerts === true
    readonly property bool smoothOn: Cfg.of(Plasmoid.id).librewxrSmooth !== false
    readonly property bool snowOn: Cfg.of(Plasmoid.id).librewxrSnow !== false
    readonly property string tileFormat: Cfg.of(Plasmoid.id).librewxrFormat || "webp"
    readonly property string tileSizeChoice: Cfg.of(Plasmoid.id).librewxrTileSize || "auto"
    readonly property string serverUrl: {
        var u = (Cfg.of(Plasmoid.id).librewxrUrl || "https://api.librewxr.net").trim();
        while (u.length > 1 && u.charAt(u.length - 1) === "/")
            u = u.substring(0, u.length - 1);
        return u || "https://api.librewxr.net";
    }

    // Follow the Plasma theme: perceptual luminance of the theme background
    readonly property bool isDark: {
        var c = Kirigami.Theme.backgroundColor;
        return (0.299 * c.r + 0.587 * c.g + 0.114 * c.b) < 0.5;
    }
    readonly property string mapTheme: {
        var t = Cfg.of(Plasmoid.id).librewxrTheme || "auto";
        if (t === "light" || t === "dark")
            return t;
        return isDark ? "dark" : "light";
    }

    // ── Base map background ──────────────────────────────────────────────
    // "auto" keeps the theme-driven pair this map uses (OpenFreeMap Liberty
    // with relief in light, OSM Eclipse in dark); any other id pins one
    // background regardless of the theme. The page re-resolves "auto" itself on theme
    // switches, so themeHint only seeds the initial load.
    readonly property string mapBackground: backgroundChoices.normalize(Cfg.of(Plasmoid.id).mapBackground)
    /** Set while the in-map picker is what changed the background. */
    property bool _backgroundFromMap: false

    readonly property MapBackgroundChoices backgroundChoices: MapBackgroundChoices {
        themeHint: radarRoot.mapTheme
        attributionSuffix: " | <a href=\"https://librewxr.net/\">LibreWXR</a>"
    }

    // Any explicitly chosen base map has a fixed light/dark style of its own,
    // so the map page ignores the theme for tile selection while one is
    // active. The Dark map switch is locked while one is selected, since
    // toggling it would have no visible effect on the map.
    readonly property bool darkMapLocked: radarRoot.mapBackground !== "auto"
    // Whether the base map's own names can go over the color layers: a
    // vector one only (a raster one has them in the picture).
    readonly property bool mapNamesLiftable: {
        var l = backgroundChoices.list;
        for (var i = 0; i < l.length; ++i)
            if (l[i].id === radarRoot.mapBackground)
                return !!l[i].vector;
        return false;
    }

    // A manual "Dark map" toggle only sticks until the Plasma theme itself
    // actually changes - at that point the override is cleared so the map
    // (and the switch) snap back to following Plasma automatically.
    property bool _themeGuardArmed: false

    Timer {
        id: themeGuardTimer
        interval: 400
        repeat: false
        onTriggered: radarRoot._themeGuardArmed = true
    }

    onIsDarkChanged: {
        if (!radarRoot._themeGuardArmed) {
            Dbg.log("Weather Map", "ignoring theme read during startup settle");
            return;
        }
        if ((Cfg.of(Plasmoid.id).librewxrTheme || "auto") !== "auto") {
            Dbg.log("Weather Map", "Plasma theme changed; clearing manual dark-map override");
            Cfg.of(Plasmoid.id).librewxrTheme = "auto";
        }
    }

    function setDarkMap(on) {
        // A manual choice overrides following the Plasma theme until the
        // Plasma theme itself changes (see onIsDarkChanged).
        Cfg.of(Plasmoid.id).librewxrTheme = on ? "dark" : "light";
        call("setTheme", on ? "dark" : "light");
    }

    // 12/24-hour clock follows Settings → Misc → Date and Time.
    readonly property bool is24h: {
        if (weatherRoot)
            return weatherRoot.timeIs24h;
        var f = Qt.locale().timeFormat(Locale.ShortFormat);
        return f.indexOf('H') !== -1 || f.indexOf('k') !== -1;
    }
    /** The time of a Date as the widget writes its times. */
    function formatTime(d) {
        return weatherRoot ? weatherRoot.formatTimeObj(d) : d.toLocaleTimeString(Qt.locale(), Locale.ShortFormat);
    }

    implicitHeight: 380

    // ── Blank-view workaround ────────────────────────────────────────────
    // When the plasmoid popup is closed and reopened, the Chromium surface
    // behind WebEngineView is not always recomposited, leaving a blank map
    // until the user resizes the widget. Nudging the view's size by 1 px
    // (and back) forces Chromium to produce a fresh frame - the same thing
    // a manual resize does.
    property int _repaintNudge: 0

    Timer {
        id: repaintNudgeTimer
        interval: 150
        repeat: false
        onTriggered: {
            Dbg.log("Weather Map", "repaint nudge");
            radarRoot._repaintNudge = 1;
            repaintRestoreTimer.restart();
        }
    }
    Timer {
        id: repaintRestoreTimer
        interval: 60
        repeat: false
        onTriggered: radarRoot._repaintNudge = 0
    }

    onVisibleChanged: {
        if (visible)
            repaintNudgeTimer.restart();
        else
            radarRoot._pause();
    }

    // Whether the map can be seen: a closed popup does not hide its items.
    readonly property bool shown: visible && (fullScreen || !weatherRoot || weatherRoot.expanded !== false)
    // The help panel and the map's credits do not outlive the tab: they
    // close with the popup or on another tab, so the next opening starts on the map.
    onShownChanged: {
        // Live webcam pictures and streams stop while the map is not seen.
        call("setMapShown", shown);
        if (shown) {
            readMyCams();
            return;
        }
        helpPanel.close();
        camPage = "";
        call("closeCredits");
    }

    Connections {
        target: radarRoot.weatherRoot ? radarRoot.weatherRoot : null
        ignoreUnknownSignals: true
        // Settings → Misc → Date and Time changed: relabel the map in place.
        function onDateTimeSpecChanged() {
            radarRoot.call("setDateTimeFormat", radarRoot.weatherRoot.dateTimeSpec);
        }
        function onExpandedChanged() {
            // Full screen takes the focus, and the popup closes on it: the
            // map lives on in its own window.
            if (radarRoot.fullScreen)
                return;
            // The page cannot always tell a collapsed popup from a visible one,
            // so pause and resume the wind particles from here; the
            // animation stops with the popup.
            radarRoot.call("setWindActive", !!radarRoot.weatherRoot.expanded);
            if (!radarRoot.weatherRoot.expanded)
                radarRoot._pause();
            if (radarRoot.weatherRoot.expanded && radarRoot.visible)
                repaintNudgeTimer.restart();
        }
    }

    // awaitReady(): the page answers through its title once the map shown
    // again has its tiles (window.signalWhenLoaded), for RadarView's fade.
    property int _readyToken: 0
    property var _readyCallback: null
    function awaitReady(callback) {
        _readyToken++;
        _readyCallback = callback;
        webView.runJavaScript("if (window.signalWhenLoaded) window.signalWhenLoaded(" + _readyToken + "); else document.title = 'ready:" + _readyToken + "';");
    }

    Component.onCompleted: {
        Dbg.log("Weather Map", "component completed; lat=", lat, "lon=", lon, "zoom=", initialZoom, "theme=", mapTheme, "server=", serverUrl, "qt=", Qt.version, "platform=", Qt.platform.os);
        _applyMapProfile();
        themeGuardTimer.restart();
        camsReady = true;
        if (!takeMyCams())
            readMyCams();
    }

    // Hands the map's profile (its own storage, see mapProfile.js) to the
    // view once, before the first page load. It is null where it cannot be
    // made, and QtWebEngine dereferences a null profile in setProfile:
    // plasmashell crashed on it (2026-10-23), so a null one is never written.
    readonly property bool memoryOnly: Cfg.of(Plasmoid.id).weatherMapNoDiskCache === true
    property bool _mapProfileSet: false
    function _applyMapProfile() {
        if (_mapProfileSet || radarRoot._lastPageUrl !== "")
            return;
        // "Keep no cache on disk": the view stays on the default profile,
        // which holds everything in memory (RadarView builds a new view when
        // the choice changes).
        if (radarRoot.memoryOnly) {
            Cfg.of(Plasmoid.id).weatherMapCacheActiveMB = 0;
            return;
        }
        var mb = [250, 500, 1024, 2048].indexOf(Cfg.of(Plasmoid.id).weatherMapCacheMB) >= 0 ? Cfg.of(Plasmoid.id).weatherMapCacheMB : 1024;
        // The setting is for the whole folder: half goes to the HTTP cache
        // here, the rest to the page's stored pictures (storemax).
        var p = MapProfile.get(Qt.resolvedUrl("MapWebProfile.qml"), mb * 1024 * 1024 / 2);
        if (!p)
            return;
        webView.profile = p;
        _mapProfileSet = true;
        Dbg.log("Weather Map", "map profile:", p.storageName, "cache max MB:", p.httpCacheMaximumSize / 1048576);
        // The size in force until Plasma restarts, for the settings.
        Cfg.of(Plasmoid.id).weatherMapCacheActiveMB = Math.round(2 * p.httpCacheMaximumSize / 1048576);
        _autoClearIfDue();
        // A request left from the settings is handled before the first page.
        _clearCacheIfAsked();
    }

    // "Clear cache and remembered items" (Backup settings) forgets the size
    // in force too: say it again.
    readonly property int _activeMB: Cfg.of(Plasmoid.id).weatherMapCacheActiveMB || 0
    on_ActiveMBChanged: {
        if (_activeMB === 0 && _mapProfileSet)
            Cfg.of(Plasmoid.id).weatherMapCacheActiveMB = Math.round(2 * MapProfile.maxBytes() / 1048576);
    }

    MapCacheDate {
        id: clearedDate
    }
    // The last emptying of the shared cache, by this widget or another.
    function _lastCleared() {
        var own = Cfg.of(Plasmoid.id).weatherMapCacheClearDone || "";
        var any = clearedDate.lastCleared();
        return any > own ? any : own;
    }

    // Emptying the cache, asked from the settings (weatherMapCacheClearAt).
    // Only the view that holds the profile can do it: the settings cannot
    // open a second profile on the same storage. Done once per request,
    // weatherMapCacheClearDone keeps the last one handled across restarts.
    readonly property string _cacheClearAsked: Cfg.of(Plasmoid.id).weatherMapCacheClearAt || ""
    on_CacheClearAskedChanged: _clearCacheIfAsked()
    property bool _cacheClearing: false
    property bool _loadAfterClear: false
    property string _cacheClearRequest: ""
    function _clearCacheIfAsked() {
        var asked = radarRoot._cacheClearAsked;
        if (!asked || asked === (Cfg.of(Plasmoid.id).weatherMapCacheClearDone || "") || radarRoot._cacheClearing || !radarRoot._mapProfileSet)
            return;
        radarRoot._cacheClearing = true;
        radarRoot._cacheClearRequest = asked;
        Dbg.log("Weather Map", "emptying the map cache, asked at", asked, "; page loaded:", radarRoot._lastPageUrl !== "");
        cacheClearGuard.restart();
        webView.profile.clearHttpCache();
    }
    // "Clear automatically" (Radar settings): a request like the button's,
    // once the last clearing is that many days old. Never under an open map.
    readonly property int _autoClearDays: Cfg.of(Plasmoid.id).weatherMapCacheAutoClearDays || 0
    on_AutoClearDaysChanged: _autoClearIfDue()
    function _autoClearIfDue() {
        if (radarRoot._autoClearDays <= 0 || !radarRoot._mapProfileSet || radarRoot._cacheClearing || (radarRoot.shown && radarRoot._lastPageUrl !== ""))
            return;
        var last = Date.parse(radarRoot._lastCleared());
        if (isNaN(last) || Date.now() - last >= radarRoot._autoClearDays * 86400000)
            Cfg.of(Plasmoid.id).weatherMapCacheClearAt = new Date().toISOString();
    }
    Timer {
        interval: 3600000
        repeat: true
        running: radarRoot._autoClearDays > 0
        onTriggered: radarRoot._autoClearIfDue()
    }
    // Should the end never be signalled, the map must not wait for it.
    Timer {
        id: cacheClearGuard
        interval: 15000
        onTriggered: {
            Dbg.warn("Weather Map", "no end signalled for the cache emptying after 15 s");
            radarRoot._cacheEmptied();
        }
    }
    Connections {
        target: radarRoot._mapProfileSet ? webView.profile : null
        function onClearHttpCacheCompleted() {
            radarRoot._cacheEmptied();
        }
    }
    function _cacheEmptied() {
        cacheClearGuard.stop();
        if (!radarRoot._cacheClearing)
            return;
        radarRoot._cacheClearing = false;
        Cfg.of(Plasmoid.id).weatherMapCacheClearDone = radarRoot._cacheClearRequest;
        clearedDate.setCleared(radarRoot._cacheClearRequest);
        Dbg.log("Weather Map", "map cache emptied");
        // A page already open keeps tiles in memory that are gone from the
        // disk: load it again. A first load held back runs now.
        var reload = radarRoot._lastPageUrl !== "" || radarRoot._loadAfterClear;
        radarRoot._loadAfterClear = false;
        if (reload)
            radarRoot._loadPage("cache emptied");
        // Asked again while this one ran.
        radarRoot._clearCacheIfAsked();
    }

    // ══════════════════════════════════════════════════════════════════════
    // The animation: what the page shows, and the user's choices
    // ══════════════════════════════════════════════════════════════════════

    function js(code) {
        webView.runJavaScript(code);
    }
    /** The code that calls window[fn](args...) in the page when it has it,
        the arguments as JSON. */
    function jsCall(fn) {
        var args = [];
        for (var i = 1; i < arguments.length; i++)
            args.push(JSON.stringify(arguments[i]));
        return "if (window." + fn + ") window." + fn + "(" + args.join(", ") + ");";
    }
    /** Calls window[fn](args...) in the page when it has it. */
    function call(fn) {
        js(jsCall.apply(null, arguments));
    }
    /** Reads a webcam page for the map, which may not read it itself (CORS),
        and hands back its meta tags, where the page names its latest
        picture. Only the webcam sites the map knows are read. */
    function readWebcamPage(url) {
        if (!/^https?:\/\/([^\/?#:]+\.)?(skaping\.com|panomax\.com|foto-webcam\.eu|bulgaria-hotels\.com)([\/?#:]|$)/i.test(url)) {
            call("webcamPageMeta", url, "");
            return;
        }
        var xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            var text = xhr.status === 200 ? String(xhr.responseText) : "";
            var tags = text.match(/<meta\b[^>]*>/gi) || [];
            // A skilive page (bulgaria-hotels.com) lists its pictures, newest first.
            var pic = /"pics":\[\{"url":"(\\?\/webcam\\?\/[^"]+\.jpg)"/.exec(text);
            if (pic)
                tags.unshift('<meta property="og:image" content="' + pic[1].replace(/\\\//g, "/") + '">');
            call("webcamPageMeta", url, tags.join("\n").slice(0, 20000));
        };
        xhr.open("GET", url);
        xhr.send();
    }
    /** Asks the place search's server for the map, which may not itself (it
        answers no page read from a file: CORS). Nothing else is asked. */
    function searchPlaces(id, url) {
        if (url.indexOf("https://photon.komoot.io/api?") !== 0) {
            call("searchReply", id, 0, "");
            return;
        }
        var xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            if (xhr.readyState === XMLHttpRequest.DONE)
                call("searchReply", id, xhr.status, String(xhr.responseText));
        };
        xhr.open("GET", url);
        xhr.send();
    }
    /** A setting kept as JSON text, fallback when it is empty or does not read. */
    function jsonOf(text, fallback) {
        try {
            var v = JSON.parse(text || "null");
            return v === null || v === undefined ? fallback : v;
        } catch (e) {
            return fallback;
        }
    }

    property var animState: null      // window.animState(), the last one read
    property string _stateText: ""    // as the page wrote it: the same text read again changes nothing
    property bool started: false      // window.animStart() took
    property bool startFailed: false  // the page cannot animate here
    // The page is the plain Leaflet build (librewxr-map-leaflet.html), where
    // the WebGL page hands over when the browser has no WebGL (no GPU driver,
    // software rendering off...). That build has the map and its own player
    // only: none of the animation the layer column and the time bar drive
    // (animStart() answers false there), so those stay away and the page's
    // own buttons show.
    readonly property bool classicPage: webView.url.toString().indexOf("librewxr-map-leaflet") !== -1
    // The note on the plain map, closed by a click until the page is reloaded.
    property bool classicNoteClosed: false
    property bool ctrlDown: false     // Ctrl held: readout under the pointer, cross cursor
    // The map's credits are open (the (i) button), and where they stand
    // over the map ([left, top, right, bottom], null if not known). When
    // they reach the date and the badges at the bottom left, these rise
    // above them, and come back down as the credits fold. A wide map
    // leaves them where they are.
    property bool creditsOpen: false
    property var creditsRect: null
    readonly property real creditsLift: {
        var c = creditsRect;
        if (!creditsOpen || !c)
            return 0;
        var w = Math.max(dateBox.visible ? dateBox.width : 0, modelsBadge.visible ? modelsBadge.width : 0, countBadge.visible ? countBadge.width : 0);
        if (c[0] >= dateLeft + w * overlayScale + 4)
            return 0;
        return Math.max(0, mapArea.height - 10 - timeBar.height - c[1] + 6);
    }
    property real creditsLiftShown: creditsLift
    Behavior on creditsLiftShown { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    // None while a page loads (its pictures are not known yet).
    readonly property int count: animState ? frameTimes.length : 0
    readonly property int readyCount: animState ? frameReady.filter(function (r) { return r; }).length : 0

    // The time shown, between two frames while playing, and now. The last
    // ones shown are kept while the range reloads (no picture shown then).
    property var shownTime: null
    property var shownNow: null
    // Now as the time line counts from it: the clock to 10 minutes within
    // the radar's or the satellite's bounds, the frame of now otherwise.
    readonly property var fromNowRef: frameBounds && timeBar.timeLine.boundNow ? timeBar.timeLine.boundNow : shownNow
    // The parts of animState that change seldom, each set only when it
    // changes (_keep): what reads them (the marks of the time line, the
    // switches of the column) is not worked out again ten times a second.
    property var frameTimes: []       // the times of the frames: changes with the range only
    property var frameReady: []       // read, by frame
    property var frameFailed: []      // failed, by frame
    property int nowIndex: 0          // the frame of now
    property var frameBounds: null    // { lo, hi }: the positions the play keeps to (a source's range with a forecast layer), or null
    property var layersOn: ({})       // { id: on } as the page has them, radar and satellite too
    property var loadProgress: ({})   // { id: { done, total } } of the layers being read (LoadBox)
    /** radarRoot[name] = value, unless it holds the same already; whether it changed. */
    function _keep(name, value) {
        if (JSON.stringify(radarRoot[name]) === JSON.stringify(value))
            return false;
        radarRoot[name] = value;
        return true;
    }
    // The days of the range, for the list under the date: [index of the
    // day's first picture, its name].
    readonly property var days: {
        var out = [], seen = {};
        for (var i = 0; i < frameTimes.length; i++) {
            var d = new Date(frameTimes[i]), key = d.toDateString();
            if (seen[key])
                continue;
            seen[key] = true;
            out.push([i, d.toLocaleString(Qt.locale(), "dddd d MMMM")]);
        }
        return out;
    }

    // Asks the page for a value. The answer comes back as a console message and
    // not through runJavaScript's own callback: Qt crashes when that one is
    // answered while the view is being taken down (tab changed, popup closed).
    property int _askId: 0
    property var _asked: ({})
    function ask(js, answer) {
        var id = ++_askId;
        _asked[id] = answer;
        webView.runJavaScript("(function () { var r; try { r = " + js + "; } catch (e) {} console.info('[answer] " + id + " ' + JSON.stringify(r === undefined ? null : r)); })()");
    }
    function _answered(text) {
        var cut = text.indexOf(" "), id = text.slice(0, cut), answer = _asked[id];
        delete _asked[id];
        if (answer)
            answer(JSON.parse(text.slice(cut + 1)));
    }

    // The page switches and says where it stands: the last reading may be a
    // tenth of a second old.
    function toggle() {
        ask("window.animToggle()", function (playing) {
            if (radarRoot.animState)
                radarRoot.animState = Object.assign({}, radarRoot.animState, { playing: playing });
        });
    }
    function showIndex(i) {
        call("animPlay", false);
        call("animShow", i);
    }
    function _pause() {
        if (started)
            call("animPlay", false);
    }

    // The tab's buttons, sliders and choices drawn by the Plasma theme, or
    // with the clean look (weatherMapControlStyle "custom", "Clean style").
    readonly property bool ownControls: Cfg.of(Plasmoid.id).weatherMapControlStyle === "custom"

    // Pictures per second at most, resolution while playing.
    readonly property int maxFps: [4, 8, 15].indexOf(Cfg.of(Plasmoid.id).weatherMapFps) >= 0 ? Cfg.of(Plasmoid.id).weatherMapFps : 8
    readonly property int resolution: [1, 2, 4].indexOf(Cfg.of(Plasmoid.id).weatherMapResolution) >= 0 ? Cfg.of(Plasmoid.id).weatherMapResolution : 1
    // The layer column and the time bar over the map: how opaque their tint
    // (%), how blurred the map under them (px). Shown while a slider moves,
    // saved once it is let go.
    property int panelOpacity: Cfg.of(Plasmoid.id).weatherMapPanelOpacity
    property int panelBlur: Cfg.of(Plasmoid.id).weatherMapPanelBlur
    // Whether the base map is a dark one (its entry's `dark`, "auto" resolved
    // by the theme).
    readonly property bool mapIsDark: {
        var l = backgroundChoices.list;
        for (var i = 0; i < l.length; ++i)
            if (l[i].id === radarRoot.mapBackground)
                return !!l[i].dark;
        return radarRoot.mapTheme === "dark";
    }
    // The layers that cover the map with their colors (bright, whatever the
    // base map): the wind, the isobars, the radar and the satellite leave
    // most of it seen.
    readonly property var colorLayerIds: ["temperature", "precipitation", "clouds", "pressure", "humidity", "dewpoint", "airquality"]
    readonly property bool colorLayerShown: colorLayerIds.some(function (id) { return layerOn(id); })
    // The tint under the controls over the map: the user's; over a map of
    // the other tone than the theme's (a light map under a dark theme, or
    // the reverse) or under a color layer, where a thinner one turns to a
    // middle tone the theme's text and icons are lost on, the slider runs
    // from 60 to 100 % instead.
    readonly property int panelAlpha: mapIsDark !== isDark || colorLayerShown ? Math.round(60 + 0.4 * panelOpacity) : panelOpacity
    // What the menus blur under them, as the page does under the column and the bar.
    readonly property Item menuStage: mapStage
    function setPanelOpacity(v, save) {
        panelOpacity = v;
        if (save)
            Cfg.of(Plasmoid.id).weatherMapPanelOpacity = v;
    }
    function setPanelBlur(v, save) {
        panelBlur = v;
        if (save)
            Cfg.of(Plasmoid.id).weatherMapPanelBlur = v;
    }
    onPanelBlurChanged: if (started) call("animSetPanelBlur", panelBlur)
    function setMaxFps(v) {
        Cfg.of(Plasmoid.id).weatherMapFps = v;
        call("animSetMaxFps", v);
    }
    function setResolution(v) {
        Cfg.of(Plasmoid.id).weatherMapResolution = v;
        call("animSetResolution", v);
    }
    function setMapLines(on) {
        Cfg.of(Plasmoid.id).librewxrMapLines = on;
        call("setMapLines", on);
    }
    function setMapCities(on) {
        Cfg.of(Plasmoid.id).librewxrMapCities = on;
        call("setMapCities", on);
    }
    function setMapSearch(on) { Cfg.of(Plasmoid.id).librewxrMapSearch = on; }
    // A click on the map shows the weather there (off unless chosen).
    readonly property bool clickWeatherOn: pickController.active
    function setClickWeather(on) { Cfg.of(Plasmoid.id).weatherMapClickWeather = on; }
    PickController {
        id: pickController
        view: radarRoot
        weatherRoot: radarRoot.weatherRoot
    }
    /** Whether the widget shows a tab (the settings' list, as FullView reads it). */
    function tabShown(id) {
        var v = Cfg.of(Plasmoid.id).widgetVisibleTabs || "both";
        return v === "both" || v.split(";").map(function (t) { return t.trim(); }).indexOf(id) >= 0;
    }
    function setMapScale(on) { Cfg.of(Plasmoid.id).librewxrMapScale = on; }
    // Their width, a factor on the one drawn by default (0.5 to 3).
    property real mapLinesWidth: Cfg.of(Plasmoid.id).librewxrMapLinesWidth > 0 ? Cfg.of(Plasmoid.id).librewxrMapLinesWidth : 1
    function setMapLinesWidth(v, save) {
        mapLinesWidth = v;
        call("setMapLinesWidth", v);
        if (save)
            Cfg.of(Plasmoid.id).librewxrMapLinesWidth = v;
    }
    function setLoadBox(on) { Cfg.of(Plasmoid.id).weatherMapLoadBox = on; }
    function setGlobeSky(on) {
        Cfg.of(Plasmoid.id).librewxrGlobeSky = on;
        call("setGlobeSky", on);
    }
    // The lights of the towns at night, percent (0 for none): shown while
    // the slider moves, saved once it is let go.
    // How bright the Sun's light through the air at the globe's edge, percent.
    property int rimGlow: Cfg.of(Plasmoid.id).librewxrRimGlow
    function setRimGlow(v, save) {
        rimGlow = v;
        call("setRimGlow", v);
        if (save)
            Cfg.of(Plasmoid.id).librewxrRimGlow = v;
    }
    // The Moon around the globe: its distance in Earth radii and its size
    // as a multiple of the real Moon's (the same bounds as glue-earth.js),
    // used while moonCustom is on. Off, the page draws it as it always was
    // and the user's two values are kept for next time.
    readonly property real moonDrawnDistance: 1.45
    readonly property real moonRealDistance: 60.34
    readonly property real moonDrawnSize: 0.3667
    readonly property real moonMaxSize: 10
    // The size drawn: close in, the Moon is kept off the globe (moonDiameter).
    readonly property real moonShownSize: Math.min(moonSize, 1.8 * (moonDistance - 1) / 0.5454)
    property bool moonCustom: Cfg.of(Plasmoid.id).librewxrMoonCustom
    function setMoonCustom(on) {
        moonCustom = on;
        call("setMoonOrbit", on ? moonDistance : moonDrawnDistance);
        call("setMoonSize", on ? moonSize : moonDrawnSize);
        Cfg.of(Plasmoid.id).librewxrMoonCustom = on;
    }
    property real moonDistance: Cfg.of(Plasmoid.id).librewxrMoonDistance
    function setMoonDistance(v, save) {
        moonDistance = v;
        if (moonCustom)
            call("setMoonOrbit", v);
        if (save)
            Cfg.of(Plasmoid.id).librewxrMoonDistance = v;
    }
    property real moonSize: Cfg.of(Plasmoid.id).librewxrMoonSize
    function setMoonSize(v, save) {
        moonSize = v;
        if (moonCustom)
            call("setMoonSize", v);
        if (save)
            Cfg.of(Plasmoid.id).librewxrMoonSize = v;
    }
    property int nightLights: Cfg.of(Plasmoid.id).librewxrNightLights
    function setNightLights(v, save) {
        nightLights = v;
        call("setNightLights", v);
        if (save)
            Cfg.of(Plasmoid.id).librewxrNightLights = v;
    }
    // How many points the lights get: those of a cell of full light, 1 to 6.
    property real nightLightsDensity: Cfg.of(Plasmoid.id).librewxrNightLightsDensity
    function setNightLightsDensity(v, save) {
        nightLightsDensity = v;
        call("setNightLightsDensity", v);
        if (save)
            Cfg.of(Plasmoid.id).librewxrNightLightsDensity = v;
    }

    // The palettes of the wind and the temperature, those of the Radar
    // settings: [id, name], the id being what the setting holds ("" for the
    // default one). The page follows a change (onWindPaletteChanged,
    // onTempPaletteChanged).
    function _paletteNames(json) {
        var list = jsonOf(json, []);
        return Array.isArray(list) ? list.map(function (p) { return p.name; }).filter(function (n) { return !!n; }) : [];
    }
    readonly property var windPaletteChoices: [["", i18n("Default")]].concat(_paletteNames(Cfg.of(Plasmoid.id).librewxrWindPalettes).map(function (n) { return [n, n]; }))
    readonly property string windPaletteId: Cfg.of(Plasmoid.id).librewxrWindPalette || ""
    function setWindPaletteId(id) { Cfg.of(Plasmoid.id).librewxrWindPalette = id; }
    readonly property var tempPaletteChoices: [["", i18n("Vivid")], ["builtin:muted", i18n("Muted")], ["builtin:bluered", i18n("Blue-red")]]
        .concat(_paletteNames(Cfg.of(Plasmoid.id).librewxrTempPalettes).map(function (n) { return [n, n]; }))
    readonly property string tempPaletteId: Cfg.of(Plasmoid.id).librewxrTempPalette || ""
    function setTempPaletteId(id) { Cfg.of(Plasmoid.id).librewxrTempPalette = id; }

    // The temperature's bands, shared with the Radar settings.
    readonly property var tempStepChoices: [[0, i18n("Smooth")], [2, "2 °"], [2.5, Number(2.5).toLocaleString(Qt.locale(), "f", 1) + " °"], [5, "5 °"], [10, "10 °"]]
    function setTempStep(v) {
        Cfg.of(Plasmoid.id).librewxrTempStep = v;   // the page follows (onTempStepChanged)
    }

    // The layers drawn with the global model alone (their "Regional models" option off).
    readonly property var regionalOff: jsonOf(Cfg.of(Plasmoid.id).weatherMapRegionalOff, [])
    function regionalOn(id) { return regionalOff.indexOf(id) < 0; }
    function setRegional(id, on) {
        var off = regionalOff.filter(function (x) { return x !== id; });
        if (!on)
            off.push(id);
        Cfg.of(Plasmoid.id).weatherMapRegionalOff = JSON.stringify(off);
        call("animSetRegional", off);
    }

    // The wind's height.
    readonly property var windLevelChoices: [["10m", i18n("10 m")], ["700hPa", i18n("700 hPa")]]
    readonly property string windLevel: Cfg.of(Plasmoid.id).librewxrWindLevel === "700hPa" ? "700hPa" : "10m"
    function setWindLevel(v) {
        Cfg.of(Plasmoid.id).librewxrWindLevel = v;
        call("animSetWindLevel", v);
    }

    // The layers switched on, kept in weatherMapLayers.
    readonly property var layerIds: ["radar", "satellite"].concat(animLayerIds)
    readonly property var animLayerIds: ["wind", "temperature", "precipitation", "clouds", "pressure", "isobars", "humidity", "dewpoint", "airquality"]
    readonly property var layersSaved: jsonOf(Cfg.of(Plasmoid.id).weatherMapLayers, {})
    // The layers taken out of the column (the radar always stays).
    readonly property var disabledLayers: jsonOf(Cfg.of(Plasmoid.id).weatherMapDisabledLayers, [])
    function layerEnabled(id) {
        return id === "radar" || disabledLayers.indexOf(id) < 0;
    }
    // Takes a layer out of the column or puts it back (the settings of the
    // column and the Weather Maps settings share the key).
    function setLayerEnabled(id, on) {
        var d = disabledLayers.filter(function (x) { return x !== id; });
        if (!on)
            d.push(id);
        Cfg.of(Plasmoid.id).weatherMapDisabledLayers = JSON.stringify(d);
    }
    // The stack of the layers, top first, chosen in the settings: the map
    // draws them so (the wind, a canvas over the map, over all wherever it
    // is) and the column lists them so.
    readonly property var layerOrder: ConfigUtils.weatherStackOrder(Cfg.of(Plasmoid.id).weatherMapLayerOrder)
    function setLayerOrder(json) { Cfg.of(Plasmoid.id).weatherMapLayerOrder = json; }
    onLayerOrderChanged: if (started) call("setLayerOrder", layerOrder)
    // A layer taken out while on goes off.
    onDisabledLayersChanged: {
        if (!started)
            return;
        disabledLayers.forEach(function (id) {
            if (layerOn(id))
                setLayer(id, false);
        });
    }
    function layerOn(id) {
        return id in layersOn ? !!layersOn[id] : !!layersSaved[id];
    }
    function _saveLayers(id, on) {
        var o = {};
        for (var i = 0; i < layerIds.length; i++)
            o[layerIds[i]] = layerIds[i] === id ? on : layerOn(layerIds[i]);
        var j = JSON.stringify(o);
        if (j !== Cfg.of(Plasmoid.id).weatherMapLayers)
            Cfg.of(Plasmoid.id).weatherMapLayers = j;
    }
    function setLayer(id, on) {
        // A layer changed by hand: the solo is over, as it stands (the page
        // goes back to the files' step for a layer).
        var fine = false;
        if (!_soloing) {
            // The solo is over; its range stays.
            _endSolo();
            _saveLayers(id, on);
            var forecast = animLayerIds.indexOf(id) >= 0;
            // A forecast layer on a source's range: the files' steps, the
            // range itself kept.
            if (on && forecast && rangeKind && stepH < 3) {
                stepH = 3;
                var shown = _soloSpan(rangeKind), now = Date.now();
                pastH = Math.max(0, (now - shown[0]) / 3600e3);
                futureH = Math.max(0, (shown[1] - now) / 3600e3);
                timeBar.timeLine.glideTo(shown[0], shown[1]);
            }
            // The last one off: the source's own steps again (once the page
            // has taken the layer off).
            fine = !on && forecast && rangeKind !== "" && stepH >= 3
                && !animLayerIds.some(function (x) { return x !== id && layerOn(x); });
        }
        if (id === "radar")
            call("animSetRadar", on);
        else if (id === "satellite")
            call("animSetSatellite", on);
        else
            call("animSetLayer", id, on);
        if (fine)
            _rangeTo(rangeKind, false);
    }
    // A solo ends as it stands: its range stays. Radar and satellite
    // together cover the satellite's range (it starts first), the one the
    // clocks know.
    function _endSolo() {
        if (!solo)
            return;
        solo = "";
        soloSaved = null;
        if (rangeKind === "both")
            rangeKind = "satellite";
    }
    // A click on the radar or the satellite: in a solo, it changes the solo.
    function clickSource(id, on) {
        if (solo)
            _soloClick(id, on);
        else
            setLayer(id, on);
    }

    // Solo (a double click on the radar or satellite icon): that source
    // alone, the time line on its range; "both" with Ctrl. The same double
    // click again gives back the layers and the range from before. Not
    // kept: the tab opens on the layers chosen.
    property string solo: ""          // "", "radar", "satellite", "both"
    property var soloSaved: null
    property bool _soloing: false
    function _applyLayers(on) {
        _soloing = true;
        for (var i = 0; i < layerIds.length; i++)
            if (layerOn(layerIds[i]) !== !!on[layerIds[i]])
                setLayer(layerIds[i], !!on[layerIds[i]]);
        _soloing = false;
    }
    // One picture every 10 minutes for the radar alone, an hour for the
    // satellite or both, the files' three hours otherwise.
    property real stepH: 3
    // The range of kind, [start, end] in ms: the radar's, the satellite's,
    // or both together. Each ends on the radar's last image, where both
    // show (the satellite's last one stays on until the radar ends).
    function _soloSpan(kind) {
        var H = 3600e3, now = Date.now();
        var r = animState && animState.radar && animState.radar.start !== null ? animState.radar : { start: now - 2 * H, last: now + 50 * 60e3 };
        var sat = animState && animState.satellite && animState.satellite.start !== null ? animState.satellite : { start: now - 12 * H, last: now - H };
        var end = r.last !== null && r.last !== undefined ? r.last : sat.last;
        if (kind === "radar")
            return [r.start, end];
        if (kind === "satellite")
            return [sat.start, end];
        return [Math.min(r.start, sat.start), end];
    }
    function _soloTo(kind) {
        solo = kind;
        _rangeTo(kind, false);
    }
    // The range of a source ("radar", "satellite", "both"; "" for hours):
    // the time line on that source's range, kept when a forecast layer is
    // switched on. Its pictures then come on the files' 3 h steps that
    // cover it, the play kept to the range; without one, every 10 minutes
    // (radar) or hour.
    property string rangeKind: ""
    property bool _kindPending: false    // a source's range kept, set once its images are known
    readonly property string savedRangeKind: Cfg.of(Plasmoid.id).weatherMapRangeKind || ""
    readonly property bool forecastOn: animLayerIds.some(function (id) { return layerOn(id); })
    function _rangeTo(kind, forecast) {
        rangeKind = kind;
        var span = _soloSpan(kind), now = Date.now();
        stepH = forecast ? 3 : kind === "radar" ? 1 / 6 : 1;
        pastH = Math.max(0, (now - span[0]) / 3600e3);
        futureH = Math.max(0, (span[1] - now) / 3600e3);
        timeBar.timeLine.glideTo(span[0], span[1]);
        call("animSetSpan", span[0], span[1], stepH);
    }
    onAnimStateChanged: {
        if (!_kindPending || !animState || !animState.radar || animState.radar.start === null)
            return;
        if (savedRangeKind === "satellite" && (!animState.satellite || animState.satellite.start === null))
            return;
        _kindPending = false;
        if (!solo)
            _rangeTo(savedRangeKind, forecastOn);
    }
    function soloSource(kind) {
        if (kind !== "radar" && !layerEnabled("satellite"))
            kind = "radar";
        if (solo === kind) {
            var back = soloSaved;
            solo = "";
            soloSaved = null;
            if (back) {
                _applyLayers(back.on);
                if (back.kind) {
                    _rangeTo(back.kind, animLayerIds.some(function (id) { return !!back.on[id]; }));
                } else {
                    rangeKind = "";
                    stepH = 3;
                    _goRange(back.pastH, back.futureH);
                }
            }
            return;
        }
        if (!solo) {
            var was = {};
            layerIds.forEach(function (id) { was[id] = layerOn(id); });
            soloSaved = { on: was, pastH: pastH, futureH: futureH, kind: rangeKind };
        }
        _applyLayers({ radar: kind !== "satellite", satellite: kind !== "radar" });
        _soloTo(kind);
    }
    // In a solo, a click on the other source adds it (both, their joint
    // range), on one of both leaves the other alone; with none left, the
    // solo is over as it stands.
    function _soloClick(id, on) {
        var r = id === "radar" ? on : layerOn("radar"), sat = id === "satellite" ? on : layerOn("satellite");
        var kind = r && sat ? "both" : r ? "radar" : sat ? "satellite" : "";
        _soloing = true;
        setLayer(id, on);
        _soloing = false;
        if (kind) {
            _soloTo(kind);
        } else {
            _endSolo();
            _saveLayers(id, on);
        }
    }
    // 2.83 hours as "2 h 50", 3 as "3 h", 0.5 as "30 min".
    function hoursText(h) {
        var m = Math.round(h * 6) * 10, hh = Math.floor(m / 60), mm = m % 60;
        return hh === 0 ? i18n("%1 min", mm) : mm === 0 ? i18n("%1 h", hh) : i18n("%1 h %2", hh, (mm < 10 ? "0" : "") + mm);
    }
    // The steps of the -/+ buttons: 10 minutes through the radar alone, an
    // hour through the satellite, 3 hours over the forecast.
    readonly property real stepHours: stepH < 1 ? 1 / 6 : stepH < 3 ? 1 : 3
    readonly property string stepText: stepLabel(stepHours)
    // The step buttons follow the time shown (window.animStepButton): the
    // radar's 10 min or the satellite's hour in their ranges, while on.
    readonly property real stepBackH: animState && animState.stepBack ? animState.stepBack : stepHours
    readonly property real stepAheadH: animState && animState.stepAhead ? animState.stepAhead : stepHours
    function stepLabel(h) {
        return h < 1 ? i18n("%1 min", Math.round(h * 60)) : i18n("%1 h", h);
    }

    // The kinds of precipitation and the cloud levels shown, the pollutant.
    readonly property var precipChoices: [["rain", i18n("Rain")], ["snow", i18n("Snow")], ["wet_snow", i18n("Wet snow")], ["mix", i18n("Rain and snow")], ["freezing_rain", i18n("Freezing rain")], ["freezing_drizzle", i18n("Freezing drizzle")], ["ice_pellets", i18n("Ice pellets")]]
    readonly property var cloudChoices: [["high", i18nc("@item cloud level", "High")], ["mid", i18nc("@item cloud level", "Mid")], ["low", i18nc("@item cloud level", "Low")]]
    readonly property var aqChoices: [["pm2_5", "PM2.5"], ["pm10", "PM10"], ["ozone", "O₃"], ["nitrogen_dioxide", "NO₂"], ["sulphur_dioxide", "SO₂"], ["dust", i18n("Dust")], ["aerosol_optical_depth", i18n("AOD")], ["uv_index", i18n("UV")]]
    function _list(json, choices) {
        var all = choices.map(function (c) { return c[0]; }), v = jsonOf(json, null);
        return Array.isArray(v) ? all.filter(function (x) { return v.indexOf(x) >= 0; }) : all;
    }
    readonly property var precipKinds: _list(Cfg.of(Plasmoid.id).weatherMapPrecipKinds, precipChoices)
    readonly property var cloudLevels: _list(Cfg.of(Plasmoid.id).weatherMapCloudLevels, cloudChoices)
    readonly property string pollutant: aqChoices.some(function (c) { return c[0] === Cfg.of(Plasmoid.id).weatherMapPollutant; }) ? Cfg.of(Plasmoid.id).weatherMapPollutant : "pm2_5"
    function setPrecipKinds(values) {
        Cfg.of(Plasmoid.id).weatherMapPrecipKinds = JSON.stringify(values);
        call("precipSetKinds", values);
    }
    function setCloudLevels(values) {
        Cfg.of(Plasmoid.id).weatherMapCloudLevels = JSON.stringify(values);
        call("cloudSetLevels", values);
    }
    // The isobars' settings: the width of the lines (times the usual one),
    // the hPa between two lines, the values on them, the highs and lows.
    readonly property var isoWidthChoices: [[0.6, i18nc("isobar lines", "Thin")], [1, i18nc("isobar lines", "Normal")], [2, i18nc("isobar lines", "Thick")]]
    readonly property var isoStepChoices: [[2, "2"], [4, "4"], [8, "8"]]
    readonly property var isoTextChoices: [[11, i18nc("text size", "Small")], [13, i18nc("text size", "Medium")], [16, i18nc("text size", "Large")]]
    // "" follows the theme (white on dark, near black on light).
    readonly property var isoColorChoices: [["", i18nc("color", "Theme")], ["#ffffff", i18nc("color", "White")], ["#000000", i18nc("color", "Black")], ["#4aa3ff", i18nc("color", "Blue")], ["#ffd23f", i18nc("color", "Yellow")], ["#ff6b6b", i18nc("color", "Red")], ["#7ee07e", i18nc("color", "Green")]]
    readonly property var isobars: {
        var o = jsonOf(Cfg.of(Plasmoid.id).weatherMapIsobars, {});
        if (o.color === "#1a1a24")      // the black of before
            o.color = "#000000";
        return {
            width: isoWidthChoices.some(function (c) { return c[0] === o.width; }) ? o.width : 1,
            step: isoStepChoices.some(function (c) { return c[0] === o.step; }) ? o.step : 4,
            labels: o.labels !== false,
            marks: o.marks !== false,
            textSize: isoTextChoices.some(function (c) { return c[0] === o.textSize; }) ? o.textSize : 11,
            color: isoColorChoices.some(function (c) { return c[0] === o.color; }) ? o.color : ""
        };
    }
    function setIsobars(key, value) {
        var o = Object.assign({}, isobars);
        o[key] = value;
        Cfg.of(Plasmoid.id).weatherMapIsobars = JSON.stringify(o);
        var one = {};
        one[key] = value;
        call("isoSetOptions", one);
    }
    function setPollutant(v) {
        Cfg.of(Plasmoid.id).weatherMapPollutant = v;
        call("aqSetPollutant", v);
    }
    // What the layers show, told to the page before it starts: the
    // pictures of the right pollutant are the first read.
    function _layerChoices() {
        return jsCall("precipSetKinds", precipKinds) + jsCall("cloudSetLevels", cloudLevels)
            + jsCall("aqSetPollutant", pollutant) + jsCall("isoSetOptions", isobars)
            + jsCall("animSetRegional", regionalOff);
    }

    // The opacity of each layer, in percent: the temperature's is the
    // Radar settings' one, the others are kept in weatherMapOpacities.
    readonly property var opacityDefaults: ({ radar: 80, satellite: 60, wind: 100, precipitation: 80, clouds: 70, pressure: 60, isobars: 80, humidity: 60, dewpoint: 60, airquality: 60 })
    readonly property var opacities: Object.assign({}, opacityDefaults, jsonOf(Cfg.of(Plasmoid.id).weatherMapOpacities, {}), { temperature: tempOpacity })
    function setOpacity(id, pct) {
        if (id === "temperature") {
            Cfg.of(Plasmoid.id).librewxrTempOpacity = pct;   // the page follows (onTempOpacityChanged)
            return;
        }
        var o = jsonOf(Cfg.of(Plasmoid.id).weatherMapOpacities, {});
        o[id] = pct;
        Cfg.of(Plasmoid.id).weatherMapOpacities = JSON.stringify(o);
        call("animSetOpacity", id, pct);
    }

    // The layer column folded to the width of an icon, or open. Folded or
    // open, it floats over the map's right and the time bar over its
    // bottom (the map does not move): the page's buttons there slide out
    // of their way.
    readonly property bool panelFolded: Cfg.of(Plasmoid.id).weatherMapPanelFolded === true
    function panelInset(folded) { return folded ? layerPanel.foldedWidth : layerPanel.openWidth; }
    function setFolded(on) {
        Cfg.of(Plasmoid.id).weatherMapPanelFolded = on;
        call("animSetRightInset", panelInset(on));
    }
    onBottomInsetChanged: if (started) call("animSetBottomInset", bottomInset)
    readonly property real bottomInset: timeBar.height

    // The color legends hidden, by layer id.
    readonly property var legendsHidden: jsonOf(Cfg.of(Plasmoid.id).weatherMapLegendsHidden, {})
    function setLegend(id, on) {
        var h = Object.assign({}, legendsHidden);
        if (on)
            delete h[id];
        else
            h[id] = true;
        Cfg.of(Plasmoid.id).weatherMapLegendsHidden = JSON.stringify(h);
        call("animSetLegend", id, on);
    }

    // The radar's options and color schemes, read from the page when its menu opens.
    property var radarOptions: ({})
    property var radarSchemes: []
    function readRadar() {
        ask("JSON.stringify({ o: window.animRadarOptions(), s: window.animRadarSchemes() })", function (s) {
            if (!s)
                return;
            var r = JSON.parse(s);
            r.o.tileSize = String(r.o.tileSize);
            radarRoot.radarOptions = r.o;
            radarRoot.radarSchemes = r.s;
        });
    }
    // An option of the radar, kept in the librewxr keys it shares with the
    // radar's settings. Storm cells take the theme opposite the map's, so
    // they stand out.
    function setRadarOption(key, value) {
        if (key === "cells")
            value = value ? (mapTheme === "dark" ? "light" : "dark") : "";
        var keys = { color: "librewxrColorScheme", smooth: "librewxrSmooth", snow: "librewxrSnow", arrows: "librewxrArrows",
            alerts: "librewxrAlerts", format: "librewxrFormat", tileSize: "librewxrTileSize", cells: "librewxrCells", lightning: "weatherMapLightning" };
        if (keys[key])
            Cfg.of(Plasmoid.id)[keys[key]] = value;
        var o = Object.assign({}, radarOptions);
        o[key] = value;
        radarOptions = o;
        call("animSetRadarOption", key, value);
    }

    // Hours before and after now. The range picked is kept; a solo's range is not.
    // The radar's and the satellite's ranges, before the hours.
    readonly property var sourceChoices: [["radar", i18n("Radar")]].concat(layerEnabled("satellite") ? [["satellite", i18n("Satellite")]] : [])
    readonly property var pastChoices: sourceChoices.concat([[0, i18n("0 h")], [12, i18n("12 h")], [24, i18n("1 d")], [48, i18n("2 d")], [72, i18n("3 d")], [120, i18n("5 d")], [192, i18n("8 d")]])
    readonly property var futureChoices: sourceChoices.concat([[12, i18n("12 h")], [24, i18n("1 d")], [48, i18n("2 d")], [72, i18n("3 d")], [96, i18n("4 d")], [144, i18n("6 d")]])
    readonly property real savedPastH: Cfg.of(Plasmoid.id).weatherMapPastHours >= 0 ? Cfg.of(Plasmoid.id).weatherMapPastHours : 24
    readonly property real savedFutureH: Cfg.of(Plasmoid.id).weatherMapFutureHours > 0 ? Cfg.of(Plasmoid.id).weatherMapFutureHours : 48
    property real pastH: savedPastH
    property real futureH: savedFutureH
    function _goRange(p, f) {
        _soloing = true;
        pastH = p;
        futureH = f;
        // Around the step nearest the clock, as the page counts it.
        var S = stepH * 3600e3, now = Math.round(Date.now() / S) * S;
        timeBar.timeLine.glideTo(now - pastH * 3600e3, now + futureH * 3600e3);
        call("animSetRange", pastH, futureH, stepH);
        _soloing = false;
    }
    // The range sent again around the clock once now has left its frame
    // (the map left open for hours): at most every 5 minutes, a source
    // ending before now (the satellite alone) would ask for it all along.
    property real _rolledMs: 0
    /** The range rolled on if now has left its frame and nothing plays;
        force (back to now, which pauses): at once, playing or not, not
        5 minutes after the last roll. */
    function _rollIfStale(force) {
        var st = animState;
        if (!st || (!force && (st.playing || Date.now() - _rolledMs <= 300000)))
            return false;
        if (!ConfigUtils.timeLineStale(st.times, st.now, Date.now()))
            return false;
        _rollRange();
        return true;
    }
    function _rollRange() {
        _rolledMs = Date.now();
        Dbg.log("Weather Map", "time line moved on to now");
        if (rangeKind)
            _rangeTo(rangeKind, solo ? false : forecastOn);
        else
            _goRange(pastH, futureH);
    }
    // A range picked by hand ends the solo, as it stands.
    function pickRange(p, f) {
        if (solo) {
            _endSolo();
            _saveLayers("", false);
        }
        // "radar" or "satellite" from either clock: that source's range.
        var kind = typeof p === "string" ? p : typeof f === "string" ? f : "";
        Cfg.of(Plasmoid.id).weatherMapRangeKind = kind;
        if (kind) {
            _rangeTo(kind, forecastOn);
            return;
        }
        rangeKind = "";
        stepH = 3;
        Cfg.of(Plasmoid.id).weatherMapPastHours = p;
        Cfg.of(Plasmoid.id).weatherMapFutureHours = f;
        _goRange(p, f);
    }

    // x1, x2, x3: 3 hours of weather in 1.5 s, 0.75 s, 0.5 s.
    readonly property int speed: Math.max(1, Math.min(3, Cfg.of(Plasmoid.id).weatherMapSpeed || 1))
    function setSpeed(s) {
        Cfg.of(Plasmoid.id).weatherMapSpeed = s;
        call("animSetStep", Math.round(1500 / s));
    }
    readonly property bool loop: Cfg.of(Plasmoid.id).weatherMapLoop !== false
    function setLoop(on) {
        Cfg.of(Plasmoid.id).weatherMapLoop = on;
        call("animSetLoop", on);
    }
    // The pictures in between, or the play and the time line on real images only.
    readonly property bool interpolate: Cfg.of(Plasmoid.id).weatherMapInterpolate !== false
    function setInterpolate(on) {
        Cfg.of(Plasmoid.id).weatherMapInterpolate = on;
        call("animSetInterpolate", on);
    }

    // The help panel.
    readonly property bool helpOpen: helpPanel.opened
    function toggleHelp() {
        helpPanel.opened ? helpPanel.close() : helpPanel.open();
    }

    // "[ui] <name>" from the page's console (node cdp.mjs eval
    // "console.log('[ui] radar')"): opens or closes a menu, so captures can
    // be taken without the mouse.
    function testUi(what) {
        var popups = { radar: layerPanel.radarMenu, days: dateBox.daysMenu, settings: layerPanel.settingsMenu, order: layerPanel.orderMenu,
            "opts-wind": layerPanel.windRow.optionsPopup, "opts-temp": layerPanel.tempRow.optionsPopup,
            "opts-precip": layerPanel.precipRow.optionsPopup, "opts-clouds": layerPanel.cloudRow.optionsPopup,
            "opts-pressure": layerPanel.presRow.optionsPopup, "opts-iso": layerPanel.isoRow.optionsPopup, "opts-aq": layerPanel.aqRow.optionsPopup,
            past: layerPanel.pastPick.menu, future: layerPanel.futurePick.menu };
        if (what === "fold" || what === "unfold") {
            setFolded(what === "fold");
            return;
        }
        // "right-temp", "right-radar": what a right click on that icon does.
        if (what.indexOf("right-") === 0) {
            var rr = { radar: layerPanel.radarRow, wind: layerPanel.windRow, temp: layerPanel.tempRow, pressure: layerPanel.presRow, isobars: layerPanel.isoRow }[what.substring(6)];
            if (rr) {
                layerPanel.showRow(rr);
                rr.openOptions();
            }
            return;
        }
        if (what.indexOf("solo-") === 0) {
            soloSource(what.slice(5));
            return;
        }
        // "range-radar", "range-satellite", "range-24": a range picked; "layer-wind-on": a layer switched.
        if (what.indexOf("range-") === 0) {
            var v = what.slice(6);
            pickRange(isNaN(+v) ? v : +v, savedFutureH);
            return;
        }
        // "pick-past-satellite", "pick-future-12": that entry of a clock's
        // menu, as clicked; "clocks": what both clocks show, in the log.
        if (what.indexOf("pick-") === 0) {
            var pp = what.split("-"), pick = pp[1] === "past" ? layerPanel.pastPick : layerPanel.futurePick;
            var at = pick.choices.map(function (c) { return String(c[0]); }).indexOf(pp[2]);
            if (at >= 0)
                pick.menu.itemAt(at).triggered();
            return;
        }
        if (what === "rows") {
            console.log("[ui] rows: " + layerPanel.rowTitles().join(" | "));
            return;
        }
        if (what === "clocks") {
            console.log("[ui] clocks: " + layerPanel.pastPick.label + " | " + layerPanel.futurePick.label
                + " | kind=" + rangeKind + " step=" + stepH);
            return;
        }
        // "order:temperature,radar": the stack of the layers, as set in the settings ("order:" the default).
        if (what.indexOf("order:") === 0) {
            var ord = what.slice(6);
            Cfg.of(Plasmoid.id).weatherMapLayerOrder = JSON.stringify(ord ? ord.split(",") : []);
            return;
        }
        // "regional-wind:off", "regional-temperature:on": a layer's "Regional models" option.
        if (what.indexOf("regional-") === 0) {
            var rg = what.slice(9).split(":");
            setRegional(rg[0], rg[1] === "on");
            return;
        }
        // "palette-temp:builtin:bluered", "palette-wind:": a palette picked in the options.
        if (what.indexOf("palette-") === 0) {
            var pid = what.slice(what.indexOf(":") + 1);
            if (what.indexOf("palette-temp:") === 0)
                setTempPaletteId(pid);
            else
                setWindPaletteId(pid);
            return;
        }
        // "place-45.9,6.87": the widget's place changed, as from its settings.
        if (what.indexOf("place-") === 0) {
            var ll = what.slice(6).split(",");
            Cfg.of(Plasmoid.id).latitude = +ll[0];
            Cfg.of(Plasmoid.id).longitude = +ll[1];
            return;
        }
        if (what.indexOf("layer-") === 0) {
            var parts = what.split("-");
            setLayer(parts[1], parts[2] === "on");
            return;
        }
        if (what === "click-radar") {
            clickSource("radar", !layerOn("radar"));
            return;
        }
        if (what === "click-satellite") {
            clickSource("satellite", !layerOn("satellite"));
            return;
        }
        if (what === "close") {
            for (var k in popups)
                popups[k].close();
            helpPanel.close();
            return;
        }
        if (what === "radar")
            readRadar();
        if (popups[what])
            popups[what].open();
        if (what === "help")
            helpPanel.open();
    }

    // (The date stood at the top right once, and pushed the legends down.)
    readonly property real legendTop: 0
    // The date at the bottom left, over the map's credits: where it stands
    // from the map's left and bottom, and how far it lifts the badges.
    readonly property real dateLeft: 10 + edgeX
    readonly property real dateBottom: 10 + timeBar.height + creditsLiftShown
    readonly property real dateLift: dateBox.visible ? (dateBox.height + 6) * overlayScale : 0
    // The page blurs the map under the date, as under the column and the bar.
    readonly property var dateRect: dateBox.visible ? [dateLeft, dateBottom, dateBox.width * overlayScale, dateBox.height * overlayScale, dateBox.radius * overlayScale] : [0, 0, 0, 0, 0]
    onDateRectChanged: if (started) call("animSetDateBox", dateRect[0], dateRect[1], dateRect[2], dateRect[3], dateRect[4])
    // The same under the loading box, which fades in and out.
    readonly property var loadRect: loadBox.visible ? [loadBox.x, loadBox.parent.height - loadBox.y - loadBox.height, loadBox.width * overlayScale, loadBox.height * overlayScale, loadBox.radius * overlayScale, loadBox.opacity] : [0, 0, 0, 0, 0, 0]
    onLoadRectChanged: if (started) call("animSetLoadBox", loadRect[0], loadRect[1], loadRect[2], loadRect[3], loadRect[4], loadRect[5])
    // Full screen: what lies over the map (the page's buttons and legends,
    // the date, the badges, the column's head) stands further from the
    // screen's edges, and is drawn larger.
    readonly property real edgeX: fullScreen ? 28 : 0
    readonly property real edgeTop: fullScreen ? 36 : 0
    readonly property real overlayScale: fullScreen ? 1.25 : 1
    // Sent once all three follow fullScreen: read at its change, some are not yet.
    function _sendEdges() { call("animSetEdges", edgeX, edgeTop, overlayScale); }
    onFullScreenChanged: if (started) Qt.callLater(_sendEdges)
    onLegendTopChanged: if (started) call("animSetLegendTop", legendTop)

    // Everything the page needs once the animation has started.
    function _afterStart() {
        var code = [jsCall("animSetStep", Math.round(1500 / speed)), jsCall("animSetMaxFps", maxFps), jsCall("animSetResolution", resolution),
            jsCall("animSetLoop", loop), jsCall("animSetInterpolate", interpolate), jsCall("animSetWindLevel", windLevel), jsCall("setLayerOrder", layerOrder)];
        for (var id in opacities)
            code.push(jsCall("animSetOpacity", id, opacities[id]));
        for (var l in legendsHidden)
            code.push(jsCall("animSetLegend", l, false));
        code.push(jsCall("animSetRightInset", panelInset(panelFolded)), jsCall("animSetBottomInset", bottomInset), jsCall("animSetPanelBlur", panelBlur), jsCall("animSetLegendTop", legendTop), jsCall("animSetDateBox", dateRect[0], dateRect[1], dateRect[2], dateRect[3], dateRect[4]), jsCall("animSetLoadBox", loadRect[0], loadRect[1], loadRect[2], loadRect[3], loadRect[4], loadRect[5]), jsCall("animSetEdges", edgeX, edgeTop, overlayScale), jsCall("setReadoutOver", mapHover.overMap));
        if (Cfg.of(Plasmoid.id).weatherMapLightning === true)
            code.push(jsCall("animSetRadarOption", "lightning", true));
        code.push(jsCall("animSetRadar", !!layersSaved.radar), jsCall("animSetSatellite", !!layersSaved.satellite && layerEnabled("satellite")));
        code.push(jsCall("animSetPreload", preloadIds));
        js(code.join(""));
        pickController.inject();
    }

    // ── Page URL ─────────────────────────────────────────────────────────
    function _pageUrl() {
        var strings = {
            "forecast": i18n("Forecast"),
            "loading": i18n("Loading…"),
            "loadingFrame": i18n("Loading frame…"),
            "loadingFrames": i18n("Loading frames"),
            "noData": i18n("No data"),
            "noRadarData": i18n("No radar data"),
            "noSatData": i18n("No satellite data"),
            "apiError": i18n("API error"),
            "connFailed": i18n("Connection failed"),
            "globe": i18n("Globe"),
            "dayNight": i18n("Day and night"),
            "search": i18nc("@info:tooltip map button and its field", "Search a place"),
            "searchNone": i18nc("@info the place search found nothing", "No place found"),
            "searchFailed": i18nc("@info the place search could not be reached", "Search unavailable"),
            "searchClear": i18nc("@info:tooltip the pin left on a found place", "Remove the pin"),
            "webcams": i18nc("@info:tooltip map button", "Webcams"),
            "webcamAddHint": i18nc("@info:tooltip map button, after Webcams", "right click on the map to add one"),
            "webcam": i18nc("@title a webcam without a name", "Webcam"),
            "webcamOffline": i18nc("@info the webcam's picture did not load", "No picture right now"),
            "webcamSource": i18nc("@action:button opens the webcam's address in the browser", "Open the source"),
            "webcamRemove": i18nc("@action:button removes the user's webcam", "Remove"),
            "webcamAdd": i18nc("@title form on the map", "Add a webcam here"),
            "webcamName": i18nc("@info:placeholder", "Name"),
            "webcamUrl": i18nc("@info:placeholder", "Picture, stream or page address"),
            "webcamAddBtn": i18nc("@action:button adds the webcam", "Add"),
            "webcamScript": i18nc("@option:check", "Use the stream script"),
            "webcamPreviewScript": i18nc("@info", "Played by your stream script: no preview"),
            "webcamControls": i18nc("@option:check", "Show the YouTube controls"),
            "webcamEdit": i18n("Edit this webcam"),
            "webcamEditBtn": i18nc("@action:button changes the user's webcam", "Edit"),
            "webcamSaveBtn": i18nc("@action:button saves the changes to a webcam", "Save"),
            "webcamPreview": i18nc("@info in place of a webcam's picture, before its address is given", "Preview"),
            "webcamPreviewNone": i18nc("@info", "No picture at this address"),
            "webcamPreviewPage": i18nc("@info the webcam's address is a web page", "A page: no preview"),
            "webcamCat": i18nc("@label of a webcam", "Category:"),
            "webcamCatNone": i18nc("@item no webcam category", "None"),
            "webcamCatMore": i18nc("@item adds a webcam category to those chosen", "Add another…"),
            "webcamList": i18nc("@label the file a webcam is saved in", "List:"),
            "webcamListOff": i18nc("@info", "This list is hidden in the settings."),
            "webcamListPart": i18nc("@info", "Some places of this list are hidden in the settings."),
            "webcamListFailed": i18nc("@info", "This list could not be changed"),
            "webcamOnlyVideo": i18nc("@info", "The map only shows video webcams."),
            "webcamOnlyPhoto": i18nc("@info", "The map only shows photo webcams."),
            "webcamShowIt": i18nc("@option:check", "Show this webcam"),
            // As ConfigRadarTab's catNames.
            "webcamCats": [
                ["landscape", i18nc("webcam category", "Landscapes")],
                ["beach", i18nc("webcam category", "Beaches")],
                ["city", i18nc("webcam category", "Cities")],
                ["harbour", i18nc("webcam category", "Harbours")],
                ["lake", i18nc("webcam category", "Lakes")],
                ["ski", i18nc("webcam category", "Ski slopes")],
                ["mountain", i18nc("webcam category", "Mountains")],
                ["volcano", i18nc("webcam category", "Volcanoes")],
                ["unesco", i18nc("webcam category", "UNESCO sites")],
                ["animals", i18nc("webcam category", "Animals")],
                ["christmas", i18nc("webcam category", "Christmas")],
                ["traffic", i18nc("webcam category", "Traffic")],
                ["top", i18nc("webcam category", "Top webcams")],
                ["new", i18nc("webcam category", "New webcams")],
                ["web", i18nc("webcam category", "From the web")]
            ],
            "webcamType": i18nc("@label what a webcam gives", "Type:"),
            "webcamPicture": i18nc("@item a webcam giving pictures", "Picture"),
            "webcamVideoType": i18nc("@item a webcam giving a video", "Video"),
            "webcamBadUrl": i18nc("@info", "The address must start with http:// or https://"),
            "webcamVideoLoading": i18nc("@info over the photo of a webcam, until its video starts", "Loading the video…"),
            "webcamPlay": i18nc("@info:tooltip button over a webcam's video", "Play"),
            "webcamPause": i18nc("@info:tooltip button over a webcam's video", "Pause"),
            "webcamLive": i18nc("@info over a webcam's live video, followed by the date and time", "Live"),
            "webcamNoVideo": i18nc("@info over the photo of a webcam whose video does not play", "No video right now"),
            "webcamKindPhoto": i18nc("@info:tooltip half of a button, showing or hiding the photo webcams on the map", "Photo webcams"),
            "webcamKindVideo": i18nc("@info:tooltip half of a button, showing or hiding the video webcams on the map", "Video webcams"),
            "webcamPhotoMode": i18nc("@info:tooltip button showing the photo of a webcam that also has a video", "Photo"),
            "webcamVideoMode": i18nc("@info:tooltip button showing the video of a webcam that also has a photo", "Video"),
            "webcamVideo": i18nc("@info after the name of a webcam that gives a video", "video"),
            "webcamEnlarge": i18nc("@info:tooltip on a webcam's picture", "Enlarge"),
            "cancel": i18n("Cancel"),
            "isobars": i18n("Isobars"),
            "zoomIn": i18n("Zoom in"),
            "zoomOut": i18n("Zoom out"),
            "windUnitLabel": radarRoot.windUnitLabel,
            "dirN": i18n("N"),
            "dirNE": i18n("NE"),
            "dirE": i18n("E"),
            "dirSE": i18n("SE"),
            "dirS": i18n("S"),
            "dirSW": i18n("SW"),
            "dirW": i18n("W"),
            "dirNW": i18n("NW"),
            "precip_rain": i18n("Rain"),
            "precip_snow": i18n("Snow"),
            "precip_wet_snow": i18n("Wet snow"),
            "precip_mix": i18n("Rain and snow"),
            "precip_freezing_rain": i18n("Freezing rain"),
            "precip_freezing_drizzle": i18n("Freezing drizzle"),
            "precip_ice_pellets": i18n("Ice pellets"),
            "precipDry": i18nc("@label no precipitation at that place", "Dry"),
            "radarPrecipLight": i18nc("@label radar echo at the map pointer, under 2.5 mm/h, rain and snow not told apart", "Light precipitation"),
            "radarPrecipModerate": i18nc("@label radar echo at the map pointer, 2.5 to 10 mm/h, rain and snow not told apart", "Moderate precipitation"),
            "radarPrecipHeavy": i18nc("@label radar echo at the map pointer, 10 to 50 mm/h, rain and snow not told apart", "Heavy precipitation"),
            "radarPrecipViolent": i18nc("@label radar echo at the map pointer, over 50 mm/h, rain and snow not told apart", "Violent precipitation"),
            "radarRainLight": i18nc("@label radar echo at the map pointer, under 2.5 mm/h", "Light rain"),
            "radarRainModerate": i18nc("@label radar echo at the map pointer, 2.5 to 10 mm/h", "Moderate rain"),
            "radarRainHeavy": i18nc("@label radar echo at the map pointer, 10 to 50 mm/h", "Heavy rain"),
            "radarRainViolent": i18nc("@label radar echo at the map pointer, over 50 mm/h", "Violent rain"),
            "radarSnowLight": i18nc("@label radar echo at the map pointer, under 1 mm/h of water", "Light snow"),
            "radarSnowModerate": i18nc("@label radar echo at the map pointer, 1 to 4 mm/h of water", "Moderate snow"),
            "radarSnowHeavy": i18nc("@label radar echo at the map pointer, over 4 mm/h of water", "Heavy snow"),
            "cloudReadout": i18nc("@label cloud cover at the map pointer", "Clouds: %1"),
            "cloud_total": i18nc("@label total cloud cover", "Total"),
            "cloud_high": i18nc("@item cloud level", "High"),
            "cloud_mid": i18nc("@item cloud level", "Mid"),
            "cloud_low": i18nc("@item cloud level", "Low"),
            "humidity": i18n("Humidity"),
            "dewpoint": i18n("Dew point"),
            "aqDust": i18n("Dust")
        };
        // The live wind and temperature stay off (wind=0, temp=0): the
        // animation draws its own.
        var params = [
            ["lat", lat], ["lon", lon], ["zoom", initialZoom], ["layer", "radar"], ["color", colorScheme], ["arrows", arrowsOn ? 1 : 0],
            ["wind", 0], ["windlevel", windLevel], ["windfps", windRate[0]], ["windmaxfps", windRate[1]], ["windwidth", windLineWidth],
            ["proj", projection], ["night", dayNight ? 1 : 0], ["webcams", webcamsOn ? 1 : 0], ["myoff", myWebcamsState], ["camsoff", webcamSourcesOff], ["camkinds", webcamKinds], ["camlists", webcamLists], ["camtargets", webcamTargets], ["camscript", streamScript !== "" ? 1 : 0], ["glow", glow], ["nightdepth", nightDepth], ["prepare", prepareMode],
            ["windpalette", windPalette], ["winddensity", windDensity], ["temp", 0], ["temppalette", tempPalette],
            ["tempopacity", tempOpacity], ["tempstep", tempStep], ["tempunit", tempUnit], ["lines", mapLinesOn ? 1 : 0], ["lineswidth", mapLinesWidth], ["cities", mapCitiesOn ? 1 : 0], ["search", mapSearchOn ? 1 : 0], ["scale", mapScale], ["sky", globeSkyOn ? 1 : 0], ["lights", nightLights], ["lightsdensity", nightLightsDensity], ["rim", rimGlow], ["moondist", moonCustom ? moonDistance : moonDrawnDistance], ["moonsize", moonCustom ? moonSize : moonDrawnSize],
            ["windunit", windUnit], ["cells", activeCells], ["alerts", alertsOn ? 1 : 0], ["smooth", smoothOn ? 1 : 0],
            ["snow", snowOn ? 1 : 0], ["format", tileFormat], ["tilesize", tileSizeChoice], ["theme", mapTheme], ["server", serverUrl],
            ["hour12", is24h ? 0 : 1], ["dtfmt", weatherRoot ? weatherRoot.dateTimeSpec : ""], ["locale", Qt.locale().name.replace("_", "-")],
            ["strings", JSON.stringify(strings)], ["bg", radarRoot._bgOverride !== "" ? radarRoot._bgOverride : mapBackground], ["bglist", backgroundChoices.toJson()],
            ["font", Kirigami.Theme.defaultFont.family || ""],
            // IndexedDB: emptied when this time is new to it, and its room in MB
            // (in memory, without a disk cache: small).
            ["cacheclear", _lastCleared()],
            ["storemax", memoryOnly ? 100 : Math.floor((Cfg.of(Plasmoid.id).weatherMapCacheActiveMB || 0) * 0.45)]
        ];
        return Qt.resolvedUrl("web/librewxr-map.html") + "?" + params.map(function (kv) { return kv[0] + "=" + encodeURIComponent(kv[1]); }).join("&");
    }

    // Last url handed to the view; compared as built here, since webView.url
    // comes back normalised by QUrl.
    property string _lastPageUrl: ""

    function _loadPage(reason) {
        // No navigation while the cache empties (QtWebEngine's rule): the
        // load runs when it is done.
        if (radarRoot._cacheClearing) {
            radarRoot._loadAfterClear = true;
            Dbg.log("Weather Map", "page load (" + reason + ") held until the cache is emptied");
            return;
        }
        var url = _pageUrl();
        // The coalesced timer only follows changes of the page parameters.
        // Opening the tab also asks for a load (FullView -> reload()) within
        // the timer's window: when the page already holds this exact url,
        // loading it a second time only made the map show up twice in a row.
        if (reason === "coalesced" && url === radarRoot._lastPageUrl) {
            Dbg.log("Weather Map", "coalesced load skipped: page already at this url");
            return;
        }
        radarRoot._lastPageUrl = url;
        Dbg.log("Weather Map", "loading page (" + reason + "); lat=", radarRoot.lat, "lon=", radarRoot.lon, "theme=", radarRoot.mapTheme);
        // Assigning an unchanged url is not guaranteed to navigate - force a
        // real reload in that case (e.g. the header Refresh button).
        if (webView.url.toString() === url)
            webView.reload();
        else
            webView.url = url;
    }

    // A new place while the map plays: the page moves there, nothing is
    // reloaded (a reload showed the viewer's own radar a moment and the
    // time line started over). Before that, a load as for any parameter.
    function _placeChanged() {
        if (started)
            homeTimer.restart();
        else
            pageLoadTimer.restart();
    }
    Timer {
        id: homeTimer
        interval: 150
        onTriggered: {
            radarRoot.call("setHome", radarRoot.lat, radarRoot.lon);
            // The page holds this place now: a later load request with
            // the same parameters is not needed.
            radarRoot._lastPageUrl = radarRoot._pageUrl();
        }
    }

    // Coalesce page loads: at creation lat and lon arrive one after the
    // other (0 → lat → lat+lon), which used to trigger three page loads in a
    // row - each one a fresh window for compositing glitches.
    Timer {
        id: pageLoadTimer
        interval: 150
        repeat: false
        onTriggered: radarRoot._loadPage("coalesced")
    }

    // The map comes a little after the page: ask until the animation takes,
    // for 15 s at most (a page without WebGL cannot animate); the page says
    // "wait" while its map loads its style, which does not count against the
    // 15 s - but it does not wait for ever either: the page answers "wait"
    // until MapLibre's first 'load', and a base-map host that never answers
    // (blocked, filtered, slow DNS, rejecting a file:// page) kept the map
    // blank for good, with no message, since nothing reloads a page kept
    // loaded. Only the time the map is on screen counts (a hidden page may
    // get no frames at all), see _styleStalled().
    Timer {
        id: startTimer
        property int tries: 0
        // Consecutive "wait" answers given while the map was shown.
        property int waits: 0
        interval: 500
        repeat: true
        onTriggered: {
            // The plain build has no animation to start.
            if (radarRoot.classicPage) {
                stop();
                return;
            }
            if (++tries > 30) {
                stop();
                radarRoot.startFailed = true;
                Dbg.warn("Weather Map", "the animation did not start");
                return;
            }
            var layers = {};
            radarRoot.animLayerIds.forEach(function (id) { layers[id] = !!radarRoot.layersSaved[id] && radarRoot.layerEnabled(id); });
            var gen = radarRoot._pageGen;
            webView.runJavaScript(radarRoot._layerChoices());
            radarRoot.ask("window.animStart ? window.animStart(" + radarRoot.pastH + ", " + radarRoot.futureH + ", " + JSON.stringify(layers) + ") : false", function (ok) {
                // An answer from a page that has been replaced since.
                if (gen !== radarRoot._pageGen)
                    return;
                if (ok === "wait") {
                    startTimer.tries = 0;
                    if (radarRoot.shown && ++startTimer.waits >= radarRoot._styleWaitLimit)
                        radarRoot._styleStalled();
                } else {
                    startTimer.waits = 0;
                }
                if (ok !== true || radarRoot.started)
                    return;
                radarRoot.started = true;
                startTimer.stop();
                radarRoot._afterStart();
            });
        }
    }

    // ── Style watchdog ───────────────────────────────────────────────────
    // "Wait" answers (500 ms apart, map on screen) before the base map is
    // given up: 30 = 15 s, far more than a style needs on a working network.
    readonly property int _styleWaitLimit: 30
    // Counts the pages loaded, to tell a late answer of an old one.
    property int _pageGen: 0
    // A background that replaces the chosen one for this page only, after
    // the chosen one stalled. Never written to the settings.
    property string _bgOverride: ""
    // Even the fallback did not load: the map says so, with a Retry.
    property bool styleStalled: false

    /** A background on another host than the one that stalled: OpenFreeMap
        for the OSM ones (and the "auto" dark map), OSM for OpenFreeMap. */
    function _fallbackBackground() {
        var cur = radarRoot._bgOverride !== "" ? radarRoot._bgOverride : radarRoot.mapBackground;
        var dark = radarRoot.mapTheme === "dark";
        if (cur === "auto")
            cur = dark ? "osm-eclipse" : "openfreemap-liberty-relief";
        if (cur.indexOf("openfreemap") === 0)
            return dark ? "osm-eclipse" : "osm-standard";
        return dark ? "openfreemap-dark" : "openfreemap-positron";
    }

    function _styleStalled() {
        startTimer.waits = 0;
        if (radarRoot._bgOverride === "") {
            var fb = radarRoot._fallbackBackground();
            Dbg.warn("Weather Map", "the base map did not load in " + (radarRoot._styleWaitLimit * startTimer.interval / 1000) + " s (background=" + radarRoot.mapBackground + "); trying " + fb + " for this page");
            radarRoot._bgOverride = fb;
            radarRoot._loadPage("base map stalled");
            return;
        }
        startTimer.stop();
        radarRoot.styleStalled = true;
        Dbg.warn("Weather Map", "the fallback base map (" + radarRoot._bgOverride + ") did not load either; giving up until Retry");
    }

    /** The Retry of the message: the chosen background again. */
    function retryMap() {
        radarRoot._bgOverride = "";
        radarRoot.styleStalled = false;
        radarRoot._loadPage("retry after a stalled base map");
    }

    // What the page shows, ten times a second while it can be seen. A text
    // read as before (paused, everything loaded) changes nothing.
    Timer {
        interval: 100
        repeat: true
        running: radarRoot.started && radarRoot.shown
        onTriggered: radarRoot.ask("JSON.stringify(window.animState())", function (s) {
            if (!s)
                return;
            // Paused with everything loaded the text stays the same, also
            // when the clock has moved on (after a sleep): looked at anyway.
            if (s === radarRoot._stateText) {
                radarRoot._rollIfStale(false);
                return;
            }
            var st = JSON.parse(s);
            if (!st)
                return;
            radarRoot._stateText = s;
            radarRoot._keep("frameTimes", st.times);
            radarRoot._keep("frameReady", st.ready);
            radarRoot._keep("frameFailed", st.failed);
            radarRoot._keep("frameBounds", st.bounds || null);
            radarRoot._keep("loadProgress", st.progress || {});
            radarRoot.nowIndex = st.now;
            var on = Object.assign({ radar: !!(st.radar && st.radar.on), satellite: !!(st.satellite && st.satellite.on) }, st.layers);
            // A colored layer switched on switches the others off in the
            // page: the layers kept follow, outside a solo.
            if (radarRoot._keep("layersOn", on) && !radarRoot.solo)
                radarRoot._saveLayers("", false);
            radarRoot.animState = st;
            radarRoot._rollIfStale(false);
            if (st.time !== null) {
                radarRoot.shownTime = st.time;
                radarRoot.shownNow = st.times[st.now];
            }
        })
    }

    // Space plays or pauses, the arrows step as the -/+ buttons, Page Up and Page Down
    // (or Ctrl and an arrow) go to the previous or next picture from the
    // forecast file. Only while the map can be seen: the shortcuts belong
    // to the whole popup.
    readonly property bool keysOn: started && shown && !camViewer && camPage === ""
    // The same keys go through a webcam's past pictures while it is shown in large.
    readonly property bool camKeysOn: started && shown && camViewer && camPage === ""
    // The same keys from the page (window.animKeyFor): "play", "step:1",
    // "file:-1", "layer:wind", "loop", "now", "speed:1", "zoom:-1".
    function pageKey(k) {
        if (!keysOn)
            return;
        if (k === "play")
            toggle();
        else if (k.indexOf("step:") === 0)
            call("animStepButton", +k.slice(5));
        else if (k.indexOf("file:") === 0)
            call("animStepFile", +k.slice(5));
        else if (k.indexOf("end:") === 0)
            call("animToEnd", +k.slice(4));
        else if (k.indexOf("layer:") === 0)
            keyLayer(k.slice(6));
        else if (k === "loop")
            setLoop(!loop);
        else if (k === "now")
            keyNow();
        else if (k.indexOf("speed:") === 0)
            stepSpeed(+k.slice(6));
        else if (k.indexOf("zoom:") === 0)
            zoomBy(+k.slice(5));
        else if (k === "fullscreen")
            setFullScreen(!fullScreen);
    }
    // One letter per layer, the same in every language: it switches the
    // layer on or off as a click on its icon does. Shown in the icons' tips.
    readonly property var layerKeys: ({ radar: "R", satellite: "S", wind: "V", temperature: "T", precipitation: "P",
        clouds: "N", pressure: "B", isobars: "I", humidity: "H", dewpoint: "D", airquality: "A" })
    function keyLayer(id) {
        if (layerEnabled(id))
            toggleLayer(id, !layerOn(id));
    }
    // A layer switched from its icon or its key: the radar and the
    // satellite may change a solo.
    function toggleLayer(id, on) {
        if (id === "radar" || id === "satellite")
            clickSource(id, on);
        else
            setLayer(id, on);
    }
    // + and -: the next or previous speed, round x1, x2, x3 like the click.
    function stepSpeed(d) {
        setSpeed((speed - 1 + d + 3) % 3 + 1);
    }
    // Ctrl and + or -: the map's zoom, as its buttons.
    function zoomBy(d) {
        call("animZoom", d);
    }
    // Back to now: the step of now, or with the radar on its last observed
    // image (window.animShowNow).
    function showNow() {
        if (count <= 0)
            return;
        // The time line first brought to the clock if it is behind
        // (animShowNow pauses: the play stopped first, on the old range).
        if (animState && animState.playing && ConfigUtils.timeLineStale(animState.times, animState.now, Date.now()))
            call("animPlay", false);
        _rollIfStale(true);
        call("animShowNow");
    }
    function keyNow() {
        showNow();
    }
    // Back from a sleep: QML timers stand still while the computer sleeps
    // and the clock does not, so a tick much later than asked is a wake.
    // The page drops its socket that may be dead and reads the radar again;
    // the time line comes to now a moment later, once the images are known.
    Timer {
        property real last: Date.now()
        interval: 30000
        repeat: true
        running: true
        onTriggered: {
            var t = Date.now(), woke = t - last > 5 * 60e3;
            last = t;
            if (!woke || !radarRoot.started)
                return;
            Dbg.log("Weather Map", "back from a sleep: radar read again");
            radarRoot.call("animWake");
            var st = radarRoot.animState;
            wakeRollTimer.radarLast = st && st.radar ? st.radar.last : null;
            wakeRollTimer.tries = 0;
            wakeRollTimer.restart();
        }
    }
    // The time line rolled on once the new catalog is in (a range of the
    // radar or satellite ends on its last image), or after a minute. The
    // state is read here: the popup may be closed, its reading stopped.
    Timer {
        id: wakeRollTimer
        property var radarLast: null
        property int tries: 0
        interval: 4000
        repeat: true
        onTriggered: {
            if (!radarRoot.started) {
                stop();
                return;
            }
            var last = ++tries >= 15;
            radarRoot.ask("JSON.stringify(window.animState())", function (s) {
                if (!wakeRollTimer.running)
                    return;
                var st = null;
                try {
                    st = s ? JSON.parse(s) : null;
                } catch (e) {}
                var fresh = !!st && !!st.radar && st.radar.last !== wakeRollTimer.radarLast;
                if (!last && radarRoot.rangeKind && !fresh)
                    return;
                wakeRollTimer.stop();
                if (st)
                    radarRoot.animState = st;
                radarRoot._rollRange();
            });
        }
    }
    // The keyboard to the map's own keys (Ctrl, the shortcuts), unless the
    // page or a text field has it.
    function takeKeys() {
        var af = radarRoot.Window.activeFocusItem;
        if (webView.activeFocus || keyCatcher.activeFocus)
            return;
        if (af && af.cursorPosition !== undefined)
            return;
        keyCatcher.forceActiveFocus();
    }

    // ── Full screen ──────────────────────────────────────────────────────
    // The whole tab (map, column, time bar, help, keys) moves into a window
    // of its own, on the widget's screen, and back: the page stays loaded.
    property bool fullScreen: false
    // The page's place search has the keyboard: Esc closes it first.
    property bool searchTyping: false
    function setFullScreen(on) {
        if (on === fullScreen)
            return;
        if (on) {
            var w = radarRoot.Window.window;
            if (w && w.screen)
                fsWindow.screen = w.screen;
            fullScreen = true;
            if (weatherRoot)
                weatherRoot.mapFullScreen = true;
            fsWindow.showFullScreen();
            fsWindow.requestActivate();
        } else {
            fullScreen = false;
            if (weatherRoot)
                weatherRoot.mapFullScreen = false;
            fsWindow.hide();
            // The popup closed when the window took the focus: open it again.
            if (weatherRoot && weatherRoot.expanded === false)
                weatherRoot.expanded = true;
        }
        keyCatcher.forceActiveFocus();
        repaintNudgeTimer.restart();
    }
    Window {
        id: fsWindow
        title: i18n("Weather Map")
        color: radarRoot.isDark ? "#0f1117" : "#f0f2f5"
        onClosing: radarRoot.setFullScreen(false)
    }

    Item {
    id: tabContent
    parent: radarRoot.fullScreen ? fsWindow.contentItem : radarRoot
    anchors.fill: parent

    Shortcut { sequence: "F11"; enabled: radarRoot.started && radarRoot.visible; onActivated: radarRoot.setFullScreen(!radarRoot.fullScreen) }
    Shortcut { sequence: "Escape"; enabled: radarRoot.fullScreen && !helpPanel.opened && !pickController.open && !radarRoot.camViewer && radarRoot.camPage === "" && !radarRoot.searchTyping; onActivated: radarRoot.setFullScreen(false) }
    Shortcut { sequence: "Escape"; enabled: radarRoot.camPage !== "" && !helpPanel.opened; onActivated: radarRoot.camPage = "" }
    Shortcut { sequence: "Escape"; enabled: radarRoot.camKeysOn && !helpPanel.opened; onActivated: radarRoot.camAct("close") }
    Shortcut { sequence: "Space"; enabled: radarRoot.camKeysOn; onActivated: radarRoot.camAct("play") }
    Shortcut { sequence: "Left"; enabled: radarRoot.camKeysOn; onActivated: radarRoot.camAct("step", -1) }
    Shortcut { sequence: "Right"; enabled: radarRoot.camKeysOn; onActivated: radarRoot.camAct("step", 1) }
    Shortcut { sequence: "Home"; enabled: radarRoot.camKeysOn; onActivated: radarRoot.camAct("end", -1) }
    Shortcut { sequence: "End"; enabled: radarRoot.camKeysOn; onActivated: radarRoot.camAct("end", 1) }
    Shortcut { sequence: "Space"; enabled: radarRoot.keysOn; onActivated: radarRoot.toggle() }
    Shortcut { sequence: "Left"; enabled: radarRoot.keysOn; onActivated: radarRoot.call("animStepButton", -1) }
    Shortcut { sequence: "Right"; enabled: radarRoot.keysOn; onActivated: radarRoot.call("animStepButton", 1) }
    Shortcut { sequences: [StandardKey.MoveToPreviousPage, "Ctrl+Left"]; enabled: radarRoot.keysOn; onActivated: radarRoot.call("animStepFile", -1) }
    Shortcut { sequences: [StandardKey.MoveToNextPage, "Ctrl+Right"]; enabled: radarRoot.keysOn; onActivated: radarRoot.call("animStepFile", 1) }
    Shortcut { sequence: "Home"; enabled: radarRoot.keysOn; onActivated: radarRoot.call("animToEnd", -1) }
    Shortcut { sequence: "End"; enabled: radarRoot.keysOn; onActivated: radarRoot.call("animToEnd", 1) }
    Shortcut { sequence: "Escape"; enabled: helpPanel.opened; onActivated: helpPanel.close() }
    Shortcut { sequence: "Escape"; enabled: pickController.open && radarRoot.shown && !helpPanel.opened && !radarRoot.camViewer && !radarRoot.searchTyping; onActivated: pickController.close() }
    Instantiator {
        model: Object.keys(radarRoot.layerKeys)
        delegate: Shortcut {
            required property string modelData
            sequence: radarRoot.layerKeys[modelData]
            enabled: radarRoot.keysOn
            onActivated: radarRoot.keyLayer(modelData)
        }
    }
    Shortcut { sequence: "L"; enabled: radarRoot.keysOn; onActivated: radarRoot.setLoop(!radarRoot.loop) }
    // 0 and + need Shift on some layouts (AZERTY): both forms.
    Shortcut { sequences: ["0", "Shift+0"]; enabled: radarRoot.keysOn; onActivated: radarRoot.keyNow() }
    Shortcut { sequences: ["+", "Shift++"]; enabled: radarRoot.keysOn; onActivated: radarRoot.stepSpeed(1) }
    Shortcut { sequence: "-"; enabled: radarRoot.keysOn; onActivated: radarRoot.stepSpeed(-1) }
    Shortcut { sequences: ["Ctrl++", "Ctrl+Shift++", "Ctrl+="]; enabled: radarRoot.keysOn; onActivated: radarRoot.zoomBy(1) }
    Shortcut { sequence: "Ctrl+-"; enabled: radarRoot.keysOn; onActivated: radarRoot.zoomBy(-1) }

    // ── Main layout ──────────────────────────────────────────────────────
    ColumnLayout {
        id: keyCatcher
        anchors.fill: parent
        spacing: 0
        // Ctrl while the keyboard is on the QML side: the page gets no key
        // then, so tell it (the readout under the pointer, and its cross).
        focus: true
        Keys.onPressed: function (event) {
            if (event.key === Qt.Key_Control && !event.isAutoRepeat) {
                radarRoot.ctrlDown = true;
                radarRoot.call("setReadout", true);
            }
        }
        // The keyboard gone with Ctrl held: its release will not come here.
        onActiveFocusChanged: if (!activeFocus && radarRoot.ctrlDown) {
            radarRoot.ctrlDown = false;
            radarRoot.call("setReadout", false);
        }
        Keys.onReleased: function (event) {
            if (event.key === Qt.Key_Control && !event.isAutoRepeat) {
                radarRoot.ctrlDown = false;
                radarRoot.call("setReadout", false);
            }
        }

        // The map takes the whole tab; the layer column and the time bar
        // float over it, see-through.
        Item {
            id: mapStage
            Layout.fillWidth: true
            Layout.fillHeight: true

            Item {
                id: mapArea
                anchors.fill: parent

                // Whether the pointer is over the map left uncovered by the
                // column and the time bar, told to the page on every change,
                // Ctrl or not, so it is right the moment Ctrl goes down. On
                // the page's own parent: an ancestor keeps the hover while
                // its children take it, where an item laid over the page took
                // it from the page. The column and the bar lie over this item,
                // so the pointer leaves it for them; the margins cover their
                // see-through parts, where it still gets the moves.
                HoverHandler {
                    id: mapHover
                    readonly property bool overMap: hovered
                        && point.position.x < mapArea.width - layerPanel.width
                        && point.position.y < mapArea.height - timeBar.height
                    onOverMapChanged: radarRoot.call("setReadoutOver", overMap)
                    // The keyboard to the map as the pointer comes over it,
                    // when it is elsewhere (the desktop, another widget): Ctrl
                    // reached nothing otherwise until the pointer moved. Not
                    // from the page or a text field.
                    onHoveredChanged: if (hovered) radarRoot.takeKeys()
                }

                WebEngineView {
                    id: webView
                    anchors.fill: parent
                    // 1 px nudge to force Chromium recompositing after popup reopen
                    anchors.bottomMargin: radarRoot._repaintNudge
                    // Match the page's --bg so the uninitialized web surface does not flash white
                    backgroundColor: radarRoot.isDark ? "#0f1117" : "#f0f2f5"
                    // Chromium resizes the page asynchronously; while it catches up
                    // it composites the stale old-size texture, which would otherwise
                    // paint past the view's bounds.
                    clip: true

                    settings.javascriptEnabled: true
                    settings.localContentCanAccessRemoteUrls: true
                    settings.localContentCanAccessFileUrls: true

                    // Prevent popups / navigation away from our page
                    onNewWindowRequested: function (req) {
                        Qt.openUrlExternally(req.requestedUrl);
                    }

                    // Disable the native Chromium context menu (Back/Forward/Reload/Save page/View source).
                    // Reload is handled by the header Refresh button instead, for a consistent UI.
                    onContextMenuRequested: function (request) {
                        request.accepted = true;
                    }

                    Component.onCompleted: pageLoadTimer.restart()

                    onJavaScriptConsoleMessage: function (level, message, lineNumber, sourceID) {
                        if (message.indexOf("[answer] ") === 0) {
                            radarRoot._answered(message.slice(9));
                        } else if (message === "[keys] escape") {
                            if (helpPanel.opened)
                                helpPanel.close();
                            else if (pickController.open)
                                pickController.close();
                            else if (radarRoot.fullScreen)
                                radarRoot.setFullScreen(false);
                        } else if (message.indexOf("[keys] ") === 0) {
                            // The shortcuts above, while the page has the keyboard.
                            radarRoot.pageKey(message.slice(7));
                        } else if (message.indexOf("[pick] ") === 0) {
                            pickController.message(message.slice(7));
                        } else if (message.indexOf("[ui] ") === 0) {
                            radarRoot.testUi(message.slice(5));
                        } else if (message.indexOf("[search] typing:") === 0) {
                            radarRoot.searchTyping = message.slice(16) === "1";
                        } else if (message.indexOf("[search] get:") === 0) {
                            var get = message.slice(13), sp = get.indexOf(" ");
                            radarRoot.searchPlaces(Number(get.slice(0, sp)), get.slice(sp + 1));
                        } else if (message.indexOf("[readout] ctrl:") === 0) {
                            radarRoot.ctrlDown = message.slice(15) === "1";
                        } else if (message.indexOf("[camhist] ") === 0) {
                            try {
                                radarRoot.camHist = JSON.parse(message.slice(10));
                            } catch (e) {
                                radarRoot.camHist = null;
                            }
                        } else if (message.indexOf("[webcam-page] ") === 0) {
                            radarRoot.readWebcamPage(message.slice(14));
                        } else if (message.indexOf("[cam-page] ") === 0) {
                            // { page, controls, script, name }
                            try {
                                var camAt = JSON.parse(message.slice(11));
                                if (/^https?:\/\//i.test(camAt.page)) {
                                    radarRoot.camControls = camAt.controls !== false;
                                    radarRoot.camScript = camAt.script === true;
                                    radarRoot.camTitle = String(camAt.name || "");
                                    radarRoot.camPage = camAt.page;
                                }
                            } catch (e) {}
                        } else if (message.indexOf("[cam-stream] ") === 0) {
                            var streamPage = message.slice(13);
                            radarRoot.camStreamInPopup = streamPage !== "";
                            if (streamPage !== "")
                                radarRoot.askStream(streamPage);
                            else
                                radarRoot.dropUnseenStream();
                        } else if (message.indexOf("[camop] ") === 0) {
                            // A camera of a list of My webcams added, changed or removed.
                            try {
                                radarRoot.changeList(JSON.parse(message.slice(8)));
                            } catch (e) {
                                radarRoot.call("webcamSaved", false);
                            }
                        } else if (message.indexOf("[camshow] ") === 0) {
                            radarRoot.showUrl = message.slice(10);
                        } else if (message.indexOf("[webcams] ") === 0) {
                            // The user's webcams, after one was added or removed on the map.
                            var mine = radarRoot.camList(message.slice(10));
                            if (mine)
                                radarRoot.saveMyCams(mine);
                        } else if (message.indexOf("[credits] ") === 0) {
                            var cr = message.slice(10).split(" ").map(Number);
                            radarRoot.creditsRect = cr.length === 5 ? cr.slice(1) : null;
                            radarRoot.creditsOpen = cr[0] === 1;
                        } else if (level === WebEngineView.ErrorMessageLevel) {
                            // The page's own errors (a module that did not load,
                            // a style that failed...) were silent here: always
                            // printed, they say why a map stays blank.
                            Dbg.warn("Weather Map page error", message, "(line", lineNumber + ")", Dbg.shortUrl(sourceID));
                        } else {
                            Dbg.log("Weather Map page console", message, "(line", lineNumber + ")");
                        }
                    }

                    onLoadingChanged: function (loadRequest) {
                        Dbg.log("Weather Map", "loading changed:", "status=", loadRequest.status, "url=", Dbg.shortUrl(loadRequest.url), "errorCode=", loadRequest.errorCode, "error=", loadRequest.errorString);
                        if (loadRequest.status === WebEngineView.LoadStartedStatus) {
                            // A new page: the animation starts again on it.
                            startTimer.stop();
                            startTimer.waits = 0;
                            radarRoot._pageGen++;
                            radarRoot._asked = {};
                            radarRoot.styleStalled = false;
                            radarRoot.started = false;
                            radarRoot.startFailed = false;
                            pickController.reset();
                            radarRoot.classicNoteClosed = false;
                            radarRoot.animState = null;
                            radarRoot._stateText = "";
                            radarRoot.layersOn = {};
                            radarRoot.solo = "";
                            radarRoot.soloSaved = null;
                            radarRoot.rangeKind = "";
                            radarRoot._kindPending = radarRoot.savedRangeKind !== "";
                            radarRoot.stepH = 3;
                            radarRoot.pastH = radarRoot.savedPastH;
                            radarRoot.futureH = radarRoot.savedFutureH;
                        } else if (loadRequest.status === WebEngineView.LoadSucceededStatus) {
                            viewportFixTimer.restart();
                            // mapTheme can still flip while the page is loading: Kirigami
                            // reports a different background color early in startup, and
                            // the component is rebuilt every time the popup reopens. Those
                            // setTheme calls land on a page that does not exist yet and are
                            // lost; re-assert it here. No-op when they already match.
                            radarRoot.call("setTheme", radarRoot.mapTheme);
                            // Read from the file while the page was loading (too long for its address).
                            radarRoot.call("setUserWebcams", radarRoot.userWebcams);
                            startTimer.tries = 0;
                            if (!radarRoot.classicPage)
                                startTimer.restart();
                        }
                    }

                    // After a (re)load, the map may size itself against a stale
                    // viewport, glitching it until it is panned. Recalculate
                    // once the page has settled, and nudge the Chromium surface.
                    Timer {
                        id: viewportFixTimer
                        interval: 300
                        repeat: false
                        onTriggered: {
                            radarRoot.call("fixViewport");
                            repaintNudgeTimer.restart();
                            viewportFixLateTimer.restart();
                        }
                    }
                    // Second pass: base tiles can finish loading well after
                    // LoadSucceeded, re-exposing the compositing artifact.
                    Timer {
                        id: viewportFixLateTimer
                        interval: 1500
                        repeat: false
                        onTriggered: {
                            radarRoot.call("fixViewport");
                            repaintNudgeTimer.restart();
                        }
                    }

                    onRenderProcessTerminated: function (terminationStatus, exitCode) {
                        Dbg.warn("Weather Map", "render process terminated:", "status=", terminationStatus, "exitCode=", exitCode);
                    }

                    onTitleChanged: {
                        if (title.indexOf("ready:") === 0) {
                            if (parseInt(title.substring(6)) === radarRoot._readyToken && radarRoot._readyCallback) {
                                var cb = radarRoot._readyCallback;
                                radarRoot._readyCallback = null;
                                cb();
                            }
                        } else if (title.indexOf("zoom:") === 0) {
                            var z = parseInt(title.substring(5));
                            if (!isNaN(z) && z !== Cfg.of(Plasmoid.id).radarZoom)
                                Cfg.of(Plasmoid.id).radarZoom = z;
                        } else if (title.indexOf("proj:") === 0) {
                            // Switched with the globe button: the page already shows it.
                            var proj = title.substring(5) === "globe" ? "globe" : "flat";
                            if (proj !== Cfg.of(Plasmoid.id).librewxrProjection)
                                Cfg.of(Plasmoid.id).librewxrProjection = proj;
                        } else if (title.indexOf("night:") === 0) {
                            // Switched with the day and night button: the page already shows it.
                            var night = title.substring(6) === "1";
                            if (night !== (Cfg.of(Plasmoid.id).librewxrDayNight !== false))
                                Cfg.of(Plasmoid.id).librewxrDayNight = night;
                        } else if (title.indexOf("camview:") === 0) {
                            // The large webcam picture opened or closed on the page.
                            radarRoot.camViewer = title.substring(8) === "1";
                            if (!radarRoot.camViewer)
                                radarRoot.camHist = null;
                        } else if (title.indexOf("cams:") === 0) {
                            // Switched with the webcam button: the page already shows it.
                            var parts = title.substring(5).split(":");
                            var cams = parts[0] === "1", kinds = parts[1] || "";
                            if (cams !== radarRoot.webcamsOn)
                                Cfg.of(Plasmoid.id).librewxrWebcams = cams;
                            if (kinds !== radarRoot.webcamKinds)
                                Cfg.of(Plasmoid.id).librewxrWebcamKinds = kinds;
                        } else if (title.indexOf("bg:") === 0) {
                            // Picked from the in-map picker: the page already swapped
                            // its tiles, so persist the choice without reloading.
                            var bg = title.substring(3);
                            if (bg.length > 0 && bg !== Cfg.of(Plasmoid.id).mapBackground) {
                                radarRoot._backgroundFromMap = true;
                                Cfg.of(Plasmoid.id).mapBackground = bg;
                            }
                        }
                    }

                    // Reload on location/server change (coalesced); the rest
                    // changes live, without a reload.
                    Connections {
                        target: radarRoot
                        function onLatChanged() {
                            radarRoot._placeChanged();
                        }
                        function onLonChanged() {
                            radarRoot._placeChanged();
                        }
                        function onServerUrlChanged() {
                            pageLoadTimer.restart();
                        }
                        function onPrepareModeChanged() {
                            pageLoadTimer.restart();
                        }
                        function onMapThemeChanged() {
                            Dbg.log("Weather Map", "Plasma theme changed; mapTheme=", radarRoot.mapTheme);
                            radarRoot.call("setTheme", radarRoot.mapTheme);
                        }
                        function onWindRateChanged() {
                            radarRoot.call("setWindRate", radarRoot.windRate[0], radarRoot.windRate[1]);
                        }
                        function onWindLineWidthChanged() {
                            radarRoot.call("setWindWidth", radarRoot.windLineWidth);
                        }
                        function onWindDensityChanged() {
                            radarRoot.call("setWindDensity", radarRoot.windDensity);
                        }
                        function onWindPaletteChanged() {
                            radarRoot.call("setWindPalette", radarRoot.windPalette);
                        }
                        function onTempPaletteChanged() {
                            radarRoot.call("setTempPalette", radarRoot.tempPalette);
                        }
                        function onTempOpacityChanged() {
                            radarRoot.call("setTempOpacity", radarRoot.tempOpacity);
                        }
                        function onTempStepChanged() {
                            radarRoot.call("setTempStep", radarRoot.tempStep);
                        }
                        function onTempUnitChanged() {
                            radarRoot.call("setTempUnit", radarRoot.tempUnit);
                        }
                        function onWindUnitChanged() {
                            radarRoot.call("setWindUnit", radarRoot.windUnit, radarRoot.windUnitLabel);
                        }
                        function onMapSearchOnChanged() {
                            radarRoot.call("setMapSearch", radarRoot.mapSearchOn);
                        }
                        function onMapScaleChanged() {
                            radarRoot.call("setMapScale", radarRoot.mapScale);
                        }
                        function onProjectionChanged() {
                            radarRoot.call("setProjection", radarRoot.projection);
                        }
                        function onDayNightChanged() {
                            radarRoot.call("setDayNight", radarRoot.dayNight);
                        }
                        function onWebcamsOnChanged() {
                            radarRoot.call("setWebcams", radarRoot.webcamsOn);
                        }
                        function onWebcamSourcesOffChanged() {
                            radarRoot.call("setWebcamSourcesOff", radarRoot.webcamSourcesOff);
                        }
                        function onWebcamKindsChanged() {
                            radarRoot.call("setWebcamKinds", radarRoot.webcamKinds);
                        }
                        function onUserWebcamsChanged() {
                            radarRoot.call("setUserWebcams", radarRoot.userWebcams);
                        }
                        function onMyWebcamsStateChanged() {
                            radarRoot.call("setMyWebcamsOff", radarRoot.myWebcamsState);
                        }
                        function onWebcamTargetsChanged() {
                            radarRoot.call("setWebcamTargets", radarRoot.webcamTargets);
                        }
                        function onWebcamListsChanged() {
                            radarRoot.call("setWebcamLists", radarRoot.webcamLists);
                        }
                        function onGlowChanged() {
                            radarRoot.call("setGlow", radarRoot.glow);
                        }
                        function onNightDepthChanged() {
                            radarRoot.call("setNightDepth", radarRoot.nightDepth);
                        }
                        function onMapBackgroundChanged() {
                            // A background chosen by the user ends the fallback.
                            radarRoot._bgOverride = "";
                            if (radarRoot._backgroundFromMap) {
                                // The map itself made the change; swapping tiles again
                                // would throw away the current pan and zoom.
                                radarRoot._backgroundFromMap = false;
                                return;
                            }
                            Dbg.log("Weather Map", "map background changed; background=", radarRoot.mapBackground);
                            radarRoot.call("setBackground", radarRoot.mapBackground);
                        }
                    }
                }

                // The page cannot animate here.
                Kirigami.PlaceholderMessage {
                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.gridUnit * 4
                    visible: radarRoot.startFailed && !radarRoot.classicPage
                    icon.name: "dialog-warning"
                    text: i18n("The weather maps cannot play here")
                    explanation: i18n("The map page did not start its animation. Reload the map, or check the graphics setup.")
                }

                // No WebGL: the plain radar map shows, with its own player.
                // A small note, over nothing the page draws (top centre).
                Rectangle {
                    id: classicNote
                    visible: radarRoot.classicPage && !radarRoot.classicNoteClosed
                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.topMargin: Kirigami.Units.smallSpacing
                    width: Math.min(parent.width - Kirigami.Units.gridUnit * 8, noteRow.implicitWidth + Kirigami.Units.largeSpacing * 2)
                    height: noteRow.implicitHeight + Kirigami.Units.smallSpacing * 2
                    radius: height / 2
                    color: Qt.rgba(Kirigami.Theme.backgroundColor.r, Kirigami.Theme.backgroundColor.g, Kirigami.Theme.backgroundColor.b, 0.85)
                    border.width: 1
                    border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.2)
                    RowLayout {
                        id: noteRow
                        anchors.centerIn: parent
                        width: parent.width - Kirigami.Units.largeSpacing * 2
                        spacing: Kirigami.Units.smallSpacing
                        Kirigami.Icon {
                            source: "dialog-information"
                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                        }
                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            text: i18n("Basic radar map: WebGL is not available")
                            elide: Text.ElideRight
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                        }
                    }
                    HoverHandler { id: noteHover }
                    TapHandler { onTapped: radarRoot.classicNoteClosed = true }
                    PlasmaComponents.ToolTip {
                        visible: noteHover.hovered
                        text: i18n("This graphics setup does not offer WebGL (a GPU driver may be missing), so the plain radar is shown. The layers, the forecast animation and the time bar need WebGL. Click to hide this note.")
                    }
                }

                // The base map never loaded, not even the fallback one.
                Kirigami.PlaceholderMessage {
                    anchors.centerIn: parent
                    width: parent.width - Kirigami.Units.gridUnit * 4
                    visible: radarRoot.styleStalled && !radarRoot.startFailed
                    icon.name: "network-disconnect"
                    text: i18n("The map did not load")
                    explanation: i18n("The map servers did not answer. Check the connection, then try again.")
                    helpfulAction: Kirigami.Action {
                        icon.name: "view-refresh"
                        text: i18n("Retry")
                        onTriggered: radarRoot.retryMap()
                    }
                }

                // Pictures loaded out of those of the range, and the pictures
                // per second at most: small, at the bottom left of the map,
                // the models drawn under them.
                Rectangle {
                    id: countBadge
                    anchors.left: parent.left
                    anchors.bottom: modelsBadge.visible ? modelsBadge.top : parent.bottom
                    anchors.leftMargin: 10 + radarRoot.edgeX
                    // (the models grow upward from their bottom: clear of them)
                    anchors.bottomMargin: modelsBadge.visible ? 4 + modelsBadge.height * (radarRoot.overlayScale - 1) : 30 + timeBar.height + radarRoot.dateLift + radarRoot.creditsLiftShown
                    scale: radarRoot.overlayScale
                    transformOrigin: Item.BottomLeft
                    width: countLabel.implicitWidth + 12
                    height: countLabel.implicitHeight + 4
                    radius: height / 2
                    color: Qt.rgba(Kirigami.Theme.backgroundColor.r, Kirigami.Theme.backgroundColor.g, Kirigami.Theme.backgroundColor.b, 0.7)
                    visible: radarRoot.count > 0 && !radarRoot.classicPage && !radarRoot.camViewer
                    PlasmaComponents.Label {
                        id: countLabel
                        anchors.centerIn: parent
                        color: Kirigami.Theme.disabledTextColor
                        font.pixelSize: 11
                        text: i18n("%1/%2 · %3 fps", radarRoot.readyCount, radarRoot.count, radarRoot.maxFps)
                    }
                    HoverHandler { id: countHover }
                    PlasmaComponents.ToolTip {
                        text: i18n("Pictures loaded / pictures in the range<br>Pictures per second at most, set in the settings of the column")
                        visible: countHover.hovered
                        delay: Kirigami.Units.toolTipDelay
                    }
                }

                // The models drawn: the global one, then the finer ones over
                // this view. Above the map's credits, which may take the whole width.
                Rectangle {
                    id: modelsBadge
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 10 + radarRoot.edgeX
                    anchors.bottomMargin: 10 + timeBar.height + radarRoot.dateLift + radarRoot.creditsLiftShown
                    scale: radarRoot.overlayScale
                    transformOrigin: Item.BottomLeft
                    width: modelsLabel.implicitWidth + 12
                    height: modelsLabel.implicitHeight + 4
                    radius: height / 2
                    color: Qt.rgba(Kirigami.Theme.backgroundColor.r, Kirigami.Theme.backgroundColor.g, Kirigami.Theme.backgroundColor.b, 0.7)
                    visible: !radarRoot.classicPage && !!(radarRoot.animState && radarRoot.animState.models && radarRoot.animState.models.length) && !radarRoot.camViewer
                    PlasmaComponents.Label {
                        id: modelsLabel
                        anchors.centerIn: parent
                        color: Kirigami.Theme.disabledTextColor
                        font.pixelSize: 11
                        text: modelsBadge.visible ? radarRoot.animState.models.join(", ") : ""
                    }
                    HoverHandler { id: modelsHover }
                    PlasmaComponents.ToolTip {
                        text: i18n("The global model, then the finer regional<br>ones drawn over it in this view")
                        visible: modelsHover.hovered
                        delay: Kirigami.Units.toolTipDelay
                    }
                }

                // The layers still loading, over the count of the pictures:
                // their names while the map leaves room, the icons alone else.
                LoadBox {
                    id: loadBox
                    map: radarRoot
                    // (LoadBox's own: visible while it fades, not over a webcam's picture)
                    visible: opacity > 0 && !radarRoot.camViewer && !radarRoot.classicPage
                    progress: {
                        var p = radarRoot.loadProgress, o = {};
                        if (!radarRoot.loadBoxOn)
                            return o;
                        for (var id in p)
                            if (radarRoot.layerOn(id))
                                o[id] = p[id];
                        return o;
                    }
                    compact: parent.width - layerPanel.width < 520
                    anchors.left: parent.left
                    anchors.bottom: countBadge.visible ? countBadge.top : modelsBadge.top
                    anchors.leftMargin: 10 + radarRoot.edgeX
                    anchors.bottomMargin: 6 + (countBadge.visible ? countBadge.height : modelsBadge.height) * (radarRoot.overlayScale - 1)
                    scale: radarRoot.overlayScale
                    transformOrigin: Item.BottomLeft
                }

                // The cross while Ctrl is held, set by Qt at once, and where
                // the pointer is. Only there while Ctrl is held: an item with
                // a hover handler over the page takes the hover from it (no
                // moves, the map's open hand kept over its buttons).
                Item {
                    visible: radarRoot.ctrlDown
                    anchors.fill: parent
                    anchors.rightMargin: layerPanel.width
                    anchors.bottomMargin: timeBar.height
                    HoverHandler {
                        enabled: radarRoot.ctrlDown
                        cursorShape: Qt.CrossCursor
                        onPointChanged: if (enabled) radarRoot.call("readoutAt", point.position.x, point.position.y)
                    }
                }

                // The time shown, bottom left, over the map's credits and
                // under the badges.
                DateBox {
                    id: dateBox
                    map: radarRoot
                    // (DateBox's own: a time to show, not over a webcam's picture)
                    visible: radarRoot.shownTime !== null && !radarRoot.camViewer && !radarRoot.classicPage
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: radarRoot.dateLeft
                    anchors.bottomMargin: radarRoot.dateBottom
                    scale: radarRoot.overlayScale
                    transformOrigin: Item.BottomLeft
                }
            }

            // Folded or open, the column floats over the map's right, down
            // to the time bar.
            LayerPanel {
                id: layerPanel
                map: radarRoot
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: timeBar.top
                visible: !radarRoot.camViewer && !radarRoot.classicPage
                z: 1
            }

            TimeBar {
                id: timeBar
                map: radarRoot
                visible: !radarRoot.classicPage
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: implicitHeight
                z: 1
            }

            // The weather at the clicked place, beside its pin and clear of
            // the column and the time bar.
            PickCard {
                id: pickCard
                picker: pickController
                map: radarRoot
                stage: mapArea
                detailsShown: radarRoot.tabShown("details")
                forecastShown: radarRoot.tabShown("forecast")
                area: {
                    var margin = 8 + radarRoot.edgeX;
                    var right = mapStage.width - (layerPanel.visible ? layerPanel.width : 0) - margin;
                    var bottom = mapStage.height - (timeBar.visible ? timeBar.height : 0) - 8;
                    var top = 8 + radarRoot.edgeTop;
                    return Qt.rect(margin, top, Math.max(0, right - margin), Math.max(0, bottom - top));
                }
                z: 2
            }

            Loader {
                id: camPageLoader
                anchors.fill: parent
                z: 2
                active: radarRoot.camPage !== ""
                source: active ? "controls/WebcamPage.qml" : ""
                onLoaded: {
                    item.controls = radarRoot.camControls;
                    item.title = radarRoot.camTitle;
                    if (radarRoot.camScript) {
                        item.useScript = true;
                        // The popup may already play it: the same stream, no second run.
                        if (!radarRoot.camStream || radarRoot.camStream.page !== radarRoot.camPage)
                            radarRoot.askStream(radarRoot.camPage);
                        var s = radarRoot.camStream;
                        if (s && s.done)
                            item.given = s;
                        else
                            item.waiting = s !== null;
                    }
                    item.address = radarRoot.camPage;
                }
                Connections {
                    target: camPageLoader.item
                    ignoreUnknownSignals: true
                    function onClosed() {
                        radarRoot.camPage = "";
                    }
                    function onPictureFound(picture) {
                        radarRoot.call("webcamPicture", radarRoot.camPage, picture);
                    }
                }
            }
        }
    }

    HelpPanel {
        id: helpPanel
        parent: tabContent
        ownLook: radarRoot.ownControls
        keys: radarRoot.layerKeys
        layers: {
            var o = {};
            radarRoot.layerIds.forEach(function (id) { o[id] = radarRoot.layerOn(id); });
            return o;
        }
        shownIds: radarRoot.layerOrder.filter(function (id) { return radarRoot.layerEnabled(id); })
    }
    }

    function reload() {
        radarRoot._loadPage("reload requested");
    }
}
