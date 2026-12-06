// Browser journey for the two ways in and the deck dropdown: someone who brought their own deck, and
// someone exploring the example decks. Starts its own server (real Lean checker).
// Usage: node ui/direction-b/tests/decks.test.js   (PLAYWRIGHT=/path/to/playwright if not installed locally)
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const { spawn, execFileSync } = require('child_process');
const net = require('net'), fs = require('fs'), os = require('os'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const RILEY = fs.readFileSync(path.join(ROOT, 'data/riley.txt'), 'utf8');
const COLLECTION = JSON.parse(fs.readFileSync(path.join(ROOT, 'data/collection.json'), 'utf8')).decks;
// the player's own deck: Riley's with one Budew fewer (so it answers differently) and a Fire Energy in its place
const MINE = RILEY.replace('2 Budew ASC 16', '1 Budew ASC 16').replace('3 Fire Energy MEE 10', '4 Fire Energy MEE 10');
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
// independent expectation: the engine's own CLI on a list
function cli(listText, query) {
  const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'dk-')), 'mine.txt'); fs.writeFileSync(f, listText);
  const out = execFileSync(path.join(ROOT, 'bin/pdl'), ['repl'], { input: `import(mine, '${f}').\nfinalize(mine).\n${query}\n`, cwd: ROOT }).toString();
  const m = /P = (\d+(?:\/\d+)?)\s+\(([\d.]+)%\)/.exec(out); return { fraction: m[1], percent: (+m[2]).toFixed(2) + '%' };
}
const rows = t => t.split('\n').filter(l => /^\s*\d+\s+\S/.test(l) && !/^\s*#/.test(l));
const count = t => rows(t).reduce((n, l) => n + +/^\s*(\d+)/.exec(l)[1], 0);

async function page(b, url, { phone = false, init } = {}) {
  const ctx = await b.newContext({ viewport: phone ? { width: 390, height: 800 } : { width: 1280, height: 900 }, hasTouch: phone, reducedMotion: 'reduce' });
  if (init) await ctx.addInitScript(init);
  const p = await ctx.newPage();
  p.on('pageerror', e => { console.log('pageerror:', e.message); fails++; });
  await p.goto(url); await p.waitForSelector('#deck-pick', { state: 'attached' }); await p.waitForTimeout(500);
  return p;
}
const settle = p => p.waitForFunction(() => !document.querySelector('.xq.intro') && !document.querySelector('.xq.flipping') && !document.querySelector('.xq-out.pending') && !document.querySelector('.lc-wait'), null, { timeout: 90000 });
async function ask(p, q, n) {
  await p.evaluate(q => { document.getElementById('q').value = q; }, q); await p.press('#q', 'Enter');
  await p.waitForFunction(n => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= n, n, { timeout: 90000 }); await settle(p);
}
const last = p => p.locator('.entry:not(.story-card)').last();
const read = p => p.evaluate(() => { const li = [...document.querySelectorAll('.entry:not(.story-card)')].pop();
  return { query: li.querySelector('.xq-code').textContent, english: li.querySelector('.xq-en').textContent, exact: (li.querySelector('.xq-out .exact b') || {}).textContent,
    lean: [...li.querySelectorAll('.lc-state')].map(x => x.textContent.replace(/^\S\s*/, '')), out: li.querySelector('.xq-out').innerText }; });
async function openDeckSlot(p) { const e = last(p); await e.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(450); return e; }
async function pickDeck(p, text) { const e = await openDeckSlot(p); await e.locator('.xq-opt', { hasText: text }).first().click(); await settle(p); }
const optionRows = e => e.locator('.xq-opt').evaluateAll(os => os.map(o => ({ t: o.querySelector('.lab').textContent, n: (o.querySelector('.note') || {}).textContent || '', off: o.getAttribute('aria-disabled') === 'true' })));
const editorText = p => p.inputValue('#deck');

(async () => {
  const srv = await server(), b = await chromium.launch();
  try {
    // ===================================================== desktop
    let p = await page(b, srv.url);
    await p.waitForSelector('#deck-pick', { timeout: 20000 }); await p.waitForSelector('.moment', { timeout: 20000 });
    const vh = 900, box = async id => (await p.locator(id).first().boundingBox());
    const ab = await box('.moment'), exb = await box('#ex-open'), dg = await box('#decks-grid');
    check('desktop first visit (B): the deck dropdown, header links, Examples picker, the Worlds moments and the example decks are on the first screen',
      ab && ab.y + 60 < vh && exb && exb.height >= 30 && dg && dg.y < vh && (await p.locator('#decks-btn').isVisible()) && (await p.locator('#moments-btn').isVisible()) && (await p.locator('#deck-pick').isVisible()), { ab, exb, dg });
    check('the Worlds moments are one click away and on the first screen', (await p.locator('.moment').count()) === 3 && /Worlds moments/.test(await p.locator('#moments-btn').innerText()) && (await p.locator('.moment').first().boundingBox()).y < vh);
    const pick = await p.locator('#deck-pick').boundingBox();
    check('the deck name is an obvious dropdown', (await p.locator('#deck-pick').getAttribute('aria-haspopup')) === 'listbox' && /▾/.test(await p.locator('#deck-pick').innerText()) && /Dragapult · Riley McKay/.test(await p.locator('#deck-pick').innerText()) && pick.height >= 36, pick);
    check('first visit: the player’s own deck is blank and Riley is the example on show', (await editorText(p)) === '' && (await p.inputValue('#deck-view')).includes('Riley McKay') && !(await p.locator('#deck-view').getAttribute('hidden')) !== null);

    // ---- exploring: the example decks, with their provenance
    await p.click('#decks-btn');                                  // B: the header link opens the example decks
    const cards = await p.locator('.dgcard').allInnerTexts();
    check('explore: every example deck is offered, across at least six archetypes', cards.length === COLLECTION.length && new Set(COLLECTION.map(d => d.archetype)).size >= 6 && COLLECTION.length >= 10 && COLLECTION.length <= 12, { n: cards.length });
    await p.locator('.dgcard', { hasText: 'N’s Zoroark' }).click(); await p.waitForTimeout(400);
    check('explore: picking a deck shows its list read-only, puts the panel away, runs nothing and hands over the composer',
      (await p.inputValue('#deck-view')).includes('Öjvind Svinhufvud') && (await p.locator('#deck-view').getAttribute('readonly')) !== null && (await p.locator('.entry:not(.story-card)').count()) === 0 &&
      await p.evaluate(() => document.activeElement.id === 'q' && document.getElementById('start').classList.contains('hide')));
    await p.keyboard.type('prob(ojvind_worlds, kept_seven, in_hand(basic), P).'); await p.keyboard.press('Enter');
    await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 1); await settle(p);
    let r = await read(p), info = await p.locator('#libinfo').innerText();
    check('explore: then the player asks about that deck and the answer is checked', /ojvind_worlds/.test(r.query) && /Checked by Lean/.test(r.lean[0]), r);
    check('provenance: event, place and source are shown', /N’s Zoroark · Öjvind Svinhufvud · World Championships 2026, August 2026 · 9th/.test(info) && (await p.locator('#libinfo a[href*="limitlesstcg.com/tournaments/515"]').count()) === 1, info);
    check('provenance: confirmed counts are kept apart from unverified printings', /✓ Card counts confirmed/.test(info) && /Printings unverified/.test(info) && /different printings for \d+ card/.test(info), info);
    check('provenance: the cross-check page is linked', (await p.locator('#libinfo a[href*="labs.limitlesstcg.com/0071/player/0027"]').count()) === 1);
    check('the player’s blank deck was not touched', (await editorText(p)) === '');

    // ---- the dropdown: mouse, keyboard, type-ahead
    await p.click('#deck-pick');
    const names = await p.locator('.dm-t').allInnerTexts();
    check('dropdown: my deck, then every example with its event and place', names[0].startsWith('My deck') && names.length === 1 + COLLECTION.length && /Crustle · Rune Heiremans/.test(names.join('|')), names);
    check('dropdown: counts confirmed is visible on the rows that have it', (await p.locator('.dm-s .ok').count()) === COLLECTION.filter(d => d.counts.status === 'confirmed').length);
    await p.keyboard.press('Escape'); check('dropdown: Escape closes it', (await p.locator('#deck-menu').getAttribute('hidden')) !== null);
    await p.locator('#deck-pick').focus(); await p.keyboard.type('cr');
    check('dropdown: type-ahead finds Crustle', (await p.locator('.dm-o.active .dm-t').innerText()).startsWith('Crustle'));
    await p.keyboard.press('Enter');
    check('dropdown: Enter shows that deck, closed again, focus kept', /Crustle/.test(await p.locator('#deck-pick-label').innerText()) && (await p.inputValue('#deck-view')).includes('Rune Heiremans') && await p.evaluate(() => document.activeElement.id === 'deck-pick'));
    await p.keyboard.press('ArrowDown'); await p.keyboard.press('ArrowDown'); await p.keyboard.press('Enter');
    check('dropdown: arrow keys move through the examples', !/Crustle/.test(await p.locator('#deck-pick-label').innerText()));
    await p.context().close();

    // ===================================================== the player's own deck, desktop
    p = await page(b, srv.url);
    await p.waitForSelector('#deck-pick');
    await p.click('#deck-pick'); await p.locator('.dm-o', { hasText: 'My deck' }).click();      // B: my own deck is the first entry of the deck dropdown
    check('own deck: a genuinely blank editor, focused, ready to paste', (await editorText(p)) === '' && await p.evaluate(() => document.activeElement.id === 'deck') && (await p.locator('#deck-name').inputValue()) === 'mine' && (await p.evaluate(() => window.__lab.view())) === 'mine');
    check('own deck: it says what to do, not what is wrong', /empty/.test(await p.locator('#count').innerText()) && !(await p.locator('#count').getAttribute('class')).includes('bad') && /Paste a list|type one card per row/.test(await p.locator('#issues').innerText()) && !!(await p.locator('#deck').getAttribute('placeholder')).includes('4 Dreepy TWM 128'));
    await p.keyboard.type('4 Dreepy TWM 128\n3 Boss\'s Orders MEG 114\n');
    check('own deck: building a list by typing counts as you go and is saved', (await p.locator('#count').innerText()).startsWith('7 of 60') && JSON.parse(await p.evaluate(() => localStorage.getItem('dl.deck'))).text.startsWith('4 Dreepy'));
    await p.fill('#deck', ''); await p.fill('#deck', MINE); await p.waitForFunction(() => /accepts this list/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });

    // ---- the headline journey: ask about Riley, switch deck, switch to my own list
    await ask(p, Q, 1);
    let e = last(p), r0 = await read(p);
    check('ask about Riley: 28.48%, checked', r0.english === 'With Riley’s deck, the probability that my kept opening hand contains Budew is 28.48%.' && r0.exact === '80997/284381' && r0.lean[0] === 'Checked by Lean', r0);
    await e.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(450);
    const opts = await optionRows(e);
    check('the deck slot offers my list first, then every example', opts[0].t === 'my list' && !opts[0].off && opts.length === 1 + COLLECTION.length && opts.slice(1).map(o => o.t).includes('Diego’s Alakazam list'), opts);
    await p.mouse.move(5, 5);
    await pickDeck(p, 'Brent’s Worlds list');
    let r1 = await read(p);
    check('switch to another deck: only the deck changed, the rest of the question is intact', r1.query === 'prob(brent_worlds, kept_seven, in_hand(budew), P).' && r1.english === 'With Brent’s Worlds list, the probability that my kept opening hand contains Budew is 28.48%.' && r1.lean[0] === 'Checked by Lean', r1);
    await pickDeck(p, 'Diego’s Alakazam list');
    let r2 = await read(p);
    check('a legitimate zero is shown as zero, with its check', r2.query === 'prob(diego_worlds, kept_seven, in_hand(budew), P).' && r2.english.endsWith('contains Budew is 0.00%.') && r2.exact === '0' && r2.lean[0] === 'Checked by Lean', r2);
    await pickDeck(p, 'my list');
    let r3 = await read(p); const want = cli(MINE, 'prob(mine, kept_seven, in_hand(budew), P).');
    check('switch to my own list: the engine’s answer for my text, everything else intact', r3.query === 'prob(mine, kept_seven, in_hand(budew), P).' && r3.english === `With my list, the probability that my kept opening hand contains Budew is ${want.percent}.` && r3.exact === want.fraction && r3.lean[0] === 'Checked by Lean', { r3, want });
    check('my list differs from Riley’s (one Budew fewer), so the switch visibly did something', r3.exact !== r0.exact);
    check('my editor contents survived every switch', (await editorText(p)) === MINE);
    await p.locator('.t.r-event.edt').first().hover(); await p.waitForTimeout(450);
    await last(p).locator('.xq-opt', { hasText: 'Dreepy' }).first().click(); await settle(p);
    const r4 = await read(p), want4 = cli(MINE, 'prob(mine, kept_seven, in_hand(dreepy), P).');
    check('changing the card afterwards keeps the deck: still my list', r4.query === 'prob(mine, kept_seven, in_hand(dreepy), P).' && r4.exact === want4.fraction, r4);
    // a question with no matches says so
    await ask(p, 'in_deck(diego_worlds, budew).', 2); r = await read(p);
    check('a question with no matches says so, plainly', /false/.test(r.out), r.out);

    // ---- an unfinished draft: shown as unavailable with its reason, recovered after a reload
    const lines = MINE.split('\n'), partial = lines.slice(0, 18).join('\n'), n = count(partial);
    await p.fill('#deck', partial); await p.waitForTimeout(700);
    check('unfinished draft: counted honestly', (await p.locator('#count').innerText()).startsWith(`${n} of 60`), await p.locator('#count').innerText());
    await ask(p, Q, 3); e = last(p); await e.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(450);
    let o = (await optionRows(e))[0];
    check('unfinished draft: “my list” is shown, disabled, with the reason', o.t === 'my list' && o.off && o.n.startsWith(`${n} of 60 cards`), o);
    await e.locator('.xq-opt', { hasText: 'my list' }).first().click({ force: true }).catch(() => {});
    check('unfinished draft: choosing it changes nothing', (await read(p)).query === Q && await e.locator('.xq-menu').isVisible());
    await p.mouse.move(5, 5); await p.keyboard.press('Escape');
    await ask(p, 'prob(mine, kept_seven, in_hand(budew), P).', 4);
    const failure = last(p).locator('.err'), diagnostic = await failure.innerText();
    check('asking about the unfinished list explains the card count and marks the deck in the submitted query',
      new RegExp(`The list mine could not be used: ${n} cards`).test(diagnostic) &&
      await last(p).locator('.q .diagnostic-source').textContent() === 'mine', diagnostic);
    await p.reload(); await p.waitForSelector('#deck-pick', { state: 'attached' }); await p.waitForTimeout(800);
    check('reload: the unfinished draft is exactly as typed', (await editorText(p)) === partial && (await p.evaluate(() => window.__lab.view())) === 'mine' && (await p.locator('#deck-name').inputValue()) === 'mine');
    check('reload: the saved answers are back', (await p.locator('.entry:not(.story-card) .xq-out').count()) === 4);
    await p.locator('.entry:not(.story-card)').nth(2).locator('.row-sum').click();
    await p.locator('.entry:not(.story-card)').nth(2).locator('.t.r-deck.edt').hover(); await p.waitForTimeout(450);
    o = (await optionRows(p.locator('.entry:not(.story-card)').nth(2)))[0];
    check('reload: “my list” still says what is missing', o.off && o.n.startsWith(`${n} of 60 cards`), o);
    await p.mouse.move(5, 5);
    // finish the list: the same question can now switch to it, without being asked again
    await p.fill('#deck', MINE); await p.waitForFunction(() => /accepts this list/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });
    const third = p.locator('.entry:not(.story-card)').nth(2);
    await third.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(450);
    o = (await optionRows(third))[0];
    check('finishing the list enables the choice on the question already asked', o.t === 'my list' && !o.off && o.n === 'yours', o);
    await third.locator('.xq-opt', { hasText: 'my list' }).first().click(); await settle(p);
    check('and it answers for the finished list', (await third.locator('.xq-code').innerText()) === 'prob(mine, kept_seven, in_hand(budew), P).' && (await third.locator('.xq-out .exact b').innerText()) === want.fraction);

    // ---- a row the engine cannot read, and a name that is an example deck's
    const bad = MINE.replace('4 Crushing Hammer POR 71', '4 Crushing Hammer XXX 999');   // an unknown set code: the importer resolves cards by set and number
    await p.fill('#deck', bad); await p.waitForFunction(() => document.querySelector('#issues .iss'), null, { timeout: 30000 });
    await ask(p, Q, 5); e = last(p); await e.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(450);
    o = (await optionRows(e))[0];
    check('an unreadable row: “my list” is disabled and says how many rows', o.off && /1 row the engine can’t read/.test(o.n), o);
    await p.mouse.move(5, 5); await p.keyboard.press('Escape');
    await p.fill('#deck', MINE); await p.fill('#deck-name', 'riley'); await p.waitForTimeout(300);
    check('a name that belongs to an example deck is refused, and says so', (await p.locator('#deck-name').getAttribute('aria-invalid')) === 'true' && /name of an example deck/.test(await p.locator('#name-note').innerText()));
    await p.fill('#deck-name', 'mine'); await p.waitForTimeout(300);
    check('the draft was never touched by any of this', (await editorText(p)) === MINE);
    await p.context().close();

    // ---- old saved data: a stock Riley sample is not the player's work; an edited one is, kept under a free name
    const seed = async text => { const c = await b.newContext({ viewport: { width: 1280, height: 900 } }); await c.addInitScript(([t]) => { try { if (!localStorage.getItem('seeded')) { localStorage.setItem('seeded', '1'); localStorage.setItem('dl.deck', JSON.stringify({ name: 'riley', text: t })); } } catch (e) {} }, [text]); const q = await c.newPage(); await q.goto(srv.url); await q.waitForSelector('#deck-pick', { state: 'attached' }); await q.waitForTimeout(800); return q; };
    p = await seed(RILEY);
    check('old saved sample (unmodified Riley) is not mistaken for the player’s deck', (await editorText(p)) === '' && (await p.evaluate(() => window.__lab.view())) === 'riley');
    await p.context().close();
    p = await seed(MINE);
    check('an edited old list is kept, under a name that is free', (await editorText(p)) === MINE && (await p.locator('#deck-name').inputValue()) === 'riley_mine' && (await p.evaluate(() => window.__lab.view())) === 'mine');
    await p.context().close();

    // ===================================================== refresh with only an unfinished query (B)
    p = await page(b, srv.url);
    await p.waitForSelector('#deck-pick'); await p.waitForTimeout(2200);
    const unfinished = 'prob(riley, kept_seven, in_hand(bu';
    await p.focus('#q'); await p.keyboard.type(unfinished); await p.waitForTimeout(500);
    check('unfinished query: no history and no personal deck draft exist yet', (await p.locator('.entry:not(.story-card)').count()) === 0 && (await p.evaluate(() => { try { const d = JSON.parse(localStorage.getItem('dl.deck') || 'null'); return !d || !String(d.text || '').trim(); } catch (e) { return true; } })));
    await p.reload(); await p.waitForSelector('#deck-pick', { state: 'attached' }); await p.waitForTimeout(2600);
    check('unfinished query: refresh brings the text back, caret-ready in the prompt', (await p.inputValue('#q')) === unfinished && await p.evaluate(() => document.activeElement.id === 'q'), await p.inputValue('#q'));
    check('unfinished query: refresh restores the working view (welcome sections stay out of the way)', await p.evaluate(() => document.getElementById('start').classList.contains('hide') && document.documentElement.classList.contains('working')), await p.evaluate(() => document.getElementById('start').className));
    check('unfinished query: the welcome sections are still one header click away', await (async () => { await p.click('#decks-btn'); await p.waitForTimeout(300); return p.evaluate(() => document.getElementById('decks-grid').getBoundingClientRect().height > 0); })());
    await p.context().close();

    // ===================================================== phone
    p = await page(b, srv.url, { phone: true });
    await p.waitForSelector('#moments-btn');
    const ph = 800, pa = await p.locator('.moment').first().boundingBox(), pe = await p.locator('#ex-open').boundingBox();
    check('phone first visit (B): opens on Queries with the Worlds moments on screen and a finger-sized Examples button', (await p.evaluate(() => document.getElementById('main').dataset.tab)) === 'console' && pa.y + 60 < ph && pe.height >= 36, { pa, pe });
    check('phone: the Worlds moments are in the first screens', (await p.locator('#moments-btn').isVisible()) && (await p.locator('.moment').first().count()) === 1);
    await p.locator('#tab-list').tap(); await p.locator('#deck-pick').tap(); await p.locator('.dm-o', { hasText: 'My deck' }).tap();
    check('phone: “My deck” goes to a blank editor', (await p.evaluate(() => document.getElementById('main').dataset.tab)) === 'list' && (await editorText(p)) === '' && await p.evaluate(() => document.activeElement.id === 'deck'));
    await p.fill('#deck', partial);
    check('phone: a draft is counted and saved', (await p.locator('#count').innerText()).startsWith(`${n} of 60`));
    await p.locator('#deck-pick').tap();
    const menu = await p.locator('#deck-menu').boundingBox();
    check('phone: the dropdown fits the screen and lists every deck', menu.x >= 0 && menu.x + menu.width <= 390 && (await p.locator('.dm-o').count()) === 1 + COLLECTION.length, menu);
    await p.locator('.dm-o', { hasText: 'Aarni Karjala' }).tap();
    check('phone: tapping an example shows it', /Slowking/.test(await p.locator('#deck-pick-label').innerText()) && (await p.inputValue('#deck-view')).includes('Aarni Karjala'));
    await p.locator('#deck-pick').tap(); await p.locator('.dm-o', { hasText: 'My deck' }).tap();
    check('phone: back to my deck, the draft untouched', (await editorText(p)) === partial);
    await p.locator('#tab-console').tap(); await ask(p, Q, 1);
    await last(p).locator('.t.r-deck.edt').tap(); await p.waitForTimeout(300);
    const pm = await last(p).locator('.xq-menu').boundingBox(), po = await optionRows(last(p));
    check('phone: the question’s deck menu fits and says my list is unfinished', pm.x >= 0 && pm.x + pm.width <= 390 && po[0].off && po[0].n.startsWith(`${n} of 60 cards`), { pm, po: po[0] });
    await p.reload(); await p.waitForSelector('#deck-pick', { state: 'attached' }); await p.waitForTimeout(800);
    check('phone reload: the unfinished draft is exactly as typed', (await editorText(p)) === partial);
    await p.locator('#tab-list').tap(); await p.fill('#deck', MINE); await p.waitForFunction(() => /accepts this list/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });
    await p.locator('#tab-console').tap();
    await last(p).locator('.t.r-deck.edt').tap(); await p.waitForTimeout(300);
    await last(p).locator('.xq-opt', { hasText: 'my list' }).first().tap(); await settle(p);
    check('phone: after finishing the list, the same question switches to it', (await read(p)).exact === want.fraction && (await editorText(p)) === MINE, await read(p));
    check('phone: nothing overflows sideways', await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1));
    await p.context().close();
  } finally { await b.close(); srv.stop(); }
  console.log(fails ? fails + ' FAILED' : 'ALL PASSED');
  process.exit(fails ? 1 : 0);
})();
