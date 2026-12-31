'use strict';
// Unit tests for contents/ui/js/core/camPlaces.js, a QML ".pragma library" file,
// and that the map (glue-webcams.js) hides what the settings show as off.
// Run: node --test scripts/tests/*.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const W = require('../librewxr-map-src/glue-webcams.js');

const src = fs.readFileSync(path.join(__dirname, '../../contents/ui/js/core/camPlaces.js'), 'utf8')
  .replace(/^\.pragma library$/m, '');
const P = vm.runInThisContext('(function () {' + src + '\nreturn { catsOf, infoOf, turn, allTokens, allOff, turnIn, turnList, showCam, rows, placeOf }; })()');

const cams = [
  { name: 'Fano', ct: 'eu', co: 'Italy', cat: ['christmas', 'city'] },
  { name: 'Rimini', ct: 'eu', co: 'Italy', cat: ['beach'] },
  { name: 'Nice', ct: 'eu', co: 'France', cat: 'beach' },
  { name: 'Aruba', ct: 'na', co: 'Aruba', cat: ['beach', 'top'] },
  { name: 'Plain', ct: 'eu', co: 'Italy' }
].map((c, i) => Object.assign({ lon: i, lat: i, url: 'https://a.org/' + i }, c));
const opt = (open, more) => Object.assign({
  depth: 1, open, continents: [{ ct: 'eu', name: 'Europe' }, { ct: 'na', name: 'North America' }, { ct: '', name: 'Unknown' }],
  noCountry: 'No country', byCountry: 'By country', byCategory: 'By category', catName: (c) => c || 'none', catOrder: ['beach', 'city']
}, more);
const CAT = { 'u#by-category': 1 };
const list = (off) => ({ url: 'u', index: 0, off });
const shown = (off) => W.zoneOn(W.userCams(cams), W.zoneOff(off)).map((c) => c.name);

test('a list with categories: categories, continents, countries, cameras', () => {
  const info = P.infoOf(cams.map(P.placeOf));
  assert.equal(info.count, 5);
  assert.deepEqual(P.rows(list([]), info, opt({})).map((r) => [r.kind, r.name]), [['branch', 'By country'], ['branch', 'By category']]);
  assert.deepEqual(P.rows(list([]), info, opt(CAT)).slice(2).map((r) => [r.name, r.count, r.depth]),
    [['beach', 3, 2], ['city', 1, 2], ['christmas', 1, 2], ['top', 1, 2], ['none', 1, 2]]);
  const open = { 'u#by-category': 1, 'u#@beach': 1, 'u#@beach|eu': 1, 'u#@beach|eu|Italy': 1 };
  assert.deepEqual(P.rows(list([]), info, opt(open, { cams })).slice(2, 8).map((r) => [r.kind, r.name || r.cam.name, r.depth]),
    [['category', 'beach', 2], ['continent', 'Europe', 3], ['country', 'France', 4], ['country', 'Italy', 4], ['cam', 'Rimini', 5], ['continent', 'North America', 3]]);
  // By country: every camera once, whatever its categories.
  const byCountry = { 'u#by-country': 1, 'u#eu': 1, 'u#eu|Italy': 1 };
  assert.deepEqual(P.rows(list([]), info, opt(byCountry, { cams })).slice(1, 8).map((r) => [r.kind, r.name || r.cam.name, r.count, r.depth]),
    [['continent', 'Europe', 4, 2], ['country', 'France', 1, 3], ['country', 'Italy', 3, 3], ['cam', 'Fano', undefined, 4], ['cam', 'Rimini', undefined, 4], ['cam', 'Plain', undefined, 4], ['continent', 'North America', 1, 2]]);
});

test('a list without categories starts at the continents, as before', () => {
  const plain = cams.map((c) => ({ ct: c.ct, co: c.co }));
  const info = P.infoOf(plain);
  assert.equal(info.cats, null);
  const rows = P.rows(list(['eu|Italy']), info, opt({ 'u#eu': 1 }));
  assert.deepEqual(rows.map((r) => [r.kind, r.name, r.count, r.tokens]),
    [['continent', 'Europe', 4, ['eu|France', 'eu|Italy']], ['country', 'France', 1, ['eu|France']], ['country', 'Italy', 3, ['eu|Italy']],
      ['continent', 'North America', 1, ['na|Aruba']]]);
  assert.deepEqual([rows[0].offCount, rows[1].offCount, rows[2].offCount], [1, 0, 1]);
});

test('by category alone: a camera in several stays while one is on', () => {
  const info = P.infoOf(cams.map(P.placeOf));
  const byCountry = P.rows(list([]), info, opt({}))[0].tokens;
  const none = P.turn([], byCountry, false);
  const beach = P.rows(list([]), info, opt(CAT))[2];
  const off = P.turn(none, beach.tokens, false);
  assert.deepEqual(shown(off), ['Fano', 'Aruba', 'Plain']);
  assert.equal(P.rows(list(off), info, opt(CAT))[2].offCount, 3);
  assert.deepEqual(P.turn(off, beach.tokens, true), none);
  assert.deepEqual(shown(P.turn(none, ['@|eu|Italy'], false)), ['Fano', 'Rimini', 'Nice', 'Aruba']);
});

test('the categories are read the same by the settings and the map', () => {
  [['a', 'a', ' b '], 'ski', ['x|y', '', 3, null], undefined, 5, ['z'.repeat(60)], Array.from({ length: 30 }, (_, i) => 'c' + i)].forEach((cat) => {
    const cam = W.userCams([{ lon: 1, lat: 1, url: 'https://a.org/1', cat }])[0];
    assert.deepEqual(cam.cat || [], P.catsOf(cat));
  });
});

