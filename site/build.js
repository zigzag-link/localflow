'use strict';
// node site/build.js: writes the web page in every language to docs/, as plain HTML without scripts.
// Texts: site/texts.js, look: docs/style.css, pictures: docs/img/.
const fs = require('fs');
const path = require('path');
const T = require('./texts.js');
const I18N = require('../renderer/i18n.js');

const SITE = 'https://zigzag-link.github.io/localflow/';
const REPO = 'https://github.com/zigzag-link/localflow';
const STORE = 'https://apps.microsoft.com/detail/9MV8ZTPVMM2L';
const SIZES = require('../docs/img/sizes.json');
const langs = Object.keys(T);
const folder = (lang) => (lang === 'en' ? '' : `${lang}/`);

function page(lang) {
  const t = T[lang];
  const up = lang === 'en' ? '' : '../';
  const img = (name, alt, more = '') => { const [w, h] = SIZES[`${lang}-${name}`]; return `<img class="${name}" src="${up}img/${lang}-${name}.webp" width="${w}" height="${h}" alt="${alt}"${more}>`; };
  const part = (name) => img(name, '', ' loading="lazy"');
  // cid: Partner Center then counts which page a visitor came from
  const get = `<a class="get" href="${STORE}?cid=site-${lang}">${t.get}</a>`;
  return `<!doctype html>
<html lang="${lang}" dir="${lang === 'ar' ? 'rtl' : 'ltr'}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${t.title}</title>
<meta name="description" content="${t.lead}">
<link rel="canonical" href="${SITE}${folder(lang)}">
${langs.map((l) => `<link rel="alternate" hreflang="${l}" href="${SITE}${folder(l)}">`).join('\n')}
<link rel="alternate" hreflang="x-default" href="${SITE}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="LocalFlow">
<meta property="og:title" content="${t.title}">
<meta property="og:description" content="${t.lead}">
<meta property="og:url" content="${SITE}${folder(lang)}">
<meta property="og:image" content="${SITE}img/${lang}-og.jpg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<meta name="theme-color" content="#662032">
<link rel="icon" href="${up}img/icon.png">
<link rel="stylesheet" href="${up}style.css">
</head>
<body>
<div class="hero">
  <header class="wrap">
    <a class="brand" href="./"><img src="${up}img/icon.png" width="36" height="36" alt="">LocalFlow</a>
    <details class="lang"><summary>${I18N[lang]['lang.name']}<svg width="12" height="12" viewBox="0 0 12 12" aria-hidden="true"><path d="M2 4.5 6 8.5 10 4.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg></summary>
      <ul>${langs.map((l) => `<li><a href="${up}${folder(l) || './'}" lang="${l}" hreflang="${l}"${l === lang ? ' aria-current="page"' : ''}>${I18N[l]['lang.name']}</a></li>`).join('')}</ul>
    </details>
  </header>
  <div class="wrap intro">
    <h1>${t.h1}</h1>
    <div><p>${t.lead}</p>${get}<p class="small">${t.free}</p><p class="small on-phone">${t.onPhone}</p></div>
  </div>
  <figure class="wrap both">
    <div class="ends">${img('phone', t.altPhone)}<div class="window">${img('pc', t.altPc)}</div></div>
    <figcaption>${t.both}</figcaption>
  </figure>
</div>
<main>
  <section class="wrap steps">
    <h2>${t.stepsT}</h2>
    <ol>
      <li>${part('code')}<p>${t.s1}</p></li>
      <li>${part('connect')}<p>${t.s2}</p></li>
      <li>${part('approve')}<p>${t.s3}</p></li>
    </ol>
    <p class="after">${t.after}</p>
  </section>
  <section class="wrap ways">
    <div><h2>${t.sendT}</h2><p>${t.sendP}</p></div>
    <div class="cut">${part('send')}</div>
  </section>
  <div class="wrap pair">
    <section><div>${part('browser')}</div><h2>${t.shareT}</h2><p>${t.shareP}</p></section>
    <section><div>${part('chat')}</div><h2>${t.chatT}</h2><p>${t.chatP}</p></section>
  </div>
  <section class="wrap list">
    <h2>${t.devT}</h2>
    <dl>${[t.d1, t.d2, t.d3].map(([what, how]) => `<div><dt>${what}</dt><dd>${how}</dd></div>`).join('')}</dl>
  </section>
  <section class="wrap list">
    <h2>${t.goodT}</h2>
    <ul>${[t.g1, t.g2, t.g3].map((x) => `<li>${x}</li>`).join('')}</ul>
  </section>
</main>
<footer>
  <div class="wrap">
    <h2>${t.endT}</h2>
    <p>${t.endP}</p>
    ${get}
    <nav><a href="${REPO}/blob/master/PRIVACY.md">${t.privacy}</a><a href="${REPO}">${t.source}</a><a href="${REPO}/issues">${t.support}</a></nav>
    <p class="small">${t.legal}</p>
  </div>
</footer>
</body>
</html>
`;
}

for (const lang of langs) {
  const dir = path.join(__dirname, '..', 'docs', folder(lang));
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, 'index.html'), page(lang));
}
console.log(`docs/: ${langs.length} pages`);
