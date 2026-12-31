// The webcams of the map: the list file, the user's cameras, the picture addresses.
const test = require('node:test');
const assert = require('node:assert');
const W = require('../glue-webcams.js');

test('the kind of an address', () => {
  assert.equal(W.kindOf('https://a.org/cam/current.jpg'), W.PICTURE);
  assert.equal(W.kindOf('https://a.org/cam/lastimage.JPEG?x=1'), W.PICTURE);
  assert.equal(W.kindOf('http://cam.dyndns.org:81/mjpg/video.mjpg'), W.STREAM);
  assert.equal(W.kindOf('https://www.youtube.com/watch?v=abc'), W.PAGE);
  assert.equal(W.kindOf('https://www.mehliskopf.de'), W.PAGE);
});

test('the list file read, bad rows left out', () => {
  const cams = W.decode({ v: 1, c: [
    [7.33, 48.25, 'Haut-Koenigsbourg', 'https://inforoute.alsace.eu/x.jpeg', 0, 757],
    [7.1, 48.0, '', 'http://cam.org/video.mjpg', 1, null],
    [7, 48, 'no address', 'javascript:alert(1)', 0, null],
    [NaN, 48, 'no place', 'https://a.org/x.jpg', 0, null]
  ] });
  assert.equal(cams.length, 2);
  assert.deepEqual(cams[0], { lon: 7.33, lat: 48.25, name: 'Haut-Koenigsbourg', url: 'https://inforoute.alsace.eu/x.jpeg', kind: W.PICTURE, ele: 757, page: null, src: 0, dir: null, ct: null, co: null });
  assert.equal(cams[1].kind, W.STREAM);
  assert.equal(cams[1].ele, null);
  assert.deepEqual(W.decode({ v: 2, c: [] }), []);
  const site = W.decode({ v: 1, c: [
    [10.98, 47.42, 'Zugspitze', 'https://www.foto-webcam.eu/webcam/zugspitze/current/1200.jpg', 0, 2962, 'https://www.foto-webcam.eu/webcam/zugspitze/', 1],
    [13.45, 47.76, 'Schafbergspitze', 'https://panodata.panomax.com/cams/180/preview_og.jpg', 0, null, 'javascript:x', 99]
  ] });
  assert.equal(site[0].page, 'https://www.foto-webcam.eu/webcam/zugspitze/');
  assert.equal(W.SOURCES[site[0].src], 'foto-webcam.eu');
  assert.equal(site[1].page, null);
  const pages = W.decode({ v: 1, c: [
    [6.99, 48.03, 'Hohneck', 'https://www.skaping.com/la-bresse/hohneck', W.PAGE, null, 'https://www.skaping.com/la-bresse/hohneck', 3],
    [7, 48, 'Some page', 'https://www.mehliskopf.de', W.PAGE, null, null, 0]
  ] });
  assert.equal(pages.length, 1);
  assert.equal(pages[0].kind, W.PAGE);
  assert.equal(W.SOURCES[pages[0].src], 'Skaping');
  assert.equal(site[1].src, 0);
  const bg = W.decode({ v: 1, c: [
    [23.3139, 42.6629, 'Sofia Hladilnika', 'https://meter.ac/gs/nodes/N43/snap.jpg', 0, 600, 'https://meter.ac/gs/nodes/N43/gauge.html', 4],
    [26.7011, 43.3067, 'Targovishte airport', 'https://airport-bg.com/cams/lbtg.jpg', 0, null, null, 5],
    [23.618, 42.256, 'Borovets, Martinovi Baraki', 'https://www.bulgaria-hotels.com/skilive/view/?embed=1&lang=en&camera=43', W.PAGE, null, null, 6]
  ] });
  assert.deepEqual(bg.map((c) => W.SOURCES[c.src]), ['meter.ac', 'airport-bg.com', 'bulgaria-hotels.com']);
  const more = W.decode({ v: 1, c: [
    [23.996, 60.0537, 'Inkoo 1', 'https://weathercam.digitraffic.fi/C0150301.jpg', 0, null, null, 7],
    [25.1798, 54.6426, 'Vilnius A1 10,04', 'https://eismoinfo.lt/eismoinfo-backend/image-provider/camera/last?id=72', 0, null, null, 11],
    [23.3139, 42.6633, 'Sofia', 'https://imgproxy.windy.com/_/normal/plain/current/1581579246/original.jpg', 0, null, 'https://www.windy.com/webcams/1581579246', 12]
  ] });
  assert.deepEqual(more.map((c) => W.SOURCES[c.src]), ['Fintraffic / Digitraffic', 'eismoinfo.lt', 'Windy.com']);
  assert.equal(more[1].kind, W.PICTURE);
  const last = W.decode({ v: 1, c: [
    [16.3034, 46.6185, 'Dolinsko sever', 'https://kamere.dars.si/kamere/Maribor/IP_30_L13.1_Dolga_vas.jpg', 0, null, 'https://www.promet.si/en/cameras', 13],
    [21.1167, 47.3178, 'Püspökladány -> Debrecen', 'https://cdnuiwebcams.utinform.hu/webcamimages/mcs217_2.jpg', 0, null, null, 14],
    [8.7096, 41.9119, 'Ajaccio: panorama', 'https://s1.vision-environnement.com/live/modules/timelapse/capture/ajaccio2.jpg', 0, null, null, 15],
    [7.5643, 46.4481, 'Adelboden: Engstligenalp', 'https://backend.roundshot.com/cams/1555/default', 0, null, null, 16],
    [5.7861, 52.972, 'Joure harbour', 'https://cdn.whatsupcams.com/snapshot/nl_joure01.jpg', 0, null, null, 17]
  ] });
  assert.deepEqual(last.map((c) => W.SOURCES[c.src]), ['Traffic Information Centre for Public Roads', 'Útinform', 'Vision-Environnement', 'Roundshot', 'WhatsUpCams']);
  const dirs = W.decode({ v: 1, c: [
    [10.98, 47.42, 'Zugspitze', 'https://a.org/1.jpg', 0, null, null, 1, 210],
    [5.79, 52.97, 'Joure', 'https://a.org/2.jpg', 0, null, null, 12, 360],
    [5.79, 52.97, 'No direction', 'https://a.org/3.jpg', 0, null, null, 12],
    [5.79, 52.97, 'Bad direction', 'https://a.org/4.jpg', 0, null, null, 12, '90'],
    [5.79, 52.97, 'Out of range', 'https://a.org/5.jpg', 0, null, null, 12, -5]
  ] });
  assert.deepEqual(dirs.map((c) => c.dir), [210, 0, null, null, null]);
  assert.deepEqual(W.decode(null), []);
});

