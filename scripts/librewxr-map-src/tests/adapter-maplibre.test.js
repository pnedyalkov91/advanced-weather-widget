'use strict';
// Unit tests for the frame layers of glue-adapter-maplibre.js, on a fake
// MapLibre. The page globals the adapter reads are stubbed here.
// Run: node --test scripts/librewxr-map-src/tests/*.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

/** A fake MapLibre map: sources, layers and events, no drawing. */
class FakeMap {
  constructor() {
    this.handlers = {};
    this.sources = {};
    this.layers = [];
    this.loadedSources = {};
  }
  on(e, f) { (this.handlers[e] = this.handlers[e] || []).push(f); }
  once(e, f) { const g = (x) => { this.off(e, g); f(x); }; this.on(e, g); }
  off(e, f) { this.handlers[e] = (this.handlers[e] || []).filter((h) => h !== f); }
  fire(e, data) { (this.handlers[e] || []).slice().forEach((f) => f(data || {})); }
  addControl(c) { (this.controls = this.controls || []).push(c); }
  removeControl(c) { this.controls = (this.controls || []).filter((x) => x !== c); }
  getSource(id) { return this.sources[id]; }
  addSource(id, s) {
    this.sources[id] = Object.assign({
      uploads: 0, plays: 0, pauses: 0,
      setData(d) { this.data = d; },
      setTiles(t) { this.tiles = t; },
      setCoordinates(c) { this.coordinates = c; },
      play() { this.plays++; },
      pause() { this.pauses++; }
    }, s);
  }
  removeSource(id) { delete this.sources[id]; }
  getLayer(id) { return this.layers.find((l) => l.id === id); }
  // Layers in drawing order: a layer added or moved before another goes right under it.
  addLayer(l, before) {
    const layer = Object.assign({ layout: {}, paint: {} }, l, { layout: Object.assign({}, l.layout), paint: Object.assign({}, l.paint) });
    const i = before ? this.layers.findIndex((x) => x.id === before) : -1;
    if (i >= 0) this.layers.splice(i, 0, layer); else this.layers.push(layer);
  }
  removeLayer(id) { this.layers = this.layers.filter((l) => l.id !== id); }
  getLayersOrder() { return this.layers.map((l) => l.id); }
  moveLayer(id, before) {
    this.moves = (this.moves || 0) + 1;
    const l = this.getLayer(id);
    if (!l) return;
    this.removeLayer(id);
    const i = before ? this.layers.findIndex((x) => x.id === before) : -1;
    if (i >= 0) this.layers.splice(i, 0, l); else this.layers.push(l);
  }
  getStyle() { return { layers: this.layers, sources: this.sources }; }
  isSourceLoaded(id) {
    if (!this.sources[id]) throw new Error('There is no source with ID ' + id);
    return !!this.loadedSources[id];
  }
  setPaintProperty(id, k, v) { const l = this.getLayer(id); if (l) l.paint[k] = v; }
  setLayoutProperty(id, k, v) { const l = this.getLayer(id); if (l) l.layout[k] = v; }
  setProjection() {}
  // The style MapLibre loads: the one given, through transformStyle if any.
  setStyle(style, opts) {
    this.loadedStyle = opts && opts.transformStyle ? opts.transformStyle(this.getStyle(), style) : style;
  }
  setSky(sky) { this.sky = sky; }
  setLight(l) { this.light = l; }
  triggerRepaint() { this.repaints = (this.repaints || 0) + 1; }
  getContainer() { return { clientWidth: 800, clientHeight: 330, querySelector: () => null, insertBefore() {} }; }
  // 20 px a degree, (6, 48) in the middle.
  project(ll) { return { x: 400 + (ll[0] - 6) * 20, y: 165 - (ll[1] - 48) * 20 }; }
  getBearing() { return 0; }
  getPitch() { return 0; }
  getMinZoom() { return 0; }
  getMaxZoom() { return 12; }
  setMinZoom() {}
  getCenter() { return { lat: 48, lng: 6 }; }
  getZoom() { return 5; }
}

function loadAdapter(globals, opts = {}) {
  const src = fs.readFileSync(path.join(__dirname, '../glue-adapter-maplibre.js'), 'utf8');
  let map = null;
  const ctx = {
    console, clearTimeout, clearInterval, Date, Math, String,
    // The page's long timers (25 s wait, the Sun every minute) must not keep the test alive.
    setTimeout: (f, t) => { const h = setTimeout(f, t); if (t > 1000) h.unref(); return h; },
    setInterval: (f, t) => setInterval(f, t).unref(),
    PARAMS: new URLSearchParams(''),
    PROJECTION_INIT: 'flat', DAYNIGHT_INIT: false, BG_CURRENT: 'osm-dark',
    FALLBACK_BG: { dark: { url: 'https://tiles/{z}/{x}/{y}.png' }, light: { url: 'https://tiles/{z}/{x}/{y}.png' } },
    resolveBg: (id) => ({ url: 'https://' + id + '/{z}/{x}/{y}.png' }),
    WidgetEarth: require('../glue-earth.js'),
    document: {
      hidden: false,
      addEventListener() {},
    },
    ImageData: function (data, w, h) { this.data = data; this.width = w; this.height = h; },
    createImageBitmap: (img) => Promise.resolve(img),
    GLOW_INIT: null, NIGHTDEPTH_INIT: null,
  };
  Object.assign(ctx, globals);
  vm.runInNewContext(src + '\nthis.WidgetMapLibreAdapter = WidgetMapLibreAdapter;', ctx);
  const protocols = {};
  const markers = [];
  const parallel = { n: 16, workers: 1 };
  const maplibregl = {
    Map: function (opts) { map = new FakeMap(); map.opts = opts; return map; },
    addProtocol: (name, handler) => { protocols[name] = handler; },
    setMaxParallelImageRequests: (n) => { parallel.n = n; },
    setWorkerCount: (n) => { parallel.workers = n; },
    NavigationControl: function () {},
    AttributionControl: function (opts) { this.opts = opts || {}; },
    Marker: function () {
      // The default marker's SVG, its shadow a black group of ellipses.
      const shadow = { removed: false, remove() { this.removed = true; } };
      const el = { querySelector: (sel) => (sel === 'g[fill="#000000"]' ? shadow : null) };
      this.shadow = shadow;
      this.getElement = () => el;
      this.setLngLat = () => this;
      this.addTo = () => { markers.push(this); return this; };
    },
  };
  const adapter = ctx.WidgetMapLibreAdapter(maplibregl);
  adapter.createMap('lv-map', { lat: 48, lon: 6, zoom: 6, maxZoom: 12 });
  if (opts.load !== false) map.fire('load');
  return { adapter, map, ctx, protocols, markers, parallel };
}

const tick = () => new Promise((r) => setTimeout(r, 0));

// The weather layers as MapLibre ids, scrambled, over a base map layer.
function stackMap() {
  const r = loadAdapter();
  const ids = ['lv-lines', 'lv-anim-lv-layer-radar-1', 'lv-clouds-gl', 'lv-temp-gl', 'lv-iso-gl', 'lv-alerts-fill',
    'lv-anim-lv-layer-radar-2', 'lv-iso-label', 'lv-precip-gl', 'lv-anim-lv-layer-sat-1', 'lv-night', 'lv-pres-gl', 'lv-aq-gl-pm10'];
  r.map.layers = [{ id: 'base-water' }].concat(ids.map((id) => ({ id })));
  return r;
}
const weather = (map) => map.getLayersOrder().filter((id) => id.indexOf('lv-') === 0);

test('the weather layers stack in the default order, bottom to top, the isobars over the colors, the lines over all', () => {
  const { adapter, map } = stackMap();
  adapter.restack();
  assert.equal(map.getLayersOrder()[0], 'base-water');
  assert.deepEqual(weather(map), ['lv-night', 'lv-aq-gl-pm10', 'lv-pres-gl', 'lv-temp-gl', 'lv-clouds-gl', 'lv-precip-gl', 'lv-iso-gl', 'lv-iso-label',
    'lv-anim-lv-layer-sat-1', 'lv-alerts-fill', 'lv-anim-lv-layer-radar-1', 'lv-anim-lv-layer-radar-2', 'lv-lines']);
});

test('an order from the widget: first on top; the radar frames keep their own order; a missing layer after its neighbour of the default', () => {
  const { adapter, map } = stackMap();
  adapter.setLayerOrder(['temperature', 'clouds', 'radar', 'nonsense', 'isobars', 'clouds']);
  // temperature, pressure, ..., airquality, clouds, radar, satellite, isobars, precipitation
  assert.deepEqual(weather(map), ['lv-night', 'lv-precip-gl', 'lv-iso-gl', 'lv-iso-label',
    'lv-anim-lv-layer-sat-1', 'lv-alerts-fill', 'lv-anim-lv-layer-radar-1', 'lv-anim-lv-layer-radar-2', 'lv-clouds-gl', 'lv-aq-gl-pm10', 'lv-pres-gl', 'lv-temp-gl',
    'lv-lines']);
});

test('the isobars take their place in the stack: over the colors when put on top', () => {
  const { adapter, map } = stackMap();
  adapter.setLayerOrder(['isobars', 'radar', 'satellite', 'precipitation', 'clouds', 'temperature', 'pressure', 'humidity', 'dewpoint', 'airquality']);
  assert.deepEqual(weather(map), ['lv-night', 'lv-aq-gl-pm10', 'lv-pres-gl', 'lv-temp-gl', 'lv-clouds-gl', 'lv-precip-gl', 'lv-anim-lv-layer-sat-1',
    'lv-alerts-fill', 'lv-anim-lv-layer-radar-1', 'lv-anim-lv-layer-radar-2', 'lv-iso-gl', 'lv-iso-label', 'lv-lines']);
});

test('a stack already in order moves nothing, a layer added on top goes back to its place', () => {
  const { adapter, map } = stackMap();
  adapter.restack();
  map.moves = 0;
  adapter.restack();
  assert.equal(map.moves, 0);
  map.addLayer({ id: 'lv-humidity-gl' });
  map.fire('styledata');
  assert.deepEqual(weather(map).slice(0, 4), ['lv-night', 'lv-aq-gl-pm10', 'lv-humidity-gl', 'lv-pres-gl']);
});

test('the place marker has no shadow', () => {
  const { markers } = loadAdapter();
  assert.equal(markers.length, 1);
  assert.equal(markers[0].shadow.removed, true);
});

test('a frame layer destroyed while loading settles at once, not 25 s later', async () => {
  const { adapter } = loadAdapter();
  const handle = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar');
  let calls = 0;
  adapter.onLayerReady(handle, () => calls++);
  adapter.destroyFrameLayer(handle);
  assert.equal(calls, 0, 'not from inside the destroy: the viewer is still clearing its cache');
  await tick();
  assert.equal(calls, 1);
});

test('onLayerReady says whether the tiles came: true loaded, false on a tile error', () => {
  const { adapter, map } = loadAdapter();
  const good = adapter.createFrameLayer('https://radar/a/{z}/{x}/{y}.webp', 'radar');
  const bad = adapter.createFrameLayer('https://radar/b/{z}/{x}/{y}.webp', 'radar');
  const got = {};
  adapter.onLayerReady(good, (ok) => { got.good = ok; });
  adapter.onLayerReady(bad, (ok) => { got.bad = ok; });
  map.loadedSources[good.sourceId] = true;
  map.fire('sourcedata', { sourceId: good.sourceId });
  const warn = console.warn;
  console.warn = () => {};
  try { map.fire('error', { sourceId: bad.sourceId, error: { message: 'Failed to fetch' } }); } finally { console.warn = warn; }
  assert.deepEqual(got, { good: true, bad: false });
});

test('a frame layer that loads settles once, on its source data', async () => {
  const { adapter, map } = loadAdapter();
  const handle = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar');
  let calls = 0;
  adapter.onLayerReady(handle, () => calls++);
  map.loadedSources[handle.sourceId] = true;
  map.fire('sourcedata', { sourceId: handle.sourceId });
  map.fire('sourcedata', { sourceId: handle.sourceId });
  adapter.destroyFrameLayer(handle);
  await tick();
  assert.equal(calls, 1);
});

test('a base map change on the globe loads the new style already on the globe', () => {
  // A style without projection is a flat map: MapLibre would hold the
  // globe's minimum zoom as a flat one there, and the globe came back bigger.
  const { adapter, map, ctx } = loadAdapter();
  adapter.setProjection('globe');
  ctx.BG_CURRENT = 'cyclosm';
  adapter.setBasemap('light');
  assert.equal(map.loadedStyle.projection.type, 'globe');
  assert.ok(map.loadedStyle.sources['lv-base'], 'the base map is still there');
});

/** The darkest night and the lightest day in the shade tile of the whole world, 0..1. */
async function shadeOf(map, protocols) {
  const url = map.getSource('lv-night').tiles[0].replace('{z}/{x}/{y}', '0/0/0');
  const name = url.slice(0, url.indexOf('://'));
  const px = (await protocols[name]({ url, type: 'image' }, new AbortController())).data.data;
  let night = 0, day = 0;
  for (let k = 0; k < px.length; k += 4) {
    if (px[k] === 0) night = Math.max(night, px[k + 3]);
    else day = Math.max(day, px[k + 3]);
  }
  return { night: night / 255, day: day / 255 };
}

test('day and night on: one raster of tiles made by the page, 40 % dark at its deepest by default; the glow follows the Sun', async () => {
  const { adapter, map, protocols } = loadAdapter();
  adapter.setDayNight(true);
  assert.equal(map.getLayer('lv-night').type, 'raster');
  assert.equal(map.getSource('lv-night').type, 'raster', 'tiles: the globe extends them to the poles');
  assert.equal(map.getLayer('lv-day'), undefined, 'no layer of its own for the day');
  assert.ok(Math.abs((await shadeOf(map, protocols)).night - 0.4) <= 1 / 255);
  assert.equal(map.light.anchor, 'map');
});

/** A stand-in for the chip's layer class (WidgetTemp.TempLayerGL.GLLayer). */
function fakeGL() {
  function GLLayer(id, fs, draw) { this.id = id; this.type = 'custom'; this.fs = fs; this.draw = draw; this.onFail = null; }
  return { TempLayerGL: { GLLayer, CAPS_FS: 'caps-fs' } };
}
/** The uniforms the night's layer gives the chip: { u_sun: [..], u_ln: [..] }. */
function nightUniforms(map) {
  const got = {}, gl = { uniform3f(l, a, b, c) { got[l] = [a, b, c]; }, uniform2f(l, a, b) { got[l] = [a, b]; } };
  assert.equal(map.getLayer('lv-night').draw(gl, { u_sun: 'u_sun', u_ln: 'u_ln' }), true);
  return got;
}

