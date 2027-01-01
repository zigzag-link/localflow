'use strict';
// "Share via link" (LocalSend's web share): files are offered on LocalFlow's plain HTTP port at
// /share/<token>/ so any browser on the network can download them. The token in the link makes it
// unguessable, an optional PIN guards it, and each new browser (by IP) must be approved unless
// auto-accept is on.
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { pipeline } = require('stream');

const DECISION_TTL_MS = 2 * 60 * 1000;
const rid = (n = 12) => crypto.randomBytes(n).toString('hex');

function send(res, status, body) {
  const data = Buffer.from(JSON.stringify(body));
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': data.length, 'Cache-Control': 'no-store' });
  res.end(data);
}

class Share {
  constructor(engine) {
    this.engine = engine;
    this.current = null; // { token, files: [{ id, name, size, path }], pin, autoAccept, visitors: Map(ip -> visitor) }
    this.pinFails = new Map();
  }

  async start(paths, { pin = '', autoAccept = false } = {}) {
    const { expandPaths } = require('./engine');
    const files = await expandPaths(paths);
    if (!files.length) throw new Error('No files to share');
    this.current = {
      token: rid(12),
      files: files.map((f) => ({ id: rid(6), name: f.name, size: f.size, path: f.path })),
      pin: String(pin || '').trim().slice(0, 32),
      autoAccept: !!autoAccept,
      visitors: new Map(),
      createdAt: Date.now(),
    };
    this.pinFails.clear();
    this.engine.change();
    return this.current.token;
  }

  stop() { this.current = null; this.engine.change(); }

  // The user's answer for a browser waiting at the link.
  decide(ip, accept) {
    const v = this.current?.visitors.get(ip);
    if (!v || v.status !== 'pending') return;
    v.status = accept ? 'accepted' : 'denied';
    this.engine.change();
  }

  pinOk(ip, given) {
    const pin = this.current.pin;
    if (!pin) return true;
    const f = this.pinFails.get(ip) || { n: 0, until: 0 };
    if (f.until > Date.now()) return false;
    const a = Buffer.from(String(given || ''));
    const b = Buffer.from(pin);
    if (a.length === b.length && crypto.timingSafeEqual(a, b)) { this.pinFails.delete(ip); return true; }
    if (a.length) { f.n++; if (f.n >= 5) { f.n = 0; f.until = Date.now() + 60000; } this.pinFails.set(ip, f); }
    return false;
  }

  // /share/<token>/...  Returns false when the path is not ours.
  async route(req, res, url) {
    const m = /^\/share\/([0-9a-f]+)\/(.*)$/.exec(url.pathname);
    if (!m) return false;
    const s = this.current;
    const ok = s && m[1].length === s.token.length && crypto.timingSafeEqual(Buffer.from(m[1]), Buffer.from(s.token));
    const sub = m[2];
    if (req.method === 'GET' && sub === '') { this.page(res, ok ? 200 : 404); return true; } // the page says when the link has expired
    if (!ok) { send(res, 404, { error: 'This link has expired' }); return true; }
    const ip = String(req.socket.remoteAddress || '').replace(/^::ffff:/, '');
    if (req.method === 'POST' && sub === 'prepare') { await this.prepare(req, res, url, ip); return true; }
    if (req.method === 'GET' && sub === 'download') { this.download(req, res, url, ip); return true; }
    send(res, 404, { error: 'not found' });
    return true;
  }

  async prepare(req, res, url, ip) {
    req.resume();
    const s = this.current;
    if (!this.pinOk(ip, url.searchParams.get('pin'))) return send(res, 401, { error: s.pin && url.searchParams.get('pin') ? 'Wrong PIN' : 'PIN required' });
    let v = s.visitors.get(ip);
    if (!v || v.status === 'denied') {
      if (v?.status === 'denied' && Date.now() - v.at < 30000) return send(res, 403, { error: 'Declined' });
      v = { ip, status: s.autoAccept ? 'accepted' : 'pending', session: rid(12), at: Date.now(), downloads: 0 };
      s.visitors.set(ip, v);
      if (v.status === 'pending') this.engine.emit('attention', { type: 'share' });
      this.engine.change();
    }
    if (v.status === 'pending') {
      await new Promise((resolve) => {
        const timer = setInterval(() => { if (v.status !== 'pending' || this.current !== s) done(); }, 200);
        const expire = setTimeout(done, DECISION_TTL_MS);
        res.on('close', done);
        function done() { clearInterval(timer); clearTimeout(expire); res.off('close', done); resolve(); }
      });
      if (v.status === 'pending') { s.visitors.delete(ip); this.engine.change(); }
    }
    if (res.writableEnded || res.destroyed) return;
    if (this.current !== s || v.status !== 'accepted') return send(res, 403, { error: 'Declined' });
    send(res, 200, { sessionId: v.session, sender: this.engine.settings.deviceName, files: s.files.map(({ id, name, size }) => ({ id, fileName: name, size })) });
  }

