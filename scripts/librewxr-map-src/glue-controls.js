// ==========================================================================
// Glue script 3: create the viewer and expose the QML-facing window.* API.
// ==========================================================================
var config = {
  apiFixed: API_BASE,
  strings: STRINGS,
  view: { lat: LAT, lon: LON, zoom: INIT_ZOOM, maxZoom: 13 },
  layerMode: ACTIVE_LAYER,                      // 'radar' | 'satellite' | 'both'
  colorScheme: CURRENT_COLOR,                   // clamped 0..12
  cells: CELLS_INIT,                            // 'light' | 'dark' | '' (URL)
  arrows: (ARROWS_ON ? (ACTIVE_THEME === 'dark' ? 'light' : 'dark') : ''),
  alerts: ALERTS_INIT,                          // fetch + overlay alerts at boot
  smooth: SMOOTH_INIT,
  snow: SNOW_INIT,
  format: FORMAT_INIT,
  tileSize: TILESIZE_INIT,
  theme: ACTIVE_THEME,                          // 'dark' | 'light'
  locateMode: 'view',
  nowMarker: true,
  nowMarkerLabel: true,
  locale: SYS_LOCALE,
  hour12: HOUR12,
  onThemeChange: function (theme) {
    // The QML chrome only knows arrows on/off; the page derives the arrow
    // color from the map theme, so re-derive it whenever the theme moves.
    if (arrowsOn) viewer.setArrows(theme === 'dark' ? 'light' : 'dark');
    if (windLayer) windLayer.setTheme(theme);
  }
};

// Whether motion arrows are currently on. Initialized from the same derivation
// used for config.arrows above (ARROWS_ON), so onThemeChange stays correct.
var arrowsOn = ARROWS_ON;

// The catalog the viewer gets pushed on its socket serves the animation's
// radar and satellite too (glue-anim-radar.js): wrapped before it opens.
var animPush = typeof WidgetAnimRadar !== 'undefined'
  ? WidgetAnimRadar.watchPush(window, function (c) { animCatalogTake(c); })
  : null;

// Capture the viewer API: every window.* setter drives the engine directly.
var viewer = window.LibreWXR.createViewer(config, _widgetAdapter);

// === QML-FACING WINDOW API ===
window.setLayerMode = function (mode) { viewer.setLayerMode(mode); };

window.setColorScheme = function (n) { viewer.setColorScheme(n); };

window.setArrows = function (on) {
    arrowsOn = !!on;
    viewer.setArrows(arrowsOn ? (currentTheme() === 'dark' ? 'light' : 'dark') : '');
};

window.setCells = function (mode) { viewer.setCells(mode); };

window.setAlerts = function (on) { animRadarOpts.alerts = !!on; alertsApply(); };

window.setTheme = function (theme) { viewer.setTheme(theme); };

// WIDGET PATCH: live tile-options bridge for the Options panel (Smoothing /
// Snow mask / Format / Tile size). The engine already exposes these on
// `viewer` (see the createViewer return statement above) - only the
// window.* facade for the QML side was missing the last four.
window.setSmooth = function (on) { viewer.setSmooth(!!on); };

window.setSnow = function (on) { viewer.setSnow(!!on); };

window.setFormat = function (fmt) { viewer.setFormat(fmt); };

window.setTileSize = function (size) { viewer.setTileSize(size); };
// /WIDGET PATCH

window.setBackground = function (id) {
  if (id !== 'auto') {
    var found = false;
    for (var i = 0; i < BG_LIST.length; i++) {
      if (BG_LIST[i].id === id) { found = true; break; }
    }
    if (!found) return; // invalid id
  }
  BG_CURRENT = id;
  var theme = currentTheme();
  if (_widgetAdapter && typeof _widgetAdapter.setBasemap === 'function') {
    _widgetAdapter.setBasemap(theme);
  }
  renderBgMenu(); // keep the picker's active mark in sync with config-driven changes
};

window.fixViewport = function () {
  var m = _widgetAdapter ? _widgetAdapter.getMap() : null;
  if (!m) return;
  // Reproduce the old cure for the plasmoid's WebEngineView: recalculate the
  // container size and do an invisible 1px pan-and-back, which forces Leaflet
  // to reset its view and Chromium to repaint the damaged surface.
  _widgetAdapter.resize();
  if (windLayer) windLayer.nudging = true;
  _widgetAdapter.nudge();
  if (windLayer) windLayer.nudging = false;
  // The view is final now: the wind may start drawing.
  viewportSettled = true;
  if (windLayer) windLayer.settle();
  document.body.classList.add('lv-ready');   // fade the whole view in (overrides.css)
  // Timeout rearm: the engine's moveend restarts a quiet background preload,
  // which the cancelling 1px nudge (never a real view change) safely ignores.
  setTimeout(function () { _widgetAdapter.resize(); }, 400);
};

// Called by the widget when a page kept loaded comes back into view: answer
// with document.title 'ready:<token>' once the map has its real size and the
// layers on screen have their tiles, so the view fades in on a full map.
// Built hidden, the page had a 0 px map and has loaded nothing yet, and the
// popup goes through a smaller layout before its final one: wait for a size
// that holds still for 200 ms, then for its tiles. A tile
// that fails counts as done (a server down does not hold the fade), and the
// answer comes after 1.5 s at the latest, so a wind request that fails
// (Open-Meteo down, rate limit) does not hold the fade either. Hidden layers
// (radar frames preloaded at opacity 0) are not waited for.
window.signalWhenLoaded = function (token) {
  var m = _widgetAdapter ? _widgetAdapter.getMap() : null;
  var start = Date.now(), lastSize = '', still = 0;
  var answer = function () { document.title = 'ready:' + token; };
  if (!m) { answer(); return; }
  var busy = function () {
    var loading = _widgetAdapter.tilesBusy();
    // The wind draws once its grid is in, from memory or from Open-Meteo.
    if (windLayer && !windLayer.isDrawing()) loading = true;
    // The temperature once its first picture is on the map.
    if (tempLayer && !tempLayer.isDrawing()) loading = true;
    return loading;
  };
  var check = function () {
    if (Date.now() - start > 1500) { answer(); return; }
    // Leaflet requests the tiles of a new size a moment after it gets it.
    var key = _widgetAdapter.sizeKey();
    still = key.indexOf('0x') !== 0 && key === lastSize ? still + 1 : 0;
    lastSize = key;
    if (still >= 4 && !busy()) { answer(); return; }
    setTimeout(check, 50);
  };
  setTimeout(check, 50);
};

// === WIND LAYER (Open-Meteo particles, glue-wind.js) ===
var _windSource = new WidgetWind.WindSource(WIND_API_BASE ? { apiBase: WIND_API_BASE } : {});
// The open-data wind (glue-wind-open.js), on the pages that have it.
var _windOpen = typeof WidgetOpenData === 'undefined' ? null : new WidgetOpenData.Loader({
  base: WIND_FILES_BASE || undefined,
  importReader: function () { return import('./vendor/index.browser.js'); }
});
var _windDem = new WidgetWind.DemTiles({});
var windLayer = null;
var windLevel = WIND_LEVEL;   // '10m' | '700hPa'
var windFps = WIND_FPS, windMaxFps = WIND_MAX_FPS;
var windLineWidth = WIND_LINE_WIDTH;
var windDensity = WIND_DENSITY;
// A palette that does not parse (a broken settings entry) gives the default one.
var windPalette = WidgetWind.WindField.parsePalette(WIND_PALETTE_PARAM);
var viewportSettled = false;   // set by the first window.fixViewport()

window.setWind = function (on) {
  var m = _widgetAdapter.getMap();
  if (!m) return;
  if (on && !windLayer) {
    windLayer = _widgetAdapter.createWindLayer(_windSource, _windOpen, _windDem, {
      fps: windFps, maxFps: windMaxFps, relief: WIND_RELIEF, theme: currentTheme(), level: windLevel,
      lineWidth: windLineWidth, palette: windPalette, density: windDensity
    });
    if (!windLayer) return;
    windLayer.addTo(m);
    // Switched on after the page settled: nothing left to wait for.
    if (viewportSettled) windLayer.settle();
  } else if (!on && windLayer) {
    windLayer.remove();
    windLayer = null;
  }
  creditOpenMeteo();
};

// Frame-rate budget chosen in the widget settings (economy / balanced / smooth).
window.setWindRate = function (fps, maxFps) {
  windFps = fps; windMaxFps = maxFps;
  if (windLayer) windLayer.setRate(fps, maxFps);
};

// Particle width chosen in the wind layer's options (CSS px), for the
// radar's wind and the animation's.
window.setWindWidth = function (w) {
  windLineWidth = w;
  if (windLayer) windLayer.setLineWidth(w);
  var t = anim && anim.group.track('wind');
  if (t) t.layer.setLineWidth(w);
};

// Particle density chosen in the wind layer's options (1 = one particle per
// 300 px2), for the radar's wind and the animation's.
window.setWindDensity = function (d) {
  windDensity = d;
  if (windLayer) windLayer.setDensity(d);
  var t = anim && anim.group.track('wind');
  if (t) t.layer.setDensity(d);
};

// Wind palette chosen in the widget settings, in the "max:rrggbb" x 8 form.
window.setWindPalette = function (s) {
  windPalette = WidgetWind.WindField.parsePalette(s);
  if (windLayer) windLayer.setPalette(windPalette);
  var t = anim && anim.group.track('wind');
  if (t) t.layer.setPalette(windPalette);
};

// '10m' (surface, relief-aware) or '700hPa' (the flow that steers the rain).
window.setWindLevel = function (level) {
  windLevel = level === '700hPa' ? '700hPa' : '10m';
  if (windLayer) windLayer.setLevel(windLevel);
};

// Popup collapsed/expanded: the page may not see a visibility change, so QML says it.
window.setWindActive = function (active) {
  if (windLayer) windLayer.setActive(!!active);
};

if (WIND_ON) window.setWind(true);

// === TEMPERATURE LAYER (glue-temp.js, glue-temp-layer.js; MapLibre page) ===
// It reads the wind's API grids and open-data files (one request serves
// both) and its own elevation tiles, kept apart from the wind's: it asks
// for tiles at every zoom.
window.tempAvailable = typeof WidgetTemp !== 'undefined' && !!WidgetTemp.TempLayer &&
  typeof _widgetAdapter.setTempTiles === 'function';
var tempLayer = null;
var _tempDem = window.tempAvailable ? new WidgetWind.DemTiles({ maxKept: 96 }) : null;
var tempPalette = window.tempAvailable ? WidgetTemp.paletteFromParam(TEMP_PALETTE_PARAM) : null;
var tempOpacity = window.tempAvailable ? WidgetTemp.normOpacity(TEMP_OPACITY) : 45;
var tempStep = window.tempAvailable ? WidgetTemp.normStep(TEMP_STEP) : 5;
var tempUnit = TEMP_UNIT;

// Open-Meteo credited while its data show.
function creditOpenMeteo() {
  if (_widgetAdapter.setDataAttribution) _widgetAdapter.setDataAttribution(!!(windLayer || tempLayer || anim));
}

window.setTemp = function (on) {
  var m = _widgetAdapter.getMap();
  if (!m || !window.tempAvailable) return;
  if (on && !tempLayer) {
    tempLayer = new WidgetTemp.TempLayer(_widgetAdapter, _windSource, _windOpen, _tempDem, {
      stops: tempPalette, step: tempStep, unit: tempUnit, opacity: tempOpacity
    });
    tempLayer.addTo(m);
  } else if (!on && tempLayer) {
    tempLayer.remove();
    tempLayer = null;
  }
  creditOpenMeteo();
};

// Palette chosen in the widget settings, "t:rrggbb,..." with t in °C.
window.setTempPalette = function (s) {
  if (!window.tempAvailable) return;
  tempPalette = WidgetTemp.paletteFromParam(s);
  if (tempLayer) tempLayer.setPalette(tempPalette);
  var t = anim && anim.group.track('temperature');
  if (t) t.layer.setPalette(tempPalette);
};

// Opacity of the layer in percent, from the widget settings.
window.setTempOpacity = function (n) {
  if (!window.tempAvailable) return;
  tempOpacity = WidgetTemp.normOpacity(n);
  if (tempLayer) tempLayer.setOpacity(tempOpacity);
  var t = anim && anim.group.track('temperature');
  if (t) t.layer.setOpacity(tempOpacity);
};