test('with the chip, the night is one layer it draws: no tiles made again for each picture', () => {
  const { adapter, map } = loadAdapter({ WidgetTemp: fakeGL() });
  const E = require('../glue-earth.js');
  adapter.setDayNight(true);
  assert.equal(map.getLayer('lv-night').type, 'custom');
  assert.equal(map.getLayer('lv-night').fs, E.NIGHT_FS);
  assert.equal(map.getSource('lv-night'), undefined, 'no tiles');
  const t = Date.UTC(2026, 10, 14, 12), sun = E.subsolarPoint(new Date(t));
  const before = map.repaints || 0;
  adapter.setSkyTime(t);
  assert.ok(map.repaints > before, 'drawn again');
  const want = E.shadeUniforms(sun, 0.4, 0.07), u = nightUniforms(map);
  assert.deepEqual(u.u_sun, [...want.sun], 'the Sun of the picture');
  assert.deepEqual(u.u_ln, [...want.ln], '40 % dark, the veil of a dark map over the day');
  adapter.setNightDepth(60);
  assert.deepEqual(nightUniforms(map).u_ln, [...E.shadeUniforms(sun, 0.6, 0.07).ln], 'the darkness live');
  adapter.setBasemap('light');
  assert.equal(nightUniforms(map).u_ln[1], 0, 'no veil on a light map');
  adapter.setDayNight(false);
  assert.equal(map.getLayer('lv-night'), undefined);
});

test('a map with its own night (nightScale) is darker at night, the others keep the setting', async () => {
  const resolveBg = (id) => id === 'versatiles-satellite'
    ? { url: 'https://sat/{z}/{x}/{y}.png', dark: true, nightScale: 1.5 }
    : { url: 'https://' + id + '/{z}/{x}/{y}.png' };
  const E = require('../glue-earth.js');
  const chip = loadAdapter({ WidgetTemp: fakeGL(), resolveBg, BG_CURRENT: 'versatiles-satellite' });
  chip.adapter.setDayNight(true);
  const t = Date.UTC(2026, 10, 14, 12), sun = E.subsolarPoint(new Date(t));
  chip.adapter.setSkyTime(t);
  assert.ok(Math.abs(nightUniforms(chip.map).u_ln[0] - E.shadeUniforms(sun, 0.6, 0).ln[0]) < 1e-9, '40 % x 1.5');
  chip.adapter.setNightDepth(80);
  assert.ok(Math.abs(nightUniforms(chip.map).u_ln[0] - E.shadeUniforms(sun, 0.95, 0).ln[0]) < 1e-9, 'never past 95 %');
  chip.ctx.BG_CURRENT = 'osm-dark';
  assert.ok(Math.abs(nightUniforms(chip.map).u_ln[0] - E.shadeUniforms(sun, 0.8, 0).ln[0]) < 1e-9, 'another map: the setting as it is');
  const tiles = loadAdapter({ resolveBg, BG_CURRENT: 'versatiles-satellite' });
  tiles.adapter.setDayNight(true);
  assert.ok(Math.abs((await shadeOf(tiles.map, tiles.protocols)).night - 0.6) <= 1 / 255, 'the tiles too');
});

test('with the chip, the night stays right over the base map, under the lights', () => {
  const { adapter, map } = loadAdapter({ WidgetTemp: fakeGL() });
  adapter.setDayNight(true);
  const order = map.getLayersOrder();
  assert.equal(order.indexOf('lv-lights'), order.indexOf('lv-night') + 1);
});

test('the chip cannot build the night\'s shader: back to the tiles', async () => {
  const { adapter, map, protocols } = loadAdapter({ WidgetTemp: fakeGL() });
  adapter.setDayNight(true);
  map.getLayer('lv-night').onFail();
  await new Promise((r) => setTimeout(r, 5));
  assert.equal(map.getLayer('lv-night').type, 'raster');
  assert.ok(Math.abs((await shadeOf(map, protocols)).night - 0.4) <= 1 / 255);
});

test('the darkness of the night comes from the widget, and changes live', async () => {
  const { adapter, map, protocols } = loadAdapter({ NIGHTDEPTH_INIT: '60' });
  adapter.setDayNight(true);
  assert.ok(Math.abs((await shadeOf(map, protocols)).night - 0.6) <= 1 / 255, 'from the page address');
  const tiles = map.getSource('lv-night').tiles[0];
  adapter.setNightDepth(25);
  assert.notEqual(map.getSource('lv-night').tiles[0], tiles, 'new tiles asked for');
  assert.ok(Math.abs((await shadeOf(map, protocols)).night - 0.25) <= 1 / 255, 'live');
  adapter.setNightDepth('x');
  assert.ok(Math.abs((await shadeOf(map, protocols)).night - 0.25) <= 1 / 255, 'unreadable: unchanged');
  adapter.setDayNight(false);
  adapter.setNightDepth(50);
  adapter.setDayNight(true);
  assert.ok(Math.abs((await shadeOf(map, protocols)).night - 0.5) <= 1 / 255, 'kept while off');
  assert.equal(adapter.getNightDepth(), 50);
});

/** The night at the equator under a longitude, 0..1 (tile 0/0/0): the
    black only, not the light veil a dark map lays over the day. */
async function shadeAt(map, protocols, lon) {
  const url = map.getSource('lv-night').tiles[0].replace('{z}/{x}/{y}', '0/0/0');
  const name = url.slice(0, url.indexOf('://'));
  const px = (await protocols[name]({ url, type: 'image' }, new AbortController())).data.data;
  const c = Math.min(127, Math.floor(((lon + 540) % 360) / 360 * 128));
  const k = (64 * 128 + c) * 4;
  return px[k] === 0 ? px[k + 3] / 255 : 0;
}

test('the night and the glow follow the time of the picture shown, then come back to now', async () => {
  const { adapter, map, protocols } = loadAdapter();
  const E = require('../glue-earth.js');
  adapter.setDayNight(true);
  // Twelve hours apart: noon at one longitude, midnight there after.
  const t = Date.UTC(2026, 10, 14, 12), sun = E.subsolarPoint(new Date(t));
  adapter.setSkyTime(t);
  assert.deepEqual(map.light.position, E.sunLightPosition(sun), 'the glow at the picture\'s Sun');
  assert.equal(await shadeAt(map, protocols, sun.lon), 0, 'day under the Sun of the picture');
  assert.ok(await shadeAt(map, protocols, sun.lon + 180) > 0.3, 'night on the other side');
  adapter.setSkyTime(t + 12 * 3600e3);
  assert.ok(await shadeAt(map, protocols, sun.lon) > 0.3, 'twelve hours on: night there');
  assert.equal(await shadeAt(map, protocols, sun.lon + 180), 0, 'and day on the other side');
  // The animation stops: back to now.
  adapter.setSkyTime(null);
  const now = E.subsolarPoint(new Date());
  assert.ok(Math.abs(map.light.position[1] - E.sunLightPosition(now)[1]) < 0.5, 'the glow at today\'s Sun');
  assert.equal(await shadeAt(map, protocols, now.lon), 0, 'day under today\'s Sun');
});

test('the glow moves at once: a light that fades to its new place keeps the map drawing between two pictures', () => {
  const { adapter, map } = loadAdapter();
  const atOnce = (what) => ['position', 'color', 'intensity'].forEach((p) => {
    const t = map.light[p + '-transition'];
    assert.deepEqual([t.duration, t.delay], [0, 0], p + ', ' + what);
  });
  adapter.setDayNight(true);
  adapter.setSkyTime(Date.UTC(2026, 10, 14, 12));
  atOnce('the Sun of the picture');
  adapter.setDayNight(false);
  atOnce('the even light');
});

test('day and night off: no night, and the glow no longer follows the Sun', () => {
  const { adapter, map } = loadAdapter();
  adapter.setDayNight(true);
  adapter.setDayNight(false);
  assert.equal(map.getLayer('lv-night'), undefined);
  assert.equal(map.getSource('lv-night'), undefined);
  assert.equal(map.light.anchor, 'viewport');
});

test('day and night on a dark map: a light veil over the day, as much as before', async () => {
  const { adapter, map, protocols } = loadAdapter();
  adapter.setDayNight(true);
  assert.ok(Math.abs((await shadeOf(map, protocols)).day - 0.07) <= 1 / 255);
});

/** How much the globe's atmosphere blends in with the widest view (zoom 0). */
const blendAtZoom0 = (map) => map.sky['atmosphere-blend'][4];

test('the glow of the atmosphere is 30 % of full strength unless the widget says otherwise', () => {
  assert.ok(Math.abs(blendAtZoom0(loadAdapter().map) - 0.15) < 1e-9);
  assert.ok(Math.abs(blendAtZoom0(loadAdapter({ GLOW_INIT: '80' }).map) - 0.4) < 1e-9);
  assert.ok(Math.abs(blendAtZoom0(loadAdapter({ GLOW_INIT: 'x' }).map) - 0.15) < 1e-9, 'unreadable: default');
});

test('setGlow sets the glow live, from none to full strength', () => {
  const { adapter, map } = loadAdapter();
  adapter.setGlow(100);
  assert.equal(blendAtZoom0(map), 0.5);
  adapter.setGlow(0);
  assert.equal(blendAtZoom0(map), 0);
  adapter.setGlow(250);
  assert.equal(blendAtZoom0(map), 0.5, 'held within 0..100');
  assert.equal(adapter.getGlow(), 100);
});

