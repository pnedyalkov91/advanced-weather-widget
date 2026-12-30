/*
 * Copyright 2026
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

/**
 * When the Weather Map's disk cache was last emptied, by any widget. All
 * widgets share that cache, while each keeps its own "last emptied" among its
 * settings: with those alone, "Clear automatically" emptied it once per
 * widget. A file of one line next to the cache.
 */
import QtCore

Settings {
    location: StandardPaths.writableLocation(StandardPaths.CacheLocation) + "/advanced-weather-widget-map.ini"

    /** ISO time, "" if never. */
    function lastCleared() {
        sync();
        return String(value("cleared", ""));
    }

    function setCleared(at) {
        setValue("cleared", at);
        sync();
    }
}
