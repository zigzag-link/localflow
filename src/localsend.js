'use strict';
// LocalSend protocol v2 (https://github.com/localsend/protocol): discovery + receiving.
// Runs on its own port so the LocalFlow server (53318) and the phone page are untouched.
const https = require('https');
const http = require('http');
const dgram = require('dgram');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { pipeline } = require('stream');

const LS_PORT = 53317;
const LS_GROUP = '224.0.0.167';
const LS_VERSION = '2.2';
const API = '/api/localsend/v2';
const MAX_MESSAGE_BYTES = 16 * 1024;
const PEER_TTL_MS = 5 * 60 * 1000;
const SESSION_IDLE_MS = 5 * 60 * 1000;
const DECISION_TTL_MS = 2 * 60 * 1000;
const RATE_MAX = 10;

const rid = (n = 12) => crypto.randomBytes(n).toString('hex');
const MAX_PEERS = 300;
const isFingerprint = (v) => typeof v === 'string' && v.length > 0 && v.length <= 128;
// The fingerprint of a device that uses HTTPS is the SHA-256 of its certificate. Others have a random one.
const certHash = (v) => { const h = String(v || '').replace(/:/g, '').toUpperCase(); return /^[0-9A-F]{64}$/.test(h) ? h : null; };
const DEVICE_TYPES = new Set(['mobile', 'desktop', 'web', 'headless', 'server']);

function send(res, status, body) {
  if (res.headersSent || res.destroyed) return;
  if (body === undefined) { res.writeHead(status, { 'Content-Length': 0 }); return res.end(); }
  const data = Buffer.from(JSON.stringify(body));
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': data.length });
  res.end(data);
}

function readBody(req, limit) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on('data', (c) => {
      size += c.length;
      if (size > limit) { reject(new Error('body too large')); req.destroy(); return; }
      chunks.push(c);
    });
    req.on('end', () => {
      const s = Buffer.concat(chunks).toString('utf8');
      try { resolve(s ? JSON.parse(s) : {}); } catch (e) { reject(e); }
    });
    req.on('error', reject);
  });
}

// A single text file whose content travels in `preview`: LocalSend's way of sending a message.
function messageOf(files) {
  const list = Object.values(files);
  if (list.length !== 1) return null;
  const f = list[0];
  const type = String(f.fileType || '');
  if (type !== 'text' && !type.startsWith('text/')) return null;
  if (Number(f.size) > MAX_MESSAGE_BYTES) return null;
  if (typeof f.preview !== 'string' || Buffer.byteLength(f.preview) > MAX_MESSAGE_BYTES) return null;
  return f.preview;
}

