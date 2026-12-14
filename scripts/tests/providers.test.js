'use strict';
// Tests for the weather providers (contents/ui/providers/weather/*.js): each one is fed a made-up API answer
// (fixtures/providers.js) through the fake XMLHttpRequest and fake service of providerHarness.js, and what it writes
// into the service is checked.
//
//   * "explicit" values below were worked out by hand from the fixture (unit conversions, rounding, "closing 00:00 entry").
//   * the snapshot (snapshots/providers.snap.json) holds the complete result, so ANY change in what a provider produces shows
//     up as a failing test. After a change that is meant, run:   UPDATE_SNAPSHOTS=1 node --test scripts/tests/providers.test.js
//     and read the diff of the snapshot file.
//
// The fixtures are not recorded answers of the live services: they have the fields the providers read, in the shape the
// providers expect. They prove the parsing and conversion code, not that an API still answers that way.
process.env.TZ = 'UTC';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const H = require('./providerHarness.js');
const F = require('./fixtures/providers.js');

const SNAP_FILE = path.join(__dirname, 'snapshots/providers.snap.json');
const UPDATE = process.env.UPDATE_SNAPSHOTS === '1';
const snaps = fs.existsSync(SNAP_FILE) ? JSON.parse(fs.readFileSync(SNAP_FILE, 'utf8')) : {};
const seen = {};
function snapshot(name, value) {
  const v = H.plain(value);
  seen[name] = v;
  if (UPDATE) return;
  assert.ok(name in snaps, `no snapshot "${name}" (run with UPDATE_SNAPSHOTS=1 to create it)`);
  assert.deepEqual(v, snaps[name]);
}
test.after(() => {
  if (!UPDATE) return;
  const sorted = Object.fromEntries(Object.keys(seen).sort().map((k) => [k, seen[k]]));
  fs.writeFileSync(SNAP_FILE, JSON.stringify(sorted, null, 1) + '\n');
});

const CHAIN = ['chain'];                      // opaque: the providers only hand it back to _tryProvider
const DAY = '2026-06-16';

// name: module; sig: does the provider take W (all but Open-Meteo); routes: the fake API; key: the service method that returns the API key
const PROVIDERS = [
  { name: 'metNo', label: 'metno', W: true, routes: () => [['api.met.no', { body: F.metNo() }]], hourlyReqs: 1,
    current: { temperatureC: 18.7, humidityPercent: 50, windKmh: 7.2, pressureHpa: 1010, dewPointC: 13.7, uvIndex: 5, weatherCode: 0 }, firstHour: { hour: '00:00', tempC: 12, windKmh: 14.4, humidity: 40 } },
  { name: 'openMeteo', W: false, routes: () => [['api.open-meteo.com', { body: F.openMeteo() }]], hourlyReqs: 1,
    current: { temperatureC: 21.4, apparentC: 20.9, windKmh: 12.6, pressureHpa: 1013.2, pressureStationHpa: 950.1, visibilityKm: 24.14, uvIndex: 5.6, snowDepthCm: 2, weatherCode: 3, isDay: 1, locationUtcOffsetMins: 180, sunriseTimeText: '05:31', sunsetTimeText: '20:41' },
    firstHour: { hour: '00:00', tempC: 12, humidity: 40, pressureHpa: 1010, visibilityKm: 20 } },
  { name: 'openWeather', W: true, key: '_owKey', hourlyReqs: 1,
    routes: () => [['data/2.5/weather', { body: F.openWeatherNow() }], ['data/2.5/forecast', { body: F.openWeatherForecast() }]],
    current: { temperatureC: 20.3, apparentC: 19.8, windKmh: 12.6, pressureHpa: 1014, pressureStationHpa: 955, visibilityKm: 10, precipMmh: 0.3, locationUtcOffsetMins: 180, sunriseTimeText: '05:31', sunsetTimeText: '20:41' }, firstHour: { hour: '00:00', tempC: 12, windKmh: 7.2 } },
  { name: 'weatherApi', W: true, key: '_waKey', hourlyReqs: 1, routes: () => [['weatherapi.com', { body: F.weatherApi() }]],
    current: { temperatureC: 21.4, apparentC: 20.9, windKmh: 12.6, pressureHpa: 1013, dewPointC: 9.8, uvIndex: 5, weatherCode: 2, isDay: 1, sunriseTimeText: '05:31', sunsetTimeText: '20:41' }, firstHour: { hour: '00:00', tempC: 12, windKmh: 10 } },
  { name: 'visualCrossing', W: true, key: '_vcKey', hourlyReqs: 1, routes: () => [['visualcrossing.com', { body: F.visualCrossing() }]],
    current: { temperatureC: 21.4, windKmh: 12.6, pressureHpa: 1013, dewPointC: 9.8, uvIndex: 5, weatherCode: 2, isDay: 1, sunriseTimeText: '05:31', sunsetTimeText: '20:41', locationUtcOffsetMins: 180 }, firstHour: { hour: '00:00', tempC: 12, humidity: 40 } },
  { name: 'pirateWeather', W: true, key: '_pwKey', hourlyReqs: 1, routes: () => [['pirateweather.net', { body: F.pirateWeather() }]],
    current: { temperatureC: 21.4, humidityPercent: 48, windKmh: 12.6, dewPointC: 9.8, uvIndex: 5, weatherCode: 2, isDay: 1, locationUtcOffsetMins: 180, sunriseTimeText: '05:31', sunsetTimeText: '20:41' }, firstHour: { hour: '00:00', tempC: 12, humidity: 40 } },
  { name: 'qWeather', W: true, key: '_qwKey', hourlyReqs: 1,
    routes: () => [['/weather/now', { body: F.qWeatherNow() }], ['/weather/7d', { body: F.qWeatherDaily() }], ['/weather/72h', { body: F.qWeatherHourly() }]],
    current: { temperatureC: 21, apparentC: 20, humidityPercent: 48, windKmh: 13, dewPointC: 9, uvIndex: 7, weatherCode: 2, isDay: 1, locationUtcOffsetMins: 180, sunriseTimeText: '05:31' }, firstHour: { hour: '00:00', tempC: 12, humidity: 40, dewPointC: 7 } },
];

