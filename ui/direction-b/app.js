(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var deckEl = $("deck"), nameEl = $("deck-name"), countEl = $("count"), revEl = $("rev"), issuesEl = $("issues");
  var pickBtn = $("deck-pick"), pickLabel = $("deck-pick-label"), menuEl = $("deck-menu"), edEl = $("ed"), viewEl = $("deck-view");
  var libinfo = $("libinfo"), edName = $("ed-name"), welcome = $("welcome"), decksGrid = $("decks-grid"), deckGrid = $("deck-grid");
  var gutter = $("gutter"), bands = $("bands"), transcript = $("transcript"), scrollEl = $("scroll");
  var q = $("q"), form = $("prompt-form"), runBtn = $("run"), exampleBtn = $("example"), animBox = $("animate");
  var main = $("main"), moments = $("moments"), momentList = $("moment-list");
  var animate = window.Motion && window.Motion.animate;
  var mq = window.matchMedia("(prefers-reduced-motion: reduce)");
  var view = "mine";      // what the editor pane shows: "mine" (the player's own list) or an example deck's id

  /* ---------- state ---------- */
  var chat = { id: 1, entries: [], place: {} };
  var S = { chats: [chat], revs: [], animated: {}, nextId: 2 };
  var historyReady = false;
  Object.defineProperty(S, "entries", { get: function () { return chat.entries; } });
  var rowNotes = [];     // what the engine did with accepted rows that the pasted text does not say
  var issues = [], checkToken = 0, checkTimer = null, checked = null, checkedFor = null, lastRunKey = null;
  var histIdx = -1, histDraft = "";

  function get(k) { try { return localStorage.getItem(k); } catch (e) { return null; } }
  function put(k, v) { try { localStorage.setItem(k, v); } catch (e) {} }
  /* ---------- the "Animate explanations" switch ----------
   * A stored choice always wins. Until the player has chosen, it follows the device's reduced-motion
   * setting (live). An earlier "Reduce motion" tick counts as a choice. Turning it off settles any
   * introduction that is playing; turning it on forgets which queries were already animated, so the
   * next query animates even if it was run before. */
  var animOn = true;
  function storedAnimate() {
    var v = get("dl.animate");
    if (v === "1" || v === "0") return v === "1";
    var old = get("dl.reduce");
    return old === "1" || old === "0" ? old !== "1" : null;
  }
  function paintMotion() { animBox.checked = animOn; document.documentElement.dataset.motion = animOn ? "on" : "off"; }
  function setMotion(on) {
    var was = animOn; animOn = on; paintMotion();
    if (!on) Object.keys(stages).forEach(function (k) { stages[k].settle(); });
    else if (!was) S.animated = {};
  }
  animOn = storedAnimate() !== null ? storedAnimate() : !mq.matches;
  paintMotion();
  animBox.addEventListener("change", function () { put("dl.animate", animBox.checked ? "1" : "0"); setMotion(animBox.checked); });
  function followDevice() { if (storedAnimate() === null) setMotion(!mq.matches); }
  if (mq.addEventListener) mq.addEventListener("change", followDevice); else if (mq.addListener) mq.addListener(followDevice);
  function reduced() { return !animOn || !animate; }
  function saveState(entry, removed) {
    if (!historyReady) return;
    try { return ConversationHistory.save(S, entry ? [entry] : [], removed); }
    catch (_) { ConversationHistory.storageError(); }
  }
  function savePlace(room) {
    if (!historyReady) return;
    put("dl.chat.place." + room.id, JSON.stringify(room.place));
  }
  function saveDraft() {
    chat.place.draft = q.value;
    chat.place.selection = [q.selectionStart, q.selectionEnd];
    chat.place.exampleContext = exCtx;
    savePlace(chat);
  }
  function saveDeck() { put("dl.deck", JSON.stringify({ name: nameEl.value, text: deckEl.value })); }

  /* ---------- deck rows ---------- */
  var ROW = /^\s*(\d+)\s+(\S.*?)\s*$/;
  function parseRows(text) {
    var out = [];
    text.split("\n").forEach(function (line, i) {
      var m = ROW.exec(line);
      if (m && !/^\s*#/.test(line)) out.push({ line: i + 1, qty: +m[1], label: m[2], key: m[2].toLowerCase().replace(/\s+/g, " ") });
    });
    return out;
  }
  // A revision is the alias plus the exact text the player pasted. Anything the engine would read
  // differently (a row it cannot read, a typo, a comment) is therefore a different revision; two
  // revisions are never merged because their card counts or their answers happen to match.
  function deckKey(text, name) {
    return (name === undefined ? nameEl.value : name) + "\u0000" + text;
  }
  function total(text) { return parseRows(text).reduce(function (a, r) { return a + r.qty; }, 0); }
  function cardName(label) { return label.replace(/\s+[A-Z][A-Z0-9-]{1,4}\s+\S+$/, ""); }
  function diffRevs(from, to) {
    function tally(text) { var m = {}; parseRows(text).forEach(function (r) { var k = cardName(r.label); m[k] = (m[k] || 0) + r.qty; }); return m; }
    var a = tally(from), b = tally(to), out = [];
    Object.keys(b).forEach(function (k) { var d = b[k] - (a[k] || 0); if (d) out.push((d > 0 ? "+" : "−") + Math.abs(d) + " " + k); });
    Object.keys(a).forEach(function (k) { if (!(k in b)) out.push("−" + a[k] + " " + k); });
    return out;
  }
  function revFor(snap) {
    var key = deckKey(snap.text, snap.name);
    for (var i = 0; i < S.revs.length; i++) if (S.revs[i].key === key) return S.revs[i];
    var r = { n: S.revs.length + 1, key: key, text: snap.text, name: snap.name, count: total(snap.text) };
    S.revs.push(r);
    return r;
  }

  /* ---------- editor chrome ---------- */
  var lineCount = 0;
  function paintLines() {
    var n = deckEl.value.split("\n").length;
    if (n !== lineCount) {
      var g = "", b = "";
      for (var i = 1; i <= n; i++) { g += "<div data-l='" + i + "'>" + i + "</div>"; b += "<div data-l='" + i + "'></div>"; }
      gutter.innerHTML = g; bands.innerHTML = b; lineCount = n;
    }
    gutter.querySelectorAll(".bad, .note").forEach(function (e) { e.classList.remove("bad", "note"); e.removeAttribute("title"); });
    bands.querySelectorAll(".bad, .note").forEach(function (e) { e.classList.remove("bad", "note"); });
    rowNotes.forEach(function (n) {
      if (n.correction) return;      // a resolved typo is drawn as a squiggle under the word (ux.js), not as a row fill
      var gl = gutter.children[n.line - 1], bl = bands.children[n.line - 1];
      if (gl) { gl.classList.add("note"); gl.title = n.message; }
      if (bl) bl.classList.add("note");
    });
    issues.forEach(function (it) {
      if (!it.line) return;
      var gl = gutter.children[it.line - 1], bl = bands.children[it.line - 1];
      if (gl) { gl.classList.add("bad"); gl.title = it.message; }
      if (bl) bl.classList.add("bad");
    });
    syncScroll(); paintCaretRow();
    UX.deckMarks(rowNotes);
  }
  function syncScroll() {
    var t = "translateY(" + (-deckEl.scrollTop) + "px)";
    gutter.style.transform = t; bands.style.transform = t;
  }
  var curRow = -1;
  function paintCaretRow() {
    if (curRow >= 0 && bands.children[curRow]) bands.children[curRow].classList.remove("cur");
    var row = deckEl.value.slice(0, deckEl.selectionStart).split("\n").length - 1;
    if (document.activeElement === deckEl && bands.children[row]) bands.children[row].classList.add("cur");
    curRow = row;
  }
  function paintCount() {
    var n = total(deckEl.value), blank = !deckEl.value.trim();
    var shown = view === "mine" ? n : (libDeckById(view) ? total(libDeckById(view).text) : n);
    countEl.textContent = view === "mine" ? (blank ? "empty" : n + (n === 60 ? " cards" : " of 60 cards")) : shown + " cards";
    countEl.classList.toggle("bad", view === "mine" && !blank && n !== 60);
    $("tab-count").textContent = blank ? "" : "(" + n + ")";
    $("con-deck").textContent = view === "mine" ? (nameEl.value || "my deck") : (libDeckById(view) ? libDeckById(view).label : "deck");
    var key = deckKey(deckEl.value);
    var cur = S.revs.filter(function (r) { return r.key === key; })[0];
    var last = lastRunKey && S.revs.filter(function (r) { return r.key === lastRunKey; })[0];
    revEl.textContent = cur ? "list r" + cur.n : (S.revs.length ? "edited since r" + (last ? last.n : S.revs.length) : "");
    paintChips();
  }
  function paintIssues(st) {
    issuesEl.textContent = "";
    if (!deckEl.value.trim()) { var b0 = document.createElement("div"); b0.className = "ok"; b0.textContent = "Your deck is empty. Paste a list, or type one card per row. It is saved as you type, even unfinished."; issuesEl.appendChild(b0); return; }
    if (!st) { var c = document.createElement("div"); c.className = "ok"; c.textContent = "Checking the list with the engine…"; issuesEl.appendChild(c); return; }
    if (st.ok) {
      issuesEl.appendChild(el("div", "ok", "All rows read. The engine accepts this list."));
      var scope = st.checks || {};
      var more = el("details", "check-scope"); more.appendChild(el("summary", null, "What was checked"));
      more.appendChild(el("p", null, "Checked 60 cards, at least one Basic Pokémon, copy limits, ACE SPEC and Radiant Pokémon limits, and printing eligibility in the " +
        (scope.catalogDate ? "Standard catalog dated " + scope.catalogDate : "pinned Standard catalog") + "."));
      if (scope.unknownEligibilityDates) {
        more.appendChild(el("p", null, "First tournament eligibility dates are unknown for " +
          scope.unknownEligibilityDates + (scope.unknownEligibilityDates === 1 ? " printing." : " printings.")));
      }
      if (scope.bansVerified === false) {
        more.appendChild(el("p", null, "Event-specific rules and the ban list require a separate check."));
      }
      issuesEl.appendChild(more);
      rowNotes.forEach(function (n) {
        if (n.correction) return;
        var b = document.createElement("button"); b.type = "button"; b.className = "iss note";
        var rn = document.createElement("span"); rn.className = "rn"; rn.textContent = "Row " + n.line; b.appendChild(rn);
        b.appendChild(importNote(n, { text: deckEl.value }));
        b.addEventListener("click", function () { jumpTo(n.line); });
        issuesEl.appendChild(b);
      });
      return;
    }
    if (st.issues && st.issues.length) {
      st.issues.forEach(function (it) {
        var b = document.createElement("button"); b.type = "button"; b.className = "iss";
        var rn = document.createElement("span"); rn.className = "rn"; rn.textContent = it.line ? "Row " + it.line : "List";
        b.appendChild(rn);
        b.appendChild(document.createTextNode(it.message + ". "));
        if (it.fix) { var f = document.createElement("span"); f.className = "fix"; f.textContent = "Fix: " + it.fix + "."; b.appendChild(f); }
        if (it.row) { var r = document.createElement("div"); r.className = "row"; r.textContent = it.row; b.appendChild(r); }
        b.addEventListener("click", function () { if (it.line) jumpTo(it.line); });
        issuesEl.appendChild(b);
      });
    } else {
      var m = document.createElement("div"); m.className = "none";
      var n = total(deckEl.value);
      m.textContent = n !== 60 ? "This list has " + n + " cards; a deck needs exactly 60. It is saved as you type, and questions about it wait until it is complete." : st.message;
      issuesEl.appendChild(m);
    }
  }
  function jumpTo(line) {
    var lines = deckEl.value.split("\n"), pos = 0;
    for (var i = 0; i < line - 1; i++) pos += lines[i].length + 1;
    deckEl.focus(); deckEl.setSelectionRange(pos, pos + (lines[line - 1] || "").length);
    deckEl.scrollTop = Math.max(0, (line - 4) * 20); syncScroll(); paintCaretRow();
  }
  function scheduleCheck() {
    clearTimeout(checkTimer);
    issues = []; rowNotes = []; paintLines();
    paintIssues(null); paintMine();
    checkTimer = setTimeout(doCheck, 450);
  }
  function post(path, body) {
    return fetch(path, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) }).then(function (r) { return r.json(); });
  }
  function doCheck() {
    var tok = ++checkToken, sent = { name: nameEl.value, text: deckEl.value };
    function current() { return tok === checkToken && sent.name === nameEl.value && sent.text === deckEl.value; }
    if (!sent.text.trim()) { checked = { ok: false, blank: true, issues: [] }; checkedFor = sent; issues = []; rowNotes = []; paintLines(); paintIssues(null); paintMine(); return Promise.resolve(); }
    return post("/api/check", sent).then(function (st) {
      if (!current()) return;
      checked = st; checkedFor = sent; issues = st.issues || []; rowNotes = st.notes || []; paintLines(); paintIssues(st); paintMine();
    }).catch(function () {
      if (!current()) return;
      issuesEl.textContent = "The local engine server is not answering. Reopen it with ui/direction-b/open.sh.";
    });
  }
  function nameProblem() {
    var n = nameEl.value;
    if (!/^[a-z][a-z0-9_]*$/.test(n)) return "Use lowercase letters, digits and underscores, starting with a letter.";
    if (libIds().indexOf(n) >= 0) return n + " is the name of an example deck. Choose another name for your own list.";
    return "";
  }
  function validName() {
    var why = nameProblem(), note = $("name-note");
    nameEl.setAttribute("aria-invalid", why ? "true" : "false");
    nameEl.title = why;
    if (why) { note.textContent = why; note.classList.add("bad"); }
    else {
      note.classList.remove("bad"); note.textContent = "in questions, as in ";
      var c = el("code"); c.id = "name-ex";
      PDLSyntax.append(c, "prob(" + nameEl.value + ", …)");
      note.appendChild(c);
    }
    return !why;
  }
  // The library of example decks (data/collection.json, through Stories.load)
  function libDeckList() { var d = Stories.data(); return d ? d.decks : []; }
  function libDeckById(id) { return libDeckList().filter(function (d) { return d.id === id; })[0]; }
  function libIds() { return libDeckList().map(function (d) { return d.id; }); }
  function cardKey(label) {
    return cardName(label).normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/['’]/g, "").replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "");
  }
  // the first Pokémon row of a list is where its main line starts: a fair first question to ask
  function starterCard(d) { var r = parseRows(d.text)[0]; return r ? cardKey(r.label) : "dreepy"; }
  function deckName(d) { return d.archetype + " · " + d.player; }
  deckEl.addEventListener("input", function () { paintCount(); saveDeck(); scheduleCheck(); });
  deckEl.addEventListener("beforeinput", function () { if (view !== "mine") setView("mine"); });
  deckEl.addEventListener("scroll", syncScroll);
  ["keyup", "click", "focus", "blur"].forEach(function (ev) { deckEl.addEventListener(ev, paintCaretRow); });
  nameEl.addEventListener("input", function () { validName(); paintCount(); saveDeck(); scheduleCheck(); });

  /* ---------- splitter ---------- */
  var split = $("split");
  function setW(w) { w = Math.max(320, Math.min(760, w)); document.documentElement.style.setProperty("--ed-w", w + "px"); split.setAttribute("aria-valuenow", w); put("dl.w", w); relayoutAll(); }
  split.addEventListener("pointerdown", function (e) {
    split.setPointerCapture(e.pointerId); split.classList.add("drag");
    function mv(ev) { setW(ev.clientX); }
    function up() { split.classList.remove("drag"); split.removeEventListener("pointermove", mv); split.removeEventListener("pointerup", up); }
    split.addEventListener("pointermove", mv); split.addEventListener("pointerup", up);
  });
  split.addEventListener("keydown", function (e) {
    var w = parseInt(getComputedStyle(document.documentElement).getPropertyValue("--ed-w"), 10) || 460;
    if (e.key === "ArrowLeft") { e.preventDefault(); setW(w - 24); } else if (e.key === "ArrowRight") { e.preventDefault(); setW(w + 24); }
  });
  if (get("dl.w")) document.documentElement.style.setProperty("--ed-w", get("dl.w") + "px");

  /* ---------- tabs (phone) ---------- */
  function tab(which) {
    main.dataset.tab = which;
    if (window.matchMedia("(max-width: 820px)").matches) put("dl.tab", which);
    $("tab-list").setAttribute("aria-pressed", which === "list");
    $("tab-console").setAttribute("aria-pressed", which === "console");
    if (which === "console") relayoutAll();
  }
  $("tab-list").addEventListener("click", function () { tab("list"); });
  $("tab-console").addEventListener("click", function () { tab("console"); });

  /* ---------- transcript rendering ---------- */
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function partsInto(parent, parts, withTab, isQuery) {
    var source = isQuery ? parts.map(function (p) { return p.t; }).join("") : "";
    var highlights = isQuery ? PDLSyntax.ranges(source) : [];
    var pos = 0;
    parts.forEach(function (p) {
      var target = parent;
      if (p.p) {
        target = el("span", "pair"); target.dataset.p = p.p; target.tabIndex = withTab ? 0 : -1;
        parent.appendChild(target);
      }
      if (isQuery) PDLSyntax.append(target, source, highlights, pos, pos + p.t.length);
      else target.appendChild(document.createTextNode(p.t));
      pos += p.t.length;
    });
  }
  function fmtInt(n) { return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ","); }

  function renderWhy(entry) {
    var res = entry.res, w = res.why, box = el("div", "why");
    box.id = "why-" + entry.id; box.hidden = true;
    function p(html) { var d = el("p"); d.innerHTML = html; box.appendChild(d); return d; }
    if (w.kind === "hand") {
      p("Your list has <b>" + w.copies + " " + esc(w.card) + "</b> and <b>" + w.basics + " Basics</b> in <b>" + w.size + " cards</b>.");
      if (w.sampler === "kept_seven") {
        if (w.targetIsBasic) p("Every hand with " + esc(w.card) + " is keepable, because " + esc(w.card) + " is a Basic.");
        else p("A hand with " + esc(w.card) + " is kept only if it also holds a Basic, so hands with " + esc(w.card) + " and no Basic are taken out of the count.");
        p("The denominator is all seven-card hands with at least one Basic: you keep a seven only when it has one.");
      } else {
        p("Raw seven is the first seven cards drawn, before any mulligan, so the denominator is every seven-card hand.");
      }
      if (w.checked) {
        var pre = el("pre", "expr");
        pre.textContent = "P = (" + w.numeratorExpr + ") / (" + w.denominatorExpr.replace(/^\(|\)$/g, "") + ")".replace("()", "") ;
        pre.textContent = "P = (" + w.numeratorExpr + ") / (" + w.denominatorExpr + ")\n  = " + fmtInt(w.numerator) + " / " + fmtInt(w.denominator) + "\n  = " + w.reduced + "\n  ≈ " + res.percent;
        box.appendChild(pre);
        var n = el("p", "note"); n.innerHTML = "The engine returned <b>" + w.reduced + "</b>; this expression gives the same fraction <span class='ok'>✓</span>";
        box.appendChild(n);
      } else {
        var n2 = el("p", "note"); n2.textContent = "The engine returned " + res.fraction + ". The simple expression for this query did not reproduce it, so it is not shown.";
        box.appendChild(n2);
      }
    } else if (w.kind === "open") {
      var ul = el("ul");
      w.assumptions.forEach(function (a) { ul.appendChild(el("li", null, a)); });
      p("<b>Assumptions the engine used</b>"); box.appendChild(ul);
      var rt = el("table", "routes"), max = w.total || 100;
      var names = routeNames(w.card);
      w.routes.forEach(function (r) {
        var tr = el("tr");
        tr.appendChild(el("td", null, names[r.label] || r.label));
        var tdb = el("td", "b"), bar = el("div", "bar"); bar.style.width = (r.pct / max * 100) + "%"; tdb.appendChild(bar); tr.appendChild(tdb);
        tr.appendChild(el("td", "n", r.pct.toFixed(2) + "%")); rt.appendChild(tr);
      });
      var tt = el("tr", "tot"); tt.appendChild(el("td", null, w.card + " in play")); tt.appendChild(el("td")); tt.appendChild(el("td", "n", res.percent)); rt.appendChild(tt);
      if (w.failure != null) { var ft = el("tr", "fail"); ft.appendChild(el("td", null, "Not in play")); ft.appendChild(el("td")); ft.appendChild(el("td", "n", w.failure.toFixed(2) + "%")); rt.appendChild(ft); }
      p("<b>Where the success comes from</b>, each route counted once, in the order the pilot tries them:"); box.appendChild(rt);
      if (w.excluded && w.excluded.length) {
        p("<b>Drawn and counted, but their effects are never played:</b>");
        var u2 = el("ul"); w.excluded.forEach(function (x) { u2.appendChild(el("li", null, x)); }); box.appendChild(u2);
      }
      var d = el("details"); d.appendChild(el("summary", null, "Pilot steps")); d.appendChild(el("pre", null, (w.pilotTitle || "") + "\n" + (w.pilot || []).join("\n"))); box.appendChild(d);
      if (w.engine) box.appendChild(el("p", "note", w.engine));
    }
    return box;
  }
  function routeNames(card) {
    return {
      "setup/active": card + " is the Active Pokémon at setup",
      "pre_lillie/bench": "Benched from hand",
      "pre_lillie/poffin": "Found with Buddy-Buddy Poffin",
      "post_lillie/bench": "Benched after Lillie’s Determination",
      "post_lillie/poffin": "Poffin after Lillie’s Determination"
    };
  }
  function esc(s) { return String(s).replace(/[&<>]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;" }[c]; }); }

  function norm(qs) { return qs.replace(/\s+/g, ""); }
  /* ---------- explained entries (stage.js over the engine's description) ---------- */
  var stages = {};
  var pendingMotion = new Map();
  function revOf(entry) { return S.revs.filter(function (r) { return r.n === entry.rev; })[0]; }
  function chipFor(entry) {
    var rev = revOf(entry);
    var chip = el("button", "chip", "r" + entry.rev); chip.type = "button"; chip.dataset.rev = entry.rev;
    chip.title = "The list this ran against (" + (rev ? rev.count + " cards" : "") + "). Click to put it back in the editor.";
    return chip;
  }
  function renderExplained(entry, li) {
    var host = el("div", "xq-host");
    if (stages[entry.id]) stages[entry.id].destroy();
    var stage = QueryStage.create(host, entry.res, {
      aside: isLib(entry) ? null : chipFor(entry), reduced: reduced,
      onEdit: function (id, slot, option) { editEntry(entry, li, id, slot, option); }
    });
    stages[entry.id] = stage;
    li.appendChild(host);
    var out = el("div", "xq-out"); out.setAttribute("aria-live", "polite");
    li.appendChild(out);
    paintResult(entry, out);
  }
  function probCells(res) {
    var r = res && res.result; if (!r || r.rows.length !== 1) return [];
    return r.rows[0].filter(function (c) { return c.kind === "probability"; });
  }
  // card name -> display label for the list a result was computed on (same keys the engine uses)
  function labelsFor(text) {
    var m = {};
    parseRows(text || "").forEach(function (r) {
      var name = cardName(r.label), key = name.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/['’]/g, "").replace(/[^a-z0-9]+/g, "_").replace(/^_+|_+$/g, "");
      if (key && !m[key]) m[key] = name.replace(/'/g, "’");
    });
    return m;
  }
  // Which deck produced one answer, as the engine reports it for that check (a question can name several).
  function deckInfo(entry, name) {
    var d = libDeckById(name), snap = entry.mine || entry.bind, rv = revOf(entry);
    if (snap && snap.name === name) {
      var n = rv ? rv.count : total(snap.text);
      return { kind: "mine", short: "your list “" + name + "”" + (rv ? " (list r" + rv.n + ")" : ""),
               deckName: name + (rv ? " (list r" + rv.n + ", " : " (") + n + " cards)", deckNote: name + (rv ? ", list r" + rv.n : "") + ", " + n + " cards",
               labels: labelsFor(snap.text) };
    }
    if (d) {
      var fb = name === "riley" && entry.fallback ? ", used because " + entry.fallback : "";
      return { kind: "lib", fallback: !!fb, short: d.label + fb, deckName: d.label + " (60 cards)", deckNote: d.label + ", 60 cards", labels: labelsFor(d.text) };
    }
    var made = entry.deckLabels && entry.deckLabels[name];     // a copy the query made: named by the edit that produced it
    return { kind: "other", short: made || name, deckName: made || name, deckNote: made || name, labels: {} };
  }
  function checkContext(entry) {
    var rv = revOf(entry);
    if (!entry.lcOpen) entry.lcOpen = {};
    var base;
    if (isLib(entry)) {
      var phrase = deckPhrase(entry);
      base = { entryId: entry.id, open: entry.lcOpen, labels: entryLabels(entry), deckName: phrase + " (60 cards)", deckNote: phrase + ", 60 cards" };
    } else {
      base = { entryId: entry.id, open: entry.lcOpen, labels: labelsFor(rv && rv.text),
               deckName: rv ? (rv.name || "the deck") + " (list r" + entry.rev + ", " + rv.count + " cards)" : "the deck",
               deckNote: rv ? (rv.name || "deck") + ", list r" + entry.rev + ", " + rv.count + " cards" : "" };
    }
    // each check names its own deck, so two answers about two decks never share one label
    base.estimate = !!(entry.res && entry.res.result && entry.res.result.estimate);
    base.deckFor = function (c) {
      if (!c || !c.deck) return null;
      var i = deckInfo(entry, c.deck), has = Object.keys(i.labels).length > 0;
      return { deckName: i.deckName, deckNote: i.deckNote, labels: has ? i.labels : base.labels };
    };
    return base;
  }
  function deckShort(entry, c) { return c && c.deck ? deckInfo(entry, c.deck) : null; }
  function deckTag(di, small) {
    var s = el("span", "onwhich" + (di.fallback ? " fb" : ""), "on " + di.short);
    s.title = di.fallback ? "Riley’s deck stands in here: the list you asked for could not be used." : "The deck this answer was computed on";
    return s;
  }
  // Every named deck represented in the answer, in query order.
  function queriedDecks(entry, res) {
    var seen = [];
    function add(name) { if (name && seen.indexOf(name) < 0) seen.push(name); }
    (res.terms || []).forEach(function (t) { if (t.role === "deck" && /^[a-z][a-z0-9_]*$/.test(t.text)) add(t.text); });
    ((res.result && res.result.openingChecks) || []).forEach(function (c) { add(c.deck); });
    return seen;
  }
  function decksPhrase(entry, res) {
    return queriedDecks(entry, res).map(function (n) { return deckInfo(entry, n).short; }).join(" and ");
  }
  // text of a deck as the engine imported it, for the printing lines
  function textOfDeck(entry, name) {
    var snap = entry.mine || entry.bind;
    if (snap && snap.name === name) return snap.text;
    var d = libDeckById(name); return d ? d.text : "";
  }
  function printingLabel(entry, name, id) {
    var m = /^([a-z0-9-]+)_(.+)$/.exec(id), want = m ? (m[1] + " " + m[2]).toLowerCase() : id;
    var row = parseRows(textOfDeck(entry, name)).filter(function (r) { return r.label.toLowerCase().replace(/\s+/g, " ").slice(-want.length) === want; })[0];
    return row ? row.label : id.replace(/_/, " ").toUpperCase();
  }
  // The engine identifies selectors that read printing-specific card data.
  function printingNotes(entry, res) {
    var checks = (res.result.openingChecks || []).concat(res.result.printingReads || []).filter(function (c) { return c.printingMatches && c.printingMatches.length; });
    if (!checks.length) return null;
    var box = el("div", "pnote");
    checks.forEach(function (c) {
      c.printingMatches.forEach(function (pm) {
        var d = el("details", "pnote-i"), sm = el("summary");
        sm.appendChild(el("span", "pn-h", "Depends on the imported printings")); sm.appendChild(el("span", "pn-atom", pm.atom));
        d.appendChild(sm);
        var lib = libDeckById(c.deck), unver = lib && lib.printings && lib.printings.status === "unverified";
        d.appendChild(el("p", null, pm.atom + " uses catalog data associated with printings. Matched in " + deckInfo(entry, c.deck).short + " · " +
          (pm.printings.length ? pm.printings.map(function (x) { return (x.name ? x.name + " " + x.printing : printingLabel(entry, c.deck, x.id)) + " ×" + x.qty; }).join(", ") : "no printing") + "." +
          (unver ? " The example list’s printings are unverified (as displayed by Limitless), so check them if the answer matters." : "")));
        box.appendChild(d);
      });
    });
    return box;
  }
  // What the importer did that the pasted text does not say, shown with the result that used it
  function noteBody(n, snap) {
    var c = n.correction;
    if (!c) {
      var m = /name `(.+?)` is unknown, but (.+?) identifies exactly one printing: using (.+)$/.exec(n.message);
      if (m) c = { original: m[1], printing: m[2], resolved: m[3], row: snap.text.split("\n")[n.line - 1] || "" };
    }
    return c ? "You wrote “" + c.row.trim() + "”. " + c.printing + " identifies " + c.resolved + ", so the engine used " + c.resolved + ". Your text is unchanged."
             : n.message + ". Your text is unchanged.";
  }
  function importNote(n, snap) {
    var c = n.correction, node = el("span", c ? "deck-correction" : null, noteBody(n, snap));
    if (c) {
      node.dataset.original = c.original;
      node.dataset.resolved = c.resolved;
      node.dataset.printing = c.printing;
      node.dataset.row = c.row;
      node.dataset.line = n.line;
    }
    return node;
  }
  function rowNotesFor(entry) {
    var snap = entry.mine || entry.bind; if (!snap || !entry.notes || !entry.notes.length) return null;
    var box = el("div", "rnote"); box.setAttribute("role", "note");
    entry.notes.forEach(function (n) {
      var line = el("p", null, "Row " + n.line + " · "); line.appendChild(importNote(n, snap)); box.appendChild(line);
    });
    return box;
  }
  function choose(n, k) {
    if (k > n) return 0n;
    var value = 1n;
    for (var i = 1; i <= k; i++) value = value * BigInt(n - i + 1) / BigInt(i);
    return value;
  }
  function handCountInto(panel, c) {
    var o = c.observation, e = c.event;
    if (!c.printings || e.op !== "atLeast" || e.k !== 1) return;
    var kept = o.kind === "kept_seven", k = o.kind === "draw" ? o.k : 7;
    var size = 0, missesTarget = 0, missesBasic = 0, missesBoth = 0;
    c.printings.forEach(function (p) {
      var target = p.flags[e.atom] === "1", basic = kept && p.flags[o.basic] === "1";
      size += p.qty;
      if (!target) missesTarget += p.qty;
      if (!basic) missesBasic += p.qty;
      if (!target && !basic) missesBoth += p.qty;
    });
    var hands = choose(size, k), keptHands = kept ? hands - choose(missesBasic, k) : hands;
    var withoutTarget = choose(missesTarget, k) - (kept ? choose(missesBoth, k) : 0n);
    var qualifying = keptHands - withoutTarget;
    panel.appendChild(el("p", null, (size - missesTarget) + " of " + size + " cards match " + c.atoms[e.atom] +
      (kept ? ". " + (size - missesBasic) + " cards can keep an opening hand." : ".")));
    panel.appendChild(el("pre", "expr", "Qualifying hands / " + (kept ? "kept hands" : "all hands") +
      "\n= " + fmtInt(qualifying) + " / " + fmtInt(keptHands) + "\n= " + c.racket.fraction));
  }
  // The counting for one checked value goes inside that value's own Lean "Why?" panel (no separate button).
  function countingInto(entry, item, lc, lcx) {
    var c = item.check, o = c.observation;
    if (!o || ["raw_seven", "kept_seven", "draw"].indexOf(o.kind) < 0 || !c.racket || c.racket.status !== "ok") return false;
    var host = lc.below.filter(function (n) { return n.id === LeanCheck.panelId(lcx, item); })[0];
    if (!host) return false;
    var info = deckInfo(entry, c.deck), sec = el("div", "lc-counting");
    sec.appendChild(el("p", "lc-h", "The counting"));
    if (c.status !== "agreement") { var fr = el("p", "lc-frac"); fr.appendChild(document.createTextNode("Exact fraction: ")); fr.appendChild(el("b", null, c.racket.fraction)); sec.appendChild(fr); }
    sec.appendChild(el("p", "lc-note", "Deck revision: " + info.deckNote + "."));
    handCountInto(sec, c);
    if (c.printings) {
      var resolved = el("details");
      resolved.appendChild(el("summary", null, "Resolved counting inputs"));
      resolved.appendChild(el("p", null, "Selector flags in order · " + c.atoms.join(", ")));
      resolved.appendChild(el("pre", "resolved-input", c.printings.map(function (p) { return p.id + " ×" + p.qty + "  " + p.flags; }).join("\n")));
      sec.appendChild(resolved);
    }
    var text = textOfDeck(entry, c.deck);
    if (text) {
      var source = el("details");
      source.appendChild(el("summary", null, "Source deck text"));
      source.appendChild(el("pre", "deck-input", text));
      sec.appendChild(source);
    }
    host.insertBefore(sec, host.lastChild);      // above the technical details, inside the same panel
    return true;
  }
  function editAndRerun(entry) {
    var b = el("button", "why-btn edit-query", "Edit and rerun"); b.type = "button";
    b.addEventListener("click", function () {
      restoreExampleContext(Examples.withText(entry.exampleContext, entry.query));
      tab("console"); setQuery(entry.query, isFailure(entry) ? entry.id : null); histIdx = -1;
      q.focus(); q.setSelectionRange(q.value.length, q.value.length);
    });
    return b;
  }
  var pendingFallback = null;
  function paintResult(entry, out) {
    var res = entry.res, r = res.result;
    var lc = LeanCheck.build(res, checkContext(entry)), lcx = checkContext(entry);
    var counted = 0, isEstimate = r.estimate || /^ESTIMATE \(/m.test(r.output || "");
    function checksInto(parent, c, ri) {
      var it = lc.byKey["b" + ri + ":" + c.var], di = it && deckShort(entry, it.check);
      if (di) parent.appendChild(deckTag(di));
      if (it) {
        parent.appendChild(LeanCheck.indicator(it, lcx));
        if (countingInto(entry, it, lc, lcx)) counted++;
      }
    }
    out.textContent = "";
    var report = TurnReports.render(r, function (name) { return deckInfo(entry, name).short; });
    if (report) {
      entry.deckLabels = report.labels;
      var host = out.parentElement.querySelector(".xq-host");
      if (host) out.parentElement.insertBefore(out, host);
      if (r.status === "true" || r.status === "values") out.appendChild(report.host);
    }
    if (entry.editError) { out.appendChild(el("div", "diag", "Edit not applied: " + entry.editError)); }
    if (r.status === "values" && r.rows.length === 1) {
      var line = el("div", "line");
      r.rows[0].forEach(function (c) {
        if (c.kind === "probability" || (c.kind === "number" && c.exact.indexOf("/") >= 0)) {
          var x = el("span", "exact");
          x.innerHTML = c.kind === "probability"
            ? esc(c.var) + " = <b>" + esc(c.exact) + "</b> <i>" + esc(c.display.replace(/ \(.*\)$/, "")) + "</i>"
            : esc(c.var) + " = <b>" + esc(c.exact) + "</b> exactly (" + esc(c.display.replace(/^.*?\(/, "").replace(/\)$/, "")) + ")";
          line.appendChild(x);
        } else line.appendChild(el("span", "binding", c.var + " = " + c.display));
        checksInto(line, c, 0);
      });
      out.appendChild(line);
    } else if (r.status === "values") {
      var tb = el("table"), hr = el("tr");
      r.vars.forEach(function (v) { hr.appendChild(el("th", null, v)); });
      tb.appendChild(hr);
      r.rows.forEach(function (row, ri) {
        var tr = el("tr");
        row.forEach(function (c) {
          var td = el("td", null, c.display);
          if (c.kind === "probability") td.appendChild(el("small", null, c.exact));
          checksInto(td, c, ri);
          tr.appendChild(td);
        });
        tb.appendChild(tr);
      });
      out.appendChild(el("div", null, r.rows.length + " answers, one row each (the engine’s order):"));
      out.appendChild(tb);
    } else if (r.status === "false") {
      out.appendChild(el("div", "verdict", "false: no answer makes every part of this query true."));
    } else if (r.status === "true" && !r.output) {
      out.appendChild(el("div", "verdict", "true."));
    }
    lc.unlinked.forEach(function (it) {
      var line = LeanCheck.innerLine(it, lcx);
      if (countingInto(entry, it, lc, lcx)) counted++;
      out.appendChild(line);
    });
    lc.below.forEach(function (b) { out.appendChild(b); });
    if (report && !report.host.parentElement) out.appendChild(report.host);
    var otherOutput = report ? report.rest : r.output;
    if (otherOutput && otherOutput.trim()) out.appendChild(el("pre", null, otherOutput.trimEnd()));
    var dl = deltaNote(entry); if (dl) { dl.className = "delta-x"; out.appendChild(dl); }
    if (entry.story) { recordTrail(entry); var tt = trailTable(entry); if (tt) out.appendChild(tt); }
    if (isLib(entry) && !entry.edited) out.appendChild(el("p", "story-hint", "Hover or focus an outlined part of the query above to change it: the list, the card or the hand."));
    if (entry.fallback) out.appendChild(el("div", "fbnote", "Answered on Riley’s deck, not yours: " + entry.fallback + "."));
    var pn = printingNotes(entry, res); if (pn) out.appendChild(pn);
    var rn = rowNotesFor(entry); if (rn) out.appendChild(rn);
    var meta = el("div", "line");
    var decks = decksPhrase(entry, res);
    var kind = isEstimate ? "seeded simulation" : "exact";
    var secs = res.ms ? " · " + (res.ms / 1000).toFixed(1) + " s" : "";
    // Say which decks produced this result whenever that is not simply the deck open in the editor.
    var editorIds = view === "mine" ? [nameEl.value] : [view], asked = queriedDecks(entry, res).filter(function (n) { return deckInfo(entry, n).kind !== "other"; });
    var elsewhere = asked.some(function (n) { return editorIds.indexOf(n) < 0; });
    var multi = (decks && / and /.test(decks)) || entry.fallback || entry.mine || entry.bind || elsewhere;   // two decks, a stand-in, the player's own list, or a deck other than the editor's
    var queried = el("span", elsewhere ? "queried" : null, (multi ? (elsewhere ? "Queried " : "") + decks + " · " : "") + kind + secs);
    if (elsewhere) queried.title = "The editor shows " + (view === "mine" ? (nameEl.value || "your list") : (libDeckById(view) ? libDeckById(view).label : view)) + "; this answer was computed on the deck named here.";
    meta.appendChild(queried);
    out.classList.toggle("multi-deck", !!multi);
    meta.appendChild(editAndRerun(entry));
    if (!counted && !isLib(entry) && r.status === "values" &&
        /^\s*prob\([^,]+,\s*\w+,\s*in_play\(\w+\),\s*reach_basic(?:_with_pad)?\(\w+\),\s*P\)\s*\.\s*$/.test(res.query)) {
      var lw = out.querySelector(".lc-why");
      if (lw) {
        var pnl = lc.below.find(function (node) { return node.id === lw.getAttribute("aria-controls"); });
        if (pnl) {
          lw.addEventListener("click", function () { if (!pnl.hidden) showPolicyCounting(entry, pnl); });
          if (!pnl.hidden) showPolicyCounting(entry, pnl);
        }
      } else {
        var wb = el("button", "why-btn xq-policy-why", "Show the counting"); wb.type = "button";
        var detail = el("div"); detail.hidden = !entry.policyOpen;
        wb.setAttribute("aria-expanded", String(!detail.hidden));
        wb.addEventListener("click", function () {
          detail.hidden = !detail.hidden;
          entry.policyOpen = !detail.hidden;
          wb.setAttribute("aria-expanded", String(entry.policyOpen));
          if (entry.policyOpen) showPolicyCounting(entry, detail);
          saveDisclosure(entry);
        });
        meta.appendChild(wb); out.appendChild(detail);
        if (!detail.hidden) showPolicyCounting(entry, detail);
      }
    }
    out.appendChild(meta);
    answerVariations(entry, out);
  }
  // Some older prob/5 answers obtain the route count on first inspection. The input belongs
  // to this turn and each fetched count lives with the exact engine reply it explains.
  var countingRequests = new WeakMap();
  function showPolicyCounting(entry, panel) {
    var snap = entry.mine || entry.bind, result = entry.res, owner = chat;
    if (!snap || panel.querySelector(".policy-counting")) return;
    function draw(saved) {
      if (panel.querySelector(".policy-counting")) return;
      var box = renderWhy({ id: "x" + entry.id, res: saved });
      box.hidden = false; box.classList.add("policy-counting");
      box.prepend(el("p", "note", "Counted on " + deckInfo(entry, snap.name).deckName + "."));
      panel.insertBefore(box, panel.lastChild);
    }
    if (entry.policyResult) { draw(entry.policyResult); return; }
    var request = countingRequests.get(result);
    if (!request) {
      request = post("/api/run", { name: snap.name, text: snap.text, query: result.query }).then(function (detail) {
        if (entry.res !== result || !owner.entries.includes(entry) || !detail.ok || !detail.why) return;
        entry.policyResult = detail;
        return Promise.resolve(saveState(entry)).then(function () { return detail; });
      }).catch(function () {}).finally(function () { countingRequests.delete(result); });
      countingRequests.set(result, request);
    }
    request.then(function (detail) {
      if (!panel.isConnected || entry.res !== result) return;
      if (detail) draw(detail);
      else if (!panel.querySelector(".policy-unavailable")) panel.appendChild(el("p", "note policy-unavailable", "The step-by-step count is unavailable."));
    });
  }
  function applyEditFailure(entry, res, local, edits) {
    var source = res.query || local.query;
    if (res.stage === "edit" && edits.length === 1 && res.query === entry.res.query) {
      // For a single refused choice the engine marks its slot in the previous
      // query. Replace exactly that span in both the source and the diagnostic.
      source = local.query;
      var diagnostic = res.diagnostic;
      if (diagnostic && diagnostic.spans.length === 1) {
        var slot = diagnostic.spans[0], choice = edits[0].text;
        source = res.query.slice(0, slot.start) + choice + res.query.slice(slot.end);
        res = Object.assign({}, res, { query: source, diagnostic: {
          message: diagnostic.message, spans: [{ start: slot.start, end: slot.start + choice.length }]
        } });
      }
    }
    applyFailure(entry, res, source);
  }
  // Rapid edits are resent together against the last confirmed query; only the newest reply is shown.
  function editEntry(entry, li, id, slot, option) {
    var owner = chat, stage = stages[entry.id]; if (!stage) return;
    var motion = UX.beginRun();
    pendingMotion.set(entry.id, motion);
    if (!q.value) prepareFailureDraft(entry);
    entry.seq = (entry.seq || 0) + 1;
    var seq = entry.seq;
    var edits = (entry.pending || []).concat([{ term: id, slot: slot, text: option.text }]);
    entry.pending = edits;
    var local = QueryStage.applyEditLocally(stage.desc(), id, slot, option);
    // Pending edits are static. Animate the handoff only after a successful reply.
    stage.update(local, { instant: true });
    entry.query = local.query;
    var out = li.querySelector(".xq-out"); out.classList.add("pending");
    out.textContent = "";
    out.appendChild(pendingStatus("Running the edited query…", "lc-wait"));
    entry.edited = true;
    var snap = mineFor(entry, entry.res.query);
    post("/api/explain", payloadFor(entry, entry.res.query, edits, snap))
      .catch(function () { return { ok: false, message: "The local engine didn’t answer. Try running this query again." }; })
      .then(function (res) {
        if (pendingMotion.get(entry.id) === motion) pendingMotion.delete(entry.id);
        if (seq !== entry.seq || !owner.entries.includes(entry)) { motion.stop(); return; }
        entry.pending = [];
        var failed = !res.ok || res.result.status === "error";
        if (failed) {
          motion.stop();
          applyEditFailure(entry, res, local, edits);
          restoreFailureDraft(owner, entry);
        } else {
          delete entry.policyResult; delete entry.openDetails;
          if (owner.place.disclosures) delete owner.place.disclosures[entry.id];
          savePlace(owner);
          entry.res = res; entry.query = res.query; entry.editError = null; rememberMine(entry, res, snap); patchMineOptions();
          if (entry.fallback && !mentions(res.query, "riley")) delete entry.fallback;
          if (entry.exampleContext) entry.exampleContext = Examples.withText(entry.exampleContext, res.query);
        }
        var current = owner === chat && turnNode(entry.id);
        if (current) {
          var mounted = stages[entry.id];
          if (failed || !mounted) {
            if (mounted) { mounted.destroy(); delete stages[entry.id]; }
            current.replaceWith(renderTurn(entry, true));
            if (!failed) motion.finish();
          } else {
            var visible = owner.place.selected === entry.id && UX.inView(mounted.el);
            if (visible) motion.show();
            mounted.setAside(isLib(entry) ? null : chipFor(entry));
            mounted.update(entry.res, { result: true, instant: !visible, onComplete: motion.finish });
            var result = current.querySelector(".xq-out");
            result.classList.remove("pending");
            paintResult(entry, result);
            updateTurnLabel(current, entry);
          }
          paintSelection(); paintCount();
        } else if (!failed) motion.finish();
        saveState(entry); paintRail();
      });
  }

  function isFailure(entry) {
    // Older chats saved evaluation errors as successful HTTP replies.
    return entry.status === "error" || !!(entry.res && entry.res.result && entry.res.result.status === "error");
  }
  function diagnosticFor(entry) {
    var res = entry.res || {};
    if (res.diagnostic) {
      // A refused menu edit can quote the last accepted query in its response.
      return res.query === entry.query ? res.diagnostic : { message: res.diagnostic.message, spans: [] };
    }
    return { message: entry.error || res.message || res.result && res.result.message || "The engine could not finish this query.", spans: [] };
  }
  function applyFailure(entry, res, source) {
    entry.status = "error";
    entry.query = source;
    entry.res = res;
    entry.error = res.message || res.error || res.result && res.result.message;
    var snap = entry.bind || entry.mine;
    if (res.deckState && snap && snap.name === nameEl.value && snap.text === deckEl.value) {
      issues = res.deckState.issues || []; paintLines(); paintIssues(res.deckState);
    }
  }
  // Only the submission that left this composer empty may put its failed source back.
  // Keystrokes, inserted examples and history navigation all relinquish that claim.
  function prepareFailureDraft(entry) { chat.place.draftTurn = entry.id; }
  function restoreFailureDraft(owner, entry) {
    if (owner.place.draftTurn !== entry.id || owner.place.draft) return;
    owner.place.draft = entry.query;
    owner.place.selection = [entry.query.length, entry.query.length];
    owner.place.exampleContext = Examples.withText(entry.exampleContext, entry.query) || null;
    if (owner === chat) {
      restoreExampleContext(owner.place.exampleContext);
      q.value = entry.query;
      q.setSelectionRange(entry.query.length, entry.query.length);
      autosize();
    }
    savePlace(owner);
  }
  function appendDiagnosticSource(code, source, spans) {
    var syntax = PDLSyntax.ranges(source), cursor = 0;
    spans.forEach(function (span) {
      if (span.start < cursor || span.end <= span.start || span.end > source.length) return;
      PDLSyntax.append(code, source, syntax, cursor, span.start);
      var mark = el("span", "diagnostic-source");
      PDLSyntax.append(mark, source, syntax, span.start, span.end);
      code.appendChild(mark); cursor = span.end;
    });
    PDLSyntax.append(code, source, syntax, cursor, source.length);
  }
  function renderFailure(entry, li) {
    var diagnostic = diagnosticFor(entry), head = el("div", "q"), code = el("span", "code");
    appendDiagnosticSource(code, entry.query, diagnostic.spans);
    head.append(el("span", "pre", "?-"), code);
    var out = el("div", "xq-out"), message = el("p", "err", diagnostic.message);
    message.id = "diagnostic-" + entry.id;
    message.setAttribute("role", "status");
    out.appendChild(message);
    if (entry.res && entry.res.result && entry.res.result.openingChecks && entry.res.result.openingChecks.length) {
      var ctx = checkContext(entry), checks = LeanCheck.build(entry.res, ctx);
      checks.unlinked.forEach(function (item) { out.appendChild(LeanCheck.innerLine(item, ctx)); });
      checks.below.forEach(function (node) { out.appendChild(node); });
    }
    out.appendChild(editAndRerun(entry));
    li.classList.add("failed");
    li.append(head, out);
    return li;
  }
  function render(entry, newest) {
    if (entry.kind === "story") return Stories.card(entry, storyHandlers);
    var li = el("li", "entry"); li.dataset.id = entry.id;
    if (isFailure(entry)) return renderFailure(entry, li);
    if (entry.status === "ok" && entry.res && entry.res.terms) { renderExplained(entry, li); return li; }
    var head = el("div", "q"); head.appendChild(el("span", "pre", "?-"));
    var code = el("span", "code");
    var res = entry.res;
    if (res && res.parts) partsInto(code, res.parts, newest, true);
    else PDLSyntax.append(code, entry.query);
    head.appendChild(code);
    var rev = S.revs.filter(function (r) { return r.n === entry.rev; })[0];
    if (entry.rev != null) {
      var chip = el("button", "chip", "r" + entry.rev); chip.type = "button"; chip.dataset.rev = entry.rev;
      chip.title = "The list this ran against (" + (rev ? rev.count + " cards" : "") + "). Click to put it back in the editor.";
      head.appendChild(chip);
    }
    li.appendChild(head);

    if (entry.status === "ok" && res.english) {
      var svg = document.createElementNS("http://www.w3.org/2000/svg", "svg"); svg.setAttribute("class", "links"); svg.setAttribute("aria-hidden", "true");
      li.appendChild(svg);
      var en = el("p", "en"); partsInto(en, res.english, newest); li.appendChild(en);
      var ans = el("div", "ans");
      var out = el("output"); out.innerHTML = "<i>P =</i>" + esc(res.percent); ans.appendChild(out);
      var wb = el("button", "why-btn", "Why?"); wb.type = "button"; wb.setAttribute("aria-expanded", "false"); wb.setAttribute("aria-controls", "why-" + entry.id);
      ans.appendChild(wb); li.appendChild(ans);
      var dl = deltaNote(entry); if (dl) li.appendChild(dl);
      var rn = revNote(entry); if (rn) li.appendChild(rn);
      var why = renderWhy(entry);
      if (entry.whyOpen) { why.hidden = false; wb.setAttribute("aria-expanded", "true"); }
      li.appendChild(why);
    } else if (entry.status === "ok") {
      var ro = el("pre", "rawout"); ro.textContent = (res.raw || []).join("\n"); li.appendChild(ro);
      var rn2 = revNote(entry); if (rn2) li.appendChild(rn2);
    } else {
      li.appendChild(pendingStatus("Running on the engine…"));
    }
    if (entry.status !== "pending") li.appendChild(editAndRerun(entry));
    return li;
  }
  function deltaNote(entry) {
    if (isLib(entry)) return null;
    var key = norm(entry.query), prev = null;
    for (var i = S.entries.length - 1; i >= 0; i--) {
      var e = S.entries[i];
      if (e.id < entry.id && e.status === "ok" && e.res && e.res.terms && norm(e.query) === key && e.rev !== entry.rev) { prev = e; break; }
    }
    var a = probCells(entry.res)[0], b = prev && probCells(prev.res)[0];
    if (!a || !b) return null;
    var d = parseFloat(a.display) - parseFloat(b.display);
    var n = el("p", "delta");
    var sign = d > 0.004 ? "+" : d < -0.004 ? "−" : "";
    n.innerHTML = "On r" + prev.rev + " this was <b>" + esc(b.display) + "</b>: <b>" + sign + Math.abs(d).toFixed(2) + " points</b> on r" + entry.rev + ".";
    return n;
  }
  function revNote(entry) {
    var rev = S.revs.filter(function (r) { return r.n === entry.rev; })[0];
    if (!rev) return null;
    var prev = S.revs.filter(function (r) { return r.n === entry.rev - 1; })[0];
    var d = prev ? diffRevs(prev.text, rev.text) : [];
    var n = el("p", "revnote");
    n.textContent = (entry.res && entry.res.fraction && entry.res.fraction.length <= 24 ? entry.res.fraction + ". " : "") + "List r" + entry.rev + ", " + rev.count + " cards" + (d.length ? ". Changed from r" + prev.n + ": " + d.join(", ") : prev ? ". Same card counts as r" + prev.n + ", different text" : "");
    return n;
  }

  /* ---------- links (arrows) ---------- */
  function layoutLinks(li, animateIn) {
    var svg = li.querySelector(".links"); if (!svg) return;
    svg.textContent = "";
    if (getComputedStyle(li).display === "none") return;
    var base = li.getBoundingClientRect(), paths = [];
    ["s", "e", "p"].forEach(function (k) {
      var a = li.querySelector(".q .pair[data-p='" + k + "']"), b = li.querySelector(".en .pair[data-p='" + k + "']");
      if (!a || !b) return;
      var ra = a.getClientRects(), rb = b.getClientRects();
      var A = ra[ra.length - 1], B = rb[0];
      var x1 = (A.left + A.right) / 2 - base.left, y1 = A.bottom - base.top + 2;
      var x2 = Math.min(B.left + 12, B.right - 4) - base.left, y2 = B.top - base.top - 3;
      var my = y1 + (y2 - y1) * .55;
      var body = Math.abs(x2 - x1) < 28 ? "M" + x1 + " " + y1 + " L" + x2 + " " + y2 : "M" + x1 + " " + y1 + " C" + x1 + " " + my + " " + x2 + " " + (y2 - (y2 - y1) * .3) + " " + x2 + " " + y2;
      var d = body +
              " M" + (x2 - 4) + " " + (y2 - 5) + " L" + x2 + " " + y2 + " L" + (x2 + 4) + " " + (y2 - 5);
      var path = document.createElementNS("http://www.w3.org/2000/svg", "path");
      path.setAttribute("d", d); path.dataset.p = k; svg.appendChild(path); paths.push(path);
    });
    if (animateIn && !reduced()) {
      paths.forEach(function (path, i) {
        path.style.opacity = 0;
        animate(path, { opacity: [0, 1] }, { duration: .01, delay: .16 + i * .09 });
        var len = path.getTotalLength();
        path.style.strokeDasharray = len; path.style.strokeDashoffset = len;
        animate(path, { strokeDashoffset: [len, 0] }, { duration: .26, delay: .16 + i * .09, ease: [.2, .7, .2, 1] }).finished.then(function () { path.style.strokeDasharray = ""; path.style.strokeDashoffset = ""; path.style.opacity = ""; });
      });
    }
  }
  function relayoutAll() { transcript.querySelectorAll(".entry").forEach(function (li) { layoutLinks(li, false); }); }
  window.addEventListener("resize", relayoutAll);
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(relayoutAll);

  /* ---------- transcript events ---------- */
  transcript.addEventListener("mouseover", hl); transcript.addEventListener("focusin", hl);
  transcript.addEventListener("mouseout", unhl); transcript.addEventListener("focusout", unhl);
  function hl(e) { var p = e.target.closest && e.target.closest(".pair"); if (!p) return; p.closest(".entry").dataset.hl = p.dataset.p; }
  function unhl(e) { var p = e.target.closest && e.target.closest(".pair"); if (!p) return; delete p.closest(".entry").dataset.hl; }
  transcript.addEventListener("click", function (e) {
    var wb = e.target.closest(".why-btn[aria-controls]");
    if (wb) {
      var box = $(wb.getAttribute("aria-controls")), open = wb.getAttribute("aria-expanded") !== "true";
      wb.setAttribute("aria-expanded", open); box.hidden = !open;
      var entry = chat.entries.find(function (en) { return en.id === Number(wb.closest(".entry").dataset.id); });
      if (entry) { entry.whyOpen = open; saveDisclosure(entry); }
      if (open && !reduced()) animate(box, { opacity: [0, 1] }, { duration: .12 });
      return;
    }
    var chip = e.target.closest(".chip");
    if (chip) {
      var r = S.revs.filter(function (x) { return String(x.n) === chip.dataset.rev; })[0];
      if (r) { deckEl.value = r.text; nameEl.value = r.name || nameEl.value; validName(); paintLines(); paintCount(); saveDeck(); scheduleCheck(); }
    }
  });
  function paintEmpty() { $("empty").hidden = S.entries.length > 0; paintWelcome(); }
  function paintChips() {
    paintEmpty();
    var key = deckKey(deckEl.value);
    transcript.querySelectorAll(".chip").forEach(function (c) {
      var r = S.revs.filter(function (x) { return String(x.n) === c.dataset.rev; })[0];
      c.setAttribute("aria-current", r && r.key === key ? "true" : "false");
    });
    var newest = transcript.lastElementChild;
    transcript.querySelectorAll(".pair").forEach(function (p) { p.tabIndex = (newest && newest.contains(p)) ? 0 : -1; });
  }

  /* ---------- running ---------- */
  function updateComposer() {
    runBtn.disabled = chat.entries.some(function (e) { return e.status === "pending"; });
    if (runBtn.disabled) form.dataset.pending = "true"; else delete form.dataset.pending;
  }
  function pendingStatus(text, extra) {
    var note = el("div", "query-pending " + (extra || "pending"), text);
    note.setAttribute("role", "status");
    return note;
  }
  function history() { return S.entries.filter(function (e) { return e.query; }).map(function (e) { return e.query; }); }
  function run(text, opts) {
    opts = opts || {};
    text = text || "";
    if (!text.trim()) {
      var h = history(); if (!h.length) { q.focus(); return; }
      text = h[h.length - 1];
    }
    if (!historyReady || runBtn.disabled) return;
    var owner = chat, motion = UX.beginRun();
    var snap = opts.story ? opts.mine || null : currentMineSnap();
    var entry = { id: S.nextId++, query: text, rev: null, status: "pending" };
    pendingMotion.set(entry.id, motion);
    if (snap && mentions(text, snap.name)) entry.bind = snap;
    if (opts.composer && pendingFallback && mentions(text, "riley")) entry.fallback = pendingFallback.reason;
    if (opts.story) { entry.story = opts.story; entry.step = opts.step; }
    if (opts.variation) {
      entry.exampleContext = Examples.withText(opts.variation, text);
      if (opts.variation.info && opts.variation.info.fallback && mentions(text, "riley")) entry.fallback = opts.variation.info.fallback;
    }
    owner.entries.push(entry);
    owner.place.selected = entry.id;
    owner.place.story = opts.story ? owner.place.story : null;
    updateComposer();
    if (opts.composer) {
      if (exCtx) entry.exampleContext = Examples.withText(exCtx, text);
      restoreExampleContext(null);
      setQuery(""); histIdx = -1;
    }
    if (!q.value) prepareFailureDraft(entry);
    var li = renderTurn(entry, true); transcript.appendChild(li);
    paintSelection(); paintRail(); paintChips();
    savePlace(owner); saveState(entry);
    UX.runStart(li, opts);
    post("/api/explain", payloadFor(entry, text, null, snap)).catch(function () {
      return { ok: false, message: "The local engine didn’t answer. Try running this query again." };
    }).then(function (res) {
      pendingMotion.delete(entry.id);
      if (!owner.entries.includes(entry)) { motion.stop(); return; }
      var failed = !res.ok || res.result.status === "error";
      if (failed) {
        motion.stop();
        applyFailure(entry, res, res.query || text);
        restoreFailureDraft(owner, entry);
      } else {
        entry.status = "ok"; entry.res = res; entry.query = res.query; rememberMine(entry, res, snap); patchMineOptions();
      }
      if (entry.story) recordTrail(entry);
      saveState(entry);
      if (owner === chat) {
        var pendingRow = turnNode(entry.id);
        var follow = owner.place.selected === entry.id && UX.inView(pendingRow.querySelector(".query-pending"));
        var li2 = renderTurn(entry, true);
        pendingRow.replaceWith(li2);
        updateComposer(); paintChips(); paintCount(); paintSelection();
        var key = norm(text), first = opts.story || !S.animated[key];
        if (follow && first && !failed && !reduced() && stages[entry.id]) {
          S.animated[key] = true;
          motion.show();
          stages[entry.id].playIntro(motion.finish);
          saveState();
        } else if (!failed) motion.finish();
        var answer = answerOf(li2);
        if (follow) UX.reveal(answer);
        if (!UX.inView(answer)) notifyAnswer(owner, entry);
        if (document.activeElement === runBtn || document.activeElement === document.body) q.focus({ preventScroll: true });
      } else {
        if (!failed) motion.finish();
        notifyAnswer(owner, entry);
      }
      paintRail();
    });
  }
  function runComposer(kbd) { run(q.value, { composer: true, kbd: !!kbd }); }
  function setQuery(text, draftTurn) { chat.place.draftTurn = draftTurn; q.value = text; saveDraft(); autosize(); }
  form.addEventListener("submit", function (e) { e.preventDefault(); runComposer(); });
  q.addEventListener("keydown", function (e) {
    if (e.isComposing) return;
    if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); runComposer(true); return; }
    var h = history();
    if (e.key === "ArrowUp" && q.selectionStart === 0 && (!q.value.includes("\n") || q.selectionEnd === 0) && h.length) {
      e.preventDefault(); if (histIdx === -1) histDraft = q.value; histIdx = Math.min(h.length - 1, histIdx + 1); restoreExampleContext(null); setQuery(h[h.length - 1 - histIdx]);
    } else if (e.key === "ArrowDown" && histIdx >= 0 && q.selectionStart === q.value.length) {
      e.preventDefault(); histIdx--; setQuery(histIdx === -1 ? histDraft : h[h.length - 1 - histIdx]);
    }
  });
  // The textarea remains the editor. The mirror only paints its current text.
  var qEditor = q.parentElement, qHighlight = $("q-highlight"), paintedQuery = null, paintedFailure = null;
  function syncQueryScroll() {
    qHighlight.scrollTop = q.scrollTop;
    qHighlight.scrollLeft = q.scrollLeft;
  }
  function autosize() {
    var failure = chat.place.draftTurn && chat.entries.find(function (entry) {
      return entry.id === chat.place.draftTurn && entry.query === q.value && isFailure(entry);
    });
    if (paintedQuery !== q.value || paintedFailure !== failure) {
      paintedQuery = q.value;
      paintedFailure = failure;
      qHighlight.textContent = "";
      var spans = failure ? diagnosticFor(failure).spans : [];
      appendDiagnosticSource(qHighlight, paintedQuery, spans);
      q.setAttribute("aria-describedby", "keys example-deck-warning" + (failure ? " diagnostic-" + failure.id : ""));
      if (spans.length) q.setAttribute("aria-invalid", "true");
      else q.removeAttribute("aria-invalid");
    }
    if (!q.clientWidth) return;
    var top = q.scrollTop, left = q.scrollLeft;
    q.style.height = "auto";
    // the composer grows with the draft but never past a share of the console, so the answer above keeps room to be read
    var room = q.closest(".console") ? q.closest(".console").clientHeight : 700, cap = Math.max(84, Math.min(260, Math.round(room * (window.innerWidth <= 820 ? 0.24 : 0.34))));
    q.style.height = Math.min(q.scrollHeight + 2, cap) + "px";
    q.scrollTop = top; q.scrollLeft = left;
    qHighlight.style.width = q.clientWidth + "px";
    qHighlight.style.height = q.clientHeight + "px";
    syncQueryScroll();
  }
  qEditor.classList.add("has-highlighting");
  q.addEventListener("input", function () { delete chat.place.draftTurn; updateExampleContext(q.value); saveDraft(); autosize(); });
  q.addEventListener("scroll", syncQueryScroll);
  q.addEventListener("compositionstart", function () { qEditor.classList.add("composing"); });
  q.addEventListener("compositionend", function () { qEditor.classList.remove("composing"); autosize(); });
  var editorWidth = 0;
  new ResizeObserver(function () {
    if (editorWidth === qEditor.clientWidth) return;
    editorWidth = qEditor.clientWidth;
    autosize();
  }).observe(qEditor);
  document.fonts.ready.then(autosize);
  autosize();
  document.addEventListener("keydown", function (e) {
    if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) { e.preventDefault(); runComposer(true); }
    else if (e.altKey && e.code === "KeyE") { e.preventDefault(); tab("list"); deckEl.focus(); }
    else if (e.altKey && e.code === "KeyQ") { e.preventDefault(); tab("console"); q.focus(); }
  });
  $("new-chat").addEventListener("click", function () {
    if (!historyReady) return;
    var room = { id: S.nextId++, entries: [], place: {} };
    S.chats.push(room);
    saveState();
    switchChat(room);
    q.focus({ preventScroll: true });
  });
  $("clear").addEventListener("click", function () {
    var removed = chat.entries.splice(0);
    if (notice && notice.room === chat) { notice = null; pill.hidden = true; }
    chat.place.disclosures = {};
    chat.place.selected = null;
    chat.place.story = null;
    chat.place.unread = null;
    saveState(null, removed);
    renderChat();
    savePlace(chat);
  });

  /* ---------- moments from real matches (stories.js over data/stories.json) ---------- */
  function libDecks(ids) {
    return ids.map(function (id) { var d = Stories.deck(id); return { name: d.id, text: d.text, label: d.label, note: d.note }; });
  }
  // The player's own list, only if the engine accepted exactly this text and name at the last check.
  function mineDeck() {
    if (!(checked && checked.ok && checkedFor && checkedFor.text === deckEl.value && checkedFor.name === nameEl.value) || !validName() || total(deckEl.value) !== 60) return null;
    var name = nameEl.value;
    if (Stories.deckIds().indexOf(name) >= 0) name += "_mine";
    return { name: name, text: deckEl.value };
  }
  // The player's list as a candidate for the request: offered whenever it could be valid, so a quick
  // first run does not have to wait for the editor's check; the engine skips and reports a bad one.
  function mineCandidate() {
    if (!/^[a-z][a-z0-9_]*$/.test(nameEl.value) || total(deckEl.value) !== 60) return null;
    var name = nameEl.value;
    if (Stories.deckIds().indexOf(name) >= 0) name += "_mine";
    return { name: name, text: deckEl.value };
  }
  function mentions(text, name) { return new RegExp("(^|[^a-z0-9_])" + name + "($|[^a-z0-9_])").test(text); }
  // Library decks are registered lazily: the engine imports one only when a query names it.
  function libEntries(ids) {
    return ids.map(function (id) { var d = libDeckById(id); return { name: d.id, text: d.text, label: d.label, note: d.note, lazy: true }; });
  }
  // The player's list as the engine should see it right now, whatever state it is in; the engine
  // reports an unfinished one as unusable (with the reason) instead of the question failing.
  function currentMineSnap() { return nameProblem() ? null : { name: nameEl.value, text: deckEl.value }; }
  // An entry that is showing the player's list keeps the text it was computed from; one that is not
  // picks up the editor as it is now, so a list pasted after the question was asked can be switched to.
  function mineFor(entry, query) {
    if (entry.mine && mentions(query, entry.mine.name)) return entry.mine;
    if (entry.bind && mentions(query, entry.bind.name)) return entry.bind;
    var rv = !entry.story && entry.rev != null ? revOf(entry) : null;
    if (rv && mentions(query, rv.name)) return { name: rv.name, text: rv.text };
    return currentMineSnap();
  }
  function entryDeckIds(entry) {
    if (entry.story) { var sd = Stories.story(entry.story); return sd ? sd.decks.slice() : []; }
    return libIds();
  }
  function payloadFor(entry, query, edits, snap) {
    var ids = entryDeckIds(entry);
    var mineName = snap ? [snap.name] : [];
    // the player's own list first for a typed question; a story's own lists first, then theirs
    var p = { query: query, decks: libEntries(ids), deckChoices: entry.story ? ids.concat(mineName) : mineName.concat(ids) };
    if (snap) p.decks.push({ name: snap.name, text: snap.text, label: "my list", note: "yours" });
    if (edits) p.edits = edits;
    return p;
  }
  function rememberMine(entry, res, snap) {
    var used = snap && (((res.result && res.result.openingChecks) || []).some(function (c) { return c.deck === snap.name; }) ||
      (res.terms || []).some(function (t) { return t.role === "deck" && (t.text === snap.name || t.text === "'" + snap.name + "'"); }));
    var rejected = used && (res.deckIssues || []).some(function (x) { return x.name === snap.name; });
    entry.mine = used && !rejected ? snap : null;
    entry.notes = entry.mine && res.deckNotes && res.deckNotes[snap.name] || [];
    var rev = entry.mine ? revFor(snap) : null;
    entry.rev = rev ? rev.n : null;
    if (rev) lastRunKey = rev.key;
  }
  function storyDeckText(entry, name) {
    var d = Stories.deck(name);
    return d ? d.text : (entry.mine && entry.mine.name === name ? entry.mine.text : "");
  }
  function entryLabels(entry) {
    var all = {}, q = (entry.res && entry.res.query) || entry.query || "";
    Stories.mentioned(q).concat(entry.story ? entryDeckIds(entry) : []).forEach(function (id) { var d = libDeckById(id); if (d) Object.assign(all, labelsFor(d.text)); });
    if (entry.mine) Object.assign(all, labelsFor(entry.mine.text));
    return all;
  }
  function deckPhrase(entry) {
    var terms = (entry.res && entry.res.terms) || [];
    for (var i = 0; i < terms.length; i++) if (terms[i].role === "deck") return terms[i].phrase;
    return "the deck";
  }
  function deckLabelOf(entry, name) { var d = Stories.deck(name); return d ? d.label : "my list"; }
  function cardLabelOf(entry, bind) {
    var l = labelsFor(storyDeckText(entry, bind.deck)); return l[bind.card] || bind.card.split("_").map(function (w) { return w.charAt(0).toUpperCase() + w.slice(1); }).join(" ");
  }
  // "What you've tried": every distinct answer the player has reached by changing this question
  function recordTrail(entry) {
    var res = entry.res; if (!entry.story || !res || !res.ok) return;
    var sd = Stories.story(entry.story), step = sd && sd.steps[entry.step]; if (!step) return;
    var b = Stories.matchTemplate(step.query.template, res.query);
    var cell = null; (res.result.rows[0] || []).forEach(function (c) { if (!cell && c.kind === "probability") cell = c; });
    if (!b || !cell || !b.deck || !b.card) return;
    var chk = (res.result.openingChecks || []).filter(function (c) { return c.id === cell.openingCheck; })[0];
    var row = { query: res.query, deck: deckLabelOf(entry, b.deck), what: step.trail.replace("{card}", cardLabelOf(entry, b)), display: cell.display, exact: cell.exact, check: chk ? chk.status : null };
    entry.trail = entry.trail || [];
    for (var i = 0; i < entry.trail.length; i++) if (entry.trail[i].query === row.query) { entry.trail[i] = row; return; }
    entry.trail.push(row);
  }
  function trailTable(entry) {
    var rows = entry.trail || []; if (rows.length < 2) return null;
    var cur = entry.res && entry.res.query, t = el("table", "story-trail");
    t.appendChild(el("caption", null, "What you’ve tried"));
    var hr = el("tr"); ["List", "Event", "Answer"].forEach(function (h) { hr.appendChild(el("th", null, h)); }); t.appendChild(hr);
    rows.forEach(function (r) {
      var tr = el("tr"); if (r.query === cur) tr.setAttribute("aria-current", "true");
      tr.appendChild(el("td", null, r.deck)); tr.appendChild(el("td", null, r.what));
      var td = el("td", "ans-c"); td.appendChild(el("b", null, r.display)); td.title = r.exact;
      if (r.check === "agreement") { var g = el("span", "trail-ok", " ✓"); g.title = "Checked by Lean"; td.appendChild(g); }
      else if (r.check === "disagreement") { var g2 = el("span", "trail-bad", " !"); g2.title = "Lean disagrees"; td.appendChild(g2); }
      tr.appendChild(td); t.appendChild(tr);
    });
    return t;
  }
  function lastRun(story, step) {
    for (var i = S.entries.length - 1; i >= 0; i--) { var e = S.entries[i]; if (e.kind !== "story" && e.story === story && e.step === step) return e; }
    return null;
  }
  function runStory(card, useMine) {
    var s = Stories.story(card.story), step = s.steps[card.step], bind = Object.assign({}, step.query.bind), mine = mineDeck();
    if (useMine) {
      if (!mine) return;
      var last = lastRun(card.story, card.step), b = last && last.res && Stories.matchTemplate(step.query.template, last.res.query);
      if (b) bind = b;
      bind.deck = mine.name;      // everything else the player chose carries over to their own list
    }
    run(Stories.expand(step.query.template, bind), { story: card.story, step: card.step, mine: useMine ? mine : mineCandidate() });
  }
  function startStory(id, stepIndex) {
    if (!Stories.story(id)) return;
    var entry = { id: S.nextId++, kind: "story", story: id, step: stepIndex || 0, status: "story" };
    S.entries.push(entry);
    var li = render(entry, true); transcript.appendChild(li);
    moments.open = false; put("dl.moments", "0");
    chat.place.story = entry.id;
    paintMine(); paintEmpty(); paintRail(); saveState(entry); savePlace(chat);
    $("tab-n").textContent = "(" + S.entries.length + ")";
    li.scrollIntoView({ block: "start" });
    var b = li.querySelector(".story-run"); if (b) b.focus({ preventScroll: true });
  }
  var storyHandlers = {
    run: function (card) { runStory(card, false); },
    mine: function (card) { runStory(card, true); },
    next: function (card) { startStory(card.story, card.step + 1); },
    saveDecision: function (card, decision) {
      var owner = S.chats.find(function (room) { return room.entries.includes(card); });
      if (!owner) return;
      // The estimate method now precedes the match context in the card's disclosures.
      if (!card.decision && card.openDetails && card.openDetails.length) {
        card.openDetails = card.openDetails.map(function (i) { return i + 1; });
        if (owner.place.disclosures && owner.place.disclosures[card.id]) {
          owner.place.disclosures[card.id].openDetails = card.openDetails;
          savePlace(owner);
        }
      }
      card.decision = decision;
      saveState(card);
      var li = turnNode(card.id);
      if (li && !li.querySelector(":scope > .row-sum")) addTurnRow(li, card);
      paintRail();
    }
  };
  // The "Try it on my list" buttons say whose list it is, or why it cannot be used yet.
  function paintMine() {
    patchMineOptions();
    var mine = mineDeck(), pending = checkedFor && (checkedFor.text !== deckEl.value || checkedFor.name !== nameEl.value);
    document.querySelectorAll(".story-card").forEach(function (c) {
      var b = c.querySelector(".story-mine"), note = c.querySelector(".story-mine-note"); if (!b) return;
      b.disabled = !mine;
      b.textContent = mine ? "Try it on my list (" + nameEl.value + ")" : "Try it on my list";
      note.textContent = mine ? "Uses your list as it is in the editor. Running a question never changes it."
        : (!checked || pending) ? "Checking your list with the engine…"
        : "Your list isn’t ready yet (it needs exactly 60 cards the engine accepts), so it can’t be used for this.";
    });
  }
  var momentsBtn = $("moments-btn");
  moments.addEventListener("toggle", function () { put("dl.moments", moments.open ? "1" : "0"); });
  momentsBtn.addEventListener("click", function () {
    tab("console"); moments.open = !moments.open;
    if (moments.open) { scrollEl.scrollTop = 0; var f = moments.querySelector(".moment"); if (f) f.focus(); }
  });

  /* ---------- decks: my deck, the example decks, and the dropdown that switches between them ---------- */
  function isLib(entry) { return !!entry.story || entry.rev == null; }
  // Whether the player's list could be asked about right now, and if not, why (shown, not hidden).
  function mineStatus() {
    var txt = deckEl.value, n = total(txt), why = nameProblem();
    if (!txt.trim()) return { ok: false, text: "empty", note: "empty: paste a list in the editor" };
    if (n !== 60) return { ok: false, text: n + " of 60 cards", note: n + " of 60 cards: finish the list in the editor" };
    if (why) return { ok: false, text: "needs a name", note: "give it a valid name in the editor" };
    if (checked && !checked.blank && checked.ok === false && checkedFor && checkedFor.text === txt) {
      var k = (checked.issues || []).length;
      return { ok: false, text: "not accepted", note: k ? k + " row" + (k === 1 ? "" : "s") + " the engine can’t read: fix them in the editor" : "the engine does not accept this list yet" };
    }
    return { ok: true, text: n + " cards", note: "yours" };
  }
  // Every open question's "my list" choice follows the editor as it is now, so a list pasted after the
  // question was asked can be switched to, and an unfinished one says what is missing.
  function patchMineOptions() {
    var st = mineStatus(), nm = nameProblem() ? null : nameEl.value;
    S.entries.forEach(function (en) {
      if (en.status !== "ok" || !en.res || !en.res.terms || !isLib(en)) return;
      en.res.terms.forEach(function (t) {
        if (t.role !== "deck" || !t.edits) return;
        t.edits.forEach(function (e) {
          var opts = e.options, i = -1;
          for (var k = 0; k < opts.length; k++) if (opts[k].label === "my list") i = k;
          if (i < 0) { var fresh = { text: nm || "mine", label: "my list", note: "", current: false, phrase: "my list" }; if (en.story) { opts.push(fresh); i = opts.length - 1; } else { opts.unshift(fresh); i = 0; } }
          var o = opts[i];
          if (nm && !o.current) o.text = nm;
          o.note = st.note;
          if (st.ok) delete o.disabled; else o.disabled = st.note;
        });
      });
    });
  }

  function paintWelcome() { welcome.hidden = !Stories.ready() || S.entries.length > 0; }
  function setView(v) {
    if (v !== "mine" && !libDeckById(v)) v = "mine";
    view = v; put("dl.view", v);
    var d = v === "mine" ? null : libDeckById(v);
    edEl.dataset.view = d ? "lib" : "mine";
    edName.hidden = !!d; issuesEl.hidden = !!d; libinfo.hidden = !d; $("name-hint").hidden = !!d;
    viewEl.hidden = !d; deckEl.hidden = !!d;
    pickLabel.textContent = d ? deckName(d) : "My deck" + (nameEl.value && !nameProblem() ? " (" + nameEl.value + ")" : "");
    if (d) { viewEl.value = d.text; viewEl.scrollTop = 0; paintLibInfo(d); }
    document.querySelectorAll(".dgcard").forEach(function (b) { b.classList.toggle("on", b.dataset.id === v); });
    paintCount(); paintExample();
  }
  function link(href, text) { var a = el("a", null, text); a.href = href; a.target = "_blank"; a.rel = "noopener noreferrer"; return a; }
  // What is known about an example list and what is not: counts and printings are reported separately.
  function paintLibInfo(d) {
    libinfo.textContent = "";
    var h = el("div", "li-h"); h.appendChild(el("b", null, d.archetype)); h.appendChild(document.createTextNode(" · " + d.player + " · " + d.event + ", " + d.date + " · " + d.place));
    libinfo.appendChild(h);
    var r = el("div", "li-r");
    if (d.counts.status === "confirmed") { r.appendChild(el("span", "tag ok", "✓ Card counts confirmed")); r.appendChild(document.createTextNode("two Limitless pages agree on every card (")); r.appendChild(link(d.counts.crossCheck.url, "second page")); r.appendChild(document.createTextNode("). ")); }
    else r.appendChild(document.createTextNode("")), r.appendChild(el("span", "tag warn", "Card counts: one source")), r.appendChild(document.createTextNode("read from a single page. "));
    var n = d.printings.disagree.length;
    r.appendChild(el("span", "tag warn", "Printings unverified")); r.appendChild(document.createTextNode("as displayed by Limitless" + (n ? "; the two pages show different printings for " + n + " card" + (n === 1 ? "" : "s") : "") + ". Answers use names and counts only."));
    libinfo.appendChild(r);
    var a = el("div", "li-a"); a.appendChild(link(d.source.url, d.source.label));
    var ask = el("button", "li-ask", "Ask about this deck"); ask.type = "button"; ask.addEventListener("click", function () { askAbout(d.id); });
    a.appendChild(ask); libinfo.appendChild(a);
  }
  // the first question about an example deck: how often its main starter is in the kept seven
  // "Ask about this deck" hands the composer over: whatever is already typed stays, and the question is the player's to write.
  function askAbout(id) {
    var d = libDeckById(id); if (!d) return;
    tab("console"); decksGrid.open = false; put("dl.decks", "0");
    if (window.UX && UX.closeStart) UX.closeStart(false);
    q.focus(); q.setSelectionRange(q.value.length, q.value.length);
  }
  // Choosing an example deck shows it and focuses the composer; nothing is run, and the draft and the chat are untouched.
  function exploreDeck(id) { setView(id); askAbout(id); }
  function buildDeckGrid() {
    deckGrid.textContent = "";
    libDeckList().forEach(function (d) {
      var b = el("button", "dgcard"); b.type = "button"; b.dataset.id = d.id;
      b.appendChild(el("span", "dg-a", d.archetype)); b.appendChild(el("span", "dg-p", d.player + " · " + d.note));
      b.addEventListener("click", function () { exploreDeck(d.id); });
      deckGrid.appendChild(b);
    });
    var n = libDeckList().length, kinds = {}; libDeckList().forEach(function (d) { kinds[d.archetype] = 1; });
    $("door-explore-s").textContent = n + " real lists across " + Object.keys(kinds).length + " archetypes, each with its source.";
  }
  $("door-own").addEventListener("click", function () {
    setView("mine"); tab("list"); deckEl.focus();      // never clears anything: a saved draft is exactly as it was
  });
  $("door-explore").addEventListener("click", function () {
    tab("console"); decksGrid.open = true; put("dl.decks", "1"); scrollEl.scrollTop = 0;
    var f = decksGrid.querySelector(".dgcard"); if (f) f.focus();
  });
  $("decks-btn").addEventListener("click", function () {
    tab("console"); decksGrid.open = !decksGrid.open; put("dl.decks", decksGrid.open ? "1" : "0");
    if (decksGrid.open) { scrollEl.scrollTop = 0; var f = decksGrid.querySelector(".dgcard"); if (f) f.focus(); }
  });

  // --- the dropdown
  var menuRows = [], menuActive = -1, menuOpen = false, typed = "", typedAt = 0;
  function menuTitle(r) { return r.title.toLowerCase(); }
  function openDeckMenu() {
    menuEl.textContent = ""; menuRows = [];
    var st = mineStatus();
    function group(text) { var g = el("div", "dm-g", text); g.setAttribute("role", "presentation"); menuEl.appendChild(g); }
    function row(id, title, sub, subOk) {
      var r = el("div", "dm-o"); r.setAttribute("role", "option"); r.id = "dm-" + menuRows.length; r.dataset.id = id;
      r.setAttribute("aria-selected", view === id ? "true" : "false");
      r.appendChild(el("span", "dm-t", title));
      var sEl = el("span", "dm-s"); if (subOk) sEl.appendChild(el("span", "ok", subOk + " ")); sEl.appendChild(document.createTextNode(sub)); r.appendChild(sEl);
      menuEl.appendChild(r); menuRows.push({ id: id, el: r, title: title });
    }
    group("Your deck");
    row("mine", "My deck" + (nameProblem() ? "" : " (" + nameEl.value + ")"), st.ok ? "60 cards, saved as you type" : st.text + (deckEl.value.trim() ? ", saved as you type" : ": paste or build a list"));
    group("Example decks");
    libDeckList().forEach(function (d) { row(d.id, deckName(d), d.event.replace(/ \(NAIC\)$/, "") + " · " + d.place, d.counts.status === "confirmed" ? "✓ counts confirmed ·" : ""); });
    menuEl.style.top = (pickBtn.parentNode.offsetTop + pickBtn.parentNode.offsetHeight - 1) + "px";
    menuEl.hidden = false; menuOpen = true; pickBtn.setAttribute("aria-expanded", "true");
    var cur = menuRows.map(function (r) { return r.id; }).indexOf(view); setMenuActive(cur < 0 ? 0 : cur);
  }
  function closeDeckMenu() { if (!menuOpen) return; menuOpen = false; menuEl.hidden = true; pickBtn.setAttribute("aria-expanded", "false"); pickBtn.removeAttribute("aria-activedescendant"); }
  function setMenuActive(i) {
    if (!menuRows.length) return; i = Math.max(0, Math.min(menuRows.length - 1, i)); menuActive = i;
    menuRows.forEach(function (r, k) { r.el.classList.toggle("active", k === i); });
    pickBtn.setAttribute("aria-activedescendant", menuRows[i].el.id);
    var r = menuRows[i].el, top = r.offsetTop, bottom = top + r.offsetHeight;
    if (top - 32 < menuEl.scrollTop) menuEl.scrollTop = Math.max(0, top - 32); else if (bottom > menuEl.scrollTop + menuEl.clientHeight) menuEl.scrollTop = bottom - menuEl.clientHeight + 4;
  }
  function chooseDeck(i) {
    var r = menuRows[i]; if (!r) return;
    closeDeckMenu(); setView(r.id);
    if (r.id === "mine") deckEl.focus(); else pickBtn.focus();
  }
  pickBtn.addEventListener("click", function () { if (menuOpen) closeDeckMenu(); else openDeckMenu(); });
  pickBtn.addEventListener("keydown", function (e) {
    if (e.key === "Escape") { if (menuOpen) { e.preventDefault(); closeDeckMenu(); } return; }
    if (e.key === "ArrowDown" || e.key === "ArrowUp") { e.preventDefault(); if (!menuOpen) openDeckMenu(); else setMenuActive(menuActive + (e.key === "ArrowDown" ? 1 : -1)); return; }
    if (menuOpen && e.key === "Home") { e.preventDefault(); setMenuActive(0); return; }
    if (menuOpen && e.key === "End") { e.preventDefault(); setMenuActive(menuRows.length - 1); return; }
    if (menuOpen && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); chooseDeck(menuActive); return; }
    if (e.key.length === 1 && /[a-z0-9]/i.test(e.key) && !e.ctrlKey && !e.metaKey && !e.altKey) {
      var now = Date.now(); typed = (now - typedAt > 800 ? "" : typed) + e.key.toLowerCase(); typedAt = now;
      if (!menuOpen) openDeckMenu();
      for (var k = 0; k < menuRows.length; k++) { var j = (Math.max(0, menuActive) + (typed.length === 1 ? k + 1 : k)) % menuRows.length; if (menuTitle(menuRows[j]).replace(/[^a-z0-9]/g, "").indexOf(typed.replace(/[^a-z0-9]/g, "")) === 0) { setMenuActive(j); break; } }
    }
  });
  menuEl.addEventListener("pointermove", function (e) { var r = e.target.closest(".dm-o"); if (r) setMenuActive(menuRows.map(function (x) { return x.el; }).indexOf(r)); });
  menuEl.addEventListener("pointerdown", function (e) { e.preventDefault(); });
  menuEl.addEventListener("click", function (e) { var r = e.target.closest(".dm-o"); if (r) chooseDeck(menuRows.map(function (x) { return x.el; }).indexOf(r)); });
  document.addEventListener("pointerdown", function (e) { if (menuOpen && !menuEl.contains(e.target) && !pickBtn.contains(e.target)) closeDeckMenu(); });
  pickBtn.addEventListener("blur", function () { setTimeout(function () { if (menuOpen && document.activeElement !== pickBtn) closeDeckMenu(); }, 120); });

  /* ---------- examples: the picker, and what happens after one is inserted ---------- */
  function exampleDeck() { return view === "mine" ? (nameEl.value || "mine") : view; }
  function paintExample() {
    var d = libDeckById(view), who = view === "mine" ? "my deck" : (d ? d.label : "my deck");
    exampleBtn.textContent = "Not sure what to ask? Browse examples: what can this language tell me about " + who + "?";
  }
  // the decks an example can be asked about: the player's own first, then every example deck
  function exampleDecks() {
    var st = mineStatus(), mn = nameProblem() ? null : nameEl.value, out = [];
    out.push({ id: "mine", name: mn || "mine", label: "my list", note: st.ok ? mn : "", usable: !!(st.ok && mn), why: st.note });
    libDeckList().forEach(function (d) { out.push({ id: d.id, name: d.id, label: d.label, note: d.note, usable: true }); });
    return out;
  }
  function exampleCurrent() { return view === "mine" ? (mineStatus().ok && !nameProblem() ? "mine" : "riley") : view; }
  var exCtx = null, exampleWarning = $("example-deck-warning");
  function restoreExampleContext(ctx) {
    exCtx = ctx || null;
    pendingFallback = null;
    var info = exCtx && exCtx.info;
    if (info && info.fallback && mentions(exCtx.text, "riley")) pendingFallback = { reason: info.fallback };
    var notes = [];
    if (pendingFallback) notes.push("This query uses Riley’s deck because " + pendingFallback.reason + ".");
    var copies = info && info.deckChanging ? Examples.temporaryNames(exCtx.text) : [];
    if (copies.length) notes.push("This edits a temporary copy (" + copies.join(", ") + ") inside one run.");
    exampleWarning.textContent = notes.join(" ");
    exampleWarning.hidden = !notes.length;
  }

  function updateExampleContext(text) {
    if (exCtx) restoreExampleContext(Examples.withText(exCtx, text));
  }

  function answerVariations(entry, out) {
    if (!entry.exampleContext || entry.res.result.status === "error") return;
    var options = Examples.suggestions(Examples.withText(entry.exampleContext, entry.res.query));
    if (!options.length) return;
    var row = el("div", "ex-ctx-try");
    row.appendChild(el("span", "ex-ctx-k", "Try a change"));
    options.forEach(function (opt) {
      var label = "Run variation: " + opt.label.charAt(0).toLowerCase() + opt.label.slice(1);
      var button = el("button", "ex-chip", label); button.type = "button";
      button.title = "Runs this variation as a new question in this chat. Your composer is not touched.";
      // One click runs it, as a new turn in this chat. Whatever is already typed in the composer stays exactly as it is.
      button.addEventListener("click", function () { run(opt.draft.text, { variation: opt.draft }); });
      row.appendChild(button);
    });
    out.appendChild(row);
  }

  Examples.init({
    decks: exampleDecks, current: exampleCurrent,
    fallback: function () { return view === "mine" && !mineStatus().ok ? "your own list isn’t ready (" + mineStatus().note + ")" : ""; },
    note: function () { return view === "mine" && !mineStatus().ok ? "Your deck isn’t ready (" + mineStatus().note + "), so examples use Riley’s deck until it is." : ""; },
    insert: function (info) {
      restoreExampleContext(Examples.draft(info));
      tab("console"); setQuery(info.text);
      q.focus();
      q.setSelectionRange(q.value.length, q.value.length);
    }
  });
  // the buttons appear only when there is something to show; without the data the workspace is as it was
  var examplesReady = Examples.load().then(function () { return true; }, function () { return false; });
  function openPicker() { Examples.open(); }
  exampleBtn.addEventListener("click", openPicker);
  $("ex-open").addEventListener("click", openPicker);
  $("welcome-examples").addEventListener("click", openPicker);
  nameEl.addEventListener("input", paintExample);

  /* ---------- conversations ---------- */
  function questionLabel(entry) {
    if (entry.exampleContext && entry.query === entry.exampleContext.info.text) return entry.exampleContext.info.question;
    if (entry.kind === "story") return Stories.heading(entry.story, entry.step);
    return entry.query || "";
  }
  function updateTurnLabel(li, entry) {
    var row = li.querySelector(":scope > .row-sum");
    if (!row) return;
    var label = questionLabel(entry);
    row.querySelector(".rs-q").textContent = label;
    row.title = label;
    row.querySelector(".rs-v").textContent = isFailure(entry) ? "Error" : entry.status === "pending" ? "Running…" : "Open answer";
  }
  function addTurnRow(li, entry) {
    var row = el("button", "row-sum"); row.type = "button"; row.setAttribute("aria-expanded", "false");
    row.append(el("span", "rs-c", "▸"), el("span", "rs-q"), el("span", "rs-v"));
    row.addEventListener("click", function () { selectTurn(entry.id); });
    li.prepend(row); updateTurnLabel(li, entry);
    li.tabIndex = -1;
    if (entry.decision) li.classList.add("saved-decision");
  }
  function renderTurn(entry, newest) {
    var li = render(entry, newest);
    if (entry.kind !== "story" || entry.decision) addTurnRow(li, entry);
    if (entry.openDetails) li.querySelectorAll("details").forEach(function (d, i) { d.open = entry.openDetails.includes(i); });
    return li;
  }
  function paintSelection() {
    var waiting = pendingMotion.get(chat.place.selected);
    if (waiting) waiting.show();
    transcript.querySelectorAll(":scope > .entry:not(.story-card)").forEach(function (li) {
      var current = Number(li.dataset.id) === chat.place.selected;
      if (!current && stages[li.dataset.id]) stages[li.dataset.id].settle();
      li.classList.toggle("current", current);
      li.classList.toggle("compact", !current);
      li.querySelector(".row-sum").setAttribute("aria-expanded", String(current));
    });
  }
  function turnNode(id) { return transcript.querySelector(':scope > .entry[data-id="' + Number(id) + '"]'); }
  function answerOf(li) {
    return li && (li.querySelector(".xq-out, .ans, .rawout, .err, .query-pending") || li);
  }
  function selectTurn(id, jumpToResult) {
    var li = turnNode(id);
    chat.place.selected = id;
    chat.place.story = li && li.classList.contains("saved-decision") ? id : null;
    transcript.querySelectorAll(".story-show").forEach(function (li) { li.classList.remove("story-show"); });
    document.documentElement.classList.remove("story-pending");
    if (chat.place.story) {
      li.classList.add("story-show");
      li.classList.remove("story-ran");
    }
    paintSelection();
    if (li) {
      li.focus({ preventScroll: true });
      UX.reveal(jumpToResult ? answerOf(li) : li);
    }
    chat.place.scroll = scrollEl.scrollTop;
    savePlace(chat); checkNotice();
  }
  function paintRail() {
    var list = $("chat-list");
    // Keep the focused chat button when a result arrives in another conversation.
    var byId = new Map(Array.from(list.children, function (b) { return [Number(b.dataset.chat), b]; }));
    S.chats.forEach(function (room) {
      var b = byId.get(room.id);
      if (!b) {
        b = el("button", "rail-i"); b.type = "button"; b.dataset.chat = room.id;
        b.append(el("span", "rs-q"), el("span", "rs-d"));
        b.addEventListener("click", function () { switchChat(room); });
        list.prepend(b);
      }
      var asked = room.entries.filter(function (e) { return e.query || e.decision; });
      var first = asked[0] || room.entries[0];
      var label = first ? questionLabel(first) : "Untitled chat";
      var n = asked.length;
      b.querySelector(".rs-q").textContent = label;
      b.querySelector(".rs-d").textContent = n + (n === 1 ? " question" : " questions") + (room.place.unread ? " · New answer" : "");
      b.title = label; b.setAttribute("aria-current", String(room === chat));
    });
    $("tab-n").textContent = chat.entries.length ? "(" + chat.entries.length + ")" : "";
  }
  var pill = el("button", "newpill", "New answer"), notice;
  pill.type = "button"; pill.hidden = true; $("console-pane").appendChild(pill);
  function notifyAnswer(room, entry) {
    room.place.unread = entry.id; savePlace(room);
    notice = { room: room, id: entry.id }; pill.hidden = false;
  }
  function checkNotice() {
    var unread = chat.place.unread;
    if (unread && chat.place.selected === unread && UX.inView(answerOf(turnNode(unread)))) {
      if (notice && notice.room === chat && notice.id === unread) { notice = null; pill.hidden = true; }
      chat.place.unread = null; savePlace(chat); paintRail();
    }
  }
  pill.addEventListener("click", function () {
    var target = notice;
    notice = null; pill.hidden = true;
    if (!target || !target.room.entries.some(function (e) { return e.id === target.id; })) return;
    switchChat(target.room);
    selectTurn(target.id, true);
  });
  new ResizeObserver(function () { $("console-pane").style.setProperty("--composer-height", form.offsetHeight + "px"); }).observe(form);
  function renderChat() {
    Object.values(stages).forEach(function (s) { s.destroy(); });
    stages = {};
    transcript.replaceChildren();
    var place = chat.place;
    q.value = place.draft || "";
    if (place.selection) q.setSelectionRange(place.selection[0], place.selection[1]);
    restoreExampleContext(place.exampleContext || null);
    histIdx = -1; histDraft = ""; autosize();
    chat.entries.forEach(function (entry, i) {
      var li = renderTurn(entry, i === chat.entries.length - 1);
      if (entry.kind === "story") {
        li.dataset.restored = "1";
        if (entry.id === place.story) {
          li.classList.add("story-show");
          if (place.selected > entry.id) li.classList.add("story-ran");
        }
      }
      transcript.appendChild(li);
    });
    updateComposer(); paintSelection(); paintRail(); paintMine(); paintChips();
    UX.roomChanged();
    scrollEl.scrollTop = place.scroll || 0;
    checkNotice();
  }
  function rememberPosition() {
    if (!historyReady) return;
    chat.place.scroll = scrollEl.scrollTop;
    savePlace(chat);
  }
  scrollEl.addEventListener("scroll", function () { rememberPosition(); checkNotice(); }, { passive: true });
  function saveReadingPlace() {
    // A native details element updates its open property before it dispatches toggle.
    var li = transcript.querySelector(".story-card.story-show:not(.story-ran)") || transcript.querySelector(".entry.current");
    if (li) rememberDisclosure({ target: li, type: "toggle" });
    rememberPosition(); saveDraft();
  }
  window.addEventListener("pagehide", saveReadingPlace);
  function switchChat(room) {
    if (chat === room) return;
    saveReadingPlace();
    chat = room; put("dl.active-chat", chat.id);
    tab("console");
    renderChat();
  }
  function saveDisclosure(entry) {
    if (!chat.place.disclosures) chat.place.disclosures = {};
    chat.place.disclosures[entry.id] = {
      lcOpen: entry.lcOpen, openDetails: entry.openDetails,
      policyOpen: entry.policyOpen, whyOpen: entry.whyOpen
    };
    savePlace(chat);
  }
  function rememberDisclosure(e) {
    var li = e.target.closest(".entry");
    if (!li || !transcript.contains(li)) return;
    var entry = chat.entries.find(function (en) { return en.id === Number(li.dataset.id); });
    if (!entry) return;
    var open = Array.from(li.querySelectorAll("details")).map(function (d, i) { return d.open ? i : -1; }).filter(function (i) { return i >= 0; });
    if (e.type === "toggle" && JSON.stringify(open) === JSON.stringify(entry.openDetails || [])) return;
    entry.openDetails = open;
    saveDisclosure(entry);
  }
  transcript.addEventListener("toggle", rememberDisclosure, true);
  transcript.addEventListener("click", function (e) {
    if (e.target.closest(".lc-why")) rememberDisclosure(e);
  });

  function restore(saved) {
    var legacy = !saved && ConversationHistory.read("dl.state.v2"), changed = [];
    var data = saved || legacy;
    if (data) { S.revs = data.revs || []; S.animated = data.animated || {}; S.nextId = data.nextId || 2; }
    if (saved && saved.chats.length) S.chats = saved.chats;
    else if (legacy) { chat.entries = legacy.entries || []; changed = chat.entries.slice(); }
    S.chats.forEach(function (room) {
      room.place = ConversationHistory.read("dl.chat.place." + room.id) || {};
      if (!saved && !room.place.draft) room.place.draft = get("dl.query") || "";
      room.entries.forEach(function (entry) {
        if (room.place.disclosures) Object.assign(entry, room.place.disclosures[entry.id]);
        if (entry.status === "pending") {
          entry.status = "error"; entry.error = "The page closed before the answer arrived. Use Edit and rerun to try again.";
          changed.push(entry);
        }
        if (entry.pending && entry.pending.length) { entry.query = entry.res.query; entry.pending = []; changed.push(entry); }
        S.nextId = Math.max(S.nextId, entry.id + 1);
      });
      if (!room.entries.some(function (e) { return e.id === room.place.selected; })) {
        var turns = room.entries.filter(function (e) { return e.kind !== "story"; });
        room.place.selected = turns.length ? turns[turns.length - 1].id : null;
      }
      S.nextId = Math.max(S.nextId, room.id + 1);
    });
    chat = S.chats.find(function (room) { return room.id === Number(get("dl.active-chat")); }) || S.chats[0];
    historyReady = true;
    if (changed.length || !saved) {
      try { ConversationHistory.save(S, changed); } catch (_) { ConversationHistory.storageError(); }
      savePlace(chat);
    }
  }
  /* ---------- start ---------- */
  function start(deck, firstRun, savedView) {
    nameEl.value = deck.name; deckEl.value = deck.text;
    validName(); paintLines(); paintCount(); renderChat();
    main.inert = false;
    $("new-chat").disabled = false;
    examplesReady.then(function (ready) {
      if (!ready) return;
      ["ex-open", "example", "welcome-examples"].forEach(function (id) { $(id).hidden = false; });
      paintExample();
    });
    // First visit: the example deck Riley is on show, the player's own deck is blank and one click away.
    // A returning player lands on what they last looked at; a draft is always recovered as typed.
    var draft = !!deck.text.trim();
    setView(savedView === "mine" || (savedView && libDeckById(savedView)) ? savedView : (draft ? "mine" : "riley"));
    patchMineOptions(); paintEmpty();
    requestAnimationFrame(function () { relayoutAll(); });
    doCheck();
    var phone = window.matchMedia("(max-width: 820px)").matches;
    // A first visit on a phone opens on the way in (the Queries tab), not on an editor.
    tab(phone ? (get("dl.tab") || (firstRun || q.value || chat.entries.length ? "console" : "list")) : "list");
    if (!phone) q.focus({ preventScroll: true });   // desktop: start typing at once; a phone waits for the tap so the keyboard stays closed
    UX.arrive(firstRun, draft);
  }
  // The saved draft, exactly as typed, including an unfinished or invalid one. The old built-in sample
  // (an unmodified copy of Riley's list) is not the player's work, and a name that is now an example
  // deck's gets a suffix so the player's list and the example never answer to the same word.
  function savedDraft() {
    var saved = null; try { saved = JSON.parse(get("dl.deck") || "null"); } catch (e) {}
    if (!saved || typeof saved.text !== "string") return { name: "mine", text: "" };
    var riley = libDeckById("riley"), name = typeof saved.name === "string" && saved.name ? saved.name : "mine";
    if (riley && name === "riley" && saved.text.trim() === riley.text.trim()) return { name: "mine", text: "" };
    if (libIds().indexOf(name) >= 0) name += "_mine";
    return { name: name, text: saved.text };
  }
  // The data loads first so saved story cards, their runs and the example decks restore together.
  Promise.all([Stories.load().catch(function () {}), ConversationHistory.load()]).then(function (loaded) {
    var hadState = !!loaded[1] || !!get("dl.state.v2"), draft = savedDraft();
    restore(loaded[1]);
    var firstRun = !hadState && !draft.text.trim() && !get("dl.query");
    start(draft, firstRun, get("dl.view"));
    if (Stories.ready()) {
      Stories.gallery(momentList, startStory);
      buildDeckGrid(); setView(view);
      moments.hidden = false; decksGrid.hidden = false;
      moments.open = S.entries.length === 0 || get("dl.moments") === "1";   // open on the welcome screen; the whole start zone steps aside once you work
      decksGrid.open = get("dl.decks") === "1";
      paintEmpty(); paintMine();
    }
  });
  fetch("/api/engine").then(function (r) { return r.json(); }).then(function (r) { if (r.commit) $("engine").textContent = "Engine " + r.commit + " · Standard 2026-11-28"; });
  window.__lab = { setQuery: setQuery, rowNotes: function () { return rowNotes; }, relayout: relayoutAll, animating: function () { return animOn; }, run: run, state: function () { return S; }, stages: function () { return stages; }, startStory: startStory, mineDeck: mineDeck, setView: setView, view: function () { return view; }, libIds: libIds };
})();
