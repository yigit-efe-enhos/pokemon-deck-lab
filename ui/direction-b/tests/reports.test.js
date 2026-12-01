// Run against a local B preview. REPORT_SCREENSHOTS optionally saves both Riley acceptance views.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const url = process.argv[2] || 'http://127.0.0.1:4733/';
const riley = 'copy(riley, budew_three_lillie), remove(budew_three_lillie, 1, lillies_determination), add(budew_three_lillie, 1, bosss_orders), finalize(budew_three_lillie), report(riley, on_the_draw, in_play(budew), reach_basic(budew)), report(budew_three_lillie, on_the_draw, in_play(budew), reach_basic(budew)).';
const headline = 'Replacing one Lillie’s Determination with one Boss’s Orders lowers your chance of getting Budew into play by the end of turn one from 71.49% to 69.33%, a drop of 2.17 percentage points.';
const dreepy = 'report(riley, on_the_draw, in_play(dreepy), reach_basic(dreepy))';
const turn = page => page.locator('#transcript .entry.current');
const detail = page => turn(page).locator('details.full-report');

async function ask(page, query) {
  const n = await page.locator('#transcript .entry').count();
  await page.locator('#q').fill(query);
  const reply = page.waitForResponse(r => r.url().endsWith('/api/explain'));
  await page.locator('#run').click();
  const res = await (await reply).json();
  assert.equal(res.ok, true);
  assert.notEqual(res.result.status,'error',res.result.message);
  await page.locator('#transcript .entry').nth(n).locator('.xq-out').waitFor();
  return res;
}
async function capture(page, state) {
  const dir = process.env.REPORT_SCREENSHOTS;
  if (!dir) return;
  fs.mkdirSync(dir, {recursive:true});
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({path:path.join(dir, 'riley-' + state + '.png'), animations:'disabled'});
}

// Exact comparisons share their assumptions and put routes side by side. Compare
// each deck's view with its own byte-delimited report, including the printed precision.
async function checkExactComparison(page, result) {
  const report = detail(page);
  const shared = await report.locator('.report-shared .report-original').allTextContents();
  const decks = report.locator('.report-deck');
  const titles = await decks.locator('h3').allTextContents();
  assert.equal(titles.length, result.turnReports.length);
  assert.match(titles[0], /Riley/);
  assert.match(titles[1], /Riley.*−1 Lillie, \+1 Boss/);
  const table = report.locator('.route-t');
  assert.equal(await table.isVisible(), true);
  assert.deepEqual(await table.locator('tr').first().locator('th').allTextContents(), ['Route', ...titles, 'Change']);
  const rows = table.locator('tr').filter({ has: page.locator('td') });
  const names = await rows.locator('th').allTextContents();
  const printed = Buffer.from(result.output);
  const chances = [];
  for (const [i, r] of result.turnReports.entries()) {
    const fields = printed.subarray(r.startByte, r.endByte).toString().trimEnd().split(/\n(?=\S)/);
    assert.deepEqual(shared.map(s => s.replaceAll('each deck', r.deck)),
      fields.filter(s => /^(Question|Hand|Opponent|Scenario|Pilot)/.test(s)));
    assert.deepEqual(await decks.nth(i).locator('.report-original').allTextContents(),
      fields.filter(s => /^(Excluded|Result|Engine)/.test(s)));
    const routes = [...r.routes, { label: 'Total', fraction: r.fraction }];
    assert.deepEqual(names, routes.map(route => route.label));
    const rates = routes.map(route => {
      const [n, d = 1] = route.fraction.split('/').map(Number);
      return 100 * n / d;
    });
    chances.push(rates);
    const cells = rows.locator('td:nth-child(' + (i + 2) + ')');
    assert.deepEqual(await cells.locator('b').allTextContents(), rates.map(p => p.toFixed(2) + '%'));
    const routeBlock = fields.find(s => s.startsWith('Disjoint first-success routes'));
    const raw = [...routeBlock.matchAll(/^\s+(\S+)\s+([\d.]+%)/gm)];
    assert.deepEqual(raw.map(m => m[1]), names.map(name => name === 'Total' ? 'total' : name));
    assert.deepEqual(await cells.locator('small').allTextContents(), raw.map(m => m[2]));
  }
  assert.deepEqual(await rows.locator('td.chg').allTextContents(), chances[1].map((p, i) => {
    const change = p - chances[0][i];
    return (change < 0 ? '−' : change > 0 ? '+' : '') + Math.abs(change).toFixed(2) + ' pts';
  }));
}

