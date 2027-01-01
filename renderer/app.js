'use strict';
(() => {
  const P = {
    logo: '<path d="M4 8h14l-4-4"/><path d="M20 16H6l4 4"/>',
    home: '<path d="M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
    send: '<path d="M22 2 11 13"/><path d="M22 2 15 22l-4-9-9-4z"/>',
    download: '<path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M5 21h14"/>',
    activity: '<path d="M22 12h-4l-3 9L9 3l-3 9H2"/>',
    devices: '<rect x="2" y="5" width="14" height="10" rx="2"/><path d="M6 19h6M9 15v4"/><rect x="18" y="9" width="4" height="9" rx="1"/>',
    settings: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M4.2 4.2l2.1 2.1M17.7 17.7l2.1 2.1M2 12h3M19 12h3M4.2 19.8l2.1-2.1M17.7 6.3l2.1-2.1"/>',
    phone: '<rect x="7" y="2" width="10" height="20" rx="2.5"/><path d="M11 18h2"/>',
    laptop: '<rect x="4" y="5" width="16" height="11" rx="2"/><path d="M2 20h20"/>',
    file: '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/>',
    image: '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="9" cy="10" r="1.6"/><path d="m21 16-5-5-9 9"/>',
    video: '<rect x="3" y="6" width="13" height="12" rx="2"/><path d="m16 10 5-3v10l-5-3"/>',
    folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
    x: '<path d="M18 6 6 18M6 6l12 12"/>',
    check: '<path d="m5 12 5 5 9-10"/>',
    trash: '<path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/>',
    refresh: '<path d="M20 11a8 8 0 0 0-14-4L4 9"/><path d="M4 4v5h5"/><path d="M4 13a8 8 0 0 0 14 4l2-2"/><path d="M20 20v-5h-5"/>',
    edit: '<path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/>',
    plus: '<path d="M12 5v14M5 12h14"/>',
    wifi: '<path d="M2 9a15 15 0 0 1 20 0"/><path d="M5.5 12.5a10 10 0 0 1 13 0"/><path d="M9 16a5 5 0 0 1 6 0"/><circle cx="12" cy="19.5" r="1"/>',
    shield: '<path d="M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6z"/><path d="m9 12 2 2 4-4"/>',
    up: '<path d="M12 19V5M5 12l7-7 7 7"/>',
    down: '<path d="M12 5v14M19 12l-7 7-7-7"/>',
    chat: '<path d="M21 12a8 8 0 0 1-11.6 7.1L3 21l1.9-5.4A8 8 0 1 1 21 12z"/>',
    clip: '<path d="m21 11.5-8.6 8.6a5 5 0 0 1-7-7L14 4.5a3.3 3.3 0 0 1 4.7 4.7l-8.6 8.6a1.7 1.7 0 0 1-2.4-2.4L15 8"/>',
    copy: '<rect x="9" y="9" width="12" height="12" rx="2"/><path d="M5 15V5a2 2 0 0 1 2-2h10"/>',
    help: '<circle cx="12" cy="12" r="9"/><path d="M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.4-1 .9-1 1.7M12 17h.01"/>',
    drive: '<rect x="3" y="13" width="18" height="7" rx="2"/><path d="M3 13l3-8h12l3 8M7 16.5h.01"/>',
  };
  const icon = (n, cls = '') => `<svg class="i ${cls}" viewBox="0 0 24 24" aria-hidden="true">${P[n] || ''}</svg>`;
  const $ = (s) => document.querySelector(s);
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const isolated = (name) => `<span style="unicode-bidi:isolate">${esc(name)}</span>`; // what follows a name in the other language keeps its place

  let S = null;
  let view = 'home';
  let renderedView = null;
  let renderedLang = null;
  let queue = [];
  let target = null;
  let addTab = 'qr';
  let dialog = null; // {kind:'rename'|'remove', id, name}
  let busy = {};
  let lastModalKey = '';
  let diag = null; // {running, disk}
  let wizard = { step: 0, dismissed: false };
  let chatDevice = null;
  let chatDraft = '';
  let lsDraft = '';
  let shareAuto = false;
  const offerOff = new Set(); // file ids unticked in the incoming-offer dialog (survives re-renders)
  let chatSig = '';
  let chatKey = '';
  let chatStick = true;

  // ---------- i18n & formatting ----------
  let lang = 'en';
  const t = (k, v = {}) => {
    let s = window.I18N[lang]?.[k] ?? window.I18N.en[k] ?? k;
    for (const [a, b] of Object.entries(v)) s = s.replaceAll(`{${a}}`, b);
    return s;
  };
  function fmtBytes(n, suffix = '') {
    n = Number(n) || 0;
    const u = ['B', 'KB', 'MB', 'GB', 'TB'];
    let i = 0;
    while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
    let s = `${n >= 100 || i === 0 ? Math.round(n) : n.toFixed(1)} ${u[i]}`;
    if (/^(fr|de|it)$/.test(lang)) s = s.replace('.', ',');
    if (lang === 'fr') s = s.replace('B', 'o');
    return `⁦${s}${suffix}⁩`;
  }
  function fmtDur(sec) {
    sec = Math.round(sec);
    const d = sec < 60 ? { seconds: sec } : sec < 3600 ? { minutes: Math.floor(sec / 60), seconds: sec % 60 } : { hours: Math.floor(sec / 3600), minutes: Math.floor((sec % 3600) / 60) };
    // English and Arabic keep "1m 35s"; the other languages write their own units ("1분 35초", "1 Min., 35 Sek.")
    const s = lang === 'en' || lang === 'ar' ? Object.entries(d).map(([unit, n]) => n + unit[0]).join(' ') : new Intl.DurationFormat(lang, { style: 'short', secondsDisplay: sec < 60 ? 'always' : 'auto' }).format(d); // 'always': 0 seconds reads "0 s", not nothing
    return `⁦${s}⁩`;
  }
  function ago(ts) {
    if (!ts) return t('dev.never');
    const diff = (ts - Date.now()) / 1000;
    const rtf = new Intl.RelativeTimeFormat(lang, { numeric: 'auto' });
    const a = Math.abs(diff);
    if (a < 60) return rtf.format(Math.round(diff), 'second');
    if (a < 3600) return rtf.format(Math.round(diff / 60), 'minute');
    if (a < 86400) return rtf.format(Math.round(diff / 3600), 'hour');
    return rtf.format(Math.round(diff / 86400), 'day');
  }
  const ext = (n) => (n.includes('.') ? n.split('.').pop().toLowerCase() : '');
  const IMG = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'];
  const VID = ['mp4', 'mov', 'm4v', 'avi', 'mkv', 'webm'];
  const kindIcon = (it) => (it.isDir ? 'folder' : IMG.includes(ext(it.name)) || ext(it.name) === 'heic' ? 'image' : VID.includes(ext(it.name)) ? 'video' : 'file');
  function fileUrl(p) {
    const parts = p.replace(/\\/g, '/').split('/');
    return 'file:///' + parts.map((s, i) => (i === 0 && /^[A-Za-z]:$/.test(s) ? s : encodeURIComponent(s))).join('/');
  }

  // ---------- items shared by several views ----------
  function allItems() {
    const map = new Map();
    for (const h of S.history) if (!map.has(h.id)) map.set(h.id, h); // newest first: a retried file has two entries
    for (const x of S.transfers) map.set(x.id, x);
    return [...map.values()].sort((a, b) => (b.endedAt || b.time || b.startedAt || 0) - (a.endedAt || a.time || a.startedAt || 0));
  }
  const isLive = (x) => ['active', 'queued', 'waiting', 'interrupted'].includes(x.status);

  function thumb(it) {
    const base = icon(kindIcon(it));
    if (it.path && IMG.includes(ext(it.name))) return `${base}<img src="${fileUrl(it.path)}" alt="" loading="lazy" data-fb="1">`;
    return base;
  }

  function emptyState(ic, text, action = '') {
    return `<div class="empty"><div class="ring">${icon(ic, '')}</div><div>${esc(text)}</div>${action ? `<div style="margin-top:12px">${action}</div>` : ''}</div>`;
  }

  function transferRow(x) {
    const live = isLive(x);
    const pct = x.size ? Math.min(100, (x.done / x.size) * 100) : (x.status === 'done' ? 100 : 0);
    const who = t(x.direction === 'in' ? 'xfer.from' : 'xfer.to', { name: isolated(x.peerName) });
    const cls = x.status === 'done' ? 'ok' : x.status === 'error' ? 'err' : '';
    const chipCls = x.status === 'done' ? 'ok' : x.status === 'error' ? 'err' : x.status === 'canceled' ? 'off' : x.status === 'interrupted' ? 'warn' : '';
    let detail = '';
    if (x.status === 'interrupted') {
      detail = t('xfer.of', { a: fmtBytes(x.done), b: fmtBytes(x.size) });
    } else if (x.status === 'active') {
      detail = `${t('xfer.of', { a: fmtBytes(x.done), b: fmtBytes(x.size) })} · ${fmtBytes(x.speed, '/s')}${x.eta != null ? ' · ' + t('xfer.left', { x: fmtDur(x.eta) }) : ''}`;
    } else if (x.status === 'error') {
      detail = esc(errText(x.error));
    } else {
      detail = `${fmtBytes(x.size)}`;
    }
    const actions = [];
    if (live) actions.push(`<button class="btn sm" data-act="cancel-xfer" data-id="${x.id}">${icon('x')}${t('xfer.cancel')}</button>`);
    if (!live && x.canRetry && ['error', 'canceled'].includes(x.status)) actions.push(`<button class="btn sm" data-act="retry-xfer" data-id="${x.id}">${icon('refresh')}${t('xfer.retry')}</button>`);
    if (x.status === 'done' && x.direction === 'in') actions.push(`<button class="btn sm ghost" data-act="show-item" data-path="${esc(x.savedPath || '')}">${icon('folder')}${t('recv.show')}</button>`);
    return `<div class="item">
      <div class="avatar ${cls}">${icon(x.direction === 'in' ? 'down' : 'up')}</div>
      <div class="grow">
        <div class="row"><div class="title ellipsis grow">${esc(x.name)}</div><span class="chip ${chipCls}">${t('xfer.status.' + x.status)}</span></div>
        <div class="muted small ellipsis">${t(x.direction === 'in' ? 'xfer.in' : 'xfer.out')} ${who}${x.time || x.endedAt ? ' · ' + ago(x.endedAt || x.time) : ''}</div>
        ${live ? `<div class="progress ${x.status === 'active' ? '' : 'stripe'}" style="margin:8px 0 4px"><i style="width:${x.status === 'active' || x.status === 'interrupted' ? pct : 100}%"></i></div>` : ''}
        <div class="muted small ellipsis">${detail}</div>
      </div>
      <div class="row">${actions.join('')}</div>
    </div>`;
  }

  // ---------- views ----------
  function qrCard() {
    if (!S.qr) return `<div class="note warn">${esc(t('home.noNetwork'))}</div>`;
    const sel = S.addresses.length > 1
      ? `<select data-change="qr-address" aria-label="${esc(t('home.network'))}">${S.addresses.map((a) => `<option value="${a.address}" ${a.address === S.qrAddress ? 'selected' : ''}>${esc(a.iface)} · ${a.address}</option>`).join('')}</select>`
      : '';
    return `<div class="qr-wrap">
      <div class="qr"><img src="${S.qr}" alt="QR"></div>
      <div class="grow">
        <div class="muted small">${t('home.code')}</div>
        <div class="code mono">${S.code}</div>
        <div style="margin:8px 0 14px"><button class="btn sm" data-act="new-code">${icon('refresh')}${t('home.newCode')}</button></div>
        <div class="muted small">${t('home.network')}</div>
        ${sel}
        <div class="mono small" style="margin-top:6px;user-select:text">${esc(S.address)}</div>
      </div>
    </div>
    <ol class="steps"><li>${t('home.step1')}</li><li>${t('home.step2')}</li><li>${t('home.step3')}</li></ol>`;
  }

  // A computer that paired with this one sends here but fetches no files or messages. To send to it, this one pairs with it.
  const onlySends = (d) => d.role === 'client' && d.kind === 'desktop';

  function deviceRow(d, extra = '') {
    return `<div class="item">
      <div class="avatar">${icon(d.role === 'peer' || onlySends(d) ? 'laptop' : 'phone')}</div>
      <div class="grow"><div class="title ellipsis">${esc(d.name)}</div>
        <div class="muted small"><span class="dot ${d.online ? 'on' : ''}"></span> ${t(d.online ? 'dev.online' : 'dev.offline')}</div></div>
      ${extra}</div>`;
  }

  function viewHome() {
    const trusted = S.devices;
    const lsPeers = S.localsend?.peers || [];
    const live = S.transfers.filter(isLive);
    const recent = [...live, ...allItems().filter((x) => !isLive(x))].slice(0, 5);
    const d = S.disk;
    const used = d ? ((d.total - d.free) / d.total) * 100 : 0;
    return `
      ${S.health && ['missing', 'blocked'].includes(S.health.firewall) ? `<div class="card banner" style="margin-bottom:18px"><div class="row wrap">
        <div class="avatar warn">${icon('shield')}</div>
        <div class="grow"><div class="title">${t('health.title')}</div><div class="muted small">${t('health.body')}</div></div>
        <button class="btn primary sm" data-act="diag-fix">${icon('shield')}${t('health.fix')}</button>
        <button class="btn sm" data-act="diag-open">${t('health.check')}</button></div></div>` : ''}
      <div class="card hero" style="margin-bottom:18px">
        <div class="row wrap">
          <div class="grow">
            <div class="row" style="margin-bottom:8px"><span class="chip">${icon('wifi')} ${S.addresses.length ? t('home.ready') : t('home.noNetwork')}</span></div>
            <h2>${esc(S.settings.deviceName)}</h2>
            <p>${esc(t('tagline'))}</p>
          </div>
          <button class="btn primary" data-act="nav" data-view="send">${icon('send')}${t('home.sendFiles')}</button>
        </div>
      </div>
      <div class="grid2">
        <div class="stack">
          <div class="card"><h2>${t('home.pairTitle')}</h2>${qrCard()}</div>
          <div class="drop">${icon('download')}<div style="margin-top:6px"><strong>${t('home.drop')}</strong></div></div>
        </div>
        <div class="stack">
          <div class="card"><h2>${t('home.nearby')}</h2>
            ${trusted.length || S.peers.length || lsPeers.length ? `<div class="list">${trusted.map((dv) => deviceRow(dv, onlySends(dv) ? '' : `<button class="btn sm" data-act="send-to" data-id="${esc(dv.id)}">${icon('send')}${t('dev.sendTo')}</button>`)).join('')}${S.peers.filter((p) => !trusted.find((x) => x.id === p.id)).map((p) => deviceRow({ ...p, role: 'peer', online: true }, `<button class="btn sm" data-act="nav" data-view="devices">${t('dev.pair')}</button>`)).join('')}${lsPeers.map((p) => `<div class="item">
              <div class="avatar">${icon(p.deviceType === 'mobile' ? 'phone' : 'laptop')}</div>
              <div class="grow"><div class="title ellipsis">${esc(p.alias)}</div>
                <div class="muted small"><span class="dot on"></span> ${t('ls.badge')}${p.deviceModel ? ' · ' + esc(p.deviceModel) : ''}</div></div>
              <button class="btn sm" data-act="send-to" data-id="ls:${esc(p.fingerprint)}">${icon('send')}${t('dev.sendTo')}</button></div>`).join('')}</div>` : emptyState('phone', t('home.nearbyEmpty'))}
          </div>
          <div class="card"><h2>${t('home.storage')}</h2>
            ${d ? `<div class="row" style="margin-bottom:8px">${icon('drive')}<div class="grow small muted">${t('home.freeOf', { free: fmtBytes(d.free), total: fmtBytes(d.total) })}</div></div><div class="progress"><i style="width:${used}%"></i></div>` : ''}
            <div class="muted small ellipsis" style="margin-top:10px">${t('home.saveTo', { path: `<span class="mono">${esc(S.settings.downloadDir)}</span>` })}</div>
          </div>
        </div>
      </div>
      <div class="card" style="margin-top:18px">
        <div class="row"><h2 class="grow" style="margin:0">${t('home.recent')}</h2><button class="btn sm ghost" data-act="nav" data-view="transfers">${t('home.viewAll')}</button></div>
        ${recent.length ? `<div class="list">${recent.map(transferRow).join('')}</div>` : emptyState('activity', t('home.recentEmpty'))}
      </div>`;
  }

  function targets() {
    const ls = (S.localsend?.peers || []).map((p) => ({ id: 'ls:' + p.fingerprint, fingerprint: p.fingerprint, name: p.alias, role: 'ls', deviceType: p.deviceType, online: true, label: t('ls.badge') + (p.deviceModel ? ' · ' + p.deviceModel : '') }));
    return [...S.devices.filter((d) => !onlySends(d)).map((d) => ({ ...d, label: d.role === 'peer' ? t('dev.computer') : t('dev.phone') })), ...ls];
  }

  // "Share via link": any browser on the network downloads the files from LocalFlow's HTTP port.
  function shareCard(count) {
    const sh = S.share;
    if (!sh) {
      return `<div class="card"><h2>${t('share.title')}</h2>
        <p class="muted small" style="margin-top:0">${t('share.hint')}</p>
        <div class="row wrap"><input type="text" id="ls-share-pin" maxlength="32" placeholder="${t('share.pinPh')}" aria-label="${esc(t('share.pinPh'))}" style="width:150px" dir="ltr" autocomplete="off">
          <label class="row small" style="gap:6px"><input type="checkbox" data-act="share-auto" ${shareAuto ? 'checked' : ''}>${t('share.auto')}</label>
          <div class="grow"></div>
          <button class="btn" data-act="share-start" ${count ? '' : 'disabled'}>${icon('send')}${t('share.create')}</button></div>
        ${shareAuto ? `<div class="note warn" style="margin-top:8px">${t('share.autoWarn')}</div>` : ''}</div>`;
    }
    const vis = sh.visitors;
    return `<div class="card"><div class="row"><h2 class="grow" style="margin:0">${t('share.active')}</h2><button class="btn sm danger" data-act="share-stop">${icon('x')}${t('share.stop')}</button></div>
      <div class="row wrap" style="margin-top:10px;align-items:flex-start">
        ${S.shareQr ? `<img src="${S.shareQr}" alt="" style="width:140px;height:140px;border-radius:10px;background:#fff">` : ''}
        <div class="grow" style="min-width:200px">
          <div class="muted small">${t('share.openOn')}</div>
          <div class="mono small" style="word-break:break-all;margin:4px 0 8px" dir="ltr">${esc(S.shareUrl || '')}</div>
          <button class="btn sm" data-act="share-copy">${t('share.copy')}</button>
          <div class="muted small" style="margin-top:8px">${t('share.files', { n: sh.files.length, size: fmtBytes(sh.files.reduce((a, f) => a + f.size, 0)) })}${sh.hasPin ? ' · ' + t('share.withPin') : ''}${sh.autoAccept ? ' · ' + t('share.autoOn') : ''}</div>
        </div></div>
      ${vis.length ? `<div class="list" style="margin-top:10px">${vis.map((v) => `<div class="item"><div class="avatar">${icon('laptop')}</div>
        <div class="grow"><div class="title mono small" dir="ltr">${esc(v.ip)}</div><div class="muted small">${t('share.st.' + v.status)} · ${t('share.downloads', { n: v.downloads })}</div></div></div>`).join('')}</div>` : ''}
    </div>`;
  }

  function viewSend() {
    const tg = targets();
    if (!target || !tg.find((x) => x.id === target)) target = tg.length === 1 ? tg[0].id : null;
    const sel = tg.find((x) => x.id === target);
    const total = queue.reduce((a, q) => a + q.size, 0);
    const count = queue.length;
    const out = S.outbox;
    return `
      <h1>${t('send.title')}</h1>
      <div class="grid2">
        <div class="stack">
          <div class="card">
            <div class="row wrap" style="margin-bottom:12px">
              <button class="btn primary" data-act="pick-files">${icon('plus')}${t('send.addFiles')}</button>
              <button class="btn" data-act="pick-dirs">${icon('folder')}${t('send.addFolder')}</button>
              <div class="grow"></div>
              ${count ? `<button class="btn sm ghost" data-act="clear-queue">${t('send.clear')}</button>` : ''}
            </div>
            ${count ? `<div class="list">${queue.map((q, i) => `<div class="item">
                <div class="avatar">${thumb(q)}</div>
                <div class="grow"><div class="title ellipsis">${esc(q.name)}</div>
                  <div class="muted small">${q.isDir ? t('send.folderMeta', { n: q.count }) : (ext(q.name) || 'file').toUpperCase()} · ${fmtBytes(q.size)}</div></div>
                <button class="btn sm ghost" data-act="remove-queue" data-id="${i}" aria-label="${t('common.remove')}">${icon('x')}</button></div>`).join('')}</div>`
              : `<div class="drop">${icon('download')}<div style="margin-top:6px"><strong>${t('send.dropHere')}</strong></div><div class="small">${t('send.dropSub')}</div></div>`}
          </div>
          ${shareCard(count)}
          <div class="card"><div class="row" style="margin-bottom:12px"><h2 class="grow" style="margin:0">${t('send.waiting')}</h2>${out.length ? `<button class="btn sm ghost" data-act="clear-outbox">${t('send.clear')}</button>` : ''}</div>
            ${out.length ? `<div class="list">${out.map((o) => `<div class="item"><div class="avatar">${icon('file')}</div>
              <div class="grow"><div class="title ellipsis">${esc(o.name)}</div><div class="muted small">${fmtBytes(o.size)}</div></div>
              <button class="btn sm ghost" data-act="remove-outbox" data-id="${o.id}" aria-label="${t('common.remove')}">${icon('x')}</button></div>`).join('')}</div>` : `<div class="muted small">${t('send.waitingEmpty')}</div>`}
          </div>
        </div>
        <div class="stack">
          <div class="card"><h2>${t('send.to')}</h2>
            ${tg.length ? tg.map((d) => `<button class="target ${d.id === target ? 'sel' : ''}" data-act="pick-target" data-id="${esc(d.id)}">
              <div class="avatar">${icon(d.role === 'peer' || (d.role === 'ls' && d.deviceType !== 'mobile') ? 'laptop' : 'phone')}</div>
              <div class="grow"><div class="title ellipsis">${esc(d.name)}</div><div class="muted small"><span class="dot ${d.online ? 'on' : ''}"></span> ${t(d.online ? 'dev.online' : 'dev.offline')} · ${esc(d.label)}</div></div>
              ${d.id === target ? icon('check') : ''}</button>`).join('')
              : emptyState('devices', t('send.noTargets'), `<button class="btn primary" data-act="nav" data-view="devices">${t('send.pairNow')}</button>`)}
            ${sel ? `<div class="note" style="margin-top:6px">${t(sel.role === 'ls' ? 'ls.sendHint' : sel.role === 'peer' ? 'send.peerHint' : 'send.phoneHint')}</div>` : ''}
          </div>
          ${sel && sel.role === 'ls' ? `<div class="card"><h2>${t('ls.text')}</h2>
            <textarea id="ls-text" aria-label="${esc(t('ls.text'))}" rows="3" maxlength="16000" placeholder="${t('ls.textPh')}" style="width:100%;box-sizing:border-box;resize:vertical">${esc(lsDraft)}</textarea>
            <div class="row" style="margin-top:10px"><div class="grow"></div><button class="btn" data-act="ls-text" ${busy.lsText ? 'disabled' : ''}>${icon('chat')}${t('ls.textSend')}</button></div></div>` : ''}
          <div class="card">
            <div class="row"><div class="grow"><div class="title">${count ? t('send.total', { n: count, size: fmtBytes(total) }) : '—'}</div>
              <div class="muted small">${sel ? esc(sel.name) : t('send.pickTarget')}</div></div>
              <button class="btn primary" data-act="do-send" ${count && sel && !busy.send ? '' : 'disabled'}>${icon('send')}${t('send.button')}</button></div>
          </div>
        </div>
      </div>`;
  }

  function viewReceive() {
    const recent = allItems().filter((x) => x.direction === 'in' && x.status === 'done').slice(0, 8);
    const lsMsgs = S.localsend?.messages || [];
    return `
      <h1>${t('recv.title')}</h1>
      <div class="grid2">
        <div class="stack">
          <div class="card"><h2>${t('recv.saveFolder')}</h2>
            <div class="row"><div class="avatar">${icon('folder')}</div><div class="grow mono ellipsis" title="${esc(S.settings.downloadDir)}">${esc(S.settings.downloadDir)}</div></div>
            <div class="row wrap" style="margin-top:14px">
              <button class="btn" data-act="change-folder">${t('recv.change')}</button>
              <button class="btn" data-act="open-folder">${icon('folder')}${t('recv.open')}</button></div>
          </div>
          <div class="card"><div class="row"><div class="grow"><div class="title">${t('recv.auto')}</div><div class="muted small">${t('recv.autoHint')}</div></div>
            <label class="switch"><input type="checkbox" data-set="autoAcceptTrusted" aria-label="${esc(t('recv.auto'))}" ${S.settings.autoAcceptTrusted ? 'checked' : ''}><span></span></label></div></div>
        </div>
        <div class="stack">
          <div class="card"><h2>${t('recv.incoming')}</h2>
            ${S.offers.length ? S.offers.map((o) => `<div class="item"><div class="avatar">${icon('download')}</div>
              <div class="grow"><div class="title">${t('recv.wants', { name: esc(o.deviceName), n: o.count, size: fmtBytes(o.total) })}</div><div class="muted small ellipsis">${o.names.map(esc).join(', ')}</div></div>
              <button class="btn sm primary" data-act="offer-yes" data-id="${o.id}">${t('recv.accept')}</button>
              <button class="btn sm" data-act="offer-no" data-id="${o.id}">${t('recv.decline')}</button></div>`).join('')
              : `<div class="muted">${t('recv.waiting')}</div>`}
          </div>
          ${lsMsgs.length ? `<div class="card"><div class="row"><h2 class="grow" style="margin:0">${t('ls.messages')}</h2><button class="btn sm ghost" data-act="ls-clear">${t('ls.clear')}</button></div>
            <div class="list">${lsMsgs.map((m) => `<div class="item"><div class="avatar">${icon('chat')}</div>
              <div class="grow"><div class="muted small">${isolated(m.from)} · ${new Date(m.time).toLocaleTimeString(lang)}</div><div style="white-space:pre-wrap;word-break:break-word">${esc(m.text)}</div></div>
              <button class="btn sm" data-act="ls-copy" data-id="${m.id}">${t('common.copy')}</button></div>`).join('')}</div></div>` : ''}
          <div class="card"><h2>${t('recv.recent')}</h2>
            ${recent.length ? `<div class="list">${recent.map(transferRow).join('')}</div>` : `<div class="muted small">${t('home.recentEmpty')}</div>`}
          </div>
        </div>
      </div>`;
  }

  function viewTransfers() {
    const items = allItems();
    const live = items.filter(isLive);
    const done = items.filter((x) => !isLive(x));
    return `
      <div class="row wrap"><div class="grow"><h1>${t('xfer.title')}</h1><p class="sub">${t('xfer.pauseNote')}</p></div>
        <button class="btn" data-act="clear-xfer">${icon('trash')}${t('xfer.clear')}</button></div>
      <div class="stack">
        <div class="card"><h2>${t('xfer.active')}</h2>${live.length ? `<div class="list">${live.map(transferRow).join('')}</div>` : emptyState('activity', t('xfer.none'))}</div>
        <div class="card"><div class="row"><h2 class="grow" style="margin:0">${t('xfer.history')}</h2><button class="btn sm ghost" data-act="clear-history">${t('xfer.clearHistory')}</button></div>
          ${done.length ? `<div class="list">${done.slice(0, 100).map(transferRow).join('')}</div>` : `<div class="muted small" style="margin-top:8px">${t('xfer.historyEmpty')}</div>`}</div>
        <div class="card"><h2>${t('xfer.errors')}</h2>
          ${S.log.length ? `<div class="list">${S.log.map((l) => `<div class="item"><span class="chip err">${new Date(l.time).toLocaleTimeString(lang)}</span><div class="grow small ellipsis" title="${esc(l.msg)}">${esc(l.msg.replace(/: (.+)/s, (_, why) => ': ' + errText(why)))}</div></div>`).join('')}</div>` : `<div class="muted small">${t('xfer.noErrors')}</div>`}</div>
      </div>`;
  }

  function addPanel() {
    const tabs = ['qr', 'manual', 'hotspot', 'usb'];
    let body = '';
    if (addTab === 'qr') body = qrCard();
    if (addTab === 'manual') {
      body = `<div class="note">${t('dev.manualIphone')}<div class="mono" style="margin-top:6px;font-weight:700;user-select:text">${esc(S.address || '—')}</div>
        <div class="mono code" style="font-size:22px;letter-spacing:4px;margin-top:4px">${S.code}</div></div>
        <h2 style="margin-top:18px">${t('dev.manualPc')}</h2>
        <div class="row wrap">
          <input type="text" id="m-ip" placeholder="${t('dev.ip')}" aria-label="${esc(t('dev.ip'))}" style="width:160px" inputmode="decimal">
          <input type="number" id="m-port" value="${S.port}" style="width:90px" aria-label="${t('dev.port')}">
          <input type="text" id="m-code" placeholder="${t('home.code')}" aria-label="${esc(t('home.code'))}" style="width:165px" maxlength="6" inputmode="numeric">
          <button class="btn primary" data-act="manual-connect" ${busy.manual ? 'disabled' : ''}>${icon('wifi')}${busy.manual ? t('dev.pairing') : t('dev.connect')}</button>
        </div>`;
    }
    if (addTab === 'hotspot') {
      body = `<p style="margin-top:0">${t('dev.hotspotIntro')}</p><ul class="plain"><li>${t('dev.hotspotA')}</li><li>${t('dev.hotspotB')}</li><li>${t('dev.hotspotC')}</li></ul>
        <div style="margin-top:14px"><button class="btn" data-act="open-hotspot">${icon('wifi')}${t('dev.hotspotOpen')}</button></div>`;
    }
    if (addTab === 'usb') {
      body = `<div class="note warn">${t('dev.usbBody')}</div><ul class="plain"><li>${t('dev.usbList1')}</li><li>${t('dev.usbList2')}</li><li>${t('dev.usbList3')}</li></ul>`;
    }
    return `<div class="card"><h2>${t('dev.add')}</h2>
      <div class="tabs" role="tablist">${tabs.map((k) => `<button class="tab ${k === addTab ? 'active' : ''}" role="tab" data-act="add-tab" data-id="${k}">${t('dev.tab.' + k)}</button>`).join('')}</div>${body}</div>`;
  }

  function diagItem(status, text, extra = '') {
    const ic = status === 'ok' ? 'check' : status === 'warn' ? 'shield' : 'x';
    return `<div class="item"><div class="avatar ${status === 'ok' ? 'ok' : status === 'warn' ? 'warn' : 'err'}">${icon(ic)}</div><div class="grow small">${text}</div>${extra}</div>`;
  }

  function diagCard() {
    let body = `<p class="muted small" style="margin:0 0 12px">${t('diag.intro')}</p>`;
    if (diag && !diag.running) {
      const h = S.health || {};
      const cat = h.category ? t('cat.' + h.category) : '';
      const net = S.addresses.find((a) => a.address === S.qrAddress);
      const items = [];
      items.push(net ? diagItem('ok', t('diag.network.ok', { iface: esc(net.iface), addr: net.address })) : diagItem('fail', t('diag.network.fail')));
      const fw = h.firewall || 'unknown';
      const fixBtn = fw === 'missing' || fw === 'blocked' ? `<button class="btn sm primary" data-act="diag-fix">${t('diag.fix')}</button>` : '';
      items.push(diagItem(fw === 'ok' ? 'ok' : fw === 'unknown' ? 'warn' : 'fail', t('diag.firewall.' + fw, { cat }), fixBtn));
      if (h.category === 'public') items.push(diagItem('warn', t('diag.publicHint'), `<button class="btn sm" data-act="open-network">${t('diag.openNetwork')}</button>`));
      items.push(S.port === 53318 ? diagItem('ok', t('diag.port.ok', { port: S.port })) : diagItem('warn', t('diag.port.warn', { port: S.port })));
      const free = diag.disk ? diag.disk.free : null;
      if (free != null) items.push(free > 1024 ** 3 ? diagItem('ok', t('diag.disk.ok', { free: fmtBytes(free) })) : diagItem('warn', t('diag.disk.warn', { free: fmtBytes(free) })));
      body += `<div class="list">${items.join('')}</div>`;
    }
    return `<div class="card"><h2>${t('diag.title')}</h2>${body}
      <div style="margin-top:12px"><button class="btn" data-act="diag-run" ${diag?.running ? 'disabled' : ''}>${icon('refresh')}${diag?.running ? t('diag.running') : t('diag.run')}</button></div></div>`;
  }

  function viewDevices() {
    const trustedIds = new Set(S.devices.map((d) => d.id));
    const nearby = S.peers.filter((p) => !trustedIds.has(p.id));
    const lsPeers = S.localsend?.peers || [];
    return `
      <h1>${t('dev.title')}</h1>
      <div class="grid2">
        <div class="stack">
          <div class="card"><h2>${t('dev.trusted')}</h2>
            ${S.devices.length ? `<div class="list">${S.devices.map((d) => `<div class="item">
              <div class="avatar">${icon(d.role === 'peer' || onlySends(d) ? 'laptop' : 'phone')}</div>
              <div class="grow"><div class="title ellipsis">${esc(d.name)}</div>
                <div class="muted small"><span class="dot ${d.online ? 'on' : ''}"></span> ${t(d.online ? 'dev.online' : 'dev.offline')} · ${t('dev.lastSeen', { t: ago(d.lastSeen) })}</div>
                <div class="muted small mono">${esc(d.address || '')}</div></div>
              ${onlySends(d) ? '' : `<button class="btn sm ghost" data-act="send-to" data-id="${esc(d.id)}" title="${t('dev.sendTo')}">${icon('send')}</button>`}
              <button class="btn sm ghost" data-act="rename-dev" data-id="${esc(d.id)}" title="${t('dev.rename')}">${icon('edit')}</button>
              <button class="btn sm ghost danger" data-act="remove-dev" data-id="${esc(d.id)}" title="${t('dev.remove')}">${icon('trash')}</button></div>`).join('')}</div>` : emptyState('shield', t('dev.none'))}
          </div>
          <div class="card"><h2>${t('dev.nearby')}</h2>
            ${nearby.length ? nearby.map((p) => `<div class="item"><div class="avatar">${icon('laptop')}</div>
              <div class="grow"><div class="title ellipsis">${esc(p.name)}</div><div class="muted small mono">${esc(p.address)}:${p.port}</div></div>
              <input type="text" id="code-${esc(p.id)}" placeholder="${t('home.code')}" maxlength="6" style="width:165px" inputmode="numeric" aria-label="${t('dev.codeLabel')}">
              <button class="btn sm primary" data-act="pair-peer" data-id="${esc(p.id)}" ${busy['p' + p.id] ? 'disabled' : ''}>${busy['p' + p.id] ? '…' : t('dev.pair')}</button></div>`).join('')
              : `<div class="muted small">${t('dev.nearbyEmpty')}</div>`}
          </div>
          <div class="card"><div class="row"><h2 class="grow" style="margin:0">${t('ls.devices')}</h2>
              <button class="btn sm" data-act="ls-scan" ${S.localsend?.scanning ? 'disabled' : ''}>${icon('refresh')}${S.localsend?.scanning ? t('ls.scanning') : t('ls.scan')}</button></div>
            <p class="muted small">${t('ls.devicesHint')}</p>
            ${lsPeers.length ? `<div class="list">${lsPeers.map((p) => `<div class="item"><div class="avatar">${icon(p.deviceType === 'mobile' ? 'phone' : 'laptop')}</div>
              <div class="grow"><div class="title ellipsis">${esc(p.alias)}</div><div class="muted small mono">${esc(p.address)}:${p.port}${p.deviceModel ? ' · ' + esc(p.deviceModel) : ''}</div></div>
              <button class="btn sm ghost" data-act="ls-fav" data-id="${esc(p.fingerprint)}" title="${t(isFav(p.fingerprint) ? 'ls.unfav' : 'ls.fav')}" aria-pressed="${isFav(p.fingerprint)}">${isFav(p.fingerprint) ? '★' : '☆'}</button>
              <button class="btn sm ghost" data-act="send-to" data-id="ls:${esc(p.fingerprint)}" title="${t('dev.sendTo')}">${icon('send')}</button></div>`).join('')}</div>`
              : `<div class="muted small">${t('ls.none')}</div>`}
            <div class="muted small" style="margin-top:12px">${t('ls.ipHint')}</div>
            <div class="row wrap" style="margin-top:6px">
              <input type="text" id="ls-ip" placeholder="${t('dev.ip')}" aria-label="${esc(t('dev.ip'))}" style="width:160px" inputmode="decimal">
              <input type="number" id="ls-port" value="53317" style="width:90px" aria-label="${t('dev.port')}">
              <button class="btn" data-act="ls-add" ${busy.lsAdd ? 'disabled' : ''}>${icon('plus')}${t('ls.add')}</button></div>
          </div>
        </div>
        <div class="stack">${addPanel()}${diagCard()}</div>
      </div>`;
  }

  const isFav = (fp) => (S.settings.lsFavorites || []).some((x) => x.fingerprint === fp);

  // Asks before a delete that cannot be undone, then makes the same IPC call as before.
  const askConfirm = (tk, bk, channel, ...args) => { dialog = { kind: 'confirm', tk, bk, channel, args }; renderModals(); };

  // Text to a LocalSend device; a PIN-protected receiver opens the PIN dialog and retries.
  async function sendLsText(dev, text, pin) {
    try {
      await lf.call('ls:sendText', dev.fingerprint, text, pin);
      lsDraft = ''; toast('success', t('ls.textSent'));
    } catch (e) {
      if (!/PIN_(REQUIRED|WRONG)/.test(e.message)) throw e;
      dialog = { kind: 'lsPin', mode: 'text', dev, text, alias: dev.name, wrong: /PIN_WRONG/.test(e.message) };
      renderModals();
    }
  }

  function viewSettings() {
    const s = S.settings;
    const sw = (key, checked, label) => `<label class="switch"><input type="checkbox" data-set="${key}" aria-label="${esc(label)}" ${checked ? 'checked' : ''}><span></span></label>`;
    const sel = (key, val, label, opts) => `<select data-set="${key}" aria-label="${esc(label)}">${opts.map(([v, l]) => `<option value="${v}" ${v === val ? 'selected' : ''}>${l}</option>`).join('')}</select>`;
    return `
      <h1>${t('set.title')}</h1>
      <div class="stack">
        <div class="card"><h2>${t('set.device')}</h2>
          <div class="field"><div>${t('set.deviceName')}</div><input type="text" data-set-text="deviceName" aria-label="${esc(t('set.deviceName'))}" value="${esc(s.deviceName)}" maxlength="40"></div>
          <div class="field"><div>${t('set.folder')}</div><div class="row"><div class="grow mono ellipsis small" title="${esc(s.downloadDir)}">${esc(s.downloadDir)}</div><button class="btn sm" data-act="change-folder">${t('recv.change')}</button><button class="btn sm" data-act="open-folder" aria-label="${esc(t('recv.open'))}">${icon('folder')}</button></div></div>
          <div class="field"><div>${t('set.startup')}<div class="hint">${t('set.startupHint')}</div></div>${S.store ? `<div><button class="btn sm" data-act="open-startup">${t('set.startupOpen')}</button></div>` : sw('launchAtStartup', s.launchAtStartup, t('set.startup'))}</div>
          <div class="field"><div>${t('set.notifications')}</div>${sw('notifications', s.notifications, t('set.notifications'))}</div>
          <div class="field"><div>${t('set.saveHistory')}</div>${sw('saveHistory', s.saveHistory, t('set.saveHistory'))}</div>
        </div>
        <div class="card"><h2>${t('set.appearance')}</h2>
          <div class="field"><div>${t('set.language')}</div>${sel('language', s.language, t('set.language'), [['auto', t('set.lang.auto')], ...Object.entries(window.I18N).map(([l, texts]) => [l, texts['lang.name']])])}</div>
          <div class="field"><div>${t('set.theme')}</div>${sel('theme', s.theme, t('set.theme'), [['system', t('set.theme.system')], ['light', t('set.theme.light')], ['dark', t('set.theme.dark')]])}</div>
        </div>
        <div class="card"><h2>${t('set.security')}</h2>
          <div class="field"><div>${t('recv.auto')}<div class="hint">${t('recv.autoHint')}</div></div>${sw('autoAcceptTrusted', s.autoAcceptTrusted, t('recv.auto'))}</div>
          <div class="field"><div>${t('set.chatAuto')}<div class="hint">${t('set.chatAutoHint')}</div></div>${sw('chatAutoAccept', s.chatAutoAccept, t('set.chatAuto'))}</div>
          <div class="note" style="margin-top:8px">${icon('shield')} ${t('set.securityNote')}</div>
          <div class="note warn" style="margin-top:10px">${t('set.firewall')}<div style="margin-top:8px"><button class="btn sm" data-act="open-firewall">${t('set.firewallOpen')}</button></div></div>
        </div>
        <div class="card"><h2>${t('lsset.title')}</h2>
          <div class="field"><div>${t('lsset.pin')}<div class="hint">${t('lsset.pinHint')}</div></div><input type="text" data-set-text="lsPin" aria-label="${esc(t('lsset.pin'))}" value="${esc(s.lsPin)}" maxlength="32" placeholder="${t('lsset.pinOff')}" spellcheck="false" dir="ltr" style="width:140px"></div>
          <div class="field"><div>${t('lsset.quick')}<div class="hint">${t('lsset.quickHint')}</div></div>${sel('lsQuickSave', s.lsQuickSave, t('lsset.quick'), [['off', t('lsset.quick.off')], ['favorites', t('lsset.quick.favorites')], ['all', t('lsset.quick.all')]])}</div>
          ${s.lsQuickSave === 'all' ? `<div class="note warn" style="margin:6px 0">${t('lsset.quickAllWarn')}</div>` : ''}
          ${s.lsFavorites.length ? `<div class="field"><div>${t('lsset.favorites')}</div><div class="row wrap">${s.lsFavorites.map((x) => `<span class="chip">${esc(x.alias || x.fingerprint.slice(0, 8))} <button class="btn sm ghost" data-act="ls-fav" data-id="${esc(x.fingerprint)}" title="${t('ls.unfav')}">×</button></span>`).join('')}</div></div>` : ''}
          <div class="field"><div>${t('lsset.checksums')}<div class="hint">${t('lsset.checksumsHint')}</div></div>${sw('lsChecksums', s.lsChecksums, t('lsset.checksums'))}</div>
          ${S.localsend ? `<div class="muted small" style="margin-top:8px">${t('lsset.info', { p: S.localsend.port })} · <span class="mono">${esc(S.localsend.fingerprint.slice(0, 16))}…</span></div>` : ''}
        </div>
        ${S.store ? '' : `<div class="card"><h2>${t('upd.title')}</h2>
          <div class="field"><div>${t('upd.address')}<div class="hint">${t('upd.hint')}</div></div><input type="text" data-set-text="updateUrl" aria-label="${esc(t('upd.address'))}" value="${esc(s.updateUrl)}" placeholder="${t('upd.placeholder')}" spellcheck="false" dir="ltr"></div>
          <div class="field"><div>${t('upd.auto')}<div class="hint">${t('upd.autoHint')}</div></div>${sw('autoUpdate', s.autoUpdate, t('upd.auto'))}</div>
          <div class="row wrap" style="margin-top:10px"><div class="grow small">${updateStatusText()}<div class="muted small">${t('upd.current', { v: S.version })}</div></div>
            ${S.update?.status === 'downloaded' ? `<button class="btn primary" data-act="upd-install">${icon('refresh')}${t('upd.install')}</button>` : `<button class="btn" data-act="upd-check" ${['checking', 'downloading'].includes(S.update?.status) ? 'disabled' : ''}>${icon('refresh')}${t('upd.check')}</button>`}</div>
          ${S.update?.status === 'downloading' ? `<div class="progress" style="margin-top:10px"><i style="width:${S.update.percent || 0}%"></i></div>` : ''}
          <div class="note warn" style="margin-top:12px">${t('upd.note')}</div>
        </div>`}
        <div class="card"><h2>${t('set.welcome')}</h2><button class="btn" data-act="show-welcome">${t('set.showWelcome')}</button></div>
        <div class="card"><h2>${t('set.about')}</h2>
          <div class="row"><div class="brand-mark" style="color:#fff">${icon('logo')}</div><div><div class="title">LocalFlow</div>
            <div class="muted small">${t('set.version', { v: S.version })} · ${t('set.port', { p: S.port })}</div><div class="muted small">${esc(t('tagline'))}</div></div></div>
        </div>
      </div>`;
  }

  // ---------- chat ----------
  const chatDevices = () => S.devices.filter((d) => d.role === 'client' && !onlySends(d));
  const chatName = (d) => d.name + (S.chatUnread[d.id] ? ` (${S.chatUnread[d.id]})` : '');
  const unreadTotal = () => Object.values(S.chatUnread || {}).reduce((x, y) => x + y, 0);
  const hhmm = (ts) => new Date(ts).toLocaleTimeString(lang, { hour: '2-digit', minute: '2-digit' });
  const dayLabel = (ts) => new Date(ts).toLocaleDateString(lang, { weekday: 'long', day: 'numeric', month: 'long' });
  const linkify = (escaped) => escaped.replace(/(https?:\/\/[^\s<]+)/g, (u) => `<a href="#" data-act="open-url" data-url="${u}">${u}</a>`);
  const chatMessages = () => S.chat.filter((m) => m.deviceId === chatDevice).sort((x, y) => x.time - y.time);

  function msgHtml(m) {
    const mine = m.from === 'pc';
    let body = '';
    if (m.kind === 'text') body = `<div class="mtext" dir="auto">${linkify(esc(m.text))}</div>`;
    else {
      const isImg = IMG.includes(ext(m.file.name));
      body = isImg
        ? `<img class="mimg" src="${fileUrl(m.file.path)}" alt="${esc(m.file.name)}" data-act="lightbox" data-path="${esc(m.file.path)}" data-fb="1">`
        : '';
      body += `<div class="mfile"><span class="avatar">${icon(kindIcon({ name: m.file.name }))}</span><span class="grow"><span class="title ellipsis" style="display:block">${esc(m.file.name)}</span><span class="muted small">${fmtBytes(m.file.size)}</span></span>
        <button class="btn sm ghost" data-act="show-item" data-path="${esc(m.file.path)}" title="${t('recv.show')}">${icon('folder')}</button></div>`;
    }
    const tools = (m.kind === 'text' ? `<button class="mtool" data-act="chat-copy" data-id="${m.id}" title="${t('chat.copy')}">${icon('copy')}</button>` : '')
      + `<button class="mtool" data-act="chat-del" data-id="${m.id}" title="${t('chat.delete')}">${icon('trash')}</button>`;
    return `<div class="msg ${mine ? 'mine' : ''}"><div class="bubble">${body}<div class="mmeta"><span>${hhmm(m.time)}</span><span class="mtools">${tools}</span></div></div></div>`;
  }

  function chatListHtml() {
    const msgs = chatMessages();
    if (!msgs.length) return `<div class="empty" style="margin:auto"><div class="ring">${icon('chat')}</div><div>${t('chat.empty')}</div></div>`;
    let day = '';
    return msgs.map((m) => {
      const d = new Date(m.time).toDateString();
      const sep = d !== day ? `<div class="daysep"><span>${esc(dayLabel(m.time))}</span></div>` : '';
      day = d;
      return sep + msgHtml(m);
    }).join('');
  }

  function viewChat() {
    const devs = chatDevices();
    if (!devs.length) return `<h1>${t('nav.chat')}</h1><p class="sub">${t('chat.hint')}</p><div class="card">${emptyState('devices', t('chat.noDevice'), `<button class="btn primary" data-act="nav" data-view="devices">${t('send.pairNow')}</button>`)}</div>`;
    if (!chatDevice || !devs.find((d) => d.id === chatDevice)) chatDevice = devs[0].id;
    const dev = devs.find((d) => d.id === chatDevice);
    chatSig = ''; // force the list to be redrawn and scrolled to the end
    return `<div class="chat-wrap card">
      <div class="chat-head">
        <div class="avatar">${icon('phone')}</div>
        <div class="grow"><div class="title ellipsis">${esc(dev.name)}</div><div id="chat-state" class="muted small">${chatState(dev)}</div></div>
        ${devs.length > 1 ? `<select data-change="chat-device" aria-label="${esc(t('chat.device'))}">${devs.map((d) => `<option value="${d.id}" ${d.id === chatDevice ? 'selected' : ''}>${esc(chatName(d))}</option>`).join('')}</select>` : ''}
        <button class="btn sm ghost" data-act="chat-clear" title="${t('chat.clear')}">${icon('trash')}</button>
      </div>
      <div id="chat-list" class="chat-list"></div>
      <div class="chat-input">
        <button class="btn ghost" data-act="chat-attach" title="${t('chat.attach')}" aria-label="${t('chat.attach')}">${icon('clip')}</button>
        <textarea id="chat-input" rows="1" placeholder="${t('chat.placeholder')}" aria-label="${t('chat.placeholder')}"></textarea>
        <button class="btn primary" data-act="chat-send">${icon('send')}${t('chat.send')}</button>
      </div></div>`;
  }

  const chatState = (d) => `<span class="dot ${d.online ? 'on' : ''}"></span> ${t(d.online ? 'dev.online' : 'dev.offline')} · ${t('chat.hint')}`;
  const chatStructKey = () => JSON.stringify([lang, S.settings.theme, chatDevice, chatDevices().map((d) => [d.id, d.name])]);

  function updateChatList() {
    const list = $('#chat-list');
    if (!list) return;
    const msgs = chatMessages();
    const sig = JSON.stringify(msgs.map((m) => m.id));
    if (sig === chatSig) return;
    const first = chatSig === '';
    chatSig = sig;
    list.innerHTML = chatListHtml();
    if (first || chatStick) list.scrollTop = list.scrollHeight;
    chatRead();
  }

  function chatRead() {
    if (view === 'chat' && S?.chatUnread[chatDevice] && document.hasFocus()) lf.call('chat:read', chatDevice).catch(() => {});
  }
  window.addEventListener('focus', chatRead);

  async function chatSend() {
    const el = $('#chat-input');
    const text = el.value.trim();
    if (!text || !chatDevice) return;
    el.value = ''; chatDraft = ''; el.style.height = '';
    chatStick = true;
    await lf.call('chat:sendText', chatDevice, text);
  }

  async function chatSendPaths(paths) {
    if (!paths.length || !chatDevice) return;
    chatStick = true;
    await lf.call('chat:sendFiles', chatDevice, paths);
  }

  function readAsBase64(file) {
    return new Promise((resolve, reject) => {
      const r = new FileReader();
      r.onload = () => resolve(String(r.result).split(',')[1]);
      r.onerror = () => reject(r.error);
      r.readAsDataURL(file);
    });
  }

  document.addEventListener('paste', async (e) => {
    if (view !== 'chat' || !chatDevice || e.target.id !== 'chat-input') return;
    const files = [...(e.clipboardData?.files || [])];
    if (!files.length) return; // plain text paste is handled by the textarea
    e.preventDefault();
    try {
      const paths = lf.pathsFromFiles(files);
      if (paths.length === files.length) return await chatSendPaths(paths);
      for (const f of files) {
        if (!f.type.startsWith('image/')) continue;
        chatStick = true;
        await lf.call('chat:sendImage', chatDevice, await readAsBase64(f), f.type);
      }
    } catch (err) { toast('error', errText(err)); }
  });
  document.addEventListener('input', (e) => {
    if (e.target.id === 'ls-text') { lsDraft = e.target.value; return; }
    if (e.target.id !== 'chat-input') return;
    chatDraft = e.target.value;
    e.target.style.height = 'auto';
    e.target.style.height = Math.min(140, e.target.scrollHeight) + 'px';
  });
  document.addEventListener('scroll', (e) => {
    if (e.target.id === 'chat-list') chatStick = e.target.scrollHeight - e.target.scrollTop - e.target.clientHeight < 80;
  }, true);
  document.addEventListener('load', (e) => {
    if (e.target.classList?.contains('mimg') && chatStick) { const l = $('#chat-list'); if (l) l.scrollTop = l.scrollHeight; }
  }, true);

  // Errors arrive in English, or as Windows reports them ("ENOENT: …"). i18n.js has the words to show under "err."
  // One it has no words for gets the general sentence, with the original words after it.
  const errText = (e) => {
    const m = String(e?.message ?? e ?? '');
    const keys = [m, m.replace(/ \(\d+\)$/, ''), /\bE[A-Z]{3,}\b/.exec(m)?.[0]].filter(Boolean).map((k) => 'err.' + k);
    const known = keys.find((k) => window.I18N.ar[k]); // English has no entry for its own words; every other language has them all
    if (known) return window.I18N[lang][known] || m;
    return m ? `${t('err.generic')} (\u2066${m}\u2069)` : t('err.generic'); // marked left-to-right: the original words are English
  };

  function viewHelp() {
    const shown = [...document.querySelectorAll('.faq')]; // a redraw keeps the answers that the user opened
    const items = Array.from({ length: 10 }, (_, i) => i + 1).filter((n) => !(S.store && n === 9)).map((n, i) => `<details class="faq" ${(shown[i] ? shown[i].open : n === 1) ? 'open' : ''}><summary>${t('help.q' + n)}</summary><p>${t('help.a' + n)}</p></details>`).join('');
    return `<h1>${t('help.title')}</h1><p class="sub">${t('help.sub')}</p>
      <div class="row wrap" style="margin-bottom:16px"><button class="btn primary" data-act="show-welcome">${icon('help')}${t('help.guide')}</button><button class="btn" data-act="diag-open">${icon('shield')}${t('help.check')}</button></div>
      <div class="card">${items}</div>`;
  }

  function updateStatusText() {
    const u = S.update || { status: 'idle' };
    if (u.status === 'error') {
      const code = String(u.error || '').replace(/^update-/, '');
      const msg = ['no-url', 'dev'].includes(code) ? t('upd.err.' + code) : t('upd.status.error', { e: esc(u.error || '') });
      return `<span class="err-text">${msg}</span>`;
    }
    if (u.status === 'idle') return t(u.url ? 'upd.status.idleSet' : 'upd.status.idle');
    if (u.status === 'downloading') return t('upd.status.downloading', { v: esc(u.version || ''), pct: Math.round(u.percent || 0) });
    if (u.status === 'downloaded') return t('upd.status.downloaded', { v: esc(u.version || '') });
    return t('upd.status.' + u.status) + (u.status === 'uptodate' && u.checkedAt ? ' · ' + ago(u.checkedAt) : '');
  }

  const VIEWS = { home: viewHome, send: viewSend, chat: viewChat, help: viewHelp, receive: viewReceive, transfers: viewTransfers, devices: viewDevices, settings: viewSettings };
  const NAV = [['home', 'home'], ['send', 'send'], ['chat', 'chat'], ['receive', 'download'], ['transfers', 'activity'], ['devices', 'devices'], ['help', 'help'], ['settings', 'settings']];

  // ---------- welcome wizard ----------
  const wizardOpen = () => !S.settings.onboarded && !wizard.dismissed && S.devices.length === 0 || wizard.forced;
  function wizardHtml() {
    const steps = 4;
    const h = S.health || {};
    let body = '';
    if (wizard.step === 0) {
      body = `<div class="brand-mark" style="width:64px;height:64px;border-radius:18px;margin-bottom:14px">${icon('logo')}</div>
        <h3>${t('wiz.title0')}</h3><p class="muted" style="margin:6px 0 14px">${t('wiz.body0')}</p>
        ${['wiz.point1', 'wiz.point2', 'wiz.point3'].map((k) => `<div class="row" style="margin:8px 0"><span class="chip ok">${icon('check')}</span><span>${t(k)}</span></div>`).join('')}`;
    } else if (wizard.step === 1) {
      const ok = h.firewall === 'ok';
      const need = h.firewall === 'missing' || h.firewall === 'blocked';
      body = `<h3>${t('wiz.title1')}</h3><div class="row" style="margin:14px 0"><div class="avatar ${ok ? 'ok' : need ? 'warn' : ''}">${icon(ok ? 'check' : 'shield')}</div>
        <div class="grow">${t(ok ? 'wiz.ok' : need ? 'wiz.fix' : 'wiz.unknown')}</div></div>
        ${need ? `<button class="btn primary" data-act="diag-fix">${icon('shield')}${t('wiz.allow')}</button>` : ''}`;
    } else if (wizard.step === 2) {
      const dv = S.devices[0];
      body = `<h3>${t('wiz.title2')}</h3>${dv ? `<div class="row" style="margin:16px 0"><div class="avatar ok">${icon('check')}</div><div class="title">${t('wiz.connected', { name: esc(dv.name) })}</div></div>`
        : `${S.qr ? `<div class="qr-wrap" style="margin-top:12px"><div class="qr"><img src="${S.qr}" alt="QR"></div><div class="grow"><div class="muted small">${t('home.code')}</div><div class="code mono">${S.code}</div></div></div><ol class="steps"><li>${t('home.step1')}</li><li>${t('home.step2')}</li><li>${t('home.step3')}</li></ol>` : `<div class="note warn">${t('home.noNetwork')}</div>`}
        <div class="row muted small" style="margin-top:10px"><span class="dot"></span>${t('wiz.waiting')}</div>`}`;
    } else {
      body = `<div class="avatar ok" style="width:56px;height:56px;margin-bottom:12px">${icon('check')}</div><h3>${t('wiz.title3')}</h3><p class="muted">${t('wiz.body3')}</p>`;
    }
    const dots = Array.from({ length: steps }, (_, i) => `<i style="width:${i === wizard.step ? 22 : 8}px;height:8px;border-radius:9px;background:${i === wizard.step ? 'var(--primary)' : 'var(--border)'};display:inline-block;transition:width .2s"></i>`).join(' ');
    return `<div class="modal-bg"><div class="modal wizard" role="dialog" aria-modal="true">${body}
      <div class="row" style="margin-top:22px"><div class="grow">${dots}</div>
        ${wizard.step === 0 ? `<button class="btn ghost" data-act="wiz-skip">${t('wiz.skip')}</button>` : `<button class="btn ghost" data-act="wiz-back">${t('wiz.back')}</button>`}
        ${wizard.step < steps - 1 ? `<button class="btn primary" data-act="wiz-next">${t('wiz.next')}</button>` : `<button class="btn primary" data-act="wiz-finish">${t('wiz.finish')}</button>`}
      </div></div></div>`;
  }

  // Renders replace the DOM, so focus is found again by what the control is, not by the old node.
  function focusSelector(el) {
    if (!el || el === document.body) return '';
    if (el.id) return '#' + CSS.escape(el.id);
    const data = [...el.attributes].filter((x) => x.name.startsWith('data-'));
    return data.length ? el.tagName + data.map((x) => `[${x.name}="${CSS.escape(x.value)}"]`).join('') : '';
  }
  const refocus = (sel) => { if (sel) $('#app').querySelector(sel)?.focus({ preventScroll: true }); };
  let focusBeforeModal = '';

  // ---------- modals ----------
  function renderModals() {
    const host = $('#modals') || Object.assign(document.body.appendChild(document.createElement('div')), { id: 'modals' });
    const wiz = wizardOpen();
    const key = JSON.stringify([S.pairRequests.map((r) => r.id), S.offers.map((o) => o.id), dialog, S.localsend?.pinWait, (S.share?.visitors || []).filter((v) => v.status === 'pending').map((v) => v.ip), lang, wiz ? [wizard.step, S.health?.firewall, S.devices.length, S.qrUrl, S.settings.theme] : 0]);
    if (key === lastModalKey) return;
    lastModalKey = key;
    const parts = [];
    for (const r of S.pairRequests) {
      parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t('modal.pairTitle')}</h3>
        <div class="row" style="margin:12px 0"><div class="avatar">${icon(r.kind === 'desktop' ? 'laptop' : 'phone')}</div><div class="grow"><div class="title">${esc(r.name)}</div><div class="muted small mono">${esc(r.address)}</div></div></div>
        <p class="muted" style="margin:0">${t('modal.pairBody', { name: esc(r.name) })}</p>
        <div class="actions"><button class="btn" data-act="pair-no" data-id="${r.id}">${t('modal.deny')}</button><button class="btn primary" data-act="pair-yes" data-id="${r.id}">${icon('check')}${t('modal.approve')}</button></div></div></div>`);
    }
    if (!S.pairRequests.length) {
      for (const o of S.offers) {
        const pick = o.files && o.files.length > 1;
        parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t('modal.incomingTitle')}</h3>
          <p style="margin:6px 0">${t('recv.wants', { name: esc(o.deviceName), n: o.count, size: fmtBytes(o.total) })}</p>
          ${pick ? `<div class="row small" style="margin:6px 0"><label class="row" style="gap:6px"><input type="checkbox" id="offer-all" ${o.files.every((f) => !offerOff.has(f.id)) ? 'checked' : ''}>${t('recv.pickAll')}</label></div>
            <div class="offer-files" style="max-height:220px;overflow:auto;border:1px solid var(--border, #8884);border-radius:10px;padding:4px 10px">${o.files.map((f) => `<label class="row small" style="gap:8px;padding:4px 0"><input type="checkbox" class="offer-file" value="${esc(f.id)}" ${offerOff.has(f.id) ? '' : 'checked'}><span class="grow ellipsis">${esc(f.name)}</span><span class="muted">${fmtBytes(f.size)}</span></label>`).join('')}</div>`
            : `<div class="muted small ellipsis">${o.names.map(esc).join(', ')}</div>`}
          <div class="actions"><button class="btn" data-act="offer-no" data-id="${o.id}">${t('recv.decline')}</button><button class="btn primary" data-act="offer-yes" data-id="${o.id}">${icon('check')}${t('recv.accept')}</button></div></div></div>`);
        break;
      }
    }
    if (dialog?.kind === 'rename') {
      parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t('dev.rename')}</h3>
        <input type="text" id="rename-input" value="${esc(dialog.name)}" maxlength="40" style="width:100%;margin-top:10px" aria-label="${t('dev.renamePrompt')}">
        <div class="actions"><button class="btn" data-act="dialog-close">${t('common.cancel')}</button><button class="btn primary" data-act="rename-save">${t('common.save')}</button></div></div></div>`);
    }
    const sv = (S.share?.visitors || []).find((v) => v.status === 'pending');
    if (sv && !S.pairRequests.length) {
      parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t('share.reqTitle')}</h3>
        <p class="muted" style="margin:6px 0">${t('share.reqBody', { ip: esc(sv.ip) })}</p>
        <div class="actions"><button class="btn" data-act="share-no" data-id="${esc(sv.ip)}">${t('recv.decline')}</button><button class="btn primary" data-act="share-yes" data-id="${esc(sv.ip)}">${icon('check')}${t('recv.accept')}</button></div></div></div>`);
    }
    const pw = S.localsend?.pinWait;
    const pinMode = dialog?.kind === 'lsPin' ? dialog : (pw && !dialog ? { kind: 'lsPin', mode: 'files', alias: pw.alias, wrong: pw.wrong } : null);
    if (pinMode) {
      parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t('lspin.title')}</h3>
        <p class="muted" style="margin:6px 0">${t('lspin.body', { name: esc(pinMode.alias) })}</p>
        ${pinMode.wrong ? `<div class="note warn" style="margin:6px 0">${t('lspin.wrong')}</div>` : ''}
        <input type="password" id="lspin-input" maxlength="32" style="width:100%;margin-top:10px" dir="ltr" autocomplete="off" aria-label="${t('lspin.title')}">
        <div class="actions"><button class="btn" data-act="lspin-cancel">${t('common.cancel')}</button><button class="btn primary" data-act="lspin-ok">${icon('send')}${t('lspin.send')}</button></div></div></div>`);
    }
    if (dialog?.kind === 'image') {
      parts.push(`<div class="modal-bg" data-act="dialog-close"><img class="lightbox" src="${fileUrl(dialog.path)}" alt=""></div>`);
    }
    if (dialog?.kind === 'clearChat') {
      parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t('chat.clear')}</h3>
        <p class="muted">${t('chat.clearConfirm', { name: esc(dialog.name) })}</p>
        <div class="actions"><button class="btn" data-act="dialog-close">${t('common.cancel')}</button><button class="btn danger" data-act="chat-clear-confirm">${icon('trash')}${t('chat.clear')}</button></div></div></div>`);
    }
    if (dialog?.kind === 'confirm') {
      parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t(dialog.tk)}</h3>
        <p class="muted">${t(dialog.bk)}</p>
        <div class="actions"><button class="btn" data-act="dialog-close">${t('common.cancel')}</button><button class="btn danger" data-act="confirm-yes">${icon('trash')}${t(dialog.tk)}</button></div></div></div>`);
    }
    if (dialog?.kind === 'remove') {
      parts.push(`<div class="modal-bg"><div class="modal" role="dialog" aria-modal="true"><h3>${t('dev.remove')}</h3>
        <p class="muted">${t('dev.removeConfirm', { name: esc(dialog.name) })}</p>
        <div class="actions"><button class="btn" data-act="dialog-close">${t('common.cancel')}</button><button class="btn danger" data-act="remove-confirm">${icon('trash')}${t('dev.remove')}</button></div></div></div>`);
    }
    if (wiz && !S.pairRequests.length && !S.offers.length) parts.unshift(wizardHtml());
    const wasOpen = !!host.querySelector('.modal');
    if (!wasOpen) focusBeforeModal = focusSelector(document.activeElement);
    const typing = host.querySelector('#rename-input, #lspin-input');
    host.innerHTML = parts.join('');
    const modals = [...host.querySelectorAll('.modal')];
    $('#app').inert = modals.length > 0; // Tab stays inside the dialog
    if (wasOpen && !modals.length) refocus(focusBeforeModal);
    const input = host.querySelector('#rename-input, #lspin-input');
    input?.focus();
    if (input && input.id === typing?.id) input.value = typing.value; // another request came: the text stays
    else input?.select();
    // Name each dialog by its title and move focus into the top one. The box is focused, not a button,
    // so an Enter or Space typed as the dialog opens cannot accept anything.
    modals.forEach((m, i) => {
      const h = m.querySelector('h3');
      if (h) { h.id = `modal-title-${i}`; m.setAttribute('aria-labelledby', h.id); }
      m.tabIndex = -1;
    });
    if (modals.length && !host.querySelector('#rename-input, #lspin-input')) modals[modals.length - 1].focus();
  }

  // ---------- render ----------
  function applyPrefs() {
    const s = S.settings;
    lang = S.lang;
    const h = document.documentElement;
    h.dataset.theme = s.theme;
    h.lang = lang;
    h.dir = lang === 'ar' ? 'rtl' : 'ltr';
    $('#drop-text').textContent = t('home.drop');
  }

  function sidebarHtml() {
    const live = S.transfers.filter(isLive).length;
    const badge = (n) => (n ? `<span class="badge">${n}</span>` : '');
    return `<aside class="sidebar">
        <div class="brand"><div class="brand-mark">${icon('logo')}</div><div><b>LocalFlow</b><small>${t('home.network')}${lang === 'fr' ? '\u00a0' : ''}: ${S.addresses.length ? 'Wi-Fi / LAN' : '—'}</small></div></div>
        ${NAV.map(([k, ic]) => `<button class="nav ${k === view ? 'active' : ''}" data-act="nav" data-view="${k}">${icon(ic)}<span>${t('nav.' + k)}</span>${k === 'transfers' ? badge(live) : k === 'receive' ? badge(S.offers.length) : k === 'chat' ? badge(unreadTotal() - (view === 'chat' && document.hasFocus() && S.chatUnread[chatDevice] || 0)) : ''}</button>`).join('')}
        <div class="spacer"></div><div class="foot">${esc(S.settings.deviceName)}<br>v${S.version}</div>
      </aside>`;
  }

  // A rebuild between mouse down and up swaps the button under the cursor and the click is lost.
  let pointerDown = false;
  let renderPending = false;
  document.addEventListener('pointerdown', () => { pointerDown = true; }, true);
  // pointercancel: the press became a scroll by touch or the drag of a picture, and no pointerup follows
  for (const end of ['pointerup', 'pointercancel']) document.addEventListener(end, () => { pointerDown = false; if (renderPending) setTimeout(() => { if (renderPending) { renderPending = false; render(); } }, 0); }, true);

  function render() {
    if (!S) return;
    if (pointerDown) { renderPending = true; return; }
    renderPending = false;
    applyPrefs();
    renderModals();
    renderUpdateCard();
    const app = $('#app');
    // Chat keeps its input and scroll position: only the message list and the sidebar badges are refreshed.
    if (view === 'chat' && renderedView === 'chat' && renderedLang === lang && $('#chat-list') && chatStructKey() === chatKey) {
      updateChatList();
      $('#chat-state').innerHTML = chatState(chatDevices().find((d) => d.id === chatDevice));
      const names = app.querySelector('[data-change="chat-device"]')?.options || [];
      chatDevices().forEach((d, i) => { if (names[i]) names[i].text = chatName(d); });
      const sb = app.querySelector('.sidebar');
      const navFocus = sb?.contains(document.activeElement) ? focusSelector(document.activeElement) : '';
      if (sb) sb.outerHTML = sidebarHtml();
      refocus(navFocus);
      return;
    }
    const a = document.activeElement;
    const typing = a && app.contains(a) && a.type !== 'checkbox' && a.id !== 'chat-input' && a.matches('input, textarea, select:open'); // chat-input: chatDraft keeps its text
    if (typing && renderedView === view && renderedLang === lang) return; // never rebuild a page while the user is typing in it
    const keepFocus = a && app.contains(a) ? focusSelector(a) : '';
    const main = app.querySelector('main');
    const scroll = main && renderedView === view ? main.scrollTop : 0;
    // Keep what the user typed in connect forms: state updates rebuild the page between clicks.
    const typed = {};
    if (renderedView === view) app.querySelectorAll('input[id^="m-"], input[id^="ls-"], input[id^="code-"]').forEach((el) => { typed[el.id] = el.value; });
    if (view === 'chat' && S.chatUnread[chatDevice] === undefined && !chatDevice) chatDevice = chatDevices()[0]?.id || null;
    app.innerHTML = `<div class="shell">${sidebarHtml()}
      <main class="${view === 'chat' ? 'chat-mode' : ''}"><div class="view ${renderedView !== view ? 'enter' : ''}">${VIEWS[view]()}</div></main></div>`;
    for (const [id, v] of Object.entries(typed)) { const el = document.getElementById(id); if (el) el.value = v; }
    const m = app.querySelector('main');
    if (m && view !== 'chat') m.scrollTop = scroll;
    refocus(keepFocus);
    if (view === 'chat') {
      chatKey = chatStructKey();
      const input = $('#chat-input');
      if (input) { input.value = chatDraft; input.style.height = 'auto'; input.style.height = Math.min(140, input.scrollHeight) + 'px'; if (renderedView !== 'chat') input.focus(); }
      updateChatList();
    }
    renderedView = view;
    renderedLang = lang;
  }

  function toast(kind, text) {
    const el = document.createElement('div');
    el.className = `toast ${kind}`;
    el.textContent = text;
    $('#toasts').appendChild(el);
    setTimeout(() => el.remove(), 4000);
  }

  // Corner card when a new version is found: shows the download, then enables "Update".
  // Closing it hides it until the next step (download finished) or the next launch.
  let updDismissed = '';
  let updKey = '';
  function notesUrl(u) {
    const m = /^https:\/\/github\.com\/([\w.-]+)\/([\w.-]+)\/releases\/latest\/download\/$/.exec(u.url || '');
    return m ? `https://github.com/${m[1]}/${m[2]}/releases/tag/v${encodeURIComponent(u.version)}` : null;
  }
  function renderUpdateCard() {
    const u = S.update || {};
    const live = u.version && (u.status === 'downloading' || u.status === 'downloaded');
    const step = live ? u.status + ' ' + u.version : '';
    const show = live && updDismissed !== step;
    const ready = u.status === 'downloaded';
    const key = show ? [step, Math.round(u.percent || 0), lang].join('|') : '';
    if (key === updKey) return;
    updKey = key;
    const host = $('#upd-card');
    if (!show) { host.innerHTML = ''; return; }
    const notes = notesUrl(u);
    host.innerHTML = `<div class="updcard" role="dialog" aria-label="${esc(t('upd.cardTitle'))}">
      <div class="updcard-head"><span class="updcard-ic">${icon('download')}</span><span class="updcard-title">${t('upd.cardTitle')}</span>
        <button class="btn sm ghost" data-act="upd-dismiss" aria-label="${esc(t('common.close'))}">${icon('x')}</button></div>
      <div class="updcard-body">${t('upd.cardBody', { v: esc(u.version) })}</div>
      ${ready ? '' : `<div class="muted small" style="margin-top:6px">${t('upd.status.downloading', { v: esc(u.version), pct: Math.round(u.percent || 0) })}</div>
        <div class="progress"><i style="width:${u.percent || 0}%"></i></div>`}
      <div class="updcard-actions">
        ${notes ? `<button class="btn sm" data-act="upd-notes" data-url="${esc(notes)}">${icon('file')}${t('upd.whatsNew')}</button>` : ''}
        <button class="btn sm primary" data-act="upd-install" ${ready ? '' : 'disabled'}>${icon('download')}${t('upd.update')}</button></div></div>`;
  }

  // ---------- actions ----------
  async function addToQueue(paths) {
    if (!paths.length) return;
    const items = await lf.call('files:describe', paths);
    for (const it of items) if (!queue.find((q) => q.path === it.path)) queue.push(it);
    view = 'send';
    document.activeElement.blur(); // a field in use would hold back the new list
    render();
  }

  const nav = (v) => { view = v; render(); };
  const ACTIONS = {
    nav: (el) => nav(el.dataset.view),
    'add-tab': (el) => { addTab = el.dataset.id; render(); },
    'new-code': () => lf.call('code:rotate'),
    'upd-check': () => lf.call('update:check'),
    'upd-install': () => lf.call('update:install'),
    'upd-notes': (el) => lf.call('shell:openUrl', el.dataset.url),
    'upd-dismiss': () => { const u = S.update || {}; updDismissed = u.status + ' ' + u.version; render(); },
    'chat-send': () => chatSend(),
    'chat-attach': async () => chatSendPaths(await lf.call('dialog:files')),
    'chat-copy': async (el) => {
      const m = S.chat.find((x) => x.id === el.dataset.id);
      if (!m) return;
      try { await navigator.clipboard.writeText(m.text); } catch {
        const ta = Object.assign(document.createElement('textarea'), { value: m.text });
        document.body.appendChild(ta); ta.select(); document.execCommand('copy'); ta.remove();
      }
      toast('success', t('chat.copied'));
    },
    'ls-copy': async (el) => {
      const m = S.localsend?.messages.find((x) => x.id === el.dataset.id);
      if (!m) return;
      try { await navigator.clipboard.writeText(m.text); } catch {
        const ta = Object.assign(document.createElement('textarea'), { value: m.text });
        document.body.appendChild(ta); ta.select(); document.execCommand('copy'); ta.remove();
      }
      toast('success', t('chat.copied'));
    },
    'ls-clear': () => askConfirm('ls.clear', 'confirm.lsMsgs', 'ls:clearMessages'),
    'share-auto': (el) => { shareAuto = el.checked; render(); },
    'share-start': async () => {
      if (!queue.length) return toast('error', t('send.pickFiles'));
      await lf.call('share:start', queue.map((q) => q.path), { pin: $('#ls-share-pin')?.value || '', autoAccept: shareAuto });
      toast('success', t('share.started'));
    },
    'share-stop': () => lf.call('share:stop'),
    'share-yes': (el) => lf.call('share:decide', el.dataset.id, true),
    'share-no': (el) => lf.call('share:decide', el.dataset.id, false),
    'share-copy': async () => {
      try { await navigator.clipboard.writeText(S.shareUrl); } catch {
        const ta = Object.assign(document.createElement('textarea'), { value: S.shareUrl });
        document.body.appendChild(ta); ta.select(); document.execCommand('copy'); ta.remove();
      }
      toast('success', t('chat.copied'));
    },
    'ls-text': async () => {
      const dev = targets().find((d) => d.id === target && d.role === 'ls');
      const text = $('#ls-text')?.value || '';
      if (!dev || !text.trim()) return $('#ls-text')?.focus();
      lsDraft = text;
      busy.lsText = true; render();
      try { await sendLsText(dev, text); } finally { busy.lsText = false; render(); }
    },
    'lspin-ok': async () => {
      const pin = $('#lspin-input')?.value.trim();
      if (!pin) return $('#lspin-input')?.focus();
      $('#lspin-input').value = '';
      const d = dialog?.kind === 'lsPin' ? dialog : null;
      dialog = null; renderModals();
      if (d) { busy.lsText = true; render(); try { await sendLsText(d.dev, d.text, pin); } finally { busy.lsText = false; render(); } } else await lf.call('ls:pin', pin);
    },
    'lspin-cancel': async () => {
      if (dialog?.kind === 'lsPin') { dialog = null; renderModals(); return; }
      await lf.call('ls:pin', null);
    },
    'ls-fav': async (el) => {
      const fp = el.dataset.id;
      const favs = S.settings.lsFavorites || [];
      const peer = (S.localsend?.peers || []).find((p) => p.fingerprint === fp);
      const next = favs.some((x) => x.fingerprint === fp) ? favs.filter((x) => x.fingerprint !== fp) : [...favs, { fingerprint: fp, alias: peer?.alias || '' }];
      await lf.call('settings:set', { lsFavorites: next });
    },
    'ls-scan': async () => { const n = await lf.call('ls:scan'); toast('info', t('ls.found', { n })); },
    'ls-add': async () => {
      const ip = $('#ls-ip').value.trim();
      if (!ip) return $('#ls-ip').focus();
      busy.lsAdd = true; render();
      try { const name = await lf.call('ls:add', ip, $('#ls-port').value); $('#ls-ip').value = ''; toast('success', t('ls.added', { name })); } finally { busy.lsAdd = false; render(); }
    },
    'chat-del': (el) => askConfirm('chat.delete', 'confirm.chatDel', 'chat:delete', el.dataset.id),
    'chat-clear': () => { const d = chatDevices().find((x) => x.id === chatDevice); dialog = { kind: 'clearChat', name: d?.name || '' }; renderModals(); },
    'chat-clear-confirm': async () => { dialog = null; renderModals(); await lf.call('chat:clear', chatDevice); },
    'lightbox': (el) => { dialog = { kind: 'image', path: el.dataset.path }; renderModals(); },
    'open-url': (el) => lf.call('shell:openUrl', el.dataset.url),
    'wiz-next': () => { wizard.forced = true; wizard.step = Math.min(3, wizard.step + 1); renderModals(); }, // once started it stays, also when a phone connects on the way
    'wiz-back': () => { wizard.step = Math.max(0, wizard.step - 1); renderModals(); },
    'wiz-skip': async () => { wizard.dismissed = true; wizard.forced = false; await lf.call('settings:set', { onboarded: true }); },
    'wiz-finish': async () => { wizard.dismissed = true; wizard.forced = false; await lf.call('settings:set', { onboarded: true }); },
    'show-welcome': () => { wizard = { step: 0, dismissed: false, forced: true }; renderModals(); },
    'open-network': () => lf.call('shell:network'),
    'diag-open': async () => { view = 'devices'; render(); await ACTIONS['diag-run'](); },
    'diag-run': async () => {
      diag = { running: true }; render();
      try { const r = await lf.call('diag:run'); diag = { running: false, disk: r.disk }; } catch (e) { diag = null; throw e; }
      render();
    },
    'diag-fix': async () => {
      const r = await lf.call('diag:fix');
      toast(r.granted ? 'success' : 'error', t(r.granted ? 'diag.fixed' : 'diag.fixCancelled'));
      if (diag) diag = { ...diag, running: false };
      render();
    },
    'pick-files': async () => addToQueue(await lf.call('dialog:files')),
    'pick-dirs': async () => addToQueue(await lf.call('dialog:dirs')),
    'remove-queue': (el) => { queue.splice(Number(el.dataset.id), 1); render(); },
    'clear-queue': () => { queue = []; render(); },
    'pick-target': (el) => { target = el.dataset.id; render(); },
    'send-to': (el) => { target = el.dataset.id; view = 'send'; render(); },
    'do-send': async () => {
      const dev = targets().find((d) => d.id === target);
      if (!dev || !queue.length) return toast('error', t(dev ? 'send.pickFiles' : 'send.pickTarget'));
      busy.send = true; render();
      try {
        const paths = queue.map((q) => q.path);
        if (dev.role === 'ls') { await lf.call('ls:send', dev.fingerprint, paths); toast('success', t('send.started')); view = 'transfers'; } else if (dev.role === 'peer') { await lf.call('send:peer', dev.id, paths); toast('success', t('send.started')); view = 'transfers'; } else { await lf.call('send:phone', dev.id, paths); toast('success', t('send.queuedPhone')); }
        queue = [];
      } finally { busy.send = false; render(); }
    },
    'remove-outbox': (el) => lf.call('outbox:remove', el.dataset.id),
    'clear-outbox': () => askConfirm('send.clear', 'confirm.outbox', 'outbox:clear'),
    'change-folder': async () => { const p = await lf.call('dialog:folder'); if (p) { await lf.call('settings:set', { downloadDir: p }); toast('success', t('set.saved')); } },
    'open-folder': () => lf.call('shell:openFolder'),
    'show-item': (el) => lf.call('shell:showItem', el.dataset.path),
    'open-hotspot': () => lf.call('shell:hotspot'),
    'open-firewall': () => lf.call('shell:firewall'),
    'open-startup': () => lf.call('shell:startup'),
    'pair-yes': (el) => lf.call('pair:resolve', el.dataset.id, true),
    'pair-no': (el) => lf.call('pair:resolve', el.dataset.id, false),
    'offer-yes': (el) => {
      // In the modal of a multi-file LocalSend offer, send only the ticked files.
      const boxes = el.closest('.modal')?.querySelectorAll('.offer-file');
      // Everything ticked: accept the whole offer (the list shown may be capped for very large sends).
      if (!boxes || !boxes.length || [...boxes].every((b) => b.checked)) { offerOff.clear(); return lf.call('offer:resolve', el.dataset.id, true); }
      const ids = [...boxes].filter((b) => b.checked).map((b) => b.value);
      offerOff.clear();
      return lf.call('offer:resolve', el.dataset.id, true, ids);
    },
    'offer-no': (el) => { offerOff.clear(); return lf.call('offer:resolve', el.dataset.id, false); },
    'cancel-xfer': (el) => lf.call('transfer:cancel', el.dataset.id),
    'retry-xfer': (el) => lf.call('transfer:retry', el.dataset.id),
    'clear-xfer': () => askConfirm('xfer.clear', 'confirm.history', 'history:clear'), // the finished files are listed with the history
    'clear-history': () => askConfirm('xfer.clearHistory', 'confirm.history', 'history:clear'),
    'confirm-yes': async () => { const { channel, args } = dialog; dialog = null; renderModals(); await lf.call(channel, ...args); },
    'rename-dev': (el) => { const d = S.devices.find((x) => x.id === el.dataset.id); dialog = { kind: 'rename', id: d.id, name: d.name }; renderModals(); },
    'rename-save': async () => { const v = $('#rename-input').value; const id = dialog.id; dialog = null; await lf.call('device:rename', id, v); renderModals(); },
    'remove-dev': (el) => { const d = S.devices.find((x) => x.id === el.dataset.id); dialog = { kind: 'remove', id: d.id, name: d.name }; renderModals(); },
    'remove-confirm': async () => { const id = dialog.id; dialog = null; await lf.call('device:remove', id); renderModals(); },
    'dialog-close': () => { dialog = null; renderModals(); },
    'pair-peer': async (el) => {
      const p = S.peers.find((x) => x.id === el.dataset.id);
      const code = $(`#code-${p.id}`)?.value.trim();
      if (!code) return $(`#code-${p.id}`)?.focus();
      busy['p' + p.id] = true; render();
      try { const info = await lf.call('peer:pair', p.address, p.port, code); toast('success', t('dev.paired', { name: info.name })); } finally { delete busy['p' + p.id]; render(); }
    },
    'manual-connect': async () => {
      const ip = $('#m-ip').value.trim(); const port = $('#m-port').value; const code = $('#m-code').value.trim();
      if (!ip || !code) return;
      busy.manual = true; render();
      try { const info = await lf.call('peer:pair', ip, port, code); toast('success', t('dev.paired', { name: info.name })); } finally { busy.manual = false; render(); }
    },
  };

  document.addEventListener('click', async (e) => {
    const el = e.target.closest('[data-act]');
    if (!el) return;
    try { await ACTIONS[el.dataset.act]?.(el); } catch (err) { toast('error', errText(err)); }
  });

  async function onChange(e) {
    const el = e.target;
    if (el.id === 'offer-all') { document.querySelectorAll('.offer-file').forEach((b) => { b.checked = el.checked; if (el.checked) offerOff.delete(b.value); else offerOff.add(b.value); }); return; }
    if (el.classList.contains('offer-file')) { if (el.checked) offerOff.delete(el.value); else offerOff.add(el.value); const all = $('#offer-all'); if (all) all.checked = [...document.querySelectorAll('.offer-file')].every((b) => b.checked); return; }
    try {
      if (el.dataset.set) {
        await lf.call('settings:set', { [el.dataset.set]: el.type === 'checkbox' ? el.checked : el.value });
      } else if (el.dataset.setText) {
        await lf.call('settings:set', { [el.dataset.setText]: el.value });
        toast('success', t('set.saved'));
      } else if (el.dataset.change === 'chat-device') {
        chatDevice = el.value; chatSig = ''; chatKey = ''; el.blur(); render();
      } else if (el.dataset.change === 'qr-address') {
        await lf.call('qr:address', el.value);
      }
    } catch (err) { toast('error', errText(err)); render(); } // saved: the new state draws the page, here it is still the old one
  }
  document.addEventListener('change', onChange);
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.isComposing && e.target.id === 'chat-input') { e.preventDefault(); chatSend().catch((err) => toast('error', errText(err))); }
    if (e.key === 'Enter' && e.target.id === 'rename-input') ACTIONS['rename-save']();
    if (e.key === 'Enter' && e.target.id === 'lspin-input') ACTIONS['lspin-ok']().catch((err) => toast('error', errText(err)));
    if (e.key === 'Escape' && dialog) ACTIONS['dialog-close']();
  });

  // ---------- drag & drop ----------
  let dragDepth = 0;
  const hasFiles = (e) => [...(e.dataTransfer?.types || [])].includes('Files');
  window.addEventListener('dragenter', (e) => { if (!hasFiles(e)) return; e.preventDefault(); dragDepth++; $('#drop-overlay').hidden = false; });
  window.addEventListener('dragover', (e) => { if (hasFiles(e)) e.preventDefault(); });
  window.addEventListener('dragleave', (e) => { if (!hasFiles(e)) return; dragDepth = Math.max(0, dragDepth - 1); if (!dragDepth) $('#drop-overlay').hidden = true; });
  window.addEventListener('drop', async (e) => {
    if (!hasFiles(e)) return;
    e.preventDefault(); dragDepth = 0; $('#drop-overlay').hidden = true;
    try {
      const paths = lf.pathsFromFiles([...e.dataTransfer.files]); // a FileList cannot be read on the other side of the bridge
      if (view === 'chat' && chatDevice) await chatSendPaths(paths); else await addToQueue(paths);
    } catch (err) { toast('error', errText(err)); }
  });

  // images that cannot be decoded (e.g. HEIC) are hidden; the icon or file row beside them stays
  document.addEventListener('error', (e) => { if (e.target.tagName === 'IMG' && e.target.dataset.fb) e.target.style.display = 'none'; }, true);

  // ---------- boot ----------
  lf.onState((s) => { S = s; render(); });
  lf.onToast((x) => { if (view === 'chat' && x.chat === chatDevice) return; toast(x.kind, x.text + (x.error ? errText(x.error) : '')); }); // chat: the phone that wrote
  lf.onNav((v) => { document.activeElement.blur(); view = v; render(); }); // blur: a changed field would report it in the middle of the redraw
  lf.call('state:get').then((s) => {
    S = s; render();
    // splash: tagline in the app's language, then fade out once the bar fills
    const tl = $('#splash-tagline');
    tl.textContent = t('splash.tagline');
    tl.dir = lang === 'ar' ? 'rtl' : 'ltr';
    tl.classList.add('on');
    setTimeout(() => $('#splash').classList.add('gone'), matchMedia('(prefers-reduced-motion: reduce)').matches ? 600 : 1900);
    setTimeout(() => $('#splash').remove(), 2600);
  });
})();
