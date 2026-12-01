// Run against the B preview with Playwright. Hold real HTTP replies only to control arrival order.
const assert = require('node:assert/strict');
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright');
const url = process.argv[2] || 'http://127.0.0.1:4733/';
const opening = 'prob(riley, raw_seven, in_hand(budew), P).';
const followUp = 'prob(riley, kept_seven, in_hand(dreepy), P).';
const draft = '  prob(riley, kept_seven,\n    in_hand(';
const turns = page => page.locator('#transcript .entry:not(.story-card)');
const otherChat = page => page.locator('.rail-i:not([aria-current="true"])');

async function visit(page) {
  await page.goto(url);
  await page.locator('#ex-open:not([hidden])').waitFor();
}
async function submit(page, query) {
  await page.locator('#q').fill(query);
  await page.locator('#run').click();
}
async function ask(page, query) {
  const idx = await turns(page).count();
  await submit(page, query);
  const entry = turns(page).nth(idx);
  await entry.locator('.xq-out').waitFor();
  return entry;
}
async function gateNextAnswer(page) {
  let release, fetched, delivered;
  const hold = new Promise(r => release = r);
  const ready = new Promise(r => fetched = r);
  const done = new Promise(r => delivered = r);
  await page.route('**/api/explain', async route => {
    const response = await route.fetch();
    fetched();
    await hold;
    await route.fulfill({response});
    delivered();
  }, {times: 1});
  return {ready, release, done};
}

