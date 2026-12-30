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
        _prototype = component.createObject(null, {
            httpCacheMaximumSize: cacheBytes
        });
    }
    if (_prototype)
        _profile = _prototype.instance();
    return _profile;
}
