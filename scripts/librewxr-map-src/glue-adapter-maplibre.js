// ==========================================================================
// Glue script 2: MapLibre adapter (adapted from examples/src/maplibre.html.js).
// Implements the viewer-core.js adapter contract with MapLibre GL JS 6,
// wired to the widget's base-map list, plus what glue-controls.js needs of a
// map whatever its library: resize, repaint nudge, tile state, wind layer.
// ==========================================================================
/** Hue (degrees), saturation and lightness (0..1) of r, g, b (0..255). */
function routeHsl(r, g, b) {
  r /= 255; g /= 255; b /= 255;
  var M = Math.max(r, g, b), m = Math.min(r, g, b), l = (M + m) / 2, d = M - m, h = 0, s = 0;
  if (d > 0) {
    s = l > 0.5 ? d / (2 - M - m) : d / (M + m);
    h = M === r ? (g - b) / d + (g < b ? 6 : 0) : M === g ? (b - r) / d + 2 : (r - g) / d + 4;
    h *= 60;
  }
  return [h, s, l];
}
/**
 * Route tiles recoloured in place (px: RGBA bytes), colour by colour: each
 * pixel near the hue of a `from` colour (30 degrees) takes its `to` colour,
 * paled or darkened as it is from the `from` one (the pale edges of the
 * lines, their antialiasing). Whites, greys, blacks (the text of the route
 * labels) and far colours stay. pairs: [[from '#RRGGBB', to, minZoom], ...],
 * a network hidden under its minZoom (opts.zoom).
 * look (optional): the routes' opacity (0..1) and their white edges' (halo).
 * opts (optional): zoom; width of the tile and shields, 'fill' to paint
 * the route labels as the map's own (a box of the network's colour, its
 * text in opts.shieldText, opaque), 'drop' to take them out.
 */
function recolorRoutes(px, pairs, look, opts) {
  var op = look && look.opacity !== undefined ? look.opacity : 1;
  var halo = look && look.halo !== undefined ? look.halo : 1;
  var zoom = opts && typeof opts.zoom === 'number' ? opts.zoom : Infinity;
  var hex = function (c) { return [parseInt(c.substr(1, 2), 16), parseInt(c.substr(3, 2), 16), parseInt(c.substr(5, 2), 16)]; };
  var src = pairs.map(function (p) { var f = hex(p[0]); return { hsl: routeHsl(f[0], f[1], f[2]), to: hex(p[1]), min: typeof p[2] === 'number' ? p[2] : -Infinity }; });
  function match(c) {
    var best = null, dist = 31;
    for (var k = 0; k < src.length; k++) {
      var d = Math.abs(c[0] - src[k].hsl[0]);
      if (d > 180) d = 360 - d;
      if (d < dist) { dist = d; best = src[k]; }
    }
    return best;
  }
  var mask = opts && opts.width && opts.shields ? routeShields(px, opts.width, match, opts.shields, zoom, opts.shieldText ? hex(opts.shieldText) : [255, 255, 255]) : null;
  for (var i = 0; i < px.length; i += 4) {
    if (!px[i + 3] || (mask && mask[i / 4])) continue;
    var c = routeHsl(px[i], px[i + 1], px[i + 2]);
    if (c[1] < 0.25) {
      if (c[2] > 0.8 && halo !== 1) px[i + 3] = Math.round(px[i + 3] * halo);
      continue;
    }
    var best = match(c);
    if (!best) continue;
    if (zoom < best.min) { px[i + 3] = 0; continue; }
    var ls = best.hsl[2], t;
    for (var j = 0; j < 3; j++) {
      var to = best.to[j];
      if (c[2] >= ls) { t = ls < 1 ? (c[2] - ls) / (1 - ls) : 0; px[i + j] = Math.round(to + (255 - to) * t); }
      else { t = ls > 0 ? c[2] / ls : 1; px[i + j] = Math.round(to * t); }
    }
    if (op !== 1) px[i + 3] = Math.round(px[i + 3] * op);
  }
  return px;
}
/**
 * The route line a dropped label stood on, joined again across it: the
 * line pixels touching the label's border on its two farthest sides,
 * linked by a straight line as thick as they are, in their colour (the
 * colours then recolour it with the rest).
 */
function bridgeRoute(px, w, h, border, inBorder, kind, match, mask) {
  var ends = [], seen = {};
  border.forEach(function (q) {
    var qx = q % w, qy = (q - qx) / w;
    for (var ey = -1; ey <= 1; ey++) for (var ex = -1; ex <= 1; ex++) {
      var rx = qx + ex, ry = qy + ey, r = ry * w + rx;
      if (rx < 0 || ry < 0 || rx >= w || ry >= h || kind[r] !== 1 || inBorder[r] || seen[r]) continue;
      seen[r] = true;
      if (match(routeHsl(px[r * 4], px[r * 4 + 1], px[r * 4 + 2]))) ends.push(r);
    }
  });
  if (ends.length < 2) return;
  var xy = function (q) { var x = q % w; return [x, (q - x) / w]; };
  var a = null, b = null, far = -1;
  ends.forEach(function (p) { ends.forEach(function (q) {
    var P = xy(p), Q = xy(q), d = (P[0] - Q[0]) * (P[0] - Q[0]) + (P[1] - Q[1]) * (P[1] - Q[1]);
    if (d > far) { far = d; a = p; b = q; }
  }); });
  if (far < 4) return;
  var A = xy(a), B = xy(b), ca = [0, 0, 0], cb = [0, 0, 0];
  ends.forEach(function (q) {
    var Q = xy(q), da = (Q[0] - A[0]) * (Q[0] - A[0]) + (Q[1] - A[1]) * (Q[1] - A[1]), db = (Q[0] - B[0]) * (Q[0] - B[0]) + (Q[1] - B[1]) * (Q[1] - B[1]);
    var c = da <= db ? ca : cb;
    c[0] += Q[0]; c[1] += Q[1]; c[2]++;
  });
  var r = Math.max(0.5, Math.min(2, Math.min(ca[2], cb[2]) / 2));
  var x0 = ca[0] / ca[2], y0 = ca[1] / ca[2], x1 = cb[0] / cb[2], y1 = cb[1] / cb[2];
  var dx = x1 - x0, dy = y1 - y0, len2 = dx * dx + dy * dy || 1;
  var rgb = [px[a * 4], px[a * 4 + 1], px[a * 4 + 2]];
  for (var y = Math.floor(Math.min(y0, y1) - r); y <= Math.ceil(Math.max(y0, y1) + r); y++) {
    for (var x = Math.floor(Math.min(x0, x1) - r); x <= Math.ceil(Math.max(x0, x1) + r); x++) {
      if (x < 0 || y < 0 || x >= w || y >= h) continue;
      var t = Math.max(0, Math.min(1, ((x - x0) * dx + (y - y0) * dy) / len2));
      var ex2 = x - (x0 + t * dx), ey2 = y - (y0 + t * dy);
      if (ex2 * ex2 + ey2 * ey2 > r * r + 1e-9) continue;
      var q = y * w + x;
      if (!mask[q]) continue;
      mask[q] = 0;
      px[q * 4] = rgb[0]; px[q * 4 + 1] = rgb[1]; px[q * 4 + 2] = rgb[2]; px[q * 4 + 3] = 255;
    }
  }
}
/**
 * The route labels of a tile (px, width w): white boxes with dark text,
 * closed by a border of a network's colour (match), nothing see-through
 * inside. Painted the network's colour with the text in `text`, opaque
 * ('fill'), or taken out ('drop', or a network hidden at this zoom).
 * Returns the mask of their pixels, which the colours then leave alone.
 */
function routeShields(px, w, match, mode, zoom, text) {
  var n = px.length / 4, h = n / w, kind = new Uint8Array(n), mask = new Uint8Array(n), seen = new Uint8Array(n);
  for (var i = 0; i < n; i++) {
    if (px[i * 4 + 3] < 40) continue;
    kind[i] = routeHsl(px[i * 4], px[i * 4 + 1], px[i * 4 + 2])[1] < 0.25 ? 2 : 1;
  }
  for (var s = 0; s < n; s++) {
    if (kind[s] !== 2 || seen[s]) continue;
    var stack = [s], comp = [], border = [], open = false, white = false;
    var x0 = w, x1 = 0, y0 = h, y1 = 0;
    seen[s] = 1;
    while (stack.length) {
      var p = stack.pop(), px0 = p % w, py0 = (p - px0) / w;
      comp.push(p);
      if (px[p * 4] > 204 && px[p * 4 + 1] > 204 && px[p * 4 + 2] > 204) white = true;
      if (px0 < x0) x0 = px0; if (px0 > x1) x1 = px0; if (py0 < y0) y0 = py0; if (py0 > y1) y1 = py0;
      for (var dy = -1; dy <= 1; dy++) for (var dx = -1; dx <= 1; dx++) {
        if (!dx && !dy) continue;
        var nx = px0 + dx, ny = py0 + dy;
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        var q = ny * w + nx;
        if (kind[q] === 1) { border.push(q); continue; }
        if (dx && dy) continue;
        if (kind[q] === 0) open = true;
        else if (!seen[q]) { seen[q] = 1; stack.push(q); }
      }
    }
    if (open || !white || !border.length || x1 - x0 > 200 || y1 - y0 > 40) continue;
    // The border is two rings deep (a pale one inside a dark one).
    var inBorder = {}, ring = border;
    border = [];
    for (var pass = 0; pass < 2 && ring.length; pass++) {
      var next = [];
      ring.forEach(function (q) {
        if (inBorder[q]) return;
        inBorder[q] = true;
        border.push(q);
        if (pass === 1) return;
        var qx = q % w, qy = (q - qx) / w;
        for (var ey = -1; ey <= 1; ey++) for (var ex = -1; ex <= 1; ex++) {
          var rx = qx + ex, ry = qy + ey, r2 = ry * w + rx;
          if (rx >= 0 && ry >= 0 && rx < w && ry < h && kind[r2] === 1 && !inBorder[r2]) next.push(r2);
        }
      });
      ring = next;
    }
    var votes = new Map(), net = null, most = 0;
    border.forEach(function (q) {
      var b = match(routeHsl(px[q * 4], px[q * 4 + 1], px[q * 4 + 2]));
      if (!b) return;
      var v = (votes.get(b) || 0) + 1;
      votes.set(b, v);
      if (v > most) { most = v; net = b; }
    });
    if (!net) continue;
    // Cut by the tile edge: dropped here, as in the tile beside.
    var edge = x0 === 0 || y0 === 0 || x1 === w - 1 || y1 === h - 1 || border.some(function (q) {
      var bx = q % w, by = (q - bx) / w;
      return bx === 0 || by === 0 || bx === w - 1 || by === h - 1;
    });
    var drop = mode === 'drop' || edge || zoom < net.min;
    border.forEach(function (q) {
      mask[q] = 1;
      if (drop) { px[q * 4 + 3] = 0; return; }
      px[q * 4] = net.to[0]; px[q * 4 + 1] = net.to[1]; px[q * 4 + 2] = net.to[2]; px[q * 4 + 3] = 255;
    });
    if (drop) {
      comp.forEach(function (q) { mask[q] = 1; px[q * 4 + 3] = 0; });
      bridgeRoute(px, w, h, border, inBorder, kind, match, mask);
      continue;
    }
    // The waymark the server draws under the text (a bar, black or in the
    // trail's colours): rows of the box with one unbroken run, coloured or
    // near black, over half its width or more, where the letters leave
    // gaps; the grey row along it with them. The map's own labels have
    // none: the whole box is painted, its colours and its waymark in the
    // box colour, the rest as text.
    var lum = function (b) { return routeHsl(px[b * 4], px[b * 4 + 1], px[b * 4 + 2])[2]; };
    var longest = function (by, dark) {
      var run = 0, best = 0;
      for (var bx = x0; bx <= x1; bx++) { run = dark(by * w + bx) ? run + 1 : 0; if (run > best) best = run; }
      return best;
    };
    var half = Math.max(4, 0.5 * (x1 - x0 + 1)), bar = {};
    for (var by = y0; by <= y1; by++) {
      if (longest(by, function (b) { return kind[b] === 1 || lum(b) < 0.35; }) >= half) bar[by] = true;
    }
    for (by = y0; by <= y1; by++) {
      if (bar[by] || !(bar[by - 1] || bar[by + 1])) continue;
      if (longest(by, function (b) { return kind[b] === 1 || lum(b) < 0.9; }) < half) continue;
      if (longest(by, function (b) { return kind[b] === 2 && lum(b) < 0.35; }) === 0) bar[by] = 'edge';
    }
    // On a row beside the waymark that also holds the letters' feet, its
    // soft edge: runs of three or more of one same grey.
    var edgePx = {};
    for (by = y0; by <= y1; by++) {
      if (bar[by] || !(bar[by - 1] || bar[by + 1])) continue;
      var start = x0;
      for (var ex = x0; ex <= x1 + 1; ex++) {
        var e = by * w + ex, l0 = ex <= x1 && kind[e] === 2 ? lum(e) : -1;
        var same = l0 >= 0.35 && l0 < 0.95 && ex > start && Math.abs(l0 - lum(by * w + ex - 1)) <= 0.04;
        if (!same) {
          if (ex - start >= 3) for (var sx = start; sx < ex; sx++) edgePx[by * w + sx] = true;
          start = ex;
        }
      }
    }
    // The whole box: its border's extent, the rows under a waymark too.
    var bx0 = x0, bx1 = x1, by0 = y0, by1 = y1;
    border.forEach(function (q) {
      var qx = q % w, qy = (q - qx) / w;
      if (qx < bx0) bx0 = qx; if (qx > bx1) bx1 = qx; if (qy < by0) by0 = qy; if (qy > by1) by1 = qy;
    });
    for (by = by0; by <= by1; by++) for (var bx = bx0; bx <= bx1; bx++) {
      var q = by * w + bx;
      if (!kind[q]) continue;
      mask[q] = 1;
      var d = bar[by] || edgePx[q] || kind[q] === 1 || by < y0 || by > y1 || bx < x0 || bx > x1 ? 0 : 1 - lum(q);
      for (var j = 0; j < 3; j++) px[q * 4 + j] = Math.round(net.to[j] + (text[j] - net.to[j]) * d);
      px[q * 4 + 3] = 255;
    }
  }
  return mask;
}

