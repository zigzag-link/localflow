'use strict';
// Run: node test/peer.test.js
// Two LocalFlow computers: pairing with a code, sending, and Cancel on either side.
const path = require('path');
const fs = require('fs');
const os = require('os');
const crypto = require('crypto');
const { Transform, pipeline } = require('stream');
const { execFileSync } = require('child_process');
const assert = require('assert');
const { Engine, expandPaths } = require('../src/engine');

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-peer-'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(fn, what, ms = 6000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) { const v = await fn(); if (v) return v; }
  throw new Error('waited too long for ' + what);
}
async function computer(name) {
  const e = new Engine({ dataDir: path.join(tmp, name, 'data'), downloadsDir: path.join(tmp, name, 'dl'), deviceName: name, discovery: false, localsend: null });
  await e.start(0);
  return e;
}
const rows = (e, name) => [...e.transfers.values()].filter((t) => t.name === name);
const sum = (f) => crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
const asked = (e) => e.snapshot().offers;
const got = (e) => { const out = []; (function walk(d) { for (const x of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, x.name); if (x.isDirectory()) walk(p); else out.push(path.relative(e.settings.downloadDir, p).replace(/\\/g, '/')); } })(e.settings.downloadDir); return out.sort(); };

(async () => {
  const A = await computer('A');
  const B = await computer('B');
  const src = path.join(tmp, 'src');
  fs.mkdirSync(path.join(src, 'مجلد', 'sub'), { recursive: true });
  fs.writeFileSync(path.join(src, 'photo.jpg'), crypto.randomBytes(300000));
  fs.writeFileSync(path.join(src, 'مجلد', 'رسالة.txt'), 'مرحبا');
  fs.writeFileSync(path.join(src, 'مجلد', 'sub', 'empty.txt'), '');
  const big = path.join(src, 'big.bin');
  fs.writeFileSync(big, Buffer.alloc(8e6));
  const { createReadStream } = fs; // big.bin is read slowly, over some seconds: time to cancel it half way
  fs.createReadStream = (file, o) => (file === big ? pipeline(createReadStream(file, o), new Transform({ transform(c, _e, cb) { setTimeout(cb, 30, null, c); } }), () => {}) : createReadStream(file, o));
  const failed = [];
  const test = async (name, fn) => { try { await fn(); console.log('ok   ' + name); } catch (e) { failed.push(name); console.error(`FAIL ${name}\n     ${e.stack.split('\n').slice(0, 3).join('\n     ')}`); } };

  await test('pairing: a wrong code is refused, the right one waits for the other computer to approve', async () => {
    await assert.rejects(A.pairWithPeer('127.0.0.1', B.port, '000000' === B.code ? '111111' : '000000'), /Wrong or expired code/);
    const paired = A.pairWithPeer('127.0.0.1', B.port, B.code);
    const ask = await until(() => B.snapshot().pairRequests[0], 'the request');
    assert.strictEqual(ask.name, 'A');
    assert.strictEqual(A.devices.length, 0);
    B.resolvePair(ask.id, true);
    await paired;
    assert.deepStrictEqual(A.devices.map((d) => [d.name, d.role]), [['B', 'peer']]);
    assert.deepStrictEqual(B.devices.map((d) => [d.name, d.role]), [['A', 'client']]);
  });
  const to = A.devices[0].id;

  await test('files and folders arrive whole, after the other computer accepts', async () => {
    await A.sendToPeer(to, [path.join(src, 'photo.jpg'), path.join(src, 'مجلد')]);
    const offer = await until(() => asked(B)[0], 'the question');
    assert.deepStrictEqual(got(B), []);
    B.resolveOffer(offer.id, true);
    await until(() => [...A.transfers.values()].every((t) => t.status === 'done'), 'the end');
    assert.deepStrictEqual(got(B), ['photo.jpg', 'مجلد/sub/empty.txt', 'مجلد/رسالة.txt'].sort());
    assert.strictEqual(sum(path.join(B.settings.downloadDir, 'photo.jpg')), sum(path.join(src, 'photo.jpg')));
  });

  await test('Cancel before the answer takes the question away from the other computer', async () => {
    await A.sendToPeer(to, [path.join(src, 'photo.jpg')]);
    await until(() => asked(B).length, 'the question');
    A.cancel(rows(A, 'photo.jpg').at(-1).id);
    await until(() => !asked(B).length, 'the question to go', 3000);
  });

  await test('Cancel half way: the other computer drops its half at once', async () => {
    B.settings.autoAcceptTrusted = true;
    await A.sendToPeer(to, [big]);
    await until(() => rows(B, 'big.bin')[0]?.done > 0, 'some of the file');
    A.cancel(rows(A, 'big.bin')[0].id);
    await until(() => rows(B, 'big.bin')[0].status === 'canceled', 'the other side to hear of it', 3000).catch((e) => { throw new Error(`${e.message}: it says ${rows(B, 'big.bin')[0].status}`); });
    await until(() => !got(B).some((f) => f.startsWith('big.bin')), 'the half to go', 2000);
  });

  await test('Cancel one of two files: the other one still arrives', async () => {
    const second = path.join(src, 'second.txt'); fs.writeFileSync(second, 'two');
    await A.sendToPeer(to, [big, second]);
    const row = await until(() => rows(B, 'big.bin').find((t) => t.status === 'active' && t.done > 0), 'some of the file');
    A.cancel(rows(A, 'big.bin').at(-1).id);
    await until(() => rows(A, 'second.txt')[0].status === 'done', 'the second file');
    assert.strictEqual(fs.readFileSync(path.join(B.settings.downloadDir, 'second.txt'), 'utf8'), 'two');
    await until(() => row.status === 'canceled', 'the first one to end', 3000);
  });

  await test('Cancel on the receiving computer: the sender says so and does not send it again', async () => {
    const before = rows(B, 'big.bin').length;
    await A.sendToPeer(to, [big]);
    const row = await until(() => rows(B, 'big.bin').slice(before).find((t) => t.done > 0), 'some of the file');
    B.cancel(row.id);
    const mine = rows(A, 'big.bin').at(-1);
    await until(() => mine.status !== 'active', 'the sender to stop');
    assert.deepStrictEqual([mine.status, mine.error], ['error', 'Canceled on the other device']);
    assert.strictEqual(rows(B, 'big.bin').length, before + 1);
  });

  await test('a folder with something Windows does not let us read is sent without it', async () => {
    // Documents has these: hidden links to Music, Pictures and Videos that nobody may open
    const docs = path.join(src, 'docs'); const closed = path.join(docs, 'My Music');
    fs.mkdirSync(closed, { recursive: true });
    fs.writeFileSync(path.join(docs, 'a.txt'), 'a');
    fs.writeFileSync(path.join(docs, 'z.txt'), 'z');
    execFileSync('icacls', [closed, '/deny', '*S-1-1-0:(RD)']);
    try {
      assert.deepStrictEqual((await expandPaths([docs])).map((f) => f.name), ['docs/a.txt', 'docs/z.txt']);
    } finally { execFileSync('icacls', [closed, '/remove:d', '*S-1-1-0']); }
    await assert.rejects(expandPaths([path.join(src, 'gone.txt')]), /ENOENT/, 'a file that is gone is still an error');
  });

  await A.stop(); await B.stop();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(failed.length ? `${failed.length} FAILED` : 'ALL OK');
  process.exit(failed.length ? 1 : 0);
})().catch((e) => { console.error('FAIL', e); process.exit(1); });