const cases = [
  ['a follow-up that fails can be corrected directly in the empty composer', async page => {
    await visit(page);
    await page.locator('#ex-open').click();
    await page.locator('.pk-item[data-id="odds-02"]').click();
    await page.locator('.pk-insert').click();
    await page.locator('#run').click();
    const variation = turns(page).last().locator('.ex-chip').first();
    await variation.waitFor();
    // Drop the follow-up request after the real engine has supplied the original answer.
    await page.route('**/api/explain', route => route.abort(), {times:1});
    const next = page.waitForRequest(req => req.url().endsWith('/api/explain'));
    await variation.click();
    const submitted = (await next).postDataJSON().query;
    await turns(page).last().locator('.err').waitFor();
    assert.equal(await page.locator('#q').inputValue(), submitted);
    assert.equal(await turns(page).last().locator('.q .code').textContent(), submitted);
  }],
  ['a failed query keeps its source, even when a new draft is typed before the reply', async page => {
    await visit(page);
    const submitted = '  in_deck(riley, Card),\n  card(Card).';
    const gate = await gateNextAnswer(page);
    await submit(page, submitted);
    await gate.ready;
    await page.locator('#q').fill(draft);
    gate.release();
    const failed = turns(page).last();
    await failed.locator('.err').waitFor();
    assert.match(await failed.locator('.err').innerText(), /card name/i);
    assert.match(await failed.locator('.err').innerText(), /printing ID/i);
    assert.equal(await failed.locator('.q .code').textContent(), submitted);
    assert.deepEqual(await failed.locator('.diagnostic-source').allTextContents(), ['Card', 'Card']);
    assert.equal(await failed.locator('.xq, .xq-en').count(), 0);
    assert.equal(await page.locator('#q').inputValue(), draft);
    assert.equal(await page.locator('#q-highlight .diagnostic-source').count(), 0);
    await page.reload();
    await failed.locator('.err').waitFor();
    assert.equal(await page.locator('#q').inputValue(), draft);
    assert.deepEqual(await failed.locator('.diagnostic-source').allTextContents(), ['Card', 'Card']);
    await failed.getByRole('button', {name:'Edit and rerun'}).click();
    assert.equal(await page.locator('#q').inputValue(), submitted);
    assert.deepEqual(await page.locator('#q-highlight .diagnostic-source').allTextContents(), ['Card', 'Card']);
    await page.locator('#q').fill('in_deck(riley, Card).');
    assert.equal(await page.locator('#q-highlight .diagnostic-source').count(), 0);
  }],
  ['a failed query returns to an untouched composer, including after leaving its chat', async page => {
    await visit(page);
    const submitted = 'prob(riley, raw_seven, in_hand(budeq), P).';
    const gate = await gateNextAnswer(page);
    await submit(page, submitted);
    await gate.ready;
    await page.getByRole('button', {name:'New chat', exact:true}).click();
    await page.locator('#q').fill(draft);
    gate.release();
    await page.getByRole('button', {name:'New answer', exact:true}).waitFor();
    assert.equal(await page.locator('#q').inputValue(), draft);
    await otherChat(page).click();
    assert.equal(await page.locator('#q').inputValue(), submitted);
    assert.equal(await page.locator('#q-highlight .diagnostic-source').innerText(), 'budeq');
    assert.match(await turns(page).last().locator('.err').innerText(), /budeq.*budew/i);
  }],
  ['clearing a new draft while a query runs leaves the composer empty on failure', async page => {
    await visit(page);
    const gate = await gateNextAnswer(page);
    await submit(page, 'in_deck(riley, Card), card(Card).');
    await gate.ready;
    await page.locator('#q').fill('count(');
    await page.locator('#q').fill('');
    gate.release();
    await turns(page).last().locator('.err').waitFor();
    assert.equal(await page.locator('#q').inputValue(), '');
    assert.equal(await page.locator('#q-highlight .diagnostic-source').count(), 0);
  }],
  ['a delayed restore protects the saved draft before enabling the composer and examples', async page => {
    await page.addInitScript(value => localStorage.setItem('dl.query', value), draft);
    let release;
    const hold = new Promise(done => { release = done; });
    await page.route('**/api/stories', async route => { await hold; await route.continue(); });
    const examples = page.waitForResponse(response => response.url().endsWith('/api/examples'));
    await page.goto(url);
    await examples;
    assert.equal(await page.locator('#run').isDisabled(), true);
    assert.equal(await page.locator('#new-chat').isDisabled(), true);
    assert.equal(await page.locator('#ex-open').isVisible(), false);
    assert.equal(await page.locator('#main').evaluate(node => node.inert), true);
    release();
    await page.locator('#ex-open:not([hidden])').waitFor();
    assert.equal(await page.locator('#q').inputValue(), draft);
    assert.equal(await page.locator('#run').isEnabled(), true);
    assert.equal(await page.locator('#new-chat').isEnabled(), true);
    await page.locator('#ex-open').click();
    assert.equal(await page.locator('#picker').isVisible(), true);
  }],
  ['three questions, two chats, drafts and reading position survive a reload', async page => {
    await visit(page);
    await ask(page, opening);
    await ask(page, followUp);
    await ask(page, 'in_deck(riley, Card, Copies).');
    assert.equal(await page.locator('.rail-i').count(), 1);
    assert.equal(await turns(page).count(), 3);
    assert.equal(await page.locator('.entry.compact').count(), 2);
    assert.equal(await page.getByRole('button', {name:'New question', exact:true}).count(), 0);
    await page.locator('#q').fill(draft);
    await page.locator('#scroll').evaluate(el => { el.scrollTop = 165; });
    const position = await page.locator('#scroll').evaluate(el => el.scrollTop);
    assert.ok(position > 100);
    await page.getByRole('button', {name:'New chat',exact:true}).click();
    assert.equal(await turns(page).count(), 0);
    assert.equal(await page.locator('#q').inputValue(), '');
    await ask(page, 'count(riley, basic, N).');
    await page.locator('#q').fill('second draft');
    await otherChat(page).click();
    assert.equal(await turns(page).count(), 3);
    assert.equal(await page.locator('#q').inputValue(), draft);
    await page.waitForFunction(y => Math.abs(document.querySelector('#scroll').scrollTop - y) < 4, position);
    await turns(page).first().locator('.row-sum').click();
    await turns(page).first().getByRole('button', {name:/^Why\? About the Lean check/}).click();
    const panel = turns(page).first().getByRole('button', {name:/^Why\? About the Lean check/});
    let queries = 0;
    page.on('request', req => { if (req.url().endsWith('/api/explain')) queries++; });
    await page.reload();
    await turns(page).first().locator('.xq-out').waitFor();
    assert.equal(await page.locator('#q').inputValue(), draft);
    assert.equal(await panel.getAttribute('aria-expanded'), 'true');
    assert.match(await turns(page).first().innerText(), /196\/885/);
    assert.equal(queries, 0);
    await otherChat(page).click();
    assert.equal(await page.locator('#q').inputValue(), 'second draft');
  }],
  ['Andrew’s swap decision reopens with its evidence and draft after a follow-up, chat switch and reload', async page => {
    await visit(page);
    const question = /Would you cut the fourth Ultra Ball for a second Budew/;
    await page.locator('.moment').filter({hasText:question}).click();
    const story = page.locator('#transcript .story-card');
    const cut = story.getByRole('button', {name:'Yes, cut the fourth Ultra Ball'});
    await cut.click();
    const verdict = story.locator('.an-verdict');
    const table = story.getByRole('table');
    await table.waitFor();
    const originalNumbers = await table.innerText();
    assert.match(originalNumbers, /80997\/284381/);
    assert.match(originalNumbers, /677615\/2275048/);
    const originalVerdict = await verdict.innerText();
    assert.match(originalVerdict, /Cutting the fourth Ultra Ball/);
    await story.getByText('How the turn-one estimate was made', {exact:true}).click();
    const method = story.locator('.an-pilot p');
    assert.match(await method.innerText(), /10,000 games, seed 2026/);
    const originalMethod = await method.innerText();

    await ask(page, followUp);
    await page.locator('#q').fill(draft);
    const reruns = [];
    page.on('request', req => {
      if (/\/api\/(explain|run)$/.test(req.url())) reruns.push(req.url());
    });
    const history = story.getByRole('button', {name:question});
    assert.ok(await history.isVisible(), 'The original decision should be visible in the conversation history');
    await history.click();
    const handLabels = (await table.getByRole('rowheader').allInnerTexts()).slice(0, 2);
    assert.match(handLabels[0], /Budew.*kept/i);
    assert.match(handLabels[1], /Ultra Ball.*kept/i);

    async function checkDecision() {
      await table.waitFor();
      assert.equal(await cut.getAttribute('aria-pressed'), 'true');
      assert.equal(await verdict.innerText(), originalVerdict);
      assert.equal(await table.innerText(), originalNumbers);
      assert.ok(await method.isVisible(), 'The previously opened method should still be readable');
      assert.equal(await method.innerText(), originalMethod);
      assert.equal(await page.locator('#q').inputValue(), draft);
    }
    await checkDecision();
    await page.getByRole('button', {name:'New chat', exact:true}).click();
    await otherChat(page).click();
    await checkDecision();
    await page.reload();
    await checkDecision();
    assert.deepEqual(reruns, []);
  }],
  ['a delayed answer lands in its own chat while the other chat can run', async page => {
    await visit(page);
    const wait = await gateNextAnswer(page);
    await submit(page, opening);
    await wait.ready;
    await page.getByRole('button', {name:'New chat',exact:true}).click();
    await ask(page, followUp);
    await page.locator('#q').fill(draft);
    wait.release(); await wait.done;
    assert.equal(await turns(page).count(), 1);
    assert.equal(await turns(page).first().locator('.xq-code').innerText(), followUp);
    assert.equal(await page.locator('#q').inputValue(), draft);
    const notice = page.getByRole('button', {name:'New answer',exact:true});
    await notice.click();
    assert.equal(await notice.isVisible(), false);
    await turns(page).first().locator('.exact b').waitFor();
    assert.equal(await turns(page).first().locator('.exact b').innerText(), '196/885');
    assert.equal(await turns(page).count(), 1);
  }],
  ['New answer follows an offscreen reply and stays hidden for a visible reply', async page => {
    await visit(page);
    const pill = page.getByRole('button', {name:'New answer',exact:true});
    let wait = await gateNextAnswer(page);
    await submit(page, opening); await wait.ready;
    await page.locator('#scroll').dispatchEvent('wheel', {deltaY:1});
    wait.release(); await wait.done;
    await turns(page).first().locator('.exact b').waitFor();
    assert.equal(await pill.isVisible(), false);
    await ask(page, 'in_deck(riley, Card, Copies).');
    wait = await gateNextAnswer(page);
    await submit(page, followUp); await wait.ready;
    await turns(page).nth(1).locator('.row-sum').click();
    await turns(page).nth(1).locator('.xq-code').scrollIntoViewIfNeeded();
    wait.release(); await wait.done;
    await pill.waitFor(); await pill.click();
    assert.equal(await page.locator('.entry.current .xq-code').innerText(), followUp);
    await page.waitForFunction(() => {
      const a = document.querySelector('.entry.current .xq-out').getBoundingClientRect();
      const sc = document.querySelector('#scroll').getBoundingClientRect();
      return a.top < sc.bottom && a.bottom > sc.top;
    });
    assert.equal(await pill.isVisible(), false);
  }],
  ['saved v2 transcript and unfinished composer migrate without executing a query', async page => {
    const result = await page.request.post(new URL('api/explain',url).href, {data:{query:opening, decks:[]}});
    const res = await result.json();
    assert.equal(res.ok,true);
    await page.addInitScript(({res,draft}) => {
      localStorage.setItem('dl.query', draft);
      localStorage.setItem('dl.state.v2', JSON.stringify({
        entries:[{id:4, rev:null, status:'ok', query:res.query, res}], nextId:5, animated:{}, revs:[]
      }));
    }, {res,draft});
    let queries = 0; page.on('request', req => { if (req.url().endsWith('/api/explain')) queries++; });
    await page.goto(url); await turns(page).first().locator('.exact b').waitFor();
    assert.equal(await turns(page).first().locator('.exact b').innerText(), '196/885');
    assert.equal(await page.locator('#q').inputValue(), draft);
    assert.equal(await page.locator('.rail-i').count(),1);
    assert.equal(queries,0);
  }],
];

(async () => {
  const browser = await chromium.launch();
  try {
    for (const [name,test] of cases) {
      const page = await browser.newPage({viewport:{width:1440,height:900}, reducedMotion:'reduce'});
      const errors = []; page.on('pageerror', e => errors.push(e.message));
      try {
        await test(page); assert.deepEqual(errors,[]); console.log('PASS ' + name);
      } catch (error) { console.error('FAIL ' + name,error); process.exitCode=1; }
      finally { await page.close(); }
    }
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode=1; });
