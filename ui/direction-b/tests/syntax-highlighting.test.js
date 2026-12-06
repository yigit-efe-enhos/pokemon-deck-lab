// Run with `node ui/direction-b/tests/syntax-highlighting.test.js [baseURL]`.
// PLAYWRIGHT and PYTHON can point to local executables or installations.
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const { readFileSync } = require('node:fs');
const net = require('node:net');
const path = require('node:path');
const { setTimeout: delay } = require('node:timers/promises');
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');

const ROOT = path.resolve(__dirname, '../../..');
const EXAMPLES = JSON.parse(readFileSync(path.join(ROOT, 'data/examples.json'), 'utf8')).examples;
const EXAMPLE = EXAMPLES.find(row => row.id === 'riley-basic-pairs');
const RECIPE = EXAMPLES.find(row => row.id === 'odds-04');
const QUERY = 'prob(riley, kept_seven,\n  in_hand(budew), P).';
const QUERY_KEYWORDS = ['prob', 'kept_seven', 'in_hand'];
const DESKTOP = { viewport: { width: 1280, height: 900 } };
const PHONE = { viewport: { width: 360, height: 760 }, isMobile: true, hasTouch: true };
const MOD = process.platform === 'darwin' ? 'Meta' : 'Control';

async function startServer() {
  const port = await new Promise((resolve, reject) => {
    const listener = net.createServer();
    listener.once('error', reject);
    listener.listen(0, '127.0.0.1', () => {
      const { port } = listener.address();
      listener.close(error => error ? reject(error) : resolve(port));
    });
  });
  const server = spawn(process.env.PYTHON || 'python3', ['ui/direction-b/server.py'], {
    cwd: ROOT,
    env: { ...process.env, PORT: String(port), PDL_OPENING_EVAL: '', PYTHONDONTWRITEBYTECODE: '1' },
    stdio: ['ignore', 'ignore', 'pipe'],
  });
  let diagnostics = '';
  server.on('error', error => { diagnostics += String(error); });
  server.stderr.on('data', chunk => { diagnostics += String(chunk); });
  const url = `http://127.0.0.1:${port}/`;
  for (let tries = 0; tries < 300 && server.exitCode === null; tries++) {
    try {
      const response = await fetch(new URL('/api/riley', url), { signal: AbortSignal.timeout(1000) });
      if (response.ok) return { url, stop: () => server.kill() };
    } catch {
      if (diagnostics && server.pid === undefined) break;
    }
    await delay(100);
  }
  server.kill();
  throw new Error(`Workspace server failed to start: ${diagnostics}`);
}

async function withPage(browser, url, opts, reducedMotion, run) {
  const context = await browser.newContext({
    ...opts, reducedMotion, permissions: ['clipboard-read', 'clipboard-write'],
  });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  try {
    await page.addInitScript(() => {
      window.seenStageMotion = false;
      addEventListener('DOMContentLoaded', () => {
        new MutationObserver(records => {
          for (const record of records) {
            if (record.target.matches?.('.xq.intro, .xq.flipping')) window.seenStageMotion = true;
            for (const node of record.addedNodes) {
              if (node.matches?.('.xq-actors .g') || node.querySelector?.('.xq-actors .g')) {
                window.seenStageMotion = true;
              }
            }
          }
        }).observe(document.body, { subtree: true, childList: true, attributes: true, attributeFilter: ['class'] });
      });
    });
    await page.goto(url);
    if (opts.hasTouch) await page.locator('#tab-console').tap();
    await page.locator('#q').waitFor({ state: 'visible' });
    await page.locator('#ex-open').waitFor({ state: 'visible' });
    await page.evaluate(() => document.fonts.ready);
    await run(page, Boolean(opts.hasTouch));
    assert.deepEqual(errors, []);
  } finally {
    await context.close();
  }
}

async function words(scope) {
  return scope.locator('.dsl-keyword').allTextContents();
}

async function selection(input, start, end = start, direction = 'none') {
  await input.evaluate((el, [left, right, way]) => el.setSelectionRange(left, right, way), [start, end, direction]);
}

