'use strict';
// Run: npx electron test/window.test.js
// The app's own window: the real src/main.js, the real bridge to the page, real mouse clicks and a real
// drag. Everything stays on this computer: a profile of its own, no other devices, loopback only.
const { app, BrowserWindow, Notification, Tray } = require('electron');
const path = require('path');
const fs = require('fs');
const os = require('os');
const net = require('net');
const http = require('http');
const assert = require('assert');

for (const old of fs.readdirSync(os.tmpdir()).filter((n) => n.startsWith('lf-window-'))) { // a run cannot delete its own: they are in use until it has ended
  try { fs.rmSync(path.join(os.tmpdir(), old), { recursive: true, force: true }); } catch { /* another run is using it */ }
}
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-window-'));
const dir = (name) => { const d = path.join(tmp, name); fs.mkdirSync(d, { recursive: true }); return d; };
app.setPath('userData', dir('data')); // before main.js, which takes the one-copy-only lock of this profile
app.setPath('downloads', dir('downloads'));
fs.writeFileSync(path.join(tmp, 'data', 'settings.json'), JSON.stringify({ language: 'en', theme: 'light' }));

os.networkInterfaces = () => ({ 'Wi-Fi': [{ family: 'IPv4', address: '192.168.1.5' }], Ethernet: [{ family: 'IPv4', address: '10.0.0.5' }] });
const listen = net.Server.prototype.listen;
net.Server.prototype.listen = function (port, host, ...rest) { return listen.call(this, port, host === '0.0.0.0' ? '127.0.0.1' : host, ...rest); };
const engineModule = require('../src/engine');
engineModule.Engine = class extends engineModule.Engine {
  constructor(options) { super({ ...options, discovery: false, localsend: { port: 0, multicast: false } }); }
  start(port = 0) { return super.start(port); } // the usual port may belong to the LocalFlow of whoever runs the tests
};
BrowserWindow.prototype.show = function () { // whoever runs the tests sees nothing of it and can go on working
  this.setOpacity(0);
  this.setIgnoreMouseEvents(true);
  this.setSkipTaskbar(true);
  this.showInactive();
};
BrowserWindow.prototype.flashFrame = () => {};
let inFront = true;
BrowserWindow.prototype.isFocused = () => inFront;
const notes = []; // Windows notifications and the tray menu are kept here; nothing is shown
Notification.prototype.show = function () { notes.push(this); };
let trayMenu = null;
Tray.prototype.setContextMenu = (menu) => { trayMenu = menu; };
process.argv.push('--hidden'); // as when it starts with Windows: no window yet
const main = require('../src/main');

const files = { photo: path.join(dir('files'), 'photo.jpg'), folder: dir('files/مجلد') };
fs.writeFileSync(files.photo, 'IMG');
fs.writeFileSync(path.join(files.folder, 'رسالة.txt'), 'TEXT');

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(fn, what, ms = 3000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(50)) { const v = await fn(); if (v) return v; }
  throw new Error('waited too long for ' + what);
}
const page = (code) => main.getWindow().webContents.executeJavaScript(code, true);
const cdp = (method, params) => main.getWindow().webContents.debugger.sendCommand(method, params);
const shows = (sel) => page(`[...document.querySelectorAll(${JSON.stringify(sel)})].map((e) => e.innerText.trim()).join('\\n')`);
const toasts = () => shows('.toast');

