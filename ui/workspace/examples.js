/* The examples picker: "What can this language tell me about my deck?" Generic over data/examples.json:
 * groups, workspace examples (one query for the query box) and recipes (a terminal session, copy only).
 *
 *   Examples.load()            fetch the data
 *   Examples.init(hooks)       wire the dialog; hooks: decks(), current(), insert(info), copied()
 *   Examples.open(id?)         show the picker (the first example of the first group by default)
 *   Examples.rewrite(e, deck)  the example for a chosen deck: {dsl, question, variations, ...}
 *   Examples.command(e)        the exact shell command copied for a recipe
 */
(function () {
  "use strict";
  var data = null, hooks = null, E = {};
  var st = { chip: "all", sel: null, deck: "riley", explicit: false };

  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function load() { return fetch("/api/examples").then(function (r) { if (!r.ok) throw new Error("no examples"); return r.json(); }).then(function (d) { data = d; return d; }); }
  function byId(id) { return data && data.examples.filter(function (e) { return e.id === id; })[0]; }
  function group(id) { return data.groups.filter(function (g) { return g.id === id; })[0]; }
  function work() { return data.examples.filter(function (e) { return e.mode === "workspace"; }); }
  function recipes() { return data.examples.filter(function (e) { return e.mode === "repl"; }); }

  /* ---------- an example for a chosen deck ---------- */
  var CHANGING = /\b(copy|draft|add|remove|finalize|import|paste)\(/;
  var DEFINES = /\b(?:copy\([^,()]+,|draft\(|import\(|paste\(|partial\(|discover\()\s*([a-z][a-z0-9_]*)/g;
  // Written for Riley's deck by name; the picker asks the same question about the deck the player chose.
  function parameterized(e) { var d = e.workspaceDecks || []; return e.mode === "workspace" && d.length === 1 && d[0] === "riley"; }
  function deckChanging(e) { return CHANGING.test(e.dsl); }
  function temporaryNames(dsl) { var out = [], m; DEFINES.lastIndex = 0; while ((m = DEFINES.exec(dsl))) out.push(m[1]); return out; }
  // deck: {name (as the engine knows it), label (as a sentence says it)}
  function rewrite(e, deck) {
    var param = parameterized(e), dsl = e.dsl, vars = e.variations || [], name = param ? deck.name : "riley";
    // A temporary copy must have its own name, even in an example with a fixed source list.
    var taken = new Set((hooks ? hooks.decks() : [deck]).map(function (d) { return d.name; }));
    var copies = temporaryNames(e.dsl);
    copies.forEach(function (t) {
      if (!taken.has(t)) return;
      var fresh = t + "_x";
      while (taken.has(fresh) || copies.indexOf(fresh) >= 0) fresh += "_x";
      taken.add(fresh);
      var re = new RegExp("\\b" + t + "\\b", "g");
      dsl = dsl.replace(re, fresh);
      vars = vars.map(function (v) {
        return { label: v.label, from: v.from.replace(re, fresh), to: v.to.replace(re, fresh) };
      });
    });
    function sub(s) { return param ? s.replace(/\briley\b/g, name) : s; }
    function ph(s) { return s.replace(/\{deck\}/g, name); }
    return {
      dsl: sub(dsl),
      question: param && e.questionTemplate ? e.questionTemplate.replace(/\{deck\}/g, deck.label) : e.question,
      variations: vars.map(function (v) { return { label: v.label, from: sub(ph(v.from)), to: sub(ph(v.to)) }; }),
      parameterized: param, deckChanging: deckChanging(e)
    };
  }
  // the exact command a recipe copies: a fresh session on the stated catalog, the recipe on stdin
  function command(e) { return "./bin/pdl repl" + (e.catalog === "slice" ? " --catalog slice" : "") + " <<'PDL'\n" + e.dsl + "\nPDL\n"; }

  /* ---------- variables: the thing to see in a relational query ---------- */
  function variables(dsl) {
    var count = {}, order = [];
    dsl.replace(/'[^']*'|\b([A-Z][A-Za-z0-9_]*)\b/g, function (m, v) { if (v) { if (!count[v]) { count[v] = 0; order.push(v); } count[v]++; } return m; });
    return { all: order, shared: order.filter(function (v) { return count[v] > 1; }), index: order };
  }
  function codeBlock(dsl) {
    var pre = el("pre", "pk-code"), vars = variables(dsl), re = /'[^']*'|\b([A-Z][A-Za-z0-9_]*)\b/g, last = 0, m;
    var ranges = PDLSyntax.ranges(dsl);
    pre.tabIndex = 0;
    while ((m = re.exec(dsl))) {
      if (m.index > last) PDLSyntax.append(pre, dsl, ranges, last, m.index);
      if (m[1]) { var i = vars.index.indexOf(m[1]) % 5, s = el("span", "v v" + i + (vars.shared.indexOf(m[1]) >= 0 ? " sh" : ""), m[0]); s.dataset.v = m[1]; pre.appendChild(s); }
      else pre.appendChild(document.createTextNode(m[0]));
      last = m.index + m[0].length;
    }
    if (last < dsl.length) PDLSyntax.append(pre, dsl, ranges, last, dsl.length);
    return pre;
  }
  function codeSnippet(source, from, replacement) {
    var code = el("code"), start = source.indexOf(from), snippet = replacement.trim();
    if (start < 0) {
      code.textContent = snippet;
      return code;
    }
    // Resolve the fragment inside the query so, for example, draw keeps its observation role.
    var changed = source.slice(0, start) + replacement + source.slice(start + from.length);
    start += replacement.length - replacement.trimStart().length;
    PDLSyntax.append(code, changed, PDLSyntax.ranges(changed), start, start + snippet.length);
    return code;
  }
  function transcriptBlock(text) {
    var pre = el("pre", "pk-code"), lines = text.replace(/\s+$/, "").split("\n");
    for (var i = 0; i < lines.length; i++) {
      if (i) pre.append("\n");
      var line = lines[i];
      if (!/^(?:\?- |\| )/.test(line)) {
        pre.append(line);
        continue;
      }
      // An echoed statement can span multiple lines. Keep its syntax context together.
      while (!/\.\s*$/.test(lines[i]) && i + 1 < lines.length && lines[i + 1].startsWith("   ")) {
        line += "\n" + lines[++i];
      }
      PDLSyntax.append(pre, line);
    }
    return pre;
  }

  /* ---------- labels ---------- */
  var KIND = { exact: "Exact odds", deterministic: "Direct answer", estimate: "Estimate (seeded simulation)", mixed: "Exact and estimate" };
  function costTag(e) {
    var c = e.cost || {}, s = Math.max(1, Math.round((c.measuredMs || 0) / 1000));
    return c.classification === "quick" ? null : (c.classification === "moderate" ? "A few seconds" : "Slow: about " + s + " s");
  }
  function tag(text, cls) { return el("span", "pk-tag" + (cls ? " " + cls : ""), text); }
  function tagsFor(e) {
    var d = el("div", "pk-tags"); d.appendChild(tag(KIND[e.resultKind] || e.resultKind));
    var ct = costTag(e); if (ct) d.appendChild(tag(ct, "warn"));
    if (e.catalog === "slice") d.appendChild(tag("24-card slice catalog", "warn"));
    return d;
  }

  /* ---------- the chosen deck ---------- */
  function chosen() {
    var decks = hooks.decks(), d = decks.filter(function (x) { return x.id === st.deck && x.usable; })[0];
    return d || decks.filter(function (x) { return x.id === "riley"; })[0] || decks[0];
  }
  function deckLine(e) {
    var d = chosen(), p = el("p", "pk-deckline");
    if (parameterized(e)) {
      p.appendChild(document.createTextNode("Asks about "));
      p.appendChild(el("b", null, d.label));
      p.appendChild(document.createTextNode(d.id === "riley" ? ", the deck it was written for. Choose another deck above to ask the same question about it." : ", the deck you chose. Cards the question names that it does not play simply count as none."));
    } else if ((e.workspaceDecks || []).length) {
      p.appendChild(document.createTextNode("Uses its own example decks (" + e.workspaceDecks.map(function (id) { var x = hooks.decks().filter(function (k) { return k.id === id; })[0]; return x ? x.label : id; }).join(" and ") + "), whichever deck you chose."));
    } else p.appendChild(document.createTextNode("No deck needed: this asks about the catalog."));
    return p;
  }

  /* ---------- the list ---------- */
  function visibleGroups() { return st.chip === "all" ? data.groups : data.groups.filter(function (g) { return g.id === st.chip; }); }
  function itemsOf(g, mode) { return data.examples.filter(function (e) { return e.group === g.id && e.mode === mode; }); }
  function paintChips() {
    E.chips.textContent = "";
    function chip(id, text) {
      var b = el("button", "pk-chip", text); b.type = "button"; b.setAttribute("aria-pressed", st.chip === id ? "true" : "false"); b.dataset.chip = id;
      b.addEventListener("click", function () { st.chip = id; paintChips(); paintList(); var first = visibleItems()[0]; if (first) select(first.id, false); });
      E.chips.appendChild(b);
    }
    chip("all", "All"); data.groups.forEach(function (g) { chip(g.id, g.chip); });
  }
  function visibleItems() {
    var out = [];
    visibleGroups().forEach(function (g) { out = out.concat(itemsOf(g, "workspace")); });
    visibleGroups().forEach(function (g) { out = out.concat(itemsOf(g, "repl")); });
    return out;
  }
  function item(e, d) {
    var li = el("li"), b = el("button", "pk-item"); b.type = "button"; b.dataset.id = e.id; b.setAttribute("aria-current", st.sel === e.id ? "true" : "false");
    var r = rewrite(e, d);
    b.appendChild(el("span", "pk-item-q", r.question));
    var meta = el("span", "pk-item-m"); meta.textContent = e.mode === "repl" ? "Command line · " + group(e.group).chip : group(e.group).chip + " · " + (KIND[e.resultKind] || "");
    b.appendChild(meta);
    b.addEventListener("click", function () { select(e.id, true); });
    b.addEventListener("dblclick", function () { insert(e); });
    b.addEventListener("keydown", function (ev) {
      if (ev.key === "ArrowDown" || ev.key === "ArrowUp") {
        ev.preventDefault();
        var all = [].slice.call(E.list.querySelectorAll(".pk-item")), i = all.indexOf(b) + (ev.key === "ArrowDown" ? 1 : -1);
        if (all[i]) { all[i].focus(); select(all[i].dataset.id, false); }
      } else if (ev.key === "Enter") { ev.preventDefault(); insert(e); }
    });
    li.appendChild(b); return li;
  }
  function paintList() {
    var d = chosen(); E.list.textContent = "";
    visibleGroups().forEach(function (g) {
      var items = itemsOf(g, "workspace"); if (!items.length) return;
      var sec = el("section", "pk-sec"); var h = el("h3", null, g.label); sec.appendChild(h); sec.appendChild(el("p", "pk-blurb", g.blurb));
      var ul = el("ul"); items.forEach(function (e) { ul.appendChild(item(e, d)); }); sec.appendChild(ul); E.list.appendChild(sec);
    });
    var rec = []; visibleGroups().forEach(function (g) { rec = rec.concat(itemsOf(g, "repl")); });
    if (rec.length) {
      var sec2 = el("section", "pk-sec pk-recipes"); sec2.appendChild(el("h3", null, "Command-line recipes"));
      sec2.appendChild(el("p", "pk-blurb", "These are terminal sessions, not queries for the box: each needs a fresh ./bin/pdl repl. Copy the command, with what it needs."));
      var ul2 = el("ul"); rec.forEach(function (e) { ul2.appendChild(item(e, d)); }); sec2.appendChild(ul2); E.list.appendChild(sec2);
    }
  }
  function select(id, showDetail) {
    st.sel = id;
    [].forEach.call(E.list.querySelectorAll(".pk-item"), function (b) { b.setAttribute("aria-current", b.dataset.id === id ? "true" : "false"); });
    paintDetail();
    if (showDetail) E.body.dataset.pane = "detail";
  }

  /* ---------- the detail ---------- */
  function needs(e) {
    var box = el("div", "pk-needs"); box.appendChild(el("h4", null, "What it needs"));
    var ul = el("ul");
    e.prerequisites.forEach(function (p) { ul.appendChild(el("li", null, p)); });
    if (e.mode === "repl") ul.appendChild(el("li", null, "The project built (make), and the command run from the project folder."));
    box.appendChild(ul); return box;
  }
  function paintDetail() {
    var e = byId(st.sel), D = E.detail; D.textContent = "";
    if (!e) return;
    var d = chosen(), r = rewrite(e, d);
    var back = el("button", "pk-back", "← All examples"); back.type = "button"; back.addEventListener("click", function () { E.body.dataset.pane = "list"; });
    D.appendChild(back);
    D.appendChild(el("p", "pk-group", group(e.group).label));
    D.appendChild(el("h3", "pk-q", r.question));
    D.appendChild(tagsFor(e));
    if (e.mode === "workspace") {
      D.appendChild(deckLine(e));
      if (r.deckChanging) {
        var tmp = el("p", "pk-tmp"); tmp.appendChild(el("b", null, "Edits a temporary copy. "));
        tmp.appendChild(document.createTextNode("It changes " + temporaryNames(r.dsl).join(", ") + ", a copy made inside this one run."));
        D.appendChild(tmp);
      }
      D.appendChild(el("h4", null, "The query, ready to edit"));
      D.appendChild(codeBlock(r.dsl));
      var act = el("div", "pk-actions"), ins = el("button", "pk-insert", "Insert into the query box"); ins.type = "button";
      ins.addEventListener("click", function () { insert(e); });
      act.appendChild(ins); act.appendChild(el("span", "pk-acthint", "Then edit it and press Run. Double-click an example in the list to insert it at once."));
      D.appendChild(act);
      var v = variables(r.dsl);
      if (v.shared.length) {
        var sv = el("p", "pk-vars"); sv.appendChild(document.createTextNode("Shared variables: "));
        v.shared.forEach(function (n, i) { if (i) sv.appendChild(document.createTextNode(", ")); var s = el("b", "v v" + (v.index.indexOf(n) % 5), n); sv.appendChild(s); });
        sv.appendChild(document.createTextNode(". A capital letter is a variable; the same name in two goals means the same value, so each goal narrows what the one before found."));
        D.appendChild(sv);
      }
      D.appendChild(needs(e));
      // the recorded result is for the deck the example was written for; another deck gives its own answer
      var other = r.parameterized && d.id !== "riley", res = el("div", "pk-result");
      res.appendChild(el("h4", null, other ? "What Riley’s deck gives (yours will differ)" : "What you get")); res.appendChild(el("p", null, e.expected)); D.appendChild(res);
      if (r.variations.length) {
        var tr = el("div", "pk-try"); tr.appendChild(el("h4", null, "Make it your own"));
        tr.appendChild(el("p", "pk-hint", "Change one thing and run it again. After you insert it, these become buttons above the query box."));
        var ul = el("ul"); r.variations.forEach(function (x) { var li = el("li"); li.appendChild(el("b", null, x.label + ": ")); li.appendChild(codeSnippet(r.dsl, x.from, x.from)); li.appendChild(document.createTextNode(" → ")); li.appendChild(codeSnippet(r.dsl, x.from, x.to)); ul.appendChild(li); });
        tr.appendChild(ul); D.appendChild(tr);
      }
    } else {
      var note = el("p", "pk-tmp"); note.appendChild(el("b", null, "A recipe for a terminal. ")); note.appendChild(document.createTextNode("It is a whole session, not one query, so it is not inserted into the query box. Copy it and run it from the project folder."));
      D.appendChild(note);
      D.appendChild(needs(e));
      D.appendChild(el("h4", null, "The command"));
      var cmd = command(e), pre = el("pre", "pk-code pk-cmd"), dslStart = cmd.indexOf("\n") + 1;
      pre.tabIndex = 0; pre.id = "pk-cmd-text";
      pre.append(cmd.slice(0, dslStart));
      PDLSyntax.append(pre, e.dsl);
      pre.append(cmd.slice(dslStart + e.dsl.length));
      D.appendChild(pre);
      var act2 = el("div", "pk-actions"), cp = el("button", "pk-insert", "Copy command"); cp.type = "button"; cp.id = "pk-copy";
      var ok = el("span", "pk-copied"); ok.setAttribute("role", "status"); ok.setAttribute("aria-live", "polite");
      cp.addEventListener("click", function () { copyText(cmd).then(function (good) { ok.textContent = good ? "Copied. Paste it into a terminal in the project folder." : "Could not copy here: select the command above and copy it."; }); });
      act2.appendChild(cp); act2.appendChild(ok); D.appendChild(act2);
      var res2 = el("div", "pk-result"); res2.appendChild(el("h4", null, "What you get")); res2.appendChild(el("p", null, e.expected)); D.appendChild(res2);
      if (e.transcript) {
        var det = el("details", "pk-trans"); det.appendChild(el("summary", null, "The session as recorded")); det.appendChild(transcriptBlock(e.transcript)); D.appendChild(det);
      }
    }
  }
  function copyText(text) {
    function fallback() {
      return new Promise(function (resolve) {
        var t = el("textarea"); t.value = text; t.setAttribute("readonly", ""); t.style.cssText = "position:fixed;left:-9999px;top:0"; document.body.appendChild(t); t.select();
        var ok = false; try { ok = document.execCommand("copy"); } catch (x) {} t.remove(); resolve(ok);
      });
    }
    if (navigator.clipboard && navigator.clipboard.writeText) return navigator.clipboard.writeText(text).then(function () { return true; }, fallback);
    return fallback();
  }

  /* ---------- insert ---------- */
  function insert(e) {
    if (e.mode !== "workspace") return;
    var d = chosen(), r = rewrite(e, d);
    E.dialog.close();
    hooks.insert({ id: e.id, text: r.dsl, question: r.question, variations: r.variations, deckLabel: d.label, deckChanging: r.deckChanging, parameterized: r.parameterized, temporary: temporaryNames(r.dsl), deckId: d.id,
      // Riley stands in only when the player did not choose a deck in the picker and their own list cannot be used
      fallback: !st.explicit && d.id === "riley" && hooks.fallback ? hooks.fallback() : "" });
  }

  /* ---------- the dialog ---------- */
  function paintDeckSelect() {
    E.deck.textContent = "";
    hooks.decks().forEach(function (d) {
      var o = el("option", null, d.label + (d.note ? " · " + d.note : "")); o.value = d.id; if (!d.usable) { o.disabled = true; o.textContent = d.label + " · not ready: " + d.why; }
      E.deck.appendChild(o);
    });
    E.deck.value = chosen().id;
  }
  function open(id) {
    if (!data) return;
    st.deck = hooks.current(); st.explicit = false; st.chip = "all"; E.note.textContent = hooks.note ? hooks.note() : "";
    var first = (visibleItems()[0] || {}).id;
    st.sel = id || (st.sel && byId(st.sel) ? st.sel : first);
    if (!id && !st.opened) st.sel = first;
    st.opened = true;
    paintDeckSelect(); paintChips(); paintList(); paintDetail();
    E.body.dataset.pane = id ? "detail" : "list";
    if (!E.dialog.open) E.dialog.showModal();
    var cur = E.list.querySelector('.pk-item[aria-current="true"]'); if (cur) { cur.focus({ preventScroll: true }); cur.scrollIntoView({ block: "nearest" }); }
  }
  function init(h) {
    hooks = h; var d = document;
    E = { note: d.getElementById("pk-note"), dialog: d.getElementById("picker"), list: d.getElementById("pk-list"), detail: d.getElementById("pk-detail"), chips: d.getElementById("pk-chips"), deck: d.getElementById("pk-deck"), body: d.getElementById("pk-body") };
    d.getElementById("pk-close").addEventListener("click", function () { E.dialog.close(); });
    E.dialog.addEventListener("click", function (ev) { if (ev.target === E.dialog) E.dialog.close(); });   // the backdrop
    E.deck.addEventListener("change", function () { st.deck = E.deck.value; st.explicit = true; paintList(); paintDetail(); });
  }

  window.Examples = { load: load, init: init, open: open, rewrite: rewrite, command: command, variables: variables, ready: function () { return !!data; }, data: function () { return data; }, byId: byId, parameterized: parameterized };
})();
