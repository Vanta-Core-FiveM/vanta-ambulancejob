// vanta-ambulancejob page: the down / dead / respawn screen and the list menus.
(() => {
    const $ = (s) => document.querySelector(s);
    const esc = (t) => String(t ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const IN_GAME = typeof window.GetParentResourceName === 'function';
    const post = (event, data) =>
        IN_GAME
            ? fetch(`https://${GetParentResourceName()}/${event}`, { method: 'POST', body: JSON.stringify(data || {}) }).catch(() => {})
            : console.log('[preview]', event, data);

    const clock = (s) => `${Math.floor(s / 60)}:${String(Math.max(0, Math.floor(s % 60))).padStart(2, '0')}`;
    const money = (n) => '$' + Math.round(n).toLocaleString('en-US');
    const key = (k) => `<kbd class="amb-key">${esc(k)}</kbd>`;

    // ── death screen ──
    function death(d) {
        const el = $('#death');
        el.classList.toggle('is-hidden', !d.show);
        if (!d.show) return;
        let title, line, hint = '', bar = '';
        if (d.state === 'down') {
            title = "You're down";
            line = `Bleeding out in <strong>${clock(d.seconds)}</strong>`;
            hint = d.called
                ? `<span class="amb-hint is-ok">${icon('check')}Help has been called</span>`
                : d.canCall
                    ? `<span class="amb-hint">${key('G')} Call for help</span>`
                    : `<span class="amb-hint is-muted">You can call for help in ${clock(Math.max(0, d.seconds - (d.minimumRevive ?? 0)))}</span>`;
        } else if (d.state === 'dead') {
            title = "You're dead";
            line = `You can respawn in <strong>${clock(d.seconds)}</strong>`;
        } else {
            title = "You're dead";
            const needed = d.holdNeeded || 3;
            line = `Hold ${key('E')} to respawn at the hospital`;
            hint = `<span class="amb-hint is-muted">Bill: ${money(d.cost || 0)}</span>`;
            bar = `<div class="v-meter amb-hold"><span style="width:${Math.min(100, ((d.hold || 0) / needed) * 100)}%"></span></div>`;
        }
        el.innerHTML = `
            <div class="v-panel amb-death__card ${d.state === 'down' ? 'is-down' : 'is-dead'}">
                <div class="amb-death__icon">${icon('heart')}</div>
                <h2>${esc(title)}</h2>
                <p>${line}</p>
                ${bar}
                ${hint}
            </div>`;
    }

    // ── list menu ──
    let menuItems = [];
    function menu(d) {
        const el = $('#menu');
        el.classList.toggle('is-hidden', !d.show);
        if (!d.show) return;
        menuItems = d.items || [];
        el.innerHTML = `
            <div class="v-panel amb-menu__card">
                <header class="amb-menu__head"><h3>${esc(d.title)}</h3><button type="button" class="amb-menu__close" data-close title="Close">${icon('x')}</button></header>
                <div class="amb-menu__list">
                    ${menuItems.map((item, i) => `
                        <button type="button" class="amb-menu__item" data-index="${i + 1}">
                            <strong>${esc(item.label)}</strong>${item.sub ? `<small>${esc(item.sub)}</small>` : ''}
                        </button>`).join('') || '<p class="amb-menu__empty">Nothing here</p>'}
                </div>
            </div>`;
    }

    $('#menu').addEventListener('click', (e) => {
        if (e.target.closest('[data-close]')) return post('menuClose');
        const item = e.target.closest('[data-index]');
        if (item) post('menuSelect', { index: Number(item.dataset.index) });
    });
    window.addEventListener('keydown', (e) => {
        if (e.key === 'Escape' && !$('#menu').classList.contains('is-hidden')) post('menuClose');
    });

    const handlers = { death, menu };
    window.addEventListener('message', (e) => {
        const d = e.data || {};
        if (handlers[d.action]) handlers[d.action](d.data || {});
    });

    // Outside the game: sample screens to check the layout (?down, ?dead, ?respawn, ?menu)
    if (!IN_GAME) {
        document.body.style.background = 'linear-gradient(180deg, #4b5563, #1f2937)';
        const q = location.search.slice(1) || 'down';
        if (q === 'down') death({ show: true, state: 'down', seconds: 287, canCall: true, called: false });
        if (q === 'dead') death({ show: true, state: 'dead', seconds: 214 });
        if (q === 'respawn') death({ show: true, state: 'respawn', hold: 2, holdNeeded: 3, cost: 2000 });
        if (q === 'menu') menu({ show: true, title: 'Ambulance Vehicles', items: [{ label: 'Ambulance', sub: 'ambulance' }, { label: 'Fire Rescue', sub: 'firetruk' }] });
    }

    // Accent colour from vanta-core
    if (IN_GAME) {
        fetch(`https://${GetParentResourceName()}/vantaAccent`, { method: 'POST', body: '{}' })
            .then((r) => r.json())
            .then((d) => {
                if (d && typeof d.accent === 'string' && /^#[0-9a-f]{3,8}$/i.test(d.accent)) {
                    document.documentElement.style.setProperty('--v-accent', d.accent);
                }
            })
            .catch(() => {});
    }
})();