test('the user cameras as saved: JSON or array, bad ones left out', () => {
  assert.deepEqual(W.userCams(''), []);
  assert.deepEqual(W.userCams('not json'), []);
  assert.deepEqual(W.userCams('{"a":1}'), []);
  const cams = W.userCams(JSON.stringify([
    { lon: 7.5, lat: 48.1, name: 'Mine', url: ' https://me.org/cam.jpg ' },
    { lon: 7.5, lat: 91, name: 'Off the Earth', url: 'https://me.org/cam.jpg' },
    { lon: 7.5, lat: 48, name: 'File', url: 'file:///etc/passwd' }
  ]));
  assert.deepEqual(cams, [{ lon: 7.5, lat: 48.1, name: 'Mine', url: 'https://me.org/cam.jpg' }]);
  const many = Array.from({ length: W.MAX_USER + 5 }, (_, i) => ({ lon: i / 10, lat: 0, url: 'https://a.org/' + i + '.jpg' }));
  assert.equal(W.userCams(many).length, W.MAX_USER);
});

test('the GeoJSON: listed ones then the user ones, each with its index', () => {
  const g = W.toGeoJSON([{ lon: 1, lat: 2 }, { lon: 3, lat: 4 }], [{ lon: 5, lat: 6 }]);
  assert.equal(g.features.length, 3);
  assert.deepEqual(g.features.map((f) => f.properties), [{ i: 0, user: 0 }, { i: 1, user: 0 }, { i: 2, user: 1 }]);
  assert.deepEqual(g.features[2].geometry.coordinates, [5, 6]);
  const d = W.toGeoJSON([{ lon: 1, lat: 2, dir: 0 }, { lon: 3, lat: 4, dir: null }], [{ lon: 5, lat: 6 }]);
  assert.deepEqual(d.features.map((f) => f.properties.d), [0, undefined, undefined]);
});

