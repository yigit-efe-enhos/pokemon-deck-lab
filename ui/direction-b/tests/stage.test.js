// Browser checks for the query stage (needs a running server and Playwright).
// Usage: node ui/direction-b/tests/stage.test.js [baseURL]   (PLAYWRIGHT=/path/to/playwright if not installed locally)
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const URL = process.argv[2] || 'http://127.0.0.1:4733/';
let fails = 0;
function check(name, ok, info) { console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : '  -> ' + JSON.stringify(info))); if (!ok) fails++; }
async function fresh(b, opts = {}) {
  const p = await b.newPage({ viewport: opts.viewport || { width: 1280, height: 800 }, reducedMotion: opts.reduced ? 'reduce' : 'no-preference', hasTouch: !!opts.touch });
  p.on('pageerror', e => { console.log('pageerror:', e.message); fails++; });
  await p.goto(URL); await p.waitForSelector('#q', { state: 'attached' }); await p.waitForTimeout(300);
  return p;
}
async function ask(p, q) {
  const n = await p.locator('.entry').count();
  await p.evaluate(q => { document.getElementById('q').value = q; }, q);
  await p.press('#q', 'Enter');
  await p.waitForFunction(n => document.querySelectorAll('.entry').length > n && !document.querySelector('.entry:last-child .pending'), n, { timeout: 60000 });
  return p.locator('.entry').last();
}
const S = e => e.evaluate(li => ({
  query: li.querySelector('.xq-code') ? li.querySelector('.xq-code').textContent : li.textContent,
  sentence: li.querySelector('.xq-en') ? li.querySelector('.xq-en').textContent : '',
  out: li.querySelector('.xq-out') ? li.querySelector('.xq-out').textContent : '',
  editable: [...li.querySelectorAll('.t.edt')].map(t => t.textContent),
  menuOpen: !!li.querySelector('.xq-menu') && !li.querySelector('.xq-menu').hidden,
  checked: [...li.querySelectorAll('.xq-opt[aria-selected=true] .lab')].map(x => x.textContent),
}));
// every rest arrow starts under its source term and ends above its sentence phrase
const arrowsAgree = e => e.evaluate(li => {
  const base = li.querySelector('.xq').getBoundingClientRect(), bad = [];
  li.querySelectorAll('.xq-arrows path[d]').forEach(path => {
    const id = path.dataset.id, nums = path.getAttribute('d').match(/-?[\d.]+/g).map(Number);
    const [ax, ay] = nums, bx = nums[6], by = nums[7] + 3;
    const src = li.querySelector(`.t[data-id="${id}"]`).getClientRects()[0], ph = li.querySelector(`.ph[data-id="${id}"]`).getClientRects()[0];
    const okA = ax >= src.left - base.left - 1 && ax <= src.right - base.left + 1;
    const okB = bx >= ph.left - base.left - 1 && bx <= ph.right - base.left + 1 && Math.abs(by - (ph.top - base.top)) < 6;
    if (!okA || !okB) bad.push(id);
  });
  return { n: li.querySelectorAll('.xq-arrows path[d]').length, bad };
});
async function idle(p) { await p.waitForFunction(() => !document.querySelector('.xq.intro') && !document.querySelector('.xq.flipping') && !document.querySelector('.xq-out.pending'), null, { timeout: 60000 }); }

