'use strict';
// LocalFlow engine: local HTTP transfer server, pairing, offers, transfers, mDNS discovery.
// No Electron imports here so it can be tested with plain Node.
const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { pipeline } = require('stream');
const { EventEmitter } = require('events');
const { LocalSend } = require('./localsend');
const { Share } = require('./share');

const DEFAULT_PORT = 53318;
const MAX_HISTORY = 500;
const MAX_LOG = 200;
const CODE_TTL_MS = 5 * 60 * 1000;
const PENDING_TTL_MS = 2 * 60 * 1000;
const RESUME_WINDOW_MS = 10 * 60 * 1000;
const CHAT_MAX = 2000;
const DEFAULT_UPDATE_URL = 'zigzag-link/localflow';
const PHONE_ASSETS = new Set(['/apple-touch-icon.png', '/icon-192.png', '/icon-512.png']);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const MIME = {
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif',
  '.webp': 'image/webp', '.heic': 'image/heic', '.mp4': 'video/mp4', '.mov': 'video/quicktime',
  '.m4v': 'video/x-m4v', '.pdf': 'application/pdf', '.txt': 'text/plain; charset=utf-8',
};

const rid = (n = 8) => crypto.randomBytes(n).toString('hex');

function safeSegment(s) {
  s = String(s).replace(/[<>:"/\\|?*\x00-\x1f]/g, '_').replace(/[. ]+$/, '').trim();
  if (!s) s = 'file';
  if (/^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\..*)?$/i.test(s)) s = '_' + s;
  return s.slice(0, 180);
}

// Relative path with every segment sanitised; never escapes the target folder.
function safeRel(name) {
  const parts = String(name).split(/[\\/]+/).filter((p) => p && p !== '.' && p !== '..').map(safeSegment);
  return parts.length ? parts : ['file'];
}

function uniquePath(dir, parts) {
  const folder = path.join(dir, ...parts.slice(0, -1));
  fs.mkdirSync(folder, { recursive: true });
  const last = parts[parts.length - 1];
  const ext = path.extname(last);
  const base = last.slice(0, last.length - ext.length);
  let p = path.join(folder, last);
  let n = 1;
  while (fs.existsSync(p) || fs.existsSync(p + '.part')) {
    p = path.join(folder, `${base} (${n})${ext}`);
    n++;
  }
  return p;
}

function lanAddresses() {
  const out = [];
  for (const [name, list] of Object.entries(os.networkInterfaces())) {
    for (const a of list || []) {
      if (a.family !== 'IPv4' || a.internal) continue;
      const virtual = /vethernet|vmware|virtualbox|hyper-v|wsl|docker|tailscale|zerotier|loopback/i.test(name);
      const o = a.address.split('.').map(Number);
      const priv = o[0] === 10 || (o[0] === 192 && o[1] === 168) || (o[0] === 172 && o[1] >= 16 && o[1] <= 31);
      out.push({ address: a.address, iface: name, preferred: priv && !virtual });
    }
  }
  return out.sort((a, b) => Number(b.preferred) - Number(a.preferred));
}

async function expandPaths(paths) {
  const files = [];
  async function walk(abs, rel) {
    const st = await fs.promises.stat(abs);
    if (st.isDirectory()) {
      for (const e of await fs.promises.readdir(abs)) await walk(path.join(abs, e), rel + '/' + e);
    } else if (st.isFile()) {
      files.push({ path: abs, name: rel, size: st.size });
    }
  }
  for (const p of paths) {
    const st = await fs.promises.stat(p);
    await walk(p, st.isDirectory() ? path.basename(p) : path.basename(p));
  }
  return files;
}

class JsonStore {
  constructor(file, fallback) {
    this.file = file;
    try { this.data = JSON.parse(fs.readFileSync(file, 'utf8')); } catch { this.data = fallback; }
  }
  save() {
    const tmp = this.file + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify(this.data, null, 2));
    fs.renameSync(tmp, this.file);
  }
}

function json(res, status, body) {
  const data = Buffer.from(JSON.stringify(body));
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': data.length, 'Cache-Control': 'no-store' });
  res.end(data);
}

function readJson(req, limit = 256 * 1024) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > limit) { reject(new Error('body too large')); req.destroy(); return; }
      chunks.push(c);
    });
    req.on('end', () => { try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}')); } catch (e) { reject(e); } });
    req.on('error', reject);
  });
}

function sameToken(a, b) {
  const x = Buffer.from(String(a));
  const y = Buffer.from(String(b));
  return x.length === y.length && crypto.timingSafeEqual(x, y);
}

// LocalSend receive policy: PIN ('' = off), quick save ('off' | 'favorites' | 'all'),
// favorites [{ fingerprint, alias }], and whether we send SHA-256 checksums.
function normalizeLsSettings(s) {
  s.lsPin = typeof s.lsPin === 'string' ? s.lsPin.trim().slice(0, 32) : '';
  if (!['off', 'favorites', 'all'].includes(s.lsQuickSave)) s.lsQuickSave = 'off';
  s.lsFavorites = Array.isArray(s.lsFavorites)
    ? s.lsFavorites.filter((x) => x && typeof x.fingerprint === 'string' && x.fingerprint).slice(0, 200)
      .map((x) => ({ fingerprint: x.fingerprint.slice(0, 128), alias: String(x.alias || '').slice(0, 64) }))
    : [];
  if (typeof s.lsChecksums !== 'boolean') s.lsChecksums = false;
}