/** Frame layers the map draws now (not held back with visibility none). */
const shownFrames = (map) => map.layers.filter((l) => /^lv-layer-/.test(l.id) && l.layout.visibility !== 'none').map((l) => l.id);
function sixFrames(adapter) {
  const handles = [0, 1, 2, 3, 4, 5].map(() => adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar'));
  adapter.setFrameOpacity(handles[0], 0.8);
  return handles;
}

test('after a move, the hidden frames come back two at a time, each pair once the map is idle', () => {
  const { adapter, map } = loadAdapter();
  sixFrames(adapter);
  map.fire('movestart');
  assert.equal(shownFrames(map).length, 1, 'only the frame on screen while moving');
  map.fire('moveend');
  assert.equal(shownFrames(map).length, 1, 'not before the map has its own tiles: a zoom goes on by steps');
  map.fire('idle');
  assert.equal(shownFrames(map).length, 3);
  map.fire('idle');
  assert.equal(shownFrames(map).length, 5);
  map.fire('idle');
  assert.equal(shownFrames(map).length, 6);
});

test('a new move cuts the frames coming back short', () => {
  const { adapter, map } = loadAdapter();
  sixFrames(adapter);
  map.fire('movestart');
  map.fire('moveend');
  map.fire('idle');
  map.fire('movestart');
  assert.equal(shownFrames(map).length, 1);
  map.fire('moveend');
  map.fire('idle');
  assert.equal(shownFrames(map).length, 3, 'one pair per idle, not two');
});

test('a frame the viewer waits for or shows comes back at once', () => {
  const { adapter, map } = loadAdapter();
  const h = sixFrames(adapter);
  map.fire('movestart');
  map.fire('moveend');
  adapter.onLayerReady(h[5], () => {});
  assert.ok(shownFrames(map).includes(h[5].layerId), 'waited for');
  adapter.setFrameOpacity(h[4], 0.5);
  assert.ok(shownFrames(map).includes(h[4].layerId), 'shown');
  map.fire('idle');
  map.fire('idle');
  assert.equal(shownFrames(map).length, 6);
});

test('a frame held back stays so when a base map change puts the layers back', () => {
  const { adapter, map, ctx } = loadAdapter();
  sixFrames(adapter);
  map.fire('movestart');
  map.fire('moveend');
  map.fire('idle');
  ctx.BG_CURRENT = 'cyclosm';
  adapter.setBasemap('dark');
  map.layers = [];
  map.fire('style.load');
  assert.equal(shownFrames(map).length, 3);
});

test('a light theme on the same base map takes the light veil off the day', async () => {
  const { adapter, map, protocols } = loadAdapter();
  adapter.setDayNight(true);
  const tiles = map.getSource('lv-night').tiles[0];
  adapter.setBasemap('light');
  assert.notEqual(map.getSource('lv-night').tiles[0], tiles, 'new tiles asked for');
  assert.equal((await shadeOf(map, protocols)).day, 0);
});

/** What glue-prepare.js gives the page: a preparation the test can watch. */
function preparation(active) {
  return { active, begins: 0, ends: 0,
    begin() { this.active = true; this.begins++; },
    end() { this.active = false; this.ends++; },
    preparing() { return this.active; } };
}
/** An adapter on a hidden page that prepares in `mode`, with the viewer's
    moveend callback counted. */
function hiddenPage(mode) {
  const prep = preparation(true);
  const page = loadAdapter({ PREPARE_MODE: mode, widgetPrepare: prep,
    document: { hidden: true, visibilityState: 'hidden', addEventListener() {} } });
  page.prep = prep;
  page.moves = 0;
  page.adapter.onViewportChange(() => page.moves++);
  return page;
}
/** Every source loaded, as when the map has its tiles. */
function allLoaded(map) { for (const id in map.sources) map.loadedSources[id] = true; }

test('first image: the preparation ends once the shown image and the base map are in', () => {
  const { adapter, map, prep } = hiddenPage('first');
  const h = adapter.createFrameLayer('https://radar/1/{z}/{x}/{y}.webp', 'radar');
  map.fire('render');
  assert.equal(prep.ends, 0, 'no image shown yet');
  adapter.setFrameOpacity(h, 0.8);
  map.fire('render');
  assert.equal(prep.ends, 0, 'tiles still loading');
  allLoaded(map);
  map.fire('render');
  assert.equal(prep.ends, 1);
  map.fire('render');
  assert.equal(prep.ends, 1, 'once');
});

test('first image: a hidden page does not pass map moves to the viewer', () => {
  // A move restarts the viewer's preload of every image: page hidden, only
  // the shown image is prepared.
  const page = hiddenPage('first');
  page.map.fire('moveend');
  assert.equal(page.moves, 0);
  page.ctx.document.visibilityState = 'visible';
  page.ctx.document.hidden = false;
  page.map.fire('moveend');
  assert.equal(page.moves, 1, 'on screen, as before');
});

test('whole animation: once the shown image is in, the viewer preloads all, and the preparation waits for them', () => {
  const page = hiddenPage('all'), { adapter, map, prep } = page;
  const shown = adapter.createFrameLayer('https://radar/1/{z}/{x}/{y}.webp', 'radar');
  adapter.setFrameOpacity(shown, 0.8);
  allLoaded(map);
  map.fire('render');
  assert.equal(page.moves, 1, 'the preload is asked');
  assert.equal(prep.ends, 0);
  const other = adapter.createFrameLayer('https://radar/2/{z}/{x}/{y}.webp', 'radar');
  adapter.onLayerReady(other, () => {});
  map.fire('render');
  assert.equal(prep.ends, 0, 'an image still loading');
  allLoaded(map);
  map.fire('sourcedata', { sourceId: other.sourceId });
  map.fire('render');
  assert.equal(prep.ends, 1);
  assert.equal(page.moves, 1, 'asked once');
});

test('a new image while hidden, after a preparation, starts another one', () => {
  const { adapter, map, prep } = hiddenPage('first');
  const h = adapter.createFrameLayer('https://radar/1/{z}/{x}/{y}.webp', 'radar');
  adapter.setFrameOpacity(h, 0.8);
  allLoaded(map);
  map.fire('render');
  assert.equal(prep.active, false);
  adapter.createFrameLayer('https://radar/2/{z}/{x}/{y}.webp', 'radar');
  assert.equal(prep.begins, 1);
  assert.equal(prep.active, true);
});

test('no preparation asked: map moves reach the viewer as before', () => {
  const page = loadAdapter({ document: { hidden: true, visibilityState: 'hidden', addEventListener() {} } });
  let moves = 0;
  page.adapter.onViewportChange(() => moves++);
  page.map.fire('moveend');
  assert.equal(moves, 1);
  page.adapter.createFrameLayer('https://radar/1/{z}/{x}/{y}.webp', 'radar');
  page.map.fire('render');
});

// === Temperature layer ===
const ids = (map) => map.layers.map((l) => l.id);
const provider = () => Promise.resolve(new Uint8ClampedArray(256 * 256 * 4));

test('the temperature goes right over the base map and the night, under the frames', () => {
  const { adapter, map } = loadAdapter({ DAYNIGHT_INIT: true });
  adapter.createFrameLayer('https://radar/a/{z}/{x}/{y}.webp', 'radar');
  adapter.createFrameLayer('https://radar/b/{z}/{x}/{y}.webp', 'radar');
  adapter.setTempTiles(provider, 1, 0.45);
  // The fake map only holds the layers added at run time: lv-base is in the style.
  const order = ids(map).filter((id) => id.indexOf('lv-') === 0);
  // The lights of the towns right over the night, under the weather.
  assert.deepEqual(order.slice(0, 3), ['lv-night', 'lv-lights', 'lv-temp']);
  assert.ok(order[3].indexOf('lv-layer-radar-') === 0);
  assert.equal(map.getLayer('lv-temp').paint['raster-opacity'], 0.45);
  const src = map.getSource('lv-temp-src');
  assert.equal(src.type, 'raster');
  assert.deepEqual([...src.tiles], ['lvtemp://1/{z}/{x}/{y}']);
  // Drawn on 256 px, shown on 512: a quarter of the tiles to draw and of the elevation to fetch.
  assert.equal(src.tileSize, 512);
});

test('the temperature tiles come from the layer, z/x/y and the abort signal passed on', async () => {
  const { adapter, protocols } = loadAdapter();
  const asked = [];
  const ctl = new AbortController();
  adapter.setTempTiles((z, x, y, signal) => {
    asked.push([z, x, y, signal]);
    return Promise.resolve(new Uint8ClampedArray(256 * 256 * 4).fill(9));
  }, 3, 0.45);
  const res = await protocols.lvtemp({ url: 'lvtemp://3/5/16/11' }, ctl);
  assert.deepEqual(asked, [[5, 16, 11, ctl.signal]]);
  assert.equal(res.data.width, 256);
  assert.equal(res.data.data[0], 9);
});

test('new temperature tiles: same source, new tile address', () => {
  const { adapter, map } = loadAdapter();
  adapter.setTempTiles(provider, 1, 0.45);
  adapter.setTempTiles(provider, 2, 0.45);
  assert.deepEqual([...map.getSource('lv-temp-src').tiles], ['lvtemp://2/{z}/{x}/{y}']);
  assert.equal(ids(map).filter((id) => id === 'lv-temp').length, 1);
});

test('the night switched on later still goes under the temperature', () => {
  const { adapter, map } = loadAdapter();
  adapter.setTempTiles(provider, 1, 0.45);
  adapter.setDayNight(true);
  const order = ids(map).filter((id) => id.indexOf('lv-') === 0);
  assert.ok(order.indexOf('lv-night') < order.indexOf('lv-temp'));
});

test('a satellite frame added later still goes over the temperature', () => {
  const { adapter, map } = loadAdapter();
  adapter.setTempTiles(provider, 1, 0.45);
  const sat = adapter.createFrameLayer('https://sat/{z}/{x}/{y}.webp', 'satellite');
  assert.ok(ids(map).indexOf('lv-temp') < ids(map).indexOf(sat.layerId));
});

test('a base map change puts the temperature back, at the same place', () => {
  const { adapter, map, ctx } = loadAdapter();
  const radar = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar');
  adapter.setTempTiles(provider, 4, 0.3);
  ctx.BG_CURRENT = 'cyclosm';
  adapter.setBasemap('light');
  // What MapLibre does with a new style: only its own layers and sources are left.
  map.layers = []; map.sources = {};
  for (const l of map.loadedStyle.layers) map.addLayer(l);
  for (const id in map.loadedStyle.sources) map.addSource(id, map.loadedStyle.sources[id]);
  map.fire('style.load');
  const order = ids(map);
  assert.ok(order.indexOf('lv-temp') > order.indexOf('lv-base'));
  assert.ok(order.indexOf('lv-temp') < order.indexOf(radar.layerId));
  assert.equal(map.getLayer('lv-temp').paint['raster-opacity'], 0.3);
  assert.deepEqual([...map.getSource('lv-temp-src').tiles], ['lvtemp://4/{z}/{x}/{y}']);
});

test('after a base map change, the page is told once the adapter has put its own layers back', () => {
  const { adapter, map, ctx } = loadAdapter();
  adapter.setTempTiles(provider, 4, 0.3);
  const seen = [];
  adapter.onRestyle(() => seen.push(!!map.getLayer('lv-temp')));
  ctx.BG_CURRENT = 'cyclosm';
  adapter.setBasemap('light');
  assert.deepEqual(seen, []);
  map.layers = []; map.sources = {};
  for (const l of map.loadedStyle.layers) map.addLayer(l);
  for (const id in map.loadedStyle.sources) map.addSource(id, map.loadedStyle.sources[id]);
  map.fire('style.load');
  assert.deepEqual(seen, [true]);
});

test('setTempOpacity changes the layer only; clearTemp removes layer and source', async () => {
  const { adapter, map, protocols } = loadAdapter();
  adapter.setTempTiles(provider, 1, 0.45);
  adapter.setTempOpacity(0.8);
  assert.equal(map.getLayer('lv-temp').paint['raster-opacity'], 0.8);
  adapter.clearTemp();
  assert.equal(map.getLayer('lv-temp'), undefined);
  assert.equal(map.getSource('lv-temp-src'), undefined);
  // A tile asked for just before: empty.
  const res = await protocols.lvtemp({ url: 'lvtemp://1/0/0/0' }, new AbortController());
  assert.equal(res.data.data.every((v) => v === 0), true);
});

test('setDataAttribution adds the Open-Meteo line once, and takes it away', () => {
  const { adapter, map } = loadAdapter();
  const lines = () => map.controls.filter((c) => c.opts && c.opts.customAttribution).map((c) => c.opts.customAttribution);
  assert.deepEqual(lines(), []);
  adapter.setDataAttribution(true);
  adapter.setDataAttribution(true);
  assert.equal(lines().length, 1);
  assert.ok(/open-meteo\.com/.test(lines()[0]));
  adapter.setDataAttribution(false);
  assert.deepEqual(lines(), []);
  assert.equal(map.controls.filter((c) => c instanceof Object && 'opts' in c).length, 1, 'one attribution control at a time');
});

test('temperature tiles given before the style loads show once it has', () => {
  const { adapter, map } = loadAdapter({}, { load: false });
  adapter.setTempTiles(provider, 2, 0.45);
  assert.equal(map.getLayer('lv-temp'), undefined);
  map.fire('load');
  assert.ok(map.getLayer('lv-temp'));
  assert.deepEqual([...map.getSource('lv-temp-src').tiles], ['lvtemp://2/{z}/{x}/{y}']);
});

// === Coasts and borders over the color layers ===
const LINES = { type: 'FeatureCollection', features: [] };
const linesGlobals = (fetched) => ({
  fetch: (url) => { fetched.push(url); return Promise.resolve({ ok: true, arrayBuffer: () => Promise.resolve('bin') }); },
  WidgetEarth: Object.assign({}, require('../glue-earth.js'), { decodeLines: (b) => (b === 'bin' ? LINES : null) })
});

test('the temperature brings the coasts and borders, on top of the stack, over the frames too', async () => {
  const fetched = [];
  const { adapter, map } = loadAdapter(linesGlobals(fetched));
  const radar = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar');
  adapter.setTempTiles(provider, 1, 0.45);
  await tick(); await tick();
  const order = ids(map);
  assert.ok(order.indexOf('lv-temp') < order.indexOf(radar.layerId));
  assert.equal(order[order.length - 1], 'lv-lines');
  assert.equal(map.getLayer('lv-lines').type, 'line');
  assert.equal(map.getSource('lv-lines-src').data, LINES);
  // The widget's own file, read once.
  assert.deepEqual(fetched, ['vendor/coast-borders.bin']);
});

// The value of a linear ['interpolate', ['linear'], ['zoom'], z0, v0, ...] at a zoom.
function widthAt(expr, zoom) {
  const stops = expr.slice(3);
  if (zoom <= stops[0]) return stops[1];
  for (let i = 2; i < stops.length; i += 2) {
    if (zoom <= stops[i]) {
      const t = (zoom - stops[i - 2]) / (stops[i] - stops[i - 2]);
      return stops[i - 1] + t * (stops[i + 1] - stops[i - 1]);
    }
  }
  return stops[stops.length - 1];
}

test('the lines are thicker on the whole globe, where they are dense and small', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setLines('pressure', true);
  await tick(); await tick();
  const width = map.getLayer('lv-lines').paint['line-width'];
  assert.equal(JSON.stringify(width.slice(0, 3)), '["interpolate",["linear"],["zoom"]]');
  // The whole globe sits around zoom 1 in the widget.
  assert.ok(widthAt(width, 1) >= 1.3);
  assert.ok(widthAt(width, 0) >= widthAt(width, 2));
  // Close in, as before.
  assert.ok(Math.abs(widthAt(width, 6) - 1.2) < 1e-9);
  assert.ok(Math.abs(widthAt(width, 10) - 1.8) < 1e-9);
});

test('the lines width: a factor on the whole curve, halo too, drawn lines and new ones', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setLines('pressure', true);
  await tick(); await tick();
  const at6 = (id) => widthAt(map.getLayer(id).paint['line-width'], 6);
  adapter.setLinesWidth(2);
  assert.ok(Math.abs(at6('lv-lines') - 2.4) < 1e-9);
  // The halo follows the line, its margin stays the same.
  assert.ok(Math.abs(at6('lv-lines-halo') - 3.4) < 1e-9);
  // Out of range: kept within 0.5 and 3.
  adapter.setLinesWidth(10);
  assert.ok(Math.abs(at6('lv-lines') - 3.6) < 1e-9);
  // From the page's address at start, before the lines exist.
  const b = loadAdapter(Object.assign(linesGlobals([]), { LINES_WIDTH_INIT: '1.5' }));
  b.adapter.setLines('pressure', true);
  await tick(); await tick();
  assert.ok(Math.abs(widthAt(b.map.getLayer('lv-lines').paint['line-width'], 6) - 1.8) < 1e-9);
});