  download(req, res, url, ip) {
    const s = this.current;
    const v = s.visitors.get(ip);
    const sid = String(url.searchParams.get('sessionId') || '');
    if (!v || v.status !== 'accepted' || sid.length !== v.session.length || !crypto.timingSafeEqual(Buffer.from(sid), Buffer.from(v.session))) return send(res, 403, { error: 'Forbidden' });
    const f = s.files.find((x) => x.id === url.searchParams.get('fileId'));
    if (!f) return send(res, 404, { error: 'not found' });
    const base = path.basename(f.name);
    const ascii = base.replace(/[^\x20-\x7e]|["\\]/g, '_');
    fs.stat(f.path, (err, st) => {
      if (err) return send(res, 410, { error: 'The file is no longer available' });
      res.writeHead(200, {
        'Content-Type': 'application/octet-stream', 'Content-Length': st.size, 'Cache-Control': 'no-store',
        'Content-Disposition': `attachment; filename="${ascii}"; filename*=UTF-8''${encodeURIComponent(base.toWellFormed())}`,
      });
      v.downloads++;
      this.engine.change();
      pipeline(fs.createReadStream(f.path), res, () => {}); // also closes the file when the browser stops half way
    });
  }

  snapshot() {
    const s = this.current;
    if (!s) return null;
    return {
      token: s.token, hasPin: !!s.pin, autoAccept: s.autoAccept,
      files: s.files.map(({ id, name, size }) => ({ id, name, size })),
      visitors: [...s.visitors.values()].map(({ ip, status, downloads }) => ({ ip, status, downloads })),
    };
  }

  page(res, status) {
    const body = Buffer.from(PAGE.replace('__NAME__', escapeHtml(this.engine.settings.deviceName)));
    res.writeHead(status, { 'Content-Type': 'text/html; charset=utf-8', 'Content-Length': body.length, 'Cache-Control': 'no-store', 'X-Frame-Options': 'DENY' });
    res.end(body);
  }
}

function escapeHtml(s) { return String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])); }

const TEXTS = {
  en: { sub: 'is sharing these files with you via LocalFlow', wait: 'Waiting for the sender to accept…', pin: 'Enter the PIN', go: 'Continue', bad: 'Wrong PIN', no: 'The sender declined.', gone: 'This link has expired.', dl: 'Download', all: 'Download all', err: 'Connection failed. Refresh the page.' },
  ar: { sub: 'يشارك هذه الملفات معك عبر LocalFlow', wait: 'بانتظار موافقة المرسل…', pin: 'أدخل الرمز (PIN)', go: 'متابعة', bad: 'الرمز غير صحيح', no: 'رفض المرسل الطلب.', gone: 'انتهت صلاحية هذا الرابط.', dl: 'تنزيل', all: 'تنزيل الكل', err: 'تعذّر الاتصال. حدّث الصفحة.' },
  es: { sub: 'comparte estos archivos contigo a través de LocalFlow', wait: 'Esperando a que la otra persona acepte…', pin: 'Introduce el PIN', go: 'Continuar', bad: 'PIN incorrecto', no: 'La otra persona rechazó la solicitud.', gone: 'Este enlace ya no es válido.', dl: 'Descargar', all: 'Descargar todo', err: 'Error de conexión. Actualiza la página.' },
  fr: { sub: 'partage ces fichiers avec vous via LocalFlow', wait: 'En attente de l’accord de l’expéditeur…', pin: 'Saisissez le code PIN', go: 'Continuer', bad: 'Code PIN incorrect', no: 'L’expéditeur a refusé.', gone: 'Ce lien a expiré.', dl: 'Télécharger', all: 'Tout télécharger', err: 'Échec de la connexion. Actualisez la page.' },
  de: { sub: 'teilt diese Dateien über LocalFlow mit dir', wait: 'Wartet auf die Zustimmung des Absenders…', pin: 'PIN eingeben', go: 'Weiter', bad: 'Falsche PIN', no: 'Der Absender hat abgelehnt.', gone: 'Dieser Link ist abgelaufen.', dl: 'Herunterladen', all: 'Alle herunterladen', err: 'Verbindung fehlgeschlagen. Lade die Seite neu.' },
  it: { sub: 'condivide questi file con te tramite LocalFlow', wait: 'In attesa che il mittente accetti…', pin: 'Inserisci il PIN', go: 'Continua', bad: 'PIN errato', no: 'Il mittente ha rifiutato.', gone: 'Questo link è scaduto.', dl: 'Scarica', all: 'Scarica tutto', err: 'Connessione non riuscita. Ricarica la pagina.' },
  ja: { sub: 'LocalFlow でファイルを共有しています', wait: '送信者の承認を待っています…', pin: 'PIN を入力してください', go: '続ける', bad: 'PIN が違います', no: '送信者が拒否しました。', gone: 'このリンクは期限切れです。', dl: 'ダウンロード', all: 'すべてダウンロード', err: '接続できませんでした。ページを再読み込みしてください。' },
  ko: { sub: 'LocalFlow로 이 파일을 공유하고 있습니다', wait: '보낸 사람의 승인을 기다리는 중…', pin: 'PIN을 입력하세요', go: '계속', bad: 'PIN이 올바르지 않습니다', no: '보낸 사람이 거절했습니다.', gone: '만료된 링크입니다.', dl: '다운로드', all: '모두 다운로드', err: '연결하지 못했습니다. 페이지를 새로 고치세요.' },
};