// A press in the middle of the button. It has to be on the screen with nothing on top of it.
async function click(sel) {
  const at = await until(() => page(`(() => {
    const e = document.querySelector(${JSON.stringify(sel)}); if (!e || e.disabled) return null;
    e.scrollIntoView({ block: 'center' });
    const b = e.getBoundingClientRect(); const x = b.x + b.width / 2; const y = b.y + b.height / 2;
    return e.contains(document.elementFromPoint(x, y)) ? { x, y } : null;
  })()`), 'a button that can be pressed: ' + sel);
  for (const type of ['mousePressed', 'mouseReleased']) await cdp('Input.dispatchMouseEvent', { type, ...at, button: 'left', clickCount: 1 });
}
const faults = []; // errors inside the page, which nobody sees otherwise
async function opened() { // the window is there and can be used
  await until(() => main.getWindow() && page('!!document.querySelector(".shell")'), 'the window', 20000);
  main.getWindow().webContents.on('console-message', (e) => { if (e.level === 'error') faults.push(e.message); });
  main.getWindow().webContents.debugger.attach('1.3');
  await until(() => page('!document.querySelector("#splash")'), 'the end of the splash screen', 10000);
}
const emptyList = () => page(`document.querySelector('[data-act="clear-queue"]')?.click()`);
async function drop(...paths) {
  for (const type of ['dragEnter', 'dragOver', 'drop']) await cdp('Input.dispatchDragEvent', { type, x: 600, y: 300, data: { items: [], files: paths, dragOperationsMask: 1 } });
}
function phone(method, url, body, token) {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: '127.0.0.1', port: main.getEngine().port, method, path: url, headers: token ? { 'x-lf-token': token } : {} }, (res) => {
      const parts = []; res.on('data', (d) => parts.push(d)); res.on('end', () => resolve(JSON.parse(Buffer.concat(parts))));
    });
    req.on('error', reject); req.end(body && JSON.stringify(body));
  });
}
async function focus(on) { // in front of the user, or behind another window
  inFront = on;
  await page(`document.hasFocus = () => ${on}; ${on} && window.dispatchEvent(new Event('focus')); 0`);
}
async function pair(name, kind) {
  const { requestId } = await phone('POST', '/api/pair/request', { code: main.getEngine().code, name, kind });
  await click(`[data-act="pair-yes"][data-id="${requestId}"]`);
  return (await phone('GET', '/api/pair/status?id=' + requestId)).token;
}

// They run in this order in one window, and all of them run even when one fails.
const tests = [];
const test = (name, fn) => tests.push([name, fn]);

test('started with Windows, so without a window: a phone that wants to connect opens it', async () => {
  assert.strictEqual(main.getWindow(), null);
  await phone('POST', '/api/pair/request', { code: main.getEngine().code, name: 'Early phone' });
  await until(() => main.getWindow(), 'a window');
  await opened();
  await until(async () => /Early phone/.test(await shows('.modal')), 'the question');
  await click('[data-act="pair-no"]');
  assert.match(notes.at(-1).body, /Early phone wants to connect/);
});

test('the welcome guide stays after the phone is approved, says so, and ends with its own last button', async () => {
  await click('[data-act="wiz-next"]');
  await click('[data-act="wiz-next"]');
  await pair('Test phone');
  await until(async () => /Connected: Test phone/.test(await shows('.wizard')), 'the guide to say that the phone is connected');
  await click('[data-act="wiz-next"]');
  await click('[data-act="wiz-finish"]');
  await until(async () => main.getEngine().settings.onboarded && !(await shows('.modal')), 'the guide to end');
});

test('a file and a folder dragged from Windows land on the Send list', async () => {
  await drop(files.photo, files.folder);
  await until(async () => /photo\.jpg[\s\S]*مجلد[\s\S]*1 file\(s\)/.test(await shows('main .list')), 'the dropped file and folder');
});

test('files dropped while a field has the keyboard show on the Send list too', async () => {
  await click('[data-act="nav"][data-view="send"]');
  await emptyList();
  await click('#ls-share-pin');
  await cdp('Input.insertText', { text: '12' });
  await drop(files.photo);
  await until(async () => /photo\.jpg/.test(await shows('main .list')), 'the dropped file');
  assert.strictEqual(await page('document.querySelector("#ls-share-pin").value'), '12', 'what was typed stays');
});

test('an empty folder is not announced as ready for the phone', async () => {
  await emptyList();
  await drop(dir('files/empty'));
  await click('[data-act="do-send"]');
  await until(async () => /No files to send/.test(await toasts()), 'the app to say that there is nothing to send');
});