test('a thin light halo under the dark lines, so they still show over the night', async () => {
  const { adapter, map } = loadAdapter(Object.assign(linesGlobals([]), { BG_CURRENT: 'osm-standard' }));
  adapter.setLines('pressure', true);
  await tick(); await tick();
  const order = ids(map), halo = map.getLayer('lv-lines-halo'), line = map.getLayer('lv-lines');
  assert.equal(order.indexOf('lv-lines-halo') + 1, order.indexOf('lv-lines'), 'right under the lines: ' + order.join());
  assert.equal(halo.type, 'line');
  assert.equal(halo.source, 'lv-lines-src', 'the same lines');
  for (const z of [0, 1, 2, 4, 6, 10]) {
    assert.ok(Math.abs(widthAt(halo.paint['line-width'], z) - widthAt(line.paint['line-width'], z) - 1) < 1e-9, '0.5 px each side at zoom ' + z);
  }
  assert.match(halo.paint['line-color'], /^rgba\(2\d\d, 2\d\d, 2\d\d, 0\.\d+\)$/, 'light, see-through');
  assert.equal(halo.paint['line-blur'], 1, 'soft');
  assert.match(line.paint['line-color'], /^rgba\(20, 20, 20, /, 'the line stays dark');
  adapter.setLines('pressure', false);
  assert.equal(map.getLayer('lv-lines-halo').layout.visibility, 'none', 'hidden with the lines');
  adapter.setLines('pressure', true);
  assert.equal(map.getLayer('lv-lines-halo').layout.visibility, 'visible');
  assert.equal(ids(map).filter((id) => id === 'lv-lines-halo').length, 1, 'made once');
});

// === The lines follow the base map's tone ===
const toneOf = (map) => ({ line: map.getLayer('lv-lines').paint['line-color'], halo: map.getLayer('lv-lines-halo').paint['line-color'] });
const isLightInk = (c) => /^rgba\(24\d, 24\d, 24\d, /.test(c);
const isDarkInk = (c) => /^rgba\(\d, \d, \d, /.test(c) || /^rgba\(20, 20, 20, /.test(c);

test('on a dark base map the lines are light, in a dark halo', async () => {
  const { adapter, map } = loadAdapter(Object.assign(linesGlobals([]), { BG_CURRENT: 'osm-dark' }));
  adapter.setLines('pressure', true);
  await tick(); await tick();
  const c = toneOf(map);
  assert.ok(isLightInk(c.line), 'light line: ' + c.line);
  assert.ok(isDarkInk(c.halo), 'dark halo: ' + c.halo);
});

test('on a light base map the lines stay dark, in a light halo', async () => {
  const { adapter, map } = loadAdapter(Object.assign(linesGlobals([]), { BG_CURRENT: 'openfreemap-positron' }));
  adapter.setLines('pressure', true);
  await tick(); await tick();
  const c = toneOf(map);
  assert.ok(isDarkInk(c.line), 'dark line: ' + c.line);
  assert.match(c.halo, /^rgba\(2\d\d, 2\d\d, 2\d\d, /);
});

test('the base map entry says if it is dark; "auto" follows the theme', async () => {
  // The entry wins over the name...
  const a = loadAdapter(Object.assign(linesGlobals([]), { BG_CURRENT: 'osm-standard', resolveBg: () => ({ url: 'https://x/{z}/{x}/{y}.png', dark: true }) }));
  a.adapter.setLines('pressure', true);
  await tick(); await tick();
  assert.ok(isLightInk(toneOf(a.map).line));
  // ...and "auto" is dark in the dark theme, light in the light one.
  for (const [theme, light] of [['dark', true], ['light', false]]) {
    const b = loadAdapter(Object.assign(linesGlobals([]), { BG_CURRENT: 'auto', PARAMS: new URLSearchParams('theme=' + theme) }));
    b.adapter.setLines('pressure', true);
    await tick(); await tick();
    assert.equal(isLightInk(toneOf(b.map).line), light, theme);
  }
});

test('choosing another base map, or theme, repaints the lines already drawn', async () => {
  const { adapter, map, ctx } = loadAdapter(Object.assign(linesGlobals([]), { BG_CURRENT: 'osm-standard' }));
  adapter.setLines('pressure', true);
  await tick(); await tick();
  assert.ok(isDarkInk(toneOf(map).line));
  ctx.BG_CURRENT = 'openfreemap-dark';
  adapter.setBasemap('dark');
  assert.ok(isLightInk(toneOf(map).line), 'light on the dark map');
  assert.ok(isDarkInk(toneOf(map).halo));
  ctx.BG_CURRENT = 'osm-standard';
  adapter.setBasemap('light');
  assert.ok(isDarkInk(toneOf(map).line), 'and back');
});

// === City names over the color layers ===
const PLACES = JSON.stringify({ v: 1, langs: ['de', 'fr'], c: [
  [600, 4800, 0, 'Strasbourg', ['Straßburg', '']],
  [1000, 5000, 0, 'Far', ['', '']],
  [650, 4850, 4, 'Small', ['', '']]
] });
function citiesHarness(opts) {
  opts = opts || {};
  const drawn = [], canvases = [], fetched = [];
  const ctx2d = {
    setTransform() {}, clearRect() {}, beginPath() {}, arc() {}, stroke() {}, fill() {}, strokeText() {},
    fillText(t) { drawn.push(t); }, measureText: (t) => ({ width: 8 * t.length })
  };
  const globals = Object.assign({}, linesGlobals([]), {
    window: { devicePixelRatio: 1 }, TextDecoder,
    // The places as plain JSON (the page's gunzip lets what is not gzipped through).
    fetch: (url) => {
      fetched.push(url);
      if (!/places/.test(url)) return Promise.resolve({ ok: true, arrayBuffer: () => Promise.resolve('bin') });
      if (opts.failPlaces) return Promise.reject(new Error('404'));
      return Promise.resolve({ ok: true, arrayBuffer: () => Promise.resolve(new TextEncoder().encode(PLACES).buffer) });
    },
    document: { hidden: false, addEventListener() {}, createElement: () => { const c = { style: {}, width: 0, height: 0, getContext: () => ctx2d }; canvases.push(c); return c; } }
  }, opts.globals || {});
  const h = loadAdapter(globals);
  return Object.assign(h, { drawn, canvases, places: () => fetched.filter((u) => /places/.test(u)) });
}

test('city names: nothing is read or drawn until a color layer is on', async () => {
  const h = citiesHarness();
  h.adapter.redrawCities();
  await tick(); await tick();
  assert.deepEqual(h.places(), []);
  assert.equal(h.adapter.citiesState(), null);
  assert.equal(h.canvases.length, 0);
});

test('city names: a raster base map gets none added, its own are in the picture', async () => {
  const h = citiesHarness();
  h.adapter.setLines('pressure', true);
  h.adapter.redrawCities();
  await tick(); await tick(); await tick();
  h.adapter.redrawCities();
  assert.deepEqual(h.places(), []);
  assert.equal(h.adapter.citiesState(), null);
  assert.deepEqual(h.drawn, []);
});

test('a layer that asks for the lines before the style loads gets them once it has', async () => {
  // The widget switches the radar on as soon as the page is up, which can
  // be before MapLibre's 'load' (the popup closed, the page kept loaded).
  const { adapter, map } = loadAdapter(linesGlobals([]), { load: false });
  adapter.setLines('radar', true);
  assert.equal(map.getLayer('lv-lines'), undefined);
  map.fire('load');
  await tick(); await tick();
  assert.ok(linesVisible(map));
});

test('the lines are fetched once, whatever asks for them', async () => {
  const fetched = [];
  const { adapter } = loadAdapter(linesGlobals(fetched));
  adapter.setTempTiles(provider, 1, 0.45);
  adapter.clearTemp();
  adapter.setTempTiles(provider, 2, 0.45);
  adapter.setLines('pressure', true);
  await tick(); await tick();
  assert.equal(fetched.length, 1);
});

const linesVisible = (map) => !!map.getLayer('lv-lines') && map.getLayer('lv-lines').layout.visibility !== 'none';

test('the lines stay while one layer still wants them, then only hide', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setTempTiles(provider, 1, 0.45);
  adapter.setLines('pressure', true);
  await tick(); await tick();
  adapter.clearTemp();
  assert.ok(linesVisible(map));
  const source = map.getSource('lv-lines-src');
  adapter.setLines('pressure', false);
  assert.equal(linesVisible(map), false);
  // Kept, tiles and all: the next color layer shows them at once.
  assert.equal(map.getSource('lv-lines-src'), source);
});

test('one color layer for another: the same lines, never made again', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  const radar = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar');
  adapter.setTempTiles(provider, 1, 0.45);
  await tick(); await tick();
  const source = map.getSource('lv-lines-src'), layer = map.getLayer('lv-lines');
  adapter.clearTemp();
  adapter.setLines('pressure', true);
  adapter.addLayer({ id: 'lv-pres-gl', type: 'custom' });
  assert.equal(map.getSource('lv-lines-src'), source);
  assert.equal(map.getLayer('lv-lines'), layer);
  assert.ok(linesVisible(map));
  adapter.setLines('pressure', false);
  adapter.setTempTiles(provider, 2, 0.45);
  const order = ids(map);
  assert.ok(order.indexOf('lv-temp') < order.indexOf('lv-lines'), order.join());
  assert.ok(order.indexOf(radar.layerId) < order.indexOf('lv-lines'));
  assert.ok(linesVisible(map));
});

test('the night switched on later goes under the lines kept hidden', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setTempTiles(provider, 1, 0.45);
  await tick(); await tick();
  adapter.clearTemp();
  adapter.setDayNight(true);
  assert.ok(ids(map).indexOf('lv-night') < ids(map).indexOf('lv-lines'));
});

test('turned off before the file arrives: no lines', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setTempTiles(provider, 1, 0.45);
  adapter.clearTemp();
  await tick(); await tick();
  assert.equal(linesVisible(map), false);
});

test('a color layer of another script goes at its place through addLayer(), under the frames and the lines', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  const radar = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar');
  assert.equal(adapter.beforeFor('lv-lines'), undefined);
  assert.equal(adapter.beforeFor('lv-pres-gl'), radar.layerId);
  assert.equal(adapter.beforeFor('some-label'), undefined);
  adapter.setLines('pressure', true);
  await tick(); await tick();
  adapter.addLayer({ id: 'lv-pres-gl', type: 'custom' });
  const order = ids(map);
  assert.ok(order.indexOf('lv-pres-gl') < order.indexOf(radar.layerId));
  assert.ok(order.indexOf(radar.layerId) < order.indexOf('lv-lines'));
});

test('a satellite frame added later goes over the temperature, under the lines', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setTempTiles(provider, 1, 0.45);
  await tick(); await tick();
  const sat = adapter.createFrameLayer('https://sat/{z}/{x}/{y}.webp', 'satellite');
  assert.ok(ids(map).indexOf('lv-temp') < ids(map).indexOf(sat.layerId));
  assert.ok(ids(map).indexOf(sat.layerId) < ids(map).indexOf('lv-lines'));
});

test('the animation: the lines go over its satellite and radar images, the satellite under the radar, raised or not', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setLines('satellite', true);
  await tick(); await tick();
  const sat = adapter.createFrameLayer('https://sat/{z}/{x}/{y}.webp', 'satellite', { anim: true });
  const radar = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar', { anim: true });
  const check = () => {
    const order = ids(map);
    assert.ok(order.indexOf(sat.layerId) < order.indexOf(radar.layerId));
    assert.ok(order.indexOf(radar.layerId) < order.indexOf('lv-lines'));
  };
  check();
  adapter.raise(sat);
  adapter.raise(radar);
  check();
});

test('the animation: a weather layer goes under its satellite and radar images, so the radar is over all', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setLines('precipitation', true);
  await tick(); await tick();
  const sat = adapter.createFrameLayer('https://sat/{z}/{x}/{y}.webp', 'satellite', { anim: true });
  const radar = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar', { anim: true });
  adapter.raise(radar);
  adapter.raise(sat);
  // Added, or put back on top as the precipitation and clouds do after a change of the style.
  adapter.addLayer({ id: 'lv-precip-gl', type: 'custom' });
  const order = ids(map);
  assert.ok(order.indexOf('lv-precip-gl') < order.indexOf(sat.layerId));
  assert.ok(order.indexOf(sat.layerId) < order.indexOf(radar.layerId));
  assert.ok(order.indexOf(radar.layerId) < order.indexOf('lv-lines'));
});

test('the animation: images made before the lines come, then the lines: the images go under them', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  const viewer = adapter.createFrameLayer('https://radar/live/{z}/{x}/{y}.webp', 'radar');   // the live view's, hidden
  const sats = [1, 2, 3].map((n) => adapter.createFrameLayer('https://sat/' + n + '/{z}/{x}/{y}.webp', 'satellite', { anim: true }));
  const radar = adapter.createFrameLayer('https://radar/{z}/{x}/{y}.webp', 'radar', { anim: true });
  adapter.setLines('satellite', true);
  await tick(); await tick();
  const order = ids(map);
  for (const sat of sats) assert.ok(order.indexOf(sat.layerId) < order.indexOf(radar.layerId), sat.layerId);
  assert.ok(order.indexOf(radar.layerId) < order.indexOf('lv-lines'));
});

test('a base map change puts the lines back over the temperature', async () => {
  const { adapter, map, ctx } = loadAdapter(linesGlobals([]));
  adapter.setTempTiles(provider, 4, 0.3);
  await tick(); await tick();
  ctx.BG_CURRENT = 'cyclosm';
  adapter.setBasemap('light');
  map.layers = []; map.sources = {};
  for (const l of map.loadedStyle.layers) map.addLayer(l);
  for (const id in map.loadedStyle.sources) map.addSource(id, map.loadedStyle.sources[id]);
  map.fire('style.load');
  const order = ids(map);
  // The light edge of the lines, then the lines.
  assert.equal(order.indexOf('lv-lines-halo'), order.indexOf('lv-temp') + 1);
  assert.equal(order.indexOf('lv-lines'), order.indexOf('lv-temp') + 2);
  assert.equal(map.getSource('lv-lines-src').data, LINES);
});

test('lines switched off: none drawn, even wanted; back on, they come back', async () => {
  const { adapter, map } = loadAdapter(linesGlobals([]));
  adapter.setTempTiles(provider, 1, 0.45);
  await tick(); await tick();
  adapter.setLinesShown(false);
  assert.equal(linesVisible(map), false);
  adapter.setLinesShown(true);
  assert.ok(linesVisible(map));
  assert.equal(ids(map).indexOf('lv-lines'), ids(map).indexOf('lv-temp') + 2, 'over their light edge');
});

test('the widget can open the page with the lines off, and nothing is fetched', async () => {
  const fetched = [];
  const { adapter, map } = loadAdapter(Object.assign(linesGlobals(fetched), { LINES_INIT: false }));
  adapter.setTempTiles(provider, 1, 0.45);
  await tick(); await tick();
  assert.equal(map.getLayer('lv-lines'), undefined);
  assert.deepEqual(fetched, []);
  assert.equal(adapter.getLinesShown(), false);
});

test('frameLoaded: a frame held back during a move has no tiles at the new scale', () => {
  const { adapter, map } = loadAdapter();
  const h = sixFrames(adapter);
  h.forEach((x) => { map.loadedSources[x.sourceId] = true; });
  assert.equal(adapter.frameLoaded(h[3]), true);
  map.fire('movestart');
  assert.equal(adapter.frameLoaded(h[3]), false, 'held: its loaded state is from before the zoom');
  assert.equal(adapter.frameLoaded(h[0]), true, 'the frame on screen keeps loading');
});

function countedMap() {
  const { adapter, map } = loadAdapter();
  const v = { zoom: 5, bounds: [0, 40, 10, 50] };
  map.getZoom = () => v.zoom;
  map.getBounds = () => ({ getWest: () => v.bounds[0], getSouth: () => v.bounds[1], getEast: () => v.bounds[2], getNorth: () => v.bounds[3] });
  return { adapter, map, v };
}

test('frameCounted: a held frame counts as in only where it was in before (same zoom, same area)', () => {
  const { adapter, map, v } = countedMap();
  const h = sixFrames(adapter);
  h.forEach((x, i) => { map.loadedSources[x.sourceId] = i !== 4; });
  map.fire('render');
  // Read by the bar while the map stands: what is in is noted.
  h.forEach((x) => adapter.frameCounted(x));
  // A zoom never seen: every held frame has to come, nothing counts.
  map.fire('movestart');
  v.zoom = 6.2; v.bounds = [3, 43, 7, 47];
  assert.equal(adapter.frameCounted(h[3]), false, 'a new scale: a real download');
  // Back to the zoom seen, within the area seen: from the cache, counted.
  v.zoom = 5.1; v.bounds = [1, 41, 9, 49];
  assert.equal(adapter.frameCounted(h[3]), true);
  assert.equal(adapter.frameCounted(h[4]), false, 'it was still loading there');
  // Same zoom, out of the area seen: its tiles have to come.
  v.bounds = [8, 41, 16, 49];
  assert.equal(adapter.frameCounted(h[3]), false);
  // Back on the map and loaded there once drawn: noted, counted from then on.
  map.fire('moveend');
  map.fire('idle'); map.fire('idle'); map.fire('idle');
  map.fire('render');
  map.loadedSources[h[3].sourceId] = true;
  assert.equal(adapter.frameCounted(h[3]), true);
  map.fire('movestart');
  assert.equal(adapter.frameCounted(h[3]), true);
  // On the map again where it was in: a moment of reloading does not make
  // the bar go down and up.
  map.fire('moveend');
  map.fire('idle'); map.fire('idle'); map.fire('idle');
  map.loadedSources[h[3].sourceId] = false;
  assert.equal(adapter.frameCounted(h[3]), true);
});

test('frameCounted: a frame back on the map is not noted before it has been drawn (its tiles asked for)', () => {
  const { adapter, map, v } = countedMap();
  const h = sixFrames(adapter);
  h.forEach((x) => { map.loadedSources[x.sourceId] = true; });
  // Made, not drawn yet: MapLibre says loaded with no tile asked for.
  assert.equal(adapter.frameCounted(h[3]), false);
  map.fire('render');
  assert.equal(adapter.frameCounted(h[3]), true);
  map.fire('movestart');
  v.zoom = 7; v.bounds = [4, 44, 6, 46];
  map.fire('moveend');
  map.fire('idle'); map.fire('idle'); map.fire('idle');
  // Shown again at the new zoom, before the map drew it: still "loaded".
  assert.equal(adapter.frameCounted(h[3]), false, 'not taken as in at a zoom never drawn');
  map.loadedSources[h[3].sourceId] = false;
  map.fire('render');
  assert.equal(adapter.frameCounted(h[3]), false);
  map.loadedSources[h[3].sourceId] = true;
  assert.equal(adapter.frameCounted(h[3]), true);
});

test('frameCounted: past the tiles\' last zoom the same tiles serve, counted as seen', () => {
  const { adapter, map, v } = countedMap();
  const h = sixFrames(adapter);           // maxZoom 12, a 256 grid: tiles of zoom map + 1
  h.forEach((x) => { map.loadedSources[x.sourceId] = true; });
  v.zoom = 11.2; v.bounds = [5, 45, 5.2, 45.2];
  map.fire('render');
  adapter.frameCounted(h[3]);
  map.fire('movestart');
  v.zoom = 12.4; v.bounds = [5.05, 45.05, 5.1, 45.1];
  assert.equal(adapter.frameCounted(h[3]), true, 'overzoomed: no new tile');
});