// Width of the bands (0: smooth gradient), in the unit below.
window.setTempStep = function (n) {
  if (!window.tempAvailable) return;
  tempStep = WidgetTemp.normStep(n);
  if (tempLayer) tempLayer.setStep(tempStep);
  var t = anim && anim.group.track('temperature');
  if (t) t.layer.setStep(tempStep);
};

// The widget's temperature unit, 'C' or 'F': the bands and the legend follow it.
window.setTempUnit = function (u) {
  if (!window.tempAvailable) return;
  tempUnit = WidgetTemp.normUnit(u);
  if (tempLayer) tempLayer.setUnit(tempUnit);
  var t = anim && anim.group.track('temperature');
  if (t) t.layer.setUnit(tempUnit);
};

// The stack of the weather layers, chosen in the widget settings: ids top
// first (radar, satellite, precipitation, clouds, temperature, pressure,
// humidity, dewpoint, airquality); the isobars go over the highest field.
window.setLayerOrder = function (order) {
  if (_widgetAdapter.setLayerOrder) _widgetAdapter.setLayerOrder(order);
};

// Coasts and borders over the color layers, from the widget's setting.
window.setMapLines = function (on) {
  if (_widgetAdapter.setLinesShown) _widgetAdapter.setLinesShown(!!on);
};
// Their width, a factor on the one drawn by default.
window.setMapLinesWidth = function (f) {
  if (_widgetAdapter.setLinesWidth) _widgetAdapter.setLinesWidth(f);
};

// The names of the big cities over the color layers, from the widget's setting.
window.setMapCities = function (on) {
  if (_widgetAdapter.setCitiesShown) _widgetAdapter.setCitiesShown(!!on);
};

// The distance scale at the bottom: 'metric', 'imperial' or 'off'.
window.setMapScale = function (unit) {
  if (_widgetAdapter.setScale) _widgetAdapter.setScale(unit);
};

// The stars, the Sun and the Moon around the globe, from the widget's setting.
window.setGlobeSky = function (on) {
  if (_widgetAdapter.setSkyShown) _widgetAdapter.setSkyShown(!!on);
};
// The Sun's light at the globe's edge, in percent (0 for none).
window.setRimGlow = function (percent) {
  if (_widgetAdapter.setRimGlow) _widgetAdapter.setRimGlow(percent);
};
// The Moon's distance from the Earth's centre, in Earth radii.
window.setMoonOrbit = function (r) {
  if (_widgetAdapter.setMoonOrbit) _widgetAdapter.setMoonOrbit(r);
};
// The Moon's size, as a multiple of the real Moon's.
window.setMoonSize = function (k) {
  if (_widgetAdapter.setMoonSize) _widgetAdapter.setMoonSize(k);
};
// The lights of the towns at night, in percent (0 for none).
window.setNightLights = function (percent) {
  if (_widgetAdapter.setNightLights) _widgetAdapter.setNightLights(percent);
};
// How many points the lights get: those of a cell of full light.
window.setNightLightsDensity = function (density) {
  if (_widgetAdapter.setNightLightsDensity) _widgetAdapter.setNightLightsDensity(density);
};

if (TEMP_ON) window.setTemp(true);

// === ANIMATIONS (glue-anim.js; MapLibre page) ===
// The weather from days before to days ahead, each layer switched on
// (temperature, wind) with pictures of its own, moved on together; the
// radar, its bar and the live wind hide meanwhile. QML drives it and reads
// window.animState() for its own time bar.
var anim = null;
var animWindOpacity = 1;       // the wind's opacity in the animation (0..1)
// Six file reads at once for all the layers together: as many as the
// temperature alone used to have; twelve ran the reader out of memory.
var animGate = typeof WidgetAnim === 'undefined' ? null : new WidgetAnim.Gate(6);
// The pictures read, kept across page loads; sorted out down to the longest
// range back the bar offers (8 days).
var animStore = typeof WidgetAnim === 'undefined' || typeof indexedDB === 'undefined' ? null : WidgetAnim.frameStore();
var ANIM_KEEP_H = 192;
// The finer regional models drawn over the temperature (WidgetModels ids,
// finest first): those the view picks (WidgetModels.pickForView), or a
// list set by hand (animSetFineModels); animSetFine switches them all.
// Their ground heights for the relief, one loader each. Those out of view
// keep their pictures while they fit in ANIM_FINE_BUDGET with those in view.
var animFine = true;
// The layers drawn with the global model alone: their "Regional models"
// option is off (animSetRegional), to download less.
var animFineOff = {};
function animFineOn(id) { return animFine && !animFineOff[id]; }
var animFineAuto = true;
var animFineModels = [];
var ANIM_FINE_BUDGET = 150e6;
var animFineKeep = typeof WidgetAnim === 'undefined' ? null : new WidgetAnim.FineKeep(ANIM_FINE_BUDGET);
var _fineOpen = {}, _fineSurface = {};
function fineSurface(model) {
  if (!_fineOpen[model]) {
    _fineOpen[model] = new WidgetOpenData.Loader({
      base: WIND_FILES_BASE || undefined, model: model, step: WidgetModels.get(model).step,
      importReader: function () { return import('./vendor/index.browser.js'); }
    });
    _fineOpen[model].loadSurface().then(function (g) { if (g) _fineSurface[model] = g.values; });
  }
  return _fineSurface[model] || null;
}
window.animAvailable = window.tempAvailable && typeof WidgetAnim !== 'undefined' && !!_windOpen;

// The layers an animation can show, by id (a WidgetAnim.FIELDS key): each
// makes its layer in manual mode and puts it on the map. As on the radar,
// far out they draw the files, closer in the API grids (anim.api: one
// request per view for both, holding every hour of the range).
var ANIM_LAYERS = {
  temperature: function (m) {
    // The graphics chip draws the files far out; the tiles everything else.
    var Layer = WidgetTemp.TempLayerGL || WidgetTemp.TempLayer;
    var layer = new Layer(_widgetAdapter, anim.api, _windOpen, _tempDem, {
      stops: tempPalette, step: tempStep, unit: tempUnit, opacity: tempOpacity, manual: true, quantum: WidgetAnim.TEMP_QUANTUM
    });
    layer.addTo(m);
    layer.setMovingStep(anim.movingStep);
    return layer;
  },
  wind: function (m) {
    var layer = _widgetAdapter.createWindLayer(anim.api, null, _windDem, {
      fps: windFps, maxFps: windMaxFps, relief: WIND_RELIEF, theme: currentTheme(), level: animWindLevel,
      lineWidth: windLineWidth, palette: windPalette, density: windDensity, manual: true, opacity: animWindOpacity
    });
    if (!layer) return null;
    layer.addTo(m);
    layer.settle();
    return layer;
  }
};

// The name the pictures of a layer are kept under while it is off, for
// layers whose pictures depend on a choice within them (by id: a function
// giving that name); the layer's id otherwise.
var ANIM_KEYS = { wind: function () { return 'wind:' + animWindLevel; } };
function animKey(id) { return ANIM_KEYS[id] ? ANIM_KEYS[id]() : id; }

// The wind of the animation at 10 m or at 700 hPa (about 3000 m, the flow
// that steers the rain), the two levels the radar's wind offers; each has
// its own pictures, kept apart, so a new level fades in over the old one.
var animWindLevel = WIND_LEVEL;
/** The field the pictures of layer id are read with. */
function animField(id) { return id === 'wind' ? WidgetAnim.windField(animWindLevel) : WidgetAnim.FIELDS[id]; }

/** Another level of the wind ('10m' or '700hPa'): the layer goes off and
    comes back at it. The level now. */
window.animSetWindLevel = function (level) {
  if (WidgetAnim.WIND_LEVELS.indexOf(level) < 0 || level === animWindLevel) return animWindLevel;
  var on = anim && anim.group && anim.group.track('wind');
  if (on) animSetLayer('wind', false);
  animWindLevel = level;
  if (on) animSetLayer('wind', true);
  return animWindLevel;
};

// Looping or not (WidgetAnim.Player.loop), kept across starts.
var animLoop = true;
// The pictures worked out between those of the files, or the play and
// the time line on real images only (lighter), kept across starts.
var animInterpolate = true;
window.animSetInterpolate = function (on) {
  animInterpolate = !!on;
  return animInterpolate;
};
/** Without the pictures in between: the times the play stops on besides
    the files' frames, those of the radar's and the satellite's images
    while they are on; null with them. */
function animStops() {
  if (animInterpolate || !anim || !animOverlays) return null;
  var out = [];
  ['radar', 'satellite'].forEach(function (k) {
    var o = animOverlays[k], r = o.on && o.range();
    if (!r) return;
    o.frames.forEach(function (f) { out.push(f.time * 1000); });
    out.push(r.end);
  });
  // The files' frames alone: each stays a whole step, as when played through.
  if (!out.length) out.holdSteps = 1;
  return out;
}
window.animSetLoop = function (on) {
  animLoop = !!on;
  if (anim) anim.player.loop = animLoop;
  return animLoop;
};

/** The Frames of layer id at times (now at nowIndex), with its finer
    models when it takes them; those of `reuse` taken over, then stopped. */
function animFramesFor(id, reuse, times, nowIndex, onFrame) {
  var frames = WidgetAnim.makeFrames(_windOpen, {
    field: animField(id), now: function () { return anim.nowMs; },
    pastH: anim.pastH, futureH: anim.futureH, times: times, nowIndex: nowIndex,
    reuse: reuse, parallel: 6, gate: animGate,
    store: animStore, pruneH: ANIM_KEEP_H, unpackLater: true,
    onFrame: onFrame || null
  });
  // None unless the layer takes them (a field taken over may hold some).
  frames.fines = animFinesOf(id).map(function (model) {
    var old = reuse && reuse.fines ? reuse.fines.filter(function (f) { return f.fileModel === model; })[0] : null;
    return animMakeFine(id, model, frames, old || animFineKeep.take(id + '|' + model));
  });
  if (reuse) reuse.stop();
  return frames;
}

/** The finer models layer id takes for the view, finest first. */
function animFinesOf(id) {
  if (!animFineField(id) || !animFineOn(id)) return [];
  if (animFineAuto) animFineModels = animPickFines();
  return animFineModels;
}

/** Pictures of layer id for the range of the animation, those of `reuse`
    (the same layer's Frames of another range, or kept while it was off)
    taken over; onShow once its first picture is drawn. */
function animTrack(id, layer, reuse, onShow) {
  var frames = animFramesFor(id, reuse, anim.group.times, anim.group.nowIndex, function (i) {
    var t = anim && anim.group.track(id);
    if (!t || t.frames !== frames) return;
    var p = anim.player;
    // The position asked for before its pictures were read (the radar's
    // last observed image, between two steps), else the picture of now,
    // goes up as soon as every layer has it; a layer switched on while
    // paused joins the others once its picture is in.
    if (p.index < 0) {
      var w = p._wanted != null ? p._wanted : anim.group.nowIndex;
      if (i === Math.floor(w) || i === Math.ceil(w)) p.show(w);
    }
    else if (!p.playing && (i === Math.floor(p.index) || i === Math.ceil(p.index))) p.seek(p.index);
  });
  var fines = frames.fines;
  // Loading, it holds no other layer: they play on, it joins them picture
  // by picture; once loaded, they wait for it again where it misses one.
  anim.group.add(id, frames, layer, { onShow: onShow, optional: true });
  var t0 = Date.now();
  frames.load().then(function () {
    var t = anim && anim.group.track(id);
    if (t && t.frames === frames) anim.group.setOptional(id, false);
    console.log('[anim] ' + id + ': ' + frames.packed.filter(Boolean).length + '/' + frames.times.length + ' pictures in ' +
      (Date.now() - t0) + ' ms, ' + frames.fromStore + ' from the store');
  }, function (err) { console.warn('[anim] ' + id + ': ' + err); });
  fines.forEach(animLoadFine);
}

/** A finer model's edge weights are in: it fades in over the picture
    shown; paused, that picture is drawn again until it is in full. */
