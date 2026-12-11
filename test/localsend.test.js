'use strict';
// Run: node test/localsend.test.js
// Acts as a LocalSend sender against LocalFlow's LocalSend receiver.
const path = require('path');
const fs = require('fs');
const os = require('os');
const https = require('https');
const crypto = require('crypto');
const dgram = require('dgram');
const assert = require('assert');
const ROOT = path.join(__dirname, '..');
const { Engine } = require(path.join(ROOT, 'src', 'engine.js'));

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-ls-'));
const API = '/api/localsend/v2';
const info = { alias: 'Test Phone', version: '2.2', deviceModel: 'Pixel', deviceType: 'mobile', fingerprint: 'TESTFP', port: 1, protocol: 'https' };

function req(port, method, p, body) {
  return new Promise((resolve, reject) => {
    const data = body === undefined ? null : Buffer.isBuffer(body) ? body : Buffer.from(JSON.stringify(body));
    const r = https.request({ host: '127.0.0.1', port, path: p, method, rejectUnauthorized: false, headers: data ? { 'Content-Length': data.length } : {} }, (res) => {
      const c = []; res.on('data', (x) => c.push(x));
      res.on('end', () => { let b = null; try { b = JSON.parse(Buffer.concat(c).toString()); } catch { /* empty */ } resolve({ status: res.statusCode, body: b }); });
    });
    r.on('error', reject);
    if (data) r.write(data);
    r.end();
  });
}

async function decide(engine, accept) {
  for (let i = 0; i < 50; i++) {
    const o = [...engine.offers.values()].find((x) => x.status === 'pending');
    if (o) { assert.ok(o.external); engine.resolveOffer(o.id, accept); return o; }
    await new Promise((r) => setTimeout(r, 50));
  }
  throw new Error('no offer appeared');
}