test('a held frame waited for settles only once drawn again and loaded', () => {
  const { adapter, map } = loadAdapter();
  const h = sixFrames(adapter);
  h.forEach((x) => { map.loadedSources[x.sourceId] = true; });
  map.fire('movestart');
  let calls = 0;
  adapter.onLayerReady(h[3], () => calls++);
  assert.equal(calls, 0, 'not from its stale state while held');
  map.fire('moveend');
  assert.equal(calls, 0);
  map.loadedSources[h[3].sourceId] = false;
  map.fire('idle');
  map.fire('render');
  assert.equal(calls, 0, 'its new tiles are loading');
  map.loadedSources[h[3].sourceId] = true;
  map.fire('sourcedata', { sourceId: h[3].sourceId });
  assert.equal(calls, 1);
});

test('a held frame whose tiles are all cached settles on the next render once drawn again', () => {
  const { adapter, map } = loadAdapter();
  const h = sixFrames(adapter);
  h.forEach((x) => { map.loadedSources[x.sourceId] = true; });
  map.fire('movestart');
  let calls = 0;
  adapter.onLayerReady(h[3], () => calls++);
  map.fire('moveend');
  map.fire('idle');
  map.fire('idle');
  assert.equal(calls, 0);
  map.fire('render');
  assert.equal(calls, 1);
});

test('a frame layer is declared at the size of its grid, 256 by default', () => {
  const { adapter, map } = loadAdapter();
  const big = adapter.createFrameLayer('https://radar/512/{z}/{x}/{y}.webp', 'radar', { anim: true, tileSize: 512 });
  const small = adapter.createFrameLayer('https://radar/256/{z}/{x}/{y}.webp', 'radar');
  assert.equal(map.getSource(big.sourceId).tileSize, 512);
  assert.equal(map.getSource(small.sourceId).tileSize, 256);
});

test('a local server is reached under several names, six connections each; a remote one under its own', () => {
  const { adapter, map } = loadAdapter();
  const url = 'http://localhost:8099/v2/radar/1/512/{z}/{x}/{y}/2/1_1.webp?arrows=dark';
  const local = adapter.createFrameLayer(url, 'radar');
  assert.deepEqual(Array.from(map.getSource(local.sourceId).tiles), [url,
    'http://a.localhost:8099/v2/radar/1/512/{z}/{x}/{y}/2/1_1.webp?arrows=dark',
    'http://b.localhost:8099/v2/radar/1/512/{z}/{x}/{y}/2/1_1.webp?arrows=dark',
    'http://c.localhost:8099/v2/radar/1/512/{z}/{x}/{y}/2/1_1.webp?arrows=dark']);
  const ip = adapter.createFrameLayer('http://127.0.0.1:8099/s/{z}/{x}/{y}.webp', 'satellite');
  assert.deepEqual(Array.from(map.getSource(ip.sourceId).tiles).slice(0, 2), ['http://127.0.0.1:8099/s/{z}/{x}/{y}.webp', 'http://a.localhost:8099/s/{z}/{x}/{y}.webp']);
  const remote = adapter.createFrameLayer('https://api.librewxr.net/v2/radar/1/512/{z}/{x}/{y}/2/1_1.webp', 'radar');
  assert.deepEqual(Array.from(map.getSource(remote.sourceId).tiles), ['https://api.librewxr.net/v2/radar/1/512/{z}/{x}/{y}/2/1_1.webp']);
  const lookalike = adapter.createFrameLayer('https://localhost.example.org/{z}/{x}/{y}.webp', 'radar');
  assert.equal(map.getSource(lookalike.sourceId).tiles.length, 1);
});

test('MapLibre may load 32 images at once, not 16', () => {
  const { parallel } = loadAdapter();
  assert.equal(parallel.n, 32);
});

test('MapLibre lays the vector tiles out in two workers, not one', () => {
  const { parallel } = loadAdapter();
  assert.equal(parallel.workers, 2);
});

const order = (map) => map.getLayersOrder();

test('night lights: with the day and night, right over the night, 70 % by default; gone at 0, back above it', () => {
  const { adapter, map } = loadAdapter();
  adapter.setDayNight(true);
  const l = map.getLayer('lv-lights');
  assert.equal(l.type, 'custom');
  assert.equal(order(map).indexOf('lv-lights'), order(map).indexOf('lv-night') + 1, 'right over the night');
  assert.equal(adapter.nightLightsState().percent, 70);
  adapter.setNightLights(0);
  assert.equal(map.getLayer('lv-lights'), undefined, 'the slider at 0: no layer');
  adapter.setNightLights(35);
  assert.ok(map.getLayer('lv-lights'), 'back');
  assert.equal(adapter.nightLightsState().percent, 35);
  adapter.setNightLights('x');
  assert.equal(adapter.nightLightsState().percent, 35, 'unreadable: unchanged');
  adapter.setDayNight(false);
  assert.equal(map.getLayer('lv-lights'), undefined, 'no night, no lights');
  adapter.setNightLights(60);
  assert.equal(map.getLayer('lv-lights'), undefined, 'still none while the night is off');
  adapter.setDayNight(true);
  assert.ok(map.getLayer('lv-lights'));
  assert.equal(adapter.nightLightsState().percent, 60, 'kept while off');
});

test('night lights: from the page address, 0 for none', () => {
  let r = loadAdapter({ LIGHTS_INIT: '20' });
  r.adapter.setDayNight(true);
  assert.equal(r.adapter.nightLightsState().percent, 20);
  r = loadAdapter({ LIGHTS_INIT: '0' });
  r.adapter.setDayNight(true);
  assert.equal(r.map.getLayer('lv-lights'), undefined);
});

test('night lights: lit by the Sun of the picture shown', () => {
  const { adapter, map } = loadAdapter();
  const E = require('../glue-earth.js');
  adapter.setDayNight(true);
  const t = Date.UTC(2026, 10, 15, 3), sun = E.subsolarPoint(new Date(t)), want = E.placeVector(sun.lat, sun.lon);
  const before = map.repaints || 0;
  adapter.setSkyTime(t);
  const got = adapter.nightLightsState().sun;
  for (let i = 0; i < 3; i++) assert.ok(Math.abs(got[i] - want[i]) < 1e-9, 'sun ' + i);
  assert.ok((map.repaints || 0) > before, 'drawn again');
});


test('night lights: all of them far out, fading as the map closes in, none on half of France', () => {
  const { adapter, map } = loadAdapter();
  adapter.setDayNight(true);
  // The fake map: 800 px wide, its middle at 48 degrees north.
  map.getZoom = () => 5;       // some 1300 km across
  assert.equal(adapter.nightLightsState().fade, 1);
  map.getZoom = () => 6;       // some 650 km
  const f = adapter.nightLightsState().fade;
  assert.ok(f > 0 && f < 1, 'fading: ' + f);
  map.getZoom = () => 7;       // some 330 km
  assert.equal(adapter.nightLightsState().fade, 0);
});

// On the globe MapLibre fills the polar caps of every raster layer with the
// row of pixels at 85 degrees stretched to the pole. A layer of the chip
// right over the base map writes the nearest depth there: the rasters drawn
// after it (radar, satellite, tiles) fail their depth test in the caps.
test('with the chip, a layer over the base map keeps the rasters out of the polar caps', () => {
  const { map } = loadAdapter({ WidgetTemp: fakeGL() });
  const caps = map.getLayer('lv-caps');
  assert.ok(caps, 'added with the map');
  assert.equal(caps.type, 'custom');
  assert.equal(caps.fs, 'caps-fs');
  assert.equal(caps.depthOnly, true);
  assert.equal(caps.draw(), true);
});

test('the caps\' layer goes under all the weather layers, the night included', () => {
  const r = loadAdapter({ WidgetTemp: fakeGL() });
  const ids = ['lv-lines', 'lv-anim-lv-layer-radar-1', 'lv-temp-gl', 'lv-anim-lv-layer-sat-1', 'lv-night', 'lv-caps', 'lv-alerts-fill'];
  r.map.layers = [{ id: 'base-water' }].concat(ids.map((id) => ({ id })));
  r.adapter.restack();
  assert.equal(r.map.getLayersOrder()[0], 'base-water');
  assert.deepEqual(weather(r.map).slice(0, 2), ['lv-caps', 'lv-night']);
});

test('the caps\' layer whose shader does not build goes, and does not come back', async () => {
  const { map, adapter } = loadAdapter({ WidgetTemp: fakeGL() });
  const caps = map.getLayer('lv-caps');
  caps.onFail();
  await tick();
  assert.equal(map.getLayer('lv-caps'), undefined);
  adapter.setDayNight(true);        // the sun layers again, as after a new base map
  assert.equal(map.getLayer('lv-caps'), undefined);
});

test('without the chip, no caps\' layer', () => {
  const { map } = loadAdapter();
  assert.equal(map.getLayer('lv-caps'), undefined);
});

// === Names of a vector base map, lifted over the weather layers ===
function labelsHarness(globals) {
  const fetched = [];
  const r = loadAdapter(Object.assign({}, linesGlobals(fetched), { BG_CURRENT: 'openfreemap-dark',
    resolveBg: (id) => ({ vector: true, styleUrl: 'https://tiles/' + id, dark: /dark/.test(id) }) }, globals || {}), { load: false });
  r.map.layers = [
    { id: 'water', type: 'fill', layout: {}, paint: {} },
    { id: 'place_city', type: 'symbol', 'source-layer': 'place',
      layout: { 'text-field': ['get', 'name:latin'], 'text-font': ['noto_sans_regular'], 'text-size': ['interpolate', ['linear'], ['zoom'], 8, 10, 12, 20] },
      paint: { 'text-color': 'rgb(101,101,101)', 'text-halo-width': 1 } },
    { id: 'poi', type: 'symbol', 'source-layer': 'poi', layout: {}, paint: {} }
  ];
  r.map.fire('load');
  return Object.assign(r, { fetched });
}

test('base names: the place labels go over the weather layers and the lines, the others stay under', async () => {
  const { adapter, map } = labelsHarness();
  adapter.setLines('pressure', true);
  map.addLayer({ id: 'lv-pres-gl', type: 'custom' }, undefined);
  adapter.restack();
  await tick();
  const ids = map.getLayersOrder();
  assert.ok(ids.indexOf('place_city') > ids.indexOf('lv-pres-gl'), ids.join());
  assert.ok(ids.indexOf('poi') < ids.indexOf('lv-pres-gl'), ids.join());
});

test('base names: strong ink and halo of the other tone with a color layer, the style\'s own without', () => {
  const { adapter, map } = labelsHarness();
  const paint = () => map.getLayer('place_city').paint;
  assert.equal(paint()['text-color'], 'rgb(101,101,101)');
  adapter.setLines('pressure', true);
  assert.equal(paint()['text-color'], '#8f8f8f');
  assert.equal(paint()['text-halo-color'], 'rgba(0, 0, 0, 0.3)');
  assert.equal(paint()['text-halo-width'], 1.3);
  adapter.setLines('pressure', false);
  assert.equal(paint()['text-color'], 'rgb(101,101,101)');
  assert.equal(paint()['text-halo-width'], 1);
});

test('base names over the colors: bold dark ink a little bigger on a light map, plain grey bigger still on a dark one', () => {
  const layout = (map) => map.getLayer('place_city').layout;
  const dark = labelsHarness();
  dark.adapter.setLines('pressure', true);
  assert.deepEqual(layout(dark.map)['text-font'], ['noto_sans_regular']);
  assert.deepEqual(layout(dark.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 13.8, 12, 27.6]);
  assert.equal(dark.map.getLayer('place_city').paint['text-color'], '#8f8f8f');
  assert.equal(dark.map.getLayer('place_city').paint['text-halo-blur'], 0.8);
  const light = labelsHarness({ BG_CURRENT: 'openfreemap-liberty' });
  light.adapter.setLines('pressure', true);
  const p = light.map.getLayer('place_city').paint;
  assert.equal(p['text-color'], '#141414');
  assert.equal(p['text-halo-color'], 'rgba(255, 255, 255, 0.3)');
  assert.deepEqual(layout(light.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 11.5, 12, 23]);
  assert.deepEqual(layout(light.map)['text-font'], ['noto_sans_bold']);
  light.adapter.setLines('pressure', false);
  assert.deepEqual(layout(light.map)['text-font'], ['noto_sans_regular']);
  assert.deepEqual(layout(light.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 10, 12, 20]);
  assert.equal(light.map.getLayer('place_city').paint['text-halo-blur'], 0);
});