(async () => {
  const browser = await chromium.launch();
  const errors = [];
  try {
    const page = await browser.newPage({viewport:{width:1640,height:1000}, reducedMotion:'reduce'});
    page.on('pageerror', e => errors.push(e.message));
    await page.goto(url); await page.locator('#ex-open:not([hidden])').waitFor();
    const res = await ask(page, riley);
    assert.equal(await turn(page).locator('.turn-headline').innerText(), headline);
    assert.equal(await turn(page).locator('.turn-context').innerText(), 'Going second · exact under this pilot');
    assert.match(await turn(page).locator('.turn-explanation').innerText(), /before .*Lillie.*afterward/s);
    assert.equal(await detail(page).count(), 1);
    assert.equal(await detail(page).evaluate(el => el.open), false);
    assert.ok(await turn(page).locator('.xq-code .edt').count() > 0);
    assert.equal(await turn(page).getByText('Checked by Lean', {exact:true}).count(), 0);
    await capture(page,'collapsed');
    const disclosure = detail(page).locator('summary');
    await disclosure.focus(); await disclosure.press('Enter');
    assert.equal(await detail(page).evaluate(el => el.open), true);
    await checkExactComparison(page, res.result);
    assert.equal(await detail(page).locator('details').count(),0);
    await capture(page,'expanded');
    console.log('PASS Riley exact delta, keyboard disclosure, shared assumptions, deck fields and every route');

    await disclosure.press('Space');
    await ask(page, 'count(riley, basic, N).');
    await ask(page, 'prob(riley, kept_seven, in_hand(budew), P).');
    assert.equal(await page.locator('.rail-i').count(),1);
    await page.getByRole('button', {name:'New chat',exact:true}).click();
    await ask(page, 'count(riley, budew, N).');
    let postCount = 0;
    page.on('request', req => { if (req.method() === 'POST' && /\/api\/(explain|run)$/.test(req.url())) postCount++; });
    await page.locator('.rail-i:not([aria-current="true"])').click();
    await page.locator('.entry.compact .row-sum').first().click();
    await detail(page).locator('summary').click();
    await page.reload(); await page.locator('.full-report[open]').waitFor();
    assert.equal(await turn(page).locator('.turn-headline').innerText(), headline);
    await checkExactComparison(page, res.result);
    assert.equal(postCount,0);
    console.log('PASS first of three questions reopens after switching chats and refreshing without a run');

    await ask(page, dreepy + ', ' + dreepy.replace('riley','andrew_naic') + '.');
    const different = await turn(page).locator('.turn-headline').innerText();
    assert.match(different, /Dreepy/); assert.match(different, /Andrew/); assert.doesNotMatch(different, /Budew/);
    await ask(page, 'copy(riley, duplicate), finalize(duplicate), ' + dreepy + ', ' + dreepy.replace('riley','duplicate') + '.');
    assert.match(await turn(page).locator('.turn-headline').innerText(), /unchanged/);
    console.log('PASS another deck and target, and an exact tie');

    const inHand = dreepy.replace('in_play(dreepy)', 'in_hand(dreepy)');
    for (const [first, second] of [
      [dreepy, dreepy.replace('on_the_draw','on_the_play')], [dreepy, inHand], [inHand, dreepy],
      [dreepy, dreepy.replace('reach_basic(dreepy)','reach_basic(budew)')]
    ]) {
      await ask(page, first + ', ' + second + '.');
      const lines = await turn(page).locator('.turn-headline').allInnerTexts();
      assert.equal(lines.length,2);
      assert.ok(lines.every(s => !/from .*% to |unchanged|percentage points/.test(s)));
    }
    console.log('PASS different seats, goals and pilots are described separately');
    await page.close();

    const phone = await browser.newPage({viewport:{width:390,height:844},hasTouch:true,reducedMotion:'reduce'});
    phone.on('pageerror', e => errors.push(e.message));
    await phone.goto(url); await phone.locator('#ex-open:not([hidden])').waitFor();
    await ask(phone,'simulate_compare(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, dragapult_recon_unused, 1, 7).');
    assert.match(await turn(phone).locator('.turn-summary').innerText(), /95% Wilson interval/);
    assert.match(await turn(phone).locator('.turn-summary').innerText(), /1 trial/);
    assert.match(await turn(phone).locator('.turn-summary').innerText(), /unavailable for one trial/i);
    await detail(phone).locator('summary').tap();
    assert.match(await detail(phone).innerText(), /seed 7/);
    assert.match(await detail(phone).innerText(), /ever reached by turn/);
    assert.ok(await detail(phone).locator('.setup-coverage').count() >= 2);
    assert.equal(await phone.evaluate(() => document.documentElement.scrollWidth <= innerWidth),true);
    console.log('PASS touch disclosure, simulation seed, both pilots, uncertainty and trial count');
    assert.deepEqual(errors,[]);
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode=1; });