test('a help answer stays open when the app updates the page', async () => {
  await click('[data-act="nav"][data-view="help"]');
  await click('.faq:nth-child(3) summary');
  main.getEngine().change();
  await sleep(400);
  assert.strictEqual(await page('document.querySelector(".faq:nth-child(3)").open'), true);
});

test('choosing another network changes the code to scan at once', async () => {
  await click('[data-act="nav"][data-view="home"]');
  const before = await page('document.querySelector(".qr img").src');
  await page(`(() => { const e = document.querySelector('[data-change="qr-address"]'); e.focus(); e.value = [...e.options].find((o) => !o.selected).value; e.dispatchEvent(new Event('change', { bubbles: true })); })()`);
  await until(async () => before !== await page('document.querySelector(".qr img").src'), 'another code');
});

test('a message from another phone is not hidden by an open chat', async () => {
  await focus(true);
  const second = await pair('Second phone');
  await click('[data-act="nav"][data-view="chat"]');
  assert.match(await shows('.chat-head'), /Test phone/);
  await phone('POST', '/api/chat/send', { text: 'Hello from the second one' }, second);
  await until(async () => /Second phone: Hello/.test(await toasts()), 'a word about the message');
  await until(async () => /1/.test(await shows('.nav[data-view="chat"] .badge')), 'the number beside Chat');
});

test('a message that came while the window was behind another one is read once the window is back', async () => {
  const devices = main.getEngine().devices;
  await click('[data-act="nav"][data-view="chat"]');
  await focus(false);
  await phone('POST', '/api/chat/send', { text: 'Are you there?' }, devices[0].token);
  await until(async () => /Are you there/.test(await shows('#chat-list')), 'the message');
  assert.strictEqual(main.getEngine().snapshot().chatUnread[devices[0].id], 1, 'not seen yet');
  await focus(true);
  await until(() => !main.getEngine().snapshot().chatUnread[devices[0].id], 'the message to count as read');
});

test('messages show while the user is writing one, also after the phone slept or another phone joined', async () => {
  const engine = main.getEngine();
  await click('[data-act="nav"][data-view="chat"]');
  await click('#chat-input');
  await cdp('Input.insertText', { text: 'half a sent' });
  engine.devices[0].lastSeen = Date.now() - 60000;
  engine.change();
  await until(async () => /Offline/.test(await shows('.chat-head')), 'the phone to count as offline');
  await phone('POST', '/api/chat/send', { text: 'Awake again' }, engine.devices[0].token);
  await until(async () => /Awake again/.test(await shows('#chat-list')), 'the message');
  await until(async () => /Online/.test(await shows('.chat-head')), 'the phone to count as online');
  await pair('Third phone');
  await phone('POST', '/api/chat/send', { text: 'Still here' }, engine.devices[0].token);
  await until(async () => /Still here/.test(await shows('#chat-list')), 'the next message');
  await cdp('Input.insertText', { text: 'ence' });
  assert.strictEqual(await page('document.querySelector("#chat-input").value'), 'half a sentence', 'the draft and the cursor stay');
  await page('document.querySelector("#chat-input").select()');
  await cdp('Input.insertText', { text: '' });
});

test('a folder dropped on the chat is not left out in silence', async () => {
  const engine = main.getEngine();
  await click('[data-act="nav"][data-view="chat"]');
  await drop(files.photo, files.folder);
  await until(async () => /photo\.jpg/.test(await shows('#chat-list')), 'the file');
  await until(async () => /Send folders from the Send page/.test(await toasts()), 'a word about the folder');
  assert.strictEqual(engine.chatStore.data.filter((m) => m.file).length, 1);
});

