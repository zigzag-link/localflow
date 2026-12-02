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

function normalizePeer(info, address) {
  return {
    fingerprint: String(info.fingerprint || ''),
    alias: String(info.alias || 'LocalSend').slice(0, 60),
    deviceModel: info.deviceModel ? String(info.deviceModel).slice(0, 60) : null,
    deviceType: DEVICE_TYPES.has(info.deviceType) ? info.deviceType : 'desktop',
    version: String(info.version || '2.0'),
    port: Number(info.port) || LS_PORT,
    protocol: info.protocol === 'http' ? 'http' : 'https',
    download: !!info.download,
    address,
    lastSeen: Date.now(),
  };
}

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
    const s = this.session;
    if (s && s.status === 'active' && now - s.lastActivity > SESSION_IDLE_MS) this.endSession('error', 'The sender stopped responding');
    for (const [ip, list] of this.rate) if (!list.some((x) => now - x < 60000)) this.rate.delete(ip);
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
    let info;
    try { info = JSON.parse(msg.toString('utf8')); } catch { return; }
    if (!info || typeof info !== 'object' || !info.fingerprint || info.fingerprint === this.fingerprint) return;
    const peer = normalizePeer(info, rinfo.address);
    this.addPeer(peer);
    // Each interface socket hears the same announce: answer it once.
    if ((info.announce === true || info.announcement === true) && Date.now() - (this.answered.get(peer.fingerprint) || 0) > 2000) {
      this.answered.set(peer.fingerprint, Date.now());
      // Answer over HTTP first; fall back to a multicast reply.
      this.request(peer, 'POST', `${API}/register`, this.info()).catch(() => this.announceOn(sock, false));
    }
  }

  addPeer(peer) {
    const old = this.peers.get(peer.fingerprint);
    this.peers.set(peer.fingerprint, { ...old, ...peer });
    if (!old) this.engine.change();
  }

  // ---------- client requests to other LocalSend devices ----------
  request(peer, method, urlPath, body, timeout = 5000) {
    return new Promise((resolve, reject) => {
      const data = body ? Buffer.from(JSON.stringify(body)) : null;
      const mod = peer.protocol === 'http' ? http : https;
      const req = mod.request({
        host: peer.address, port: peer.port, path: urlPath, method, timeout,
        rejectUnauthorized: false, // LocalSend devices use self-signed certificates
        headers: data ? { 'Content-Type': 'application/json', 'Content-Length': data.length } : {},
      }, (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          let parsed = null;
          try { parsed = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { /* empty */ }
          resolve({ status: res.statusCode, body: parsed });
        });
      });
      req.on('timeout', () => req.destroy(new Error('Timed out')));
      req.on('error', reject);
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
      if (body.fingerprint && body.fingerprint !== this.fingerprint) this.addPeer(normalizePeer(body, ip));
      return send(res, 200, this.info());
    }
    if (p === `${API}/prepare-upload` && req.method === 'POST') return this.prepareUpload(req, res, ip);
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

  async prepareUpload(req, res, ip) {
    if (this.limited(ip)) { req.resume(); return send(res, 429, { message: 'Too many requests' }); }
    let body;
    try { body = await readBody(req, 8 * 1024 * 1024); } catch { return send(res, 400, { message: 'Invalid body' }); }
    const files = body && typeof body.files === 'object' && body.files ? body.files : null;
    if (!files || !Object.keys(files).length || Object.keys(files).length > 5000) return send(res, 400, { message: 'Invalid body' });
    const sender = normalizePeer(body.info || {}, ip);
    if (sender.fingerprint && sender.fingerprint !== this.fingerprint) this.addPeer(sender);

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

    // Unauthenticated sender: always ask, regardless of auto-accept for paired devices.
    const s = this.session = { id: rid(), ip, sender, status: 'pending', files: new Map(), lastActivity: Date.now() };
    const offer = this.engine.addExternalOffer({ deviceName: `${sender.alias} (LocalSend)`, files: list.map((f) => ({ name: f.name, size: f.size })), total });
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
    for (const f of list) {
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

  snapshot() {
    return {
      port: this.port,
      fingerprint: this.fingerprint,
      peers: [...this.peers.values()].map(({ fingerprint, alias, deviceModel, deviceType, address, port }) => ({ fingerprint, alias, deviceModel, deviceType, address, port })),
      messages: this.messages.slice(0, 50),
    };
  }

  clearMessages() { this.messages = []; this.engine.change(); }
}

module.exports = { LocalSend, messageOf, LS_PORT, LS_GROUP, API };