test('both list formats carry the categories', () => {
  const row = [1, 2, 'A', 'https://a.org/a.jpg', 0, null, null, null, null, 'eu', 'France', null, ['beach', 'top']];
  const data = { v: 1, source: 'S', c: [row] };
  assert.deepEqual(W.decode(data, 'S')[0].cat, ['beach', 'top']);
  assert.deepEqual(W.myListCams(data, false, 'S')[0].cat, ['beach', 'top']);
});

test('a list off shows all off; a place turned on there is the only one shown', () => {
  const info = P.infoOf(cams.map(P.placeOf));
  const off = { url: 'u', index: 0, on: false, off: ['@city|eu|Italy'] };
  assert.ok(P.rows(off, info, opt({ 'u#by-country': 1, 'u#eu': 1, 'u#by-category': 1, 'u#@beach': 1, 'u#@beach|eu': 1 })).every((r) => r.offCount === r.tokens.length));
  const one = P.turnIn(off, ['@top|na|Aruba'], true, info);
  assert.equal(one.on, true);
  assert.deepEqual(shown(one.off), ['Aruba']);
  // The last one off again: the list turned on is then all on.
  const none = P.turnIn(one, ['@top|na|Aruba'], false, info);
  assert.equal(none.on, false);
  assert.ok(P.allOff(none.off, info));
  assert.deepEqual(shown(none.off), []);
  assert.deepEqual(P.turnList(none, true, info), { on: true, off: [] });
  // Hidden for a while: its places are found again.
  assert.deepEqual(P.turnList(P.turnList(one, false, info), true, info), one);
  // The same for a list without categories.
  const plain = P.infoOf(cams.map((c) => ({ ct: c.ct, co: c.co })));
  assert.deepEqual(P.turnIn({ on: false, off: [] }, ['eu|France'], true, plain), { on: true, off: ['eu|Italy', 'na|Aruba'] });
});

test('the two branches never change each other', () => {
  const info = P.infoOf(cams.map(P.placeOf));
  const open = { 'u#by-country': 1, 'u#eu': 1, 'u#by-category': 1, 'u#@beach': 1, 'u#@beach|eu': 1 };
  const rows = (l) => P.rows(Object.assign({ url: 'u', index: 0 }, l), info, opt(open));
  const split = (l) => { const r = rows(l), k = r.findIndex((x) => x.name === 'By category'); return [r.slice(0, k), r.slice(k)]; };
  const boxes = (rs) => rs.map((r) => [r.key, r.offCount]);
  // Every row of each branch, turned off then on, whatever the other shows.
  [[], P.allTokens(info).filter((t) => t[0] === '@'), P.allTokens(info).filter((t) => t[0] !== '@'), ['eu|Italy', '@beach|eu|France']].forEach((off) => {
    [0, 1].forEach((side) => split({ on: true, off })[side].forEach((row) => {
      [false, true].forEach((on) => {
        const l = { on: true, off };
        const next = P.turnIn(l, row.tokens, on, info);
        assert.deepEqual(boxes(split(next)[1 - side]), boxes(split(l)[1 - side]), row.key + ' ' + on);
      });
    }));
  });
});

test('what is ticked in either branch is shown', () => {
  const info = P.infoOf(cams.map(P.placeOf));
  const [country, category] = P.rows(list([]), info, opt({})).map((r) => r.tokens);
  // From a list off: a country alone, then a category with it.
  let l = P.turnIn({ on: false, off: [] }, ['eu|Italy'], true, info);
  assert.deepEqual(shown(l.off), ['Fano', 'Rimini', 'Plain']);
  l = P.turnIn(l, ['@top|na|Aruba'], true, info);
  assert.deepEqual(shown(l.off), ['Fano', 'Rimini', 'Aruba', 'Plain']);
  // By country emptied: the category is left.
  l = P.turnIn(l, country, false, info);
  assert.deepEqual([l.on, shown(l.off)], [true, ['Aruba']]);
  // Both emptied: the list is off; one ticked again brings only itself.
  l = P.turnIn(l, category, false, info);
  assert.equal(l.on, false);
  assert.deepEqual(shown(l.off), []);
  l = P.turnIn(l, category, true, info);
  assert.deepEqual([l.on, l.off], [true, country.slice().sort()]);
  assert.equal(shown(l.off).length, 5);
});

test('a camera made to show: its own place turned on, nothing when it shows already', () => {
  const info = P.infoOf(cams.map(P.placeOf)), rimini = cams[1];
  const names = (l) => (l.on ? shown(l.off) : []);
  assert.deepEqual(names(P.showCam({ on: false, off: [] }, rimini, info)), ['Rimini']);
  const some = { on: true, off: P.allTokens(info).filter((t) => t !== 'na|Aruba') };
  assert.deepEqual(names(P.showCam(some, rimini, info)), ['Rimini', 'Aruba']);
  const by = { on: true, off: ['eu|Italy'] };
  assert.equal(P.showCam(by, rimini, info), by);
  const plain = [{ ct: 'eu', co: 'Italy' }, { ct: 'eu', co: 'France' }];
  assert.deepEqual(P.showCam({ on: true, off: ['eu|France', 'eu|Italy'] }, plain[0], P.infoOf(plain)), { on: true, off: ['eu|France'] });
});