// One loop for every model whose weights come in, each pushing its end.
var animFineFadeEnd = 0, animFineFading = false;
function animFineFadeIn() {
  animFineFadeEnd = Date.now() + WidgetAnim.WEIGHTS_FADE_MS + 50;
  if (animFineFading) return;
  animFineFading = true;
  (function again() {
    if (!anim || Date.now() >= animFineFadeEnd) { animFineFading = false; return; }
    var p = anim.player;
    if (!p.playing && p.index >= 0 && p.target === null) p.seek(p.index);
    requestAnimationFrame(again);
  })();
}

/** The regional models for the map's view, finest first. */
function animPickFines() {
  var b = _widgetAdapter.getMap().getBounds();
  return WidgetModels.pickForView({ south: b.getSouth(), west: b.getWest(), north: b.getNorth(), east: b.getEast() });
}

/** The field of the finer models riding along with layer id's pictures;
    null for a layer without (pressure, clouds...), or whose field says it
    takes none (fines: false: the wind at 700 hPa, which the regional
    files do not hold; their 10 m wind would be drawn over it). */
function animFineField(id) {
  if (typeof WidgetModels === 'undefined') return null;
  if (animField(id) && animField(id).fines === false) return null;
  return { temperature: WidgetAnim.FIELDS.temperatureFine, wind: WidgetAnim.FIELDS.windFine }[id] || null;
}

/** The pictures of finer model `model` riding along with layer id's
    frames, those of `reuse` (the same model's, paused or of another
    range) taken over. The temperature brings the model's ground height. */
function animMakeFine(id, model, frames, reuse) {
  var temp = id === 'temperature';
  if (temp) fineSurface(model);
  var fine = WidgetAnim.makeFrames(_windOpen, {
    field: animFineField(id), fileModel: model, now: function () { return anim.nowMs; },
    pastH: anim.pastH, futureH: anim.futureH, times: anim.group.times, nowIndex: anim.group.nowIndex,
    reuse: reuse, parallel: 6, gate: animGate,
    store: animStore, pruneH: ANIM_KEEP_H, surface: temp ? function () { return fineSurface(model); } : null,
    onWeights: animFineFadeIn,
    unpackLater: true,
    onFrame: function (i) {
      var t = anim && anim.group.track(id), p = anim && anim.player;
      if (!t || t.frames !== frames || (frames.fines || []).indexOf(fine) < 0 || p.index < 0 || p.playing) return;
      if (i === Math.floor(p.index) || i === Math.ceil(p.index)) p.seek(p.index);
    }
  });
  fine.keepKey = id + '|' + model;
  if (reuse) reuse.stop();
  return fine;
}

function animLoadFine(fine) {
  var t1 = Date.now();
  fine.load().then(function () {
    console.log('[anim] ' + fine.field.id + ' ' + fine.fileModel + ': ' + fine.packed.filter(Boolean).length + '/' + fine.times.length + ' pictures in ' +
      (Date.now() - t1) + ' ms, ' + fine.fromStore + ' from the store');
  }, function (err) { console.warn('[anim] ' + fine.field.id + ' ' + fine.fileModel + ': ' + err); });
}

/** The map moved: the models the view picks now, if they changed. Those
    leaving keep their pictures (animFineKeep), those coming take theirs
    back or read them; the picture shown is drawn again with them. */
function animFineMoved() {
  if (!anim || !animFine || !animFineAuto) return;
  var ids = animPickFines();
  if (ids.join() === animFineModels.join()) return;
  animSetFines(ids);
}

// A regional model left out (its newest run too old, its files or its
// grid unreadable: WidgetModels.drop): the view picks again without it,
// so the next models, or the global one alone, take its place.
if (typeof WidgetModels !== 'undefined' && WidgetModels.onDrop) {
  WidgetModels.onDrop(function () { setTimeout(animFineMoved, 0); });
}

function animSetFines(ids) {
  animFineModels = ids;
  if (!anim) return;
  var shown = 0;
  anim.group.tracks.forEach(function (t) {
    if (!animFineField(t.id)) return;
    var frames = t.frames, old = frames.fines || [];
    var fines = (animFineOn(t.id) ? ids : []).map(function (model) {
      var here = old.filter(function (f) { return f.fileModel === model; })[0];
      if (here) return here;
      var fine = animMakeFine(t.id, model, frames, animFineKeep.take(t.id + '|' + model));
      animLoadFine(fine);
      return fine;
    });
    old.forEach(function (f) { if (fines.indexOf(f) < 0) animFineKeep.put(f); });
    frames.fines = fines;
    shown += fines.reduce(function (n, f) { return n + WidgetAnim.heldBytes(f); }, 0);
  });
  animFineKeep.trim(shown);
  console.log('[anim] regional models: ' + (ids.join(', ') || 'none') + '; kept out of view: ' +
    animFineKeep.kept.map(function (f) { return f.keepKey || f.fileModel; }).join(', '));
  var p = anim.player;
  if (p.index >= 0 && !p.playing) p.seek(p.index);
}

/** New pictures for pastH hours before now and futureH after, one every
    stepH hours (WidgetAnim.STEP_H, the files' own; 1 for the radar and
    satellite alone, no layer then), those already read taken over; the
    time shown stays, now moves on with the clock. span { start, end } (ms): from the one to the other
    instead, the ends themselves (the range of the radar or satellite). */
function animLoad(pastH, futureH, stepH, span, fresh) {
  // Layers fading out belong to the old range: they go at once.
  anim.switcher.flush();
  var old = anim.group, oldStepH = anim.stepH;
  anim.nowMs = Date.now();
  anim.stepH = stepH || WidgetAnim.STEP_H;
  if (span) {
    pastH = Math.max(0, Math.ceil((anim.nowMs - span.start) / 3600e3));
    futureH = Math.max(0, Math.ceil((span.end - anim.nowMs) / 3600e3));
  }
  anim.pastH = pastH;
  anim.futureH = futureH;
  // A range of the radar or satellite stays when a forecast layer comes:
  // then on the files' steps that cover it.
  anim.span = span || null;
  // The radar on: the range reaches back to its last observed image, where
  // the time line opens (WidgetAnimRadar.nowTime); the step of now, up to
  // 1 h 30 ahead, is often past its last image.
  var radarLast = span ? null : animRadarLastPast();
  var coverH = WidgetAnimRadar.pastToCover(pastH, anim.stepH, anim.nowMs, radarLast);
  var ft = animTimes(anim.stepH, span, coverH, futureH);
  anim.group = anim.player.frames = anim.player.layer = new WidgetAnim.Group(ft.times, ft.now);
  // On the files' steps, the play keeps to the range itself: its forecast
  // layers are only added to it.
  anim.player.bounds = span && anim.stepH >= WidgetAnim.STEP_H ? WidgetAnim.spanBounds(ft.times, span.start, span.end) : null;
  anim.group.onTime = animOverlayTime;
  // The API's hours count from the present hour, the frames from the
  // nearest 3-hour step: one step more each way covers them.
  anim.api.setHours(coverH + WidgetAnim.STEP_H, futureH + WidgetAnim.STEP_H);
  // fresh (a new run is out): nothing taken over from memory, every
  // picture read again, from the store when its run has not changed.
  if (old) old.tracks.forEach(function (t) {
    if (fresh) {
      t.frames.stop();
      (t.frames.fines || []).forEach(function (f) { f.stop(); });
    }
    animTrack(t.id, t.layer, fresh ? null : t.frames);
    t.layer.reload();
  });
  // Other steps (a forecast layer on or off): the cursor keeps its time.
  var keep = old ? WidgetAnim.keptIndex(old.times, old.nowIndex, anim.player.index, ft.times, ft.now, oldStepH !== anim.stepH) : ft.now;
  if (keep === ft.now && radarLast != null) keep = anim.group.posAt(radarLast);
  anim.radarNowSet = radarLast != null;
  // A seek still waiting for the player's tick is a position on the old
  // range: on the new one it would land elsewhere (a layer switched on at
  // the start asked for 0, the old range's 19:00, then 16:00 on the new).
  anim.player.target = null;
  anim.player.index = -1;
  anim.player.show(anim.player._clamp(keep));
  animPreloadSoon(!!fresh);
}

/** The times of the pictures at steps of stepH hours: over span (a range
    of the radar or satellite), else pastH before and futureH after now. */
function animTimes(stepH, span, pastH, futureH) {
  if (span) {
    return stepH >= WidgetAnim.STEP_H ? WidgetAnim.alignedTimes(span.start, span.end, anim.nowMs, stepH)
      : WidgetAnim.spanTimes(span.start, span.end, anim.nowMs, stepH);
  }
  return WidgetAnim.frameTimes(anim.nowMs, pastH, futureH, stepH);
}

// The layers switched off, read ahead (the widget's "Download the forecast
// layers in the background"): their pictures parked as if they had just
// been switched off, so switching one on takes them back at once. Without,
// the first time the wind came on it read and unpacked its pictures and
// those of its finer models first, a second or more. One layer at a time,
// a moment after the range is set (the layers shown first), at the times
// a forecast layer switched on would have (the files' 3-hour steps).
var PRELOAD_DELAY_MS = 1500;
var animPreloadIds = [], animPreloadJob = 0, animPreloadTimer = null;
window.animSetPreload = function (ids) {
  animPreloadIds = (ids || []).filter(function (id) { return !!ANIM_LAYERS[id]; });
  animPreloadSoon(false);
};

/** Read the layers off again once the range has settled; fresh: a new run,
    nothing taken over from memory. */
function animPreloadSoon(fresh) {
  var job = ++animPreloadJob;
  if (animPreloadTimer) clearTimeout(animPreloadTimer);
  animPreloadTimer = null;
  if (!anim || !animPreloadIds.length) return;
  animPreloadTimer = setTimeout(function () { animPreloadTimer = null; animPreload(job, fresh); }, PRELOAD_DELAY_MS);
}

function animPreload(job, fresh) {
  if (!anim) return;
  var ft = anim.stepH >= WidgetAnim.STEP_H ? { times: anim.group.times, now: anim.group.nowIndex }
    : animTimes(WidgetAnim.STEP_H, anim.span, anim.pastH, anim.futureH);
  var ids = animPreloadIds.slice(), t0 = Date.now();
  (function next() {
    if (!anim || job !== animPreloadJob) return;
    var id = ids.shift();
    if (!id) { console.log('[anim] layers off read ahead in ' + (Date.now() - t0) + ' ms'); return; }
    if (anim.group.track(id)) { next(); return; }
    var key = animKey(id), old = anim.switcher.takeParked(key);
    if (old && fresh) { old.stop(); old = null; }
    // Read already for these times and these finer models: kept as it is
    // (no latest.json, store sorting or new Frames on every range change).
    if (old && old.done && (old.fines || []).every(function (f) { return f.done; }) && animSameList(old.times, ft.times)
        && animSameList((old.fines || []).map(function (f) { return f.fileModel; }), animFinesOf(id))) {
      anim.switcher.park(key, old);
      next();
      return;
    }
    var frames = animFramesFor(id, old, ft.times, ft.now, null);
    // Parked at once: switched on meanwhile, it is taken over as it stands.
    anim.switcher.park(key, frames);
    var all = [frames].concat(frames.fines);
    Promise.all(all.map(function (f) { return f.load().catch(function () {}); })).then(function () {
      if (anim && anim.switcher.parked(key) && !anim.group.track(id)) frames.pause();
      next();
    });
  })();
}

function animSameList(a, b) {
  if (a.length !== b.length) return false;
  for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
  return true;
}

/** Switch layer id of the animation on or off. Off, it fades out and its
    pictures are kept; on, it takes them back (nothing read again) and
    fades in with its first picture, while a color it replaces waits for
    it (WidgetAnim.Switcher). */
function animSetLayer(id, on) {
  var t = anim.group.track(id);
  var key = animKey(id);
  if (!on && t) {
    anim.group.remove(id);
    // Fading out, it plays on with the others.
    anim.group.addGhost(key, t.frames, t.layer);
    anim.switcher.leave(key, t.layer, t.frames);
  } else if (on && !t && ANIM_LAYERS[id]) {
    if (anim.stepH !== WidgetAnim.STEP_H) animLoad(anim.pastH, anim.futureH, WidgetAnim.STEP_H, anim.span);
    var back = anim.switcher.enter(key);
    if (back.layer) anim.group.removeGhost(key);
    var layer = back.layer || ANIM_LAYERS[id](_widgetAdapter.getMap());
    if (!layer) return;
    if (layer.setMoving) layer.setMoving(anim.player.playing);
    anim.switcher.entered(key, layer);
    animTrack(id, layer, back.reuse, function () { if (anim) anim.switcher.shown(key); });
    if (anim.player.index >= 0) anim.player.seek(anim.player.index);
  }
}