test('the sources turned off: left out, the indexes kept', () => {
  assert.deepEqual(W.offSources('3, 12,x,-1,999'), { 3: 1, 12: 1 });
  assert.deepEqual(W.offSources('eu:0,na:18,zz:0,eu:999'), { 'eu:0': 1, 'na:18': 1 });
  assert.deepEqual(W.offSources(''), {});
  const g = W.toGeoJSON([{ lon: 1, lat: 2, src: 0 }, { lon: 3, lat: 4, src: 3 }, { lon: 5, lat: 6, src: 7 }], [{ lon: 7, lat: 8 }], W.offSources('3'));
  assert.deepEqual(g.features.map((f) => f.properties.i), [0, 2, 3]);
  const m = W.toGeoJSON([{ lon: 1, lat: 2, src: 3, mine: true }], [], W.offSources('3'));
  assert.equal(m.features.length, 1);
});

test('a picture address made new, its query and anchor kept', () => {
  assert.equal(W.freshUrl('https://a.org/x.jpg', 5), 'https://a.org/x.jpg?_aww=5');
  assert.equal(W.freshUrl('https://a.org/x.jpg?s=1', 5), 'https://a.org/x.jpg?s=1&_aww=5');
  assert.equal(W.freshUrl('https://a.org/x.jpg#top', 5), 'https://a.org/x.jpg?_aww=5#top');
  assert.equal(W.largeUrl('https://imgproxy.windy.com/_/normal/plain/current/1/original.jpg?_aww=5'), 'https://imgproxy.windy.com/_/full/plain/current/1/original.jpg?_aww=5');
  assert.equal(W.largeUrl('https://www.foto-webcam.eu/webcam/bardolino/current/1200.jpg'), 'https://www.foto-webcam.eu/webcam/bardolino/current/1920.jpg');
  assert.equal(W.largeUrl('https://a.org/x.jpg'), 'https://a.org/x.jpg');
});

test('the webcam sites whose pages are read for their picture', () => {
  assert.ok(W.pageHasPicture('https://www.skaping.com/la-bresse/hohneck'));
  assert.ok(W.pageHasPicture('https://schafberg.panomax.com/'));
  assert.ok(W.pageHasPicture('https://www.foto-webcam.eu/webcam/zugspitze/'));
  assert.ok(!W.pageHasPicture('https://notskaping.com/a/b'));
  assert.ok(!W.pageHasPicture('https://skaping.com.evil.org/a/b'));
  assert.ok(!W.pageHasPicture('ftp://www.skaping.com/a/b'));
  assert.ok(W.pageHasPicture('https://www.bulgaria-hotels.com/skilive/view/?embed=1&lang=en&camera=43'));
});

test('the picture a page names in og:image', () => {
  const base = 'https://www.skaping.com/la-bresse/hohneck';
  assert.equal(W.ogImage('<meta property="og:image:type" content="image/jpeg" />'
    + '<meta property="og:image"   content="https://skaping.s3.gra.io.cloud.ovh.net/la-bresse/hohneck/2026/12/04/large/16-00.jpg" />', base),
    'https://skaping.s3.gra.io.cloud.ovh.net/la-bresse/hohneck/2026/12/04/large/16-00.jpg');
  assert.equal(W.ogImage("<meta content='/cams/1/x.jpg?a=1&amp;b=2' property='og:image'>", 'https://a.panomax.com/'),
    'https://a.panomax.com/cams/1/x.jpg?a=1&b=2');
  assert.equal(W.ogImage('<meta property="og:image" content="javascript:alert(1)">', base), null);
  assert.equal(W.ogImage('<title>no picture</title>', base), null);
});

test('a group spread out: every camera placed, none on another', () => {
  for (const n of [2, 5, 8, 9, 30, 120]) {
    const offs = W.spreadOffsets(n, 34);
    assert.equal(offs.length, n);
    for (let a = 0; a < n; a++) {
      assert.ok(Math.hypot(offs[a][0], offs[a][1]) >= 30, 'off the group point');
      for (let b = a + 1; b < n; b++) assert.ok(Math.hypot(offs[a][0] - offs[b][0], offs[a][1] - offs[b][1]) >= 28, n + ': ' + a + ' and ' + b);
    }
  }
});

