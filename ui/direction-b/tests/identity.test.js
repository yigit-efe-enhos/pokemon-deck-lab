// Deck identity and result labels, through the running browser (needs a running server and Playwright).
// Usage: node ui/direction-b/tests/identity.test.js [baseURL]
//   PLAYWRIGHT=/path/to/playwright-core  CHROME=/path/to/chrome  if Playwright's own browser is not installed.
// The Lean comparison is optional here: nothing below depends on a Lean binary being present.
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const URL = process.argv[2] || 'http://127.0.0.1:4733/';
let fails = 0;
function check(name, ok, info) { console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : '  -> ' + JSON.stringify(info))); if (!ok) fails++; }
const gcd = (a, b) => (b === 0n ? a : gcd(b, a % b));
const choose = (n, k) => { let r = 1n; for (let i = 1n; i <= BigInt(k); i++) r = r * (BigInt(n) - i + 1n) / i; return r; };
// independent oracle: P(at least one of `a` copies in a raw seven of 60), reduced
function rawAtLeastOne(a) { const num = choose(60, 7) - choose(60 - a, 7), den = choose(60, 7), g = gcd(num, den); return (num / g) + '/' + (den / g); }

async function fresh(b, opts = {}) {
  const p = await b.newPage({ viewport: opts.viewport || { width: 1440, height: 1000 } });
  p.on('pageerror', e => { console.log('pageerror:', e.message); fails++; });
  await p.goto(URL); await p.evaluate(() => localStorage.clear()); await p.reload();
  await p.waitForSelector('#q', { state: 'attached' }); await p.waitForTimeout(600);
  return p;
}
async function useMine(p, name, text) {
  await p.evaluate(() => window.__lab.setView('mine')); await p.fill('#deck-name', name); await p.fill('#deck', text);
  await p.waitForFunction(() => !/Checking the list/.test(document.getElementById('issues').textContent), null, { timeout: 30000 }); await p.waitForTimeout(200);
}
async function waitIdle(p, n) {
  await p.waitForFunction(n => document.querySelectorAll('.entry').length >= n && !document.querySelector('.entry:last-child .pending, .entry:last-child .xq-out.pending'), n, { timeout: 60000 });
  await p.waitForTimeout(300);
}
async function ask(p, q) {
  const n = await p.locator('.entry').count();
  await p.click('#q'); await p.fill('#q', q); await p.press('#q', 'Enter'); await waitIdle(p, n + 1);
  return p.locator('.entry').last();
}
const info = e => e.evaluate(li => {
  const out = li.querySelector('.xq-out');
  return { text: out ? out.innerText : li.innerText, exact: [...li.querySelectorAll('.exact b')].map(x => x.textContent), tags: [...li.querySelectorAll('.onwhich')].map(x => x.textContent),
           chip: (li.querySelector('.chip') || {}).textContent || null, diag: (li.querySelector('.diag, .err') || {}).textContent || '',
           rnote: (li.querySelector('.rnote') || {}).textContent || '', pnote: (li.querySelector('.pnote') || {}).textContent || '' };
});
async function appendRow(p, row) {
  await p.evaluate(() => { const d = document.getElementById('deck'); d.focus(); d.setSelectionRange(d.value.length, d.value.length); });
  await p.keyboard.type('\n' + row);
}
const entryBind = (p, i) => p.evaluate(i => { const es = window.__lab.state().entries.filter(e => e.bind); const e = i < 0 ? es[es.length + i] : es[i]; return e ? { name: e.bind.name, text: e.bind.text } : null; }, i);