class Engine extends EventEmitter {
  constructor({ dataDir, downloadsDir, deviceName, version = '1.0.0', discovery = true, phoneDir, localsend = discovery ? {} : null }) {
    super();
    fs.mkdirSync(dataDir, { recursive: true });
    this.version = version;
    this.useDiscovery = discovery;
    this.ls = localsend ? new LocalSend(this, { dataDir, ...localsend }) : null;
    this.share = new Share(this);
    this.phoneDir = phoneDir;
    this.settingsStore = new JsonStore(path.join(dataDir, 'settings.json'), {});
    this.devicesStore = new JsonStore(path.join(dataDir, 'devices.json'), []);
    this.historyStore = new JsonStore(path.join(dataDir, 'history.json'), []);
    const s = this.settingsStore.data;
    if (!s.deviceId) s.deviceId = rid(6);
    if (!s.deviceName) s.deviceName = deviceName || os.hostname();
    if (!s.downloadDir) s.downloadDir = downloadsDir;
    if (!s.language) s.language = 'auto';
    if (!s.theme) s.theme = 'system';
    for (const k of ['notifications', 'saveHistory', 'chatAutoAccept', 'autoUpdate']) if (typeof s[k] !== 'boolean') s[k] = true;
    if (typeof s.updateUrl !== 'string') s.updateUrl = '';
    if (!s.updateDefaultApplied) { if (!s.updateUrl) s.updateUrl = DEFAULT_UPDATE_URL; s.updateDefaultApplied = true; }
    for (const k of ['autoAcceptTrusted', 'launchAtStartup', 'onboarded']) if (typeof s[k] !== 'boolean') s[k] = false;
    normalizeLsSettings(s);
    this.settingsStore.save();
    fs.mkdirSync(s.downloadDir, { recursive: true });

    this.transfers = new Map();
    this.offers = new Map();
    this.pairRequests = new Map();
    this.outbox = [];
    this.chatStore = new JsonStore(path.join(dataDir, 'chat.json'), []);
    this.sse = new Map();
    this.peers = new Map();
    this.log = [];
    this.attempts = new Map();
    this.port = null;
    this.code = null;
    this.codeExpires = 0;
    this._changeTimer = null;
  }

  get settings() { return this.settingsStore.data; }
  get devices() { return this.devicesStore.data; }

  // ---------- lifecycle ----------
  async start(preferredPort = DEFAULT_PORT) {
    this.server = http.createServer((req, res) => {
      this.route(req, res).catch((e) => {
        this.logError(`HTTP ${req.method} ${req.url}: ${e.message}`);
        if (!res.headersSent) json(res, 500, { error: 'server error' });
        else res.destroy();
      });
    });
    this.server.requestTimeout = 0;
    this.server.headersTimeout = 30000;
    this.server.keepAliveTimeout = 5000;
    let port = preferredPort;
    for (let i = 0; ; i++) {
      try {
        await new Promise((resolve, reject) => {
          this.server.once('error', reject);
          this.server.listen(port, '0.0.0.0', () => { this.server.off('error', reject); resolve(); });
        });
        break;
      } catch (e) {
        if (e.code !== 'EADDRINUSE' || i >= 10 || preferredPort === 0) throw e;
        port++;
      }
    }
    this.port = this.server.address().port;
    this.rotateCode();
    this.codeTimer = setInterval(() => { if (Date.now() > this.codeExpires) this.rotateCode(); }, 15000);
    if (this.useDiscovery) this.startDiscovery();
    if (this.ls) {
      // LocalSend compatibility is optional: LocalFlow keeps working if it cannot start.
      try { await this.ls.start(); } catch (e) { this.logError(`LocalSend unavailable: ${e.message}`); this.ls = null; }
    }
  }

  async stop() {
    clearInterval(this.codeTimer);
    this.stopDiscovery();
    await this.ls?.stop().catch(() => {});
    for (const t of this.transfers.values()) if (t.status === 'active') t.abort?.();
    await new Promise((r) => { this.server.close(() => r()); this.server.closeAllConnections?.(); });
  }

  // ---------- helpers ----------
  logError(msg) {
    this.log.unshift({ time: Date.now(), msg });
    this.log.length = Math.min(this.log.length, MAX_LOG);
    this.change();
  }

  change() {
    if (this._changeTimer) return;
    this._changeTimer = setTimeout(() => { this._changeTimer = null; this.emit('change'); }, 150);
    this._changeTimer.unref();
  }

  rotateCode() {
    this.code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
    this.codeExpires = Date.now() + CODE_TTL_MS;
    this.change();
  }

  setSettings(patch) {
    const allowed = ['deviceName', 'downloadDir', 'language', 'theme', 'autoAcceptTrusted', 'notifications', 'launchAtStartup', 'saveHistory', 'onboarded', 'chatAutoAccept', 'updateUrl', 'autoUpdate', 'lsPin', 'lsQuickSave', 'lsFavorites', 'lsChecksums'];
    const s = this.settings;
    for (const k of allowed) if (k in patch) s[k] = patch[k];
    normalizeLsSettings(s);
    if (typeof s.deviceName !== 'string' || !s.deviceName.trim()) s.deviceName = os.hostname();
    s.deviceName = s.deviceName.trim().slice(0, 40);
    fs.mkdirSync(s.downloadDir, { recursive: true });
    this.settingsStore.save();
    if ('deviceName' in patch && this.useDiscovery) { this.stopDiscovery(); this.startDiscovery(); }
    this.change();
  }

