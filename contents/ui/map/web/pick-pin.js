/*
 * Copyright 2026  Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 */

/**
 * pick-pin.js - "weather where you click" on the Weather Map (MapLibre page).
 *
 * Loaded into librewxr-map.html by the widget (map/pick/PickController.qml), only
 * while the option is on, so the built page itself is not touched. It takes a left
 * click on the map, drops its own pin there, and tells the widget through the
 * console where the pin is, in the page's pixels, as the map moves; the card with
 * the weather is drawn by the widget (map/pick/PickCard.qml).
 *
 *   [pick] at {"lat":..,"lon":..,"home":bool}   a place was clicked
 *   [pick] pin                                  the pin itself was clicked
 *   [pick] xy <x> <y> <0|1>                     where the pin is, and whether it is in view
 */
(function () {
  'use strict';
  if (window.awwPick || window.awwPickLoading || !window._widgetAdapter) return;
  // The Leaflet page has the same adapter; only a MapLibre map takes this pin.
  var current = window._widgetAdapter.getMap();
  if (!current || typeof current.queryRenderedFeatures !== 'function') return;
  window.awwPickLoading = true;

function start(maplibregl, map) {
  // A double click zooms the map: a click counts only once no second one follows.
  var CLICK_WAIT_MS = 260;
  var on = false, home = null, at = null, atHome = false, marker = null;
  var timer = null, popupAtPress = false, sent = '';

  var css = document.createElement('style');
  css.textContent =
    '.aww-pick-pin{width:30px;height:40px;cursor:pointer}' +
    '.aww-pick-pin svg{display:block;width:100%;height:100%;overflow:visible;' +
    'filter:drop-shadow(0 2px 2px rgba(0,0,0,.45));animation:aww-pick-drop .32s cubic-bezier(.3,1.6,.5,1)}' +
    '@keyframes aww-pick-drop{from{transform:translateY(-16px);opacity:0}to{transform:translateY(0);opacity:1}}' +
    '@media (prefers-reduced-motion:reduce){.aww-pick-pin svg{animation:none}}';
  document.head.appendChild(css);

  function pinElement() {
    var el = document.createElement('div');
    el.className = 'aww-pick-pin';
    // Orange, so it reads apart from the blue marker of the widget's own place.
    el.innerHTML = '<svg viewBox="0 0 30 40"><path d="M15 39C15 39 2 23.5 2 14.5a13 13 0 0 1 26 0C28 23.5 15 39 15 39z"' +
      ' fill="#f67400" stroke="#fff" stroke-width="2.5"/><circle cx="15" cy="14.5" r="5" fill="#fff"/></svg>';
    el.addEventListener('click', function (e) { e.stopPropagation(); console.log('[pick] pin'); });
    el.addEventListener('dblclick', function (e) { e.stopPropagation(); });
    return el;
  }

  function wrapLon(lon) { return ((lon + 180) % 360 + 360) % 360 - 180; }

  // In view and, on the globe, on the side that faces the reader: a place behind
  // it comes back as another one from the point it projects to.
  function seen(ll, p) {
    var c = map.getContainer();
    if (p.x < 0 || p.y < 0 || p.x > c.clientWidth || p.y > c.clientHeight) return false;
    var back = map.project(map.unproject(p));
    var there = map.unproject(p);
    return Math.abs(back.x - p.x) < 3 && Math.abs(back.y - p.y) < 3
      && Math.abs(wrapLon(there.lng - ll.lng)) < 5 && Math.abs(there.lat - ll.lat) < 5;
  }

  function report(force) {
    if (!at) return;
    var p = map.project(at);
    var msg = Math.round(p.x) + ' ' + Math.round(p.y) + ' ' + (seen(at, p) ? 1 : 0);
    if (!force && msg === sent) return;
    sent = msg;
    console.log('[pick] xy ' + msg);
  }

  function clear() {
    if (timer) { clearTimeout(timer); timer = null; }
    if (marker) { marker.remove(); marker = null; }
    at = null;
    sent = '';
  }

  // The widget's own marker (bottom anchored, about 27 x 41 px): a click on it
  // means "my place", which needs no pin of its own.
  function onHome(point) {
    if (!home) return false;
    var p = map.project(home);
    return Math.abs(point.x - p.x) <= 15 && point.y - p.y >= -42 && point.y - p.y <= 8;
  }

  function place(e) {
    var point = e.point, ll = e.lngLat;
    var mine = onHome(point);
    if (!mine) {
      // Off the globe, the map answers with a place at its edge: not a click on it.
      var p = map.project(ll);
      if (Math.abs(p.x - point.x) > 4 || Math.abs(p.y - point.y) > 4) return;
    }
    var lat = mine ? home[1] : Math.max(-90, Math.min(90, ll.lat));
    var lon = mine ? home[0] : wrapLon(ll.lng);
    atHome = mine;
    at = new maplibregl.LngLat(mine ? home[0] : ll.lng, lat);
    if (marker) { marker.remove(); marker = null; }
    if (!mine) marker = new maplibregl.Marker({ element: pinElement(), anchor: 'bottom' }).setLngLat(at).addTo(map);
    console.log('[pick] at ' + JSON.stringify({ lat: +lat.toFixed(5), lon: +lon.toFixed(5), home: mine }));
    report(true);
  }

  function alertHit(point) {
    if (!map.getLayer('lv-alerts-fill')) return false;
    var hits = map.queryRenderedFeatures(point, { layers: ['lv-alerts-fill'] });
    return !!(hits && hits.length);
  }

  map.on('mousedown', function (e) {
    popupAtPress = !!map.getContainer().querySelector('.maplibregl-popup');
  });
  map.on('click', function (e) {
    if (timer) { clearTimeout(timer); timer = null; return; }   // the second of a double click
    if (!on || (e.originalEvent && (e.originalEvent.button || e.originalEvent.ctrlKey))) return;
    timer = setTimeout(function () {
      timer = null;
      // Taken by a webcam, by a box that was open (the click closed it) or by a
      // weather alert's area (which shows its own box).
      if (!on || e.defaultPrevented || popupAtPress || alertHit(e.point)) return;
      place(e);
    }, CLICK_WAIT_MS);
  });
  map.on('dblclick', function () { if (timer) { clearTimeout(timer); timer = null; } });
  map.on('move', function () { report(false); });
  map.on('resize', function () { report(false); });

  var api = {
    enable: function (value) { on = !!value; if (!on) clear(); },
    clear: clear,
    /** The widget's own place; its pin moves with it. */
    setHome: function (lat, lon) {
      home = [lon, lat];
      if (at && atHome) { at.lng = lon; at.lat = lat; report(true); }
    }
  };
  return api;
}

  // The page imports MapLibre as a module, so its classes are not global: the
  // same module is imported here (one instance per address).
  import('./vendor/maplibre-gl/maplibre-gl.mjs').then(function (maplibregl) {
    if (window.awwPick) return;
    window.awwPick = start(maplibregl, window._widgetAdapter.getMap());
    console.log('[pick] ready');
  }).catch(function (e) { console.error('[pick] MapLibre not loaded: ' + e); });
})();