async function field(input) {
  return input.evaluate(el => ({
    value: el.value, start: el.selectionStart, end: el.selectionEnd,
    focused: document.activeElement === el, direction: el.selectionDirection,
  }));
}

async function editor(page, touch) {
  const input = page.getByRole('textbox', { name: 'Query', exact: true });
  const mirror = page.locator('#q-highlight');
  assert.equal(await input.evaluate(el => el.tagName), 'TEXTAREA');
  assert.equal(await mirror.getAttribute('aria-hidden'), 'true');
  let submitted = 0;
  page.on('request', request => { if (new URL(request.url()).pathname === '/api/explain') submitted++; });

  await input.pressSequentially('pro');
  assert.deepEqual(await words(mirror), []);
  await input.pressSequentially('b(riley, kept_seven,');
  await input.press('Shift+Enter');
  await input.pressSequentially('  and(in_hand(budew), in_hand(dreepy)), P');
  const unfinished = 'prob(riley, kept_seven,\n  and(in_hand(budew), in_hand(dreepy)), P';
  assert.equal(await input.inputValue(), unfinished);
  assert.equal(await mirror.textContent(), unfinished);
  assert.deepEqual(await words(mirror), ['prob', 'kept_seven', 'and', 'in_hand', 'in_hand']);
  const colors = await mirror.evaluate(el => [getComputedStyle(el.querySelector('.dsl-keyword')).color, getComputedStyle(el).color]);
  assert.notEqual(colors[0], colors[1], 'keyword has a distinct display color');
  assert.notEqual(colors[0], 'rgba(0, 0, 0, 0)', 'keyword is visibly colored');
  assert.equal((await field(input)).focused, true);

  const budew = unfinished.indexOf('budew');
  await selection(input, budew, budew + 5, 'backward');
  assert.deepEqual(await field(input), {
    value: unfinished, start: budew, end: budew + 5, focused: true, direction: 'backward',
  });
  await input.pressSequentially('dreepy');
  assert.equal((await field(input)).start, budew + 6);
  await input.press('ArrowLeft');
  await input.pressSequentially('x');
  const edited = unfinished.replace('budew', 'dreepxy');
  assert.equal(await input.inputValue(), edited);
  assert.equal((await field(input)).start, budew + 6);
  assert.deepEqual(await words(mirror), ['prob', 'kept_seven', 'and', 'in_hand', 'in_hand']);

  await input.press(`${MOD}+a`);
  await input.press(`${MOD}+c`);
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), edited);
  const pasted = "% prob(riley, kept_seven, in_hand(budew), P).\ncount(prob, basic, N),\ncount(riley, 'prob', Q), probable(riley, raw_seventy, T";
  await page.evaluate(text => navigator.clipboard.writeText(text), pasted);
  await input.press(`${MOD}+v`);
  assert.equal(await input.inputValue(), pasted);
  assert.equal(await mirror.textContent(), pasted);
  assert.deepEqual(await words(mirror), ['count', 'basic', 'count'], 'comment, quoted atom, deck name and longer names stay plain');
  assert.equal(submitted, 0, 'intermediate input never went to the engine');

  // Long lines must wrap at the native caret and scroll together with the visual layer.
  const head = `prob(riley, raw_seven, in_hand(${`long_atom_`.repeat(40)}), P),\n`;
  const middle = '  count(riley, basic, N),\n'.repeat(22);
  const last = 'prob(riley, raw_seven, in_hand(budew), P';
  const long = head + middle + last;
  await input.fill(long);
  await input.evaluate(el => { el.scrollTop = 0; });
  await page.waitForFunction(() => {
    const q = document.querySelector('#q');
    const first = document.querySelector('#q-highlight .dsl-keyword');
    return Math.abs(first.getBoundingClientRect().top - q.getBoundingClientRect().top) < 35;
  });
  const top = await page.evaluate(() => {
    const q = document.querySelector('#q');
    const tokens = document.querySelectorAll('#q-highlight .dsl-keyword');
    const first = tokens[0].getBoundingClientRect();
    const nextLine = tokens[3].getBoundingClientRect();
    return {
      keywordTop: first.top, firstLineHeight: first.height, nextTop: nextLine.top,
      clientWidth: q.clientWidth, scrollWidth: q.scrollWidth, clientHeight: q.clientHeight, scrollHeight: q.scrollHeight,
    };
  });
  assert(top.scrollHeight > top.clientHeight + 100, 'textarea reaches its height cap and scrolls');
  assert(top.scrollWidth <= top.clientWidth + 1, 'long identifiers wrap without horizontal scroll');
  assert(top.nextTop - top.keywordTop > top.firstLineHeight * 2, 'long first line wraps into several visual rows');
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1));

  await input.evaluate(el => { el.scrollTop = el.scrollHeight; });
  await page.waitForFunction(initial => {
    const q = document.querySelector('#q');
    const first = document.querySelector('#q-highlight .dsl-keyword');
    return q.scrollTop > 100 && Math.abs(initial - first.getBoundingClientRect().top - q.scrollTop) < 2;
  }, top.keywordTop);
  await input.scrollIntoViewIfNeeded();
  const target = await mirror.locator('.dsl-keyword').filter({ hasText: /^prob$/ }).last().evaluate(word => {
    const first = word.firstChild;
    const r = document.createRange();
    r.setStart(first, 0);
    r.setEnd(first, 1);
    const { x, y, width, height } = r.getBoundingClientRect();
    return { x: x + width * 0.25, y: y + height / 2 };
  });
  assert.equal(await page.evaluate(({ x, y }) => document.elementFromPoint(x, y)?.id, target), 'q');
  if (touch) await page.touchscreen.tap(target.x, target.y);
  else await page.mouse.click(target.x, target.y);
  const caret = await field(input);
  assert.equal(caret.focused, true);
  assert.equal(caret.start, caret.end);
  assert(caret.start === long.lastIndexOf(last) || caret.start === long.lastIndexOf(last) + 1,
    `native caret lands on the visible token at the bottom, got ${caret.start}`);
}