test('the sites that keep past pictures', () => {
  assert.deepEqual(W.historyOf('https://imgproxy.windy.com/_/normal/plain/current/1688134056/original.jpg?_aww=1'), { site: 'windy', id: '1688134056' });
  assert.deepEqual(W.historyOf('https://panodata.panomax.com/cams/12656/preview_og.jpg'), { site: 'panomax', id: '12656' });
  assert.deepEqual(W.historyOf('https://backend.roundshot.com/cams/1592/default'), { site: 'roundshot', id: '1592' });
  assert.deepEqual(W.historyOf('https://www.foto-webcam.eu/webcam/bardolino/current/1200.jpg'), { site: 'foto', id: 'bardolino' });
  assert.equal(W.historyOf('https://inforoute.alsace.eu/webcam67/HAUT-KOENIGSBOURG/lastimage.jpeg'), null);
});

test('the pictures of a Windy player, each once, oldest first', () => {
  const html = "['https://imgproxy.windy.com/_/preview/plain/day/7/original/1796343335.jpg','https://imgproxy.windy.com/_/normal/plain/day/7/original/1796339580.jpg','https://imgproxy.windy.com/_/normal/plain/day/7/original/1796343335.jpg','https://imgproxy.windy.com/_/normal/plain/month/7/original/1795000000.jpg']";
  const f = W.windyFrames(html, '7', 'day');
  assert.equal(f.length, 2);
  assert.equal(f[0].url, 'https://imgproxy.windy.com/_/full/plain/day/7/original/1796339580.jpg');
  assert.ok(f[0].t < f[1].t);
  assert.equal(W.windyFrames(html, '7', 'month').length, 1);
});

test('the pictures of a Panomax day and month', () => {
  const day = W.panomaxDayFrames({ date: '2026-12-04', storage: 42, images: [
    { time: '00:00:00', available: true }, { time: '00:05:00', available: true },
    { time: '00:10:00', available: false }, { time: '21:10:00', available: true }] }, '12656');
  assert.equal(day.length, 2);
  assert.equal(day[1].url, 'https://panodata42.panomax.com/cams/12656/2026/12/04/21-10-00_default.jpg');
  assert.equal(day[1].t, Date.UTC(2026, 11, 4, 21, 10));
  const month = W.panomaxMonthFrames([{ date: '2026-11-02', time: '12:00:00', storage: 43 }, { date: '2026-11-01', time: '12:00:00', storage: 41 }], '5');
  assert.equal(month[0].url, 'https://panodata41.panomax.com/cams/5/2026/11/01/12-00-00_default.jpg');
  assert.equal(month.length, 2);
});

test('Roundshot and foto-webcam pictures made from a time', () => {
  const last = W.roundshotLatest('https://storage4.roundshot.com/656f3fd6762a86.54893814/2026-12-04/21-00-00/2026-12-04-21-00-00_default.jpg');
  assert.equal(last.base, 'https://storage4.roundshot.com/656f3fd6762a86.54893814');
  assert.equal(last.t, Date.UTC(2026, 11, 4, 21));
  assert.equal(W.roundshotUrl(last.base, Date.UTC(2026, 11, 4, 20, 50)), 'https://storage4.roundshot.com/656f3fd6762a86.54893814/2026-12-04/20-50-00/2026-12-04-20-50-00_default.jpg');
  assert.equal(W.fotoUrl('bardolino', Date.UTC(2026, 11, 4, 9, 30)), 'https://www.foto-webcam.eu/webcam/bardolino/2026/12/04/0930_hd.jpg');
  const day = W.steppedFrames(Date.UTC(2026, 11, 4, 21, 7), 'day', (t) => t);
  assert.equal(day.length, 144);
  assert.equal(day[143].t, Date.UTC(2026, 11, 4, 21, 0));
  assert.equal(day[0].t, Date.UTC(2026, 11, 3, 21, 10));
  const month = W.steppedFrames(Date.UTC(2026, 11, 4, 9, 0), 'month', (t) => t);
  assert.equal(month.length, 30);
  assert.equal(month[29].t, Date.UTC(2026, 11, 3, 12));
  assert.equal(W.wallDate(Date.UTC(2026, 0, 5, 3)), '2026-01-05');
});

