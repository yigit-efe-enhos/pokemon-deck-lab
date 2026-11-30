/* Deck Lab: exploration interaction layer, shared by direction A and direction B.
   Loaded BEFORE app.js; app.js calls the hooks (UX.arrive / busy / runStart / beforeSwap / answered).

   What it does (everything else is the untouched v5 workspace):
     - keeps your place: you scroll, your scroll wins; a "New answer" pill appears when one lands out of view
     - compresses answers into recognisable rows you can reopen (A: in place, B: swap into the stage)
     - the busy runner beside Run (only while a real query is pending, after 150 ms)
     - the Budeq -> Budew correction animation, built from .deck-correction[data-original|data-resolved]
     - the Andrew Worlds decision card, which runs the real comparison, then hands the query to the editor

   References that shaped the behaviour (ideas only, no code copied):
     - xterm.js  BufferService.isUserScrolling: follow new output only if the user did not scroll away (MIT)
     - marimo    scroll-to-bottom pill: a small round floating button that appears only when needed (Apache-2.0)
     - JupyterLab Code Console: pinned prompt, executed cells above/below it, dimmed past cells (BSD-3-Clause)
     - GraphiQL  history list: each past item reloads into the editor (MIT)
*/
window.UX = (function () {
  "use strict";
  var DIR = document.documentElement.dataset.dir || "a";
  var $ = function (id) { return document.getElementById(id); };
  var scroller = $("scroll"), transcript = $("transcript"), form = $("prompt-form"), runBtn = $("run"), q = $("q");
  var pend = null, holdTok = 0, busyTimer = 0, pill = null, rail = $("rail"), ST = { compact: {}, cur: null };
  var FIND_Q = ".xq-code, .q .code";

  function reduced() {
    var m = document.documentElement.dataset.motion;
    if (m === "off") return true;
    if (m === "on") return false;
    return !!(window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches);
  }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function entries() { return [].slice.call(transcript.querySelectorAll(":scope > .entry:not(.story-card)")); }
  function idOf(li) { return li.dataset.id; }

  /* ---------- user intent: only real scrolling counts, never layout shifts ---------- */
  function mark() { if (pend) pend.moved = true; holdTok++; }
  scroller.addEventListener("wheel", mark, { passive: true });
  scroller.addEventListener("touchmove", mark, { passive: true });
  scroller.addEventListener("keydown", function (e) {
    if (/^(PageUp|PageDown|Home|End)$/.test(e.key) && !/TEXTAREA|INPUT/.test(e.target.tagName)) mark();
  });
  scroller.addEventListener("pointerdown", function (e) { if (e.target === scroller && e.offsetX > scroller.clientWidth) mark(); });
  scroller.addEventListener("scroll", function () { if (pill && !pill.hidden && DIR === "a" && scroller.scrollTop < 60) pill.hidden = true; }, { passive: true });

  /* ---------- keep my place: pin the thing I interacted with while the page settles ---------- */
  function hold(el, ms) {
    var tok = ++holdTok, y0 = el.getBoundingClientRect().top, t0 = performance.now();
    (function f() {
      if (tok !== holdTok || !el.isConnected) return;
      var d = el.getBoundingClientRect().top - y0;
      if (Math.abs(d) > 1) scroller.scrollTop += d;
      if (performance.now() - t0 < ms) requestAnimationFrame(f);
    })();
  }
  // Hold an element at a known viewport position while the page keeps changing (the v5 stage and result grow for seconds).
  function holdTo(el, y0, ms) {
    var tok = ++holdTok, t0 = performance.now();
    (function f() {
      if (tok !== holdTok || !el.isConnected) return;
      var d = el.getBoundingClientRect().top - y0;
      if (Math.abs(d) > 1) scroller.scrollTop += d;
      if (performance.now() - t0 < ms) requestAnimationFrame(f);
    })();
  }
  scroller.addEventListener("click", function (e) {
    var t = e.target.closest && e.target.closest(".why-btn, .lc-why, .row-sum, .edit-query");
    if (t) hold(t, 1000);
    var o = e.target.closest && e.target.closest(".xq-opt");
    if (o) { var li = o.closest(".entry"); if (li) hold(li, 1200); }
  }, true);
  scroller.addEventListener("keydown", function (e) {
    if (e.key !== "Enter" && e.key !== " ") return;
    var li = e.target.closest && e.target.closest(".entry");
    if (li && e.target.closest(".xq")) hold(li, 1200);
  }, true);

  /* ---------- compressing answers into rows ---------- */
  function sumOf(li) {
    var code = li.querySelector(FIND_Q), out = li.querySelector(".xq-out");
    var ot = out ? out.textContent : "", qt = code ? code.textContent.replace(/\s+/g, " ").trim() : "";
    var pct = (ot.match(/(\d+(?:\.\d+)?)%/) || [])[1];
    var deck = (ot.match(/ on ([^\n]*?)(?=\s*(?:✓|Checked|Why\?|Show|Hover|$))/) || [])[1] || "";
    var failed = li.querySelector(".err");
    return { q: qt, v: failed ? "error" : pct ? pct + "%" : (ot.slice(0, 14) || "…"), d: deck.replace(/\s+/g, " ").trim().slice(0, 40), failed: !!failed };
  }
  function buildRow(li) {
    var s = sumOf(li), b = el("button", "row-sum"); b.type = "button";
    var qs = el("span", "rs-q");
    if (window.PDLSyntax && window.PDLSyntax.append) { try { PDLSyntax.append(qs, s.q); } catch (e) { qs.textContent = s.q; } } else qs.textContent = s.q;
    var v = el("span", "rs-v", s.v); if (s.failed) v.classList.add("bad");
    b.appendChild(qs); b.appendChild(v); b.appendChild(el("span", "rs-d", s.d)); b.appendChild(el("span", "rs-c", "▸"));
    b.title = "Reopen this answer";
    b.addEventListener("click", function () { DIR === "b" ? setCurrent(li) : toggle(li); });
    return b;
  }
  function toggle(li) {
    var id = idOf(li);
    if (ST.compact[id]) { delete ST.compact[id]; if (pend) pend.reopened = true; } else ST.compact[id] = 1;
    sync();
  }
  function setCurrent(li) { ST.cur = idOf(li); if (pend) pend.reopened = true; if (pill) pill.hidden = true; sync(); if (DIR === "b") scroller.scrollTop = 0; }

  var syncQueued = false;
  function sync() {
    if (syncQueued) return; syncQueued = true;
    requestAnimationFrame(function () { syncQueued = false; syncNow(); });
  }
  function syncNow() {
    var list = entries(), last = list[list.length - 1];
    if (DIR === "b") {
      if (!list.some(function (li) { return idOf(li) === ST.cur; })) ST.cur = last ? idOf(last) : null;
      list.forEach(function (li) { li.classList.toggle("current", idOf(li) === ST.cur); });
      buildRail(list);
    } else {
      list.forEach(function (li) {
        var c = !!ST.compact[idOf(li)];
        var done = !li.querySelector(".query-pending");
        var row = li.querySelector(":scope > .row-sum");
        if (c && done) {
          var fresh = buildRow(li); if (row) li.replaceChild(fresh, row); else li.insertBefore(fresh, li.firstChild);
          row = fresh;
        } else if (row && c !== (li.classList.contains("compact"))) { /* keep, state changes below */ }
        li.classList.toggle("compact", c && done);
        if (row) { row.setAttribute("aria-expanded", String(!c)); row.classList.toggle("open", !c); }
      });
    }
    fixes();
  }
  function buildRail(list) {
    if (!rail) return;
    rail.textContent = "";
    var title = el("p", "rail-h", "Asked"); rail.appendChild(title);
    list.slice().reverse().forEach(function (li) {
      var s = sumOf(li), b = el("button", "rail-i"); b.type = "button";
      b.setAttribute("aria-current", String(idOf(li) === ST.cur));
      var qs = el("span", "rs-q");
      if (window.PDLSyntax && window.PDLSyntax.append) { try { PDLSyntax.append(qs, s.q); } catch (e) { qs.textContent = s.q; } } else qs.textContent = s.q;
      var v = el("span", "rs-v", s.v); if (s.failed) v.classList.add("bad");
      b.appendChild(qs); b.appendChild(v); if (s.d) b.appendChild(el("span", "rs-d", s.d));
      if (li.dataset.fresh === "1" && idOf(li) !== ST.cur) b.appendChild(el("span", "rs-new", "new"));
      b.addEventListener("click", function () { delete li.dataset.fresh; setCurrent(li); });
      rail.appendChild(b);
    });
    rail.hidden = list.length === 0;
    document.documentElement.classList.toggle("has-rail", list.length > 0);
  }
  new MutationObserver(function () { sync(); }).observe(transcript, { childList: true });

  /* ---------- new-answer pill ---------- */
  function ensurePill() {
    if (pill) return pill;
    pill = el("button", "newpill", DIR === "b" ? "New answer" : "New answer ↑"); pill.type = "button"; pill.hidden = true;
    pill.setAttribute("aria-live", "polite");
    pill.addEventListener("click", function () {
      pill.hidden = true; holdTok++;
      if (DIR === "b") { var list = entries(), li = list[list.length - 1]; if (li) { delete li.dataset.fresh; setCurrent(li); } }
      else { scroller.scrollTo({ top: 0, behavior: reduced() ? "auto" : "smooth" }); }
    });
    ($("console-pane") || document.body).appendChild(pill);
    return pill;
  }

  /* ---------- hooks called from app.js ---------- */
  function runStart(li, opts) {
    pend = { li: li, kbd: !!opts.kbd, moved: false, reopened: false, anchor: null, focusQ: document.activeElement === q };
    entries().forEach(function (e) { if (e !== li) ST.compact[idOf(e)] = 1; });
    delete ST.compact[idOf(li)];
    ST.cur = idOf(li);
    if (pill) pill.hidden = true;
    if (opts.story) { sync(); return; }
    scroller.scrollTop = 0;       // the answer lands right under the prompt (A) or in the stage (B)
    sync();
  }
  // Called just before the pending row is swapped for the real answer.
  function beforeSwap(li) {
    if (!pend || !(pend.moved || pend.reopened)) return;
    var sc = scroller.getBoundingClientRect(), best = null;
    [].slice.call(scroller.querySelectorAll(".entry, .andrew, .moments, .decks")).forEach(function (n) {
      if (n === li || li.contains(n)) return;
      var r = n.getBoundingClientRect();
      if (r.bottom > sc.top + 4 && !best) best = { n: n, top: r.top };
    });
    pend.anchor = best;
  }
  function answered(li2, entry, opts) {
    var p = pend; pend = null;
    if (!p) return;
    ST.cur = ST.cur || idOf(li2);
    var away = p.moved || p.reopened;
    if (!away) {
      scroller.scrollTop = 0;
      if (DIR === "b") ST.cur = idOf(li2);
    } else {
      if (p.anchor && p.anchor.n.isConnected) holdTo(p.anchor.n, p.anchor.top, 7000);   // until the answer finishes growing, or I scroll again
      if (DIR === "b") { li2.dataset.fresh = "1"; }
      if (DIR === "b" || scroller.scrollTop > 60) { ensurePill().hidden = false; }
    }
    sync();
    if (p.kbd && p.focusQ && document.activeElement !== q) q.focus({ preventScroll: true });   // keep typing
  }

  /* ---------- the busy runner (original artwork; the pokebar sprites are not licensed for reuse) ---------- */
  function ensureRunner() {
    var r = $("runner"); if (r) return r;
    r = el("span", "runner"); r.id = "runner"; r.hidden = true; r.setAttribute("role", "status");
    r.innerHTML = '<svg viewBox="0 0 46 28" width="46" height="28" aria-hidden="true"><g class="rn-bob">' +
      '<path class="rn-tail" d="M9 13C3 10 2 4 6 2c0 4 3 7 7 8z"/><ellipse class="rn-body" cx="22" cy="14" rx="11.5" ry="7"/>' +
      '<circle class="rn-head" cx="34.5" cy="10" r="5.6"/><path class="rn-ear" d="M32 6 31 .8 36 4.2zM36 5.4 38.6 1.2 39.8 6.6z"/>' +
      '<circle class="rn-eye" cx="36.4" cy="9.4" r="1.05"/>' +
      '<g class="rn-legs a"><path d="M15 19l-5 6M29 19l5 5"/></g><g class="rn-legs b"><path d="M15 19l3 7M29 19l-2 7"/></g></g></svg>' +
      '<span class="rn-t">Running</span>';
    form.insertBefore(r, runBtn);
    return r;
  }
  function busy(on) {
    clearTimeout(busyTimer);
    var r = ensureRunner();
    if (on) busyTimer = setTimeout(function () { r.hidden = false; }, 150);
    else r.hidden = true;
  }

  /* ---------- opening ---------- */
  function arrive(firstRun) {
    var list = entries(); list.forEach(function (li, i) { if (i < list.length - 1) ST.compact[idOf(li)] = 1; });
    ST.cur = list.length ? idOf(list[list.length - 1]) : null;
    sync();
    scroller.scrollTop = 0;
    if (reduced()) return;
    var root = document.documentElement;
    if (DIR === "b") {
      var o = el("div", "open-b"); o.setAttribute("aria-hidden", "true");
      o.innerHTML = '<i class="ob-top"></i><i class="ob-bot"></i><b class="ob-seam"></b><u class="ob-lens"></u>';
      document.body.appendChild(o);
      var kill = function () { o.classList.add("skip"); setTimeout(function () { o.remove(); }, 260); document.removeEventListener("keydown", kill, true); };
      document.addEventListener("keydown", kill, true);
      requestAnimationFrame(function () { o.classList.add("go"); });
      setTimeout(function () { o.remove(); document.removeEventListener("keydown", kill, true); }, 1100);
    } else {
      root.classList.add("intro-a");
      setTimeout(function () { root.classList.remove("intro-a"); }, 1000);
    }
  }

  /* ---------- Budeq -> Budew: the correction, animated on the affected row ---------- */
  function fixes() {
    [].forEach.call(document.querySelectorAll(".entry .deck-correction:not([data-fx])"), function (node) {
      node.dataset.fx = "1";
      var o = node.dataset.original || "", r = node.dataset.resolved || "", row = (node.dataset.row || "").trim(), line = parseInt(node.dataset.line, 10) || 0;
      var chip = el("span", "fix-chip"); chip.innerHTML = "<s></s><i>→</i><b></b>";
      chip.firstChild.textContent = o; chip.lastChild.textContent = r;
      var mini = el("span", "fix-row"); mini.setAttribute("aria-hidden", "true");
      var at = row.indexOf(o);
      mini.appendChild(document.createTextNode(at >= 0 ? row.slice(0, at) : ""));
      var word = el("span", "fix-w"); mini.appendChild(word);
      mini.appendChild(document.createTextNode(at >= 0 ? row.slice(at + o.length) : ""));
      var n = Math.max(o.length, r.length);
      for (var i = 0; i < n; i++) { var c = el("span", "fx-c", o[i] || " "); word.appendChild(c); }
      node.insertBefore(mini, node.firstChild); node.insertBefore(chip, mini);
      if (reduced()) { mini.hidden = true; word.textContent = r; return; }
      [].forEach.call(word.children, function (c, i) {
        if ((o[i] || "") === (r[i] || "")) return;
        setTimeout(function () { c.classList.add("flip"); setTimeout(function () { c.textContent = r[i] || ""; c.classList.add("ok"); }, 180); }, 500 + i * 90);
      });
      setTimeout(function () { word.classList.add("done"); }, 1100);
      setTimeout(function () { mini.classList.add("fold"); }, 2300);
      flashRow(line, row);
    });
  }
  function flashRow(line, row) {
    var deckEl = $("deck"), ed = $("ed");
    if (!deckEl || !ed || !line || deckEl.hidden) return;
    var text = (deckEl.value.split("\n")[line - 1] || "").trim();
    if (text !== row) return;
    var cs = getComputedStyle(deckEl), lh = parseFloat(cs.lineHeight) || 20, top = parseFloat(cs.paddingTop) + (line - 1) * lh - deckEl.scrollTop;
    if (top < 0 || top > deckEl.clientHeight - lh) return;     // out of view: leave the editor where it is
    var f = el("div", "fix-flash"); f.style.top = top + "px"; f.style.height = lh + "px";
    ed.appendChild(f); setTimeout(function () { f.remove(); }, 2200);
  }

  /* ---------- the Andrew decision ---------- */
  var andrewData = null;
  function loadAndrew() {
    if (andrewData) return andrewData;
    andrewData = Promise.all([fetch("/api/stories").then(function (r) { return r.json(); }), fetch("/api/examples").then(function (r) { return r.json(); })]).then(function (a) {
      var deck = a[0].decks.filter(function (d) { return d.id === "andrew_worlds"; })[0];
      var ex = a[1].examples.filter(function (e) { return e.id === "andrew-budew-ultra-ball"; })[0];
      if (!deck || !ex) throw new Error("data");
      return { deck: deck, ex: ex };
    });
    return andrewData;
  }
  function pctOf(display) { return display || ""; }
  function parseEstimates(txt) {
    var out = [], re = /Deck (\S+) \(60 cards\)[\s\S]*?at end of turn 1:\s*([\d.]+%)\s*\[([\d.]+)%,\s*([\d.]+)%\]/g, m;
    while ((m = re.exec(txt))) out.push({ deck: m[1], p: m[2], lo: m[3], hi: m[4] });
    return out;
  }
  function andrewCard() {
    if ($("andrew")) return;
    var sec = el("section", "andrew"); sec.id = "andrew"; sec.setAttribute("aria-labelledby", "andrew-h");
    sec.innerHTML = '<p class="an-k">Worlds 2026 · Andrew Hedrick</p><h3 id="andrew-h">Would you cut an Ultra Ball for a second Budew?</h3>' +
      '<p class="an-s">Worlds list: 2 Budew, 3 Ultra Ball. The other way: 1 Budew, 4 Ultra Ball.</p>' +
      '<div class="an-pick" role="group" aria-label="Your call"><button type="button" data-pick="cut">Yes, cut one Ultra Ball</button><button type="button" data-pick="keep">No, keep all four</button></div>' +
      '<div class="an-out" aria-live="polite"></div>';
    var moments = $("moments");
    scroller.insertBefore(sec, moments || null);
    var out = sec.querySelector(".an-out"), btns = [].slice.call(sec.querySelectorAll("[data-pick]"));
    btns.forEach(function (b) { b.addEventListener("click", function () { choose(b.dataset.pick); }); });
    function choose(pick) {
      btns.forEach(function (b) { b.disabled = true; b.setAttribute("aria-pressed", String(b.dataset.pick === pick)); });
      out.textContent = ""; out.appendChild(el("p", "an-wait", "Running both lists on the engine…"));
      loadAndrew().then(function (d) {
        return fetch("/api/explain", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ query: d.ex.dsl, decks: [{ name: "andrew_worlds", text: d.deck.text, label: d.deck.label, note: d.deck.note }], deckChoices: ["andrew_worlds"] }) })
          .then(function (r) { return r.json(); }).then(function (res) { return { res: res, d: d }; });
      }).then(function (x) {
        btns.forEach(function (b) { b.disabled = false; });
        var res = x.res;
        if (!res.ok) { out.textContent = ""; out.appendChild(el("p", "an-wait bad", "The engine said: " + (res.message || res.error))); return; }
        var row = (res.result.rows || [[]])[0], by = {}; row.forEach(function (c) { by[c.var] = c; });
        var est = parseEstimates(res.result.output || ""), eW = est[0] || {}, eS = est[1] || {};
        var pilot = (x.d.ex.prerequisites || [])[2] || "";
        var card = function (cls, title, sub, ex, es) {
          return '<div class="an-col ' + cls + '"><h4>' + title + '<small>' + sub + '</small></h4>' +
            '<p class="an-m"><span>Exact, in the opening seven</span><b>' + pctOf(ex && ex.display) + '</b><em>' + (ex ? ex.exact : "") + '</em></p>' +
            '<p class="an-m est"><span>Estimated, in play after turn one</span><b>' + (es.p || "") + '</b><em>' + (es.lo ? es.lo + "–" + es.hi + "% · 95% interval" : "") + '</em></p></div>';
        };
        out.innerHTML = '<p class="an-you">You chose: <b>' + (pick === "cut" ? "cut an Ultra Ball for the second Budew" : "keep all four Ultra Ball") + '</b>. The engine ran both lists.</p>' +
          '<div class="an-cols">' + card(pick === "cut" ? "mine" : "", "Cut", "2 Budew · 3 Ultra Ball", by.WorldsOpening, eW) + card(pick === "keep" ? "mine" : "", "Keep", "1 Budew · 4 Ultra Ball", by.SwapOpening, eS) + '</div>' +
          '<p class="an-pilot"><b>Estimated under this pilot.</b> ' + esc(pilot) + ' 10,000 trials, seed 2026, going first, quiet opponent.</p>' +
          '<p class="an-go"><button type="button" class="why-btn an-edit">Edit and rerun</button><span class="an-hint">Loads the real query into the prompt.</span></p>';
        out.querySelector(".an-edit").addEventListener("click", function () {
          if (window.__lab && window.__lab.setQuery) { window.__lab.setQuery(x.d.ex.dsl); }
          q.focus(); q.setSelectionRange(q.value.length, q.value.length);
          scroller.scrollTop = 0;
        });
      }).catch(function () { btns.forEach(function (b) { b.disabled = false; }); out.textContent = ""; out.appendChild(el("p", "an-wait bad", "The local engine did not answer.")); });
    }
  }
  function esc(s) { return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", andrewCard); else andrewCard();

  return { arrive: arrive, busy: busy, runStart: runStart, beforeSwap: beforeSwap, answered: answered, hold: hold, dir: DIR };
})();