  // ---------- transfers ----------
  newTransfer(props) {
    const t = Object.assign({
      id: rid(6), direction: 'in', name: '', size: 0, done: 0, status: 'active', peerName: '',
      startedAt: Date.now(), speed: 0, eta: null, error: null, savedPath: null,
    }, props);
    Object.defineProperty(t, 'abort', { value: null, writable: true, enumerable: false });
    Object.defineProperty(t, 'retryFn', { value: null, writable: true, enumerable: false });
    Object.defineProperty(t, '_tick', { value: { at: Date.now(), bytes: 0 }, writable: true, enumerable: false });
    this.transfers.set(t.id, t);
    if (this.transfers.size > 300) {
      for (const [id, x] of this.transfers) {
        if (!['active', 'queued', 'waiting', 'interrupted'].includes(x.status)) { this.transfers.delete(id); if (this.transfers.size <= 250) break; }
      }
    }
    this.change();
    return t;
  }

  progress(t, bytes) {
    t.done += bytes;
    const now = Date.now();
    const dt = now - t._tick.at;
    if (dt >= 500) {
      const inst = ((t.done - t._tick.bytes) / dt) * 1000;
      t.speed = t.speed ? t.speed * 0.6 + inst * 0.4 : inst;
      t.eta = t.speed > 1 ? Math.max(0, (t.size - t.done) / t.speed) : null;
      t._tick = { at: now, bytes: t.done };
    }
    this.change();
  }

  finish(t, status, error) {
    if (t.status === 'done' || t.status === 'canceled') return;
    t.status = status;
    t.error = error || null;
    t.speed = 0;
    t.eta = null;
    t.endedAt = Date.now();
    if (status === 'done') t.done = t.size;
    if (status === 'error') this.logError(`${t.name}: ${error}`);
    if (this.settings.saveHistory) {
      const h = this.historyStore.data;
      h.unshift({ id: t.id, name: t.name, size: t.size, direction: t.direction, status, peerName: t.peerName, time: t.endedAt, error: t.error, savedPath: t.savedPath });
      h.length = Math.min(h.length, MAX_HISTORY);
      this.historyStore.save();
    }
    this.emit('notify', { type: status, transfer: { ...t } });
    this.change();
  }

  cancel(id) {
    const t = this.transfers.get(id);
    if (!t) return;
    t.userCanceled = true;
    if (t.status === 'active' || t.status === 'interrupted') { t.abort?.(); }
    if (['queued', 'waiting', 'active', 'interrupted'].includes(t.status)) {
      t.status = 'queued';
      this.finish(t, 'canceled');
    }
  }

  retry(id) {
    const t = this.transfers.get(id);
    if (!t || !t.retryFn || !['error', 'canceled'].includes(t.status)) return false;
    t.status = 'queued';
    t.done = 0;
    t.error = null;
    t.userCanceled = false;
    t.startedAt = Date.now();
    this.change();
    t.retryFn();
    return true;
  }

  clearFinished() {
    for (const [id, t] of this.transfers) if (!['active', 'queued', 'waiting', 'interrupted'].includes(t.status)) this.transfers.delete(id);
    this.change();
  }

  clearHistory() {
    this.historyStore.data = [];
    this.historyStore.save();
    this.log = [];
    this.change();
  }

  // ---------- pairing ----------
  resolvePair(id, approve) {
    const r = this.pairRequests.get(id);
    if (!r || r.status !== 'pending') return;
    if (!approve) { r.status = 'denied'; this.change(); return; }
    const dev = { id: rid(6), name: r.name, kind: r.kind, role: 'client', token: rid(24), address: r.address, createdAt: Date.now(), lastSeen: Date.now() };
    this.devices.push(dev);
    this.devicesStore.save();
    r.status = 'approved';
    r.token = dev.token;
    r.deviceId = dev.id;
    this.rotateCode();
    this.change();
  }

  removeDevice(id) {
    this.devicesStore.data = this.devices.filter((d) => d.id !== id);
    this.outbox = this.outbox.filter((o) => o.deviceId !== id);
    this.chatStore.data = this.chatStore.data.filter((m) => m.deviceId !== id);
    this.chatStore.save();
    this.devicesStore.save();
    this.change();
  }

  renameDevice(id, name) {
    const d = this.devices.find((x) => x.id === id);
    if (d && String(name).trim()) { d.name = String(name).trim().slice(0, 40); this.devicesStore.save(); this.change(); }
  }

  auth(req, url) {
    const token = req.headers['x-lf-token'] || url.searchParams.get('token');
    if (!token) return null;
    const d = this.devices.find((x) => x.role === 'client' && sameToken(x.token, token));
    if (d) { d.lastSeen = Date.now(); d.address = req.socket.remoteAddress?.replace('::ffff:', ''); }
    return d || null;
  }

  // ---------- offers ----------
  // fileIds (LocalSend offers only): accept just these files; an empty choice declines.
  resolveOffer(id, accept, fileIds) {
    const o = this.offers.get(id);
    if (!o || o.status !== 'pending') return;
    if (accept && o.external && Array.isArray(fileIds)) {
      const ids = new Set(o.files.map((f) => f.id));
      o.selected = fileIds.filter((x) => ids.has(x));
      if (!o.selected.length) accept = false;
    }
    o.status = accept ? 'accepted' : 'denied';
    this.change();
  }

  // An offer from a sender outside LocalFlow pairing (LocalSend). Only LocalSend's own
  // quick-save setting (decided by the caller) skips the prompt.
  addExternalOffer({ deviceName, files, total, accepted = false }) {
    const o = { id: rid(8), deviceId: null, deviceName, files, total, external: true, status: accepted ? 'accepted' : 'pending', createdAt: Date.now() };
    this.offers.set(o.id, o);
    setTimeout(() => this.offers.delete(o.id), 3 * PENDING_TTL_MS).unref();
    if (!accepted) this.emit('attention', { type: 'offer', offer: o });
    this.change();
    return o;
  }