test('a picture pasted in the chat is named after the time on this computer', async () => {
  const now = new Date();
  await click('[data-act="nav"][data-view="chat"]');
  await page(`(() => {
    const clipboardData = new DataTransfer();
    clipboardData.items.add(new File(['PNG'], 'image.png', { type: 'image/png' }));
    document.querySelector('#chat-input').dispatchEvent(new ClipboardEvent('paste', { clipboardData, bubbles: true, cancelable: true }));
  })()`);
  const name = await until(() => main.getEngine().chatStore.data.at(-1).file?.name.match(/^Pasted-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)-(\d+)-\w+\.png$/), 'the picture');
  const [year, month, day, hour, minute, second] = name.slice(1).map(Number);
  const late = new Date(year, month - 1, day, hour, minute, second) - now;
  assert.ok(late > -1000 && late < 60000, name[0]);
});

test('clearing the history empties the list', async () => {
  const engine = main.getEngine();
  engine.finish(engine.newTransfer({ name: 'old.jpg', size: 3, peerName: 'Test phone' }), 'done');
  await click('[data-act="nav"][data-view="transfers"]');
  await until(async () => /old\.jpg/.test(await shows('main')), 'the finished file');
  await click('[data-act="clear-history"]');
  await click('[data-act="confirm-yes"]');
  await until(async () => !/old\.jpg/.test(await shows('main')), 'the finished file to go');
});

test('a file that failed and then arrived is listed as arrived', async () => {
  const engine = main.getEngine();
  const t = engine.newTransfer({ name: 'again.jpg', size: 3, peerName: 'Test phone', direction: 'out' });
  t.retryFn = () => engine.finish(t, 'done');
  engine.finish(t, 'error', 'Connection lost');
  engine.retry(t.id);
  engine.clearFinished(); // as after a restart: the list comes from the history alone
  await click('[data-act="nav"][data-view="transfers"]');
  await until(async () => /again\.jpg/.test(await shows('main')), 'the file');
  await sleep(300);
  assert.doesNotMatch(await shows('main .list'), /Failed/);
});

