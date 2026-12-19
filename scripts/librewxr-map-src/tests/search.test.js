// The place search of the map: the request, the list read, the zoom chosen.
const test = require('node:test');
const assert = require('node:assert');
const S = require('../glue-search.js');

test('the request: text escaped, results near the centre first', () => {
  const u = S.searchUrl('Saint-Louis & Cie', { lat: 48.25, lon: 7.3333, zoom: 6.6 }, 'fr');
  assert.match(u, /^https:\/\/photon\.komoot\.io\/api\?q=Saint-Louis%20%26%20Cie&/);
  assert.match(u, /&lang=fr&layer=country/);
  assert.match(u, /&lat=48\.25&lon=7\.33&zoom=7$/);
  assert.doesNotMatch(S.searchUrl('Paris', null), /lat=/);
  assert.doesNotMatch(S.searchUrl('Paris', null, 'fr', true), /layer=/);
  // The map gone round the world: Photon only takes -180 to 180.
  assert.match(S.searchUrl('Paris', { lat: 48, lon: 367.3 }), /&lon=7\.30$/);
  assert.match(S.searchUrl('Paris', { lat: 48, lon: -190 }), /&lon=170\.00$/);
});

test('the language: the widget\'s when Photon has it', () => {
  assert.equal(S.langOf('fr-FR'), 'fr');
  assert.equal(S.langOf('bg_BG'), 'default');
  assert.equal(S.langOf(undefined), 'default');
});

test('the list read: names, where, doubles and bad rows left out', () => {
  const f = (name, props, c) => ({ geometry: { coordinates: c }, properties: Object.assign({ name: name }, props) });
  const items = S.parse({ features: [
    f('Colmar', { city: 'Colmar', county: 'Haut-Rhin', state: 'Grand Est', country: 'France', type: 'city', extent: [7.29, 48.12, 7.41, 48.04] }, [7.35, 48.08]),
    f('Colmar', { city: 'Colmar', county: 'Haut-Rhin', state: 'Grand Est', country: 'France', type: 'city' }, [7.36, 48.09]),
    f('Rue du Ciel', { street: 'Rue du Ciel', city: 'Metz', country: 'France' }, [6.17, 49.12]),
    f('', {}, [1, 2]),
    f('Nowhere', {}, [500, 2]),
    { geometry: null, properties: { name: 'No place' } }
  ] });
  assert.equal(items.length, 2);
  assert.equal(items[0].name, 'Colmar');
  assert.equal(items[0].detail, 'Haut-Rhin, Grand Est, France');
  assert.equal(items[0].lat, 48.08);
  assert.equal(items[0].lon, 7.35);
  assert.deepEqual(items[0].extent, [7.29, 48.12, 7.41, 48.04]);
  assert.equal(items[1].detail, 'Metz, France');
  assert.equal(items[1].extent, null);
  assert.deepEqual(S.parse(null), []);
});

test('a house without a name takes its street and number', () => {
  assert.equal(S.titleOf({ street: 'Rue Haute', housenumber: '12' }), 'Rue Haute 12');
  assert.equal(S.titleOf({ street: 'Rue Haute' }), 'Rue Haute');
  assert.equal(S.titleOf({}), '');
});

test('the zoom: the extent when there is one, else the kind of place', () => {
  // A city about 0.12 degrees wide in a 900 x 600 view: a city-sized zoom.
  const city = { kind: 'city', extent: [7.29, 48.12, 7.41, 48.04] };
  const z = S.zoomFor(city, 900, 600);
  assert.ok(z >= 11 && z <= 13, 'city zoom ' + z);
  // France with its far islands: not the whole world.
  assert.equal(S.zoomFor({ kind: 'country', extent: [-178.39, 51.3, 172.3, -50.2] }, 900, 600), 5);
  // A house: the page's ceiling.
  assert.equal(S.zoomFor({ kind: 'house', extent: [7.3500, 48.0801, 7.3501, 48.0800] }, 900, 600), 13);
  // No extent: by kind, an unknown kind gets a middle zoom.
  assert.equal(S.zoomFor({ kind: 'state', extent: null }, 900, 600), 7);
  assert.equal(S.zoomFor({ kind: 'other', extent: null }, 900, 600), 11);
  // A bigger view fits the same place at a higher zoom.
  assert.ok(S.zoomFor(city, 1800, 1200) > S.zoomFor(city, 900, 600));
});
