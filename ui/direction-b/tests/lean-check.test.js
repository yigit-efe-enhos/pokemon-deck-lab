// Browser checks for the Lean check presentation, against real workspace servers.
// Starts its own servers: the real checker, two deliberately wrong checkers, and a missing one.
// Usage: node ui/direction-b/tests/lean-check.test.js   (PLAYWRIGHT=/path/to/playwright if not installed locally)
// Needs: `make` and `cd lean && lake build opening-eval`.
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const { spawn, execSync } = require('child_process');
const PYTHON = execSync('command -v python3', { shell: '/bin/sh' }).toString().trim();
const net = require('net'), fs = require('fs'), os = require('os'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const RILEY = fs.readFileSync(path.join(ROOT, 'data/riley.txt'), 'utf8');
const OVERLAP = 'prob(riley, raw_seven, and(in_hand(budew), at_least(2, basic)), P).';
let fails = 0;
function check(name, ok, info) { console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : '  -> ' + JSON.stringify(info))); if (!ok) fails++; }

function freePort() { return new Promise(r => { const s = net.createServer().listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => r(p)); }); }); }
async function server(evaluator) {
  const port = await freePort(), env = Object.assign({}, process.env, { PORT: String(port) });
  if (evaluator === undefined) delete env.PDL_OPENING_EVAL; else env.PDL_OPENING_EVAL = evaluator;
  const proc = spawn('python3', [path.join(ROOT, 'ui/direction-b/server.py')], { cwd: ROOT, env, stdio: 'ignore' });
  const url = 'http://127.0.0.1:' + port + '/';
  for (let i = 0; i < 200; i++) { try { if ((await fetch(url + 'api/riley')).ok) break; } catch (e) {} await new Promise(r => setTimeout(r, 100)); }
  return { url, stop: () => proc.kill() };
}
function stub(dir, name, mutation, num, den) {
  const f = path.join(dir, name);
  fs.writeFileSync(f, `#!${PYTHON}\nimport json, sys\nrequest = json.load(sys.stdin)\n${mutation}\njson.dump({"protocol": 1, "request": request, "result": {"status": "ok", "num": "${num}", "den": "${den}"}}, sys.stdout)\n`);
  fs.chmodSync(f, 0o755); return f;
}

async function page(b, url, opts = {}) {
  const p = await b.newPage({ viewport: opts.viewport || { width: 1280, height: 900 }, reducedMotion: opts.reduced ? 'reduce' : 'no-preference', hasTouch: !!opts.touch });
  p.on('pageerror', e => { console.log('pageerror:', e.message); fails++; });
  await p.goto(url); await p.waitForSelector('#q', { state: 'attached' }); await p.waitForTimeout(300);
  if (opts.touch) await p.click('#tab-console');
  return p;
}
async function ask(p, q) {
  const n = await p.locator('.entry').count();
  await p.evaluate(q => { document.getElementById('q').value = q; }, q);
  await p.press('#q', 'Enter');
  await p.waitForFunction(n => document.querySelectorAll('.entry').length > n && document.querySelector('.entry:last-child .xq, .entry:last-child .err') && !document.querySelector('.entry:last-child .xq.intro'), n, { timeout: 90000 });
  await settle(p);
  return p.locator('.entry').last();
}
const settle = p => p.waitForFunction(() => !document.querySelector('.xq.intro') && !document.querySelector('.xq.flipping') && !document.querySelector('.xq-out.pending') && !document.querySelector('.lc-wait'), null, { timeout: 90000 });
const out = e => e.locator('.xq-out').innerText();
const state = e => e.locator('.lc-state').allInnerTexts();
async function openWhy(e, i = 0) { const b = e.locator('.lc-why').nth(i); await b.focus(); await b.press('Enter'); return b; }
const visiblePanels = e => e.evaluate(li => [...li.querySelectorAll('.lc-panel:not([hidden])')].map(x => x.innerText));