async function waitForResult(page, fraction) {
  await page.waitForFunction(expected => {
    const entry = [...document.querySelectorAll('.entry:not(.story-card)')].at(-1);
    return entry?.querySelector('.xq-out .exact b')?.textContent === expected &&
      !entry.querySelector('.intro, .flipping, .xq-out.pending');
  }, fraction, { timeout: 60000 });
}

async function stage(page, touch) {
  const input = page.locator('#q');
  const entry = page.locator('.entry:not(.story-card)').last();
  await input.fill(QUERY);
  await input.press('Enter');
  assert.equal(await input.inputValue(), '');
  assert.equal(await page.locator('#q-highlight').textContent(), '');
  if (!touch) {
    await entry.locator('.xq.intro .xq-actors .g.code').first().waitFor({ state: 'attached' });
    const color = await entry.evaluate(el => {
      const keyword = el.querySelector('.xq-code .dsl-keyword');
      const glyph = el.querySelector('.xq-actors .g.code');
      return { text: glyph.textContent, token: getComputedStyle(keyword).color, clone: getComputedStyle(glyph).color };
    });
    assert.equal(color.text, 'p');
    assert.equal(color.clone, color.token, 'intro glyph preserves the color of the source keyword');
  }
  await waitForResult(page, '80997/284381');
  const code = entry.locator('.xq-code');
  assert.equal(await code.textContent(), QUERY);
  assert.deepEqual(await words(code), QUERY_KEYWORDS);
  assert.equal(await entry.locator('.xq-en').textContent(), 'With Riley’s deck, the probability that my kept opening hand contains Budew is 28.48%.');
  assert.equal(await entry.locator('.xq-en .dsl-keyword').count(), 0);
  assert.equal(await entry.locator('.xq-static').count(), touch ? 1 : 0);
  assert.equal(await page.evaluate(() => window.seenStageMotion), !touch);
  const keyword = code.locator('.t.edt .dsl-keyword').filter({ hasText: /^in_hand$/ });
  if (touch) await keyword.tap();
  else await keyword.hover();
  await entry.locator('.xq-menu').waitFor({ state: 'visible' });
  await entry.locator('.xq-opt', { hasText: 'Dreepy' }).first().click();
  await waitForResult(page, '292215/568762');
  assert.equal(await code.textContent(), QUERY.replace('budew', 'dreepy'));
  assert.deepEqual(await words(code), QUERY_KEYWORDS);
  assert.equal(await page.evaluate(() => window.seenStageMotion), !touch);

  const broken = QUERY.slice(0, -2);
  await input.fill(broken);
  await input.press('Enter');
  await entry.locator('.err').waitFor({ state: 'visible' });
  const fallback = entry.locator('.q .code');
  assert.equal(await fallback.textContent(), broken);
  assert.deepEqual(await words(fallback), QUERY_KEYWORDS);
}

