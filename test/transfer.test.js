'use strict';
// Run: node test/transfer.test.js
// Phone -> PC uploads of many files at once, and what the PC does per finished file.
const path = require('path');
const fs = require('fs');
const os = require('os');
const http = require('http');
const crypto = require('crypto');
const zlib = require('zlib');
const assert = require('assert');
const { Engine, uniquePath } = require(path.join(__dirname, '..', 'src', 'engine.js'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Reads a ZIP the way both kinds of unzip do: from the central directory at the end, and from the
// header in front of each file. Returns { name: contents }.
function readZip(buf) {
  const end = buf.length - 22;
  assert.strictEqual(buf.readUInt32LE(end), 0x06054b50, 'end record');
  const count = buf.readUInt16LE(end + 10);
  const cdSize = buf.readUInt32LE(end + 12);
  let p = buf.readUInt32LE(end + 16);
  assert.strictEqual(p + cdSize, end, 'central directory right before the end record');
  const out = {};
  for (let i = 0; i < count; i++) {
    assert.strictEqual(buf.readUInt32LE(p), 0x02014b50, 'central header');
    const crc = buf.readUInt32LE(p + 16);
    const size = buf.readUInt32LE(p + 24);
    const nl = buf.readUInt16LE(p + 28);
    const off = buf.readUInt32LE(p + 42);
    const name = buf.toString('utf8', p + 46, p + 46 + nl);
    assert.ok(buf.readUInt16LE(p + 8) & 0x800, 'UTF-8 names');
    assert.strictEqual(buf.readUInt16LE(p + 10), 0, 'stored as is');
    assert.strictEqual(buf.readUInt32LE(off), 0x04034b50, 'local header');
    assert.strictEqual(buf.readUInt16LE(off + 6) & 0x8, 0, 'no trailing data descriptor');
    assert.strictEqual(buf.readUInt32LE(off + 14), crc, 'local header has the checksum');
    assert.strictEqual(buf.readUInt32LE(off + 22), size, 'local header has the size');
    const lnl = buf.readUInt16LE(off + 26);
    assert.strictEqual(buf.toString('utf8', off + 30, off + 30 + lnl), name);
    const start = off + 30 + lnl + buf.readUInt16LE(off + 28);
    const data = buf.subarray(start, start + size);
    assert.strictEqual(zlib.crc32(data), crc, 'checksum of ' + name);
    out[name] = data;
    p += 46 + nl + buf.readUInt16LE(p + 30) + buf.readUInt16LE(p + 32);
  }
  return out;
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-transfer-'));
const agent = new http.Agent({ keepAlive: true, maxSockets: 8 });
function req(port, method, p, { token, body, json, headers: extra } = {}) {
  return new Promise((resolve, reject) => {
    const data = json ? Buffer.from(JSON.stringify(json)) : body;
    const headers = { ...(token ? { 'x-lf-token': token } : {}), ...(data ? { 'Content-Length': data.length } : {}), ...extra };
    const r = http.request({ host: '127.0.0.1', port, path: p, method, headers, agent }, (res) => {
      const c = []; res.on('data', (x) => c.push(x));
      res.on('end', () => { const buf = Buffer.concat(c); let b = null; try { b = JSON.parse(buf); } catch { /* not json */ } resolve({ status: res.statusCode, headers: res.headers, buf, body: b }); });
    });
    r.on('error', reject); r.end(data);
  });
}
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex');

(async () => {
  // a name is reserved the moment it is handed out
  const dir = path.join(tmp, 'u');
  const a = uniquePath(dir, ['IMG.JPG']);
  const b = uniquePath(dir, ['IMG.JPG']);
  assert.notStrictEqual(a, b, 'same name twice gives two paths');
  assert.ok(fs.existsSync(a + '.part') && fs.existsSync(b + '.part'), 'both reserved on disk');
  // A file saved in the instant between "is this name free?" and the reservation keeps its name: the
  // next file moves on to another name instead of being written over it.
  const exists = fs.existsSync;
  fs.existsSync = (q) => { const free = !exists(q); if (q === a && free) fs.renameSync(a + '.part', a); return !free; }; // the first IMG.JPG is saved just after the check
  let c;
  try { c = uniquePath(dir, ['IMG.JPG']); } finally { fs.existsSync = exists; }
  assert.ok(c !== a && c !== b, 'a name taken in between is not handed out again');
  assert.ok(!fs.existsSync(a + '.part'), 'and no stray reservation is left beside the saved file');

  const dl = path.join(tmp, 'dl');
  const e = new Engine({ dataDir: path.join(tmp, 'd'), downloadsDir: dl, deviceName: 'Test PC', discovery: false, localsend: null });
  await e.start(0);
  const port = e.port;
  e.setSettings({ autoAcceptTrusted: true });
  const token = crypto.randomBytes(24).toString('hex');
  e.devices.push({ id: 'ph1', name: 'Phone', kind: 'phone', role: 'client', token, address: '127.0.0.1', createdAt: Date.now(), lastSeen: Date.now() });
  let saves = 0;
  const save = e.historyStore.save.bind(e.historyStore);
  e.historyStore.save = () => { saves++; save(); };

  // 60 files, all called IMG.JPG, all the same size, 6 at a time: each must land intact in its own file
  const N = 60;
  const files = Array.from({ length: N }, (_, i) => { const x = crypto.randomBytes(50000); x.writeUInt32BE(i, 0); return x; });
  const offer = await req(port, 'POST', '/api/offer', { token, json: { files: files.map((f) => ({ name: 'IMG.JPG', size: f.length })) } });
  assert.strictEqual(offer.status, 200); assert.strictEqual(offer.body.status, 'accepted');
  let next = 0;
  await Promise.all(Array.from({ length: 6 }, async () => {
    while (next < N) {
      const f = files[next++];
      const r = await req(port, 'POST', `/api/upload?offer=${offer.body.offerId}&name=IMG.JPG&offset=0`, { token, body: f });
      assert.strictEqual(r.status, 200, 'upload ok');
    }
  }));
  const saved = fs.readdirSync(dl);
  assert.strictEqual(saved.length, N, 'one file each, nothing half-written: ' + saved.filter((f) => f.endsWith('.part')).join(','));
  assert.deepStrictEqual(saved.map((f) => sha(fs.readFileSync(path.join(dl, f)))).sort(), files.map(sha).sort(), 'contents intact');

  // history: not rewritten per file, and written out on stop
  assert.ok(saves <= 3, `history written ${saves} times for ${N} files`);
  assert.strictEqual(e.historyStore.data.length, N);

  // an offer of 5000 files with long folder names (well over 256 KB of JSON)
  const many = Array.from({ length: 5000 }, (_, i) => ({ name: `Trip to the mountains 2026/Day ${i % 30}/Camera roll export/IMG_${String(i).padStart(5, '0')}.HEIC`, size: 1000 }));
  assert.ok(JSON.stringify({ files: many }).length > 256 * 1024);
  const big = await req(port, 'POST', '/api/offer', { token, json: { files: many } });
  assert.strictEqual(big.status, 200, 'large offer accepted');

  // thumbnails for the phone's Receive list: only when the app supplies a thumbnailer
  const src = path.join(tmp, 'pic.jpg'); fs.writeFileSync(src, 'JPEGDATA');
  e.outbox.push({ id: 'o1', deviceId: 'ph1', name: 'pic.jpg', size: 8, path: src, addedAt: Date.now() });
  assert.strictEqual((await req(port, 'GET', `/api/download/o1?thumb=1&token=${token}`)).status, 404, 'no thumbnailer -> 404');
  e.thumbnailer = async (p) => (p === src ? Buffer.from('THUMB') : null);
  const th = await req(port, 'GET', `/api/download/o1?thumb=1&token=${token}`);
  assert.strictEqual(th.status, 200); assert.strictEqual(th.buf.toString(), 'THUMB'); assert.strictEqual(th.headers['content-type'], 'image/jpeg');
  assert.strictEqual((await req(port, 'GET', '/api/download/o1?thumb=1&token=wrong')).status, 401, 'thumbnails need the token');
  assert.ok(e.outbox.some((o) => o.id === 'o1'), 'a thumbnail does not count as a download');

  // audio plays inside the phone page: Safari needs the real audio type and byte ranges to play and seek it
  const song = path.join(tmp, 'song.mp3'); fs.writeFileSync(song, 'ID3AUDIODATA');
  e.outbox.push({ id: 'o2', deviceId: 'ph1', name: 'song.mp3', size: 12, path: song, addedAt: Date.now() });
  const au = await req(port, 'GET', `/api/download/o2?inline=1&token=${token}`, { headers: { Range: 'bytes=0-3' } });
  assert.strictEqual(au.status, 206, 'a range of the audio');
  assert.strictEqual(au.headers['content-type'], 'audio/mpeg', 'mp3 is sent as audio');
  assert.strictEqual(au.buf.toString(), 'ID3A');
  assert.ok(e.outbox.some((o) => o.id === 'o2'), 'playing a song does not count as a download');
  // saved while it plays: it leaves the list, but the player's next ranges (a seek, the next chunk) still work
  assert.strictEqual((await req(port, 'POST', '/api/outbox/ack', { token, json: { id: 'o2' } })).status, 200);
  assert.ok(!e.outbox.some((o) => o.id === 'o2'), 'saved: off the list');
  const seek = await req(port, 'GET', `/api/download/o2?inline=1&token=${token}`, { headers: { Range: 'bytes=4-7' } });
  assert.strictEqual(seek.status, 206, 'still plays after it was saved'); assert.strictEqual(seek.buf.toString(), 'UDIO');
  assert.strictEqual((await req(port, 'GET', `/api/download/o2?token=${token}`)).status, 404, 'but it cannot be downloaded again');
  const otherTok = crypto.randomBytes(16).toString('hex');
  e.devices.push({ id: 'phx', name: 'Other phone', kind: 'phone', role: 'client', token: otherTok, address: '127.0.0.1', createdAt: Date.now(), lastSeen: Date.now() });
  assert.strictEqual((await req(port, 'GET', `/api/download/o2?inline=1&token=${otherTok}`)).status, 404, 'another phone cannot play it');
  e.devices.splice(e.devices.findIndex((d) => d.id === 'phx'), 1);

  // "Save all": everything waiting for the phone in one ZIP
  e.outbox = [];
  const zdir = path.join(tmp, 'z');
  const put = (rel, data) => { const p = path.join(zdir, rel); fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, data); return p; };
  const want = {
    'IMG_0001.JPG': crypto.randomBytes(300000),
    'IMG_0001 (1).JPG': crypto.randomBytes(100000),
    'صورة العيد.jpg': crypto.randomBytes(50000),
    'Trip/a.txt': Buffer.from('hello'),
    'Trip/sub/b.txt': crypto.randomBytes(70000),
    'empty.bin': Buffer.alloc(0),
  };
  const queued = [put('one/IMG_0001.JPG', want['IMG_0001.JPG']), put('two/IMG_0001.JPG', want['IMG_0001 (1).JPG']), put('صورة العيد.jpg', want['صورة العيد.jpg'])];
  put('Trip/a.txt', want['Trip/a.txt']); put('Trip/sub/b.txt', want['Trip/sub/b.txt']);
  queued.push(path.join(zdir, 'Trip'), put('empty.bin', want['empty.bin']));
  await e.queueFiles('ph1', queued);
  assert.strictEqual((await req(port, 'GET', '/api/outbox/zip?token=wrong')).status, 401, 'the ZIP needs the token');
  const z = await req(port, 'GET', `/api/outbox/zip?token=${token}`);
  assert.strictEqual(z.status, 200);
  assert.strictEqual(z.headers['content-type'], 'application/zip');
  assert.strictEqual(Number(z.headers['content-length']), z.buf.length, 'exact size sent up front');
  const unzipped = readZip(z.buf);
  assert.deepStrictEqual(Object.keys(unzipped).sort(), Object.keys(want).sort(), 'folders kept, same names numbered');
  for (const [n, d] of Object.entries(want)) assert.ok(unzipped[n].equals(d), 'contents of ' + n);
  for (let i = 0; i < 50 && e.outbox.length; i++) await sleep(20);
  assert.strictEqual(e.outbox.length, 0, 'downloaded files leave the list');
  assert.ok(e.historyStore.data.some((h) => h.name === 'LocalFlow-6-files.zip' && h.status === 'done'), 'one history entry for the ZIP');
  assert.strictEqual((await req(port, 'GET', `/api/outbox/zip?token=${token}`)).status, 404, 'nothing waiting');

  // a download cut off half way leaves everything waiting
  await e.queueFiles('ph1', [put('big.bin', crypto.randomBytes(64 * 1024 * 1024))]);
  await new Promise((resolve) => http.get({ host: '127.0.0.1', port, path: `/api/outbox/zip?token=${token}` }, (res) => res.once('data', () => { res.destroy(); resolve(); })));
  for (let i = 0; i < 100 && !e.historyStore.data.some((h) => h.name === 'LocalFlow-1-files.zip'); i++) await sleep(20);
  assert.ok(e.historyStore.data.some((h) => h.name === 'LocalFlow-1-files.zip' && h.status === 'error'), 'recorded as failed');
  assert.strictEqual(e.outbox.length, 1, 'still waiting after a cut-off download');

  // one file saved straight from its link (what the phone page does above 250 MB): it stays on the list
  // while it downloads; the computer takes it off and records it once when the download has finished
  const one = e.outbox[0];
  const res = await new Promise((resolve) => http.get({ host: '127.0.0.1', port, path: `/api/download/${one.id}?token=${token}` }, resolve)); // nothing read yet
  assert.strictEqual((await req(port, 'GET', '/api/outbox', { token })).body.files.length, 1, 'still listed while it downloads');
  let got = 0;
  await new Promise((resolve) => { res.on('data', (c) => { got += c.length; }); res.on('end', resolve); });
  assert.strictEqual(got, one.size, 'the whole file arrived');
  for (let i = 0; i < 50 && e.outbox.length; i++) await sleep(20);
  assert.strictEqual(e.outbox.length, 0, 'off the list once it has finished');
  assert.strictEqual(e.historyStore.data.filter((h) => h.name === 'big.bin' && h.status === 'done').length, 1, 'recorded once');

  // the phone's Stop button calls the offer off: what has arrived stays, a file half way is deleted and
  // recorded as canceled (not as a lost connection), and nothing more is taken for that offer
  const until = async (ok, what) => { for (let i = 0; i < 150 && !ok(); i++) await sleep(20); assert.ok(ok(), what); };
  const halfUpload = (offerId, name, data, tok = token) => { // sends the first half and keeps the connection open
    const r = http.request({ host: '127.0.0.1', port, path: `/api/upload?offer=${offerId}&name=${name}&offset=0`, method: 'POST', headers: { 'x-lf-token': tok, 'Content-Length': data.length } });
    r.on('error', () => {}); // the computer or the test cuts it
    r.write(data.subarray(0, data.length / 2));
    return r;
  };
  const halfWay = (entry) => !!entry.part && fs.statSync(entry.part).size > 0;
  const noParts = () => !fs.readdirSync(dl).some((f) => f.endsWith('.part'));
  const records = (name) => e.historyStore.data.filter((h) => h.name === name).map((h) => h.status);
  const cancelOffer = (id, tok = token) => req(port, 'POST', '/api/offer/cancel', { token: tok, json: { id } });

  // stopped while a file is on its way
  const [fa, fb, fc] = [crypto.randomBytes(200000), crypto.randomBytes(4000000), crypto.randomBytes(1000)];
  const stopped = (await req(port, 'POST', '/api/offer', { token, json: { files: [{ name: 'a.bin', size: fa.length }, { name: 'b.bin', size: fb.length }, { name: 'c.bin', size: fc.length }] } })).body.offerId;
  assert.strictEqual((await req(port, 'POST', `/api/upload?offer=${stopped}&name=a.bin&offset=0`, { token, body: fa })).status, 200);
  halfUpload(stopped, 'b.bin', fb);
  await until(() => halfWay(e.offers.get(stopped).files[1]), 'b.bin is half way');
  const token2 = crypto.randomBytes(24).toString('hex');
  e.devices.push({ id: 'ph2', name: 'Other phone', kind: 'phone', role: 'client', token: token2, address: '127.0.0.1', createdAt: Date.now(), lastSeen: Date.now() });
  assert.strictEqual((await cancelOffer(stopped, token2)).status, 404, 'a phone cannot call off another phone\'s offer');
  assert.strictEqual((await cancelOffer(stopped)).status, 200);
  await until(noParts, 'the half-sent file is deleted');
  assert.ok(fs.readFileSync(path.join(dl, 'a.bin')).equals(fa), 'the file that had arrived is kept');
  assert.ok(!fs.existsSync(path.join(dl, 'b.bin')), 'no b.bin');
  assert.deepStrictEqual(records('b.bin'), ['canceled'], 'recorded once, as canceled');
  assert.strictEqual((await req(port, 'POST', `/api/upload?offer=${stopped}&name=c.bin&offset=0`, { token, body: fc })).status, 403, 'nothing more is taken');
  assert.strictEqual((await req(port, 'GET', `/api/offer/status?id=${stopped}`, { token })).body.status, 'canceled');

  // stopped after the phone has already cut the upload: the computer was keeping the half for a resume
  const fd = crypto.randomBytes(4000000);
  const cut = (await req(port, 'POST', '/api/offer', { token, json: { files: [{ name: 'd.bin', size: fd.length }] } })).body.offerId;
  const entryD = e.offers.get(cut).files[0];
  const up = halfUpload(cut, 'd.bin', fd);
  await until(() => halfWay(entryD), 'd.bin is half way');
  up.destroy();
  await until(() => entryD.transfer && entryD.transfer.status === 'interrupted', 'kept for a resume');
  assert.strictEqual((await cancelOffer(cut)).status, 200);
  await until(noParts, 'that half is deleted too');
  assert.deepStrictEqual(records('d.bin'), ['canceled'], 'not left to end as a lost connection');

  // stopped while the computer is still asking whether to accept
  e.setSettings({ autoAcceptTrusted: false });
  const asked = (await req(port, 'POST', '/api/offer', { token, json: { files: [{ name: 'e.bin', size: 5 }] } })).body;
  assert.strictEqual(asked.status, 'pending');
  assert.strictEqual(e.snapshot().offers.length, 1, 'the computer is asking');
  assert.strictEqual((await cancelOffer(asked.offerId)).status, 200);
  assert.strictEqual(e.snapshot().offers.length, 0, 'the question goes away');
  e.resolveOffer(asked.offerId, true);
  assert.strictEqual((await req(port, 'GET', `/api/offer/status?id=${asked.offerId}`, { token })).body.status, 'canceled', 'accepting it afterwards changes nothing');
  e.setSettings({ autoAcceptTrusted: true });

  // stopped in the instant a file is being moved to its own name: it counts as arrived. It is recorded as
  // received, and the phone is told which of its rows that was, so that it does not send it a second time
  const realRename = fs.rename;
  let release;
  const landing = (await req(port, 'POST', '/api/offer', { token, json: { files: [{ name: 'same.bin', size: 5000 }, { name: 'same.bin', size: 5000 }, { name: 'big.bin', size: fb.length }] } })).body.offerId;
  const bytes = crypto.randomBytes(5000);
  fs.rename = (a, b, cb) => { release = () => realRename(a, b, cb); };
  const landed = req(port, 'POST', `/api/upload?offer=${landing}&name=same.bin&offset=0&n=1`, { token, body: bytes });
  halfUpload(landing, 'big.bin', fb);
  await until(() => release && halfWay(e.offers.get(landing).files[2]), 'one is being renamed, one is half way');
  fs.rename = realRename;
  const stopNow = cancelOffer(landing);
  await sleep(60);
  release();
  assert.deepStrictEqual((await stopNow).body, { ok: true, saved: ['1'] }, 'the second row arrived, not the first one of that name');
  assert.strictEqual((await landed).status, 200);
  assert.ok(fs.readFileSync(path.join(dl, 'same.bin')).equals(bytes));
  assert.deepStrictEqual(records('same.bin'), ['done'], 'and the computer says so too');
  await until(noParts, 'the half-sent one is deleted');
  assert.deepStrictEqual((await cancelOffer(landing)).body, { ok: true, saved: ['1'] }, 'the same answer when it is asked again');

  // stopped when every byte of a file has come in but not all of it is written: it is dropped, not kept
  // behind the phone's back. With a full write buffer (the second one) the end of the request is still
  // unread too, and the Stop has to end the upload all the same
  const realCreate = fs.createWriteStream;
  for (const [name, highWaterMark] of [['tail.bin', 65536], ['tail2.bin', 1000]]) {
    const held = [];
    const later = (f) => (...args) => held.push(() => f(...args));
    fs.createWriteStream = (p, o) => realCreate(p, { ...o, highWaterMark, fs: { open: fs.open, close: fs.close, write: later(fs.write), writev: later(fs.writev) } });
    const tail = (await req(port, 'POST', '/api/offer', { token, json: { files: [{ name, size: 5000 }] } })).body.offerId;
    const tailUp = req(port, 'POST', `/api/upload?offer=${tail}&name=${name}&offset=0&n=0`, { token, body: bytes }).catch(() => null);
    await until(() => held.length && e.offers.get(tail).files[0].transfer.done === 5000, 'all of it is in: ' + name);
    fs.createWriteStream = realCreate;
    const tailStop = cancelOffer(tail);
    await until(() => e.offers.get(tail).status === 'canceled', 'the computer has heard the Stop');
    held.forEach((write) => write());
    assert.deepStrictEqual((await Promise.race([tailStop, sleep(3000)]) || {}).body, { ok: true, saved: [] }, 'the Stop is answered: ' + name);
    assert.notStrictEqual(((await tailUp) || {}).status, 200, 'the phone is not told that it arrived');
    assert.ok(noParts() && !fs.existsSync(path.join(dl, name)), 'nothing is left of it, and it is not saved');
    assert.deepStrictEqual(records(name), ['canceled']);
  }

  // a phone that is removed while it is sending: that ends like a Stop, and so does the question about files
  // it wanted to send
  const gone = crypto.randomBytes(24).toString('hex');
  e.devices.push({ id: 'ph3', name: 'Removed phone', kind: 'phone', role: 'client', token: gone, address: '127.0.0.1', createdAt: Date.now(), lastSeen: Date.now() });
  const itsOffer = (await req(port, 'POST', '/api/offer', { token: gone, json: { files: [{ name: 'gone.bin', size: fb.length }] } })).body.offerId;
  halfUpload(itsOffer, 'gone.bin', fb, gone);
  await until(() => halfWay(e.offers.get(itsOffer).files[0]), 'gone.bin is half way');
  e.setSettings({ autoAcceptTrusted: false });
  await req(port, 'POST', '/api/offer', { token: gone, json: { files: [{ name: 'asked.bin', size: 5 }] } });
  assert.strictEqual(e.snapshot().offers.length, 1);
  e.removeDevice('ph3');
  assert.strictEqual(e.snapshot().offers.length, 0, 'the question goes away');
  await until(noParts, 'its half-sent file is deleted');
  assert.deepStrictEqual(records('gone.bin'), ['canceled']);
  e.setSettings({ autoAcceptTrusted: true });

  // Cancel pressed on the computer: the sender is told when it asks how much arrived, and the file is
  // not taken again however often the sender tries; the other files of the offer still go through
  const offerOf = async (list, tok = token, chat = false) => (await req(port, 'POST', '/api/offer', { token: tok, json: { chat, files: list.map(([name, d]) => ({ name, size: d.length })) } })).body.offerId;
  const send = (offerId, name, data, offset = 0, tok = token) => req(port, 'POST', `/api/upload?offer=${offerId}&name=${name}&offset=${offset}`, { token: tok, body: data.subarray(offset) });
  const arrived = async (offerId, name) => (await req(port, 'GET', `/api/upload/status?offer=${offerId}&name=${name}`, { token })).body;
  const cutHalfWay = async (offerId, name, data) => { // the connection drops half way: the computer keeps the half
    const entry = e.offers.get(offerId).files.find((f) => f.name === name);
    const r = halfUpload(offerId, name, data);
    await until(() => halfWay(entry), name + ' is half way');
    r.destroy();
    await until(() => entry.transfer && entry.transfer.status === 'interrupted', name + ' is kept for a resume');
    return entry;
  };

  // ...while the file is on its way
  const [fg, fh] = [crypto.randomBytes(4000000), crypto.randomBytes(1000)];
  const refused = await offerOf([['g.bin', fg], ['h.bin', fh]]);
  const entryG = e.offers.get(refused).files[0];
  halfUpload(refused, 'g.bin', fg);
  await until(() => halfWay(entryG), 'g.bin is half way');
  e.cancel(entryG.transfer.id);
  assert.strictEqual(entryG.canceled, true, 'marked at once, before the half is cleaned up');
  const atOnce = await send(refused, 'g.bin', fg); // a browser posts a cut upload again by itself, in the same instant
  assert.deepStrictEqual([atOnce.status, atOnce.body.canceled], [400, true], 'sent again at once: refused, and says why');
  await until(noParts, 'the half is deleted');
  assert.deepStrictEqual(await arrived(refused, 'g.bin'), { received: 0, canceled: true }, 'the sender is told');
  const again = await send(refused, 'g.bin', fg);
  assert.deepStrictEqual([again.status, again.body.canceled], [400, true], 'sending it again is refused, and says why');
  assert.strictEqual((await send(refused, 'other.bin', fh)).body.canceled, false, 'a file that was never offered is refused for another reason');
  assert.ok(!fs.existsSync(path.join(dl, 'g.bin')) && noParts(), 'nothing of it is kept');
  assert.deepStrictEqual(records('g.bin'), ['canceled'], 'recorded once');
  assert.strictEqual((await send(refused, 'h.bin', fh)).status, 200, 'the rest of the offer is still taken');

  // ...while its half is waiting for the sender to come back
  const fi = crypto.randomBytes(4000000);
  const waiting = await offerOf([['i.bin', fi]]);
  const entryI = await cutHalfWay(waiting, 'i.bin', fi);
  e.cancel(entryI.transfer.id);
  await until(noParts, 'that half is deleted');
  assert.deepStrictEqual(await arrived(waiting, 'i.bin'), { received: 0, canceled: true });
  assert.strictEqual((await send(waiting, 'i.bin', fi)).status, 400);
  assert.deepStrictEqual(records('i.bin'), ['canceled']);

  // a lost connection is not a cancel: the sender continues from where it stopped
  const fj = crypto.randomBytes(4000000);
  const resumed = await offerOf([['j.bin', fj]]);
  await cutHalfWay(resumed, 'j.bin', fj);
  const kept = await arrived(resumed, 'j.bin');
  assert.ok(kept.received > 0 && kept.canceled === false, 'a half is kept, nothing canceled');
  assert.strictEqual((await send(resumed, 'j.bin', fj, kept.received)).status, 200);
  assert.ok(fs.readFileSync(path.join(dl, 'j.bin')).equals(fj), 'resumed file intact');
  assert.deepStrictEqual(records('j.bin'), ['done']);

  // The sender gave up on a file half way without the computer hearing of it (Stop while the Wi-Fi was
  // down) and sends it again: the new try takes the place of the waiting half. One file under its own
  // name, not a "k (1).bin" beside a half that lingers. Another phone's file of that name, or one sent
  // in the chat (those are kept in Chat), does not take that place.
  const [fk, fk2] = [crypto.randomBytes(4000000), crypto.randomBytes(4000000)];
  const entryK = await cutHalfWay(await offerOf([['k.bin', fk]]), 'k.bin', fk);
  assert.strictEqual((await send(await offerOf([['k.bin', fk2]], token2), 'k.bin', fk2, 0, token2)).status, 200);
  assert.ok(fs.readFileSync(path.join(dl, 'k (1).bin')).equals(fk2), 'the other phone\'s file gets its own name');
  assert.strictEqual((await send(await offerOf([['k.bin', fk2]], token, true), 'k.bin', fk2)).status, 200);
  assert.ok(fs.readFileSync(path.join(dl, 'Chat', 'k.bin')).equals(fk2), 'a chat file of that name goes to Chat');
  assert.strictEqual(entryK.transfer.status, 'interrupted', 'and the half is still waiting');
  assert.strictEqual((await send(await offerOf([['k.bin', fk]]), 'k.bin', fk)).status, 200);
  assert.ok(fs.readFileSync(path.join(dl, 'k.bin')).equals(fk), 'saved under its own name, intact');
  assert.ok(!fs.existsSync(path.join(dl, 'k (2).bin')) && noParts(), 'no second copy, no half left behind');
  assert.deepStrictEqual(e.historyStore.data.filter((h) => h.savedPath === path.join(dl, 'k.bin')).map((h) => h.status), ['done'], 'recorded once');
  assert.ok(![...e.transfers.values()].some((x) => x.status === 'interrupted'), 'nothing left waiting for a resume');

  // the Stop for the first try arrives late, while the second try is on its way: the second try goes on
  const fl = crypto.randomBytes(4000000);
  const late = await offerOf([['l.bin', fl]]);
  await cutHalfWay(late, 'l.bin', fl);
  const second = await offerOf([['l.bin', fl]]);
  const up2 = halfUpload(second, 'l.bin', fl);
  await until(() => e.offers.get(second).files[0].used, 'the second try has started');
  assert.strictEqual((await cancelOffer(late)).status, 200);
  const done2 = new Promise((resolve) => up2.on('response', (r) => { r.resume(); r.on('end', () => resolve(r.statusCode)); }).on('close', () => resolve(0)));
  up2.end(fl.subarray(fl.length / 2));
  assert.strictEqual(await done2, 200, 'the second try is not cut');
  assert.ok(fs.readFileSync(path.join(dl, 'l.bin')).equals(fl), 'and is saved intact');
  assert.deepStrictEqual(records('l.bin'), ['done']);

  // The phone never heard back about its Stop, so it asks again before it sends the file anew. The answer
  // comes when the old half is off the disk, not before: the file then lands under its own name, not as
  // "m (1).bin". The old upload can still be open here (a lost Wi-Fi goes unnoticed for minutes), or its
  // half is already waiting for a resume
  const realUnlink = fs.unlink;
  fs.unlink = (p, cb) => setTimeout(() => realUnlink(p, cb), 150); // a slow disk
  for (const [name, unnoticed] of [['m.bin', true], ['o.bin', false]]) {
    const before = await offerOf([[name, fb]]);
    if (unnoticed) { halfUpload(before, name, fb); await until(() => halfWay(e.offers.get(before).files[0]), name + ' is half way'); } else await cutHalfWay(before, name, fb);
    assert.deepStrictEqual((await cancelOffer(before)).body, { ok: true, saved: [] });
    assert.ok(noParts(), 'the half is gone when the phone gets its answer: ' + name);
    assert.strictEqual((await send(await offerOf([[name, fb]]), name, fb)).status, 200);
    assert.ok(fs.readFileSync(path.join(dl, name)).equals(fb), 'under its own name, intact');
    assert.deepStrictEqual(records(name).sort(), ['canceled', 'done']);
  }
  fs.unlink = realUnlink;
  assert.ok(noParts() && !fs.readdirSync(dl).some((f) => /^[mo] \(1\)/.test(f)), 'no second copy');

  // the files waiting for a phone are kept when the app closes, and are there when it starts again
  const outboxFile = path.join(tmp, 'd', 'outbox.json');
  const onFile = () => { try { return JSON.parse(fs.readFileSync(outboxFile, 'utf8')); } catch { return null; } };
  const open = () => new Engine({ dataDir: path.join(tmp, 'd'), downloadsDir: dl, deviceName: 'Test PC', discovery: false, localsend: null });
  e.devicesStore.save(); // a real phone is saved when it is paired; this test put its phones in by hand
  const waitingFiles = { 'a.jpg': crypto.randomBytes(40000), 'b.jpg': crypto.randomBytes(30000), 'c.jpg': crypto.randomBytes(20000) };
  await e.queueFiles('ph1', Object.entries(waitingFiles).map(([n, d]) => put('keep/' + n, d)));
  const listed = (await req(port, 'GET', '/api/outbox', { token })).body.files;
  assert.deepStrictEqual(listed.map((f) => f.name), Object.keys(waitingFiles));

  agent.destroy();
  const stopping = e.stop();
  // already written when stop() returns its promise: an app that quits does not wait for the rest of stop()
  assert.strictEqual((onFile() || []).length, 3, 'the waiting list is written out on stop');
  await stopping;
  const onDisk = JSON.parse(fs.readFileSync(path.join(tmp, 'd', 'history.json'), 'utf8'));
  assert.strictEqual(onDisk.length, N + 24, 'history flushed on stop');

  // after a restart: the same files under the same ids, so a phone page that stayed open carries on
  const e2 = open();
  await e2.start(0);
  const afterRestart = await req(e2.port, 'GET', '/api/outbox', { token });
  assert.strictEqual(afterRestart.status, 200, 'the phone is still paired');
  assert.deepStrictEqual(afterRestart.body.files, listed, 'same files and ids after a restart');
  const gotA = await req(e2.port, 'GET', `/api/download/${listed[0].id}?token=${token}`);
  assert.ok(gotA.status === 200 && gotA.buf.equals(waitingFiles['a.jpg']), 'a file is saved by the id it had before the restart');
  // Windows shutting down, or a crash, never runs stop(): a change is on disk about a second later anyway
  await until(() => (onFile() || []).length === 2, 'the list is written without a stop');
  assert.deepStrictEqual(open().outbox.map((o) => o.name), ['b.jpg', 'c.jpg'], 'an app started again after being killed has the rest');

  // a phone taking many files one by one does not rewrite the list once per file
  let writes = 0;
  const write = e2.outboxStore.save.bind(e2.outboxStore);
  e2.outboxStore.save = () => { writes++; write(); };
  await e2.queueFiles('ph1', Array.from({ length: 40 }, (_, i) => put(`keep/many/${i}.txt`, Buffer.from('file ' + i))));
  for (const o of e2.outbox.filter((x) => x.name.endsWith('.txt'))) assert.strictEqual((await req(e2.port, 'GET', `/api/download/${o.id}?token=${token}`)).status, 200);
  await until(() => writes > 0 && (onFile() || []).length === 2, 'the 40 files are off the list on disk');
  assert.ok(writes <= 3, `list written ${writes} times for 40 files`);

  // "Save all" takes the rest, and an emptied list is written too
  const z2 = await req(e2.port, 'GET', `/api/outbox/zip?token=${token}`);
  assert.deepStrictEqual(Object.keys(readZip(z2.buf)).sort(), ['b.jpg', 'c.jpg']);
  await until(() => (onFile() || [0]).length === 0, 'an emptied list is written');

  // "Clear all" on the computer empties the list of every phone, in the file as well
  await e2.queueFiles('ph1', [put('keep/e.jpg', Buffer.from('e')), put('keep/f.jpg', Buffer.from('f'))]);
  await e2.queueFiles('ph2', [put('keep/g.jpg', Buffer.from('g'))]);
  await until(() => (onFile() || []).length === 3, 'both phones\' files are written'); // so the clear has to save by itself
  e2.clearOutbox();
  for (const tok of [token, token2]) assert.deepStrictEqual((await req(e2.port, 'GET', '/api/outbox', { token: tok })).body.files, [], 'nothing waits for either phone');
  await until(() => (onFile() || [0]).length === 0, 'the cleared list is written');
  assert.deepStrictEqual(open().outbox, [], 'and it is still empty after a restart');

  // a phone that is removed takes its waiting files with it, in the file as well
  await e2.queueFiles('ph1', [put('keep/d.jpg', Buffer.from('d'))]);
  await until(() => (onFile() || []).length === 1, 'queued and written');
  e2.removeDevice('ph1');
  agent.destroy();
  await e2.stop();
  assert.deepStrictEqual(onFile(), [], 'nothing of a removed phone stays in the file');

  // a damaged file, or one that lists a phone that is not paired any more, does not stop the app
  const entry = (deviceId, p) => ({ id: 'x1', deviceId, name: 'x.jpg', size: 1, path: p, addedAt: 1 });
  for (const bad of ['{"not":"a list"}', 'garbage', JSON.stringify([null, 7, entry('gone', src)])]) {
    fs.writeFileSync(outboxFile, bad);
    assert.deepStrictEqual(open().outbox, [], 'starts with an empty list: ' + bad.slice(0, 16));
  }
  // a file that is not there right now stays listed: its drive may not be connected yet when the app starts
  fs.writeFileSync(outboxFile, JSON.stringify([entry('ph2', path.join(tmp, 'not-here.jpg'))]));
  assert.strictEqual(open().outbox.length, 1, 'a missing file stays on the list');
  console.log('ALL OK');
  process.exit(0);
})().catch((err) => { console.error('FAIL', err); process.exit(1); });