/** One provider, freshly loaded (the modules keep a response cache), with the given routes and service members. */
function setup(p, routes = p.routes(), over = {}) {
  const env = H.makeEnv(routes);
  const { P, W } = H.loadProvider(p.name, env);
  const s = H.makeService(over);
  const args = (...rest) => (p.W ? [s.service, W, ...rest] : [s.service, ...rest]);
  return { env, P, W, s, args };
}
const finish = (env, s) => { assert.deepEqual(s.unknown, [], 'the provider read a service member the fake does not have'); assert.deepEqual(env.unmatched, [], 'a request no route answers'); };
const tryNext = [['_tryProvider', 1]];

for (const p of PROVIDERS) {
  test(`${p.name}: fetchCurrent reads a complete answer`, async () => {
    const { env, P, s, args } = setup(p);
    P.fetchCurrent(...args(CHAIN, 0));
    await env.settle();
    finish(env, s);
    const st = s.root.weatherDataStaged;
    assert.ok(st, 'nothing was staged');
    for (const [k, v] of Object.entries(p.current)) assert.equal(st[k], v, k);
    assert.equal(s.root.loading, false);
    assert.equal(s.root.updateText, 'updated:' + (p.label || p.name));
    assert.ok(Array.isArray(st.dailyData) && st.dailyData.length >= 1, 'no daily data');
    assert.equal(st.dailyData[0].dateStr, '2026-06-15');
    assert.ok(!s.calls.some((c) => c[0] === '_tryProvider'), 'fell through to the next provider');
    snapshot(`${p.name} current`, { staged: st, calls: s.calls, requests: env.requests.map((r) => [r.method, r.url]), headers: env.requests.map((r) => r.headers) });
  });

  test(`${p.name}: fetchCurrent hands over to the next provider on HTTP 500 and on an answer without the data`, async () => {
    for (const body of [{ status: 500, body: '' }, { status: 200, body: {} }]) {
      const { env, P, s, args } = setup(p, [['', body]]);
      P.fetchCurrent(...args(CHAIN, 0));
      await env.settle();
      assert.equal(s.root.weatherDataStaged, undefined, JSON.stringify(body));
      assert.equal(s.root.loading, true);
      assert.deepEqual(s.calls.filter((c) => c[0] === '_tryProvider'), tryNext, JSON.stringify(body));
    }
  });

  test(`${p.name}: a 200 answer that is not JSON (an HTML page from a proxy, say) moves on to the next provider`, async () => {
    const { env, P, s, args } = setup(p, [['', { status: 200, body: '<html>' }]]);
    P.fetchCurrent(...args(CHAIN, 0));
    await env.settle();
    assert.equal(s.root.weatherDataStaged, undefined);
    assert.deepEqual(s.calls.filter((c) => c[0] === '_tryProvider'), tryNext);
    assert.deepEqual(env.errors, [], 'an exception inside the handler');
  });

  test(`${p.name}: an hourly answer that is not JSON does not throw and gives no hours`, async () => {
    const { env, P, s, args } = setup(p, [['', { status: 200, body: '<html>' }]]);
    P.fetchHourly(...args(DAY));
    await env.settle();
    assert.deepEqual(env.errors, [], 'an exception inside the handler');
    assert.deepEqual(H.plain(s.root.hourlyResults[DAY] || s.root.hourlyData), []);
  });

  test(`${p.name}: an answer that arrives after a newer refresh started is ignored`, async () => {
    const { env, P, s, args } = setup(p);
    P.fetchCurrent(...args(CHAIN, 0));
    s.service._refreshGen = 2;
    await env.settle();
    assert.equal(s.root.weatherDataStaged, undefined);
    assert.deepEqual(s.calls, []);
    assert.equal(env.requests.length, 1, 'a stale answer must not start the follow-up requests');
  });

  if (p.key) {
    test(`${p.name}: without an API key nothing is requested and the next provider is tried`, async () => {
      const { env, P, s, args } = setup(p, p.routes(), { [p.key]: () => '' });
      P.fetchCurrent(...args(CHAIN, 0));
      await env.settle();
      assert.equal(env.requests.length, 0);
      assert.deepEqual(s.calls.filter((c) => c[0] === '_tryProvider'), tryNext);
    });
  }

  test(`${p.name}: an hourly answer that arrives after a newer refresh started is ignored`, async () => {
    const { env, P, s, args } = setup(p);
    P.fetchHourly(...args(DAY));
    s.service._refreshGen = 2;
    await env.settle();
    assert.deepEqual(s.root.hourlyResults, {});
  });

  test(`${p.name}: fetchHourly gives the 24 hours of the day and the closing 00:00 of the next day`, async () => {
    const { env, P, s, args } = setup(p);
    P.fetchHourly(...args(DAY));
    await env.settle();
    finish(env, s);
    const hs = s.root.hourlyResults[DAY];
    assert.ok(hs && hs.length > 0, 'no hours');
    assert.equal(env.requests.length, p.hourlyReqs);
    const last = hs[hs.length - 1];
    assert.equal(last.isNextDay, true);
    assert.equal(last.hour, '00:00');
    assert.equal(hs.filter((h) => h.isNextDay).length, 1);
    for (const [k, v] of Object.entries(p.firstHour)) assert.equal(hs[0][k], v, k);
    // strictly increasing clock times inside the day
    const clock = hs.slice(0, -1).map((h) => h.hour);
    assert.deepEqual(clock, clock.slice().sort());
    if (p.name !== 'openWeather') assert.equal(hs.length, 25);       // OpenWeather answers every 3 hours: 8 + the closing entry
    else assert.equal(hs.length, 9);
    snapshot(`${p.name} hourly`, { hours: hs, requests: env.requests.map((r) => r.url) });
  });

  test(`${p.name}: fetchHourlyAll answers a range with one request, equal to fetchHourly per day`, async () => {
    const a = setup(p);
    let got, n = 0;
    a.P.fetchHourlyAll(...a.args('2026-06-16', '2026-06-17', (m) => { got = m; n++; }));
    await a.env.settle();
    finish(a.env, a.s);
    assert.equal(n, 1, 'callback must be called exactly once');
    assert.deepEqual(Object.keys(got), ['2026-06-16', '2026-06-17']);
    assert.equal(a.env.requests.length, p.hourlyReqs);
    for (const day of ['2026-06-16', '2026-06-17']) {
      const b = setup(p);
      b.P.fetchHourly(...b.args(day));
      await b.env.settle();
      assert.deepEqual(H.plain(got[day]), H.plain(b.s.root.hourlyResults[day]), day);
    }
  });

  test(`${p.name}: fetchHourlyAll gives {} when the request fails`, async () => {
    const { env, P, s, args } = setup(p, [['', { status: 500, body: '' }]]);
    let got, n = 0;
    P.fetchHourlyAll(...args('2026-06-16', '2026-06-17', (m) => { got = m; n++; }));
    await env.settle();
    assert.equal(n, 1);
    assert.deepEqual(H.plain(got), {});
  });
}

