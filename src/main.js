'use strict';
const { app, BrowserWindow, ipcMain, dialog, shell, Notification, Tray, Menu, nativeImage, nativeTheme, session } = require('electron');
const path = require('path');
const fs = require('fs');
const QRCode = require('qrcode');
const { Engine, expandPaths } = require('./engine');
const diagnostics = require('./diagnostics');
const { Updater, normalizeUpdateUrl } = require('./updater');
const I18N = require('../renderer/i18n');

if (!app.requestSingleInstanceLock()) { app.quit(); }

// Installed from the Microsoft Store: the Store updates the app, and Windows Settings holds the startup switch.
const STORE = !!process.windowsStore;

let win = null;
let tray = null;
let engine = null;
let quitting = false;
let qrAddr = null;
let qrCache = { key: '', dataUrl: '' };
let diskCache = { at: 0, value: null };
let health = { firewall: 'unknown', category: null, at: 0 };
let updater = null;

async function refreshHealth() {
  const addr = engine.snapshot().addresses.find((a) => a.address === qrAddr) || engine.snapshot().addresses[0];
  health = await diagnostics.health(process.execPath, addr?.iface);
  engine.change();
}

const ICON = path.join(__dirname, '..', 'build', 'icon.png');
const language = () => { const l = engine.settings.language === 'auto' ? app.getLocale().split('-')[0] : engine.settings.language; return I18N[l] ? l : 'en'; };
const t = (key, v = {}) => Object.entries(v).reduce((s, [a, b]) => s.replace(`{${a}}`, () => b), I18N[language()][key]);

function showWindow() {
  if (!win) createWindow();
  if (win.isMinimized()) win.restore();
  win.show();
  win.focus();
}

// Opens a page of the app. A new window has to load first, or it misses the message.
function openView(view) {
  showWindow();
  const { webContents } = win;
  if (webContents.isLoading()) webContents.once('did-finish-load', () => webContents.send('nav', view)); else webContents.send('nav', view);
}

function createWindow() {
  win = new BrowserWindow({
    width: 1120, height: 740, minWidth: 900, minHeight: 600, show: false,
    title: 'LocalFlow', icon: ICON, autoHideMenuBar: true, backgroundColor: '#0A1020',
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: true },
  });
  win.removeMenu();
  win.loadFile(path.join(__dirname, '..', 'renderer', 'index.html'));
  win.once('ready-to-show', () => win.show());
  win.on('close', (e) => {
    if (!quitting) { e.preventDefault(); win.hide(); }
  });
  win.on('closed', () => { win = null; });
  // Never navigate away from the app or open arbitrary windows
  win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  win.webContents.on('will-navigate', (e) => e.preventDefault());
}

async function diskInfo() {
  if (Date.now() - diskCache.at < 10000 && diskCache.value) return diskCache.value;
  let value = null;
  try {
    const st = await fs.promises.statfs(engine.settings.downloadDir);
    value = { free: st.bavail * st.bsize, total: st.blocks * st.bsize };
  } catch { /* unknown */ }
  diskCache = { at: Date.now(), value };
  return value;
}

let shareQr = { key: '', dataUrl: null };

async function buildState() {
  const snap = engine.snapshot();
  const addrs = snap.addresses;
  if (!qrAddr || !addrs.find((a) => a.address === qrAddr)) qrAddr = addrs[0]?.address || null;
  snap.qrAddress = qrAddr;
  snap.qrUrl = qrAddr ? `http://${qrAddr}:${snap.port}/?c=${snap.code}` : null;
  snap.address = qrAddr ? `http://${qrAddr}:${snap.port}` : null;
  if (snap.qrUrl) {
    if (qrCache.key !== snap.qrUrl) {
      qrCache = { key: snap.qrUrl, dataUrl: await QRCode.toDataURL(snap.qrUrl, { margin: 1, width: 360, errorCorrectionLevel: 'M', color: { dark: '#0B1226', light: '#FFFFFF' } }) };
    }
    snap.qr = qrCache.dataUrl;
  }
  if (snap.share && qrAddr) {
    snap.shareUrl = `http://${qrAddr}:${snap.port}/share/${snap.share.token}/`;
    if (shareQr.key !== snap.shareUrl) shareQr = { key: snap.shareUrl, dataUrl: await QRCode.toDataURL(snap.shareUrl, { margin: 1, width: 280, errorCorrectionLevel: 'M', color: { dark: '#0B1226', light: '#FFFFFF' } }) };
    snap.shareQr = shareQr.dataUrl;
  }
  snap.disk = await diskInfo();
  snap.health = health;
  snap.store = STORE;
  snap.update = updater ? { ...updater.state, url: updater.url } : null;
  snap.lang = language();
  snap.systemDark = nativeTheme.shouldUseDarkColors;
  return snap;
}

