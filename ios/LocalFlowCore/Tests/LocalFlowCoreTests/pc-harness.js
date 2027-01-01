'use strict';
// Runs the PC's real server (src/engine.js) for the contract tests: node pc-harness.js <engineDir>
// Prints one JSON line when it is up, then answers one JSON line for every command line on stdin.
const crypto = require('crypto');
const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const readline = require('readline');

const engineDir = path.resolve(process.argv[2]);
const { Engine } = require(path.join(engineDir, 'engine.js'));
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-harness-'));
const downloads = path.join(root, 'downloads');
const say = (o) => process.stdout.write(JSON.stringify(o) + '\n');

let engine;
const policy = { pair: null, offer: null }; // null: nobody answers, true: accept, false: decline
let offersSeen = 0;
let elsewhere = 0;

const settle = () => {
  for (const r of engine.pairRequests.values()) if (r.status === 'pending' && policy.pair !== null) engine.resolvePair(r.id, policy.pair);
  for (const o of engine.offers.values()) if (o.status === 'pending' && policy.offer !== null) engine.resolveOffer(o.id, policy.offer);
};

async function start(port) {
  engine = new Engine({
    dataDir: path.join(root, 'data'), downloadsDir: downloads, deviceName: 'DESKTOP-ONE', version: 'harness',
    discovery: false, phoneDir: path.join(engineDir, '..', 'phone'),
  });
  engine.on('attention', (a) => { if (a.type === 'offer') offersSeen++; setImmediate(settle); });
  await engine.start(port);
}

function list(dir, base = '') {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const name = base ? `${base}/${e.name}` : e.name;
    if (e.isDirectory()) return list(path.join(dir, e.name), name);
    const data = fs.readFileSync(path.join(dir, e.name));
    return [{ name, size: data.length, sha256: crypto.createHash('sha256').update(data).digest('hex') }];
  });
}

const listen = (handler) => new Promise((r) => { const s = http.createServer(handler); s.unref(); s.listen(0, '127.0.0.1', () => r(s.address().port)); });

const commands = {
  pairs: ({ answer }) => { policy.pair = answer ?? null; settle(); },
  offers: ({ answer }) => { policy.offer = answer ?? null; settle(); },
  autoAccept: ({ on }) => { engine.settings.autoAcceptTrusted = !!on; engine.settingsStore.save(); },
  code: () => ({ code: engine.code }),
  devices: () => ({ count: engine.devices.length }),
  forget: ({ deviceId }) => engine.removeDevice(deviceId),
  queue: ({ deviceId, paths }) => engine.queueFiles(deviceId, paths).then((count) => ({ count })),
  restart: async () => { const { port } = engine; await engine.stop(); await start(port); return { code: engine.code }; },
  list: () => ({ files: list(downloads) }),
  // Someone at the computer's address who sends the phone elsewhere, and what arrives there.
  redirect: async () => {
    const port = await listen((req, res) => { elsewhere++; res.end('{"name":"x"}'); });
    return { port: await listen((req, res) => { req.resume(); res.writeHead(307, { Location: `http://127.0.0.1:${port}/` }); res.end(); }) };
  },
  elsewhere: () => ({ count: elsewhere }),
  // Someone at the computer's address whose answer never ends.
  endless: async () => ({
    port: await listen((req, res) => {
      const more = () => { while (!res.destroyed && res.write(Buffer.alloc(65536, 32))); };
      res.on('drain', more);
      more();
    }),
  }),
  prompts: () => ({ count: offersSeen }),
};

const cleanUp = () => { try { fs.rmSync(root, { recursive: true, force: true }); } catch { /* temp folder */ } };
process.on('exit', cleanUp);
process.on('SIGTERM', () => process.exit(0));

(async () => {
  fs.mkdirSync(path.join(root, 'data'), { recursive: true });
  await start(0);
  say({ port: engine.port, code: engine.code, downloads });
  for await (const line of readline.createInterface({ input: process.stdin })) {
    if (!line.trim()) continue;
    try {
      const c = JSON.parse(line);
      say({ ok: true, ...(await commands[c.cmd](c)) });
    } catch (e) { say({ ok: false, error: e.message }); }
  }
  process.exit(0); // the test let go of stdin
})().catch((e) => { say({ ok: false, error: e.message }); process.exit(1); });