(async () => {
  const b = await chromium.launch();
  // 1. Riley: hover, browse, select
  let p = await fresh(b);
  let e = await ask(p, 'prob(riley, kept_seven, in_hand(budew), P).');
  await idle(p);
  let s = await S(e);
  check('riley sentence', s.sentence === 'With Riley’s deck, the probability that my kept opening hand contains Budew is 28.48%.', s.sentence);
  check('riley exact', s.out.includes('80997/284381'), s.out);
  check('riley editable slots = real edits only (the deck now has alternatives too)', JSON.stringify(s.editable) === '["riley","kept_seven","in_hand(budew)"]', s.editable);
  check('riley arrows at rest attach', (await arrowsAgree(e)).n === 3 && (await arrowsAgree(e)).bad.length === 0, await arrowsAgree(e));
  await e.locator('.t[data-id="g0.2"]').hover(); await p.waitForTimeout(450);
  s = await S(e); check('hover opens menu', s.menuOpen && s.checked[0] === 'Budew', s);
  const dreepy = e.locator('.xq-opt', { hasText: 'Dreepy' }).first();
  // glide from the term to the option across the gap: the menu must stay open
  const bb = await dreepy.boundingBox();
  await p.mouse.move(bb.x + bb.width / 2, bb.y + bb.height / 2, { steps: 12 }); await p.waitForTimeout(400);
  s = await S(e);
  check('browsing keeps query/check/result', s.menuOpen && s.checked[0] === 'Budew' && s.sentence.includes('Budew is 28.48%') && s.query.includes('budew'), s);
  check('description keeps numeric spans after the full intro', await p.evaluate(() => Object.values(window.__lab.stages()).every(st => st.desc().terms.every(t => typeof t.start === 'number' && typeof t.end === 'number'))), null);
  await dreepy.click();
  // regression: after a played intro the first frames of an edit must keep the query row in order
  await p.waitForSelector('.entry.current .xq.flipping');
  await p.waitForTimeout(45);
  const rowOrder = await e.evaluate(li => [...li.querySelectorAll('.xq-actors .g.code')].filter(g => +g.style.opacity > .9 && !g.className.includes('r-glue')).map(g => ({ ch: g.textContent, x: +/translate\(([-\d.]+)px/.exec(g.style.transform)[1] })).sort((a, b) => a.x - b.x).map(g => g.ch).join(''));
  check('edit after intro: query row stays in order while it moves', rowOrder.startsWith('prob(riley,kept_seven,in_hand('), rowOrder);
  await idle(p);
  s = await S(e);
  check('select Dreepy updates query', s.query === 'prob(riley, kept_seven, in_hand(dreepy), P).', s.query);
  check('select Dreepy updates English + result', s.sentence.endsWith('contains Dreepy is 51.38%.') && s.out.includes('292215/568762'), s);
  check('arrows reattach after edit', (await arrowsAgree(e)).bad.length === 0, await arrowsAgree(e));
  // 2. keyboard: focus opens, Escape closes, arrows + Enter select
  await e.locator('.t[data-id="g0.1"]').focus(); await p.waitForTimeout(100);
  check('focus opens choices', (await S(e)).menuOpen);
  await p.keyboard.press('Escape'); check('Escape closes', !(await S(e)).menuOpen);
  await p.keyboard.press('ArrowDown'); check('ArrowDown reopens', (await S(e)).menuOpen);
  await p.keyboard.press('ArrowDown'); await p.keyboard.press('Enter'); await idle(p);
  s = await S(e);
  check('keyboard selects raw_seven', s.query === 'prob(riley, raw_seven, in_hand(dreepy), P).' && s.sentence.includes('first seven cards contain Dreepy'), s);
  // 3. rapid edits: the newest one wins
  await e.locator('.t[data-id="g0.2"]').hover(); await p.waitForTimeout(400);
  await e.locator('.xq-opt', { hasText: 'Budew' }).first().click();
  await e.locator('.t[data-id="g0.2"]').hover(); await p.waitForTimeout(400);
  await e.locator('.xq-opt', { hasText: 'Lillie’s Determination' }).first().click();
  await idle(p); await p.waitForTimeout(1500); await idle(p);
  s = await S(e);
  const cli = '/'; void cli;
  check('rapid edits end on the newest query', s.query === 'prob(riley, raw_seven, in_hand(lillies_determination), P).' && s.sentence.includes('Lillie’s Determination'), s);
  check('rapid edit result matches engine', s.out.includes('38962/97527') && s.sentence.includes('39.95%'), s);
  await p.close();

  // 4. nested and repeated terms, an edit inside the and()
  p = await fresh(b);
  e = await ask(p, 'prob(riley, draw(10), and(in_hand(budew), in_hand(dragapult_ex)), P).');
  await idle(p); s = await S(e);
  check('nested sentence', s.sentence === 'With Riley’s deck, the probability that my first 10 cards contain Budew and contain Dragapult ex is 12.31%.', s.sentence);
  await e.locator('.t[data-id="g0.2.1"]').hover(); await p.waitForTimeout(450);
  await e.locator('.xq-opt', { hasText: 'Drakloak' }).first().click(); await idle(p);
  s = await S(e);
  check('nested edit', s.query.includes('in_hand(drakloak)') && s.out.includes('109453/715198') && s.sentence.includes('contain Drakloak is 15.30%'), s);
  e = await ask(p, 'basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P), P > 3/10.');
  await idle(p); s = await S(e);
  check('repeated variable occurrences have distinct ids', await e.evaluate(li => li.querySelectorAll('.t').length === new Set([...li.querySelectorAll('.t')].map(t => t.dataset.id)).size), null);
  check('conjunction binds C and P', s.sentence.includes('Dreepy is a Basic Pokémon') && s.sentence.includes('51.38% is above 30%'), s.sentence);
  e = await ask(p, 'in_deck(riley, C, N).');
  await idle(p); s = await S(e);
  check('multiple results kept as rows', (await e.locator('.xq-out tr').count()) === 25, await e.locator('.xq-out tr').count());
  e = await ask(p, 'eval(riley, count(dreepy) / count(type(water)), V).');
  await idle(p); s = await S(e);
  check('division by zero: static diagnostic on the failed query', !s.sentence && /zero/i.test(s.out) && (await e.locator('.diagnostic-source').allTextContents()).join('') === 'count(type(water))', s);
  e = await ask(p, 'prob(riley, kept_seven, in_hand(budew, P).');
  s = await S(e); check('syntax diagnostic', !s.sentence && await e.locator('.err').isVisible() && await e.locator('.diagnostic-source').count() > 0, await e.textContent());
  await p.close();

  // 5. narrow viewport, long name; reduced motion
  p = await fresh(b, { viewport: { width: 360, height: 760 }, reduced: true, touch: true });
  await p.click('#tab-console');
  e = await ask(p, 'prob(riley, kept_seven, in_hand(lillies_determination), P).');
  await idle(p); s = await S(e);
  check('narrow: Lillie result', s.sentence.includes('Lillie’s Determination is 37.88%') && s.out.includes('861883/2275048'), s);
  check('narrow: no horizontal overflow', await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth && [...document.querySelectorAll('.xq')].every(x => x.scrollWidth <= x.clientWidth + 1)), null);
  check('narrow: arrows attach through wrapping', (await arrowsAgree(e)).bad.length === 0, await arrowsAgree(e));
  await e.locator('.t[data-id="g0.2"]').tap(); await p.waitForTimeout(150);
  check('touch opens choices', (await S(e)).menuOpen);
  check('narrow: menu inside viewport', await e.evaluate(li => { const r = li.querySelector('.xq-menu').getBoundingClientRect(); return r.left >= 0 && r.right <= window.innerWidth; }), null);
  await e.locator('.xq-opt', { hasText: 'Budew' }).first().tap(); await idle(p);
  s = await S(e); check('touch select', s.out.includes('80997/284381'), s.out);
  await p.close();
  await b.close();
  console.log(fails ? fails + ' FAILED' : 'ALL PASSED');
  process.exit(fails ? 1 : 0);
})();