test('Skaping pictures, from the one its page names', () => {
  const og = 'https://skaping.s3.gra.io.cloud.ovh.net/sommet-cap-de-pales/panoramique/2026/12/04/large/21-20.jpg?_aww=9';
  const h = W.historyOf(og);
  assert.equal(h.site, 'skaping');
  assert.equal(h.id, 'sommet-cap-de-pales/panoramique');
  assert.equal(h.t, Date.UTC(2026, 11, 4, 21, 20));
  assert.equal(W.skapingUrl(h.id, Date.UTC(2026, 10, 5, 12, 0)), 'https://skaping.s3.gra.io.cloud.ovh.net/sommet-cap-de-pales/panoramique/2026/11/05/hd/12-00.jpg');
  assert.equal(W.largeUrl(og), 'https://skaping.s3.gra.io.cloud.ovh.net/sommet-cap-de-pales/panoramique/2026/12/04/hd/21-20.jpg?_aww=9');
  assert.equal(W.historyOf('https://www.skaping.com/peyragudes/belvedere'), null);
});

test('the user lists: their addresses, names and cameras', () => {
  assert.deepEqual(W.listUrls('["file:///home/a/cams.json.gz", " https://a.org/l.json ", "ftp://x", 3, "javascript:x"]'),
    ['file:///home/a/cams.json.gz', 'https://a.org/l.json']);
  assert.deepEqual(W.listUrls('nope'), []);
  assert.equal(W.listName('file:///home/a/My%20cams.json.gz'), 'My cams');
  assert.equal(W.listName('https://a.org/l.tgz?x=1'), 'l');
  const mine = W.decode({ v: 1, source: 'My site', link: 'https://my.site', c: [[1, 2, 'A', 'https://my.site/a.jpg'], [3, 4, 'B', 'https://a.org/b.jpg', 0, null, null, 7]] }, 'cams');
  assert.equal(mine[0].src, -1);
  assert.equal(mine[0].credit, 'My site');
  assert.equal(mine[0].creditLink, 'https://my.site');
  assert.equal(mine[1].src, 7);
  const bare = W.decode({ v: 1, c: [[1, 2, 'A', 'https://my.site/a.jpg']] }, 'cams');
  assert.equal(bare[0].credit, 'cams');
  const merged = W.mergeLists([{ url: 'https://a.org/b.jpg' }], [mine, [{ url: 'https://my.site/a.jpg' }]]);
  assert.equal(merged.length, 4);
});

test('places turned off in a list of the user', () => {
  const lists = W.readLists('["file:///a/l1.json.gz", {"url": "file:///a/l2.json.gz", "off": ["eu|France", "na|", "bad", 3]}, {"url": "ftp://x"}, null]');
  assert.deepEqual(lists, [{ url: 'file:///a/l1.json.gz', off: null }, { url: 'file:///a/l2.json.gz', off: { 'eu|France': 1, 'na|': 1 } }]);
  assert.deepEqual(W.listUrls('[{"url": "https://a.org/l.json", "off": []}]'), ['https://a.org/l.json']);
  const cams = W.decode({ v: 1, c: [[2, 48, 'Paris', 'https://a.org/1.jpg', 0, null, null, null, null, 'eu', 'France'],
    [8, 50, 'Mainz', 'https://a.org/2.jpg', 0, null, null, null, null, 'eu', 'Germany'],
    [-100, 40, 'Plains', 'https://a.org/3.jpg', 0, null, null, null, null, 'na'],
    [0, 0, 'Nowhere', 'https://a.org/4.jpg']] }, 'l2');
  assert.deepEqual(cams.map((c) => c.co), ['France', 'Germany', null, null]);
  assert.deepEqual(cams.filter((c) => !W.inZoneOff(c, lists[1].off)).map((c) => c.name), ['Mainz', 'Nowhere']);
  assert.equal(W.inZoneOff(cams[3], W.zoneOff(['|'])), true);
});

test('a source turned off on one continent only', () => {
  const listed = W.decode({ v: 1, c: [[2, 48, 'Paris', 'https://a.org/1.jpg', 0, null, null, 0, null, 'eu'],
    [-74, 40.7, 'New York', 'https://a.org/2.jpg', 0, null, null, 0, null, 'na'],
    [-123, 49, 'Vancouver', 'https://a.org/3.jpg', 0, null, null, 18, null, 'na']] });
  assert.deepEqual(listed.map((c) => c.ct), ['eu', 'na', 'na']);
  assert.deepEqual(W.toGeoJSON(listed, [], W.offSources('na:0')).features.map((f) => f.properties.i), [0, 2]);
  assert.deepEqual(W.toGeoJSON(listed, [], W.offSources('0')).features.map((f) => f.properties.i), [2]);
  assert.equal(W.isOff(Object.assign({}, listed[1], { mine: true }), W.offSources('na:0')), false);
});

