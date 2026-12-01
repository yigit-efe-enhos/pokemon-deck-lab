/* Direction B's viewport, introductory motion, deck correction and story interactions. */
window.UX = (function () {
  "use strict";
  var DIR = document.documentElement.dataset.dir || "a";
  var $ = function (id) { return document.getElementById(id); };
  var scroller = $("scroll"), transcript = $("transcript"), form = $("prompt-form"), q = $("q");
  var holdTok = 0;

  function reduced() {
    var m = document.documentElement.dataset.motion;
    if (m === "off") return true;
    if (m === "on") return false;
    return !!(window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches);
  }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function mark() { holdTok++; }
  scroller.addEventListener("wheel", mark, { passive: true });
  scroller.addEventListener("touchmove", mark, { passive: true });
  scroller.addEventListener("keydown", function (e) {
    if (/^(PageUp|PageDown|Home|End)$/.test(e.key) && !/TEXTAREA|INPUT/.test(e.target.tagName)) mark();
  });
  scroller.addEventListener("pointerdown", mark, { passive: true });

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
  scroller.addEventListener("click", function (e) {
    var t = e.target.closest && e.target.closest(".why-btn, .lc-why, .edit-query");
    if (t) hold(t, 1000);
    var o = e.target.closest && e.target.closest(".xq-opt");
    if (o) { var li = o.closest(".entry"); if (li) hold(li, 1200); }
  }, true);
  scroller.addEventListener("keydown", function (e) {
    if (e.key !== "Enter" && e.key !== " ") return;
    var li = e.target.closest && e.target.closest(".entry");
    if (li && e.target.closest(".xq")) hold(li, 1200);
  }, true);

  function inView(node) {
    if (!node || !node.getClientRects().length) return false;
    var r = node.getBoundingClientRect(), frame = scroller.getBoundingClientRect();
    return r.bottom > frame.top && r.top < Math.min(frame.bottom, form.getBoundingClientRect().top);
  }
  function reveal(node) {
    if (!node) return;
    mark();
    var frame = scroller.getBoundingClientRect(), r = node.getBoundingClientRect();
    var bottom = Math.min(frame.bottom, form.getBoundingClientRect().top);
    if (r.top < frame.top || r.top + Math.min(r.height, 60) > bottom) {
      scroller.scrollTop += r.top - frame.top - 12;
    }
  }
  function runStart(li, opts) {
    mark();
    setStart("hidden", true);
    if (opts.story) {
      document.documentElement.classList.remove("story-pending");
      var shown = transcript.querySelector(".story-card.story-show"); if (shown) shown.classList.add("story-ran");
    } else hideStories();
    reveal(li.querySelector(".query-pending"));
  }

  /* ---------- the busy mascot: an original little Prolog owl (no Pokémon art is licensed for reuse) ---------- */
  var activeRun = null, settleT = 0, idleT = 0;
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
  // Each submission owns its completion signal. A late engine reply or a skipped
  // animation from an older turn cannot settle the owl for the current submission.
  function beginRun() {
    var runner = ensureRunner(), startedAt = performance.now();
    var run = { show: show, finish: finish, stop: stop };
    function show() {
      if (activeRun === run) return;
      clearTimeout(settleT); clearTimeout(idleT);
      activeRun = run;
      runner.dataset.s = "run";
      runner.querySelector(".sr").textContent = "Running the query";
    }
    function stop() {
      if (activeRun !== run) return;
      clearTimeout(settleT); clearTimeout(idleT);
      activeRun = null;
      toIdle(runner);
    }
    function finish() {
      if (activeRun !== run) return;
      if (reduced()) { stop(); return; }
      // The stage calls finish after its final frame (or when skipped). Only the
      // minimum run cycle and the owl's own settling pose use timers.
      settleT = setTimeout(function () {
        runner.dataset.s = "settle";
        idleT = setTimeout(stop, 700);
      }, Math.max(0, startedAt + 1200 - performance.now()));
    }
    show();
    return run;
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
  var pinWhat = "";
  function setStart(mode, quiet, what) {
    if (!start) return;
    var anchor = !quiet && (transcript.querySelector(":scope > .entry.current") || form);
    var y0 = anchor ? anchor.getBoundingClientRect().top : 0;
    startMode = mode;
    var stageMain = $("stage-main");
    if (mode === "pinned") {                      // a panel over the conversation, whatever the scroll position
      pinWhat = what || pinWhat || "decks";
      if (stageMain && start.parentNode !== stageMain) stageMain.insertBefore(start, scroller);
    } else if (start.parentNode !== scroller) scroller.appendChild(start);
    start.classList.toggle("hide", mode === "hidden");
    start.classList.toggle("pin", mode === "pinned");
    start.classList.toggle("pin-decks", mode === "pinned" && pinWhat === "decks");
    start.classList.toggle("pin-moments", mode === "pinned" && pinWhat === "moments");
    var title = start.querySelector(".start-h span"); if (title) title.textContent = mode === "pinned" ? (pinWhat === "decks" ? "Example decks" : "Worlds moments") : "Start here";
    document.documentElement.classList.toggle("working", mode === "hidden");
    if (anchor && anchor.isConnected) hold(anchor, 260);
    void y0;
  }
  // The header links open a panel over the conversation: always visibly open, never a toggled-shut summary.
  function panelFor(what) {
    var g = $("decks-grid"), m = $("moments");
    if (what === "decks" && g) g.open = true;
    if (what === "moments" && m) m.open = true;
  }
  function openPanel(what, btn) {
    if (startMode === "pinned" && pinWhat === what) { closeStart(); return; }      // the same link closes it again
    panelFor(what);
    if (startMode === "auto") {                  // the welcome screen already shows them in the page
      var n = what === "decks" ? $("decks-grid") : $("moments"); if (n && n.scrollIntoView) n.scrollIntoView({ block: "nearest" });
    } else setStart("pinned", true, what);
    var f = start.querySelector(what === "decks" ? ".dgcard" : ".moment"); if (f) f.focus({ preventScroll: true });
    start.dataset.opener = btn ? btn.id : "";
  }
  function closeStart(returnFocus) {
    var op = start && start.dataset.opener && $(start.dataset.opener);
    setStart("hidden", true);
    if (returnFocus !== false && op && document.activeElement === document.body) op.focus();
  }
  [["decks-btn", "decks"], ["moments-btn", "moments"]].forEach(function (pair) {
    var b = $(pair[0]); if (b) b.addEventListener("click", function (e) { e.stopImmediatePropagation(); openPanel(pair[1], b); }, true);
  });
  document.addEventListener("keydown", function (e) { if (e.key === "Escape" && startMode === "pinned" && !document.querySelector(".xq-menu:not([hidden])")) { e.preventDefault(); closeStart(); } });
  form.addEventListener("focusin", function () { if (startMode === "pinned") closeStart(false); });     // going back to the composer puts the panel away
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
    if (!start) buildStart();
    roomChanged(hasDraft);
    openShell();
    armed = true;
  }
  function roomChanged(hasDraft) {
    mark();
    setStart(transcript.children.length || q.value.trim() || hasDraft ? "hidden" : "auto", true);
    var pendingStory = transcript.querySelector(".story-show:not(.story-ran)");
    document.documentElement.classList.toggle("story-pending", !!pendingStory);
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

  /* ---------- Andrew: would you cut the fourth Ultra Ball for a second Budew? ---------- */
  // One component, used by the Worlds story card. You choose a side; the engine compares the two lists and the card shows what
  // changed in the kept seven and by the end of turn one. Point differences are taken from the unrounded fractions.
  var DECISION_DSL = "copy(andrew_worlds, andrew_budew_swap),\nremove(andrew_budew_swap, 1, asc_16),\nadd(andrew_budew_swap, 1, meg_131),\nfinalize(andrew_budew_swap),\n" +
    "prob(andrew_worlds, kept_seven, in_hand(budew), WorldsBudew),\nprob(andrew_budew_swap, kept_seven, in_hand(budew), SwapBudew),\n" +
    "prob(andrew_worlds, kept_seven, in_hand(ultra_ball), WorldsUltra),\nprob(andrew_budew_swap, kept_seven, in_hand(ultra_ball), SwapUltra),\n" +
    "simulate(andrew_worlds, on_the_play_ultra, in_play(budew), reach_basic_with_ultra(budew), 10000, 2026),\n" +
    "simulate(andrew_budew_swap, on_the_play_ultra, in_play(budew), reach_basic_with_ultra(budew), 10000, 2026).";
  var decisionData = null;
  function loadDecision() {
    if (decisionData) return decisionData;
    decisionData = Promise.all([fetch("/api/stories").then(function (r) { return r.json(); }), fetch("/api/examples").then(function (r) { return r.json(); })]).then(function (a) {
      var deck = a[0].decks.filter(function (d) { return d.id === "andrew_worlds"; })[0];
      var ex = a[1].examples.filter(function (e) { return e.id === "andrew-budew-ultra-ball"; })[0];
      if (!deck || !ex || !ex.prerequisites[2]) throw new Error("Missing story data");
      return { deck: deck, pilot: ex.prerequisites[2] };
    }).catch(function () {
      decisionData = null;
      throw new Error("The local engine could not load the comparison. Choose again to retry.");
    });
    return decisionData;
  }
  function percentOfFraction(f) {          // "80997/284381" -> 28.4818... (percent), exact to 9 places before any rounding
    if (typeof f !== "string" || !/^\d+(?:\/\d+)?$/.test(f)) return NaN;
    var p = f.split("/"), n = BigInt(p[0]), d = BigInt(p[1] || "1"), scale = 1000000000n;
    if (d === 0n || n > d) return NaN;
    return Number(n * 100n * scale / d) / 1e9;
  }
  function parseEstimates(txt) {
    var out = [], re = /Deck (\S+) \(60 cards\)[\s\S]*?at end of turn 1:\s*(\d+(?:\.\d+)?)%\s*\[(\d+(?:\.\d+)?)%,\s*(\d+(?:\.\d+)?)%\]/g, m;
    while ((m = re.exec(txt))) out.push({ deck: m[1], p: parseFloat(m[2]), lo: m[3], hi: m[4] });
    return out;
  }
  function pts(x) { return (x >= 0 ? "+" : "−") + Math.abs(x).toFixed(2); }
  // A chat switch can remount the card while its engine request is still running.
  var pendingDecisions = new WeakMap();
  async function compareDecision(pick) {
    var data = await loadDecision();
    var response = await fetch("/api/explain", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({
      query: DECISION_DSL, decks: [{ name: "andrew_worlds", text: data.deck.text, label: data.deck.label, note: data.deck.note }], deckChoices: ["andrew_worlds"]
    }) });
    var res = await response.json();
    if (!res.ok || res.result && res.result.status === "error") throw new Error("The engine said: " + (res.message || res.error || res.result && res.result.message));
    var by = {};
    var result = res.result || {}, row = result.rows && result.rows[0];
    if (Array.isArray(row)) row.forEach(function (c) { if (c) by[c.var] = c.exact; });
    var estimates = parseEstimates(result.output || "");
    var validRates = ["WorldsBudew", "SwapBudew", "WorldsUltra", "SwapUltra"].every(function (name) {
      return Number.isFinite(percentOfFraction(by[name]));
    });
    var validEstimates = estimates.length === 2 && ["andrew_worlds", "andrew_budew_swap"].every(function (deck, i) {
      var e = estimates[i];
      return e.deck === deck && +e.lo <= e.p && e.p <= +e.hi && +e.hi <= 100;
    });
    if (!validRates || !validEstimates) throw new Error("The engine returned an incomplete comparison. Choose again to retry.");
    return { pick: pick, query: DECISION_DSL, pilot: data.pilot, estimates: estimates,
      budew: { cut: by.WorldsBudew, keep: by.SwapBudew }, ultra: { cut: by.WorldsUltra, keep: by.SwapUltra } };
  }
  function decisionInto(host, entry, save) {
    var sec = el("section", "decision"); sec.setAttribute("aria-label", "Your call: cut the fourth Ultra Ball for a second Budew");
    sec.innerHTML = '<div class="an-pick" role="group" aria-label="Your call"><button type="button" data-pick="cut">Yes, cut the fourth Ultra Ball</button><button type="button" data-pick="keep">No, keep all four</button></div>' +
      '<div class="an-out" aria-live="polite"></div>';
    host.appendChild(sec);
    var out = sec.querySelector(".an-out"), btns = [].slice.call(sec.querySelectorAll("[data-pick]"));
    btns.forEach(function (b) { b.addEventListener("click", function () { choose(b.dataset.pick); }); });
    function showButtons(pick, busy) {
      btns.forEach(function (b) { b.disabled = busy; b.setAttribute("aria-pressed", String(b.dataset.pick === pick)); });
    }
    function showPending(request) {
      showButtons(request.pick, true);
      out.replaceChildren(el("p", "an-wait", "Comparing both lists on the engine…"));
      request.reply.then(show, function (err) {
        btns.forEach(function (b) { b.disabled = false; b.removeAttribute("aria-pressed"); });
        out.replaceChildren(el("p", "an-wait bad", err.message || "The local engine did not answer."));
      });
    }
    function choose(pick) {
      if (entry.decision) {
        var saved = Object.assign({}, entry.decision, { pick: pick });
        show(saved); save(entry, saved); return;
      }
      var motion = beginRun();
      var reply = compareDecision(pick).then(function (saved) {
        save(entry, saved); motion.finish(); return saved;
      }, function (err) {
        motion.stop(); throw err;
      }).finally(function () { pendingDecisions.delete(entry); });
      var request = { pick: pick, reply: reply };
      pendingDecisions.set(entry, request);
      showPending(request);
    }
    function show(saved) {
      showButtons(saved.pick, false);
      var eCut = saved.estimates[0], eKeep = saved.estimates[1];
      var methodOpen = out.querySelector(".an-pilot") && out.querySelector(".an-pilot").open;
      var rows = [
        { k: "Budew in your kept opening seven", c: percentOfFraction(saved.budew.cut), kp: percentOfFraction(saved.budew.keep), cs: saved.budew.cut, ks: saved.budew.keep },
        { k: "Ultra Ball in your kept opening seven", c: percentOfFraction(saved.ultra.cut), kp: percentOfFraction(saved.ultra.keep), cs: saved.ultra.cut, ks: saved.ultra.keep },
        { k: "Budew in play by the end of turn one", est: true, c: eCut.p, kp: eKeep.p, cs: "estimate " + eCut.lo + "–" + eCut.hi + "%", ks: "estimate " + eKeep.lo + "–" + eKeep.hi + "%" }
      ];
      var cutWins = saved.pick === "cut";
      var d0 = rows[0].c - rows[0].kp, d1 = rows[1].c - rows[1].kp, d2 = rows[2].c - rows[2].kp;
      var verdict = cutWins
        ? "Cutting the fourth Ultra Ball: Budew " + pts(d0) + " points in your kept opening seven and " + pts(d2) + " by the end of turn one, Ultra Ball " + pts(d1) + " points in your kept opening seven."
        : "Keeping all four: Budew " + pts(-d0) + " points in your kept opening seven and " + pts(-d2) + " by the end of turn one, Ultra Ball " + pts(-d1) + " points in your kept opening seven.";
      var tbl = '<table class="an-table"><thead><tr><th scope="col"><span class="sr">What</span></th><th scope="col" class="' + (cutWins ? "mine" : "") + '">Cut it<small>2 Budew · 3 Ultra Ball</small></th><th scope="col" class="' + (cutWins ? "" : "mine") + '">Keep four<small>1 Budew · 4 Ultra Ball</small></th><th scope="col">Cutting changes</th></tr></thead><tbody>';
      rows.forEach(function (r) {
        tbl += '<tr><th scope="row">' + r.k + (r.est ? ' <em>estimate</em>' : "") + '</th><td class="' + (cutWins ? "mine" : "") + '"><b>' + r.c.toFixed(2) + '%</b><small>' + esc(r.cs) + '</small></td><td class="' + (cutWins ? "" : "mine") + '"><b>' + r.kp.toFixed(2) + '%</b><small>' + esc(r.ks) + '</small></td><td class="chg"><b>' + pts(r.c - r.kp) + ' points</b></td></tr>';
      });
      tbl += '</tbody></table>';
      out.innerHTML = '<p class="an-you">You chose to <b>' + (cutWins ? "cut it" : "keep all four") + '</b>. The opening seven is kept only if it contains a Basic Pokémon.</p><p class="an-verdict">' + esc(verdict) + '</p>' + tbl +
        '<details class="an-pilot"><summary>How the turn-one estimate was made</summary><p>' + esc(saved.pilot) + ' 10,000 games, seed 2026, going first, quiet opponent.</p></details>' +
        '<p class="an-go"><button type="button" class="why-btn an-edit">Edit and rerun</button><span class="an-hint">Puts the real query in the composer; your last draft stays one Undo away.</span></p>';
      if (methodOpen) out.querySelector(".an-pilot").open = true;
      out.querySelector(".an-edit").addEventListener("click", function () {
        q.focus(); q.select();
        var ok = false; try { ok = document.execCommand("insertText", false, saved.query); } catch (e) { ok = false; }     // keeps your draft in the undo stack
        if (!ok && window.__lab && window.__lab.setQuery) window.__lab.setQuery(saved.query);
        q.dispatchEvent(new Event("input", { bubbles: true })); q.setSelectionRange(q.value.length, q.value.length);
      });
    }
    if (entry.decision) show(entry.decision);
    else if (pendingDecisions.has(entry)) showPending(pendingDecisions.get(entry));
    return sec;
  }
  function esc(s) { return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); }

  return { decisionInto: decisionInto, closeStart: closeStart, arrive: arrive, beginRun: beginRun, runStart: runStart, roomChanged: roomChanged, inView: inView, reveal: reveal, hold: hold, deckMarks: deckMarks, dir: DIR };
})();