const PAGE = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>LocalFlow</title><style>
body{font-family:system-ui,-apple-system,"Segoe UI",Tahoma,sans-serif;background:#0b1226;color:#e8ecf6;margin:0;padding:24px}
main{max-width:560px;margin:0 auto}h1{font-size:20px;margin:0 0 4px}.muted{color:#93a0bd;font-size:14px}
.card{background:#141d36;border-radius:14px;padding:16px;margin-top:16px}
.f{display:flex;align-items:center;gap:10px;padding:10px 0;border-top:1px solid #222d4d}.f:first-child{border-top:0}
.n{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
a.b,button{background:#b04664;color:#fff;border:0;border-radius:10px;padding:9px 14px;font-size:14px;text-decoration:none;cursor:pointer}
input{background:#0b1226;color:#e8ecf6;border:1px solid #2c3760;border-radius:10px;padding:9px;font-size:16px;width:140px}
.err{color:#ff8a8a}</style></head><body><main>
<h1>__NAME__</h1><div class="muted" id="sub"></div><div class="card" id="box"></div></main>
<script>
const TEXTS=${JSON.stringify(TEXTS)},lang=(l=>TEXTS[l]?l:'en')((navigator.language||'en').split('-')[0].toLowerCase()),T=TEXTS[lang];
document.documentElement.lang=lang;document.documentElement.dir=lang==='ar'?'rtl':'ltr';
const box=document.getElementById('box');document.getElementById('sub').textContent=T.sub;
const esc=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const size=b=>{let s=b<1024?b+' B':b<1048576?(b/1024).toFixed(1)+' KB':b<1073741824?(b/1048576).toFixed(1)+' MB':(b/1073741824).toFixed(2)+' GB';if(/^(fr|de|it)$/.test(lang))s=s.replace('.',',');if(lang==='fr')s=s.replace('B','o');return '\\u2066'+s+'\\u2069';};
async function go(pin){box.innerHTML='<div class="muted">'+T.wait+'</div>';
 let r;try{r=await fetch('prepare'+(pin?'?pin='+encodeURIComponent(pin):''),{method:'POST'});}catch(e){box.innerHTML='<div class="err">'+T.err+'</div>';return;}
 if(r.status===401){box.innerHTML='<div>'+T.pin+'</div><div style="margin-top:10px;display:flex;gap:8px"><input id="p" type="password" autocomplete="off"><button id="g">'+T.go+'</button></div>'+(pin?'<div class="err" style="margin-top:8px">'+T.bad+'</div>':'');
  const p=document.getElementById('p');p.focus();document.getElementById('g').onclick=()=>go(p.value);p.onkeydown=e=>{if(e.key==='Enter')go(p.value)};return;}
 if(r.status===403){box.innerHTML='<div class="err">'+T.no+'</div>';return;}
 if(r.status===404){box.innerHTML='<div class="err">'+T.gone+'</div>';return;}
 if(!r.ok){box.innerHTML='<div class="err">'+T.err+'</div>';return;}
 const d=await r.json();const href=f=>'download?sessionId='+d.sessionId+'&fileId='+f.id;
 box.innerHTML=d.files.map(f=>'<div class="f"><div class="n">'+esc(f.fileName)+'<div class="muted">'+size(f.size)+'</div></div><a class="b" href="'+href(f)+'" download>'+T.dl+'</a></div>').join('')
  +(d.files.length>1?'<div style="margin-top:12px"><button id="all">'+T.all+'</button></div>':'');
 const all=document.getElementById('all');if(all)all.onclick=()=>d.files.forEach((f,i)=>setTimeout(()=>{const a=document.createElement('a');a.href=href(f);a.download='';document.body.appendChild(a);a.click();a.remove();},i*700));}
go();
</script></body></html>`;

module.exports = { Share };
