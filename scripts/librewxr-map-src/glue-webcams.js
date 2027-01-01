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
// The button is reported to QML through the title ("cams:1:photo": on or not, what is shown),
// the user's cameras through the console ("[webcams] " + JSON).
var WidgetWebcams = (function () {
  'use strict';
  var LIST_URL = 'vendor/webcams.json.gz';
  var REFRESH_MS = 60000;
  var SLOW_PHOTO_MS = 6000, SLOW_VIDEO_MS = 8000;   // a camera opened that has not shown by then is given up
  var MAX_USER = 20000;
  var MAX_LISTS = 200; // lists of the user's read at most (a country's list each, say)
  var PICTURE = 0, STREAM = 1, PAGE = 2, VIDEO = 3;

  /** PICTURE, STREAM, VIDEO or PAGE for an address. */
  function kindOf(url) {
    var path = String(url).split(/[?#]/)[0];
    if (/\.(jpe?g|png|webp|gif)$/i.test(path)) return PICTURE;
    if (/\.(mp4|m4v|webm|m3u8)$/i.test(path)) return VIDEO;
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

  /** The video clip that goes with the picture a page names, or null: the
      video cameras of Skaping keep each clip beside its first picture,
      in a folder by day only (their photos have one more, by size). */
  function clipOf(picture) {
    var m = /^(https:\/\/skaping\.s3\.gra\.io\.cloud\.ovh\.net\/[^?#]+\/\d{4}\/\d\d\/\d\d\/\d\d-\d\d)\.jpg([?#]|$)/.exec(String(picture));
    return m ? m[1] + '.mp4' : null;
  }
  /** The address of the video a photo camera also has, or null: the one
      its list gives, or the clip beside the picture (London's, TfL). */
  function videoOf(cam) {
    if (cam.video) return cam.video;
    var m = /^(https:\/\/s3-eu-west-1\.amazonaws\.com\/jamcams\.tfl\.gov\.uk\/[\w.]+)\.jpg$/.exec(String(cam.url));
    return m ? m[1] + '.mp4' : null;
  }
  function isHls(url) { return /\.m3u8([?#]|$)/i.test(String(url)); }
  /** When a Skaping clip was taken, the camera's own time (as historyOf
      gives it), or null. */
  function clipTime(url) {
    var m = /^https:\/\/skaping\.s3\.[^?#]+\/(\d{4})\/(\d\d)\/(\d\d)\/(\d\d)-(\d\d)\.mp4([?#]|$)/.exec(String(url));
    return m ? Date.UTC(+m[1], m[2] - 1, +m[3], +m[4], +m[5]) : null;
  }
  /** The wall time of a web date (a Last-Modified header), or null. */
  function fileTime(text) {
    var ms = text ? Date.parse(text) : NaN;
    return isNaN(ms) ? null : wallOf(ms);
  }
  /** Whether a camera gives a video (a live stream included) rather than
      pictures. */
  function isVideo(cam) {
    // The user's own say ("type", My webcams), else guessed.
    if (cam.type === 'video' || cam.type === 'picture') return cam.type === 'video';
    var own = kindOf(cam.url);
    return cam.kind === VIDEO || cam.kind === STREAM || own === VIDEO || own === STREAM || /^https?:\/\/([^\/?#:]+\.)?skaping\.com\/.*\/video(pano|-|\/|$)/i.test(String(cam.url));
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
    'DriveBC, Province of British Columbia', 'Caltrans', 'Transport Department, DATA.GOV.HK',
    'CITA', 'SITG, République et canton de Genève', 'Open Data Euskadi', 'MeteoGalicia', 'Calle 30, Ayuntamiento de Madrid',
    'Ayuntamiento de Málaga', 'Concello de Vigo', 'Métropole de Lyon'];
  // The licence a source's list is under, by its index in SOURCES: [name, link].
  var LICENCES = {
    0: ['ODbL', 'https://www.openstreetmap.org/copyright'],
    7: ['CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/'],
    9: ['CC BY', 'https://nap.dgt.es/dataset/camaras-dgt-datex2-v3-7'],
    10: ['OGL', 'https://tfl.gov.uk/corporate/terms-and-conditions/transport-data-service'],
    18: ['OGL-BC', 'https://www2.gov.bc.ca/gov/content/data/open-data/open-government-licence-bc'],
    19: ['Public domain', 'https://dot.ca.gov/conditions-of-use'],
    20: ['DATA.GOV.HK terms', 'https://data.gov.hk/en/terms-and-conditions'],
    21: ['CC0', 'https://creativecommons.org/publicdomain/zero/1.0/'],
    22: ['SITG open data terms', 'https://sitg.ge.ch/donnees/infomob-camera'],
    23: ['CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/'],
    24: ['CC BY-SA 4.0', 'https://creativecommons.org/licenses/by-sa/4.0/'],
    25: ['CC BY 4.0', 'https://creativecommons.org/licenses/by/4.0/'],
    26: ['CC BY-SA 4.0', 'https://creativecommons.org/licenses/by-sa/4.0/'],
    27: ['ODC-BY', 'https://opendatacommons.org/licenses/by/1-0/'],
    28: ['Licence Ouverte', 'https://www.etalab.gouv.fr/licence-ouverte-open-licence']
  };
  // The continents of the widget's list (its rows' tenth field).
  var CONTINENTS = ['eu', 'as', 'af', 'na', 'sa', 'oc', 'an'];

  /** The categories of a camera, from its "cat" (a text or a list of them),
      as the settings read them (camPlaces.js): at most 20, each one once. */
  function catsOf(cat) {
    var out = [];
    (Array.isArray(cat) ? cat : [cat]).forEach(function (c) {
      var t = typeof c === 'string' ? c.replace(/\|/g, ' ').trim().slice(0, 40) : '';
      if (t && out.indexOf(t) < 0 && out.length < 20) out.push(t);
    });
    return out;
  }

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
        var cam = { lon: c[0], lat: c[1], name: c[2] || '', url: c[3], kind: c[4] === STREAM || c[4] === PAGE || c[4] === VIDEO ? c[4] : PICTURE,
          ele: isFinite(c[5]) && c[5] !== null ? c[5] : null,
          page: validUrl(c[6]) ? c[6] : null, src: SOURCES[c[7]] ? c[7] : (mine ? -1 : 0),
          dir: typeof c[8] === 'number' && c[8] >= 0 && c[8] <= 360 ? c[8] % 360 : null,
          ct: CONTINENTS.indexOf(c[9]) >= 0 ? c[9] : null,
          co: typeof c[10] === 'string' && c[10] ? c[10].slice(0, 60) : null };
        if (validUrl(c[11])) cam.video = c[11];
        var cats = catsOf(c[12]);
        if (cats.length) cam.cat = cats;
        return cam;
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
      off as zoneOff gives it. A list of My webcams (my, see myListCams)
      says so, and whether all its cameras go through the stream script. */
  function readLists(saved) {
    var list = saved;
    if (typeof saved === 'string') {
      try { list = JSON.parse(saved || '[]'); } catch (e) { list = []; }
    }
    if (!Array.isArray(list)) return [];
    return list.map(function (l) {
      return typeof l === 'string' ? { url: l, off: null } : (l && typeof l.url === 'string' ? l : null);
    }).filter(function (l) { return l && /^(file:\/\/\/|https?:\/\/)\S+$/i.test(l.url.trim()); })
      .map(function (l) {
        var list = { url: l.url.trim(), off: zoneOff(l.off) };
        if (l.my) { list.my = true; list.script = !!l.script; }
        return list;
      }).slice(0, MAX_LISTS);
  }
  /** Their addresses alone. */
  function listUrls(saved) {
    return readLists(saved).map(function (l) { return l.url; });
  }
  /** The places of a list turned off, as saved: "eu|France" for a
      country, "eu|" for the cameras of a continent without one, "|" for
      those without either; "@beach|eu|France" for one category of it
      ("@|eu|France": those without any). { 'eu|France': 1 }, or null. */
  function zoneOff(saved) {
    if (!Array.isArray(saved)) return null;
    var off = null;
    saved.forEach(function (t) {
      if (typeof t !== 'string' || t.indexOf('|') < 0 || t.length > 120) return;
      (off = off || {})[t] = 1;
    });
    return off;
  }
  /** Whether a camera of a list is turned off in it. A list with categories
      (byCat, see withCats) is chosen by country and by category apart:
      on in either, by one of its categories, is enough to show it. */
  function inZoneOff(cam, off, byCat) {
    if (!off) return false;
    var place = (cam.ct || '') + '|' + (cam.co || '');
    if (!off[place]) return false;
    return !byCat || (cam.cat || ['']).every(function (c) { return !!off['@' + c + '|' + place]; });
  }
  /** Whether a camera of a list has a category. */
  function withCats(cams) { return cams.some(function (cam) { return !!cam.cat; }); }
  /** The cameras of a list left on. */
  function zoneOn(cams, off) {
    if (!off) return cams;
    var byCat = withCats(cams);
    return cams.filter(function (cam) { return !inZoneOff(cam, off, byCat); });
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


  /** The id of the YouTube video a link or an embed code points to, or null. */
  function youtubeOf(text) {
    var m = /(?:youtube(?:-nocookie)?\.com\/(?:watch\?(?:[^\s\"'<>]*&)?v=|live\/|embed\/|shorts\/)|youtu\.be\/)([\w-]{11})(?![\w-])/i.exec(String(text || ''));
    return m ? m[1] : null;
  }

  /** The code a webcam site gives to show a camera elsewhere, a picture
      in a link: { url, page, name }, or null. */
  function embedOf(text) {
    var tube = youtubeOf(text);
    if (tube) return { url: 'https://i.ytimg.com/vi/' + tube + '/hqdefault.jpg', page: 'https://www.youtube.com/watch?v=' + tube, name: '' };
    var a = /<a\b[^>]*>/i.exec(String(text)), img = /<img\b[^>]*>/i.exec(String(text));
    if (!a || !img) return null;
    var attr = function (tag, key) {
      var m = new RegExp('\\s' + key + '\\s*=\\s*(["\'])(.*?)\\1', 'i').exec(tag);
      return m ? m[2].replace(/&quot;/g, '"').replace(/&#0?39;/g, "'").replace(/&amp;/g, '&').trim() : '';
    };
    var url = attr(img[0], 'src'), page = attr(a[0], 'href');
    return validUrl(url) && validUrl(page) ? { url: url, page: page, name: attr(img[0], 'alt').slice(0, 80) } : null;
  }

  /** The user's cameras as saved (JSON text or array), the bad ones left
      out: [{ lon, lat, name, url }], and page for those that have one. */
  function userCams(saved) {
    var list = saved;
    if (typeof saved === 'string') {
      try { list = JSON.parse(saved || '[]'); } catch (e) { list = []; }
    }
    if (!Array.isArray(list)) return [];
    return list.filter(function (c) {
      return c && isFinite(c.lon) && isFinite(c.lat) && Math.abs(c.lat) <= 90 && Math.abs(c.lon) <= 180 && validUrl(c.url);
    }).slice(0, MAX_USER).map(function (c) {
      var cam = { lon: +c.lon, lat: +c.lat, name: String(c.name || '').slice(0, 80), url: c.url.trim() };
      if (validUrl(c.page)) cam.page = c.page.trim();
      if (c.script) cam.script = 1;     // through the user's stream script
      if (c.controls === 0) cam.controls = 0;   // YouTube's own controls hidden
      if (c.type === 'video' || c.type === 'picture') cam.type = c.type;
      // Its place (my-webcams.sh), for the places turned off in the settings.
      if (typeof c.ct === 'string') cam.ct = CONTINENTS.indexOf(c.ct) >= 0 ? c.ct : null;
      if (typeof c.co === 'string') cam.co = c.co.slice(0, 60) || null;
      var cats = catsOf(c.cat);
      if (cats.length) cam.cat = cats;
      // Placed at (my-webcams.sh): kept, so a place chosen by hand stays.
      if (Array.isArray(c.at) && c.at.length === 2 && isFinite(c.at[0]) && isFinite(c.at[1])) cam.at = [+c.at[0], +c.at[1]];
      return cam;
    });
  }

  /** The cameras of a list added to My webcams, as the user's own are:
      its file is either a list of cameras as my-webcams.json, or one in
      the format of the widget's list. Any page is kept, unlike in decode:
      the widget opens it, or the stream script plays it. script: all of
      them go through that script, else those that say so. Credited to
      the list, whose file only the user changes. */
  function myListCams(data, script, name, url) {
    // Its cameras can be changed one by one in a plain list, not compressed.
    var file = String(url || '').split(/[?#]/)[0];
    var edit = Array.isArray(data) && /^file:/i.test(file) && !/\.(gz|tgz)$/i.test(file);
    var rows = data && data.v === 1 && Array.isArray(data.c) ? data.c : null;
    var given = rows ? rows.filter(Array.isArray).map(function (c) {
      var cam = { lon: c[0], lat: c[1], name: c[2], url: c[3], ct: c[9], co: c[10], cat: c[12], row: c };
      if (c[4] === STREAM || c[4] === VIDEO) cam.type = 'video';
      return cam;
    }) : Array.isArray(data) ? data : [];
    // One at a time, as userCams leaves the bad ones out.
    var cams = [];
    given.some(function (g, at) {
      var cam = userCams([g])[0], c = g && g.row;
      if (!cam) return false;
      if (c) {
        if (c[4] === PICTURE || c[4] === STREAM || c[4] === PAGE || c[4] === VIDEO) cam.kind = c[4];
        if (typeof c[5] === 'number') cam.ele = c[5];
        if (validUrl(c[6])) cam.source = c[6].trim();
        if (validUrl(c[11])) cam.video = c[11].trim();
      }
      if (script) cam.script = 1;
      // A page through the script is a video, unless it says otherwise.
      if (cam.script && !cam.type && userKind(cam) === PAGE) cam.type = 'video';
      if (edit) cam.entry = { list: file, i: at, raw: g };
      cam.src = -1;
      cam.credit = String((rows && data.source) || name || '').slice(0, 80);
      cam.creditLink = rows && validUrl(data.link) ? data.link : null;
      cams.push(cam);
      return cams.length >= MAX_USER;
    });
    return cams;
  }
  /** A camera as the form gives it: old's fields kept, those it does not
      show included (its place, already found). */
  function formCam(old, f) {
    var cam = {};
    Object.keys(old || {}).forEach(function (k) { cam[k] = old[k]; });
    cam.name = String(f.name || '').trim().slice(0, 80);
    cam.url = f.url.trim();
    cam.type = f.type;
    if (f.page) cam.page = f.page; else delete cam.page;
    if (f.script) cam.script = 1; else delete cam.script;
    if (f.controls === false) cam.controls = 0; else delete cam.controls;
    if (f.cat && f.cat.length) cam.cat = f.cat.slice(); else delete cam.cat;
    return cam;
  }
  /** The lists a camera can be added to, from QML (JSON): [{ url, name, on,
      part }], part: some of its places are turned off. */
  function readTargets(saved) {
    var list = null;
    try { list = JSON.parse(saved || '[]'); } catch (e) { /* none */ }
    return (Array.isArray(list) ? list : []).filter(function (t) { return t && /^file:\/\/\//i.test(t.url); })
      .map(function (t) { return { url: t.url, name: String(t.name || listName(t.url)), on: t.on !== false, part: !!t.part }; });
  }
  /** What a camera of the user's gives: as its list says, else guessed. */
  function userKind(cam) { return cam.kind === undefined ? kindOf(cam.url) : cam.kind; }
  /** The user's own cameras shown, then those of the lists added to them;
      an address already there is not shown twice. */
  function withMyLists(own, listed) {
    if (!listed.length) return own;
    var seen = {};
    own.forEach(function (c) { seen[c.url] = 1; });
    return own.concat(listed.filter(function (c) {
      if (seen[c.url]) return false;
      return (seen[c.url] = 1);
    }));
  }

  /** Which of the user's cameras the settings hide, as saved (JSON, the
      same as a list's: { on: false } for all of them, { off: ["eu|France"] }
      for places): true for all, the places as zoneOff gives them, or null. */
  function mineOff(saved) {
    var s = saved;
    if (typeof saved === 'string') {
      try { s = JSON.parse(saved || '{}'); } catch (e) { s = null; }
    }
    if (!s || typeof s !== 'object') return null;
    return s.on === false ? true : zoneOff(s.off);
  }
  /** The user's cameras shown: those the settings do not hide. */
  function shownMine(own, hide) {
    if (hide === true) return [];
    return zoneOn(own, hide);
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

  /** What the map shows, as saved: 'photo', 'video', or '' for both. */
  function camKinds(saved) { return saved === 'photo' || saved === 'video' ? saved : ''; }
  /** Whether a camera gives what kinds asks for; one with both a photo
      and a video always does. */
  function ofKinds(c, kinds) {
    if (!kinds) return true;
    if (kinds === 'video') return isVideo(c) || !!videoOf(c);
    if (c.type === 'video' || c.type === 'picture') return c.type === 'picture';
    var kind = c.kind === undefined ? kindOf(c.url) : c.kind;
    return kind === PICTURE || kind === PAGE;
  }

  /** The GeoJSON of all cameras: listed ones then the user's, each with
      its index (i) in that order, user: 1 for the user's, d, where it
      looks, when known, and v: 1 for a video. Cameras of the widget's list from a source in off
      are left out; those of the user's lists are not (they have their own
      switch). A picture address already shown is not shown again: the
      first list has it, and the next one when the first one's is off.
      Only those that give what kinds asks for (camKinds). */
  function toGeoJSON(listed, own, off, kinds) {
    var features = [], seen = {};
    function props(c, i, user) {
      var p = { i: i, user: user };
      if (!user && c.dir !== null && c.dir !== undefined) p.d = c.dir;
      if (isVideo(c) || videoOf(c)) p.v = 1;
      return p;
    }
    listed.forEach(function (c, i) {
      if (isOff(c, off) || !ofKinds(c, kinds)) return;
      if (c.url && seen[c.url]) return;
      if (c.url) seen[c.url] = 1;
      features.push({ type: 'Feature', geometry: { type: 'Point', coordinates: [c.lon, c.lat] }, properties: props(c, i, 0) });
    });
    own.forEach(function (c, i) {
      if (!ofKinds(c, kinds)) return;
      features.push({ type: 'Feature', geometry: { type: 'Point', coordinates: [c.lon, c.lat] }, properties: props(c, listed.length + i, 1) });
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
  /** The first picture of list to come, from i on in direction d:
      landed(its index), or none() past the end. Those that do not come are
      marked bad and not asked for again. get(url, ok, ko) loads one.
      Returns a function that gives up. */
  function lookFor(list, i, d, get, landed, none) {
    var off = false;
    function next() {
      while (list[i] && list[i].bad) i += d;
      if (!list[i]) { none(); return; }
      get(list[i].url, function () { if (!off) landed(i); }, function () {
        list[i].bad = true;
        if (!off) next();
      });
    }
    next();
    return function () { off = true; };
  }
  /** The first of tries (times) that has(t) says is there, or null. */
  function firstThere(tries, has) {
    return tries.reduce(function (p, t) {
      return p.then(function (got) { return got !== null ? got : has(t).then(function (ok) { return ok ? t : null; }); });
    }, Promise.resolve(null));
  }
  /** The times among slots, each within 3 minutes, that has(t) says are
      there, 8 slots asked about at once. */
  function timesThere(slots, has) {
    var out = [], next = 0;
    function work() {
      if (next >= slots.length) return Promise.resolve();
      var i = next++, s = slots[i];
      return firstThere([0, 1, -1, 2, -2, 3, -3].map(function (m) { return s + m * MIN_MS; }), has)
        .then(function (t) { out[i] = t; return work(); });
    }
    var all = [];
    for (var k = 0; k < 8; k++) all.push(work());
    return Promise.all(all).then(function () {
      return out.filter(function (t, i) { return t !== null && out.indexOf(t) === i; });
    });
  }
  /** Pictures made at a camera's own pace, some minutes off the hour: the
      pace is read from the last 65 minutes, then only the pictures there
      are kept. has(t): a promise of whether the one of time t is there. */
  function pacedFrames(last, range, urlAt, has) {
    var minutes = [];
    for (var m = 65; m >= 0; m--) minutes.push(last - m * MIN_MS);
    return Promise.all(minutes.map(has)).then(function (ok) {
      var found = minutes.filter(function (t, i) { return ok[i]; }), gap = 60;
      for (var i = 1; i < found.length; i++) gap = Math.min(gap, (found[i] - found[i - 1]) / MIN_MS);
      var step = [10, 15, 20, 30, 60].reduce(function (a, b) { return Math.abs(b - gap) < Math.abs(a - gap) ? b : a; }) * MIN_MS;
      var slots = [], t;
      if (range === HISTORY_MONTH) {
        for (var d = 29; d >= 0; d--) {
          var noon = Math.floor(last / DAY_MS) * DAY_MS + 12 * 3600000 - d * DAY_MS;
          t = last + Math.round((noon - last) / step) * step;
          if (t <= last) slots.push(t);
        }
      } else {
        for (t = last - Math.ceil(DAY_MS / step - 1) * step; t <= last; t += step) slots.push(t);
      }
      return timesThere(slots, has);
    }).then(function (times) { return times.map(function (t) { return { t: t, url: urlAt(t) }; }); });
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
    module.exports = { kindOf: kindOf, embedOf: embedOf, youtubeOf: youtubeOf, myListCams: myListCams, formCam: formCam, clockShift: clockShift, readTargets: readTargets, userKind: userKind, withMyLists: withMyLists, zoneOn: zoneOn, mineOff: mineOff, shownMine: shownMine, clipOf: clipOf, clipTime: clipTime, fileTime: fileTime, isVideo: isVideo, videoOf: videoOf, camKinds: camKinds, ofKinds: ofKinds, validUrl: validUrl, pageHasPicture: pageHasPicture, ogImage: ogImage, spreadOffsets: spreadOffsets, decode: decode, userCams: userCams, toGeoJSON: toGeoJSON, offSources: offSources, isOff: isOff, listUrls: listUrls, readLists: readLists, zoneOff: zoneOff, inZoneOff: inZoneOff, listName: listName, mergeLists: mergeLists, shotUrl: shotUrl, unshot: unshot, largeUrl: largeUrl,
      historyOf: historyOf, windyFrames: windyFrames, panomaxDayFrames: panomaxDayFrames, panomaxMonthFrames: panomaxMonthFrames,
      roundshotLatest: roundshotLatest, roundshotUrl: roundshotUrl, fotoUrl: fotoUrl, skapingUrl: skapingUrl, steppedFrames: steppedFrames, pacedFrames: pacedFrames, lookFor: lookFor, wallDate: wallDate,
      PICTURE: PICTURE, STREAM: STREAM, PAGE: PAGE, VIDEO: VIDEO, SOURCES: SOURCES, MAX_USER: MAX_USER };
    return null;
  }

  // The cameras are drawn by the map itself, as pictures (symbol layers):
  // DOM markers, one per badge, were moved one by one at every frame.
  var SOURCE = 'lv-cams', BEAMS = 'lv-cams-beam', CAMS = 'lv-cams-pt', GROUPS = 'lv-cams-grp';
  var LAYERS = [BEAMS, CAMS, GROUPS];
  var on = PARAMS.get('webcams') === '1';
  // myListed: the cameras of the lists added to My webcams.
  var myListed = [];
  var listed = null, listLoading = false, listFailed = false;
  var own = userCams(PARAMS.get('mycams'));
  var ownHidden = mineOff(PARAMS.get('myoff'));
  var off = offSources(PARAMS.get('camsoff'));
  var kinds = camKinds(PARAMS.get('camkinds'));
  // The user has a stream script (settings): a camera may go through it.
  var scriptOn = PARAMS.get('camscript') === '1';
  var lists = readLists(PARAMS.get('camlists')), listGen = 0;
  // Read again, the lists shown stay until the new ones have come.
  var listStale = false;
  var targets = readTargets(PARAMS.get('camtargets'));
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
    holdVideos();
    if (mapShown && refreshNow) refreshNow();
  }
  window.setMapShown = setShown;
  var btn = document.getElementById('lv-webcams');

  function map() { return _widgetAdapter.getMap(); }
  function mineShown() { return withMyLists(shownMine(own, ownHidden), myListed); }
  function all() { return (listed || []).concat(mineShown()); }
  /** A camera's name: a photo and a video one of a place often share it. */
  function camName(cam) {
    return (cam.name || tr('webcam', 'Webcam')) + (isVideo(cam) ? ' (' + tr('webcamVideo', 'video') + ')' : '');
  }
  /** A video to show in the page: silent, so that it may start by itself. */
  function videoEl() {
    var video = el('video');
    video.muted = true; video.autoplay = true; video.playsInline = true;
    return video;
  }
  // A live stream (HLS) is read by hls.js, loaded at the first one shown.
  var HLS_URL = 'https://unpkg.com/hls.js@1.7.5/dist/hls.light.min.js';
  var hlsLoading = null;
  function loadHls() {
    if (!hlsLoading) hlsLoading = new Promise(function (resolve, reject) {
      var tag = document.createElement('script');
      tag.src = HLS_URL;
      tag.onload = function () { if (window.Hls && window.Hls.isSupported()) resolve(window.Hls); else reject(new Error('no HLS')); };
      tag.onerror = function () { hlsLoading = null; tag.remove(); reject(new Error('hls.js did not load')); };
      document.head.appendChild(tag);
    });
    return hlsLoading;
  }
  /** Plays the file or the live stream at url in video. One that does
      not play ends in its 'error' event. wait: until when (ms) a list not
      there yet is asked for again, every 2 s; a stream script may give its
      address before its first part. */
  function playVideo(video, url, wait) {
    endHls(video);
    if (!isHls(url)) { video.src = url; return; }
    video.removeAttribute('src');
    var fail = function () { if (video.hlsUrl === url) video.dispatchEvent(new Event('error')); };
    video.hlsUrl = url;
    loadHls().then(function (Hls) {
      if (video.hlsUrl !== url) return;
      var hls = video.hls = new Hls({ maxBufferLength: 15, backBufferLength: 60 }), saved = 0;
      hls.on(Hls.Events.ERROR, function (name, data) {
        if (!data.fatal || video.hls !== hls) return;
        // A picture that cannot be decoded, once in a while: taken up again.
        if (data.type === Hls.ErrorTypes.MEDIA_ERROR && Date.now() - saved > 5000) {
          saved = Date.now();
          hls.recoverMediaError();
        } else if (data.type === Hls.ErrorTypes.NETWORK_ERROR && wait && Date.now() < wait) {
          setTimeout(function () { if (video.hls === hls) playVideo(video, url, wait); }, 2000);
        } else fail();
      });
      hls.loadSource(url);
      hls.attachMedia(video);
    }).catch(fail);
  }
  function endHls(video) {
    video.hlsUrl = null;
    if (video.hls) { var h = video.hls; video.hls = null; h.destroy(); }
  }
  function dropVideo(video) { endHls(video); video.pause(); video.removeAttribute('src'); video.load(); }
  /** A video held, a live one not fetched any more, until resumeVideo. */
  function pauseVideo(video) {
    video.pause();
    if (video.hls) video.hls.stopLoad();
  }
  function resumeVideo(video) {
    if (video.hls) { video.hls.startLoad(); if (video.hls.liveSyncPosition) video.currentTime = video.hls.liveSyncPosition; }
    if (!video.held) video.play().catch(function () {});
  }
  /** The videos shown: the large one, else the popup's. */
  function shownVideos() { return document.querySelectorAll(viewer ? '.lv-cam-viewer video' : '.lv-cam-frame video'); }
  // Nobody looks at the map: no video fetched meanwhile.
  function holdVideos() { shownVideos().forEach(document.hidden || !mapShown ? pauseVideo : resumeVideo); }
  document.addEventListener('visibilitychange', holdVideos);
  /** A camera's marker: its badge, and the way it looks when known. */
  function camNode(cam, cls) {
    var node = el('div', cls);
    node.innerHTML = isVideo(cam) || videoOf(cam) ? CAMERA_SVG : PHOTO_SVG;
    node.title = camName(cam);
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
  // A camera that gives photos: a photo camera in outline, no fill.
  var PHOTO_BODY = 'M4 7h3l2-2.5h6L17 7h3a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1z';
  var PHOTO_SVG = '<svg class="lv-cam-photo" viewBox="0 0 24 24"><path d="' + PHOTO_BODY + '"/><circle cx="12" cy="12.5" r="3.5"/></svg>';
  /** The photo camera drawn on a canvas in color, in the icon's units. */
  function drawPhoto(g, color) {
    g.strokeStyle = color; g.lineWidth = 2; g.lineJoin = 'round';
    g.stroke(new Path2D(PHOTO_BODY));
    g.beginPath(); g.arc(12, 12.5, 3.5, 0, 2 * Math.PI); g.stroke();
  }
  /** The video camera drawn on a canvas in color, its light in light, in the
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
    if ((listed && !listStale) || listLoading || listFailed) return;
    listLoading = true;
    var gen = ++listGen;
    var mine = lists.map(function (l) {
      return readList(l.url).then(function (data) {
        return zoneOn(l.my ? myListCams(data, l.script, listName(l.url), l.url) : decode(data, listName(l.url)), l.off);
      }, function (e) {
        console.warn('webcams: list ' + l.url + ': ' + e);
        return [];
      });
    });
    Promise.all([readList(LIST_URL).then(decode, function (e) { console.warn('webcams: ' + e); return []; })].concat(mine))
      .then(function (all) {
        if (gen !== listGen) return;
        // The cameras' numbers change: nothing open keeps an old one.
        if (listStale) { listStale = false; if (shown >= 0) {
          // One that says its change failed stays to be read.
          if (document.querySelector('.lv-cam-popup .lv-cam-failed')) showCam(-1); else closePopup();
        } unspread(); }
        var given = all.slice(1);
        listed = mergeLists(all[0], given.filter(function (c, i) { return !lists[i].my; }));
        myListed = mergeLists([], given.filter(function (c, i) { return lists[i].my; }));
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
    var mine = mineShown();
    if ((!listed || listStale) && !listFailed) { loadList(); if (!listed && !mine.length) return; }
    var data = toGeoJSON(listed || [], mine, off, kinds);
    var src = m.getSource(SOURCE);
    if (src) src.setData(data);
    else {
      // mine: how many of the user's own cameras a group holds, for its
      // badge drawn in their color. Grouped up to the map's deepest zoom
      // (13): cameras at one place stay a group there, which a click
      // spreads out (zoomTo), instead of hiding one another.
      m.addSource(SOURCE, { type: 'geojson', data: data, cluster: true, clusterRadius: 44, clusterMaxZoom: 13,
        clusterProperties: { mine: ['+', ['get', 'user']] } });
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
  /** A camera's badge: a video camera, or a photo one (photo), filled
      with the ring's color (fill). */
  function cameraPicture(ring, fill, photo) {
    var size = 24 + 2 * PAD, c = canvasOf(size), g = c.g, mid = size / 2;
    badge(g, mid, mid, 24, ring);
    var light = colors.bg;
    if (fill) {
      g.beginPath(); g.arc(mid, mid, 12 - 0.75, 0, 2 * Math.PI);
      g.fillStyle = ring; g.fill();
      light = ring; ring = colors.bg;
    }
    g.save();
    g.translate(mid, mid);
    if (photo) {
      // The camera of PHOTO_SVG, 15 px wide.
      g.scale(15 / 24, 15 / 24); g.translate(-12, -12);
      drawPhoto(g, ring);
    } else {
      // The camera of CAMERA_SVG, 14 px wide.
      g.scale(14 / 36, 14 / 36); g.translate(-32, -32);
      drawCamera(g, ring, light);
    }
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
  function groupPicture(d, label, mine) {
    var size = d + 2 * PAD, c = canvasOf(size), g = c.g, mid = size / 2;
    badge(g, mid, mid, d, mine ? colors.user : colors.accent);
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
    ['', '-photo'].forEach(function (photo) {
      putImage(m, 'lv-cam' + photo, cameraPicture(colors.accent, false, photo));
      putImage(m, 'lv-cam' + photo + '-user', cameraPicture(colors.user, false, photo));
      putImage(m, 'lv-cam' + photo + '-on', cameraPicture(colors.accent, true, photo));
      putImage(m, 'lv-cam' + photo + '-user-on', cameraPicture(colors.user, true, photo));
    });
    putImage(m, 'lv-cam-beam', beamPicture());
    for (var n = 2; n < 100; n++) { groupImages.add(groupImageId(n)); groupImages.add(groupImageId(n, true)); }
    groupImages.forEach(function (id) { putImage(m, id, groupPictureOf(id)); });
  }
  /** The picture's name for a group of n cameras (the layer's icon-image),
      "u" before the size for a group holding the user's own. */
  function groupImageId(n, mine) { return 'lv-camc-' + (mine ? 'u' : '') + (n < 10 ? 26 : n < 100 ? 32 : 38) + '-' + n; }
  var groupImages = new Set();
  function groupPictureOf(id) {
    var parts = /^lv-camc-(u?)(\d+)-(.+)$/.exec(id);
    return groupPicture(+parts[2], parts[3], parts[1] === 'u');
  }
  function onMissingImage(e) {
    var m = map();
    if (!m || !/^lv-camc-u?\d+-/.test(e.id) || m.hasImage(e.id)) return;
    if (!colors) colors = readColors();
    groupImages.add(e.id);
    putImage(m, e.id, groupPictureOf(e.id));
    // The tile that asked may have gone on without it: the tiles are laid
    // out again (a sort key changed does that, showing the old ones
    // meanwhile), once for all the pictures missing together.
    clearTimeout(missingTimer);
    missingTimer = setTimeout(function () {
      if (m !== map() || !m.getLayer(GROUPS)) return;
      m.setLayoutProperty(GROUPS, 'symbol-sort-key', ++layouts % 2);
    }, 60);
  }
  var missingTimer = 0, layouts = 0;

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
      layout: layout({ 'icon-image': ['concat', 'lv-camc-', ['case', ['>', ['get', 'mine'], 0], 'u', ''],
        ['case', ['<', ['get', 'point_count'], 10], '26', ['<', ['get', 'point_count'], 100], '32', '38'],
        '-', ['to-string', ['get', 'point_count_abbreviated']]] }) });
    keepOnTop();
  }
  /** The camera whose popup is open (its index), drawn filled and over
      the others; -1 when none. */
  var shown = -1;
  function camIcon() {
    var user = ['==', ['get', 'user'], 1], on = ['==', ['get', 'i'], shown];
    return ['concat', ['case', ['has', 'v'], 'lv-cam', 'lv-cam-photo'], ['case', user, '-user', ''], ['case', on, '-on', '']];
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
    Promise.resolve(src.getClusterLeaves(clusterId, 500, 0)).then(function (leaves) {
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
  /** The part of the page a popup may take, in its pixels: the map, less
      the widget's bars and the map's columns of buttons (those aside: wideLeft,
      wideRight). */
  function popupArea() {
    var css = getComputedStyle(document.documentElement), c = map().getContainer().getBoundingClientRect();
    function px(name) { return parseFloat(css.getPropertyValue(name)) || 0; }
    var scale = px('--aww-scale') || 1, side = px('--aww-edge-x'), inset = px('--aww-inset');
    return { left: c.left + side + 54 * scale, wideLeft: c.left + side + 8, top: c.top + px('--aww-edge-top') + 8,
      right: Math.min(c.right, window.innerWidth - inset) - side - 54 * scale, wideRight: Math.min(c.right, window.innerWidth - inset) - side - 8,
      bottom: Math.min(c.bottom, window.innerHeight - px('--aww-bottom')) - 8 };
  }
  /** Moves the popup p inside that part, its top and left first when it
      is larger; where the user dragged it, it stays. */
  function keepInside(p) {
    var el = p.getElement(), box = el && el.querySelector('.maplibregl-popup-content');
    if (!box || p.dragged) return;
    var a = popupArea(), r = box.getBoundingClientRect();
    var wide = r.width > a.right - a.left, left = wide ? a.wideLeft : a.left, right = wide ? a.wideRight : a.right;
    var dx = Math.max(left - r.left, Math.min(0, right - r.right));
    var dy = Math.max(a.top - r.top, Math.min(0, a.bottom - r.bottom));
    if (Math.abs(dx) < 1 && Math.abs(dy) < 1) return;
    p.off = [p.off[0] + dx, p.off[1] + dy];
    p.setOffset(p.off);
  }
  /** The box of a new popup at ll, the one open before closed: on the
      side of ll with more room, kept inside the map as it grows. */
  function newPopup(ll, cls, content) {
    closePopup();
    var a = popupArea(), y = map().project(ll).y + map().getContainer().getBoundingClientRect().top;
    var over = y > (a.top + a.bottom) / 2;
    var p = new maplibregl.Popup({ anchor: over ? 'bottom' : 'top', closeButton: true, closeOnClick: true, maxWidth: '560px', className: cls, focusAfterOpen: false })
      .setLngLat(ll).setDOMContent(content).addTo(map());
    p.on('close', function () {
      // A stream keeps coming as long as its image holds the address.
      content.querySelectorAll('img').forEach(function (img) { img.removeAttribute('src'); });
      content.querySelectorAll('video').forEach(dropVideo);
      if (popup === p) { popup = null; stopRefresh(); }
    });
    popup = p;
    p.off = [0, over ? -14 : 14];
    p.setOffset(p.off);
    var watch = new ResizeObserver(function () { if (popup === p) keepInside(p); });
    watch.observe(p.getElement().querySelector('.maplibregl-popup-content'));
    p.on('close', function () { watch.disconnect(); });
    return p;
  }

  /** Lets the popup p be moved by dragging handle, without the map
      turning under it nor the browser selecting the picture. */
  function dragBy(p, handle) {
    handle.addEventListener('mousedown', function (e) { e.stopPropagation(); });
    handle.addEventListener('pointerdown', function (e) {
      if (e.button !== 0) return;
      e.preventDefault();
      e.stopPropagation();
      var x0 = e.clientX, y0 = e.clientY, from = p.off;
      handle.setPointerCapture(e.pointerId);
      function move(ev) {
        p.off = [from[0] + ev.clientX - x0, from[1] + ev.clientY - y0];
        p.dragged = true;
        p.setOffset(p.off);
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
      // A picture each 10, 30 or 60 minutes, rarely on the hour.
      var skUrl = function (t) { return skapingUrl(h.id, t); };
      got = pacedFrames(h.t, range, skUrl, function (t) {
        // Not from the cache: a picture shown before is there without the
        // header that lets a script ask for it, and would be refused.
        return fetch(skUrl(t), { method: 'HEAD', cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer' })
          .then(function (r) { return r.ok; }, function () { return false; });
      });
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

  /** The time of the video playing, or null: the one in its address, the
      one its live stream carries, or that of its file. */
  function videoTime(video) {
    var t = clipTime(video.clip);
    if (t !== null) return t;
    var live = video.hls && video.hls.playingDate;
    if (live) return wallOf(live.getTime());
    if (video.taken !== null && video.taken !== undefined) return video.taken;
    return isLive(video) && video.readyState >= 2 ? wallOf(Date.now() - 1000 * (video.hls.latency || 0)) : null;
  }
  /** Whether the video is a live stream that does not carry its time:
      it is then now, less how far behind it plays. */
  function isLive(video) {
    var hls = video.hls, level = hls && !hls.playingDate && hls.levels && hls.levels[Math.max(0, hls.currentLevel)];
    return !!(level && level.details && level.details.live);
  }
  /** The time t written in stamp as that of a live stream. */
  function stampLive(stamp, t) {
    stamp.textContent = tr('webcamLive', 'Live') + ' · ' + stampText(t);
    stamp.style.display = '';
  }
  /** Asks the server when the file at url was made, for videoTime; done
      once known. */
  function askTaken(video, url, done) {
    video.taken = null;
    if (isHls(url) || clipTime(url) !== null) return;
    // Not a HEAD, which some sites refuse: the file is left once its date is there.
    var head = new AbortController();
    fetch(url, { referrerPolicy: 'no-referrer', signal: head.signal }).then(function (r) {
      head.abort();
      if (video.clip !== url || !r.ok) return;
      video.taken = fileTime(r.headers.get('Last-Modified'));
      done();
    }).catch(function () { /* its time is not known */ });
  }
  /** The video's time written in stamp, hidden when not known. */
  function stampVideo(stamp, video) {
    var t = video ? videoTime(video) : null;
    if (t !== null && video.taken == null && isLive(video)) { stampLive(stamp, t); return; }
    stamp.textContent = t === null ? '' : stampText(t);
    stamp.style.display = t === null ? 'none' : '';
  }

  // ---- A round play or pause button over a popup's video, under the
  // pointer; in large the widget's time bar (camHist) ----
  var CTL_PLAY = '<path d="M15 10l13 9-13 9z"/>', CTL_PAUSE = '<path d="M13 11h4v16h-4zM21 11h4v16h-4z"/>';
  var CTL_STEP = 10;         // seconds
  var CTL_PLACES = 1000;     // of the bar
  function ctlButton(cls, html, title, run) {
    var b = el('button', cls);
    b.type = 'button';
    b.tabIndex = -1;
    b.look = function (inside, text) { b.innerHTML = inside; b.title = text; };
    b.look(html, title);
    b.addEventListener('click', function (e) { e.stopPropagation(); run(); });
    return b;
  }
  /** The round play or pause button. */
  function playRound(run) {
    var b = ctlButton('lv-cam-play', '', '', run);
    b.show = function (held) { b.look('<svg viewBox="0 0 38 38">' + (held ? CTL_PLAY : CTL_PAUSE) + '</svg>', held ? tr('webcamPlay', 'Play') : tr('webcamPause', 'Pause')); };
    b.show(false);
    return b;
  }
  /** The controls of a video; now() shows its latest one. watch() is
      called as it plays: where it is (at, of CTL_PLACES), and playing. */
  function videoControls(video, now) {
    var c = el('div', 'lv-cam-ctl');
    /** The part that can be played, in seconds: [from, to]. */
    function part() {
      var s = video.seekable, n = s ? s.length : 0;
      return n ? [s.start(0), video.hls && video.hls.liveSyncPosition ? Math.min(s.end(n - 1), video.hls.liveSyncPosition) : s.end(n - 1)] : [0, 0];
    }
    function told() { if (c.watch) c.watch(); }
    function look() {
      c.classList.toggle('paused', !!video.held);
      c.playing = !video.held;
      play.show(video.held);
      told();
    }
    function toggle() {
      video.held = !video.held;
      if (video.held) video.pause(); else video.play().catch(function () {});
      look();
    }
    function seek(t) {
      var p = part();
      if (p[1] > p[0]) video.currentTime = Math.max(p[0], Math.min(p[1], t));
    }
    function seekPlace(n) { var p = part(); seek(p[0] + (p[1] - p[0]) * n / CTL_PLACES); }
    function latest() {
      video.held = false;
      look();
      now();
    }
    function step(d) { seek(video.currentTime + d * CTL_STEP); }
    var play = playRound(toggle);
    var move = function () {
      var p = part(), long = p[1] - p[0];
      c.at = long > 0 && isFinite(long) ? Math.round(CTL_PLACES * Math.min(1, Math.max(0, (video.currentTime - p[0]) / long))) : 0;
      told();
    };
    ['timeupdate', 'seeked', 'durationchange', 'loadeddata'].forEach(function (n) { video.addEventListener(n, move); });
    c.appendChild(play);
    c.act = function (what, value) {
      if (what === 'play') toggle();
      else if (what === 'step') step(value < 0 ? -1 : 1);
      else if (what === 'end') { if (value < 0) seekPlace(0); else latest(); }
      else if (what === 'seek') seekPlace(+value || 0);
    };
    c.at = 0;
    look();
    move();
    return c;
  }
  /** The controls of the live pictures of img: they stay still under a
      copy of the last one, and its time in stamp with them. */
  function streamControls(img, stamp) {
    var c = el('div', 'lv-cam-ctl'), still = null;
    function toggle() {
      if (still) { still.remove(); still = null; }
      else {
        still = el('canvas', 'lv-cam-freeze');
        still.width = img.naturalWidth;
        still.height = img.naturalHeight;
        still.getContext('2d').drawImage(img, 0, 0);
        still.style.transform = img.style.transform;
        img.after(still);
      }
      stamp.still = !!still;
      c.playing = !still;
      c.classList.toggle('paused', !!still);
      play.show(!!still);
      if (c.watch) c.watch();
    }
    var play = playRound(toggle);
    c.stream = true;
    c.playing = true;
    c.appendChild(play);
    c.act = function (what) { if (what === 'play') toggle(); };
    return c;
  }

  function closeViewer() {
    if (!viewer) return;
    var vw = viewer;
    viewer = null;
    vw.stop();
    if (vw.hold) giveBack(vw.img, vw.hold);
    else vw.img.removeAttribute('src');
    vw.v.remove();
    document.title = 'camview:0';   // the widget brings its bars back
  }
  /** The popup's video back in its place, held by hold; given up when the
      popup closed meanwhile. */
  function giveBack(video, hold) {
    video.style.transform = '';
    video.title = tr('webcamEnlarge', 'Enlarge');
    if (!hold.isConnected) { dropVideo(video); video.remove(); return; }
    hold.replaceWith(video);
    // Moved in the page, a video stops.
    if (!document.hidden && !video.held) video.play().catch(function () {});
  }
  /** The picture src of the camera whose own picture is at camUrl, shown
      over the whole map; a panorama much wider than the map fills its height
      and scrolls sideways, from its middle. For a camera whose site keeps
      its past pictures, the widget's time bar goes through them (camHist),
      the time of the one shown written over it. A popup's video playing at
      src (video) is itself moved there, so that it goes on. */
  function openViewer(src, name, camUrl, stream, video) {
    closeViewer();
    var v = el('div', 'lv-cam-viewer');
    var bar = el('div', 'lv-cam-viewer-bar');
    bar.appendChild(el('span', 'lv-cam-name', name));
    var stage = el('div', 'lv-cam-viewer-stage');
    var pane = el('div', 'lv-cam-viewer-pane');
    var clip = !!video, hold = null;
    var img = video || el('img');
    if (video) {
      // Its place in the popup kept, at its size.
      hold = el('div');
      hold.style.cssText = 'width:' + video.offsetWidth + 'px;height:' + video.offsetHeight + 'px';
      video.replaceWith(hold);
      video.title = '';
    }
    var stamp = el('div', 'lv-cam-stamp');
    stampVideo(stamp, video);
    if (!clip) { img.alt = ''; img.referrerPolicy = 'no-referrer'; }
    var centred = false;
    img.addEventListener('load', function () {
      var wide = img.naturalWidth / Math.max(1, img.naturalHeight) > 1.6 * pane.clientWidth / Math.max(1, pane.clientHeight);
      v.classList.toggle('lv-cam-viewer-wide', wide);
      // Once only: going through the pictures keeps the part looked at.
      if (wide && !centred) { centred = true; pane.scrollLeft = (pane.scrollWidth - pane.clientWidth) / 2; }
    });
    if (stream) img.setAttribute('data-stream', src);
    if (!clip) img.src = src;
    // The small one shows at once; the large one replaces it when it has come.
    var own = unshot(src), big = clip ? own : largeUrl(own);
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
    // The range of the pictures shown, the place asked for, and what gives up the search for it.
    var shownRange = range, want = -1, quit = null;
    // The camera's own address tells its site, or for a page (Skaping) the picture it named.
    var histUrl = historyOf(camUrl) ? camUrl : own;
    var hasHistory = !clip && !!historyOf(histUrl);
    var ctl = video ? video.ctl : null;   // those of a video or of a live stream
    /** The bar's state, told to the widget: '[camhist] ' + JSON. */
    function tell() {
      if (!v.isConnected) return;
      if (ctl) {
        console.log('[camhist] ' + JSON.stringify({ has: true, video: true, stream: !!ctl.stream, loading: false, n: CTL_PLACES + 1, at: ctl.at || 0, playing: ctl.playing }));
        return;
      }
      console.log('[camhist] ' + JSON.stringify({ has: hasHistory, loading: loading, n: frames.length, at: at, playing: playing,
        range: range, time: at >= 0 && frames[at] ? stampText(frames[at].t) : '' }));
    }
    function getPicture(url, ok, ko) {
      var loader = new Image();
      loader.referrerPolicy = 'no-referrer';
      loader.onload = function () { if (v.isConnected) ok(); };
      loader.onerror = function () { if (v.isConnected) ko(); };
      loader.src = url;
    }
    /** No more playing, nor looking for a picture (told by the caller). */
    function halt() {
      playing = false;
      if (timer) { clearTimeout(timer); timer = 0; }
      if (quit) { quit(); quit = null; }
      want = at;
    }
    function setPlaying(p) {
      halt();
      playing = p;
      if (p && at >= frames.length - 1) show(0, 1);
      else if (p) timer = setTimeout(function () { step(1); }, PLAY_MS);
      tell();
    }
    /** Picture i of list comes on, with its time: the bar and the time
        written over it move only now, not while it is looked for. */
    function land(list, i, since) {
      quit = null;
      frames = list;
      at = want = i;
      img.src = frames[i].url;
      stamp.textContent = stampText(frames[i].t);
      stamp.style.display = '';
      tell();
      if (playing) timer = setTimeout(function () { step(1); }, Math.max(0, PLAY_MS - (Date.now() - since)));
      // The next one fetched ahead, for a smooth play.
      var ahead = frames[i + dir];
      if (ahead && !ahead.bad) getPicture(ahead.url, function () {}, function () {});
    }
    /** Picture i shown, or the next one there in dir (back the other way
        past the last, but not while playing). */
    function show(i, d) {
      if (!frames.length) return;
      i = Math.max(0, Math.min(frames.length - 1, i));
      dir = d || dir;
      want = i;
      if (quit) quit();
      var since = Date.now(), landed = function (n) { land(frames, n, since); };
      var still = function () { quit = null; halt(); tell(); };
      var ahead = null, back = null;
      quit = function () { if (ahead) ahead(); if (back) back(); };
      ahead = lookFor(frames, i, dir, getPicture, landed, function () {
        if (playing) still();
        else back = lookFor(frames, i, -dir, getPicture, landed, still);
      });
    }
    function step(d) {
      if (timer) { clearTimeout(timer); timer = 0; }
      var n = want + d;
      while (n >= 0 && n < frames.length && frames[n].bad) n += d;
      if (n < 0 || n >= frames.length) { setPlaying(false); return; }
      show(n, d);
    }
    function load(r) {
      range = r;
      loading = true;
      setPlaying(false);
      var mine = ++asked;
      function failed() {
        if (mine !== asked) return;
        quit = null;
        loading = false;
        if (!frames.length) hasHistory = false;
        else range = shownRange;   // the pictures shown stay those of before
        tell();
      }
      loadHistory(histUrl, r).then(function (f) {
        if (!v.isConnected || mine !== asked) return;
        quit = lookFor(f, f.length - 1, -1, getPicture, function (i) {
          loading = false;
          shownRange = r;
          dir = -1;
          land(f, i, Date.now());
        }, failed);
      }, failed);
    }
    function act(what, value) {
      var none = !frames.length;
      if (what === 'close') closeViewer();
      else if (ctl) ctl.act(what, value);
      else if (what === 'range') { if (value !== range && (value === HISTORY_DAY || value === HISTORY_MONTH)) load(value); }
      else if (none) return;
      else if (what === 'pause') { if (playing) setPlaying(false); }
      else if (loading) return;
      else if (what === 'play') setPlaying(!playing);
      else if (what === 'step') { var from = want; halt(); want = from; step(value < 0 ? -1 : 1); }
      else if (what === 'end') { halt(); show(value < 0 ? 0 : frames.length - 1, value < 0 ? 1 : -1); }
      else if (what === 'seek') { halt(); var i = Math.round(+value) || 0; show(i, i < at ? -1 : 1); }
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
      var still = pane.querySelector('.lv-cam-freeze');
      if (still) still.style.transform = img.style.transform;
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
    if (clip && !img.held) img.play().catch(function () {});
    viewer = {
      v: v, img: img, hold: hold, stamp: stamp, cam: camUrl, act: act,
      live: function () { return !frames.length; },
      control: function (c) { ctl = c; ctl.watch = tell; tell(); },
      stop: function () { asked++; if (ctl) ctl.watch = null; ctl = null; halt(); }
    };
    document.title = 'camview:1';   // the widget clears the bars off the picture
    if (ctl) viewer.control(ctl); else tell();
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
  /** Asks the widget to show the page of a camera over the map (WebcamPage.qml). */
  function openPage(cam) {
    console.log('[cam-page] ' + JSON.stringify({ page: cam.page || cam.url, controls: cam.controls !== 0,
      script: !!cam.script && scriptOn, name: cam.name || '' }));
  }
  // The camera of the popup played through the user's stream script.
  var streamWait = null;
  function endStream() {
    var w = streamWait;
    streamWait = null;
    if (!w) return;
    if (w.video) dropVideo(w.video);
    if (w.img) w.img.removeAttribute('src');
    clearInterval(w.clock);
    console.log('[cam-stream] ');
  }
  /** How far the camera's local time ("HH:MM") is from our clock, in ms, to
      the quarter of an hour: minutes and seconds are ours. now: a Date. */
  function clockShift(time, now) {
    var hm = /^(\d{1,2}):(\d{2})/.exec(time || '');
    if (!hm) return null;
    var m = (+hm[1] * 60 + +hm[2]) - (now.getHours() * 60 + now.getMinutes());
    m = ((m % 1440) + 1440) % 1440;
    if (m > 720) m -= 1440;
    return Math.round(m / 15) * 15 * 60000;
  }
  /** The stream the script gave for page (empty: none), and the camera's
      time (TIME=), else the one the stream gives. error: the script's own
      message (ERROR=), shown instead. */
  window.webcamStream = function (page, url, time, error) {
    var w = streamWait;
    if (!w || w.page !== page || !w.frame.isConnected) return;
    w.frame.textContent = '';
    var none = function () { w.frame.textContent = ''; w.frame.appendChild(el('div', 'lv-cam-note', error || tr('webcamOffline', 'No picture right now'))); };
    if (!url) { none(); return; }
    var spin = el('div', 'lv-cam-spin'), clock = el('div', 'lv-cam-stamp');
    var video = w.video = videoEl();
    // Turning until it plays, and again while it waits for more.
    video.addEventListener('playing', function () { spin.style.display = 'none'; });
    video.addEventListener('waiting', function () { spin.style.display = ''; });
    video.addEventListener('error', function () {
      if (streamWait !== w || w.img) return;
      if (isHls(url)) { none(); return; }
      // Not a video: an MJPEG stream or a picture.
      w.img = el('img');
      w.img.addEventListener('load', function () { spin.style.display = 'none'; });
      w.img.addEventListener('error', none);
      dropVideo(video);
      video.replaceWith(w.img);
      w.video = null;
      w.img.src = url;
    });
    w.frame.appendChild(video);
    w.frame.appendChild(spin);
    var shift = clockShift(time, new Date());
    var pad = function (k) { return (k < 10 ? '0' : '') + k; };
    w.clock = setInterval(function () {
      var at = shift !== null ? Date.now() + shift : video.hls && video.hls.playingDate ? video.hls.playingDate.getTime() : null;
      if (at === null || !(video.currentTime || (w.img && w.img.naturalWidth))) { clock.remove(); return; }
      var d = new Date(at);
      clock.textContent = pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds());
      if (!clock.isConnected) w.frame.appendChild(clock);
    }, 250);
    playVideo(video, url, Date.now() + 120000);
  };
  /** The picture a page just opened gives of itself: the point of the
      user's camera that has this page shows it from now on. */
  window.webcamPicture = function (page, picture) {
    if (!validUrl(picture) || kindOf(picture) !== PICTURE) return;
    var found = own.filter(function (c) { return !c.page && c.url === page; });
    if (!found.length) return;
    found.forEach(function (c) { c.page = c.url; c.url = picture; });
    closePopup();
    saveOwn();
  };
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

  // A camera that has both opens on its video, or on its photo once the
  // user asked for a photo, and the other way round.
  var wantedMode = 'video';
  function openCam(i, ll) {
    var cams = all(), cam = cams[i];
    if (!cam) return;
    var user = i >= (listed || []).length;
    var kind = user ? userKind(cam) : cam.kind;
    if (kind === PAGE && !user && !pageHasPicture(cam.url)) return;
    setShown(true);   // a click: it is seen
    var fromPage = kind === PAGE && pageHasPicture(cam.url);
    // Both a photo and a video: two buttons change from one to the other.
    var both = kind === PICTURE ? !!videoOf(cam) : fromPage && isVideo(cam);
    var mode = both ? kinds || wantedMode : kind === VIDEO ? 'video' : 'photo';
    var box = el('div', 'lv-cam-box');
    var head = el('div', 'lv-cam-head');
    head.appendChild(el('span', 'lv-cam-name', camName(cam)));
    if (cam.ele !== null && cam.ele !== undefined) head.appendChild(el('span', 'lv-cam-ele', cam.ele + ' m'));
    box.appendChild(head);
    if (kind !== PAGE || fromPage) {
      var frame = el('div', 'lv-cam-frame');
      var img = el('img');
      var note = el('div', 'lv-cam-note', tr('loading', 'Loading…'));
      img.alt = '';
      img.referrerPolicy = 'no-referrer';
      img.addEventListener('load', function () { if (mode === 'video') return; note.style.display = 'none'; img.style.display = ''; if (kind === STREAM) showLive(); });
      var offline = function () { when.remove(); clearInterval(liveTimer); liveTimer = 0; img.style.display = 'none'; note.style.display = ''; note.textContent = tr('webcamOffline', 'No picture right now'); };
      img.addEventListener('error', offline);
      // A picture embedded from a webcam site stays the link to its page.
      var embedded = cam.page && (user || /^https?:\/\/embed\./i.test(cam.url) || youtubeOf(cam.page));
      img.title = embedded ? tr('webcamSource', 'Open the source') : tr('webcamEnlarge', 'Enlarge');
      img.addEventListener('click', function () { if (!img.src) return; if (embedded) { openPage(cam); return; } openViewer(img.src, camName(cam), cam.url, kind === STREAM);
        if (liveTimer) { viewer.control(streamControls(viewer.img, viewer.stamp)); showLive(); }
      });
      img.style.display = 'none';
      var video = null, when = el('div', 'lv-cam-stamp'), modes = null;
      // Over the photo: the video is coming, or there is none right now.
      var hint = el('div', 'lv-cam-stamp lv-cam-hint');
      var setHint = function (text) {
        hint.textContent = text;
        if (text) frame.appendChild(hint); else hint.remove();
      };
      var showTime = function () {
        if (!video) return;
        stampVideo(when, video);
        if (viewer && viewer.img === video) stampVideo(viewer.stamp, video);
      };
      // A live picture stream does not carry its time: it is now.
      var liveTimer = 0;
      var showLive = function () {
        if (!box.isConnected) { clearInterval(liveTimer); liveTimer = 0; return; }
        if (!liveTimer) { liveTimer = setInterval(showLive, 5000); frame.appendChild(when); frame.appendChild(streamControls(img, when)); }
        if (!when.still) stampLive(when, wallOf(Date.now()));
        if (viewer && !viewer.stamp.still && viewer.img !== video && viewer.cam === cam.url) stampLive(viewer.stamp, wallOf(Date.now()));
      };
      var endVideo = function () {
        if (!video) return;
        var v = video;
        video = null;
        dropVideo(v);
        v.remove();
        if (v.ctl) v.ctl.remove();
        when.remove();
      };
      /** The video at clip, once through (a live one goes on), then the
          latest one again; poster shown until it starts. When it does
          not play, the photo of a camera that has one. */
      var playClip = function (clip, poster) {
        if (!video) {
          video = videoEl();
          video.title = tr('webcamEnlarge', 'Enlarge');
          video.addEventListener('loadeddata', function () { note.style.display = 'none'; if (video === this) setHint(''); });
          // A live one's time goes on as it plays.
          ['timeupdate', 'seeked'].forEach(function (n) { video.addEventListener(n, function () { if (video === this && this.hls) showTime(); }); });
          video.addEventListener('click', function () { if (video && !(viewer && viewer.img === video)) openViewer(video.clip, camName(cam), cam.url, false, video); });
          video.addEventListener('ended', function () {
            var v = video;
            if (!v) return;
            var again = function () { if (video === v) { v.currentTime = 0; v.play().catch(function () {}); } };
            if (kind === VIDEO) again();
            else if (videoOf(cam)) load();
            else pictureNow(cam, kind).then(function (next) {
              if (!box.isConnected || video !== v) return;
              if (clipOf(next) && clipOf(next) !== v.clip) playClip(clipOf(next), next);
              else again();
            }, again);
          });
          video.addEventListener('error', function () {
            if (video !== this || !box.isConnected) return;
            if (viewer && viewer.img === video) closeViewer();
            endVideo();
            if (kind === VIDEO) offline();
            else {
              setMode('photo');
              setHint(tr('webcamNoVideo', 'No video right now'));
            }
          });
          frame.appendChild(video);
          frame.appendChild(when);
          video.ctl = videoControls(video, function () {
            var v = video;
            if (!v) return;
            if (v.hls && v.hls.liveSyncPosition) { v.currentTime = v.hls.liveSyncPosition; v.play().catch(function () {}); }
            else load();
          });
          frame.appendChild(video.ctl);
        }
        if (poster) { video.poster = poster; note.style.display = 'none'; }
        if (poster && video.readyState < 2) setHint(tr('webcamVideoLoading', 'Loading the video…'));
        video.clip = clip;
        askTaken(video, clip, showTime);
        playVideo(video, clip);
        showTime();
      };
      var slowTimer = 0;
      var load = function () {
        clearTimeout(slowTimer);
        slowTimer = setTimeout(function () {
          if (!box.isConnected) return;
          if (mode === 'video' && video) {
            if (video.readyState < 2) video.dispatchEvent(new Event('error'));
          } else if (img.style.display === 'none') {
            img.removeAttribute('src');
            offline();
          }
        }, mode === 'video' ? SLOW_VIDEO_MS : SLOW_PHOTO_MS);
        if (kind === STREAM) { img.setAttribute('data-stream', cam.url); img.src = cam.url; }
        else if (kind === VIDEO) playClip(cam.url, '');
        else if (mode === 'video' && videoOf(cam)) {
          // A clip is fetched anew, as a picture is, then played from the cache.
          var clip = videoOf(cam);
          if (isHls(clip)) playClip(clip, cam.url);
          else latest(clip).catch(function () { return clip; }).then(function (shot) {
            if (box.isConnected && mode === 'video') playClip(shot, cam.url);
          });
        } else {
          var asking = mode;
          pictureNow(cam, kind).then(function (src) {
            if (!box.isConnected || mode !== asking) return;
            if (mode === 'video' && clipOf(src)) playClip(clipOf(src), src);
            else { mode = 'photo'; showMode(); img.src = src; }
          }, function () { if (mode === asking) offline(); });
        }
      };
      var showMode = function () {
        if (modes) Array.prototype.forEach.call(modes.children, function (b) { b.classList.toggle('on', b.dataset.mode === mode); });
      };
      var setMode = function (m) {
        mode = m;
        showMode();
        setHint('');
        endVideo();
        img.style.display = 'none';
        note.textContent = tr('loading', 'Loading…');
        note.style.display = '';
        load();
      };
      if (both) {
        modes = el('div', 'lv-cam-modes');
        [['photo', PHOTO_SVG, tr('webcamPhotoMode', 'Photo')], ['video', CAMERA_SVG, tr('webcamVideoMode', 'Video')]].forEach(function (m) {
          var b = el('button');
          b.type = 'button';
          b.dataset.mode = m[0];
          b.innerHTML = m[1];
          b.title = m[2];
          b.addEventListener('click', function () { if (mode !== m[0]) { wantedMode = m[0]; setMode(m[0]); } });
          modes.appendChild(b);
        });
        frame.appendChild(modes);
        showMode();
      }
      load();
      frame.appendChild(img);
      frame.appendChild(note);
      box.appendChild(frame);
    }
    if (user && kind === PAGE && !fromPage && cam.script && scriptOn) {
      // Through the user's stream script: the widget runs it ("[cam-stream] ")
      // and hands back the stream (webcamStream), played here; a spinner
      // until then. A click shows it in large, the same stream.
      endStream();
      var streamBox = el('div', 'lv-cam-frame lv-cam-open lv-cam-live');
      streamBox.appendChild(el('div', 'lv-cam-spin'));
      streamBox.title = tr('webcamEnlarge', 'Enlarge');
      streamBox.addEventListener('click', function () { openPage(cam); });
      box.appendChild(streamBox);
      streamWait = { page: cam.page || cam.url, frame: streamBox };
      console.log('[cam-stream] ' + streamWait.page);
    } else if (user && kind === PAGE && !fromPage) {
      // A page the widget opens itself (WebcamPage.qml).
      var open = el('button', 'lv-cam-frame lv-cam-open');
      open.type = 'button';
      open.title = tr('webcamSource', 'Open the source');
      open.innerHTML = '<svg viewBox="0 0 64 64"><circle cx="32" cy="32" r="30"/><path d="M26 20v24l19-12z"/></svg>';
      open.addEventListener('click', function () { openPage(cam); });
      box.appendChild(open);
    }
    var foot = el('div', 'lv-cam-foot');
    var link = el('a', 'lv-cam-link', tr('webcamSource', 'Open the source'));
    link.href = cam.page || cam.source || cam.url;
    link.target = '_blank';
    link.rel = 'noopener noreferrer';
    foot.appendChild(link);
    var mine = own.indexOf(cam) >= 0;
    if (!mine) foot.appendChild(creditOf(cam));
    box.appendChild(foot);
    if (mine || cam.entry) {
      var acts = mine ? foot : el('div', 'lv-cam-foot'), btns = el('span', 'lv-cam-acts');
      var edit = el('button', 'lv-cam-del', tr('webcamEditBtn', 'Edit'));
      edit.addEventListener('click', function (ev) { ev.stopPropagation(); camForm(ll, cam); });
      var del = el('button', 'lv-cam-del', tr('webcamRemove', 'Remove'));
      // By the camera itself: some of them may be hidden (settings).
      del.addEventListener('click', function () {
        if (mine) { removeOwn(own.indexOf(cam)); return; }
        del.disabled = true;
        askList({ list: cam.entry.list, op: 'del', i: cam.entry.i, url: cam.entry.raw.url }, function (done) {
          del.disabled = false;
          if (done) { if (box.isConnected) closePopup(); }
          else box.appendChild(el('div', 'lv-cam-note lv-cam-err lv-cam-failed', tr('webcamListFailed', 'This list could not be changed')));
        });
      });
      btns.appendChild(edit);
      btns.appendChild(del);
      if (!mine) { acts.appendChild(el('span')); box.appendChild(acts); }
      acts.appendChild(btns);
    }
    var pop = newPopup(ll, 'lv-cam-popup', box);
    dragBy(pop, head);
    showCam(i);
    pop.on('close', function () {
      if (shown === i) showCam(-1);
      if (streamWait && box.contains(streamWait.frame)) endStream();
    });
    if (kind === PICTURE || fromPage) {
      refreshNow = function () {
        if (!mapShown || mode === 'video') return;
        // The next one fetched aside, swapped in once it has come: no blank box between two.
        pictureNow(cam, kind).then(function (src) {
          var next = new Image();
          next.referrerPolicy = 'no-referrer';
          next.onload = function () {
            if (!img.isConnected || mode === 'video') return;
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
  /** What a list whose camera was just changed answers (from QML): the
      form or the popup waiting for it closes, or says it failed. */
  var saving = null;
  window.webcamSaved = function (ok) {
    var done = saving;
    saving = null;
    if (done) done(!!ok);
  };
  /** Asks QML to change a camera of one of My webcams' lists, in its own
      file; the lists are then read again. */
  function askList(change, done) {
    saving = done;
    console.log('[camop] ' + JSON.stringify(change));
  }
  /** Every category offered: those known by name, then those the user's
      cameras have besides. [[id, name]] */
  function catChoices() {
    var known = tr('webcamCats', []), out = Array.isArray(known) ? known.slice() : [], seen = {}, more = [];
    out.forEach(function (c) { seen[c[0]] = 1; });
    own.concat(myListed).forEach(function (cam) {
      (cam.cat || []).forEach(function (c) { if (!seen[c]) { seen[c] = 1; more.push([c, c.charAt(0).toUpperCase() + c.slice(1)]); } });
    });
    return out.concat(more.sort(function (a, b) { return a[1].localeCompare(b[1]); }));
  }
  /** The preview of an address, as the camera would show it. Returns the
      function that shows one; the popup's end clears what it holds. */
  function previewIn(box) {
    var turn = 0;
    function clear() {
      box.querySelectorAll('img').forEach(function (img) { img.removeAttribute('src'); });
      box.querySelectorAll('video').forEach(dropVideo);
      box.textContent = '';
    }
    function note(text) { clear(); box.appendChild(el('div', 'lv-cam-note', text)); }
    return function (url, script) {
      var mine = ++turn;
      if (!validUrl(url)) { note(tr('webcamPreview', 'Preview')); return; }
      url = url.trim();
      var kind = kindOf(url);
      if (script) { note(tr('webcamPreviewScript', 'Played by your stream script: no preview')); return; }
      if (kind === PAGE && !pageHasPicture(url)) { note(tr('webcamPreviewPage', 'A page: no preview')); return; }
      note(tr('loading', 'Loading…'));
      var failed = function () { if (mine === turn && box.isConnected) note(tr('webcamPreviewNone', 'No picture at this address')); };
      if (kind === VIDEO) {
        var video = videoEl();
        video.addEventListener('playing', function () { var n = box.querySelector('.lv-cam-note'); if (n) n.remove(); });
        video.addEventListener('error', failed);
        box.appendChild(video);
        playVideo(video, url);
        return;
      }
      (kind === PAGE ? askPage(url) : Promise.resolve(url)).then(function (src) {
        if (mine !== turn || !box.isConnected) return;
        var img = el('img');
        img.referrerPolicy = 'no-referrer';
        img.addEventListener('load', function () { var n = box.querySelector('.lv-cam-note'); if (n) n.remove(); });
        img.addEventListener('error', failed);
        box.appendChild(img);
        img.src = src;
      }).catch(failed);
    };
  }
  /** The form that adds a camera at ll, or changes one: old is a camera of
      the user's own, or of a list of My webcams that can be changed. */
  function camForm(ll, old) {
    var entry = old && old.entry, raw = entry ? entry.raw : old || {};
    var form = el('form', 'lv-cam-box lv-cam-form');
    form.noValidate = true;   // its own message, in the widget's language
    form.appendChild(el('div', 'lv-cam-name', old ? tr('webcamEdit', 'Edit this webcam') : tr('webcamAdd', 'Add a webcam here')));
    var field = function (label, node) {
      var r = el('label', 'lv-cam-check');
      r.appendChild(el('span', 'lv-cam-label', label));
      r.appendChild(node);
      return r;
    };
    var options = function (select, list) {
      list.forEach(function (o) { var opt = el('option', null, o[1]); opt.value = o[0]; select.appendChild(opt); });
    };
    var name = el('input');
    name.placeholder = tr('webcamName', 'Name');
    name.maxLength = 80;
    name.value = raw.name || '';
    var url = el('input');
    url.placeholder = tr('webcamUrl', 'Picture, stream or page address');
    url.type = 'url';
    url.value = raw.url || '';
    var page = validUrl(raw.page) ? { url: raw.url, page: raw.page } : null;
    var shot = el('div', 'lv-cam-preview'), preview = previewIn(shot), previewTimer = 0;
    var err = el('div', 'lv-cam-note lv-cam-err');
    err.style.display = 'none';
    var fail = function (text) { err.textContent = text; err.style.display = ''; };
    // Picture or video: guessed from the address until chosen.
    var type = el('select', 'lv-cam-type'), typeSet = raw.type === 'video' || raw.type === 'picture';
    options(type, [['picture', tr('webcamPicture', 'Picture')], ['video', tr('webcamVideoType', 'Video')]]);
    if (typeSet) type.value = raw.type;
    // Categories: one picked is added under the choice, a click removes it.
    var cats = catsOf(raw.cat), choices = catChoices(), cat = el('select'), chips = el('div', 'lv-cam-chips');
    var drawCats = function () {
      cat.textContent = '';
      options(cat, [['', cats.length ? tr('webcamCatMore', 'Add another…') : tr('webcamCatNone', 'None')]]
        .concat(choices.filter(function (c) { return cats.indexOf(c[0]) < 0; })));
      chips.textContent = '';
      chips.style.display = cats.length ? '' : 'none';
      cats.forEach(function (c) {
        var known = choices.filter(function (k) { return k[0] === c; })[0];
        var chip = el('button', 'lv-cam-chip', (known ? known[1] : c) + ' ×');
        chip.type = 'button';
        chip.title = tr('webcamRemove', 'Remove');
        // Kept from the map: the chip is gone when the click gets there.
        chip.addEventListener('click', function (ev) { ev.stopPropagation(); cats = cats.filter(function (k) { return k !== c; }); drawCats(); });
        chips.appendChild(chip);
      });
    };
    cat.addEventListener('change', function () { if (cat.value) cats = cats.concat([cat.value]); drawCats(); });
    drawCats();
    // Where it is saved: the user's own file, or a list added to it.
    var where = el('select');
    options(where, [['', 'my-webcams.json']].concat(targets.map(function (t) { return [t.url, t.name]; })));
    // Through the user's stream script, when there is one.
    var useScript = el('label', 'lv-cam-check'), through = el('input');
    through.type = 'checkbox';
    through.checked = !!raw.script;
    useScript.appendChild(through);
    useScript.appendChild(document.createTextNode(' ' + tr('webcamScript', 'Use the stream script')));
    // For a YouTube video: its player's own controls, shown unless unticked.
    var controls = el('label', 'lv-cam-check'), check = el('input');
    check.type = 'checkbox';
    check.checked = raw.controls !== 0;
    controls.appendChild(check);
    controls.appendChild(document.createTextNode(' ' + tr('webcamControls', 'Show the YouTube controls')));
    var onTube = function () {
      var u = url.value.trim();
      return !!youtubeOf(page && page.url === u ? page.page : u);
    };
    // Saved, but not seen: said before, with a box to show it all the same.
    var hidden = el('div', 'lv-cam-hidden'), why = el('div', 'lv-cam-note'), showIt = el('label', 'lv-cam-check'), show = el('input');
    show.type = 'checkbox';
    show.checked = true;
    showIt.appendChild(show);
    showIt.appendChild(document.createTextNode(' ' + tr('webcamShowIt', 'Show this webcam')));
    hidden.appendChild(why);
    hidden.appendChild(showIt);
    var read = function () {
      var u = url.value.trim();
      return formCam(raw, { name: name.value, url: u, page: page && page.url === u ? page.page : null,
        type: type.value, script: scriptOn ? through.checked : !!raw.script, controls: !onTube() || check.checked, cat: cats });
    };
    var update = function () {
      controls.style.display = onTube() ? '' : 'none';
      if (!typeSet) type.value = isVideo({ url: url.value.trim() }) ? 'video' : 'picture';
      var t = targets.filter(function (x) { return x.url === where.value; })[0];
      var state = old ? '' : where.value ? (t && !t.on ? 'off' : t && t.part ? 'part' : '')
        : ownHidden === true ? 'off' : ownHidden ? 'part' : '';
      var text = [state === 'off' ? tr('webcamListOff', 'This list is hidden in the settings.')
        : state === 'part' ? tr('webcamListPart', 'Some places of this list are hidden in the settings.') : '',
      validUrl(url.value) && !ofKinds(read(), kinds) ? (kinds === 'video' ? tr('webcamOnlyVideo', 'The map only shows video webcams.')
        : tr('webcamOnlyPhoto', 'The map only shows photo webcams.')) : ''].filter(Boolean).join(' ');
      why.textContent = text;
      hidden.style.display = text ? '' : 'none';
    };
    var look = function () { preview(url.value, scriptOn && through.checked); };
    through.addEventListener('change', look);
    // The embed code of a webcam site, pasted: its picture, page and name.
    url.addEventListener('input', function () {
      err.style.display = 'none';
      var code = embedOf(url.value);
      if (code) {
        page = code;
        url.value = code.url;
        if (!name.value.trim()) name.value = code.name;
      }
      update();
      clearTimeout(previewTimer);
      previewTimer = setTimeout(look, 600);
    });
    type.addEventListener('change', function () { typeSet = true; update(); });
    where.addEventListener('change', update);
    var row = el('div', 'lv-cam-foot');
    var ok = el('button', 'lv-cam-add', old ? tr('webcamSaveBtn', 'Save') : tr('webcamAddBtn', 'Add'));
    ok.type = 'submit';
    var cancel = el('button', 'lv-cam-del', tr('cancel', 'Cancel'));
    cancel.type = 'button';
    cancel.addEventListener('click', closePopup);
    row.appendChild(cancel);
    row.appendChild(ok);
    [name, url, shot, field(tr('webcamType', 'Type:'), type), field(tr('webcamCat', 'Category:'), cat), chips]
      .concat(!old && targets.length ? [field(tr('webcamList', 'List:'), where)] : [])
      .concat(scriptOn ? [useScript] : []).concat([controls, hidden, err, row]).forEach(function (n) { form.appendChild(n); });
    form.addEventListener('submit', function (ev) {
      ev.preventDefault();
      if (ok.disabled) return;
      if (!validUrl(url.value)) {
        fail(tr('webcamBadUrl', 'The address must start with http:// or https://'));
        url.focus();
        return;
      }
      update();
      var cam = read(), shows = !!why.textContent && show.checked, list = entry ? entry.list : where.value;
      if (!old) { cam.lon = +ll.lng.toFixed(5); cam.lat = +ll.lat.toFixed(5); }
      var showKind = function () {
        if (!shows || ofKinds(cam, kinds)) return;
        window.setWebcamKinds('');
        document.title = 'cams:' + (on ? '1' : '0') + ':' + kinds;
      };
      if (list) {
        ok.disabled = true;
        askList({ list: list, op: entry ? 'set' : 'add', i: entry ? entry.i : -1, url: raw.url, cam: cam, show: shows }, function (done) {
          ok.disabled = false;
          if (!done) { fail(tr('webcamListFailed', 'This list could not be changed')); return; }
          if (form.isConnected) closePopup();
          showKind();
        });
        return;
      }
      if (old) {
        var k = own.indexOf(old);
        if (k < 0) { closePopup(); return; }
        own[k] = cam;
      } else {
        if (own.length >= MAX_USER) return;
        own.push(cam);
        if (shows) console.log('[camshow] ' + cam.url);
      }
      closePopup();
      unspread();
      showKind();
      saveOwn();
    });
    update();
    var pop = newPopup(ll, 'lv-cam-popup', form);
    pop.on('close', function () { clearTimeout(previewTimer); });
    look();
    setTimeout(function () { name.focus(); }, 0);
  }

  // ---- The button ----
  function render() {
    if (btn) btn.classList.toggle('active', on);
    if (!btn) return;
    ['photo', 'video'].forEach(function (kind) { btn.querySelector('.lv-half-' + kind).classList.toggle('on', on && (!kinds || kinds === kind)); });
  }
  /** What the map shows: 'photo', 'video', or '' for both. */
  window.setWebcamKinds = function (saved) {
    var next = camKinds(saved);
    if (next === kinds) return;
    kinds = next;
    render();
    var cam = shown >= 0 ? all()[shown] : null;
    if (cam && !ofKinds(cam, kinds)) closePopup();
    unspread();
    apply();
  };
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
  /** Which of the user's cameras the settings hide, from QML. */
  window.setMyWebcamsOff = function (saved) {
    var next = mineOff(saved);
    if (JSON.stringify(next) === JSON.stringify(ownHidden)) return;
    ownHidden = next;
    closePopup();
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
    listStale = !!listed;
    listLoading = false; listFailed = false;
    apply();
  };
  /** The lists a camera can be added to, from QML. */
  window.setWebcamTargets = function (saved) { targets = readTargets(saved); };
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
    // Cut across from corner to corner: photos over, videos under.
    btn.innerHTML = '<svg viewBox="0 0 36 36">' +
      '<g class="lv-half lv-half-photo"><polygon points="0,0 36,0 0,36"/><g transform="translate(11 11) scale(.62) translate(-12 -12)"><path d="' + PHOTO_BODY + '"/><circle cx="12" cy="12.5" r="3.5"/></g></g>' +
      '<g class="lv-half lv-half-video"><polygon points="36,0 36,36 0,36"/><g transform="translate(25.5 25.5) scale(.4) translate(-32 -32)"><path d="' + CAMERA_LENS + '"/><path d="' + CAMERA_BODY + '"/><circle class="lv-cam-light" cx="18" cy="25" r="1.6"/></g></g>' +
      '<line class="lv-cut" x1="0" y1="36" x2="36" y2="0"/></svg>';
    /** The half of the button under the pointer. */
    var halfAt = function (e) {
      var r = btn.getBoundingClientRect();
      return (e.clientX - r.left) / r.width + (e.clientY - r.top) / r.height < 1 ? 'photo' : 'video';
    };
    var over = function (half) {
      ['photo', 'video'].forEach(function (kind) { btn.querySelector('.lv-half-' + kind).classList.toggle('over', kind === half); });
      btn.title = (half === 'photo' ? tr('webcamKindPhoto', 'Photo webcams') : half === 'video' ? tr('webcamKindVideo', 'Video webcams') : tr('webcams', 'Webcams')) +
        ' · ' + tr('webcamAddHint', 'right click on the map to add one');
    };
    over('');
    btn.addEventListener('mousemove', function (e) { over(halfAt(e)); });
    btn.addEventListener('mouseleave', function () { over(''); });
    // Each half turns its webcams on and off; none on, no webcams.
    btn.addEventListener('click', function (e) {
      if (!e.detail) window.setWebcams(!on);   // from the keyboard: both halves
      else {
        var half = halfAt(e), other = half === 'photo' ? 'video' : 'photo';
        if (!on) { window.setWebcamKinds(half); window.setWebcams(true); }
        else if (!kinds) window.setWebcamKinds(other);
        else if (kinds === other) window.setWebcamKinds('');
        else window.setWebcams(false);
      }
      document.title = 'cams:' + (on ? '1' : '0') + ':' + kinds;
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
      var hit = hitAt(e.point), now = !!hit, cv = m.getCanvas();
      // Its name in a tooltip, as the spread cameras' badges have.
      var cam = hit && !hit.properties.cluster ? all()[hit.properties.i] : null;
      var name = cam ? camName(cam) : '';
      if (cv.title !== name) cv.title = name;
      if (now === pointing) return;
      pointing = now;
      cv.style.cursor = now ? 'pointer' : '';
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
      camForm(e.lngLat, null);
    });
  }
  wire();
  _widgetAdapter.onMapReady(function () { wire(); apply(); });
  // A new base map drops the source: put back.
  _widgetAdapter.onRestyle(function () { unspread(); colorsKey = ''; groupImages.clear(); apply(); });

  return { kindOf: kindOf, userCams: userCams, isOn: function () { return on; }, count: function () { return all().length; } };
})();
