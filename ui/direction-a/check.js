/* Lean check presentation. Turns result.openingChecks (see src/explain.rkt, src/lean-check.rkt)
 * into per-answer indicators, plain-English explanations and, on disagreement, a visible diff.
 *
 * Every indicator is built from one answer's own check: a probability cell links to its check
 * through `openingCheck`; a probability that sits inside a metric or arithmetic has no cell of its
 * own, so it is shown as its own line ("Inside this answer") and never as a mark on the derived
 * number. app.js rebuilds the whole result from the newest reply, and calls clear() the moment an
 * edit starts, so a check can never outlive the answer it was computed for.
 */
(function () {
  "use strict";

  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function cap(s) { return s ? s.charAt(0).toUpperCase() + s.slice(1) : s; }

  /* ---------- exact values: fractions stay exact, percentages are display only ---------- */
  function percentOf(fraction) {
    var m = /^(-?\d+)(?:\/(\d+))?$/.exec(String(fraction));
    if (!m || typeof BigInt !== "function") return null;
    var n = BigInt(m[1]), d = BigInt(m[2] || "1");
    if (d <= 0n || n < 0n) return null;
    var scaled = (n * 20000n + d) / (2n * d);            // n/d * 10000, rounded half up
    var frac = String(scaled % 100n); if (frac.length < 2) frac = "0" + frac;
    return String(scaled / 100n) + "." + frac + "%";
  }
  var ERRORS = {
    oversizedDraw: "undefined: the draw is larger than the deck",
    zeroKeptMass: "undefined: no opening hand can be kept, so there is nothing to divide by",
    zeroConditionedMass: "undefined: no kept opening hand satisfies the condition"
  };
  function outcomeText(o) {
    if (!o) return "no answer";
    if (o.status === "ok") { var p = percentOf(o.fraction); return o.fraction + (p ? " (" + p + ")" : ""); }
    return ERRORS[o.status] || o.status;
  }
  function sameOutcome(a, b) { return !!a && !!b && a.status === b.status && a.fraction === b.fraction; }

  /* ---------- plain English for the observation, event and card filters ---------- */
  var KW = {
    basic: ["a Basic Pokémon", "Basic Pokémon"], pokemon: ["a Pokémon", "Pokémon"],
    stage1: ["a Stage 1 Pokémon", "Stage 1 Pokémon"], stage2: ["a Stage 2 Pokémon", "Stage 2 Pokémon"],
    trainer: ["a Trainer", "Trainers"], supporter: ["a Supporter", "Supporters"], item: ["an Item", "Items"],
    stadium: ["a Stadium", "Stadiums"], energy: ["an Energy card", "Energy cards"],
    basic_energy: ["a Basic Energy card", "Basic Energy cards"], special_energy: ["a Special Energy card", "Special Energy cards"],
    rulebox: ["a Rule Box card", "Rule Box cards"]
  };
  function title(atom) { return atom.split("_").map(cap).join(" "); }
  function parseTerm(s) {
    s = String(s).trim();
    var i = s.indexOf("(");
    if (i < 0 || s.charAt(s.length - 1) !== ")") return { f: s, args: [] };
    var inner = s.slice(i + 1, -1), args = [], depth = 0, start = 0, k;
    for (k = 0; k < inner.length; k++) {
      var ch = inner.charAt(k);
      if (ch === "(") depth++; else if (ch === ")") depth--;
      else if (ch === "," && depth === 0) { args.push(inner.slice(start, k).trim()); start = k + 1; }
    }
    if (inner.trim()) args.push(inner.slice(start).trim());
    return { f: s.slice(0, i), args: args };
  }
  // singular ("Budew", "a Basic Pokémon") or plural ("copies of Budew", "Basic Pokémon")
  function noun(s, labels, plural) {
    var t = parseTerm(s), f = t.f, a = t.args;
    if (!a.length) {
      if (KW[f]) return KW[f][plural ? 1 : 0];
      var name = labels[f] || title(f);
      return plural ? "copies of " + name : name;
    }
    function each(x) { return noun(x, labels, plural); }
    if (f === "type" && a.length === 1) return (plural ? "" : "a ") + title(a[0]) + "-type card" + (plural ? "s" : "");
    if (f === "hp_at_most" && a.length === 1) return (plural ? "cards" : "a card") + " with at most " + a[0] + " HP";
    if (f === "pre" && a.length === 1) return (plural ? "copies of " : "") + "the card " + (labels[a[0]] || title(a[0])) + " evolves from";
    if (f === "or") return a.map(each).join(" or ");
    if (f === "and") {
      var parts = a.map(function (x) { var u = parseTerm(x); return u.f === "not" && u.args.length === 1 ? "not " + noun(u.args[0], labels, false) : each(x); });
      return (plural ? "cards that are " : "a card that is ") + parts.join(" and ");
    }
    if (f === "not" && a.length === 1) return (plural ? "cards that are not " : "a card that is not ") + noun(a[0], labels, false);
    return s;
  }
  function observation(o) {
    if (!o) return "the cards drawn";
    if (o.kind === "raw_seven") return "your first seven cards";
    if (o.kind === "kept_seven") return "your kept opening seven";
    if (o.kind === "prizes") return "your six Prize cards";
    if (o.kind === "draw") return o.k === 1 ? "your first card" : "your first " + o.k + " cards";
    return o.kind;
  }
  function observationNote(o) {
    if (o && o.kind === "kept_seven") return "Only seven-card hands with at least one Basic Pokémon are counted, because you would redraw the others.";
    if (o && o.kind === "prizes") return "Keep a seven-card hand with at least one Basic Pokémon, then set aside six Prize cards from the remaining deck.";
    if (o && o.kind === "raw_seven") return "This is the first seven cards before any mulligan, so every seven-card hand counts.";
    return "";
  }
  function threshold(ev, atoms, labels) {
    var atom = atoms[ev.atom] || "?", k = ev.k;
    if (ev.op === "atLeast") return k === 1 ? { v: "", n: noun(atom, labels, false) } : { v: "at least ", n: k + " " + noun(atom, labels, true) };
    if (ev.op === "atMost") return k === 0 ? { v: "", n: "no " + noun(atom, labels, true) } : { v: "at most ", n: k + " " + noun(atom, labels, true) };
    return k === 0 ? { v: "", n: "no " + noun(atom, labels, true) } : { v: "exactly ", n: k + " " + noun(atom, labels, true) };
  }
  // a clause with its verb: "contain Budew", "contain at least 2 Basic Pokémon"
  function clause(ev, atoms, labels, plural, base) {
    var verb = plural || base ? "contain" : "contains";
    if (!ev) return "?";
    switch (ev.op) {
      case "true": return "always qualify";
      case "false": return "never qualify";
      case "atLeast": case "atMost": case "exactly": var t = threshold(ev, atoms, labels); return verb + " " + t.v + t.n;
      case "and": return ev.args.map(function (x) { return clause(x, atoms, labels, plural, false); }).join(" and ");
      case "or": return ev.args.map(function (x) { return clause(x, atoms, labels, plural, false); }).join(" or ");
      case "not":
        var inner = ev.event, leaf = inner && /^(atLeast|atMost|exactly)$/.test(inner.op);
        return leaf ? (plural ? "do not " : "does not ") + clause(inner, atoms, labels, plural, true)
                    : (plural ? "do not " : "does not ") + "satisfy (" + clause(inner, atoms, labels, plural, false) + ")";
      default: return JSON.stringify(ev);
    }
  }
  function formula(ev, atoms) {
    if (!ev) return "?";
    if (ev.op === "true" || ev.op === "false") return ev.op;
    if (ev.op === "and" || ev.op === "or") return ev.op + "(" + ev.args.map(function (x) { return formula(x, atoms); }).join(", ") + ")";
    if (ev.op === "not") return "not(" + formula(ev.event, atoms) + ")";
    return ev.op + "(" + ev.k + ", " + (atoms[ev.atom] || "?") + ")";
  }
  // "your first seven cards contain Budew"
  function question(check, labels) {
    var o = check.observation, plural = !(o && o.kind === "draw" && o.k === 1);
    var atoms = check.atoms || [];
    var q = observation(o) + " " + clause(check.event, atoms, labels, plural, false);
    if (o && o.kind === "prizes" && o.handEvent) {
      q += ", given that your kept opening hand " + clause(o.handEvent, atoms, labels, false, false);
    }
    return q;
  }

  /* ---------- model: which check covers which answer ---------- */
  var REASONS = {
    "checker-not-found": "the Lean checker program has not been built on this machine (cd lean && lake build opening-eval)",
    "checker-disabled": "comparison is switched off (PDL_OPENING_EVAL is empty)",
    "checker-failed": "the checker program stopped with an error",
    "checker-timeout": "the checker did not answer within its time limit",
    "invalid-response": "the checker answered in a form the workspace could not read"
  };
  function rowLabel(row, binding) {
    var others = row.filter(function (c) { return c !== binding && c.kind !== "probability" && c.kind !== "number"; });
    return others.map(function (c) { return c.var + " = " + c.display; }).join(", ");
  }
  function hasProbability(r) { return r.rows.some(function (row) { return row.some(function (c) { return c.kind === "probability"; }); }); }
  // items: [{key, check, binding|null, label}] in display order
  function model(res) {
    var r = res && res.result, checks = r && r.openingChecks;
    if (!r || !checks) return { items: [], known: false };
    var byId = {}, linked = {}, items = [], queryLevel = null;
    checks.forEach(function (c) { if (c.scope === "opening_probability") byId[c.id] = c; else if (c.scope === "query") queryLevel = c; });
    r.rows.forEach(function (row, ri) {
      row.forEach(function (b) {
        if (b.openingCheck == null || !byId[b.openingCheck]) return;
        linked[b.openingCheck] = true;
        items.push({ key: "b" + ri + ":" + b.var, check: byId[b.openingCheck], binding: b, row: row, label: b.var + (r.rows.length > 1 ? " (" + rowLabel(row, b) + ")" : "") });
      });
    });
    checks.forEach(function (c) {
      if (c.scope === "opening_probability" && !linked[c.id]) items.push({ key: "q" + c.id, check: c, binding: null, label: null });
    });
    if (queryLevel && !items.length && hasProbability(r)) items.push({ key: "query", check: queryLevel, binding: null, label: null, queryLevel: true });
    return { items: items, known: true };
  }

  /* ---------- indicator: quiet status text and the Why? control ---------- */
  function statusText(check, item) {
    switch (check.status) {
      case "agreement": return check.racket && check.racket.status !== "ok" ? "Lean agrees" : "Checked by Lean";
      case "disagreement": return "Lean disagrees";
      case "unavailable": return "Lean check unavailable";
      case "unsupported": return "Not checked by Lean";
      default: return "Lean check: " + check.status;
    }
  }
  var GLYPH = { agreement: "✓", disagreement: "!", unavailable: "–", unsupported: "–" };
  function panelId(ctx, item) { return "lc-" + ctx.entryId + "-" + item.key.replace(/[^a-z0-9]/gi, "_"); }
  function indicator(item, ctx) {
    var c = item.check, wrap = el("span", "lc lc-ind lc-" + c.status);
    var s = el("span", "lc-state"); s.dataset.status = c.status;
    var g = el("span", "lc-glyph", GLYPH[c.status] || "–"); g.setAttribute("aria-hidden", "true");
    s.appendChild(g); s.appendChild(document.createTextNode(statusText(c, item)));
    wrap.appendChild(s);
    var b = el("button", "lc-why", "Why?"); b.type = "button";
    var open = !!ctx.open[item.key], pid = panelId(ctx, item);
    var about = item.binding ? item.binding.var + " = " + item.binding.exact : item.queryLevel ? "this answer" : "the probability inside this answer";
    b.setAttribute("aria-label", "Why? About the Lean check for " + about);
    b.setAttribute("aria-expanded", open ? "true" : "false"); b.setAttribute("aria-controls", pid);
    b.addEventListener("click", function () {
      var panel = document.getElementById(pid); if (!panel) return;
      var now = panel.hidden; panel.hidden = !now; b.setAttribute("aria-expanded", now ? "true" : "false");
      ctx.open[item.key] = now;
    });
    wrap.appendChild(b);
    return wrap;
  }

  /* ---------- explanations ---------- */
  function dl(rows) {
    var d = el("dl", "lc-dl");
    rows.forEach(function (r) { if (r[1] == null || r[1] === "") return; d.appendChild(el("dt", null, r[0])); var dd = el("dd"); if (r[2]) dd.className = r[2]; dd.textContent = r[1]; d.appendChild(dd); });
    return d;
  }
  function pre(obj) {
    var p = el("pre", "lc-json"); p.tabIndex = 0; p.textContent = typeof obj === "string" ? obj : JSON.stringify(obj, null, 1); return p;
  }
  function technical(item, ctx) {
    var c = item.check, d = el("details", "lc-tech"); d.appendChild(el("summary", null, "Technical details"));
    var atoms = c.atoms || [], kept = c.observation && (c.observation.kind === "kept_seven" || c.observation.kind === "prizes");
    d.appendChild(dl([
      ["Check", "#" + c.id + " · " + c.scope + " · " + c.status + (c.reason ? " · " + c.reason : ""), "mono"],
      ["Observation", JSON.stringify(c.observation), "mono"],
      ["Event", formula(c.event, atoms), "mono"],
      ["Card groups", atoms.map(function (a, i) { return i + ": " + a + (kept && i === (c.observation.basic) ? "  (keep condition)" : ""); }).join("\n"), "mono pre"],
      ["Engine outcome", c.racket ? outcomeText(c.racket) : "", "mono"],
      ["Lean outcome", c.lean ? outcomeText(c.lean) : "", "mono"],
      ["Request echo", c.status === "agreement" ? "Lean's reading of the request is identical to what the engine sent." :
                       c.reason === "request-mismatch" ? "Lean's reading differs from what the engine sent (see above)." : "", ""],
      ["Deck", ctx.deckNote, ""]
    ]));
    var raw = {}; Object.keys(c).forEach(function (k) { if (k !== "replay") raw[k] = c[k]; });
    d.appendChild(el("p", "lc-sub", "Check as returned by the workspace API"));
    d.appendChild(pre(raw));
    if (c.replay) {
      d.appendChild(el("p", "lc-sub", "To replay: save this request as one line of JSON and pipe it to lean/.lake/build/bin/opening-eval workspace-json"));
      d.appendChild(pre(c.replay.request));
    }
    return d;
  }
  // a check that names its deck is described with that deck's own label and card names
  function ctxFor(ctx, c) {
    var d = ctx && ctx.deckFor && ctx.deckFor(c);
    return d ? Object.assign({}, ctx, d) : ctx;
  }
  function panel(item, ctx) {
    ctx = ctxFor(ctx, item.check);
    var c = item.check, p = el("div", "lc lc-panel lc-p-" + c.status); p.id = panelId(ctx, item); p.hidden = !ctx.open[item.key];
    p.setAttribute("role", "region"); p.setAttribute("aria-label", "Lean check" + (item.label ? " for " + item.label : ""));
    var q = c.event ? question(c, ctx.labels) : null, oq = c.event ? cap(q) : null;
    function checked() {
      if (!q) return;
      p.appendChild(el("p", "lc-h", "What was checked"));
      var sample = c.observation.kind === "prizes" ? "every possible kept hand and six-card Prize set" : "every possible hand";
      p.appendChild(el("p", null, "How often " + q + ", counted over " + sample + " from " + (ctx.deckName || "the deck") + "."));
      var note = observationNote(c.observation); if (note) p.appendChild(el("p", "lc-note", note));
    }
    if (c.status === "agreement") {
      checked();
      var out = c.lean;
      if (out && out.status === "ok") {
        var fr = el("p", "lc-frac"); fr.appendChild(document.createTextNode("Exact answer: ")); fr.appendChild(el("b", null, out.fraction));
        var pc = percentOf(out.fraction); fr.appendChild(document.createTextNode(pc ? " (" + pc + " rounded for display)." : "."));
        p.appendChild(fr);
        p.appendChild(el("p", null, c.observation.kind === "prizes" ?
          "Lean independently counted the qualifying deals using the resolved printing quantities and card groups. Both evaluators reached the same exact fraction." :
          "Lean independently counted the qualifying hands for the deck and conditions the engine supplied, and reached the same exact fraction."));
      } else {
        p.appendChild(el("p", "lc-frac", "Both the engine and Lean report: " + outcomeText(out) + "."));
        p.appendChild(el("p", null, "Lean independently worked this out from the deck and conditions the engine supplied, and reached the same result."));
      }
      if (!item.binding && !item.queryLevel) {
        p.appendChild(el("p", "lc-scope", "This probability sits inside the answer above. Lean checked this part only; any arithmetic or comparison built on top of it comes from the engine."));
      }
      p.appendChild(el("p", "lc-note", "Lean counts from the deck list and card facts the engine resolved; it does not re-read your list or the card database."));
    } else if (c.status === "disagreement") {
      checked();
      p.appendChild(el("p", "lc-frac", c.reason === "request-mismatch" ?
        "Lean did not confirm this answer: it read the question differently from the engine." :
        "Lean did not confirm this answer: it counted a different result from the same request."));
      p.appendChild(el("p", null, "The engine's answer is still shown, but treat it as unconfirmed until the difference is explained."));
    } else if (c.status === "unavailable") {
      p.appendChild(el("p", "lc-h", "Lean did not check this answer"));
      p.appendChild(el("p", null, "The engine's answer is exact and is shown as usual. Lean could not check it because " + (REASONS[c.reason] || "the check could not run (" + c.reason + ")") + "."));
      if (q) p.appendChild(el("p", "lc-note", "Question: how often " + q + "."));
    } else if (c.reason === "prize-observation") {
      p.appendChild(el("p", "lc-h", "How Prizes were counted"));
      p.appendChild(el("p", null, "How often " + q + " with " + (ctx.deckName || "this deck") + "."));
      p.appendChild(el("p", null, observationNote(c.observation)));
      p.appendChild(el("p", "lc-frac", (c.racket.status === "ok" ? "Exact answer: " : "Result: ") + outcomeText(c.racket) + "."));
      p.appendChild(el("p", "lc-note", "Racket counts these deals with exact arithmetic. The Prize checker covers an exact count for one card group after the ordinary Basic keep condition."));
    } else if (c.status === "unsupported") {
      p.appendChild(el("p", "lc-h", "No Lean check for this question"));
      p.appendChild(el("p", null, "The checker covers opening-hand probabilities and exact counts for one card group in Prizes. This answer comes from a different kind of question. " + (ctx.estimate ? "The engine's estimate (a seeded simulation, not an exact value) is shown as usual." : "The engine's exact result is shown as usual.")));
    } else {
      p.appendChild(el("p", null, "Lean check status: " + c.status + "."));
    }
    p.appendChild(technical(item, ctx));
    void oq;
    return p;
  }

  /* ---------- disagreement: visible, with what differed ---------- */
  function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
  function differences(req, echo) {
    var out = [];
    ["atoms", "observation", "event"].forEach(function (k) {
      if (!same(req[k], echo[k])) out.push({ what: k === "atoms" ? "Card groups, in order" : k === "event" ? "Event" : "Observation", sent: JSON.stringify(req[k]), echoed: JSON.stringify(echo[k]) });
    });
    var a = req.printings || [], b = echo.printings || [], rows = [];
    if (a.length !== b.length) rows.push("the deck has " + a.length + " printings in the request and " + b.length + " in Lean's reading");
    for (var i = 0; i < Math.min(a.length, b.length) && rows.length < 6; i++) {
      if (!same(a[i], b[i])) rows.push((a[i].id || "?") + ": sent qty " + a[i].qty + ", flags " + a[i].flags + "; read as " + (b[i].id || "?") + " qty " + b[i].qty + ", flags " + b[i].flags);
    }
    if (rows.length) out.push({ what: "Deck rows", sent: rows.join("\n"), echoed: null });
    Object.keys(req).concat(Object.keys(echo)).forEach(function (k) {
      if (["atoms", "observation", "event", "printings"].indexOf(k) < 0 && !same(req[k], echo[k]) && !out.some(function (o) { return o.what === k; })) out.push({ what: k, sent: JSON.stringify(req[k]), echoed: JSON.stringify(echo[k]) });
    });
    return out;
  }
  function alertFor(item, ctx) {
    ctx = ctxFor(ctx, item.check);
    var c = item.check, box = el("div", "lc lc-alert"); box.setAttribute("role", "alert");
    var h = el("p", "lc-alert-h"); h.appendChild(el("b", null, "Lean disagrees with the engine"));
    h.appendChild(document.createTextNode(item.label ? " on " + item.label : item.binding ? "" : " about the probability inside this answer"));
    box.appendChild(h);
    if (c.event) box.appendChild(el("p", null, "Question: how often " + question(c, ctx.labels) + "."));
    var t = el("table", "lc-cmp"); var hr = el("tr");
    ["", "Engine", "Lean"].forEach(function (x) { hr.appendChild(el("th", null, x)); }); t.appendChild(hr);
    var tr = el("tr"); tr.appendChild(el("th", null, "Result")); tr.appendChild(el("td", null, outcomeText(c.racket))); tr.appendChild(el("td", null, outcomeText(c.lean))); t.appendChild(tr);
    box.appendChild(t);
    if (c.reason === "request-mismatch") {
      box.appendChild(el("p", null, sameOutcome(c.racket, c.lean) ?
        "The results agree, but the two sides did not read the question the same way, so this agreement does not count." :
        "The two sides also read the question differently."));
      var diffs = c.replay ? differences(c.replay.request, c.replay.echo) : [];
      diffs.forEach(function (d) {
        var row = el("div", "lc-diff"); row.appendChild(el("p", "lc-diff-h", d.what));
        row.appendChild(dl([["Sent to Lean", d.sent, "mono pre"], ["Lean read it as", d.echoed, "mono pre"]]));
        box.appendChild(row);
      });
      if (!diffs.length) box.appendChild(el("p", "lc-note", "The echoed request differs in a way this view does not break down; see the technical details."));
    } else {
      box.appendChild(el("p", null, "Both sides were given the same request, but counted different results."));
    }
    box.appendChild(el("p", "lc-note", "The engine's answer is still shown. Treat it as unconfirmed."));
    return box;
  }

  /* ---------- public ---------- */
  // Items to render next to answers, and the blocks that go below them.
  function build(res, ctx) {
    var m = model(res), by = {}, below = [], unlinked = [];
    m.items.forEach(function (it) {
      by[it.key] = it;
      if (it.check.status === "disagreement") below.push(alertFor(it, ctx));
    });
    m.items.forEach(function (it) {
      below.push(panel(it, ctx));
      if (!it.binding) unlinked.push(it);
    });
    return { items: m.items, byKey: by, below: below, unlinked: unlinked };
  }
  // A line for a probability that sits inside an answer (metrics, arithmetic) or a typed error.
  function innerLine(item, ctx) {
    ctx = ctxFor(ctx, item.check);
    var c = item.check, line = el("div", "line lc-line");
    if (item.queryLevel) { line.appendChild(indicator(item, ctx)); return line; }
    var out = c.racket, text;
    if (c.event) {
      var q = question(c, ctx.labels);
      text = out && out.status === "ok" ? "Inside this answer, the probability that " + q + " is " + out.fraction + (percentOf(out.fraction) ? " (" + percentOf(out.fraction) + ")" : "") + "."
                                        : "Inside this question, how often " + q + " is " + outcomeText(out) + ".";
    } else text = "Inside this answer, one opening probability was computed.";
    var span = el("span", "lc-inner", text); line.appendChild(span); line.appendChild(indicator(item, ctx));
    return line;
  }
  // Drop everything tied to the old answer; leave a neutral note while the new one is computed.
  function clear(out) {
    out.querySelectorAll(".lc, .why, .note").forEach(function (n) { n.remove(); });
    var w = el("div", "lc lc-wait", "Checking the new answer with Lean…"); w.setAttribute("role", "status");
    out.insertBefore(w, out.firstChild);
  }
  window.LeanCheck = { build: build, indicator: indicator, innerLine: innerLine, clear: clear, percentOf: percentOf, question: question, model: model };
})();
