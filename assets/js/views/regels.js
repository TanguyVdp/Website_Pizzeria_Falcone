/* Team · Huisregels: de regels van de zaak. Iedereen leest mee, de (mede-)eigenaar past ze aan. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  const text = () => store.db.settings.rules || App.HOUSE_RULES.DEFAULT;

  // '## titel' = nieuw blok, '- ' = regel, andere tekst = uitleg; ervoor = inleiding
  function parse(src) {
    const intro = [], blocks = [];
    let cur = null;
    String(src || '').replace(/\r/g, '').split('\n').forEach(raw => {
      const line = raw.trim();
      if (!line) return;
      if (line.startsWith('## ')) { cur = { title: line.slice(3).trim(), items: [], notes: [] }; blocks.push(cur); return; }
      const item = line.match(/^[-*•]\s+(.*)$/);
      if (!cur) { intro.push(item ? item[1] : line); return; }
      (item ? cur.items : cur.notes).push(item ? item[1] : line);
    });
    return { intro, blocks };
  }

  // "1. Gedrag" → { nr: '1', title: 'Gedrag' }
  const split = t => { const m = t.match(/^(\d+)[.)]\s*(.*)$/); return m ? { nr: m[1], title: m[2] } : { nr: '', title: t }; };

  const ICONS = [
    [/gedrag|houding/i, 'heart'], [/outfit|kledij|kleding/i, 'user'], [/eten|drink/i, 'pizza'], [/voorraad|vending|stelen/i, 'box'],
    [/productie|portaal|invoer/i, 'clipboard'], [/geld|kassa|prijs/i, 'euro'], [/afwezig/i, 'calendar'], [/warn|straf|sanctie/i, 'alert']
  ];
  const iconFor = t => (ICONS.find(([re]) => re.test(t)) || [0, 'shield'])[1];

  function editModal() {
    C.modal({
      title: 'Huisregels bewerken', wide: true, submit: 'Opslaan',
      sub: 'Iedereen ziet de nieuwe regels meteen op deze pagina.',
      body: `
        <div class="field"><label>Regels</label>
          <textarea class="input rules-edit" name="rules" maxlength="${App.HOUSE_RULES.MAX}" spellcheck="true">${U.esc(text())}</textarea>
          <span class="hint"><b>## 1. Titel</b> = nieuw blok · <b>- tekst</b> = één regel · <b>**vet**</b> = vet · gewone tekst = uitleg onder het blok</span></div>
        <button type="button" class="btn btn-sm btn-ghost" data-default>${I('undo', 14)}Standaardtekst terugzetten</button>`,
      onMount(form) {
        form.querySelector('[data-default]').onclick = () => { form.querySelector('[name=rules]').value = App.HOUSE_RULES.DEFAULT; };
      },
      onSubmit: async d => {
        await store.saveSettings({ rules: d.rules });
        C.toast('Huisregels opgeslagen');
      }
    });
  }

  App.views.regels = {
    title: 'Huisregels',
    crumb: 'Team',
    render() {
      const st = store.db.settings;
      const { intro, blocks } = parse(text());
      const canEdit = store.can('instellingen');
      const total = blocks.reduce((n, b) => n + b.items.length, 0);

      return `
        <div class="rules-top">
          <img class="rules-banner" src="assets/img/regels-banner.png" alt="Pizzeria Falcone · Regels · Lees ze goed voor je begint">
          <div class="rules-lead">
            <p>Wie bij Pizzeria Falcone werkt, houdt zich aan deze regels.</p>
            <p class="muted">Wie een regel overtreedt, krijgt een warn. Een warn vervalt na 14 dagen; de 3de warn betekent ontslag.</p>
            ${canEdit ? `<button class="btn btn-primary" data-edit>${I('pencil', 15)}Regels bewerken</button>` : ''}
          </div>
        </div>

        ${intro.length ? `<div class="announce"><span class="a-ic">${I('info', 18)}</span><div class="grow">${intro.map(l => `<div class="a-text">${C.md(l)}</div>`).join('')}</div></div>` : ''}

        <div class="rules-grid ${intro.length ? 'mt' : ''}">
          ${blocks.map((b, i) => { const h = split(b.title); return `
            <section class="card rule-card">
              <div class="rule-head">
                <span class="rule-nr">${U.esc(h.nr || String(i + 1))}</span>
                <h3>${C.md(h.title)}</h3>
                <span class="rule-ic">${I(iconFor(h.title), 17)}</span>
              </div>
              ${b.items.length ? `<ul class="rule-list">${b.items.map(it => `<li>${C.md(it)}</li>`).join('')}</ul>` : ''}
              ${b.notes.map(n => `<p class="rule-note">${C.md(n)}</p>`).join('')}
            </section>`; }).join('') || C.empty('shield', 'Nog geen regels', canEdit ? 'Klik op Regels bewerken om ze toe te voegen.' : '')}
        </div>

        ${C.dcChannel('regels', { cls: 'mt',
          ok: 'De bot zet de regels (met de banner) in dit kanaal en werkt het bericht bij telkens je ze aanpast.',
          missing: 'Dan zet de bot de regels (met de banner) in dat kanaal en werkt hij het bericht bij telkens je ze aanpast.' })}

        <div class="rules-foot mt">
          ${I('shield', 14)}<span class="grow">${blocks.length} ${U.plural(blocks.length, 'blok', 'blokken')} · ${total} ${U.plural(total, 'regel', 'regels')}
          ${st.rulesTs ? ` · laatst aangepast ${U.ts(st.rulesTs)}${st.rulesBy ? ' door ' + U.esc(L.memberName(st.rulesBy)) : ''}` : ''}</span>
          ${canEdit ? `<button class="btn btn-sm btn-ghost" data-edit>${I('pencil', 13)}Bewerken</button>` : ''}
        </div>`;
    },
    mount(el) {
      C.mountDcChannel(el);
      el.addEventListener('click', e => { if (e.target.closest('[data-edit]')) editModal(); });
    }
  };
})(window.App);