test('base names: a map\'s nameSize scales its names, the bigger of it and the colors\' size over the colors', () => {
  const layout = (map) => map.getLayer('place_city').layout;
  const entry = (k) => (id) => ({ vector: true, styleUrl: 'https://tiles/' + id, dark: /dark/.test(id), nameSize: k });
  // 1.5 on a dark map: bigger than the 1.38 over the colors, it stays.
  const big = labelsHarness({ resolveBg: entry(1.5) });
  assert.deepEqual(layout(big.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 15, 12, 30]);
  big.adapter.setLines('pressure', true);
  assert.deepEqual(layout(big.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 15, 12, 30]);
  big.adapter.setLines('pressure', false);
  assert.deepEqual(layout(big.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 15, 12, 30]);
  // 1.05 on a light map: the colors' 1.15 over them, not 1.05 x 1.15.
  const small = labelsHarness({ BG_CURRENT: 'openfreemap-liberty', resolveBg: entry(1.05) });
  assert.deepEqual(layout(small.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 10.5, 12, 21]);
  small.adapter.setLines('pressure', true);
  assert.deepEqual(layout(small.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 11.5, 12, 23]);
  small.adapter.setLines('pressure', false);
  assert.deepEqual(layout(small.map)['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 10.5, 12, 21]);
});

test('base names: a map with its own names (labels) keeps them over the colors too', () => {
  const { adapter, map } = labelsHarness({ resolveBg: (id) => ({ vector: true, styleUrl: 'https://tiles/' + id, dark: false,
    versatiles: { builder: 'osm', labels: { color: '#141414' }, options: {} } }) });
  const before = JSON.stringify(map.getLayer('place_city'));
  adapter.setLines('pressure', true);
  const l = map.getLayer('place_city');
  assert.equal(l.paint['text-color'], 'rgb(101,101,101)');
  assert.deepEqual(l.layout['text-font'], ['noto_sans_regular']);
  adapter.setLines('pressure', false);
  assert.equal(JSON.stringify(map.getLayer('place_city')), before);
});

test('base names: the switch off hides them over the colors only', () => {
  const { adapter, map } = labelsHarness();
  adapter.setLines('pressure', true);
  adapter.setCitiesShown(false);
  assert.equal(map.getLayer('place_city').layout.visibility, 'none');
  adapter.setLines('pressure', false);
  assert.equal(map.getLayer('place_city').layout.visibility, 'visible');
});

test('base names: in the widget\'s language where the tiles have it', () => {
  const { map } = labelsHarness({ SYS_LOCALE: 'bg-BG' });
  assert.equal(JSON.stringify(map.getLayer('place_city').layout['text-field']), JSON.stringify(['coalesce', ['get', 'name:bg'], ['get', 'name_bg'], ['get', 'name:latin']]));
  const zh = labelsHarness({ SYS_LOCALE: 'zh-CN' });
  assert.equal(JSON.stringify(zh.map.getLayer('place_city').layout['text-field']), JSON.stringify(['get', 'name:latin']));
});

test('base names: the OSM Shortbread schema too (place_labels, boundary_labels)', async () => {
  const fetched = [];
  const r = loadAdapter(Object.assign({}, linesGlobals(fetched), { BG_CURRENT: 'osm-standard', SYS_LOCALE: 'en-GB',
    resolveBg: () => ({ vector: true, styleUrl: 'https://vector/colorful.json' }) }), { load: false });
  r.map.layers = [
    { id: 'label-street-primary', type: 'symbol', 'source-layer': 'street_labels', layout: {}, paint: {} },
    { id: 'label-place-city', type: 'symbol', 'source-layer': 'place_labels', layout: { 'text-field': ['get', 'name'] }, paint: {} },
    { id: 'label-boundary-state', type: 'symbol', 'source-layer': 'boundary_labels', layout: { 'text-field': ['get', 'name'] }, paint: {} }
  ];
  r.map.fire('load');
  r.adapter.setLines('pressure', true);
  r.map.addLayer({ id: 'lv-pres-gl', type: 'custom' }, undefined);
  r.adapter.restack();
  await tick();
  const ids = r.map.getLayersOrder();
  assert.ok(ids.indexOf('label-place-city') > ids.indexOf('lv-pres-gl'), ids.join());
  assert.ok(ids.indexOf('label-boundary-state') > ids.indexOf('lv-pres-gl'), ids.join());
  assert.ok(ids.indexOf('label-street-primary') < ids.indexOf('lv-pres-gl'), ids.join());
  assert.equal(r.map.getLayer('label-boundary-state').paint['text-opacity'], 0.6);
  assert.equal(JSON.stringify(r.map.getLayer('label-place-city').layout['text-field']), JSON.stringify(['coalesce', ['get', 'name:en'], ['get', 'name_en'], ['get', 'name']]));
});

// === Base map extras: the cycling look, the names over the satellite ===
function extrasHarness(entry, layers, fetchImpl) {
  const fetched = [];
  const g = Object.assign({}, linesGlobals(fetched), { BG_CURRENT: 'x', resolveBg: () => entry });
  if (fetchImpl) g.fetch = (url) => { fetched.push(url); return fetchImpl(url); };
  const r = loadAdapter(g, { load: false });
  r.map.layers = layers.map((l) => Object.assign({ layout: {}, paint: {} }, l));
  r.map.fire('load');
  return Object.assign(r, { fetched });
}

test('cycling base map: the cycle ways stand out, the routes go over the land under the names', () => {
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', cycle: true, cycleRoutes: 'https://routes/{z}/{x}/{y}.png' }, [
    { id: 'land', type: 'fill' },
    { id: 'way-cycleway:outline', type: 'line', paint: { 'line-color': 'grey' } },
    { id: 'way-cycleway', type: 'line', paint: { 'line-color': 'white' } },
    { id: 'street-residential-bicycle', type: 'line', paint: { 'line-color': 'white' } },
    { id: 'street-residential', type: 'line', paint: { 'line-color': 'white' } },
    { id: 'label-place-city', type: 'symbol', 'source-layer': 'place_labels', layout: { 'text-field': ['get', 'name'] } }
  ]);
  const color = (id) => map.getLayer(id).paint['line-color'];
  assert.notEqual(color('way-cycleway'), 'white');
  assert.equal(color('street-residential-bicycle'), color('way-cycleway'));
  assert.equal(color('street-residential'), 'white');
  assert.equal(color('way-cycleway:outline'), 'grey');
  const ids = map.getLayersOrder();
  assert.equal(map.getSource('base-cycle-routes-src').tiles[0], 'https://routes/{z}/{x}/{y}.png');
  assert.ok(ids.indexOf('base-cycle-routes') > ids.indexOf('street-residential'), ids.join());
  assert.ok(ids.indexOf('base-cycle-routes') < ids.indexOf('label-place-city'), ids.join());
});

/** One RGBA pixel through recolorRoutes. */
function recolor(ctx, rgba, pairs) {
  const px = new Uint8ClampedArray(rgba);
  ctx.recolorRoutes(px, pairs);
  return Array.from(px);
}

test('route tiles recoloured colour by colour: each network to the map, the pale edges paled the same, the rest kept', () => {
  const { ctx } = loadAdapter({});
  const pairs = [['#B20303', '#FF00FF'], ['#152EEC', '#AA00FF'], ['#F59D06', '#5500FF'], ['#7D31C6', '#0000FF']];
  assert.deepEqual(recolor(ctx, [0xB2, 0x03, 0x03, 255], pairs), [255, 0, 255, 255], 'international');
  assert.deepEqual(recolor(ctx, [0x15, 0x2E, 0xEC, 200], pairs), [0xAA, 0, 255, 200], 'national, its alpha kept');
  assert.deepEqual(recolor(ctx, [0x7D, 0x31, 0xC6, 255], pairs), [0, 0, 255, 255], 'local');
  const pale = recolor(ctx, [0xF0, 0xCC, 0xCC, 255], pairs);
  assert.ok(pale[0] > 240 && pale[1] > 150 && pale[2] > 240, 'the pale red edge turns pale magenta: ' + pale);
  assert.deepEqual(recolor(ctx, [255, 255, 255, 255], pairs), [255, 255, 255, 255], 'white kept');
  assert.deepEqual(recolor(ctx, [0, 0, 0, 255], pairs), [0, 0, 0, 255], 'black text kept');
  assert.deepEqual(recolor(ctx, [0x20, 0xC0, 0x20, 255], pairs), [0x20, 0xC0, 0x20, 255], 'a colour far from all kept');
});

test('cycle and mountain bike routes with colours of their own go through the page recolouring, MTB under the cycle routes', () => {
  const { map, protocols } = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', cycle: true,
    cycleRoutes: 'https://routes/{z}/{x}/{y}.png', cycleRoutesColors: [['#B20303', '#FF00FF']],
    mtbRoutes: 'https://mtb/{z}/{x}/{y}.png', mtbRoutesColors: [['#152EEC', '#D15000']] }, [
    { id: 'land', type: 'fill' },
    { id: 'street-residential', type: 'line', paint: { 'line-color': 'white' } },
    { id: 'label-place-city', type: 'symbol', 'source-layer': 'place_labels', layout: { 'text-field': ['get', 'name'] } }
  ]);
  assert.match(map.getSource('base-cycle-routes-src').tiles[0], /^lvrecolor:\/\/\d+\/\{z\}\/\{x\}\/\{y\}$/);
  assert.match(map.getSource('base-mtb-routes-src').tiles[0], /^lvrecolor:/);
  assert.notEqual(map.getSource('base-mtb-routes-src').tiles[0], map.getSource('base-cycle-routes-src').tiles[0]);
  assert.equal(typeof protocols.lvrecolor, 'function');
  const ids = map.getLayersOrder();
  assert.equal(ids[ids.indexOf('base-mtb-routes') + 1], 'base-cycle-routes', ids.join());
  assert.ok(ids.indexOf('base-mtb-routes') > ids.indexOf('street-residential'), ids.join());
});

test('route tiles made see-through as the map draws them, their white edges fainter, the label text kept', () => {
  const { ctx } = loadAdapter({});
  const pairs = [['#B20303', '#FF00FF']], look = { opacity: 0.25, halo: 0.3 };
  assert.deepEqual(recolor2(ctx, [0xB2, 0x03, 0x03, 255], pairs, look), [255, 0, 255, 64]);
  assert.deepEqual(recolor2(ctx, [255, 255, 255, 200], pairs, look), [255, 255, 255, 60]);
  assert.deepEqual(recolor2(ctx, [0, 0, 0, 255], pairs, look), [0, 0, 0, 255]);
});
function recolor2(ctx, rgba, pairs, look) { const px = new Uint8ClampedArray(rgba); ctx.recolorRoutes(px, pairs, look); return Array.from(px); }

test('a route tile a level above composeFrom is made of its four children at half size, the others taken whole', async () => {
  const fetched = [], drawn = [];
  function OffscreenCanvas(w, h) { this.width = w; this.height = h; }
  OffscreenCanvas.prototype.getContext = function () {
    const cv = this;
    return { drawImage: (b, ...a) => drawn.push(a), putImageData: () => {}, getImageData: () => ({ data: new Uint8ClampedArray(cv.width * cv.height * 4) }) };
  };
  const g = Object.assign({}, linesGlobals([]), { BG_CURRENT: 'x', OffscreenCanvas,
    fetch: (url) => { fetched.push(url); return Promise.resolve({ ok: true, blob: () => Promise.resolve({ width: 256, height: 256 }) }); },
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', cycle: true, mtbRoutes: 'https://mtb/{z}/{x}/{y}.png',
      mtbRoutesColors: [['#152EEC', '#D15000']], mtbRoutesLook: { opacity: [[0, 0.8]], composeFrom: 12 } }) });
  const r = loadAdapter(g, { load: false });
  r.map.layers = [{ id: 'land', type: 'fill', layout: {}, paint: {} }];
  r.map.fire('load');
  const url = r.map.getSource('base-mtb-routes-src').tiles[0].replace('{z}/{x}/{y}', '11/1061/711');
  await r.protocols.lvrecolor({ url }, new AbortController());
  assert.deepEqual(fetched, ['https://mtb/12/2122/1422.png', 'https://mtb/12/2123/1422.png', 'https://mtb/12/2122/1423.png', 'https://mtb/12/2123/1423.png']);
  assert.deepEqual(drawn.filter((a) => a.length === 4), [[0, 0, 128, 128], [128, 0, 128, 128], [0, 128, 128, 128], [128, 128, 128, 128]]);
  fetched.length = 0; drawn.length = 0;
  await r.protocols.lvrecolor({ url: url.replace('11/1061/711', '12/2123/1423') }, new AbortController());
  assert.deepEqual(fetched, ['https://mtb/12/2123/1423.png']);
});

test('a route tile made of the level below at half size (detail by zoom), or of four levels below at a quarter', async () => {
  const fetched = [], drawn = [];
  function OffscreenCanvas(w, h) { this.width = w; this.height = h; }
  OffscreenCanvas.prototype.getContext = function () {
    const cv = this;
    return { drawImage: (b, ...a) => drawn.push(a), putImageData: () => {}, getImageData: () => ({ data: new Uint8ClampedArray(cv.width * cv.height * 4) }) };
  };
  const g = Object.assign({}, linesGlobals([]), { BG_CURRENT: 'x', OffscreenCanvas,
    fetch: (url) => { fetched.push(url); return Promise.resolve({ ok: true, blob: () => Promise.resolve({ width: 256, height: 256 }) }); },
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', cycle: true, cycleRoutes: 'https://c/{z}/{x}/{y}.png',
      cycleRoutesColors: [['#B20303', '#FF00FF']], cycleRoutesLook: { detail: [[0, 2], [8, 1], [11, 0]] } }) });
  const r = loadAdapter(g, { load: false });
  r.map.layers = [{ id: 'land', type: 'fill', layout: {}, paint: {} }];
  r.map.fire('load');
  const tpl = r.map.getSource('base-cycle-routes-src').tiles[0];
  await r.protocols.lvrecolor({ url: tpl.replace('{z}/{x}/{y}', '8/132/88') }, new AbortController());
  assert.deepEqual(fetched, ['https://c/9/264/176.png', 'https://c/9/265/176.png', 'https://c/9/264/177.png', 'https://c/9/265/177.png']);
  assert.deepEqual(drawn.filter((a) => a.length === 4), [[0, 0, 128, 128], [128, 0, 128, 128], [0, 128, 128, 128], [128, 128, 128, 128]]);
  fetched.length = 0; drawn.length = 0;
  await r.protocols.lvrecolor({ url: tpl.replace('{z}/{x}/{y}', '6/33/22') }, new AbortController());
  assert.equal(fetched.length, 16);
  assert.equal(fetched[0], 'https://c/8/132/88.png');
  assert.deepEqual(drawn.filter((a) => a.length === 4)[5], [64, 64, 64, 64]);
  fetched.length = 0;
  await r.protocols.lvrecolor({ url: tpl.replace('{z}/{x}/{y}', '11/1061/711') }, new AbortController());
  assert.deepEqual(fetched, ['https://c/11/1061/711.png']);
});

test('a route network shows from its own zoom (a third value in its colour pair), hidden below', () => {
  const { ctx } = loadAdapter({});
  const pairs = [['#B20303', '#FF00FF'], ['#F59D06', '#5500FF', 8]];
  const run = (rgba, zoom) => { const px = new Uint8ClampedArray(rgba); ctx.recolorRoutes(px, pairs, null, { zoom }); return Array.from(px); };
  assert.deepEqual(run([0xF5, 0x9D, 0x06, 255], 7), [0xF5, 0x9D, 0x06, 0]);
  assert.deepEqual(run([0xF5, 0x9D, 0x06, 255], 8), [0x55, 0, 255, 255]);
  assert.deepEqual(run([0xB2, 0x03, 0x03, 255], 5), [255, 0, 255, 255]);
});

/**
 * A route label of the server, 12 x 7: a white box with a black letter in
 * a border of the network's colour, nothing around; and a white line edge
 * open to the outside at the bottom right.
 */
function shieldTile() {
  const w = 12, h = 9, px = new Uint8ClampedArray(w * h * 4);
  const set = (x, y, c) => px.set(c, (y * w + x) * 4);
  for (let y = 1; y <= 6; y++) for (let x = 1; x <= 10; x++) {
    set(x, y, (y === 1 || y === 6 || x === 1 || x === 10) ? [0x15, 0x2E, 0xEC, 255] : [255, 255, 255, 255]);
  }
  set(4, 3, [0, 0, 0, 255]);
  set(11, 8, [255, 255, 255, 255]);
  return { w, px, at: (x, y) => Array.from(px.slice((y * w + x) * 4, (y * w + x) * 4 + 4)) };
}

test('route labels painted as the map draws them: the box in the network\'s colour, the text light, all opaque', () => {
  const { ctx } = loadAdapter({});
  const t = shieldTile();
  ctx.recolorRoutes(t.px, [['#152EEC', '#D15000']], { opacity: 0.5, halo: 0.3 }, { width: t.w, shields: 'fill', shieldText: '#F6F6F6' });
  assert.deepEqual(t.at(5, 4), [0xD1, 0x50, 0x00, 255], 'box');
  assert.deepEqual(t.at(4, 3), [0xF6, 0xF6, 0xF6, 255], 'text');
  assert.deepEqual(t.at(1, 1), [0xD1, 0x50, 0x00, 255], 'border, not see-through');
  assert.deepEqual(t.at(11, 8), [255, 255, 255, 77], 'a white edge open to the outside is a halo');
});

test('the bar the server draws under a route label\'s text takes the box colour, the text stays light', () => {
  const { ctx } = loadAdapter({});
  const t = shieldTile();
  for (let x = 2; x <= 9; x++) t.px.set([0, 0, 0, 255], (5 * t.w + x) * 4);
  for (let x = 2; x <= 9; x++) t.px.set([0x99, 0x99, 0x99, 255], (4 * t.w + x) * 4);
  t.px.set([0, 0, 0, 255], (3 * t.w + 4) * 4);
  ctx.recolorRoutes(t.px, [['#152EEC', '#D15000']], null, { width: t.w, shields: 'fill', shieldText: '#F6F6F6' });
  assert.deepEqual(t.at(5, 5), [0xD1, 0x50, 0x00, 255], 'bar');
  assert.deepEqual(t.at(5, 4), [0xD1, 0x50, 0x00, 255], 'its soft edge');
  assert.deepEqual(t.at(4, 3), [0xF6, 0xF6, 0xF6, 255], 'text');
});

