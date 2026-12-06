// Browser checks for the "Animate explanations" switch: device default, persistence, both modes,
// turning it off mid-introduction and back on. Starts its own server (real Lean checker).
// Usage: node ui/direction-b/tests/motion.test.js   (PLAYWRIGHT=/path/to/playwright if not installed locally)
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const { spawn } = require('child_process');
const net = require('net'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const Q = 'prob(riley, kept_seven, in_hand(budew), P).';
let fails = 0;
function check(name, ok, info) { console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : '  -> ' + JSON.stringify(info))); if (!ok) fails++; }
const freePort = () => new Promise(r => { const s = net.createServer().listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => r(p)); }); });
async function server() {
  const port = await freePort(), env = Object.assign({}, process.env, { PORT: String(port) }); delete env.PDL_OPENING_EVAL;
  const proc = spawn('python3', [path.join(ROOT, 'ui/direction-b/server.py')], { cwd: ROOT, env, stdio: 'ignore' });
  const url = 'http://127.0.0.1:' + port + '/';
  for (let i = 0; i < 200; i++) { try { if ((await fetch(url + 'api/stories')).ok) break; } catch (e) {} await new Promise(r => setTimeout(r, 100)); }
  return { url, stop: () => proc.kill() };
}
// Records every motion artifact the page ever produces, and what was on screen the instant the
// Lean check first appeared (that is "as soon as the engine responds").
const WATCH = () => {
  window.__saw = { intro: 0, flipping: 0, actors: 0, atCheck: [], owl: [], earlyStops: 0 };
  const note = n => {
    if (n.nodeType !== 1) return;
    if (n.matches('.xq-actors .g')) window.__saw.actors++;
    window.__saw.actors += n.querySelectorAll('.xq-actors .g').length;
    if (n.matches('.lc-state') || n.querySelector('.lc-state')) {
      const li = (n.closest && n.closest('.entry')) || n.querySelector('.entry') || n, root = li.querySelector && li.querySelector('.xq');
      window.__saw.atCheck.push({ intro: !!document.querySelector('.xq.intro'), hideSentence: !!(root && root.querySelector('.xq-en.hide-ph')), hiddenOut: li.classList ? li.classList.contains('hidden-out') : null, isStatic: !!(root && root.classList.contains('xq-static')) });
    }
  };
  addEventListener('DOMContentLoaded', () => new MutationObserver(ms => {
    for (const m of ms) {
      if (m.type === 'attributes' && m.target.classList.contains('xq')) { if (m.target.classList.contains('intro')) window.__saw.intro++; if (m.target.classList.contains('flipping')) window.__saw.flipping++; }
      if (m.type === 'attributes' && m.target.id === 'runner') {
        window.__saw.owl.push({ state: m.target.dataset.s, time: performance.now() });
      }
      m.addedNodes.forEach(note);
    }
    const active = document.querySelector('.entry.current :is(.xq.intro, .xq.flipping, .xq-collapsing)');
    if (active && document.getElementById('runner').dataset.s !== 'run') window.__saw.earlyStops++;
  }).observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: ['class', 'data-s'] }));
};
async function page(b, url, { reduced = false, touch = false, viewport, init } = {}) {
  const ctx = await b.newContext({ viewport: viewport || { width: 1280, height: 900 }, reducedMotion: reduced ? 'reduce' : 'no-preference', hasTouch: touch });
  await ctx.addInitScript(WATCH); if (init) await ctx.addInitScript(init);
  const p = await ctx.newPage();
  p.on('pageerror', e => { console.log('pageerror:', e.message); fails++; });
  await p.goto(url); await p.waitForSelector('#animate', { state: 'attached' }); await p.waitForTimeout(500);
  if (touch) await p.click('#tab-console');
  return p;
}
const saw = p => p.evaluate(() => window.__saw);
const motion = p => p.evaluate(() => window.__saw.intro + window.__saw.flipping + window.__saw.actors);
async function ask(p, q, n) {
  await p.evaluate(q => { document.getElementById('q').value = q; }, q); await p.press('#q', 'Enter');
  await p.waitForFunction(n => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= n, n, { timeout: 90000 });
}
const done = p => p.waitForFunction(() => !document.querySelector('.xq.intro') && !document.querySelector('.xq-collapsing') && !document.querySelector('.xq.flipping') && !document.querySelector('.xq-out.pending') && !document.querySelector('.lc-wait'), null, { timeout: 90000 });
const view = p => p.evaluate(() => { const li = [...document.querySelectorAll('.entry:not(.story-card)')].pop(), x = li.querySelector('.xq');
  const r = n => li.querySelector(n).getBoundingClientRect();
  return { query: li.querySelector('.xq-code').textContent, english: li.querySelector('.xq-en').textContent, exact: (li.querySelector('.xq-out .exact b') || {}).textContent, lean: [...li.querySelectorAll('.lc-state')].map(s => s.textContent.replace(/^\S\s*/, '')),
    midDisplay: getComputedStyle(li.querySelector('.xq-mid')).display, gap: Math.round(r('.xq-en').top - r('.xq-code').bottom), outOpacity: getComputedStyle(li.querySelector('.xq-out')).opacity,
    arrows: li.querySelectorAll('.xq-arrows path[d]').length, editable: li.querySelectorAll('.t.edt').length, swept: [...li.querySelectorAll('.t:not(.edt)')].map(t => t.style.getPropertyValue('--w')), actors: li.querySelectorAll('.xq-actors .g').length, introNow: !!x.classList.contains('intro'), staticNow: x.classList.contains('xq-static') }; });
