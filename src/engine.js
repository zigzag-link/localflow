'use strict';
// LocalFlow engine: local HTTP transfer server, pairing, offers, transfers, mDNS discovery.
// No Electron imports here so it can be tested with plain Node.
const http = require('http');
const net = require('net');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { pipeline, Readable } = require('stream');
const { EventEmitter } = require('events');
const { LocalSend } = require('./localsend');
const { Share } = require('./share');
const { planZip, zipChunks } = require('./zip');

const DEFAULT_PORT = 53318;
const MAX_HISTORY = 500;
const MAX_LOG = 200;
const CODE_TTL_MS = 5 * 60 * 1000;
const PENDING_TTL_MS = 2 * 60 * 1000;
const RESUME_WINDOW_MS = 10 * 60 * 1000;
const CHAT_MAX = 2000;
const DEFAULT_UPDATE_URL = 'zigzag-link/localflow';
const PHONE_ASSETS = new Set(['/apple-touch-icon.png', '/icon-192.png', '/icon-512.png']);
const MAX_NEARBY = 300;
const SEARCH_MS = 3000;
const MAX_ANSWER = 1024 * 1024; // what another device may answer to a question
const isId = (v) => typeof v === 'string' && /^[0-9a-f]{12}$/.test(v); // every version makes its id with rid(6)
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const MIME = {
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif',
  '.webp': 'image/webp', '.heic': 'image/heic', '.mp4': 'video/mp4', '.mov': 'video/quicktime',
  '.m4v': 'video/x-m4v', '.pdf': 'application/pdf', '.txt': 'text/plain; charset=utf-8',
  '.mp3': 'audio/mpeg', '.m4a': 'audio/mp4', '.aac': 'audio/aac', '.wav': 'audio/wav',
  '.aif': 'audio/aiff', '.aiff': 'audio/aiff', '.flac': 'audio/flac', '.caf': 'audio/x-caf',
};

const rid = (n = 8) => crypto.randomBytes(n).toString('hex');

// Invisible characters that turn the reading direction around: they make photo_exe.jpg out of a program.
// The marks that Arabic names use (U+200E, U+200F) stay.
const plainName = (s) => String(s).replace(/[\u202a-\u202e\u2066-\u2069]/g, '');

// Files of these kinds can run something when they are opened.
const RUNS = /\.(exe|msi|msp|msu|msix|msixbundle|appx|appxbundle|appinstaller|appref-ms|diagcab|xbap|bat|cmd|com|scr|pif|cpl|dll|ps1|vbs|vbe|js|jse|wsf|wsh|hta|lnk|url|reg|jar|chm|iso|img|vhdx?|docm|dotm|doc|dot|xlsm|xlsb|xltm|xlam|xla|xll|xls|xlt|pptm|ppsm|potm|ppam|ppt|pps|pot|ppa|msc|application|settingcontent-ms|jnlp|scf|ps1xml)$/i;
// Tells Windows that the file came from another device, so that it warns before running it.
function markReceived(file, always) {
  if (process.platform !== 'win32' || !(always || RUNS.test(file))) return;
  try { fs.writeFileSync(`${file}:Zone.Identifier`, '[ZoneTransfer]\r\nZoneId=3\r\n'); } catch { /* the drive has no such marks (FAT, network) */ }
}

// The answer of another device as text, cut off when it does not end.
function readAnswer(res, done, max = MAX_ANSWER) {
  const chunks = [];
  let size = 0;
  res.on('data', (c) => { size += c.length; if (size > max) res.destroy(new Error('The answer is too long')); else chunks.push(c); });
  res.on('error', (e) => done(e));
  res.on('end', () => done(null, Buffer.concat(chunks).toString('utf8')));
}