let pushing = false;
let changed = false; // since the push that is running: the disk or the QR code can keep it waiting
async function push() {
  changed = true;
  if (pushing) return;
  pushing = true;
  while (changed && win && !win.isDestroyed()) {
    changed = false;
    try { win.webContents.send('state', await buildState()); } catch { /* window closing */ }
  }
  pushing = false;
}

// more: { chat } for a message, the device that wrote it. { error } is added to the text, in the app's language.
function toast(kind, text, more) {
  if (win && !win.isDestroyed()) win.webContents.send('toast', { kind, text, ...more });
}

function handle(name, fn) {
  ipcMain.handle(name, async (_e, ...args) => {
    try { return { ok: true, data: await fn(...args) }; } catch (e) { return { ok: false, error: e.message || String(e) }; }
  });
}

function applyAutostart() {
  if (!app.isPackaged || STORE) return;
  app.setLoginItemSettings({ openAtLogin: !!engine.settings.launchAtStartup, args: ['--hidden'] });
}

function registerIpc() {
  handle('state:get', () => buildState());
  handle('settings:set', (patch) => {
    patch = { ...(patch || {}) };
    if ('updateUrl' in patch) patch.updateUrl = normalizeUpdateUrl(patch.updateUrl); // throws on a bad address, nothing is saved
    engine.setSettings(patch);
    if ('updateUrl' in patch) updater.configure(patch.updateUrl);
    if (patch && 'launchAtStartup' in patch) applyAutostart();
    if (patch && 'downloadDir' in patch) diskCache.at = 0;
    if ('language' in patch) setTrayMenu();
    return true;
  });
  handle('dialog:folder', async () => {
    const r = await dialog.showOpenDialog(win, { properties: ['openDirectory', 'createDirectory'], defaultPath: engine.settings.downloadDir });
    return r.canceled ? null : r.filePaths[0];
  });
  handle('dialog:files', async () => {
    const r = await dialog.showOpenDialog(win, { properties: ['openFile', 'multiSelections'] });
    return r.canceled ? [] : r.filePaths;
  });
  handle('dialog:dirs', async () => {
    const r = await dialog.showOpenDialog(win, { properties: ['openDirectory', 'multiSelections'] });
    return r.canceled ? [] : r.filePaths;
  });
  handle('files:describe', async (paths) => {
    const out = [];
    for (const p of paths || []) {
      try {
        const st = await fs.promises.stat(p);
        if (st.isDirectory()) {
          const files = await expandPaths([p]);
          out.push({ path: p, name: path.basename(p), isDir: true, count: files.length, size: files.reduce((a, f) => a + f.size, 0) });
        } else if (st.isFile()) {
          out.push({ path: p, name: path.basename(p), isDir: false, count: 1, size: st.size });
        }
      } catch { /* skip unreadable */ }
    }
    return out;
  });
  handle('shell:openFolder', () => shell.openPath(engine.settings.downloadDir));
  handle('shell:showItem', (p) => { if (p && fs.existsSync(p)) shell.showItemInFolder(p); else shell.openPath(engine.settings.downloadDir); });
  handle('shell:hotspot', () => shell.openExternal('ms-settings:network-mobilehotspot'));
  handle('shell:firewall', () => shell.openExternal('ms-settings:windowsdefender'));
  handle('shell:startup', () => shell.openExternal('ms-settings:startupapps'));
  handle('pair:resolve', (id, approve) => engine.resolvePair(id, approve));
  handle('offer:resolve', (id, accept, fileIds) => engine.resolveOffer(id, accept, fileIds));
  handle('transfer:cancel', (id) => engine.cancel(id));
  handle('transfer:retry', (id) => engine.retry(id));
  handle('history:clear', () => engine.clearHistory());
  handle('device:remove', (id) => engine.removeDevice(id));
  handle('device:rename', (id, name) => engine.renameDevice(id, name));
  handle('send:phone', (deviceId, paths) => engine.queueFiles(deviceId, paths));
  handle('send:peer', (deviceId, paths) => engine.sendToPeer(deviceId, paths));
  handle('outbox:remove', (id) => engine.removeOutbox(id));
  handle('outbox:clear', () => engine.clearOutbox());
  handle('peer:pair', (address, port, code) => engine.pairWithPeer(address, Number(port), String(code).trim()));
  handle('peer:manual', (address, port) => engine.addManualPeer(String(address).trim(), Number(port) || undefined));
  handle('qr:address', (addr) => { qrAddr = addr; qrCache.key = ''; engine.change(); refreshHealth(); });
  handle('diag:run', async () => { await refreshHealth(); return { health, disk: await diskInfo() }; });
  handle('diag:fix', async () => {
    const ok = await diagnostics.fixFirewall(process.execPath, health.category);
    await refreshHealth();
    return { granted: ok, health };
  });
  handle('chat:sendText', (id, text) => { engine.sendChatText(id, text); });
  handle('chat:sendFiles', (id, paths) => engine.sendChatFiles(id, paths));
  handle('chat:sendImage', async (id, b64, mime) => {
    const ext = { 'image/png': '.png', 'image/jpeg': '.jpg', 'image/gif': '.gif', 'image/webp': '.webp' }[mime];
    if (!ext) throw new Error('Unsupported image type');
    const buf = Buffer.from(String(b64), 'base64');
    if (!buf.length || buf.length > 25 * 1024 * 1024) throw new Error('Image is empty or larger than 25 MB');
    const dir = path.join(engine.settings.downloadDir, 'Chat');
    await fs.promises.mkdir(dir, { recursive: true });
    const stamp = new Date().toLocaleString('sv').replace(/[: ]/g, '-'); // 2026-12-31-23-59-59, by this computer's clock
    const file = path.join(dir, `Pasted-${stamp}-${Math.random().toString(36).slice(2, 6)}${ext}`);
    await fs.promises.writeFile(file, buf);
    return engine.sendChatFiles(id, [file]);
  });
  handle('chat:delete', (id) => engine.deleteChat(id));
  handle('chat:clear', (id) => engine.clearChat(id));
  handle('chat:read', (id) => engine.markChatRead(id));
  handle('shell:openUrl', (url) => {
    const u = new URL(String(url));
    if (u.protocol !== 'http:' && u.protocol !== 'https:') throw new Error('Only web links can be opened');
    return shell.openExternal(u.href);
  });
  handle('update:check', () => updater.check());
  handle('update:install', () => { quitting = true; updater.install(); });
  handle('shell:network', () => shell.openExternal('ms-settings:network-status'));
  handle('code:rotate', () => engine.rotateCode());
  handle('ls:clearMessages', () => engine.ls?.clearMessages());
  const ls = () => { if (!engine.ls) throw new Error('LocalSend support could not start. See the error log.'); return engine.ls; };
  handle('ls:send', (fp, paths) => ls().sendFiles(fp, paths));
  handle('ls:sendText', (fp, text, pin) => ls().sendText(fp, text, pin || undefined));
  handle('ls:pin', (pin) => ls().submitPin(pin));
  handle('share:start', (paths, opts) => engine.share.start(paths, opts));
  handle('share:stop', () => engine.share.stop());
  handle('share:decide', (ip, accept) => engine.share.decide(ip, accept));
  handle('ls:scan', () => ls().scan());
  handle('ls:add', (address, port) => ls().addManual(address, port));
}