test('the waymark the server draws under a route label\'s text (a short bar, black or coloured) takes the box colour', () => {
  const { ctx } = loadAdapter({});
  const t = shieldTile();
  for (let x = 3; x <= 7; x++) t.px.set([0, 0, 0, 255], (5 * t.w + x) * 4);
  for (let x = 3; x <= 7; x++) t.px.set([0x20, 0xC0, 0x20, 255], (4 * t.w + x) * 4);
  t.px.set([0, 0, 0, 255], (3 * t.w + 4) * 4);
  t.px.set([0, 0, 0, 255], (3 * t.w + 6) * 4);
  ctx.recolorRoutes(t.px, [['#152EEC', '#D15000']], null, { width: t.w, shields: 'fill', shieldText: '#F6F6F6' });
  assert.deepEqual(t.at(5, 5), [0xD1, 0x50, 0x00, 255], 'black bar');
  assert.deepEqual(t.at(5, 4), [0xD1, 0x50, 0x00, 255], 'green bar');
  assert.deepEqual(t.at(4, 3), [0xF6, 0xF6, 0xF6, 255], 'text');
  assert.deepEqual(t.at(6, 3), [0xF6, 0xF6, 0xF6, 255], 'text');
});

test('the soft edge of the waymark, on the row of the letters\' feet, takes the box colour, the feet stay text', () => {
  const { ctx } = loadAdapter({});
  const t = shieldTile();
  for (let x = 2; x <= 9; x++) t.px.set([0, 0, 0, 255], (5 * t.w + x) * 4);
  for (let x = 2; x <= 9; x++) t.px.set([0x99, 0x99, 0x99, 255], (4 * t.w + x) * 4);
  t.px.set([0, 0, 0, 255], (4 * t.w + 3) * 4);
  t.px.set([0, 0, 0, 255], (3 * t.w + 3) * 4);
  ctx.recolorRoutes(t.px, [['#152EEC', '#D15000']], null, { width: t.w, shields: 'fill', shieldText: '#F6F6F6' });
  for (const x of [5, 6, 7, 8]) assert.deepEqual(t.at(x, 4), [0xD1, 0x50, 0x00, 255], 'edge ' + x);
  assert.deepEqual(t.at(3, 4), [0xF6, 0xF6, 0xF6, 255], 'foot of a letter');
});

test('route labels dropped from a tile drawn smaller, where they could not be read', () => {
  const { ctx } = loadAdapter({});
  const t = shieldTile();
  ctx.recolorRoutes(t.px, [['#152EEC', '#D15000']], { opacity: 0.5 }, { width: t.w, shields: 'drop' });
  assert.equal(t.at(5, 4)[3], 0);
  assert.equal(t.at(4, 3)[3], 0);
  assert.equal(t.at(1, 1)[3], 0);
});

test('a route label cut by the tile edge is dropped, so the two tiles agree', () => {
  const { ctx } = loadAdapter({});
  const w = 10, h = 7, px = new Uint8ClampedArray(w * h * 4);
  const set = (x, y, c) => px.set(c, (y * w + x) * 4);
  for (let y = 1; y <= 5; y++) for (let x = 0; x <= 6; x++) {
    set(x, y, (y === 1 || y === 5 || x === 6) ? [0x15, 0x2E, 0xEC, 255] : [255, 255, 255, 255]);
  }
  ctx.recolorRoutes(px, [['#152EEC', '#D15000']], null, { width: w, shields: 'fill' });
  assert.equal(px[(3 * w + 2) * 4 + 3], 0);
});

test('a route label dropped leaves no gap: the line on both sides joined across it', () => {
  const { ctx } = loadAdapter({});
  const w = 20, h = 9, px = new Uint8ClampedArray(w * h * 4);
  const set = (x, y, c) => px.set(c, (y * w + x) * 4);
  for (let x = 0; x < w; x++) set(x, 4, [0x15, 0x2E, 0xEC, 255]);
  for (let y = 1; y <= 7; y++) for (let x = 6; x <= 13; x++) {
    set(x, y, (y === 1 || y === 7 || x === 6 || x === 13) ? [0x15, 0x2E, 0xEC, 255] : [255, 255, 255, 255]);
  }
  set(9, 3, [0, 0, 0, 255]);
  ctx.recolorRoutes(px, [['#152EEC', '#AA00FF']], null, { width: w, shields: 'drop' });
  const at = (x, y) => Array.from(px.slice((y * w + x) * 4, (y * w + x) * 4 + 4));
  for (let x = 0; x < w; x++) assert.deepEqual(at(x, 4), [0xAA, 0, 255, 255], 'x ' + x);
  assert.equal(at(9, 2)[3], 0);
  assert.equal(at(9, 7)[3], 0);
});

test('VersaTiles base map: land cover of its own under the map where the OSM tiles have none yet (lowLand)', () => {
  const layers = [{ id: 'background', type: 'background' }, { id: 'water-ocean', type: 'fill' }, { id: 'land-forest', type: 'fill' },
    { id: 'slot-below-streets', type: 'background' }, { id: 'street-motorway', type: 'line' }];
  const builder = { osm: () => ({ version: 8, sources: {}, layers: JSON.parse(JSON.stringify(layers)) }) };
  const { map } = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: builder,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json',
      versatiles: { builder: 'osm', lowLand: { maxzoom: 7, kinds: { forest: '#95BD84' } }, options: { theme: 'colorful' } } }) });
  const st = map.opts.style, ids = st.layers.map((l) => l.id);
  assert.deepEqual([...st.sources['lv-lowland'].tiles], ['https://tiles.versatiles.org/tiles/landcover-vector/{z}/{x}/{y}']);
  assert.equal(st.sources['lv-lowland'].maxzoom, 10);
  const l = st.layers[ids.indexOf('lowland-forest')];
  assert.equal(ids.indexOf('lowland-forest'), 1, ids.join());
  assert.equal(l['source-layer'], 'landcover');
  assert.equal(l.maxzoom, 7);
  assert.equal(JSON.stringify(l.filter), JSON.stringify(['==', ['get', 'kind'], 'forest']));
  assert.equal(l.paint['fill-color'], '#95BD84');
  assert.equal(l.paint['fill-opacity'], 1);
});

test('route tiles without colours of their own are taken as they are', () => {
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', cycle: true, cycleRoutes: 'https://routes/{z}/{x}/{y}.png' },
    [{ id: 'land', type: 'fill' }]);
  assert.equal(map.getSource('base-cycle-routes-src').tiles[0], 'https://routes/{z}/{x}/{y}.png');
});

test('a cycling map may give its own colour to the cycle ways (cycleColor)', () => {
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', cycle: true, cycleColor: '#0000CE' }, [
    { id: 'land', type: 'fill' },
    { id: 'way-cycleway', type: 'line', paint: { 'line-color': 'white' } },
    { id: 'street-residential-bicycle', type: 'line', paint: { 'line-color': 'white' } }
  ]);
  assert.equal(map.getLayer('way-cycleway').paint['line-color'], '#0000CE');
  assert.equal(map.getLayer('street-residential-bicycle').paint['line-color'], '#0000CE');
});

test('relief on a Shortbread style: over its land fills, under its rivers', () => {
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://vt/natural.json', relief: true }, [
    { id: 'background', type: 'background' },
    { id: 'landcover-land-forest', type: 'fill' },
    { id: 'water-ocean', type: 'fill' },
    { id: 'land-forest', type: 'fill' },
    { id: 'land-park', type: 'fill' },
    { id: 'water-river', type: 'line' },
    { id: 'label-place-city', type: 'symbol', 'source-layer': 'place_labels', layout: { 'text-field': ['get', 'name'] } }
  ]);
  const ids = map.getLayersOrder();
  assert.equal(ids[ids.indexOf('base-relief') - 1], 'land-park', ids.join());
});

test('a map may darken its relief (reliefShade), the others keep the soft one', () => {
  const layers = [{ id: 'background', type: 'background' }, { id: 'land-park', type: 'fill' }, { id: 'water-river', type: 'line' }];
  const strong = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', relief: true,
    reliefShade: { shadow: 'rgba(50, 45, 40, 0.85)', highlight: 'rgba(255, 255, 255, 0.3)', accent: 'rgba(50, 45, 40, 0.5)' } }, layers).map;
  assert.equal(strong.getLayer('base-relief').paint['hillshade-shadow-color'], 'rgba(50, 45, 40, 0.85)');
  assert.equal(strong.getLayer('base-relief').paint['hillshade-accent-color'], 'rgba(50, 45, 40, 0.5)');
  const soft = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', relief: true }, layers).map;
  assert.equal(soft.getLayer('base-relief').paint['hillshade-shadow-color'], 'rgba(60, 50, 40, 0.55)');
});

test('a map may tint its land by height when zoomed out (colorRelief), right over the background', () => {
  const layers = [{ id: 'background', type: 'background' }, { id: 'land-park', type: 'fill' }, { id: 'water-river', type: 'line' },
    { id: 'slot-below-labels', type: 'background' }, { id: 'label-place-city', type: 'symbol' }];
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', relief: true,
    colorRelief: { colors: [[0, '#117803'], [1500, '#A14300']], maxzoom: 8, opacity: 0.6 } }, layers);
  const ids = map.getLayersOrder(), l = map.getLayer('base-color-relief');
  assert.equal(ids[ids.indexOf('background') + 1], 'base-color-relief', ids.join());
  assert.equal(l.type, 'color-relief');
  assert.equal(l.source, 'base-relief-dem');
  assert.equal(l.maxzoom, 8);
  assert.equal(JSON.stringify(l.paint['color-relief-color']), JSON.stringify(['interpolate', ['linear'], ['elevation'], 0, '#117803', 1500, '#A14300']));
  assert.equal(l.paint['color-relief-opacity'], 0.6);
  const plain = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', relief: true }, layers).map;
  assert.equal(plain.getLayer('base-color-relief'), undefined);
});

/** A stand-in for maplibre-contour's global (mlcontour). */
function fakeContour() {
  const made = [];
  function DemSource(opts) {
    this.opts = opts; this.setups = 0; made.push(this);
    this.setupMaplibre = () => { this.setups++; };
    this.contourProtocolUrl = (o) => 'dem-contour://{z}/{x}/{y}?' + JSON.stringify(o);
  }
  return { mlcontour: { DemSource }, made };
}
const CONTOURS = { color: '#C45700', labelColor: '#FFA970', labelHalo: 'rgba(0, 0, 0, 0.3)', thresholds: { 11: [50, 100], 12: [20, 100], 13: [10, 50] } };
const contourLayers = () => [
  { id: 'background', type: 'background' }, { id: 'land-park', type: 'fill' }, { id: 'water-river', type: 'line' },
  { id: 'street-residential', type: 'line' },
  { id: 'label-place-city', type: 'symbol', 'source-layer': 'place_labels', layout: { 'text-field': ['get', 'name'], 'text-font': ['noto_sans_bold'] } }
];

test('contour lines (contours) from the elevation tiles of the relief, over it, their heights under the names', () => {
  const fc = fakeContour();
  const g = Object.assign({}, linesGlobals([]), { BG_CURRENT: 'x', mlcontour: fc.mlcontour,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', relief: true, contours: CONTOURS }) });
  const r = loadAdapter(g, { load: false });
  r.map.layers = contourLayers().map((l) => Object.assign({ layout: {}, paint: {} }, l));
  r.map.fire('load');
  const map = r.map;
  assert.equal(fc.made.length, 1);
  assert.equal(fc.made[0].opts.encoding, 'terrarium');
  assert.match(fc.made[0].opts.url, /terrarium/);
  assert.equal(fc.made[0].setups, 1);
  const src = map.getSource('base-contours');
  assert.equal(src.type, 'vector');
  assert.match(src.tiles[0], /^dem-contour:/);
  assert.match(src.tiles[0], /"13":\[10,50\]/);
  const ids = map.getLayersOrder();
  assert.equal(ids[ids.indexOf('base-relief') + 1], 'base-contours', ids.join());
  assert.equal(map.getLayer('base-contours').paint['line-color'], '#C45700');
  assert.equal(map.getLayer('base-contours').minzoom, 11);
  assert.ok(ids.indexOf('base-contours-label') < ids.indexOf('label-place-city'), ids.join());
  assert.ok(ids.indexOf('base-contours-label') > ids.indexOf('street-residential'), ids.join());
  const lab = map.getLayer('base-contours-label');
  assert.deepEqual(lab.layout['text-font'], ['noto_sans_regular']);
  assert.equal(lab.paint['text-color'], '#FFA970');
});

test('no contour lines without maplibre-contour, nor on a map that does not ask for them', () => {
  const none = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json', relief: true, contours: CONTOURS }, contourLayers()).map;
  assert.equal(none.getLayer('base-contours'), undefined);
  const fc = fakeContour();
  const g = Object.assign({}, linesGlobals([]), { BG_CURRENT: 'x', mlcontour: fc.mlcontour,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', relief: true }) });
  const r = loadAdapter(g, { load: false });
  r.map.layers = contourLayers().map((l) => Object.assign({ layout: {}, paint: {} }, l));
  r.map.fire('load');
  assert.equal(r.map.getLayer('base-contours'), undefined);
  assert.equal(fc.made.length, 0);
});

test('relief on an OpenMapTiles style: under its first water layer as before', () => {
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://ofm/liberty', relief: true }, [
    { id: 'background', type: 'background' },
    { id: 'landcover_wood', type: 'fill' },
    { id: 'water', type: 'fill' },
    { id: 'park', type: 'fill' }
  ]);
  const ids = map.getLayersOrder();
  assert.equal(ids[ids.indexOf('base-relief') + 1], 'water', ids.join());
});

test('relief on the satellite: right over the imagery, from the tiles the entry names', () => {
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://sat/style.json', relief: true,
    reliefTiles: 'https://elev/{z}/{x}/{y}', reliefTileSize: 512, reliefMaxZoom: 12,
    reliefExaggeration: [[6, 0.35], [12, 0.8]] }, [
    { id: 'background', type: 'background' },
    { id: 'satellite', type: 'raster' },
    { id: 'slot-below-labels', type: 'background' }
  ]);
  const ids = map.getLayersOrder();
  assert.equal(ids[ids.indexOf('base-relief') - 1], 'satellite', ids.join());
  const src = map.getSource('base-relief-dem');
  assert.equal(src.tiles[0], 'https://elev/{z}/{x}/{y}');
  assert.equal(src.tileSize, 512);
  assert.equal(src.maxzoom, 12);
  assert.equal(JSON.stringify(map.getLayer('base-relief').paint['hillshade-exaggeration']),
    JSON.stringify(['interpolate', ['linear'], ['zoom'], 6, 0.35, 12, 0.8]));
});

