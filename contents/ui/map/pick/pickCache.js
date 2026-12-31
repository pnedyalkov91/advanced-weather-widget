/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * pickCache.js - what the widget already knows about places clicked on the map,
 * so a second click asks nobody. In memory only (gone when Plasma restarts),
 * shared by all the widgets.
 */
.pragma library

var MAX_PLACES = 60;
var _places = {};
var _order = [];

/** Places about 1 km apart share an entry. */
function key(lat, lon) {
    return lat.toFixed(2) + "," + lon.toFixed(2);
}

/** The entry of a place: { place, meta, weather: { provider: { data, ms, from } } }. */
function entry(lat, lon) {
    var k = key(lat, lon);
    var e = _places[k];
    if (!e) {
        e = _places[k] = { place: null, meta: null, weather: {} };
        _order.push(k);
        while (_order.length > MAX_PLACES)
            delete _places[_order.shift()];
    }
    return e;
}