function safeSegment(s) {
  s = plainName(s).replace(/[<>:"/\\|?*\x00-\x1f]/g, '_').replace(/[. ]+$/, '').trim();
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
  // A link to a folder somewhere else is not followed: what another device sends stays in the receive folder.
  const leaves = parts.slice(0, -1).some((_, i) => fs.lstatSync(path.join(dir, ...parts.slice(0, i + 1)), { throwIfNoEntry: false })?.isSymbolicLink());
  const folder = leaves ? dir : path.join(dir, ...parts.slice(0, -1));
  fs.mkdirSync(folder, { recursive: true });
  const last = parts[parts.length - 1];
  const ext = path.extname(last);
  const base = last.slice(0, last.length - ext.length);
  // The empty "<name>.part" is created here and now, so two files with the same name arriving at
  // the same moment can never be given the same path. The caller writes into it or deletes it.
  let p = path.join(folder, last);
  for (let n = 1; ; n++) {
    if (!fs.existsSync(p)) {
      try {
        fs.closeSync(fs.openSync(p + '.part', 'wx'));
        // A file of this name can be saved between the check above and this reservation (its own
        // ".part" is renamed away at that instant). Then the name is taken: writing here would replace it.
        if (!fs.existsSync(p)) return p;
        fs.unlinkSync(p + '.part');
      } catch (e) { if (e.code !== 'EEXIST') throw e; }
    }
    p = path.join(folder, `${base} (${n})${ext}`);
  }
}

// The path of a file inside a ZIP: folders kept, a second "b.jpg" in the same place becomes "b (1).jpg".
function zipEntryName(name, used) {
  const parts = safeRel(name);
  const last = parts.pop();
  const ext = path.extname(last);
  const base = last.slice(0, last.length - ext.length);
  for (let n = 0; ; n++) {
    const p = [...parts, n ? `${base} (${n})${ext}` : last].join('/');
    if (!used.has(p.toLowerCase())) { used.add(p.toLowerCase()); return p; }
  }
}

// Listing the network adapters takes several milliseconds on Windows, and the state is rebuilt
// every 150 ms during a transfer, so the list is reused for a few seconds.
let lanCache = { at: 0, list: [] };
function lanAddresses() {
  if (Date.now() - lanCache.at < 5000) return lanCache.list;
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
  lanCache = { at: Date.now(), list: out.sort((a, b) => Number(b.preferred) - Number(a.preferred)) };
  return lanCache.list;
}

async function expandPaths(paths) {
  const files = [];
  async function walk(abs, rel) {
    const st = await fs.promises.stat(abs);
    if (st.isDirectory()) {
      // What Windows does not let us read is left out. The Documents folder has hidden links like that.
      for (const e of await fs.promises.readdir(abs)) await walk(path.join(abs, e), rel + '/' + e).catch(() => {});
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
    this.thumbnailer = null; // async (path) => JPEG Buffer | null, set by the app
    this.sentRecently = new Map(); // id -> { item, until }: saved files the phone may still be playing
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
    // the files waiting for a phone are kept in outbox.json, so they are still there after a restart
    this.outboxStore = new JsonStore(path.join(dataDir, 'outbox.json'), []);
    const waiting = this.outboxStore.data;
    this.outbox = (Array.isArray(waiting) ? waiting : []).filter((o) => o && this.devices.some((d) => d.id === o.deviceId));
    this.chatStore = new JsonStore(path.join(dataDir, 'chat.json'), []);
    this.sse = new Map();
    this.responses = new Map(); // device id -> answers it is still reading
    this.confirmMove = null; // async (device, address): may files for it go to this new address?
    this.peers = new Map();
    this.looking = new Map(); // paired computer -> the search for it that is going on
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
    this.flushHistory(); // before any await: when the app quits it does not wait for stop() to finish
    this.flushOutbox();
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
      // written once a second at most, not once per file: 1000 photos would rewrite it 1000 times
      if (!this._historyTimer) {
        this._historyTimer = setTimeout(() => this.flushHistory(), 1000);
        this._historyTimer.unref();
      }
    }
    this.emit('notify', { type: status, transfer: { ...t } });
    this.change();
  }

  flushHistory() {
    if (!this._historyTimer) return;
    clearTimeout(this._historyTimer);
    this._historyTimer = null;
    this.historyStore.save();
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
    this.clearFinished(); // the window lists them together with the history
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
    // The code is used up: whoever else came with it is not the device in the user's hand.
    for (const other of this.pairRequests.values()) if (other.status === 'pending' && other.code === r.code) other.status = 'denied';
    this.rotateCode();
    this.change();
  }

  removeDevice(id) {
    for (const res of [...(this.responses.get(id) || [])]) res.destroy(); // downloads and the chat connection
    for (const o of this.offers.values()) if (o.deviceId === id) this.cancelOffer(o);
    this.devicesStore.data = this.devices.filter((d) => d.id !== id);
    this.outbox = this.outbox.filter((o) => o.deviceId !== id);
    this.saveOutbox();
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
  // The sender pressed Stop, or was removed: what has arrived stays, a file half way is dropped, nothing
  // more is taken. A file that is just being moved to its own name (saving) has arrived.
  cancelOffer(o) {
    if (o.status !== 'pending' && o.status !== 'accepted') return;
    o.status = 'canceled';
    for (const f of o.files) if (f.transfer && !f.done && !f.saving) this.cancel(f.transfer.id);
    this.change();
  }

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
  // Written to outbox.json a second after a change, not once per file: a phone taking 1000 photos one
  // by one would rewrite it 1000 times. Windows shutting down never runs stop(), so this write, not
  // the one in stop(), is what usually keeps the list.
  saveOutbox() {
    if (this._outboxTimer) return;
    this._outboxTimer = setTimeout(() => this.flushOutbox(), 1000);
    this._outboxTimer.unref();
  }

  flushOutbox() {
    if (!this._outboxTimer) return;
    clearTimeout(this._outboxTimer);
    this._outboxTimer = null;
    this.outboxStore.data = this.outbox;
    this.outboxStore.save();
  }

  async queueFiles(deviceId, paths) {
    const files = await expandPaths(paths);
    if (!files.length) throw new Error('No files to send');
    for (const f of files) this.outbox.push({ id: rid(6), deviceId, name: f.name, size: f.size, path: f.path, addedAt: Date.now() });
    this.saveOutbox();
    this.change();
    return files.length;
  }

  // A file the phone has saved leaves the list at once, but its viewer may still be playing it: the
  // player's own requests (a seek, the next chunk) keep working for a few hours. A file taken off the
  // list on the computer is not kept.
  markSent(item) {
    const now = Date.now();
    for (const [id, r] of this.sentRecently) if (r.until < now) this.sentRecently.delete(id);
    this.sentRecently.set(item.id, { item, until: now + 3 * 60 * 60 * 1000 });
    this.removeOutbox(item.id);
  }

  removeOutbox(id) {
    this.outbox = this.outbox.filter((o) => o.id !== id);
    this.saveOutbox();
    this.change();
  }

  clearOutbox() {
    this.outbox = [];
    this.saveOutbox();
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
    if (method === 'GET') {
      const open = this.responses.get(dev.id) || new Set();
      this.responses.set(dev.id, open.add(res));
      res.on('close', () => { open.delete(res); if (!open.size) this.responses.delete(dev.id); });
    }

    if (method === 'GET' && p === '/api/me') return json(res, 200, { ok: true, name: this.settings.deviceName, you: dev.name });
    if (method === 'POST' && p === '/api/offer') return this.handleOffer(req, res, dev);
    if (method === 'GET' && p === '/api/offer/status') {
      const o = this.offers.get(url.searchParams.get('id'));
      if (!o || o.deviceId !== dev.id) return json(res, 404, { error: 'unknown offer' });
      return json(res, 200, { status: o.status });
    }
    if (method === 'POST' && p === '/api/offer/cancel') {
      const o = this.offers.get((await readJson(req)).id);
      if (!o || o.deviceId !== dev.id) return json(res, 404, { error: 'unknown offer' });
      this.cancelOffer(o);
      await Promise.all(o.files.map((f) => f.over)); // a dropped half still holds its name until it is off the disk
      // saved: the phone's rows that arrived. It may not have heard so yet, and would send them again.
      return json(res, 200, { ok: true, saved: o.files.filter((f) => f.done).map((f) => f.n) });
    }
    if (method === 'GET' && p === '/api/upload/status') {
      const o = this.offers.get(url.searchParams.get('offer'));
      if (!o || o.deviceId !== dev.id) return json(res, 404, { error: 'unknown offer' });
      const named = o.files.filter((f) => f.name === url.searchParams.get('name') && !f.done);
      const e = named.find((f) => f.part);
      let received = 0;
      try { if (e) received = fs.statSync(e.part).size; } catch { /* no partial file */ }
      // canceled: Cancel was pressed here for this file, so the sender does not send it again
      return json(res, 200, { received, canceled: !e && named.some((f) => f.canceled) });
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
      this.markSent(item);
      return json(res, 200, { ok: true });
    }
    if (method === 'GET' && p === '/api/outbox/zip') return this.handleZip(res, dev);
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
    const locked = () => (this.attempts.get(ip)?.until || 0) > Date.now();
    if (locked()) return json(res, 429, { error: 'too many attempts' });
    const body = await readJson(req);
    if (locked()) return json(res, 429, { error: 'too many attempts' }); // others were counted while this one came in
    const att = this.attempts.get(ip) || { count: 0, until: 0 };
    if (String(body.code) !== this.code || Date.now() > this.codeExpires) {
      att.count++;
      if (att.count >= 5) { att.count = 0; att.until = Date.now() + 60000; }
      this.attempts.set(ip, att);
      return json(res, 403, { error: 'wrong or expired code' });
    }
    this.attempts.delete(ip);
    const r = {
      id: rid(8), name: plainName(body.name || 'Device').slice(0, 40), code: this.code, kind: body.kind === 'desktop' ? 'desktop' : 'phone',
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
    const body = await readJson(req, 4 * 1024 * 1024); // up to 5000 names, folders included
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
    const entry = offer.files.find((f) => !f.used && !f.done && !f.canceled && f.name === name && f.size === offset + len);
    // canceled: Cancel was pressed here for this file (a browser may post a cut upload again by itself)
    if (!entry) { req.resume(); return json(res, 400, { error: 'file does not match the accepted offer', canceled: offer.files.some((f) => f.canceled && f.name === name) }); }
    if (offset > 0) {
      let have = -1;
      try { have = fs.statSync(entry.part).size; } catch { /* no partial file */ }
      if (!entry.part || have !== offset) { req.resume(); return json(res, 409, { error: 'offset mismatch', received: Math.max(0, have) }); }
    } else {
      if (!entry.finalPath) {
        // The sender gave up on this file half way without telling us (its Stop never got here) and now
        // sends it again in a new offer: the new try takes over the half that was waiting for a resume,
        // name and row included, instead of landing as "name (1)" beside a half that lingers.
        let old;
        for (const o of this.offers.values()) {
          if (o === offer || o.deviceId !== dev.id || o.chat !== offer.chat) continue;
          old = o.files.find((f) => !f.done && f.name === name && f.size === entry.size && f.transfer && f.transfer.status === 'interrupted');
          if (old) break;
        }
        if (old) {
          clearTimeout(old.timer);
          entry.finalPath = old.finalPath; entry.transfer = old.transfer;
          // nothing of it stays with the old offer: a late Stop for that offer must not end this upload
          old.finalPath = null; old.part = null; old.transfer = null;
        } else {
          entry.finalPath = uniquePath(offer.chat ? path.join(this.settings.downloadDir, 'Chat') : this.settings.downloadDir, safeRel(name));
        }
      }
      entry.part = entry.finalPath + '.part';
    }
    const { finalPath, part } = entry;
    entry.used = true;
    entry.n = url.searchParams.get('n'); // the phone's row for this file: names can repeat within an offer
    clearTimeout(entry.timer);
    let t = entry.transfer;
    if (t && t.status === 'interrupted') {
      t.status = 'active'; t.error = null;
    } else {
      t = entry.transfer = this.newTransfer({ direction: 'in', name: path.basename(finalPath), size: entry.size, peerName: dev.name });
    }
    t.done = offset;
    t._tick = { at: Date.now(), bytes: offset };
    let over;
    entry.over = new Promise((r) => { over = r; }); // resolves when this try has ended: saved, deleted, or kept for a resume
    const out = fs.createWriteStream(part, { flags: offset > 0 ? 'a' : 'w' });
    // entry.canceled: Cancel was pressed here, so the file is not taken again when the sender retries.
    // Set at once, not in the cleanup below: a browser posts a cut upload again within the same instant.
    // With an error: when every byte has come in but is not read yet, a plain destroy() never ends the
    // pipeline below, and the half would stay on the disk with its name taken.
    t.abort = () => { entry.canceled = !!t.userCanceled; req.destroy(new Error('canceled')); };
    req.on('data', (c) => this.progress(t, c.length));
    pipeline(req, out, (err) => {
      if (err || t.userCanceled) { // canceled after the last byte came in, before it was all written
        entry.used = false;
        let have = 0;
        try { have = fs.statSync(part).size; } catch { /* nothing written */ }
        if (!t.userCanceled && have > 0) {
          // keep the partial file so the sender can resume where it stopped
          t.status = 'interrupted'; t.speed = 0; t.eta = null; t.done = have;
          over();
          t.abort = () => { clearTimeout(entry.timer); entry.over = new Promise((r) => fs.unlink(part, r)); entry.part = null; entry.finalPath = null; entry.transfer = null; entry.canceled = !!t.userCanceled; };
          entry.timer = setTimeout(() => { if (t.status === 'interrupted') { t.abort(); this.finish(t, 'error', 'Connection lost'); } }, RESUME_WINDOW_MS);
          entry.timer.unref();
          this.change();
        } else {
          fs.unlink(part, over);
          entry.part = null; entry.finalPath = null; entry.transfer = null;
          this.finish(t, t.userCanceled ? 'canceled' : 'error', t.userCanceled ? null : 'Connection lost');
        }
        if (!res.destroyed && !res.headersSent) json(res, 500, { error: 'upload failed', received: have });
        return;
      }
      entry.saving = true;
      fs.rename(part, finalPath, (e) => {
        over();
        if (e) { this.finish(t, 'error', e.message); return json(res, 500, { error: 'could not save file' }); }
        entry.done = true; entry.part = null;
        markReceived(finalPath);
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
      'Content-Disposition': `${inline ? 'inline' : 'attachment'}; filename*=UTF-8''${encodeURIComponent(path.basename(name).toWellFormed())}`, // a name can end in half an emoji
    };
    if (status === 206) headers['Content-Range'] = `bytes ${start}-${end}/${st.size}`;
    res.writeHead(status, headers);
    return { stream: fs.createReadStream(fullPath, st.size ? { start, end } : {}), status };
  }

  handleDownload(req, res, url, dev, id) {
    let item = this.outbox.find((o) => o.id === id && o.deviceId === dev.id);
    if (!item && url.searchParams.get('inline') === '1') {
      const r = this.sentRecently.get(id);
      if (r && r.item.deviceId === dev.id && r.until > Date.now()) item = r.item;
    }
    if (!item) return json(res, 404, { error: 'file not found' });
    if (url.searchParams.get('thumb') === '1') {
      // a small picture for the list on the phone, instead of loading every full photo
      const none = () => json(res, 404, { error: 'no thumbnail' });
      if (!this.thumbnailer) return none();
      return this.thumbnailer(item.path).then((jpg) => {
        if (!jpg) return none();
        res.writeHead(200, { 'Content-Type': 'image/jpeg', 'Content-Length': jpg.length, 'Cache-Control': 'private, max-age=86400' });
        res.end(jpg);
      }, none);
    }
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
        this.markSent(item);
      });
    });
  }

  // Everything waiting for this phone, as one ZIP: one download on the iPhone instead of one tap per file.
  async handleZip(res, dev) {
    const used = new Set();
    const files = [];
    for (const o of this.outbox.filter((x) => x.deviceId === dev.id)) {
      const st = await fs.promises.stat(o.path).catch(() => null);
      if (st && st.isFile()) files.push({ id: o.id, path: o.path, size: st.size, mtimeMs: st.mtimeMs, name: zipEntryName(o.name, used) });
    }
    if (!files.length) return json(res, 404, { error: 'nothing waiting' });
    const zip = planZip(files);
    const name = `LocalFlow-${files.length}-files.zip`;
    res.writeHead(200, { 'Content-Type': 'application/zip', 'Content-Length': zip.size, 'Content-Disposition': `attachment; filename="${name}"`, 'Cache-Control': 'no-store' });
    const t = this.newTransfer({ direction: 'out', name, size: files.reduce((a, f) => a + f.size, 0), peerName: dev.name });
    t.abort = () => res.destroy();
    pipeline(Readable.from(zipChunks(zip, (n) => this.progress(t, n)), { objectMode: false }), res, (err) => {
      if (err) return this.finish(t, t.userCanceled ? 'canceled' : 'error', t.userCanceled ? null : err.code === 'ERR_STREAM_PREMATURE_CLOSE' ? 'Connection lost' : err.message);
      this.finish(t, 'done');
      const sent = new Set(files.map((f) => f.id));
      this.outbox = this.outbox.filter((o) => !sent.has(o.id));
      this.saveOutbox();
      this.change();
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
    let folders = false;
    for (const p of paths) {
      const st = await fs.promises.stat(p).catch(() => null);
      if (st?.isDirectory()) folders = true;
      if (!st || !st.isFile()) continue;
      this.addChat({ deviceId, from: 'pc', kind: 'file', file: { name: path.basename(p), size: st.size, path: p } });
      n++;
    }
    if (folders) throw new Error('Send folders from the Send page');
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
      this.browser.on('up', (svc) => this.foundNearby(svc));
      this.browser.on('srv-update', (svc) => this.foundNearby(svc)); // back on another port without having said goodbye
      this.browser.on('down', (svc) => { if (svc.txt?.id && this.peers.get(svc.txt.id)?.source === 'mdns') { this.peers.delete(svc.txt.id); this.change(); } });
    } catch (e) {
      this.logError(`Discovery unavailable: ${e.message}`);
    }
  }

  // Anyone on the network can announce anything.
  foundNearby(svc) {
    const id = svc.txt?.id;
    if (!isId(id) || id === this.settings.deviceId) return;
    const address = (svc.addresses || []).find((a) => /^\d+\.\d+\.\d+\.\d+$/.test(a));
    if (!address || (!this.peers.has(id) && this.peers.size >= MAX_NEARBY)) return;
    this.peers.set(id, { id, name: String(svc.txt.name || svc.name), address, port: svc.port, source: 'mdns' });
    this.change();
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
        readAnswer(res, (e, text) => {
          if (e) return reject(e);
          let parsed = {};
          try { parsed = JSON.parse(text || '{}') || {}; } catch { /* ignore */ }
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
    if (r.status !== 200 || r.body.app !== 'localflow' || !isId(r.body.id)) throw new Error('Not a LocalFlow device');
    return { ...r.body, name: String(r.body.name || 'LocalFlow') };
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
    const retry = (it) => {
      const now = this.devices.find((d) => d.id === deviceId && d.role === 'peer'); // it may have been paired again, or removed
      if (now) this.runBatch(now, [it]); else this.finish(it.t, 'error', 'Device is not paired');
    };
    for (const it of items) it.t.retryFn = () => retry(it);
    this.runBatch(dev, items);
    return items.length;
  }

  // After a lost connection another machine may have the address. Asks without the key; fails when nobody answers.
  async isStill(dev, address, port) {
    const r = await this.peerRequest(address, port, 'GET', '/api/hello').catch((e) => { if (/^HPE_/.test(e.code)) return { body: {} }; throw e; }); // HPE: an answer that is not HTTP
    return r.status === 200 && r.body.app === 'localflow' && r.body.id === dev.id;
  }

  // Where a paired computer is now. Its key and the files go only to a machine that says it is that computer.
  // That alone is no proof: the id is public. So an address that was only announced is used after the user agrees.
  // Everything that waits for the same computer shares one search, and so one question.
  // Gives null when it is found, and otherwise what to tell the user.
  whereIs(dev) {
    if (!this.looking.has(dev)) this.looking.set(dev, this.lookFor(dev).finally(() => this.looking.delete(dev)));
    return this.looking.get(dev);
  }

  async lookFor(dev) {
    const who = async (address, port) => (await this.hello(address, port).catch(() => null))?.id;
    const here = await who(dev.address, dev.port);
    if (here === dev.id) return null;
    // another id at its address: LocalFlow was set up anew there
    const lost = here ? 'This device no longer trusts you. Pair again.' : 'Cannot reach the other device';
    let near = this.peers.get(dev.id);
    if (!near || (near.address === dev.address && near.port === dev.port) || (await who(near.address, near.port)) !== dev.id) near = await this.searchAgain(dev.id);
    if (!near) return lost;
    // only another port: still the same machine, so nothing to ask
    if (near.source !== 'manual' && near.address !== dev.address && !(await this.confirmMove?.(dev, near.address))) return 'Cannot reach the other device';
    if (!this.devices.some((d) => d.id === dev.id)) return lost; // removed while the question was open
    dev.address = near.address;
    dev.port = near.port;
    this.devicesStore.save();
    return null;
  }

  // Asks the network anew where a computer is, and gives its place once it answers there. The list of nearby computers
  // does not hear of one that came back at another address without a goodbye. And one whose address changed while
  // LocalFlow was open still announces the old one, so the address that its announcement came from is tried too.
  async searchAgain(id) {
    if (!this.bonjour) return null;
    const browser = this.bonjour.find({ type: 'localflow' });
    const again = setInterval(() => browser.update(), 1000); // one packet can get lost
    const svc = await new Promise((found) => {
      browser.on('up', (s) => { if (s.txt?.id === id) found(s); });
      setTimeout(found, SEARCH_MS);
    });
    clearInterval(again);
    browser.stop();
    if (!svc) return null;
    const places = [...new Set([svc.referer?.address, ...svc.addresses])].filter((a) => net.isIPv4(a)).slice(0, 8);
    const address = await Promise.any(places.map(async (a) => { if ((await this.hello(a, svc.port)).id !== id) throw new Error('Another device'); return a; })).catch(() => null);
    if (!address) return null;
    const near = { id, name: String(svc.txt.name || svc.name), address, port: svc.port, source: 'mdns' };
    this.peers.set(id, near);
    this.change();
    return near;
  }

  async runBatch(dev, items) {
    const run = {}; // a retry starts a new run, and the canceled one leaves the file to it
    for (const i of items) i.run = run;
    const waits = (i) => i.run === run && (i.t.status === 'queued' || i.t.status === 'waiting');
    const live = () => items.filter(waits);
    const failAll = (msg) => live().forEach((i) => this.finish(i.t, 'error', msg));
    let addr, port;
    let offerId = null, answered = false;
    try {
      live().forEach((i) => { i.t.status = 'waiting'; });
      this.change();
      const problem = await this.whereIs(dev);
      if (problem) return failAll(problem);
      if (!live().length) return; // canceled meanwhile
      ({ address: addr, port } = dev);
      const o = await this.peerRequest(addr, port, 'POST', '/api/offer', { files: items.map((i) => ({ name: i.file.name, size: i.file.size })) }, dev.token);
      if (o.status === 401) return failAll('This device no longer trusts you. Pair again.');
      if (o.status === 507) return failAll('Not enough disk space on the other device');
      if (o.status !== 200) return failAll('The other device rejected the request');
      offerId = o.body.offerId;
      let status = o.body.status;
      const deadline = Date.now() + PENDING_TTL_MS;
      let lost = 0;
      while (status === 'pending' && Date.now() < deadline && live().length) {
        await new Promise((x) => setTimeout(x, 700));
        try {
          if (lost && !(await this.isStill(dev, addr, port))) return failAll('Cannot reach the other device');
          status = (await this.peerRequest(addr, port, 'GET', `/api/offer/status?id=${offerId}`, null, dev.token)).body.status;
          lost = 0;
        } catch (e) { if (++lost === 5) throw e; } // the Wi-Fi may be back in a moment
      }
      answered = status === 'accepted' || status === 'denied';
      if (status !== 'accepted') return failAll(status === 'denied' ? 'The other device declined the files' : 'No response from the other device');
      let unsure = false; // the last file did not arrive: the connection may have been lost
      for (const it of items) {
        if (!waits(it)) continue;
        if (unsure && !(await this.isStill(dev, addr, port).catch(() => true))) return failAll('Cannot reach the other device');
        if (!waits(it)) continue; // canceled during that question
        await this.uploadOne(addr, port, dev, offerId, it, run);
        unsure = it.t.status !== 'done';
      }
    } catch (e) {
      failAll(e.code === 'ECONNREFUSED' || e.code === 'EHOSTUNREACH' || e.code === 'ETIMEDOUT' ? 'Cannot reach the other device' : e.message);
    } finally {
      // Canceled or given up here: the other computer stops asking, and drops the half that it has
      if (offerId && (!answered || items.some((i) => i.run !== run || i.t.status === 'canceled'))) {
        this.isStill(dev, addr, port).then((same) => same && this.peerRequest(addr, port, 'POST', '/api/offer/cancel', { id: offerId }, dev.token)).catch(() => {});
      }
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
        readAnswer(res, (e, text) => {
          if (e) return resolve({ ok: false, netError: true });
          let body = {};
          try { body = JSON.parse(text || '{}') || {}; } catch { /* ignore */ }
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
  async uploadOne(addr, port, dev, offerId, it, run) {
    const { file, t } = it;
    const over = () => it.run !== run || t.status !== 'active'; // canceled, also when a retry is already sending it again
    t.status = 'active';
    t.startedAt = Date.now();
    let offset = 0;
    for (let attempt = 0; attempt < 6; attempt++) {
      if (over()) return;
      const r = await this.sendChunk(addr, port, dev, offerId, file, t, offset);
      if (over()) return;
      if (r.ok) return this.finish(t, 'done');
      if (r.fatal) return this.finish(t, 'error', r.error);
      if (r.status === 409) { offset = r.body.received || 0; continue; }
      if (r.status && r.status !== 500) return this.finish(t, 'error', r.body.canceled ? 'Canceled on the other device' : `Rejected (${r.status})`);
      await sleep(1500);
      try {
        const same = await this.isStill(dev, addr, port);
        if (over()) return;
        if (!same) return this.finish(t, 'error', 'Cannot reach the other device');
        const s = await this.peerRequest(addr, port, 'GET', `/api/upload/status?offer=${encodeURIComponent(offerId)}&name=${encodeURIComponent(file.name)}`, null, dev.token);
        if (over()) return;
        if (s.body.canceled) return this.finish(t, 'error', 'Canceled on the other device');
        if (s.status === 200) offset = s.body.received || 0;
      } catch { /* receiver still unreachable: retry from the same offset */ }
    }
    if (!over()) this.finish(t, 'error', 'Connection lost');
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
      pairRequests: [...this.pairRequests.values()].filter((r) => r.status === 'pending').map(({ token, code, ...r }) => r),
      chat: this.chatStore.data.filter((m) => this.devices.some((d) => d.id === m.deviceId)).slice(-600),
      chatUnread: this.chatStore.data.reduce((acc, m) => { if (m.from === 'phone' && !m.read) acc[m.deviceId] = (acc[m.deviceId] || 0) + 1; return acc; }, {}),
      offers: [...this.offers.values()].filter((o) => o.status === 'pending').map((o) => ({ id: o.id, deviceName: o.deviceName, total: o.total, count: o.files.length, names: o.files.slice(0, 4).map((f) => plainName(f.name)), files: o.external ? o.files.slice(0, 500).map(({ id, name, size }) => ({ id, name: plainName(name), size })) : undefined })),
      localsend: this.ls ? this.ls.snapshot() : null,
    };
  }
}

module.exports = { Engine, plainName, markReceived, readAnswer, safeRel, safeSegment, uniquePath, expandPaths, lanAddresses, DEFAULT_PORT };
