// Browser checks for the Insert example picker: what it shows, what it inserts, the deck it uses, the
// recipes it copies, and a rerun of all 24 workspace examples through the real UI against the results
// recorded when they were first executed. Starts its own server (real Lean checker).
// Usage: node ui/direction-b/tests/examples.test.js   (PLAYWRIGHT=/path/to/playwright if not installed locally)
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const { spawn, execFileSync } = require('child_process');
const net = require('net'), fs = require('fs'), os = require('os'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const DATA = JSON.parse(fs.readFileSync(path.join(ROOT, 'data/examples.json'), 'utf8'));
const WS = DATA.examples.filter(e => e.mode === 'workspace'), REC = DATA.examples.filter(e => e.mode === 'repl');
const RILEY = fs.readFileSync(path.join(ROOT, 'data/riley.txt'), 'utf8');
const MINE = RILEY.replace('2 Budew ASC 16', '1 Budew ASC 16').replace('3 Fire Energy MEE 10', '4 Fire Energy MEE 10');
let fails = 0;
function check(name, ok, info) { console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : '  -> ' + JSON.stringify(info))); if (!ok) fails++; }
const freePort = () => new Promise(r => { const s = net.createServer().listen(0, '127.0.0.1', () => { const p = s.address().port; s.close(() => r(p)); }); });
async function server() {
  const port = await freePort(), env = Object.assign({}, process.env, { PORT: String(port) }); delete env.PDL_OPENING_EVAL;
  const proc = spawn('python3', [path.join(ROOT, 'ui/direction-b/server.py')], { cwd: ROOT, env, stdio: 'ignore' });
  const url = 'http://127.0.0.1:' + port + '/';
  for (let i = 0; i < 200; i++) { try { if ((await fetch(url + 'api/examples')).ok) break; } catch (e) {} await new Promise(r => setTimeout(r, 100)); }
  return { url, stop: () => proc.kill() };
}
// the same command the picker copies, built independently here
const command = e => './bin/pdl repl' + (e.catalog === 'slice' ? ' --catalog slice' : '') + " <<'PDL'\n" + e.dsl + '\nPDL\n';
const norm = s => String(s || '').replace(/[0-9]+ ms/g, 'N ms').trim();
const sorted = o => JSON.stringify(o, (k, v) => v && typeof v === 'object' && !Array.isArray(v) ? Object.keys(v).sort().reduce((a, x) => (a[x] = v[x], a), {}) : v);
function compare(obs, res) {
  const bad = [];
  if (res.status !== obs.status) bad.push('status ' + res.status + ' vs ' + obs.status);
  if (obs.status === 'values') {
    if (sorted(res.vars) !== sorted(obs.variables)) bad.push('variables');
    const rows = res.rows.map(r => Object.fromEntries(r.map(b => [b.var, b.exact])));
    if (sorted(rows) !== sorted(obs.rows)) bad.push('rows ' + sorted(rows).slice(0, 120));
  }
  if (obs.status === 'error' && res.message !== obs.diagnostic) bad.push('diagnostic');
  if (obs.printed !== undefined && norm(res.output) !== norm(obs.printed)) bad.push('printed output');
  return bad;
}

async function page(b, url, { phone = false } = {}) {
  const ctx = await b.newContext({ viewport: phone ? { width: 390, height: 800 } : { width: 1280, height: 900 }, hasTouch: phone, reducedMotion: 'reduce', permissions: ['clipboard-read', 'clipboard-write'] });
  const p = await ctx.newPage();
  p.on('pageerror', e => { console.log('pageerror:', e.message); fails++; });
  await p.goto(url); await p.waitForSelector('#ex-open:not([hidden])', { timeout: 20000 }); await p.waitForTimeout(400);
  return p;
}
const flat = t => t.replace(/\s+/g, '');
// B: a suggestion is an explicit action ("Run variation: …") that runs as a new turn; this clicks one and returns the new turn's query
async function runVariation(p, entry, label) {
  const n = await p.locator('.entry:not(.story-card)').count(), lc = label.charAt(0).toLowerCase() + label.slice(1);
  await entry.getByRole('button', { name: 'Run variation: ' + lc, exact: true }).click();
  await p.waitForFunction(n => document.querySelectorAll('.entry:not(.story-card) .xq-out').length > n, n, { timeout: 90000 }); await settle(p);
  return p.locator('.entry:not(.story-card)').last().locator('.xq-code').innerText();
}
const settle = p => p.waitForFunction(() => !document.querySelector('.xq.intro') && !document.querySelector('.xq.flipping') && !document.querySelector('.xq-out.pending') && !document.querySelector('.lc-wait'), null, { timeout: 120000 });
const openPicker = async (p, how = '#ex-open') => { await p.click(how); await p.waitForSelector('#picker[open]'); };
const pick = async (p, id) => { await p.locator(`.pk-item[data-id="${id}"]`).scrollIntoViewIfNeeded(); await p.locator(`.pk-item[data-id="${id}"]`).click(); };
const detailText = p => p.locator('#pk-detail').innerText();
const codeText = p => p.locator('#pk-detail .pk-code').first().innerText();
async function useMine(p, text, name = 'mine') {
  await p.click('#deck-pick'); await p.locator('.dm-o', { hasText: 'My deck' }).click();
  await p.fill('#deck-name', name); await p.fill('#deck', text);
  await p.waitForFunction(() => /accepts this list/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });
}
const lastEntry = p => p.locator('.entry:not(.story-card)').last();

