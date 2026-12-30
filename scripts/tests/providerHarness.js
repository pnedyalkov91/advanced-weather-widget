'use strict';
// Test harness for the weather providers (contents/ui/providers/weather/*.js).
//
// A provider is a QML JavaScript module that is handed the weather service, sends an XMLHttpRequest and writes
// what it learned into service.weatherRoot. This file supplies what the QML engine and the service normally supply,
// so the providers run in plain node, with answers that the test scripts:
//
//   - a fixed clock (Mon 15 June 2026, 10:30 UTC) and Qt.formatDate / formatTime that work on UTC,
//   - XMLHttpRequest answering from a route table (first matching route wins; no match = HTTP 404 and it is recorded),
//   - a service whose members are exactly the ones the providers use: reading a member that is not in the fake is
//     recorded (and the tests fail on it), so the fake cannot drift away from the real service unnoticed.
//
// TZ must be UTC: the test files set process.env.TZ = 'UTC' before anything else.
const path = require('node:path');
const { loadQmlJs } = require('./loadQmlJs.js');

const UI = path.join(__dirname, '../../contents/ui');
const NOW = Date.UTC(2026, 5, 15, 10, 30, 0);

const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const pad = (n, w = 2) => String(n).padStart(w, '0');
function fmt(d, f) {
  return f.replace(/yyyy|MM|ddd|dd|HH|mm|ss/g, (t) => ({
    yyyy: pad(d.getUTCFullYear(), 4), MM: pad(d.getUTCMonth() + 1), dd: pad(d.getUTCDate()), ddd: DAYS[d.getUTCDay()],
    HH: pad(d.getUTCHours()), mm: pad(d.getUTCMinutes()), ss: pad(d.getUTCSeconds()),
  })[t]);
}

class FakeDate extends Date {
  constructor(...a) { if (a.length === 0) super(NOW); else super(...a); }
  static now() { return NOW; }
}

function makeEnv(routes) {
  const env = { requests: [], unmatched: [], logs: [], errors: [], pending: 0, later: [] };
  class XHR {
    constructor() { this.readyState = 0; this.status = 0; this.responseText = ''; this.onreadystatechange = null; this._headers = {}; }
    open(method, url) { this.method = method; this.url = String(url); }
    setRequestHeader(k, v) { this._headers[k] = v; }
    getResponseHeader() { return null; }
    abort() { this.onreadystatechange = null; }
    send(body) {
      env.requests.push({ method: this.method, url: this.url, headers: Object.assign({}, this._headers), body: body === undefined ? null : body });
      const hit = routes.find((r) => (r[0] instanceof RegExp ? r[0].test(this.url) : this.url.includes(r[0])));
      if (!hit) env.unmatched.push(this.url);
      const res = hit ? hit[1] : { status: 404, body: '' };
      env.pending++;
      setImmediate(() => {
        env.pending--;
        this.status = res.status === undefined ? 200 : res.status;
        this.responseText = typeof res.body === 'string' ? res.body : JSON.stringify(res.body);
        this.readyState = 4;
        // like the QML engine: an exception inside a handler is logged, it does not stop anything else
        try { if (this.onreadystatechange) this.onreadystatechange(); } catch (e) { env.errors.push(String(e && e.message)); }
      });
    }
  }
  XHR.DONE = 4;
  env.globals = {
    Date: FakeDate,
    XMLHttpRequest: XHR,
    Qt: {
      formatDate: (d, f) => fmt(new Date(d), f),
      formatTime: (d, f) => fmt(new Date(d), f),
      callLater: (fn) => { env.later.push(fn); },
      locale: () => ({ name: 'en_US' }),
      platform: { os: 'linux' },
      application: { version: 'test' },
    },
    Plasmoid: { configuration: { debugMode: false } },
    i18n: (s, ...a) => String(s).replace(/%(\d)/g, (_, i) => a[i - 1]),
    console: { log: (...a) => env.logs.push(a.join(' ')), warn: (...a) => env.logs.push('warn: ' + a.join(' ')), error: (...a) => env.logs.push('error: ' + a.join(' ')) },
  };
  /** Waits until every request has been answered and every Qt.callLater has run. */
  env.settle = async () => {
    for (let i = 0; i < 200; i++) {
      while (env.later.length) env.later.shift()();
      if (env.pending === 0 && env.later.length === 0) { await new Promise((r) => setImmediate(r)); if (env.pending === 0 && env.later.length === 0) return; }
      await new Promise((r) => setImmediate(r));
    }
    throw new Error('requests never settled');
  };
  return env;
}

