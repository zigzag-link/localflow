'use strict';
// Run: node test/share.test.js
const path = require('path');
const fs = require('fs');
const os = require('os');
const http = require('http');
const assert = require('assert');
const { Engine } = require(path.join(__dirname, '..', 'src', 'engine.js'));

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-share-'));
function req(port, method, p) {
  return new Promise((resolve, reject) => {
    const r = http.request({ host: '127.0.0.1', port, path: p, method }, (res) => {
      const c = []; res.on('data', (x) => c.push(x));
      res.on('end', () => { const buf = Buffer.concat(c); let body = null; try { body = JSON.parse(buf); } catch { /* not json */ } resolve({ status: res.statusCode, headers: res.headers, buf, body }); });
    });
    r.on('error', reject); r.end();
  });
}
const wait = async (fn, what) => { for (let i = 0; i < 100; i++) { if (fn()) return; await new Promise((x) => setTimeout(x, 30)); } throw new Error('timeout ' + what); };

(async () => {
  const e = new Engine({ dataDir: path.join(tmp, 'd'), downloadsDir: path.join(tmp, 'dl'), deviceName: 'Share PC', discovery: false, localsend: null });
  await e.start(0);
  const port = e.port;
  const src = path.join(tmp, 'src'); fs.mkdirSync(src);
  fs.writeFileSync(path.join(src, 'صورة.jpg'), 'IMG');
  fs.writeFileSync(path.join(src, 'b.txt'), 'BBB');
  await assert.rejects(e.share.start([]), /No files/);
  const token = await e.share.start([path.join(src, 'صورة.jpg'), path.join(src, 'b.txt')], { pin: '77' });
  const base = `/share/${token}/`;

  const gone = await req(port, 'GET', '/share/deadbeef/');
  assert.strictEqual(gone.status, 404, 'wrong token');
  assert.match(gone.headers['content-type'], /html/, 'an expired link opens a page that says so');
  const page = await req(port, 'GET', base);
  assert.strictEqual(page.status, 200); assert.match(page.buf.toString(), /Share PC/);
  assert.strictEqual((await req(port, 'POST', base + 'prepare')).status, 401, 'PIN required');
  assert.strictEqual((await req(port, 'POST', base + 'prepare?pin=00')).status, 401, 'wrong PIN');
  // right PIN -> waits for approval; decline
  let p = req(port, 'POST', base + 'prepare?pin=77');
  await wait(() => e.snapshot().share.visitors.some((v) => v.status === 'pending'), 'visitor pending');
  e.share.decide('127.0.0.1', false);
  assert.strictEqual((await p).status, 403);
  assert.strictEqual((await req(port, 'POST', base + 'prepare?pin=77')).status, 403, 'stays declined for a while');
  // accept
  e.share.current.visitors.clear();
  p = req(port, 'POST', base + 'prepare?pin=77');
  await wait(() => e.snapshot().share.visitors.some((v) => v.status === 'pending'), 'visitor pending 2');
  e.share.decide('127.0.0.1', true);
  const r = await p;
  assert.strictEqual(r.status, 200); assert.strictEqual(r.body.files.length, 2);
  const f = r.body.files.find((x) => x.fileName === 'صورة.jpg');
  assert.strictEqual((await req(port, 'GET', `${base}download?sessionId=nope&fileId=${f.id}`)).status, 403, 'bad session');
  const d = await req(port, 'GET', `${base}download?sessionId=${r.body.sessionId}&fileId=${f.id}`);
  assert.strictEqual(d.status, 200); assert.strictEqual(d.buf.toString(), 'IMG');
  assert.match(d.headers['content-disposition'], /filename\*=UTF-8''%D8%B5/);
  assert.strictEqual(e.snapshot().share.visitors[0].downloads, 1);
  // a browser that stops half way: the file is closed, so Windows lets go of it
  const big = path.join(src, 'b.txt'); fs.truncateSync(big, 50e6);
  const open = new Set(); const { createReadStream } = fs;
  fs.createReadStream = (...a) => { const s = createReadStream(...a); open.add(s); s.on('close', () => open.delete(s)); return s; };
  await new Promise((resolve) => {
    const r3 = http.get({ host: '127.0.0.1', port, path: `${base}download?sessionId=${r.body.sessionId}&fileId=${r.body.files.find((x) => x.fileName === 'b.txt').id}` }, (res) => res.once('data', () => { r3.destroy(); resolve(); }));
  });
  await wait(() => open.size === 0, 'the file to be closed');
  fs.createReadStream = createReadStream;
  // auto-accept + no PIN
  await e.share.start([path.join(src, 'b.txt')], { autoAccept: true });
  assert.strictEqual((await req(port, 'GET', base)).status, 404, 'old link dead after a new share');
  const nb = `/share/${e.share.current.token}/`;
  const r2 = await req(port, 'POST', nb + 'prepare');
  assert.strictEqual(r2.status, 200, 'auto-accepted');
  e.share.stop();
  assert.strictEqual((await req(port, 'GET', `${nb}download?sessionId=${r2.body.sessionId}&fileId=${r2.body.files[0].id}`)).status, 404, 'stopped');
  assert.strictEqual(e.snapshot().share, null);
  await e.stop();
  console.log('ALL OK');
  process.exit(0);
})().catch((err) => { console.error('FAIL', err); process.exit(1); });
