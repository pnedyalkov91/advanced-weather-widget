/*
 * Copyright 2026
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

/**
 * The one QtWebEngine profile of the Weather Map (MapWebProfile.qml).
 *
 * All widgets run in plasmashell, and QtWebEngine refuses a second profile on
 * the same storage folder: a map made per view left every widget but the first
 * without a disk cache, its "Clear Cache" doing nothing.
 *
 * .pragma library: one instance for all of them, kept until plasmashell ends.
 */
.pragma library

var _prototype = null;
var _profile = null;
var _memoryOnly = {};   // applet id -> "keep nothing on disk" is on for it

/** The profile, made on the first call with an HTTP cache of cacheBytes;
    later calls give the same one, whatever they pass. url: MapWebProfile.qml.
    null on a QtWebEngine without WebEngineProfilePrototype (before 6.9). */
function get(url, cacheBytes) {
    if (_profile)
        return _profile;
    if (!_prototype) {
        var component = Qt.createComponent(url);
        if (component.status !== 1) // Component.Ready
            return null;
        // The parent must not be null. instance() returns the profile, which
        // takes the prototype's parent: without one the JavaScript engine
        // owns it, while the prototype owns it too (a scoped pointer). When
        // the engine is destroyed (plasmashell quitting or restarting) and
        // the profile happens to go first, the prototype deletes it a second
        // time: segfault in ~QQuickWebEngineProfilePrototype.
        // Qt.application lives as long as the engine and deletes its
        // children in the order they were added: the prototype, and with it
        // the profile, once.
        _prototype = component.createObject(Qt.application, {
            httpCacheMaximumSize: cacheBytes
        });
    }
    if (_prototype)
        _profile = _prototype.instance();
    return _profile;
}

/** Whether the profile (and so its folder) has been made in this session. */
function inUse() {
    return _profile !== null;
}

/** The HTTP cache's limit in force, 0 while there is no profile. */
function maxBytes() {
    return _profile ? _profile.httpCacheMaximumSize : 0;
}

function clearHttpCache() {
    if (_profile)
        _profile.clearHttpCache();
}

/** Every widget tells its choice, so one that keeps nothing does not delete
    the folder another one uses. */
function setMemoryOnly(id, on) {
    _memoryOnly[id] = on === true;
}

/** True when no widget of this session keeps the map's cache on disk. */
function allMemoryOnly() {
    var ids = Object.keys(_memoryOnly);
    return ids.length > 0 && ids.every(function (id) {
        return _memoryOnly[id];
    });
}
