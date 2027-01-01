'use strict';
// The webcams' stream script: contents/scripts/stream-from-script.sh and
// cors-relay.py run for real, with scripts and a server made here, and
// contents/ui/js/core/streamAnswer.js, which reads what they print.
// Run: node --test scripts/tests/*.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { loadQmlJs } = require('./loadQmlJs.js');

const root = path.join(__dirname, '../..');
const runner = path.join(root, 'contents/scripts/stream-from-script.sh');
const { read } = loadQmlJs(path.join(root, 'contents/ui/js/core/streamAnswer.js'));
const Backup = loadQmlJs(path.join(root, 'contents/ui/store/settingsBackup.js'));
const plain = (o) => JSON.parse(JSON.stringify(o));
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'aww-stream-'));
test.after(() => fs.rmSync(dir, { recursive: true, force: true }));

let made = 0;
function script(body, mode = 0o755) {
  const file = path.join(dir, `script ${++made}.sh`);
  fs.writeFileSync(file, '#!/bin/sh\n' + body + '\n', { mode });
  return file;
}
function run(...args) {
  return new Promise((done) => {
    let out = '';
    const p = spawn('sh', [runner, ...args]);
    p.stdout.on('data', (d) => { out += d; });
    p.on('close', () => done(out));
  });
}
const stop = (group) => { try { process.kill(-group, 'SIGTERM'); } catch { /* gone */ } };
const alive = (pid) => { try { process.kill(pid, 0); return true; } catch { return false; } };

test('the address and the time the script prints, in either order, in English or in French', async () => {
  const want = { url: 'https://a.org/l.m3u8?k=1', group: 0, time: '14:32:10', error: '' };
  assert.deepEqual(plain(read(await run(script('echo TIME=14:32:10; echo "https://a.org/l.m3u8?k=1"'), 'https://a.org/p'))), want);
  assert.deepEqual(plain(read(await run(script('echo "https://a.org/l.m3u8?k=1"; echo HEURE=14:32:10', 0o644), 'https://a.org/p'))), want);
});

test('the page is the last argument, as it is', async () => {
  const page = "https://a.org/p?a=1&b='$(id)";
  const file = path.join(dir, 'page');
  await run(script(`printf %s "$1" > '${file}'; echo ERROR=x`), page);
  assert.equal(fs.readFileSync(file, 'utf8'), page);
});

test('an error of the script comes alone, an address in it is not the stream', async () => {
  for (const word of ['ERROR', 'ERREUR'])
    assert.deepEqual(plain(read(await run(script(`echo "${word}=Off the air, see https://a.org/x"`), 'https://a.org/p'))),
      { url: '', group: 0, time: '', error: 'Off the air, see https://a.org/x' });
});

test('nothing printed: no stream; an address given to mpv: that one', async () => {
  assert.deepEqual(plain(read(await run(script('true'), 'https://a.org/p'))), { url: '', group: 0, time: '', error: '' });
  assert.equal(read(await run(script('mpv --really-quiet "https://a.org/v.mp4"'), 'https://a.org/p')).url, 'https://a.org/v.mp4');
});

test('a script left running gives its group, to be stopped', async () => {
  const got = read(await run(script('echo https://a.org/l.m3u8; exec sleep 60'), 'https://a.org/p'));
  assert.ok(got.group > 1 && alive(got.group));
  stop(got.group);
  await new Promise((r) => setTimeout(r, 200));
  assert.ok(!alive(got.group));
});

test('through the relay: only with its key, only the servers of the stream', async () => {
  const site = http.createServer((q, r) => {
    if (q.url === '/live/l.m3u8') { r.setHeader('Content-Type', 'application/vnd.apple.mpegurl'); r.end('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="/k"\nseg.ts\n/root.ts\nhttp://127.0.0.1:1/x.ts\n'); }
    else if (q.url === '/away') { r.writeHead(302, { Location: 'http://127.0.0.1:1/x' }); r.end(); }
    else if (q.url === '/live/endless') { r.setHeader('Content-Type', 'multipart/x-mixed-replace'); r.write('first part'); }
    else if (q.headers.range) { r.writeHead(206, { 'Content-Range': 'bytes 1-2/4' }); r.end('bc'); }
    else r.end('body of ' + q.url);
  });
  await new Promise((r) => site.listen(0, '127.0.0.1', r));
  const at = `127.0.0.1:${site.address().port}`;
  const got = read(await run(script(`echo http://${at}/live/l.m3u8`), 'https://a.org/p', 'cors'));
  try {
    const m = /^(http:\/\/127\.0\.0\.1:\d+)\/([\w-]{20,})\/http\/(.+)$/.exec(got.url);
    assert.ok(m, got.url);
    assert.ok(got.group > 1, 'the relay is stopped with the camera');
    const [, base, key] = m;
    const list = await fetch(got.url);
    assert.equal(list.headers.get('access-control-allow-origin'), '*');
    assert.deepEqual((await list.text()).trim().split('\n'), ['#EXTM3U', `#EXT-X-KEY:METHOD=AES-128,URI="/${key}/http/${at}/k"`,
      `/${key}/http/${at}/live/seg.ts`, `/${key}/http/${at}/root.ts`, 'http://127.0.0.1:1/x.ts']);
    assert.equal(await (await fetch(`${base}/${key}/http/${at}/live/seg.ts`)).text(), 'body of /live/seg.ts');
    const part = await fetch(`${base}/${key}/http/${at}/v.mp4`, { headers: { Range: 'bytes=1-2' } });
    assert.deepEqual([part.status, part.headers.get('content-range'), await part.text()], [206, 'bytes 1-2/4', 'bc']);
    assert.equal((await fetch(`${base}/wrong/http/${at}/k`)).status, 404);
    assert.equal((await fetch(`${base}/u/http/${at}/k`)).status, 404);
    assert.equal((await fetch(`${base}/${key}/http/127.0.0.1:1/x`)).status, 403);
    assert.equal((await fetch(`${base}/${key}/https/example.org/`)).status, 403);
    assert.equal((await fetch(`${base}/${key}/http/${at}/away`)).status, 403);
    // A live MJPEG stream has no end: handed on as it comes.
    const live = (await fetch(`${base}/${key}/http/${at}/live/endless`)).body.getReader();
    assert.equal(Buffer.from((await live.read()).value).toString(), 'first part');
    await live.cancel();
  } finally {
    stop(got.group);
    site.closeAllConnections();
    site.close();
  }
});

test('the script is in no backup, and none can set it', () => {
  const values = { librewxrStreamScript: '/home/me/cam.sh', librewxrMyWebcamsState: '{}' };
  assert.ok(!Backup.build(values, {}).includes('librewxrStreamScript'));
  const file = JSON.stringify({ format: Backup.FORMAT, formatVersion: 1, settings: { librewxrStreamScript: '/bin/evil', librewxrWebcams: true } });
  const parsed = Backup.parse(file);
  assert.ok(!('librewxrStreamScript' in parsed.settings));
  assert.ok(!('librewxrStreamScript' in Backup.resolveRestore(parsed.settings, values)));
});