test('a camera in several lists: shown once, from the next list when the first one is off', () => {
  const listed = [
    { lon: 1, lat: 2, url: 'https://a.org/1.jpg', src: 0 },
    { lon: 3, lat: 4, url: 'https://a.org/2.jpg', src: 7 },
    { lon: 1, lat: 2, url: 'https://a.org/1.jpg', src: 0, mine: true },
    { lon: 5, lat: 6, url: 'https://a.org/3.jpg', src: -1, mine: true },
    { lon: 5, lat: 6, url: 'https://a.org/3.jpg', src: -1, mine: true }
  ];
  assert.deepEqual(W.toGeoJSON(listed, [], {}).features.map((f) => f.properties.i), [0, 1, 3]);
  assert.deepEqual(W.toGeoJSON(listed, [], W.offSources('0')).features.map((f) => f.properties.i), [1, 2, 3]);
});

test('pictures at a pace of their own: only those there, whatever their minutes', async () => {
  const MIN = 60000, at = (d, h, m) => Date.UTC(2026, 11, d, h, m);
  const store = (times) => { const set = new Set(times); return (t) => Promise.resolve(set.has(t)); };
  // Every half hour, 2 to 4 minutes late (La Bresse, front de neige).
  const last = at(11, 10, 2), half = [];
  for (let k = 0; k < 60; k++) half.push(last - k * 30 * MIN + (k % 3 && k ? (k % 3) * MIN : 0));
  let f = await W.pacedFrames(last, 'day', (t) => 'u' + t, store(half));
  assert.equal(f.length, 48);
  assert.ok(f.every((x) => half.includes(x.t) && x.url === 'u' + x.t));
  assert.equal(f[47].t, last);
  // Every 10 minutes on the hour, one missing.
  const tens = [];
  for (let k = 0; k < 160; k++) if (k !== 1) tens.push(at(11, 10, 0) - k * 10 * MIN);
  f = await W.pacedFrames(at(11, 10, 0), 'day', (t) => t, store(tens));
  assert.equal(f.length, 143);
  // A month: the ones near noon, today's not made yet.
  const days = half.slice(0, 3);
  for (let d = 1; d < 30; d++) days.push(at(11, 12, 2) - d * 24 * 60 * MIN);
  f = await W.pacedFrames(last, 'month', (t) => t, store(days));
  assert.equal(f.length, 29);
  assert.equal(f[28].t, at(10, 12, 2));
  // None there: no frames, for the bar to stay away.
  assert.deepEqual(await W.pacedFrames(last, 'day', (t) => t, store([])), []);
});

test('the next picture there looked for, those missing asked for once', () => {
  const list = ['a', null, null, 'd', null].map((x, i) => ({ url: x ? x : 'none' + i }));
  let asked = [];
  const get = (url, ok, ko) => { asked.push(url); if (/^none/.test(url)) ko(); else ok(); };
  const look = (i, d) => { let got; W.lookFor(list, i, d, get, (n) => { got = n; }, () => { got = 'none'; }); return got; };
  assert.equal(look(1, 1), 3);
  assert.deepEqual(asked, ['none1', 'none2', 'd']);
  asked = [];
  assert.equal(look(2, -1), 0);
  assert.deepEqual(asked, ['a']);
  assert.equal(look(4, 1), 'none');
  // Given up: nothing lands any more, nor is asked for.
  let late = null, landed = 0, n = 0;
  const quit = W.lookFor([{ url: 'x' }, { url: 'y' }], 0, 1, (u, ok, ko) => { n++; late = ko; }, () => { landed++; }, () => { landed++; });
  quit();
  late();
  assert.equal(landed + n, 1);
});

