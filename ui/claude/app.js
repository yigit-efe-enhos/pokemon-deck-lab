(function () {
  "use strict";
  // Two verified results from the exact engine (see README / proposal section 6).
  var RESULTS = {
    kept_seven: { phrase: "the seven cards I keep after mulligans", pct: "28.48%", frac: "80997/284381", exact: 80997 / 284381, gloss: "the seven cards I keep after mulligans", short: "kept after mulligans" },
    raw_seven:  { phrase: "the first seven cards I draw",          pct: "22.15%", frac: "196/885",       exact: 196 / 885,       gloss: "the first seven cards I draw",          short: "first seven drawn" }
  };
  var EVENT_PHRASE = "contain Budew";

  var $ = function (id) { return document.getElementById(id); };
  var stage = $("stage"), tokS = $("tok-sample"), tokE = $("tok-event"), phS = $("ph-sample"), phE = $("ph-event");
  var wireS = $("wire-sample"), wireE = $("wire-event"), echo = $("echo"), menu = $("menu");
  var val = $("val"), approx = $("approx"), state = $("state"), answerRow = $("answer-row");
  var runBtn = $("run"), exactBtn = $("exact"), hist = $("history"), reduceBox = $("reduce");

  var current = "kept_seven";   // what the query text says
  var ran = "kept_seven";       // what the shown answer was computed for
  var showExact = false;
  var runs = [];
  var mq = window.matchMedia("(prefers-reduced-motion: reduce)");
  var animate = window.Motion && window.Motion.animate;

  function reduced() { return reduceBox.checked || mq.matches; }
  function safeGet(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function safeSet(k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
  reduceBox.checked = safeGet("reduce") === "1";
  reduceBox.addEventListener("change", function () { safeSet("reduce", reduceBox.checked ? "1" : "0"); });

  /* ---- wires: token bottom to phrase top ---- */
  function rel(el, which) {
    var s = stage.getBoundingClientRect();
    var rects = el.getClientRects();
    var r = which === "last" ? rects[rects.length - 1] : rects[0];
    return { l: r.left - s.left, r: r.right - s.left, t: r.top - s.top, b: r.bottom - s.top, cx: (r.left + r.right) / 2 - s.left };
  }
  function drawWire(path, tok, ph) {
    var a = rel(tok), b = rel(ph);
    var x1 = a.cx, y1 = a.b + 2, x2 = ph.getClientRects().length === 1 ? b.cx : b.l + 40, y2 = b.t - 3;
    var m = (y1 + y2) / 2;
    path.setAttribute("d", "M" + x1 + " " + y1 + " C" + x1 + " " + m + " " + x2 + " " + m + " " + x2 + " " + y2);
  }
  function layout() {
    if (getComputedStyle($("wires")).display === "none") return;
    drawWire(wireS, tokS, phS);
    drawWire(wireE, tokE, phE);
  }

  /* ---- correspondence: draw wire and sweep the wash, or just show it when motion is reduced ---- */
  function focusPair(pair) {
    stage.dataset.focus = pair;
    var wire = pair === "sample" ? wireS : wireE;
    var v = pair === "sample" ? "--u-sample" : "--u-event";
    var src = pair === "sample" ? current : "in_hand(budew)";
    echo.textContent = src;
    echo.className = "echo " + pair;
    var ph = pair === "sample" ? phS : phE;
    var r = rel(ph, "last");
    echo.style.left = Math.max(0, r.l) + "px";
    echo.style.top = (r.b + 8) + "px";
    if (reduced() || !animate) { echo.style.opacity = 1; return; }
    animate(wire, { strokeDashoffset: [1, 0] }, { duration: .28, ease: [.2, .7, .2, 1] });
    animate(stage, { [v]: [0, 1] }, { duration: .32, ease: [.2, .7, .2, 1] });
    animate(echo, { opacity: [0, 1], transform: ["translateY(-3px)", "translateY(0)"] }, { duration: .16 });
  }
  function clearPair() {
    delete stage.dataset.focus;
    echo.style.opacity = 0;
    stage.style.setProperty("--u-sample", 1);
    stage.style.setProperty("--u-event", 1);
  }
  [[tokS, "sample"], [phS, "sample"], [tokE, "event"], [phE, "event"]].forEach(function (p) {
    var el = p[0], pair = p[1];
    el.addEventListener("mouseenter", function () { focusPair(pair); });
    el.addEventListener("focus", function () { focusPair(pair); });
    el.addEventListener("mouseleave", function () { if (document.activeElement !== el) clearPair(); });
    el.addEventListener("blur", function () { setTimeout(function () { if (!stage.contains(document.activeElement) || !document.activeElement.dataset.pair) clearPair(); }, 0); });
  });

  /* ---- editing the sampler ---- */
  function setSampler(name) {
    if (name === current) return;
    current = name;
    tokS.textContent = name;
    tokS.classList.toggle("edited", current !== ran);
    var next = RESULTS[name].phrase;
    if (reduced() || !animate) { phS.textContent = next; }
    else {
      animate(phS, { opacity: [1, 0] }, { duration: .07 }).finished.then(function () {
        phS.textContent = next;
        layout();
        if (stage.dataset.focus === "sample") focusPair("sample");
        animate(phS, { opacity: [0, 1] }, { duration: .12 });
      });
    }
    if (reduced() || !animate) layout();
    stale();
    echo.textContent = name;
  }
  function stale() {
    var dirty = current !== ran;
    answerRow.classList.toggle("stale", dirty);
    state.hidden = !dirty;
    tokS.classList.toggle("edited", dirty);
  }

  /* ---- answer and history ---- */
  function render() {
    var r = RESULTS[ran];
    val.textContent = showExact ? r.frac : r.pct;
    approx.hidden = !showExact && false;
    approx.hidden = false;
    approx.textContent = showExact ? "= " + r.pct : r.frac + " available";
    exactBtn.setAttribute("aria-pressed", showExact ? "true" : "false");
  }
  function addRun() {
    var r = RESULTS[ran];
    runs.unshift({ sampler: ran, pct: r.pct, frac: r.frac, gloss: "How often do " + r.phrase + " contain Budew?", t: new Date() });
    paintHistory();
  }
  function paintHistory() {
    hist.textContent = "";
    runs.forEach(function (run, i) {
      var li = document.createElement("li");
      var b = document.createElement("button");
      b.type = "button"; b.className = "row";
      if (i === 0) b.setAttribute("aria-current", "true");
      b.innerHTML = '<span class="q">?- prob(riley, <b></b>, <i>in_hand(budew)</i>, P).</span><span class="r"></span><span class="e"></span>';
      b.querySelector("b").textContent = run.sampler;
      b.querySelector(".r").textContent = run.pct + "  " + run.frac;
      b.querySelector(".e").textContent = run.gloss;
      b.addEventListener("click", function () { setSampler(run.sampler); });
      li.appendChild(b); hist.appendChild(li);
      if (i === 0 && runs.length > 1 && animate && !reduced()) animate(b, { opacity: [0, 1] }, { duration: .18 });
    });
  }
  function run() {
    if (current === ran && runs.length) { flashAnswer(); return; }
    ran = current;
    stale();
    flashAnswer();
    addRun();
  }
  function flashAnswer() {
    render();
    if (!reduced() && animate) animate(val, { opacity: [.2, 1] }, { duration: .14 });
  }

  /* ---- menu ---- */
  var order = ["kept_seven", "raw_seven"], activeIdx = 0;
  function openMenu() {
    var r = rel(tokS);
    menu.hidden = false;
    menu.style.left = Math.max(0, r.l) + "px";
    menu.style.top = (r.b + 6) + "px";
    tokS.setAttribute("aria-expanded", "true");
    activeIdx = order.indexOf(current);
    paintMenu();
    if (!reduced() && animate) animate(menu, { opacity: [0, 1], transform: ["translateY(-4px)", "translateY(0)"] }, { duration: .12 });
  }
  function closeMenu(returnFocus) {
    menu.hidden = true;
    tokS.setAttribute("aria-expanded", "false");
    if (returnFocus) tokS.focus();
  }
  function paintMenu() {
    order.forEach(function (n, i) {
      var li = $("opt-" + n);
      li.setAttribute("aria-selected", n === current ? "true" : "false");
      li.dataset.active = i === activeIdx ? "true" : "false";
    });
    menu.setAttribute("aria-activedescendant", "opt-" + order[activeIdx]);
  }
  order.forEach(function (n) {
    $("opt-" + n).addEventListener("click", function () { setSampler(n); closeMenu(true); });
  });
  tokS.addEventListener("click", function () { menu.hidden ? openMenu() : closeMenu(); });
  tokS.addEventListener("keydown", function (e) {
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      if (!menu.hidden) { activeIdx = (activeIdx + (e.key === "ArrowDown" ? 1 : order.length - 1)) % order.length; paintMenu(); }
      else setSampler(order[(order.indexOf(current) + (e.key === "ArrowDown" ? 1 : order.length - 1)) % order.length]);
    } else if (e.key === "Enter" && !menu.hidden && !e.ctrlKey && !e.metaKey) {
      e.preventDefault(); setSampler(order[activeIdx]); closeMenu(true);
    } else if (e.key === "Escape" && !menu.hidden) { e.preventDefault(); closeMenu(true); }
  });
  document.addEventListener("mousedown", function (e) { if (!menu.hidden && !menu.contains(e.target) && e.target !== tokS) closeMenu(); });

  /* ---- keys and buttons ---- */
  document.addEventListener("keydown", function (e) {
    var typing = /input|textarea/i.test(e.target.tagName);
    if (typing) return;
    if ((e.key === "r" || e.key === "R") && !e.metaKey && !e.altKey) { e.preventDefault(); run(); }
    else if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) { e.preventDefault(); run(); }
    else if ((e.key === "e" || e.key === "E") && !e.metaKey && !e.ctrlKey) { e.preventDefault(); showExact = !showExact; render(); }
  });
  runBtn.addEventListener("click", run);
  exactBtn.addEventListener("click", function () { showExact = !showExact; render(); });
  window.addEventListener("resize", layout);
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(layout);

  /* ---- start ---- */
  render();
  addRun();
  layout();
  // review hooks: index.html#raw (edited, not rerun), #raw-run (rerun), #hover-event
  var h = location.hash;
  if (h === "#raw" || h === "#raw-run") { setSampler("raw_seven"); if (h === "#raw-run") setTimeout(run, 60); }
  if (h === "#hover-event") setTimeout(function () { focusPair("event"); }, 50);
  window.__deckNotebook = { setSampler: setSampler, run: run, focusPair: focusPair, clearPair: clearPair };
})();