/** A new base map drops the layers the animation put on the map: each puts
    its own back (restyle, for those that add any; the temperature tiles
    come back with the adapter's), then the picture shown is drawn again. */
var animRestyleHooked = false;
function animRestyle() {
  if (!anim) return;
  var m = _widgetAdapter.getMap();
  anim.switcher.flush();
  anim.group.tracks.forEach(function (t) { if (t.layer.restyle) t.layer.restyle(m); });
  if (anim.player.index >= 0) anim.player.show(anim.player.index);
  animOverlaysRaise();
}

/** Start with the layers of `layers` ({ temperature: true, wind: false }),
    the temperature alone by default. true once started, false when it
    cannot be, 'wait' while the map's style loads (it takes no layer
    before): the widget asks again. */
window.animStart = function (pastH, futureH, layers) {
  var m = _widgetAdapter.getMap();
  if (!m || !window.animAvailable) return false;
  if (anim) return true;
  if (_widgetAdapter.isReady && !_widgetAdapter.isReady()) return 'wait';
  if (!animRestyleHooked && _widgetAdapter.onRestyle) { _widgetAdapter.onRestyle(animRestyle); animRestyleHooked = true; }
  if (!animMoveHooked) { m.on('moveend', animFineMoved); animMoveHooked = true; }
  if (tempLayer) { tempLayer.remove(); tempLayer = null; }
  if (windLayer) windLayer.setActive(false);
  anim = {
    group: null, player: new WidgetAnim.Player(null, null), movingStep: 1,
    // Every layer kept while off: those read ahead (animPreload) too.
    switcher: new WidgetAnim.Switcher({ keep: 12, onGone: function (key) { if (anim && anim.group) anim.group.removeGhost(key); } }),
    // Not stored: a grid of the whole range would not fit in localStorage.
    api: new WidgetWind.WindSource({ storage: null, world: false })
  };
  anim.player.slow = animSlow;
  anim.player.stops = animStops;
  anim.player.canShow = animOverlaysLoaded;
  anim.player.isIn = function (ms) {
    return !animOverlays || (animOverlays.radar.isIn(ms) && animOverlays.satellite.isIn(ms));
  };
  anim.player.loop = animLoop;
  // The sky around the globe at the time of the picture shown.
  anim.player.onShown = function (pos) {
    if (anim && anim.group && _widgetAdapter.setSkyTime) _widgetAdapter.setSkyTime(anim.group.timeAt(pos));
  };
  animLoad(pastH == null ? 24 : pastH, futureH == null ? 48 : futureH);
  _widgetAdapter.setFramesHidden(true);
  document.body.classList.add('lv-anim');
  legendGather();
  layers = layers || { temperature: true };
  for (var id in ANIM_LAYERS) if (layers[id]) animSetLayer(id, true);
  creditOpenMeteo();
  animOverlaysStart();
  alertsApply();
  return true;
};

window.animSetRange = function (pastH, futureH, stepH) { if (anim) animLoad(pastH, futureH, stepH); };
/** From startMs to endMs (the range of the radar or satellite alone), a picture every stepH hours between. */
window.animSetSpan = function (startMs, endMs, stepH) { if (anim) animLoad(0, 0, stepH, { start: startMs, end: endMs }); };
/** The widget's place changed: the map moves there, nothing reloaded. */
window.setHome = function (lat, lon) {
  config.view.lat = lat;
  config.view.lon = lon;
  if (_widgetAdapter.setHome) _widgetAdapter.setHome(lat, lon);
};
window.animSetLayer = function (id, on) { if (anim) animSetLayer(id, !!on); };

// === LAYERS PREPARED IN THE BACKGROUND ===
// With the widget's switch on and the map kept loaded behind a closed popup,
// the page looks every PREPARE_MS for a new run of the models of its layers,
// and for now leaving its step. Either way it loads the range again, so the
// new pictures are read now and stored, not at the next opening.
var PREPARE_MS = 10 * 60e3;
var animPrepareTimer = null, animPrepareBusy = false;
window.animSetPrepare = function (on) {
  if (on && !animPrepareTimer) animPrepareTimer = setInterval(animPrepareCheck, PREPARE_MS);
  else if (!on && animPrepareTimer) { clearInterval(animPrepareTimer); animPrepareTimer = null; }
};

/** Resolves to what it did: 'fresh' (a new run), 'moved' (now left its
    step), 'none', or 'skip' (no layer, playing, or a check under way). */
function animPrepareCheck() {
  if (!anim || animPrepareBusy || anim.player.playing || !anim.group.tracks.length) return Promise.resolve('skip');
  var frames = [];
  anim.group.tracks.forEach(function (t) { frames.push(t.frames); frames = frames.concat(t.frames.fines || []); });
  // The ranges of the radar or satellite alone stay where they were set.
  var moved = false;
  if (!anim.span) {
    var ft = WidgetAnim.frameTimes(Date.now(), anim.pastH, anim.futureH, anim.stepH);
    moved = ft.times[ft.now] !== anim.group.times[anim.group.nowIndex];
  }
  animPrepareBusy = true;
  return Promise.all(frames.map(function (f) { return f.newRun(); })).then(function (news) {
    animPrepareBusy = false;
    var fresh = news.some(Boolean);
    if (!anim || !(fresh || moved)) return 'none';
    console.log('[anim] prepared in the background: ' + (fresh ? 'a new run' : 'now moved on'));
    animLoad(anim.pastH, anim.futureH, anim.stepH, anim.span, fresh);
    return fresh ? 'fresh' : 'moved';
  }, function () { animPrepareBusy = false; return 'none'; });
}
// Reached by the tests through remote debugging (this module is not global).
window.animPrepareCheck = animPrepareCheck;

var animMoveHooked = false;

window.animStop = function () {
  if (!anim) return;
  animPreloadSoon(false);   // cancels a reading ahead under way
  if (animFineKeep) animFineKeep.clear();
  anim.player.stop();
  anim.group.tracks.forEach(function (t) { t.frames.stop(); t.layer.remove(); });
  anim.switcher.clear();
  animOverlaysStop();
  anim = null;
  alertsApply();
  if (_widgetAdapter.setSkyTime) _widgetAdapter.setSkyTime(null);
  if (windLayer) windLayer.setActive(true);
  _widgetAdapter.setFramesHidden(false);
  document.body.classList.remove('lv-anim');
  creditOpenMeteo();
};

window.animPlay = function (on) { if (anim) anim.player.play(on); };
/** Play or pause; the new state, so QML need not trust its last reading. */
window.animToggle = function () {
  if (!anim) return false;
  anim.player.play(!anim.player.playing);
  return anim.player.playing;
};
window.animShow = function (i) { if (anim) anim.player.seek(i); };
/** The radar's last observed image (ms) while it is on and its images known, else null. */
function animRadarLastPast() {
  return animOverlays && animOverlays.radar.on ? WidgetAnimRadar.lastPast(animCatalogData) : null;
}

/** The radar's images known or the radar switched on after the range was
    set: the range reaches back to its last observed image if it does not
    yet (a new range), and a time line still at the step of now goes to
    that image, once. */
function animRadarNow() {
  if (!anim || !anim.group || anim.span) return;
  var last = animRadarLastPast();
  if (last == null) return;
  var g = anim.group;
  if (g.times.length && g.times[0] > last) {
    animLoad(anim.pastH, anim.futureH, anim.stepH);
    return;
  }
  if (!anim.radarNowSet && !anim.player.playing && anim.player.index === g.nowIndex) anim.player.seek(g.posAt(last));
  anim.radarNowSet = true;
}

/** Back to now: the step of now, or with the radar on its last observed
    image (WidgetAnimRadar.nowTime), paused. */
window.animShowNow = function () {
  if (!anim) return;
  var g = anim.group;
  if (g.nowIndex < 0) return;
  var ms = WidgetAnimRadar.nowTime({
    radar: !!(animOverlays && animOverlays.radar.on),
    nowStep: g.timeAt(g.nowIndex),
    lastPast: WidgetAnimRadar.lastPast(animCatalogData)
  });
  anim.player.play(false);
  anim.player.seek(g.posAt(ms));
  // An old catalog (a socket gone quiet): read again, the radar and
  // satellite follow when it comes.
  if (animOverlays && Date.now() - animCatalogAt > ANIM_CATALOG_MS) animCatalog();
};
// Paused steps: one hour (dir 1 or -1), or to the next frame from its file.
window.animStep = function (dir) { if (anim) anim.player.step(dir, anim.stepH); };
window.animStepFile = function (dir) { if (anim) anim.player.stepFile(dir); };
/** Home (-1) and End (1): the first or the last picture of the range. */
window.animToEnd = function (dir) { if (anim) anim.player.toEnd(dir); };
// Paused steps of h hours (3: one frame).
/** A step of h hours (a fraction for minutes) back (-1) or ahead (1). */
window.animStepHours = function (dir, h) { if (anim) anim.player.step(dir, anim.stepH / h); };
// The step buttons follow the time shown: the radar's 10 min in its range,
// the satellite's hour in its range, where they are on; the files' step
// elsewhere (WidgetAnimRadar.stepTime).
function animStepBaseH() { return anim.stepH < 1 ? 1 / 6 : anim.stepH < 3 ? 1 : 3; }
function animStepSources(baseH) {
  if (!animOverlays || typeof WidgetAnimRadar === 'undefined') return [];
  return ['radar', 'satellite'].map(function (k) { return animOverlays[k]; }).filter(function (o) {
    return o.on && o.range() && o.gapMs < baseH * 3600e3;
  }).map(function (o) {
    var r = o.range();
    return { start: r.start, end: r.end, last: o.lastTime(), gap: o.gapMs };
  });
}
/** The step in hours of the button back (-1) or ahead (1) at the time shown. */
function animButtonStepH(dir) {
  if (!anim || anim.player.index < 0 || typeof WidgetAnimRadar === 'undefined') return anim ? animStepBaseH() : null;
  var baseH = animStepBaseH(), p = anim.player;
  return WidgetAnimRadar.stepHours(anim.group.timeAt(p._base()), dir, baseH, animStepSources(baseH));
}
window.animStepButton = function (dir) {
  if (!anim) return;
  var p = anim.player, g = anim.group, baseH = animStepBaseH(), times = g.times, last = times.length - 1;
  var sources = typeof WidgetAnimRadar === 'undefined' ? [] : animStepSources(baseH);
  if (!sources.length || p._round(dir, function () { return true; }) >= 0) { p.step(dir, anim.stepH / baseH); return; }
  // Where the files' step would land, as Player.step counts it.
  var perFrame = anim.stepH / baseH, base = p._base() * perFrame;
  var k = dir > 0 ? Math.floor(base + 1e-6) + 1 : Math.ceil(base - 1e-6) - 1;
  var t = g.timeAt(p._base()), to = WidgetAnimRadar.stepTime(t, dir, g.timeAt(Math.max(0, Math.min(last, k / perFrame))), sources);
  var pos = last;
  for (var i = 0; i < last; i++) if (to < times[i + 1]) { pos = i + Math.max(0, to - times[i]) / (times[i + 1] - times[i]); break; }
  p.play(false);
  p.seek(pos);
};
window.animSetStep = function (ms) { if (anim) anim.player.stepMs = ms; };
window.animSetMaxFps = function (fps) { if (anim) anim.player.minFrameMs = 1000 / fps; };
// Resolution of the temperature while it plays: 1 full, 2 half, 4 quarter; full again on pause.
window.animSetResolution = function (n) {
  if (!anim) return;
  anim.movingStep = n;
  var t = anim.group.track('temperature');
  if (t) t.layer.setMovingStep(n);
};

/** The finer models on or off (spike, to compare). */
window.animSetFine = function (on) {
  animFine = !!on;
  if (anim) animLoad(anim.pastH, anim.futureH, anim.stepH);
};