  // ---------- outbox (PC -> phone) ----------
  async queueFiles(deviceId, paths) {
    const files = await expandPaths(paths);
    for (const f of files) this.outbox.push({ id: rid(6), deviceId, name: f.name, size: f.size, path: f.path, addedAt: Date.now() });
    this.change();
    return files.length;
  }

  removeOutbox(id) {
    this.outbox = this.outbox.filter((o) => o.id !== id);
    this.change();
  }

  // ---------- HTTP routing ----------
  async route(req, res) {
    const url = new URL(req.url, 'http://x');
    const p = url.pathname;
    const method = req.method;

    if (method === 'GET' && (p === '/' || p === '/index.html')) return this.servePhone(res);
    if (method === 'GET' && p === '/manifest.webmanifest') {
      const body = Buffer.from(JSON.stringify({
        name: 'LocalFlow', short_name: 'LocalFlow', description: 'Your Files. Your Devices. No Internet.',
        start_url: '/', scope: '/', display: 'standalone', background_color: '#0a1020', theme_color: '#0b1226',
        icons: [{ src: '/icon-192.png', sizes: '192x192', type: 'image/png' }, { src: '/icon-512.png', sizes: '512x512', type: 'image/png' }],
      }));
      res.writeHead(200, { 'Content-Type': 'application/manifest+json', 'Content-Length': body.length });
      return res.end(body);
    }
    if (method === 'GET' && PHONE_ASSETS.has(p)) {
      return fs.readFile(path.join(this.phoneDir, p.slice(1)), (err, data) => {
        if (err) return json(res, 404, { error: 'not found' });
        res.writeHead(200, { 'Content-Type': 'image/png', 'Content-Length': data.length, 'Cache-Control': 'public, max-age=3600' });
        res.end(data);
      });
    }
    if (method === 'GET' && p === '/api/hello') {
      return json(res, 200, { app: 'localflow', id: this.settings.deviceId, name: this.settings.deviceName, version: this.version });
    }
    if (p.startsWith('/share/') && await this.share.route(req, res, url)) return;
    if (method === 'POST' && p === '/api/pair/request') return this.handlePairRequest(req, res);
    if (method === 'GET' && p === '/api/pair/status') {
      const r = this.pairRequests.get(url.searchParams.get('id'));
      if (!r) return json(res, 404, { error: 'unknown request' });
      const body = { status: r.status, name: this.settings.deviceName, id: this.settings.deviceId };
      if (r.status === 'approved') { body.token = r.token; body.deviceId = r.deviceId; }
      return json(res, 200, body);
    }

    const dev = this.auth(req, url);
    if (!dev) return json(res, 401, { error: 'unauthorized' });

    if (method === 'GET' && p === '/api/me') return json(res, 200, { ok: true, name: this.settings.deviceName, you: dev.name });
    if (method === 'POST' && p === '/api/offer') return this.handleOffer(req, res, dev);
    if (method === 'GET' && p === '/api/offer/status') {
      const o = this.offers.get(url.searchParams.get('id'));
      if (!o || o.deviceId !== dev.id) return json(res, 404, { error: 'unknown offer' });
      return json(res, 200, { status: o.status });
    }
    if (method === 'GET' && p === '/api/upload/status') {
      const o = this.offers.get(url.searchParams.get('offer'));
      if (!o || o.deviceId !== dev.id) return json(res, 404, { error: 'unknown offer' });
      const e = o.files.find((f) => f.name === url.searchParams.get('name') && !f.done && f.part);
      let received = 0;
      try { if (e) received = fs.statSync(e.part).size; } catch { /* no partial file */ }
      return json(res, 200, { received });
    }
    if (method === 'POST' && p === '/api/upload') return this.handleUpload(req, res, url, dev);
    if (method === 'GET' && p === '/api/outbox') {
      return json(res, 200, { files: this.outbox.filter((o) => o.deviceId === dev.id).map(({ id, name, size }) => ({ id, name, size })) });
    }
    if (p.startsWith('/api/chat/') && (method === 'GET')) return this.handleChat(req, res, url, dev, p);
    if (method === 'POST' && p === '/api/chat/send') {
      const body = await readJson(req);
      const text = String(body.text || '').trim().slice(0, 20000);
      if (!text) return json(res, 400, { error: 'empty message' });
      const m = this.addChat({ deviceId: dev.id, from: 'phone', kind: 'text', text });
      return json(res, 200, this.publicChat(m));
    }
    if (method === 'POST' && p === '/api/outbox/ack') {
      // the phone saved a file it previewed in the page: record it as sent and take it off the queue
      const body = await readJson(req);
      const item = this.outbox.find((o) => o.id === body.id && o.deviceId === dev.id);
      if (!item) return json(res, 404, { error: 'file not found' });
      const t = this.newTransfer({ direction: 'out', name: path.basename(item.name), size: item.size, peerName: dev.name });
      this.finish(t, 'done');
      this.removeOutbox(item.id);
      return json(res, 200, { ok: true });
    }
    if (method === 'GET' && p.startsWith('/api/download/')) return this.handleDownload(req, res, url, dev, p.slice('/api/download/'.length));
    json(res, 404, { error: 'not found' });
  }

  servePhone(res) {
    fs.readFile(path.join(this.phoneDir, 'phone.html'), (err, data) => {
      if (err) return json(res, 500, { error: 'phone client missing' });
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Content-Length': data.length, 'Cache-Control': 'no-store' });
      res.end(data);
    });
  }

