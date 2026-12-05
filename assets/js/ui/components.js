/* Herbruikbare UI-bouwstenen. Alles geeft HTML-strings terug, behalve modal/toast. */
(function (App) {
  const U = App.U, L = App.L, I = App.icon;
  const C = {};

  // **vet** (Discord-markdown) → <b>, na escapen
  C.md = s => U.esc(s).replace(/\*\*(.+?)\*\*/g, '<b>$1</b>');

  C.avatar = (m, cls = '') => {
    const name = (m && m.name) || '?';
    return `<span class="av ${cls}" style="--c:${U.personColor(name)}" title="${U.esc(name)}">${U.esc(U.initials(name))}</span>`;
  };
  C.person = (m, sub = '', cls = '') => `<div class="person">${C.avatar(m, cls)}<div style="min-width:0"><div class="p-name">${U.esc(m ? m.name : 'Onbekend')}</div>${sub ? `<div class="p-sub">${sub}</div>` : ''}</div></div>`;

  C.badge = (text, tone = 'muted', icon = '', cls = '') => `<span class="badge t-${tone} ${cls}">${icon ? I(icon, 12) : ''}${text}</span>`;
  C.roleBadge = (roleId, cls = '') => { const r = L.role(roleId); return C.badge(r.label, r.tone, r.icon, cls); };
  C.prioBadge = (prioId, cls = '') => { const p = L.prio(prioId); return C.badge(p.label, p.tone, p.icon, cls); };
  C.tag18 = () => '<span class="tag18">18+</span>';
  C.chan = name => `<span class="chan">${I('hash', 11)}${U.esc(name)}</span>`;

  C.kpi = ({ label, value, sub = '', icon = 'chart', tone = 'red', cls = '' }) => `
    <div class="card kpi t-${tone} ${cls}">
      <div class="k-top"><span class="k-label">${label}</span><span class="k-ic">${I(icon, 17)}</span></div>
      <div class="k-value">${value}</div>
      ${sub ? `<div class="k-sub">${sub}</div>` : ''}
    </div>`;

  C.cardHead = (title, sub = '', actions = '', icon = '') => `
    <div class="card-head">
      <div><h3>${icon ? `<span style="color:var(--red)">${I(icon, 18)}</span>` : ''}${title}</h3>${sub ? `<p>${sub}</p>` : ''}</div>
      ${actions ? `<div class="ch-actions">${actions}</div>` : ''}
    </div>`;

  C.pageHead = ({ eyebrow, title, sub = '', actions = '' }) => `
    <div class="page-head">
      <div>
        ${eyebrow ? `<div class="eyebrow"><span class="tricolore"><i></i><i></i><i></i></span>${eyebrow}</div>` : ''}
        <h2>${title}</h2>
        ${sub ? `<p>${sub}</p>` : ''}
      </div>
      ${actions ? `<div class="ph-actions">${actions}</div>` : ''}
    </div>`;

  C.seg = (key, options, value) => `<div class="seg" role="tablist">${options.map(o => `<button type="button" class="${o.id === value ? 'on' : ''}" data-seg="${key}" data-v="${o.id}">${o.label}</button>`).join('')}</div>`;

  C.empty = (icon, title, text = '') => `<div class="empty"><div class="e-ic">${I(icon, 24)}</div><h4>${title}</h4>${text ? `<p>${text}</p>` : ''}</div>`;

  C.stock = p => {
    const pct = L.stockPct(p), tone = L.stockTone(p);
    return `<div class="stock t-${tone}"><div class="bar"><i style="width:${pct}%"></i></div><div class="s-txt"><span>Voorraad <b>${U.num(p.stock)}</b> / ${U.num(p.target)}</span><span>${pct}%</span></div></div>`;
  };

  C.itemsChips = items => `<div class="items-chips">${items.map(i => `<span><b>${i.qty}×</b> ${U.esc(i.name)}</span>`).join('')}</div>`;

  C.bars = (series, { value = 'qty', fmt = U.num } = {}) => {
    const max = Math.max(1, ...series.map(s => s[value]));
    return `<div class="bars">${series.map(s => `
      <div class="b ${s.today ? 'today' : ''} ${s[value] ? '' : 'zero'}" title="${U.esc(U.longDate(s.date))}: ${fmt(s[value])}">
        <span class="v">${s[value] ? fmt(s[value]) : ''}</span>
        <div class="col" style="height:${Math.max(2, Math.round(s[value] / max * 100))}%"></div>
        <span class="l">${s.label || U.dayShort(s.date)}</span>
      </div>`).join('')}</div>`;
  };

  C.feedItem = log => {
    const t = App.LOG_TYPES[log.type] || App.LOG_TYPES.instelling;
    const amount = log.data && log.data.amount && log.type === 'productie' ? ` · <span class="money">${U.eur(log.data.amount)}</span>` : '';
    return `<div class="feed-item">
      <span class="feed-ic t-${t.tone}">${I(t.icon, 16)}</span>
      <div class="grow">
        <div class="feed-text">${C.md(log.text)}${amount}</div>
        <div class="feed-meta"><span title="${U.esc(U.ts(log.ts))}">${U.ago(log.ts)}${U.ago(log.ts).match(/\d/) ? ' geleden' : ''}</span>·<span>${t.label}</span></div>
      </div>
    </div>`;
  };

  /* ---------- modal ---------- */
  C.modal = ({ title, sub = '', body = '', submit = 'Opslaan', cancel = 'Annuleren', tone = 'primary', wide = false, onSubmit, onMount, onClose, hideCancel = false }) => {
    const ov = document.createElement('div');
    ov.className = 'overlay';
    ov.innerHTML = `
      <form class="modal ${wide ? 'wide' : ''}" novalidate autocomplete="off">
        <div class="modal-head">
          <div><h3>${title}</h3>${sub ? `<p>${sub}</p>` : ''}</div>
          <button type="button" class="btn btn-ghost btn-icon" data-close aria-label="Sluiten">${I('x', 18)}</button>
        </div>
        <div class="modal-body">${body}<div class="form-err" role="alert"></div></div>
        <div class="modal-foot">
          ${hideCancel ? '' : `<button type="button" class="btn" data-close>${cancel}</button>`}
          ${onSubmit ? `<button type="submit" class="btn btn-${tone}">${submit}</button>` : ''}
        </div>
      </form>`;
    document.body.appendChild(ov);
    const form = ov.querySelector('form'), err = ov.querySelector('.form-err');
    let closed = false;
    const close = () => {
      if (closed) return; closed = true;
      document.removeEventListener('keydown', onKey);
      ov.classList.add('out');
      setTimeout(() => ov.remove(), 150);
      onClose && onClose();
    };
    const onKey = e => { if (e.key === 'Escape') close(); };
    document.addEventListener('keydown', onKey);
    ov.addEventListener('mousedown', e => { if (e.target === ov) close(); });
    ov.querySelectorAll('[data-close]').forEach(b => { b.onclick = close; });
    form.onsubmit = async e => {
      e.preventDefault();
      if (!onSubmit) return close();
      const btn = form.querySelector('[type=submit]');
      btn.disabled = true; err.classList.remove('show');
      try {
        const data = Object.fromEntries(new FormData(form));
        const r = await onSubmit(data, form);
        if (r !== false) close();
      } catch (x) {
        err.innerHTML = I('alert', 16) + '<span>' + U.esc(U.friendlyError(x)) + '</span>';
        err.classList.add('show');
      } finally { btn.disabled = false; }
    };
    onMount && onMount(form, close);
    setTimeout(() => { const f = form.querySelector('.modal-body input:not([type=hidden]):not([type=checkbox]), .modal-body select, .modal-body textarea'); f && f.focus(); }, 60);
    return close;
  };

  C.confirm = ({ title, text, confirm = 'Bevestigen', danger = false, body = '' }) => new Promise(res => {
    let ok = false;
    C.modal({
      title, body: (text ? `<p class="ink2">${text}</p>` : '') + body, submit: confirm, tone: danger ? 'danger' : 'primary',
      onSubmit: () => { ok = true; res(true); },
      onClose: () => { if (!ok) res(false); }
    });
  });

  /* ---------- toast ---------- */
  C.toast = (msg, tone = 'green') => {
    let wrap = document.querySelector('.toasts');
    if (!wrap) { wrap = document.createElement('div'); wrap.className = 'toasts'; document.body.appendChild(wrap); }
    const t = document.createElement('div');
    t.className = `toast t-${tone}`;
    t.innerHTML = `<span class="t-ic">${I(tone === 'red' ? 'alert' : tone === 'gold' ? 'euro' : 'check', 14)}</span><span>${C.md(msg)}</span>`;
    wrap.appendChild(t);
    setTimeout(() => { t.classList.add('out'); setTimeout(() => t.remove(), 260); }, 3400);
  };

  // voer een store-actie uit met nette foutmelding
  App.run = async (fn, okMsg) => {
    try {
      const r = await fn();
      if (okMsg) C.toast(typeof okMsg === 'function' ? okMsg(r) : okMsg);
      return r;
    } catch (e) {
      C.toast(U.friendlyError(e), 'red');
      return undefined;
    }
  };

  App.C = C;
})(window.App);