const MIME = {
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png', '.gif': 'image/gif', '.webp': 'image/webp', '.heic': 'image/heic',
  '.mp4': 'video/mp4', '.mov': 'video/quicktime', '.mkv': 'video/x-matroska', '.mp3': 'audio/mpeg', '.m4a': 'audio/mp4', '.wav': 'audio/wav',
  '.pdf': 'application/pdf', '.txt': 'text/plain', '.zip': 'application/zip', '.apk': 'application/vnd.android.package-archive',
  '.doc': 'application/msword', '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};
const mimeOf = (name) => MIME[path.extname(name).toLowerCase()] || 'application/octet-stream';

function normalizePeer(info, address) {
  return {
    fingerprint: String(info.fingerprint || ''),
    alias: String(info.alias || 'LocalSend').slice(0, 60),
    deviceModel: info.deviceModel ? String(info.deviceModel).slice(0, 60) : null,
    deviceType: DEVICE_TYPES.has(info.deviceType) ? info.deviceType : 'desktop',
    version: String(info.version || '2.0').slice(0, 20),
    port: Number(info.port) || LS_PORT,
    protocol: info.protocol === 'http' ? 'http' : 'https',
    download: !!info.download,
    address,
    lastSeen: Date.now(),
  };
}

function prepareUrl(pin) {
  return pin ? `${API}/prepare-upload?pin=${encodeURIComponent(pin)}` : `${API}/prepare-upload`;
}

function sha256File(file) {
  return new Promise((resolve, reject) => {
    const h = crypto.createHash('sha256');
    fs.createReadStream(file).on('data', (c) => h.update(c)).on('end', () => resolve(h.digest('hex'))).on('error', reject);
  });
}

// LocalSend devices use certificates they signed themselves, so Node cannot check them. This hands out a
// connection only when the certificate is the one the device announced: before that, nothing is sent.
class CertAgent extends https.Agent {
  getName(o) { return `${super.getName(o)}:${o.certHash || ''}`; }
  createConnection(options, done) {
    const sock = super.createConnection(options);
    const end = (e) => { sock.off('error', end); sock.off('timeout', slow); sock.off('secureConnect', check); if (e) { sock.on('error', () => {}); sock.destroy(); } done(e, e ? undefined : sock); };
    const slow = () => end(new Error('Timed out'));
    const check = () => end(options.certHash && certHash(sock.getPeerCertificate().fingerprint256) !== options.certHash ? new Error('This is not the device it says it is') : null);
    sock.on('error', end); sock.on('timeout', slow); sock.on('secureConnect', check);
  }
}
const certAgent = new CertAgent({ keepAlive: true, timeout: 5000, maxCachedSessions: 0 }); // a resumed session shows no certificate
// What every request to a device has in common.
const secured = (peer) => (peer.protocol === 'http' ? {} : { agent: certAgent, rejectUnauthorized: false, certHash: certHash(peer.fingerprint) });

class LocalSend {
  constructor(engine, { dataDir, port = LS_PORT, multicast = true }) {
    this.engine = engine;
    this.dataDir = dataDir;
    this.preferredPort = port;
    this.useMulticast = multicast;
    this.peers = new Map(); // fingerprint -> peer
    this.messages = [];
    this.session = null;
    this.sockets = [];
    this.rate = new Map(); // ip -> request times
    this.answered = new Map(); // fingerprint -> last time we answered its announce
    this.pinFails = new Map(); // ip -> { n, until } wrong receive-PIN guesses
    this.pins = new Map(); // fingerprint -> PIN that worked for that receiver (memory only)
    this.pinWait = null; // a file send paused until the user types the receiver's PIN
  }

  // ---------- identity ----------
  async loadCert() {
    const file = path.join(this.dataDir, 'localsend-cert.json');
    let c = null;
    try { c = JSON.parse(fs.readFileSync(file, 'utf8')); } catch { /* first run */ }
    if (!c || !c.cert || !c.key) {
      const selfsigned = require('selfsigned');
      const r = await selfsigned.generate([{ name: 'commonName', value: 'LocalSend User' }], { days: 3650, keySize: 2048, algorithm: 'sha256' });
      c = { cert: r.cert, key: r.private };
      fs.writeFileSync(file, JSON.stringify(c));
    }
    this.cert = c;
    const der = Buffer.from(c.cert.replace(/-----[^-]+-----/g, '').replace(/\s+/g, ''), 'base64');
    this.fingerprint = crypto.createHash('sha256').update(der).digest('hex').toUpperCase();
  }

  info(extra = {}) {
    return {
      alias: this.engine.settings.deviceName,
      version: LS_VERSION,
      deviceModel: 'LocalFlow',
      deviceType: 'desktop',
      fingerprint: this.fingerprint,
      port: this.port,
      protocol: 'https',
      download: false,
      ...extra,
    };
  }

  // ---------- lifecycle ----------
  async start() {
    await this.loadCert();
    this.server = https.createServer({ cert: this.cert.cert, key: this.cert.key }, (req, res) => {
      this.route(req, res).catch((e) => {
        this.engine.logError(`LocalSend ${req.method} ${req.url}: ${e.message}`);
        send(res, 500, { message: 'Unknown error' });
      });
    });
    this.server.requestTimeout = 0;
    this.server.headersTimeout = 30000;
    let port = this.preferredPort;
    for (let i = 0; ; i++) {
      try {
        await new Promise((resolve, reject) => {
          this.server.once('error', reject);
          this.server.listen(port, '0.0.0.0', () => { this.server.off('error', reject); resolve(); });
        });
        break;
      } catch (e) {
        if (e.code !== 'EADDRINUSE' || i >= 10 || this.preferredPort === 0) throw e;
        port = port === LS_PORT ? LS_PORT + 2 : port + 1; // 53318 belongs to LocalFlow
      }
    }
    this.port = this.server.address().port;
    if (this.useMulticast) this.startMulticast();
    this.pruneTimer = setInterval(() => this.prune(), 30000);
    this.pruneTimer.unref();
  }

  async stop() {
    clearInterval(this.pruneTimer);
    clearInterval(this.announceTimer);
    for (const s of this.sockets) { try { s.close(); } catch { /* already closed */ } }
    this.sockets = [];
    this.endSession('canceled');
    if (this.server) await new Promise((r) => { this.server.close(() => r()); this.server.closeAllConnections?.(); });
  }

  prune() {
    const now = Date.now();
    let changed = false;
    for (const [k, p] of this.peers) if (now - p.lastSeen > PEER_TTL_MS) { this.peers.delete(k); changed = true; }
    for (const [k, at] of this.answered) if (now - at > 2000) this.answered.delete(k);
    const s = this.session;
    if (s && s.status === 'active' && now - s.lastActivity > SESSION_IDLE_MS) this.endSession('error', 'The sender stopped responding');
    for (const [ip, list] of this.rate) if (!list.some((x) => now - x < 60000)) this.rate.delete(ip);
    for (const [ip, f] of this.pinFails) if (f.until < now && now - f.last > 10 * 60000) this.pinFails.delete(ip);
    if (this.useMulticast) this.refreshMulticast();
    if (changed) this.engine.change();
  }

  // ---------- discovery ----------
  startMulticast() {
    // One socket per LAN interface: on Windows the default route is often a virtual adapter.
    const addrs = require('./engine').lanAddresses().map((a) => a.address);
    this.mcKey = addrs.join(',');
    const make = (iface) => {
      const sock = dgram.createSocket({ type: 'udp4', reuseAddr: true });
      sock.on('error', (e) => { this.engine.logError(`LocalSend discovery (${iface || 'default'}): ${e.message}`); try { sock.close(); } catch { /* closed */ } });
      sock.on('message', (msg, rinfo) => this.onDatagram(msg, rinfo, sock));
      sock.bind(LS_PORT, () => {
        try {
          sock.addMembership(LS_GROUP, iface);
          if (iface) sock.setMulticastInterface(iface);
          sock.setMulticastTTL(1);
          sock.iface = iface;
          this.sockets.push(sock);
          this.announceOn(sock);
        } catch (e) {
          this.engine.logError(`LocalSend discovery (${iface || 'default'}): ${e.message}`);
          try { sock.close(); } catch { /* closed */ }
        }
      });
    };
    if (addrs.length) addrs.forEach(make); else make(undefined);
    if (!this.announceTimer) {
      this.announceTimer = setInterval(() => this.announce(), 60000);
      this.announceTimer.unref();
    }
  }

  // Wi-Fi may come up after LocalFlow starts (launch at login): rejoin the group on the new interfaces.
  refreshMulticast() {
    const key = require('./engine').lanAddresses().map((a) => a.address).join(',');
    if (key === this.mcKey) return;
    for (const s of this.sockets) { try { s.close(); } catch { /* closed */ } }
    this.sockets = [];
    this.startMulticast();
  }

  announceOn(sock, announce = true) {
    const data = Buffer.from(JSON.stringify(this.info({ announce })));
    sock.send(data, LS_PORT, LS_GROUP, () => {});
  }

  announce() { for (const s of this.sockets) this.announceOn(s); }

  onDatagram(msg, rinfo, sock) {
    let info, peer;
    try {
      info = JSON.parse(msg.toString('utf8'));
      if (!isFingerprint(info?.fingerprint) || info.fingerprint === this.fingerprint) return;
      peer = normalizePeer(info, rinfo.address);
    } catch { return; } // anyone on the network can send anything here
    if (!this.addPeer(peer)) return;
    // Each interface socket hears the same announce: answer it once.
    if ((info.announce === true || info.announcement === true) && Date.now() - (this.answered.get(peer.fingerprint) || 0) > 2000) {
      this.answered.set(peer.fingerprint, Date.now());
      // Answer over HTTP first; fall back to a multicast reply.
      this.request(peer, 'POST', `${API}/register`, this.info()).catch(() => this.announceOn(sock, false));
    }
  }

  addPeer(peer) {
    const old = this.peers.get(peer.fingerprint);
    if (!old && this.peers.size >= MAX_PEERS) return false;
    if (old?.protocol === 'https' && peer.protocol === 'http' && certHash(peer.fingerprint)) return false; // someone else, without its certificate
    this.peers.set(peer.fingerprint, { ...old, ...peer });
    if (!old) this.engine.change();
    return true;
  }

  // ---------- client requests to other LocalSend devices ----------
  request(peer, method, urlPath, body, timeout = 5000, onReq) {
    return new Promise((resolve, reject) => {
      const data = body ? Buffer.from(JSON.stringify(body)) : null;
      const mod = peer.protocol === 'http' ? http : https;
      const req = mod.request({
        host: peer.address, port: peer.port, path: urlPath, method, timeout,
        ...secured(peer),
        headers: data ? { 'Content-Type': 'application/json', 'Content-Length': data.length } : {},
      }, (res) => {
        require('./engine').readAnswer(res, (e, text) => {
          if (e) return reject(e);
          let parsed = null;
          try { parsed = JSON.parse(text); } catch { /* empty */ }
          resolve({ status: res.statusCode, body: parsed });
        }, 1024 * 1024 + 200 * Object.keys(body?.files || {}).length); // an accepted offer is answered with an id for each file
      });
      req.on('timeout', () => req.destroy(new Error('Timed out')));
      req.on('error', reject);
      onReq?.(req);
      if (data) req.write(data);
      req.end();
    });
  }

  // ---------- HTTP API ----------
  async route(req, res) {
    const url = new URL(req.url, 'https://x');
    const p = url.pathname;
    const ip = (req.socket.remoteAddress || '').replace('::ffff:', '');

    if (p === `${API}/info` && req.method === 'GET') return send(res, 200, this.info());
    if (p === `${API}/register` && req.method === 'POST') {
      const body = await readBody(req, 64 * 1024);
      if (isFingerprint(body.fingerprint) && body.fingerprint !== this.fingerprint) this.addPeer(normalizePeer(body, ip));
      return send(res, 200, this.info());
    }
    if (p === `${API}/prepare-upload` && req.method === 'POST') return this.prepareUpload(req, res, ip, url);
    if (p === `${API}/upload` && req.method === 'POST') return this.upload(req, res, url, ip);
    if (p === `${API}/cancel` && req.method === 'POST') {
      const s = this.session;
      if (s && s.id === url.searchParams.get('sessionId') && s.ip === ip) this.endSession('canceled');
      return send(res, 200);
    }
    send(res, 404, { message: 'Not found' });
  }

  // At most RATE_MAX requests (prompts or messages) per IP per minute.
  limited(ip) {
    const now = Date.now();
    const list = (this.rate.get(ip) || []).filter((x) => now - x < 60000);
    list.push(now);
    this.rate.set(ip, list);
    return list.length > RATE_MAX;
  }

  // Receive PIN (LocalSend's ?pin=): wrong guesses lock the address for a minute after 5 tries.
  pinOk(ip, url) {
    const pin = String(this.engine.settings.lsPin || '');
    if (!pin) return true;
    const f = this.pinFails.get(ip) || { n: 0, until: 0 };
    if (f.until > Date.now()) return false;
    const given = Buffer.from(String(url.searchParams.get('pin') || ''));
    const want = Buffer.from(pin);
    if (given.length === want.length && crypto.timingSafeEqual(given, want)) { this.pinFails.delete(ip); return true; }
    if (given.length) { f.n++; f.last = Date.now(); if (f.n >= 5) { f.n = 0; f.until = Date.now() + 60000; } this.pinFails.set(ip, f); }
    return false;
  }

  isFavorite(fingerprint) {
    return (this.engine.settings.lsFavorites || []).some((x) => x.fingerprint === fingerprint);
  }

  async prepareUpload(req, res, ip, url) {
    if (this.limited(ip)) { req.resume(); return send(res, 429, { message: 'Too many requests' }); }
    if (!this.pinOk(ip, url)) { req.resume(); return send(res, 401, { message: 'PIN required / Invalid PIN' }); }
    let body;
    try { body = await readBody(req, 8 * 1024 * 1024); } catch { return send(res, 400, { message: 'Invalid body' }); }
    const files = body && typeof body.files === 'object' && body.files ? body.files : null;
    if (!files || !Object.keys(files).length || Object.keys(files).length > 5000) return send(res, 400, { message: 'Invalid body' });
    const sender = normalizePeer(body.info || {}, ip);
    if (isFingerprint(sender.fingerprint) && sender.fingerprint !== this.fingerprint) this.addPeer(sender);

    const text = messageOf(files);
    if (text !== null) {
      this.messages.unshift({ id: rid(6), from: sender.alias, deviceType: sender.deviceType, text, time: Date.now() });
      this.messages.length = Math.min(this.messages.length, 100);
      this.engine.emit('lsMessage', { from: sender.alias, text });
      this.engine.change();
      return send(res, 204);
    }

    if (this.session && ['pending', 'active'].includes(this.session.status)) return send(res, 409, { message: 'Blocked by another session' });

    const list = [];
    for (const [key, f] of Object.entries(files)) {
      const size = Number(f && f.size);
      if (!f || typeof f.fileName !== 'string' || !f.fileName || !Number.isFinite(size) || size < 0) return send(res, 400, { message: 'Invalid body' });
      list.push({ id: String(f.id || key), name: f.fileName, size, sha256: typeof f.sha256 === 'string' ? f.sha256.toLowerCase() : null });
    }
    const total = list.reduce((a, f) => a + f.size, 0);
    try {
      const st = await fs.promises.statfs(this.engine.settings.downloadDir);
      if (st.bavail * st.bsize < total) return send(res, 403, { message: 'Not enough disk space' });
    } catch { /* free space unknown */ }

    // LocalSend senders are never covered by auto-accept for paired LocalFlow devices.
    // Only the LocalSend "Quick save" setting (everyone, or favorites only) skips the prompt.
    const quick = this.engine.settings.lsQuickSave;
    const auto = quick === 'all' || (quick === 'favorites' && this.isFavorite(sender.fingerprint));
    const s = this.session = { id: rid(), ip, sender, status: 'pending', files: new Map(), lastActivity: Date.now() };
    const offer = this.engine.addExternalOffer({ deviceName: `${sender.alias} (LocalSend)`, files: list.map((f) => ({ id: f.id, name: f.name, size: f.size })), total, accepted: auto });
    const decision = await new Promise((resolve) => {
      const timer = setInterval(() => { if (offer.status !== 'pending') done(offer.status); }, 200);
      const expire = setTimeout(() => done('expired'), DECISION_TTL_MS);
      const onClose = () => { if (!res.writableEnded) done('gone'); };
      res.on('close', onClose);
      function done(v) { clearInterval(timer); clearTimeout(expire); res.off('close', onClose); resolve(v); }
    });
    if (offer.status === 'pending') { offer.status = decision === 'gone' ? 'canceled' : 'expired'; this.engine.change(); }
    if (this.session !== s || decision !== 'accepted') {
      if (this.session === s) this.session = null;
      return send(res, 403, { message: 'Rejected' });
    }

    s.status = 'active';
    s.lastActivity = Date.now();
    const tokens = {};
    // Partial accept: only the files the user ticked get a token.
    const chosen = offer.selected ? new Set(offer.selected) : null;
    for (const f of list) {
      if (chosen && !chosen.has(f.id)) continue;
      const token = rid();
      tokens[f.id] = token;
      s.files.set(f.id, { ...f, token, state: 'waiting', transfer: this.engine.newTransfer({ direction: 'in', name: path.basename(f.name), size: f.size, peerName: sender.alias, status: 'queued' }) });
    }
    send(res, 200, { sessionId: s.id, files: tokens });
  }

  upload(req, res, url, ip) {
    const s = this.session;
    const sessionId = url.searchParams.get('sessionId');
    const fileId = url.searchParams.get('fileId');
    const token = url.searchParams.get('token');
    if (!sessionId || !fileId || !token) { req.resume(); return send(res, 400, { message: 'Missing parameters' }); }
    if (!s || s.id !== sessionId || s.status !== 'active') { req.resume(); return send(res, 409, { message: 'Blocked by another session' }); }
    const f = s.files.get(fileId);
    const tokenOk = f && token.length === f.token.length && crypto.timingSafeEqual(Buffer.from(token), Buffer.from(f.token));
    if (!tokenOk || s.ip !== ip || f.state !== 'waiting') { req.resume(); return send(res, 403, { message: 'Invalid token or IP address' }); }
    if (f.transfer.status === 'canceled') { f.state = 'failed'; req.resume(); send(res, 403, { message: 'Canceled' }); return this.checkDone(s); }

    const { safeRel, uniquePath } = require('./engine'); // lazy: engine.js requires this module
    const finalPath = uniquePath(this.engine.settings.downloadDir, safeRel(f.name));
    const part = finalPath + '.part';
    const t = f.transfer;
    f.state = 'receiving';
    t.status = 'active';
    t.startedAt = Date.now();
    t.done = 0;
    t._tick = { at: Date.now(), bytes: 0 };
    const hash = f.sha256 ? crypto.createHash('sha256') : null;
    const out = fs.createWriteStream(part);
    t.abort = () => req.destroy();
    let received = 0;
    let oversize = false;
    req.on('data', (c) => {
      received += c.length;
      // Never write more than the size the user approved.
      if (received > f.size) { oversize = true; req.destroy(new Error('more data than declared')); return; }
      s.lastActivity = Date.now(); hash?.update(c); this.engine.progress(t, c.length);
    });
    pipeline(req, out, (err) => {
      const fail = (status, code, message) => {
        fs.unlink(part, () => {});
        f.state = 'failed';
        this.engine.finish(t, status, status === 'error' ? message : null);
        send(res, code, { message });
        this.checkDone(s);
      };
      if (oversize) return fail('error', 400, 'File is larger than announced');
      if (err) return fail(t.userCanceled || s.status === 'canceled' ? 'canceled' : 'error', 500, 'Connection lost');
      if (received !== f.size) return fail('error', 400, 'File is smaller than announced');
      if (hash && hash.digest('hex') !== f.sha256) return fail('error', 422, 'Checksum mismatch');
      fs.rename(part, finalPath, (e) => {
        if (e) return fail('error', 500, e.message);
        f.state = 'done';
        require('./engine').markReceived(finalPath, true); // LocalSend senders are not paired
        t.savedPath = finalPath;
        this.engine.finish(t, 'done');
        send(res, 200);
        this.checkDone(s);
      });
    });
  }

  checkDone(s) {
    if (this.session !== s) return;
    if ([...s.files.values()].every((f) => f.state === 'done' || f.state === 'failed')) { s.status = 'finished'; this.session = null; }
  }

  endSession(status, error) {
    const s = this.session;
    if (!s) return;
    s.status = status;
    for (const f of s.files.values()) {
      if (f.state === 'receiving') { f.transfer.userCanceled = status === 'canceled'; f.transfer.abort?.(); }
      if (f.state === 'waiting' || f.state === 'receiving') { f.state = 'failed'; this.engine.finish(f.transfer, status === 'canceled' ? 'canceled' : 'error', error); }
    }
    this.session = null;
    this.engine.change();
  }

  // ---------- sending to LocalSend devices ----------
  peer(fingerprint) {
    const p = this.peers.get(fingerprint);
    if (!p) throw new Error('This device is no longer nearby. Scan again.');
    return p;
  }

  async sendFiles(fingerprint, paths) {
    const peer = this.peer(fingerprint);
    const { expandPaths } = require('./engine');
    const files = await expandPaths(paths);
    if (!files.length) throw new Error('No files to send');
    const items = files.map((f) => ({ id: rid(8), file: f, t: this.engine.newTransfer({ direction: 'out', name: f.name, size: f.size, peerName: peer.alias, status: 'queued' }) }));
    for (const it of items) it.t.retryFn = () => this.runSend(peer, [it]);
    this.runSend(peer, items);
    return items.length;
  }

  async sendText(fingerprint, text, pin) {
    const peer = this.peer(fingerprint);
    if (pin === undefined) pin = this.pins.get(fingerprint);
    text = String(text || '');
    if (!text.trim()) throw new Error('Empty message');
    const data = Buffer.from(text, 'utf8');
    if (data.length > MAX_MESSAGE_BYTES) throw new Error('Text is longer than 16 KB. Save it to a file and send the file.');
    const id = rid(8);
    const r = await this.request(peer, 'POST', prepareUrl(pin), {
      info: this.info(), files: { [id]: { id, fileName: `${id}.txt`, size: data.length, fileType: 'text/plain', preview: text } },
    }, DECISION_TTL_MS + 30000);
    if (r.status === 401) { this.pins.delete(fingerprint); throw new Error(pin ? 'PIN_WRONG' : 'PIN_REQUIRED'); }
    if (pin) this.pins.set(fingerprint, pin);
    if (r.status === 204) return true;
    if (r.status === 200 && r.body?.sessionId && r.body.files?.[id]) {
      // Older receivers ask for the bytes even though the text was in the preview.
      const u = await this.uploadBuffer(peer, r.body.sessionId, id, r.body.files[id], data);
      if (u === 200) return true;
    }
    throw new Error(this.prepareError(r.status));
  }

  // Answer to a paused send: a PIN retries it, null cancels it.
  submitPin(pin) {
    const w = this.pinWait;
    if (!w) return false;
    this.pinWait = null;
    const pending = w.items.filter((i) => i.t.status === 'waiting');
    if (pin == null || !String(pin).trim()) { for (const i of pending) this.engine.finish(i.t, 'canceled'); this.engine.change(); return false; }
    this.runSend(w.peer, pending, String(pin).trim());
    return true;
  }

  prepareError(status) {
    return {
      401: 'This device requires a PIN', 403: 'The other device declined', 409: 'The other device is busy with another transfer',
      429: 'Too many requests. Try again in a minute.',
    }[status] || `The other device answered with an error (${status})`;
  }

  async runSend(peer, items, pin = this.pins.get(peer.fingerprint)) {
    const live = () => items.filter((i) => ['queued', 'waiting', 'active'].includes(i.t.status));
    const failAll = (msg) => live().forEach((i) => this.engine.finish(i.t, 'error', msg));
    const out = { peer, sessionId: null, current: null, canceled: false };
    const cancelAll = () => {
      if (out.canceled) return;
      out.canceled = true;
      out.current?.destroy();
      if (this.pinWait?.items === items) { this.pinWait = null; }
      if (out.sessionId) this.request(peer, 'POST', `${API}/cancel?sessionId=${encodeURIComponent(out.sessionId)}`).catch(() => {});
      for (const i of items) if (['queued', 'waiting', 'active'].includes(i.t.status)) { i.t.userCanceled = true; this.engine.finish(i.t, 'canceled'); }
    };
    for (const i of items) { i.t.status = 'waiting'; i.t.abort = cancelAll; }
    this.engine.change();
    // Everything canceled before the other device answered: closing the request makes it stop asking
    const watch = setInterval(() => { if (!live().length) cancelAll(); }, 200);
    try {
      const files = {};
      for (const i of items) {
        const st = await fs.promises.stat(i.file.path);
        const sha256 = this.engine.settings.lsChecksums ? await sha256File(i.file.path) : null;
        if (out.canceled) return;
        files[i.id] = { id: i.id, fileName: i.file.name, size: i.file.size, fileType: mimeOf(i.file.name), sha256, preview: null, metadata: { modified: st.mtime.toISOString() } };
      }
      const r = await this.request(peer, 'POST', prepareUrl(pin), { info: this.info(), files }, DECISION_TTL_MS + 30000, (req) => { out.current = req; });
      out.current = null;
      if (out.canceled) return;
      if (r.status === 401) {
        // Pause until the user types the receiver's PIN (or cancels).
        this.pins.delete(peer.fingerprint);
        this.pinWait = { peer, items, wrong: !!pin };
        this.engine.emit('attention', { type: 'lsPin' });
        this.engine.change();
        return;
      }
      if (pin) this.pins.set(peer.fingerprint, pin);
      if (r.status === 204) { live().forEach((i) => this.engine.finish(i.t, 'done')); return; }
      if (r.status !== 200 || !r.body?.sessionId) return failAll(this.prepareError(r.status));
      out.sessionId = r.body.sessionId;
      const tokens = r.body.files || {};
      for (const i of items) {
        if (out.canceled) return;
        if (i.t.status !== 'waiting') continue;
        // The receiver may accept only some of the files.
        if (!tokens[i.id]) { this.engine.finish(i.t, 'canceled'); continue; }
        await this.uploadFile(peer, out, i, tokens[i.id]);
      }
      if (items.some((i) => tokens[i.id] && i.t.status === 'canceled')) cancelAll(); // it would wait for a file canceled meanwhile
    } catch (e) {
      if (!out.canceled) failAll(['ECONNREFUSED', 'EHOSTUNREACH', 'ETIMEDOUT', 'ENETUNREACH'].includes(e.code) || e.message === 'Timed out' ? 'Cannot reach the other device' : e.message);
    } finally { clearInterval(watch); }
  }

  uploadFile(peer, out, item, token) {
    const { file, t } = item;
    return new Promise((resolve) => {
      t.status = 'active';
      t.startedAt = Date.now();
      t.done = 0;
      t._tick = { at: Date.now(), bytes: 0 };
      this.engine.change();
      const mod = peer.protocol === 'http' ? http : https;
      const stream = fs.createReadStream(file.path);
      const req = mod.request({
        host: peer.address, port: peer.port, method: 'POST', ...secured(peer),
        path: `${API}/upload?sessionId=${encodeURIComponent(out.sessionId)}&fileId=${encodeURIComponent(item.id)}&token=${encodeURIComponent(token)}`,
        headers: { 'Content-Length': file.size, 'Content-Type': 'application/octet-stream' },
      }, (res) => {
        res.resume();
        res.on('end', () => {
          out.current = null;
          if (t.status !== 'active') return resolve();
          if (res.statusCode === 200) this.engine.finish(t, 'done');
          else this.engine.finish(t, 'error', res.statusCode === 422 ? 'Checksum mismatch' : `Rejected (${res.statusCode})`);
          resolve();
        });
      });
      out.current = req;
      stream.on('data', (c) => this.engine.progress(t, c.length));
      stream.on('error', (e) => { req.destroy(); if (t.status === 'active') this.engine.finish(t, 'error', e.message); resolve(); });
      req.on('error', () => { out.current = null; if (t.status === 'active') this.engine.finish(t, 'error', 'Connection lost'); resolve(); });
      stream.pipe(req);
    });
  }

  uploadBuffer(peer, sessionId, fileId, token, data) {
    return new Promise((resolve, reject) => {
      const mod = peer.protocol === 'http' ? http : https;
      const req = mod.request({
        host: peer.address, port: peer.port, method: 'POST', ...secured(peer), timeout: 15000,
        path: `${API}/upload?sessionId=${encodeURIComponent(sessionId)}&fileId=${encodeURIComponent(fileId)}&token=${encodeURIComponent(token)}`,
        headers: { 'Content-Length': data.length, 'Content-Type': 'application/octet-stream' },
      }, (res) => { res.resume(); res.on('end', () => resolve(res.statusCode)); });
      req.on('timeout', () => req.destroy(new Error('Timed out')));
      req.on('error', reject);
      req.end(data);
    });
  }

  // ---------- finding devices without multicast ----------
  // Registers with one address; tries HTTPS first, then plain HTTP (LocalSend with encryption off).
  async probe(address, port = LS_PORT, timeout = 1500) {
    for (const protocol of ['https', 'http']) {
      try {
        const r = await this.request({ address, port, protocol }, 'POST', `${API}/register`, this.info(), timeout);
        if (r.status === 200 && r.body && r.body.fingerprint !== this.fingerprint && (r.body.alias || r.body.fingerprint)) {
          const peer = normalizePeer({ ...r.body, port, protocol, fingerprint: r.body.fingerprint || `${address}:${port}` }, address);
          this.addPeer(peer);
          return peer;
        }
        return null;
      } catch (e) {
        if (e.message === 'Timed out' || ['ECONNREFUSED', 'EHOSTUNREACH', 'ENETUNREACH'].includes(e.code)) return null;
        // TLS spoken to a plain HTTP server fails with a protocol error: retry over HTTP.
      }
    }
    return null;
  }

  async addManual(address, port) {
    address = String(address || '').trim();
    if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(address)) throw new Error('Enter an IPv4 address such as 192.168.1.20');
    const peer = await this.probe(address, Number(port) || LS_PORT, 4000);
    if (!peer) throw new Error('No LocalSend device answered at that address');
    return peer.alias;
  }

  async scan() {
    if (this.scanning) return this.scanning;
    this.scanning = (async () => {
      this.announce();
      const { lanAddresses } = require('./engine');
      const own = new Set(lanAddresses().map((a) => a.address));
      const targets = [];
      for (const a of lanAddresses().filter((x) => x.preferred)) {
        const base = a.address.split('.').slice(0, 3).join('.');
        for (let i = 1; i < 255; i++) if (!own.has(`${base}.${i}`)) targets.push(`${base}.${i}`);
      }
      let found = 0;
      let next = 0;
      const worker = async () => { while (next < targets.length) { if (await this.probe(targets[next++])) found++; } };
      await Promise.all(Array.from({ length: 48 }, worker));
      return found;
    })();
    this.engine.change();
    try { return await this.scanning; } finally { this.scanning = null; this.engine.change(); }
  }

  snapshot() {
    return {
      port: this.port,
      fingerprint: this.fingerprint,
      scanning: !!this.scanning,
      peers: [...this.peers.values()].map(({ fingerprint, alias, deviceModel, deviceType, address, port }) => ({ fingerprint, alias, deviceModel, deviceType, address, port })),
      messages: this.messages.slice(0, 50),
      pinWait: this.pinWait ? { alias: this.pinWait.peer.alias, wrong: this.pinWait.wrong, count: this.pinWait.items.length } : null,
    };
  }

  clearMessages() { this.messages = []; this.engine.change(); }
}

module.exports = { LocalSend, messageOf, LS_PORT, LS_GROUP, API };