(async () => {
  const b = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : {});
  const stories = await (await fetch(URL + 'api/stories')).json();
  const deck = id => stories.decks.find(d => d.id === id);
  const diego = deck('diego_worlds').text;

  // 1. the reported failure: an invalid row appended after a good run
  let p = await fresh(b);
  await useMine(p, 'mine', diego);
  let e = await ask(p, 'prob(mine, kept_seven, in_hand(abra), P).');
  let s = await info(e);
  check('1a first run answers on the pasted list', s.exact[0] === '17710/35879' && /list r1/.test(s.tags.join(' ')), s);
  await appendRow(p, 'recheck damage');
  await p.waitForFunction(() => /cannot read this row/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });
  check('1b the editor reports the row', /Row \d+cannot read this row/.test(await p.textContent('#issues')) && /recheck damage/.test(await p.textContent('#issues')), await p.textContent('#issues'));
  const before = await p.locator('.entry').count();
  await p.click('#run'); await waitIdle(p, before + 1);
  s = await info(p.locator('.entry').last());
  check('1c Run no longer returns the old answer', !s.exact.length && s.chip === null && await p.locator('.entry').last().locator('.xq-out .err').count() === 1 && /Row \d+ \(`recheck damage`\)/.test(s.diag) && /could not be used/.test(s.diag), s);
  const b2 = await entryBind(p, -1);
  check('1d the run was sent the current raw text', b2 && b2.text.endsWith('recheck damage') && b2.name === 'mine', b2 && b2.text.slice(-30));
  await p.click('#q'); await p.keyboard.press('Control+Enter'); await waitIdle(p, before + 2);
  s = await info(p.locator('.entry').last());
  check('1e Ctrl+Enter no longer returns the old answer', !s.exact.length && /Row \d+ .*recheck damage.*cannot read/i.test(s.diag), s);
  s = await info(p.locator('.entry').nth(0));
  check('1f the earlier answer is untouched and still bound to r1', s.exact[0] === '17710/35879' && /list r1/.test(s.tags.join(' ')), s);

  // 2. an explicitly selected example deck works while the personal draft is invalid
  await p.evaluate(() => window.__lab.setView('diego_worlds'));
  const n2 = await p.locator('.entry').count();
  e = await ask(p, 'prob(diego_worlds, kept_seven, in_hand(abra), P).');
  s = await info(e);
  check('2 example deck answers while the draft is invalid', s.exact[0] === '17710/35879' && /Diego/.test(s.tags.join(' ')) && !s.diag, s);

  // 3. fixing the row and rerunning uses the fixed text; two revisions with the same number stay two revisions
  await p.evaluate(() => window.__lab.setView('mine'));
  await p.fill('#deck', diego);
  await p.waitForFunction(() => /All rows read/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });
  e = await ask(p, 'prob(mine, kept_seven, in_hand(abra), P).');
  s = await info(e);
  check('3a the repaired text is the same revision as the first (identical text)', s.exact[0] === '17710/35879' && /list r1/.test(s.tags.join(' ')), s);
  // swap one Basic Energy for another: same Abra odds, different text
  const swapped = diego.replace(/^1 Psychic Energy MEE 13$/m, '1 Darkness Energy MEE 15');
  check('3 setup: the swap changed the text', swapped !== diego);
  await p.fill('#deck', swapped);
  await p.waitForFunction(() => !/Checking the list/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });
  e = await ask(p, 'prob(mine, kept_seven, in_hand(abra), P).');
  s = await info(e);
  check('3b second revision is a new revision with the same number', s.exact[0] === '17710/35879' && /list r2/.test(s.tags.join(' ')) && s.chip === 'r2', s);
  const binds = [await entryBind(p, 0), await entryBind(p, -1)];
  check('3c each entry keeps the text of its own revision', binds[0] && binds[1] && binds[0].text !== binds[1].text, binds.map(x => x && x.text.length));
  check('3c2 two revisions, one number', binds[0].text === diego && binds[1].text === swapped);
  // their Lean/Why panels name their own revision (when a panel exists)
  const whyTexts = await p.$$eval('.entry', es => es.filter(li => li.querySelector('.exact')).map(li => li.querySelector('.xq-out').innerText));
  check('3d the answers name list r1 and list r2', whyTexts.some(t => /list r1/.test(t)) && whyTexts.some(t => /list r2/.test(t)), whyTexts.map(t => t.slice(-90)));
  const first = p.locator('.entry').first();
  // Each question keeps the counting inputs for the revision that produced its answer.
  for (const en of [first, e]) {
    if (await en.locator('.row-sum').isVisible()) await en.locator('.row-sum').click();
    const w = en.locator('.lc-why').first(); if ((await w.getAttribute('aria-expanded')) !== 'true') await w.click();
    await en.getByText('Source deck text', { exact: true }).click();
    await en.getByText('Resolved counting inputs', { exact: true }).click();
  }
  const inputs = await Promise.all([first, e].map(en => en.locator('.lc-counting .deck-input').textContent()));
  const resolved = await Promise.all([first, e].map(en => en.locator('.lc-counting .resolved-input').textContent()));
  check('3e both counting panels show their exact deck text while the editor is on r2', inputs[0] === diego && inputs[1] === swapped && await p.inputValue('#deck') === swapped);
  const counts = await Promise.all([first, e].map(en => en.locator('.lc-counting .expr').textContent()));
  check('3f both panels show the resolved printings and matching hand count', !resolved[0].includes('mee_15') && resolved[1].includes('mee_15 ×1') &&
    counts.every(t => {
      const matches = /\n= ([\d,]+) \/ ([\d,]+)/.exec(t);
      return matches && BigInt(matches[1].replace(/,/g,'')) * 35879n === BigInt(matches[2].replace(/,/g,'')) * 17710n;
    }), counts);
  await p.close();

  // 4. two example decks in one question: each panel names its own deck
  p = await fresh(b);
  e = await ask(p, 'prob(diego_worlds, raw_seven, in_hand(budew), D), prob(andrew_worlds, raw_seven, in_hand(budew), A).');
  for (const h of await e.locator('.lc-why').all()) await h.click();
  await p.waitForTimeout(500);
  s = await info(e);
  const panels = await e.locator('.lc-panel').allInnerTexts();
  check('4a each answer is labeled with its own deck', s.tags.length === 2 && /Diego/.test(s.tags[0]) && /Andrew/.test(s.tags[1]), s.tags);
  if (panels.length) check('4b each Lean panel names its own deck', panels.length === 2 && /Diego/.test(panels[0]) && !/Andrew/.test(panels[0]) && /Andrew/.test(panels[1]) && !/Diego/.test(panels[1]), panels.map(t => t.slice(0, 160)));
  else console.log('SKIP 4b (no Lean checker on this server)');
  check('4c the footer names both decks', /Diego.*and.*Andrew/.test(s.text), s.text.slice(-120));
  for (const button of await e.locator('.lc-why').all()) if ((await button.getAttribute('aria-expanded')) !== 'true') await button.click();      // B: the counting is inside each value's own Why? panel
  for (const detail of await e.getByText('Resolved counting inputs', { exact: true }).all()) await detail.click();
  const both = await e.locator('.lc-counting').allInnerTexts();
  check('4d each counting panel uses its own deck and selector flags', both.length === 2 &&
    /Diego/.test(both[0]) && !/asc_16/.test(both[0]) && /Andrew/.test(both[1]) && /asc_16 ×2  1/.test(both[1]), both.map(t => t.slice(0, 190)));
  await p.close();

  // 5. Riley is a visible fallback, and not a silent one
  p = await fresh(b);
  await useMine(p, 'mine', diego + 'recheck damage');
  await p.click('#ex-open'); await p.waitForSelector('.pk-insert', { state: 'visible', timeout: 10000 });
  const note = await p.textContent('.pk-note, #pk-note, [class*=note]');
  await p.click('.pk-insert');
  const ctxNote = await p.textContent('#example-deck-warning');
  check('5a the composer warning says why Riley stands in', /Riley/.test(ctxNote) && /isn.t ready|not ready|read|rows|fix/i.test(ctxNote), ctxNote);
  const nf = await p.locator('.entry').count();
  await p.press('#q', 'Enter'); await waitIdle(p, nf + 1);
  s = await info(p.locator('.entry').last());
  check('5b the answer carries the fallback beside it', /Answered on Riley.s deck, not yours/.test(s.text), s.text);
  await p.close();

  // 6. a seeded simulation is an estimate with an interval, everywhere
  p = await fresh(b);
  e = await ask(p, 'simulate(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, 600, 7).');
  s = await info(e);
  check('6a the summary gives the estimate, trials and uncertainty', /estimate/i.test(s.text) && /600 trials/.test(s.text) && /95% Wilson interval/.test(s.text), s.text);
  await e.locator('.full-report > summary').click();
  check('6a the expanded report retains the seed', /600 trials, seed 7/.test(await e.innerText()));
  const rows = await e.locator('.est-t tr').allInnerTexts();
  check('6b every measure has an interval', rows.length > 3 && rows.slice(1).every(r => /\[[\d.]+%, [\d.]+%\]/.test(r)), rows);
  check('6c nowhere calls it exact', !/exact, from the engine/.test(s.text), s.text.slice(-200));
  e = await ask(p, 'simulate_compare(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, dragapult_recon_unused, 600, 7).');
  await e.locator('.full-report > summary').click();
  const rows2 = await e.locator('.est-t tr').allInnerTexts();
  check('6d the paired difference shows both endpoints', rows2.some(r => /A − B/.test(r) && /\[-?[\d.]+, -?[\d.]+\] points/.test(r)), rows2.slice(-3));
  await p.close();

  // 7. an accepted typo is shown, and the pasted text is kept
  p = await fresh(b);
  const rileyText = deck('riley').text.replace(/^2 Budew ASC 16/m, '2 Budeq ASC 16');
  await useMine(p, 'mine', rileyText);
  check('7a B: the typo is a squiggle under the word, with no row fill or gutter mark', (await p.locator('.squig').count()) === 1 && (await p.locator('#gutter .note, #bands .note').count()) === 0, await p.textContent('#issues'));
  check('7b the pasted text is unchanged', (await p.inputValue('#deck')) === rileyText);
  e = await ask(p, 'prob(mine, kept_seven, in_hand(budew), P).');
  s = await info(e);
  check('7c the answer says the engine used Budew', /Budeq/.test(s.rnote) && /used Budew/.test(s.rnote) && /text is unchanged/.test(s.rnote), s.rnote);
  check('7d the answer is for Budew (two copies)', s.exact[0] === '80997/284381', s.exact);
  check('7e the pasted text is still unchanged', (await p.inputValue('#deck')) === rileyText);
  const corrections = await p.locator('#issues .deck-correction, .entry .deck-correction').evaluateAll(ns => ns.map(n => [n.dataset.original, n.dataset.resolved, n.dataset.printing, n.dataset.row]));
  check('7f B: the answer still exposes original and resolved text for the correction', corrections.length === 1 &&
    corrections.every(c => c.join('|') === 'Budeq|Budew|ASC 16|2 Budeq ASC 16'), corrections);
  check('7g row import and Standard checks are labeled separately', /All rows read/.test(await p.textContent('#issues .ok')) && /60 cards.*Basic Pokémon.*copy limits.*ACE SPEC.*Radiant Pokémon.*Standard catalog/.test(await p.textContent('#issues .check-scope')));

  // 8. HP depends on the imported printing
  e = await ask(p, 'prob(mine, raw_seven, in_hand(hp_at_most(60)), P).');
  s = await info(e);
  check('8 an HP question names the printings it used', /Depends on the imported printings/.test(s.pnote) && /Budew ASC 16 ×2/.test(s.pnote), s.pnote);
  e = await ask(p, 'count(mine, and(type(fire), basic_energy), N).');
  s = await info(e);
  check('8b a nested Energy-type selector in a direct count also names its resolved printings', /Depends on the imported printings/.test(s.pnote) && /Fire Energy MEE 10 ×3/.test(s.pnote), s.pnote);

  await p.fill('#deck', rileyText.replace('2 Budeq ASC 16', '2 Dreepy ASC 16'));
  e = await ask(p, 'prob(mine, kept_seven, in_hand(budew), P).');
  s = await info(e);
  check('8c a conflicting set and number shows the row and how to repair either value', /Row \d+.*2 Dreepy ASC 16.*Budew.*Fix:/i.test(s.diag) && !s.exact.length && !s.chip, s.diag);
  await p.waitForSelector('#gutter .bad', { state: 'attached', timeout: 30000 });
  check('8d the conflicting row is visibly marked in the editor', await p.locator('#gutter .bad').count() === 1 && /2 Dreepy ASC 16/.test(await p.textContent('#issues')));

  // 9. rapid edits: the run uses whatever the text is when Run is pressed
  const abra = n => diego.replace(/^\d+ Abra/m, n + ' Abra').replace(/^1 Psychic Energy MEE 13$/m, (1 + (4 - n)) + ' Psychic Energy MEE 13');
  await p.fill('#deck-name', 'rapid');
  for (const n of [4, 2, 3, 1, 3]) await p.fill('#deck', abra(n));
  let nr = await p.locator('.entry').count();
  await p.fill('#q', 'prob(rapid, raw_seven, in_hand(abra), P).'); await p.press('#q', 'Enter'); await waitIdle(p, nr + 1);
  s = await info(p.locator('.entry').last());
  check('9a after rapid edits the answer is for the final text', s.exact[0] === rawAtLeastOne(3), { got: s.exact, want: rawAtLeastOne(3) });
  await p.fill('#deck', abra(2)); await p.fill('#deck', abra(1)); nr = await p.locator('.entry').count();
  await p.click('#q'); await p.keyboard.press('Control+Enter'); await waitIdle(p, nr + 1);
  s = await info(p.locator('.entry').last());
  check('9b Ctrl+Enter straight after an edit uses the new text', s.exact[0] === rawAtLeastOne(1), { got: s.exact, want: rawAtLeastOne(1) });
  // renaming the alias is a new binding too
  await p.fill('#deck-name', 'renamed'); nr = await p.locator('.entry').count();
  await p.fill('#q', 'prob(renamed, raw_seven, in_hand(abra), P).'); await p.press('#q', 'Enter'); await waitIdle(p, nr + 1);
  s = await info(p.locator('.entry').last());
  check('9c a renamed alias is its own revision', s.exact[0] === rawAtLeastOne(1) && /renamed/.test(s.tags.join(' ')), s);
  await p.close();

  await b.close();
  console.log(fails ? fails + ' FAILED' : 'all passed');
  process.exit(fails ? 1 : 0);
})();
