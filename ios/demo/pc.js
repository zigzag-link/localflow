'use strict';
// Run: npx electron ios/demo/pc.js <folder>
// The computer's side of the recording for App Review: the real src/main.js with a profile of its own. It presses
// Approve and Accept like a person would, and keeps a picture of the window about five times a second.
const { app } = require('electron');
const fs = require('fs');
const path = require('path');

const out = path.resolve(process.argv[2]);
const dir = (name) => { const d = path.join(out, name); fs.mkdirSync(d, { recursive: true }); return d; };
app.disableHardwareAcceleration(); // the runner has no graphics card, and pictures of the window failed with it on
app.setPath('userData', dir('data'));
app.setPath('downloads', dir('downloads'));
fs.writeFileSync(path.join(out, 'data', 'settings.json'), JSON.stringify({ language: 'en', theme: 'light', deviceName: 'Test computer', onboarded: true, autoUpdate: false, notifications: false }));
const main = require('../../src/main');

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const page = (code) => main.getWindow().webContents.executeJavaScript(code, true);
const press = async (act) => {
  if (!await page(`!!document.querySelector('[data-act="${act}"]')`)) return false;
  await sleep(2500); // long enough to read
  await page(`document.querySelector('[data-act="${act}"]')?.click()`);
  console.log(new Date().toISOString(), act);
  return true;
};

(async () => {
  await app.whenReady();
  while (!main.getWindow() || !main.getEngine()?.code) await sleep(200);
  const engine = main.getEngine();
  await sleep(2000);
  const tell = () => fs.writeFileSync(path.join(out, 'pc.json'), JSON.stringify({ address: `${process.env.LF_IP}:${engine.port}`, code: engine.code }));
  tell();
  setInterval(tell, 1000);
  const frames = dir('frames');
  (async () => {
    for (;;) {
      const at = Date.now();
      const image = await main.getWindow().webContents.capturePage().catch((e) => { console.log(new Date(at).toISOString(), 'no picture:', e.message); });
      if (image && !image.isEmpty()) fs.writeFileSync(path.join(frames, `${at}.jpg`), image.toJPEG(90));
      await sleep(Math.max(0, 200 - (Date.now() - at)));
    }
  })();
  while (!await press('pair-yes')) await sleep(200);
  if (process.env.LF_QUEUE) { // the other way round: everything in this folder goes to the phone
    while (!fs.existsSync(path.join(out, 'go'))) await sleep(200); // the test is on the page
    await engine.queueFiles(engine.devices[0].id, fs.readdirSync(process.env.LF_QUEUE).map((f) => path.join(process.env.LF_QUEUE, f)));
    for (;;) { fs.writeFileSync(path.join(out, 'left.json'), JSON.stringify(engine.outbox)); await sleep(500); }
  }
  if (process.env.LF_ALL) for (;;) if (!await press('offer-yes')) await sleep(200); // says yes to everything
  while (!await press('offer-yes')) await sleep(200);
  await sleep(1000);
  await page(`document.querySelector('[data-act="nav"][data-view="transfers"]').click()`);
})().catch((e) => { console.error(e); app.exit(1); });
