/*
 * Copyright 2026
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

/**
 * "Keep no cache on disk" (Radar settings): deletes what the Weather Map had
 * saved before. One per widget, in main.qml, so it works with the map never
 * opened. The map itself then takes the default web profile, which lives in
 * memory only (WeatherMapView._applyMapProfile).
 */
import QtCore
import QtQuick
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as Plasma5Support
import "mapProfile.js" as MapProfile
import "../js/core/debug.js" as Dbg
import "../store"

Item {
    id: eraser

    readonly property bool memoryOnly: Cfg.of(Plasmoid.id).weatherMapNoDiskCache === true
    // mapProfile.js points the profile at this same folder.
    readonly property string folder: decodeURIComponent(StandardPaths.writableLocation(StandardPaths.CacheLocation).toString().replace(/^file:\/\//, "")) + "/QtWebEngine/advanced-weather-widget-map"

    function _tell() {
        MapProfile.setMemoryOnly(Plasmoid.id, eraser.memoryOnly);
        if (eraser.memoryOnly)
            wait.restart();
        else
            wait.stop();
    }
    onMemoryOnlyChanged: _tell()
    Component.onCompleted: _tell()

    // A moment for the other widgets to tell their choice, and for a map on
    // screen to be rebuilt without the disk profile (RadarView).
    Timer {
        id: wait
        interval: 5000
        onTriggered: eraser.erase()
    }

    function erase() {
        if (!eraser.memoryOnly || !MapProfile.allMemoryOnly())
            return;
        // Never anything but the map's own folder.
        if (!/^\/.+\/QtWebEngine\/advanced-weather-widget-map$/.test(eraser.folder))
            return;
        // A profile made earlier in this session is emptied through it first:
        // QtWebEngine keeps an index of its HTTP cache in memory.
        MapProfile.clearHttpCache();
        Dbg.log("Weather Map", "no disk cache: deleting", eraser.folder);
        shell.connectSource("rm -rf -- '" + eraser.folder.replace(/'/g, "'\\''") + "'");
    }

    Plasma5Support.DataSource {
        id: shell
        engine: "executable"
        connectedSources: []
        onNewData: function (sourceName, data) {
            if (data["exit code"] !== 0)
                Dbg.warn("Weather Map", "could not delete the map cache:", data["stderr"]);
            disconnectSource(sourceName);
        }
    }
}