async function examples(page, touch) {
  const launch = page.locator('#ex-open');
  if (touch) await launch.tap();
  else await launch.click();
  await page.locator('.pk-item[data-id="riley-basic-pairs"]').click();
  const code = page.locator('#pk-detail .pk-code').first();
  assert.equal(await code.textContent(), EXAMPLE.dsl);
  assert.deepEqual(await words(code), ['basic', 'in_deck']);
  assert.deepEqual(await code.locator('.v.sh').allTextContents(), ['Card', 'Card', 'Copies', 'Copies']);
  await page.locator('.pk-insert').click();
  assert.equal(await page.locator('#q').inputValue(), EXAMPLE.dsl);
  assert.deepEqual(await words(page.locator('#q-highlight')), ['basic', 'in_deck']);
  assert.equal(await page.locator('#q').evaluate(el => document.activeElement === el), true);

  if (touch) await launch.tap();
  else await launch.click();
  await page.locator('.pk-item[data-id="odds-04"]').click();
  const terminal = page.locator('#pk-cmd-text');
  const catalogFlag = RECIPE.catalog === 'slice' ? ' --catalog slice' : '';
  const command = `./bin/pdl repl${catalogFlag} <<'PDL'\n${RECIPE.dsl}\nPDL\n`;
  assert.equal(await terminal.textContent(), command);
  assert.deepEqual(await words(terminal), [
    'partial', 'size', 'exactly', 'prob', 'raw_seven', 'in_hand', 'prob', 'kept_seven', 'in_hand',
    'prob', 'kept_seven', 'in_hand',
  ]);
  await page.locator('#pk-copy').click();
  await page.locator('.pk-copied').filter({ hasText: 'Copied.' }).waitFor();
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), command);
}

async function main() {
  const server = process.argv[2] ? { url: process.argv[2], stop() {} } : await startServer();
  const cases = [
    ['desktop editor keeps live highlighting and native interaction', DESKTOP, 'no-preference', editor],
    ['phone editor wraps and scrolls with native interaction', PHONE, 'reduce', editor],
    ['animated query keeps highlight colors and stage edits', DESKTOP, 'no-preference', stage],
    ['reduced-motion phone query keeps highlighting and touch edits', PHONE, 'reduce', stage],
    ['desktop example preview and inserted query share keywords', DESKTOP, 'no-preference', examples],
    ['phone example preview and inserted query share keywords', PHONE, 'reduce', examples],
  ];
  let browser;
  let failures = 0;
  try {
    browser = await chromium.launch();
    for (const [name, device, motion, run] of cases) {
      try {
        await withPage(browser, server.url, device, motion, run);
        console.log('PASS ' + name);
      } catch (error) {
        failures++;
        console.error('FAIL ' + name, error);
      }
    }
  } finally {
    try { if (browser) await browser.close(); }
    finally { server.stop(); }
  }
  if (failures) process.exitCode = 1;
}

main().catch(error => { console.error(error); process.exitCode = 1; });