// === VersaTiles base maps built in the page ===
function vtBuilder(calls) {
  const mk = (kind) => (opts) => { calls.push([kind, JSON.parse(JSON.stringify(opts))]); return { version: 8, sources: {}, layers: [], built: kind }; };
  return { osm: mk('osm'), satellite: mk('satellite') };
}

test('VersaTiles base map: built in the page with its options, the labels in the widget\'s language', () => {
  const calls = [];
  const { map } = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: vtBuilder(calls),
    resolveBg: () => ({ vector: true, styleUrl: 'https://vt/muted/style.json', versatiles: { builder: 'osm', options: { theme: 'muted' } } }) });
  const vtTiles = (name, max) => ({ tilejson: '3.0.0', tiles: ['https://tiles.versatiles.org/tiles/' + name + '/{z}/{x}/{y}'], minzoom: 0, maxzoom: max });
  assert.deepEqual(calls, [['osm', { theme: 'muted', urls: { base: 'https://tiles.versatiles.org', osm: vtTiles('osm-vector', 14) }, text: { language: 'fr' } }]]);
  assert.equal(map.opts.style.built, 'osm');
});

test('VersaTiles builder with the tiles of another server (OSM\'s own vector tiles)', () => {
  const calls = [];
  const osmTiles = { tilejson: '3.0.0', tiles: ['https://osm/{z}/{x}/{y}.mvt'], minzoom: 0, maxzoom: 14 };
  loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: vtBuilder(calls),
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', versatiles: { builder: 'osm', options: { theme: 'colorful', urls: { osm: osmTiles } } } }) });
  assert.deepEqual(calls[0][1].urls, { base: 'https://tiles.versatiles.org', osm: osmTiles });
});

test('VersaTiles satellite: the language goes to its OSM overlay', () => {
  const calls = [];
  loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'de-DE', VersaTilesStyle: vtBuilder(calls),
    resolveBg: () => ({ vector: true, styleUrl: 'https://vt/satellite/style.json', versatiles: { builder: 'satellite', options: {} } }) });
  const vtTiles = (name, max) => ({ tilejson: '3.0.0', tiles: ['https://tiles.versatiles.org/tiles/' + name + '/{z}/{x}/{y}'], minzoom: 0, maxzoom: max });
  assert.deepEqual(calls, [['satellite', { urls: { base: 'https://tiles.versatiles.org', osm: vtTiles('osm-vector', 14), satellite: vtTiles('satellite-raster', 12) },
    osmOverlay: { text: { language: 'de' } } }]]);
});

test('VersaTiles base map: road widths scaled by the entry\'s roadWidth, other lines kept', () => {
  const layers = [
    { id: 'street-primary', type: 'line', paint: { 'line-width': ['interpolate', ['linear'], ['zoom'], 8, 1, 14, 10] } },
    { id: 'bridge-street-trunk:outline', type: 'line', paint: { 'line-width': 4 } },
    { id: 'water-river', type: 'line', paint: { 'line-width': 2 } },
    { id: 'label-street-primary', type: 'symbol', layout: { 'text-size': 12 } }
  ];
  const builder = { osm: () => ({ version: 8, sources: {}, layers: JSON.parse(JSON.stringify(layers)) }) };
  const { map } = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: builder,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', versatiles: { builder: 'osm', roadWidth: 1.5, options: { theme: 'colorful' } } }) });
  const byId = {};
  map.opts.style.layers.forEach((l) => { byId[l.id] = l; });
  assert.deepEqual(byId['street-primary'].paint['line-width'], ['interpolate', ['linear'], ['zoom'], 8, 1.5, 14, 15]);
  assert.equal(byId['bridge-street-trunk:outline'].paint['line-width'], 6);
  assert.equal(byId['water-river'].paint['line-width'], 2);
  assert.equal(byId['label-street-primary'].layout['text-size'], 12);
});

test('VersaTiles base map: layers retouched by the entry (overrides: ids matched, paint and layout set)', () => {
  const layers = [
    { id: 'street-track', type: 'line', paint: { 'line-color': 'white', 'line-opacity': 0.5 }, layout: {} },
    { id: 'bridge-street-track', type: 'line', paint: { 'line-color': 'white' }, layout: {} },
    { id: 'street-track:outline', type: 'line', paint: { 'line-color': 'grey' }, layout: {} },
    { id: 'street-minor', type: 'line', paint: { 'line-color': 'white' } }
  ];
  const builder = { osm: () => ({ version: 8, sources: {}, layers: JSON.parse(JSON.stringify(layers)) }) };
  const overrides = [
    { layers: '^(bridge-)?street-track$', paint: { 'line-color': '#114021', 'line-opacity': 1 } },
    { layers: '^street-track:outline$', layout: { visibility: 'none' } },
    { layers: '^street-minor$', minzoom: 9 }
  ];
  const { map } = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: builder,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', versatiles: { builder: 'osm', overrides, options: { theme: 'colorful' } } }) });
  const byId = {};
  map.opts.style.layers.forEach((l) => { byId[l.id] = l; });
  assert.equal(byId['street-track'].paint['line-color'], '#114021');
  assert.equal(byId['street-track'].paint['line-opacity'], 1);
  assert.equal(byId['bridge-street-track'].paint['line-color'], '#114021');
  assert.equal(byId['street-track:outline'].layout.visibility, 'none');
  assert.equal(byId['street-minor'].paint['line-color'], 'white');
  assert.equal(byId['street-minor'].minzoom, 9);
});

test('VersaTiles base map: label halos thinned and sharpened by the entry\'s labelHalo', () => {
  const layers = [
    { id: 'label-place-town', type: 'symbol', paint: { 'text-halo-width': 2, 'text-halo-blur': 1 } },
    { id: 'label-street-primary', type: 'symbol', paint: { 'text-halo-width': ['interpolate', ['linear'], ['zoom'], 12, 1, 16, 2] } },
    { id: 'poi-shop', type: 'symbol', paint: {} },
    { id: 'street-primary', type: 'line', paint: { 'line-width': 3 } }
  ];
  const builder = { osm: () => ({ version: 8, sources: {}, layers: JSON.parse(JSON.stringify(layers)) }) };
  const { map } = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: builder,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', versatiles: { builder: 'osm', labelHalo: { width: 0.5, blur: 0 }, options: { theme: 'colorful' } } }) });
  const byId = {};
  map.opts.style.layers.forEach((l) => { byId[l.id] = l; });
  assert.equal(byId['label-place-town'].paint['text-halo-width'], 1);
  assert.equal(byId['label-place-town'].paint['text-halo-blur'], 0);
  assert.deepEqual(byId['label-street-primary'].paint['text-halo-width'], ['interpolate', ['linear'], ['zoom'], 12, 0.5, 16, 1]);
  assert.equal(byId['label-street-primary'].paint['text-halo-blur'], 0);
  assert.equal(byId['poi-shop'].paint['text-halo-width'], undefined);
  assert.equal(byId['street-primary'].paint['line-width'], 3);
});

test('VersaTiles base map: the place and region names styled by the entry\'s labels, the others kept', () => {
  const layers = [
    { id: 'label-place-town', type: 'symbol', 'source-layer': 'place_labels',
      layout: { 'text-font': ['noto_sans_regular'], 'text-size': ['interpolate', ['linear'], ['zoom'], 8, 10, 12, 20] },
      paint: { 'text-color': '#333344', 'text-halo-color': '#ffffff', 'text-halo-width': 2, 'text-halo-blur': 1 } },
    { id: 'label-boundary-state', type: 'symbol', 'source-layer': 'boundary_labels',
      layout: { 'text-font': ['noto_sans_regular'], 'text-size': 12 }, paint: { 'text-halo-width': 2 } },
    { id: 'label-street-primary', type: 'symbol', 'source-layer': 'street_labels',
      layout: { 'text-font': ['noto_sans_regular'], 'text-size': 10 }, paint: { 'text-color': '#666666', 'text-halo-width': 2 } }
  ];
  const builder = { osm: () => ({ version: 8, sources: {}, layers: JSON.parse(JSON.stringify(layers)) }) };
  const labels = { color: '#141414', halo: 'rgba(255, 255, 255, 0.3)', haloWidth: 1.3, regionHaloWidth: 1, haloBlur: 0.8, bold: true, size: 1.15 };
  const { map } = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: builder,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', versatiles: { builder: 'osm', labels, options: { theme: 'colorful' } } }) });
  const byId = {};
  map.opts.style.layers.forEach((l) => { byId[l.id] = l; });
  const town = byId['label-place-town'];
  assert.equal(town.paint['text-color'], '#141414');
  assert.equal(town.paint['text-halo-color'], 'rgba(255, 255, 255, 0.3)');
  assert.equal(town.paint['text-halo-width'], 1.3);
  assert.equal(town.paint['text-halo-blur'], 0.8);
  assert.deepEqual(town.layout['text-font'], ['noto_sans_bold']);
  assert.deepEqual(town.layout['text-size'], ['interpolate', ['linear'], ['zoom'], 8, 11.5, 12, 23]);
  assert.equal(byId['label-boundary-state'].paint['text-halo-width'], 1);
  assert.equal(byId['label-boundary-state'].layout['text-size'], 13.8);
  assert.equal(byId['label-street-primary'].paint['text-color'], '#666666');
  assert.deepEqual(byId['label-street-primary'].layout['text-font'], ['noto_sans_regular']);
});

test('VersaTiles base map: the ready-made style without the builder, and local names for Chinese', () => {
  const none = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR',
    resolveBg: () => ({ vector: true, styleUrl: 'https://vt/muted/style.json', versatiles: { builder: 'osm', options: { theme: 'muted' } } }) });
  assert.equal(none.map.opts.style, 'https://vt/muted/style.json');
  const calls = [];
  loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'zh-CN', VersaTilesStyle: vtBuilder(calls),
    resolveBg: () => ({ vector: true, styleUrl: 'https://vt/muted/style.json', versatiles: { builder: 'osm', options: { theme: 'muted' } } }) });
  assert.equal(calls[0][1].text.language, 'local');
});

test('names from another style: none fetched when the style has its own', async () => {
  const { fetched } = extrasHarness({ vector: true, styleUrl: 'https://sat/style.json', namesFrom: 'https://osm/colorful.json' }, [
    { id: 'satellite', type: 'raster' },
    { id: 'label-place-city', type: 'symbol', 'source-layer': 'place_labels', layout: { 'text-field': ['get', 'name'] } }
  ], () => Promise.resolve({ ok: true, json: () => Promise.resolve({ sources: {}, layers: [] }) }));
  await tick();
  assert.deepEqual(fetched.filter((u) => /colorful/.test(u)), []);
});

test('a base map without the cycling flag is left as it is', () => {
  const { map } = extrasHarness({ vector: true, styleUrl: 'https://osm/colorful.json' }, [
    { id: 'way-cycleway', type: 'line', paint: { 'line-color': 'white' } }
  ]);
  assert.equal(map.getLayer('way-cycleway').paint['line-color'], 'white');
  assert.equal(map.getLayer('base-cycle-routes'), undefined);
});

test('satellite base map: the names of another style go over it, lifted like the style\'s own', async () => {
  const names = {
    sources: { 'versatiles-shortbread': { type: 'vector', tiles: ['https://osm/{z}/{x}/{y}.mvt'] } },
    layers: [
      { id: 'water', type: 'fill', source: 'versatiles-shortbread', 'source-layer': 'water_polygons' },
      { id: 'label-street-primary', type: 'symbol', source: 'versatiles-shortbread', 'source-layer': 'street_labels' },
      { id: 'label-place-city', type: 'symbol', source: 'versatiles-shortbread', 'source-layer': 'place_labels', layout: { 'text-field': ['get', 'name'] }, paint: { 'text-color': 'black' } },
      { id: 'label-boundary-country-large', type: 'symbol', source: 'versatiles-shortbread', 'source-layer': 'boundary_labels', layout: { 'text-field': ['get', 'name'] } }
    ]
  };
  const { adapter, map, fetched } = extrasHarness({ vector: true, dark: true, styleUrl: 'https://sat/style.json', namesFrom: 'https://osm/colorful.json' },
    [{ id: 'satellite', type: 'raster' }],
    () => Promise.resolve({ ok: true, json: () => Promise.resolve(names) }));
  await tick(); await tick();
  assert.ok(fetched.includes('https://osm/colorful.json'));
  assert.equal(map.getSource('names-versatiles-shortbread').tiles[0], 'https://osm/{z}/{x}/{y}.mvt');
  assert.equal(map.getLayer('names-label-place-city').source, 'names-versatiles-shortbread');
  assert.ok(map.getLayer('names-label-boundary-country-large'));
  assert.equal(map.getLayer('names-label-street-primary'), undefined);
  assert.equal(map.getLayer('names-water'), undefined);
  adapter.setLines('pressure', true);
  map.addLayer({ id: 'lv-pres-gl', type: 'custom' }, undefined);
  adapter.restack();
  const ids = map.getLayersOrder();
  assert.ok(ids.indexOf('names-label-place-city') > ids.indexOf('lv-pres-gl'), ids.join());
  assert.equal(map.getLayer('names-label-place-city').paint['text-color'], '#8f8f8f');
});

test('base names: a vector base map with names of its own needs no city file', async () => {
  const { adapter, fetched } = labelsHarness();
  adapter.setLines('pressure', true);
  adapter.redrawCities();
  await tick(); await tick();
  assert.deepEqual(fetched.filter((u) => /places/.test(u)), []);
  assert.equal(adapter.citiesState(), null);
});

test('VersaTiles base map: layers added by the entry (addLayers) under the place names, on the source of their source layer', () => {
  const layers = [
    { id: 'street-primary', type: 'line', source: 'versatiles-shortbread', 'source-layer': 'streets', paint: {} },
    { id: 'label-street-primary', type: 'symbol', source: 'versatiles-shortbread', 'source-layer': 'street_labels', layout: { 'text-font': ['noto_sans_regular'] }, paint: {} },
    { id: 'label-place-city', type: 'symbol', source: 'versatiles-shortbread', 'source-layer': 'place_labels', layout: {}, paint: {} }
  ];
  const builder = { osm: () => ({ version: 8, sources: {}, layers: JSON.parse(JSON.stringify(layers)) }) };
  const addLayers = [{ id: 'label-street-ref', type: 'symbol', 'source-layer': 'street_labels', minzoom: 12,
    layout: { 'text-field': ['get', 'ref'] }, paint: { 'text-color': '#333' } }];
  const { map } = loadAdapter({ BG_CURRENT: 'vt', SYS_LOCALE: 'fr-FR', VersaTilesStyle: builder,
    resolveBg: () => ({ vector: true, styleUrl: 'https://osm/colorful.json', versatiles: { builder: 'osm', addLayers, options: { theme: 'colorful' } } }) });
  const ids = map.opts.style.layers.map((l) => l.id);
  assert.deepEqual(ids, ['street-primary', 'label-street-primary', 'label-street-ref', 'label-place-city']);
  const ref = map.opts.style.layers[2];
  assert.equal(ref.source, 'versatiles-shortbread');
  // The font of the style's own street names when the entry names none.
  assert.deepEqual(ref.layout['text-font'], ['noto_sans_regular']);
  assert.equal(ref.minzoom, 12);
  // The entry's own list is left as it was.
  assert.equal(addLayers[0].source, undefined);
});
