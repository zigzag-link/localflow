'use strict';
// Run: node test/protection.test.js
// What someone on the same network, or a device that is no longer trusted, must not be able to do.
// Everything here stays on 127.0.0.1, on free ports.
const path = require('path');
const fs = require('fs');
const os = require('os');
const http = require('http');
const https = require('https');
const net = require('net');
const crypto = require('crypto');
const { EventEmitter } = require('events');
const assert = require('assert');
const { Engine, safeSegment } = require('../src/engine');
const { Updater } = require('../src/updater');

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-protection-'));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(fn, what, ms = 6000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) { const v = await fn(); if (v) return v; }
  throw new Error('waited too long for ' + what);
}
async function computer(name, localsend = null) {
  const e = new Engine({ dataDir: path.join(tmp, name, 'data'), downloadsDir: path.join(tmp, name, 'dl'), deviceName: name, discovery: false, localsend });
  await e.start(0);
  return e;
}
function req(port, method, p, { token, json, body, headers } = {}) {
  return new Promise((resolve, reject) => {
    const data = json ? Buffer.from(JSON.stringify(json)) : body;
    const r = http.request({ host: '127.0.0.1', port, path: p, method, agent: false, headers: { ...(token ? { 'x-lf-token': token } : {}), ...(data ? { 'Content-Length': data.length } : {}), ...headers } }, (res) => {
      const c = []; res.on('data', (x) => c.push(x));
      res.on('end', () => { const buf = Buffer.concat(c); let b = null; try { b = JSON.parse(buf); } catch { /* not json */ } resolve({ status: res.statusCode, buf, body: b }); });
      res.on('error', reject);
    });
    r.on('error', reject); r.end(data);
  });
}
async function pair(e, name) {
  const { body } = await req(e.port, 'POST', '/api/pair/request', { json: { code: e.code, name } });
  e.resolvePair(body.requestId, true);
  return (await req(e.port, 'GET', `/api/pair/status?id=${body.requestId}`)).body;
}
const listen = (server, host = '127.0.0.1') => new Promise((r) => server.listen(0, host, () => r(server.address().port)));
const src = (name, data) => { const f = path.join(tmp, name); fs.writeFileSync(f, data); return f; };

// An error nobody catches ends the real app: here it fails the test that caused it.
const uncaught = [];
process.on('uncaughtException', (e) => uncaught.push(e));
const failed = [];
const test = async (name, fn) => {
  uncaught.length = 0;
  try {
    await Promise.race([fn(), sleep(15000).then(() => { throw new Error('took too long'); })]);
    await sleep(20);
    if (uncaught.length) throw uncaught[0];
    console.log('ok   ' + name);
  } catch (e) { failed.push(name); console.error(`FAIL ${name}\n     ${String(e.stack).split('\n').slice(0, 3).join('\n     ')}`); }
};

