/* Aqua Club — Bilheteira (Natal / Réveillon). Sem cobrança online: transfere e o admin valida. */
(function () {
  'use strict';

  const EVENTS = [
    {
      id: 'natal-2026',
      kicker: 'Véspera de Natal',
      title: 'Betty Rainha ao vivo, com banda',
      when: '24 de dezembro de 2026 · 18h',
      dateShort: '24 Dez',
      time: '18:00',
      place: 'Recinto Aqua Club — Palmeiras 2 (véspera de Natal em família)',
      poster: 'assets/ticket-natal',
      from: 600,
      note: 'Não inclui bebida. DJ, teatro infantil e saxofonista.',
      dress: '',
      extras: ['Betty Rainha com banda', 'DJ', 'Teatro infantil', 'Saxofonista', 'Pai Natal', 'Duendes animadores', 'Jogos e brincadeiras', 'Fotos com o Pai Natal']
    },
    {
      id: 'reveillon-2026',
      kicker: 'Réveillon ao vivo',
      title: 'Nilza Tembo & Maestros',
      when: '31 de dezembro de 2026',
      dateShort: '31 Dez',
      time: 'Noite',
      place: 'Recinto Aqua Club — Palmeiras 2 (entrada principal / palco Réveillon)',
      poster: 'assets/ticket-reveillon',
      from: 600,
      note: 'Não inclui bebida. Karaoke, deejay, buffet e espaço para crianças.',
      dress: 'Dress code: white & gold',
      extras: ['Karaoke', 'Deejay', 'Buffet', 'Ambiente familiar', 'Espaço para crianças']
    }
  ];
  const CATS = [
    { id: 'adulto', key: 'qty_adulto', label: 'Adulto', hint: '17 anos ou mais', price: 2500 },
    { id: 'ate16', key: 'qty_ate16', label: 'Até 16 anos', hint: 'Dos 7 aos 16 anos', price: 1200 },
    { id: 'ate6', key: 'qty_ate6', label: 'Até 6 anos', hint: 'Dos 0 aos 6 anos', price: 600 }
  ];

  const $ = (s, r) => (r || document).querySelector(s);
  const $$ = (s, r) => Array.from((r || document).querySelectorAll(s));
  const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = (n) => Number(n || 0).toLocaleString('pt-PT') + ' MT';
  const api = () => window.AquaBox || {};
  const evBy = (id) => EVENTS.find((e) => e.id === id) || EVENTS[0];
  const people = (t) => (Number(t.qty_adulto || 0) + Number(t.qty_ate16 || 0) + Number(t.qty_ate6 || 0));
  const totalOf = (q) => CATS.reduce((s, c) => s + (Number(q[c.key] || 0) * c.price), 0);
  const wallets = () => {
    const methods = (typeof PAYMENT !== 'undefined' && PAYMENT.methods) || [];
    const w = methods.filter((m) => m.id === 'mpesa' || m.id === 'emola');
    return w.length ? w : [
      { id: 'mpesa', label: 'M-Pesa (Vodacom)', number: '85 278 2254', digits: '852782254', holder: 'João César' },
      { id: 'emola', label: 'e-Mola (Movitel)', number: '87 978 2782', digits: '879782782', holder: 'João César' }
    ];
  };

  let idx = 0, qty = { qty_adulto: 1, qty_ate16: 0, qty_ate6: 0 }, payId = 'mpesa';
  let mine = [], pollT = 0, autoT = 0, qrLib = null;

  function posterSrc(e) {
    return e.poster + '.webp';
  }
  function statusLab(st) {
    return { declared: 'A aguardar o administrador', approved: 'Pronto para descarregar', used: 'Já usado na entrada', rejected: 'Recusado' }[st] || st;
  }

  function renderStage() {
    const stage = $('#tkStage');
    if (!stage) return;
    const n = EVENTS.length;
    const prev = EVENTS[(idx - 1 + n) % n], cur = EVENTS[idx], next = EVENTS[(idx + 1) % n];
    const card = (e, pos) =>
      '<button class="tk-card ' + pos + '" type="button" data-tk-go="' + esc(e.id) + '" aria-label="' + esc(e.kicker + ' — ' + e.title) + '">' +
        '<img src="' + posterSrc(e) + '" alt="" width="320" height="420" loading="lazy" onerror="this.onerror=null;this.src=\'' + e.poster + '.jpg\'">' +
        (pos === 'is-cur' ? '<span class="tk-on"><small>Desde ' + money(e.from) + '</small><b>Reservar</b></span>' : '') +
      '</button>';
    stage.innerHTML = card(prev, 'is-side is-l') + card(cur, 'is-cur') + card(next, 'is-side is-r');
    const info = $('#tkInfo');
    if (info) {
      info.innerHTML =
        '<p class="tk-kicker">' + esc(cur.kicker) + '</p>' +
        '<h3>' + esc(cur.title) + '</h3>' +
        '<p class="tk-meta">' + esc(cur.when) + ' · Aqua Club, Palmeiras 2</p>' +
        '<button class="btn btn-cyan tk-buy" type="button" data-tk-open="' + esc(cur.id) + '">Reservar · desde ' + money(cur.from) + '</button>';
    }
    $$('#tkDots b').forEach((d, i) => d.classList.toggle('on', i === idx));
  }

  function renderMine() {
    const box = $('#tkMine');
    if (!box) return;
    if (!mine.length) { box.hidden = true; box.innerHTML = ''; return; }
    box.hidden = false;
    box.innerHTML = '<h3>Os seus bilhetes</h3>' + mine.map((t) => {
      const ready = t.status === 'approved' || t.status === 'used';
      return '<article class="tk-mine ' + esc(t.status) + '">' +
        '<div><b>' + esc(t.event_title) + '</b><small>' + esc(t.code) + ' · ' + esc(statusLab(t.status)) + '</small>' +
        '<span>' + people(t) + ' pessoa(s) · ' + money(t.total_mzn) + '</span></div>' +
        (ready
          ? '<button class="btn btn-dark" type="button" data-tk-dl="' + esc(t.id) + '">QR e PDF</button>'
          : '<button class="btn btn-line" type="button" data-tk-open="' + esc(t.event_id) + '" data-tk-view="' + esc(t.id) + '">Ver estado</button>') +
        '</article>';
    }).join('');
  }

  function fillLocked() {
    const a = api();
    const name = a.accountName ? a.accountName() : '';
    const phone = a.accountPhone ? a.accountPhone() : '';
    const g = a.guest ? a.guest() : null;
    $('#tkName').value = name || '';
    $('#tkPhone').value = phone || '';
    $('#tkEmail').value = (g && g.email) || '';
  }

  function paintQty() {
    CATS.forEach((c) => {
      const n = $('#tkQ-' + c.id);
      if (n) n.textContent = String(qty[c.key] || 0);
    });
    const tot = totalOf(qty);
    const nP = people({ qty_adulto: qty.qty_adulto, qty_ate16: qty.qty_ate16, qty_ate6: qty.qty_ate6 });
    $('#tkTotal').textContent = money(tot);
    $('#tkPeople').textContent = nP ? (nP + (nP === 1 ? ' pessoa' : ' pessoas')) : 'Nenhuma pessoa';
    const go = $('#tkToPay');
    if (go) go.disabled = !nP;
  }

  function paintPay() {
    const box = $('#tkWallets');
    if (!box) return;
    const tot = totalOf(qty);
    box.innerHTML = wallets().map((m) =>
      '<label class="tk-wal' + (payId === m.id ? ' on' : '') + '">' +
        '<input type="radio" name="tkPay" value="' + esc(m.id) + '"' + (payId === m.id ? ' checked' : '') + '>' +
        '<span><b>' + esc(m.label) + '</b><small>Titular: ' + esc(m.holder) + '</small>' +
        '<em>' + esc(m.number) + '</em></span>' +
        '<button type="button" class="btn btn-line tk-copy" data-copy="' + esc(m.digits) + '">Copiar</button>' +
      '</label>'
    ).join('') + '<p class="tk-payhint">Transfira <b>' + money(tot) + '</b> e toque em «Já fiz o pagamento». O QR só fica disponível depois do administrador confirmar o dinheiro.</p>';
  }

  function showStep(name) {
    $$('#tkDlg [data-tk-step]').forEach((el) => { el.hidden = el.dataset.tkStep !== name; });
    const lock = $('#tkDlg .tk-lock');
    if (lock) lock.hidden = name === 'wait' || name === 'ready';
  }

  function openBuy(id) {
    const ev = evBy(id);
    idx = Math.max(0, EVENTS.findIndex((e) => e.id === id));
    renderStage();
    fillLocked();
    $('#tkDlgEv').textContent = ev.kicker + ' · ' + ev.title;
    $('#tkDlgWhen').textContent = ev.when + ' · ' + ev.place;
    const chips = $('#tkExtras');
    if (chips) chips.innerHTML = ev.extras.map((x) => '<span>' + esc(x) + '</span>').join('') + (ev.dress ? '<span>' + esc(ev.dress) + '</span>' : '') + '<span>' + esc(ev.note) + '</span>';
    showStep('qty');
    paintQty();
    const dlg = $('#tkDlg');
    if (dlg && !dlg.open) dlg.showModal();
  }

  async function loadMine() {
    const a = api();
    const g = a.guest && a.guest();
    if (!g || !g.id) { mine = []; renderMine(); return; }
    const sb = a.sb && a.sb();
    if (sb) {
      const { data, error } = await sb.from('tickets').select('*').eq('customer_user_id', g.id).order('created_at', { ascending: false }).limit(40);
      if (!error && data) mine = data;
    }
    renderMine();
    const waiting = mine.some((t) => t.status === 'declared');
    if (waiting && !pollT) pollT = setInterval(loadMine, 7000);
    if (!waiting && pollT) { clearInterval(pollT); pollT = 0; }
  }

  function loadQr() {
    if (qrLib || (window.QRCode && QRCode.toCanvas)) {
      qrLib = window.QRCode;
      return Promise.resolve(qrLib);
    }
    return new Promise((ok, no) => {
      const s = document.createElement('script');
      s.src = 'https://cdn.jsdelivr.net/npm/qrcode@1.5.4/build/qrcode.min.js';
      s.onload = () => { qrLib = window.QRCode; ok(qrLib); };
      s.onerror = () => no(new Error('Não foi possível gerar o QR.'));
      document.head.appendChild(s);
    });
  }

  function payloadOf(t) {
    if (t.qr_payload) return t.qr_payload;
    return JSON.stringify({
      v: 1, club: 'Aqua Club', code: t.code, token: t.token,
      event: t.event_id, title: t.event_title, when: t.event_when, place: t.event_place,
      name: t.customer_name, email: t.customer_email, phone: t.customer_phone,
      adulto: t.qty_adulto, ate16: t.qty_ate16, ate6: t.qty_ate6, total: t.total_mzn, pay: t.payment_method
    });
  }

  function canvasToPdf(canvas, filename) {
    const w = canvas.width, h = canvas.height;
    const jpeg = canvas.toDataURL('image/jpeg', 0.9).split(',')[1];
    const raw = atob(jpeg);
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    const pageW = 595, pageH = 842;
    const scale = Math.min((pageW - 48) / w, (pageH - 48) / h);
    const iw = Math.round(w * scale), ih = Math.round(h * scale);
    const x = Math.round((pageW - iw) / 2), y = Math.round((pageH - ih) / 2);
    function hex(n) { return ('0000000' + (n >>> 0).toString(16)).slice(-8); }
    const stream = bytes;
    const objs = [];
    function add(s) { objs.push(s); return objs.length; }
    add('<< /Type /Catalog /Pages 2 0 R >>');
    add('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
    add('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ' + pageW + ' ' + pageH + '] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>');
    add('<< /Type /XObject /Subtype /Image /Width ' + w + ' /Height ' + h + ' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ' + stream.length + ' >>\nstream\n');
    const imgHead = objs[3];
    const content = 'q ' + iw + ' 0 0 ' + ih + ' ' + x + ' ' + y + ' cm /Im0 Do Q\n';
    add('<< /Length ' + content.length + ' >>\nstream\n' + content + 'endstream');
    let pdf = '%PDF-1.4\n';
    const offs = [0];
    function write(s, bin) {
      offs.push(pdf.length);
      pdf += s;
      if (bin) {
        /* handled below */
      }
    }
    const parts = [];
    const xref = [];
    let pos = 0;
    const enc = (s) => { const out = unescape(encodeURIComponent(s)); pos += out.length; return out; };
    let body = '%PDF-1.4\n';
    pos = body.length;
    const offsets = [0];
    function pushStr(s) { offsets.push(pos); body += s; pos += s.length; }
    pushStr('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
    pushStr('2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n');
    pushStr('3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ' + pageW + ' ' + pageH + '] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>\nendobj\n');
    offsets.push(pos);
    const imgObj = '4 0 obj\n<< /Type /XObject /Subtype /Image /Width ' + w + ' /Height ' + h + ' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ' + stream.length + ' >>\nstream\n';
    body += imgObj; pos += imgObj.length;
    const binStr = Array.from(stream, (b) => String.fromCharCode(b)).join('');
    body += binStr; pos += stream.length;
    const imgEnd = '\nendstream\nendobj\n';
    body += imgEnd; pos += imgEnd.length;
    pushStr('5 0 obj\n<< /Length ' + content.length + ' >>\nstream\n' + content + 'endstream\nendobj\n');
    const xrefPos = pos;
    let xrefS = 'xref\n0 6\n0000000000 65535 f \n';
    for (let i = 1; i <= 5; i++) xrefS += ('0000000000' + offsets[i]).slice(-10) + ' 00000 n \n';
    body += xrefS;
    body += 'trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n' + xrefPos + '\n%%EOF';
    const out = new Uint8Array(body.length);
    for (let i = 0; i < body.length; i++) out[i] = body.charCodeAt(i) & 255;
    const blob = new Blob([out], { type: 'application/pdf' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = filename;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  }

  async function drawPass(t) {
    await loadQr();
    const canvas = document.createElement('canvas');
    canvas.width = 900; canvas.height = 1280;
    const ctx = canvas.getContext('2d');
    ctx.fillStyle = '#F4FBFF';
    ctx.fillRect(0, 0, 900, 1280);
    ctx.fillStyle = '#00A8FF';
    ctx.fillRect(0, 0, 900, 18);
    ctx.fillStyle = '#FFD700';
    ctx.fillRect(0, 18, 900, 10);
    ctx.fillStyle = '#04283F';
    ctx.font = '800 28px Montserrat, Arial';
    ctx.fillText('AQUA CLUB', 48, 80);
    ctx.fillStyle = '#0069A8';
    ctx.font = '700 18px Arial';
    ctx.fillText('BILHETE DIGITAL', 48, 108);
    ctx.fillStyle = '#0A0A0A';
    ctx.font = '800 36px Montserrat, Arial';
    wrapText(ctx, t.event_title || '', 48, 170, 800, 42);
    ctx.font = '600 22px Arial';
    ctx.fillStyle = '#3D4852';
    ctx.fillText(t.event_when || '', 48, 270);
    ctx.fillText(t.event_place || '', 48, 302);
    ctx.fillStyle = '#000';
    ctx.font = '700 20px Arial';
    const lines = [
      'Código: ' + t.code,
      'Nome: ' + t.customer_name,
      'Telemóvel: ' + t.customer_phone,
      t.customer_email ? ('E-mail: ' + t.customer_email) : '',
      'Adultos (17+): ' + t.qty_adulto,
      '7–16 anos: ' + t.qty_ate16,
      '0–6 anos: ' + t.qty_ate6,
      'Total: ' + money(t.total_mzn),
      'Pagamento: ' + (t.payment_method === 'emola' ? 'e-Mola' : 'M-Pesa'),
      'Estado: ' + statusLab(t.status)
    ].filter(Boolean);
    lines.forEach((ln, i) => ctx.fillText(ln, 48, 360 + i * 36));
    const qrc = document.createElement('canvas');
    await window.QRCode.toCanvas(qrc, payloadOf(t), { width: 360, margin: 1, errorCorrectionLevel: 'M' });
    ctx.fillStyle = '#fff';
    ctx.fillRect(270, 760, 360, 360);
    ctx.drawImage(qrc, 270, 760, 360, 360);
    ctx.fillStyle = '#0069A8';
    ctx.font = '600 16px Arial';
    ctx.textAlign = 'center';
    ctx.fillText('Mostre este QR à entrada · Aqua Club Beira', 450, 1160);
    ctx.fillText(t.event_place || '', 450, 1188);
    ctx.textAlign = 'left';
    return canvas;
  }
  function wrapText(ctx, text, x, y, max, lh) {
    const words = String(text).split(' ');
    let line = '', yy = y;
    words.forEach((w) => {
      const test = line ? line + ' ' + w : w;
      if (ctx.measureText(test).width > max) { ctx.fillText(line, x, yy); line = w; yy += lh; }
      else line = test;
    });
    ctx.fillText(line, x, yy);
  }

  async function downloadPass(t) {
    if (t.status !== 'approved' && t.status !== 'used') {
      (api().say || alert)('Ainda não está pronto. O administrador tem de confirmar o pagamento.');
      return;
    }
    const canvas = await drawPass(t);
    canvasToPdf(canvas, 'AquaClub-' + t.code + '.pdf');
    canvas.toBlob((blob) => {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = 'AquaClub-' + t.code + '.png';
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 4000);
    }, 'image/png');
    const preview = $('#tkQr');
    if (preview) {
      preview.innerHTML = '';
      const img = document.createElement('img');
      img.alt = 'QR do bilhete ' + t.code;
      img.src = canvas.toDataURL('image/png');
      preview.appendChild(img);
      showStep('ready');
      const dlg = $('#tkDlg');
      if (dlg && !dlg.open) dlg.showModal();
    }
  }

  async function submitPay() {
    const a = api();
    const ev = EVENTS[idx];
    if (people(qty) < 1) return;
    const sb = a.sb && a.sb();
    const btn = $('#tkPaid');
    if (btn) btn.disabled = true;
    try {
      if (a.initBackend) await a.initBackend();
      if (!sb) throw new Error('Sem ligação à nuvem. Tente de novo.');
      const { data, error } = await sb.rpc('declare_ticket', {
        p_event_id: ev.id,
        p_event_title: ev.kicker + ' — ' + ev.title,
        p_event_when: ev.when,
        p_event_place: ev.place,
        p_qty_adulto: qty.qty_adulto,
        p_qty_ate16: qty.qty_ate16,
        p_qty_ate6: qty.qty_ate6,
        p_payment_method: payId
      });
      if (error) throw error;
      const row = Array.isArray(data) ? data[0] : data;
      showStep('wait');
      $('#tkWaitCode').textContent = (row && row.code) || '—';
      (a.say || function () {})('Pedido enviado. O QR aparece quando o pagamento for confirmado.', 'ok');
      await loadMine();
    } catch (e) {
      const msg = (e && (e.message || e.error_description)) || String(e);
      const hint = /tickets|declare_ticket|schema cache|does not exist/i.test(msg)
        ? 'A bilheteira ainda não está na base de dados. Corra o ficheiro schema_v16_bilhetes.sql no Supabase.'
        : msg;
      (a.say || alert)(hint, 'err');
    } finally {
      if (btn) btn.disabled = false;
    }
  }

  function startAuto() {
    clearInterval(autoT);
    autoT = setInterval(() => {
      if (document.hidden) return;
      const dlg = $('#tkDlg');
      if (dlg && dlg.open) return;
      idx = (idx + 1) % EVENTS.length;
      renderStage();
    }, 5200);
  }

  function bind() {
    const root = $('#bilheteira');
    if (!root) return;
    $('#tkDots').innerHTML = EVENTS.map((_, i) => '<b' + (i === 0 ? ' class="on"' : '') + '></b>').join('');
    renderStage();
    startAuto();
    root.addEventListener('click', (e) => {
      const n = e.target.closest('[data-tk-n]');
      if (n) { idx = (idx + Number(n.dataset.tkN) + EVENTS.length) % EVENTS.length; renderStage(); startAuto(); return; }
      const go = e.target.closest('[data-tk-go],[data-tk-open]');
      if (go) {
        const viewId = go.dataset.tkView;
        if (viewId) {
          const t = mine.find((x) => String(x.id) === String(viewId));
          if (t && (t.status === 'approved' || t.status === 'used')) { downloadPass(t); return; }
          if (t && t.status === 'declared') {
            $('#tkDlgEv').textContent = t.event_title || '';
            $('#tkDlgWhen').textContent = t.event_when || '';
            $('#tkWaitCode').textContent = t.code || '—';
            showStep('wait');
            const dlg = $('#tkDlg');
            if (dlg && !dlg.open) dlg.showModal();
            return;
          }
        }
        const id = go.dataset.tkOpen || go.dataset.tkGo;
        const a = api();
        const buy = () => openBuy(id);
        if (a.afterGuest) a.afterGuest(buy, 'ticket');
        else buy();
      }
      const dl = e.target.closest('[data-tk-dl]');
      if (dl) {
        const t = mine.find((x) => String(x.id) === String(dl.dataset.tkDl));
        if (t) downloadPass(t);
      }
    });
    const dlg = $('#tkDlg');
    if (!dlg) return;
    dlg.addEventListener('click', (e) => {
      if (e.target === dlg) dlg.close();
      const step = e.target.closest('[data-tk-to]');
      if (step) {
        if (step.dataset.tkTo === 'pay') { paintPay(); showStep('pay'); }
        else showStep(step.dataset.tkTo);
      }
      const q = e.target.closest('[data-tk-qty]');
      if (q) {
        const cat = CATS.find((c) => c.id === q.dataset.tkQty);
        if (!cat) return;
        const d = Number(q.dataset.d);
        qty[cat.key] = Math.max(0, Math.min(20, (qty[cat.key] || 0) + d));
        paintQty();
      }
      const copy = e.target.closest('[data-copy]');
      if (copy) {
        const v = copy.dataset.copy;
        (navigator.clipboard && navigator.clipboard.writeText(v) ? navigator.clipboard.writeText(v) : Promise.reject())
          .catch(() => { const i = document.createElement('input'); i.value = v; document.body.appendChild(i); i.select(); document.execCommand('copy'); i.remove(); });
        copy.textContent = 'Copiado';
        setTimeout(() => { copy.textContent = 'Copiar'; }, 1600);
      }
      if (e.target.closest('#tkPaid')) submitPay();
    });
    dlg.addEventListener('change', (e) => {
      if (e.target.name === 'tkPay') { payId = e.target.value; paintPay(); }
    });
    const catsBox = $('#tkCats');
    if (catsBox && !catsBox.dataset.ready) {
    catsBox.dataset.ready = '1';
    CATS.forEach((c) => {
      const row = document.createElement('div');
      row.className = 'tk-cat';
      row.innerHTML = '<div><b>' + esc(c.label) + '</b><small>' + esc(c.hint) + ' · ' + money(c.price) + ' / pessoa</small></div>' +
        '<div class="tk-step">' +
        '<button type="button" data-tk-qty="' + c.id + '" data-d="-1" aria-label="Menos">−</button>' +
        '<strong id="tkQ-' + c.id + '">0</strong>' +
        '<button type="button" data-tk-qty="' + c.id + '" data-d="1" aria-label="Mais">+</button></div>';
      catsBox.appendChild(row);
    });
    }
    paintQty();
  }

  window.AquaBoxOffice = {
    events: EVENTS,
    loadMine,
    statusLab,
    payloadOf,
    downloadPass,
    people,
    money
  };

  const start = () => { bind(); setTimeout(loadMine, 600); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
  else start();
})();
