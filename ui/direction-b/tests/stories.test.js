// Browser journey for the first-run experience: pick a moment, run its question, browse and select
// alternatives, then try it on the player's own list and confirm that list survives.
// Starts its own server (real Lean checker).  Usage: node ui/direction-b/tests/stories.test.js
// (PLAYWRIGHT=/path/to/playwright if not installed locally). Needs `make` and the built checker.
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const { spawn, execFileSync } = require('child_process');
const net = require('net'), fs = require('fs'), os = require('os'), path = require('path');
const ROOT = path.resolve(__dirname, '..', '..', '..');
const RILEY = fs.readFileSync(path.join(ROOT, 'data/riley.txt'), 'utf8');
const STORIES = JSON.parse(fs.readFileSync(path.join(ROOT, 'data/stories.json'), 'utf8'));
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
// independent expectation: the engine's own CLI on a list file
function cli(listText, query) {
  const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'st-')), 'mine.txt'); fs.writeFileSync(f, listText);
  const out = execFileSync(path.join(ROOT, 'bin/pdl'), ['repl'], { input: `import(mine, '${f}').\nfinalize(mine).\n${query}\n`, cwd: ROOT }).toString();
  const m = /P = (\d+(?:\/\d+)?)\s+\(([\d.]+)%\)/.exec(out); return { fraction: m[1], percent: (+m[2]).toFixed(2) + '%' };
}

const settle = p => p.waitForFunction(() => !document.querySelector('.xq.intro') && !document.querySelector('.xq.flipping') && !document.querySelector('.xq-out.pending') && !document.querySelector('.lc-wait'), null, { timeout: 90000 });
const last = p => p.locator('.entry:not(.story-card)').last();
const read = e => e.evaluate(li => ({
  query: li.querySelector('.xq-code').textContent, english: li.querySelector('.xq-en').textContent,
  exact: (li.querySelector('.xq-out .exact b') || {}).textContent, lean: [...li.querySelectorAll('.lc-state')].map(x => x.textContent.replace(/^\S\s*/, '')),
  checked: [...li.querySelectorAll('.xq-opt[aria-selected=true] .lab')].map(x => x.textContent), menu: !!li.querySelector('.xq-menu') && !li.querySelector('.xq-menu').hidden,
  trail: [...li.querySelectorAll('.story-trail tr')].slice(1).map(r => [...r.children].map(c => c.textContent.trim()).join(' | '))
}));
async function pick(p, e, role, optionText, { browseFirst = false } = {}) {
  await e.locator('.t.r-' + role + '.edt').first().hover(); await p.waitForTimeout(420);
  const opt = e.locator('.xq-opt', { hasText: optionText }).first();
  await opt.scrollIntoViewIfNeeded();
  const bb = await opt.boundingBox();
  await p.mouse.move(bb.x + bb.width / 2, bb.y + bb.height / 2, { steps: 10 }); await p.waitForTimeout(300);
  let seen = null; if (browseFirst) seen = await read(e);
  await opt.click(); await settle(p);
  return seen;
}
async function openMoment(p, title) { await p.locator('.moment', { hasText: title }).first().click(); await p.waitForSelector('.story-card:last-child, .story-card'); }