/** The weather service as the providers see it. `over` replaces or adds members (API keys, location ...). */
function makeService(over = {}) {
  const calls = [];
  const unknown = [];
  const root = {
    loading: true, hourlyData: undefined, weatherDataStaged: undefined, updateText: '', weatherAlerts: undefined, weatherData: undefined,
    hourlyResults: {}, rememberedHours: {},
    setHourlyResult(dateStr, arr) { this.hourlyResults[dateStr] = arr; },
    rememberTodayHours(dateStr, arr) { this.rememberedHours[dateStr] = arr; },
    pastHoursFor() { return []; },
  };
  const rec = (name) => (...a) => { calls.push([name, ...a.filter((x) => typeof x !== 'object' && typeof x !== 'function')]); };
  const svc = {
    _refreshGen: 1, weatherRoot: root,
    latitude: 42.7, longitude: 23.3, altitude: 550, forecastDays: 5, countryCode: 'bg', timezone: 'Europe/Sofia',
    openMeteoModel: 'best_match', aqiStandardOverride: '', _bbcLocId: '', _bbcLocKey: '', api: '',
    // the API keys and the QWeather host are methods of the service (they read the settings)
    _owKey: () => 'KEY', _waKey: () => 'KEY', _pwKey: () => 'KEY', _vcKey: () => 'KEY', _qwKey: () => 'KEY', _qwHost: () => 'https://devapi.qweather.com', _tioKey: () => 'KEY', _wbKey: () => 'KEY', _sgKey: () => 'KEY',
    _qw_cur: undefined, _tio_cur: undefined, _wb_cur: undefined,
    _nativeAlertsSetThisGen: false, _nativeAqiSetThisGen: false, _aqiSettingsGen: 0,
    _tryProvider: rec('_tryProvider'), _formatUpdateText: (p) => 'updated:' + p,
    _fetchAlertsIfNeeded: rec('_fetchAlertsIfNeeded'), _fetchSunTimesOpenMeteo: rec('_fetchSunTimesOpenMeteo'),
    _fetchPollen: rec('_fetchPollen'), _mergeAqiData: rec('_mergeAqiData'),
    // computed by the widget, no request; and which service the alerts come from ("Weather provider")
    _completeSunTimes: rec('_completeSunTimes'), alertsProvider: 'provider',
  };
  Object.assign(svc, over);
  const proxy = new Proxy(svc, {
    get(t, p) { if (typeof p === 'symbol' || p in t) return t[p]; unknown.push(String(p)); return undefined; },
    set(t, p, v) { t[p] = v; return true; },
  });
  return { service: proxy, root, calls, unknown };
}

/** A weather provider loaded with its imports, plus weather.js (the `W` every provider takes as an argument).
 *  `layout` names another tree (the differential check against the pre-refactoring one, where the files sit elsewhere). */
function loadProvider(name, env, layout = { ui: UI, providers: 'providers/weather', weather: 'js/core/weather.js' }) {
  const cache = new Map();
  return {
    P: loadQmlJs(path.join(layout.ui, layout.providers, name + '.js'), cache, env.globals),
    W: loadQmlJs(path.join(layout.ui, layout.weather), cache, env.globals),
  };
}

/** JSON.stringify that keeps NaN / Infinity visible (they mean "no value" in the providers) and sorts nothing: key order is part of the shape. */
function plain(v) {
  return JSON.parse(JSON.stringify(v, (k, x) => (typeof x === 'number' && !Number.isFinite(x) ? String(x) : x === undefined ? '__undefined__' : x)));
}

module.exports = { makeEnv, makeService, loadProvider, plain, NOW, UI };