var WidgetMapLibreAdapter = function (maplibregl) {
  var map = null;
  var styleReady = false;      // set at the first 'load', stays set
  var maxZoom = 13;
  var frameSeq = 0;
  var frameRegistry = [];      // runtime frame entries, creation order
  var frameById = new Map();   // their layer id -> entry
  var framesHidden = false;    // the radar and satellite frames off (the animations)
  var pendingReady = {};       // source id -> finishers of onLayerReady still waiting
  var pendingCheck = {};       // source id -> checks of onLayerReady (finish if loaded now)
  var alertsEntry = null;      // { geojson } while the alerts overlay is on
  var tempEntry = null;        // { provider, version, opacity } while the temperature shows
  var restyleCbs = [];         // the page's own layers to put back after a new style (onRestyle)
  var attribution = null;      // the attribution control, remade when its lines change
  var dataAttribution = false; // Open-Meteo credited (wind or temperature on)
  var popupHandler = null;
  var alertClickCb = null;
  var appliedKey = null;       // base map now drawn
  var desired = null;          // { key, style } wanted
  var swapInProgress = false;
  var projection = PROJECTION_INIT;   // 'flat' | 'globe'
  var skyTheme = PARAMS.get('theme') === 'light' ? 'light' : 'dark';

  // The widget counts zoom levels on 256 px tiles, as Leaflet does; MapLibre
  // counts them on 512 px tiles, one level lower for the same scale.
  function toGl(z) { return z - 1; }
  function fromGl(z) { return z + 1; }

  // A browser opens at most 6 connections to a host over HTTP/1.1, as a
  // local server is: the frames' tiles go to it under other names too, all
  // on the same machine (the browser sends any *.localhost there).
  var LOOPBACK = /^(https?:\/\/)(localhost|127\.0\.0\.1|[a-z0-9-]+\.localhost)(:\d+)?(\/.*)$/i;
  function frameTiles(url) {
    var m = LOOPBACK.exec(url);
    if (!m) return [url];
    return [url].concat(['a', 'b', 'c'].map(function (s) { return m[1] + s + '.localhost' + (m[3] || '') + m[4]; }));
  }

  // MapLibre has no {s} subdomain placeholder: list the hosts instead.
  function tileUrls(url) {
    if (url.indexOf('{s}') < 0) return [url];
    return ['a', 'b', 'c'].map(function (s) { return url.replace('{s}', s); });
  }

  // A base-map entry of the widget's list as a MapLibre style: vector
  // entries by their style URL, raster ones as a one-layer style. Inverted
  // entries get the look of the Leaflet page's CSS filter (invert, hue
  // turned back, a little darker and duller). The swapped brightness bounds
  // invert each channel, which turns parks purple and roads blue: the hue
  // rotation brings them back to green and orange.
  // A VersaTiles base map (`versatiles` in the widget's list: the builder,
  // `osm` or `satellite`, and its options) made in the page by their style
  // builder (vendor/versatiles-style.js), its labels in the widget's language
  // ('local', each place's own name, for Chinese). Without the builder, the
  // entry's ready-made style.json.
  var VERSATILES_BASE = 'https://tiles.versatiles.org';
  // Streets and roads `k` times their width in the style (`roadWidth` of
  // the entry), their casings with them: a number, or the outputs of a zoom
  // curve.
  var ROAD_LAYER = /^(tunnel-|bridge-)?street-/;
  function scaleWidth(v, k) {
    if (typeof v === 'number') return Math.round(v * k * 1000) / 1000;
    if (!Array.isArray(v)) return v;
    var o = v.slice();
    if (/^interpolate/.test(v[0])) for (var i = 4; i < o.length; i += 2) o[i] = scaleWidth(o[i], k);
    else if (v[0] === 'step') { o[2] = scaleWidth(o[2], k); for (var j = 4; j < o.length; j += 2) o[j] = scaleWidth(o[j], k); }
    return o;
  }
  // The halos of the names (`labelHalo` of the entry): `width` times as
  // wide, `blur` as their blur. Names without a halo keep none.
  function tuneLabelHalos(style, halo) {
    (style.layers || []).forEach(function (l) {
      if (l.type !== 'symbol' || !l.paint || l.paint['text-halo-width'] === undefined) return;
      if (typeof halo.width === 'number') l.paint['text-halo-width'] = scaleWidth(l.paint['text-halo-width'], halo.width);
      if (typeof halo.blur === 'number') l.paint['text-halo-blur'] = halo.blur;
    });
  }
  // The town, region and country names as the map wants them, over the
  // weather or not (`labels` of the entry): their ink, halo, weight and size.
  function styleMapNames(style, n) {
    (style.layers || []).forEach(function (l) {
      if (l.type !== 'symbol' || !BASE_LABEL_SOURCES[l['source-layer']]) return;
      var p = l.paint = l.paint || {}, lay = l.layout = l.layout || {};
      var region = /state|province|region/i.test(l.id);
      if (n.color) p['text-color'] = n.color;
      if (n.halo) p['text-halo-color'] = n.halo;
      if (typeof n.haloWidth === 'number') p['text-halo-width'] = region && typeof n.regionHaloWidth === 'number' ? n.regionHaloWidth : n.haloWidth;
      if (typeof n.haloBlur === 'number') p['text-halo-blur'] = n.haloBlur;
      if (Array.isArray(lay['text-font'])) {
        lay['text-font'] = lay['text-font'].map(function (f) {
          return n.bold ? String(f).replace(/regular/i, 'bold') : n.bold === false ? String(f).replace(/bold/i, 'regular') : f;
        });
      }
      if (typeof n.size === 'number' && lay['text-size'] !== undefined) lay['text-size'] = scaleWidth(lay['text-size'], n.size);
    });
  }
  function scaleRoadWidths(style, k) {
    (style.layers || []).forEach(function (l) {
      if (l.type === 'line' && ROAD_LAYER.test(l.id) && l.paint && l.paint['line-width'] !== undefined) {
        l.paint['line-width'] = scaleWidth(l.paint['line-width'], k);
      }
    });
  }
  // The entry's own retouches of the built style (`overrides`: [{ layers:
  // a regular expression on the layer ids, minzoom, paint: {...}, layout:
  // {...} }]),
  // the roads and paths of a map matched to the raster it stands for.
  function overrideLayers(style, overrides) {
    overrides.forEach(function (o) {
      var re = new RegExp(o.layers);
      style.layers.forEach(function (l) {
        if (!re.test(l.id)) return;
        if (o.minzoom !== undefined) l.minzoom = o.minzoom;
        if (o.paint) l.paint = Object.assign({}, l.paint, o.paint);
        if (o.layout) l.layout = Object.assign({}, l.layout, o.layout);
      });
    });
  }
  // Layers of the entry's own added to the built style (`addLayers`): the
  // route numbers of a map, say. Each goes under the place names, on the
  // source of the layers of its source layer, in the font of the style's
  // street names when it names none.
  function addEntryLayers(style, extra) {
    var places = /^(place|place_labels|boundary_labels)$/;
    var at = style.layers.findIndex(function (l) { return places.test(l['source-layer']); });
    extra.forEach(function (x) {
      var l = JSON.parse(JSON.stringify(x));
      var kin = style.layers.find(function (o) { return o['source-layer'] === l['source-layer'] && o.source; });
      if (!l.source && kin) l.source = kin.source;
      if (!l.source) return;
      if (l.type === 'symbol') {
        l.layout = l.layout || {};
        var font = style.layers.find(function (o) { return /^label-street-/.test(o.id) && o.layout && o.layout['text-font']; });
        if (!l.layout['text-font'] && font) l.layout['text-font'] = font.layout['text-font'];
      }
      if (at < 0) style.layers.push(l); else style.layers.splice(at++, 0, l);
    });
  }
  // Land cover under the map at the levels the OSM tiles carry none
  // (`lowLand` of the entry: kinds and their colours, their opacity, up
  // to maxzoom; the entry's attribution credits it):
  // VersaTiles' world cover (ESA WorldCover with OSM's land use, levels 0
  // to 10, Shortbread's kinds), right over the background.
  function addLowLand(style, low, base) {
    style.sources['lv-lowland'] = { type: 'vector', tiles: [(low.url || base + '/tiles/landcover-vector/{z}/{x}/{y}')], maxzoom: 10 };
    // Over the first background: VersaTiles' "slots" are empty backgrounds too.
    var at = 0;
    while (at < style.layers.length && style.layers[at].type !== 'background') at++;
    at = Math.min(at + 1, style.layers.length);
    var add = Object.keys(low.kinds).map(function (kind) {
      return { id: 'lowland-' + kind, type: 'fill', source: 'lv-lowland', 'source-layer': 'landcover', maxzoom: low.maxzoom || 7,
               filter: ['==', ['get', 'kind'], kind], paint: { 'fill-color': low.kinds[kind], 'fill-opacity': low.opacity === undefined ? 1 : low.opacity } };
    });
    style.layers.splice.apply(style.layers, [at, 0].concat(add));
  }
  function buildVersaTiles(entry) {
    var vt = entry && entry.versatiles;
    if (!vt || typeof VersaTilesStyle === 'undefined' || typeof VersaTilesStyle[vt.builder] !== 'function') return null;
    var opts = JSON.parse(JSON.stringify(vt.options || {}));
    // Their own server unless the entry names another (`urls.base`). The
    // builder's URLs are relative to the page (a file:// one in the widget),
    // and their TileJSON lists relative tiles MapLibre cannot resolve: the
    // tiles are given whole, with the levels the server has.
    var base = (opts.urls && opts.urls.base) || VERSATILES_BASE;
    var tiles = function (name, max) { return { tilejson: '3.0.0', tiles: [base + '/tiles/' + name + '/{z}/{x}/{y}'], minzoom: 0, maxzoom: max }; };
    var urls = { base: base, osm: tiles('osm-vector', 14) };
    if (vt.builder === 'satellite') urls.satellite = tiles('satellite-raster', 12);
    opts.urls = Object.assign(urls, opts.urls);
    var text = { language: labelLanguage() || 'local' };
    if (vt.builder === 'satellite') {
      if (opts.osmOverlay !== false) opts.osmOverlay = Object.assign({}, opts.osmOverlay, { text: Object.assign({}, opts.osmOverlay && opts.osmOverlay.text, text) });
    } else {
      opts.text = Object.assign({}, opts.text, text);
    }
    try {
      var style = VersaTilesStyle[vt.builder](opts);
      if (vt.roadWidth && vt.roadWidth !== 1) scaleRoadWidths(style, vt.roadWidth);
      if (vt.labelHalo) tuneLabelHalos(style, vt.labelHalo);
      if (vt.labels) styleMapNames(style, vt.labels);
      if (vt.overrides) overrideLayers(style, vt.overrides);
      if (vt.addLayers) addEntryLayers(style, vt.addLayers);
      if (vt.lowLand) addLowLand(style, vt.lowLand, base);
      return { key: 'versatiles:' + vt.builder + ':' + JSON.stringify(vt.lowLand || null) + ':' + (vt.roadWidth || 1) + ':' + JSON.stringify(vt.labelHalo || null) + ':' + JSON.stringify(vt.labels || null) + ':' + JSON.stringify(vt.overrides || null) + ':' + JSON.stringify(vt.addLayers || null) + ':' + JSON.stringify(opts), style: style };
    } catch (e) {
      console.warn('versatiles style: ' + e);
      return null;
    }
  }
  function baseFor(theme) {
    var entry = resolveBg(BG_CURRENT, theme);
    var extras = (entry.relief ? '#relief' : '') + (entry.cycle ? '#cycle' : '') + (entry.namesFrom ? '#names' : '');
    var built = buildVersaTiles(entry);
    if (built) return { key: built.key + extras, style: built.style };
    if (entry.vector && entry.styleUrl) return { key: entry.styleUrl + extras, style: entry.styleUrl };
    var url = entry.url || FALLBACK_BG[theme].url;
    var paint = entry.invert ? {
      'raster-hue-rotate': 180,
      'raster-brightness-min': 0.9, 'raster-brightness-max': 0,
      'raster-contrast': -0.1, 'raster-saturation': -0.2
    } : {};
    return {
      key: url + (entry.invert ? '#inverted' : ''),
      style: {
        version: 8,
        sources: { 'lv-base': { type: 'raster', tiles: tileUrls(url), tileSize: 256, maxzoom: entry.maxZoom || 19, attribution: entry.attribution || '' } },
        layers: [{ id: 'lv-base', type: 'raster', source: 'lv-base', paint: paint }]
      }
    };
  }

  // A percentage from the widget, held within 0..100; null if unreadable.
  function percent(v) {
    var n = parseFloat(v);
    return isNaN(n) ? null : Math.max(0, Math.min(100, n));
  }

  // Day and night (glue-earth.js): raster tiles the page draws itself, from
  // the Sun and the setting, through a tile protocol of its own. Black over
  // the night, fading in over the 18 degrees of twilight down to the
  // widget's darkness (percent of black, 40 by default); on a dark map, a
  // light veil over the day, fading in the same way. One layer for the GPU
  // where nested areas made the night side 19 translucent layers deep (38
  // with the day), and tiles, which the globe extends to the poles as it
  // does the base map's: an image source stops at 85 degrees there. At most
  // 16 tiles of 128 px (zoom 2, smooth enough for a fade over 18 degrees),
  // drawn again once a minute. Right over the base map, under the
  // satellite, the alerts and the radar. The map's light stands at the Sun,
  // so the atmosphere glows over the day side; with day and night off it
  // comes from the viewer and the globe glows evenly.
  var SHADE_TILE = 128, SHADE_MAXZOOM = 2, DAY_VEIL = 0.07;
  var EVEN_LIGHT = { anchor: 'viewport', position: [1, 0, 0] };
  // The light goes to its new place at once. MapLibre would take 300 ms
  // over it, drawing the whole map at every frame of the screen meanwhile:
  // with the Sun moved at each picture of the animation, it never stopped.
  var AT_ONCE = { duration: 0, delay: 0 };
  function lightAt(light) {
    return { anchor: light.anchor, position: light.position, 'position-transition': AT_ONCE, 'color-transition': AT_ONCE, 'intensity-transition': AT_ONCE };
  }
  var nightDepth = percent(NIGHTDEPTH_INIT);
  if (nightDepth === null) nightDepth = 40;
  var dayNight = DAYNIGHT_INIT;
  var sunTimer = null;
  var shade = { sun: WidgetEarth.subsolarPoint(new Date()), version: 0 };
  // 16 by default: the animation preloads a few hundred tiles at once,
  // and a server over HTTP/2 takes more in parallel.
  if (maplibregl.setMaxParallelImageRequests) maplibregl.setMaxParallelImageRequests(32);
  // MapLibre lays the vector tiles out in a single worker outside Safari.
  // Two bring the base map up about a fifth sooner (1.8 s to 1.45 s, warm
  // cache); more gain nothing and cost some 350 MB each. Set before the
  // map is made: the workers start with the first one.
  if (maplibregl.setWorkerCount) maplibregl.setWorkerCount(2);
  maplibregl.addProtocol('lvshade', function (params) {
    var m = /^lvshade:\/\/\d+\/(\d+)\/(\d+)\/(\d+)/.exec(params.url);
    var img = WidgetEarth.shadeTile(shade.sun, { z: +m[1], x: +m[2], y: +m[3] }, SHADE_TILE,
      shadeDepth(), dayVeil());
    return createImageBitmap(new ImageData(img, SHADE_TILE, SHADE_TILE)).then(function (bitmap) {
      return { data: bitmap };
    });
  });
  // Route tiles of another server recoloured to the map's own colours
  // (recolorRoutes): `cycleRoutesColors`, `mtbRoutesColors` in the entry.
  var recolorSrc = [], recolorKeys = {};
  // A tile can be made of the tiles of the level below at half size, or
  // of two levels below at a quarter (`look.detail`, [[zoom, levels]...]):
  // their lines thinner, the networks the server draws only from there.
  // `look.composeFrom`, the level where the server starts drawing the
  // local routes, makes the level above of it. Each part is recoloured
  // whole first, its route labels taken out when drawn smaller
  // (`look.shields`), painted as the map's own otherwise.
  maplibregl.addProtocol('lvrecolor', function (params, abort) {
    var m = /^lvrecolor:\/\/(\d+)\/(\d+)\/(\d+)\/(\d+)/.exec(params.url);
    var r = m && recolorSrc[+m[1]];
    if (!r) return Promise.reject(new Error('lvrecolor: ' + params.url));
    var z = +m[2], x = +m[3], y = +m[4], signal = abort && abort.signal;
    function load(tz, tx, ty, need) {
      var url = r.url.replace('{z}', tz).replace('{x}', tx).replace('{y}', ty);
      return fetch(url, { signal: signal }).then(function (res) {
        if (!res.ok) throw new Error('HTTP ' + res.status + ' ' + url);
        return res.blob();
      }).then(function (blob) { return createImageBitmap(blob); })
        .catch(function (e) { if (need) throw e; return null; });
    }
    var lv = routeLevels(r.look, z), k = 1 << lv, parts = [];
    for (var dy = 0; dy < k; dy++) for (var dx = 0; dx < k; dx++) parts.push(load(z + lv, k * x + dx, k * y + dy, !lv));
    var look = routeLook(r.look, z);
    // The server puts a label on every tile a route crosses: only one tile
    // in `shieldEvery` keeps its own (diagonal bands), the map's spacing.
    var every = r.look && r.look.shieldEvery > 1 ? r.look.shieldEvery : 1;
    var opts = { zoom: z, shields: r.look && r.look.shields ? (lv || (x + y) % every ? 'drop' : 'fill') : null, shieldText: r.look && r.look.shieldText };
    function recolored(b) {
      var cv = new OffscreenCanvas(b.width, b.height), g = cv.getContext('2d');
      g.drawImage(b, 0, 0);
      var img = g.getImageData(0, 0, cv.width, cv.height);
      recolorRoutes(img.data, r.colors, look, Object.assign({ width: cv.width }, opts));
      g.putImageData(img, 0, 0);
      return cv;
    }
    return Promise.all(parts).then(function (bmps) {
      if (!lv) return createImageBitmap(recolored(bmps[0]));
      var size = 256, part = size / k, cv = new OffscreenCanvas(size, size), g = cv.getContext('2d');
      bmps.forEach(function (b, i) { if (b) g.drawImage(recolored(b), (i % k) * part, Math.floor(i / k) * part, part, part); });
      return createImageBitmap(cv);
    }).then(function (out) { return { data: out }; });
  });
  /** How many levels below a route tile at zoom z is made of (0..2). */
  function routeLevels(look, z) {
    if (!look) return 0;
    if (look.detail) {
      var lv = 0;
      look.detail.forEach(function (st) { if (z >= st[0]) lv = st[1]; });
      return Math.max(0, Math.min(2, lv | 0));
    }
    return look.composeFrom === z + 1 ? 1 : 0;
  }
  /** The opacity and halo of a route tile at zoom z: look.opacity is
      [[zoom, value]...], the last step at or under z counts. */
  function routeLook(look, z) {
    if (!look) return null;
    var op = 1;
    (look.opacity || []).forEach(function (st) { if (z >= st[0]) op = st[1]; });
    return { opacity: op, halo: look.halo === undefined ? 1 : look.halo };
  }
  /** The tiles of a route overlay, through lvrecolor when it has colours. */
  function routeTiles(url, colors, look) {
    if (!colors || !colors.length) return url;
    var key = url + ' ' + JSON.stringify(colors) + ' ' + JSON.stringify(look || null);
    if (!(key in recolorKeys)) { recolorKeys[key] = recolorSrc.length; recolorSrc.push({ url: url, colors: colors, look: look }); }
    return 'lvrecolor://' + recolorKeys[key] + '/{z}/{x}/{y}';
  }
  function shadeTiles() { return ['lvshade://' + shade.version + '/{z}/{x}/{y}']; }
  // The darkness of the night, 0..1: the widget's setting, times the
  // map's own nightScale (the satellite's imagery, bright at night, wants
  // more), never past 95 % so the land still shows.
  function shadeDepth() {
    var entry = currentBgEntry(), k = entry && entry.nightScale > 0 ? entry.nightScale : 1;
    return Math.min(0.95, nightDepth / 100 * k);
  }
  function dayVeil() { return skyTheme === 'dark' ? DAY_VEIL : 0; }
  // Where the chip's layers are in the page (glue-temp-gl.js), the night
  // is one of them: the Sun, the darkness and the veil go to its shader
  // (WidgetEarth.NIGHT_FS) and moving the Sun costs one drawing of the map.
  // The tiles took the page's time at each picture of the animation (16
  // tiles worked out, sent to the chip, the map drawn twice). They stay for
  // a page without those layers, or a chip that does not build the shader.
  var night = { layer: null, failed: false };
  function nightClass() {
    return !night.failed && typeof WidgetTemp !== 'undefined' && WidgetTemp.TempLayerGL && WidgetTemp.TempLayerGL.GLLayer || null;
  }
  function nightLayer(GLLayer) {
    if (night.layer) return night.layer;
    night.layer = new GLLayer('lv-night', WidgetEarth.NIGHT_FS, function (gl, u) {
      var v = WidgetEarth.shadeUniforms(shade.sun, shadeDepth(), dayVeil());
      gl.uniform3f(u.u_sun, v.sun[0], v.sun[1], v.sun[2]);
      gl.uniform2f(u.u_ln, v.ln[0], v.ln[1]);
      return true;
    });
    // Called while the map draws: the tiles take over right after.
    night.layer.onFail = function () {
      night.failed = true;
      night.layer = null;
      setTimeout(function () {
        if (!map || !styleReady || swapInProgress) return;
        if (map.getLayer('lv-night')) map.removeLayer('lv-night');
        addSunLayers();
      }, 0);
    };
    return night.layer;
  }
  // The night for the Sun now, the darkness and the theme: drawn again by
  // the chip, or new tiles, the shown ones staying until they arrive.
  function drawShade(sun) {
    shade.sun = sun;
    shade.version++;
    var src = map.getSource('lv-night');
    if (src) src.setTiles(shadeTiles());
    else if (map.getLayer('lv-night') && map.triggerRepaint) map.triggerRepaint();
  }
  // The globe's polar caps kept clear of the raster layers (MapLibre
  // stretches the row of pixels at 85 degrees of each up to the pole: rain
  // on it came out as a wedge pointing at the pole). A layer of the chip
  // right over the base map writes the nearest depth there; the rasters
  // over it fail their depth test in the caps (WidgetTemp.TempLayerGL.CAPS_FS).
  var caps = { layer: null, failed: false };
  function addCapsLayer() {
    if (caps.failed || map.getLayer('lv-caps')) return;
    var GLLayer = nightClass();
    if (!GLLayer) return;
    if (!caps.layer) {
      caps.layer = new GLLayer('lv-caps', WidgetTemp.TempLayerGL.CAPS_FS, function () { return true; });
      caps.layer.depthOnly = true;
      // Called while the map draws: the caps go back to MapLibre's way.
      caps.layer.onFail = function () {
        caps.failed = true;
        caps.layer = null;
        setTimeout(function () {
          if (map && map.getLayer('lv-caps')) map.removeLayer('lv-caps');
        }, 0);
      };
    }
    addLayer(caps.layer);
  }
  // The shade the setting asks for; after a style swap too.
  function addSunLayers() {
    addCapsLayer();
    if (!dayNight) {
      if (map.getLayer('lv-night')) map.removeLayer('lv-night');
      if (map.getSource('lv-night')) map.removeSource('lv-night');
      applyLights();
      return;
    }
    var GLLayer = nightClass();
    if (GLLayer) {
      if (!map.getLayer('lv-night')) addLayer(nightLayer(GLLayer));
      applyLights();
      return;
    }
    if (!map.getSource('lv-night')) {
      map.addSource('lv-night', { type: 'raster', tiles: shadeTiles(), tileSize: 256, maxzoom: SHADE_MAXZOOM });
    }
    if (!map.getLayer('lv-night')) addLayer({ id: 'lv-night', type: 'raster', source: 'lv-night', paint: { 'raster-fade-duration': 0 } });
    applyLights();
  }

  // The lights of the towns on the night side: points drawn from the lit
  // cells of NASA's Black Marble (vendor/night-lights.bin.gz, WidgetEarth),
  // some 240 000 for each step of the widget's density, each lit by the
  // chip as the Sun goes down where it stands, sharp at every zoom.
  // A layer of MapLibre's own (type custom) right over the night, for the
  // day and night only, as bright as the widget's slider says (percent, 0
  // for none).
  var LIGHTS_URL = 'vendor/night-lights.bin.gz';
  var nightLights = percent(typeof LIGHTS_INIT === 'undefined' ? null : LIGHTS_INIT);
  if (nightLights === null) nightLights = 70;
  var lightsDensity = lightsDensityOf(typeof LIGHTS_DENSITY_INIT === 'undefined' ? null : LIGHTS_DENSITY_INIT);
  if (lightsDensity === null) lightsDensity = WidgetEarth.NIGHT_LIGHTS.density[2];
  var lights = { layer: null, cells: null, vertices: null, loading: false, rebuild: 0, sun: [0, 0, 1] };
  // The points a cell of full light gets, within the bounds, or null.
  function lightsDensityOf(value) {
    var d = parseFloat(value), b = WidgetEarth.NIGHT_LIGHTS.density;
    return isFinite(d) ? Math.max(b[0], Math.min(b[1], d)) : null;
  }
  // The points again for the density, once a frame at most while the
  // slider moves.
  function rebuildLights() {
    if (!lights.cells || lights.rebuild) return;
    lights.rebuild = requestAnimationFrame(function () {
      lights.rebuild = 0;
      lights.vertices = WidgetEarth.nightLightsVertices(lights.cells, lightsDensity);
      if (map && map.triggerRepaint) map.triggerRepaint();
    });
  }
  function applyLights() {
    if (!dayNight || !(nightLights > 0)) {
      if (map.getLayer('lv-lights')) map.removeLayer('lv-lights');
      return;
    }
    if (!lights.layer) lights.layer = makeLightsLayer();
    if (!map.getLayer('lv-lights')) addLayer(lights.layer);
    loadLights();
    if (map.triggerRepaint) map.triggerRepaint();
  }
  function makeLightsLayer() {
    return {
      id: 'lv-lights',
      type: 'custom',
      renderingMode: '2d',
      programs: {},
      vbo: null,
      uploaded: null,
      count: 0,
      failed: false,
      onAdd: function () {},
      onRemove: function (m, gl) {
        var self = this;
        Object.keys(this.programs).forEach(function (k) {
          var pr = self.programs[k];
          if (pr) { gl.deleteProgram(pr.p); gl.deleteVertexArray(pr.vao); }
        });
        this.programs = {};
        if (this.vbo) gl.deleteBuffer(this.vbo);
        this.vbo = null;
        this.uploaded = null;
      },
      // The program for MapLibre's projection variant (flat or globe), made once.
      program: function (gl, sd) {
        if (sd.variantName in this.programs) return this.programs[sd.variantName];
        var ok = true;
        function sh(type, src) {
          var x = gl.createShader(type);
          gl.shaderSource(x, src);
          gl.compileShader(x);
          if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) { ok = false; console.warn('[gl] lv-lights shader: ' + gl.getShaderInfoLog(x)); }
          return x;
        }
        var pr = gl.createProgram();
        var v = sh(gl.VERTEX_SHADER, '#version 300 es\n' + sd.vertexShaderPrelude + '\n' + sd.define + '\n' + WidgetEarth.NIGHT_LIGHTS_VS);
        var f = sh(gl.FRAGMENT_SHADER, WidgetEarth.NIGHT_LIGHTS_FS);
        gl.attachShader(pr, v);
        gl.attachShader(pr, f);
        gl.linkProgram(pr);
        gl.deleteShader(v);
        gl.deleteShader(f);
        if (!ok || !gl.getProgramParameter(pr, gl.LINK_STATUS)) {
          console.warn('[gl] lv-lights link: ' + gl.getProgramInfoLog(pr));
          gl.deleteProgram(pr);
          return (this.programs[sd.variantName] = null);
        }
        var loc = {}, n = gl.getProgramParameter(pr, gl.ACTIVE_UNIFORMS);
        for (var i = 0; i < n; i++) {
          var name = gl.getActiveUniform(pr, i).name.replace(/\[0\]$/, '');
          loc[name] = gl.getUniformLocation(pr, name);
        }
        var vao = gl.createVertexArray();
        gl.bindVertexArray(vao);
        gl.bindBuffer(gl.ARRAY_BUFFER, this.vbo);
        var ap = gl.getAttribLocation(pr, 'a_pos');
        gl.enableVertexAttribArray(ap);
        gl.vertexAttribPointer(ap, 3, gl.FLOAT, false, 0, 0);
        gl.bindVertexArray(null);
        return (this.programs[sd.variantName] = { p: pr, loc: loc, vao: vao });
      },
      render: function (gl, args) {
        var fade = lightsFade();
        if (this.failed || !lights.vertices || !(nightLights > 0) || !(fade > 0)) return;
        if (!this.vbo) this.vbo = gl.createBuffer();
        // New points (first time, or a new density): to the chip again.
        if (this.uploaded !== lights.vertices) {
          gl.bindBuffer(gl.ARRAY_BUFFER, this.vbo);
          gl.bufferData(gl.ARRAY_BUFFER, lights.vertices, gl.STATIC_DRAW);
          this.uploaded = lights.vertices;
          this.count = lights.vertices.length / 3;
        }
        var sd = args.shaderData, d = args.defaultProjectionData, pr = this.program(gl, sd);
        if (!pr) { this.failed = true; return; }
        var u = pr.loc, look = WidgetEarth.nightLightsLook(map.getZoom(), lightsDensity, sd.variantName === 'globe' ? map.getCenter().lat : null), dpr = window.devicePixelRatio || 1;
        gl.useProgram(pr.p);
        gl.uniformMatrix4fv(u.u_projection_matrix, false, d.mainMatrix);
        if (u.u_projection_fallback_matrix) gl.uniformMatrix4fv(u.u_projection_fallback_matrix, false, d.fallbackMatrix);
        if (u.u_projection_tile_mercator_coords) gl.uniform4fv(u.u_projection_tile_mercator_coords, d.tileMercatorCoords);
        if (u.u_projection_clipping_plane) gl.uniform4fv(u.u_projection_clipping_plane, d.clippingPlane);
        if (u.u_projection_transition) gl.uniform1f(u.u_projection_transition, d.projectionTransition);
        gl.uniform3fv(u.u_sun, lights.sun);
        gl.uniform1f(u.u_opacity, nightLights / 100);
        gl.uniform1f(u.u_size, look.size * dpr);
        gl.uniform1f(u.u_gain, look.gain * fade);
        gl.uniform1f(u.u_keep, look.keep);
        // Added to what is under them: lights glow, and many in one place glow more.
        gl.enable(gl.BLEND);
        gl.blendFuncSeparate(gl.ONE, gl.ONE, gl.ZERO, gl.ONE);
        gl.disable(gl.DEPTH_TEST);
        gl.disable(gl.STENCIL_TEST);
        gl.disable(gl.CULL_FACE);
        gl.bindVertexArray(pr.vao);
        // Flat, the copies of the world on either side; on the globe one is all.
        var shifts = sd.variantName === 'globe' ? [0] : [-1, 0, 1];
        for (var k = 0; k < shifts.length; k++) {
          gl.uniform1f(u.u_shift, shifts[k]);
          gl.drawArrays(gl.POINTS, 0, this.count);
        }
        gl.bindVertexArray(null);
      }
    };
  }
  // How much of the lights shows: all of them over a country, fading out
  // as the map closes in on half of France (WidgetEarth.nightLightsFade).
  function lightsFade() {
    return WidgetEarth.nightLightsFade(WidgetEarth.viewWidthKm(map.getContainer().clientWidth, map.getZoom(), map.getCenter().lat));
  }
  // Read once, the first time the lights are on; the file is gzipped.
  function loadLights() {
    if (lights.cells || lights.loading || typeof fetch !== 'function') return;
    lights.loading = true;
    fetch(LIGHTS_URL).then(function (r) { return r.arrayBuffer(); }).then(gunzip).then(function (buf) {
      lights.cells = WidgetEarth.decodeNightLights(buf);
      lights.vertices = WidgetEarth.nightLightsVertices(lights.cells, lightsDensity);
      if (map && map.triggerRepaint) map.triggerRepaint();
    }).catch(function (e) { lights.loading = false; console.warn('night lights: ' + e); });
  }
  // The bytes of a gzip file, undone (left as they are if not gzipped).
  function gunzip(buf) {
    var b = new Uint8Array(buf, 0, 2);
    if (b[0] !== 0x1f || b[1] !== 0x8b) return buf;
    return new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
  }

  // The temperature (glue-temp-layer.js): raster tiles the layer draws,
  // through a tile protocol of its own as the night, right over the base
  // map and its night, under every frame and overlay. Each new set of tiles
  // (new data, new colors) has its own address; the shown ones stay until
  // the new ones arrive. A tile of 256 px is shown on 512, as a vector
  // map's: the data are coarse, and the elevation keeps 2 screen px; a
  // quarter of the tiles to draw and of the elevation tiles to fetch. Past
  // zoom 12 the map stretches the tiles.
  var TEMP_LAYER = 'lv-temp', TEMP_SOURCE = 'lv-temp-src', TEMP_TILE = 256, TEMP_MAXZOOM = 12;
  maplibregl.addProtocol('lvtemp', function (params, abortController) {
    var m = /^lvtemp:\/\/\d+\/(\d+)\/(\d+)\/(\d+)/.exec(params.url);
    var signal = abortController && abortController.signal;
    var drawn = tempEntry ? tempEntry.provider(+m[1], +m[2], +m[3], signal)
      : Promise.resolve(new Uint8ClampedArray(TEMP_TILE * TEMP_TILE * 4));
    return drawn.then(function (px) {
      // 256 px, or fewer while the animation plays (the map stretches them).
      var size = Math.round(Math.sqrt(px.length / 4));
      return createImageBitmap(new ImageData(px, size, size));
    }).then(function (bitmap) {
      return { data: bitmap };
    });
  });
  function tempTiles() { return ['lvtemp://' + tempEntry.version + '/{z}/{x}/{y}']; }
  function addTempLayer() {
    if (!tempEntry) return;
    if (!map.getSource(TEMP_SOURCE)) {
      map.addSource(TEMP_SOURCE, { type: 'raster', tiles: tempTiles(), tileSize: 2 * TEMP_TILE, maxzoom: TEMP_MAXZOOM });
    }
    if (!map.getLayer(TEMP_LAYER)) {
      addLayer({
        id: TEMP_LAYER, type: 'raster', source: TEMP_SOURCE,
        paint: { 'raster-opacity': tempEntry.opacity, 'raster-fade-duration': 0, 'raster-resampling': 'linear' }
      });
    }
    setLines('temperature', true);
  }

  // The color layers hide the base map: the coasts and land borders drawn
  // again over them, from the widget's own file (vendor/coast-borders.bin,
  // Natural Earth, about 500 m), the same on every base map and offline.
  // On top of the weather layers (see the stack below). Shown while a layer
  // wants them (setLines) and the widget's setting lets them
  // (setLinesShown), the file read once. Hidden, never removed: from one
  // color layer to another they stay as they are, tiles and all.
  var homeMarker = null;      // the widget's place
  var pinMarker = null;       // the place the search found
  var LINES_LAYER = 'lv-lines', LINES_SOURCE = 'lv-lines-src', LINES_URL = 'vendor/coast-borders.bin';
  // Under the lines, a thin halo of the other tone: they still show where
  // the map is of the same tone as they are, the night side above all. Its
  // margin, 0.5 px each side, stays the same when the user widens the lines.
  var LINES_HALO = 'lv-lines-halo';
  var LINES_WIDTH = [0, 1.7, 2, 1.3, 4, 1.0, 6, 1.2, 10, 1.8];
  var LINES_HALO_MARGIN = 1;
  /** The user's factor on the whole width curve, 0.5 to 3 (1 as drawn). */
  function linesScaleOf(v) {
    var f = parseFloat(v);
    return isFinite(f) && f > 0 ? Math.max(0.5, Math.min(3, f)) : 1;
  }
  var linesScale = linesScaleOf(typeof LINES_WIDTH_INIT === 'undefined' ? null : LINES_WIDTH_INIT);
  /** The width curve of the line, plus margin px (0 for the line itself). */
  function linesWidth(margin) {
    var e = ['interpolate', ['linear'], ['zoom']];
    for (var i = 0; i < LINES_WIDTH.length; i += 2) e.push(LINES_WIDTH[i], LINES_WIDTH[i + 1] * linesScale + margin);
    return e;
  }
  var linesOwners = {}, linesData = null, linesLoading = false;
  var linesShown = typeof LINES_INIT === 'undefined' || LINES_INIT !== false;
  function linesWanted() {
    if (!linesShown) return false;
    for (var k in linesOwners) return true;
    return false;
  }
  /** Whether the base map is a dark one: the entry of the list says so
      (`dark`); failing that, by its name, and "auto" follows the theme. */
  function baseIsDark() {
    var id = typeof BG_CURRENT === 'undefined' ? 'auto' : BG_CURRENT;
    var entry = typeof resolveBg === 'function' ? resolveBg(id, skyTheme) : null;
    if (entry && typeof entry.dark === 'boolean') return entry.dark;
    if (id === 'auto') return skyTheme === 'dark';
    return /dark|fiord/i.test(String(id));
  }
  /** Whether what the page draws over the weather layers (the lines, the
      names) is light: on a dark base map, unless its entry asks for dark
      ink there all the same (`darkInk`). */
  function inkIsLight() {
    var id = typeof BG_CURRENT === 'undefined' ? 'auto' : BG_CURRENT;
    var entry = typeof resolveBg === 'function' ? resolveBg(id, skyTheme) : null;
    return !(entry && entry.darkInk) && baseIsDark();
  }
  /** The colors of the lines and of their halo over a base map: dark lines
      in a light halo on a light map, the reverse on a dark one, where dark
      lines are lost. */
  function linesColors(dark) {
    return dark ? { line: 'rgba(245, 245, 245, 0.75)', halo: 'rgba(0, 0, 0, 0.5)' }
                : { line: 'rgba(20, 20, 20, 0.6)', halo: 'rgba(235, 235, 235, 0.3)' };
  }
  /** The lines already drawn take the colors of the base map now chosen. */
  function restyleLines() {
    var col = linesColors(inkIsLight());
    if (map.getLayer(LINES_HALO)) map.setPaintProperty(LINES_HALO, 'line-color', col.halo);
    if (map.getLayer(LINES_LAYER)) map.setPaintProperty(LINES_LAYER, 'line-color', col.line);
  }
  // Called by restoreRuntimeStyle() while the swap ends, so not held by it.
  function applyLines() {
    if (!styleReady) return;
    if (!linesWanted()) {
      [LINES_HALO, LINES_LAYER].forEach(function (id) {
        if (map.getLayer(id)) map.setLayoutProperty(id, 'visibility', 'none');
      });
      return;
    }
    if (!linesData) {
      if (linesLoading || typeof fetch !== 'function') return;
      linesLoading = true;
      fetch(LINES_URL).then(function (r) { return r.arrayBuffer(); }).then(function (buf) {
        linesData = WidgetEarth.decodeLines(buf);
        if (!swapInProgress) applyLines();
      }).catch(function (e) {
        linesLoading = false;
        console.warn('coast and border lines: ' + e);
      });
      return;
    }
    if (!map.getSource(LINES_SOURCE)) map.addSource(LINES_SOURCE, { type: 'geojson', data: linesData });
    if (!map.getLayer(LINES_HALO)) {
      addLayer({
        id: LINES_HALO, type: 'line', source: LINES_SOURCE,
        layout: { 'line-join': 'round', visibility: 'visible' },
        paint: { 'line-color': linesColors(inkIsLight()).halo, 'line-width': linesWidth(LINES_HALO_MARGIN), 'line-blur': 1 }
      });
    } else map.setLayoutProperty(LINES_HALO, 'visibility', 'visible');
    if (map.getLayer(LINES_LAYER)) {
      map.setLayoutProperty(LINES_LAYER, 'visibility', 'visible');
      return;
    }
    addLayer({
      id: LINES_LAYER, type: 'line', source: LINES_SOURCE,
      layout: { 'line-join': 'round', visibility: 'visible' },
      paint: {
        'line-color': linesColors(inkIsLight()).line,
        // Thicker far out: on the whole globe (zoom ~1) a hairline is lost
        // in the colors. Thinnest around zoom 4, then wider again close in.
        'line-width': linesWidth(0)
      }
    });
  }
  function setLines(owner, on) {
    if (on) linesOwners[owner] = true; else delete linesOwners[owner];
    if (!swapInProgress) { applyLines(); applyBaseLabels(); }
    drawCitiesSoon();
  }

  // The names of places of a vector base map (its symbol layers of the
  // "place" source layer, OpenMapTiles' schema), lifted over the weather
  // layers: restack() puts them on top of the stack. While a color layer is
  // on, they take a strong ink and a halo of the other tone, those of the
  // base map's own being drawn for the bare map (grey on the dark one).
  // Raster base maps have their names in the picture, under the colors: the
  // page's own names (below) stand in for them there.
  var baseLabels = null, baseLabelsKey = null;   // id -> its paint and layout as the style had them; null before a style
  // The town, region and country names: `place` in the OpenMapTiles schema
  // (OpenFreeMap), `place_labels` and `boundary_labels` in Shortbread (OSM,
  // VersaTiles).
  var BASE_LABEL_SOURCES = { place: true, place_labels: true, boundary_labels: true };
  function collectBaseLabels() {
    // Collected again on the same style (names added from another one): the
    // layers already known keep their own opacity and filter, not the fade
    // set on them since.
    var prev = baseLabels && baseLabelsKey === appliedKey ? baseLabels : {};
    baseLabels = {};
    baseLabelsKey = appliedKey;
    var style = map.getStyle(), layers = (style && style.layers) || [];
    var lang = labelLanguage();
    // The map's own size for its names (`nameSize` of the entry), the ones
    // of the styles fetched whole too, against the standard OSM map's.
    var entry = currentBgEntry(), k = entry && entry.nameSize > 0 ? entry.nameSize : 1;
    layers.forEach(function (l) {
      if (l.type !== 'symbol' || !BASE_LABEL_SOURCES[l['source-layer']] || String(l.id).indexOf('lv-') === 0) return;
      var p = l.paint || {}, lay = l.layout || {};
      // The size as the style had it: the layer's own is already scaled
      // when the names are collected again.
      var base = prev[l.id] ? prev[l.id].base : lay['text-size'];
      baseLabels[l.id] = { color: p['text-color'], halo: p['text-halo-color'], haloWidth: p['text-halo-width'],
        haloBlur: p['text-halo-blur'] !== undefined ? p['text-halo-blur'] : 0,
        font: lay['text-font'], base: base, k: k, size: base !== undefined && k !== 1 ? scaleWidth(base, k) : base,
        opacity: prev[l.id] ? prev[l.id].opacity : p['text-opacity'], visibility: lay.visibility || 'visible',
        filter: prev[l.id] ? prev[l.id].filter : WidgetEarth.unwrapEdgeFilter(l.filter),
        // The regions (Grand Est, Bavaria...) a step back from the towns.
        region: /state|province|region/i.test(l.id) };
      // In the widget's language where the tiles have it: name:fr, name:bg...
      // in OpenMapTiles, only name_en and name_de in Shortbread.
      if (lang && lay['text-field'] !== undefined) {
        map.setLayoutProperty(l.id, 'text-field', ['coalesce', ['get', 'name:' + lang], ['get', 'name_' + lang], lay['text-field']]);
      }
    });
    // To the very top, in their order: restack() then keeps every weather
    // layer under them, and the base map's other layers (its other names,
    // its icons) under the weather.
    for (var id in baseLabels) map.moveLayer(id);
    nameEdgeKey = null;
    applyNameEdge();
  }
  // The relief of the base maps that ask for it (`relief` in the widget's
  // list): MapLibre shades it from open elevation tiles (AWS Terrain Tiles,
  // Terrarium encoding, the ones the wind reads too), under the water, the
  // roads and the names of the base map, over its land colors.
  var RELIEF_SOURCE = 'base-relief-dem', RELIEF_LAYER = 'base-relief', COLOR_RELIEF_LAYER = 'base-color-relief';
  var RELIEF_TILES = 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png';
  function applyRelief() {
    var id = typeof BG_CURRENT === 'undefined' ? 'auto' : BG_CURRENT;
    var entry = typeof resolveBg === 'function' ? resolveBg(id, skyTheme) : null;
    if (!entry || !entry.relief || map.getLayer(RELIEF_LAYER)) return;
    // The entry may name its own elevation tiles (`reliefTiles`, Terrarium
    // encoding too): Mapterhorn's through VersaTiles for the satellite.
    if (!map.getSource(RELIEF_SOURCE)) {
      map.addSource(RELIEF_SOURCE, { type: 'raster-dem', tiles: [entry.reliefTiles || RELIEF_TILES],
        tileSize: entry.reliefTileSize || 256, encoding: 'terrarium', maxzoom: entry.reliefMaxZoom || 15, attribution: '' });
    }
    // Under the first water, road or name layer of the style. The Shortbread
    // styles (OSM, VersaTiles) draw their ocean before their land fills
    // (`land-...`), which would cover it: over the last of those there.
    var style = map.getStyle(), layers = (style && style.layers) || [], before, i, l, lastLand = -1;
    for (i = 0; i < layers.length; i++) if (/^land-/.test(layers[i].id)) lastLand = i;
    if (lastLand >= 0) {
      before = layers[lastLand + 1] && layers[lastLand + 1].id;
    } else {
      for (i = 0; i < layers.length; i++) {
        l = layers[i];
        if (/^(water|waterway|tunnel|road|highway|bridge)/.test(l.id) || l.type === 'symbol') { before = l.id; break; }
      }
      // An imagery style (the satellite) has none of those: right over its
      // image, never on top of the weather.
      if (before === undefined) {
        var lastRaster = -1;
        for (i = 0; i < layers.length; i++) if (layers[i].type === 'raster' && String(layers[i].id).indexOf('lv-') !== 0) lastRaster = i;
        if (lastRaster >= 0) before = layers[lastRaster + 1] && layers[lastRaster + 1].id;
      }
    }
    // The entry may darken it (`reliefShade`: shadow, highlight, accent),
    // CyclOSM's relief being much stronger than the others'.
    var shade = entry.reliefShade || {};
    // The land tinted by height when zoomed out (`colorRelief`: colors
    // [[metres, colour]...], maxzoom, opacity), OpenTopoMap's look: right
    // over the background (and the land cover of lowLand), under all the
    // rest.
    var cr = entry.colorRelief;
    if (cr && cr.colors && cr.colors.length && !map.getLayer(COLOR_RELIEF_LAYER)) {
      var ramp = ['interpolate', ['linear'], ['elevation']], over;
      cr.colors.forEach(function (st) { ramp.push(st[0], st[1]); });
      // The first background only: VersaTiles' "slots" are empty backgrounds too.
      for (i = 0; i < layers.length && layers[i].type !== 'background'; i++);
      for (i++; i < layers.length && /^lowland-/.test(layers[i].id); i++);
      over = layers[i] && layers[i].id;
      map.addLayer({ id: COLOR_RELIEF_LAYER, type: 'color-relief', source: RELIEF_SOURCE, maxzoom: cr.maxzoom || 24,
        paint: { 'color-relief-color': ramp, 'color-relief-opacity': cr.opacity === undefined ? 1 : cr.opacity } }, over);
    }
    map.addLayer({ id: RELIEF_LAYER, type: 'hillshade', source: RELIEF_SOURCE,
      paint: { 'hillshade-exaggeration': reliefExaggeration(entry), 'hillshade-shadow-color': shade.shadow || 'rgba(60, 50, 40, 0.55)',
        'hillshade-highlight-color': shade.highlight || 'rgba(255, 255, 255, 0.25)', 'hillshade-accent-color': shade.accent || 'rgba(60, 50, 40, 0.3)' } }, before);
  }
  // 0.35 unless the entry gives its own steps by zoom (`reliefExaggeration`,
  // [[zoom, value]...]): the satellite, whose own shadows drown a light
  // relief when zoomed in, gets a stronger one there.
  function reliefExaggeration(entry) {
    var steps = entry && entry.reliefExaggeration;
    if (!steps || !steps.length) return 0.35;
    var e = ['interpolate', ['linear'], ['zoom']];
    steps.forEach(function (st) { e.push(st[0], st[1]); });
    return e;
  }
  function currentBgEntry() {
    var id = typeof BG_CURRENT === 'undefined' ? 'auto' : BG_CURRENT;
    return typeof resolveBg === 'function' ? resolveBg(id, skyTheme) : null;
  }
  /** The id of the first name layer of the style, what the overlays of the
      base map go under. */
  function firstSymbolLayer() {
    var style = map.getStyle(), layers = (style && style.layers) || [];
    for (var i = 0; i < layers.length; i++) if (layers[i].type === 'symbol') return layers[i].id;
    return undefined;
  }
  // The cycling base map (`cycle` in the widget's list): the cycle ways of a
  // Shortbread style (the cycleway kind, and the streets where bicycles are
  // designated) in strong blue (or the entry's `cycleColor`) and wider, and the cycle routes of Waymarked
  // Trails (`cycleRoutes`, transparent raster tiles) over the land, under
  // the names.
  var CYCLE_COLOR = '#1f5fd6';
  var CYCLE_ROUTES_SOURCE = 'base-cycle-routes-src', CYCLE_ROUTES_LAYER = 'base-cycle-routes';
  var MTB_ROUTES_SOURCE = 'base-mtb-routes-src', MTB_ROUTES_LAYER = 'base-mtb-routes';
  function applyCycle() {
    var entry = currentBgEntry();
    if (!entry || !entry.cycle) return;
    var style = map.getStyle(), layers = (style && style.layers) || [];
    layers.forEach(function (l) {
      if (l.type !== 'line' || l.id.indexOf(':') >= 0) return;
      if (!/cycleway$/.test(l.id) && !/-bicycle$/.test(l.id)) return;
      map.setPaintProperty(l.id, 'line-color', entry.cycleColor || CYCLE_COLOR);
      map.setPaintProperty(l.id, 'line-width', ['interpolate', ['linear'], ['zoom'], 8, 1, 12, 2.5, 16, 5]);
    });
    if (entry.cycleRoutes && !map.getLayer(CYCLE_ROUTES_LAYER)) {
      if (!map.getSource(CYCLE_ROUTES_SOURCE)) {
        map.addSource(CYCLE_ROUTES_SOURCE, { type: 'raster', tiles: [routeTiles(entry.cycleRoutes, entry.cycleRoutesColors, entry.cycleRoutesLook)], tileSize: 256, maxzoom: 17, attribution: '' });
      }
      map.addLayer({ id: CYCLE_ROUTES_LAYER, type: 'raster', source: CYCLE_ROUTES_SOURCE,
        paint: { 'raster-opacity': entry.cycleRoutesLook ? 1 : 0.85 } }, firstSymbolLayer());
    }
    // The mountain bike routes (`mtbRoutes`), right under the cycle
    // routes, recoloured like them (`mtbRoutesColors`).
    if (entry.mtbRoutes && !map.getLayer(MTB_ROUTES_LAYER)) {
      if (!map.getSource(MTB_ROUTES_SOURCE)) {
        map.addSource(MTB_ROUTES_SOURCE, { type: 'raster', tiles: [routeTiles(entry.mtbRoutes, entry.mtbRoutesColors, entry.mtbRoutesLook)], tileSize: 256, maxzoom: 17, attribution: '' });
      }
      map.addLayer({ id: MTB_ROUTES_LAYER, type: 'raster', source: MTB_ROUTES_SOURCE,
        paint: { 'raster-opacity': entry.mtbRoutesLook ? 1 : 0.85 } },
        map.getLayer(CYCLE_ROUTES_LAYER) ? CYCLE_ROUTES_LAYER : firstSymbolLayer());
    }
  }
  // A base map with no names of its own (the satellite), `namesFrom` the
  // style whose town, region and country names go over it. They are lifted
  // over the weather like the names of the vector maps.
  var NAMES_PREFIX = 'names-', namesStyles = {};
  function applyNamesFrom() {
    var entry = currentBgEntry();
    if (!entry || !entry.namesFrom) return;
    // Not when the style has town names of its own (the satellite the
    // builder made, with its OSM overlay).
    var own = map.getStyle(), ownLayers = (own && own.layers) || [];
    for (var j = 0; j < ownLayers.length; j++) {
      if (ownLayers[j].type === 'symbol' && BASE_LABEL_SOURCES[ownLayers[j]['source-layer']]) return;
    }
    var url = entry.namesFrom, key = appliedKey;
    var got = namesStyles[url] || (namesStyles[url] = fetch(url).then(function (r) { return r.json(); }));
    got.then(function (names) {
      if (!map || appliedKey !== key || swapInProgress) return;
      var added = false;
      (names.layers || []).forEach(function (l) {
        if (l.type !== 'symbol' || !BASE_LABEL_SOURCES[l['source-layer']]) return;
        var id = NAMES_PREFIX + l.id, src = NAMES_PREFIX + l.source;
        if (map.getLayer(id)) return;
        if (!map.getSource(src)) map.addSource(src, names.sources[l.source]);
        var copy = {};
        for (var k in l) copy[k] = l[k];
        copy.id = id;
        copy.source = src;
        map.addLayer(copy);
        added = true;
      });
      if (!added) return;
      collectBaseLabels();
      applyBaseLabels();
      restack();
    }).catch(function (e) { delete namesStyles[url]; console.warn('base map names: ' + e); });
  }
  // Contour lines of the maps that ask for them (`contours`: color,
  // labelColor, labelHalo, thresholds {zoom: [minor, major]} in metres),
  // worked out in the page by maplibre-contour (vendor/) from the relief's
  // elevation tiles: right over the relief, their heights on the major
  // lines under the names. Nothing without the module.
  var CONTOUR_SOURCE = 'base-contours', CONTOUR_LAYER = 'base-contours', CONTOUR_LABEL = 'base-contours-label';
  var demSources = {};
  function applyContours() {
    var entry = currentBgEntry(), c = entry && entry.contours;
    if (!c || map.getLayer(CONTOUR_LAYER) || typeof mlcontour === 'undefined' || !mlcontour.DemSource) return;
    var url = entry.reliefTiles || RELIEF_TILES;
    var dem = demSources[url];
    if (!dem) {
      dem = demSources[url] = new mlcontour.DemSource({ url: url, encoding: 'terrarium', maxzoom: 13, worker: true, cacheSize: 100, timeoutMs: 10000 });
      dem.setupMaplibre(maplibregl);
    }
    var minzoom = Math.min.apply(null, Object.keys(c.thresholds).map(Number));
    if (!map.getSource(CONTOUR_SOURCE)) {
      map.addSource(CONTOUR_SOURCE, { type: 'vector', maxzoom: 15, attribution: '',
        tiles: [dem.contourProtocolUrl({ thresholds: c.thresholds, contourLayer: 'contours', elevationKey: 'ele', levelKey: 'level', extent: 4096, buffer: 1 })] });
    }
    var style = map.getStyle(), layers = (style && style.layers) || [], i, above, font = null;
    for (i = 0; i < layers.length; i++) if (layers[i].id === RELIEF_LAYER) above = layers[i + 1] && layers[i + 1].id;
    for (i = 0; i < layers.length && !font; i++) {
      var f = layers[i].type === 'symbol' && layers[i].layout && layers[i].layout['text-font'];
      if (Array.isArray(f)) font = f.map(function (x) { return String(x).replace('bold', 'regular'); });
    }
    map.addLayer({ id: CONTOUR_LAYER, type: 'line', source: CONTOUR_SOURCE, 'source-layer': 'contours', minzoom: minzoom,
      layout: { 'line-join': 'round' },
      paint: { 'line-color': c.color, 'line-opacity': 0.8,
        'line-width': ['interpolate', ['linear'], ['zoom'], 11, ['match', ['get', 'level'], 1, 0.4, 0.2], 16, ['match', ['get', 'level'], 1, 1, 0.4]] } }, above);
    map.addLayer({ id: CONTOUR_LABEL, type: 'symbol', source: CONTOUR_SOURCE, 'source-layer': 'contours', minzoom: 14,
      filter: ['>', ['get', 'level'], 0],
      layout: { 'symbol-placement': 'line', 'text-field': ['number-format', ['get', 'ele'], {}],
        'text-font': font || ['noto_sans_regular'], 'text-size': 10, 'text-max-angle': 10, 'symbol-spacing': 300 },
      paint: { 'text-color': c.labelColor || c.color, 'text-halo-color': c.labelHalo || 'rgba(255, 255, 255, 0.6)', 'text-halo-width': 1 } }, firstSymbolLayer());
  }
  /** Everything the page adds to the base map's own style. */
  function applyBaseExtras() {
    applyRelief();
    applyContours();
    applyCycle();
    applyNamesFrom();
  }
  function hasBaseLabels() {
    for (var k in baseLabels) return true;
    return false;
  }
  /** The language of the system locale as OpenMapTiles names it ("fr" for
      "fr-FR"), none for Chinese, whose script the style already handles. */
  function labelLanguage() {
    var l = String(typeof SYS_LOCALE === 'undefined' ? '' : SYS_LOCALE).toLowerCase().split(/[-_]/)[0];
    return /^[a-z]{2,3}$/.test(l) && l !== 'zh' ? l : '';
  }
  function applyBaseLabels() {
    if (!map || !baseLabels) return;
    // A map with names of its own (`labels`) keeps them over the colors,
    // unless it asks for the dark ink there (`darkInk`).
    var entry = typeof resolveBg === 'function' ? resolveBg(typeof BG_CURRENT === 'undefined' ? 'auto' : BG_CURRENT, skyTheme) : null;
    var own = !!(entry && entry.versatiles && entry.versatiles.labels) && !(entry && entry.darkInk);
    var over = colorLayersOn(), strong = over && citiesShown && !own, dark = inkIsLight();
    // Over the colors, bigger, in a soft halo faintly seen: bold dark ink on
    // a light map; plain mid grey, bigger still, on a dark one (bold or
    // white glares there).
    var ink = dark ? '#8f8f8f' : '#141414', halo = dark ? 'rgba(0, 0, 0, 0.3)' : 'rgba(255, 255, 255, 0.3)';
    var grow = dark ? 1.38 : 1.15;
    for (var id in baseLabels) {
      if (!map.getLayer(id)) continue;
      var o = baseLabels[id];
      map.setPaintProperty(id, 'text-color', strong ? ink : o.color);
      map.setPaintProperty(id, 'text-halo-color', strong ? halo : o.halo);
      map.setPaintProperty(id, 'text-halo-width', strong ? (o.region ? 1 : 1.3) : o.haloWidth);
      map.setPaintProperty(id, 'text-halo-blur', strong ? 0.8 : o.haloBlur);
      if (Array.isArray(o.font)) {
        map.setLayoutProperty(id, 'text-font', strong && !dark ? o.font.map(function (f) { return String(f).replace(/regular/i, 'bold'); }) : o.font);
      }
      // Over the colors, the bigger of the map's own size and theirs.
      if (o.size !== undefined) map.setLayoutProperty(id, 'text-size', strong ? scaleWidth(o.base, Math.max(grow, o.k)) : o.size);
      o.shown = strong && o.region ? 0.6 : o.opacity;
      map.setPaintProperty(id, 'text-opacity', WidgetEarth.fadeOpacity(o.shown, nameFade));
      // The city-names switch off: no names over the colors.
      map.setLayoutProperty(id, 'visibility', over && !citiesShown ? 'none' : o.visibility);
    }
  }

  // The boxes of the names the map shows now ({ x0, y0, x1, y1 } px), for
  // the wind to keep off them: it is drawn on its own canvas over the map,
  // names and all. From the symbols MapLibre placed (the hidden ones are
  // not returned), measured here; the names along lines (roads, rivers)
  // are left out.
  var measureCtx = null;
  function labelBoxes() {
    if (!map || !styleReady || typeof map.queryRenderedFeatures !== 'function') return [];
    var style = map.getStyle(), ids = [];
    ((style && style.layers) || []).forEach(function (l) {
      if (l.type === 'symbol' && String(l.id).indexOf('lv-') !== 0 && !(l.layout && l.layout.visibility === 'none')) ids.push(l.id);
    });
    if (!ids.length) return [];
    var feats;
    try { feats = map.queryRenderedFeatures({ layers: ids }); } catch (e) { return []; }
    if (!measureCtx) {
      try { measureCtx = document.createElement('canvas').getContext('2d'); } catch (e) { return []; }
      if (!measureCtx) return [];
    }
    var zoom = map.getZoom(), lang = labelLanguage(), out = [], seen = {};
    var strings = function (a) { return Array.isArray(a) && a.length && a.every(function (x) { return typeof x === 'string'; }); };
    for (var i = 0; i < feats.length; i++) {
      var f = feats[i], g = f.geometry;
      if (!g || g.type !== 'Point') continue;
      var pr = f.properties || {}, lay = (f.layer && f.layer.layout) || {};
      var text = (lang && (pr['name:' + lang] || pr['name_' + lang])) || pr.name || pr.name_en || '';
      if (!text) continue;
      text = String(text);
      if (lay['text-transform'] === 'uppercase') text = text.toUpperCase();
      var p = map.project(g.coordinates), key = Math.round(p.x) + ',' + Math.round(p.y) + ',' + text;
      if (seen[key]) continue;   // the same name from two tiles
      seen[key] = true;
      var size = WidgetEarth.zoomValue(lay['text-size'], zoom, 14);
      measureCtx.font = '600 ' + size + 'px "Noto Sans", sans-serif';
      var tw = measureCtx.measureText(text).width + text.length * WidgetEarth.zoomValue(lay['text-letter-spacing'], zoom, 0) * size;
      var off = lay['text-offset'];
      out.push(WidgetEarth.labelBox({
        size: size,
        anchor: typeof lay['text-anchor'] === 'string' ? lay['text-anchor'] : undefined,
        offset: Array.isArray(off) && typeof off[0] === 'number' && typeof off[1] === 'number' ? off : undefined,
        maxWidth: WidgetEarth.zoomValue(lay['text-max-width'], zoom, 10),
        variable: strings(lay['text-variable-anchor']) ? lay['text-variable-anchor'] : undefined,
        radial: WidgetEarth.zoomValue(lay['text-radial-offset'], zoom, 0)
      }, p.x, p.y, tw));
    }
    return out;
  }

  // The names of the big cities over the color layers, which hide those of
  // the base map: drawn by the page on a canvas over the map, from its own
  // file (vendor/places.json.gz, Natural Earth), so they read the same on
  // every base map (raster ones carry theirs in the picture), light or dark,
  // and offline, in the widget's language where the file has it. A halo of
  // the other tone keeps them readable over clouds and colors. Shown with
  // the color layers, as the lines are, and by the widget's own setting.
  var CITIES_URL = 'vendor/places.json.gz', CITY_MAX = 300;
  var citiesShown = typeof CITIES_INIT === 'undefined' || CITIES_INIT !== false;
  var cityData = null, cityLoading = false, cityFailed = false, cityCanvas = null, cityFrame = 0;
  var cityWidths = {}, cityLast = null;
  function colorLayersOn() {
    for (var k in linesOwners) return true;
    return false;
  }
  // A raster base map has its names in the picture: names drawn over them
  // would read twice. None are added there.
  function citiesWanted() { return false; }
  /** The globe's near side as MapLibre's camera sees it: the unit vector
      of the camera's point (placeVector's frame), the cosine of the angle
      from it where the Earth's edge is (limb), the edge's distance from
      the middle of the globe on screen (px). */
  function nearSide() {
    var c = map.getCenter(), h = map.getContainer().clientHeight;
    var mid = map.project(c), f = WidgetEarth.CAMERA * h, edge = globeEdge(c, mid);
    var earthR = WidgetEarth.earthRadiusPx(edge, f);
    var cam = WidgetEarth.camera(c.lat, c.lng, map.getBearing(), map.getPitch());
    var pos = WidgetEarth.cameraPosition(cam, WidgetEarth.placeVector(c.lat, c.lng), earthR, f);
    var dist = Math.hypot(pos[0], pos[1], pos[2]);
    return { pu: [pos[0] / dist, pos[1] / dist, pos[2] / dist], limb: earthR / dist, edge: edge, mid: mid };
  }

  // The names of the base map on the globe, faded out toward its edge,
  // where they would be crushed against it: whole within NAME_FADE[0] of
  // the globe's radius on screen, gone at NAME_FADE[1] and left out past
  // it (MapLibre's `distance`, in each layer's opacity and filter). Set
  // again while the globe turns, at most every NAME_FADE_MS (each change
  // lays the names' tiles out again in the worker), and when it stops.
  // Only while the edge is on screen; flat, the layers' own.
  var NAME_FADE = [0.55, 0.8], NAME_FADE_MS = 250, nameEdgeKey = null, nameFade = null, nameEdgeTimer = null;
  function applyNameEdge() {
    if (nameEdgeTimer) { clearTimeout(nameEdgeTimer); nameEdgeTimer = null; }
    if (!map || !styleReady || !baseLabels || typeof map.setFilter !== 'function') return;
    var key = 'off', center = null, outer = 0, inner = 0;
    if (projection === 'globe') {
      var ns = nearSide(), box = map.getContainer();
      // The edge on screen: closer to the globe's middle than the farthest corner.
      var far = Math.max(Math.hypot(ns.mid.x, ns.mid.y), Math.hypot(box.clientWidth - ns.mid.x, ns.mid.y),
                         Math.hypot(ns.mid.x, box.clientHeight - ns.mid.y), Math.hypot(box.clientWidth - ns.mid.x, box.clientHeight - ns.mid.y));
      if (ns.edge < far) {
        var ll = WidgetEarth.vectorLatLon(ns.pu);
        center = [Math.round(ll.lon * 100) / 100, Math.round(ll.lat * 100) / 100];
        inner = Math.round(WidgetEarth.nameEdgeRadius(ns.limb, NAME_FADE[0]));
        outer = Math.round(WidgetEarth.nameEdgeRadius(ns.limb, NAME_FADE[1]));
        key = center.join(',') + ',' + Math.round(outer / 1000);
      }
    }
    if (key === nameEdgeKey) return;
    nameEdgeKey = key;
    nameFade = center ? WidgetEarth.edgeFade(center, inner, outer) : null;
    for (var id in baseLabels) {
      if (!map.getLayer(id)) continue;
      var o = baseLabels[id];
      map.setFilter(id, center ? WidgetEarth.edgeFilter(o.filter, center, outer) : (o.filter === undefined ? null : o.filter));
      map.setPaintProperty(id, 'text-opacity', WidgetEarth.fadeOpacity(o.shown !== undefined ? o.shown : o.opacity, nameFade));
    }
  }
  /** While the globe turns: the fade follows, a few times a second. */
  function nameEdgeSoon() {
    if (nameEdgeTimer || projection !== 'globe') return;
    nameEdgeTimer = setTimeout(function () { nameEdgeTimer = null; applyNameEdge(); }, NAME_FADE_MS);
  }

  function drawCitiesSoon() {
    // (No animation frames in the unit tests' stand-in page.)
    if (!map || cityFrame || typeof requestAnimationFrame !== 'function') return;
    cityFrame = requestAnimationFrame(function () { cityFrame = 0; drawCities(); });
  }
  function loadCities() {
    if (cityData || cityLoading || cityFailed || typeof fetch !== 'function') return;
    cityLoading = true;
    fetch(CITIES_URL).then(function (r) { return r.arrayBuffer(); }).then(gunzip).then(function (buf) {
      var d = JSON.parse(new TextDecoder('utf-8').decode(buf));
      var lang = WidgetEarth.cityLanguage(typeof SYS_LOCALE === 'undefined' ? '' : SYS_LOCALE, d.langs);
      cityData = d.c.map(function (c) {
        return { lon: c[0] / 100, lat: c[1] / 100, z: c[2], name: (lang >= 0 && c[4][lang]) || c[3],
          pv: WidgetEarth.placeVector(c[1] / 100, c[0] / 100) };
      });
      cityLoading = false;
      drawCitiesSoon();
    }).catch(function (e) {
      cityLoading = false;
      cityFailed = true;   // not asked again until the setting is switched
      console.warn('city names: ' + e);
    });
  }
  function makeCityCanvas() {
    var cv = document.createElement('canvas');
    cv.id = 'lv-cities';
    cv.style.cssText = 'position:absolute;left:0;top:0;width:100%;height:100%;pointer-events:none;display:none';
    // Right over the map: under the Moon when it passes in front of the
    // globe (lv-space-front), and under the map's buttons.
    var box = map.getContainer(), under = map.getCanvasContainer ? map.getCanvasContainer() : null;
    box.insertBefore(cv, under ? under.nextSibling : null);
    cityCanvas = cv;
  }
  function drawCities() {
    if (!map) return;
    if (!citiesWanted()) {
      if (cityCanvas) cityCanvas.style.display = 'none';
      cityLast = null;
      return;
    }
    if (!cityData) { loadCities(); return; }
    if (!cityCanvas) makeCityCanvas();
    var box = map.getContainer(), w = box.clientWidth, h = box.clientHeight, dpr = window.devicePixelRatio || 1;
    if (!(w > 0 && h > 0)) return;
    if (cityCanvas.width !== Math.round(w * dpr) || cityCanvas.height !== Math.round(h * dpr)) {
      cityCanvas.width = Math.round(w * dpr); cityCanvas.height = Math.round(h * dpr);
    }
    cityCanvas.style.display = '';
    var ctx = cityCanvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    var zoom = map.getZoom(), globe = projection === 'globe', dark = inkIsLight(), c = map.getCenter();
    // On the globe, the places on its near side only: those within the
    // angle from the camera's point where the Earth's edge is, and a little
    // less, where their names would be crushed against it.
    var pu = null, cosMin = -2;
    if (globe) {
      var ns = nearSide();
      pu = ns.pu;
      cosMin = ns.limb + 0.12 * (1 - ns.limb);
    }
    var items = [], i, k, ct;
    for (i = 0; i < cityData.length && items.length < CITY_MAX; i++) {
      ct = cityData[i];
      if (ct.z > zoom) continue;
      if (globe && ct.pv[0] * pu[0] + ct.pv[1] * pu[1] + ct.pv[2] * pu[2] < cosMin) continue;
      // Flat, the world repeats: the copies on screen.
      for (k = globe ? 0 : -1; k <= (globe ? 0 : 1); k++) {
        var p = map.project([ct.lon + 360 * k, ct.lat]);
        if (!(p.x > 4 && p.y > 4 && p.x < w - 4 && p.y < h - 4)) continue;
        items.push({ x: p.x, y: p.y, ct: ct, size: ct.z <= 1 ? 14 : ct.z <= 3 ? 13 : 12,
          fade: Math.max(0.65, Math.min(1, 0.65 + (zoom - ct.z) * 1.5)) });
        if (items.length >= CITY_MAX) break;
      }
    }
    ctx.textBaseline = 'middle';
    ctx.lineJoin = 'round';
    var wide = 0;
    items.forEach(function (it) {
      it.font = '600 ' + it.size + 'px "Noto Sans", "Segoe UI", system-ui, sans-serif';
      var key = it.size + '|' + it.ct.name;
      if (cityWidths[key] === undefined) {
        if (++wide > 2000) cityWidths = {};
        ctx.font = it.font;
        cityWidths[key] = ctx.measureText(it.ct.name).width;
      }
      it.tw = cityWidths[key]; it.th = it.size + 2;
    });
    var ink = dark ? '#f5f5f5' : '#161616', halo = dark ? 'rgba(0,0,0,0.78)' : 'rgba(255,255,255,0.88)';
    var placed = WidgetEarth.layoutLabels(items, w, h, 2);
    placed.forEach(function (pl) {
      var it = items[pl.i];
      ctx.globalAlpha = it.fade;
      ctx.beginPath();
      ctx.arc(it.x, it.y, 2.2, 0, 2 * Math.PI);
      ctx.lineWidth = 3; ctx.strokeStyle = halo; ctx.stroke();
      ctx.fillStyle = ink; ctx.fill();
      ctx.font = it.font;
      ctx.lineWidth = 3.5; ctx.strokeStyle = halo;
      ctx.strokeText(it.ct.name, pl.x, pl.y + it.th / 2);
      ctx.fillStyle = ink;
      ctx.fillText(it.ct.name, pl.x, pl.y + it.th / 2);
    });
    ctx.globalAlpha = 1;
    cityLast = { names: placed.map(function (pl) { return items[pl.i].ct.name; }), dark: dark, candidates: items.length };   // for the test bench
  }

  var OPEN_METEO = 'Weather data: <a href="https://open-meteo.com/">Open-Meteo</a>';
  function makeAttribution() {
    if (attribution) map.removeControl(attribution);
    attribution = new maplibregl.AttributionControl(dataAttribution ? { compact: true, customAttribution: OPEN_METEO } : { compact: true });
    map.addControl(attribution);
    placeScale();
    closeCredits();
    watchCredits(attribution._container);
  }
  // The distance scale, at the bottom right, before the credits' button:
  // MapLibre puts what is added last first in the bottom corners.
  var scaleUnit = typeof SCALE_INIT === 'undefined' ? 'off' : SCALE_INIT, scaleCtl = null;
  function placeScale() {
    if (scaleCtl) map.removeControl(scaleCtl);
    scaleCtl = null;
    if (scaleUnit !== 'metric' && scaleUnit !== 'imperial') return;
    scaleCtl = new maplibregl.ScaleControl({ maxWidth: 110, unit: scaleUnit });
    map.addControl(scaleCtl, 'bottom-right');
  }
  // The credits are an aside: folded at every start (MapLibre opens them
  // until the first move), and whenever the widget is hidden.
  function closeCredits() {
    var el = attribution && attribution._container;
    if (!el) return;
    el.removeAttribute('open');
    el.classList.remove('maplibregl-compact-show');
  }
  if (typeof window !== 'undefined') window.closeCredits = closeCredits;
  // The credits opened or closed (the (i) button, or MapLibre folding them
  // on the first move), and where they stand while open: the widget hides
  // what it draws over them meanwhile, only what they cover.
  // "[credits] 1 left top right bottom" (view pixels) or "[credits] 0".
  var creditsObserver = null, creditsResize = null, creditsSent = null;
  function watchCredits(el) {
    if (creditsObserver) creditsObserver.disconnect();
    if (creditsResize) creditsResize.disconnect();
    creditsObserver = creditsResize = null;
    if (!el || typeof MutationObserver === 'undefined') return;
    var report = function () {
      var open = el.hasAttribute('open') || el.classList.contains('maplibregl-compact-show');
      var msg = '0';
      if (open) {
        var b = el.getBoundingClientRect();
        msg = '1 ' + [b.left, b.top, b.right, b.bottom].map(Math.round).join(' ');
      }
      if (msg === creditsSent) return;
      creditsSent = msg;
      console.log('[credits] ' + msg);
    };
    creditsObserver = new MutationObserver(report);
    creditsObserver.observe(el, { attributes: true, attributeFilter: ['open', 'class'] });
    // Its lines wrap again as the widget is resized.
    if (typeof ResizeObserver !== 'undefined') {
      creditsResize = new ResizeObserver(report);
      creditsResize.observe(el);
      creditsResize.observe(document.body);
    }
    creditsSent = null;
    report();
  }
  // The Sun of the picture shown while the animation runs (setSkyTime),
  // now otherwise: the night, the glow and the sky around the globe turn
  // with the time bar.
  function skyDate() { return new Date(skyTime == null ? Date.now() : skyTime); }
  function moveSun() {
    var sun = WidgetEarth.subsolarPoint(skyDate());
    map.setLight(lightAt(dayNight ? { anchor: 'map', position: WidgetEarth.sunLightPosition(sun) } : EVEN_LIGHT));
    drawShade(sun);
    lights.sun = WidgetEarth.placeVector(sun.lat, sun.lon);
    if (map.getLayer('lv-lights') && map.triggerRepaint) map.triggerRepaint();
    drawSpaceSoon();
  }
  function applyDayNight() {
    addSunLayers();
    moveSun();
    // Not while the map moves: the tiles wait for the next minute.
    if (!sunTimer) sunTimer = setInterval(function () { if (!document.hidden && !swapInProgress && !moving) moveSun(); }, 60000);
  }

  // The widest zoom shows the whole Earth (glue-earth.js): the world fills
  // the map's height when flat, the globe its smaller side. It depends on
  // the map's size only; MapLibre takes no minimum below -2.
  function fitMinZoom() {
    var c = map.getContainer();
    var z = WidgetEarth.wholeEarthZoom(projection, c.clientWidth, c.clientHeight);
    if (z === null) return;
    z = Math.max(-2, Math.min(z, map.getMaxZoom()));
    if (Math.abs(z - map.getMinZoom()) > 0.001) map.setMinZoom(z);
  }

  function addFrameEntry(entry) {
    entry.shownAt = renderSeq;
    if (!map.getSource(entry.sourceId)) {
      map.addSource(entry.sourceId, { type: 'raster', tiles: frameTiles(entry.url), tileSize: entry.tileSize, maxzoom: entry.maxZoom });
    }
    if (map.getLayer(entry.layerId)) return;
    addLayer({
      id: entry.layerId,
      type: 'raster',
      source: entry.sourceId,
      layout: { visibility: frameVisibility(entry) },
      paint: {
        'raster-opacity': entry.opacity,
        'raster-opacity-transition': { duration: 0, delay: 0 },
        'raster-fade-duration': 0,
        'raster-resampling': entry.sharp ? 'nearest' : 'linear'
      }
    });
  }

  // Severity colors come from the engine's style function, computed once per
  // feature into its properties, as the Leaflet page styles each path. Right
  // under the radar's images (see the stack), the line over the fill.
  function addAlertsLayers() {
    if (map.getLayer('lv-alerts-fill')) return;
    if (!map.getSource('lv-alerts')) map.addSource('lv-alerts', { type: 'geojson', data: alertsEntry.geojson });
    addLayer({
      id: 'lv-alerts-fill', type: 'fill', source: 'lv-alerts',
      paint: { 'fill-color': ['get', '__fillColor'], 'fill-opacity': ['get', '__fillOpacity'] }
    });
    addLayer({
      id: 'lv-alerts-line', type: 'line', source: 'lv-alerts',
      paint: { 'line-color': ['get', '__color'], 'line-width': ['get', '__weight'] }
    });
  }

  function registerAlertsPopup() {
    if (popupHandler) return;
    popupHandler = function (e) {
      if (e.defaultPrevented) return;   // taken by a webcam (glue-webcams.js)
      var hits = map.queryRenderedFeatures(e.point, { layers: ['lv-alerts-fill'] });
      var f = hits && hits[0];
      if (!f || !f.properties || !f.properties.__popup) return;
      new maplibregl.Popup({ closeButton: true, maxWidth: '300px' })
        .setLngLat(e.lngLat).setHTML(f.properties.__popup).addTo(map);
      if (alertClickCb) alertClickCb(f.properties.uri || f.properties.title);
    };
    map.on('click', popupHandler);
  }

  // While the map moves, frames preloading out of sight (opacity 0) fetch
  // no tiles: on a small CPU, decoding theirs is what slowed a zoom down,
  // more than the wind. When it stops they come back two at a time, in the
  // order the viewer made them (nearest the shown time first), each pair
  // once the map is idle, the first too: a zoom by the wheel goes on by
  // steps, and all 17 at once made it stutter (9 to 13 frames over 33 ms
  // per zoom on one core, 1 with the shown frame only).
  // A new move cuts that short; a frame the viewer shows or waits for
  // comes back at once.
  var REVEAL_BATCH = 2;
  var moving = false, revealJob = 0;
  // The animation's own radar and satellite images (anim) stay out of setFramesHidden.
  function frameVisibility(e) { return e.held || (framesHidden && !e.anim) ? 'none' : 'visible'; }
  function holdFrame(e, held) {
    if (!held && e.held) e.shownAt = renderSeq;
    e.held = held;
    if (map.getLayer(e.layerId)) map.setLayoutProperty(e.layerId, 'visibility', frameVisibility(e));
    // Drawn again with every tile already cached, no source data may
    // come: its waiters look once the map has drawn it.
    if (!held && pendingCheck[e.sourceId] && pendingCheck[e.sourceId].length) {
      map.once('render', function () { (pendingCheck[e.sourceId] || []).slice().forEach(function (c) { c(); }); });
    }
  }
  function entryOf(handle) { return frameById.get(handle.layerId) || null; }
  // Frames drawn since: a frame added or shown again has no tile asked for
  // until the map draws it, and MapLibre calls such a source loaded.
  var renderSeq = 0;
  /** The view as the loading bar keys it for frame e: the zoom of its
      tiles (a 256 grid takes those of the map's zoom + 1; past the last
      zoom the same tiles serve) and the area. */
  function viewNow(e) {
    var b = map.getBounds ? map.getBounds() : null;
    var z = Math.round(map.getZoom()) + (e.tileSize === 256 ? 1 : 0);
    return {
      z: e.maxZoom != null ? Math.min(z, e.maxZoom) : z,
      box: b ? [b.getWest(), b.getSouth(), b.getEast(), b.getNorth()] : null
    };
  }
  var SEEN_PER_ZOOM = 4;       // areas kept per zoom and frame
  /** A frame in at the view now: noted (frameCounted). */
  function noteSeen(e) {
    var v = viewNow(e), seen = e.seen = e.seen || {}, list = seen[v.z] = seen[v.z] || [];
    if (list.some(function (b) { return covers(b, v.box); })) return;
    list.push(v.box);
    if (list.length > SEEN_PER_ZOOM) list.shift();
  }
  /** Whether the frame was in at this zoom over the area now. */
  function seenHere(e) {
    var v = viewNow(e), list = e.seen && e.seen[v.z];
    return !!list && list.some(function (b) { return covers(b, v.box); });
  }
  function covers(b, box) {
    if (!b || !box) return !b && !box;
    var eps = 1e-6;
    return box[0] >= b[0] - eps && box[1] >= b[1] - eps && box[2] <= b[2] + eps && box[3] <= b[3] + eps;
  }
  /** Whether a frame has its tiles for the map as it is: a held one's
      loaded state is from before the move, its tiles at the new scale are not asked for. */
  function frameReadyNow(handle) {
    var e = entryOf(handle);
    return !!map.getSource(handle.sourceId) && !(e && e.held) && map.isSourceLoaded(handle.sourceId);
  }
  function holdHiddenFrames(hold) {
    moving = hold;
    var job = ++revealJob, i;
    if (hold) {
      for (i = 0; i < frameRegistry.length; i++) if (!(frameRegistry[i].opacity > 0)) holdFrame(frameRegistry[i], true);
      return;
    }
    // A frame waited for comes back at once.
    for (i = 0; i < frameRegistry.length; i++) {
      var w = frameRegistry[i];
      if (w.held && pendingCheck[w.sourceId] && pendingCheck[w.sourceId].length) holdFrame(w, false);
    }
    var next = function () {
      if (job !== revealJob) return;
      var n = 0;
      // The animation's images stay held: only those waited for come back.
      for (i = 0; i < frameRegistry.length && n < REVEAL_BATCH; i++) {
        if (frameRegistry[i].held && !frameRegistry[i].anim) { holdFrame(frameRegistry[i], false); n++; }
      }
      if (n) map.once('idle', next);
    };
    map.once('idle', next);
  }

  // Kept loaded behind a closed popup, the page prepares what the popup
  // will open on (glue-prepare.js gives it frames meanwhile): the base map
  // and the image shown, or every image for the whole animation. The
  // preparation ends there, so the wind does not run on in a hidden page.
  // Hidden, map moves do not reach the viewer, whose answer to one is to
  // preload every image; a new image starts another preparation.
  var prepare = typeof widgetPrepare !== 'undefined' ? widgetPrepare : null;
  var prepareMode = typeof PREPARE_MODE !== 'undefined' ? PREPARE_MODE : 'none';
  var viewportCb = null, preloadAsked = false;
  function pageHidden() { return document.visibilityState === 'hidden'; }
  function framesSettled() {
    for (var id in pendingReady) if (pendingReady[id].length) return false;
    for (var i = 0; i < frameRegistry.length; i++) {
      var e = frameRegistry[i];
      if (map.getSource(e.sourceId) && !map.isSourceLoaded(e.sourceId)) return false;
    }
    return true;
  }
  function checkPrepared() {
    if (!prepare || !prepare.preparing() || adapter.tilesBusy()) return;
    if (!frameRegistry.some(function (e) { return e.opacity > 0; })) return;
    if (prepareMode === 'all') {
      if (!preloadAsked) { preloadAsked = true; if (viewportCb) viewportCb(); return; }
      if (!framesSettled()) return;
    }
    prepare.end();
    console.log('[librewxr] radar prepared in the hidden page (' + prepareMode + ')');
  }
  function prepareNewFrame() {
    if (!prepare || prepareMode === 'none' || !pageHidden() || prepare.preparing()) return;
    preloadAsked = false;
    prepare.begin();
  }

  // Around the globe, space in the page's colors and an atmosphere lit by
  // the Sun (moveSun), which fades out as the map zooms in (gone at
  // MapLibre zoom 7).
  var SKY = {
    dark: { 'sky-color': '#05070b', 'horizon-color': '#1d3557', 'fog-color': '#05070b' },
    light: { 'sky-color': '#e8eef5', 'horizon-color': '#9fb6d0', 'fog-color': '#e8eef5' }
  };
  // The glow of the atmosphere, in percent of its full strength (blend 0.5
  // with the whole Earth in view): full, it washes the day side out. Set
  // from the widget's slider; 30 by default.
  var glow = percent(GLOW_INIT);
  if (glow === null) glow = 30;
  function applyProjection() {
    map.setProjection({ type: projection === 'globe' ? 'globe' : 'mercator' });
    var sky = {}, base = SKY[skyTheme] || SKY.dark, g = glow / 100;
    for (var k in base) sky[k] = base[k];
    // Space on the globe is the page's own canvas under the map (drawSpace).
    if (projection === 'globe') sky['sky-color'] = sky['fog-color'] = 'rgba(0,0,0,0)';
    sky['atmosphere-blend'] = ['interpolate', ['linear'], ['zoom'], 0, 0.5 * g, 4, 0.35 * g, 7, 0];
    map.setSky(sky);
    drawSpaceSoon();
    drawCitiesSoon();
    applyNameEdge();
  }

  // Around the globe, a small model of the sky seen by MapLibre's camera,
  // at the time of the picture shown (setSkyTime) or now: black space and
  // the stars where they are (they turn with the globe), the Sun in its
  // true direction, far away, and the Moon in its true direction, by
  // default brought in close (WidgetEarth.moonOrbit), or as far and as big
  // as the widget's Moon sliders set it. The Moon passes behind the
  // globe (on the canvas under the map's) and in front of it (on a canvas
  // over it), lit by the Sun: its phase is the one seen from the camera.
  var STARS = 9000, SPACE = '#02040a';
  var moonOrbit = WidgetEarth.moonOrbit(typeof MOON_DIST_INIT === 'undefined' ? null : MOON_DIST_INIT);
  var moonSize = WidgetEarth.moonSize(typeof MOON_SIZE_INIT === 'undefined' ? null : MOON_SIZE_INIT);
  // The colors round the Sun, from 1.5 to 3.6 of its radius: [place, color].
  var SUN_RINGS = [[0, 'rgba(255,120,90,0)'], [0.18, 'rgba(255,120,90,0.10)'], [0.36, 'rgba(255,214,96,0.09)'],
    [0.54, 'rgba(120,230,150,0.07)'], [0.72, 'rgba(110,170,255,0.08)'], [0.88, 'rgba(180,130,255,0.05)'], [1, 'rgba(180,130,255,0)']];
  var space = null, spaceFrame = 0, skyTime = null;
  // How bright the Sun's light at the globe's edge (rimGlow), percent: set
  // from the widget's slider; 60 by default, the strength it was drawn for.
  var RIM_FULL = 60, rimPercent = percent(typeof RIM_INIT === 'undefined' ? null : RIM_INIT);
  if (rimPercent === null) rimPercent = RIM_FULL;
  // The stars, the Sun and the Moon come and go together (one setting).
  var skyShown = typeof SKY_INIT === 'undefined' || SKY_INIT !== false;
  function makeSpace() {
    var canvas = document.createElement('canvas');
    canvas.id = 'lv-space';
    canvas.style.cssText = 'position:absolute;left:0;top:0;width:100%;height:100%;pointer-events:none;display:none';
    var front = document.createElement('canvas');
    front.id = 'lv-space-front';
    front.style.cssText = canvas.style.cssText;
    var under = map.getCanvasContainer();
    map.getContainer().insertBefore(canvas, under);
    map.getContainer().insertBefore(front, (cityCanvas || under).nextSibling);   // over the city names
    var raw = WidgetEarth.starField(STARS, 20261114), n = STARS;
    // Each star as sin ra cos dec, sin dec, cos ra cos dec (the sky as it is
    // at sidereal time 0), its size and its alpha.
    var stars = new Float32Array(n * 5);
    for (var i = 0; i < n; i++) {
      var ra = raw[i * 3] * Math.PI / 180, dec = raw[i * 3 + 1] * Math.PI / 180, b = raw[i * 3 + 2];
      stars[i * 5] = Math.sin(ra) * Math.cos(dec);
      stars[i * 5 + 1] = Math.sin(dec);
      stars[i * 5 + 2] = Math.cos(ra) * Math.cos(dec);
      stars[i * 5 + 3] = 0.7 + 1.6 * b;
      stars[i * 5 + 4] = 0.25 + 0.75 * b;
    }
    space = { canvas: canvas, ctx: canvas.getContext('2d'), front: front, fctx: front.getContext('2d'), stars: stars };
  }
  // The globe's radius on screen, px: the farthest a point on the meridian
  // through the middle of the map projects from it (towards the equator,
  // never past a pole). globeApparentRadius() comes out a few percent short.
  function globeEdge(c, mid) {
    var dir = c.lat >= 0 ? -1 : 1, lo = 0, hi = 90;
    function dist(a) { var p = map.project([c.lng, c.lat + dir * a]); return Math.hypot(p.x - mid.x, p.y - mid.y); }
    for (var i = 0; i < 24; i++) {   // ternary search: the distance rises to the edge, then falls
      var m1 = lo + (hi - lo) / 3, m2 = hi - (hi - lo) / 3;
      if (dist(m1) < dist(m2)) lo = m1; else hi = m2;
    }
    return dist((lo + hi) / 2);
  }
  function drawSpaceSoon() {
    // (No animation frames in the unit tests' stand-in page.)
    if (!map || spaceFrame || typeof requestAnimationFrame !== 'function') return;
    spaceFrame = requestAnimationFrame(function () { spaceFrame = 0; drawSpace(); });
  }
  function drawSpace() {
    if (!map || !styleReady) return;
    if (!space) makeSpace();
    var canvas = space.canvas, show = projection === 'globe';
    canvas.style.display = space.front.style.display = show ? '' : 'none';
    if (!show) return;
    var box = map.getContainer(), w = box.clientWidth, h = box.clientHeight, dpr = window.devicePixelRatio || 1;
    if (!(w > 0 && h > 0)) return;
    [canvas, space.front].forEach(function (cv) {
      if (cv.width !== Math.round(w * dpr) || cv.height !== Math.round(h * dpr)) {
        cv.width = Math.round(w * dpr); cv.height = Math.round(h * dpr);
      }
    });
    var ctx = space.ctx, fctx = space.fctx;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    fctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    fctx.clearRect(0, 0, w, h);
    ctx.fillStyle = SPACE;
    ctx.fillRect(0, 0, w, h);
    var c = map.getCenter(), mid = map.project(c), f = WidgetEarth.CAMERA * h;
    var r = globeEdge(c, mid);
    if (r > Math.hypot(w, h)) return;   // the globe covers it all
    var cam = WidgetEarth.camera(c.lat, c.lng, map.getBearing(), map.getPitch());
    var now = skyDate(), g = WidgetEarth.gmst(now) * Math.PI / 180, cg = Math.cos(g), sg = Math.sin(g);
    var F = cam.fwd, R = cam.right, U = cam.up, st = space.stars, v = [0, 0, 0];
    ctx.fillStyle = '#fff';
    for (var i = 0; skyShown && i < st.length; i += 5) {
      // The sky turned by the sidereal time: longitude = right ascension - GMST.
      v[0] = st[i] * cg - st[i + 2] * sg; v[1] = st[i + 1]; v[2] = st[i + 2] * cg + st[i] * sg;
      var z = v[0] * F[0] + v[1] * F[1] + v[2] * F[2];
      if (z <= 0) continue;
      var x = mid.x + f * (v[0] * R[0] + v[1] * R[1] + v[2] * R[2]) / z;
      var y = mid.y - f * (v[0] * U[0] + v[1] * U[1] + v[2] * U[2]) / z;
      if (x < 0 || y < 0 || x > w || y > h) continue;
      var s = st[i + 3];
      ctx.globalAlpha = st[i + 4];
      ctx.fillRect(x - s / 2, y - s / 2, s, s);
    }
    ctx.globalAlpha = 1;
    var sun = WidgetEarth.subsolarPoint(now), moon = WidgetEarth.sublunarPoint(now);
    var sv = WidgetEarth.placeVector(sun.lat, sun.lon), mv = WidgetEarth.placeVector(moon.lat, moon.lon);
    var earthR = WidgetEarth.earthRadiusPx(r, f);
    var pos = WidgetEarth.cameraPosition(cam, WidgetEarth.placeVector(c.lat, c.lng), earthR, f);
    var earthDist = Math.hypot(pos[0], pos[1], pos[2]);

    // The Sun, at infinity: where its direction meets the screen, hidden
    // by the globe when it is behind it. As it comes near the globe's edge,
    // its light through the air at the Earth's rim says where it is: a thin
    // bright line right at the edge, in a blue glow that fades out into
    // space (rimGlow), like the atmosphere of the day side.
    var sp = skyShown ? WidgetEarth.projectDir(cam, sv, f) : null, sunR = 0.024 * Math.min(w, h);
    if (sp) {
      sp = { x: mid.x + sp.x, y: mid.y + sp.y };
      var off = Math.hypot(sp.x - mid.x, sp.y - mid.y);
      var near = Math.max(0, Math.min(1, 1 - (off - r) / (r * 0.6))) * rimPercent / RIM_FULL;
      if (near > 0) {
        // Brightest towards the Sun, gone 50 degrees either side (all
        // round the edge when the Sun is straight behind the globe).
        var phi = Math.atan2(sp.y - mid.y, sp.x - mid.x);
        var spread = Math.min(0.5, 0.14 + 0.36 * Math.max(0, 1 - off / r));
        // Straight behind the globe, the light comes round the whole edge.
        var round = Math.max(0, 1 - off / (r * 0.7));
        rimGlow(phi, spread, round, 0.16, '110,170,255', 0.5 * near);
        rimGlow(phi, spread * 0.8, round, 0.07, '150,205,255', 0.55 * near);
        rimGlow(phi, spread * 0.5, round, 0.025, '255,240,214', 0.8 * near);
      }
      // A yellow disc, paler at its heart, in a warm glow; round it, faint
      // rings of color (SUN_RINGS): the iridescence of a light seen through
      // a lens, red inside to blue outside, added to what is under them.
      var glowR = sunR * 2.4, halo = ctx.createRadialGradient(sp.x, sp.y, sunR * 0.6, sp.x, sp.y, glowR);
      halo.addColorStop(0, 'rgba(255,222,130,0.42)');
      halo.addColorStop(0.4, 'rgba(255,198,100,0.11)');
      halo.addColorStop(1, 'rgba(255,186,90,0)');
      ctx.fillStyle = halo;
      ctx.beginPath(); ctx.arc(sp.x, sp.y, glowR, 0, 2 * Math.PI); ctx.fill();
      var ringR = sunR * 3.6, rings = ctx.createRadialGradient(sp.x, sp.y, sunR * 1.5, sp.x, sp.y, ringR);
      SUN_RINGS.forEach(function (s) { rings.addColorStop(s[0], s[1]); });
      ctx.save();
      ctx.globalCompositeOperation = 'lighter';
      ctx.fillStyle = rings;
      ctx.beginPath(); ctx.arc(sp.x, sp.y, ringR, 0, 2 * Math.PI); ctx.fill();
      ctx.restore();
      var disc = ctx.createRadialGradient(sp.x, sp.y, 0, sp.x, sp.y, sunR);
      disc.addColorStop(0, '#fffbe8');
      disc.addColorStop(0.55, '#fff1b8');
      disc.addColorStop(1, '#ffe07a');
      ctx.fillStyle = disc;
      ctx.beginPath(); ctx.arc(sp.x, sp.y, sunR, 0, 2 * Math.PI); ctx.fill();
    }

    // A glow round the globe's edge, added to the sky: `rgb` at `alpha`
    // right at the edge, fading out over `reach` globe radii; brightest at
    // the angle phi, down to `round` of it `spread` turns either side and
    // beyond (0: gone there). Drawn on a canvas of
    // its own, so cutting it to its arc leaves the stars alone.
    function rimGlow(phi, spread, round, reach, rgb, alpha) {
      var gc = space.glow || (space.glow = document.createElement('canvas')), g = gc.getContext('2d');
      if (gc.width !== canvas.width || gc.height !== canvas.height) { gc.width = canvas.width; gc.height = canvas.height; }
      g.setTransform(dpr, 0, 0, dpr, 0, 0);
      g.globalCompositeOperation = 'source-over';
      g.clearRect(0, 0, w, h);
      var r0 = r * 0.985, r1 = r * (1 + reach), edge = (r - r0) / (r1 - r0);
      var ring = g.createRadialGradient(mid.x, mid.y, r0, mid.x, mid.y, r1);
      var col = function (a) { return 'rgba(' + rgb + ',' + Math.min(1, alpha * a).toFixed(3) + ')'; };
      ring.addColorStop(0, col(0));
      ring.addColorStop(edge, col(1));
      // Thinning air: half as bright every eighth of the way out.
      for (var k = 1; k <= 8; k++) ring.addColorStop(edge + (1 - edge) * k / 8, col(k === 8 ? 0 : Math.pow(0.5, k)));
      g.fillStyle = ring;
      g.beginPath(); g.arc(mid.x, mid.y, r1, 0, 2 * Math.PI); g.fill();
      var arc = g.createConicGradient(phi + Math.PI, mid.x, mid.y);
      var part = function (a) { return 'rgba(0,0,0,' + (round + (1 - round) * a).toFixed(3) + ')'; };
      arc.addColorStop(0, part(0));
      [[1, 0], [0.7, 0.2], [0.4, 0.65], [0, 1]].forEach(function (st) {
        arc.addColorStop(Math.max(0, 0.5 - spread * st[0]), part(st[1]));
      });
      [[0.4, 0.65], [0.7, 0.2], [1, 0]].forEach(function (st) {
        arc.addColorStop(Math.min(1, 0.5 + spread * st[0]), part(st[1]));
      });
      arc.addColorStop(1, part(0));
      g.globalCompositeOperation = 'destination-in';
      g.fillStyle = arc;
      g.fillRect(0, 0, w, h);
      ctx.save();
      ctx.globalCompositeOperation = 'lighter';
      ctx.drawImage(gc, 0, 0, w, h);
      ctx.restore();
    }

    // The Moon, a ball in space: under the map when farther than the
    // Earth's centre (the globe hides it), over it when nearer. Only with
    // the whole Earth in view: it fades out over the first zoom step.
    var moonAlpha = skyShown ? Math.max(0, Math.min(1, 1 - (map.getZoom() - map.getMinZoom() - 0.1) / 0.5)) : 0;
    var moonD = WidgetEarth.moonDiameter(moonSize, moonOrbit) * earthR;
    var X = [mv[0] * moonOrbit * earthR, mv[1] * moonOrbit * earthR, mv[2] * moonOrbit * earthR];
    var mp = moonAlpha > 0 ? WidgetEarth.projectPoint(cam, pos, X, f) : null;
    // Far out, the Moon's orbit runs past the camera: none while it would
    // fill the view or have the camera inside it.
    if (mp && mp.dist < 2 * moonD) mp = null;
    if (mp) {
      var mx = mid.x + mp.x, my = mid.y + mp.y, mrad = f * moonD / 2 / mp.z;
      var inFront = mp.dist < earthDist;
      if (mx > -mrad && my > -mrad && mx < w + mrad && my < h + mrad) drawMoon(inFront ? fctx : ctx, mx, my, mrad);
      mp = { x: mx, y: my, r: mrad, front: inFront, alpha: moonAlpha, textured: !!space.moonTex };
    }
    space.last = { sun: sp, moon: mp, edge: r, time: now.getTime() };   // for the test bench

    // Its texture on the ball, drawn through a small canvas, as the camera
    // sees it (WidgetEarth.moonView): lit by the same Sun as the globe, its
    // bright side always turns the same way as the Earth's day side. Its
    // near side faces the Earth, so on the small orbit the camera sees the
    // far side whenever the Moon passes in front of the globe.
    function drawMoon(cx, x, y, rad) {
      var tex = space.moonTex;
      if (!tex) { loadMoonTexture(); return; }
      var size = Math.max(2, Math.ceil(2 * rad * dpr) + 2), mc = space.moonCanvas;
      if (!mc) mc = space.moonCanvas = document.createElement('canvas');
      if (mc.width !== size) { mc.width = mc.height = size; space.moonPixels = mc.getContext('2d').createImageData(size, size); }
      var img = space.moonPixels;
      WidgetEarth.renderMoon(img.data, size, rad * dpr, WidgetEarth.moonView(cam, pos, X), mv, sv, tex, moonAlpha);
      mc.getContext('2d').putImageData(img, 0, 0);
      cx.drawImage(mc, x - size / dpr / 2, y - size / dpr / 2, size / dpr, size / dpr);
    }
  }

  // The Moon's colors (vendor/moon.jpg), read once into pixels: fetched as
  // a blob so the canvas that reads them is not tainted by the file:// page.
  var MOON_URL = 'vendor/moon.jpg', moonLoading = false;
  function loadMoonTexture() {
    if (moonLoading || !space) return;
    moonLoading = true;
    fetch(MOON_URL).then(function (r) { return r.blob(); }).then(function (b) { return createImageBitmap(b); }).then(function (bmp) {
      var c = document.createElement('canvas');
      c.width = bmp.width; c.height = bmp.height;
      var g = c.getContext('2d');
      g.drawImage(bmp, 0, 0);
      space.moonTex = g.getImageData(0, 0, c.width, c.height);
      drawSpaceSoon();
    }).catch(function (e) { console.warn('moon texture: ' + e); });
  }

  // A new style drops every source and layer the page added: put them back
  // once it has loaded. It comes with the projection: a style without one is
  // a flat map, where MapLibre holds the globe's minimum zoom as a flat one,
  // and the globe came back bigger than it was.
  function swapToStyle(next) {
    swapInProgress = true;
    map.once('style.load', function () { restoreRuntimeStyle(next.key); });
    map.setStyle(next.style, {
      diff: false,
      transformStyle: function (previous, style) {
        var s = {};
        for (var k in style) s[k] = style[k];
        s.projection = { type: projection === 'globe' ? 'globe' : 'mercator' };
        return s;
      }
    });
  }

  // The stack of the weather layers, set by the widget: its ids top first
  // (the wind, a canvas over the map, is not in it). The night stays at
  // the bottom, the coasts and borders on top, the whole stack over the
  // base map. A layer is added right at its place (addLayer, beforeFor);
  // restack() puts every layer back at its place, with as few moves as it
  // can, after a new order and on each 'styledata' (a layer added some
  // other way).
  var STACK_DEFAULT = ['radar', 'satellite', 'isobars', 'precipitation', 'clouds',
    'temperature', 'pressure', 'humidity', 'dewpoint', 'airquality'];
  var stackOrder = STACK_DEFAULT.slice(), restacking = false;
  /** The ids of order known, once each; a missing one right after its
      neighbour above it in the default (an order saved before it). */
  function normStackOrder(order) {
    var out = [];
    (order || []).forEach(function (g) {
      if (STACK_DEFAULT.indexOf(g) >= 0 && out.indexOf(g) < 0) out.push(g);
    });
    STACK_DEFAULT.forEach(function (g, i) {
      if (out.indexOf(g) >= 0) return;
      var at = 0;
      for (var j = i - 1; j >= 0; j--) {
        var k = out.indexOf(STACK_DEFAULT[j]);
        if (k >= 0) { at = k + 1; break; }
      }
      out.splice(at, 0, g);
    });
    return out;
  }
  /** [group, rank inside the group] of a layer id; null for one not stacked. */
  function stackGroup(id) {
    if (id === 'lv-caps') return ['night', -1];
    if (id === 'lv-night') return ['night', 0];
    if (id === 'lv-lights') return ['night', 1];
    if (baseLabels && baseLabels[id]) return ['labels', 0];
    if (id === LINES_HALO) return ['lines', 0];
    if (id === LINES_LAYER) return ['lines', 1];
    if (id.indexOf('lv-alerts') === 0) return ['radar', 0];
    if (id.indexOf('lv-layer-sat-') >= 0) return ['satellite', 1];
    if (id.indexOf('lv-layer-radar-') >= 0) return ['radar', 1];
    if (id === 'lv-iso' || id === 'lv-iso-gl') return ['isobars', 0];
    if (id === 'lv-iso-label') return ['isobars', 1];
    if (id === 'lv-precip-gl') return ['precipitation', 0];
    if (id === 'lv-clouds-gl') return ['clouds', 0];
    if (id === 'lv-temp-gl' || id === TEMP_LAYER) return ['temperature', 0];
    if (id === 'lv-pres-gl' || id === 'lv-pres') return ['pressure', 0];
    if (id === 'lv-humidity-gl') return ['humidity', 0];
    if (id === 'lv-dewpoint-gl') return ['dewpoint', 0];
    if (id.indexOf('lv-aq-gl-') === 0) return ['airquality', 0];
    return null;
  }
  /** The place of a layer id in the stack, bottom first: its group's level
      times 2 plus its rank inside the group; null for one not stacked. */
  function rankOf(id) {
    var g = stackGroup(id);
    if (!g) return null;
    var n = stackOrder.length, level = g[0] === 'night' ? -1 : g[0] === 'labels' ? n + 1 : g[0] === 'lines' ? n : n - 1 - stackOrder.indexOf(g[0]);
    return level * 2 + g[1];
  }
  function layersOrder() {
    return map.getLayersOrder ? map.getLayersOrder() : map.getStyle().layers.map(function (l) { return l.id; });
  }
  /** The layer a new layer id goes right under: the lowest of the stack
      above its place, undefined (on top) when none is, or for a layer not
      stacked. */
  function beforeFor(id) {
    var r = rankOf(id);
    if (r === null || !map) return undefined;
    var ids = layersOrder();
    for (var i = 0; i < ids.length; i++) {
      var q = rankOf(ids[i]);
      if (q !== null && q > r) return ids[i];
    }
    return undefined;
  }
  /** A layer (a style layer, or a custom one) added at its place. */
  function addLayer(layer) { map.addLayer(layer, beforeFor(layer.id)); }
  function restack() {
    if (!map || restacking || swapInProgress) return;
    var ids = layersOrder(), known = [];
    ids.forEach(function (id, pos) {
      var r = rankOf(id);
      if (r !== null) known.push({ id: id, rank: r, pos: pos });
    });
    var want = known.slice().sort(function (a, b) { return a.rank - b.rank || a.pos - b.pos; });
    if (want.every(function (k, i) { return k === known[i]; })) return;
    restacking = true;
    try {
      // Each one right under the one above it, from the top one down.
      for (var i = want.length - 2; i >= 0; i--) {
        ids = layersOrder();
        if (ids[ids.indexOf(want[i].id) + 1] !== want[i + 1].id) map.moveLayer(want[i].id, want[i + 1].id);
      }
    } finally {
      restacking = false;
    }
  }

  function restoreRuntimeStyle(key) {
    appliedKey = key;
    var i;
    addSunLayers();
    addTempLayer();
    applyLines();
    for (i = 0; i < frameRegistry.length; i++) if (frameRegistry[i].kind === 'satellite') addFrameEntry(frameRegistry[i]);
    if (alertsEntry) { addAlertsLayers(); registerAlertsPopup(); }
    for (i = 0; i < frameRegistry.length; i++) if (frameRegistry[i].kind !== 'satellite') addFrameEntry(frameRegistry[i]);
    applyProjection();
    moveSun();
    swapInProgress = false;
    applyBaseExtras();
    collectBaseLabels();
    applyBaseLabels();
    for (i = 0; i < restyleCbs.length; i++) restyleCbs[i]();
    restack();
    drawCitiesSoon();
    if (desired && desired.key !== appliedKey) swapToStyle(desired);
  }

  var adapter = {
    /** The stack of the weather layers, ids top first (see restack()). */
    setLayerOrder: function (order) {
      stackOrder = normStackOrder(order);
      restack();
    },
    restack: restack,
    labelBoxes: labelBoxes,

    // MapLibre takes no sources or layers before its style has loaded.
    onMapReady: function (cb) {
      if (styleReady) { cb(); return; }
      map.once('load', function () { styleReady = true; cb(); });
    },
    /** Whether the map takes layers now (its first style has loaded). */
    isReady: function () { return styleReady; },

    createMap: function (containerId, view) {
      maxZoom = view.maxZoom;
      var first = baseFor(PARAMS.get('theme') === 'light' ? 'light' : 'dark');
      appliedKey = first.key;
      map = new maplibregl.Map({
        container: containerId,
        style: first.style,
        center: [view.lon, view.lat],
        zoom: toGl(view.zoom),
        maxZoom: toGl(view.maxZoom),
        // Made by makeAttribution(), which adds a line for Open-Meteo's data.
        attributionControl: false,
        // The zoom buttons' tips, in the widget's language, with their keys.
        // (tr: the page's, absent in the unit tests).
        locale: { 'NavigationControl.ZoomIn': (typeof tr === 'function' ? tr('zoomIn', 'Zoom in') : 'Zoom in') + ' (Ctrl +)',
                  'NavigationControl.ZoomOut': (typeof tr === 'function' ? tr('zoomOut', 'Zoom out') : 'Zoom out') + ' (Ctrl -)' },
        // Tile fetches from a file:// page (CORS with a null origin)
        transformRequest: function (url) { return { url: url, credentials: 'omit' }; }
      });
      // Zoom buttons and compass, where the Leaflet page has them.
      map.addControl(new maplibregl.NavigationControl({ visualizePitch: false }), 'top-left');
      makeAttribution();
      homeMarker = new maplibregl.Marker().setLngLat([view.lon, view.lat]).addTo(map);
      // The default marker without its shadow (a black group of ellipses
      // at its foot in MapLibre's SVG).
      var markerShadow = homeMarker.getElement && homeMarker.getElement().querySelector('g[fill="#000000"]');
      if (markerShadow) markerShadow.remove();
      // applyLines(): the layers that asked for the lines before the style
      // loaded (the radar, switched on as soon as the page is up) get them now.
      map.once('load', function () { styleReady = true; applyProjection(); applyDayNight(); addTempLayer(); applyLines(); applyBaseExtras(); collectBaseLabels(); applyBaseLabels(); restack(); drawCitiesSoon(); fitMinZoom(); });
      map.on('movestart', function () { holdHiddenFrames(true); });
      map.on('moveend', function () { holdHiddenFrames(false); applyNameEdge(); });
      map.on('resize', applyNameEdge);
      map.on('move', nameEdgeSoon);
      map.on('resize', fitMinZoom);
      map.on('move', drawSpaceSoon);
      map.on('resize', drawSpaceSoon);
      map.on('move', drawCitiesSoon);
      map.on('resize', drawCitiesSoon);
      map.on('render', checkPrepared);
      map.on('render', function () { renderSeq++; });
      map.on('styledata', restack);
      return map;
    },

    /** cb() after each base map change, once the adapter has put its own
        layers back: the layers the page added itself (those of the
        animation) go back then. */
    onRestyle: function (cb) { restyleCbs.push(cb); },

    setBasemap: function (theme) {
      skyTheme = theme;
      if (map && styleReady) { restyleLines(); applyBaseLabels(); }
      drawCitiesSoon();
      desired = baseFor(theme);
      if (!styleReady) { map.once('load', function () { adapter.setBasemap(theme); }); return; }
      if (swapInProgress) return;
      if (desired.key !== appliedKey) { swapToStyle(desired); return; }
      // Same base map, other theme: the space around the globe and the day veil follow.
      applyProjection();
      addSunLayers();
      drawShade(WidgetEarth.subsolarPoint(skyDate()));
    },

    /** opts.anim: an image of the animation (glue-anim-radar.js), shown
        while the viewer's are hidden, over the animation's layers;
        opts.tileSize: the grid of its tiles, 256 or 512 (256 by default). */
    createFrameLayer: function (url, kind, opts) {
      var id = 'lv-frame-' + (frameSeq++), anim = !!(opts && opts.anim);
      var entry = {
        sourceId: 'lv-src-' + id,
        layerId: (anim ? 'lv-anim-' : '') + (kind === 'satellite' ? 'lv-layer-sat-' : 'lv-layer-radar-') + id,
        // Past the data's own resolution the map stretches the last level.
        kind: kind, url: url, opacity: 0, anim: anim,
        maxZoom: typeof WidgetAnimRadar !== 'undefined' ? WidgetAnimRadar.nativeZoom(url, maxZoom) : maxZoom,
        sharp: typeof WidgetAnimRadar !== 'undefined' && WidgetAnimRadar.sharpEdges(url, kind),
        tileSize: opts && opts.tileSize === 512 ? 512 : 256,
        // An image of the animation asks for no tile until the viewer waits
        // for it (onLayerReady): the others are read ahead into the cache
        // (glue-prefetch.js).
        held: anim
      };
      frameRegistry.push(entry);
      frameById.set(entry.layerId, entry);
      prepareNewFrame();
      // The handle is due now; only the map change waits for the style.
      if (!styleReady) map.once('load', function () { addFrameEntry(entry); });
      else if (!swapInProgress) addFrameEntry(entry);
      return { sourceId: entry.sourceId, layerId: entry.layerId };
    },

    onLayerReady: function (handle, cb) {
      var done = false, waiter = null;
      // ok false: settled on a tile error. The time out is not one: a slow
      // server may still bring the tiles, made again they would start over.
      function finish(ok) {
        if (done) return;
        done = true;
        map.off('sourcedata', onData);
        map.off('error', onError);
        clearTimeout(waiter);
        var list = pendingReady[handle.sourceId];
        if (list) list.splice(list.indexOf(finish), 1);
        var checks = pendingCheck[handle.sourceId];
        if (checks) checks.splice(checks.indexOf(check), 1);
        cb(ok !== false);
      }
      function check() { if (frameReadyNow(handle)) finish(true); }
      function onData(e) {
        if (e.sourceId === handle.sourceId) check();
      }
      // A dead tile host settles the layer too, so the animation never hangs.
      function onError(e) {
        if (e.sourceId === handle.sourceId || (e.error && e.error.sourceId === handle.sourceId)) {
          console.warn('[librewxr] map tile/source error:', e.error ? (e.error.message || e.error) : e);
          finish(false);
        }
      }
      map.on('sourcedata', onData);
      map.on('error', onError);
      var e = entryOf(handle);
      if (e && e.held && !moving) holdFrame(e, false);
      (pendingReady[handle.sourceId] = pendingReady[handle.sourceId] || []).push(finish);
      (pendingCheck[handle.sourceId] = pendingCheck[handle.sourceId] || []).push(check);
      waiter = setTimeout(function () {
        console.warn('[librewxr] frame layer not settled after 25 s: ' + handle.sourceId);
        finish(true);
      }, 25000);
      check();
    },

    /** Whether a frame has its tiles for the map as it is (not after a
        zoom that came while it was held back). */
    frameLoaded: function (handle) {
      return !!map && !!map.getLayer(handle.layerId) && frameReadyNow(handle);
    },

    /** Whether a frame counts as in for the loading bar: in now, or seen
        in before at this zoom over this area, its tiles then in the map's
        cache. Counted by frameLoaded, the bar fell at every move (the
        hidden frames held back) and went up and down while they came back
        two at a time, as if all were read again; now it goes down only for
        tiles that have to come (a zoom or an area not seen), then up. */
    frameCounted: function (handle) {
      var e = entryOf(handle);
      if (!e) return false;
      if (!e.held && renderSeq > e.shownAt && this.frameLoaded(handle)) {
        noteSeen(e);
        return true;
      }
      return seenHere(e);
    },

    /** The radar image on screen, the most opaque one during a fade:
        { url, maxZoom, tileSize }, null when no radar is shown. */
    shownRadarFrame: function () {
      var best = null;
      for (var i = 0; i < frameRegistry.length; i++) {
        var e = frameRegistry[i];
        if (e.kind === 'satellite' || !(e.opacity > 0) || frameVisibility(e) !== 'visible') continue;
        if (!best || e.opacity > best.opacity) best = e;
      }
      return best && { url: best.url, maxZoom: best.maxZoom, tileSize: best.tileSize };
    },

    setFrameOpacity: function (handle, v) {
      var e = entryOf(handle);
      if (e) e.opacity = v;
      if (map.getLayer(handle.layerId)) map.setPaintProperty(handle.layerId, 'raster-opacity', v);
      if (e && v > 0 && e.held) holdFrame(e, false);
      else if (e && moving && !(v > 0)) holdFrame(e, true);
      // An image of the animation off the map asks for nothing more, its
      // tiles kept in the cache for its next turn. Not at once: a fade in
      // starts from 0 (400 ms).
      else if (e && e.anim && !(v > 0)) {
        setTimeout(function () {
          if (!frameById.has(e.layerId) || e.opacity > 0 || e.held) return;
          if (pendingCheck[e.sourceId] && pendingCheck[e.sourceId].length) return;
          holdFrame(e, true);
        }, 1000);
      }
    },

    /** What the reading ahead needs of a frame: its tile addresses (the
        hosts MapLibre spreads them on), its last level and its grid. */
    prefetchInfo: function (handle) {
      var e = entryOf(handle);
      return e ? { urls: frameTiles(e.url), maxZoom: e.maxZoom, tileSize: e.tileSize } : null;
    },

    /** { done, total } tiles of a frame in view (loaded or failed = done),
        for the loading bar; null when the map does not tell. Reads
        MapLibre 6's inner tile list: no public call gives it. */
    frameTileCount: function (handle) {
      var e = entryOf(handle);
      var tm = e && map && map.style && map.style.tileManagers && map.style.tileManagers[e.sourceId];
      var inView = tm && tm._inViewTiles;
      if (!inView || typeof inView.getAllTiles !== 'function') return null;
      var tiles = inView.getAllTiles(), done = 0;
      for (var i = 0; i < tiles.length; i++) {
        if (tiles[i].state === 'loaded' || tiles[i].state === 'errored') done++;
      }
      return { done: done, total: tiles.length };
    },

    /** The view for the reading ahead: its area and the tile level of a
        grid of tileSize, as MapLibre picks it (rounded). */
    prefetchView: function (tileSize) {
      if (!map) return null;
      var b = map.getBounds();
      return {
        box: [b.getWest(), b.getSouth(), b.getEast(), b.getNorth()],
        z: Math.max(0, Math.round(map.getZoom()) + (tileSize === 256 ? 1 : 0))
      };
    },

    /** cb at each move's start, and once the map is drawn after its end. */
    onMoveStart: function (cb) { map.on('movestart', cb); },
    onSettled: function (cb) { map.on('moveend', function () { map.once('idle', cb); }); },
    /** cb once the map is drawn with everything it asked for. */
    whenIdle: function (cb) {
      if (!map) return;
      // Already idle, the map fires nothing more until it draws again.
      if (!moving && map.loaded() && map.areTilesLoaded()) cb();
      else map.once('idle', cb);
    },

    destroyFrameLayer: function (handle) {
      if (!handle) return;
      // A layer destroyed while loading gets no more source events: settle
      // its waiters now. Left to their 25 s timeout, the viewer's late
      // callback found the frame rebuilt under the same path and faded the
      // shown radar out for this dead layer. A tick later, once the viewer
      // has finished clearing its cache, before any new layer can be ready.
      var waiting = pendingReady[handle.sourceId];
      delete pendingReady[handle.sourceId];
      delete pendingCheck[handle.sourceId];
      if (waiting && waiting.length) setTimeout(function () { waiting.slice().forEach(function (f) { f(); }); }, 0);
      var e = frameById.get(handle.layerId);
      if (e) {
        frameById.delete(handle.layerId);
        frameRegistry.splice(frameRegistry.indexOf(e), 1);
      }
      if (map.getLayer(handle.layerId)) map.removeLayer(handle.layerId);
      if (map.getSource(handle.sourceId)) map.removeSource(handle.sourceId);
    },

    /** An image of the animation back to its place in the stack. */
    raise: function (handle) {
      var e = entryOf(handle);
      if (!e || !e.anim || !map.getLayer(e.layerId)) return;
      restack();
    },

    /** Hide every radar and satellite frame, those to come too. */
    setFramesHidden: function (on) {
      framesHidden = !!on;
      for (var i = 0; i < frameRegistry.length; i++) {
        var e = frameRegistry[i];
        if (map && map.getLayer(e.layerId)) map.setLayoutProperty(e.layerId, 'visibility', frameVisibility(e));
      }
    },

    onAlertClick: function (cb) { alertClickCb = cb; },

    // Open popups are map overlays: they stay open when the overlay is
    // refreshed, so reopenId has nothing left to do here.
    setAlertsOverlay: function (geojsonOrNull, styleFn) {
      if (!styleReady) {
        map.once('load', function () { adapter.setAlertsOverlay(geojsonOrNull, styleFn); });
        return;
      }
      if (map.getLayer('lv-alerts-fill')) map.removeLayer('lv-alerts-fill');
      if (map.getLayer('lv-alerts-line')) map.removeLayer('lv-alerts-line');
      if (map.getSource('lv-alerts')) map.removeSource('lv-alerts');
      if (popupHandler) { map.off('click', popupHandler); popupHandler = null; }
      if (!geojsonOrNull) { alertsEntry = null; return; }
      var features = [], list = geojsonOrNull.features || [];
      for (var i = 0; i < list.length; i++) {
        var f = list[i];
        if (!f.geometry) continue;
        var s = (styleFn && styleFn(f)) || {}, props = {};
        for (var k in f.properties) props[k] = f.properties[k];
        props.__color = s.color || '#546e7a';
        props.__fillColor = s.fillColor || props.__color;
        props.__fillOpacity = s.fillOpacity == null ? 0.18 : s.fillOpacity;
        props.__weight = s.weight == null ? 2 : s.weight;
        features.push({ type: 'Feature', geometry: f.geometry, properties: props });
      }
      alertsEntry = { geojson: { type: 'FeatureCollection', features: features } };
      if (swapInProgress) return;   // restoreRuntimeStyle() adds it afterwards
      addAlertsLayers();
      registerAlertsPopup();
    },

    flyTo: function (lat, lon, zoom) {
      map.flyTo({ center: [lon, lat], zoom: zoom == null ? map.getZoom() : toGl(zoom) });
    },

    /** The map's centre and zoom, for the search to favour what is near. */
    getCenter: function () {
      if (!map) return null;
      var c = map.getCenter();
      return { lat: c.lat, lon: c.lng, zoom: fromGl(map.getZoom()) };
    },

    /** The place the search found: a pin there until cleared (a click on
        it clears it too). */
    setPin: function (lat, lon, name, hint) {
      if (!map) return;
      if (!pinMarker) {
        var el = document.createElement('div');
        el.className = 'lv-search-pin';
        el.addEventListener('click', function (e) { e.stopPropagation(); adapter.clearPin(); });
        pinMarker = new maplibregl.Marker({ element: el }).setLngLat([lon, lat]).addTo(map);
      }
      pinMarker.setLngLat([lon, lat]);
      pinMarker.getElement().title = (name || '') + (hint ? ' (' + hint + ')' : '');
    },
    clearPin: function () {
      if (pinMarker) { pinMarker.remove(); pinMarker = null; }
    },

    /** A new place for the widget: its marker there, the map on it at once. */
    setHome: function (lat, lon) {
      if (homeMarker) homeMarker.setLngLat([lon, lat]);
      if (map) map.jumpTo({ center: [lon, lat] });
    },

    onViewportChange: function (cb) {
      viewportCb = cb;
      map.on('moveend', function () {
        if (cb && !(prepare && pageHidden())) cb();
        // Report the zoom to QML via the page title, on the widget's scale.
        document.title = 'zoom:' + Math.round(fromGl(map.getZoom()));
      });
    },

    getBounds: function () {
      var b = map.getBounds();
      return { west: b.getWest(), south: b.getSouth(), east: b.getEast(), north: b.getNorth() };
    },

    getMap: function () { return map; },

    /** The stars, the Sun and the Moon around the globe, on or off. */
    setSkyShown: function (on) {
      skyShown = !!on;
      drawSpaceSoon();
    },

    /** The time (ms) of the Sun, the night and the sky around the globe:
        the picture's while the animation runs; null for now. */
    setSkyTime: function (ms) {
      var t = ms == null || !isFinite(ms) ? null : +ms;
      if (t === skyTime) return;
      skyTime = t;
      if (map && styleReady && !swapInProgress) moveSun();
      else drawSpaceSoon();
    },

    /** The names of the big cities over the color layers, on or off. */
    setCitiesShown: function (on) {
      citiesShown = !!on;
      cityFailed = false;
      applyBaseLabels();
      drawCitiesSoon();
    },
    getCitiesShown: function () { return citiesShown; },
    /** The distance scale: 'metric', 'imperial' or 'off'. */
    setScale: function (unit) {
      scaleUnit = unit;
      if (map) placeScale();
    },
    /** What the city canvas last drew, and a draw at once (test bench). */
    citiesState: function () { return cityLast; },
    redrawCities: function () { drawCities(); },

    /** Where the space canvas last put the Sun and the Moon (test bench). */
    spaceState: function () { return space && space.last; },

    /* What glue-controls.js asks of any map. */
    resize: function () { if (map) map.resize(); },

    // Chromium in the plasmoid can leave the canvas damaged: one more frame.
    nudge: function () { if (map) { map.resize(); map.triggerRepaint(); } },

    sizeKey: function () {
      var c = map ? map.getContainer() : null;
      return c ? c.clientWidth + 'x' + c.clientHeight : '0x0';
    },

    // Tiles still loading in the sources on screen; hidden radar frames
    // (preloaded at opacity 0) do not count.
    tilesBusy: function () {
      if (!map || !styleReady) return true;
      var hidden = {};
      for (var i = 0; i < frameRegistry.length; i++) if (!(frameRegistry[i].opacity > 0)) hidden[frameRegistry[i].sourceId] = true;
      var sources = map.getStyle().sources;
      for (var id in sources) if (!hidden[id] && map.getSource(id) && !map.isSourceLoaded(id)) return true;
      return false;
    },

    setProjection: function (p) {
      projection = p === 'globe' ? 'globe' : 'flat';
      if (styleReady && !swapInProgress) applyProjection();
      if (styleReady) fitMinZoom();
    },

    getProjection: function () { return projection; },

    setDayNight: function (on) {
      dayNight = !!on;
      if (styleReady && !swapInProgress) applyDayNight();
    },

    getDayNight: function () { return dayNight; },

    setGlow: function (value) {
      var g = percent(value);
      if (g === null) return;
      glow = g;
      if (styleReady && !swapInProgress) applyProjection();
    },

    getGlow: function () { return glow; },

    setNightDepth: function (value) {
      var d = percent(value);
      if (d === null) return;
      nightDepth = d;
      if (styleReady && map.getLayer('lv-night')) drawShade(WidgetEarth.subsolarPoint(skyDate()));
    },

    getNightDepth: function () { return nightDepth; },

    /** The Moon's distance from the Earth's centre, in Earth radii. */
    setMoonOrbit: function (value) {
      moonOrbit = WidgetEarth.moonOrbit(value);
      drawSpaceSoon();
    },

    /** The Moon's size, as a multiple of the real Moon's. */
    setMoonSize: function (value) {
      moonSize = WidgetEarth.moonSize(value);
      drawSpaceSoon();
    },

    /** How bright the Sun's light at the globe's edge, percent; 0 for none. */
    setRimGlow: function (value) {
      var d = percent(value);
      if (d === null) return;
      rimPercent = d;
      drawSpaceSoon();
    },

    /** How bright the lights of the towns at night, percent; 0 for none. */
    setNightLights: function (value) {
      var d = percent(value);
      if (d === null) return;
      nightLights = d;
      if (styleReady && !swapInProgress) applyLights();
    },

    /** How many points the lights get: those of a cell of full light. */
    setNightLightsDensity: function (value) {
      var d = lightsDensityOf(value);
      if (d === null || d === lightsDensity) return;
      lightsDensity = d;
      rebuildLights();
    },

    /** The lights' setting and Sun (test bench). */
    nightLightsState: function () {
      return { percent: nightLights, density: lightsDensity, sun: lights.sun.slice(), shown: !!(map && map.getLayer('lv-lights')), loaded: !!lights.vertices, points: lights.vertices ? lights.vertices.length / 3 : 0, fade: map ? lightsFade() : 1 };
    },

    /** Show the temperature tiles drawn by provider(z, x, y, signal) ->
        Promise of 256 x 256 RGBA pixels, at opacity 0..1; again with a new
        version when the data or the colors change. */
    setTempTiles: function (provider, version, opacity) {
      var same = tempEntry && tempEntry.version === version;
      tempEntry = { provider: provider, version: version, opacity: opacity };
      if (!styleReady || swapInProgress) return;   // restoreRuntimeStyle() adds it afterwards
      var src = map.getSource(TEMP_SOURCE);
      if (!src || !map.getLayer(TEMP_LAYER)) { addTempLayer(); return; }
      if (!same) src.setTiles(tempTiles());
      map.setPaintProperty(TEMP_LAYER, 'raster-opacity', opacity);
    },

    setTempOpacity: function (opacity) {
      if (!tempEntry) return;
      tempEntry.opacity = opacity;
      if (map.getLayer(TEMP_LAYER)) map.setPaintProperty(TEMP_LAYER, 'raster-opacity', opacity);
    },

    clearTemp: function () {
      tempEntry = null;
      setLines('temperature', false);
      if (map.getLayer(TEMP_LAYER)) map.removeLayer(TEMP_LAYER);
      if (map.getSource(TEMP_SOURCE)) map.removeSource(TEMP_SOURCE);
    },

    /** Coasts and borders over the color layers while at least one owner
        wants them. */
    setLines: setLines,
    setLinesShown: function (on) {
      linesShown = !!on;
      if (!swapInProgress) applyLines();
    },
    getLinesShown: function () { return linesShown; },
    /** The lines' width, a factor on their own (0.5 to 3). */
    setLinesWidth: function (f) {
      linesScale = linesScaleOf(f);
      if (!map) return;
      if (map.getLayer(LINES_HALO)) map.setPaintProperty(LINES_HALO, 'line-width', linesWidth(LINES_HALO_MARGIN));
      if (map.getLayer(LINES_LAYER)) map.setPaintProperty(LINES_LAYER, 'line-width', linesWidth(0));
    },
    /** The layer a weather layer of id goes right under, to be at its
        place in the stack (map.addLayer(layer, beforeFor(layer.id))). */
    beforeFor: beforeFor,
    /** A weather layer of the page's other scripts added at its place. */
    addLayer: function (layer) { addLayer(layer); },

    /** Credit Open-Meteo while the wind or the temperature shows. */
    setDataAttribution: function (on) {
      on = !!on;
      if (on === dataAttribution) return;
      dataAttribution = on;
      makeAttribution();
    },

    // The table-based wind layer (glue-wind-table.js), when the page has it.
    createWindLayer: function (source, openData, dem, options) {
      if (!WidgetWind.createTableWindLayer) return null;
      var Layer = WidgetWind.createTableWindLayer(maplibregl);
      // The particles kept off the names of the map.
      options = Object.assign({ labelBoxes: labelBoxes }, options);
      return new Layer(source, openData, dem, options);
    }
  };
  return adapter;
};