(async () => {
  const srv = await server(), b = await chromium.launch();
  try {
    // ---- the data is the contract: the brief's expectations, run through the browser's own path
    const total = STORIES.stories.reduce((n, s) => n + s.steps.reduce((m, st) => m + st.expect.length, 0), 0);
    check('story data has expectations for every step', total === 12, total);

    // ---- first visit: moments are the front door; the default list is untouched
    let p = await b.newPage({ viewport: { width: 1280, height: 900 } });
    p.on('pageerror', e => { console.log('pageerror:', e.message); fails++; });
    await p.goto(srv.url); await p.waitForSelector('.moment', { timeout: 20000 });
    check('first visit: three moments offered (the trade, the Prize question, Brent), gallery open', (await p.locator('.moment').count()) === 3 && await p.locator('#moments').evaluate(d => d.open));
    check('first visit: Riley is on show as an example, the player’s own deck is blank', (await p.inputValue('#deck-view')).includes('Riley McKay') && (await p.inputValue('#deck')) === '' && (await p.inputValue('#deck-name')) === 'mine' && (await p.evaluate(() => window.__lab.view())) === 'riley');
    await p.locator('.moment').first().focus(); await p.keyboard.press('Enter');
    await p.waitForSelector('.story-card');
    check('moment opens by keyboard; focus lands on Run', await p.evaluate(() => document.activeElement.classList.contains('story-run')));

    // ---- story 1: the trade. It leads with the call to make, and the Prize tangent is its own moment
    const card = await p.locator('.story-card').first().textContent();   // B: the match context sits behind a disclosure
    check('card: leads with the call to make', /Would you cut the fourth Ultra Ball for a second Budew\?/.test(card) && /one Budew and four Ultra Ball/.test(card), card.slice(0, 300));
    check('card: the trade story carries no Prize tangent (that is its own moment)', !/Prize/i.test(card), card.slice(0, 600));
    check('card: offers the two choices', (await p.locator('.story-card .an-pick button').count()) === 2);
    const links = await p.locator('.story-card a').evaluateAll(as => as.map(a => ({ t: a.textContent, h: a.href, rel: a.rel, target: a.target })));
    check('card: sources link out safely', links.length >= 3 && links.every(l => l.target === '_blank' && /noopener/.test(l.rel)), links);
    check('card: both lists link to their sources', links.some(l => /labs\.limitlesstcg\.com\/0070\/player\/3196/.test(l.h)) && links.some(l => /tournaments\/515\/decklists/.test(l.h)));

    // ---- run it: the normal path, animated, with its Lean check
    await p.locator('.story-run').click();
    await p.waitForSelector('.xq.intro'); check('the question plays the v5 animation', true);
    await settle(p);
    let e = last(p), r = await read(e);
    check('answer: NAIC list, Budew, 15.74%', r.query === 'prob(andrew_naic, kept_seven, in_hand(budew), P).' && r.english === 'With Andrew’s NAIC list, the probability that my kept opening hand contains Budew is 15.74%.', r);
    check('answer: exact fraction and a Lean check on it', r.exact === '682689/4338220' && r.lean.length === 1 && r.lean[0] === 'Checked by Lean', r);
    await e.locator('.lc-why').click();
    check('Why? names the list and the same fraction', /Andrew’s NAIC list/.test(await e.locator('.lc-panel:not([hidden])').innerText()) && (await e.locator('.lc-panel:not([hidden])').innerText()).includes('682689/4338220'));

    // ---- browse an alternative without changing anything; then select it
    await e.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(420);
    const worlds = e.locator('.xq-opt', { hasText: 'Andrew’s Worlds list' }).first(), wb = await worlds.boundingBox();
    check('deck choices: both lists and the player’s own, labelled', (await e.locator('.xq-opt .lab').allInnerTexts()).join('|') === 'Andrew’s NAIC list|Andrew’s Worlds list|my list', await e.locator('.xq-opt .lab').allInnerTexts());
    await p.mouse.move(wb.x + wb.width / 2, wb.y + wb.height / 2, { steps: 12 }); await p.waitForTimeout(350);
    r = await read(e);
    check('browsing: menu open, NAIC still checked, answer and Lean check unchanged', r.menu && r.checked[0] === 'Andrew’s NAIC list' && r.exact === '682689/4338220' && r.english.endsWith('15.74%.') && r.lean[0] === 'Checked by Lean', r);
    await worlds.click(); await settle(p); r = await read(e);
    check('selected: Worlds list, 28.48%, Lean agrees on the new answer', r.query.includes('andrew_worlds') && r.english.endsWith('contains Budew is 28.48%.') && r.exact === '80997/284381' && r.lean[0] === 'Checked by Lean', r);
    const open = await e.locator('.lc-panel:not([hidden])').innerText();
    check('the open Why? followed the edit to the new answer', open.includes('80997/284381') && /Andrew’s Worlds list/.test(open) && !open.includes('682689'), open);

    // ---- both sides of the trade, by switching the card in the sentence
    await pick(p, e, 'event', 'Ultra Ball'); r = await read(e);
    check('Worlds + Ultra Ball: 29.78%', r.exact === '677615/2275048' && r.english.endsWith('contains Ultra Ball is 29.78%.') && r.lean[0] === 'Checked by Lean', r);
    await pick(p, e, 'deck', 'Andrew’s NAIC list'); r = await read(e);
    check('NAIC + Ultra Ball: 37.70%', r.exact === '81765/216911' && r.english.endsWith('contains Ultra Ball is 37.70%.') && r.lean[0] === 'Checked by Lean', r);
    check('what you’ve tried keeps each side of the trade', JSON.stringify(r.trail.map(t => t.split(' | ').slice(1).join(' | ').replace(/\s*✓/, ''))) === JSON.stringify(['holds Budew | 15.74%', 'holds Budew | 28.48%', 'holds Ultra Ball | 29.78%', 'holds Ultra Ball | 37.70%']), r.trail);

    // ---- the player's own list: it is offered, used on request, and never changed
    const mine = RILEY.replace('3 Fire Energy MEE 10', '2 Fire Energy MEE 10').replace('3 Ultra Ball MEG 131', '4 Ultra Ball MEG 131');
    await p.click('#deck-pick'); await p.locator('.dm-o', { hasText: 'My deck' }).click();   // the dropdown: a player with answers on the page no longer sees the first-visit doors
    await p.fill('#deck-name', 'mine'); await p.fill('#deck', mine);
    await p.waitForFunction(() => /accepts this list/.test(document.getElementById('issues').textContent), null, { timeout: 30000 });
    await p.waitForFunction(() => !document.querySelector('.story-mine').disabled);
    check('my list: button names the list and promises not to change it', /Try it on my list \(mine\)/.test(await p.locator('.story-mine').innerText()) && /never changes it/.test(await p.locator('.story-mine-note').innerText()));
    await p.locator('.story-mine').click(); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length === 2); await settle(p);
    e = last(p); r = await read(e);
    const want = cli(mine, 'prob(mine, kept_seven, in_hand(ultra_ball), P).');
    check('my list: the card from the last run carries over', r.query === 'prob(mine, kept_seven, in_hand(ultra_ball), P).' && r.english.startsWith('With my list,'), r);
    check('my list: the answer is the engine’s own, exactly', r.exact === want.fraction && r.english.endsWith(want.percent + '.') && r.lean[0] === 'Checked by Lean', { r, want });
    check('my list: the editor still holds exactly the player’s list', (await p.inputValue('#deck')) === mine && (await p.inputValue('#deck-name')) === 'mine');
    await pick(p, e, 'deck', 'Andrew’s Worlds list'); r = await read(e);
    check('from my list the deck slot still reaches the story lists', r.query.includes('andrew_worlds') && r.exact === '677615/2275048', r);
    await p.reload(); await p.waitForSelector('.entry.current .xq-out', { timeout: 30000 });   // B shows one answer at a time await p.waitForTimeout(600);
    check('after a reload the player’s list survives', (await p.inputValue('#deck')) === mine && (await p.inputValue('#deck-name')) === 'mine');
    check('after a reload the story and its answers are restored with their checks', (await p.locator('.story-card').count()) === 1 && (await p.locator('.entry:not(.story-card) .lc-state').count()) === 2 && (await p.locator('.lc-state').first().innerText()).includes('Checked by Lean'));
    // a typed question can name a story list
    await p.fill('#q', 'prob(andrew_worlds, kept_seven, in_hand(budew), P).'); await p.press('#q', 'Enter');
    await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length === 3); await settle(p);
    r = await read(last(p)); check('typing a story list’s name works in the console', r.exact === '80997/284381' && r.english.includes('Andrew’s Worlds list'), r);

    // ---- a list that is not ready cannot be used, and is not touched
    const short = mine.replace('4 Dreepy TWM 128', '3 Dreepy TWM 128');
    await p.fill('#deck', short);
    await p.waitForFunction(() => /isn’t ready yet/.test(document.querySelector('.story-mine-note').textContent), null, { timeout: 30000 });
    check('an invalid list disables “my list” and says why', /isn’t ready yet/.test(await p.locator('.story-mine-note').last().textContent()));   // B: shown as the disabled button's tooltip
    // B: a restored session shows its answers; the moment comes back from the header link
    await p.click('#moments-btn'); await p.locator('.moment').first().click(); await p.waitForSelector('.story-card.story-show');
    await p.locator('.story-card.story-show .story-run').click(); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length === 4); await settle(p);
    r = await read(last(p));
    check('the story still runs, without offering the invalid list', r.exact === '682689/4338220' && !(await p.locator('.xq-opt .lab').allInnerTexts().catch(() => [])).includes('my list'));
    check('the invalid list is exactly as the player left it', (await p.inputValue('#deck')) === short);

    // Follow Andrew's second step through the same browser route, then edit its card and deck.
    await p.click('#moments-btn'); await p.locator('.moment', { hasText: 'both Budew to be Prized' }).click(); await p.waitForSelector('.story-card.story-show');
    const prizeCard = await p.locator('.story-card.story-show').textContent(), prizeLinks = await p.locator('.story-card.story-show a').evaluateAll(as => as.map(a => ({ h: a.href, rel: a.rel, target: a.target })));
    check('the Prize moment is its own runnable question, with the Game 2 footage timestamped', /How rare is it for both Budew to be Prized/.test(prizeCard) && prizeLinks.every(l => l.target === '_blank' && /noopener/.test(l.rel)) && prizeLinks.some(l => /KQ-32rHXKM8&t=1878s/.test(l.h)), prizeLinks);
    await p.locator('.story-card.story-show .story-run').click();
    await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length === 5);
    await settle(p);
    e = last(p); r = await read(e);
    check('Prize answer on Andrew’s Worlds list is exact', r.query === 'prob(andrew_worlds, prizes, exactly(2, budew), P).' &&
      r.english.endsWith('my six Prize cards contain exactly 2 copies of Budew is 0.78%.') &&
      r.exact === '1525380/195938509' && r.lean[0] === 'Checked by Lean', r);
    await e.locator('.lc-why').click();
    const prizeWhy = await e.locator('.lc-panel:not([hidden])').innerText();
    check('Why? explains deal order and the resolved-deck comparison',
      /Andrew’s Worlds list/.test(prizeWhy) && /then set aside six Prize cards/.test(prizeWhy) &&
      /independently counted the qualifying deals/.test(prizeWhy) && /same exact fraction/.test(prizeWhy), prizeWhy);
    await pick(p, e, 'event', 'Ultra Ball');
    r = await read(e);
    check('Prize answer can edit the card', r.query.includes('exactly(2, ultra_ball)') &&
      r.exact === '5128848825/213181097792', r);
    check('Prize trail keeps both events', (await e.locator('.story-trail th').allInnerTexts()).join('|') === 'List|Event|Answer' &&
      r.trail.some(row => row.includes('2 copies of Budew in Prizes')) &&
      r.trail.some(row => row.includes('2 copies of Ultra Ball in Prizes')), r.trail);
    await pick(p, e, 'event', 'Budew');
    await pick(p, e, 'deck', 'Andrew’s NAIC list');
    r = await read(e);
    check('Prize answer can edit the deck and show zero', r.query.includes('andrew_naic, prizes, exactly(2, budew)') &&
      r.exact === '0' && r.english.endsWith('0.00%.'), r);
    await p.close();

    // ---- story 2: the Round 3 observation and the semifinal comparison stay separate
    p = await b.newPage({ viewport: { width: 1280, height: 900 } });
    p.on('pageerror', e2 => { console.log('pageerror:', e2.message); fails++; });
    await p.goto(srv.url); await p.waitForSelector('.moment');
    await openMoment(p, 'Four Poffin and none');
    let c1 = await p.locator('.story-card').last().textContent();
    const l1 = await p.locator('.story-card').last().locator('a').evaluateAll(as => as.map(a => a.href));
    check('Round 3: Madsen, Game 2, no Poffin, recovered', /Round 3, Game 2/.test(c1) && /Oscar Madsen/.test(c1) && /no Buddy-Buddy Poffin in his opening hand/.test(c1) && /Recon Directive/.test(c1), c1);
    check('Round 3: footage and recap are Round 3’s, not the semifinal’s', l1.some(h => /iEM8bQbnA90&t=15560s/.test(h)) && l1.some(h => /#round-3-tonisson-vs-madsen/.test(h)) && !l1.some(h => /qwBID2ApsOY|top-4/.test(h)), l1);
    await p.locator('.story-run').click(); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length === 1); await settle(p);
    e = last(p); r = await read(e);
    check('Round 3 answer: a kept seven misses Poffin 62.12%', r.english === 'With Brent’s Worlds list, the probability that my kept opening hand does not contain Buddy-Buddy Poffin is 62.12%.' && r.exact === '1413165/2275048' && r.lean[0] === 'Checked by Lean', r);
    await p.locator('.story-next').click(); await settle(p);
    await p.waitForFunction(() => document.querySelectorAll('.story-card').length === 2);
    const c2 = await p.locator('.story-card').last().textContent(), l2 = await p.locator('.story-card').last().locator('a').evaluateAll(as => as.map(a => a.href));
    check('semifinal: Top 4 against Andrew, with none of Round 3’s facts', /Top 4 \(semifinal\)/.test(c2) && /Andrew Hedrick/.test(c2) && /Crushing Hammer flips/.test(c2) && /different match from Round 3/.test(c2) && !/Madsen|Recon Directive|Game 2/.test(c2), c2);
    check('semifinal: footage and recap are the semifinal’s', l2.some(h => /qwBID2ApsOY&t=36875s/.test(h)) && l2.some(h => /#top-4-tonisson-vs-hedrick/.test(h)) && !l2.some(h => /iEM8bQbnA90|round-3/.test(h)), l2);
    await p.locator('.story-card').last().locator('.story-run').click(); await p.waitForFunction(() => document.querySelectorAll('.entry:not(.story-card) .xq-out').length === 2); await settle(p);
    e = last(p); r = await read(e);
    check('semifinal answer: Brent, Poffin, 37.88%', r.exact === '861883/2275048' && r.english.endsWith('contains Buddy-Buddy Poffin is 37.88%.') && r.lean[0] === 'Checked by Lean', r);
    await pick(p, e, 'deck', 'Andrew’s Worlds list'); r = await read(e);
    check('the two lists tie on Poffin', r.exact === '861883/2275048' && r.english.startsWith('With Andrew’s Worlds list'), r);
    await e.locator('.t.r-event.edt').first().focus(); await p.keyboard.type('ul');
    check('type-ahead: "ul" lands on Ultra Ball', (await e.locator('.xq-opt.active .lab').innerText()) === 'Ultra Ball');
    await p.keyboard.press('Enter'); await settle(p); r = await read(e);
    check('Andrew on Ultra Ball: 29.78%', r.exact === '677615/2275048' && r.english.endsWith('29.78%.'), r);
    await pick(p, e, 'deck', 'Brent’s Worlds list'); r = await read(e);
    check('Brent on Ultra Ball: 37.88%', r.exact === '861883/2275048' && r.english.startsWith('With Brent’s Worlds list') && r.english.endsWith('contains Ultra Ball is 37.88%.'), r);
    // rapid switching: only the newest answer survives, with its own check
    await e.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(420); await e.locator('.xq-opt', { hasText: 'Andrew’s Worlds list' }).first().click();
    await e.locator('.t.r-deck.edt').hover(); await p.waitForTimeout(300); await e.locator('.xq-opt', { hasText: 'Brent’s Worlds list' }).first().click();
    await p.waitForTimeout(2500); await settle(p); r = await read(e);
    check('rapid switching ends on the newest list with a matching check', r.query.includes('brent_worlds') && r.exact === '861883/2275048' && r.lean.length === 1 && r.lean[0] === 'Checked by Lean', r);
    await p.close();

    // ---- a phone opens on the moments, not on an empty editor
    p = await b.newPage({ viewport: { width: 390, height: 800 }, hasTouch: true });
    await p.goto(srv.url); await p.waitForSelector('.moment', { timeout: 20000 });
    check('phone first visit: opens on Queries with the moments in view', await p.evaluate(() => document.getElementById('main').dataset.tab === 'console' && document.querySelector('.moment').getBoundingClientRect().top < window.innerHeight));
    await p.locator('.moment').first().tap(); await p.waitForSelector('.story-card');
    check('phone: no horizontal overflow on the story card', await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1));
    await p.close();
  } finally { await b.close(); srv.stop(); }
  console.log(fails ? fails + ' FAILED' : 'ALL PASSED');
  process.exit(fails ? 1 : 0);
})();