(async () => {
  const engine = new Engine({ dataDir: path.join(tmp, 'data'), downloadsDir: path.join(tmp, 'dl'), deviceName: 'PC', discovery: false, localsend: { port: 0, multicast: false } });
  engine.settings.autoAcceptTrusted = true; // must NOT apply to LocalSend senders
  await engine.start(0);
  const port = engine.ls.port;
  console.log('LocalSend port', port, 'fp', engine.ls.fingerprint.slice(0, 12));

  // info + register
  let r = await req(port, 'GET', `${API}/info`);
  assert.strictEqual(r.status, 200); assert.strictEqual(r.body.protocol, 'https'); assert.strictEqual(r.body.version, '2.2');
  r = await req(port, 'POST', `${API}/register`, info);
  assert.strictEqual(r.status, 200); assert.strictEqual(engine.ls.peers.get('TESTFP').alias, 'Test Phone');
  console.log('ok info/register');

  // text message -> 204, no offer
  r = await req(port, 'POST', `${API}/prepare-upload`, { info, files: { m: { id: 'm', fileName: 'msg.txt', size: 5, fileType: 'text/plain', preview: 'hello' } } });
  assert.strictEqual(r.status, 204); assert.strictEqual(engine.ls.messages[0].text, 'hello'); assert.strictEqual(engine.offers.size, 0);
  console.log('ok message');

  // rejected
  let pending = req(port, 'POST', `${API}/prepare-upload`, { info, files: { a: { id: 'a', fileName: 'a.bin', size: 3, fileType: 'application/octet-stream' } } });
  await decide(engine, false);
  assert.strictEqual((await pending).status, 403);
  console.log('ok reject (auto-accept ignored)');

  // accepted: two files, one with a sneaky path, one with sha256
  const content = crypto.randomBytes(200000);
  const sha = crypto.createHash('sha256').update(content).digest('hex');
  pending = req(port, 'POST', `${API}/prepare-upload`, { info, files: {
    f1: { id: 'f1', fileName: '../../evil/../Album/pic.jpg', size: content.length, fileType: 'image/jpeg', sha256: sha },
    f2: { id: 'f2', fileName: 'bad.bin', size: 4, fileType: 'application/octet-stream', sha256: '00'.repeat(32) },
  } });
  await decide(engine, true);
  r = await pending;
  assert.strictEqual(r.status, 200);
  const { sessionId, files } = r.body;

  // a second session is blocked while this one runs
  assert.strictEqual((await req(port, 'POST', `${API}/prepare-upload`, { info, files: { z: { id: 'z', fileName: 'z', size: 1, fileType: 'x' } } })).status, 409);
  // wrong token
  assert.strictEqual((await req(port, 'POST', `${API}/upload?sessionId=${sessionId}&fileId=f1&token=nope`, Buffer.from('x'))).status, 403);
  // good upload
  r = await req(port, 'POST', `${API}/upload?sessionId=${sessionId}&fileId=f1&token=${files.f1}`, content);
  assert.strictEqual(r.status, 200);
  const saved = path.join(tmp, 'dl', 'evil', 'Album', 'pic.jpg');
  assert.ok(fs.existsSync(saved), 'saved inside download folder');
  assert.ok(fs.readFileSync(saved).equals(content));
  // checksum mismatch
  r = await req(port, 'POST', `${API}/upload?sessionId=${sessionId}&fileId=f2&token=${files.f2}`, Buffer.from('abcd'));
  assert.strictEqual(r.status, 422);
  assert.ok(!fs.existsSync(path.join(tmp, 'dl', 'bad.bin')));
  assert.strictEqual(engine.ls.session, null, 'session closes when all files are handled');
  const ts = [...engine.transfers.values()].map((t) => `${t.name}:${t.status}`).sort();
  console.log('transfers', ts.join(' '));
  console.log('ok upload / traversal / token / checksum / 409');

  // size enforcement + canceled queued file
  pending = req(port, 'POST', `${API}/prepare-upload`, { info, files: {
    big: { id: 'big', fileName: 'big.bin', size: 10, fileType: 'x' },
    small: { id: 'small', fileName: 'small.bin', size: 10, fileType: 'x' },
    skip: { id: 'skip', fileName: 'skip.bin', size: 3, fileType: 'x' },
  } });
  await decide(engine, true);
  const sz = (await pending).body;
  engine.cancel([...engine.transfers.values()].find((t) => t.name === 'skip.bin').id);
  assert.strictEqual((await req(port, 'POST', `${API}/upload?sessionId=${sz.sessionId}&fileId=skip&token=${sz.files.skip}`, Buffer.from('abc'))).status, 403);
  assert.ok(!fs.existsSync(path.join(tmp, 'dl', 'skip.bin')), 'canceled file not saved');
  r = await req(port, 'POST', `${API}/upload?sessionId=${sz.sessionId}&fileId=big&token=${sz.files.big}`, Buffer.alloc(500000)).catch(() => ({ status: 'reset' }));
  assert.ok(r.status === 400 || r.status === 'reset', 'oversize refused: ' + r.status);
  await new Promise((x) => setTimeout(x, 200));
  assert.ok(!fs.existsSync(path.join(tmp, 'dl', 'big.bin')) && !fs.existsSync(path.join(tmp, 'dl', 'big.bin.part')));
  r = await req(port, 'POST', `${API}/upload?sessionId=${sz.sessionId}&fileId=small&token=${sz.files.small}`, Buffer.from('abc'));
  assert.strictEqual(r.status, 400);
  assert.strictEqual(engine.ls.session, null);
  console.log('ok size limits / canceled file');

  // cancel
  pending = req(port, 'POST', `${API}/prepare-upload`, { info, files: { c: { id: 'c', fileName: 'c.bin', size: 10, fileType: 'x' } } });
  await decide(engine, true);
  r = await pending;
  await req(port, 'POST', `${API}/cancel?sessionId=${r.body.sessionId}`);
  assert.strictEqual(engine.ls.session, null);
  assert.strictEqual([...engine.transfers.values()].find((t) => t.name === 'c.bin').status, 'canceled');
  console.log('ok cancel');

  // rate limit: message spam gets 429
  let got429 = false;
  for (let i = 0; i < 12; i++) {
    const x = await req(port, 'POST', `${API}/prepare-upload`, { info, files: { m: { id: 'm', fileName: 'm.txt', size: 1, fileType: 'text/plain', preview: 'x' } } });
    if (x.status === 429) got429 = true;
  }
  assert.ok(got429);
  console.log('ok rate limit');
  await engine.stop();

  // receive PIN + quick save (fresh engine so the rate limit above does not interfere)
  const C = new Engine({ dataDir: path.join(tmp, 'C'), downloadsDir: path.join(tmp, 'dlC'), deviceName: 'PIN PC', discovery: false, localsend: { port: 0, multicast: false } });
  await C.start(0);
  C.setSettings({ lsPin: ' 1234 ' });
  assert.strictEqual(C.settings.lsPin, '1234');
  const msg = { info, files: { m: { id: 'm', fileName: 'm.txt', size: 2, fileType: 'text/plain', preview: 'hi' } } };
  assert.strictEqual((await req(C.ls.port, 'POST', `${API}/prepare-upload`, msg)).status, 401, 'no PIN');
  assert.strictEqual((await req(C.ls.port, 'POST', `${API}/prepare-upload?pin=9999`, msg)).status, 401, 'wrong PIN');
  assert.strictEqual((await req(C.ls.port, 'POST', `${API}/prepare-upload?pin=1234`, msg)).status, 204, 'right PIN');
  for (let i = 0; i < 5; i++) await req(C.ls.port, 'POST', `${API}/prepare-upload?pin=000${i}`, msg);
  assert.strictEqual((await req(C.ls.port, 'POST', `${API}/prepare-upload?pin=1234`, msg)).status, 401, 'locked after 5 wrong tries');
  C.ls.pinFails.clear(); C.ls.rate.clear();
  C.setSettings({ lsPin: '' });
  console.log('ok receive PIN');
  // quick save: favorites only -> TESTFP is not a favorite, so it still asks
  C.setSettings({ lsQuickSave: 'favorites', lsFavorites: [{ fingerprint: 'OTHER', alias: 'x' }] });
  const qfile = { info, files: { q: { id: 'q', fileName: 'q.bin', size: 3, fileType: 'x' } } };
  pending = req(C.ls.port, 'POST', `${API}/prepare-upload`, qfile);
  await decide(C, false);
  assert.strictEqual((await pending).status, 403);
  // now a favorite -> accepted without a prompt
  C.setSettings({ lsFavorites: [{ fingerprint: 'TESTFP', alias: 'Test Phone' }] });
  r = await req(C.ls.port, 'POST', `${API}/prepare-upload`, qfile);
  assert.strictEqual(r.status, 200, 'favorite auto-accepted');
  assert.strictEqual((await req(C.ls.port, 'POST', `${API}/upload?sessionId=${r.body.sessionId}&fileId=q&token=${r.body.files.q}`, Buffer.from('abc'))).status, 200);
  assert.strictEqual(fs.readFileSync(path.join(tmp, 'dlC', 'q.bin'), 'utf8'), 'abc');
  C.setSettings({ lsQuickSave: 'all', lsFavorites: [] });
  r = await req(C.ls.port, 'POST', `${API}/prepare-upload`, qfile);
  assert.strictEqual(r.status, 200, 'quick save for everyone');
  await req(C.ls.port, 'POST', `${API}/cancel?sessionId=${r.body.sessionId}`);
  C.setSettings({ lsQuickSave: 'bogus' });
  assert.strictEqual(C.settings.lsQuickSave, 'off');
  await C.stop();
  console.log('ok quick save (favorites / all)');

  // multicast: announce from a fake phone, expect LocalFlow to register back over HTTPS
  const e2 = new Engine({ dataDir: path.join(tmp, 'd2'), downloadsDir: path.join(tmp, 'dl2'), deviceName: 'PC2', discovery: false, localsend: { port: 0 } });
  await e2.start(0);
  const sel = require('selfsigned');
  const pem = await sel.generate([{ name: 'commonName', value: 'x' }], { days: 1, keySize: 2048 });
  let registered = null;
  const fake = https.createServer({ cert: pem.cert, key: pem.private }, (rq, rs) => {
    const c = []; rq.on('data', (x) => c.push(x)); rq.on('end', () => { registered = JSON.parse(Buffer.concat(c)); rs.end('{}'); });
  });
  await new Promise((r2) => fake.listen(0, '0.0.0.0', r2));
  const addrs = require(path.join(ROOT, 'src', 'engine.js')).lanAddresses();
  const sock = dgram.createSocket({ type: 'udp4', reuseAddr: true });
  await new Promise((r2) => sock.bind(0, r2));
  if (addrs[0]) sock.setMulticastInterface(addrs[0].address);
  sock.send(Buffer.from(JSON.stringify({ ...info, fingerprint: 'MCASTFP', port: fake.address().port, announce: true })), 53317, '224.0.0.167');
  for (let i = 0; i < 60 && !registered; i++) await new Promise((r2) => setTimeout(r2, 100));
  console.log('multicast: peer seen =', e2.ls.peers.has('MCASTFP'), '| register reply =', registered ? registered.alias : null);
  sock.close(); fake.close(); await e2.stop();

  // ---------- sending: A (sender) -> B (LocalSend receiver) ----------
  const A = new Engine({ dataDir: path.join(tmp, 'A'), downloadsDir: path.join(tmp, 'dlA'), deviceName: 'Sender PC', discovery: false, localsend: { port: 0, multicast: false } });
  const B = new Engine({ dataDir: path.join(tmp, 'B'), downloadsDir: path.join(tmp, 'dlB'), deviceName: 'Receiver', discovery: false, localsend: { port: 0, multicast: false } });
  await A.start(0); await B.start(0);
  const name = await A.ls.addManual('127.0.0.1', B.ls.port);
  assert.strictEqual(name, 'Receiver');
  const fpB = B.ls.fingerprint;
  assert.ok(A.ls.peers.has(fpB), 'peer stored by its certificate fingerprint');
  assert.ok(B.ls.peers.has(A.ls.fingerprint), 'register is two-way');
  await assert.rejects(A.ls.addManual('127.0.0.1', 1), /No LocalSend device/);
  console.log('ok add by IP');

  // folder + file
  const src = path.join(tmp, 'src');
  fs.mkdirSync(path.join(src, 'Trip', 'Day1'), { recursive: true });
  const big = crypto.randomBytes(3 * 1024 * 1024);
  fs.writeFileSync(path.join(src, 'Trip', 'Day1', 'a.jpg'), big);
  fs.writeFileSync(path.join(src, 'Trip', 'notes.txt'), 'notes');
  fs.writeFileSync(path.join(src, 'single.pdf'), 'pdf!');
  const waitFor = async (fn, what) => { for (let i = 0; i < 100; i++) { if (fn()) return; await new Promise((x) => setTimeout(x, 50)); } throw new Error('timeout: ' + what); };
  const outT = () => [...A.transfers.values()].filter((t) => t.direction === 'out');
  assert.strictEqual(await A.ls.sendFiles(fpB, [path.join(src, 'Trip'), path.join(src, 'single.pdf')]), 3);
  await waitFor(() => outT().every((t) => t.status === 'waiting'), 'waiting state');
  await decide(B, true);
  await waitFor(() => outT().every((t) => t.status === 'done'), 'all sent');
  assert.ok(fs.readFileSync(path.join(tmp, 'dlB', 'Trip', 'Day1', 'a.jpg')).equals(big), 'folder structure kept');
  assert.strictEqual(fs.readFileSync(path.join(tmp, 'dlB', 'single.pdf'), 'utf8'), 'pdf!');
  console.log('ok send files + folder');

  // declined
  const before = outT().length;
  await A.ls.sendFiles(fpB, [path.join(src, 'single.pdf')]);
  await decide(B, false);
  await waitFor(() => outT().length > before && outT()[outT().length - 1].status === 'error', 'declined');
  assert.match([...A.transfers.values()].find((t) => t.status === 'error').error, /declined/);
  console.log('ok declined');

  // cancel while sending: receiver session must close too
  const huge = path.join(src, 'huge.bin');
  fs.writeFileSync(huge, crypto.randomBytes(40 * 1024 * 1024));
  await A.ls.sendFiles(fpB, [huge]);
  await decide(B, true);
  const ht = () => [...A.transfers.values()].find((t) => t.name === 'huge.bin');
  await waitFor(() => ht() && ht().status === 'active' && ht().done > 0, 'huge started');
  A.cancel(ht().id);
  assert.strictEqual(ht().status, 'canceled');
  await waitFor(() => B.ls.session === null, 'receiver session closed');
  assert.ok(!fs.existsSync(path.join(tmp, 'dlB', 'huge.bin')), 'no partial file kept');
  console.log('ok cancel mid-transfer');

  // cancel before the answer: the other device stops asking, and takes others again
  await A.ls.sendFiles(fpB, [path.join(src, 'single.pdf'), path.join(src, 'Trip', 'notes.txt')]);
  await waitFor(() => B.snapshot().offers.length === 1, 'the question');
  const asked = outT().slice(-2);
  A.cancel(asked[0].id);
  await new Promise((x) => setTimeout(x, 500));
  assert.strictEqual(B.snapshot().offers.length, 1, 'still asking for the other file');
  A.cancel(asked[1].id);
  await waitFor(() => B.snapshot().offers.length === 0 && B.ls.session === null, 'the question to go');
  assert.deepStrictEqual(asked.map((t) => t.status), ['canceled', 'canceled']);
  // one of two canceled before the answer: the other arrives, and the receiver does not wait for the rest
  await A.ls.sendFiles(fpB, [path.join(src, 'single.pdf'), path.join(src, 'Trip', 'notes.txt')]);
  await waitFor(() => B.snapshot().offers.length === 1, 'the question');
  const [first, second] = outT().slice(-2);
  A.cancel(first.id);
  await decide(B, true);
  await waitFor(() => second.status === 'done' && B.ls.session === null, 'the other file, and the end of the session');
  assert.strictEqual(first.status, 'canceled');
  console.log('ok cancel before the answer');

  // text message
  assert.strictEqual(await A.ls.sendText(fpB, 'رسالة تجربة ✓'), true);
  assert.strictEqual(B.ls.messages[0].text, 'رسالة تجربة ✓');
  assert.strictEqual(B.ls.messages[0].from, 'Sender PC');
  await assert.rejects(A.ls.sendText(fpB, 'x'.repeat(17000)), /16 KB/);
  console.log('ok send text');

  // partial accept: receiver ticks only one of two files
  B.ls.rate.clear();
  const n0 = outT().length;
  await A.ls.sendFiles(fpB, [path.join(src, 'single.pdf'), path.join(src, 'Trip', 'notes.txt')]);
  await waitFor(() => [...B.offers.values()].some((o) => o.status === 'pending'), 'offer');
  const po = [...B.offers.values()].find((o) => o.status === 'pending');
  assert.strictEqual(B.snapshot().offers[0].files.length, 2, 'files listed for picking');
  B.resolveOffer(po.id, true, [po.files.find((f) => f.name === 'notes.txt').id]);
  await waitFor(() => outT().slice(n0).every((x) => ['done', 'canceled'].includes(x.status)), 'partial done');
  const byName = Object.fromEntries(outT().slice(n0).map((x) => [x.name, x.status]));
  assert.deepStrictEqual(byName, { 'single.pdf': 'canceled', 'notes.txt': 'done' });
  await waitFor(() => B.ls.session === null, 'receiver closed after partial');
  console.log('ok partial accept');

  // send with PIN: pause, wrong PIN, right PIN, then remembered
  B.ls.rate.clear(); // many requests from 127.0.0.1 in this test
  B.setSettings({ lsPin: '4321' });
  await A.ls.sendFiles(fpB, [path.join(src, 'single.pdf')]);
  await waitFor(() => A.ls.pinWait && !A.ls.pinWait.wrong, 'PIN asked');
  assert.strictEqual(A.snapshot().localsend.pinWait.alias, 'Receiver');
  A.ls.submitPin('1111');
  await waitFor(() => A.ls.pinWait && A.ls.pinWait.wrong, 'wrong PIN reported');
  A.ls.submitPin('4321');
  await decide(B, true);
  await waitFor(() => outT()[outT().length - 1].status === 'done', 'sent with PIN');
  await assert.rejects(A.ls.sendText(fpB, 'hi', '0000'), /PIN_WRONG/);
  B.ls.pinFails.clear();
  assert.strictEqual(await A.ls.sendText(fpB, 'with pin', '4321'), true);
  assert.strictEqual(await A.ls.sendText(fpB, 'remembered'), true, 'PIN reused for the same device');
  // cancel while waiting for a PIN
  A.ls.pins.clear(); B.ls.rate.clear();
  await A.ls.sendFiles(fpB, [path.join(src, 'single.pdf')]);
  await waitFor(() => A.ls.pinWait, 'PIN asked again');
  A.ls.submitPin(null);
  assert.strictEqual(outT()[outT().length - 1].status, 'canceled');
  B.setSettings({ lsPin: '' });
  console.log('ok send with PIN');

  // checksums: sender includes sha256 and receiver verifies it
  B.ls.rate.clear();
  A.setSettings({ lsChecksums: true });
  let seen = null;
  const origRoute = B.ls.route.bind(B.ls);
  B.ls.route = (rq, rs) => { if (rq.url.startsWith(`${API}/prepare-upload`)) { const c = []; rq.on('data', (x) => c.push(x)); rq.on('end', () => { try { seen = JSON.parse(Buffer.concat(c)); } catch { /* */ } }); } return origRoute(rq, rs); };
  await A.ls.sendFiles(fpB, [path.join(src, 'Trip', 'notes.txt')]);
  await decide(B, true);
  await waitFor(() => outT()[outT().length - 1].status === 'done', 'sent with checksum');
  B.ls.route = origRoute;
  const sum = Object.values(seen.files)[0].sha256;
  assert.strictEqual(sum, crypto.createHash('sha256').update('notes').digest('hex'));
  console.log('ok checksums');

  // scan finds B when it listens on the default port is not testable here (B uses a random port): just make sure it runs
  assert.strictEqual(typeof (await A.ls.scan()), 'number');
  console.log('ok scan runs');
  await A.stop(); await B.stop();
  console.log('ALL OK');
  process.exit(0);
})().catch((e) => { console.error('FAIL', e); process.exit(1); });
