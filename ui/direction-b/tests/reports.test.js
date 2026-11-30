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
    const sections = await detail(page).locator('.report-original').allTextContents();
    const original = Buffer.from(res.result.output);
    assert.deepEqual(sections,res.result.turnReports.map(r => original.subarray(r.startByte,r.endByte).toString().trimEnd()));
    for (const s of sections) assert.match(s, /Hand:.*Opponent:.*Pilot .*Excluded .*Result: P = \d+\/\d+.*Disjoint first-success routes.*Engine:.*states explored/s);
    assert.equal(await detail(page).locator('details').count(),0);
    await capture(page,'expanded');
    console.log('PASS Riley exact delta, route explanation, keyboard and complete per-deck originals');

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
    assert.deepEqual(await detail(page).locator('.report-original').allTextContents(),sections);
    assert.equal(postCount,0);
    console.log('PASS first of three questions reopens after switching chats and refreshing without a run');

    await ask(page, dreepy + ', ' + dreepy.replace('riley','andrew_naic') + '.');
    const different = await turn(page).locator('.turn-headline').innerText();
    assert.match(different, /Dreepy/); assert.match(different, /Andrew/); assert.doesNotMatch(different, /Budew/);
    await ask(page, 'copy(riley, duplicate), finalize(duplicate), ' + dreepy + ', ' + dreepy.replace('riley','duplicate') + '.');
    assert.match(await turn(page).locator('.turn-headline').innerText(), /unchanged/);
    console.log('PASS another deck and target, and an exact tie');

    for (const differentCondition of [dreepy.replace('on_the_draw','on_the_play'), dreepy.replace('in_play(dreepy)','in_hand(dreepy)'), dreepy.replace('reach_basic(dreepy)','reach_basic(budew)')]) {
      await ask(page, dreepy + ', ' + differentCondition + '.');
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