  async handlePairRequest(req, res) {
    const ip = req.socket.remoteAddress?.replace('::ffff:', '') || '?';
    const att = this.attempts.get(ip) || { count: 0, until: 0 };
    if (att.until > Date.now()) return json(res, 429, { error: 'too many attempts' });
    const body = await readJson(req);
    if (String(body.code) !== this.code || Date.now() > this.codeExpires) {
      att.count++;
      if (att.count >= 5) { att.count = 0; att.until = Date.now() + 60000; }
      this.attempts.set(ip, att);
      return json(res, 403, { error: 'wrong or expired code' });
    }
    this.attempts.delete(ip);
    const r = {
      id: rid(8), name: String(body.name || 'Device').slice(0, 40), kind: body.kind === 'desktop' ? 'desktop' : 'phone',
      address: ip, status: 'pending', createdAt: Date.now(),
    };
    this.pairRequests.set(r.id, r);
    setTimeout(() => { if (r.status === 'pending') { r.status = 'expired'; this.change(); } }, PENDING_TTL_MS).unref();
    setTimeout(() => this.pairRequests.delete(r.id), PENDING_TTL_MS * 3).unref();
    this.emit('attention', { type: 'pair', request: r });
    this.change();
    json(res, 200, { requestId: r.id });
  }

  async handleOffer(req, res, dev) {
    const body = await readJson(req);
    const files = (Array.isArray(body.files) ? body.files : []).slice(0, 5000)
      .map((f) => ({ name: String(f.name || 'file'), size: Number(f.size) || 0, used: false }));
    if (!files.length) return json(res, 400, { error: 'no files' });
    const total = files.reduce((a, f) => a + f.size, 0);
    try {
      const st = await fs.promises.statfs(this.settings.downloadDir);
      if (st.bavail * st.bsize < total) return json(res, 507, { error: 'not enough disk space' });
    } catch { /* free space unknown: continue */ }
    const o = {
      id: rid(8), deviceId: dev.id, deviceName: dev.name, files, total, chat: !!body.chat,
      status: this.settings.autoAcceptTrusted || (body.chat && this.settings.chatAutoAccept) ? 'accepted' : 'pending', createdAt: Date.now(),
    };
    this.offers.set(o.id, o);
    setTimeout(() => { if (o.status === 'pending') { o.status = 'expired'; this.change(); } }, PENDING_TTL_MS).unref();
    setTimeout(() => this.offers.delete(o.id), 6 * 3600 * 1000).unref();
    if (o.status === 'pending') this.emit('attention', { type: 'offer', offer: o });
    this.change();
    json(res, 200, { offerId: o.id, status: o.status });
  }

  handleUpload(req, res, url, dev) {
    const offer = this.offers.get(url.searchParams.get('offer'));
    const name = url.searchParams.get('name') || '';
    const offset = Math.max(0, Number(url.searchParams.get('offset')) || 0);
    const len = Number(req.headers['content-length']);
    if (!offer || offer.deviceId !== dev.id || offer.status !== 'accepted') { req.resume(); return json(res, 403, { error: 'offer not accepted' }); }
    const entry = offer.files.find((f) => !f.used && !f.done && f.name === name && f.size === offset + len);
    if (!entry) { req.resume(); return json(res, 400, { error: 'file does not match the accepted offer' }); }
    if (offset > 0) {
      let have = -1;
      try { have = fs.statSync(entry.part).size; } catch { /* no partial file */ }
      if (!entry.part || have !== offset) { req.resume(); return json(res, 409, { error: 'offset mismatch', received: Math.max(0, have) }); }
    } else {
      if (!entry.finalPath) entry.finalPath = uniquePath(offer.chat ? path.join(this.settings.downloadDir, 'Chat') : this.settings.downloadDir, safeRel(name));
      entry.part = entry.finalPath + '.part';
    }
    const { finalPath, part } = entry;
    entry.used = true;
    clearTimeout(entry.timer);
    let t = entry.transfer;
    if (t && t.status === 'interrupted') {
      t.status = 'active'; t.error = null;
    } else {
      t = entry.transfer = this.newTransfer({ direction: 'in', name: path.basename(finalPath), size: entry.size, peerName: dev.name });
    }
    t.done = offset;
    t._tick = { at: Date.now(), bytes: offset };
    const out = fs.createWriteStream(part, { flags: offset > 0 ? 'a' : 'w' });
    t.abort = () => req.destroy();
    req.on('data', (c) => this.progress(t, c.length));
    pipeline(req, out, (err) => {
      if (err) {
        entry.used = false;
        let have = 0;
        try { have = fs.statSync(part).size; } catch { /* nothing written */ }
        if (!t.userCanceled && have > 0) {
          // keep the partial file so the sender can resume where it stopped
          t.status = 'interrupted'; t.speed = 0; t.eta = null; t.done = have;
          t.abort = () => { clearTimeout(entry.timer); fs.unlink(part, () => {}); entry.part = null; entry.finalPath = null; entry.transfer = null; };
          entry.timer = setTimeout(() => { if (t.status === 'interrupted') { t.abort(); this.finish(t, 'error', 'Connection lost'); } }, RESUME_WINDOW_MS);
          entry.timer.unref();
          this.change();
        } else {
          fs.unlink(part, () => {});
          entry.part = null; entry.finalPath = null; entry.transfer = null;
          this.finish(t, t.userCanceled ? 'canceled' : 'error', t.userCanceled ? null : 'Connection lost');
        }
        if (!res.destroyed && !res.headersSent) json(res, 500, { error: 'upload failed', received: have });
        return;
      }
      fs.rename(part, finalPath, (e) => {
        if (e) { this.finish(t, 'error', e.message); return json(res, 500, { error: 'could not save file' }); }
        entry.done = true; entry.part = null;
        t.savedPath = finalPath;
        this.finish(t, 'done');
        if (offer.chat) this.addChat({ deviceId: dev.id, from: 'phone', kind: 'file', file: { name: path.basename(finalPath), size: entry.size, path: finalPath } });
        json(res, 200, { saved: path.basename(finalPath) });
      });
    });
  }