(async () => {
  const A = await computer('A');

  await test('two phones: neither reads, takes or confirms what belongs to the other', async () => {
    const one = await pair(A, 'one'), two = await pair(A, 'two');
    await A.queueFiles(one.deviceId, [src('private.txt', 'only for one')]);
    const [file] = (await req(A.port, 'GET', '/api/outbox', { token: one.token })).body.files;
    assert.deepStrictEqual((await req(A.port, 'GET', '/api/outbox', { token: two.token })).body.files, []);
    assert.strictEqual((await req(A.port, 'GET', `/api/download/${file.id}`, { token: two.token })).status, 404);
    assert.strictEqual((await req(A.port, 'GET', '/api/outbox/zip', { token: two.token })).status, 404);
    assert.strictEqual((await req(A.port, 'POST', '/api/outbox/ack', { token: two.token, json: { id: file.id } })).status, 404);
    const offer = (await req(A.port, 'POST', '/api/offer', { token: one.token, json: { files: [{ name: 'a', size: 1 }] } })).body;
    for (const [method, p, extra] of [['GET', `/api/offer/status?id=${offer.offerId}`], ['POST', '/api/offer/cancel', { json: { id: offer.offerId } }], ['GET', `/api/upload/status?offer=${offer.offerId}&name=a`]]) {
      assert.strictEqual((await req(A.port, method, p, { token: two.token, ...extra })).status, 404, p);
    }
    for (const [method, p] of [['GET', '/api/me'], ['GET', '/api/outbox'], ['GET', '/api/outbox/zip'], ['GET', `/api/download/${file.id}`], ['GET', '/api/chat/messages'], ['POST', '/api/offer'], ['POST', '/api/upload'], ['POST', '/api/chat/send']]) {
      assert.strictEqual((await req(A.port, method, p)).status, 401, `${p} without a key`);
      assert.strictEqual((await req(A.port, method, p, { token: 'x'.repeat(48) })).status, 401, `${p} with a wrong key`);
    }
  });

  await test('a wrong code is counted also when many are sent at the same moment', async () => {
    const wrong = A.code === '000000' ? '111111' : '000000';
    // the headers of all of them are in before the first code is: each is past the first check
    const all = Array.from({ length: 20 }, () => {
      const r = http.request({ host: '127.0.0.1', port: A.port, path: '/api/pair/request', method: 'POST', agent: false, headers: { 'Content-Length': 17 } });
      const status = new Promise((resolve, reject) => { r.on('response', (x) => { x.resume(); resolve(x.statusCode); }); r.on('error', reject); });
      r.flushHeaders();
      return { r, status };
    });
    await sleep(300);
    for (const { r } of all) r.end(JSON.stringify({ code: wrong }));
    const statuses = await Promise.all(all.map((x) => x.status));
    assert.strictEqual(statuses.filter((s) => s === 403).length, 5, statuses.join());
    assert.strictEqual((await req(A.port, 'POST', '/api/pair/request', { json: { code: A.code } })).status, 429, 'locked');
    A.attempts.clear();
  });

  await test('a code works once and for a short time, and the key of a removed device no longer does', async () => {
    const ask = async (code) => (await req(A.port, 'POST', '/api/pair/request', { json: { code, name: 'late' } })).status;
    const used = A.code, dev = await pair(A, 'first');
    assert.strictEqual(await ask(used), A.code === used ? 200 : 403, 'used');
    const until = A.codeExpires;
    A.codeExpires = Date.now() - 1;
    assert.strictEqual(await ask(A.code), 403, 'expired');
    A.codeExpires = until;
    assert.strictEqual(await ask(A.code), 200, 'the same code in time');
    assert.strictEqual((await req(A.port, 'GET', '/api/me', { token: dev.token })).status, 200);
    A.removeDevice(dev.deviceId);
    assert.strictEqual((await req(A.port, 'GET', '/api/me', { token: dev.token })).status, 401);
    A.attempts.clear();
  });

  await test('approving one device turns away the others that came with the same code', async () => {
    const ask = async (name) => (await req(A.port, 'POST', '/api/pair/request', { json: { code: A.code, name } })).body.requestId;
    const mine = await ask('iPhone'), other = await ask('iPhone');
    assert.ok(A.snapshot().pairRequests.every((r) => r.address === '127.0.0.1' && !('code' in r) && !('token' in r)));
    A.resolvePair(mine, true);
    assert.strictEqual((await req(A.port, 'GET', `/api/pair/status?id=${other}`)).body.status, 'denied');
    A.resolvePair(other, true);
    assert.strictEqual((await req(A.port, 'GET', `/api/pair/status?id=${other}`)).body.token, undefined);
  });

  await test('a removed device loses the file that is on its way, and its chat connection', async () => {
    const dev = await pair(A, 'gone');
    await A.queueFiles(dev.deviceId, [src('large.bin', Buffer.alloc(60e6))]);
    const [file] = (await req(A.port, 'GET', '/api/outbox', { token: dev.token })).body.files;
    const open = (p) => new Promise((resolve, reject) => { http.get({ host: '127.0.0.1', port: A.port, path: p, agent: false, headers: { 'x-lf-token': dev.token } }, resolve).on('error', reject); });
    const [download, chat] = await Promise.all([open(`/api/download/${file.id}`), open('/api/chat/events')]);
    const ended = (res) => new Promise((resolve) => { let n = 0; res.on('data', (c) => { n += c.length; }); res.on('error', () => {}); res.on('close', () => resolve({ n, complete: res.complete })); });
    await sleep(100); // nothing is read yet: most of it is still on the computer
    A.removeDevice(dev.deviceId);
    const [d, c] = await Promise.all([ended(download), ended(chat)]);
    assert.ok(!d.complete && d.n < 60e6, `received ${d.n}`);
    assert.ok(!c.complete);
    assert.strictEqual((await req(A.port, 'GET', `/api/download/${file.id}`, { token: dev.token })).status, 401);
  });

  await test('an empty file, and a chat file with half an emoji in its name, are sent', async () => {
    const dev = await pair(A, 'reader');
    await A.queueFiles(dev.deviceId, [src('empty.txt', '')]);
    const [file] = (await req(A.port, 'GET', '/api/outbox', { token: dev.token })).body.files;
    for (const q of ['?inline=1', '']) {
      const r = await req(A.port, 'GET', `/api/download/${file.id}${q}`, { token: dev.token });
      assert.deepStrictEqual([r.status, r.buf.length], [200, 0]);
    }
    const m = A.addChat({ deviceId: dev.deviceId, from: 'pc', kind: 'file', file: { name: 'a\ud83d', size: 2, path: src('emoji.txt', 'hi') } });
    assert.strictEqual((await req(A.port, 'GET', `/api/chat/file/${m.id}`, { token: dev.token })).buf.toString(), 'hi');
  });

  await test('a name cannot hide what kind of file it is', async () => {
    assert.strictEqual(safeSegment('photo_\u202egpj.exe'), 'photo_gpj.exe');
    assert.strictEqual(safeSegment('a\u2066b\u2069.txt'), 'ab.txt');
    assert.strictEqual(safeSegment('تقرير\u200f 1.pdf'), 'تقرير\u200f 1.pdf', 'marks that Arabic names use stay');
    const dev = await pair(A, 'sender');
    await req(A.port, 'POST', '/api/offer', { token: dev.token, json: { files: [{ name: 'photo_\u202egpj.exe', size: 1 }] } });
    assert.deepStrictEqual(A.snapshot().offers.at(-1).names, ['photo_gpj.exe'], 'the question shows the real name');
  });

  if (process.platform === 'win32') {
    await test('Windows is told that a received program came from another device', async () => {
      const dev = await pair(A, 'sender2');
      const zone = (name) => { try { return fs.readFileSync(path.join(A.settings.downloadDir, name) + ':Zone.Identifier', 'utf8'); } catch { return null; } };
      A.settings.autoAcceptTrusted = true;
      for (const name of ['tool.exe', 'script.PS1', 'console.msc', 'sheet.xll', 'patch.msp', 'macros.xlsb', 'old.doc', 'list.xlsx', 'photo.jpg']) {
        const { offerId } = (await req(A.port, 'POST', '/api/offer', { token: dev.token, json: { files: [{ name, size: 3 }] } })).body;
        assert.strictEqual((await req(A.port, 'POST', `/api/upload?offer=${offerId}&name=${name}`, { token: dev.token, body: Buffer.from('abc') })).status, 200);
      }
      A.settings.autoAcceptTrusted = false;
      assert.match(String(zone('tool.exe')), /ZoneId=3/);
      for (const name of ['script.PS1', 'console.msc', 'sheet.xll', 'patch.msp', 'macros.xlsb', 'old.doc']) assert.match(String(zone(name)), /ZoneId=3/, name);
      for (const name of ['list.xlsx', 'photo.jpg']) assert.strictEqual(zone(name), null, name);
      assert.strictEqual(fs.readFileSync(path.join(A.settings.downloadDir, 'tool.exe'), 'utf8'), 'abc');
    });
  }

  await test('a folder link inside the receive folder does not lead files out of it', async () => {
    const dev = await pair(A, 'linked'), dl = A.settings.downloadDir, out = path.join(tmp, 'outside');
    fs.mkdirSync(out); fs.mkdirSync(dl, { recursive: true });
    fs.symlinkSync(out, path.join(dl, 'Trip'), 'junction');
    A.settings.autoAcceptTrusted = true;
    for (const name of ['Trip/a.txt', 'Trip/new/b.txt', 'Other/c.txt']) {
      const { offerId } = (await req(A.port, 'POST', '/api/offer', { token: dev.token, json: { files: [{ name, size: 3 }] } })).body;
      assert.strictEqual((await req(A.port, 'POST', `/api/upload?offer=${offerId}&name=${encodeURIComponent(name)}`, { token: dev.token, body: Buffer.from('abc') })).status, 200, name);
    }
    A.settings.autoAcceptTrusted = false;
    assert.deepStrictEqual(fs.readdirSync(out), []);
    for (const f of ['a.txt', 'b.txt', 'Other/c.txt']) assert.strictEqual(fs.readFileSync(path.join(dl, f), 'utf8'), 'abc', f);
    fs.unlinkSync(path.join(dl, 'Trip'));
  });

  await test('files larger than the free space are refused before they are sent', async () => {
    const dev = await pair(A, 'large'), { statfs } = fs.promises;
    const offer = async (size) => (await req(A.port, 'POST', '/api/offer', { token: dev.token, json: { files: [{ name: 'big.bin', size }] } })).status;
    fs.promises.statfs = async () => ({ bavail: 1000, bsize: 1024 * 1024 });
    try { assert.deepStrictEqual([await offer(2000 * 1024 * 1024), await offer(10)], [507, 200]); } finally { fs.promises.statfs = statfs; }
  });

  await test('a nearby computer with an id that is not one is not listed', async () => {
    const svc = (id) => ({ txt: { id, name: 'x' }, addresses: ['192.0.2.7'], port: 53318 });
    for (const id of ['"><img src=file://192.0.2.7/a/b.png>', '0123456789AB', '0123456789abc', '', undefined, { a: 1 }]) A.foundNearby(svc(id));
    assert.deepStrictEqual(A.snapshot().peers, []);
    A.foundNearby(svc('0123456789ab'));
    assert.deepStrictEqual(A.snapshot().peers.map((p) => p.id), ['0123456789ab']);
    A.peers.clear();
    const fake = http.createServer((q, r) => { r.end(JSON.stringify({ app: 'localflow', id: '<b>', name: 'x' })); });
    await assert.rejects(A.addManualPeer('127.0.0.1', await listen(fake)), /Not a LocalFlow device/);
    fake.close();
  });

  await test('an endless answer from another device is cut off', async () => {
    let sent = 0;
    const fake = http.createServer((q, r) => { const more = () => { while (!r.destroyed && sent < 50e6) { sent += 65536; if (!r.write(Buffer.alloc(65536, 32))) return r.once('drain', more); } r.end(); }; more(); });
    const port = await listen(fake);
    await assert.rejects(A.peerRequest('127.0.0.1', port, 'GET', '/'));
    assert.ok(sent < 20e6, `read ${sent}`);
    fake.closeAllConnections(); fake.close();
  });

  await test('files for a paired computer do not follow an announcement to another address', async () => {
    const B = await computer('B');
    const paired = A.pairWithPeer('127.0.0.1', B.port, B.code);
    B.resolvePair((await until(() => B.snapshot().pairRequests[0], 'the request')).id, true);
    await paired;
    B.settings.autoAcceptTrusted = true;
    const id = B.settings.deviceId, photo = src('photo.bin', 'photo');
    const keys = [];
    // gives B's public id, like the real one
    const fake = http.createServer((q, r) => { if (q.headers['x-lf-token']) keys.push(q.url); q.resume(); r.end(JSON.stringify({ app: 'localflow', id, name: 'B', offerId: 'o', status: 'accepted' })); });
    const port = await listen(fake, '127.0.0.2');
    const near = () => A.foundNearby({ txt: { id, name: 'B' }, addresses: ['127.0.0.2'], port });
    const last = () => [...A.transfers.values()].at(-1);
    const end = () => until(() => ['done', 'error', 'canceled'].includes(last().status) && last(), 'the end');

    near();
    await A.sendToPeer(id, [photo]);
    assert.strictEqual((await end()).status, 'done');
    assert.strictEqual(fs.readFileSync(path.join(B.settings.downloadDir, 'photo.bin'), 'utf8'), 'photo', 'the known address is tried first');
    assert.deepStrictEqual(keys, []);

    await B.stop();
    const asked = [];
    A.confirmMove = async (dev, address) => { asked.push([dev.name, address]); return false; };
    await A.sendToPeer(id, [photo]);
    assert.strictEqual((await end()).status, 'error');
    assert.deepStrictEqual([asked, keys], [[['B', '127.0.0.2']], []], 'asked, and nothing sent after No');
    A.confirmMove = null;
    await A.sendToPeer(id, [photo]);
    assert.strictEqual((await end()).status, 'error');
    assert.deepStrictEqual(keys, [], 'nobody to ask: not sent');
    A.confirmMove = async () => true;
    await A.sendToPeer(id, [photo]);
    await end();
    assert.ok(keys.length > 0, 'sent after Yes');
    const dev = A.devices.find((d) => d.id === id);
    assert.deepStrictEqual([dev.address, dev.port], ['127.0.0.2', port], 'and remembered');

    // one question for everything that waits for the same computer, and no key for one that was removed meanwhile
    Object.assign(dev, { address: '127.0.0.1', port: 9 });
    let answer, questions = 0;
    const ask = () => { A.confirmMove = () => { questions++; return new Promise((yes) => { answer = yes; }); }; };
    ask();
    for (let i = 0; i < 3; i++) await A.sendToPeer(id, [photo]);
    await until(() => answer, 'the question');
    await sleep(200);
    assert.strictEqual(questions, 1);
    answer(true);
    const three = [...A.transfers.values()].slice(-3);
    await until(() => three.every((t) => ['done', 'error'].includes(t.status)), 'all three');
    assert.ok(three.every((t) => t.error !== 'Cannot reach the other device'), three.map((t) => t.error).join());
    Object.assign(dev, { address: '127.0.0.1', port: 9 }); answer = null; keys.length = 0;
    await A.sendToPeer(id, [photo]);
    await until(() => answer, 'the question');
    A.removeDevice(id);
    answer(true);
    assert.strictEqual((await end()).status, 'error');
    assert.deepStrictEqual(keys, [], 'removed during the question');
    fake.closeAllConnections(); fake.close();
  });

  // A computer that A is paired with: it answers hello after a while, and keeps what else it is asked.
  async function paired(name, { id = crypto.randomBytes(6).toString('hex'), says = id, wait = 0, answer = null } = {}) {
    const asked = [];
    const server = http.createServer((q, r) => {
      q.resume();
      if (q.headers['x-lf-token']) { asked.push(q.url); if (answer?.(q, r)) return; }
      setTimeout(() => r.end(JSON.stringify({ app: 'localflow', id: P.says, name, offerId: 'o', status: 'denied' })), q.headers['x-lf-token'] ? 0 : wait);
    });
    const port = await listen(server);
    const dev = { id, name, kind: 'desktop', role: 'peer', token: 'key', address: '127.0.0.1', port };
    A.devices.push(dev);
    const P = { dev, asked, says, close: () => { A.devices.splice(A.devices.indexOf(dev), 1); server.closeAllConnections(); server.close(); } };
    return P;
  }
  const ended = (t) => until(() => ['done', 'error', 'canceled'].includes(t.status) && t, 'the end');

  await test('another LocalFlow at the address of a paired computer: pair again, and no key for it', async () => {
    const P = await paired('P', { says: 'aaaaaaaaaaaa' });
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]);
    assert.strictEqual((await ended([...A.transfers.values()].at(-1))).error, 'This device no longer trusts you. Pair again.');
    assert.deepStrictEqual(P.asked, []);
    P.close();
  });

  await test('a paired computer whose port changed is used without a question', async () => {
    const P = await paired('P');
    A.foundNearby({ txt: { id: P.dev.id, name: 'P' }, addresses: ['127.0.0.1'], port: P.dev.port });
    const now = P.dev.port;
    P.dev.port = 9;
    let questions = 0;
    A.confirmMove = async () => { questions++; return false; };
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]);
    assert.strictEqual((await ended([...A.transfers.values()].at(-1))).error, 'The other device declined the files');
    assert.deepStrictEqual([questions, P.dev.port], [0, now]);
    P.close();
  });

  await test('cancel and then retry ask the other computer once', async () => {
    const P = await paired('P', { wait: 500 });
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]);
    const t = [...A.transfers.values()].at(-1);
    await sleep(100);
    A.cancel(t.id);
    await sleep(100);
    A.retry(t.id); // the search of the first try is still going on
    await ended(t);
    await sleep(200);
    assert.deepStrictEqual(P.asked, ['/api/offer']);
    P.close();

    const Q = await computer('Q');
    const pairing = A.pairWithPeer('127.0.0.1', Q.port, Q.code);
    Q.resolvePair((await until(() => Q.snapshot().pairRequests[0], 'the request')).id, true);
    await pairing;
    await A.sendToPeer(Q.settings.deviceId, [src('q.bin', 'q')]);
    const q = [...A.transfers.values()].at(-1);
    const first = (await until(() => Q.snapshot().offers[0], 'the question')).id;
    A.cancel(q.id);
    A.retry(q.id);
    await until(() => { const o = Q.snapshot().offers; return o.length === 1 && o[0].id !== first; }, 'only the new question');
    await Q.stop();
  });

  await test('retry uses the key of the new pairing, and none for a removed computer', async () => {
    const keys = [];
    const P = await paired('P', { answer: (q) => { keys.push(q.headers['x-lf-token']); } });
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]);
    const t = await ended([...A.transfers.values()].at(-1));
    A.devices.splice(A.devices.indexOf(P.dev), 1, { ...P.dev, token: 'new key' });
    A.retry(t.id);
    await ended(t);
    assert.deepStrictEqual(keys, ['key', 'new key']);
    A.devices.splice(A.devices.findIndex((d) => d.id === P.dev.id), 1);
    A.retry(t.id);
    assert.strictEqual((await ended(t)).error, 'Device is not paired');
    assert.strictEqual(keys.length, 2);
    A.devices.push(P.dev); P.close();
  });

  await test('cancel and retry after a lost connection do not send the file twice', async () => {
    let offers = 0;
    const json = (r, o) => r.end(JSON.stringify(o));
    const P = await paired('P', { answer: (q, r) => {
      if (q.url === '/api/offer') json(r, { offerId: 'o' + ++offers, status: 'accepted' });
      else if (q.url.startsWith('/api/upload?offer=o1')) q.socket.destroy();
      else if (q.url.startsWith('/api/upload?offer=o2')) setTimeout(() => json(r, {}), 2500);
      else json(r, { received: 0 });
      return true;
    } });
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]);
    const t = [...A.transfers.values()].at(-1);
    await until(() => P.asked.some((u) => u.startsWith('/api/upload?')), 'the upload');
    await sleep(100);
    A.cancel(t.id);
    A.retry(t.id);
    assert.strictEqual((await ended(t)).status, 'done');
    assert.strictEqual(P.asked.filter((u) => u.startsWith('/api/upload?offer=o1')).length, 1);
    P.close();
  });

  await test('one lost answer does not end the question, and a question nobody waits for is withdrawn', async () => {
    let polls = 0;
    const P = await paired('P', { answer: (q, r) => {
      if (q.url.startsWith('/api/offer/status') && ++polls === 1) { q.socket.destroy(); return true; }
      r.end(JSON.stringify({ offerId: 'o', status: q.url === '/api/offer' ? 'pending' : polls === 2 ? 'accepted' : undefined }));
      return true;
    } });
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]);
    assert.strictEqual((await ended([...A.transfers.values()].at(-1))).status, 'done');
    assert.ok(!P.asked.includes('/api/offer/cancel'));
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]); // from now on no answer that means anything
    assert.strictEqual((await ended([...A.transfers.values()].at(-1))).error, 'No response from the other device');
    await until(() => P.asked.includes('/api/offer/cancel'), 'the withdrawal');
    P.close();
  });

  await test('after a lost connection another machine at the address gets no key and no file', async () => {
    for (const lostAt of ['/api/offer/status', '/api/upload?']) {
      const P = await paired('P', { answer: (q, r) => {
        if (!q.url.startsWith(lostAt)) { r.end(JSON.stringify({ offerId: 'o', status: q.url === '/api/offer' && lostAt !== '/api/upload?' ? 'pending' : 'accepted' })); return true; }
        q.socket.destroy();
        P.says = 'aaaaaaaaaaaa';
        return true;
      } });
      await A.sendToPeer(P.dev.id, [src('p.bin', 'p'), src('p2.bin', 'p')]);
      await until(() => P.says !== P.dev.id, 'the loss');
      const before = P.asked.length;
      for (const t of [...A.transfers.values()].slice(-2)) assert.strictEqual((await ended(t)).error, 'Cannot reach the other device', lostAt);
      await sleep(300);
      assert.deepStrictEqual(P.asked.slice(before), [], lostAt);
      P.close();
    }
  });

  await test('a file canceled while the address is checked after a failed one is not sent', async () => {
    const P = await paired('P', { wait: 400, answer: (q, r) => { r.statusCode = q.url.startsWith('/api/upload?') ? 400 : 200; r.end(JSON.stringify({ offerId: 'o', status: 'accepted' })); return true; } });
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p'), src('p2.bin', 'p')]);
    const [first, second] = [...A.transfers.values()].slice(-2);
    await until(() => first.status === 'error', 'the first to fail');
    await sleep(100);
    A.cancel(second.id);
    await sleep(700);
    assert.strictEqual(second.status, 'canceled');
    assert.strictEqual(P.asked.filter((u) => u.startsWith('/api/upload?')).length, 1);
    P.close();
  });

  await test('a computer that is paired again is not held up by the search for its old place', async () => {
    const P = await paired('P');
    const now = { ...P.dev };
    P.dev.port = 9;
    A.bonjour = { find: () => Object.assign(new EventEmitter(), { update() {}, stop() {} }) }; // nobody answers
    await A.sendToPeer(P.dev.id, [src('p.bin', 'p')]);
    await sleep(200);
    A.devices.splice(A.devices.indexOf(P.dev), 1, now);
    await A.sendToPeer(now.id, [src('p2.bin', 'p')]);
    const [old, fresh] = [...A.transfers.values()].slice(-2);
    assert.strictEqual((await ended(fresh)).error, 'The other device declined the files');
    await ended(old);
    A.bonjour = null;
    A.devices.splice(A.devices.indexOf(now), 1, P.dev); P.close();
  });

  await test('a machine that does not speak HTTP is not the paired computer', async () => {
    const tls = net.createServer((c) => { c.on('error', () => {}); c.end(Buffer.from([21, 3, 1, 0, 2, 2, 22])); });
    const port = await listen(tls);
    assert.strictEqual(await A.isStill({ id: 'aaaaaaaaaaaa' }, '127.0.0.1', port), false);
    tls.close();
    await assert.rejects(A.isStill({ id: 'aaaaaaaaaaaa' }, '127.0.0.1', port));
  });

  // The discovery library itself, on a network that is only in memory. Gives an engine that looks there, and what B announces.
  async function onNetwork(name, B) {
    const file = require.resolve('bonjour-service'), { Browser } = require(file);
    const net = Object.assign(new EventEmitter(), { searches: 0, query() { net.searches++; if (B.on) setImmediate(net.say); } });
    net.say = () => {
      const type = '_localflow._tcp.local', fqdn = `LocalFlow-${B.id}.${type}`, ttl = 120;
      net.emit('response', { answers: [{ type: 'PTR', name: type, ttl, data: fqdn }], additionals: [
        { type: 'SRV', name: fqdn, ttl, data: { port: B.port, target: 'b' } },
        { type: 'TXT', name: fqdn, ttl, data: [Buffer.from(`id=${B.id}`), Buffer.from('name=B')] },
        { type: 'A', name: 'b', ttl, data: B.says }] }, { address: B.from, port: 5353 });
    };
    const before = require.cache[file].exports;
    require.cache[file].exports = { Bonjour: class { publish() {} find(o) { return new Browser(net, o); } } };
    const E = await computer(name);
    try { E.startDiscovery(); } finally { require.cache[file].exports = before; }
    await sleep(20);
    return { E, net };
  }

  await test('a nearby computer that comes back on another port is known there', async () => {
    const B = { on: true, id: 'bbbbbbbbbbbb', port: 1111, says: '127.0.0.1', from: '127.0.0.1' };
    const { E, net } = await onNetwork('E', B);
    assert.strictEqual(E.peers.get(B.id).port, 1111);
    B.port = 2222; net.say();
    assert.strictEqual(E.peers.get(B.id).port, 2222);
    await E.stop();
  });

  await test('a paired computer that came back at another address is found, and used after the user agrees', async () => {
    const id = 'cccccccccccc', keys = [];
    const moved = http.createServer((q, r) => { if (q.headers['x-lf-token']) keys.push(q.url); q.resume(); r.end(JSON.stringify({ app: 'localflow', id, name: 'B', offerId: 'o', status: 'accepted' })); });
    const port = await listen(moved, '127.0.0.2');
    const B = { on: true, id, port, says: '127.0.0.1', from: '127.0.0.1' }; // where nobody answers any more
    const { E } = await onNetwork('F', B);
    const dev = { id, name: 'B', kind: 'desktop', role: 'peer', token: 'key', address: '127.0.0.1', port };
    E.devices.push(dev);
    const send = async () => { await E.sendToPeer(id, [src('m.bin', 'm')]); return ended([...E.transfers.values()].at(-1)); };
    const asked = [];
    E.confirmMove = async (d, address) => { asked.push(address); return false; };

    B.says = B.from = '127.0.0.2'; // no goodbye, and the same port: the library says nothing
    assert.strictEqual((await send()).status, 'error');
    assert.deepStrictEqual([asked, keys], [['127.0.0.2'], []], 'asked, and nothing sent after No');

    E.peers.clear();
    B.says = '127.0.0.1'; // LocalFlow was open there all the time: it still announces the address it started with
    E.confirmMove = async (d, address) => { asked.push(address); return true; };
    assert.strictEqual((await send()).status, 'done');
    assert.deepStrictEqual([asked[1], dev.address, E.peers.get(id).address], ['127.0.0.2', '127.0.0.2', '127.0.0.2']);

    dev.address = '127.0.0.1'; E.peers.clear(); B.on = false; keys.length = 0;
    assert.strictEqual((await send()).error, 'Cannot reach the other device');
    assert.deepStrictEqual(keys, []);
    assert.strictEqual(E.bonjour && E.browser.mdns.listenerCount('response'), 1, 'no search is left open');
    moved.closeAllConnections(); moved.close();
    await E.stop();
  });

  await test('an update that is already here is not announced as a download', async () => {
    const au = Object.assign(new EventEmitter(), { setFeedURL() {} });
    const u = new Updater({ version: '1.0.0', getSettings: () => ({}), autoUpdater: au, isPackaged: true });
    const said = [];
    for (const ev of ['available', 'downloaded']) u.on(ev, (i) => said.push(`${ev} ${i.version}`));
    au.emit('update-available', { version: '1.1.0' });
    au.emit('update-downloaded', { version: '1.1.0' });
    assert.deepStrictEqual(said, ['downloaded 1.1.0']);
    said.length = 0;
    au.emit('update-available', { version: '1.2.0' });
    for (const percent of [10, 100]) au.emit('download-progress', { percent });
    au.emit('update-downloaded', { version: '1.2.0' });
    assert.deepStrictEqual(said, ['available 1.2.0', 'downloaded 1.2.0']);
  });

  await test('an update is only installed when the person asks for it', async () => {
    const au = Object.assign(new EventEmitter(), { setFeedURL() {} });
    new Updater({ version: '1.0.0', getSettings: () => ({}), autoUpdater: au, isPackaged: true });
    assert.strictEqual(au.autoInstallOnAppQuit, false);
  });

  // ---------- LocalSend ----------
  const S = await computer('S', { port: 0, multicast: false });
  const R = await computer('R', { port: 0, multicast: false });
  const real = R.ls.fingerprint;
  const text = (peer) => S.ls.request(peer, 'POST', '/api/localsend/v2/register', { secret: 1 }, 2000);

  await test('LocalSend: nothing is sent to a device whose certificate is not the announced one', async () => {
    await S.ls.addManual('127.0.0.1', R.ls.port);
    assert.ok(S.ls.peers.has(real));
    const other = await require('selfsigned').generate([{ name: 'commonName', value: 'x' }], { days: 2, keySize: 2048, algorithm: 'sha256' });
    let bytes = 0;
    const fake = https.createServer({ cert: other.cert, key: other.private }, (q, r) => { q.on('data', (c) => { bytes += c.length; }); q.on('end', () => r.end('{"sessionId":"s","files":{}}')); });
    let requests = 0; fake.on('request', () => { requests++; });
    const port = await listen(fake);
    S.ls.onDatagram(Buffer.from(JSON.stringify({ alias: 'R', fingerprint: real, port, protocol: 'https' })), { address: '127.0.0.1' }, null);
    const peer = S.ls.peers.get(real);
    assert.strictEqual(peer.port, port, 'a device may move');
    await assert.rejects(text(peer));
    await assert.rejects(S.ls.uploadBuffer(peer, 's', 'f', 't', Buffer.from('secret')));
    await S.ls.sendFiles(real, [src('ls.txt', 'secret')]);
    await until(() => [...S.transfers.values()].at(-1).status === 'error', 'the error');
    const item = { file: { path: path.join(tmp, 'ls.txt'), size: 6 }, id: 'f', t: S.newTransfer({ direction: 'out', name: 'ls.txt', size: 6, peerName: 'R' }) };
    await S.ls.uploadFile(peer, { sessionId: 's' }, item, 't');
    assert.strictEqual(item.t.status, 'error');
    assert.deepStrictEqual([requests, bytes], [0, 0]);
    // the real one, and a device that gives no certificate fingerprint, still work
    assert.strictEqual((await text({ ...peer, port: R.ls.port })).status, 200);
    assert.strictEqual((await text({ ...peer, port: R.ls.port, fingerprint: real.toLowerCase().match(/../g).join(':') })).status, 200);
    assert.strictEqual((await text({ ...peer, fingerprint: '127.0.0.1:1' })).status, 200);
    fake.closeAllConnections(); fake.close();
  });

  if (process.platform === 'win32') {
    await test('LocalSend: Windows is told that a file came from another device', async () => {
      S.ls.peers.clear();
      await S.ls.addManual('127.0.0.1', R.ls.port);
      await S.ls.sendFiles(real, [src('doc.pdf', 'pdf')]);
      R.resolveOffer((await until(() => R.snapshot().offers[0], 'the question')).id, true);
      await until(() => [...S.transfers.values()].at(-1).status === 'done', 'the file');
      assert.match(fs.readFileSync(path.join(R.settings.downloadDir, 'doc.pdf') + ':Zone.Identifier', 'utf8'), /ZoneId=3/);
    });
  }

  await test('LocalSend: a device known with a certificate does not become one without', async () => {
    S.ls.onDatagram(Buffer.from(JSON.stringify({ alias: 'R', fingerprint: real, port: 1, protocol: 'http' })), { address: '192.0.2.7' }, null);
    assert.deepStrictEqual([S.ls.peers.get(real).protocol, S.ls.peers.get(real).address], ['https', '127.0.0.1']);
  });

  await test('LocalSend: a device that accepts the connection and says nothing does not hold us up', async () => {
    const silent = net.createServer(() => {});
    const port = await listen(silent);
    const t0 = Date.now();
    await assert.rejects(S.ls.request({ address: '127.0.0.1', port, protocol: 'https', fingerprint: real }, 'GET', '/', null, 400), /Timed out/);
    assert.ok(Date.now() - t0 < 2000);
    silent.close();
  });

  await test('LocalSend: strange announcements are ignored, and the lists do not grow for ever', async () => {
    const say = (info) => S.ls.onDatagram(Buffer.from(JSON.stringify(info)), { address: '127.0.0.1' }, null);
    const before = S.ls.peers.size;
    for (const fingerprint of [{ toString: 1 }, ['a'], 7, 'x'.repeat(129), '']) say({ alias: 'x', fingerprint, port: 1 });
    say({ alias: { toString: 1 }, fingerprint: 'alias', port: 1 });
    say(null); say([]);
    assert.strictEqual(S.ls.peers.size, before);
    const long = 'L'.repeat(100000);
    const files = { a: { id: 'a', fileName: 'a.txt', size: 2, fileType: 'text/plain', preview: 'hi' } };
    await S.ls.request({ address: '127.0.0.1', port: S.ls.port, protocol: 'https', fingerprint: S.ls.fingerprint }, 'POST', '/api/localsend/v2/prepare-upload', { info: { alias: 'x', fingerprint: long, port: 1 }, files });
    say({ alias: 'x', fingerprint: 'version', version: long, port: 1 });
    assert.ok(JSON.stringify(S.snapshot()).length < 50000, 'the window is not sent huge texts');
    for (let i = 0; i < 2000; i++) say({ alias: 'x', fingerprint: 'many' + i, port: 1 });
    assert.ok(S.ls.peers.size <= 300, `${S.ls.peers.size} devices`);
    S.ls.answered.set('old', Date.now() - 60000);
    S.ls.prune();
    assert.ok(!S.ls.answered.has('old'));
    let sent = 0;
    const fake = http.createServer((q, r) => { const more = () => { while (!r.destroyed && sent < 50e6) { sent += 65536; if (!r.write(Buffer.alloc(65536, 32))) return r.once('drain', more); } r.end(); }; more(); });
    const port = await listen(fake);
    await assert.rejects(S.ls.request({ address: '127.0.0.1', port, protocol: 'http', fingerprint: 'x' }, 'GET', '/'));
    assert.ok(sent < 20e6, `read ${sent}`);
    fake.closeAllConnections(); fake.close();
  });

  await test('LocalSend: the long answer to an offer of very many files is read', async () => {
    const files = Object.fromEntries(Array.from({ length: 20000 }, (_, i) => [`file${i}`, {}]));
    const fake = http.createServer((q, r) => { q.resume(); q.on('end', () => r.end(JSON.stringify({ sessionId: 's', files: Object.fromEntries(Object.keys(files).map((id) => [id, 'x'.repeat(48)])) }))); });
    const peer = { address: '127.0.0.1', port: await listen(fake), protocol: 'http', fingerprint: 'x' };
    const { body } = await S.ls.request(peer, 'POST', '/api/localsend/v2/prepare-upload', { files });
    assert.strictEqual(Object.keys(body.files).length, 20000);
    fake.closeAllConnections(); fake.close();
  });

  for (const e of [A, S, R]) await e.stop();
  fs.rmSync(tmp, { recursive: true, force: true });
  console.log(failed.length ? `${failed.length} FAILED` : 'ALL OK');
  process.exit(failed.length ? 1 : 0);
})().catch((e) => { console.error('FAIL', e); process.exit(1); });