const sw = p => p.getByRole('switch', { name: 'Animate explanations' });
const stored = p => p.evaluate(() => localStorage.getItem('dl.animate'));

(async () => {
  const srv = await server(), b = await chromium.launch();
  try {
    // ---- device default on a first visit
    let p = await page(b, srv.url, { reduced: true });
    check('switch is a labelled, real switch', await sw(p).isVisible() && (await sw(p).evaluate(e => e.tagName + ':' + e.type)) === 'INPUT:checkbox');
    check('first visit, device prefers reduced motion: off', !(await sw(p).isChecked()) && (await stored(p)) === null);
    check('page is told motion is off', (await p.evaluate(() => document.documentElement.dataset.motion)) === 'off');
    await p.context().close();
    p = await page(b, srv.url);
    check('first visit, no preference: on', (await sw(p).isChecked()) && (await stored(p)) === null);
    // follows the device until the player chooses
    await p.emulateMedia({ reducedMotion: 'reduce' }); await p.waitForTimeout(200);
    check('before a choice it follows the device live', !(await sw(p).isChecked()) && (await stored(p)) === null);
    await p.emulateMedia({ reducedMotion: 'no-preference' }); await p.waitForTimeout(200);
    await sw(p).uncheck(); await p.waitForTimeout(100);
    check('choosing stores the choice', (await stored(p)) === '0' && !(await sw(p).isChecked()));
    await p.emulateMedia({ reducedMotion: 'reduce' }); await p.waitForTimeout(150); await p.emulateMedia({ reducedMotion: 'no-preference' }); await p.waitForTimeout(150);
    check('after a choice the device no longer decides', !(await sw(p).isChecked()) && (await stored(p)) === '0');
    await p.context().close();
    // an earlier "Reduce motion" tick counts as a choice
    p = await page(b, srv.url, { init: () => { try { localStorage.setItem('dl.reduce', '1'); } catch (e) {} } });
    check('an earlier Reduce motion tick is honoured', !(await sw(p).isChecked()));
    await p.context().close();

    // ---- animation off: everything at once, own queries first
    p = await page(b, srv.url, { reduced: true });
    await ask(p, Q, 1);
    let s = await saw(p), v = await view(p);
    check('off: no intro, no flip, no glyph actors, ever', (await motion(p)) === 0, s);
    check('off: at the moment the check appeared everything was final', s.atCheck.length >= 1 && s.atCheck.every(c => !c.intro && !c.hideSentence && !c.hiddenOut && c.isStatic), s.atCheck);
    check('off: query, final sentence, result and Lean check', v.query === Q && v.english === 'With Riley’s deck, the probability that my kept opening hand contains Budew is 28.48%.' && v.exact === '80997/284381' && v.lean[0] === 'Checked by Lean', v);
    check('off: no intermediate row, no reserved gap', v.midDisplay === 'none' && v.gap < 90 && v.outOpacity === '1', v);
    check('off: no highlight sweep on plain terms; arrows only for editable ones', v.swept.every(w => w === '0') && v.arrows === v.editable && v.editable === 3, v);
    // editable terms still work: hover, then keyboard
    const e = () => p.locator('.entry:not(.story-card)').last();
    await e().locator('.t.r-event.edt').hover(); await p.waitForTimeout(420);
    check('off: hover opens the choices', await e().locator('.xq-menu').isVisible());
    const dreepy = e().locator('.xq-opt', { hasText: 'Dreepy' }).first(), bb = await dreepy.boundingBox();
    await p.mouse.move(bb.x + bb.width / 2, bb.y + bb.height / 2, { steps: 8 }); await p.waitForTimeout(300);
    check('off: browsing changes nothing', (await view(p)).exact === '80997/284381');
    await dreepy.click(); await done(p); v = await view(p);
    check('off: selecting updates query, sentence, result and check together', v.query.includes('dreepy') && v.english.endsWith('contains Dreepy is 51.38%.') && v.exact === '292215/568762' && v.lean[0] === 'Checked by Lean', v);
    // B: the menu opens on focus with the current option highlighted, so one ArrowDown is one step
    await e().locator('.t.r-obs.edt').focus(); await p.waitForSelector('.xq-opt.active'); await p.keyboard.press('ArrowDown'); await p.keyboard.press('Enter'); await p.waitForFunction(() => /raw_seven/.test(document.querySelector('.entry.current .xq-code').textContent)); await done(p); v = await view(p);
    check('off: keyboard selection works', v.query.includes('raw_seven') && v.exact === '38962/97527', v);
    check('off: edits never animated either', (await motion(p)) === 0, await saw(p));
    // story question and a deck switch
    // B: the moments live behind the header link once you are working
    if (!(await p.locator('.moment').first().isVisible())) await p.locator('#moments-btn').click(); await p.locator('.moment').first().click(); await p.locator('.story-run').click();
    await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length === 2, null, { timeout: 60000 }); await done(p);
    v = await view(p);
    check('off: a story question appears at once, checked', v.english.startsWith('With Andrew’s NAIC list') && v.exact === '682689/4338220' && v.lean[0] === 'Checked by Lean' && v.midDisplay === 'none', v);
    await e().locator('.t.r-deck.edt').hover(); await p.waitForTimeout(420); await e().locator('.xq-opt', { hasText: 'Andrew’s Worlds list' }).first().click(); await done(p); v = await view(p);
    check('off: a deck switch updates at once', v.exact === '80997/284381' && v.lean[0] === 'Checked by Lean', v);
    check('off: nothing in the story flow was animated', (await motion(p)) === 0, await saw(p));
    await p.context().close();
    // touch
    p = await page(b, srv.url, { reduced: true, touch: true, viewport: { width: 390, height: 800 } });
    await ask(p, Q, 1); v = await view(p);
    check('off, phone: final state at once with no gap', v.midDisplay === 'none' && v.lean[0] === 'Checked by Lean' && (await motion(p)) === 0, v);
    await p.locator('.entry:not(.story-card)').last().locator('.t.r-event.edt').tap(); await p.waitForTimeout(200);
    check('off, phone: tap opens the choices', await p.locator('.xq-menu').last().isVisible());
    await p.locator('.xq-opt', { hasText: 'Dreepy' }).first().tap(); await done(p);
    check('off, phone: tap selects', (await view(p)).exact === '292215/568762');
    await p.context().close();

    // ---- on: the introduction plays; turning it off mid-way settles at once
    p = await page(b, srv.url);
    const firstReply = p.waitForResponse(r => r.url().endsWith('/api/explain'));
    await ask(p, Q, 1);
    const fastReply = await (await firstReply).json();
    check('on: the introduction plays', (await saw(p)).intro >= 1);
    await done(p);
    v = await view(p); check('on: ends in the same final state, and the sentence follows the query (no reserved intro row left)', v.english.endsWith('28.48%.') && v.lean[0] === 'Checked by Lean' && v.gap <= 40, v);
    const owlIdle = () => p.waitForSelector('#runner[data-s="idle"]', { state: 'attached' });
    await owlIdle();
    s = await saw(p);
    check('keyboard submit: owl runs throughout intro, sentence cleanup and row collapse', s.earlyStops === 0 && s.owl.some(o => o.state === 'settle'), s.owl);

    // A repeat already shown in this chat skips v5. Replay the successful engine
    // reply instantly to exercise the minimum independently of engine speed.
    const beforeFast = await motion(p);
    await p.route('**/api/explain', route => route.fulfill({ json: fastReply }), { times: 1 });
    await p.fill('#q', Q);
    await p.click('#run');
    await p.waitForSelector('.entry.current .exact');
    check('Run button: a fast answer is displayed while its owl is still running', await p.locator('#runner').getAttribute('data-s') === 'run' && !(await p.locator('#run').isDisabled()));
    await owlIdle();
    const cycle = (await saw(p)).owl.slice(-3);
    check('fast success skips v5 and gives the owl at least 1.2 seconds before settling',
      await motion(p) === beforeFast && cycle.length === 3 && cycle[0].state === 'run' && cycle[1].state === 'settle' && cycle[1].time - cycle[0].time >= 1150, cycle);

    const choice = p.locator('.entry.current .t.r-event.edt');
    await choice.hover();
    await p.locator('.entry.current .xq-opt', { hasText: 'Dreepy' }).first().click();
    await p.waitForSelector('.entry.current .xq.flipping');
    check('edited query: owl runs through the answer handoff', await p.locator('#runner').getAttribute('data-s') === 'run');
    await done(p); await owlIdle();
    check('edited query: answer is updated and the owl settles after the last frame',
      (await view(p)).exact === '292215/568762' && (await saw(p)).earlyStops === 0);
    const beforeRefusedEdit = await motion(p);
    let refuse;
    const refusal = new Promise(resolve => { refuse = resolve; });
    await p.route('**/api/explain', async route => {
      await refusal;
      const { query } = route.request().postDataJSON(), start = query.indexOf('dreepy');
      const message = 'Budew is no longer available for this edit.';
      await route.fulfill({ json: { ok: false, stage: 'edit', query, message,
        diagnostic: { message, spans: [{ start, end: start + 'dreepy'.length }] } } });
    }, { times: 1 });
    await choice.hover();
    await p.locator('.entry.current .xq-opt', { hasText: 'Budew' }).first().click();
    await p.waitForSelector('.entry.current .query-pending');
    await p.fill('#q', 'new draft');
    refuse();
    await p.waitForSelector('.entry.current.failed .err');
    check('failed edit: the attempted query never animates and the owl stops on error',
      await motion(p) === beforeRefusedEdit && await p.locator('#runner').getAttribute('data-s') === 'idle' &&
      (await p.locator('.entry.current .q .diagnostic-source').allTextContents()).join('') === 'budew');
    check('failed edit: a newer draft survives', await p.inputValue('#q') === 'new draft');
    let release;
    const hold = new Promise(resolve => { release = resolve; });
    await p.route('**/api/explain', async route => {
      const response = await route.fetch();
      await hold;
      await route.fulfill({ response });
    }, { times: 1 });
    const raw = 'prob(riley, raw_seven, in_hand(budew), P).';
    const unfinished = '  prob(riley, raw_seven,\n    in_hand(';
    await p.fill('#q', raw); await p.press('#q', 'Enter');
    await p.waitForSelector('.query-pending[role=status]');
    check('in-flight: the request has accessible pending status and Run is disabled', await p.locator('#run').isDisabled() && await p.locator('#prompt-form').getAttribute('data-pending') === 'true');
    await p.fill('#q', unfinished);
    release();
    await p.waitForSelector('.xq.intro');
    v = await view(p);
    check('on: the exact answer is visible immediately while v5 is explaining', v.introNow && v.outOpacity === '1' && v.exact === '196/885');
    check('answered: the pending state clears and typing during the request survives', !(await p.locator('#run').isDisabled()) &&
      await p.locator('.query-pending').count() === 0 && await p.inputValue('#q') === unfinished);
    await sw(p).uncheck();
    await p.waitForFunction(() => !document.querySelector('.xq.intro'), null, { timeout: 500 });
    v = await view(p);
    check('turning motion off also releases the owl immediately', await p.locator('#runner').getAttribute('data-s') === 'idle');
    check('turning it off mid-introduction settles at once', !v.introNow && v.actors === 0 && v.english === 'With Riley’s deck, the probability that my first seven cards contain Budew is 22.15%.' && v.exact === '196/885' && v.lean[0] === 'Checked by Lean' && v.outOpacity === '1' && v.midDisplay === 'none', v);
    check('and the terms are interactive straight away', await (async () => { await p.locator('.entry:not(.story-card)').last().locator('.t.r-event.edt').hover(); await p.waitForTimeout(420); return p.locator('.xq-menu').last().isVisible(); })());
    await p.reload(); await p.waitForSelector('.entry:last-child .xq-out');
    check('the unfinished multiline query restores exactly after reload', await p.inputValue('#q') === unfinished);
    const earlier = p.locator('.entry').first();
    await earlier.locator('.row-sum').click();
    await earlier.getByRole('button', { name: 'Edit and rerun' }).click();
    check('an earlier answer loads its own DSL into the editable field', await p.inputValue('#q') === Q && await p.locator('#q').evaluate(el => el === document.activeElement));
    check('the choice was remembered', (await stored(p)) === '0');
    // back on: the next query animates, even one that was animated before
    const before = (await saw(p)).intro;
    await sw(p).check(); check('turning it on stores the choice', (await stored(p)) === '1');
    await ask(p, Q, 4); await p.waitForTimeout(300);
    check('turned back on: the next query animates (a repeat too)', (await saw(p)).intro > before && await p.evaluate(() => !!document.querySelector('.xq.intro')));
    await done(p); v = await view(p); check('and still ends final and checked', v.exact === '80997/284381' && v.lean[0] === 'Checked by Lean' && v.gap <= 40, v);   // B: the settled sentence follows the query (the old check wanted the reserved intro row, the bug this round fixed)
    // Submit an engine error while the owl is still settling. An error never
    // gets the successful minimum or creates a stage, even with motion enabled.
    const priorMotion = await motion(p);
    const bad = 'prob(riley, raw_seven, in_hand(duraldon), P).';
    await p.fill('#q', bad);
    await p.press('#q', 'Enter');
    await p.waitForSelector('.entry.current.failed .err');
    check('failed query: immediate idle, with no intro, arrows, glyphs or English row',
      await p.locator('#runner').getAttribute('data-s') === 'idle' && await motion(p) === priorMotion &&
      await p.locator('.entry.current .xq').count() === 0 && await p.locator('.entry.current .diagnostic-source').count() > 0);
    check('failed query: edit and retry from the composer', await p.inputValue('#q') === bad && !(await p.locator('#q').isDisabled()));
    await p.context().close();

    // ---- persistence across reloads, both ways, overriding the device
    p = await page(b, srv.url);
    await sw(p).uncheck(); await p.reload(); await p.waitForSelector('#animate', { state: 'attached' }); await p.waitForTimeout(400);
    check('off survives a reload (device says animate)', !(await sw(p).isChecked()) && (await p.evaluate(() => document.documentElement.dataset.motion)) === 'off');
    await ask(p, Q, 1); check('and the reloaded page really does not animate', (await motion(p)) === 0, await saw(p));
    await p.context().close();
    p = await page(b, srv.url, { reduced: true });
    await sw(p).check(); await p.reload(); await p.waitForSelector('#animate', { state: 'attached' }); await p.waitForTimeout(400);
    check('on survives a reload (device says reduce)', (await sw(p).isChecked()) && (await p.evaluate(() => document.documentElement.dataset.motion)) === 'on');
    await ask(p, Q, 1); check('and it animates despite the device default', (await saw(p)).intro >= 1);
    await p.context().close();

    // ---- keyboard
    p = await page(b, srv.url);
    await sw(p).focus(); await p.keyboard.press('Space');
    check('Space toggles the switch from the keyboard', !(await sw(p).isChecked()) && (await stored(p)) === '0');
    check('focus is visible on the switch', await p.evaluate(() => { const ui = document.querySelector('.sw-ui'); return getComputedStyle(ui).outlineStyle !== 'none'; }));
    await p.context().close();
  } finally { await b.close(); srv.stop(); }
  console.log(fails ? fails + ' FAILED' : 'ALL PASSED');
  process.exit(fails ? 1 : 0);
})();