test('a request is shown after scrolling by touch', async () => {
  await click('[data-act="nav"][data-view="settings"]');
  const at = (y) => cdp('Input.dispatchTouchEvent', { type: y ? 'touchMove' : 'touchEnd', touchPoints: y ? [{ x: 700, y }] : [] });
  await cdp('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: 700, y: 500 }] });
  for (let y = 480; y > 200; y -= 20) { await at(y); await sleep(16); }
  await at();
  assert.ok(await page('document.querySelector("main").scrollTop') > 0, 'the page moved');
  await phone('POST', '/api/pair/request', { code: main.getEngine().code, name: 'After a scroll' });
  await until(async () => /After a scroll/.test(await shows('.modal')), 'the question');
  await click('[data-act="pair-no"]');
});

test('a request is shown although the disk is slow to answer', async () => {
  const { statfs } = fs.promises;
  fs.promises.statfs = async (...a) => { await sleep(1500); return statfs(...a); };
  await page(`lf.call('settings:set', { downloadDir: ${JSON.stringify(dir('slow disk'))} })`); // the next update of the page asks that disk
  await sleep(500);
  await phone('POST', '/api/pair/request', { code: main.getEngine().code, name: 'During the wait' });
  await until(async () => /During the wait/.test(await shows('.modal')), 'the question', 5000);
  fs.promises.statfs = statfs;
  await click('[data-act="pair-no"]');
});

test('in Arabic: messages about errors, and the menu beside the clock', async () => {
  assert.deepStrictEqual(trayMenu.items.map((i) => i.label).filter(Boolean), ['Open LocalFlow', 'Open downloads folder', 'Quit']);
  await page(`lf.call('settings:set', { language: 'ar' })`);
  await until(() => page('document.documentElement.dir === "rtl"'), 'Arabic');
  assert.deepStrictEqual(trayMenu.items.map((i) => i.label).filter(Boolean), ['فتح LocalFlow', 'فتح مجلد التنزيلات', 'خروج']);
  const engine = main.getEngine();
  engine.finish(engine.newTransfer({ name: 'cut.jpg', size: 3, peerName: 'Test phone' }), 'error', 'Connection lost');
  await until(async () => /cut\.jpg: انقطع الاتصال/.test(await toasts()), 'the message');
  await click('[data-act="nav"][data-view="transfers"]');
  await until(async () => /انقطع الاتصال/.test(await shows('main .list')), 'the reason on the list');
  assert.doesNotMatch(await shows('main'), /Connection lost/);
  await page(`lf.call('settings:set', { language: 'en' })`);
});

test('every language can be chosen in Settings, by its own name', async () => {
  await until(() => page('document.documentElement.lang === "en"'), 'English');
  await click('[data-act="nav"][data-view="settings"]');
  const names = { en: 'English', ar: 'العربية', es: 'Español', fr: 'Français', de: 'Deutsch', it: 'Italiano', ja: '日本語', ko: '한국어' };
  const menu = () => page(`Object.fromEntries([...document.querySelectorAll('[data-set="language"] option')].map((o) => [o.value, o.textContent]))`);
  assert.deepStrictEqual(await menu(), { auto: 'System', ...names });
  for (const lang of [...Object.keys(names), 'en']) {
    await page(`(() => { const s = document.querySelector('[data-set="language"]'); s.value = '${lang}'; s.dispatchEvent(new Event('change', { bubbles: true })); })()`);
    await until(() => page(`document.documentElement.lang === '${lang}' && document.documentElement.dir === '${lang === 'ar' ? 'rtl' : 'ltr'}'`), names[lang]);
  }
});

test('System: the language of Windows if the app speaks it, otherwise English', async () => {
  const { getLocale } = app;
  for (const [windows, lang, menu] of [['de-AT', 'de', 'LocalFlow öffnen'], ['ja', 'ja', 'LocalFlow を開く'], ['zh-CN', 'en', 'Open LocalFlow'], ['ar-EG', 'ar', 'فتح LocalFlow'], ['es-419', 'es', 'Abrir LocalFlow']]) {
    app.getLocale = () => windows;
    await page(`lf.call('settings:set', { language: 'auto' })`);
    await until(() => page(`document.documentElement.lang === '${lang}'`), windows);
    assert.strictEqual(trayMenu.items[0].label, menu);
  }
  app.getLocale = getLocale;
});

test('in German: notifications and messages from outside the window', async () => {
  const engine = main.getEngine();
  await page(`lf.call('settings:set', { language: 'de' })`);
  engine.emit('attention', { type: 'pair', request: { name: 'Annas $& Handy' } });
  assert.strictEqual(notes.at(-1).body, 'Annas $& Handy möchte sich mit diesem Computer verbinden');
  inFront = false;
  for (const [name, status] of [['a.jpg', 'done'], ['b.jpg', 'done'], ['c.jpg', 'error'], ['d.jpg', 'error']]) engine.finish(engine.newTransfer({ name, size: 3, direction: 'in', peerName: 'Handy' }), status, 'Connection lost');
  await until(async () => /2 Dateien übertragen/.test(await toasts()) && /2 Dateien nicht übertragen: Verbindung unterbrochen/.test(await toasts()), 'the messages');
  assert.strictEqual(notes.at(-1).body, '2 Dateien empfangen');
  inFront = true;
  await page(`lf.call('settings:set', { language: 'en' })`);
});

test('in French: the space before a colon, the decimal comma and the French units', async () => {
  const video = path.join(dir('files'), 'video.mp4');
  fs.writeFileSync(video, Buffer.alloc(5033165));
  await page(`lf.call('settings:set', { language: 'fr' })`);
  await drop(video);
  await until(async () => /video\.mp4[\s\S]*4,8 Mo/.test(await shows('main .list')), 'the size in French');
  assert.match(await shows('.brand'), /Réseau\u00a0: /);
  await emptyList();
  await page(`lf.call('settings:set', { language: 'en' })`);
});

test('the time left in the units of each language, not "1m 35s" in Korean', async () => {
  const engine = main.getEngine();
  const t = engine.newTransfer({ name: 'slow.mp4', size: 9e8, done: 1e8, speed: 1e6, eta: 95, peerName: 'Test phone' });
  await click('[data-act="nav"][data-view="transfers"]');
  const shown = async () => (await shows('main .list')).replace(/[\u2066-\u2069]/g, '').replace(/\s/g, ' ');
  try {
    for (const [lang, left] of [['ko', '1분 35초 남음'], ['ja', '残り 1 分 35 秒'], ['de', 'noch 1 Min., 35 Sek.'], ['en', '1m 35s left']]) {
      await page(`lf.call('settings:set', { language: '${lang}' })`);
      let last = '';
      await until(async () => (last = await shown()).includes(left), left).catch((e) => { throw new Error(`${e.message}; shown: ${last}`); });
    }
  } finally {
    engine.finish(t, 'canceled');
    await page(`lf.call('settings:set', { language: 'en' })`);
  }
});

test('the last half second still says how long is left, not an empty "quedan "', async () => {
  const engine = main.getEngine();
  const t = engine.newTransfer({ name: 'almost.mp4', size: 9e8, done: 8.99e8, speed: 1e7, eta: 0.3, peerName: 'Test phone' });
  await click('[data-act="nav"][data-view="transfers"]');
  const shown = async () => (await shows('main .list')).replace(/[\u2066-\u2069]/g, '').replace(/\s/g, ' ');
  try {
    for (const [lang, left] of [['es', 'quedan 0 s'], ['ko', '0초 남음'], ['en', '0s left']]) {
      await page(`lf.call('settings:set', { language: '${lang}' })`);
      let last = '';
      await until(async () => (last = await shown()).includes(left), left).catch((e) => { throw new Error(`${e.message}; shown: ${last}`); });
    }
  } finally {
    engine.finish(t, 'canceled');
    await page(`lf.call('settings:set', { language: 'en' })`);
  }
});

test('in every language the smallest window cuts no button, tab, title or hint, and splits no Korean word', async () => {
  const engine = main.getEngine();
  engine.settings.onboarded = true;
  await cdp('Emulation.setDeviceMetricsOverride', { width: 900, height: 600, deviceScaleFactor: 1, mobile: false });
  const cut = () => page(`(() => {
    const pen = document.createElement('canvas').getContext('2d');
    const room = (e, s) => e.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight) + 1;
    return [...document.querySelectorAll('main, button, h1, h2, h3, .chip, input[placeholder]')].filter((e) => e.offsetWidth).filter((e) => {
      if (!e.placeholder) return e.scrollWidth > e.clientWidth + 1;
      const s = getComputedStyle(e); pen.font = s.font;
      return pen.measureText(e.placeholder).width > room(e, s);
    }).map((e) => e.placeholder || e.innerText.slice(0, 60));
  })()`);
  for (const lang of Object.keys(require('../renderer/i18n'))) {
    engine.setSettings({ language: lang });
    await until(() => page(`document.documentElement.lang === '${lang}'`), lang);
    for (const view of ['home', 'send', 'chat', 'receive', 'transfers', 'help', 'settings', 'devices']) {
      await click(`[data-act="nav"][data-view="${view}"]`);
      assert.deepStrictEqual(await cut(), [], `${lang} ${view}`);
    }
    for (const tab of ['manual', 'hotspot', 'usb', 'qr']) {
      await click(`[data-act="add-tab"][data-id="${tab}"]`);
      assert.deepStrictEqual(await cut(), [], `${lang} devices, ${tab}`);
    }
  }
  assert.strictEqual(await page('getComputedStyle(document.querySelector("main")).wordBreak'), 'keep-all'); // the last language is Korean
  await cdp('Emulation.clearDeviceMetricsOverride');
  engine.setSettings({ language: 'en' });
  await until(() => page('document.documentElement.lang === "en"'), 'English');
});

// Where a piece of text stands on the screen.
const place = (sel, text) => page(`(() => {
  for (const e of document.querySelectorAll(${JSON.stringify(sel)})) {
    const walk = document.createTreeWalker(e, NodeFilter.SHOW_TEXT);
    for (let n; (n = walk.nextNode());) {
      const at = n.data.indexOf(${JSON.stringify(text)}); if (at < 0) continue;
      const r = document.createRange(); r.setStart(n, at); r.setEnd(n, at + ${text.length});
      const { left, right } = r.getBoundingClientRect(); return { left, right };
    }
  }
})()`);

test('in Arabic: the code, the address and the folder stand beside their labels', async () => {
  const engine = main.getEngine();
  engine.setSettings({ language: 'ar' });
  await click('[data-act="nav"][data-view="home"]');
  await until(async () => /رمز الاقتران/.test(await shows('main')), 'the page in Arabic');
  const label = await place('main .small', 'رمز الاقتران');
  for (const text of [engine.code, `:${engine.port}`]) {
    const { right } = await place('main .mono', text);
    assert.ok(Math.abs(right - label.right) < 12, `${text} ends at ${right}, its label at ${label.right}`);
  }
  assert.ok((await place('main .card', 'الحفظ في')).left >= (await place('main .card', path.basename(engine.settings.downloadDir))).right, 'first the label, then the folder');
  engine.ls.messages.unshift({ id: 'm', from: 'Tablet', text: 'Hi', time: new Date(2026, 0, 1, 9).getTime() });
  engine.change();
  await click('[data-act="nav"][data-view="receive"]');
  await until(async () => /Tablet · .*ص/.test(await shows('main .list')), 'the time in Arabic');
  engine.setSettings({ language: 'en' });
});

test('in English: the time stays after the name of a device, also when the name is Arabic', async () => {
  const engine = main.getEngine();
  engine.setSettings({ language: 'en' });
  const t = engine.newTransfer({ name: 'a.jpg', size: 3, peerName: 'هاتف سارة' });
  engine.finish(t, 'canceled');
  t.endedAt -= 60 * 60000;
  await click('[data-act="nav"][data-view="transfers"]');
  await until(async () => /هاتف سارة.* · 1 hour ago/.test(await shows('main .list')), 'the file on the list');
  assert.ok((await place('main .list', '1 hour ago')).left >= (await place('main .list', 'هاتف سارة')).right);
});

test('a click on the notification about a message opens the chat, also without a window', async () => {
  main.getWindow().destroy();
  await phone('POST', '/api/chat/send', { text: 'Look here' }, main.getEngine().devices[0].token);
  assert.strictEqual(notes.at(-1).body, 'Look here');
  notes.at(-1).emit('click');
  await opened();
  await until(async () => /Look here/.test(await shows('#chat-list')), 'the message');
});

test('a name being typed survives a request from another phone', async () => {
  const engine = main.getEngine();
  await click('[data-act="nav"][data-view="devices"]');
  await click(`[data-act="rename-dev"][data-id="${engine.devices[0].id}"]`);
  await cdp('Input.insertText', { text: 'Phone of M' });
  const { requestId } = await phone('POST', '/api/pair/request', { code: engine.code, name: 'In between' });
  await until(async () => /In between/.test(await shows('.modal')), 'the question');
  await cdp('Input.insertText', { text: 'ona' });
  await click('[data-act="rename-save"]');
  await until(() => engine.devices[0].name === 'Phone of Mona', 'the new name');
  await click(`[data-act="pair-no"][data-id="${requestId}"]`);
});

test('a notification clicked while a changed field has the keyboard still opens its page', async () => {
  await focus(false);
  await click('[data-act="nav"][data-view="send"]');
  await click('#ls-share-pin');
  await cdp('Input.insertText', { text: '34' });
  await phone('POST', '/api/chat/send', { text: 'Come here' }, main.getEngine().devices[0].token);
  notes.at(-1).emit('click');
  await until(async () => /Come here/.test(await shows('#chat-list')), 'the chat');
});

test('a switch stays where it was pressed to, also when it is pressed again at once', async () => {
  const engine = main.getEngine();
  await click('[data-act="nav"][data-view="receive"]');
  await click('label.switch');
  await until(() => engine.settings.autoAcceptTrusted, 'the setting');
  assert.strictEqual(await page('document.querySelector("label.switch input").checked'), true);
  await click('label.switch');
  await until(() => !engine.settings.autoAcceptTrusted, 'the setting to change back');
});

test('a computer that paired with this one is not listed as a phone: it fetches no files and no messages', async () => {
  await pair('Other PC', 'desktop');
  await click('[data-act="nav"][data-view="send"]');
  assert.doesNotMatch(await shows('.target'), /Other PC/);
  await click('[data-act="nav"][data-view="chat"]');
  assert.doesNotMatch(await shows('[data-change="chat-device"] option'), /Other PC/);
  await click('[data-act="nav"][data-view="devices"]');
  const { id } = main.getEngine().devices.find((d) => d.name === 'Other PC');
  await until(() => page(`!!document.querySelector('[data-act="remove-dev"][data-id="${id}"]')`), 'the computer in the list of trusted devices');
  assert.strictEqual(await page(`!!document.querySelector('[data-act="send-to"][data-id="${id}"]')`), false);
});

test('a message to a LocalSend device leaves its field once it was sent', async () => {
  const other = new engineModule.Engine({ dataDir: dir('other'), downloadsDir: dir('other downloads'), deviceName: 'LocalSend PC' });
  await other.start(0);
  await main.getEngine().ls.addManual('127.0.0.1', other.ls.port);
  await click('[data-act="nav"][data-view="devices"]');
  await click('[data-act="send-to"][data-id^="ls:"]');
  await click('#ls-text');
  await cdp('Input.insertText', { text: 'Hello there' });
  await click('[data-act="ls-text"]');
  await until(() => other.ls.messages[0]?.text === 'Hello there', 'the message on the other device');
  await until(async () => (await page('document.querySelector("#ls-text").value')) === '', 'the field to be empty');
  await other.stop();
});

test('a short message in the corner does not block what is under it', async () => {
  const engine = main.getEngine();
  engine.finish(engine.newTransfer({ name: 'late.jpg', size: 3, peerName: 'Test phone' }), 'error', 'Connection lost');
  await until(async () => /late\.jpg/.test(await toasts()), 'the message');
  assert.strictEqual(await page(`(() => {
    const b = document.querySelector('.toast:last-child').getBoundingClientRect();
    return !!document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2).closest('.toast');
  })()`), false);
});

test('someone who already has a device never gets the welcome guide', async () => {
  main.getEngine().settings.onboarded = false;
  main.getWindow().destroy();
  app.emit('second-instance');
  await opened();
  assert.strictEqual(await shows('.modal'), '');
});

app.whenReady().then(async () => {
  await until(() => trayMenu, 'the app', 20000);
  let failed = 0;
  for (const [name, fn] of tests) {
    try { await fn(); assert.deepStrictEqual(faults.splice(0), []); console.log('ok   ' + name); } catch (e) {
      failed++;
      console.error(`FAIL ${name}\n     ${e.stack}`);
      if (main.getWindow()) console.error(`     the app said: ${await toasts()}\n     open: ${await shows('.modal h3')}`);
      // the next one starts in a new window, with no question waiting
      for (const r of main.getEngine().snapshot().pairRequests) main.getEngine().resolvePair(r.id, false);
      main.getWindow()?.destroy();
      app.emit('second-instance');
      await opened();
    }
  }
  console.log(failed ? `${failed} FAILED` : 'ALL OK');
  app.exit(failed ? 1 : 0);
}).catch((e) => { console.error('FAIL', e); app.exit(1); });
