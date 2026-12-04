/*
 * Copyright 2026 rcspam
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

// ==========================================================================
// Glue script 2c''': the ICON models on their native grid. Since 2026-11-30
// DWD no longer publishes ICON on regular latitude/longitude grids, so
// Open-Meteo keeps them on the icosahedral grid in new folders
// (dwd_icon_d2_native, dwd_icon_eu_native; open-meteo issue 2377): each
// field is one row of cells, their centres in static/coordinates.om. A
// field read from there is put back on the model's old regular grid, each
// point taking the value of the nearest cell (what DWD's own remapping
// does, cdo gennn), so that the rest of the map gets what it got before.
// WidgetNative is loadable under Node for tests.
// ==========================================================================
var WidgetNative = (function () {
  'use strict';

  var Grids = typeof WidgetGrids !== 'undefined' ? WidgetGrids : require('./glue-grids.js');

  var DATA_BASE = 'https://openmeteo.s3.amazonaws.com/data/';
  var DEG = Math.PI / 180;

  // The folder each model is now read from.
  var FOLDERS = { dwd_icon_d2: 'dwd_icon_d2_native', dwd_icon_eu: 'dwd_icon_eu_native' };

  // The regular grids the fields are put back on: those the files had up
  // to 2026-11-30. ICON-EU is no WidgetModels model (it is not drawn), so
  // its grid is set here.
  var TARGETS = {
    dwd_icon_d2: function () { return Grids.of('dwd_icon_d2'); },
    dwd_icon_eu: function () { return Grids.latlon({ id: 'dwd_icon_eu', nx: 1377, ny: 657, south: 29.5, west: -23.5, dLon: 0.0625, dLat: 0.0625 }); }
  };

  // A point of the regular grid farther than this many of its steps from
  // every cell is outside the model (NaN). The cells are about as wide as
  // a step (2.2 km for D2, 6.5 km for EU), so the nearest centre is never
  // more than one step away inside the domain.
  var MAX_STEPS = 1.5;
  var TIMEOUT_MS = 60000;   // the coordinates not in by then: the model is given up

  /** The folder of the files of model id (its own id for all but ICON). */
  function folder(id) { return FOLDERS[id] || id; }

  /** The model a file belongs to when it comes from a native folder (by
      its address), else null. */
  function modelOfUrl(url) {
    for (var id in FOLDERS) if (String(url).indexOf('/' + FOLDERS[id] + '/') >= 0) return id;
    return null;
  }

  /** The address of a native model's cell centres. */
  function coordsUrl(id, dataBase) { return (dataBase || DATA_BASE) + folder(id) + '/static/coordinates.om'; }

  /** The regular grid model id is put back on, null for a model not read
      from a native folder. */
  function target(id) { return TARGETS[id] ? TARGETS[id]() : null; }

  /** For each point of latitude/longitude grid d (rows south to north),
      the index of the nearest of the cells at lat[i], lon[i] (degrees),
      -1 when none is within maxDeg (degrees of latitude; longitudes count
      for their cosine): Int32Array of d.ny * d.nx. The cells are sorted
      into square buckets of at least maxDeg first, so each point looks at
      the cells of 3 x 3 buckets only. */
  function buildIndex(lat, lon, d, maxDeg) {
    var n = lat.length, B = Math.max(0.05, maxDeg), i, k;
    var minBy = Infinity, maxBy = -Infinity, minBx = Infinity, maxBx = -Infinity;
    for (i = 0; i < n; i++) {
      if (!isFinite(lat[i]) || !isFinite(lon[i])) continue;
      var by0 = Math.floor((lat[i] + 90) / B), bx0 = Math.floor((lon[i] + 180) / B);
      if (by0 < minBy) minBy = by0;
      if (by0 > maxBy) maxBy = by0;
      if (bx0 < minBx) minBx = bx0;
      if (bx0 > maxBx) maxBx = bx0;
    }
    var out = new Int32Array(d.nx * d.ny).fill(-1);
    if (minBy > maxBy) return out;
    var W = maxBx - minBx + 1, H = maxBy - minBy + 1, start = new Int32Array(W * H + 1), key = new Int32Array(n);
    for (i = 0; i < n; i++) {
      if (!isFinite(lat[i]) || !isFinite(lon[i])) { key[i] = -1; continue; }
      k = (Math.floor((lat[i] + 90) / B) - minBy) * W + Math.floor((lon[i] + 180) / B) - minBx;
      key[i] = k;
      start[k + 1]++;
    }
    for (k = 0; k < W * H; k++) start[k + 1] += start[k];
    var fill = start.slice(0, W * H), order = new Int32Array(n);
    for (i = 0; i < n; i++) if (key[i] >= 0) order[fill[key[i]]++] = i;
    var max2 = maxDeg * maxDeg;
    for (var r = 0; r < d.ny; r++) {
      var la = d.y0 + r * d.dy, cl = Math.cos(la * DEG), by = Math.floor((la + 90) / B) - minBy;
      if (by < -1 || by > H) continue;
      for (var c = 0; c < d.nx; c++) {
        var lo = d.x0 + c * d.dx, bx = Math.floor((lo + 180) / B) - minBx, best = -1, bd = max2;
        if (bx < -1 || bx > W) continue;
        for (var y = by - 1; y <= by + 1; y++) {
          if (y < 0 || y >= H) continue;
          for (var x = bx - 1; x <= bx + 1; x++) {
            if (x < 0 || x >= W) continue;
            k = y * W + x;
            for (var j = start[k]; j < start[k + 1]; j++) {
              var q = order[j], dy = lat[q] - la, dx = (lon[q] - lo) * cl, d2 = dx * dx + dy * dy;
              if (d2 < bd) { bd = d2; best = q; }
            }
          }
        }
        out[r * d.nx + c] = best;
      }
    }
    return out;
  }

  /** A field of cells (values) on the regular grid of index (buildIndex):
      NaN where the point has no cell or the cell no value. sea: the
      ground height, whose cells over the sea hold -999 (NaN in the old
      files). */
  function remap(values, index, sea) {
    var out = new Float32Array(index.length);
    for (var k = 0; k < index.length; k++) {
      var i = index[k], v = i < 0 ? NaN : values[i];
      out[k] = sea && v <= -999 ? NaN : v;
    }
    return out;
  }

  /** p, rejected after ms with an error naming what. */
  function withTimeout(p, ms, what) {
    return new Promise(function (resolve, reject) {
      var t = setTimeout(function () { reject(new Error(what + ': no answer in ' + Math.round(ms / 1000) + ' s')); }, ms);
      p.then(function (v) { clearTimeout(t); resolve(v); }, function (e) { clearTimeout(t); reject(e); });
    });
  }

  /** What a file is known by: its ETag, else its size; null without both. */
  function versionOf(headers) {
    var etag = headers.get('etag'), size = headers.get('content-length');
    return etag ? 'etag:' + etag : size ? 'size:' + size : null;
  }

  /** In-memory backend of OmFileReader over a whole file. */
  function MemBackend(bytes) { this.b = bytes; }
  MemBackend.prototype.count = function () { return Promise.resolve(this.b.length); };
  MemBackend.prototype.getBytes = function (o, s) { o = Number(o); return Promise.resolve(this.b.subarray(o, o + Number(s))); };

  /** The latitudes and longitudes of the cells in coordinates.om (bytes):
      { lat, lon } Float32Array. */
  function readCoords(lib, bytes) {
    return lib.OmFileReader.create(new MemBackend(bytes)).then(function (root) {
      var kids = [];
      for (var i = 0; i < root.numberOfChildren(); i++) kids.push(root.getChild(i));
      return Promise.all(kids);
    }).then(function (all) {
      function read(name) {
        var v = all.filter(function (c) { return c && c.getName() === name; })[0];
        if (!v) throw new Error('no ' + name + ' in coordinates.om');
        var dims = v.getDimensions(), ny = Number(dims[0]), nx = Number(dims[1]);
        return v.read({ type: lib.OmDataType.FloatArray, ranges: [{ start: 0, end: ny }, { start: 0, end: nx }] });
      }
      return Promise.all([read('lat'), read('lon')]);
    }).then(function (ll) {
      if (ll[0].length !== ll[1].length || !ll[0].length) throw new Error('coordinates.om: ' + ll[0].length + ' latitudes, ' + ll[1].length + ' longitudes');
      return { lat: ll[0], lon: ll[1] };
    });
  }

  // The tables by model, for the page: a promise each, dropped when it fails.
  var tables = {};

  /** The table of model id: { model, cells (cells in a file), index
      (buildIndex), nx, ny (its regular grid) }. Read once a page; kept in
      opts.store (an idbStore) under the version of coordinates.om (its
      ETag, else its size), so that a new grid is never put back with an
      old table. opts: fetch, importReader (the reader), dataBase, store,
      timeoutMs, now. Rejects when the coordinates cannot be read or do
      not fit, or after timeoutMs. */
  function tableFor(id, opts) {
    if (tables[id]) return tables[id];
    opts = opts || {};
    var d = target(id);
    if (!d) return Promise.reject(new Error(id + ' has no native grid'));
    var url = coordsUrl(id, opts.dataBase), fetchFn = opts.fetch || function (u, init) { return fetch(u, init); };
    var store = opts.store || null, now = opts.now || function () { return Date.now(); }, t0 = now();
    var work = fetchFn(url, { method: 'HEAD' }).then(function (r) {
      if (!r.ok) throw new Error('HEAD ' + r.status + ' ' + url);
      var version = versionOf(r.headers), key = version ? 'native:' + id + ':' + version : null;
      var kept = store && key ? Promise.resolve().then(function () { return store.get(key); }).catch(function () { return null; }) : Promise.resolve(null);
      return kept.then(function (k) {
        if (k && k.index && k.index.length === d.nx * d.ny && k.cells > 0) {
          console.log('[native] ' + id + ': table kept, ' + k.cells + ' cells');
          return { model: id, cells: k.cells, index: k.index, nx: d.nx, ny: d.ny };
        }
        return Promise.all([opts.importReader(), fetchFn(url).then(function (r) {
          if (!r.ok) throw new Error(r.status + ' ' + url);
          return r.arrayBuffer();
        })]).then(function (got) {
          return readCoords(got[0], new Uint8Array(got[1]));
        }).then(function (c) {
          var index = buildIndex(c.lat, c.lon, d, MAX_STEPS * Math.max(d.dx, d.dy));
          var t = { model: id, cells: c.lat.length, index: index, nx: d.nx, ny: d.ny };
          console.log('[native] ' + id + ': ' + t.cells + ' cells onto ' + d.nx + ' x ' + d.ny + ' in ' + (now() - t0) + ' ms');
          if (store && key) {
            Promise.resolve().then(function () { return store.keys(); }).then(function (keys) {
              var old = (keys || []).filter(function (x) { return String(x).indexOf('native:' + id + ':') === 0 && x !== key; });
              if (old.length) store.del(old);
              return store.put(key, { cells: t.cells, index: index });
            }).catch(function () {});
          }
          return t;
        });
      });
    });
    var p = tables[id] = withTimeout(work, opts.timeoutMs || TIMEOUT_MS, id + ' coordinates').catch(function (err) {
      if (tables[id] === p) delete tables[id];
      throw err;
    });
    return p;
  }

  /** Fields data (each a row of cells, as read from a file of model id's
      native folder) on the model's regular grid: { ny, nx, data }. sea:
      the ground height (see remap). Rejects when the file has not as
      many cells as the coordinates. */
  function toRegular(id, cells, data, sea, opts) {
    return tableFor(id, opts).then(function (t) {
      if (cells !== t.cells) throw new Error(id + ': the file has ' + cells + ' cells, the coordinates ' + t.cells);
      return { ny: t.ny, nx: t.nx, data: data.map(function (v) { return remap(v, t.index, sea); }) };
    });
  }

  /** Forget the tables of the page (tests). */
  function reset() { tables = {}; }

  return {
    FOLDERS: FOLDERS, folder: folder, modelOfUrl: modelOfUrl, coordsUrl: coordsUrl, target: target,
    buildIndex: buildIndex, remap: remap, versionOf: versionOf, readCoords: readCoords,
    tableFor: tableFor, toRegular: toRegular, reset: reset, MAX_STEPS: MAX_STEPS
  };
})();

if (typeof module !== 'undefined' && module.exports) { module.exports = WidgetNative; }