// ---------------------------------------------------------------------------------------- provider specific behaviour

test('openMeteo: a national model that leaves uv_index null is completed from the best-match answer', async () => {
  const p = PROVIDERS.find((x) => x.name === 'openMeteo');
  const { env, P, s, args } = setup(p, [[/&models=/, { body: F.openMeteo({ nullUv: true }) }], ['api.open-meteo.com', { body: F.openMeteo() }]], { openMeteoModel: 'dwd_icon_seamless' });
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  finish(env, s);
  assert.equal(env.requests.length, 2, 'primary + backup');
  assert.ok(/&models=/.test(env.requests[0].url) && !/&models=/.test(env.requests[1].url));
  assert.equal(s.root.weatherDataStaged.uvIndex, 5.6);
  assert.equal(s.root.weatherDataStaged.temperatureC, 21.4);
  snapshot('openMeteo current with backfill', { staged: s.root.weatherDataStaged, urls: env.requests.map((r) => r.url) });
});

test('openMeteo: a complete answer needs no second request', async () => {
  const p = PROVIDERS.find((x) => x.name === 'openMeteo');
  const { env, P, s, args } = setup(p);
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  assert.equal(env.requests.length, 1);
});

test('openMeteo: fetchHourlyDirect hands the day to the callback, [] on failure', async () => {
  const p = PROVIDERS.find((x) => x.name === 'openMeteo');
  let a = setup(p), got;
  a.P.fetchHourlyDirect(a.s.service, DAY, (h) => { got = h; });
  await a.env.settle();
  assert.equal(got.length, 25);
  assert.equal(got[24].isNextDay, true);
  a = setup(p, [['', { status: 500, body: '' }]]);
  a.P.fetchHourlyDirect(a.s.service, DAY, (h) => { got = h; });
  await a.env.settle();
  assert.deepEqual(H.plain(got), []);
});