/** The layers (ids) drawn with the global model alone, their "Regional
    models" option off; the others take the finer models of the view.
    Their pictures read so far are kept (animFineKeep) for a switch back. */
window.animSetRegional = function (off) {
  animFineOff = {};
  (off || []).forEach(function (id) { animFineOff[id] = true; });
  if (anim) animSetFines(animFineAuto ? animPickFines() : animFineModels);
};

/** The finer models some layer draws now, in their order of priority. */
function animFinesDrawn() {
  if (!anim) return [];
  var drawn = {};
  anim.group.tracks.forEach(function (t) { (t.frames.fines || []).forEach(function (f) { drawn[f.fileModel] = true; }); });
  return animFineModels.filter(function (id) { return drawn[id]; });
}

/** The finer models drawn (ids of WidgetModels), put in their order of
    priority, finest first, unknown ids left out; null gives the choice
    back to the view. The list drawn. */
window.animSetFineModels = function (ids) {
  animFineAuto = !ids;
  var list = ids ? WidgetModels.list.map(function (m) { return m.id; }).filter(function (id) { return ids.indexOf(id) >= 0; })
    : anim ? animPickFines() : [];
  if (anim) animSetFines(list); else animFineModels = list;
  return animFineModels;
};

/** What the animation holds and has read (spike measures): bytes read by
    model, bytes of the packed pictures by layer and model. */
window.animMeasure = function () {
  var held = {};
  function add(name, f) {
    if (!f) return;
    held[name] = f.packed.reduce(function (n, p) { return n + (p ? p.reduce(function (m, a) { return m + a.byteLength; }, 0) : 0); }, 0);
    held[name + ' pictures'] = f.packed.filter(Boolean).length;
  }
  if (anim) {
    anim.group.tracks.forEach(function (t) {
      add(t.id, t.frames);
      (t.frames.fines || []).forEach(function (f) { add(t.id + ' ' + f.fileModel, f); });
    });
    // The layers off, kept or read ahead.
    anim.switcher._parked.forEach(function (p) {
      add(p.id + ' (off)', p.frames);
      (p.frames.fines || []).forEach(function (f) { add(p.id + ' (off) ' + f.fileModel, f); });
    });
  }
  var kept = {};
  if (animFineKeep) animFineKeep.kept.forEach(function (f) { kept[f.fileModel] = WidgetAnim.heldBytes(f); });
  // How the temperature is drawn: by the chip, the tiles, or the tiles after the chip failed.
  var tt = anim && anim.group.track('temperature'), tl = tt && tt.layer, draw = null;
  if (tl) draw = tl._gl && tl._gl.failed ? 'tiles (no shader)' : tl._gpuOn ? 'chip, ' + (tl._shown.fields.length - 1) + ' finer' : 'tiles';
  return { read: Object.assign({}, WidgetOpenData.traffic), held: held, kept: kept, fine: animFine, models: animFineModels, draw: draw };
};

/** { times (ms), ready, failed, now, index (a position between frames),
    time (ms) of that position, fromFile (a frame as read, not worked out),
    playing, layers ({ id: on }), models (short names of the models
    drawn: the global one, then the finer ones in view) } for the QML bar. */

/** How far each layer switched on is read: { id: { done, total } }, the
    radar and the satellite by their images (the loading box of the QML bar). */
function animProgress() {
  var out = anim.group.progress();
  ['radar', 'satellite'].forEach(function (k) {
    var p = animOverlays && animOverlays[k] && animOverlays[k].progress();
    if (p && p.total) out[k] = p;
  });
  return out;
}

window.animState = function () {
  if (!anim) return null;
  var g = anim.group, layers = {};
  for (var id in ANIM_LAYERS) layers[id] = !!g.track(id);
  return {
    times: g.times, now: g.nowIndex, index: anim.player.index, playing: anim.player.playing,
    bounds: anim.player.bounds,
    time: anim.player.index >= 0 ? g.timeAt(anim.player.index) : null,
    fromFile: anim.player.index >= 0 && g.isFile(anim.player.index),
    ready: g.times.map(function (_, i) { return g.ready(i); }), failed: g.failed(), layers: layers,
    progress: animProgress(),
    radar: animOverlayState('radar'), satellite: animOverlayState('satellite'),
    models: WidgetModels.labels(_windOpen ? _windOpen.model : 'ecmwf_ifs025', animFinesDrawn()),
    loop: animLoop, windLevel: animWindLevel,
    stepBack: animButtonStepH(-1), stepAhead: animButtonStepH(1)
  };
};

// === LEGENDS AND THE WIDGET'S LAYER COLUMN ===
// The color legends of the layers (class lv-legend, their layer in
// data-layer), each made by its own layer in the map's box, go into one
// column at the top left while the animation runs (overrides.css). Hidden
// legends stay hidden when their layer makes them again.
var legendHidden = {};
var legendStack = null;
function legendGather() {
  var host = document.getElementById('lv-map');
  if (!host || !document.body.classList.contains('lv-anim')) return;
  if (!legendStack || legendStack.parentNode !== host) {
    legendStack = document.createElement('div');
    legendStack.id = 'lv-legend-stack';
    host.appendChild(legendStack);
  }
  host.querySelectorAll('.lv-legend').forEach(function (el) {
    if (el.parentNode !== legendStack) legendStack.appendChild(el);
    var off = !!legendHidden[el.dataset.layer || ''];
    if (el.classList.contains('lv-legend-off') !== off) el.classList.toggle('lv-legend-off', off);
  });
}
/** Show (on) or hide the color legend of layer id. */
window.animSetLegend = function (id, on) {
  legendHidden[id] = !on;
  legendGather();
};
// A layer puts its legend in the map's box: only its children are watched
// (the whole page changed on every frame of the readout and the markers).
if (typeof MutationObserver !== 'undefined' && document.getElementById('lv-map')) {
  new MutationObserver(legendGather).observe(document.getElementById('lv-map'), { childList: true });
}

/** How much of the map's right the widget's layer column covers (px): the
    map's own buttons there slide left by as much. */
window.animSetRightInset = function (px) {
  document.documentElement.style.setProperty('--aww-inset', Math.max(0, +px || 0) + 'px');
};
/** The height (px) of the widget's time bar over the map's bottom: the
    map's controls at the bottom stand above it. */
window.animSetBottomInset = function (px) {
  document.documentElement.style.setProperty('--aww-bottom', Math.max(0, +px || 0) + 'px');
};
/** The blur (px) of the map under the widget's layer column and time bar; 0 for none. */
window.animSetPanelBlur = function (px) {
  px = Math.max(0, Math.min(40, +px || 0));
  document.documentElement.style.setProperty('--aww-backdrop', px > 0 ? 'blur(' + px + 'px) saturate(1.3)' : 'none');
};
/** How far everything over the map stands from its sides and from its
    top (px), on top of its own margins, and how large it is drawn (1 as
    made): more of both in full screen. */
window.animSetEdges = function (x, top, scale) {
  var s = document.documentElement.style;
  s.setProperty('--aww-edge-x', Math.max(0, +x || 0) + 'px');
  s.setProperty('--aww-edge-top', Math.max(0, +top || 0) + 'px');
  s.setProperty('--aww-scale', String(Math.max(0.5, Math.min(2, +scale || 1))));
};
/** How far down the legends start (px): under the widget's date when the
    map is too narrow for both side by side. */
/** Where the widget's date lies over the map (px): from the left, from the
    bottom, its width, height and corner radius; the map is blurred under it. */
window.animSetDateBox = function (left, bottom, w, h, r) {
  var s = document.documentElement.style, px = function (v) { return Math.max(0, +v || 0) + 'px'; };
  s.setProperty('--aww-date-left', px(left));
  s.setProperty('--aww-date-bottom', px(bottom));
  s.setProperty('--aww-date-w', px(w));
  s.setProperty('--aww-date-h', px(h));
  s.setProperty('--aww-date-r', px(r));
};
/** Where the widget's loading box lies over the map (px), as the date,
    and how much it shows (0..1, it fades in and out). */
window.animSetLoadBox = function (left, bottom, w, h, r, o) {
  var s = document.documentElement.style, px = function (v) { return Math.max(0, +v || 0) + 'px'; };
  s.setProperty('--aww-load-left', px(left));
  s.setProperty('--aww-load-bottom', px(bottom));
  s.setProperty('--aww-load-w', px(w));
  s.setProperty('--aww-load-h', px(h));
  s.setProperty('--aww-load-r', px(r));
  s.setProperty('--aww-load-o', String(Math.max(0, Math.min(1, +o || 0))));
};
window.animSetLegendTop = function (px) {
  document.documentElement.style.setProperty('--aww-legend-top', Math.max(0, +px || 0) + 'px');
};

// === RADAR AND SATELLITE OVER THE ANIMATION (glue-anim-radar.js) ===
// Their images from the LibreWXR catalog, each shown while the time of the
// animation is in its range; the animation slows down through the radar's
// (WidgetAnimRadar.slowFactor). Their tile options mirror the viewer's,
// and changing one here changes the viewer's too.
var animRadarOpts = {
  color: CURRENT_COLOR, smooth: SMOOTH_INIT, snow: SNOW_INIT, format: FORMAT_INIT, tileSize: TILESIZE_INIT,
  arrows: ARROWS_ON, lightning: false, alerts: ALERTS_INIT, cells: CELLS_INIT
};
var animOverlays = null;       // { radar, satellite } (WidgetAnimRadar.Overlay)
var alertsShown = ALERTS_INIT; // what the viewer was last told

/** The alerts are an option of the radar: over the animation they show
    only while the radar layer is on. */
function alertsApply() {
  var on = !!animRadarOpts.alerts && (!anim || !!(animOverlays && animOverlays.radar.on));
  if (on === alertsShown) return;
  alertsShown = on;
  viewer.setAlertsEnabled(on);
}
var animCatalogData = null;
var animCatalogAt = 0;         // when animCatalogData came (ms)
var animCatalogTimer = null;
var ANIM_CATALOG_MS = 5 * 60e3;

function animTileOpts() {
  var o = animRadarOpts, t = WidgetAnimRadar.tileSizes(String(o.tileSize), window.devicePixelRatio || 1);
  return {
    size: t.size, grid: t.grid, color: o.color, smooth: o.smooth, snow: o.snow, format: o.format,
    arrows: o.arrows ? (currentTheme() === 'dark' ? 'light' : 'dark') : '', cells: o.cells || '', lightning: o.lightning ? 'bolts' : ''
  };
}

function animOverlayUrl(kind) {
  var o = animTileOpts();
  return function (frame) { return WidgetAnimRadar.tileUrl(API_BASE, frame, kind, o); };
}

/** The satellite's last image stays on until the end of the radar's
    range: it comes about an hour late, and would be gone at now. */
function animSatUntil() {
  var r = animOverlays && animOverlays.radar.range();
  return r ? r.end : null;
}

function animOverlaysStart() {
  if (typeof WidgetAnimRadar === 'undefined') return;
  if (!animOverlays) {
    animOverlays = {
      radar: new WidgetAnimRadar.Overlay(_widgetAdapter, { kind: 'radar', gapMs: WidgetAnimRadar.RADAR_GAP, opacity: 0.8, fadeMs: 400, url: animOverlayUrl('radar'), tileSize: animTileOpts().grid }),
      satellite: new WidgetAnimRadar.Overlay(_widgetAdapter, { kind: 'satellite', gapMs: WidgetAnimRadar.SAT_GAP, until: animSatUntil, opacity: 0.6, fadeMs: 400, url: animOverlayUrl('satellite'), tileSize: animTileOpts().grid })
    };
  }
  if (animCatalogData) animCatalogTake(animCatalogData);
  else animCatalog();
  // Polled only while no socket pushes it (an older server, or a socket down).
  if (!animCatalogTimer) animCatalogTimer = setInterval(function () {
    if (!animPush || !animPush.open()) animCatalog();
  }, ANIM_CATALOG_MS);
}

function animOverlaysStop() {
  if (animCatalogTimer) { clearInterval(animCatalogTimer); animCatalogTimer = null; }
  if (animOverlays) { animOverlays.radar.setOn(false); animOverlays.satellite.setOn(false); }
  _widgetAdapter.setLines('satellite', false);
  _widgetAdapter.setLines('radar', false);
}

