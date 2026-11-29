// ==========================================================================
// Glue script 2e: the Earth as a whole on the MapLibre map. Where the Sun is
// overhead, the day and the night as Web Mercator tiles the page draws (the
// map lays them over the Earth, flat or globe), and the zoom at which the
// whole Earth fits in the map. Loadable under Node for tests.
// ==========================================================================
var WidgetEarth = (function () {
  'use strict';

  var RAD = Math.PI / 180, DEG = 180 / Math.PI;

  /** Share of the map's smaller side the globe takes at the widest zoom. */
  var GLOBE_FILL = 0.94;

  function wrap180(d) { return ((d + 540) % 360) - 180; }

  /** Where the Sun is overhead at that instant, { lat, lon } in degrees:
      declination from the NOAA solar position formulas, longitude from UTC
      time corrected by the equation of time. Accurate to a fraction of a
      degree. The same computation as the RadioGlobe plasmoid. */
  function subsolarPoint(date) {
    var t = (date.getTime() / 86400000 + 2440587.5 - 2451545) / 36525;
    var meanLongitude = (280.46646 + t * (36000.76983 + t * 0.0003032)) % 360;
    var meanAnomaly = (357.52911 + t * (35999.05029 - t * 0.0001537)) % 360;
    var eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t);
    var centre = Math.sin(meanAnomaly * RAD) * (1.914602 - t * (0.004817 + 0.000014 * t))
      + Math.sin(2 * meanAnomaly * RAD) * (0.019993 - 0.000101 * t)
      + Math.sin(3 * meanAnomaly * RAD) * 0.000289;
    var omega = 125.04 - 1934.136 * t;
    var apparentLongitude = meanLongitude + centre - 0.00569 - 0.00478 * Math.sin(omega * RAD);
    var meanObliquity = 23.439291 - t * (0.013004167 + t * (0.00000016667 - t * 0.000000502778));
    var obliquity = meanObliquity + 0.00256 * Math.cos(omega * RAD);
    var declination = Math.asin(Math.sin(obliquity * RAD) * Math.sin(apparentLongitude * RAD)) * DEG;
    var y = Math.pow(Math.tan(obliquity / 2 * RAD), 2);
    var equationOfTime = 4 * DEG * (
      y * Math.sin(2 * meanLongitude * RAD)
      - 2 * eccentricity * Math.sin(meanAnomaly * RAD)
      + 4 * eccentricity * y * Math.sin(meanAnomaly * RAD) * Math.cos(2 * meanLongitude * RAD)
      - 0.5 * y * y * Math.sin(4 * meanLongitude * RAD)
      - 1.25 * eccentricity * eccentricity * Math.sin(2 * meanAnomaly * RAD));   // minutes
    var utcHours = date.getUTCHours() + date.getUTCMinutes() / 60 + date.getUTCSeconds() / 3600;
    // Solar noon is at 12:00 UTC on the Greenwich meridian, minus the
    // equation of time; the Sun moves 15 degrees west per hour after that.
    return { lat: declination, lon: wrap180(-(utcHours - 12 + equationOfTime / 60) * 15) };
  }

  /** Height of the Sun above the horizon at (lat, lon), in degrees. */
  function sunAltitude(sun, lat, lon) {
    var s = Math.sin(lat * RAD) * Math.sin(sun.lat * RAD)
      + Math.cos(lat * RAD) * Math.cos(sun.lat * RAD) * Math.cos((lon - sun.lon) * RAD);
    return Math.asin(Math.max(-1, Math.min(1, s))) * DEG;
  }

  /** Degrees over which the night, and the day veil, fade in. */
  var TWILIGHT = 18;

  /** The day and the night for a Sun position as the RGBA pixels of one Web
      Mercator tile ({ z, x, y }, `size` pixels square), for the map to lay
      over the Earth. Over the night, black, fading in from the horizon to 18
      degrees below, where it is `depth` opaque (0..1); over the day, white,
      fading in the same way over the first 18 degrees above, up to
      `dayVeil`. The opacity grows as veils laid one over the other would:
      1 - (1 - depth)^share. */
  function shadeTile(sun, tile, size, depth, dayVeil) {
    var img = new Uint8ClampedArray(size * size * 4), n = Math.pow(2, tile.z);
    var sinD = Math.sin(sun.lat * RAD), cosD = Math.cos(sun.lat * RAD);
    var lnNight = Math.log(1 - Math.min(depth, 0.999)), lnDay = Math.log(1 - Math.min(dayVeil, 0.999));
    var cosH = new Float64Array(size), c;
    for (c = 0; c < size; c++) cosH[c] = Math.cos(((tile.x + (c + 0.5) / size) / n * 360 - 180 - sun.lon) * RAD);
    for (var r = 0; r < size; r++) {
      var lat = Math.atan(Math.sinh(Math.PI * (1 - 2 * (tile.y + (r + 0.5) / size) / n)));
      var a = Math.sin(lat) * sinD, b = Math.cos(lat) * cosD;
      for (c = 0; c < size; c++) {
        var h = Math.asin(Math.max(-1, Math.min(1, a + b * cosH[c]))) * DEG, k = (r * size + c) * 4;
        if (h < 0) {
          img[k + 3] = 255 * (1 - Math.exp(lnNight * Math.min(1, -h / TWILIGHT)));
        } else if (dayVeil > 0) {
          img[k] = img[k + 1] = img[k + 2] = 255;
          img[k + 3] = 255 * (1 - Math.exp(lnDay * Math.min(1, h / TWILIGHT)));
        }
      }
    }
    return img;
  }

  /** The same day and night for the chip, which draws them in one layer
      over the whole map instead of tiles made again at each move of the
      Sun: what its shader (NIGHT_FS) needs for a Sun position, { sun: [sin
      and cos of the Sun's latitude, its longitude in radians], ln: [ln(1 -
      depth), ln(1 - dayVeil)] } (a veil of 0 gives 0: none drawn). */
  function shadeUniforms(sun, depth, dayVeil) {
    return {
      sun: [Math.sin(sun.lat * RAD), Math.cos(sun.lat * RAD), sun.lon * RAD],
      ln: [Math.log(1 - Math.min(depth, 0.999)), Math.log(1 - Math.min(dayVeil, 0.999))]
    };
  }

  /** The color (premultiplied, 0..1) the chip gives the place at x, y in
      Mercator (0..1) with the uniforms u, and pole on the globe's polar
      caps (v_pole, 0 elsewhere). Line for line what NIGHT_FS does. */
  function shadeFrom(u, x, y, pole) {
    var lon = ((x - Math.floor(x)) * 2 - 1) * Math.PI;
    var lat = Math.atan(Math.sinh(Math.PI * (1 - 2 * y)));
    if (pole) lat += (Math.sign(lat) * Math.PI / 2 - lat) * Math.abs(pole);
    var s = Math.max(-1, Math.min(1, Math.sin(lat) * u.sun[0] + Math.cos(lat) * u.sun[1] * Math.cos(lon - u.sun[2])));
    var h = Math.asin(s) * DEG, a;
    if (h < 0) {
      a = 1 - Math.exp(u.ln[0] * Math.min(1, -h / TWILIGHT));
      return [0, 0, 0, a];
    }
    a = 1 - Math.exp(u.ln[1] * Math.min(1, h / TWILIGHT));
    return [a, a, a, a];
  }

  // For the mesh of the chip's layers (v_merc: Mercator 0..1, see
  // WidgetTemp.TempLayerGL.GLLayer).
  var NIGHT_FS = [
    '#version 300 es',
    'precision highp float;',
    'in vec2 v_merc;',
    'in float v_pole;',
    'out vec4 fragColor;',
    'const float PI = 3.141592653589793;',
    'uniform vec3 u_sun;',
    'uniform vec2 u_ln;',
    'void main() {',
    '  float lon = (fract(v_merc.x) * 2.0 - 1.0) * PI;',
    '  float lat = atan(sinh(PI * (1.0 - 2.0 * v_merc.y)));',
    // On the globe's polar caps, from the edge to the pole (fragLat).
    '  lat = mix(lat, sign(lat) * PI / 2.0, abs(v_pole));',
    '  float s = clamp(sin(lat) * u_sun.x + cos(lat) * u_sun.y * cos(lon - u_sun.z), -1.0, 1.0);',
    '  float h = degrees(asin(s));',
    '  if (h < 0.0) {',
    '    fragColor = vec4(0.0, 0.0, 0.0, 1.0 - exp(u_ln.x * min(1.0, -h / ' + TWILIGHT + '.0)));',
    '  } else {',
    '    fragColor = vec4(1.0 - exp(u_ln.y * min(1.0, h / ' + TWILIGHT + '.0)));',
    '  }',
    '}'
  ].join('\n');

  /** The lights of the towns on the night side, as points
      (vendor/night-lights.bin.gz, made by scripts/make_night_lights.py from
      NASA's Black Marble 2016, 3 km, a grid of `cols` columns): off while
      the Sun is above `on` degrees, full once it is below `full` (the sky
      dark), the dusk between; the picture's faint lights brought up
      (`gamma`) above its `floor`. Far out, `boost` times as bright as the
      picture. Gone as the map closes in: all of them while it spans
      fadeKm[1] km or more (a whole country), none from fadeKm[0] (half
      of France). `density`: the points a cell of full light gets, from
      density[0] to density[1], density[2] unless the widget says. */
  var NIGHT_LIGHTS = { on: -2, full: -10, gamma: 0.55, floor: 0.02, color: [1, 0.96, 0.82], cols: 13500, boost: 2, fadeKm: [500, 1000], density: [1, 6, 3], minGain: 0.1 };

  /** How bright a light of value v (0..1, the picture's) shows with the
      Sun h degrees above the horizon, 0..1. Line for line what the vertex
      shader (NIGHT_LIGHTS_VS) does. */
  function nightLight(v, h) {
    var L = NIGHT_LIGHTS;
    var t = Math.max(0, Math.min(1, (L.on - h) / (L.on - L.full)));
    var dusk = t * t * (3 - 2 * t);
    return Math.pow(Math.max(v - L.floor, 0) / (1 - L.floor), L.gamma) * dusk;
  }

  /** A number from 0 to 1 for the integer n, the same every time. */
  function hash01(n) {
    n = Math.imul(n ^ (n >>> 16), 0x45d9f3b);
    n = Math.imul(n ^ (n >>> 16), 0x45d9f3b);
    return ((n ^ (n >>> 16)) >>> 0) / 4294967296;
  }

  /** The lit cells of the lights file (gzip already undone): { cols,
      rows, count, row, col, value, chance }, chance being the points a
      cell of each brightness (0..255) gets at density 1, from the file's
      floor and power. */
  function decodeNightLights(buffer) {
    var b = new Uint8Array(buffer);
    if (b.length < 14 || String.fromCharCode(b[0], b[1], b[2], b[3]) !== 'AWN2') throw new Error('not a night lights file');
    var cols = b[4] | b[5] << 8, rows = b[6] | b[7] << 8, count = (b[8] | b[9] << 8 | b[10] << 16 | b[11] << 24) >>> 0;
    var floorV = b[12], power = b[13] / 100, pos = 14;
    function varint() {
      var v = 0, shift = 1, c;
      do { c = b[pos++]; v += (c & 0x7f) * shift; shift *= 128; } while (c & 0x80);
      return v;
    }
    var row = new Uint16Array(count), col = new Uint16Array(count), value = new Uint8Array(count), r = 0, c = 0;
    for (var i = 0; i < count; i++) {
      var dr = varint();
      if (dr) c = 0;
      r += dr;
      c += varint();
      row[i] = r; col[i] = c; value[i] = b[pos++];
    }
    var chance = new Float32Array(256);
    for (var v = floorV + 1; v < 256; v++) chance[v] = Math.pow((v - floorV) / (255 - floorV), power);
    return { cols: cols, rows: rows, count: count, row: row, col: col, value: value, chance: chance };
  }

  var MERC_LAT = 85.0511;
  /** The points of the lit cells d at `density`: Mercator x, y (0..1, as
      MapLibre's) and the brightness (0..1) of each, three floats a point.
      A cell gets density * chance points on average, each somewhere in the
      cell; the same ones every time, and more density only adds points.
      Past 85 degrees on the map's edge. */
  function nightLightsVertices(d, density) {
    var D = Math.min(15, Math.max(0, density > 0 ? density : NIGHT_LIGHTS.density[2]));
    // Mercator y of the top of each row of the grid.
    var edge = new Float64Array(d.rows + 1);
    for (var r = 0; r <= d.rows; r++) {
      var la = Math.max(-MERC_LAT, Math.min(MERC_LAT, 90 - r / d.rows * 180)) * RAD;
      edge[r] = (1 - Math.log(Math.tan(Math.PI / 4 + la / 2)) / Math.PI) / 2;
    }
    // The points of each cell, worked out once for both passes (at most
    // 15, so a byte).
    var counts = new Uint8Array(d.count), total = 0, i, j;
    for (i = 0; i < d.count; i++) {
      var e = D * d.chance[d.value[i]], m = Math.floor(e);
      total += counts[i] = hash01(16 * i) < e - m ? m + 1 : m;
    }
    var out = new Float32Array(total * 3), k = 0;
    for (i = 0; i < d.count; i++) {
      var n = counts[i], rr = d.row[i], cc = d.col[i], v = d.value[i] / 255;
      for (j = 0; j < n; j++) {
        var key = 3 * (16 * i + j);
        out[k++] = (cc + hash01(key + 1)) / d.cols;
        out[k++] = edge[rr] + hash01(key + 2) * (edge[rr + 1] - edge[rr]);
        out[k++] = v;
      }
    }
    return out;
  }

  /** The points at zoom z and `density`, on a globe whose middle is at
      latitude globeLat (null on the flat map): their size in CSS px (1.5 far
      out, a little larger than their cell closer in, 4 at most), the share
      of them drawn (`keep`, 0..1) and how much of their light each gives
      (far out, where many share a pixel, together what their cell would
      give, `boost` times, whatever the density; full once they stand
      apart). Never less than `minGain` a point: the screen's 256 levels
      would round fainter ones to nothing, so far out fewer points are
      drawn, each brighter. MapLibre's globe keeps its size on screen as
      its middle goes north while the zoom goes down (the globe is
      512 * 2^z / cos(globeLat) px around): its cells are as large as
      that says. */
  function nightLightsLook(z, density, globeLat) {
    var L = NIGHT_LIGHTS, D = density > 0 ? density : L.density[2];
    var around = globeLat == null ? 1 : 1 / Math.cos(Math.min(MERC_LAT, Math.abs(globeLat)) * RAD);
    var cell = 512 * Math.pow(2, z) * around / L.cols;
    var size = Math.max(1.5, Math.min(4, cell * 1.2));
    var gain = Math.min(1, L.boost * cell * cell / (size * size * D));
    var keep = Math.min(1, gain / L.minGain);
    return { size: size, gain: gain / keep, keep: keep };
  }

  /** The ground across a map widthPx wide at zoom z, its middle at
      latitude lat, in km (MapLibre's 512 px tiles). The globe's middle
      goes up to the pole, but MapLibre sizes it as if at 85 degrees past
      them: so does this, or the ground would shrink to nothing there. */
  function viewWidthKm(widthPx, z, lat) {
    var la = Math.min(MERC_LAT, Math.abs(lat));
    return widthPx * 40075.0167 * Math.cos(la * RAD) / (512 * Math.pow(2, z));
  }

  /** How much of the lights shows on a map viewKm across, 0..1. */
  function nightLightsFade(viewKm) {
    var k = NIGHT_LIGHTS.fadeKm, t = Math.max(0, Math.min(1, (viewKm - k[0]) / (k[1] - k[0])));
    return t * t * (3 - 2 * t);
  }

  /** A number as GLSL reads a float (with its point). */
  function glslFloat(x) { return x.toFixed(4); }

  // The shaders of the lights, drawn as points by the chip: the vertex
  // shader goes after MapLibre's prelude for the projection (flat or
  // globe), a_pos is Mercator x, y and the brightness.
  var NIGHT_LIGHTS_VS = (function () {
    var L = NIGHT_LIGHTS;
    return [
      // MapLibre's prelude has its own PI.
      'const float LV_PI = 3.141592653589793;',
      'in vec3 a_pos;',
      'uniform float u_shift;',
      'uniform vec3 u_sun;',
      'uniform float u_opacity;',
      'uniform float u_size;',
      'uniform float u_gain;',
      'uniform float u_keep;',
      'out float v_a;',
      'void main() {',
      // The share of the points drawn far out, the same ones every time.
      '  uint n = uint(gl_VertexID);',
      '  n = (n ^ (n >> 16u)) * 0x45d9f3bu;',
      '  n = (n ^ (n >> 16u)) * 0x45d9f3bu;',
      '  n = n ^ (n >> 16u);',
      '  float kept = float(n) / 4294967296.0 < u_keep ? 1.0 : 0.0;',
      '  float lat = atan(sinh(LV_PI * (1.0 - 2.0 * a_pos.y)));',
      '  float lon = (a_pos.x - 0.5) * 2.0 * LV_PI;',
      '  vec3 p = vec3(sin(lon) * cos(lat), sin(lat), cos(lon) * cos(lat));',
      '  float h = degrees(asin(clamp(dot(p, u_sun), -1.0, 1.0)));',
      '  float t = clamp((' + glslFloat(L.on) + ' - h) / (' + glslFloat(L.on) + ' - (' + glslFloat(L.full) + ')), 0.0, 1.0);',
      '  float dusk = t * t * (3.0 - 2.0 * t);',
      '  float b = pow(max(a_pos.z - ' + glslFloat(L.floor) + ', 0.0) / (1.0 - ' + glslFloat(L.floor) + '), ' + glslFloat(L.gamma) + ');',
      '  v_a = b * dusk * u_opacity * u_gain * kept;',
      '  gl_Position = projectTile(vec2(a_pos.x + u_shift, a_pos.y), vec2(0.0));',
      '  gl_PointSize = u_size;',
      // Off: out of the picture, nothing to draw.
      '  if (v_a <= 0.0) gl_Position = vec4(2.0, 2.0, 2.0, 1.0);',
      '}'
    ].join('\n');
  })();
  var NIGHT_LIGHTS_FS = [
    '#version 300 es',
    'precision highp float;',
    'in float v_a;',
    'out vec4 fragColor;',
    'void main() {',
    '  vec2 d = gl_PointCoord * 2.0 - 1.0;',
    '  float r = dot(d, d);',
    '  if (r > 1.0) discard;',
    '  float a = v_a * (1.0 - r * r);',
    '  fragColor = vec4(vec3(' + NIGHT_LIGHTS.color.map(glslFloat).join(', ') + ') * a, a);',
    '}'
  ].join('\n');

  /** MapLibre light position [radial, azimuthal, polar] (anchor 'map') that
      lights the globe's atmosphere from the Sun. MapLibre makes it the
      direction (sin az sin p, -cos az sin p, -cos p) in its globe frame,
      where a place is (sin lon cos lat, sin lat, cos lon cos lat). */
  function sunLightPosition(sun) {
    var x = Math.sin(sun.lon * RAD) * Math.cos(sun.lat * RAD), y = Math.sin(sun.lat * RAD);
    var z = Math.cos(sun.lon * RAD) * Math.cos(sun.lat * RAD);
    return [1, Math.atan2(x, -y) * DEG, Math.acos(Math.max(-1, Math.min(1, -z))) * DEG];
  }

  /** MapLibre's camera stands this many map heights from the point in the
      middle of the map (its 36.87 degree field of view). */
  var CAMERA = 1.5;

  /** Radius in px of the globe as seen on a map `height` px high, at a
      MapLibre globe zoom: the globe's radius is 512 2^zoom / 2 pi, and the
      camera's perspective shows less than half of it. */
  function globeApparentRadius(zoom, height) {
    var R = 512 * Math.pow(2, zoom) / (2 * Math.PI), c = CAMERA * height;
    return c * R / Math.sqrt(c * c + 2 * c * R);
  }

  /** The widest MapLibre zoom (512 px world at zoom 0) that still shows the
      whole Earth: flat, the world fills the height of the map; globe, the
      globe as seen takes GLOBE_FILL of the smaller side. On the globe,
      MapLibre holds its minimum zoom against the globe's size, whatever the
      latitude in view. null while the map has no size. */
  function wholeEarthZoom(projection, width, height) {
    if (!(width > 0 && height > 0)) return null;
    if (projection !== 'globe') return Math.log2(height / 512);
    // globeApparentRadius solved for the globe's radius
    var a = GLOBE_FILL * Math.min(width, height) / 2, c = CAMERA * height;
    var R = (a * a + a * Math.sqrt(a * a + c * c)) / c;
    return Math.log2(2 * Math.PI * R / 512);
  }

  /** The coasts and land borders of vendor/coast-borders.bin (made by
      scripts/make_coast_lines.py) as GeoJSON lines, properties.kind 'coast'
      or 'border'. Points come as zigzag varint deltas in thousandths of a
      degree: 650 KB for what takes 5 MB as GeoJSON. */
  function decodeLines(buffer) {
    var b = new Uint8Array(buffer), pos = 0;
    if (b.length < 5 || String.fromCharCode(b[0], b[1], b[2], b[3]) !== 'AWL1') throw new Error('not a lines file');
    pos = 4;
    function varint() {
      var v = 0, shift = 1, c;
      do { c = b[pos++]; v += (c & 0x7f) * shift; shift *= 128; } while (c & 0x80);
      return v;
    }
    function zigzag() { var v = varint(); return v % 2 ? -(v + 1) / 2 : v / 2; }
    var count = varint(), features = new Array(count);
    for (var i = 0; i < count; i++) {
      var kind = b[pos++] ? 'border' : 'coast';
      var n = varint(), coords = new Array(n), x = 0, y = 0;
      for (var j = 0; j < n; j++) {
        x += zigzag(); y += zigzag();
        coords[j] = [x / 1000, y / 1000];
      }
      features[i] = { type: 'Feature', properties: { kind: kind }, geometry: { type: 'LineString', coordinates: coords } };
    }
    return { type: 'FeatureCollection', features: features };
  }

  // ---- Space around the globe: the stars, the Sun and the Moon ----

  function julianDay(date) { return date.getTime() / 86400000 + 2440587.5; }

  /** Greenwich mean sidereal time at that instant, in degrees (Meeus 12.4):
      how far the sky has turned over Greenwich. */
  function gmst(date) {
    var d = julianDay(date) - 2451545, t = d / 36525;
    var g = 280.46061837 + 360.98564736629 * d + t * t * (0.000387933 - t / 38710000);
    return ((g % 360) + 360) % 360;
  }

  /** Where the Moon is overhead at that instant, { lat, lon } in degrees,
      seen from the Earth's centre: the low precision series of the
      Astronomical Almanac, good to a few tenths of a degree. */
  function sublunarPoint(date) {
    var t = (julianDay(date) - 2451545) / 36525;
    function s(a, b) { return Math.sin((a + b * t) * RAD); }
    var lambda = 218.32 + 481267.881 * t + 6.29 * s(135.0, 477198.87) - 1.27 * s(259.3, -413335.36)
      + 0.66 * s(235.7, 890534.22) + 0.21 * s(269.9, 954397.74) - 0.19 * s(357.5, 35999.05)
      - 0.11 * s(186.5, 966404.03);
    var beta = 5.13 * s(93.3, 483202.02) + 0.28 * s(228.2, 960400.89) - 0.28 * s(318.3, 6003.15)
      - 0.17 * s(217.6, -407332.21);
    var eps = (23.439 - 0.0130 * t) * RAD, l = lambda * RAD, b = beta * RAD;
    var x = Math.cos(b) * Math.cos(l);
    var y = Math.cos(eps) * Math.cos(b) * Math.sin(l) - Math.sin(eps) * Math.sin(b);
    var z = Math.sin(eps) * Math.cos(b) * Math.sin(l) + Math.cos(eps) * Math.sin(b);
    var ra = Math.atan2(y, x) * DEG, dec = Math.asin(Math.max(-1, Math.min(1, z))) * DEG;
    return { lat: dec, lon: wrap180(ra - gmst(date)) };
  }

  /** A place, or a direction from the Earth's centre, in MapLibre's globe
      frame: (sin lon cos lat, sin lat, cos lon cos lat). */
  function placeVector(lat, lon) {
    var c = Math.cos(lat * RAD);
    return [Math.sin(lon * RAD) * c, Math.sin(lat * RAD), Math.cos(lon * RAD) * c];
  }

  function dot(a, b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }

  /** Share of the Moon's disc the Sun lights, 0 (new) to 1 (full), from the
      points under each: the phase angle taken as 180 degrees minus their
      separation (the Sun is 400 times further). */
  function moonPhase(sun, moon) {
    return (1 - dot(placeVector(sun.lat, sun.lon), placeVector(moon.lat, moon.lon))) / 2;
  }

  /** The axes of MapLibre's camera over the globe, centred on (lat, lon),
      turned by `bearing` and tilted by `pitch` (degrees): fwd looks into
      the screen, right and up along it. Directions only: the stars, the Sun
      and the Moon are far enough for the camera's place not to matter. */
  function camera(lat, lon, bearing, pitch) {
    var c = placeVector(lat, lon);
    var east = [Math.cos(lon * RAD), 0, -Math.sin(lon * RAD)];
    var north = [-Math.sin(lat * RAD) * Math.sin(lon * RAD), Math.cos(lat * RAD), -Math.sin(lat * RAD) * Math.cos(lon * RAD)];
    var cb = Math.cos(bearing * RAD), sb = Math.sin(bearing * RAD);
    var cp = Math.cos(pitch * RAD), sp = Math.sin(pitch * RAD);
    var up0 = [], right = [], fwd = [], up = [];
    for (var i = 0; i < 3; i++) {
      up0[i] = north[i] * cb + east[i] * sb;
      right[i] = east[i] * cb - north[i] * sb;
      fwd[i] = -c[i] * cp + up0[i] * sp;
      up[i] = up0[i] * cp + c[i] * sp;
    }
    return { fwd: fwd, right: right, up: up };
  }

  /** Screen offset in px from the middle of the map of a direction `v`, for
      a camera of focal length `f` px; null when it is behind the camera. */
  function projectDir(cam, v, f) {
    var z = dot(v, cam.fwd);
    if (z <= 1e-6) return null;
    return { x: f * dot(v, cam.right) / z, y: -f * dot(v, cam.up) / z };
  }

  /** The Earth's radius in px from its edge on screen (`edge` px from the
      middle) for a camera of focal length `f` px standing f past the
      surface point in the middle, as MapLibre's does: edge = f R /
      sqrt(f^2 + 2 f R), solved for R. */
  function earthRadiusPx(edge, f) {
    return (edge * edge + edge * Math.sqrt(edge * edge + f * f)) / f;
  }

  /** Where the camera stands, px from the Earth's centre in the globe
      frame: f back from the surface point in the middle (`centre`, a
      placeVector), along the camera's forward axis. */
  function cameraPosition(cam, centre, earthR, f) {
    return [0, 1, 2].map(function (i) { return centre[i] * earthR - cam.fwd[i] * f; });
  }

  /** A point of space (px from the Earth's centre, globe frame) on screen:
      { x, y } px from the middle of the map, `dist` from the camera, `z`
      its depth; null behind the camera or too close to it. */
  function projectPoint(cam, pos, p, f) {
    var d = [p[0] - pos[0], p[1] - pos[1], p[2] - pos[2]], z = dot(d, cam.fwd);
    if (z <= f * 0.05) return null;
    return { x: f * dot(d, cam.right) / z, y: -f * dot(d, cam.up) / z, z: z, dist: Math.hypot(d[0], d[1], d[2]) };
  }

  /** How the camera (frame `cam`, at `pos`) sees a body at `p` (both px
      from the Earth's centre, globe frame): fwd along the line from the
      camera to it, right and up the screen's, squared to that line. Lit
      along that line by the Sun of the scene, the Moon shows the same
      light as the globe beside it. */
  function moonView(cam, pos, p) {
    var d = [p[0] - pos[0], p[1] - pos[1], p[2] - pos[2]], dl = Math.hypot(d[0], d[1], d[2]);
    var fwd = [d[0] / dl, d[1] / dl, d[2] / dl];
    function square(a, b) {   // a, less its share along fwd and b, as a unit
      var ka = dot(a, fwd), kb = b ? dot(a, b) : 0;
      var r = [0, 1, 2].map(function (i) { return a[i] - ka * fwd[i] - (b ? kb * b[i] : 0); });
      var l = Math.hypot(r[0], r[1], r[2]);
      return [r[0] / l, r[1] / l, r[2] / l];
    }
    var right = square(cam.right, null);
    return { fwd: fwd, right: right, up: square(cam.up, right) };
  }

  /** The Moon around the globe, in Earth radii. By default it is drawn
      close (MOON_DRAWN_ORBIT from the centre, 0.2 across) so that it stays
      in the camera's view; the user can take it out to its real mean
      distance and size it from as drawn up to ten times the real Moon. */
  var MOON_DRAWN_ORBIT = 1.45, MOON_REAL_ORBIT = 384400 / 6371;
  var MOON_REAL_SIZE = 3474.8 / 6371, MOON_DRAWN_SIZE = 0.2 / MOON_REAL_SIZE, MOON_MAX_SIZE = 10;

  /** A setting (a number or a string) read between lo and hi; lo, as
      drawn, when it is missing or unreadable. */
  function moonSetting(v, lo, hi) {
    var x = v === null || v === undefined || v === '' ? NaN : Number(v);
    return isFinite(x) ? Math.max(lo, Math.min(hi, x)) : lo;
  }
  /** The Moon's distance from the Earth's centre, in Earth radii. */
  function moonOrbit(v) { return moonSetting(v, MOON_DRAWN_ORBIT, MOON_REAL_ORBIT); }
  /** The Moon's size, as a multiple of the real Moon's. */
  function moonSize(v) { return moonSetting(v, MOON_DRAWN_SIZE, MOON_MAX_SIZE); }

  /** The Moon's diameter in Earth radii for a size (moonSize) on an orbit
      (moonOrbit): its near side keeps a tenth of the gap to the surface,
      so a big Moon on a small orbit never reaches into the globe. */
  function moonDiameter(size, orbit) {
    return Math.min(size * MOON_REAL_SIZE, 1.8 * (orbit - 1));
  }

  /** The Moon as RGBA pixels into `out` (`size` px square, the disc
      `radPx` px across from the middle): its texture `tex` ({ width,
      height, data }, equirectangular, longitude 0 in the middle) on a ball
      seen along cam.fwd, lit by the Sun (direction `sunDir`), its near side
      turned to the Earth (it is at `moonDir` from it) with its north up
      the Earth's axis; `alpha` (0..1) fades it all. The night side keeps a
      little earthshine. */
  function renderMoon(out, size, radPx, cam, moonDir, sunDir, tex, alpha) {
    var xm = [-moonDir[0], -moonDir[1], -moonDir[2]];
    var zm = [-xm[1] * xm[0], 1 - xm[1] * xm[1], -xm[1] * xm[2]];   // the Earth's axis, square to xm
    var zl = Math.hypot(zm[0], zm[1], zm[2]) || 1;
    zm = [zm[0] / zl, zm[1] / zl, zm[2] / zl];
    var ym = [zm[1] * xm[2] - zm[2] * xm[1], zm[2] * xm[0] - zm[0] * xm[2], zm[0] * xm[1] - zm[1] * xm[0]];
    var F = cam.fwd, R = cam.right, U = cam.up, tw = tex.width, th = tex.height, td = tex.data;
    var half = size / 2, n = [0, 0, 0];
    for (var j = 0; j < size; j++) {
      var v = -(j + 0.5 - half) / radPx;
      for (var i = 0; i < size; i++) {
        var u = (i + 0.5 - half) / radPx, q = u * u + v * v, k = (j * size + i) * 4;
        // A pixel wide soft edge.
        var edge = Math.max(0, Math.min(1, (1 - Math.sqrt(q)) * radPx + 0.5));
        if (edge <= 0) { out[k + 3] = 0; continue; }
        var w = Math.sqrt(Math.max(0, 1 - q));
        for (var a = 0; a < 3; a++) n[a] = u * R[a] + v * U[a] - w * F[a];
        var lon = Math.atan2(dot(n, ym), dot(n, xm)), lat = Math.asin(Math.max(-1, Math.min(1, dot(n, zm))));
        var tx = Math.min(tw - 1, Math.floor((lon / (2 * Math.PI) + 0.5) * tw));
        var ty = Math.min(th - 1, Math.floor((0.5 - lat / Math.PI) * th));
        var t = (ty * tw + tx) * 4, light = 0.05 + 1.05 * Math.max(0, dot(n, sunDir));
        out[k] = td[t] * light; out[k + 1] = td[t + 1] * light; out[k + 2] = td[t + 2] * light;
        out[k + 3] = 255 * edge * alpha;
      }
    }
  }

  /** `count` stars spread evenly over the sky, the same for the same seed:
      right ascension and declination in degrees, then a brightness from 0
      to 1, with many more faint stars than bright ones. */
  function starField(count, seed) {
    var a = seed >>> 0;
    function rand() {   // mulberry32
      a = (a + 0x6D2B79F5) >>> 0;
      var r = Math.imul(a ^ (a >>> 15), 1 | a);
      r = (r + Math.imul(r ^ (r >>> 7), 61 | r)) ^ r;
      return ((r ^ (r >>> 14)) >>> 0) / 4294967296;
    }
    var out = new Float64Array(count * 3);
    for (var i = 0; i < count; i++) {
      out[i * 3] = rand() * 360;
      out[i * 3 + 1] = Math.asin(2 * rand() - 1) * DEG;
      out[i * 3 + 2] = Math.pow(rand(), 5);
    }
    return out;
  }

  // ---- City names over the color layers (vendor/places.json.gz) ----

  /** Which of the place file's languages (`langs`: its codes, "de", "zh-TW"...)
      the system locale ("bg-BG", "pt_BR", "zh-Hant-TW") names its cities in:
      the index, or -1 where it has none (the file's default names then). */
  function cityLanguage(locale, langs) {
    var parts = String(locale || '').toLowerCase().replace(/_/g, '-').split('-');
    var want = parts[0];
    if (!want) return -1;
    if (want === 'zh') {
      for (var i = 1; i < parts.length; i++) {
        if (parts[i] === 'hant' || parts[i] === 'tw' || parts[i] === 'hk' || parts[i] === 'mo') want = 'zh-tw';
      }
    }
    for (var j = 0; j < langs.length; j++) if (String(langs[j]).toLowerCase() === want) return j;
    return -1;
  }

  /** Where the names of places go on a w x h px screen, most important first.
      items[i] = { x, y, tw, th }: a place's dot, and the size of its name.
      The name goes right of the dot, else left of it, above or below, where
      it keeps `gap` px of air from the screen's edges, from the names placed
      before it and from their dots. A place with no room is left out, its dot
      too. Returns [{ i, x, y }]: the item, and the top left of its name. */
  /** Latitude and longitude (degrees) of a unit vector of placeVector's frame. */
  function vectorLatLon(v) {
    return { lat: Math.asin(Math.max(-1, Math.min(1, v[1]))) * DEG, lon: Math.atan2(v[0], v[2]) * DEG };
  }

  /** How far (m, on the ground) from the camera's point the names of the
      globe are kept: as far as `share` of the globe's radius on screen.
      Seen from D Earth radii (limb = 1 / D), a place an angle a from the
      camera's point is sin(a) / (D - cos(a)) from the middle, and the edge
      1 / sqrt(D^2 - 1): the last tens of degrees are crushed into the last
      few percent of the radius, where the names would be piled up. */
  function nameEdgeRadius(limb, share) {
    var D = 1 / Math.max(1e-6, Math.min(0.999999, limb));
    var horizon = Math.acos(1 / D), want = share / Math.sqrt(D * D - 1);
    var lo = 0, hi = horizon;
    for (var i = 0; i < 50; i++) {
      var a = (lo + hi) / 2;
      if (Math.sin(a) / (D - Math.cos(a)) < want) lo = a; else hi = a;
    }
    return (lo + hi) / 2 * 6371008.8;
  }

  /** A layer's filter with the names farther than `radius` m from `lonLat`
      left out (MapLibre's `distance`), and the layer's own filter back
      from it. */
  function isEdgeClause(f) {
    return Array.isArray(f) && f[0] === '<' && Array.isArray(f[1]) && f[1][0] === 'distance';
  }
  function unwrapEdgeFilter(f) {
    while (true) {
      if (isEdgeClause(f)) return undefined;
      if (Array.isArray(f) && f[0] === 'all' && f.length === 3 && isEdgeClause(f[2])) { f = f[1]; continue; }
      return f;
    }
  }
  function edgeFilter(own, lonLat, radius) {
    own = unwrapEdgeFilter(own);
    var clause = ['<', ['distance', { type: 'Point', coordinates: [lonLat[0], lonLat[1]] }], radius];
    return own === undefined || own === null ? clause : ['all', own, clause];
  }

  /** The opacity of names fading toward the edge of the globe: whole
      within `inner` m of `lonLat`, none at `outer` m (MapLibre's
      `distance`). */
  function edgeFade(lonLat, inner, outer) {
    return ['interpolate', ['linear'], ['distance', { type: 'Point', coordinates: [lonLat[0], lonLat[1]] }], inner, 1, outer, 0];
  }

  /** A layer's own text opacity times a fade: a number times it, a zoom
      curve with each stop times it (the zoom must stay on top), the fade
      alone without one; one driven by the data already as it is. */
  function fadeOpacity(own, fade) {
    if (!fade) return own;
    if (own === undefined || own === null || own === 1) return fade;
    if (typeof own === 'number') return ['*', own, fade];
    var times = function (v) { return typeof v === 'number' ? ['*', v, fade] : null; };
    var out, i;
    if (Array.isArray(own) && /^interpolate/.test(own[0]) && Array.isArray(own[2]) && own[2][0] === 'zoom') {
      out = own.slice(0, 3);
      for (i = 3; i + 1 < own.length; i += 2) { var v = times(own[i + 1]); if (!v) return own; out.push(own[i], v); }
      return out;
    }
    if (Array.isArray(own) && own[0] === 'step' && Array.isArray(own[1]) && own[1][0] === 'zoom') {
      var first = times(own[2]);
      if (!first) return own;
      out = [own[0], own[1], first];
      for (i = 3; i + 1 < own.length; i += 2) { var w = times(own[i + 1]); if (!w) return own; out.push(own[i], w); }
      return out;
    }
    return own;
  }

  /** A layout value of a style at a zoom: a number, zoom stops, or an
      `interpolate` (taken as linear) or `step` on the zoom; `fallback` for
      anything else (data driven). */
  function zoomValue(v, zoom, fallback) {
    if (typeof v === 'number') return v;
    var pairs = null, step = false, i;
    if (v && Array.isArray(v.stops)) {
      pairs = v.stops;
    } else if (Array.isArray(v) && (v[0] === 'interpolate' || v[0] === 'interpolate-hcl' || v[0] === 'interpolate-lab') &&
               Array.isArray(v[2]) && v[2][0] === 'zoom') {
      pairs = [];
      for (i = 3; i + 1 < v.length; i += 2) pairs.push([v[i], v[i + 1]]);
    } else if (Array.isArray(v) && v[0] === 'step' && Array.isArray(v[1]) && v[1][0] === 'zoom') {
      step = true;
      pairs = [[-Infinity, v[2]]];
      for (i = 3; i + 1 < v.length; i += 2) pairs.push([v[i], v[i + 1]]);
    }
    if (!pairs || !pairs.length) return fallback;
    for (i = 0; i < pairs.length; i++) if (typeof pairs[i][1] !== 'number') return fallback;
    if (zoom <= pairs[0][0]) return pairs[0][1];
    for (i = 1; i < pairs.length; i++) {
      if (zoom < pairs[i][0]) {
        if (step) return pairs[i - 1][1];
        var a = pairs[i - 1], b = pairs[i], t = (zoom - a[0]) / (b[0] - a[0]);
        return a[1] + t * (b[1] - a[1]);
      }
    }
    return pairs[pairs.length - 1][1];
  }

  /** The box a name takes on screen, { x0, y0, x1, y1 } px: its point
      (x, y), its text `textWidth` px wide on one line, and its layout
      (size px, anchor, offset in ems, maxWidth in ems, variable anchors
      with their radial offset in ems, the first one taken). Broken on as
      many lines as its max width asks, 1.2 em each, as MapLibre does. */
  function labelBox(lay, x, y, textWidth) {
    var s = lay.size || 14, maxW = (lay.maxWidth || 10) * s;
    var lines = Math.max(1, Math.ceil(textWidth / maxW));
    var w = Math.min(textWidth, maxW), h = lines * s * 1.2;
    var anchor = lay.anchor || 'center', dx = 0, dy = 0;
    if (Array.isArray(lay.variable) && lay.variable.length) {
      anchor = lay.variable[0];
      var r = (lay.radial || 0) * s;
      if (/top/.test(anchor)) dy = r; else if (/bottom/.test(anchor)) dy = -r;
      if (/left/.test(anchor)) dx = r; else if (/right/.test(anchor)) dx = -r;
    } else if (Array.isArray(lay.offset)) {
      dx = (lay.offset[0] || 0) * s; dy = (lay.offset[1] || 0) * s;
    }
    var cx = x + dx, cy = y + dy;
    if (/left/.test(anchor)) cx += w / 2; else if (/right/.test(anchor)) cx -= w / 2;
    if (/top/.test(anchor)) cy += h / 2; else if (/bottom/.test(anchor)) cy -= h / 2;
    return { x0: cx - w / 2, y0: cy - h / 2, x1: cx + w / 2, y1: cy + h / 2 };
  }

  function layoutLabels(items, w, h, gap) {
    var boxes = [], out = [], DOT = 3;
    function free(x0, y0, x1, y1) {
      if (x0 < 0 || y0 < 0 || x1 > w || y1 > h) return false;
      for (var k = 0; k < boxes.length; k++) {
        var b = boxes[k];
        if (x0 < b[2] + gap && x1 > b[0] - gap && y0 < b[3] + gap && y1 > b[1] - gap) return false;
      }
      return true;
    }
    for (var i = 0; i < items.length; i++) {
      var it = items[i], dot = [it.x - DOT, it.y - DOT, it.x + DOT, it.y + DOT];
      if (!free(dot[0], dot[1], dot[2], dot[3])) continue;
      var d = DOT + 2, cands = [
        [it.x + d, it.y - it.th / 2], [it.x - d - it.tw, it.y - it.th / 2],
        [it.x - it.tw / 2, it.y - d - it.th], [it.x - it.tw / 2, it.y + d]
      ];
      for (var j = 0; j < cands.length; j++) {
        var c = cands[j];
        if (free(c[0], c[1], c[0] + it.tw, c[1] + it.th)) {
          boxes.push(dot, [c[0], c[1], c[0] + it.tw, c[1] + it.th]);
          out.push({ i: i, x: c[0], y: c[1] });
          break;
        }
      }
    }
    return out;
  }

  return {
    cityLanguage: cityLanguage, layoutLabels: layoutLabels, zoomValue: zoomValue, labelBox: labelBox,
    vectorLatLon: vectorLatLon, nameEdgeRadius: nameEdgeRadius, edgeFilter: edgeFilter, unwrapEdgeFilter: unwrapEdgeFilter,
    edgeFade: edgeFade, fadeOpacity: fadeOpacity,
    gmst: gmst, sublunarPoint: sublunarPoint, placeVector: placeVector, moonPhase: moonPhase,
    camera: camera, projectDir: projectDir, earthRadiusPx: earthRadiusPx,
    cameraPosition: cameraPosition, projectPoint: projectPoint, moonView: moonView, renderMoon: renderMoon,
    moonOrbit: moonOrbit, moonSize: moonSize, moonDiameter: moonDiameter,
    MOON_DRAWN_ORBIT: MOON_DRAWN_ORBIT, MOON_REAL_ORBIT: MOON_REAL_ORBIT, MOON_REAL_SIZE: MOON_REAL_SIZE, dot: dot, starField: starField, CAMERA: CAMERA,
    decodeLines: decodeLines,
    GLOBE_FILL: GLOBE_FILL, subsolarPoint: subsolarPoint, sunAltitude: sunAltitude,
    shadeTile: shadeTile, shadeUniforms: shadeUniforms, shadeFrom: shadeFrom, NIGHT_FS: NIGHT_FS, sunLightPosition: sunLightPosition,
    NIGHT_LIGHTS: NIGHT_LIGHTS, nightLight: nightLight, NIGHT_LIGHTS_VS: NIGHT_LIGHTS_VS, NIGHT_LIGHTS_FS: NIGHT_LIGHTS_FS, glslFloat: glslFloat,
    decodeNightLights: decodeNightLights, nightLightsVertices: nightLightsVertices, nightLightsLook: nightLightsLook,
    viewWidthKm: viewWidthKm, nightLightsFade: nightLightsFade,
    globeApparentRadius: globeApparentRadius, wholeEarthZoom: wholeEarthZoom
  };
})();

if (typeof module !== 'undefined' && module.exports) { module.exports = WidgetEarth; }