test('metNo: sends the User-Agent the met.no terms of service ask for, with the altitude', async () => {
  const p = PROVIDERS.find((x) => x.name === 'metNo');
  const { env, P, s, args } = setup(p);
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  assert.match(env.requests[0].headers['User-Agent'], /^AdvancedWeatherWidget\/\S+ github\.com\/pnedyalkov91\/advanced-weather-widget$/);
  assert.match(env.requests[0].url, /lat=42\.7&lon=23\.3&altitude=550$/);
});

test('metNo: the sunrise and sunset come from a second service call (met.no has none)', async () => {
  const p = PROVIDERS.find((x) => x.name === 'metNo');
  const { env, P, s, args } = setup(p);
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  assert.deepEqual(s.calls.map((c) => c[0]), ['_fetchSunTimesOpenMeteo', '_fetchAlertsIfNeeded']);
});

test('pirateWeather: the air quality of the answer is passed on, daily snow/rain accumulation (cm) becomes mm', async () => {
  const p = PROVIDERS.find((x) => x.name === 'pirateWeather');
  const { env, P, s, args } = setup(p);
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  assert.deepEqual(s.calls.map((c) => c[0]), ['_mergeAqiData', '_fetchAlertsIfNeeded']);
  assert.equal(s.root.weatherDataStaged.dailyData[0].precipMm, 2);        // 0.2 cm
  assert.equal(s.root.weatherDataStaged.dailyData[1].precipMm, 34);       // 3.4 cm
});

test('openWeather / pirateWeather: sunrise and sunset are written on the clock of the place, not of the computer', async () => {
  // 02:31 UTC is 05:31 in Sofia (UTC+3 in June); the tests run with TZ=UTC, so a computer-clock reading would give 02:31
  for (const name of ['openWeather', 'pirateWeather']) {
    const p = PROVIDERS.find((x) => x.name === name);
    const { env, P, s, args } = setup(p);
    P.fetchCurrent(...args(CHAIN, 0));
    await env.settle();
    assert.equal(s.root.weatherDataStaged.sunriseTimeText, '05:31', name);
    assert.equal(s.root.weatherDataStaged.sunsetTimeText, '20:41', name);
  }
});