/** Read the catalog; resolves to whether it came. */
function animCatalog() {
  return fetch(API_BASE + '/public/weather-maps.json', { cache: 'no-store' }).then(function (r) {
    if (!r.ok) throw new Error('catalog ' + r.status);
    return r.json();
  }).then(function (c) {
    animCatalogTake(c);
    return true;
  }).catch(function (err) {
    console.warn('[anim] radar catalog: ' + err);
    return false;
  });
}

/** Back from a sleep (the widget saw its clock jump): the socket that
    pushed the catalog may be dead without knowing it. It is dropped (the
    viewer opens a new one, the poll covers the meantime) and the catalog
    read now, again every WAKE_RETRY_MS for a minute while it fails: the
    network often comes back a few seconds after the computer. */
var WAKE_TRIES = 12, WAKE_RETRY_MS = 5000;
var animWakeTimer = null;
window.animWake = function () {
  if (animPush) animPush.drop();
  if (animWakeTimer) { clearTimeout(animWakeTimer); animWakeTimer = null; }
  if (!animOverlays) return;
  var tries = 0;
  (function read() {
    animWakeTimer = null;
    animCatalog().then(function (ok) {
      if (!ok && ++tries < WAKE_TRIES) animWakeTimer = setTimeout(read, WAKE_RETRY_MS);
    });
  })();
};

/** The catalog while a socket pushes it, else null: the hidden page reads
    it to follow the radar (shell-maplibre.html), as this module is not global. */
window.animPushedCatalog = function () {
  return animPush && animPush.open() ? animCatalogData : null;
};

/** A catalog, fetched or pushed: the radar's and satellite's images. */
function animCatalogTake(c) {
  animCatalogData = c;
  animCatalogAt = Date.now();
  if (!animOverlays) return;
  animOverlays.radar.setFrames(WidgetAnimRadar.framesOf(c, 'radar'));
  animOverlays.satellite.setFrames(WidgetAnimRadar.framesOf(c, 'satellite'));
  animRadarNow();
  animPrefetchSoon();
}

/** The time of the picture shown: the radar and satellite follow. */
var animOverlayMs = null;
function animOverlayTime(ms) {
  animOverlayMs = ms;
  if (!animOverlays) return;
  animOverlays.satellite.show(ms);
  animOverlays.radar.show(ms);
}

/** Whether the radar and satellite images of time ms are in for the map
    as it is (after a zoom they are not): the play waits for them. */
function animOverlaysLoaded(ms) {
  if (!animOverlays) return true;
  var sat = animOverlays.satellite.loadedAt(ms);
  return animOverlays.radar.loadedAt(ms) && sat;
}

function animOverlaysRaise() {
  if (!animOverlays) return;
  ['satellite', 'radar'].forEach(function (k) { var o = animOverlays[k]; if (o.shown) o._put(o.shown); });
}

/** How many times slower (or faster, under 1) the animation goes at ms:
    the radar's and satellite's images keep one pace, a forecast layer on
    or not (the radar's range while it is on). */
function animSlow(ms) {
  var r = animOverlays && animOverlays.radar;
  return WidgetAnimRadar.slowFactor(ms, r && r.on ? r.range() : null, anim ? anim.stepH : null);
}

function animOverlayState(kind) {
  var o = animOverlays && animOverlays[kind];
  if (!o) return null;
  var r = o.range();
  // Where the radar's nowcast starts: the bar of its range is paler from there.
  var nc = kind === 'radar' && animCatalogData && animCatalogData.radar && animCatalogData.radar.nowcast;
  return {
    on: o.on, start: r ? r.start : null, end: r ? r.end : null, last: o.lastTime(), time: o.shownTime(), opacity: Math.round(o.opacity * 100),
    // The time between two of its images: the time line's handle stops on them.
    gap: o.gapMs,
    forecastFrom: nc && nc.length ? nc[0].time * 1000 : null
  };
}

/** The radar over the animation; the coasts and borders come over it. */
window.animSetRadar = function (on) {
  if (!animOverlays) return;
  animOverlays.radar.setOn(on);
  _widgetAdapter.setLines('radar', !!on);
  alertsApply();
  if (on) animRadarNow();
  animPrefetchSoon();
};
/** The satellite over the animation; the coasts and borders come over it. */
window.animSetSatellite = function (on) {
  if (!animOverlays) return;
  animOverlays.satellite.setOn(on);
  _widgetAdapter.setLines('satellite', !!on);
  animPrefetchSoon();
};

// === RADAR AND SATELLITE TILES READ AHEAD (glue-prefetch.js) ===
// Only the image shown loads on the map. Once it is drawn, the tiles of the
// other images, of a ring around the view and of the levels in and out are
// read into the browser's cache, PREFETCH_PARALLEL at a time; a move stops
// the reading, its end starts it again from the new view.
// The ring and the levels in and out serve moves and zooms only: they are
// read once the user has moved or zoomed the map, not for a map only
// watched (they were 3 to 5 times the tiles the animation needs).
var PREFETCH_PARALLEL = 3;
var PREFETCH_MAX_VIEW = 150;   // tiles in view past which nothing is read ahead (the globe far out)
var animPrefetchQ = null, animPrefetchHooked = false, animPrefetchTimer = null;
var animPrefetchAround = false;
/** The user moved or zoomed the map: read around the view from now on. */
function animPrefetchUserMoved() {
  if (animPrefetchAround) return;
  animPrefetchAround = true;
  console.log('[librewxr] reading ahead: around the view too, the map was moved');
}

function animPrefetchSoon() {
  if (typeof WidgetPrefetch === 'undefined' || !animOverlays || !_widgetAdapter.prefetchView) return;
  if (!animPrefetchQ) {
    animPrefetchQ = new WidgetPrefetch.Queue(function (url, signal) {
      return fetch(url, { signal: signal, priority: 'low' }).then(function (r) {
        if (!r.ok) throw new Error('tile ' + r.status);
        return r.arrayBuffer();
      });
    }, PREFETCH_PARALLEL);
  }
  if (!animPrefetchHooked) {
    animPrefetchHooked = true;
    // The popup opened: read ahead from its view; closed: stop.
    document.addEventListener('visibilitychange', animPrefetchSoon);
    _widgetAdapter.onMoveStart(function (e) {
      // MapLibre's own handlers (drag, wheel, keys, buttons) give the
      // event that started the move; the code's moves (a new place, a
      // resize) give none.
      if (e && e.originalEvent) animPrefetchUserMoved();
      clearTimeout(animPrefetchTimer);
      animPrefetchQ.stop();
    });
    _widgetAdapter.onSettled(animPrefetchSoon);
  }
  // Not behind a closed popup: no one looks, and the map has no size.
  if (document.visibilityState === 'hidden') { clearTimeout(animPrefetchTimer); animPrefetchQ.stop(); return; }
  animPrefetchQ.stop();
  clearTimeout(animPrefetchTimer);
  // The image shown first: the reading waits for the map to be drawn.
  animPrefetchTimer = setTimeout(function () { _widgetAdapter.whenIdle(animPrefetchRun); }, 300);
}

function animPrefetchRun() {
  if (!animOverlays || !animPrefetchQ || document.visibilityState === 'hidden') return;
  var list = [];
  ['radar', 'satellite'].forEach(function (k) {
    var o = animOverlays[k];
    if (!o.on) return;
    var frames = o.prefetchFrames().map(function (f) {
      var i = _widgetAdapter.prefetchInfo(f.handle);
      return i && { urls: i.urls, maxZoom: i.maxZoom, tileSize: i.tileSize, shown: f.shown, shortLived: f.shortLived };
    }).filter(Boolean);
    if (!frames.length) return;
    var view = _widgetAdapter.prefetchView(frames[0].tileSize);
    if (!view || WidgetPrefetch.tilesFor(view.box, Math.min(view.z, frames[0].maxZoom), 0).length > PREFETCH_MAX_VIEW) return;
    list = list.concat(WidgetPrefetch.plan({ box: view.box, z: view.z, frames: frames, around: animPrefetchAround }));
  });
  if (!list.length) return;
  var t0 = Date.now();
  console.log('[librewxr] reading ahead: ' + list.length + ' tiles');
  animPrefetchQ.run(list).then(function () {
    console.log('[librewxr] reading ahead over in ' + Math.round((Date.now() - t0) / 1000) + ' s');
  });
}

/** The color schemes of the radar, [[id, name]], from the catalog. */
window.animRadarSchemes = function () {
  var list = animCatalogData && animCatalogData.radar && animCatalogData.radar.colorSchemes || [];
  return list.map(function (c) { return [c.id, c.name]; });
};

/** A tile option of the radar (color, smooth, snow, lightning, arrows,
    alerts, format, tileSize, cells: the storm cells' theme, 'light',
    'dark' or '' for none), for the animation's images and the viewer's. */
window.animSetRadarOption = function (key, value) {
  if (!(key in animRadarOpts)) return;
  animRadarOpts[key] = value;
  var apply = {
    color: function () { viewer.setColorScheme(value); },
    smooth: function () { viewer.setSmooth(!!value); },
    snow: function () { viewer.setSnow(!!value); },
    lightning: function () { viewer.setLightning(value ? 'bolts' : ''); },
    arrows: function () { window.setArrows(!!value); },
    alerts: alertsApply,
    format: function () { viewer.setFormat(value); },
    tileSize: function () { viewer.setTileSize(String(value)); },
    cells: function () { window.setCells(value || ''); }
  }[key];
  apply();
  if (!animOverlays || key === 'alerts') return;
  var grid = animTileOpts().grid;
  animOverlays.radar.setUrl(animOverlayUrl('radar'), grid);
  if (key === 'format' || key === 'tileSize') animOverlays.satellite.setUrl(animOverlayUrl('satellite'), grid);
  animPrefetchSoon();
  // Lightning moves the radar of the step of now to its last image, or back.
  if (key === 'lightning' && animOverlayMs != null) animOverlayTime(animOverlayMs);
};

window.animRadarOptions = function () { return Object.assign({}, animRadarOpts); };

// The opacity setters of the layers by id, in percent: the page's own,
// and those of the spikes injected after it (looked up when called).
var ANIM_OPACITY = {
  temperature: function (p) { window.setTempOpacity(p); },
  wind: function (p) {
    animWindOpacity = p / 100;
    var t = anim && anim.group.track('wind');
    if (t && t.layer.setOpacity) t.layer.setOpacity(animWindOpacity);
  },
  radar: function (p) { if (animOverlays) animOverlays.radar.setOpacity(p / 100); },
  satellite: function (p) { if (animOverlays) animOverlays.satellite.setOpacity(p / 100); },
  pressure: 'presSetOpacity', isobars: 'isoSetOpacity', airquality: 'aqSetOpacity', precipitation: 'precipSetOpacity',
  clouds: 'cloudSetOpacity', humidity: 'humiditySetOpacity', dewpoint: 'dewpointSetOpacity'
};

/** Layer id's opacity, in percent (0 to 100). */
window.animSetOpacity = function (id, pct) {
  var f = ANIM_OPACITY[id], p = Math.max(0, Math.min(100, Math.round(+pct)));
  if (!f || !isFinite(p)) return;
  if (typeof f === 'string') { if (typeof window[f] === 'function') window[f](p); }
  else f(p);
};

// === READOUT UNDER THE POINTER (Ctrl) ===
// While Ctrl is held, a small box follows the mouse with the wind and the
// temperature drawn there, at the time shown: the animation's layers while
// it runs, else the live ones. Ctrl is read from the mouse events too: in
// the Plasma popup the page does not always get the keys.
var windUnit = WIND_UNIT;
var windUnitLabel = tr('windUnitLabel', { kmh: 'km/h', ms: 'm/s', kn: 'kn', mph: 'mph' }[WIND_UNIT]);
var COMPASS = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'].map(function (d) { return tr('dir' + d, d); });
var readout = { el: null, html: '', over: true, left: false, up: false, w: 0, h: 0, x: 0, y: 0, known: false, shown: false, timer: null, keyDown: false };

/** The wind unit chosen in the widget and its translated label. */
window.setWindUnit = function (u, label) {
  windUnit = u;
  windUnitLabel = label || windUnitLabel;
  if (readout.shown) readoutDraw();
};

function readoutLayers() {
  if (anim) {
    var w = anim.group.track('wind'), t = anim.group.track('temperature');
    return { wind: w && w.layer, temp: t && t.layer };
  }
  return { wind: windLayer, temp: tempLayer };
}