test('a video clip: a file of its own, or the one beside the picture of a Skaping video camera', () => {
  const s3 = 'https://skaping.s3.gra.io.cloud.ovh.net/';
  assert.equal(W.kindOf('https://a.example/piste.mp4?x=1'), W.VIDEO);
  assert.equal(W.clipOf(s3 + '8-milles-nautic/brehal/video/2026/12/11/10-46.jpg?_aww=5'), s3 + '8-milles-nautic/brehal/video/2026/12/11/10-46.mp4');
  assert.equal(W.clipTime(s3 + '8-milles-nautic/brehal/video/2026/12/11/10-46.mp4'), Date.UTC(2026, 11, 11, 10, 46));
  assert.equal(W.clipTime('https://a.example/piste.mp4'), null);
  const made = Date.UTC(2026, 11, 11, 12, 25, 2);
  assert.equal(W.fileTime('Fri, 11 Dec 2026 12:25:02 GMT'), made - new Date(made).getTimezoneOffset() * 60000);
  assert.equal(W.fileTime(null), null);
  assert.equal(W.clipOf(s3 + 'la-bresse/hohneck/2026/12/04/large/16-00.jpg'), null);
  assert.ok(W.isVideo({ kind: W.PAGE, url: 'https://www.skaping.com/8-milles-nautic/brehal/video' }));
  assert.ok(W.isVideo({ kind: W.PAGE, url: 'https://www.skaping.com/etretat/video/falaise-aval' }));
  assert.ok(!W.isVideo({ kind: W.PAGE, url: 'https://www.skaping.com/8-milles-nautic/brehal' }));
});

test('a camera that gives a video is marked as one on the map', () => {
  const cams = [{ lon: 1, lat: 2, url: 'https://a.example/a.jpg', kind: W.PICTURE, dir: 90 }, { lon: 1, lat: 2, url: 'http://a.example/mjpg/video.mjpg', kind: W.STREAM }];
  const own = [{ lon: 1, lat: 2, url: 'https://a.example/b.mp4' }, { lon: 1, lat: 2, url: 'https://a.example/b.jpg' }];
  assert.deepEqual(W.toGeoJSON(cams, own).features.map((f) => f.properties),
    [{ i: 0, user: 0, d: 90 }, { i: 1, user: 0, v: 1 }, { i: 2, user: 1, v: 1 }, { i: 3, user: 1 }]);
});

test('a photo camera that also has a video: from its list, or London’s clip beside the picture', () => {
  const tfl = 'https://s3-eu-west-1.amazonaws.com/jamcams.tfl.gov.uk/00001.01350';
  assert.equal(W.videoOf({ url: tfl + '.jpg' }), tfl + '.mp4');
  assert.equal(W.videoOf({ url: 'https://a.example/a.jpg' }), null);
  const live = 'https://a.example/live/playlist.m3u8';
  const cams = W.decode({ v: 1, c: [[1, 2, 'a', 'https://a.example/a.jpg', 0, null, null, 19, null, 'na', null, live], [1, 2, 'b', 'https://a.example/b.jpg', 0, null, null, 19, null, 'na', null, 'javascript:1']] });
  assert.equal(W.videoOf(cams[0]), live);
  assert.equal(W.videoOf(cams[1]), null);
  assert.equal(W.toGeoJSON(cams, []).features[0].properties.v, 1);
  assert.equal(W.kindOf(live + '?a=1'), W.VIDEO);
});

test('only photo or video webcams on the map', () => {
  const cams = [{ lon: 1, lat: 1, url: 'https://a.example/a.jpg', kind: W.PICTURE },
    { lon: 2, lat: 2, url: 'https://a.example/b.mp4', kind: W.VIDEO },
    { lon: 3, lat: 3, url: 'https://a.example/c.jpg', kind: W.PICTURE, video: 'https://a.example/c.m3u8' },
    { lon: 4, lat: 4, url: 'https://www.skaping.com/x/video', kind: W.PAGE }];
  const own = [{ lon: 5, lat: 5, url: 'https://a.example/d.jpg' }, { lon: 6, lat: 6, url: 'https://a.example/e.m3u8' }];
  const shown = (kinds) => W.toGeoJSON(cams, own, {}, W.camKinds(kinds)).features.map((f) => f.properties.i);
  assert.deepEqual(shown(''), [0, 1, 2, 3, 4, 5]);
  assert.deepEqual(shown('photo'), [0, 2, 3, 4]);
  assert.deepEqual(shown('video'), [1, 2, 3, 5]);
  assert.deepEqual(shown('bad'), [0, 1, 2, 3, 4, 5]);
});