test('openWeather / pirateWeather: a place west of UTC and a half-hour zone give the right clock, and a missing offset falls back to the computer clock', async () => {
  const ow = PROVIDERS.find((x) => x.name === 'openWeather'), pw = PROVIDERS.find((x) => x.name === 'pirateWeather');
  const cases = [['openWeather', (b, off) => { b.timezone = off * 3600; return b; }, F.openWeatherNow, null], ['pirateWeather', (b, off) => { b.offset = off; return b; }, F.pirateWeather, null]];
  for (const [name, setOff, mk] of cases) {
    const p = name === 'openWeather' ? ow : pw;
    for (const [off, rise, set] of [[-5, '21:31', '12:41'], [5.5, '08:01', '23:11'], [-12, '14:31', '05:41']]) {
      const body = setOff(mk(), off);
      const routes = name === 'openWeather' ? [['data/2.5/weather', { body }], ['data/2.5/forecast', { body: F.openWeatherForecast() }]] : [['pirateweather.net', { body }]];
      const { env, P, s, args } = setup(p, routes);
      P.fetchCurrent(...args(CHAIN, 0));
      await env.settle();
      assert.equal(s.root.weatherDataStaged.sunriseTimeText, rise, `${name} ${off}`);
      assert.equal(s.root.weatherDataStaged.sunsetTimeText, set, `${name} ${off}`);
    }
    const body = name === 'openWeather' ? (() => { const b = mk(); delete b.timezone; return b; })() : (() => { const b = mk(); delete b.offset; return b; })();
    const routes = name === 'openWeather' ? [['data/2.5/weather', { body }], ['data/2.5/forecast', { body: F.openWeatherForecast() }]] : [['pirateweather.net', { body }]];
    const { env, P, s, args } = setup(p, routes);
    P.fetchCurrent(...args(CHAIN, 0));
    await env.settle();
    assert.equal(s.root.weatherDataStaged.sunriseTimeText, '02:31', name + ' without offset');   // TZ=UTC here, so this IS the computer clock
  }
});

test('openWeather: a forecast answer that is not JSON still delivers the current weather', async () => {
  const p = PROVIDERS.find((x) => x.name === 'openWeather');
  const { env, P, s, args } = setup(p, [['data/2.5/weather', { body: F.openWeatherNow() }], ['data/2.5/forecast', { body: '<html>' }]]);
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  assert.deepEqual(env.errors, []);
  assert.equal(s.root.weatherDataStaged.temperatureC, 20.3);
  assert.equal(s.root.loading, false);
  assert.deepEqual(H.plain(s.root.weatherDataStaged.dailyData), []);
});

test('met.no / Open-Meteo / OpenWeather / WeatherAPI: a 200 answer that is the JSON value null moves on to the next provider', async () => {
  for (const name of ['metNo', 'openMeteo', 'openWeather', 'weatherApi']) {
    const p = PROVIDERS.find((x) => x.name === name);
    const { env, P, s, args } = setup(p, [['', { status: 200, body: 'null' }]]);
    P.fetchCurrent(...args(CHAIN, 0));
    await env.settle();
    assert.deepEqual(s.calls.filter((c) => c[0] === '_tryProvider'), tryNext, name);
    assert.deepEqual(env.errors, [], name);
  }
});

test('qWeather: falls back to a shorter forecast span when the 7-day answer is refused', async () => {
  const p = PROVIDERS.find((x) => x.name === 'qWeather');
  const { env, P, s, args } = setup(p, [['/weather/now', { body: F.qWeatherNow() }], ['/weather/7d', { status: 403, body: '' }], ['/weather/3d', { body: F.qWeatherDaily() }]]);
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  finish(env, s);
  assert.deepEqual(env.requests.map((r) => r.url.match(/weather\/(\w+)\?/)[1]), ['now', '7d', '3d']);
  assert.equal(s.root.weatherDataStaged.dailyData.length, 5);
});

test('qWeather: the API host setting and the X-QW-Api-Key header are used', async () => {
  const p = PROVIDERS.find((x) => x.name === 'qWeather');
  const { env, P, s, args } = setup(p, p.routes(), { _qwHost: () => 'https://my.example.com', _qwKey: () => 'SECRET' });
  P.fetchCurrent(...args(CHAIN, 0));
  await env.settle();
  assert.ok(env.requests.every((r) => r.url.startsWith('https://my.example.com/v7/weather/') && r.headers['X-QW-Api-Key'] === 'SECRET'));
});