function createTray() {
  tray = new Tray(nativeImage.createFromPath(ICON).resize({ width: 16, height: 16 }));
  tray.setToolTip('LocalFlow');
  setTrayMenu();
  tray.on('click', showWindow);
}

function setTrayMenu() {
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: t('main.open'), click: showWindow },
    { label: t('main.downloads'), click: () => shell.openPath(engine.settings.downloadDir) },
    { type: 'separator' },
    { label: t('main.quit'), click: () => { quitting = true; app.quit(); } },
  ]));
}

app.on('second-instance', showWindow);

app.whenReady().then(async () => {
  // With any language set here, Electron may download its spelling dictionary from a Google server.
  // Turning the checker off (spellcheck: false, setSpellCheckerEnabled) does not stop that download.
  session.defaultSession.setSpellCheckerLanguages([]);
  engine = new Engine({
    dataDir: app.getPath('userData'),
    downloadsDir: path.join(app.getPath('downloads'), 'LocalFlow'),
    deviceName: require('os').hostname(),
    version: require('../package.json').version,
    phoneDir: path.join(__dirname, '..', 'phone'),
  });
  try {
    await engine.start();
  } catch (e) {
    dialog.showErrorBox('LocalFlow', `Could not start the local transfer service:\n${e.message}`);
    app.quit();
    return;
  }
  registerIpc();
  createTray();
  applyAutostart();
  // small pictures for the phone's Receive list, from Windows' own thumbnail cache
  engine.thumbnailer = async (p) => {
    try {
      const img = await nativeImage.createThumbnailFromPath(p, { width: 160, height: 160 });
      return img.isEmpty() ? null : img.toJPEG(75);
    } catch { return null; }
  };
  engine.on('change', push);
  engine.confirmMove = async (dev, address) => {
    if (!win) createWindow();
    const r = await dialog.showMessageBox(win, { type: 'question', title: 'LocalFlow', message: t('main.newAddress', { name: dev.name, address }), buttons: [t('modal.deny'), t('modal.approve')], defaultId: 0, cancelId: 0, noLink: true });
    return r.response === 1;
  };
  if (!STORE) {
    updater = new Updater({ version: require('../package.json').version, getSettings: () => engine.settings, isPackaged: app.isPackaged });
    try { updater.configure(engine.settings.updateUrl); } catch { engine.settings.updateUrl = ''; }
    updater.on('change', () => engine.change());
    const updNote = (body) => {
      if (!engine.settings.notifications || !Notification.isSupported()) return;
      const n = new Notification({ title: 'LocalFlow', body, icon: ICON });
      n.on('click', () => openView('home'));
      n.show();
    };
    updater.on('available', (info) => updNote(t('main.updFound', { v: info.version })));
    updater.on('downloaded', (info) => updNote(t('main.updReady', { v: info.version })));
    updater.startAuto();
  }
  refreshHealth();
  setInterval(refreshHealth, 90000).unref();
  nativeTheme.on('updated', push);
  engine.on('attention', (ev) => {
    if (ev.type === 'pair' && engine.settings.notifications && Notification.isSupported()) {
      const { name } = ev.request;
      const n = new Notification({ title: 'LocalFlow', body: t('main.pair', { name }), icon: ICON });
      n.on('click', showWindow);
      n.show();
    }
    if (!win) createWindow(); // started with Windows: nothing else shows the question
    else if (!win.isVisible()) win.show();
    win.flashFrame(true);
  });
  engine.on('chat', ({ message, deviceName }) => {
    const body = message.kind === 'text' ? message.text.slice(0, 140) : message.file.name;
    if (win && win.isFocused()) { toast('info', `${deviceName}: ${body}`, { chat: message.deviceId }); return; }
    if (engine.settings.notifications && Notification.isSupported()) {
      const n = new Notification({ title: deviceName || 'LocalFlow', body, icon: ICON });
      n.on('click', () => openView('chat'));
      n.show();
    }
    win?.flashFrame(true);
  });
  engine.on('lsMessage', ({ from, text }) => {
    if (win && win.isFocused()) { toast('info', `${from}: ${text.slice(0, 140)}`); return; }
    if (engine.settings.notifications && Notification.isSupported()) {
      const n = new Notification({ title: from, body: text.slice(0, 140), icon: ICON });
      n.on('click', () => openView('receive'));
      n.show();
    }
    win?.flashFrame(true);
  });
  // Files that finish close together are reported together, once the burst ends: 1000 photos give
  // one toast and one Windows notification, not 1000 of each.
  const finished = { done: [], failed: [], timer: null };
  engine.on('notify', ({ type, transfer }) => {
    if (type !== 'done' && type !== 'error') return;
    (type === 'done' ? finished.done : finished.failed).push(transfer);
    clearTimeout(finished.timer);
    finished.timer = setTimeout(reportFinished, 800);
  });
  function reportFinished() {
    const { done, failed } = finished;
    finished.done = []; finished.failed = [];
    if (done.length === 1) toast('success', `${done[0].direction === 'in' ? '↓' : '↑'} ${done[0].name}`);
    else if (done.length) toast('success', t('main.moved', { n: done.length }));
    if (failed.length === 1) toast('error', `${failed[0].name}: `, { error: failed[0].error });
    else if (failed.length) toast('error', t('main.failed', { n: failed.length }), { error: failed[0].error });
    const got = done.filter((x) => x.direction === 'in');
    if (got.length && engine.settings.notifications && Notification.isSupported() && !(win && win.isFocused())) {
      const last = got[got.length - 1];
      const n = new Notification({ title: 'LocalFlow', body: got.length === 1 ? last.name : t('main.got', { n: got.length }), icon: ICON });
      n.on('click', () => shell.showItemInFolder(last.savedPath || engine.settings.downloadDir));
      n.show();
    }
  }
  if (!process.argv.includes('--hidden')) createWindow();
});

app.on('before-quit', () => { quitting = true; });
app.on('window-all-closed', () => { /* keep running in the tray */ });
app.on('will-quit', () => { engine?.stop().catch(() => {}); });

module.exports = { getWindow: () => win, getEngine: () => engine, _setHealth: (h) => { health = h; engine.change(); } };