async function runDraft(p) {
  const reply = p.waitForResponse(r => r.url().endsWith('/api/explain') && r.request().method() === 'POST', { timeout: 150000 });
  await p.click('#run');
  const answer = await (await reply).json();
  await lastEntry(p).locator('.xq-out, .err').first().waitFor();
  await settle(p);
  return answer;
}

(async () => {
  const srv = await server(), b = await chromium.launch();
  try {
    // ============================================================ what the picker shows
    let p = await page(b, srv.url);
    check('the data is all here: 24 workspace examples, 7 recipes', WS.length === 24 && REC.length === 7);
    check('B: the Examples picker sits beside Run (the welcome link and prompt hint were removed as documentation)', await p.locator('#ex-open').isVisible());
    await openPicker(p);
    check('it asks the question the player has', /What can this language tell me about my deck\?/.test(await p.locator('.pk-sub').innerText()));
    const firstItem = await p.locator('.pk-item').first().getAttribute('data-id');
    check('it leads with a relational query that returns several rows', firstItem === 'riley-basic-pairs' && (await p.locator('.pk-item[aria-current="true"]').getAttribute('data-id')) === 'riley-basic-pairs' && /Three rows/.test(await detailText(p)), firstItem);
    check('the question sits beside the editable DSL, which reads literally', /Which Basic Pokémon does Riley’s deck play at least twice/.test(await p.locator('.pk-q').innerText()) && (await codeText(p)) === 'basic(Card), in_deck(riley, Card, Copies), Copies >= 2.');
    check('shared variables are named and explained', /Shared variables: Card, Copies/.test(await detailText(p)) && (await p.locator('.pk-code .v.sh').count()) >= 3);
    const heads = (await p.locator('.pk-sec h3').allTextContents());   // the page upper-cases them with CSS
    check('groups are in question language, relational first, recipes last', heads[0] === 'Ask which cards match' && heads[heads.length - 1] === 'Command-line recipes' && heads.includes('Look up the catalog') && heads.includes('Check and edit a deck') && heads.includes('Simulate several turns'), heads);
    check('all 24 workspace examples and all 7 recipes are listed, in order', (await p.locator('.pk-sec:not(.pk-recipes) .pk-item').count()) === 24 && (await p.locator('.pk-recipes .pk-item').count()) === 7);
    const chips = await p.locator('.pk-chip').allInnerTexts();
    check('every capability is a chip', ['Shared variables', 'Catalog', 'Deck edits & legality', 'Opening-hand odds', 'Simulations', 'Metrics & policies'].every(c => chips.includes(c)) && chips[0] === 'All', chips);
    await p.locator('.pk-chip', { hasText: 'Metrics & policies' }).click();
    check('Metrics & policies shows the two recipes that demonstrate them', (await p.locator('.pk-item').count()) === 2 && (await p.locator('.pk-recipes .pk-item').count()) === 2);
    await p.locator('.pk-chip', { hasText: 'Deck edits & legality' }).click();
    check('Deck edits & legality shows workspace examples and recipes together', (await p.locator('.pk-sec:not(.pk-recipes) .pk-item').count()) === 2 && (await p.locator('.pk-recipes .pk-item').count()) === 4);
    await p.locator('.pk-chip', { hasText: 'All' }).click();
    // what it needs, cost, kind
    await pick(p, 'budew-seat-with-pad'); let d = await detailText(p);
    check('expensive examples say so; needs and result are shown', /Slow: about 5 s/.test(d) && /What it needs/i.test(d) && /Seven-card hands are kept only with a Basic/.test(d) && /78\.546667%/.test(d), d.slice(0, 200));
    await pick(p, 'lillie-hand-transient'); d = await detailText(p);
    check('a mixed result is labelled', /Exact and estimate/.test(d));
    await pick(p, 'catalog-snapshot'); d = await detailText(p);
    check('an example that needs no deck says so', /No deck needed/.test(d));
    await pick(p, 'relations-across-tournament-lists'); d = await detailText(p);
    check('an example with its own decks names them', /Andrew’s NAIC list and Andrew’s Worlds list/.test(d) && /W > N/.test(await codeText(p)));
    check('no commit hashes leak into the needs', !/6e5b1fd|commit/.test(await p.locator('#pk-detail').innerText()));
    await p.keyboard.press('Escape'); check('Escape closes it and focus returns to where it was opened', !(await p.locator('#picker').evaluate(x => x.open)) && await p.evaluate(() => document.activeElement.id === 'ex-open'));

    // ---- keyboard
    await openPicker(p, '#ex-open');
    await p.locator('.pk-item[data-id="riley-basic-pairs"]').focus(); await p.keyboard.press('ArrowDown');
    check('arrow keys move through the examples and show each', (await p.locator('.pk-item:focus').getAttribute('data-id')) === 'riley-no-three-of-basic' && /exactly three times/.test(await p.locator('.pk-q').innerText()));
    await p.keyboard.press('Enter');
    check('Enter inserts it, closes the picker and lands in the query box', !(await p.locator('#picker').evaluate(x => x.open)) && (await p.inputValue('#q')) === 'basic(Card), in_deck(riley, Card, Copies), Copies =:= 3.' && await p.evaluate(() => document.activeElement.id === 'q'));
    check('inserting the first example leaves the composer clear of cards and variations', !await p.locator('#ex-ctx, .ex-chip').count() && !await p.locator('#example-deck-warning').isVisible());
    await openPicker(p); await pick(p, 'poffin-pad-destination'); await p.locator('.pk-insert').click();
    const poffin = await p.inputValue('#q');
    check('the one-Item example inserts editable Budew DSL and waits for Run', poffin.includes('in_hand(budew)') && await p.locator('#q').evaluate(q => q === document.activeElement && !q.readOnly) && !await p.locator('.entry, .ex-chip').count());
    const budewAnswer = await runDraft(p);
    const budewEntry = lastEntry(p), aim = budewEntry.getByRole('button', { name: 'Run variation: aim for Dreepy', exact: true });
    check('the real Budew answer contains the suggested follow-up, labelled as an action', budewAnswer.result.status === 'values' && await aim.isVisible() && (await budewEntry.locator('.xq-out').innerText()).includes('PoffinPlay'));
    await p.focus('#q'); await p.keyboard.type('half-typed draft'); const draftBefore = await p.inputValue('#q');
    await aim.click();
    await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 2, null, { timeout: 90000 }); await settle(p);
    const dreepy = await lastEntry(p).locator('.xq-code').innerText();
    check('Run variation runs the Dreepy variation as a new turn in the same chat and leaves the draft alone', flat(dreepy) === flat(poffin.replaceAll('budew', 'dreepy')) && await p.locator('.entry:not(.story-card)').count() === 2 && await p.locator('.rail-i').count() === 1 && (await p.inputValue('#q')) === draftBefore, { dreepy, draft: await p.inputValue('#q') });
    await p.context().close();

    // A seven-card answer alongside a ten-card draft must still describe the seven-card run.
    p = await page(b, srv.url);
    await openPicker(p); await pick(p, 'odds-02'); await p.locator('.pk-insert').click();
    const ten = await p.inputValue('#q'), seven = ten.replace('draw(10)', 'draw(7)');
    await p.fill('#q', seven); await runDraft(p);
    check('the seven-card Hammer edit shows its Lean badge',
      await lastEntry(p).locator('.lc-state[data-status="agreement"]').isVisible());
    const sevenAnswer = () => lastEntry(p).locator('.xq-en').innerText();
    check('the edited draw(7) example reports first 7 cards and retains its relevant variation',
      /first 7 cards.*3.68%/.test(await sevenAnswer()) && await lastEntry(p).getByRole('button', { name: 'Run variation: restore draw(10)' }).isVisible());
    await openPicker(p); await pick(p, 'odds-02');
    check('the ten-card question is still in the picker', /In ten cards/.test(await p.locator('.pk-q').innerText()));
    await p.locator('.pk-insert').click();
    async function independentDraftAndAnswer() {
      return await p.inputValue('#q') === ten && /first 7 cards/.test(await sevenAnswer()) &&
        !await p.locator('#ex-ctx').count() && !/From an example|Asking about Riley’s deck|In ten cards/i.test(await p.locator('#console-pane').innerText());
    }
    check('a later ten-card draft leaves the seven-card answer free of stale example text', await independentDraftAndAnswer());
    await p.reload(); await p.waitForSelector('.entry.current .xq-out');
    check('restoring the chat retains the independent answer and draft', await independentDraftAndAnswer());
    await p.context().close();

    // ============================================================ the deck an example uses
    p = await page(b, srv.url);
    await openPicker(p); await p.selectOption('#pk-deck', 'diego_worlds');
    check('choosing another deck asks the same question about it, in both the question and the query', /Which Basic Pokémon does Diego’s Alakazam list play at least twice/.test(await p.locator('.pk-q').innerText()) && (await codeText(p)) === 'basic(Card), in_deck(diego_worlds, Card, Copies), Copies >= 2.' && /Asks about Diego’s Alakazam list/.test(await detailText(p)));
    check('the recorded result is labelled as Riley’s, not passed off as this deck’s', /What Riley’s deck gives \(yours will differ\)/i.test(await detailText(p)));
    await p.selectOption('#pk-deck', 'riley');
    check('for Riley’s own deck it is simply what you get', /What you get/i.test(await detailText(p)) && !/yours will differ/i.test(await detailText(p)));
    await p.selectOption('#pk-deck', 'diego_worlds');
    await pick(p, 'relations-across-tournament-lists');
    check('an example with its own decks does not change with the choice', (await codeText(p)).includes('andrew_naic') && /What you get/i.test(await detailText(p)));
    await p.keyboard.press('Escape');
    await useMine(p, MINE);
    await openPicker(p); await pick(p, 'riley-basic-pairs');
    check('with my own deck selected, the picker uses it', (await p.locator('#pk-deck').inputValue()) === 'mine' && (await codeText(p)).includes('in_deck(mine,') && /Which Basic Pokémon does my list play/.test(await p.locator('.pk-q').innerText()));
    await pick(p, 'describe-riley');
    check('every question that names a deck is rewritten for it', /What did the deck checker verify for my list\?/.test(await p.locator('.pk-q').innerText()) && (await codeText(p)) === 'describe(mine).');
    await p.keyboard.press('Escape');
    // a deck that is not ready is not silently used
    await p.fill('#deck', MINE.split('\n').slice(0, 15).join('\n')); await p.waitForTimeout(600);
    await openPicker(p);
    check('a deck that is not ready is not used: Riley’s stands in, and it says why', (await p.locator('#pk-deck').inputValue()) === 'riley' && /isn’t ready/.test(await p.locator('#pk-note').innerText()) && (await p.locator('#pk-deck option[value="mine"]').getAttribute('disabled')) !== null);
    await p.keyboard.press('Escape'); await p.fill('#deck', MINE); await p.waitForTimeout(600);

    // ---- inserting with my deck, and what that must not touch
    const before = await p.inputValue('#deck'), savedBefore = await p.evaluate(() => localStorage.getItem('dl.deck'));   // before anything is inserted
    await openPicker(p); await pick(p, 'second-ace-spec'); d = await detailText(p);
    check('a deck-changing example says it edits a temporary copy for one run', /Edits a temporary copy/.test(d) && /ace_probe/.test(d) && /inside this one run/.test(d) && (await codeText(p)).startsWith('copy(mine, ace_probe)'));
    await p.locator('.pk-insert').click();
    check('the note stays with it after inserting', /temporary copy \(ace_probe\)/.test(await p.locator('#example-deck-warning').innerText()));
    const copyQuery = await p.inputValue('#q'), warning = p.locator('#example-deck-warning');
    await p.fill('#q', copyQuery.replaceAll('ace_probe', 'playtest_copy'));
    check('renaming a temporary copy updates the warning', /temporary copy \(playtest_copy\)/.test(await warning.innerText()));
    await p.reload(); await p.waitForSelector('#example-deck-warning:not([hidden])');
    check('the saved draft restores the renamed copy warning', /temporary copy \(playtest_copy\)/.test(await warning.innerText()));
    await p.fill('#q', "% copy(mine, commented).\ncard('copy(mine, quoted)').");
    check('a comment or quoted fragment cannot keep the warning after the declaration is removed', !await warning.isVisible());
    await p.fill('#q', copyQuery);
    check('inserting an example leaves my draft alone', (await p.inputValue('#deck')) === before && (await p.evaluate(() => localStorage.getItem('dl.deck'))) === savedBefore);
    await p.click('#run'); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 1, null, { timeout: 60000 }); await settle(p);
    let out = await lastEntry(p).locator('.xq-out').innerText();
    check('it runs on the copy: the engine refuses the second ACE SPEC and says why', /one ACE SPEC card, and it already holds Unfair Stamp/.test(out), out.slice(0, 200));
    check('my draft is byte-for-byte what it was, in the editor and in storage', (await p.inputValue('#deck')) === before && (await p.evaluate(() => localStorage.getItem('dl.deck'))) === savedBefore);
    await p.evaluate(() => { document.getElementById('q').value = 'in_deck(ace_probe, C).'; }); await p.press('#q', 'Enter');
    await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 2, null, { timeout: 60000 }); await settle(p);
    out = await lastEntry(p).locator('.xq-out').innerText();
    check('nothing is left behind: the copy is gone after the run', /no deck named ace_probe/.test(out), out.slice(0, 160));
    await openPicker(p); await pick(p, 'budew-lillie-routes'); await p.locator('.pk-insert').click();
    await p.click('#run'); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 3, null, { timeout: 90000 }); await settle(p);
    await lastEntry(p).locator('details.full-report > summary').click();
    out = await lastEntry(p).locator('.xq-out').innerText();
    check('a second deck-changing example (a Lillie swap) also runs on my list’s copy', /Question: P\(in_play\(budew\)\)/.test(out) && /−1 Lillie, \+1 Boss/.test(out), out.slice(0, 160));   // B: the copy is named by its edit, and the shared assumptions are printed once
    check('and my draft is still untouched', (await p.inputValue('#deck')) === before);
    // a temporary copy never takes the name of my deck
    await p.fill('#deck-name', 'ace_probe'); await p.waitForTimeout(300);
    await openPicker(p); await pick(p, 'second-ace-spec');
    check('if my deck is named like the temporary copy, the copy is renamed', (await codeText(p)).startsWith('copy(ace_probe, ace_probe_x)') && (await codeText(p)).includes('remove(ace_probe_x'), await codeText(p));
    await p.keyboard.press('Escape');
    await p.fill('#deck-name', 'andrew_budew_swap');
    await openPicker(p); await p.selectOption('#pk-deck', 'riley');
    await pick(p, 'andrew-budew-ultra-ball');
    check('the fixed Worlds example gives its temporary copy a fresh name alongside my list', (await codeText(p)).startsWith('copy(andrew_worlds, andrew_budew_swap_x)'));
    await p.keyboard.press('Escape'); await p.fill('#deck-name', 'mine');
    await p.context().close();

    // ============================================================ the recipes
    p = await page(b, srv.url);
    await openPicker(p);
    for (const e of REC) {
      await pick(p, e.id); const det = await detailText(p);
      const shown = await p.locator('#pk-cmd-text').innerText();
      if (shown.trimEnd() !== command(e).trimEnd()) check('recipe ' + e.id + ' shows the exact command', false, shown.slice(0, 100));
      if (!/A recipe for a terminal/.test(det) || !/What it needs/i.test(det) || (await p.locator('.pk-insert').filter({ hasText: 'Insert' }).count()) !== 0) check('recipe ' + e.id + ' is a recipe, not insertable', false, det.slice(0, 100));
    }
    check('all 7 recipes show the exact command, with what they need, and cannot be inserted', true);
    await pick(p, 'paste-a-list');
    await p.click('#pk-copy'); await p.waitForTimeout(200);
    const clip = await p.evaluate(() => navigator.clipboard.readText());
    check('Copy command puts exactly the command on the clipboard (list rows and end. included)', clip === command(REC.find(e => e.id === 'paste-a-list')) && /1 Dreepy TWM 128\n59 Basic Fire Energy MEE 10\nend\./.test(clip), clip);
    check('and says so', /Copied/.test(await p.locator('.pk-copied').innerText()));
    await pick(p, 'odds-04'); await p.click('#pk-copy'); const clip2 = await p.evaluate(() => navigator.clipboard.readText());
    check('a recipe on the slice catalog says so and copies --catalog slice, with its stdin reply', /--catalog slice/.test(clip2) && /basics\(11\)\./.test(clip2) && /24-card slice catalog/.test(await detailText(p)), clip2.slice(0, 80));
    check('the session as recorded is available', /Raw R|196\/885/.test(await p.locator('.pk-trans').innerText()) || (await p.locator('.pk-trans summary').count()) === 1);
    // a copied command, executed, gives what the picker says you get
    const sh = execFileSync('/bin/sh', ['-c', clip2], { cwd: ROOT, stdio: ['ignore', 'pipe', 'ignore'] }).toString();
    check('the copied command runs as shown and gives the recorded session', norm(sh) === norm(REC.find(e => e.id === 'odds-04').observed.transcript), norm(sh).slice(0, 100));
    await p.context().close();

    // ============================================================ all 24, through the real UI, against the recorded results
    p = await page(b, srv.url);
    const bad = [], disagree = [], badChips = [], shown = {};
    for (const e of WS) {
      await openPicker(p); await pick(p, e.id); await p.locator('.pk-insert').click();
      if ((await p.inputValue('#q')) !== e.dsl) badChips.push(e.id + ' insertion');
      const body = await runDraft(p);
      if (e.id === 'odds-02') {
        check('the ten-card Hammer example shows its Lean badge',
          await lastEntry(p).locator('.lc-state[data-status="agreement"]').isVisible());
      }
      const answerChips = lastEntry(p).locator('.ex-chip');
      const variants = body.ok && body.result.status !== 'error' ? e.variations : [];
      if ((await answerChips.count()) !== variants.length) badChips.push(e.id + ' variation count');
      const origId = await lastEntry(p).getAttribute('data-id'), ent = () => p.locator('.entry[data-id="' + origId + '"]');   // B shows one answer at a time: the example's own answer is picked by id
      const summary = ent().locator(':scope > .row-sum');
      for (const v of variants) {
        const from = v.from.replace(/\{deck\}/g, 'riley'), to = v.to.replace(/\{deck\}/g, 'riley');
        const before = await p.locator('.entry:not(.story-card)').count();
        if (await summary.isVisible()) await summary.click();
        await p.locator('.entry[data-id="' + origId + '"] .ex-chip', { hasText: v.label }).click();     // one click runs the variation as a new turn
        await p.waitForFunction(n => document.querySelectorAll('.entry:not(.story-card) .xq-out').length > n, before, { timeout: 90000 }); await settle(p);
        if (flat(await lastEntry(p).locator('.xq-code').innerText()) !== flat(e.dsl.split(from).join(to))) badChips.push(e.id + ' ' + v.label);
      }
      if (await summary.isVisible()) await summary.click();
      const diffs = body.ok ? compare(e.observed, body.result) : ['reply not ok: ' + (body.message || body.stage)];
      if (diffs.length) bad.push(e.id + ': ' + diffs.join('; '));
      for (const c of (body.result && body.result.openingChecks) || []) if (c.status === 'disagreement') disagree.push(e.id);
      const txt = await ent().locator('.xq-out').innerText();
      shown[e.id] = txt;
      if (e.observed.status === 'false' && !/false/.test(txt)) bad.push(e.id + ': a false result is not shown as false');
      if (e.observed.status === 'error' && !/undefined|ACE SPEC/i.test(txt)) bad.push(e.id + ': the diagnostic is not shown');
      if (e.observed.status === 'values' && e.observed.rows.length > 1 && (await ent().locator('.xq-out tr').count()) !== e.observed.rows.length + 1) bad.push(e.id + ': several answers are not shown as rows');
      if (e.id === 'andrew-budew-ultra-ball') {
        const entry = ent(), estimates = entry.locator('.estimate-report');
        const summary = await entry.locator('.turn-summary').allInnerTexts();
        check('turn-one estimates show trial counts and intervals before opening the report',
          summary.length === 2 && summary.every(s => /10,?000 trials/.test(s) && /95% Wilson/.test(s)), summary);
        await entry.locator('details.full-report > summary').click();
        const labels = await estimates.locator('.est-h').allInnerTexts();
        const rates = await estimates.locator('tr:nth-child(2)').allInnerTexts();
        check('the Andrew swap shows two named turn-one estimates, each with trials and a Wilson interval',
          labels.length === 2 && labels.every(s => /10000 trials.*95% Wilson/.test(s)) &&
          /Worlds/i.test(labels[0]) && /−1 Budew, \+1 Ultra Ball/.test(labels[1]) &&   // B: the variant is named by its real edit
          
          /87\.13%.*86\.459%.*87\.772%/s.test(rates[0]) && /79\.19%.*78\.383%.*79\.974%/s.test(rates[1]), { labels, rates });
        const panels = entry.locator('.full-report .setup-coverage');
        check('one Full report shows both simulations’ setup coverage', await panels.count() === 2);
        for (const [i, copies] of [3, 4].entries()) {
          const panel = panels.nth(i);
          const used = await panel.locator('li[data-status="used"]').allInnerTexts();
          const unused = await panel.locator('li[data-status="unused"]').allInnerTexts();
          const unsupported = await panel.locator('li[data-status="unsupported"]').allInnerTexts();
          check('Full report identifies effects used, available and outside the model on deck ' + (i + 1),
            used.some(s => s.includes('Ultra Ball ×' + copies)) && used.some(s => s.includes('Poké Pad')) &&
            used.some(s => s.includes('Buddy-Buddy Poffin')) && unused.some(s => s.includes('Lillie')) &&
            unsupported.some(s => s.includes('Meowth ex')));
        }
      }
    }
    check('each successful example answer can refill the composer with each of its variations, and errors have none', badChips.length === 0, badChips);
    check('all 24 workspace examples, run through the picker and the page, give the recorded result', bad.length === 0, bad);
    check('no Lean check disagreed with the engine on any of them', disagree.length === 0, disagree);
    check('the lead example showed three rows', (await p.evaluate(() => 1)) && /Budew/.test(shown['riley-basic-pairs']) && /Dreepy/.test(shown['riley-basic-pairs']) && /Munkidori/.test(shown['riley-basic-pairs']));
    check('the empty result says false, as a result', /false/.test(shown['riley-no-three-of-basic']));
    await openPicker(p); await pick(p, 'andrew-budew-ultra-ball'); await p.locator('.pk-insert').click();
    const edited = (await p.inputValue('#q')).replaceAll('(budew)', '(dreepy)');
    await p.fill('#q', edited);
    const rerun = p.waitForResponse(r => r.url().endsWith('/api/explain') && r.request().method() === 'POST');
    await p.click('#run');
    const answer = await (await rerun).json();
    check('editing the target reruns both odds and both simulated decks', answer.query === edited &&
      answer.result.status === 'values' && answer.result.rows[0].every(c => c.display !== '28.48%' && c.display !== '15.74%') &&
      answer.result.setupCoverage.every(c => c.pilot === 'reach_basic_with_ultra(dreepy)'));
    await p.context().close();

    // ============================================================ the journey: several rows, change a condition, another deck
    p = await page(b, srv.url);
    await openPicker(p); await p.locator('.pk-insert').click();
    await p.click('#run'); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 1, null, { timeout: 60000 }); await settle(p);
    let e1 = lastEntry(p);
    const rows1 = await e1.locator('.xq-out tr').allInnerTexts();
    check('a question with several bindings shows one row each', rows1.length === 4 && /Card\s+Copies/.test(rows1[0]) && /Budew\s+2/.test(rows1[1]) && /Dreepy\s+4/.test(rows1[2]) && /Munkidori\s+2/.test(rows1[3]), rows1);
    await p.locator('.ex-chip', { hasText: 'Three or more copies' }).click();
    await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 2, null, { timeout: 60000 }); await settle(p);
    e1 = lastEntry(p);
    check('and the answer follows: only Dreepy has three or more', /Dreepy is a Basic Pokémon; Riley’s deck has 4 copies of Dreepy/.test(await e1.locator('.xq-en').innerText()));
    await e1.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(450);
    await e1.locator('.xq-opt', { hasText: 'Boming’s Excadrill list' }).first().click(); await settle(p);
    const want = execFileSync(path.join(ROOT, 'bin/pdl'), ['repl'], { input: "import(x, 'data/decks/boming-wang-worlds-2026.txt').\nfinalize(x).\nbasic(Card), in_deck(x, Card, Copies), Copies >= 3.\n", cwd: ROOT }).toString();
    const wantCards = [...want.matchAll(/Card = (\w+), Copies = (\d+)/g)].map(m => m[1] + ' ' + m[2]);
    const got = (await e1.locator('.xq-out tr').allInnerTexts()).slice(1).map(r => r.replace(/\s+/g, ' ').trim().toLowerCase().replace(/[’']/g, '').replace(/[^a-z0-9 ]+/g, '_').replace(/_ /g, ' '));
    check('run on another deck, the same question gives that deck’s own rows', (await e1.locator('.xq-code').innerText()).includes('boming_worlds') && wantCards.length >= 1 && got.length === wantCards.length, { got, wantCards });
    check('and the other choices in the question stayed (only the deck changed)', (await e1.locator('.xq-code').innerText()) === 'basic(Card), in_deck(boming_worlds, Card, Copies), Copies >= 3.');
    const restored = await runVariation(p, e1, 'Restore Copies >= 2');
    check('the next suggestion uses the deck selected in the last answer', flat(restored) === flat('basic(Card), in_deck(boming_worlds, Card, Copies), Copies >= 2.'), restored);
    await p.context().close();

    p = await page(b, srv.url);
    await useMine(p, MINE, 'my_locals'); await openPicker(p);
    await p.selectOption('#pk-deck', 'mine'); await p.locator('.pk-insert').click();
    const original = await p.inputValue('#q'), authored = original.slice(0,-1) + ', Copies >= 2.';
    await p.fill('#q', authored);
    check('editing an example keeps the composer focused on the authored query', await p.inputValue('#q') === authored && !await p.locator('#ex-ctx').count());
    check('editing the example draft offers no changes before its answer', await p.locator('.ex-chip').count() === 0);
    await runDraft(p);
    const v1 = await runVariation(p, lastEntry(p), 'Three or more copies');
    check('the suggestion uses the alias I ran and keeps my added condition', flat(v1) === flat('basic(Card), in_deck(my_locals, Card, Copies), Copies >= 3, Copies >= 2.'), v1);
    const v2 = await runVariation(p, lastEntry(p), 'Restore Copies >= 2');
    check('reversing the change from the next answer restores the authored query exactly', flat(v2) === flat(authored), v2);
    // "Edit and rerun" brings an answer's query, and the example behind it, back into the composer; then edit the operand
    await lastEntry(p).getByRole('button', { name: 'Edit and rerun' }).click();
    await p.fill('#q', authored.replace('Copies >= 2', 'Copies >= 20'));
    await runDraft(p);
    const v3 = await runVariation(p, lastEntry(p), 'Three or more copies');
    check('a variation targets the entire edited operand without changing an added occurrence', flat(v3) === flat(authored.replace('Copies >= 2', 'Copies >= 3')), v3);
    await openPicker(p); await p.locator('.pk-insert').click();
    const pasted = authored.replace('Copies >= 2', 'Copies >= 20');
    await p.fill('#q', pasted); await runDraft(p);
    const pastedVariation = await runVariation(p, lastEntry(p), 'Three or more copies');
    check('a single paste can extend an example operand and add a separate condition',
      flat(pastedVariation) === flat(pasted.replace('Copies >= 20', 'Copies >= 3')), pastedVariation);
    await p.context().close();

    // ============================================================ phone
    p = await page(b, srv.url, { phone: true });
    await p.tap('#ex-open'); await p.waitForSelector('#picker[open]');
    check('phone: the picker fills the screen and starts on the list', (await p.locator('#pk-body').getAttribute('data-pane')) === 'list' && (await p.locator('.pk-list').isVisible()) && !(await p.locator('.pk-detail').isVisible()));
    await p.locator('.pk-item').first().tap();
    check('phone: tapping an example shows it, with a way back', (await p.locator('.pk-detail').isVisible()) && (await p.locator('.pk-back').isVisible()) && (await p.locator('.pk-insert').boundingBox()).height >= 36);
    check('phone: nothing overflows sideways', await p.evaluate(() => { const d = document.getElementById('pk-detail'); return d.scrollWidth <= d.clientWidth + 1 && document.documentElement.scrollWidth <= window.innerWidth + 1; }));
    await p.locator('.pk-back').tap(); check('phone: back returns to the list', (await p.locator('.pk-list').isVisible()) && !(await p.locator('.pk-detail').isVisible()));
    await p.locator('.pk-chip', { hasText: 'Metrics' }).tap(); await p.locator('.pk-item').first().tap();
    await p.tap('#pk-copy'); await p.waitForTimeout(200);
    check('phone: a recipe can be copied', /Copied/.test(await p.locator('.pk-copied').innerText()) && (await p.evaluate(() => navigator.clipboard.readText())).startsWith('./bin/pdl repl'));
    await p.locator('.pk-back').tap(); await p.locator('.pk-chip', { hasText: 'All' }).tap(); await p.locator('.pk-item').first().tap(); await p.locator('.pk-insert').tap();
    check('phone: inserting closes the picker and shows the query box', !(await p.locator('#picker').evaluate(x => x.open)) && (await p.inputValue('#q')).startsWith('basic(Card)') && (await p.evaluate(() => document.getElementById('main').dataset.tab)) === 'console');
    await runDraft(p); await lastEntry(p).locator('.ex-chip').first().tap(); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length >= 2, null, { timeout: 60000 }); check('phone: a suggested change works by tap and runs at once', (await lastEntry(p).locator('.xq-code').innerText()).trim().endsWith('Copies >= 3.'));
    await p.context().close();
  } finally { await b.close(); srv.stop(); }
  console.log(fails ? fails + ' FAILED' : 'ALL PASSED');
  process.exit(fails ? 1 : 0);
})();