(async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lc-'));
  const real = await server(undefined);
  const lie = await server(stub(tmp, 'lie', '', 1, 2));
  const reorder = await server(stub(tmp, 'reorder', 'request["atoms"].reverse()', 43610, 292581));
  const missing = await server(path.join(tmp, 'nonexistent'));
  const b = await chromium.launch();
  try {
    // ---- agreement: quiet indication beside the exact probability, keyboard Why?
    let p = await page(b, real.url);
    let e = await ask(p, 'prob(riley, kept_seven, in_hand(budew), P).');
    check('agreement: indicator beside the exact value', await e.evaluate(li => { const l = li.querySelector('.xq-out .line'); return !!l.querySelector('.exact') && !!l.querySelector('.lc-state[data-status="agreement"]'); }), await out(e));
    check('agreement: quiet wording', (await state(e))[0].replace(/^\S\s*/, '') === 'Checked by Lean', await state(e));
    check('agreement: no alert, panel closed at first', (await e.locator('.lc-alert').count()) === 0 && (await visiblePanels(e)).length === 0);
    const why = await openWhy(e);
    check('Why? is a real button that reports expanded', (await why.getAttribute('aria-expanded')) === 'true' && (await why.evaluate(x => x.tagName)) === 'BUTTON');
    let [panel] = await visiblePanels(e);
    check('panel: what was checked in plain English', /How often your kept opening seven contain Budew/.test(panel), panel);
    check('panel: exact fraction and display rounding', panel.includes('80997/284381') && panel.includes('28.48% rounded for display'), panel);
    check('panel: Lean independently counted, same fraction', panel.includes('Lean independently counted the qualifying hands for the deck and conditions the engine supplied, and reached the same exact fraction'), panel);
    check('panel: technical detail one level deeper (collapsed)', (await e.locator('.lc-tech').evaluate(d => !d.open)) && !/observation|raw_seven|atLeast/.test(panel.split('Technical details')[0]), panel);
    await e.locator('.lc-tech summary').click();
    check('technical details show the request', /atLeast\(1, budew\)/.test(await e.locator('.lc-tech').innerText()), await e.locator('.lc-tech').innerText());
    await e.locator('.lc-why').focus(); await p.keyboard.press('Space');
    check('Space closes it again', (await visiblePanels(e)).length === 0 && (await why.getAttribute('aria-expanded')) === 'false');

    // ---- typed errors agree too
    e = await ask(p, 'prob(riley, draw(61), in_hand(budew), P).');
    await openWhy(e);
    check('oversized draw: Lean agrees it is undefined', (await state(e)).some(t => /Lean agrees/.test(t)) && /larger than the deck/.test((await visiblePanels(e))[0] || ''), { s: await state(e), p: await visiblePanels(e) });

    // ---- derived metric: the check sits on the inner probability, not on 392/885
    for (const q of ['metric(doubled, 2 * prob(raw_seven, in_hand(budew))), value(riley, doubled, V).', 'eval(riley, 2 * prob(raw_seven, in_hand(budew)), V).']) {
      e = await ask(p, q);
      const o = await out(e);
      check('derived: answer 392/885 has no indicator on its own line', o.includes('392/885') && (await e.evaluate(li => { const l = li.querySelector('.xq-out .line'); return l.querySelector('.exact').textContent.includes('392/885') && !l.querySelector('.lc-state'); })), o);
      check('derived: inner probability line carries the check', await e.evaluate(li => { const l = li.querySelector('.lc-line'); return !!l && /Inside this answer, the probability that your first seven cards contain Budew is 196\/885/.test(l.textContent) && !!l.querySelector('.lc-state[data-status="agreement"]'); }), o);
      await openWhy(e);
      const [dp] = await visiblePanels(e);
      check('derived: panel says only the inner part was checked', /checked this part only/.test(dp) && dp.includes('196/885') && !/392\/885/.test(dp.split('Technical details')[0]), dp);
    }

    // ---- several answers: each row's check is tied to that row
    e = await ask(p, 'basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P).');
    const marks = await e.locator('.xq-out td .lc-state').count();
    check('rows: one indicator per probability cell', marks === 6, marks);
    await openWhy(e, 4);   // the fifth row
    const rowPanel = (await visiblePanels(e))[0], rowAria = await e.locator('.lc-why').nth(4).getAttribute('aria-label');
    const rowCard = await e.locator('.xq-out tr').nth(5).locator('td').first().innerText();
    check('rows: the opened panel is the one for that row', rowPanel.includes(await e.locator('.xq-out tr').nth(5).locator('td').nth(1).locator('small').innerText()) && rowAria.includes(await e.locator('.xq-out tr').nth(5).locator('small').innerText()) && rowCard.length > 0, { rowPanel, rowAria });

    // ---- unsupported: ordinary result stays usable; status explained in details
    e = await ask(p, 'prob(riley, on_the_draw, in_play(budew), reach_basic(budew), P).');
    check('unsupported: result still shown', (await out(e)).includes('71.49%') && (await state(e)).some(t => /Not checked by Lean/.test(t)), await out(e));
    await openWhy(e);
    check('unsupported: explanation text', /different kind of question/.test((await visiblePanels(e))[0]), await visiblePanels(e));
    e = await ask(p, 'count(riley, supporter, N).');
    check('non-probability query: no Lean indication at all', (await e.locator('.lc-state').count()) === 0 && (await e.locator('.xq-en').innerText()).includes('is 11'), await e.locator('.xq-en').innerText());
    await p.close();

    // ---- touch
    p = await page(b, real.url, { viewport: { width: 360, height: 760 }, reduced: true, touch: true });
    e = await ask(p, 'prob(riley, kept_seven, in_hand(lillies_determination), P).');
    await e.locator('.lc-why').tap();
    const tp = (await visiblePanels(e))[0] || '';
    check('touch: Why? opens with the Lillie fixture', tp.includes('861883/2275048') && /Lillie’s Determination/.test(tp), tp);
    check('touch: target is large enough and nothing overflows', await e.evaluate(li => { const r = li.querySelector('.lc-why').getBoundingClientRect(); return r.height >= 32 && document.documentElement.scrollWidth <= window.innerWidth; }));
    await p.close();

    // ---- editing the query: the check follows the answer; nothing stale survives
    p = await page(b, real.url);
    e = await ask(p, 'prob(riley, kept_seven, in_hand(budew), P).');
    await openWhy(e);
    await p.evaluate(() => { window.__stale = []; window.__tick = setInterval(() => { document.querySelectorAll('.lc-panel:not([hidden]), .lc-state').forEach(n => { if (/80997\/284381|Budew/.test(n.innerText) && n.closest('.xq-out').classList.contains('pending')) window.__stale.push(n.innerText); }); }, 15); });
    await e.locator('.t[data-id="g0.2"]').hover(); await p.waitForTimeout(400);
    await e.locator('.xq-opt', { hasText: 'Dreepy' }).first().click();
    const wait = await e.locator('.lc-wait').count(), staleNow = await e.evaluate(li => li.querySelectorAll('.lc-state').length);
    check('edit: the old check clears at once', wait === 1 && staleNow === 0, { wait, staleNow });
    await settle(p);
    const after = (await visiblePanels(e))[0] || '';
    check('edit: the open Why? follows to the new answer', after.includes('292215/568762') && /contain Dreepy/.test(after) && !after.includes('80997/284381'), after);
    check('edit: the new indicator is agreement', (await state(e)).length === 1 && /Checked by Lean/.test((await state(e))[0]));
    check('edit: no stale check was ever visible while pending', (await p.evaluate(() => window.__stale)).length === 0, await p.evaluate(() => window.__stale));
    // rapid edits: Dreepy -> Budew -> Lillie's Determination, clicked without waiting
    await e.locator('.t[data-id="g0.2"]').hover(); await p.waitForTimeout(400);
    await e.locator('.xq-opt', { hasText: 'Budew' }).first().click();
    await e.locator('.t[data-id="g0.2"]').hover(); await p.waitForTimeout(350);
    await e.locator('.xq-opt', { hasText: 'Lillie’s Determination' }).first().click();
    await p.waitForTimeout(2500); await settle(p);
    const rapid = (await visiblePanels(e))[0] || '', q2 = await e.locator('.xq-code').innerText();
    check('rapid edits: only the newest answer is checked and shown', q2.includes('lillies_determination') && rapid.includes('861883/2275048') && !rapid.includes('292215/568762') && !rapid.includes('80997/284381') && (await state(e)).length === 1, { q2, rapid });
    // the same edit with Why? closed stays closed, and the check still follows
    await p.close();

    // ---- switching decks: old check cleared, new one computed for the other deck
    p = await page(b, real.url);
    const mine = RILEY.replace('2 Budew ASC 16', '1 Budew ASC 16').replace('3 Fire Energy MEE 10', '4 Fire Energy MEE 10');
    await p.evaluate(() => window.__lab.setView('mine')); await p.fill('#deck-name', 'mine'); await p.fill('#deck', mine); await p.waitForTimeout(1500);
    e = await ask(p, 'prob(mine, raw_seven, in_hand(budew), P).');
    check('deck: first deck checked (7/60)', (await out(e)).includes('7/60') && (await state(e)).some(t => /Checked by Lean/.test(t)), await out(e));
    await openWhy(e);
    await e.locator('.t[data-id="g0.0"]').hover(); await p.waitForTimeout(400);
    await e.locator('.xq-opt', { hasText: 'Riley' }).first().click();
    check('deck: switching clears the old check at once', (await e.locator('.lc-wait').count()) === 1 && (await e.locator('.lc-state').count()) === 0);
    await settle(p);
    const dp2 = (await visiblePanels(e))[0] || '';
    check('deck: the check now covers the other deck (196/885)', dp2.includes('196/885') && !dp2.includes('7/60'), dp2);
    await p.close();

    // ---- disagreement: the problem is visible and shows what differed
    p = await page(b, lie.url);
    e = await ask(p, OVERLAP);
    const al = await e.locator('.lc-alert').innerText();
    check('disagreement: visible alert without opening anything', await e.locator('.lc-alert').isVisible() && (await e.locator('.lc-alert').getAttribute('role')) === 'alert');
    check('disagreement: shows both results', al.includes('43610/292581') && al.includes('1/2') && /Engine/.test(al) && /Lean/.test(al), al);
    check('disagreement: indicator is not green, ordinary result still shown', (await state(e)).some(t => /Lean disagrees/.test(t)) && (await out(e)).includes('14.91%'), await out(e));
    await p.close();
    p = await page(b, reorder.url);
    e = await ask(p, OVERLAP);
    const al2 = await e.locator('.lc-alert').innerText();
    check('request mismatch: same fraction, still a disagreement', (await state(e)).some(t => /Lean disagrees/.test(t)) && !(await state(e)).some(t => /Checked by Lean/.test(t)), await state(e));
    check('request mismatch: says the fractions agree but the reading differs', /results agree, but the two sides did not read the question the same way/.test(al2), al2);
    check('request mismatch: shows the differing card-group order', /Card groups, in order/.test(al2) && /\["budew","basic"\]/.test(al2) && /\["basic","budew"\]/.test(al2), al2);
    await openWhy(e);
    await e.locator('.lc-panel:not([hidden]) .lc-tech summary').click();
    check('request mismatch: details include a replay request', /"printings"/.test(await e.locator('.lc-panel:not([hidden]) .lc-json').last().innerText()));
    await p.close();

    // ---- unavailable checker: ordinary result is fine, status explained
    p = await page(b, missing.url);
    e = await ask(p, OVERLAP);
    check('unavailable: result usable, no alert', (await out(e)).includes('14.91%') && (await e.locator('.lc-alert').count()) === 0 && (await state(e)).some(t => /Lean check unavailable/.test(t)), await out(e));
    await openWhy(e);
    check('unavailable: details say why', /has not been built/.test((await visiblePanels(e))[0]) && /exact and is shown as usual/.test((await visiblePanels(e))[0]), await visiblePanels(e));
    await p.close();
  } finally {
    await b.close(); [real, lie, reorder, missing].forEach(s => s.stop());
  }
  console.log(fails ? fails + ' FAILED' : 'ALL PASSED');
  process.exit(fails ? 1 : 0);
})();
