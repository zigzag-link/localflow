'use strict';
// Update checking/downloading on top of electron-updater. The update address is entered by the user;
// nothing is contacted until one is set. The app itself never needs the internet to transfer files.
const { EventEmitter } = require('events');

const CHECK_EVERY_MS = 6 * 60 * 60 * 1000;
const FIRST_CHECK_DELAY_MS = 5 * 1000;

function isLocalHost(h) {
  if (h === 'localhost' || h === '[::1]') return true;
  const o = h.split('.').map(Number);
  if (o.length !== 4 || o.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return false;
  return o[0] === 127 || o[0] === 10 || (o[0] === 192 && o[1] === 168) || (o[0] === 172 && o[1] >= 16 && o[1] <= 31);
}

// Accepts "owner/repo" (GitHub Releases) or a web address of the folder that holds latest.yml.
// Returns '' for empty input. Throws Error('update-invalid' | 'update-https').
function normalizeUpdateUrl(input) {
  const v = String(input || '').trim();
  if (!v) return '';
  if (/^[\w.-]+\/[\w.-]+$/.test(v)) return `https://github.com/${v}/releases/latest/download/`;
  let u;
  try { u = new URL(v); } catch { throw new Error('update-invalid'); }
  if (u.protocol !== 'https:' && !(u.protocol === 'http:' && isLocalHost(u.hostname))) {
    throw new Error(u.protocol === 'http:' ? 'update-https' : 'update-invalid');
  }
  u.search = ''; u.hash = '';
  let href = u.href.replace(/latest\.yml$/i, '');
  if (!href.endsWith('/')) href += '/';
  return href;
}

class Updater extends EventEmitter {
  constructor({ version, getSettings, autoUpdater, isPackaged }) {
    super();
    this.version = version;
    this.getSettings = getSettings;
    this.isPackaged = isPackaged;
    this.au = autoUpdater || require('electron-updater').autoUpdater;
    this.au.autoDownload = true;
    this.au.autoInstallOnAppQuit = false; // only when the user clicks "Restart and install", as the texts say
    this.au.allowDowngrade = false;
    this.au.allowPrerelease = false;
    try {
      // use the semver copy electron-updater itself uses, otherwise its instanceof checks reject our version object
      const { SemVer } = require(require.resolve('semver', { paths: [require('path').dirname(require.resolve('electron-updater'))] }));
      this.au.currentVersion = new SemVer(version);
    } catch { /* keep the app's own version */ }
    if (process.env.LF_UPDATE_TEST === '1') this.au.forceDevUpdateConfig = true;
    this.state = { status: 'idle', version: null, percent: 0, transferred: 0, total: 0, bytesPerSecond: 0, error: null, checkedAt: 0 };
    this.url = '';
    let found = null; // told when its download begins: one that is already on the disk only becomes ready
    this.au.on('checking-for-update', () => this.set({ status: 'checking', error: null }));
    this.au.on('update-available', (i) => { this.set({ status: 'downloading', version: i.version, percent: 0 }); found = i; });
    this.au.on('update-not-available', () => this.set({ status: 'uptodate', checkedAt: Date.now(), version: null }));
    this.au.on('download-progress', (p) => {
      this.set({ status: 'downloading', percent: p.percent, transferred: p.transferred, total: p.total, bytesPerSecond: p.bytesPerSecond });
      if (found) { this.emit('available', found); found = null; }
    });
    this.au.on('update-downloaded', (i) => { this.set({ status: 'downloaded', version: i.version, percent: 100, checkedAt: Date.now() }); this.emit('downloaded', i); });
    this.au.on('error', (e) => this.set({ status: 'error', error: String(e && e.message ? e.message : e).split('\n')[0].slice(0, 200) }));
  }

  set(patch) {
    Object.assign(this.state, patch);
    this.emit('change');
  }

  // Applies the address saved in settings. Returns the normalised address ('' = updates off).
  configure(input) {
    this.url = normalizeUpdateUrl(input);
    if (this.url) this.au.setFeedURL({ provider: 'generic', url: this.url, channel: 'latest' });
    if (!this.url) this.set({ status: 'idle', error: null, version: null });
    return this.url;
  }

  async check() {
    if (!this.url) { this.set({ status: 'error', error: 'update-no-url' }); return this.state; }
    if (['checking', 'downloading', 'downloaded'].includes(this.state.status)) return this.state;
    if (!this.isPackaged && process.env.LF_UPDATE_TEST !== '1') { this.set({ status: 'error', error: 'update-dev' }); return this.state; }
    try {
      await this.au.checkForUpdates();
    } catch (e) {
      this.set({ status: 'error', error: String(e.message || e).split('\n')[0].slice(0, 200) });
    }
    return this.state;
  }

  install() {
    if (this.state.status !== 'downloaded') throw new Error('No update is ready to install');
    this.au.quitAndInstall(true, true);
  }

  startAuto() {
    const tick = () => { const s = this.getSettings(); if (s.autoUpdate && this.url) this.check(); };
    setTimeout(tick, FIRST_CHECK_DELAY_MS).unref();
    setInterval(tick, CHECK_EVERY_MS).unref();
  }
}

module.exports = { Updater, normalizeUpdateUrl, isLocalHost };