/** A number the local way, with `dec` decimals. */
function localNumber(n, dec) {
  return n.toLocaleString(SYS_LOCALE, { minimumFractionDigits: dec, maximumFractionDigits: dec });
}

// A filled arrow pointing down (south), turned to where the wind goes; it
// takes the color of its span.
var READOUT_ARROW = '<svg viewBox="0 0 16 16" width="20" height="20"><path d="M8 15.5 3.6 9.3H6.9V.5h2.2v8.8h3.3Z" fill="currentColor"/></svg>';

// A thermometer drawn here (a file's image could not take a color), filled
// with the color of its span, a thin outline so dark colors still show.
var READOUT_THERMO = '<svg viewBox="0 0 16 16" width="20" height="20"><path d="M6.2 2.2a1.8 1.8 0 0 1 3.6 0v6.7a3.6 3.6 0 1 1-3.6 0Z" ' +
  'fill="currentColor" stroke="rgba(255,255,255,0.6)" stroke-width="0.8"/></svg>';

/** Where the pointer is on the map ({ lat, lng }), null when it is off the
    map, past the Mercator edge, or off the globe. */
function readoutPoint() {
  var m = _widgetAdapter.getMap();
  if (!m || !readout.known) return null;
  var c = m.getContainer().getBoundingClientRect(), x = readout.x - c.left, y = readout.y - c.top;
  if (x < 0 || y < 0 || x > c.width || y > c.height) return null;
  var ll = m.unproject([x, y]);
  if (!ll || !isFinite(ll.lat) || Math.abs(ll.lat) > 85) return null;
  var back = m.project(ll);
  if (Math.abs(back.x - x) > 1 || Math.abs(back.y - y) > 1) return null;   // off the globe
  return ll;
}
/** One line of the readout: an icon in a color, then its text. */
function readoutRow(icon, color, text) {
  return '<div class="lv-readout-row"><span class="lv-readout-icon" style="color:' + color + '">' + icon + '</span><span>' + text + '</span></div>';
}
/** The lines the other layers add to the readout (addReadout), in turn. */
var readoutLines = [];
/** Adds a line to the readout for layer track() when it shows a picture:
    line(track, latLng) gives its html, '' for none. */
function addReadout(track, line) { readoutLines.push({ track: track, line: line }); }

// --- The radar under the pointer ---
// The radar comes in pictures, not values: the tile under the pointer is
// asked again in LibreWXR's Black and White scheme (color 0), with no
// smoothing so no pixel is a blend. Its gray is the echo itself, dBZ + 32,
// for rain; with snow on, snow takes the upper half, 128 + dBZ + 32 (128
// alone is no echo). The shown tile, most often already in the cache,
// gives the icon its color.
var READOUT_RADAR = '<svg viewBox="0 0 16 16" width="20" height="20"><g fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round">' +
  '<path d="M3.8 12.2a6 6 0 0 1 0-8.4M12.2 3.8a6 6 0 0 1 0 8.4M6 10a2.8 2.8 0 0 1 0-4M10 6a2.8 2.8 0 0 1 0 4"/></g>' +
  '<circle cx="8" cy="8" r="1.4" fill="currentColor"/></svg>';
var radarTiles = { map: new Map(), max: 24 };

/** The pixels of a tile, decoded once: { w, h, data } when loaded, null
    while it loads or when it failed. A new one draws the readout again. */
function radarTilePixels(url) {
  var t = radarTiles.map.get(url);
  if (t) return t.px;
  t = { px: null };
  radarTiles.map.set(url, t);
  if (radarTiles.map.size > radarTiles.max) radarTiles.map.delete(radarTiles.map.keys().next().value);
  var img = new Image();
  img.crossOrigin = 'anonymous';
  img.onload = function () {
    try {
      var c = document.createElement('canvas');
      c.width = img.naturalWidth; c.height = img.naturalHeight;
      var g = c.getContext('2d', { willReadFrequently: true });
      g.drawImage(img, 0, 0);
      t.px = { w: c.width, h: c.height, data: g.getImageData(0, 0, c.width, c.height).data };
      if (readout.shown) readoutDraw();
    } catch (e) { console.warn('[readout] radar tile unreadable: ' + e); }
  };
  img.onerror = function () { console.warn('[readout] radar tile failed: ' + url); };
  img.src = url;
  return null;
}

/** The RGBA at lat/lng in tile template `tpl` at zoom z, null until loaded. */
function radarPixelAt(tpl, z, ll) {
  var n = Math.pow(2, z), s = Math.sin(ll.lat * Math.PI / 180);
  var fx = ((ll.lng + 180) / 360 % 1 + 1) % 1 * n;
  var fy = (0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)) * n;
  var tx = Math.floor(fx), ty = Math.max(0, Math.min(n - 1, Math.floor(fy)));
  var px = radarTilePixels(tpl.replace('{z}', z).replace('{x}', tx).replace('{y}', ty));
  if (!px) return null;
  var x = Math.min(px.w - 1, Math.floor((fx - tx) * px.w)), y = Math.min(px.h - 1, Math.floor((fy - ty) * px.h));
  var i = (y * px.w + x) * 4;
  return [px.data[i], px.data[i + 1], px.data[i + 2], px.data[i + 3]];
}

/** The last radar line and the place it was read at: while the next
    frame's tile loads, the box keeps it rather than dropping the line. */
var radarLast = { at: '', html: '' };

