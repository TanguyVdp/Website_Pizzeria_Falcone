/* Team · Afwezigheid: melden (periode + reden), wie is er nu weg, planning, en goedkeuren/afkeuren voor wie personeel beheert.
 * Zelfde opzet als bij Varrios. Afgekeurde meldingen tellen niet als afwezig. Alles komt ook in #afwezigheid op Discord. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon, A = App.ABSENCE;
  const store = App.store;
  const ui = { tab: 'gepland' };
  const PLAN_DAYS = 14;

  const period = a => U.dayLabel(a.from) + (a.to !== a.from ? ` → ${U.dayLabel(a.to)}` : '');
  const reasonBadge = a => { const r = L.reason(a.reason); return C.badge(r.label, r.tone, r.icon, 'sm'); };
  const statusBadge = a => { const s = L.absStatus(a.status); return C.badge(s.label, s.tone, s.icon, 'sm'); };
  const team = () => store.db.members.filter(m => m.active).sort((a, b) => L.roleRank(a.role) - L.roleRank(b.role) || a.name.localeCompare(b.name));

  function when(a, today) {
    if (a.to < today) return 'afgelopen';
    if (a.from <= today) return a.to === today ? 'laatste dag vandaag' : `terug op ${U.dayLabel(U.dkey(U.addDays(U.parseDay(a.to), 1)))}`;
    const d = U.daysBetween(today, a.from);
    return d === 1 ? 'vanaf morgen' : `over ${d} dagen`;
  }

  // opts.review = knoppen om goed/af te keuren (enkel met recht "personeel")
  function row(a, me, today, opts = {}) {
    const m = store.member(a.memberId) || { name: 'Onbekend' };
    const days = U.daysBetween(a.from, a.to) + 1;
    const mine = a.memberId === me.id;
    const canDel = (mine && a.to >= today) || store.can('personeel');
    const now = a.from <= today && a.to >= today && a.status !== 'afgekeurd';
    return `
      <div class="abs-row ${a.to < today ? 'past' : ''} ${now ? 'now' : ''} is-${a.status}">
        ${C.avatar(m)}
        <div class="grow" style="min-width:0">
          <div class="abs-top"><b>${U.esc(m.name)}</b>${reasonBadge(a)}${statusBadge(a)}</div>
          <div class="abs-dates">${period(a)} <span class="muted">· ${days} ${U.plural(days, 'dag', 'dagen')} · ${when(a, today)}</span></div>
          ${a.note ? `<div class="abs-note">“${U.esc(a.note)}”</div>` : ''}
          ${a.reply ? `<div class="abs-reply">${I('message', 13)}<span><b>${U.esc(L.memberName(a.reviewedBy))}:</b> ${U.esc(a.reply)}</span></div>` : ''}
          ${opts.review ? `
            <div class="abs-actions">
              ${a.status !== 'goedgekeurd' ? `<button class="btn btn-sm btn-green" data-review="goedgekeurd" data-id="${a.id}">${I('check', 13)}Goedkeuren</button>` : ''}
              ${a.status !== 'afgekeurd' ? `<button class="btn btn-sm btn-danger" data-review="afgekeurd" data-id="${a.id}">${I('x', 13)}Afkeuren</button>` : ''}
              <button class="btn btn-sm btn-ghost" data-reply="${a.id}">${I('message', 13)}${a.reply ? 'Reactie wijzigen' : 'Reageren'}</button>
            </div>` : ''}
        </div>
        ${canDel ? `<button class="btn btn-sm btn-icon btn-ghost" data-del="${a.id}" title="Schrappen">${I('trash', 14)}</button>` : ''}
      </div>`;
  }

  // planning: elke actieve collega × de komende 14 dagen
  function planning(today) {
    const start = U.parseDay(today);
    const days = Array.from({ length: PLAN_DAYS }, (_, i) => U.addDays(start, i));
    const keys = days.map(U.dkey);
    const first = keys[0], last = keys[keys.length - 1];
    const cls = (d, i) => `${i === 0 ? 'is-today' : ''} ${d.getDay() === 0 || d.getDay() === 6 ? 'is-we' : ''}`;
    const head = days.map((d, i) => `<div class="tl-day ${cls(d, i)}"><span>${U.dayShort(d)}</span><b>${d.getDate()}</b></div>`).join('');
    const rows = team().map(m => {
      const abs = store.db.absences.filter(a => a.memberId === m.id && a.status !== 'afgekeurd' && a.to >= first && a.from <= last);
      const cells = days.map((d, i) => {
        const a = abs.find(x => x.from <= keys[i] && x.to >= keys[i]);
        if (!a) return `<div class="tl-cell ${cls(d, i)}"></div>`;
        const r = L.reason(a.reason);
        const s = a.from === keys[i] || i === 0, e = a.to === keys[i] || i === keys.length - 1;
        return `<div class="tl-cell on t-${r.tone} ${cls(d, i)} ${s ? 's' : ''} ${e ? 'e' : ''} ${a.status === 'aangevraagd' ? 'pending' : ''}" title="${U.esc(m.name)} · ${r.label} · ${period(a)}${a.status === 'aangevraagd' ? ' · nog te keuren' : ''}">${s ? I(r.icon, 11) : ''}</div>`;
      }).join('');
      return `<div class="tl-row"><div class="tl-name">${C.avatar(m, 'sm')}<span>${U.esc(m.name)}</span></div>${cells}</div>`;
    }).join('');
    const legend = A.REASONS.map(r => `<span class="tl-leg t-${r.tone}"><i></i>${r.label}</span>`).join('') + '<span class="tl-leg pending t-muted"><i></i>nog te keuren</span>';
    return `
      <div class="card mt">
        ${C.cardHead('Planning', `${U.dayLabel(first)} – ${U.dayLabel(last)}`, '', 'calendar')}
        <div class="tl-scroll"><div class="tl" style="--n:${PLAN_DAYS}">
          <div class="tl-row tl-headrow"><div class="tl-name"></div>${head}</div>
          ${rows}
        </div></div>
        <div class="tl-legend">${legend}</div>
      </div>`;
  }

  function openMelden(me) {
    const boss = store.can('personeel');
    const today = U.dkey(Date.now());
    const quick = [
      ['Vandaag', today, today],
      ['Morgen', U.dkey(U.addDays(Date.now(), 1)), U.dkey(U.addDays(Date.now(), 1))],
      (() => { const d = new Date(), dow = d.getDay(); const s = dow === 0 ? d : U.addDays(d, 6 - dow); return ['Dit weekend', U.dkey(s), U.dkey(U.addDays(d, (7 - dow) % 7))]; })(),
      (() => { const ma = U.addDays(U.startOfWeek(Date.now()), 7); return ['Volgende week', U.dkey(ma), U.dkey(U.addDays(ma, 6))]; })()
    ];
    C.modal({
      title: 'Afwezigheid melden',
      sub: boss ? 'Voor jezelf, of voor een collega. Wat jij meldt, is meteen goedgekeurd.' : 'Laat het team weten wanneer je er niet bent. De leiding keurt je melding goed.',
      submit: 'Afwezigheid opslaan',
      wide: true,
      body: `
        <div class="form-grid">
          ${boss ? `<div class="field full"><label>Voor wie?</label><select class="input" name="memberId">${team().map(m => `<option value="${m.id}" ${m.id === me.id ? 'selected' : ''}>${U.esc(m.name)}${m.id === me.id ? ' (ikzelf)' : ''}</option>`).join('')}</select></div>` : ''}
          <div class="field"><label>Van</label><input class="input" type="date" name="from" min="${today}" value="${today}" required></div>
          <div class="field"><label>Tot en met</label><input class="input" type="date" name="to" min="${today}" value="${today}" required></div>
          <div class="full chips">${quick.map(([l, s, e]) => `<button type="button" class="chip" data-quick="${s}|${e}">${l}</button>`).join('')}</div>
          <div class="field full"><label>Reden</label>
            <div class="reason-grid">${A.REASONS.map(r => `<label class="reason t-${r.tone}"><input type="radio" name="reason" value="${r.id}">${I(r.icon, 16)}<span>${r.label}</span></label>`).join('')}</div></div>
          <div class="field full"><label>Toelichting <span class="muted" id="af-hint">(optioneel)</span></label>
            <input class="input" name="note" maxlength="${A.MAX_NOTE}" placeholder="bv. op reis, examens, …"></div>
          <div class="full af-sum" id="af-sum"></div>
        </div>`,
      onMount(form) {
        const $ = s => form.querySelector(s);
        const sync = () => {
          const f = $('[name=from]').value, t = $('[name=to]').value;
          if (f && (!t || t < f)) $('[name=to]').value = f;
          const to = $('[name=to]').value;
          const r = (form.querySelector('[name=reason]:checked') || {}).value;
          $('[name=to]').min = f || today;
          $('#af-hint').textContent = r === 'andere' ? '(verplicht bij Andere)' : '(optioneel)';
          const n = f && to ? U.daysBetween(f, to) + 1 : 0;
          $('#af-sum').innerHTML = n > 0 ? `${I('calendar', 15)}<span><b>${n} ${U.plural(n, 'dag', 'dagen')}</b> afwezig${r ? ' · ' + L.reason(r).label.toLowerCase() : ''} — ${U.dayLabel(f)}${to !== f ? ' t.e.m. ' + U.dayLabel(to) : ''}</span>` : '';
        };
        form.addEventListener('input', sync);
        form.addEventListener('change', sync);
        form.querySelectorAll('[data-quick]').forEach(b => b.addEventListener('click', () => {
          const [s, e] = b.dataset.quick.split('|');
          $('[name=from]').value = s; $('[name=to]').value = e; sync();
        }));
        sync();
      },
      onSubmit: async d => {
        if (!d.reason) throw new Error('Kies een reden.');
        const a = await store.addAbsence({ memberId: d.memberId || me.id, from: d.from, to: d.to, reason: d.reason, note: d.note });
        const self = !d.memberId || d.memberId === me.id;
        C.toast(self ? (a && a.status === 'goedgekeurd' ? 'Afwezigheid opgeslagen' : 'Afwezigheid gemeld · de leiding keurt ze goed') : `Afwezigheid voor **${L.memberName(d.memberId)}** opgeslagen`);
      }
    });
  }

  function replyModal(a) {
    C.modal({
      title: `Reageren op ${U.esc(L.memberName(a.memberId))}`,
      sub: `${L.reason(a.reason).label} · ${period(a)}`,
      submit: 'Opslaan',
      body: `<div class="field"><label>Reactie</label><input class="input" name="reply" maxlength="${A.MAX_NOTE}" value="${U.esc(a.reply)}" placeholder="bv. Oké, beterschap!"></div>`,
      onSubmit: async d => { await store.reviewAbsence(a.id, { reply: d.reply }); C.toast('Reactie opgeslagen'); }
    });
  }

  App.views.afwezigheid = {
    title: 'Afwezigheid',
    crumb: 'Team',
    render({ me }) {
      const info = L.absInfo(), today = info.today;
      const boss = store.can('personeel');
      const leden = team();
      const afwezig = new Set(info.now.map(a => a.memberId));
      const mijn = info.list.filter(a => a.memberId === me.id && a.to >= today);
      const mijnNu = info.now.find(a => a.memberId === me.id);
      const lijst = ui.tab === 'gepland' ? info.upcoming : info.past.slice(0, 15);
      // (mede-)eigenaar: het Discord-kanaal voor afwezigheden meteen hier instellen
      const dc = store.db.settings.discord, chId = dc.channels.afwezigheid || '', st = dc.status.afwezigheid;
      const chOk = st && st.code >= 200 && st.code < 300, chErr = st && st.code != null && !chOk;
      const dcCard = !store.can('instellingen') ? '' : `
        <form class="card abs-dc ${chId ? 'mt' : ''}" data-dc autocomplete="off">
          <div class="abs-dc-in">
            <span class="abs-dc-ic">${I('discord', 18)}</span>
            <div class="grow">
              <div class="strong">Discord-kanaal ${C.chan('afwezigheid')} ${chId ? (chErr ? C.badge('Fout', 'red', 'alert', 'sm') : C.badge(chOk ? 'Werkt' : 'Gekoppeld', 'green', 'check', 'sm')) : C.badge('Niet gekoppeld', 'gold', '', 'sm')}</div>
              <div class="cell-sub">${chId
                ? (chErr ? 'Discord weigerde het laatste bericht (' + st.code + '). Kijk na of de bot dit kanaal mag zien en erin mag posten.' : 'Elke melding, goedkeuring en afkeuring komt automatisch in dit kanaal.')
                : 'Plak het kanaal-ID (rechtsklik op het kanaal → Kanaal-ID kopiëren). Tot dan komen meldingen in #beheer-logs.'}
                ${dc.bot ? '' : ' <b>Koppel eerst de bot bij Instellingen.</b>'}</div>
            </div>
            <input class="input mono" name="ch" inputmode="numeric" spellcheck="false" placeholder="kanaal-ID" value="${U.esc(chId)}">
            <button class="btn btn-primary">${I('check', 15)}Opslaan</button>
          </div>
        </form>`;

      return `
        ${C.pageHead({
          eyebrow: 'Team',
          title: 'Wie is er <em>niet</em>?',
          sub: 'Meld op voorhand van wanneer tot wanneer je er niet bent. Zo weet de zaak op wie ze kan rekenen.',
          actions: `<button class="btn btn-primary" data-melden>${I('plus', 16)}Afwezigheid melden</button>`
        })}

        ${chId ? '' : dcCard}
        ${mijnNu ? `<div class="announce ${!chId && dcCard ? 'mt' : ''}">${`<span class="a-ic">${I('calendar', 18)}</span>`}<div class="grow"><div class="a-title">Jij staat als afwezig</div><div class="a-text">${period(mijnNu)} · ${L.reason(mijnNu.reason).label}</div></div></div>` : ''}

        <div class="grid g-4 ${mijnNu || (!chId && dcCard) ? 'mt' : ''}">
          ${C.kpi({ label: 'Nu afwezig', value: U.num(afwezig.size), sub: afwezig.size ? [...afwezig].map(id => U.esc(L.memberName(id))).join(', ') : 'Iedereen is er', icon: 'calendar', tone: 'red' })}
          ${C.kpi({ label: 'Aanwezig vandaag', value: `${U.num(leden.filter(m => !afwezig.has(m.id)).length)}<small>/${leden.length}</small>`, sub: 'actieve collega\'s', icon: 'users', tone: 'green' })}
          ${C.kpi({ label: 'Komende 7 dagen', value: U.num(info.week.length), sub: U.plural(info.week.length, 'melding', 'meldingen'), icon: 'clock', tone: 'muted' })}
          ${boss
            ? C.kpi({ label: 'Te keuren', value: U.num(info.pending.length), sub: info.pending.length ? 'wachten op jou' : 'Alles is beoordeeld', icon: 'shield', tone: 'gold', cls: info.pending.length ? 'accent' : '' })
            : C.kpi({ label: 'Mijn meldingen', value: U.num(mijn.length), sub: mijn.length ? `eerstvolgende ${U.dayLabel(mijn[0].from)}` : 'Niets gepland', icon: 'user', tone: 'gold' })}
        </div>

        ${boss && info.pending.length ? `
          <div class="card mt">
            ${C.cardHead('Te keuren', 'Nieuwe meldingen van het team', '', 'shield')}
            <div class="abs-list">${info.pending.map(a => row(a, me, today, { review: true })).join('')}</div>
          </div>` : ''}

        <div class="grid g-2 mt">
          <div class="card">
            ${C.cardHead('Nu afwezig', U.dayLabel(today), '', 'alert')}
            <div class="abs-list">${info.now.map(a => row(a, me, today, { review: boss && a.status !== 'aangevraagd' })).join('') || C.empty('users', 'Iedereen is er vandaag')}</div>
          </div>
          <div class="card">
            ${C.cardHead('Mijn afwezigheden', 'Wat jij gemeld hebt', `<button class="btn btn-sm" data-melden>${I('plus', 13)}Melden</button>`, 'user')}
            <div class="abs-list">${mijn.map(a => row(a, me, today)).join('') || C.empty('calendar', 'Niets gepland', 'Ben je binnenkort weg? Meld het hier.')}</div>
          </div>
        </div>

        ${planning(today)}

        <div class="card mt">
          ${C.cardHead('Alle meldingen', '', C.seg('absTab', [{ id: 'gepland', label: `Gepland (${info.upcoming.length})` }, { id: 'voorbij', label: `Afgelopen (${info.past.length})` }], ui.tab), 'list')}
          <div class="abs-list">${lijst.map(a => row(a, me, today, { review: boss && ui.tab === 'gepland' && a.status !== 'aangevraagd' })).join('') || C.empty('calendar', ui.tab === 'gepland' ? 'Niemand heeft iets gepland' : 'Nog niets afgelopen')}</div>
        </div>
        ${chId ? dcCard : ''}`;
    },
    mount(el, { me }) {
      const dcForm = el.querySelector('[data-dc]');
      if (dcForm) dcForm.addEventListener('submit', e => {
        e.preventDefault();
        const v = dcForm.querySelector('[name=ch]').value.trim();
        if (v === (store.db.settings.discord.channels.afwezigheid || '')) return C.toast('Er is niets gewijzigd', 'red');
        App.run(() => store.saveSettings({ discord: { channels: { afwezigheid: v } } }), v ? 'Kanaal **#afwezigheid** gekoppeld' : 'Kanaal **#afwezigheid** losgekoppeld');
      });
      el.addEventListener('click', async e => {
        if (e.target.closest('[data-melden]')) return openMelden(me);
        const seg = e.target.closest('[data-seg="absTab"]');
        if (seg) { ui.tab = seg.dataset.v; return App.render(); }
        const rv = e.target.closest('[data-review]');
        if (rv) {
          const a = store.db.absences.find(x => x.id === rv.dataset.id);
          return App.run(() => store.reviewAbsence(rv.dataset.id, { status: rv.dataset.review }),
            `Afwezigheid van **${L.memberName(a && a.memberId)}** ${rv.dataset.review === 'goedgekeurd' ? 'goedgekeurd' : 'afgekeurd'}`);
        }
        const rp = e.target.closest('[data-reply]');
        if (rp) { const a = store.db.absences.find(x => x.id === rp.dataset.reply); return a && replyModal(a); }
        const del = e.target.closest('[data-del]');
        if (del) {
          const a = store.db.absences.find(x => x.id === del.dataset.del);
          if (!a) return;
          const ok = await C.confirm({ title: 'Afwezigheid schrappen?', text: `${U.esc(L.memberName(a.memberId))} · ${L.reason(a.reason).label} · ${period(a)}`, confirm: 'Schrappen', danger: true });
          if (ok) App.run(() => store.deleteAbsence(a.id), 'Afwezigheid geschrapt');
        }
      });
    }
  };
})(window.App);