  // Sets up a (possibly ranged) file response. Returns {stream, status}, or null when it already answered.
  openFile(req, res, fullPath, name, st, inline) {
    let start = 0;
    let end = st.size - 1;
    let status = 200;
    const m = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || '');
    if (m && (m[1] || m[2])) {
      if (m[1]) { start = Number(m[1]); if (m[2]) end = Math.min(end, Number(m[2])); } else { start = Math.max(0, st.size - Number(m[2])); }
      if (start > end || start >= st.size) { res.writeHead(416, { 'Content-Range': `bytes */${st.size}` }); res.end(); return null; }
      status = 206;
    }
    const ext = path.extname(name).toLowerCase();
    const headers = {
      'Content-Type': MIME[ext] || 'application/octet-stream',
      'Content-Length': st.size === 0 ? 0 : end - start + 1,
      'Accept-Ranges': 'bytes',
      'Content-Disposition': `${inline ? 'inline' : 'attachment'}; filename*=UTF-8''${encodeURIComponent(path.basename(name))}`,
    };
    if (status === 206) headers['Content-Range'] = `bytes ${start}-${end}/${st.size}`;
    res.writeHead(status, headers);
    return { stream: fs.createReadStream(fullPath, { start, end }), status };
  }

  handleDownload(req, res, url, dev, id) {
    const item = this.outbox.find((o) => o.id === id && o.deviceId === dev.id);
    if (!item) return json(res, 404, { error: 'file not found' });
    fs.stat(item.path, (err, st) => {
      if (err || !st.isFile()) return json(res, 404, { error: 'file no longer exists on the computer' });
      const inline = url.searchParams.get('inline') === '1';
      const opened = this.openFile(req, res, item.path, item.name, st, inline);
      if (!opened) return;
      const { stream, status } = opened;
      if (inline || status === 206) return pipeline(stream, res, () => {});
      const t = this.newTransfer({ direction: 'out', name: path.basename(item.name), size: st.size, peerName: dev.name });
      t.abort = () => res.destroy();
      stream.on('data', (c) => this.progress(t, c.length));
      pipeline(stream, res, (e) => {
        if (e) return this.finish(t, t.userCanceled ? 'canceled' : 'error', t.userCanceled ? null : 'Connection lost');
        this.finish(t, 'done');
        this.removeOutbox(item.id);
      });
    });
  }

  // ---------- chat ----------
  publicChat(m) {
    return { id: m.id, from: m.from, kind: m.kind, text: m.text, time: m.time, file: m.file ? { name: m.file.name, size: m.file.size } : undefined };
  }

  addChat(m) {
    const msg = { id: rid(6), time: Date.now(), read: m.from === 'pc', ...m };
    const all = this.chatStore.data;
    all.push(msg);
    if (all.length > CHAT_MAX) all.splice(0, all.length - CHAT_MAX);
    this.chatStore.save();
    for (const res of this.sse.get(msg.deviceId) || []) {
      try { res.write(`data: ${JSON.stringify(this.publicChat(msg))}\n\n`); } catch { /* client went away */ }
    }
    if (msg.from === 'phone') this.emit('chat', { message: msg, deviceName: this.devices.find((d) => d.id === msg.deviceId)?.name || '' });
    this.change();
    return msg;
  }

  sendChatText(deviceId, text) {
    const dev = this.devices.find((d) => d.id === deviceId && d.role === 'client');
    if (!dev) throw new Error('Device is not paired');
    text = String(text || '').trim().slice(0, 20000);
    if (!text) throw new Error('Empty message');
    return this.addChat({ deviceId, from: 'pc', kind: 'text', text });
  }

  async sendChatFiles(deviceId, paths) {
    const dev = this.devices.find((d) => d.id === deviceId && d.role === 'client');
    if (!dev) throw new Error('Device is not paired');
    let n = 0;
    for (const p of paths) {
      const st = await fs.promises.stat(p).catch(() => null);
      if (!st || !st.isFile()) continue;
      this.addChat({ deviceId, from: 'pc', kind: 'file', file: { name: path.basename(p), size: st.size, path: p } });
      n++;
    }
    if (!n) throw new Error('No files to send');
    return n;
  }

  deleteChat(id) {
    this.chatStore.data = this.chatStore.data.filter((m) => m.id !== id);
    this.chatStore.save();
    this.change();
  }

  clearChat(deviceId) {
    this.chatStore.data = this.chatStore.data.filter((m) => m.deviceId !== deviceId);
    this.chatStore.save();
    this.change();
  }

  markChatRead(deviceId) {
    let changed = false;
    for (const m of this.chatStore.data) if (m.deviceId === deviceId && !m.read) { m.read = true; changed = true; }
    if (changed) { this.chatStore.save(); this.change(); }
  }

  handleChat(req, res, url, dev, p) {
    if (p === '/api/chat/messages') {
      const since = Number(url.searchParams.get('since')) || 0;
      const list = this.chatStore.data.filter((m) => m.deviceId === dev.id && m.time > since).slice(-300).map((m) => this.publicChat(m));
      return json(res, 200, { messages: list, now: Date.now() });
    }
    if (p === '/api/chat/events') {
      res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store', Connection: 'keep-alive', 'X-Accel-Buffering': 'no' });
      res.write('retry: 2000\n\n');
      const set = this.sse.get(dev.id) || new Set();
      this.sse.set(dev.id, set);
      set.add(res);
      const ping = setInterval(() => { try { res.write(': ping\n\n'); } catch { /* closed */ } }, 20000);
      req.on('close', () => { clearInterval(ping); set.delete(res); });
      return;
    }
    if (p.startsWith('/api/chat/file/')) {
      const m = this.chatStore.data.find((x) => x.id === p.slice('/api/chat/file/'.length) && x.deviceId === dev.id && x.kind === 'file');
      if (!m) return json(res, 404, { error: 'file not found' });
      return fs.stat(m.file.path, (err, st) => {
        if (err || !st.isFile()) return json(res, 404, { error: 'file no longer exists' });
        const opened = this.openFile(req, res, m.file.path, m.file.name, st, url.searchParams.get('inline') === '1');
        if (opened) pipeline(opened.stream, res, () => {});
      });
    }
    json(res, 404, { error: 'not found' });
  }

  // ---------- discovery (mDNS / Bonjour) ----------
  startDiscovery() {
    try {
      const { Bonjour } = require('bonjour-service');
      this.bonjour = new Bonjour();
      this.service = this.bonjour.publish({
        name: `LocalFlow-${this.settings.deviceId}`, type: 'localflow', port: this.port,
        txt: { id: this.settings.deviceId, name: this.settings.deviceName, v: this.version },
      });
      this.browser = this.bonjour.find({ type: 'localflow' });
      const add = (svc) => {
        const id = svc.txt?.id;
        if (!id || id === this.settings.deviceId) return;
        const address = (svc.addresses || []).find((a) => /^\d+\.\d+\.\d+\.\d+$/.test(a));
        if (!address) return;
        this.peers.set(id, { id, name: svc.txt.name || svc.name, address, port: svc.port, source: 'mdns' });
        this.change();
      };
      this.browser.on('up', add);
      this.browser.on('down', (svc) => { if (svc.txt?.id && this.peers.get(svc.txt.id)?.source === 'mdns') { this.peers.delete(svc.txt.id); this.change(); } });
    } catch (e) {
      this.logError(`Discovery unavailable: ${e.message}`);
    }
  }

  stopDiscovery() {
    try { this.browser?.stop(); this.service?.stop?.(); this.bonjour?.unpublishAll?.(() => this.bonjour?.destroy()); } catch { /* ignore */ }
    this.peers.clear();
  }

  // ---------- desktop peers (client side) ----------
  peerRequest(addr, port, method, urlPath, body, token) {
    return new Promise((resolve, reject) => {
      const data = body ? Buffer.from(JSON.stringify(body)) : null;
      const req = http.request({
        host: addr, port, path: urlPath, method, timeout: 8000,
        headers: Object.assign({}, token ? { 'x-lf-token': token } : {}, data ? { 'Content-Type': 'application/json', 'Content-Length': data.length } : {}),
      }, (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          let parsed = {};
          try { parsed = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}'); } catch { /* ignore */ }
          resolve({ status: res.statusCode, body: parsed });
        });
      });
      req.on('timeout', () => req.destroy(new Error('Timed out')));
      req.on('error', reject);
      if (data) req.write(data);
      req.end();
    });
  }

  async hello(address, port) {
    const r = await this.peerRequest(address, port, 'GET', '/api/hello');
    if (r.status !== 200 || r.body.app !== 'localflow') throw new Error('Not a LocalFlow device');
    return r.body;
  }

  // Pair with another LocalFlow desktop using the 6-digit code it shows. Resolves once the other side approves.
  async pairWithPeer(address, port, code) {
    const info = await this.hello(address, port);
    const r = await this.peerRequest(address, port, 'POST', '/api/pair/request', { code, name: this.settings.deviceName, kind: 'desktop' });
    if (r.status === 403) throw new Error('Wrong or expired code');
    if (r.status === 429) throw new Error('Too many attempts. Try again in a minute.');
    if (r.status !== 200) throw new Error('Pairing failed');
    const deadline = Date.now() + PENDING_TTL_MS;
    while (Date.now() < deadline) {
      await new Promise((x) => setTimeout(x, 700));
      const s = await this.peerRequest(address, port, 'GET', `/api/pair/status?id=${r.body.requestId}`);
      if (s.body.status === 'approved') {
        this.devices.splice(0, this.devices.length, ...this.devices.filter((d) => d.id !== info.id));
        this.devices.push({ id: info.id, name: info.name, kind: 'desktop', role: 'peer', token: s.body.token, address, port, createdAt: Date.now(), lastSeen: Date.now() });
        this.devicesStore.save();
        this.change();
        return info;
      }
      if (s.body.status === 'denied') throw new Error('The other device declined');
      if (s.body.status === 'expired') break;
    }
    throw new Error('No response from the other device');
  }

  async sendToPeer(deviceId, paths) {
    const dev = this.devices.find((d) => d.id === deviceId && d.role === 'peer');
    if (!dev) throw new Error('Device is not paired');
    const files = await expandPaths(paths);
    if (!files.length) throw new Error('No files to send');
    const items = files.map((file) => ({ file, t: this.newTransfer({ direction: 'out', name: file.name, size: file.size, peerName: dev.name, status: 'queued' }) }));
    for (const it of items) it.t.retryFn = () => this.runBatch(dev, [it]);
    this.runBatch(dev, items);
    return items.length;
  }

  async runBatch(dev, items) {
    const live = () => items.filter((i) => i.t.status === 'queued' || i.t.status === 'waiting');
    const failAll = (msg) => live().forEach((i) => this.finish(i.t, 'error', msg));
    try {
      const addr = this.peers.get(dev.id)?.address || dev.address;
      const port = this.peers.get(dev.id)?.port || dev.port;
      live().forEach((i) => { i.t.status = 'waiting'; });
      this.change();
      const o = await this.peerRequest(addr, port, 'POST', '/api/offer', { files: items.map((i) => ({ name: i.file.name, size: i.file.size })) }, dev.token);
      if (o.status === 401) return failAll('This device no longer trusts you. Pair again.');
      if (o.status === 507) return failAll('Not enough disk space on the other device');
      if (o.status !== 200) return failAll('The other device rejected the request');
      let status = o.body.status;
      const deadline = Date.now() + PENDING_TTL_MS;
      while (status === 'pending' && Date.now() < deadline && live().length) {
        await new Promise((x) => setTimeout(x, 700));
        status = (await this.peerRequest(addr, port, 'GET', `/api/offer/status?id=${o.body.offerId}`, null, dev.token)).body.status;
      }
      if (status !== 'accepted') return failAll(status === 'denied' ? 'The other device declined the files' : 'No response from the other device');
      for (const it of items) {
        if (it.t.status !== 'waiting') continue;
        await this.uploadOne(addr, port, dev, o.body.offerId, it);
      }
    } catch (e) {
      failAll(e.code === 'ECONNREFUSED' || e.code === 'EHOSTUNREACH' || e.code === 'ETIMEDOUT' ? 'Cannot reach the other device' : e.message);
    }
  }

  sendChunk(addr, port, dev, offerId, file, t, offset) {
    return new Promise((resolve) => {
      t.done = offset;
      t._tick = { at: Date.now(), bytes: offset };
      const stream = fs.createReadStream(file.path, { start: offset });
      const req = http.request({
        host: addr, port, method: 'POST',
        path: `/api/upload?offer=${encodeURIComponent(offerId)}&name=${encodeURIComponent(file.name)}&offset=${offset}`,
        headers: { 'x-lf-token': dev.token, 'Content-Length': file.size - offset, 'Content-Type': 'application/octet-stream' },
      }, (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          let body = {};
          try { body = JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}'); } catch { /* ignore */ }
          resolve({ ok: res.statusCode === 200, status: res.statusCode, body });
        });
      });
      t.abort = () => { stream.destroy(); req.destroy(); };
      stream.on('data', (c) => this.progress(t, c.length));
      req.on('error', () => resolve({ ok: false, netError: true }));
      stream.on('error', (e) => { req.destroy(); resolve({ ok: false, fatal: true, error: e.message }); });
      stream.pipe(req);
    });
  }

  // Sends one file; if the connection drops, asks the receiver how much it kept and continues from there.
  async uploadOne(addr, port, dev, offerId, { file, t }) {
    t.status = 'active';
    t.startedAt = Date.now();
    let offset = 0;
    for (let attempt = 0; attempt < 6; attempt++) {
      if (t.status !== 'active') return;
      const r = await this.sendChunk(addr, port, dev, offerId, file, t, offset);
      if (t.status !== 'active') return;
      if (r.ok) return this.finish(t, 'done');
      if (r.fatal) return this.finish(t, 'error', r.error);
      if (r.status === 409) { offset = r.body.received || 0; continue; }
      if (r.status && r.status !== 500) return this.finish(t, 'error', `Rejected (${r.status})`);
      await sleep(1500);
      try {
        const s = await this.peerRequest(addr, port, 'GET', `/api/upload/status?offer=${encodeURIComponent(offerId)}&name=${encodeURIComponent(file.name)}`, null, dev.token);
        if (s.status === 200) offset = s.body.received || 0;
      } catch { /* receiver still unreachable: retry from the same offset */ }
    }
    this.finish(t, 'error', 'Connection lost');
  }

  removePeerManual(id) { this.peers.delete(id); this.change(); }

  async addManualPeer(address, port = DEFAULT_PORT) {
    const info = await this.hello(address, Number(port));
    if (info.id === this.settings.deviceId) throw new Error('That is this computer');
    this.peers.set(info.id, { id: info.id, name: info.name, address, port: Number(port), source: 'manual' });
    this.change();
    return info;
  }

  // ---------- snapshot for the UI ----------
  snapshot() {
    const now = Date.now();
    return {
      version: this.version,
      port: this.port,
      code: this.code,
      codeExpiresIn: Math.max(0, this.codeExpires - now),
      addresses: lanAddresses(),
      share: this.share.snapshot(),
      settings: { ...this.settings },
      devices: this.devices.map(({ token, ...d }) => ({ ...d, online: d.role === 'client' ? now - (d.lastSeen || 0) < 30000 : this.peers.has(d.id) })),
      peers: [...this.peers.values()],
      transfers: [...this.transfers.values()].sort((a, b) => b.startedAt - a.startedAt).map((t) => ({ ...t, canRetry: !!t.retryFn })),
      history: this.historyStore.data.slice(0, 200),
      log: this.log.slice(0, 100),
      outbox: this.outbox.map(({ path: _p, ...o }) => o),
      pairRequests: [...this.pairRequests.values()].filter((r) => r.status === 'pending').map(({ token, ...r }) => r),
      chat: this.chatStore.data.filter((m) => this.devices.some((d) => d.id === m.deviceId)).slice(-600),
      chatUnread: this.chatStore.data.reduce((acc, m) => { if (m.from === 'phone' && !m.read) acc[m.deviceId] = (acc[m.deviceId] || 0) + 1; return acc; }, {}),
      offers: [...this.offers.values()].filter((o) => o.status === 'pending').map((o) => ({ id: o.id, deviceName: o.deviceName, total: o.total, count: o.files.length, names: o.files.slice(0, 4).map((f) => f.name), files: o.external ? o.files.slice(0, 500).map(({ id, name, size }) => ({ id, name, size })) : undefined })),
      localsend: this.ls ? this.ls.snapshot() : null,
    };
  }
}

module.exports = { Engine, safeRel, safeSegment, uniquePath, expandPaths, lanAddresses, DEFAULT_PORT };