/** The readout's radar line at ll, '' when no radar is shown. */
function radarReadout(ll) {
  var f = _widgetAdapter.shownRadarFrame && _widgetAdapter.shownRadarFrame();
  // Only LibreWXR's tiles are read this way.
  if (!f || !/\/v2\/radar\//.test(f.url)) return '';
  var m = /\/\d+\/\d_(\d)\.(png|webp)(\?.*)?$/.exec(f.url);
  if (!m) return '';
  var snowOn = m[1] === '1', bw = f.url.slice(0, m.index) + '/0/0_' + m[1] + '.png';
  // The level the map itself asks for, so the shown tile is in the cache.
  var z = Math.max(0, Math.min(f.maxZoom || 7, Math.floor(_widgetAdapter.getMap().getZoom() - (f.tileSize === 512 ? 1 : 0))));
  var at = z + '/' + ll.lat.toFixed(4) + '/' + ll.lng.toFixed(4);
  var v = radarPixelAt(bw, z, ll);
  if (!v) return radarLast.at === at ? radarLast.html : '';
  radarLast.at = at;
  radarLast.html = radarLine(f, z, ll, v, snowOn);
  return radarLast.html;
}

/** The radar line for the gray v of the Black and White tile. */
function radarLine(f, z, ll, v, snowOn) {
  var snow = v[0] >= 128, k = snow ? v[0] - 128 : v[0];
  if (!v[3] || !k) return readoutRow(READOUT_RADAR, 'currentColor', tr('precipDry', 'Dry'));
  // Z = 200 R^1.6 for rain (Marshall-Palmer), Z = 2000 R^2 for snow, in
  // water: the same mm/h as the precipitation layer.
  var zz = Math.pow(10, (k - 32) / 10);
  var rate = snow ? Math.sqrt(zz / 2000) : Math.pow(zz / 200, 1 / 1.6);
  var shown = radarPixelAt(f.url, z, ll);
  var color = shown && shown[3] ? 'rgb(' + shown[0] + ',' + shown[1] + ',' + shown[2] + ')' : 'currentColor';
  return readoutRow(READOUT_RADAR, color, radarIntensity(rate, snowOn ? (snow ? 'Snow' : 'Rain') : 'Precip') + ' · ' +
    localNumber(rate, rate < 10 ? 1 : 0) + ' mm/h');
}

/** The rate in words. Rain and unknown kind by the Met Office's bands;
    snow, in water, light under 1 mm/h, heavy from 4. Without the snow
    option the radar does not tell rain from snow: it says precipitation. */
function radarIntensity(rate, kind) {
  if (kind === 'Snow') {
    if (rate < 1) return tr('radarSnowLight', 'Light snow');
    if (rate < 4) return tr('radarSnowModerate', 'Moderate snow');
    return tr('radarSnowHeavy', 'Heavy snow');
  }
  var en = kind === 'Rain' ? 'rain' : 'precipitation';
  if (rate < 2.5) return tr('radar' + kind + 'Light', 'Light ' + en);
  if (rate < 10) return tr('radar' + kind + 'Moderate', 'Moderate ' + en);
  if (rate < 50) return tr('radar' + kind + 'Heavy', 'Heavy ' + en);
  return tr('radar' + kind + 'Violent', 'Violent ' + en);
}

/** The lines of the box at the pointer, '' where nothing is drawn. */
function readoutHtml() {
  var ll = readoutPoint();
  if (!ll) return '';
  var layers = readoutLayers();
  var hasWind = !!(layers.wind && layers.wind.valueAt), hasTemp = !!(layers.temp && layers.temp.valueAt);
  var lines = [];
  var w = hasWind ? layers.wind.valueAt(ll.lat, ll.lng) : null;
  if (w) {
    var s = WidgetWind.WindField.speedText(w.speed, windUnit);
    // The arrow points where the wind goes.
    // The arrow in the color of the particles at that speed.
    var wc = layers.wind.colorOf ? ';color:' + layers.wind.colorOf(w.speed) : '';
    lines.push('<span class="lv-readout-arrow" style="transform:rotate(' + Math.round(w.dir) + 'deg)' + wc + '">' + READOUT_ARROW + '</span>' +
      '<span>' + localNumber(Number(s), s.indexOf('.') >= 0 ? 1 : 0) + ' ' + windUnitLabel + ' ' + COMPASS[WidgetWind.WindField.compassIndex(w.dir)] + '</span>');
  }
  var t = hasTemp ? layers.temp.valueAt(ll.lat, ll.lng) : null;
  if (t !== null && isFinite(t)) {
    // The thermometer in the color of the band on the map.
    var tc = layers.temp.colorOf ? ' style="color:' + layers.temp.colorOf(t) + '"' : '';
    lines.push('<span class="lv-readout-icon"' + tc + '>' + READOUT_THERMO + '</span>' +
      '<span>' + localNumber(tempUnit === 'F' ? t * 9 / 5 + 32 : t, 1) + ' \u00b0' + tempUnit + '</span>');
  }
  var html = lines.map(function (l) { return '<div class="lv-readout-row">' + l + '</div>'; }).join('');
  html += radarReadout(ll);
  readoutLines.forEach(function (r) {
    var t = r.track();
    if (t && t.layer.grid) html += r.line(t, ll) || '';
  });
  return html;
}

function readoutDraw() {
  // Nothing before the pointer has been over the page: its place is unknown.
  var html = readout.known ? readoutHtml() : '', el = readout.el;
  if (!html) { el.style.display = 'none'; return; }
  // Only the text changes: the box stays as it is while the animation plays.
  if (html !== readout.html) { el.innerHTML = html; readout.html = html; }
  var fresh = el.style.display !== 'block';
  el.style.display = 'block';
  // Below right of the pointer, on the other side before the widget's layer
  // column or time bar would cover it. The box sits at the pointer and its
  // side is a transform: it follows the pointer at once and glides when it
  // changes side.
  var css = getComputedStyle(document.documentElement);
  var right = window.innerWidth - (parseFloat(css.getPropertyValue('--aww-inset')) || 0) - 4;
  var bottom = window.innerHeight - (parseFloat(css.getPropertyValue('--aww-bottom')) || 0) - 4;
  // One size while Ctrl is held: the box grows to its widest and tallest
  // text and never shrinks, so on the left or above the pointer its far
  // edge stays put while the animation changes the text.
  if (fresh) {
    readout.left = false; readout.up = false; readout.w = 0; readout.h = 0;
    el.style.minWidth = el.style.minHeight = '';
  }
  readout.w = Math.max(readout.w, el.offsetWidth);
  readout.h = Math.max(readout.h, el.offsetHeight);
  el.style.minWidth = readout.w + 'px';
  el.style.minHeight = readout.h + 'px';
  var w = readout.w, h = readout.h, x = readout.x, y = readout.y;
  // The side is kept: it turns when the box would go under, and comes back
  // only once it fits again with room to spare.
  if (!readout.left && x + 14 + w > right) readout.left = true;
  else if (readout.left && x + 14 + w + 40 <= right) readout.left = false;
  if (!readout.up && y + 14 + h > bottom) readout.up = true;
  else if (readout.up && y + 14 + h + 40 <= bottom) readout.up = false;
  var dx = readout.left ? -14 - w : 14, dy = readout.up ? -14 - h : 14;
  dx = Math.max(4 - x, Math.min(right - w - x, dx));
  dy = Math.max(4 - y, Math.min(bottom - h - y, dy));
  // Shown again: straight to its place, no glide from where it was last.
  if (fresh) el.style.transition = 'none';
  el.style.left = x + 'px';
  el.style.top = y + 'px';
  el.style.transform = 'translate(' + Math.round(dx) + 'px,' + Math.round(dy) + 'px)';
  if (fresh) { void el.offsetWidth; el.style.transition = ''; }
}

/** Ctrl held or not, told to the window through the console: it sets the
    cross at once (Chromium changes its own only at the next mouse move) and
    follows the pointer over the map. The key, not the box: with the pointer
    off the map the box hides, but the window must still see it come back. */
function readoutKey(on) {
  if (readout.keyDown === on) return;
  readout.keyDown = on;
  console.log('[readout] ctrl:' + (on ? 1 : 0));
}

function readoutShow(on) {
  if (on === readout.shown) { if (on) readoutDraw(); return; }
  readout.shown = on;
  document.body.classList.toggle('lv-readout-on', on);   // the pointer becomes a cross
  if (!readout.el) {
    readout.el = document.createElement('div');
    readout.el.id = 'lv-readout';
    document.body.appendChild(readout.el);
  }
  if (on) {
    readoutDraw();
    // The values change while the animation plays or the wind comes in.
    readout.timer = setInterval(readoutDraw, 250);
  } else {
    clearInterval(readout.timer);
    readout.el.style.display = 'none';
  }
}

document.addEventListener('mousemove', function (e) {
  readout.x = e.clientX;
  readout.y = e.clientY;
  readout.known = true;
  // A move without Ctrl only ends it when no key holds it: Qt sends moves
  // of its own, without the modifiers, when the window changes the cursor.
  // Ctrl seen on a move but its press missed (the keyboard elsewhere):
  // held from here, so the widget shows the cross too.
  if (e.ctrlKey) readoutKey(true);
  readoutShow((e.ctrlKey || readout.keyDown) && readout.over);
});
// The animation's keys, told to the widget: once the map has the keyboard
// (clicked, or given it when the popup opens), the widget's own shortcuts
// get no key. Before MapLibre (capture), so the arrows step and do not pan.
var ANIM_LAYER_KEYS = { R: 'radar', S: 'satellite', V: 'wind', T: 'temperature', P: 'precipitation',
  N: 'clouds', B: 'pressure', I: 'isobars', H: 'humidity', D: 'dewpoint', A: 'airquality' };
// Ctrl and + or -, from the widget: the map zooms as with its buttons.
window.animZoom = function (d) {
  var m = _widgetAdapter ? _widgetAdapter.getMap() : null;
  if (!m) return;
  animPrefetchUserMoved();
  if (d > 0) m.zoomIn(); else m.zoomOut();
};
window.animKeyFor = function (e) {
  if (!anim) return null;   // no animation (the Leaflet page): the map keeps its keys
  var t = e.target, tag = t && t.tagName;
  if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || (t && t.isContentEditable)) return null;
  if (e.altKey || e.metaKey) return null;
  if (e.key === 'F11') return 'fullscreen';
  // 0 and + need Shift on some layouts (AZERTY). Ctrl and + or -: zoom.
  if (e.ctrlKey && (e.key === '+' || e.key === '=' || e.key === '-')) return 'zoom:' + (e.key === '-' ? -1 : 1);
  if (!e.ctrlKey && e.key === '0') return 'now';
  if (!e.ctrlKey && (e.key === '+' || e.key === '-')) return 'speed:' + (e.key === '-' ? -1 : 1);
  if (e.shiftKey) return null;
  if (e.key === ' ' && !e.ctrlKey) return e.repeat ? '' : 'play';
  if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') return (e.ctrlKey ? 'file:' : 'step:') + (e.key === 'ArrowLeft' ? -1 : 1);
  if ((e.key === 'PageUp' || e.key === 'PageDown') && !e.ctrlKey) return 'file:' + (e.key === 'PageUp' ? -1 : 1);
  if ((e.key === 'Home' || e.key === 'End') && !e.ctrlKey) return 'end:' + (e.key === 'Home' ? -1 : 1);
  // One letter per layer (the widget's layerKeys), L for the loop.
  if (!e.ctrlKey && e.key.length === 1) {
    var c = e.key.toUpperCase();
    if (c === 'L') return 'loop';
    var id = ANIM_LAYER_KEYS[c];
    if (id) return 'layer:' + id;
  }
  return null;
};
document.addEventListener('keydown', function (e) {
  // Typing in a field of the page (the webcam form): the letters stay there.
  if (e.target && e.target.closest && e.target.closest('input, textarea, [contenteditable]')) return;
  var k = window.animKeyFor(e);
  if (k === null) return;
  e.preventDefault();
  e.stopPropagation();
  if (k) console.log('[keys] ' + k);
}, true);
document.addEventListener('keydown', function (e) {
  // Esc in the page is told to the widget (its help panel): the map takes
  // the keys once clicked.
  if (e.key === 'Escape') console.log('[keys] escape');
  if (e.key !== 'Control' || e.repeat) return;
  readoutKey(true);
  readoutShow(readout.over);
});
// Ctrl seen by QML while the keyboard is on its side (the page then gets no
// key at all): the box shows at once at the last pointer position.
// The pointer as the window sees it (x, y in the page's pixels): while it
// sets the cross, the moves no longer reach the page.
window.readoutAt = function (x, y) {
  readout.x = x;
  readout.y = y;
  readout.known = true;
  if (readout.shown) readoutDraw();
};
// Two facts, each from one place. Whether Ctrl is held: the keyboard only
// (the page's keys, or the widget's when it has them). Whether the pointer
// is over the map the widget leaves uncovered: the widget's hover, told on
// every change, Ctrl or not, so it is right when Ctrl goes down. The box
// shows when both hold; a fact told late cannot show it after Ctrl went up.
window.setReadout = function (on) {
  readoutKey(!!on);
  readoutShow(!!on && readout.over);
};
window.setReadoutOver = function (on) {
  readout.over = !!on;
  readoutShow(readout.keyDown && readout.over);
};
document.addEventListener('keyup', function (e) {
  if (e.key !== 'Control') return;
  readoutKey(false);
  readoutShow(false);
});
// Not while a key holds it: setting the cross, Qt tells the page the pointer
// left, though the moves keep coming.
document.addEventListener('mouseleave', function () { if (!readout.keyDown) readoutShow(false); });
window.addEventListener('blur', function () { readoutKey(false); readoutShow(false); });

// Fade-in fallback when nothing calls fixViewport (the page opened on its own).
setTimeout(function () { document.body.classList.add('lv-ready'); }, 1500);

// === PROJECTION (MapLibre page: flat map or globe) ===
// The globe button sits under the base-map picker and is lit while the globe
// shows. A switch is reported to QML through the title ("proj:"), which keeps
// it in the settings; QML can also set it through window.setProjection().
var projBtn = document.getElementById('lv-proj');
function renderProjBtn() {
  if (projBtn) projBtn.classList.toggle('active', _widgetAdapter.getProjection() === 'globe');
}
window.setProjection = function (p) {
  p = p === 'globe' ? 'globe' : 'flat';
  if (p === _widgetAdapter.getProjection()) return;
  _widgetAdapter.setProjection(p);
  renderProjBtn();
  // The wind layers, the animation's too (and those fading out), build their
  // table again on the first frame of the new projection (reproject); the
  // old one put a flat map's wind in the globe's disc.
  var winds = [windLayer];
  if (anim && anim.group) anim.group.tracks.concat(anim.group.ghosts).forEach(function (t) { winds.push(t.layer); });
  winds.forEach(function (l) {
    if (l && l.reproject) l.reproject();
    else if (l && l.refresh) setTimeout(function () { l.refresh(); }, 300);
  });
  if (tempLayer) setTimeout(function () { if (tempLayer) tempLayer.refresh(); }, 300);
};
if (projBtn) {
  projBtn.title = tr('globe', 'Globe');
  projBtn.addEventListener('click', function () {
    window.setProjection(_widgetAdapter.getProjection() === 'globe' ? 'flat' : 'globe');
    document.title = 'proj:' + _widgetAdapter.getProjection();
  });
  renderProjBtn();
}

// === DAY AND NIGHT (MapLibre page: the night fading in on the map) ===
// Same pattern as the globe button: lit while on, reported to QML through
// the title ("night:1" or "night:0"), set by QML through window.setDayNight().
var nightBtn = document.getElementById('lv-night');
function renderNightBtn() {
  if (nightBtn) nightBtn.classList.toggle('active', _widgetAdapter.getDayNight());
}
window.setDayNight = function (on) {
  _widgetAdapter.setDayNight(!!on);
  renderNightBtn();
};
if (nightBtn) {
  nightBtn.title = tr('dayNight', 'Day and night');
  nightBtn.addEventListener('click', function () {
    window.setDayNight(!_widgetAdapter.getDayNight());
    document.title = 'night:' + (_widgetAdapter.getDayNight() ? '1' : '0');
  });
  renderNightBtn();
}

// Glow of the globe's atmosphere, from the widget's slider (percent).
window.setGlow = function (percent) { _widgetAdapter.setGlow(percent); };
// Darkness of the deep night, from the widget's settings (percent of black).
window.setNightDepth = function (percent) { _widgetAdapter.setNightDepth(percent); };

// === BASE MAP PICKER (in-map, 1.7.2 style) ===
var bgMenu = document.getElementById('bgMenu');
var bgBtn = document.getElementById('bgBtn');
function currentTheme() {
  return document.body.getAttribute('data-theme') === 'light' ? 'light' : 'dark';
}
function renderBgMenu() {
    if (!bgMenu) return;
    bgMenu.innerHTML = '';
    if (!BG_LIST.length) {
        var picker = document.getElementById('bgPicker');
        if (picker) picker.style.display = 'none';
        return;
    }
    for (var i = 0; i < BG_LIST.length; i++) {
        (function (entry) {
            var row = document.createElement('div');
            row.textContent = entry.label;
            if (entry.id === BG_CURRENT) row.className = 'active';
            row.addEventListener('click', function () {
                if (entry.id === BG_CURRENT) { closeBgMenu(); return; }
                BG_CURRENT = entry.id;
                _widgetAdapter.setBasemap(currentTheme());
                // Persist the pick on the QML side via the title channel
                document.title = 'bg:' + entry.id;
                closeBgMenu();
                renderBgMenu();
            });
            bgMenu.appendChild(row);
        })(BG_LIST[i]);
    }
}
function closeBgMenu() {
    if (bgMenu) bgMenu.classList.remove('open');
}
if (bgBtn) {
    bgBtn.addEventListener('click', function (ev) {
        ev.stopPropagation();
        if (bgMenu) {
            var isOpen = bgMenu.classList.contains('open');
            if (isOpen) { closeBgMenu(); }
            else { renderBgMenu(); bgMenu.classList.add('open'); }
        }
    });
}
document.addEventListener('click', function (ev) {
    if (bgMenu && bgMenu.classList.contains('open') && ev.target && !(ev.target.closest && (ev.target.closest('#bgPicker')))) closeBgMenu();
});
renderBgMenu();

// === VIEWPORT FIX WIRING (map lifecycle in the ~380px embedded webview) ===
if (typeof ResizeObserver !== 'undefined') {
  var _roTimer = null;
  new ResizeObserver(function () {
    if (_roTimer) clearTimeout(_roTimer);
    _roTimer = setTimeout(window.fixViewport, 120);
  }).observe(document.getElementById('lv-map'));
}
window.addEventListener('load', function () {
  setTimeout(window.fixViewport, 250);
  setTimeout(window.fixViewport, 1200);
});

// === BUILD PROVENANCE ===
// Assembled by the advanced-weather-widget's scripts/build_librewxr_map.py.
