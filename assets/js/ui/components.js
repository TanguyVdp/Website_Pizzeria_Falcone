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
    const tone = L.stockTone(p);
    return `<div class="stock t-${tone}"><i class="s-dot"></i><span>${p.stock > 0 ? `Op voorraad <b>${U.num(p.stock)}</b>` : '<b>Niet op voorraad</b>'}</span></div>`;
  };

  // levering (verkocht aan een NPC) i.p.v. productie
  C.levTag = (on = true) => on ? ` <span class="pill t-blurple lev-tag">${App.icon('truck', 11)}Levering</span>` : '';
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

  // liggende staven, gesorteerd van groot naar klein: rows = [{ label, value, sub, tip }]
  C.hbars = (rows, { fmt = U.num } = {}) => {
    const max = Math.max(1, ...rows.map(r => r.value));
    return `<div class="hbars">${rows.map(r => `
      <div class="hb" title="${U.esc(r.tip || `${r.label}: ${fmt(r.value)}`)}">
        <span class="hb-l">${U.esc(r.label)}</span>
        <span class="hb-track"><span class="hb-bar" style="width:${Math.max(1, r.value / max * 100).toFixed(1)}%"></span></span>
        <span class="hb-v"><b>${fmt(r.value)}</b>${r.sub ? `<small>${r.sub}</small>` : ''}</span>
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

  /* ---------- Discord-kanaal instellen vanop een pagina (enkel (mede-)eigenaar) ---------- */
  // C.dcChannel('afwezigheid', { ok: 'wat er in komt', missing: 'wat er gebeurt zolang het niet gekoppeld is' }) → html of ''
  // C.dcLinked(kanaal) = is het gekoppeld (om de kaart boven- of onderaan te zetten); C.mountDcChannel(el) koppelt het opslaan
  C.dcLinked = ch => !!App.store.db.settings.discord.channels[ch];
  C.dcChannel = (ch, { ok = '', missing = '', cls = '' } = {}) => {
    if (!App.store.can('instellingen')) return '';
    const dc = App.store.db.settings.discord, id = dc.channels[ch] || '', st = dc.status[ch];
    const good = st && st.code >= 200 && st.code < 300, bad = st && st.code != null && !good;
    return `
      <form class="card abs-dc ${cls}" data-dc="${ch}" autocomplete="off">
        <div class="abs-dc-in">
          <span class="abs-dc-ic">${I('discord', 18)}</span>
          <div class="grow">
            <div class="strong">Discord-kanaal ${C.chan(ch)} ${id ? (bad ? C.badge('Fout', 'red', 'alert', 'sm') : C.badge(good ? 'Werkt' : 'Gekoppeld', 'green', 'check', 'sm')) : C.badge('Niet gekoppeld', 'gold', '', 'sm')}</div>
            <div class="cell-sub">${id
              ? (bad ? 'Discord weigerde het laatste bericht (' + st.code + '). Kijk na of de bot dit kanaal mag zien en erin mag posten.' : ok)
              : 'Plak het kanaal-ID (rechtsklik op het kanaal → Kanaal-ID kopiëren). ' + missing}
              ${dc.bot ? '' : ' <b>Koppel eerst de bot bij Instellingen.</b>'}</div>
          </div>
          <input class="input mono" name="ch" inputmode="numeric" spellcheck="false" placeholder="kanaal-ID" value="${U.esc(id)}">
          <button class="btn btn-primary">${I('check', 15)}Opslaan</button>
        </div>
      </form>`;
  };
  C.mountDcChannel = el => el.querySelectorAll('form[data-dc]').forEach(f => f.addEventListener('submit', e => {
    e.preventDefault();
    const ch = f.dataset.dc, v = f.querySelector('[name=ch]').value.trim();
    if (v === (App.store.db.settings.discord.channels[ch] || '')) return C.toast('Er is niets gewijzigd', 'red');
    App.run(() => App.store.saveSettings({ discord: { channels: { [ch]: v } } }), v ? `Kanaal **#${ch}** gekoppeld` : `Kanaal **#${ch}** losgekoppeld`);
  }));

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
