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

// === WEBCAMS (glue-webcams.js; MapLibre page, after the controls) ===
// The webcam button, under the day and night one, shows the webcams on the
// map: those of vendor/webcams.json.gz (OpenStreetMap's contact:webcam that
// give a picture or an MJPEG stream, scripts/make_webcams.py) and the
// user's own, added with a right click on the map. Close ones are grouped
// in a round badge with their number (MapLibre's clustering); a click on it
// zooms in. A click on a camera opens a box with its picture, fetched from
// the camera's own server then, and again every minute while the box is
// open; a stream plays as long as it is. A camera of the user's whose
// address is a web page opens in the browser.
// The button is reported to QML through the title ("cams:1" or "cams:0"),
// the user's cameras through the console ("[webcams] " + JSON).
var WidgetWebcams = (function () {
  'use strict';
  var LIST_URL = 'vendor/webcams.json.gz';
  var REFRESH_MS = 60000;
  var MAX_USER = 200;
  var MAX_LISTS = 200; // lists of the user's read at most (a country's list each, say)
  var PICTURE = 0, STREAM = 1, PAGE = 2;

  /** PICTURE, STREAM or PAGE for an address. */
  function kindOf(url) {
    var path = String(url).split(/[?#]/)[0];
    if (/\.(jpe?g|png|webp|gif)$/i.test(path)) return PICTURE;
    if (/mjpg|mjpeg|video\.cgi|faststream/i.test(url)) return STREAM;
    return PAGE;
  }
  function validUrl(url) { return typeof url === 'string' && /^https?:\/\/[^\s/]+/i.test(url.trim()); }

  // Webcam sites whose camera pages name their latest picture in og:image.
  // A page of another site could name a logo there, so only these are read.
  // bulgaria-hotels.com has none: the widget makes one from the picture
  // list of its camera page (skilive).
  var PAGE_PICTURE_HOSTS = /(^|\.)(skaping\.com|panomax\.com|foto-webcam\.eu|bulgaria-hotels\.com)$/i;
  function pageHasPicture(url) {
    var m = /^https?:\/\/([^\/?#:]+)/i.exec(String(url).trim());
    return !!m && PAGE_PICTURE_HOSTS.test(m[1]);
  }

  /** The picture a page announces in its og:image meta, as an absolute
      http(s) address, or null. */
  function ogImage(html, base) {
    var tags = String(html).match(/<meta\b[^>]*>/gi) || [];
    for (var k = 0; k < tags.length; k++) {
      if (!/\bproperty\s*=\s*["']og:image["']/i.test(tags[k])) continue;
      var m = /\bcontent\s*=\s*(["'])([^"']*)\1/i.exec(tags[k]);
      if (!m) continue;
      var url = m[2].trim().replace(/&amp;/g, '&');
      try { url = new URL(url, base).href; } catch (e) { continue; }
      if (/^https?:\/\//i.test(url)) return url;
    }
    return null;
  }

  // Where the listed cameras come from, by the list file's source number.
  var SOURCES = ['© OpenStreetMap', 'foto-webcam.eu', 'Panomax', 'Skaping', 'meter.ac', 'airport-bg.com', 'bulgaria-hotels.com',
    'Fintraffic / Digitraffic', 'Vegagerðin', 'DGT', 'Powered by TfL Open Data', 'eismoinfo.lt', 'Windy.com',
    'Traffic Information Centre for Public Roads', 'Útinform', 'Vision-Environnement', 'Roundshot', 'WhatsUpCams',
    'DriveBC, Province of British Columbia', 'Caltrans', 'Transport Department, DATA.GOV.HK'];
  // The licence a source's list is under, by its index in SOURCES: [name, link].
  var LICENCES = {
    0: ['ODbL', 'https://www.openstreetmap.org/copyright'],
    7: ['CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/'],
    9: ['CC BY', 'https://nap.dgt.es/dataset/camaras-dgt-datex2-v3-7'],
    10: ['OGL', 'https://tfl.gov.uk/corporate/terms-and-conditions/transport-data-service'],
    18: ['OGL-BC', 'https://www2.gov.bc.ca/gov/content/data/open-data/open-government-licence-bc'],
    19: ['Public domain', 'https://dot.ca.gov/conditions-of-use'],
    20: ['DATA.GOV.HK terms', 'https://data.gov.hk/en/terms-and-conditions']
  };
  // The continents of the widget's list (its rows' tenth field).
  var CONTINENTS = ['eu', 'as', 'af', 'na', 'sa', 'oc', 'an'];

  /** The cameras of a list file: [{ lon, lat, name, url, kind, ele, page, src }].
      A page is kept only from a site the map knows how to read. A list of
      the user's (mine) may leave its rows' source out: its cameras are
      then credited to the list's own source (src -1, credit, creditLink). */
  function decode(data, mine) {
    if (!data || data.v !== 1 || !Array.isArray(data.c)) return [];
    return data.c.filter(function (c) {
      return Array.isArray(c) && isFinite(c[0]) && isFinite(c[1]) && validUrl(c[3]) && (c[4] !== PAGE || pageHasPicture(c[3]));
    })
      .map(function (c) {
        return { lon: c[0], lat: c[1], name: c[2] || '', url: c[3], kind: c[4] === STREAM || c[4] === PAGE ? c[4] : PICTURE,
          ele: isFinite(c[5]) && c[5] !== null ? c[5] : null,
          page: validUrl(c[6]) ? c[6] : null, src: SOURCES[c[7]] ? c[7] : (mine ? -1 : 0),
          dir: typeof c[8] === 'number' && c[8] >= 0 && c[8] <= 360 ? c[8] % 360 : null,
          ct: CONTINENTS.indexOf(c[9]) >= 0 ? c[9] : null,
          co: typeof c[10] === 'string' && c[10] ? c[10].slice(0, 60) : null };
      })
      .map(function (cam) {
        if (mine) cam.mine = true;
        if (cam.src < 0) {
          cam.credit = String(data.source || mine).slice(0, 80);
          cam.creditLink = validUrl(data.link) ? data.link : null;
        }
        return cam;
      });
  }

  /** The lists of the user's to read, from the settings (JSON text): each
      one its address, or { url, off } with the places turned off in it.
      Local files or web addresses, at most MAX_LISTS: [{ url, off }],
      off as zoneOff gives it. */
  function readLists(saved) {
    var list = saved;
    if (typeof saved === 'string') {
      try { list = JSON.parse(saved || '[]'); } catch (e) { list = []; }
    }
    if (!Array.isArray(list)) return [];
    return list.map(function (l) {
      return typeof l === 'string' ? { url: l, off: null } : (l && typeof l.url === 'string' ? { url: l.url, off: l.off } : null);
    }).filter(function (l) { return l && /^(file:\/\/\/|https?:\/\/)\S+$/i.test(l.url.trim()); })
      .map(function (l) { return { url: l.url.trim(), off: zoneOff(l.off) }; }).slice(0, MAX_LISTS);
  }
  /** Their addresses alone. */
  function listUrls(saved) {
    return readLists(saved).map(function (l) { return l.url; });
  }
  /** The places of a list turned off, as saved: "eu|France" for a
      country, "eu|" for the cameras of a continent without one, "|" for
      those without either: { 'eu|France': 1 }, or null for none. */
  function zoneOff(saved) {
    if (!Array.isArray(saved)) return null;
    var off = null;
    saved.forEach(function (t) {
      if (typeof t !== 'string' || t.indexOf('|') < 0 || t.length > 70) return;
      (off = off || {})[t] = 1;
    });
    return off;
  }
  /** Whether a camera of a list is in a place turned off in it. */
  function inZoneOff(cam, off) {
    return !!off && !!off[(cam.ct || '') + '|' + (cam.co || '')];
  }

  /** A list's name: its file name without the extensions. */
  function listName(url) {
    var name = decodeURIComponent(String(url).split(/[?#]/)[0].split('/').pop() || '');
    return name.replace(/\.(json\.gz|json|gz|tgz)$/i, '') || 'Webcams';
  }

  /** The cameras of the user's lists after the widget's own. A camera in
      several of them is kept in each: toGeoJSON shows it once. */
  function mergeLists(own, lists) {
    return own.concat.apply(own, lists);
  }


  /** The user's cameras as saved (JSON text or array), the bad ones left
      out: [{ lon, lat, name, url }]. */
  function userCams(saved) {
    var list = saved;
    if (typeof saved === 'string') {
      try { list = JSON.parse(saved || '[]'); } catch (e) { list = []; }
    }
    if (!Array.isArray(list)) return [];
    return list.filter(function (c) {
      return c && isFinite(c.lon) && isFinite(c.lat) && Math.abs(c.lat) <= 90 && Math.abs(c.lon) <= 180 && validUrl(c.url);
    }).slice(0, MAX_USER).map(function (c) {
      return { lon: +c.lon, lat: +c.lat, name: String(c.name || '').slice(0, 80), url: c.url.trim() };
    });
  }

  /** The sources the user turned off, as saved: a source's number for
      it everywhere ("3"), or a continent and a number for it on that
      continent ("na:0"). "3,eu:0" gives { 3: 1, 'eu:0': 1 }. */
  function offSources(saved) {
    var off = {};
    String(saved || '').split(',').forEach(function (s) {
      var m = /^\s*(?:([a-z]{2}):)?(\d+)\s*$/.exec(s);
      if (!m || +m[2] >= SOURCES.length || (m[1] && CONTINENTS.indexOf(m[1]) < 0)) return;
      off[m[1] ? m[1] + ':' + m[2] : m[2]] = 1;
    });
    return off;
  }
  /** Whether a camera of the widget's list is turned off (those of the
      user's lists never are: they have their own switch). */
  function isOff(c, off) {
    return !!off && !c.mine && !!(off[c.src] || (c.ct && off[c.ct + ':' + c.src]));
  }

  /** The GeoJSON of all cameras: listed ones then the user's, each with
      its index (i) in that order, user: 1 for the user's, and d, where it
      looks, when known. Cameras of the widget's list from a source in off
      are left out; those of the user's lists are not (they have their own
      switch). A picture address already shown is not shown again: the
      first list has it, and the next one when the first one's is off. */
  function toGeoJSON(listed, own, off) {
    var features = [], seen = {};
    listed.forEach(function (c, i) {
      if (isOff(c, off)) return;
      if (c.url && seen[c.url]) return;
      if (c.url) seen[c.url] = 1;
      features.push({ type: 'Feature', geometry: { type: 'Point', coordinates: [c.lon, c.lat] }, properties: c.dir === null || c.dir === undefined ? { i: i, user: 0 } : { i: i, user: 0, d: c.dir } });
    });
    own.forEach(function (c, i) {
      features.push({ type: 'Feature', geometry: { type: 'Point', coordinates: [c.lon, c.lat] }, properties: { i: listed.length + i, user: 1 } });
    });
    return { type: 'FeatureCollection', features: features };
  }

  // A live picture is kept in the cache once per camera, each new one in the
  // place of the last: fetched with cache 'reload' (no-cors: most cameras
  // allow no more, and nothing of it is read here), then shown by the same
  // address. The fragment is not sent and is no part of the cache's key; it
  // makes the page load the picture again instead of showing the one it has.
  var SHOT = /#aww\d+$/;
  /** The address for an <img> to show url as fetched at time t. */
  function shotUrl(url, t) { return String(url).split('#')[0] + '#aww' + t; }
  /** A camera's own address back from a shotUrl. */
  function unshot(url) { return String(url).replace(SHOT, ''); }
  /** Fetches url anew; resolves to the address to show it by. */
  function latest(url) {
    return fetch(url, { mode: 'no-cors', cache: 'reload', referrerPolicy: 'no-referrer' }).then(function () {
      return shotUrl(url, Date.now());
    });
  }

  /** The same picture in the largest size its site serves, for the large
      view (checked 2026-12-04: Windy 960 -> 1920 px, foto-webcam 1200 -> 1920,
      Skaping 2423 -> 3635).
      The other sites already give their full picture, or a size too heavy
      to fetch every minute (Roundshot panoramas, 5 MB). */
  function largeUrl(url) {
    return String(url)
      .replace(/^(https:\/\/imgproxy\.windy\.com\/_\/)normal(\/plain\/)/, '$1full$2')
      .replace(/^(https:\/\/www\.foto-webcam\.eu\/webcam\/[^\/?#]+\/current\/)(?:400|600|800|1200)(\.jpg)/, '$11920$2')
      .replace(/^(https:\/\/skaping\.s3\.gra\.io\.cloud\.ovh\.net\/.+\/\d{4}\/\d\d\/\d\d\/)(?:large|small)(\/)/, '$1hd$2');
  }

  // ---- The pictures of the last hours, or days, for the large view ----
  // Five sites keep the past pictures of their cameras: Windy (copies of
  // the pictures it fetched: about 24 over the last day, one a day for a
  // month), Panomax (every 5 minutes), Roundshot, foto-webcam.eu and
  // Skaping (every 10 minutes, for a year at least). A picture's time is kept as a "wall" time: the
  // clock read on the spot, counted as if it were UTC, so it is shown as
  // it was read. The camera sites give their camera's local time;
  // Windy gives an instant, put into the user's own time.
  var HISTORY_DAY = 'day', HISTORY_MONTH = 'month';
  var MIN_MS = 60000, DAY_MS = 86400000;

  /** Which site keeps the past pictures of the camera whose picture is at
      url, and the camera there: { site, id }, or null. */
  function historyOf(url) {
    var u = String(url), m;
    if ((m = /^https:\/\/imgproxy\.windy\.com\/_\/[a-z]+\/plain\/current\/(\d+)\//.exec(u))) return { site: 'windy', id: m[1] };
    if ((m = /^https:\/\/panodata\d*\.panomax\.com\/cams\/(\d+)\//.exec(u))) return { site: 'panomax', id: m[1] };
    if ((m = /^https:\/\/backend\.roundshot\.com\/cams\/(\d+)\//.exec(u))) return { site: 'roundshot', id: m[1] };
    if ((m = /^https:\/\/www\.foto-webcam\.eu\/webcam\/([a-z0-9_-]+)\/current\//i.exec(u))) return { site: 'foto', id: m[1] };
    // Skaping: the picture its page names (og:image) is in its store by
    // camera, day, size and time.
    if ((m = /^https:\/\/skaping\.s3\.gra\.io\.cloud\.ovh\.net\/(.+)\/(\d{4})\/(\d\d)\/(\d\d)\/[a-z]+\/(\d\d)-(\d\d)\.jpg/.exec(u)))
      return { site: 'skaping', id: m[1], t: Date.UTC(+m[2], m[3] - 1, +m[4], +m[5], +m[6]) };
    return null;
  }

  function pad(n) { return (n < 10 ? '0' : '') + n; }
  /** 'YYYY-MM-DD' and 'HH', 'MM', 'SS' of a wall time. */
  function wallParts(t) {
    var d = new Date(t);
    return { y: d.getUTCFullYear(), mo: pad(d.getUTCMonth() + 1), d: pad(d.getUTCDate()),
             h: pad(d.getUTCHours()), mi: pad(d.getUTCMinutes()), s: pad(d.getUTCSeconds()) };
  }
  function wallDate(t) { var p = wallParts(t); return p.y + '-' + p.mo + '-' + p.d; }
  /** The wall time of an instant, in the user's own time zone. */
  function wallOf(ms) { return ms - new Date(ms).getTimezoneOffset() * MIN_MS; }

  /** The pictures a Windy player page lists ('day' or 'month'), oldest
      first, in their largest size: [{ t, url }]. */
  function windyFrames(html, id, range) {
    var re = new RegExp('/plain/' + range + '/' + id + '/original/(\\d{9,11})\\.jpg', 'g');
    var seen = {}, out = [], m;
    while ((m = re.exec(String(html)))) {
      if (seen[m[1]]) continue;
      seen[m[1]] = 1;
      out.push({ t: wallOf(+m[1] * 1000), url: 'https://imgproxy.windy.com/_/full/plain/' + range + '/' + id + '/original/' + m[1] + '.jpg' });
    }
    return out.sort(function (a, b) { return a.t - b.t; });
  }

  function panomaxUrl(storage, id, date, time) {
    return 'https://panodata' + storage + '.panomax.com/cams/' + id + '/' + date.replace(/-/g, '/') + '/' +
      time.replace(/:/g, '-') + '_default.jpg';
  }
  /** The pictures of one day of a Panomax camera (its images/day answer),
      one each 10 minutes: [{ t, url }]. */
  function panomaxDayFrames(json, id) {
    var out = [];
    if (!json || !json.date || !Array.isArray(json.images)) return out;
    var d = /^(\d{4})-(\d\d)-(\d\d)$/.exec(json.date);
    if (!d) return out;
    json.images.forEach(function (im) {
      var h = /^(\d\d):(\d\d):(\d\d)$/.exec(im && im.time || '');
      if (!h || im.available === false || +h[2] % 10) return;
      out.push({ t: Date.UTC(+d[1], d[2] - 1, +d[3], +h[1], +h[2], +h[3]), url: panomaxUrl(json.storage, id, json.date, im.time) });
    });
    return out;
  }
  /** One picture a day of a Panomax camera (its days answer): [{ t, url }]. */
  function panomaxMonthFrames(json, id) {
    if (!Array.isArray(json)) return [];
    return json.filter(function (day) { return day && /^\d{4}-\d\d-\d\d$/.test(day.date) && /^\d\d:\d\d:\d\d$/.test(day.time); })
      .map(function (day) {
        var d = day.date.split('-'), h = day.time.split(':');
        return { t: Date.UTC(+d[0], d[1] - 1, +d[2], +h[0], +h[1], +h[2]), url: panomaxUrl(day.storage, id, day.date, day.time) };
      }).sort(function (a, b) { return a.t - b.t; });
  }

  /** The newest picture of a Roundshot camera, from the address its
      backend sends to: { base, t }, or null. */
  function roundshotLatest(url) {
    var m = /^(https:\/\/storage\d*\.roundshot\.com\/[^\/]+)\/(\d{4})-(\d\d)-(\d\d)\/(\d\d)-(\d\d)-(\d\d)\//.exec(String(url));
    return m ? { base: m[1], t: Date.UTC(+m[2], m[3] - 1, +m[4], +m[5], +m[6], +m[7]) } : null;
  }
  function roundshotUrl(base, t) {
    var p = wallParts(t), day = p.y + '-' + p.mo + '-' + p.d, time = p.h + '-' + p.mi + '-' + p.s;
    return base + '/' + day + '/' + time + '/' + day + '-' + time + '_default.jpg';
  }
  function fotoUrl(name, t) {
    var p = wallParts(t);
    return 'https://www.foto-webcam.eu/webcam/' + name + '/' + p.y + '/' + p.mo + '/' + p.d + '/' + p.h + p.mi + '_hd.jpg';
  }
  function skapingUrl(path, t) {
    var p = wallParts(t);
    return 'https://skaping.s3.gra.io.cloud.ovh.net/' + path + '/' + p.y + '/' + p.mo + '/' + p.d + '/hd/' + p.h + '-' + p.mi + '.jpg';
  }
  /** Pictures made every 10 minutes over the day before last, or one at
      noon each of the 30 days to last: [{ t, url }] by urlAt(t). */
  function steppedFrames(last, range, urlAt) {
    var out = [], t;
    if (range === HISTORY_MONTH) {
      var noon = Math.floor(last / DAY_MS) * DAY_MS + 12 * 3600000;
      if (noon > last) noon -= DAY_MS;
      for (t = noon - 29 * DAY_MS; t <= noon; t += DAY_MS) out.push({ t: t, url: urlAt(t) });
      return out;
    }
    var end = Math.floor(last / (10 * MIN_MS)) * 10 * MIN_MS;
    for (t = end - DAY_MS + 10 * MIN_MS; t <= end; t += 10 * MIN_MS) out.push({ t: t, url: urlAt(t) });
    return out;
  }

  /** Where the n cameras of a group spread around its point, in pixels:
      a ring for a few, a spiral for more, never two closer than step. */
  function spreadOffsets(n, step) {
    step = step || 34;
    var out = [];
    if (n <= 8) {
      var r = Math.max(step, step * n / (2 * Math.PI));
      for (var k = 0; k < n; k++) {
        var a = -Math.PI / 2 + 2 * Math.PI * k / n;
        out.push([Math.round(r * Math.cos(a)), Math.round(r * Math.sin(a))]);
      }
      return out;
    }
    // Archimedes' spiral, a step apart along it and between its turns.
    var angle = 0, radius = step;
    for (var j = 0; j < n; j++) {
      out.push([Math.round(radius * Math.cos(angle)), Math.round(radius * Math.sin(angle))]);
      angle += step / radius;
      radius = step + step * angle / (2 * Math.PI);
    }
    return out;
  }

  if (typeof module !== 'undefined' && typeof window === 'undefined') {
    module.exports = { kindOf: kindOf, validUrl: validUrl, pageHasPicture: pageHasPicture, ogImage: ogImage, spreadOffsets: spreadOffsets, decode: decode, userCams: userCams, toGeoJSON: toGeoJSON, offSources: offSources, isOff: isOff, listUrls: listUrls, readLists: readLists, zoneOff: zoneOff, inZoneOff: inZoneOff, listName: listName, mergeLists: mergeLists, shotUrl: shotUrl, unshot: unshot, largeUrl: largeUrl,
      historyOf: historyOf, windyFrames: windyFrames, panomaxDayFrames: panomaxDayFrames, panomaxMonthFrames: panomaxMonthFrames,
      roundshotLatest: roundshotLatest, roundshotUrl: roundshotUrl, fotoUrl: fotoUrl, skapingUrl: skapingUrl, steppedFrames: steppedFrames, wallDate: wallDate,
      PICTURE: PICTURE, STREAM: STREAM, PAGE: PAGE, SOURCES: SOURCES, MAX_USER: MAX_USER };
    return null;
  }

  // The cameras are drawn by the map itself, as pictures (symbol layers):
  // DOM markers, one per badge, were moved one by one at every frame.
  var SOURCE = 'lv-cams', BEAMS = 'lv-cams-beam', CAMS = 'lv-cams-pt', GROUPS = 'lv-cams-grp';
  var LAYERS = [BEAMS, CAMS, GROUPS];
  var on = PARAMS.get('webcams') === '1';
  var listed = null, listLoading = false, listFailed = false;
  var own = userCams(PARAMS.get('mycams'));
  var off = offSources(PARAMS.get('camsoff'));
  var lists = readLists(PARAMS.get('camlists')), listGen = 0;
  var popup = null, refreshTimer = 0, refreshNow = null;
  // Whether the map can be seen (the widget says so: setMapShown). Unseen,
  // no live picture is fetched and no stream runs.
  var mapShown = true;
  function setShown(shown) {
    if (!!shown === mapShown) return;
    mapShown = !!shown;
    document.querySelectorAll('img[data-stream]').forEach(function (img) {
      if (mapShown) img.src = img.getAttribute('data-stream');
      else img.removeAttribute('src');
    });
    if (!mapShown && viewer) viewer.act('pause');
    if (mapShown && refreshNow) refreshNow();
  }
  window.setMapShown = setShown;
  var btn = document.getElementById('lv-webcams');

  function map() { return _widgetAdapter.getMap(); }
  function all() { return (listed || []).concat(own); }
  /** A camera's marker: its badge, and the way it looks when known. */
  function camNode(cam, cls) {
    var node = el('div', cls);
    node.innerHTML = CAMERA_SVG;
    node.title = cam.name || tr('webcam', 'Webcam');
    if (cam.dir !== null && cam.dir !== undefined) {
      var beam = el('span', 'lv-cam-dir');
      beam.style.setProperty('--dir', cam.dir);
      node.appendChild(beam);
    }
    return node;
  }
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }
  // The video camera of the WhiteSur icon theme (devices/camera-video,
  // https://github.com/vinceliuice/WhiteSur-icon-theme, GPL-3.0): its body,
  // lens and light in one color, without the icon's tile, in the
  // icon's 64 unit box (the camera spans x 14 to 50, y 21 to 43).
  var CAMERA_BODY = 'M18.796 21.001h14.4c2.66 0 4.8 2.158 4.8 4.838V38.16c0 2.683-2.14 4.838-4.8 4.838h-14.4c-2.657 0-4.8-2.155-4.8-4.838V25.839c0-2.68 2.143-4.838 4.8-4.838';
  var CAMERA_LENS = 'M47.91 21.081a1.8 1.8 0 0 0-.68.163c-.401.18-5.175 4.221-6.403 5.42-.435.423-.813.71-.816 1.402L39.999 32l.015 3.935c0 .695.378.983.813 1.406 1.228 1.198 6.002 5.238 6.403 5.42a1.9 1.9 0 0 0 .68.162 2.1 2.1 0 0 0 1.822-.979s.264-.378.264-.797v-18.29c0-.415-.264-.797-.264-.797a2.1 2.1 0 0 0-1.822-.982z';
  var CAMERA_SVG = '<svg viewBox="13 13 38 38"><path d="' + CAMERA_LENS + '"/><path d="' + CAMERA_BODY + '"/>' +
    '<circle class="lv-cam-light" cx="18" cy="25" r="1.6"/></svg>';
  /** The camera drawn on a canvas in color, its light in light, in the
      icon's units. */
  function drawCamera(g, color, light) {
    g.fillStyle = color;
    g.fill(new Path2D(CAMERA_LENS));
    g.fill(new Path2D(CAMERA_BODY));
    g.beginPath(); g.arc(18, 25, 1.6, 0, 2 * Math.PI);
    g.fillStyle = light; g.fill();
  }

  /** A list file's JSON, gzipped or not. */
  function readList(url) {
    return fetch(url).then(function (r) {
      if (!r.ok && r.status !== 0) throw new Error('HTTP ' + r.status);
      return r.arrayBuffer();
    }).then(function (buf) {
      var b = new Uint8Array(buf, 0, Math.min(2, buf.byteLength));
      if (b[0] === 0x1f && b[1] === 0x8b) {
        return new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream('gzip'))).text();
      }
      return new TextDecoder().decode(buf);
    }).then(function (text) { return JSON.parse(text); });
  }

  /** The widget's list and the user's, read once (again when the user's
      lists change). A list that cannot be read is left out. */
  function loadList() {
    if (listed || listLoading || listFailed) return;
    listLoading = true;
    var gen = ++listGen;
    var mine = lists.map(function (l) {
      return readList(l.url).then(function (data) {
        return decode(data, listName(l.url)).filter(function (cam) { return !inZoneOff(cam, l.off); });
      }, function (e) {
        console.warn('webcams: list ' + l.url + ': ' + e);
        return [];
      });
    });
    Promise.all([readList(LIST_URL).then(decode, function (e) { console.warn('webcams: ' + e); return []; })].concat(mine))
      .then(function (all) {
        if (gen !== listGen) return;
        listed = mergeLists(all[0], all.slice(1));
        listLoading = false;
        apply();
      });
  }

  /** The source and its hit layer added (or their data set again), or
      taken out when the button is off. */
  function apply() {
    var m = map();
    // m.style._loaded is what addSource asks: the style itself, while
    // isReady() waits for 'load', which waits for the radar's tiles too.
    if (!m || !(_widgetAdapter.isReady() || (m.style && m.style._loaded))) return;
    if (!on) {
      LAYERS.forEach(function (id) { if (m.getLayer(id)) m.removeLayer(id); });
      if (m.getSource(SOURCE)) m.removeSource(SOURCE);
      unspread();
      closePopup();
      return;
    }
    if (!listed && !listFailed) { loadList(); if (!own.length) return; }
    var data = toGeoJSON(listed || [], own, off);
    var src = m.getSource(SOURCE);
    if (src) src.setData(data);
    else {
      m.addSource(SOURCE, { type: 'geojson', data: data, cluster: true, clusterRadius: 44, clusterMaxZoom: 12 });
    }
    addLayers(m);
  }

  // ---- The pictures of the layers ----
  // Drawn on a canvas with the colors of the page's own badges (.lv-cam,
  // .lv-cam-cluster, read from hidden ones), at the screen's pixel ratio.
  var colors = null, colorsKey = '';
  function readColors() {
    var probe = el('div', 'lv-cam'), user = el('div', 'lv-cam lv-cam-user'), group = el('div', 'lv-cam-cluster');
    [probe, user, group].forEach(function (n) { n.style.cssText = 'position:absolute;visibility:hidden;left:-99px'; document.body.appendChild(n); });
    var a = getComputedStyle(probe), u = getComputedStyle(user), g = getComputedStyle(group);
    var c = { bg: a.backgroundColor, accent: a.borderTopColor, user: u.borderTopColor, text: g.color, font: g.fontFamily };
    [probe, user, group].forEach(function (n) { n.remove(); });
    return c;
  }
  var PR = Math.max(1, Math.min(3, window.devicePixelRatio || 1));
  var PAD = 4; // room for the shadow
  function canvasOf(css) {
    var cv = document.createElement('canvas');
    cv.width = cv.height = Math.ceil(css * PR);
    var g = cv.getContext('2d');
    g.scale(PR, PR);
    return { cv: cv, g: g };
  }
  /** A round badge of diameter d, with its shadow, as the DOM ones. */
  function badge(g, cx, cy, d, ring) {
    g.save();
    g.shadowColor = 'rgba(0, 0, 0, 0.35)'; g.shadowBlur = 4; g.shadowOffsetY = 1;
    g.beginPath(); g.arc(cx, cy, d / 2 - 0.75, 0, 2 * Math.PI);
    g.fillStyle = colors.bg; g.fill();
    g.restore();
    g.lineWidth = 1.5; g.strokeStyle = ring; g.stroke();
  }
  /** A camera's badge, ringed and drawn in ring; filled with it instead
      when fill (the camera whose popup is open). */
  function cameraPicture(ring, fill) {
    var size = 24 + 2 * PAD, c = canvasOf(size), g = c.g, mid = size / 2;
    badge(g, mid, mid, 24, ring);
    var light = colors.bg;
    if (fill) {
      g.beginPath(); g.arc(mid, mid, 12 - 0.75, 0, 2 * Math.PI);
      g.fillStyle = ring; g.fill();
      light = ring; ring = colors.bg;
    }
    // The camera of CAMERA_SVG, 14 px wide.
    g.save();
    g.translate(mid, mid); g.scale(14 / 36, 14 / 36); g.translate(-32, -32);
    drawCamera(g, ring, light);
    g.restore();
    return c.cv;
  }
  /** Where a camera looks: a 60 degree beam pointing up (north), from the
      badge's edge out, fading as it goes (as .lv-cam-dir). */
  function beamPicture() {
    var size = 46, c = canvasOf(size), g = c.g, mid = size / 2;
    var grad = g.createRadialGradient(mid, mid, 11, mid, mid, 23);
    grad.addColorStop(0, 'rgba(0,0,0,0)');
    grad.addColorStop(1 / 12, 'rgba(0,0,0,.9)');
    grad.addColorStop(1, 'rgba(0,0,0,.25)');
    g.beginPath(); g.moveTo(mid, mid);
    g.arc(mid, mid, 23, -Math.PI / 2 - Math.PI / 6, -Math.PI / 2 + Math.PI / 6);
    g.closePath();
    g.fillStyle = grad; g.fill();
    g.globalCompositeOperation = 'source-in';
    g.fillStyle = colors.accent; g.fillRect(0, 0, size, size);
    return c.cv;
  }
  function groupPicture(d, label) {
    var size = d + 2 * PAD, c = canvasOf(size), g = c.g, mid = size / 2;
    badge(g, mid, mid, d, colors.accent);
    g.fillStyle = colors.text;
    g.font = '600 12px ' + colors.font;
    g.textAlign = 'center'; g.textBaseline = 'middle';
    g.fillText(label, mid, mid + 0.5);
    return c.cv;
  }
  function putImage(m, id, cv) {
    var data = cv.getContext('2d').getImageData(0, 0, cv.width, cv.height);
    if (m.hasImage(id)) m.updateImage(id, data);
    else m.addImage(id, data, { pixelRatio: PR });
  }
  /** The pictures (again when the theme's colors changed). A group's
      picture is named by its size and label; those of 2 to 99 cameras are
      made here, ahead: one asked by a tile while it is being built may
      come too late for it, and the tile stays without its badge. */
  function ensureImages(m) {
    colors = readColors();
    var key = JSON.stringify(colors);
    if (key === colorsKey && m.hasImage('lv-cam')) return;
    colorsKey = key;
    putImage(m, 'lv-cam', cameraPicture(colors.accent));
    putImage(m, 'lv-cam-user', cameraPicture(colors.user));
    putImage(m, 'lv-cam-on', cameraPicture(colors.accent, true));
    putImage(m, 'lv-cam-user-on', cameraPicture(colors.user, true));
    putImage(m, 'lv-cam-beam', beamPicture());
    for (var n = 2; n < 100; n++) groupImages.add(groupImageId(n));
    groupImages.forEach(function (id) { putImage(m, id, groupPictureOf(id)); });
  }
  /** The picture's name for a group of n cameras (the layer's icon-image). */
  function groupImageId(n) { return 'lv-camc-' + (n < 10 ? 26 : n < 100 ? 32 : 38) + '-' + n; }
  var groupImages = new Set();
  function groupPictureOf(id) {
    var parts = /^lv-camc-(\d+)-(.+)$/.exec(id);
    return groupPicture(+parts[1], parts[2]);
  }
  function onMissingImage(e) {
    var m = map();
    if (!m || !/^lv-camc-\d+-/.test(e.id) || m.hasImage(e.id)) return;
    if (!colors) colors = readColors();
    groupImages.add(e.id);
    // Added at once, the tile being laid out takes it. No new setData:
    // reloading every tile while the globe turns flashes the cameras of
    // its far side for a moment.
    putImage(m, e.id, groupPictureOf(e.id));
  }

  var IS_GROUP = ['has', 'point_count'];
  function groupFilter() { return spreadId === null ? IS_GROUP : ['all', IS_GROUP, ['!=', ['get', 'cluster_id'], spreadId]]; }
  // icon-overlap rather than icon-allow-overlap: MapLibre shows a symbol
  // not placed yet when its layer has icon-allow-overlap, so a tile coming
  // in while the globe turns flashed its cameras from the far side, drawn
  // over the near one, before they were found behind the edge.
  var ICON = { 'icon-overlap': 'always', 'icon-ignore-placement': true };
  function layout(more) { var o = {}; [ICON, more].forEach(function (s) { for (var k in s) o[k] = s[k]; }); return o; }
  function addLayers(m) {
    ensureImages(m);
    if (!m.getLayer(BEAMS)) m.addLayer({ id: BEAMS, type: 'symbol', source: SOURCE,
      filter: ['all', ['!', IS_GROUP], ['has', 'd']],
      // Turned with the map: north on the picture is north on the map.
      layout: layout({ 'icon-image': 'lv-cam-beam', 'icon-rotate': ['get', 'd'], 'icon-rotation-alignment': 'map', 'icon-pitch-alignment': 'viewport' }) });
    if (!m.getLayer(CAMS)) m.addLayer({ id: CAMS, type: 'symbol', source: SOURCE, filter: ['!', IS_GROUP],
      layout: layout({ 'icon-image': camIcon(), 'symbol-sort-key': camOrder() }) });
    if (!m.getLayer(GROUPS)) m.addLayer({ id: GROUPS, type: 'symbol', source: SOURCE, filter: groupFilter(),
      layout: layout({ 'icon-image': ['concat', 'lv-camc-',
        ['case', ['<', ['get', 'point_count'], 10], '26', ['<', ['get', 'point_count'], 100], '32', '38'],
        '-', ['to-string', ['get', 'point_count_abbreviated']]] }) });
    keepOnTop();
  }
  /** The camera whose popup is open (its index), drawn filled and over
      the others; -1 when none. */
  var shown = -1;
  function camIcon() {
    var user = ['==', ['get', 'user'], 1], on = ['==', ['get', 'i'], shown];
    return ['case', on, ['case', user, 'lv-cam-user-on', 'lv-cam-on'], user, 'lv-cam-user', 'lv-cam'];
  }
  function camOrder() { return ['case', ['==', ['get', 'i'], shown], 1, 0]; }
  function showCam(i) {
    shown = i;
    var m = map();
    if (!m || !m.getLayer(CAMS)) return;
    m.setLayoutProperty(CAMS, 'icon-image', camIcon());
    m.setLayoutProperty(CAMS, 'symbol-sort-key', camOrder());
  }

  /** A place on the far side of the globe: its screen point q is over the
      near side, so unprojecting it gives another place. */
  function behindGlobe(m, ll, q) {
    var seen = m.unproject(q);
    var lon = ((seen.lng - ll[0]) % 360 + 540) % 360 - 180;
    return Math.abs(lon) * Math.cos(ll[1] * Math.PI / 180) > 0.5 || Math.abs(seen.lat - ll[1]) > 0.5;
  }
  /** The group or camera under a point of the screen, groups first: the
      source's points near it (symbols placed over others cannot be asked
      with queryRenderedFeatures), none behind the globe. */
  function hitAt(pt) {
    var m = map();
    if (!on || !m || !m.getLayer(GROUPS)) return null;
    var best = null, bestD = Infinity;
    m.querySourceFeatures(SOURCE).forEach(function (f) {
      var p = f.properties;
      if (p.cluster ? p.cluster_id === spreadId : false) return;
      var ll = f.geometry.coordinates, q = m.project(ll);
      var r = p.cluster ? (p.point_count < 10 ? 13 : p.point_count < 100 ? 16 : 19) : 12;
      var d = Math.hypot(q.x - pt.x, q.y - pt.y);
      if (d > r + 2) return;
      d -= p.cluster ? 1000 : 0;
      if (d >= bestD) return;
      if (behindGlobe(m, ll, q)) return;
      best = f; bestD = d;
    });
    return best;
  }
  /** The cameras over everything, base map names included (those are
      moved to the top when a base map comes). */
  function keepOnTop() {
    var m = map();
    if (!m || !m.getLayer(GROUPS)) return;
    var ids = m.getLayersOrder ? m.getLayersOrder() : m.getStyle().layers.map(function (l) { return l.id; });
    var tail = ids.slice(-LAYERS.length);
    if (tail.join() === LAYERS.join()) return;
    LAYERS.forEach(function (id) { m.moveLayer(id); });
  }
  /** A group clicked: zoomed in until it parts, or, when the map cannot
      zoom that far, spread out around its point at the deepest zoom. */
  function zoomTo(clusterId, ll) {
    var m = map(), src = m && m.getSource(SOURCE);
    if (!src) return;
    Promise.resolve(src.getClusterExpansionZoom(clusterId)).then(function (z) {
      var max = m.getMaxZoom();
      if (z <= max) { m.easeTo({ center: ll, zoom: z }); return; }
      if (m.getZoom() >= max - 0.01) { spread(clusterId, ll); return; }
      m.once('moveend', function () { spread(clusterId, ll); });
      m.easeTo({ center: ll, zoom: max });
    }).catch(function () { m.easeTo({ center: ll, zoom: m.getZoom() + 2 }); });
  }

  // The markers of one group's cameras spread around it, and the group's
  // own badge, hidden meanwhile. Gone at the next zoom or click on the map.
  var spreadOut = [], spreadId = null;
  function unspread() {
    spreadOut.forEach(function (mk) { mk.remove(); });
    spreadOut = [];
    if (spreadId !== null) {
      spreadId = null;
      var m = map();
      if (m && m.getLayer(GROUPS)) m.setFilter(GROUPS, groupFilter());
    }
  }
  function spread(clusterId, ll) {
    var m = map(), src = m && m.getSource(SOURCE);
    if (!src) return;
    Promise.resolve(src.getClusterLeaves(clusterId, 200, 0)).then(function (leaves) {
      unspread();
      var cams = all();
      spreadId = clusterId;
      if (m.getLayer(GROUPS)) m.setFilter(GROUPS, groupFilter());
      var offsets = spreadOffsets(leaves.length);
      leaves.forEach(function (f, k) {
        var p = f.properties, cam = cams[p.i];
        if (!cam) return;
        var node = camNode(cam, 'lv-cam lv-cam-spread' + (p.user ? ' lv-cam-user' : ''));
        var off = offsets[k];
        // The leg from the group's point to the camera.
        var leg = el('span', 'lv-cam-leg');
        leg.style.width = Math.hypot(off[0], off[1]) + 'px';
        leg.style.transform = 'rotate(' + Math.atan2(-off[1], -off[0]) + 'rad)';
        node.appendChild(leg);
        node.addEventListener('click', function (ev) {
          ev.stopPropagation();
          var here = m.unproject([m.project(ll).x + off[0], m.project(ll).y + off[1]]);
          openCam(p.i, here);
        });
        spreadOut.push(new maplibregl.Marker({ element: node, offset: off }).setLngLat(ll).addTo(m));
      });
    }).catch(function () {});
  }

  function stopRefresh() {
    if (refreshTimer) { clearInterval(refreshTimer); refreshTimer = 0; }
    refreshNow = null;
  }
  function closePopup() {
    stopRefresh();
    if (popup) { var p = popup; popup = null; p.remove(); }
  }
  /** The box of a new popup at ll, the one open before closed. */
  function newPopup(ll, cls, content) {
    closePopup();
    var p = new maplibregl.Popup({ closeButton: true, closeOnClick: true, maxWidth: '560px', className: cls, focusAfterOpen: false })
      .setLngLat(ll).setDOMContent(content).addTo(map());
    p.on('close', function () {
      // A stream keeps coming as long as its image holds the address.
      content.querySelectorAll('img').forEach(function (img) { img.removeAttribute('src'); });
      if (popup === p) { popup = null; stopRefresh(); }
    });
    popup = p;
    return p;
  }

  /** Lets the popup p be moved by dragging handle, without the map
      turning under it nor the browser selecting the picture. */
  function dragBy(p, handle) {
    var off = [0, 0];
    handle.addEventListener('mousedown', function (e) { e.stopPropagation(); });
    handle.addEventListener('pointerdown', function (e) {
      if (e.button !== 0) return;
      e.preventDefault();
      e.stopPropagation();
      var x0 = e.clientX, y0 = e.clientY, from = off;
      handle.setPointerCapture(e.pointerId);
      function move(ev) {
        off = [from[0] + ev.clientX - x0, from[1] + ev.clientY - y0];
        p.setOffset(off);
      }
      function up() {
        handle.removeEventListener('pointermove', move);
        handle.removeEventListener('pointerup', up);
        handle.removeEventListener('pointercancel', up);
      }
      handle.addEventListener('pointermove', move);
      handle.addEventListener('pointerup', up);
      handle.addEventListener('pointercancel', up);
    });
  }

  // ---- The picture in large, over the map ----
  var viewer = null;      // { v, img, stop() } while open
  var ZOOM_MAX = 8;          // the most a large webcam picture is zoomed in with the wheel
  var ZOOM_MIN = 0.25;       // and out, smaller than the view
  var DOUBLE_CLICK_MS = 300; // a click on it closes it after this, if no second click came
  var PLAY_MS = 600;      // a picture shown this long at least while playing

  /** A promise of the past pictures of the camera whose picture is at url,
      over the last day or month (range), oldest first. */
  function loadHistory(url, range) {
    var h = historyOf(url);
    if (!h) return Promise.reject(new Error('no history'));
    var now = wallOf(Date.now());
    function json(u) { return fetch(u).then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); }); }
    var got;
    if (h.site === 'windy') {
      got = fetch('https://webcams.windy.com/webcams/public/embed/player/' + h.id + '/' + range)
        .then(function (r) { return r.text(); })
        .then(function (html) { return windyFrames(html, h.id, range); });
    } else if (h.site === 'panomax') {
      var api = 'https://api.panomax.com/1.0/cams/' + h.id;
      if (range === HISTORY_MONTH) {
        got = json(api + '/days?from=' + wallDate(now - 30 * DAY_MS) + '&to=' + wallDate(now))
          .then(function (days) { return panomaxMonthFrames(days, h.id); });
      } else {
        // Yesterday's and today's, the camera's days near the user's.
        got = Promise.all([now - DAY_MS, now].map(function (t) {
          return json(api + '/images/day/' + wallDate(t)).then(function (d) { return panomaxDayFrames(d, h.id); }, function () { return []; });
        })).then(function (lists) {
          var f = lists[0].concat(lists[1]);
          var last = f.length ? f[f.length - 1].t : 0;
          return f.filter(function (x) { return x.t > last - DAY_MS; });
        });
      }
    } else if (h.site === 'roundshot') {
      // The backend sends to the newest picture, whose address names the store.
      got = fetch('https://backend.roundshot.com/cams/' + h.id + '/default', { method: 'HEAD' }).then(function (r) {
        var last = roundshotLatest(r.url);
        if (!last) throw new Error('no store');
        return steppedFrames(last.t, range, function (t) { return roundshotUrl(last.base, t); });
      });
    } else if (h.site === 'skaping') {
      got = Promise.resolve(steppedFrames(h.t, range, function (t) { return skapingUrl(h.id, t); }));
    } else {
      // foto-webcam.eu: a picture each 10 minutes, the newest a few minutes
      // old, at the camera's time (that of most of Europe; a missing one is skipped).
      got = Promise.resolve(steppedFrames(now - 10 * MIN_MS, range, function (t) { return fotoUrl(h.id, t); }));
    }
    return got.then(function (f) { if (!f.length) throw new Error('no pictures'); return f; });
  }

  var stampFormat = null;
  function stampText(t) {
    if (!stampFormat) {
      try {
        stampFormat = new Intl.DateTimeFormat(typeof SYS_LOCALE !== 'undefined' ? SYS_LOCALE : undefined,
          { timeZone: 'UTC', weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
      } catch (e) { stampFormat = new Intl.DateTimeFormat(undefined, { timeZone: 'UTC', dateStyle: 'medium', timeStyle: 'short' }); }
    }
    return stampFormat.format(new Date(t));
  }

  function closeViewer() {
    if (!viewer) return;
    var vw = viewer;
    viewer = null;
    vw.stop();
    vw.img.removeAttribute('src');
    vw.v.remove();
    document.title = 'camview:0';   // the widget brings its bars back
  }
  /** The picture src of the camera whose own picture is at camUrl, shown
      over the whole map; a panorama much wider than the map fills its height
      and scrolls sideways, from its middle. For a camera whose site keeps
      its past pictures, the widget's time bar goes through them (camHist),
      the time of the one shown written over it. */
  function openViewer(src, name, camUrl, stream) {
    closeViewer();
    var v = el('div', 'lv-cam-viewer');
    var bar = el('div', 'lv-cam-viewer-bar');
    bar.appendChild(el('span', 'lv-cam-name', name));
    var stage = el('div', 'lv-cam-viewer-stage');
    var pane = el('div', 'lv-cam-viewer-pane');
    var img = el('img');
    var stamp = el('div', 'lv-cam-stamp');
    stamp.style.display = 'none';
    img.alt = '';
    img.referrerPolicy = 'no-referrer';
    var centred = false;
    img.addEventListener('load', function () {
      var wide = img.naturalWidth / Math.max(1, img.naturalHeight) > 1.6 * pane.clientWidth / Math.max(1, pane.clientHeight);
      v.classList.toggle('lv-cam-viewer-wide', wide);
      // Once only: going through the pictures keeps the part looked at.
      if (wide && !centred) { centred = true; pane.scrollLeft = (pane.scrollWidth - pane.clientWidth) / 2; }
    });
    if (stream) img.setAttribute('data-stream', src);
    img.src = src;
    // The small one shows at once; the large one replaces it when it has come.
    var own = unshot(src), big = largeUrl(own);
    if (big !== own) {
      latest(big).then(function (shot) {
        var pre = new Image();
        pre.referrerPolicy = 'no-referrer';
        pre.onload = function () { if (v.isConnected && img.src === src) img.src = shot; };
        pre.src = shot;
      }, function () {});
    }
    pane.appendChild(img);
    stage.appendChild(pane);
    stage.appendChild(stamp);
    v.appendChild(bar);
    v.appendChild(stage);

    // ---- Going through the past pictures, from the widget's time bar ----
    var frames = [], at = -1, dir = 1, playing = false, timer = 0, range = HISTORY_DAY, asked = 0, loading = false;
    // The camera's own address tells its site, or for a page (Skaping) the picture it named.
    var histUrl = historyOf(camUrl) ? camUrl : own;
    var hasHistory = !!historyOf(histUrl);
    /** The bar's state, told to the widget: '[camhist] ' + JSON. */
    function tell() {
      if (!v.isConnected) return;
      console.log('[camhist] ' + JSON.stringify({ has: hasHistory, loading: loading, n: frames.length, at: at, playing: playing,
        range: range, time: at >= 0 && frames[at] ? stampText(frames[at].t) : '' }));
    }
    function setPlaying(p) {
      playing = p;
      if (timer) { clearTimeout(timer); timer = 0; }
      if (p && at >= frames.length - 1) show(0, 1);
      else if (p) timer = setTimeout(function () { step(1); }, PLAY_MS);
      tell();
    }
    /** Picture i shown; going on in dir past those that do not come. */
    function show(i, d) {
      if (!frames.length) return;
      i = Math.max(0, Math.min(frames.length - 1, i));
      at = i;
      dir = d || dir;
      stamp.textContent = stampText(frames[i].t);
      stamp.style.display = '';
      stamp.classList.remove('lv-cam-stamp-missing');
      tell();
      var shownAt = Date.now(), f = frames[i];
      var loader = new Image();
      loader.referrerPolicy = 'no-referrer';
      loader.onload = function () {
        if (!v.isConnected || frames[at] !== f) return;
        img.src = f.url;
        if (playing) timer = setTimeout(function () { step(1); }, Math.max(0, PLAY_MS - (Date.now() - shownAt)));
        // The next one fetched ahead, for a smooth play.
        var ahead = frames[at + dir];
        if (ahead && !ahead.bad) { var pre2 = new Image(); pre2.referrerPolicy = 'no-referrer'; pre2.src = ahead.url; }
      };
      loader.onerror = function () {
        if (!v.isConnected || frames[at] !== f) return;
        f.bad = true;
        var n = at + dir;
        if (n >= 0 && n < frames.length) show(n, dir);
        else { stamp.classList.add('lv-cam-stamp-missing'); setPlaying(false); }
      };
      loader.src = f.url;
    }
    function step(d) {
      if (timer) { clearTimeout(timer); timer = 0; }
      var n = at + d;
      while (n >= 0 && n < frames.length && frames[n].bad) n += d;
      if (n < 0 || n >= frames.length) { setPlaying(false); return; }
      show(n, d);
    }
    function load(r) {
      var was = range;
      range = r;
      loading = true;
      setPlaying(false);
      var mine = ++asked;
      loadHistory(histUrl, r).then(function (f) {
        if (!v.isConnected || mine !== asked) return;
        loading = false;
        frames = f;
        show(f.length - 1, -1);
      }, function () {
        if (mine !== asked) return;
        loading = false;
        if (!frames.length) hasHistory = false;
        else range = was;   // the pictures shown stay those of before
        tell();
      });
    }
    function act(what, value) {
      var none = !frames.length;
      if (what === 'close') closeViewer();
      else if (what === 'range') { if (value !== range && (value === HISTORY_DAY || value === HISTORY_MONTH)) load(value); }
      else if (none) return;
      else if (what === 'pause') { if (playing) setPlaying(false); }
      else if (what === 'play') setPlaying(!playing);
      else if (what === 'step') { setPlaying(false); step(value < 0 ? -1 : 1); }
      else if (what === 'end') { setPlaying(false); show(value < 0 ? 0 : frames.length - 1, value < 0 ? 1 : -1); }
      else if (what === 'seek') { setPlaying(false); var i = Math.round(+value) || 0; show(i, i < at ? -1 : 1); }
    }

    // The wheel zooms into the picture under the hand (up to ZOOM_MAX), a
    // drag moves it then, or goes through a panorama (a double click zooms
    // too, see below). Down to ZOOM_MIN it gets smaller than the view, in
    // its middle. A click closes it, but not the end of a drag, nor while
    // zoomed in or out.
    var zoom = 1, tx = 0, ty = 0, down = null;
    function setZoom(z, cx, cy) {
      var r = img.getBoundingClientRect();
      var w = img.offsetWidth, h = img.offsetHeight;
      var ox = r.left - tx, oy = r.top - ty;          // the picture's place unzoomed
      var lx = (cx - ox - tx) / zoom, ly = (cy - oy - ty) / zoom;
      zoom = Math.max(ZOOM_MIN, Math.min(ZOOM_MAX, z));
      if (Math.abs(zoom - 1) < 0.02) zoom = 1;
      tx = cx - ox - zoom * lx;
      ty = cy - oy - zoom * ly;
      place(w, h);
    }
    function place(w, h) {
      if (zoom <= 1) {
        // Smaller than the view: in its middle.
        tx = (w - zoom * w) / 2;
        ty = (h - zoom * h) / 2;
      } else {
        tx = Math.min(0, Math.max(w - zoom * w, tx));
        ty = Math.min(0, Math.max(h - zoom * h, ty));
      }
      img.style.transform = zoom !== 1 ? 'translate(' + tx + 'px, ' + ty + 'px) scale(' + zoom + ')' : '';
      v.classList.toggle('lv-cam-viewer-zoomed', zoom > 1);
    }
    pane.addEventListener('wheel', function (e) {
      e.preventDefault();
      setZoom(zoom * Math.pow(1.0015, -e.deltaY), e.clientX, e.clientY);
    }, { passive: false });
    pane.addEventListener('pointerdown', function (e) { down = [e.clientX, e.clientY, pane.scrollLeft, tx, ty]; });
    pane.addEventListener('pointermove', function (e) {
      if (!down || e.buttons !== 1) return;
      if (zoom > 1) {
        tx = down[3] + e.clientX - down[0];
        ty = down[4] + e.clientY - down[1];
        place(img.offsetWidth, img.offsetHeight);
      } else if (v.classList.contains('lv-cam-viewer-wide')) {
        pane.scrollLeft = down[2] - (e.clientX - down[0]);
      }
    });
    // The close waits for a second click, so that a double click zooms
    // and never falls through to the map.
    var closing = 0;
    pane.addEventListener('click', function (e) {
      e.stopPropagation();
      if (closing) { clearTimeout(closing); closing = 0; }
      if (e.detail > 1) return;
      if (down && Math.abs(e.clientX - down[0]) + Math.abs(e.clientY - down[1]) > 5) return;
      if (zoom !== 1) return;
      closing = setTimeout(function () { closing = 0; closeViewer(); }, DOUBLE_CLICK_MS);
    });
    // As on the map: a double click zooms in twice under the hand, with
    // Shift out twice.
    pane.addEventListener('dblclick', function (e) {
      e.preventDefault();
      e.stopPropagation();
      setZoom(e.shiftKey ? zoom / 2 : zoom * 2, e.clientX, e.clientY);
    });
    document.body.appendChild(v);
    viewer = {
      v: v, img: img, cam: camUrl, act: act,
      live: function () { return !frames.length; },
      stop: function () { asked++; playing = false; if (timer) { clearTimeout(timer); timer = 0; } }
    };
    document.title = 'camview:1';   // the widget clears the bars off the picture
    tell();
    if (hasHistory) load(HISTORY_DAY);
  }
  /** The widget's time bar, while a webcam is shown in large: what, and
      its value ('play'; 'step' -1 or 1; 'end' -1 or 1; 'seek' index;
      'range' 'day' or 'month'; 'close'). */
  window.camHist = function (what, value) { if (viewer) viewer.act(what, value); };
  // Escape closes it, the arrows, Home, End and space go through the past
  // pictures, before the page's own shortcuts see the keys.
  window.addEventListener('keydown', function (e) {
    if (!viewer) return;
    var k = e.key, a = null;
    if (k === 'Escape') a = ['close'];
    else if (k === 'ArrowLeft' || k === 'ArrowRight') a = ['step', k === 'ArrowLeft' ? -1 : 1];
    else if (k === 'Home' || k === 'End') a = ['end', k === 'Home' ? -1 : 1];
    else if (k === ' ') a = ['play'];
    if (!a) return;
    e.stopPropagation();
    e.preventDefault();
    if (!e.repeat || a[0] === 'step') viewer.act(a[0], a[1]);
  }, true);

  // Pages asked of the widget: the map page may not read another site's
  // page (CORS), the widget may. page -> [{ resolve, reject }]
  var asked = new Map();
  var ASK_TIMEOUT_MS = 20000;
  function askPage(url) {
    return new Promise(function (resolve, reject) {
      var waiting = asked.get(url);
      if (!waiting) { waiting = []; asked.set(url, waiting); console.log('[webcam-page] ' + url); }
      var entry = { resolve: resolve, reject: reject };
      waiting.push(entry);
      setTimeout(function () {
        var list = asked.get(url);
        var at = list ? list.indexOf(entry) : -1;
        if (at < 0) return;
        list.splice(at, 1);
        if (!list.length) asked.delete(url);
        reject(new Error('timeout'));
      }, ASK_TIMEOUT_MS);
    });
  }
  /** The widget's answer: the meta tags of the page, empty when it did not read. */
  window.webcamPageMeta = function (url, meta) {
    var list = asked.get(url);
    if (!list) return;
    asked.delete(url);
    var picture = meta ? ogImage(meta, url) : null;
    list.forEach(function (e) { if (picture) e.resolve(picture); else e.reject(new Error('no og:image')); });
  };

  /** A promise of the address of the picture to show now, fetched anew: the
      picture's own, or the one a known webcam page names (read again each
      time, since its address changes with each shot). */
  function pictureNow(cam, kind) {
    if (kind === PICTURE) return latest(cam.url);
    return askPage(cam.url).then(latest);
  }

  /** The credit of a listed camera: its source and the source's licence,
      linked. An OpenStreetMap camera's picture is its owner's: the site it
      comes from is named too. */
  function creditOf(cam) {
    var src = cam.src || 0, box = el('span', 'lv-cam-credit');
    var host = '';
    try { host = new URL(cam.url).hostname.replace(/^www\./, ''); } catch (e) { /* named by its source only */ }
    if (src < 0) {
      // A camera of a list of the user's: that list's source.
      var own = cam.creditLink ? el('a', 'lv-cam-licence', cam.credit) : document.createTextNode(cam.credit || host);
      if (cam.creditLink) { own.href = cam.creditLink; own.target = '_blank'; own.rel = 'noopener noreferrer'; }
      box.appendChild(own);
      return box;
    }
    box.appendChild(document.createTextNode(src === 0 && host ? host + ' · ' + SOURCES[0] : SOURCES[src]));
    var lic = LICENCES[src];
    if (lic) {
      var a = el('a', 'lv-cam-licence', lic[0]);
      a.href = lic[1];
      a.target = '_blank';
      a.rel = 'noopener noreferrer';
      box.appendChild(document.createTextNode(' · '));
      box.appendChild(a);
    }
    return box;
  }

  function openCam(i, ll) {
    var cams = all(), cam = cams[i];
    if (!cam) return;
    var user = i >= (listed || []).length;
    var kind = user ? kindOf(cam.url) : cam.kind;
    if (kind === PAGE && !user && !pageHasPicture(cam.url)) return;
    setShown(true);   // a click: it is seen
    var fromPage = kind === PAGE && pageHasPicture(cam.url);
    var box = el('div', 'lv-cam-box');
    var head = el('div', 'lv-cam-head');
    head.appendChild(el('span', 'lv-cam-name', cam.name || tr('webcam', 'Webcam')));
    if (cam.ele !== null && cam.ele !== undefined) head.appendChild(el('span', 'lv-cam-ele', cam.ele + ' m'));
    box.appendChild(head);
    if (kind !== PAGE || fromPage) {
      var frame = el('div', 'lv-cam-frame');
      var img = el('img');
      var note = el('div', 'lv-cam-note', tr('loading', 'Loading…'));
      img.alt = '';
      img.referrerPolicy = 'no-referrer';
      img.addEventListener('load', function () { note.style.display = 'none'; img.style.display = ''; });
      var offline = function () { img.style.display = 'none'; note.style.display = ''; note.textContent = tr('webcamOffline', 'No picture right now'); };
      img.addEventListener('error', offline);
      img.title = tr('webcamEnlarge', 'Enlarge');
      img.addEventListener('click', function () { if (img.src) openViewer(img.src, cam.name || tr('webcam', 'Webcam'), cam.url, kind === STREAM); });
      img.style.display = 'none';
      if (kind === STREAM) { img.setAttribute('data-stream', cam.url); img.src = cam.url; }
      else pictureNow(cam, kind).then(function (src) { if (box.isConnected) img.src = src; }, offline);
      frame.appendChild(img);
      frame.appendChild(note);
      box.appendChild(frame);
    }
    var foot = el('div', 'lv-cam-foot');
    var link = el('a', 'lv-cam-link', tr('webcamSource', 'Open the source'));
    link.href = cam.page || cam.url;
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    foot.appendChild(link);
    if (user) {
      var del = el('button', 'lv-cam-del', tr('webcamRemove', 'Remove'));
      del.addEventListener('click', function () { removeOwn(i - (listed || []).length); });
      foot.appendChild(del);
    } else {
      foot.appendChild(creditOf(cam));
    }
    box.appendChild(foot);
    var pop = newPopup(ll, 'lv-cam-popup', box);
    dragBy(pop, head);
    showCam(i);
    pop.on('close', function () { if (shown === i) showCam(-1); });
    if (kind === PICTURE || fromPage) {
      refreshNow = function () {
        if (!mapShown) return;
        // The next one fetched aside, swapped in once it has come: no blank box between two.
        pictureNow(cam, kind).then(function (src) {
          var next = new Image();
          next.referrerPolicy = 'no-referrer';
          next.onload = function () {
            if (!img.isConnected) return;
            img.src = next.src;
            // The large view follows, unless it goes through the past ones.
            var shown = viewer;
            if (!shown || !shown.live() || shown.cam !== cam.url) return;
            var own = unshot(next.src), big = largeUrl(own);
            if (big === own) shown.img.src = next.src;
            else latest(big).then(function (shot) { if (viewer === shown && shown.live()) shown.img.src = shot; }, function () {});
          };
          next.src = src;
        }, function () {});
      };
      refreshTimer = setInterval(refreshNow, REFRESH_MS);
    }
  }

  // ---- The user's cameras ----
  function saveOwn() {
    console.log('[webcams] ' + JSON.stringify(own));
    apply();
  }
  function removeOwn(k) {
    if (k < 0 || k >= own.length) return;
    own.splice(k, 1);
    closePopup();
    unspread();
    saveOwn();
  }
  function addForm(ll) {
    var form = el('form', 'lv-cam-box lv-cam-form');
    form.noValidate = true;   // its own message, in the widget's language
    form.appendChild(el('div', 'lv-cam-name', tr('webcamAdd', 'Add a webcam here')));
    var name = el('input');
    name.placeholder = tr('webcamName', 'Name');
    name.maxLength = 80;
    var url = el('input');
    url.placeholder = tr('webcamUrl', 'Picture, stream or page address');
    url.type = 'url';
    var err = el('div', 'lv-cam-note');
    err.style.display = 'none';
    var row = el('div', 'lv-cam-foot');
    var ok = el('button', 'lv-cam-add', tr('webcamAddBtn', 'Add'));
    ok.type = 'submit';
    var cancel = el('button', 'lv-cam-del', tr('cancel', 'Cancel'));
    cancel.type = 'button';
    cancel.addEventListener('click', closePopup);
    row.appendChild(cancel);
    row.appendChild(ok);
    [name, url, err, row].forEach(function (n) { form.appendChild(n); });
    form.addEventListener('submit', function (ev) {
      ev.preventDefault();
      if (!validUrl(url.value)) {
        err.textContent = tr('webcamBadUrl', 'The address must start with http:// or https://');
        err.style.display = '';
        url.focus();
        return;
      }
      if (own.length >= MAX_USER) return;
      own.push({ lon: +ll.lng.toFixed(5), lat: +ll.lat.toFixed(5), name: name.value.trim(), url: url.value.trim() });
      closePopup();
      saveOwn();
    });
    newPopup(ll, 'lv-cam-popup', form);
    setTimeout(function () { name.focus(); }, 0);
  }

  // ---- The button ----
  function render() { if (btn) btn.classList.toggle('active', on); }
  window.setWebcams = function (value) {
    value = !!value;
    if (value === on) return;
    on = value;
    render();
    apply();
  };
  /** The user's cameras from QML (its settings changed elsewhere). */
  window.setUserWebcams = function (saved) {
    var next = userCams(saved);
    if (JSON.stringify(next) === JSON.stringify(own)) return;
    own = next;
    unspread();
    apply();
  };
  /** The user's lists from QML (JSON text, as readLists takes it): the
      cameras read again. */
  window.setWebcamLists = function (saved) {
    var next = readLists(saved);
    if (JSON.stringify(next) === JSON.stringify(lists)) return;
    lists = next;
    listGen++;
    listed = null; listLoading = false; listFailed = false;
    closePopup();
    unspread();
    apply();
  };
  /** The sources turned off in the settings ("3,12"). */
  window.setWebcamSourcesOff = function (saved) {
    var next = offSources(saved);
    if (JSON.stringify(next) === JSON.stringify(off)) return;
    off = next;
    if (shown >= 0 && listed && shown < listed.length && isOff(listed[shown], off)) closePopup();
    unspread();
    apply();
  };
  if (btn) {
    btn.title = tr('webcams', 'Webcams') + ' · ' + tr('webcamAddHint', 'right click on the map to add one');
    btn.addEventListener('click', function () {
      window.setWebcams(!on);
      document.title = 'cams:' + (on ? '1' : '0');
    });
    render();
  }

  // The map's events, as soon as there is a map: its 'load' (onMapReady)
  // waits for every first tile, and a right click before it was lost.
  // The cameras go on once the base style has come: 'load' also waits for
  // the radar's tiles, which may never come when its server is down.
  var wired = false;
  function wire() {
    var m = map();
    if (wired || !m) return;
    wired = true;
    m.on('style.load', apply);
    // A count's picture made when the map asks for it. MapLibre 6 takes it
    // from this resolver: an image added by a 'styleimagemissing' listener
    // comes too late there (badges of 1000 cameras and more stayed away).
    if (m.setMissingStyleImageResolver) m.setMissingStyleImageResolver(function (id) { onMissingImage({ id: id }); });
    else m.on('styleimagemissing', onMissingImage);
    m.on('styledata', keepOnTop);
    // A click on a camera or a group: preventDefault tells the map's other
    // click handlers (the alerts' box) that it was taken.
    m.on('click', function (e) {
      var hit = hitAt(e.point);
      if (!hit) return;
      e.preventDefault();
      var p = hit.properties, ll = hit.geometry.coordinates;
      if (p.cluster) zoomTo(p.cluster_id, ll);
      else openCam(p.i, ll);
    });
    var pointing = false;
    m.on('mousemove', function (e) {
      if (e.originalEvent.buttons) return;
      var now = !!hitAt(e.point);
      if (now === pointing) return;
      pointing = now;
      m.getCanvas().style.cursor = now ? 'pointer' : '';
    });
    // The theme's colors changed: the pictures drawn again.
    new MutationObserver(function () { if (on && m.getLayer(GROUPS)) ensureImages(m); })
      .observe(document.body, { attributes: true, attributeFilter: ['class', 'style'] });
    // The beams of spread cameras turn with the map (see .lv-cam-dir).
    var turn = function () { m.getContainer().style.setProperty('--lv-bearing', m.getBearing()); };
    m.on('rotate', turn);
    turn();
    m.on('zoomstart', unspread);
    m.on('click', unspread);
    // A right click without a drag (a right drag turns the map): the
    // contextmenu event comes at the press on Linux, before any drag.
    var press = null;
    m.on('mousedown', function (e) { press = e.originalEvent.button === 2 ? e.point : null; });
    m.on('mouseup', function (e) {
      var at = press;
      press = null;
      if (!on || !at || e.originalEvent.button !== 2) return;
      if (Math.abs(e.point.x - at.x) + Math.abs(e.point.y - at.y) > 5) return;
      addForm(e.lngLat);
    });
  }
  wire();
  _widgetAdapter.onMapReady(function () { wire(); apply(); });
  // A new base map drops the source: put back.
  _widgetAdapter.onRestyle(function () { unspread(); colorsKey = ''; groupImages.clear(); apply(); });

  return { kindOf: kindOf, userCams: userCams, isOn: function () { return on; }, count: function () { return all().length; } };
})();
