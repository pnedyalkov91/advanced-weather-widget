// ==========================================================================
// Glue script 2c: the wind of the whole planet from Open-Meteo's open-data
// files (one .om file per model run and hour on S3), read in parts by
// Open-Meteo's WebAssembly reader vendored under vendor/. No API call, so no
// quota: far out, the map shows the model's own 0.25-degree field instead of
// a dozen API points per side. WidgetOpenData holds the file choice, the
// network backend and the grid layout, and is loadable under Node for tests.
// ==========================================================================
var WidgetOpenData = (function () {
  'use strict';
  // The regional grids (glue-grids.js): a global in the page, required under Node.
  var Grids = typeof WidgetGrids !== 'undefined' ? WidgetGrids : require('./glue-grids.js');
  // ICON on its native grid (glue-native.js): the folder a model is read
  // from, and its fields put back on the old regular grid.
  var Native = typeof WidgetNative !== 'undefined' ? WidgetNative : require('./glue-native.js');

  var BASE = 'https://openmeteo.s3.amazonaws.com/data_spatial/';
  var MERGE_GAP = 65536;   // bytes between two reads that still share one request
  var BATCH_MS = 5;        // reads asked for within this delay are merged

  function p2(n) { return (n < 10 ? '0' : '') + n; }

  /** The file of the latest run (latest.json) whose valid hour is nearest
      to nowMs: { url, validMs }. base defaults to Open-Meteo's bucket. */
  function fileUrl(latest, model, nowMs, base) {
    var ref = new Date(latest.reference_time);
    // valid_times come as "2026-10-23T15:00Z", which not every engine parses
    var valid = latest.valid_times
      .map(function (t) { return new Date(String(t).replace(/T(\d\d):(\d\d)Z$/, 'T$1:$2:00Z')); })
      .reduce(function (a, b) { return Math.abs(b - nowMs) < Math.abs(a - nowMs) ? b : a; });
    var day = function (d) { return d.getUTCFullYear() + '/' + p2(d.getUTCMonth() + 1) + '/' + p2(d.getUTCDate()); };
    var stamp = function (d) {
      return d.getUTCFullYear() + '-' + p2(d.getUTCMonth() + 1) + '-' + p2(d.getUTCDate()) + 'T' + p2(d.getUTCHours()) + '00';
    };
    return {
      url: (base || BASE) + Native.folder(model) + '/' + day(ref) + '/' + p2(ref.getUTCHours()) + '00Z/' + stamp(valid) + '.om',
      validMs: valid.getTime()
    };
  }

  /** Names of the u and v components of a wind level in the files. */
  function varNames(level) {
    var l = level === '700hPa' ? '700hPa' : '10m';
    return ['wind_u_component_' + l, 'wind_v_component_' + l];
  }

  /** Byte ranges {offset, size} sorted and merged when at most gap bytes
      apart: [{ start, end, members }], members being the original ranges. */
  function mergeRanges(reqs, gap) {
    var sorted = reqs.slice().sort(function (a, b) { return a.offset - b.offset; });
    var out = [];
    for (var i = 0; i < sorted.length; i++) {
      var r = sorted[i], last = out[out.length - 1];
      if (last && r.offset <= last.end + gap) {
        last.end = Math.max(last.end, r.offset + r.size);
        last.members.push(r);
      } else {
        out.push({ start: r.offset, end: r.offset + r.size, members: [r] });
      }
    }
    return out;
  }

  /* Backend for Open-Meteo's OmFileReader (count / getBytes). Every request
     to S3 costs a transatlantic round trip (0.3 to 0.9 s), so it makes as few
     as it can: a HEAD for the size; one read of the file's last tailBytes,
     where the headers of all variables and their chunk indexes are (the last
     190 KB for ECMWF), so finding the wind among 126 variables costs nothing;
     then the reads asked for within BATCH_MS merged into one request. Plain
     "bytes=a-b" ranges need no CORS preflight; OmHttpBackend adds If-Match
     and If-Unmodified-Since, which cost one for every new file. */
  function TailBackend(url, tailBytes, fetchFn) {
    this.url = url;
    this.tailBytes = tailBytes;
    this.fetch = fetchFn || function (u, init) { return fetch(u, init); };
    this.size = null;
    this.tail = null;
    this.tailStart = 0;
    this.opening = null;
    this.queue = [];
    this.timer = null;
    this.requests = 0;
    this.bytes = 0;
    this.misses = 0;
  }

  TailBackend.prototype.open = function () {
    var self = this;
    if (!this.opening) {
      this.opening = this.fetch(this.url, { method: 'HEAD' }).then(function (r) {
        if (!r.ok) throw new Error('HEAD ' + r.status + ' ' + self.url);
        self.requests++;
        self.size = +r.headers.get('content-length');
        self.tailStart = Math.max(0, self.size - self.tailBytes);
        return self.fetchRange(self.tailStart, self.size - self.tailStart);
      }).then(function (tail) { self.tail = tail; });
    }
    return this.opening;
  };

  TailBackend.prototype.count = function () {
    var self = this;
    return this.open().then(function () { return self.size; });
  };

  // Bytes read from the files so far, by model (measuring).
  var traffic = {};

  TailBackend.prototype.fetchRange = function (offset, size) {
    var self = this;
    // no-store: what is read here is kept unpacked in IndexedDB, a copy in
    // the HTTP cache would be the same data twice.
    return this.fetch(this.url, { cache: 'no-store', headers: { Range: 'bytes=' + offset + '-' + (offset + size - 1) } }).then(function (r) {
      if (r.status !== 206 && !(r.status === 200 && offset === 0)) throw new Error('range ' + r.status + ' ' + self.url);
      return r.arrayBuffer();
    }).then(function (buf) {
      var b = new Uint8Array(buf);
      if (b.length !== size) throw new Error('got ' + b.length + ' bytes, wanted ' + size);
      self.requests++;
      self.bytes += size;
      var m = /data_spatial\/([^/]+)\//.exec(self.url) || /\/data\/([^/]+)\//.exec(self.url);
      var k = m ? m[1] : '?';
      traffic[k] = (traffic[k] || 0) + size;
      return b;
    });
  };

  TailBackend.prototype.getBytes = function (offset, size) {
    var self = this;
    offset = Number(offset);
    size = Number(size);
    return this.open().then(function () {
      if (offset >= self.tailStart) return self.tail.subarray(offset - self.tailStart, offset - self.tailStart + size);
      self.misses++;
      return new Promise(function (resolve, reject) {
        self.queue.push({ offset: offset, size: size, resolve: resolve, reject: reject });
        if (!self.timer) self.timer = setTimeout(function () { self.flush(); }, BATCH_MS);
      });
    });
  };

  TailBackend.prototype.flush = function () {
    var self = this, groups = mergeRanges(this.queue, MERGE_GAP);
    this.queue = [];
    this.timer = null;
    groups.forEach(function (g) {
      self.fetchRange(g.start, g.end - g.start).then(function (b) {
        g.members.forEach(function (m) { m.resolve(b.subarray(m.offset - g.start, m.offset - g.start + m.size)); });
      }, function (err) {
        g.members.forEach(function (m) { m.reject(err); });
      });
    });
  };

  /** A grid for WindField.sample() from the u and v fields of a file, which
      run south to north from -180: rows flipped north to south, and one more
      column at +180 so the antimeridian has wind. */
  function toGrid(du, dv, ny, nx, validMs, level) {
    var lv = { u: [flipRows(du, ny, nx)], v: [flipRows(dv, ny, nx)] }, levels = {};
    levels[level] = lv;
    var g = gridAxes(ny, nx);
    return { lats: g.lats, lons: g.lons, elev: null, times: [validMs / 1000], u: lv.u, v: lv.v, levels: levels, res: g.res };
  }

  /** The same for one field (temperature, ground height): { lats, lons,
      times, values, res }, times null for a field without a valid hour. */
  function toScalarGrid(d, ny, nx, validMs) {
    var g = gridAxes(ny, nx);
    return { lats: g.lats, lons: g.lons, times: validMs == null ? null : [validMs / 1000], values: flipRows(d, ny, nx), res: g.res };
  }

  /** A field of a regional model, kept as the file holds it (one point in
      step each way when step > 1): { desc (its WidgetGrids grid), times,
      values }; an error when the file is not the size of the model's grid. */
  function toModelGrid(d, ny, nx, validMs, model, step) {
    var full = Grids.of(model, ny, nx);
    return { desc: Grids.thin(full, step || 1), times: validMs == null ? null : [validMs / 1000], values: Grids.thinValues(d, full, step || 1) };
  }

  /** Rows of a field flipped north to south, plus a column at +180. */
  function flipRows(d, ny, nx) {
    var cols = nx + 1, out = new Float32Array(ny * cols);
    for (var r = 0; r < ny; r++) {
      var src = (ny - 1 - r) * nx, dst = r * cols;
      out.set(d.subarray(src, src + nx), dst);
      out[dst + nx] = d[src];
    }
    return out;
  }

  function gridAxes(ny, nx) {
    var res = 180 / (ny - 1), lats = [], lons = [], i;
    for (i = 0; i < ny; i++) lats.push(90 - i * res);
    for (i = 0; i <= nx; i++) lons.push(-180 + i * res);
    return { lats: lats, lons: lons, res: res };
  }

  var TAIL_BYTES = 262144;    // the file's end read at once (headers and chunk indexes)
  var KEEP_HOURS = 3;          // a kept wind further from now than this is not shown

  // The 2 m temperature goes through the same loading as a wind level,
  // under this key; the model's ground height (one static file) under SURFACE.
  var TEMP_KEY = 't2m', SURFACE_KEY = 'hsurf';
  var DATA_BASE = 'https://openmeteo.s3.amazonaws.com/data/';

  /** The model's ground height per cell, which its temperature is valid at. */
  function SURFACE_URL(model, dataBase) { return (dataBase || DATA_BASE) + Native.folder(model) + '/static/HSURF.om'; }

  /** Key of a kept wind: one per model and level. */
  function cacheKey(model, level) { return model + ':' + level; }

  /** Whether a kept wind is close enough to now to be shown. */
  function usableKept(entry, nowMs, maxHours) {
    if (!entry || !(entry.validMs >= 0)) return false;
    return Math.abs(nowMs - entry.validMs) <= (maxHours || KEEP_HOURS) * 3600e3;
  }

  // ── What the page keeps on disk ─────────────────────────────────────
  // The QtWebEngine cache size setting limits the HTTP cache alone, and
  // clearHttpCache() empties that alone: IndexedDB is limited and emptied
  // here. Beside each object store, an index holds each entry's size and the
  // last time it was used, so the oldest go first without reading the data.
  var STORE_VERSION = 2;         // 1: no index, nothing compressed
  var PACK_FROM = 65536;         // typed arrays from this size are compressed
  var TOUCH_MS = 3600e3;         // an entry's last use is written this often
  var TRIM_DELAY_MS = 5000;
  var CLEARED_KEY = 'awwCacheCleared';
  /** Every store of the page: [database, object store]. */
  var STORES = [['awwOpenData', 'wind'], ['awwAnim', 'frames'], ['awwNativeGrid', 'tables']];
  var made = {}, gate = Promise.resolve(), budget = 0, trimTimer = null;

  var ARRAYS = typeof Uint8Array === 'undefined' ? {} : {
    Int8Array: Int8Array, Uint8Array: Uint8Array, Uint8ClampedArray: Uint8ClampedArray,
    Int16Array: Int16Array, Uint16Array: Uint16Array, Int32Array: Int32Array,
    Uint32Array: Uint32Array, Float32Array: Float32Array, Float64Array: Float64Array
  };

  function through(bytes, stream) {
    return new Response(new Blob([bytes]).stream().pipeThrough(stream)).arrayBuffer();
  }

  /** { value, bytes }: value as it is stored (its large typed arrays
      gzipped) and about the room it takes. */
  function pack(v) {
    if (v && ARRAYS[v.constructor && v.constructor.name] && ArrayBuffer.isView(v)) {
      // A copy of the view alone: a subarray would store its whole buffer.
      var own = v.slice(), type = v.constructor.name;
      var raw = { value: own, bytes: own.byteLength };
      if (own.byteLength < PACK_FROM || typeof CompressionStream === 'undefined') return Promise.resolve(raw);
      return through(new Uint8Array(own.buffer), new CompressionStream('gzip')).then(function (z) {
        return z.byteLength < own.byteLength ? { value: { awwGzip: new Uint8Array(z), type: type }, bytes: z.byteLength } : raw;
      });
    }
    if (Array.isArray(v)) {
      if (!v.length || typeof v[0] !== 'object') return Promise.resolve({ value: v, bytes: 8 * v.length });
      return Promise.all(v.map(pack)).then(function (all) {
        return { value: all.map(function (p) { return p.value; }), bytes: all.reduce(function (n, p) { return n + p.bytes; }, 0) };
      });
    }
    if (v && Object.getPrototypeOf(v) && Object.getPrototypeOf(Object.getPrototypeOf(v)) === null) {
      var names = Object.keys(v);
      return Promise.all(names.map(function (n) { return pack(v[n]); })).then(function (all) {
        var out = {}, bytes = 0;
        all.forEach(function (p, i) { out[names[i]] = p.value; bytes += p.bytes; });
        return { value: out, bytes: bytes };
      });
    }
    return Promise.resolve({ value: v, bytes: typeof v === 'string' ? 2 * v.length : 8 });
  }

  /** What pack() stored, as it was. */
  function unpack(v) {
    if (!v || typeof v !== 'object' || ArrayBuffer.isView(v)) return Promise.resolve(v);
    if (v.awwGzip) {
      return through(v.awwGzip, new DecompressionStream('gzip')).then(function (b) { return new ARRAYS[v.type](b); });
    }
    if (Array.isArray(v)) {
      return v.length && typeof v[0] === 'object' ? Promise.all(v.map(unpack)) : Promise.resolve(v);
    }
    var names = Object.keys(v);
    return Promise.all(names.map(function (n) { return unpack(v[n]); })).then(function (all) {
      var out = {};
      all.forEach(function (x, i) { out[names[i]] = x; });
      return out;
    });
  }

  /** The browser's IndexedDB as a small key/value store (object store
      storeName of database dbName): get, put, keys, del, and entries
      ([{ key, bytes, used }]) for trimming. Storage can be missing or
      refused (a private profile): every call then gives null and the data
      are read from the files each time. The kept wind uses it, and the
      animation's pictures (WidgetAnim.frameStore). */
  function idbStore(dbName, storeName) {
    var database = dbName || 'awwOpenData', name = storeName || 'wind', index = name + '-index';
    var id = database + '/' + name;
    if (made[id]) return made[id];
    var opening = null;
    function open() {
      if (!opening) {
        opening = new Promise(function (resolve, reject) {
          var r = indexedDB.open(database, STORE_VERSION);
          r.onupgradeneeded = function () {
            // What an older version stored is dropped: large and unindexed.
            [name, index].forEach(function (n) {
              if (r.result.objectStoreNames.contains(n)) r.result.deleteObjectStore(n);
              r.result.createObjectStore(n);
            });
          };
          r.onsuccess = function () {
            var db = r.result;
            // Another page is emptying the storage: let it.
            db.onversionchange = function () { db.close(); opening = null; };
            resolve(db);
          };
          r.onerror = function () { reject(r.error); };
        });
      }
      return opening;
    }
    function run(mode, op) {
      return gate.then(open).then(function (db) {
        return new Promise(function (resolve, reject) {
          var tx = db.transaction([name, index], mode), req = op(tx.objectStore(name), tx.objectStore(index));
          tx.oncomplete = function () { resolve(req && req.result !== undefined ? req.result : null); };
          tx.onerror = function () { reject(tx.error); };
          tx.onabort = function () { reject(tx.error); };
        });
      }).catch(function () { return null; });
    }
    function touch(key) {
      run('readwrite', function (s, i) {
        var r = i.get(key);
        r.onsuccess = function () {
          var e = r.result, now = Date.now();
          if (e && now - e.used > TOUCH_MS) i.put({ bytes: e.bytes, used: now }, key);
        };
        return null;
      });
    }
    var store = made[id] = {
      get: function (key) {
        return run('readonly', function (s) { return s.get(key); }).then(function (v) {
          if (v === null) return null;
          touch(key);
          return unpack(v).catch(function () { return null; });
        });
      },
      put: function (key, value) {
        return pack(value).then(function (p) {
          return run('readwrite', function (s, i) {
            i.put({ bytes: p.bytes, used: Date.now() }, key);
            s.put(p.value, key);
            return null;
          });
        }).then(function () { trimSoon(); return null; }, function () { return null; });
      },
      keys: function () { return run('readonly', function (s) { return s.getAllKeys(); }).then(function (k) { return k || []; }); },
      del: function (keys) {
        return run('readwrite', function (s, i) {
          keys.forEach(function (k) { s.delete(k); i.delete(k); });
          return null;
        });
      },
      entries: function () {
        return run('readonly', function (s, i) {
          var k = i.getAllKeys(), v = i.getAll();
          return {
            get result() {
              return k.result.map(function (key, n) { return { key: key, bytes: v.result[n].bytes, used: v.result[n].used }; });
            }
          };
        }).then(function (list) { return list || []; });
      }
    };
    return store;
  }

  /** Past maxBytes in all the stores together, drop the entries used the
      longest ago, down to nine tenths of it. Resolves to how many went. */
  function trimStores(stores, maxBytes) {
    return Promise.all(stores.map(function (s) { return s.entries(); })).then(function (lists) {
      var all = [], total = 0;
      lists.forEach(function (list, n) {
        list.forEach(function (e) { total += e.bytes; all.push({ store: n, key: e.key, bytes: e.bytes, used: e.used }); });
      });
      if (!(maxBytes > 0) || total <= maxBytes) return 0;
      all.sort(function (a, b) { return a.used - b.used; });
      var drop = stores.map(function () { return []; }), count = 0;
      while (count < all.length && total > 0.9 * maxBytes) {
        drop[all[count].store].push(all[count].key);
        total -= all[count].bytes;
        count++;
      }
      return Promise.all(drop.map(function (keys, n) { return keys.length ? stores[n].del(keys) : null; })).then(function () {
        console.log('[cache] ' + count + ' stored entries dropped, the oldest');
        return count;
      });
    });
  }

  function allStores() { return STORES.map(function (s) { return idbStore(s[0], s[1]); }); }

  /** One trim a moment after the last writes. */
  function trimSoon() {
    if (!(budget > 0) || trimTimer) return;
    trimTimer = setTimeout(function () {
      trimTimer = null;
      trimStores(allStores(), budget).catch(function () {});
    }, TRIM_DELAY_MS);
  }

  function dropDatabase(name) {
    return new Promise(function (resolve) {
      var r = indexedDB.deleteDatabase(name);
      r.onsuccess = r.onerror = r.onblocked = function () { resolve(); };
    });
  }

  /** Called once as the page loads, before any store is used. clearToken:
      the time "Clear Cache" was last asked (ISO text); newer than the one
      handled here, every database is deleted first. maxBytes: the room for
      all the stores (0: no limit). */
  function initStorage(opts) {
    budget = opts.maxBytes > 0 ? opts.maxBytes : 0;
    var token = opts.clearToken || '', local = opts.local;
    var done = '';
    try { done = local.getItem(CLEARED_KEY) || ''; } catch (e) {}
    if (token > done) {
      gate = Promise.all(STORES.map(function (s) { return dropDatabase(s[0]); })).then(function () {
        try { local.setItem(CLEARED_KEY, token); } catch (e) {}
        console.log('[cache] stored map data deleted');
      });
    }
    trimSoon();
    return gate;
  }

  /* The open-data wind of one model, per level: the kept wind straight away
     (kept), then the latest file when it is newer (load). latest.json is read
     at most every recheckMs. Every failure gives null, and the map then keeps
     the API grids at every zoom, as before. */
  function Loader(opts) {
    opts = opts || {};
    this.model = opts.model || 'ecmwf_ifs025';
    this.step = opts.step || 1;  // a regional grid read one point in step each way
    this.base = opts.base || BASE;
    this.dataBase = opts.dataBase || DATA_BASE;
    this.store = opts.store || idbStore();
    this.fetch = opts.fetchFn || function (u, init) { return fetch(u, init); };
    this.importReader = opts.importReader;
    this.recheckMs = opts.recheckMs == null ? 600000 : opts.recheckMs;
    this.now = opts.now || function () { return Date.now(); };
    this.res = 0.25;             // degrees; read from the file once one is in
    this.grids = {};
    this.urls = {};
    this.checkedAt = {};
    this.loading = {};
    this.surface = null;
    this.surfaceLoading = null;
    // Where the tables of the native grids are kept across page loads
    // (null: read again on each load).
    this.nativeStore = opts.nativeStore !== undefined ? opts.nativeStore : sharedNativeStore();
  }

  var nativeStoreMade;
  /** The page's store of native-grid tables, null without IndexedDB. */
  function sharedNativeStore() {
    if (nativeStoreMade === undefined) nativeStoreMade = typeof indexedDB === 'undefined' ? null : idbStore('awwNativeGrid', 'tables');
    return nativeStoreMade;
  }

  /** The table putting model's native cells back on its regular grid
      (WidgetNative.tableFor), read through this loader. */
  Loader.prototype.nativeTable = function (model) {
    return Native.tableFor(model, this._nativeOpts());
  };

  Loader.prototype._nativeOpts = function () {
    return { fetch: this.fetch, importReader: this.importReader, dataBase: this.dataBase, store: this.nativeStore, now: this.now };
  };

  Loader.prototype._use = function (level, entry) {
    var grid = level === TEMP_KEY ? toScalarGrid(entry.d, entry.ny, entry.nx, entry.validMs)
      : toGrid(entry.du, entry.dv, entry.ny, entry.nx, entry.validMs, level);
    this.res = grid.res;
    this.grids[level] = grid;
    this.urls[level] = entry.url;
    return grid;
  };

  /** The kept wind of a level when recent enough, else null. */
  Loader.prototype.kept = function (level) {
    var self = this;
    return Promise.resolve(this.store.get(cacheKey(this.model, level))).then(function (entry) {
      return usableKept(entry, self.now()) ? self._use(level, entry) : null;
    }).catch(function () { return null; });
  };

  /** { grid, changed } with the latest file's wind, changed when it was
      read now; null on failure. */
  Loader.prototype.load = function (level) {
    var self = this, now = this.now();
    if (this.loading[level]) return this.loading[level];
    if (this.grids[level] && now - this.checkedAt[level] < this.recheckMs) {
      return Promise.resolve({ grid: this.grids[level], changed: false });
    }
    var t0 = now;
    this.loading[level] = this.fetch(this.base + Native.folder(this.model) + '/latest.json', { cache: 'no-store' }).then(function (r) {
      if (!r.ok) throw new Error('latest.json ' + r.status);
      return r.json();
    }).then(function (latest) {
      self.checkedAt[level] = now;
      var f = fileUrl(latest, self.model, now, self.base);
      if (f.url === self.urls[level] && self.grids[level]) return { grid: self.grids[level], changed: false };
      return self._read(f, level).then(function (entry) {
        entry.ref = latest.reference_time;
        self.store.put(cacheKey(self.model, level), entry);
        var grid = self._use(level, entry);
        console.log('[wind] open data: ' + f.url.split('/').slice(-3).join('/') + ' ' + level + ' read in ' + (self.now() - t0) + ' ms');
        return { grid: grid, changed: true };
      });
    }).catch(function (err) {
      console.warn('[wind] open data: ' + err);
      return null;
    }).then(function (res) {
      self.loading[level] = null;
      return res;
    });
    return this.loading[level];
  };

  /** The kept temperature when recent enough, else null. */
  Loader.prototype.keptTemp = function () { return this.kept(TEMP_KEY); };

  /** { grid, changed } with the latest file's temperature; null on failure. */
  Loader.prototype.loadTemp = function () { return this.load(TEMP_KEY); };

  /** The model's ground height, read once and then kept for good (it does
      not change between runs); null when it cannot be read. */
  Loader.prototype.loadSurface = function () {
    var self = this, key = cacheKey(this.model, SURFACE_KEY);
    if (this.surface) return Promise.resolve(this.surface);
    if (this.surfaceLoading) return this.surfaceLoading;
    this.surfaceLoading = Promise.resolve(this.store.get(key)).catch(function () { return null; }).then(function (entry) {
      if (entry && entry.d) return entry;
      return self._readVars({ url: SURFACE_URL(self.model, self.dataBase), validMs: null }, null).then(function (e) {
        var kept = { url: e.url, ny: e.ny, nx: e.nx, d: e.data[0] };
        self.store.put(key, kept);
        return kept;
      });
    }).then(function (entry) {
      self.surface = Grids.of(self.model) ? toModelGrid(entry.d, entry.ny, entry.nx, null, self.model, self.step)
        : toScalarGrid(entry.d, entry.ny, entry.nx, null);
      return self.surface;
    }).catch(function (err) {
      console.warn('[temp] model ground height: ' + err);
      return null;
    }).then(function (grid) {
      self.surfaceLoading = null;
      return grid;
    });
    return this.surfaceLoading;
  };

  /** The fields of a level in one file: { url, validMs, ny, nx, du, dv },
      or { …, d } for the temperature. */
  Loader.prototype._read = function (f, level) {
    var temp = level === TEMP_KEY;
    return this._readVars(f, temp ? ['temperature_2m'] : varNames(level)).then(function (e) {
      var out = { url: e.url, validMs: e.validMs, ny: e.ny, nx: e.nx };
      if (temp) out.d = e.data[0];
      else { out.du = e.data[0]; out.dv = e.data[1]; }
      return out;
    });
  };

  /** Named fields of a file, all the same size: { url, validMs, ny, nx,
      data: [Float32Array] }. names null reads the root itself, for a file
      holding a single field (HSURF.om). A file of a native folder (one
      row of cells) comes back on its model's old regular grid. */
  Loader.prototype._readVars = function (f, names) {
    var self = this, lib = null, native = Native.modelOfUrl(f.url);
    // The table is asked for along with the file, not after it.
    var table = native ? this.nativeTable(native) : null;
    if (table) table.catch(function () {});
    return this.importReader().then(function (m) {
      lib = m;
      return lib.OmFileReader.create(new TailBackend(f.url, TAIL_BYTES, self.fetch));
    }).then(function (root) {
      if (!names) return [root];
      var kids = [];
      for (var i = 0; i < root.numberOfChildren(); i++) kids.push(root.getChild(i));
      return Promise.all(kids).then(function (all) {
        return names.map(function (n) {
          var k = all.filter(function (c) { return c && c.getName() === n; })[0];
          if (!k) throw new Error('no ' + n + ' in ' + f.url);
          return k;
        });
      });
    }).then(function (vars) {
      var dims = vars[0].getDimensions(), ny = Number(dims[0]), nx = Number(dims[1]);
      var args = {
        type: lib.OmDataType.FloatArray,
        ranges: [{ start: 0, end: ny }, { start: 0, end: nx }],
        ioSizeMax: BigInt(1048576),
        ioSizeMerge: BigInt(65536)
      };
      return Promise.all(vars.map(function (v) { return v.read(args); })).then(function (data) {
        if (!native) return { url: f.url, validMs: f.validMs, ny: ny, nx: nx, data: data };
        if (ny !== 1) throw new Error(f.url + ' is ' + ny + ' x ' + nx + ', not a row of cells');
        return Native.toRegular(native, nx, data, !names, self._nativeOpts()).then(function (g) {
          return { url: f.url, validMs: f.validMs, ny: g.ny, nx: g.nx, data: g.data };
        });
      });
    });
  };

  return {
    BASE: BASE, fileUrl: fileUrl, varNames: varNames, mergeRanges: mergeRanges, TailBackend: TailBackend,
    toGrid: toGrid, toScalarGrid: toScalarGrid, toModelGrid: toModelGrid, gridOf: function (model, step) { return Grids.thin(Grids.of(model), step || 1); }, traffic: traffic, SURFACE_URL: SURFACE_URL, cacheKey: cacheKey, usableKept: usableKept, idbStore: idbStore, trimStores: trimStores, initStorage: initStorage, Loader: Loader
  };
})();

if (typeof PARAMS !== 'undefined' && typeof indexedDB !== 'undefined') {
  WidgetOpenData.initStorage({
    clearToken: PARAMS.get('cacheclear'), maxBytes: (+PARAMS.get('storemax') || 0) * 1048576,
    local: window.localStorage
  });
}

if (typeof module !== 'undefined' && module.exports) { module.exports = WidgetOpenData; }
