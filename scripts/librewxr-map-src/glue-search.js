// ==========================================================================
// Place search of the map (MapLibre page). A magnifier button in the right
// column opens a field; Photon (photon.komoot.io, OpenStreetMap data, the
// geocoder the widget's settings use too) lists the places, a click or
// Enter flies the map there and leaves a pin on it.
// ==========================================================================
var WidgetSearch = (function () {
  var PHOTON = 'https://photon.komoot.io/api';
  var MIN_CHARS = 2;    // typed before it searches by itself; Enter searches at one
  var DELAY = 250;      // the public server is shared: not a request per letter
  var TIMEOUT = 15000;
  var LIMIT = 6;
  var MIN_ZOOM = 3, MAX_ZOOM = 13;   // the page's own range, on 256 px tiles
  // What is looked for first: places, without the addresses and the shops
  // (Photon files those under house and street; "Londres" gave the shops nearby).
  var LAYERS = ['country', 'state', 'county', 'city', 'district', 'locality', 'other'];
  // Bodies that share a place's name without being one.
  var NOT_PLACES = ['political', 'local_authority', 'religious_administration'];
  // Photon's kinds of place, and the zoom that shows one when it has no extent.
  var KIND_FLOOR = { country: 4, state: 5, county: 7, city: 9 };
  var KIND_ZOOM = { country: 5, state: 7, county: 9, city: 10, district: 12, locality: 12, street: 13, house: 13 };

  /** The language asked: the widget's when Photon has it (a place is then
      found by its name in it, Londres for London), else each place's own. */
  function langOf(locale) {
    var l = String(locale || '').slice(0, 2).toLowerCase();
    return ['en', 'fr', 'de'].indexOf(l) >= 0 ? l : 'default';
  }

  /** The request: the results nearer the map's centre first, the more so
      as it is zoomed in; every: the addresses and the shops too. */
  function searchUrl(q, center, lang, every) {
    var u = PHOTON + '?q=' + encodeURIComponent(q) + '&limit=' + LIMIT + '&lang=' + (lang || 'default');
    if (!every) u += LAYERS.map(function (l) { return '&layer=' + l; }).join('');
    if (center && isFinite(center.lat) && isFinite(center.lon)) {
      // Round the world more than once, the map goes past 180: Photon refuses it.
      var lon = ((center.lon + 180) % 360 + 360) % 360 - 180;
      u += '&lat=' + center.lat.toFixed(2) + '&lon=' + lon.toFixed(2);
      if (isFinite(center.zoom)) u += '&zoom=' + Math.max(0, Math.min(18, Math.round(center.zoom)));
    }
    return u;
  }

  function clean(s) { return typeof s === 'string' ? s.trim() : ''; }

  /** The first line of a result: its name, or the street and number. */
  function titleOf(pr) {
    var name = clean(pr.name);
    if (name) return name;
    var street = clean(pr.street);
    if (!street) return '';
    var no = clean(pr.housenumber);
    return no ? street + ' ' + no : street;
  }

  /** The second line: where it is, three names at most, none twice. */
  function detailOf(pr, title) {
    var seen = [title.toLowerCase()], parts = [];
    [pr.district, pr.city, pr.county, pr.state, pr.country].forEach(function (p) {
      p = clean(p);
      if (p && seen.indexOf(p.toLowerCase()) < 0) { seen.push(p.toLowerCase()); parts.push(p); }
    });
    return parts.slice(0, 3).join(', ');
  }

  /** Photon's GeoJSON into the list shown: bad rows and doubles left out. */
  function parse(json) {
    var out = [], seen = {};
    ((json && json.features) || []).forEach(function (f) {
      var pr = (f && f.properties) || {}, c = f && f.geometry && f.geometry.coordinates;
      if (!c || c.length < 2 || NOT_PLACES.indexOf(pr.osm_value) >= 0) return;
      var lon = Number(c[0]), lat = Number(c[1]);
      if (!isFinite(lat) || !isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) return;
      var name = titleOf(pr);
      if (!name) return;
      var detail = detailOf(pr, name), key = (name + '|' + detail).toLowerCase();
      if (seen[key]) return;
      seen[key] = true;
      var ext = pr.extent;
      out.push({
        name: name, detail: detail, lat: lat, lon: lon, kind: pr.type || '',
        extent: ext && ext.length === 4 && ext.every(isFinite) ? ext.map(Number) : null
      });
    });
    return out;
  }

  function mercY(latDeg) {
    var s = Math.sin(Math.max(-85, Math.min(85, latDeg)) * Math.PI / 180);
    return 0.5 * Math.log((1 + s) / (1 - s));
  }

  /** The zoom that frames a result in a view of w by h pixels: its extent
      when Photon gives one (a city, a region), else by its kind of place.
      Not wider than its kind's floor. */
  function zoomFor(item, w, h) {
    var z = KIND_ZOOM[item.kind] || 11, e = item.extent;
    if (e && w > 0 && h > 0) {
      var fx = Math.abs(e[2] - e[0]) / 360;                              // the world's width taken
      var fy = Math.abs(mercY(e[1]) - mercY(e[3])) / (2 * Math.PI);       // and its height
      // Over half the world wide, the extent counts far islands.
      if (fx > 0 && fx < 0.5 && fy > 0) z = Math.min(Math.log(w / (256 * fx)), Math.log(h / (256 * fy))) / Math.LN2 - 0.4;
    }
    z = Math.max(z, KIND_FLOOR[item.kind] || MIN_ZOOM);
    return Math.max(MIN_ZOOM, Math.min(MAX_ZOOM, Math.round(z * 10) / 10));
  }

  var api = { searchUrl: searchUrl, langOf: langOf, titleOf: titleOf, detailOf: detailOf, parse: parse, zoomFor: zoomFor, MIN_CHARS: MIN_CHARS };
  if (typeof document === 'undefined' || typeof _widgetAdapter === 'undefined') return api;

  var box = document.getElementById('lv-search');
  var btn = document.getElementById('lv-search-btn');
  var input = document.getElementById('lv-search-input');
  var list = document.getElementById('lv-search-list');
  if (!box || !btn || !input || !list) return api;

  var label = tr('search', 'Search a place');
  btn.title = label;
  input.placeholder = label;
  input.setAttribute('aria-label', label);

  var items = [], sel = -1, timer = null;
  var seq = 0, shown = 0;   // the last search sent, the last one shown
  var asked = '';   // the text searched now
  var goFor = null; // Enter pressed on this text before its answer
  var found = '';   // the text the list answers

  function isOpen() { return box.classList.contains('open'); }
  function open() {
    box.classList.add('open');
    btn.classList.add('active');
    input.focus();
    input.select();
  }
  function close() {
    box.classList.remove('open');
    btn.classList.remove('active');
    input.blur();
  }

  function mark() {
    for (var i = 0; i < list.children.length; i++) list.children[i].classList.toggle('sel', i === sel);
    var cur = list.children[sel];
    if (cur && cur.scrollIntoView) cur.scrollIntoView({ block: 'nearest' });
  }

  /** The list: the results, or one line saying why there are none. */
  function render(message) {
    list.textContent = '';
    items.forEach(function (it, i) {
      var row = document.createElement('div'), n = document.createElement('b'), d = document.createElement('span');
      n.textContent = it.name;
      d.textContent = it.detail;
      row.appendChild(n);
      if (it.detail) row.appendChild(d);
      row.addEventListener('mouseenter', function () { sel = i; mark(); });
      row.addEventListener('click', function () { go(i); });
      list.appendChild(row);
    });
    if (message) {
      var m = document.createElement('div');
      m.className = 'msg';
      m.textContent = message;
      list.appendChild(m);
    }
    list.classList.toggle('shown', list.children.length > 0);
    mark();
  }

  /** Photon's answer. The widget asks for it when the page is read from a
      file, as it is there: Photon does not answer such a page (CORS). */
  var asks = {}, askId = 0;
  window.searchReply = function (id, status, text) {
    var done = asks[id];
    delete asks[id];
    if (done) done(status, text);
  };
  function getJson(url) {
    return new Promise(function (ok, fail) {
      if (location.protocol !== 'file:') {
        fetch(url).then(function (r) {
          if (!r.ok) throw new Error('HTTP ' + r.status);
          return r.json();
        }).then(ok, fail);
        return;
      }
      var id = ++askId;
      asks[id] = function (status, text) {
        if (status !== 200) return fail(new Error('HTTP ' + status));
        try { ok(JSON.parse(text)); } catch (e) { fail(e); }
      };
      setTimeout(function () { window.searchReply(id, 0, ''); }, TIMEOUT);
      console.log('[search] get:' + id + ' ' + url);
    });
  }

  /** No search waiting any more, and the answers still to come unread. */
  function cancel() {
    clearTimeout(timer);
    shown = seq;
    asked = '';
    goFor = null;
  }
  function empty() {
    cancel();
    items = [];
    sel = -1;
    found = '';
    render(null);
  }

  /** Searches the field's text. An answer takes over a second: those to the
      first letters show while the next are typed, in their order. */
  function run() {
    var q = input.value.trim();
    clearTimeout(timer);
    if (!q || q === found || q === asked) return;
    var my = ++seq, center = _widgetAdapter.getCenter(), lang = langOf(SYS_LOCALE);
    asked = q;
    if (!items.length) render(tr('loading', 'Loading…'));
    function ask(every) { return getJson(searchUrl(q, center, lang, every)).then(parse); }
    ask(false).then(function (places) {
      return places.length || my !== seq ? places : ask(true);
    }).then(function (places) {
      if (my <= shown) return;
      shown = my;
      if (asked === q) asked = '';
      items = places;
      found = q;
      sel = items.length ? 0 : -1;
      // Nothing for the first letters says nothing of the rest.
      if (items.length) render(null);
      else render(my === seq ? tr('searchNone', 'No place found') : tr('loading', 'Loading…'));
      if (goFor === q && input.value.trim() === q && items.length) go(0);
    }).catch(function () {
      if (my <= shown || my !== seq) return;
      shown = my;
      asked = '';
      found = '';
      items = [];
      sel = -1;
      render(tr('searchFailed', 'Search unavailable'));
    });
  }

  function go(i) {
    var it = items[i];
    if (!it) return;
    cancel();   // else a search still under way fills the list again
    var m = document.getElementById('lv-map'), css = document.documentElement.style;
    // Less what the widget's column and time bar cover.
    var w = m.clientWidth - (parseFloat(css.getPropertyValue('--aww-inset')) || 0);
    var h = m.clientHeight - (parseFloat(css.getPropertyValue('--aww-bottom')) || 0);
    _widgetAdapter.flyTo(it.lat, it.lon, zoomFor(it, w, h));
    if (_widgetAdapter.setPin) _widgetAdapter.setPin(it.lat, it.lon, it.name, tr('searchClear', 'Remove the pin'));
    input.value = it.name;
    items = [];
    sel = -1;
    found = '';
    render(null);
    close();
  }

  /** The button there or not, from the widget's setting; the buttons under
      it move up. */
  window.setMapSearch = function (on) {
    document.body.classList.toggle('lv-nosearch', !on);
    if (on) return;
    if (isOpen()) close();
    input.value = '';
    empty();
    if (_widgetAdapter.clearPin) _widgetAdapter.clearPin();
  };
  if (!SEARCH_INIT) document.body.classList.add('lv-nosearch');

  btn.addEventListener('click', function () { if (isOpen()) close(); else open(); });
  input.addEventListener('input', function () {
    clearTimeout(timer);
    goFor = null;
    var q = input.value.trim();
    if (!q && _widgetAdapter.clearPin) _widgetAdapter.clearPin();
    if (q.length < MIN_CHARS) { empty(); return; }
    timer = setTimeout(run, DELAY);
  });
  // The keys stay in the field: the page's letters (layers, loop) and Esc
  // (the widget's help) are not for it.
  input.addEventListener('keydown', function (e) {
    e.stopPropagation();
    if (e.isComposing) return;   // the keys of an input method choosing its signs
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      if (!items.length) return;
      e.preventDefault();
      sel = (sel + (e.key === 'ArrowDown' ? 1 : items.length - 1)) % items.length;
      mark();
    } else if (e.key === 'Enter') {
      e.preventDefault();
      // Not a list still answering what was typed before.
      if (items.length && found === input.value.trim()) go(sel >= 0 ? sel : 0);
      else { run(); goFor = input.value.trim(); }
    } else if (e.key === 'Escape') {
      e.preventDefault();
      close();
    }
  });
  input.addEventListener('keyup', function (e) { e.stopPropagation(); });
  // The widget leaves Esc to the field while it has the keyboard (full screen).
  input.addEventListener('focus', function () { console.log('[search] typing:1'); });
  input.addEventListener('blur', function () { console.log('[search] typing:0'); });
  // A press anywhere else on the page puts the field away.
  document.addEventListener('pointerdown', function (e) {
    if (isOpen() && !box.contains(e.target) && !btn.contains(e.target)) close();
  }, true);

  return api;
})();
if (typeof module !== 'undefined' && typeof window === 'undefined') { module.exports = WidgetSearch; }
