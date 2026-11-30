/* Deck Lab: exploration interaction layer, shared by direction A and direction B.
   Loaded BEFORE app.js; app.js calls the hooks (UX.arrive / busy / runStart / beforeSwap / answered).

   What it does (everything else is the untouched v5 workspace):
     - keeps your place: you scroll, your scroll wins; a "New answer" pill appears when one lands out of view
     - compresses answers into recognisable rows you can reopen (A: in place, B: swap into the stage)
     - the busy runner beside Run (only while a real query is pending, after 150 ms)
     - the Budeq -> Budew correction animation, built from .deck-correction[data-original|data-resolved]
     - the Andrew Worlds decision card, which runs the real comparison, then hands the query to the editor

   B only from here on (A stays frozen at the first checkpoint).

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
    var failed = !!li.querySelector(".err, .diag");
    var onw = li.querySelector(".xq-out .onwhich"), deck = onw ? onw.textContent.replace(/^on\s+/, "") : "";
    return { q: qt, v: failed ? "error" : pct ? pct + "%" : "…", d: deck.replace(/\s+/g, " ").trim().slice(0, 40), failed: failed };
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
  function setCurrent(li) { hideStories(); ST.cur = idOf(li); if (pend) pend.reopened = true; if (pill) pill.hidden = true; sync(); if (DIR === "b") scroller.scrollTop = 0; }

  var syncQueued = false;
  function sync() {
    if (syncQueued) return; syncQueued = true;
    requestAnimationFrame(function () { syncQueued = false; syncNow(); });
  }
  function syncNow() {
    var list = entries(), last = list[list.length - 1];
    [].forEach.call(transcript.querySelectorAll(".story-card"), function (c) {
      var m = c.querySelector(".story-mine"), n = c.querySelector(".story-mine-note");
      if (m && n) m.title = m.disabled ? n.textContent : "";
    });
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
    rail.hidden = false;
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
    if (startMode !== "hidden") setStart("hidden");
    if (opts.story) {
      document.documentElement.classList.remove("story-pending");
      var shown = transcript.querySelector(".story-card.story-show"); if (shown) shown.classList.add("story-ran");
      sync(); return;
    }
    hideStories();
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

  /* ---------- the busy mascot: an original little Prolog owl (no Pokémon art is licensed for reuse) ---------- */
  var busyN = 0, startedAt = 0, settleT = 0, idleT = 0;
  function ensureRunner() {
    var r = $("runner"); if (r) return r;
    r = el("span", "runner"); r.id = "runner"; r.dataset.s = "idle"; r.setAttribute("role", "status");
    r.innerHTML = '<svg viewBox="0 0 64 46" width="58" height="42" aria-hidden="true" focusable="false">' +
      '<ellipse class="rn-shadow" cx="31" cy="43" rx="15" ry="2.2"/>' +
      '<g class="rn-speed"><path d="M3 18h9M0 25h10M4 32h8"/></g>' +
      '<g class="rn-lean"><g class="rn-bob">' +
        '<path class="rn-tail" d="M14 27 5 31 13 34z"/>' +
        '<ellipse class="rn-body" cx="32" cy="24" rx="16" ry="15"/>' +
        '<path class="rn-tuft" d="M22 11 24 3 30 9zM42 11 40 3 34 9z"/>' +
        '<ellipse class="rn-belly" cx="35" cy="28" rx="9.5" ry="9.5"/>' +
        '<g class="rn-wing"><path d="M25 20c-9 1-13 9-9 17 7 2 14-3 15-10z"/></g>' +
        '<g class="rn-eyes"><circle class="rn-eye-w" cx="31" cy="17" r="5.1"/><circle class="rn-eye-w" cx="43" cy="17" r="5.1"/>' +
          '<circle class="rn-pupil" cx="33" cy="17.4" r="2.5"/><circle class="rn-pupil" cx="45" cy="17.4" r="2.5"/>' +
          '<path class="rn-brow" d="M25 10.6 35 14.2M50 10.6 39.5 14.2"/></g>' +
        '<path class="rn-beak" d="M37.5 20.5 41.5 20.5 39.5 25.5z"/>' +
        '<g class="rn-foot a"><path d="M27 38.5h7l-1.2 4.2h-5.6z"/></g>' +
        '<g class="rn-foot b"><path d="M37 38.5h7l-1.2 4.2h-5.6z"/></g>' +
      '</g></g></svg><span class="sr"></span>';
    var form2 = $("prompt-form"); form2.insertBefore(r, $("run"));
    return r;
  }
  ensureRunner();
  function toIdle(r) { r.dataset.s = "idle"; r.querySelector(".sr").textContent = ""; }
  // Starts at once (no delay) so the click visibly registered. It keeps running while the engine thinks AND while the
  // sentence is being formed on the stage, then finishes its stride and settles.
  var releaseTok = 0;
  function stageBusy() { return !!document.querySelector(".xq.intro, .xq.flipping, .xq-collapsing"); }
  function busy(on) {
    var r = ensureRunner();
    if (on) {
      busyN++; releaseTok++;
      if (busyN === 1 || r.dataset.s !== "run") {
        clearTimeout(settleT); clearTimeout(idleT);
        r.dataset.s = "run"; startedAt = performance.now(); r.querySelector(".sr").textContent = "Running the query";
      }
      return;
    }
    busyN = Math.max(0, busyN - 1);
    if (busyN > 0) return;
    var tok = ++releaseTok, t0 = performance.now();
    (function waitForStage() {
      if (tok !== releaseTok) return;                                           // a new run started: keep going
      if (stageBusy() && performance.now() - t0 < 45000) { settleT = setTimeout(waitForStage, 120); return; }
      finish();
    })();
    function finish() {
      if (reduced()) { settleT = setTimeout(function () { if (tok === releaseTok) toIdle(r); }, Math.max(0, 500 - (performance.now() - startedAt))); return; }
      var bob = r.querySelector(".rn-bob"), done = false;
      function settle(ev) {
        if (ev && ev.target !== bob) return;      // the wing and feet iterate faster and bubble up
        if (done) return; done = true; bob.removeEventListener("animationiteration", settle);
        clearTimeout(settleT); if (tok !== releaseTok) return; r.dataset.s = "settle"; idleT = setTimeout(function () { toIdle(r); }, 700);
      }
      bob.addEventListener("animationiteration", settle);
      settleT = setTimeout(settle, 700);
    }
  }

  /* ---------- a story card is one thing in the stage: it steps aside when you ask something else ---------- */
  var armed = false;
  function hideStories() {
    [].forEach.call(transcript.querySelectorAll(".story-card"), function (c) { c.classList.remove("story-show"); });
    document.documentElement.classList.remove("story-pending");
  }
  function showStory(li) {
    [].forEach.call(transcript.querySelectorAll(".story-card"), function (c) { c.classList.toggle("story-show", c === li); });
    document.documentElement.classList.add("story-pending");     // the previous answer waits until this moment is run
    if (startMode !== "hidden") setStart("hidden", true);
    scroller.scrollTop = 0;
    var go = li.querySelector(".story-run"); if (go) go.focus({ preventScroll: true });   // the keyboard lands on Run
  }
  new MutationObserver(function (ms) {
    if (!armed) return;
    ms.forEach(function (m) { [].forEach.call(m.addedNodes, function (n) { if (n.nodeType === 1 && n.classList.contains("story-card") && !n.dataset.restored) showStory(n); }); });
  }).observe(transcript, { childList: true });

  /* ---------- the working view: welcome sections step aside once you start ---------- */
  var start = null, startMode = "auto";
  function buildStart() {
    start = el("div", "start"); start.id = "start";
    var h = el("div", "start-h"); h.appendChild(el("span", null, "Start here"));
    var x = el("button", "start-x", "Hide"); x.type = "button"; x.setAttribute("aria-label", "Hide these sections to give the workspace the room");
    x.addEventListener("click", function () { setStart("hidden"); });
    h.appendChild(x); start.appendChild(h);
    scroller.insertBefore(start, $("moments") || null);
    ["moments", "decks-grid"].forEach(function (id) { var n = $(id); if (n) start.appendChild(n); });
  }
  function setStart(mode, quiet) {
    if (!start) return;
    var anchor = !quiet && (transcript.querySelector(":scope > .entry.current") || form);
    var y0 = anchor ? anchor.getBoundingClientRect().top : 0;
    startMode = mode;
    start.classList.toggle("hide", mode === "hidden");
    start.classList.toggle("pin", mode === "pinned");
    document.documentElement.classList.toggle("working", mode === "hidden");
    if (anchor && anchor.isConnected) hold(anchor, 260);
    void y0;
  }
  // Header links are the deliberate way back to stories and example decks.
  ["decks-btn", "moments-btn"].forEach(function (id) {
    var b = $(id); if (b) b.addEventListener("click", function () {
      if (startMode !== "hidden") return;
      setStart("pinned", true);
      if (id === "moments-btn") { var m = $("moments"); if (m) m.open = false; }   // the link toggles the list: it must open it
    }, true);
  });
  q.addEventListener("input", function () { if (q.value.trim() && startMode !== "hidden") setStart("hidden"); });

  /* ---------- opening: the shell is in the page from the first paint and splits open when the app is ready ---------- */
  var opened = false;
  function openShell() {
    var o = $("opening"); if (!o || opened) return; opened = true;
    if (reduced()) { o.remove(); return; }
    var kill = function () { o.classList.add("skip"); setTimeout(function () { o.remove(); }, 260); document.removeEventListener("keydown", kill, true); };
    document.addEventListener("keydown", kill, true);
    var wait = Math.max(0, 200 - performance.now());
    setTimeout(function () { o.classList.add("go"); }, wait);
    setTimeout(function () { o.remove(); document.removeEventListener("keydown", kill, true); }, wait + 1060);
  }
  function arrive(firstRun, hasDraft) {
    var list = entries(); ST.cur = list.length ? idOf(list[list.length - 1]) : null;
    sync(); scroller.scrollTop = 0;
    if (!start) buildStart();
    var working = list.length > 0 || !!q.value.trim() || !!hasDraft;
    setStart(working ? "hidden" : "auto", true);
    openShell();
    [].forEach.call(transcript.querySelectorAll(".story-card"), function (c) { c.dataset.restored = "1"; });   // restored with the session: not a new moment
    armed = true;
  }

  /* ---------- deck spellcheck: a typo the importer resolved is a squiggle under the word ---------- */
  var deckEl = $("deck"), edEl = $("ed"), marks = [], layer = null, pop = null, live = null, cw = 7.8, lh = 20, padL = 12, padT = 10, hoverM = null, pinM = null, popM = null, hideT = 0, escKey = "";
  function metrics() {
    if (!deckEl) return;
    var cs = getComputedStyle(deckEl), c = document.createElement("canvas").getContext("2d");
    c.font = cs.fontStyle + " " + cs.fontWeight + " " + cs.fontSize + " " + cs.fontFamily;
    var w = c.measureText("0").width; if (w > 3) cw = w;
    lh = parseFloat(cs.lineHeight) || 20; padL = parseFloat(cs.paddingLeft) || 12; padT = parseFloat(cs.paddingTop) || 10;
  }
  function key(m) { return m.line + ":" + m.original; }
  function deckMarks(notes) {
    if (!deckEl || !edEl) return;
    marks = []; var lines = deckEl.value.split("\n");
    (notes || []).forEach(function (n) {
      var c = n.correction; if (!c || !c.original || !c.resolved) return;
      var text = lines[n.line - 1]; if (text == null) return;
      var at = text.indexOf(c.original); if (at < 0) return;
      var o = c.original.split(" "), r = c.resolved.split(" "), a = 0, b = c.original.length;
      if (o.length === r.length) {          // underline only the words that differ: "Hydrappl" in "Hydrappl ex"
        var first = -1, last = -1, pos = 0, starts = [];
        o.forEach(function (t, i) { starts.push(pos); if (t !== r[i]) { if (first < 0) first = i; last = i; } pos += t.length + 1; });
        if (first >= 0) { a = starts[first]; b = starts[last] + o[last].length; }
      }
      marks.push({ line: n.line, a: at + a, b: at + b, nameA: at, nameB: at + c.original.length, original: c.original, resolved: c.resolved });
    });
    drawMarks(); updatePop();
  }
  function ensureLayer() {
    if (layer) return;
    layer = el("div", "squig-layer"); layer.setAttribute("aria-hidden", "true"); edEl.appendChild(layer);
    pop = el("div", "spell-pop"); pop.hidden = true; pop.setAttribute("role", "group"); pop.setAttribute("aria-label", "Spelling suggestion"); edEl.appendChild(pop);
    live = el("div", "sr"); live.setAttribute("role", "status"); live.setAttribute("aria-live", "polite"); edEl.appendChild(live);
    pop.addEventListener("mousedown", function (e) { e.preventDefault(); });      // keep the caret where it is
    pop.addEventListener("mouseenter", function () { clearTimeout(hideT); });
    pop.addEventListener("mouseleave", function () { hoverM = null; scheduleHide(); });
    pop.addEventListener("click", function () { if (popM) accept(popM); });
    document.fonts && document.fonts.ready && document.fonts.ready.then(function () { metrics(); drawMarks(); });
  }
  function drawMarks() {
    ensureLayer(); metrics(); layer.textContent = "";
    var st = deckEl.scrollTop, sl = deckEl.scrollLeft;
    marks.forEach(function (m) {
      var sp = el("span", "squig"); sp.style.left = (padL + m.a * cw - sl) + "px"; sp.style.top = (padT + m.line * lh - 5 - st) + "px"; sp.style.width = ((m.b - m.a) * cw) + "px";
      layer.appendChild(sp);
    });
    if (pop && !pop.hidden) placePop();
  }
  function lineStart(line) { var lines = deckEl.value.split("\n"), p = 0; for (var i = 0; i < line - 1; i++) p += lines[i].length + 1; return p; }
  function markAt(clientX, clientY) {
    var r = deckEl.getBoundingClientRect();
    var line = Math.floor((clientY - r.top - padT + deckEl.scrollTop) / lh) + 1, col = Math.floor((clientX - r.left - padL + deckEl.scrollLeft) / cw);
    for (var i = 0; i < marks.length; i++) if (marks[i].line === line && col >= marks[i].a && col < marks[i].b) return marks[i];
    return null;
  }
  function markAtCaret() {
    if (document.activeElement !== deckEl || deckEl.selectionStart !== deckEl.selectionEnd) return null;
    var p = deckEl.selectionStart;
    for (var i = 0; i < marks.length; i++) { var ls = lineStart(marks[i].line); if (p >= ls + marks[i].nameA && p <= ls + marks[i].nameB) return marks[i]; }
    return null;
  }
  function placePop() {
    var m = popM || hoverM || pinM; if (!m) return;
    var left = 46 + padL + m.a * cw - deckEl.scrollLeft, top = padT + m.line * lh - deckEl.scrollTop + 4;
    pop.style.left = Math.max(4, Math.min(left, edEl.clientWidth - pop.offsetWidth - 6)) + "px";
    var flip = top + pop.offsetHeight > edEl.clientHeight - 4;
    pop.style.top = (flip ? top - lh - pop.offsetHeight - 2 : top) + "px";
  }
  function showPop(m, pinned) {
    ensureLayer(); clearTimeout(hideT);
    pop.textContent = "";
    var b = el("button", "spell-fix"); b.type = "button"; b.setAttribute("aria-label", "Replace " + m.original + " with " + m.resolved);
    var from = el("s", null, m.original), arrow = el("i", null, "→"), to = el("b", null, m.resolved);
    b.appendChild(from); b.appendChild(arrow); b.appendChild(to); pop.appendChild(b);
    pop.appendChild(el("kbd", null, "Alt+↵"));
    popM = m; pop.hidden = false; placePop();
    if (pinned && live.dataset.k !== key(m)) { live.dataset.k = key(m); live.textContent = "Suggestion: " + m.original + " → " + m.resolved + ". Press Alt+Enter to accept."; }
  }
  function hidePop() { popM = null; if (pop) pop.hidden = true; if (live) { live.dataset.k = ""; } }
  function scheduleHide() { clearTimeout(hideT); hideT = setTimeout(function () { if (!hoverM) { pinM = markAtCaret(); if (pinM && key(pinM) !== escKey) showPop(pinM, true); else hidePop(); } }, 260); }
  function updatePop() {
    if (!pop && !marks.length) return;
    ensureLayer();
    var c = markAtCaret(); if (!c) escKey = "";
    pinM = c && key(c) !== escKey ? c : null;
    if (hoverM && marks.indexOf(hoverM) < 0) hoverM = null;
    if (hoverM) showPop(hoverM, false); else if (pinM) showPop(pinM, true); else hidePop();
  }
  function accept(m) {
    var v = deckEl.value, ls = lineStart(m.line), a = ls + m.nameA, b = ls + m.nameB;
    if (v.slice(a, b) !== m.original) return;                              // the text moved on since the check
    var s0 = deckEl.selectionStart, e0 = deckEl.selectionEnd, st = deckEl.scrollTop, sl = deckEl.scrollLeft, had = document.activeElement === deckEl;
    var d = m.resolved.length - m.original.length, done = false;
    if (had) { deckEl.setSelectionRange(a, b); try { done = document.execCommand("insertText", false, m.resolved); } catch (e) { done = false; } }
    if (!done) { deckEl.setRangeText(m.resolved, a, b, "end"); deckEl.dispatchEvent(new Event("input", { bubbles: true })); }
    // caret mapping: inside the unchanged head it stays; inside the unchanged tail it shifts; inside the changed middle it goes to its start
    var cp = 0; while (cp < m.original.length && cp < m.resolved.length && m.original[cp] === m.resolved[cp]) cp++;
    var cs = 0; while (cs < m.original.length - cp && cs < m.resolved.length - cp && m.original[m.original.length - 1 - cs] === m.resolved[m.resolved.length - 1 - cs]) cs++;
    function adj(p) { if (p >= b) return p + d; if (p <= a) return p; var o = p - a; return o <= cp ? p : o >= m.original.length - cs ? p + d : a + cp; }
    deckEl.setSelectionRange(adj(s0), adj(e0)); deckEl.scrollTop = st; deckEl.scrollLeft = sl;
    hoverM = null; pinM = null; hidePop(); marks = []; drawMarks();
  }
  if (deckEl) {
    deckEl.addEventListener("mousemove", function (e) {
      if (!marks.length) return;
      var m = markAt(e.clientX, e.clientY);
      if (m) { clearTimeout(hideT); if (m !== hoverM) { hoverM = m; showPop(m, false); } }
      else if (hoverM) { hoverM = null; scheduleHide(); }
    });
    deckEl.addEventListener("mouseleave", function () { if (hoverM) { hoverM = null; scheduleHide(); } });
    deckEl.addEventListener("scroll", function () { if (marks.length) { drawMarks(); } });
    ["keyup", "click", "focus", "blur", "select"].forEach(function (ev) { deckEl.addEventListener(ev, function () { setTimeout(updatePop, 0); }); });
    deckEl.addEventListener("keydown", function (e) {
      var c = markAtCaret();
      if (c && ((e.altKey && e.key === "Enter") || ((e.ctrlKey || e.metaKey) && e.key === "."))) { e.preventDefault(); accept(c); return; }
      if (e.key === "Escape" && pinM) { escKey = key(pinM); pinM = null; hidePop(); }
    });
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
    if (!start) buildStart();
    start.insertBefore(sec, start.children[1] || null);
    var out = sec.querySelector(".an-out"), btns = [].slice.call(sec.querySelectorAll("[data-pick]"));
    btns.forEach(function (b) { b.addEventListener("click", function () { choose(b.dataset.pick); }); });
    function choose(pick) {
      btns.forEach(function (b) { b.disabled = true; b.setAttribute("aria-pressed", String(b.dataset.pick === pick)); });
      out.textContent = ""; out.appendChild(el("p", "an-wait", "Running both lists on the engine…")); busy(true);
      loadAndrew().then(function (d) {
        return fetch("/api/explain", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ query: d.ex.dsl, decks: [{ name: "andrew_worlds", text: d.deck.text, label: d.deck.label, note: d.deck.note }], deckChoices: ["andrew_worlds"] }) })
          .then(function (r) { return r.json(); }).then(function (res) { return { res: res, d: d }; });
      }).then(function (x) {
        busy(false); btns.forEach(function (b) { b.disabled = false; });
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
          setStart("hidden");
          q.focus(); q.setSelectionRange(q.value.length, q.value.length);
        });
      }).catch(function () { busy(false); btns.forEach(function (b) { b.disabled = false; }); out.textContent = ""; out.appendChild(el("p", "an-wait bad", "The local engine did not answer.")); });
    }
  }
  function esc(s) { return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", andrewCard); else andrewCard();

  return { arrive: arrive, busy: busy, runStart: runStart, beforeSwap: beforeSwap, answered: answered, hold: hold, deckMarks: deckMarks, dir: DIR };
})();
