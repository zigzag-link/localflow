'use strict';
// Run: node test/i18n.test.js
// Every language has every text: the window, the page on the phone, the page behind a share link and the Store package.
const path = require('path');
const fs = require('fs');
const vm = require('vm');
const assert = require('assert');

const root = path.join(__dirname, '..');
const LANGS = ['en', 'ar', 'es', 'fr', 'de', 'it', 'ja', 'ko'];
const BROWSERS = { 'en-US': 'en', 'ar-EG': 'ar', 'es-419': 'es', 'fr-CA': 'fr', 'de-AT': 'de', it: 'it', 'ja-JP': 'ja', ko: 'ko', 'zh-CN': 'en', 'arn-CL': 'en' };
// English words that are the right word in the other language too
const SAME = {
  es: ['Chat', 'Manual', '{n} min', '{n} s'],
  fr: ['Message', 'Notifications', 'Photos', 'Port', 'Port {p}', 'Version {v}', '{n} min', '{n} s'],
  de: ['Chat', 'Hotspot', 'Offline', 'Online', 'PIN (optional)', 'Port', 'Port {p}', 'Updates', 'Version {v}'],
  it: ['Chat', 'Hotspot', 'Offline', 'Online', '{n} min', '{n} s'],
};

// 4.8 MB and 12 bytes: French, German and Italian have a decimal comma, French has its own units
const SIZES = { fr: ['4,8 Mo', '12 o'], de: ['4,8 MB', '12 B'], it: ['4,8 MB', '12 B'] };
const sizes = (code, fn, browser) => opened(`${code}\n[${fn}(5033165), ${fn}(12)]`, browser).map((s) => s.match(/^\u2066(.*)\u2069$/)?.[1]); // marked left-to-right, or Arabic shows 'MB 4.8'

const holders = (s) => (s.match(/\{\w+\}/g) || []).sort();
function complete(where, texts) {
  assert.deepStrictEqual(Object.keys(texts), LANGS, `the languages of ${where}`);
  const keys = new Set(LANGS.flatMap((l) => Object.keys(texts[l])));
  const wrong = [];
  for (const lang of LANGS) {
    for (const key of keys) {
      const english = texts.en[key] ?? key.replace(/^err\./, ''); // the English text of an error is its own key
      const s = texts[lang][key];
      if (lang === 'en' && s === undefined && key.startsWith('err.')) continue;
      const bad = !s?.trim() ? 'missing'
        : holders(s).join() !== holders(english).join() ? `its {…} differ from the English ones: ${s}`
        : /<|&[\w#]/.test(s) || (!key.startsWith('main.') && s.includes('"')) ? `would break the page: ${s}`
        : lang === 'en' ? ''
        : s === english && !['LocalSend', 'USB', ...(SAME[lang] || [])].includes(s) ? `still in English: ${s}`
        : lang !== 'ar' && key !== 'lang.name' && /[؀-ۿ]/.test(s) ? `Arabic letters: ${s}` : '';
      if (bad) wrong.push(`${lang} ${key}: ${bad}`);
    }
  }
  assert.ok(!wrong.length, `${where}, ${wrong.length} texts:\n${wrong.slice(0, 40).join('\n')}`);
}

const page = { document: { documentElement: {} } }; // the pages set their language and direction on this
const opened = (code, language) => JSON.parse(JSON.stringify(vm.runInNewContext(code, { ...page, navigator: { language } })));

// the window, the tray menu and the notifications
complete('renderer/i18n.js', require('../renderer/i18n'));
// the errors that warn the person are not left in English
for (const error of ['This is not the device it says it is', 'The answer is too long']) {
  for (const lang of LANGS.slice(1)) assert.ok(require('../renderer/i18n')[lang][`err.${error}`], `${lang}: ${error}`);
}
// a key written twice: the second text would silently take the place of the first
for (const block of fs.readFileSync(path.join(root, 'renderer', 'i18n.js'), 'utf8').split(/^  (?=\w\w: \{$)/m).slice(1)) {
  const keys = [...block.matchAll(/(?:^ +|, )'([\w.]+)': ?['"`]/gm)].map((m) => m[1]);
  assert.ok(keys.length > 200, `${keys.length} keys found`);
  assert.deepStrictEqual(keys.filter((k, i) => keys.indexOf(k) !== i), [], `written twice in ${block.slice(0, 2)}`);
}

// the page on the phone
const phone = fs.readFileSync(path.join(root, 'phone', 'phone.html'), 'utf8');
const phoneCode = phone.slice(phone.indexOf('const L = {'), phone.indexOf('\n', phone.indexOf('const t = ')));
const phoneSize = phone.match(/^function fmt\(.*$/m)[0];
const L = opened(`${phoneCode}\nL`);
complete('phone/phone.html', L);
for (const [browser, lang] of Object.entries(BROWSERS)) {
  assert.strictEqual(opened(`${phoneCode}\nt('send')`, browser), L[lang].send, `the phone page in ${browser}`);
  assert.deepStrictEqual({ ...page.document.documentElement }, { lang, dir: lang === 'ar' ? 'rtl' : 'ltr' }, `the phone page in ${browser}`);
  assert.deepStrictEqual(sizes(`${phoneCode}\n${phoneSize}`, 'fmt', browser), SIZES[lang] || ['4.8 MB', '12 B'], `sizes on the phone page in ${browser}`);
}

// the page behind a share link
const { Share } = require('../src/share');
let html = '';
Share.prototype.page.call({ engine: { settings: { deviceName: 'PC' } } }, { writeHead() {}, end(b) { html = String(b); } }, 200);
const shareCode = html.slice(html.indexOf('<script>') + 8, html.indexOf('</script>'));
const shareTexts = {};
for (const [browser, lang] of Object.entries(BROWSERS)) {
  const shown = {};
  page.document.getElementById = (id) => (shown[id] ??= {});
  page.fetch = () => new Promise(() => {}); // waiting for the person at the computer
  const T = opened(`${shareCode}\nT`, browser);
  shareTexts[lang] ??= T;
  assert.deepStrictEqual(T, shareTexts[lang], `the share page in ${browser}`);
  assert.deepStrictEqual({ ...page.document.documentElement }, { lang, dir: lang === 'ar' ? 'rtl' : 'ltr' }, `the share page in ${browser}`);
  assert.strictEqual(shown.sub.textContent, T.sub);
  assert.ok(shown.box.innerHTML.includes(T.wait), `the share page in ${browser} shows that it waits`);
  assert.deepStrictEqual(sizes(shareCode, 'size', browser), SIZES[lang] || ['4.8 MB', '12 B'], `sizes on the share page in ${browser}`);
}
complete('src/share.js', shareTexts);

// what the Store package says it speaks
assert.deepStrictEqual(require('../package.json').build.appx.languages, LANGS.map((l) => (l === 'en' ? 'en-US' : l)));

console.log('ALL OK');
