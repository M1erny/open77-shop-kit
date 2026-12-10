// The basket page: what is in the basket, put one back, pay at the till.
// It talks to client/main.lua only: Open77.invoke('<resource>', { op, args }) -> the server's answer.
// client/main.lua copies every args table before it goes to the server (ShopImm.plain).
// Outside the game (no window.Open77) a small demo bridge answers, so the page can be styled in a browser.
(function () {
  'use strict';
  // open77://<resource>/webui/index.html: the host is the resource's name (webui-assets.md)
  const RES = (location.protocol === 'open77:' && location.hostname) || 'shop';
  const bridge = window.Open77 || demoBridge();
  const app = document.getElementById('app');
  const S = { model: null, receipt: null, busy: false, msg: '', ok: false };

  const call = (op, args) => bridge.invoke(RES, { op, args: args || {} })
    .then((r) => r || { ok: false, reason: 'no_answer' })
    .catch((e) => ({ ok: false, reason: String((e && e.message) || e || 'invoke_failed') }));

  const t = (key) => (S.model && S.model.words && S.model.words[key]) || key;
  const words = (r) => (r && r.message) || t(r && r.reason) || ('(' + (r && r.reason) + ')');

  function el(tag, attrs, ...kids) {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (k === 'text') e.textContent = v;
      else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
      else if (v !== false && v != null) e.setAttribute(k, v === true ? '' : v);
    }
    for (const k of kids) if (k) e.appendChild(k);
    return e;
  }

  function render() {
    const m = S.model;
    if (!m) { app.classList.add('hidden'); return; }
    app.classList.remove('hidden');
    app.textContent = '';
    app.appendChild(el('h1', { text: m.store || 'Basket' }));
    app.appendChild(el('div', { class: 'sub', text: m.items + ' item(s)' }));
    const table = el('table');
    for (const l of m.lines) {
      table.appendChild(el('tr', {},
        el('td', {}, el('span', { text: l.name }), l.age18 ? el('span', { class: 'age', text: '18+' }) : null),
        el('td', { class: 'qty', text: '× ' + l.qty }),
        el('td', { class: 'sum', text: l.subtotal + ' €$' }),
        el('td', { class: 'qty' }, el('button', { class: 'ghost', disabled: S.busy, onclick: () => putBack(l.id), text: '−' }))));
    }
    app.appendChild(table);
    app.appendChild(el('div', { class: 'total' }, el('span', { text: 'Total' }), el('strong', { text: m.total + ' €$' })));
    const row = el('div', { class: 'row' });
    if (m.age18) {
      row.appendChild(el('label', { class: 'age18' }, el('input', { type: 'checkbox', id: 'age' }), el('span', { text: ' I am 18 or older' })));
    }
    row.appendChild(el('button', { class: 'ghost', onclick: close, text: 'Close' }));
    row.appendChild(el('button', { disabled: S.busy || m.items === 0 || !m.tillId, onclick: pay,
      text: m.tillId ? 'Pay ' + m.total + ' €$' : 'Pay at a till' }));
    app.appendChild(row);
    app.appendChild(el('div', { class: 'msg' + (S.ok ? ' ok' : ''), text: S.msg }));
  }

  function show(model, keepMsg) {
    const tillId = model.tillId || (S.model && S.model.tillId);
    S.model = Object.assign({}, model, { tillId });
    if (!keepMsg) { S.msg = ''; S.ok = false; }
    render();
  }

  async function putBack(productId) {
    S.busy = true; render();
    const r = await call('putBack', { productId, op: 'page-' + Date.now() });
    S.busy = false;
    if (r.ok && r.model) show(r.model); else { S.msg = words(r); S.ok = false; render(); }
  }

  async function pay() {
    const ageBox = document.getElementById('age');
    if (S.model.age18 && !(ageBox && ageBox.checked)) { S.msg = t('age_restricted'); render(); return; }
    S.busy = true; S.msg = '…'; render();
    const q = await call('checkout', { tillId: S.model.tillId });
    if (!q.ok) { S.busy = false; S.msg = words(q); render(); return; }
    const r = await call('confirm', { orderId: q.orderId, ageConfirmed: !!(ageBox && ageBox.checked) });
    S.busy = false;
    if (r.ok) { S.ok = true; S.msg = r.message || t('toast_paid'); if (r.model) show(r.model, true); else render(); }
    else { S.ok = false; S.msg = words(r); render(); }
  }

  function close(tell) {
    S.model = null; render();
    if (tell !== false) bridge.emit('close', {});
  }

  bridge.on('view', (m) => { if (m) show(m); });
  bridge.on('close', () => close(false));
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') close(); });
  bridge.emit('ready', {});

  // ---- outside the game only ---------------------------------------------------------------
  function demoBridge() {
    const handlers = {};
    const lines = [{ id: 'cola_soda', name: 'Cola Soda, can', qty: 2, price: 4, subtotal: 8 },
      { id: 'synth_beer', name: 'Synth Beer, can', qty: 1, price: 6, subtotal: 6, age18: true }];
    const model = () => ({ store: 'Corner 24 (demo)', lines, items: lines.reduce((a, l) => a + l.qty, 0),
      total: lines.reduce((a, l) => a + l.subtotal, 0), age18: lines.some((l) => l.age18), tillId: 'till', words: {} });
    setTimeout(() => handlers.view && handlers.view(model()), 50);
    return {
      on: (name, fn) => { handlers[name] = fn; },
      emit: () => {},
      invoke: (_ev, p) => {
        if (p.op === 'putBack') {
          const l = lines.find((x) => x.id === p.args.productId);
          if (l) { l.qty -= 1; l.subtotal = l.qty * l.price; if (!l.qty) lines.splice(lines.indexOf(l), 1); }
          return Promise.resolve({ ok: true, model: model() });
        }
        if (p.op === 'checkout') return Promise.resolve({ ok: true, orderId: 'demo' });
        if (p.op === 'confirm') { lines.length = 0; return Promise.resolve({ ok: true, message: 'Paid (demo).', model: model() }); }
        return Promise.resolve({ ok: false, reason: 'unknown_op' });
      },
    };
  }
})();
