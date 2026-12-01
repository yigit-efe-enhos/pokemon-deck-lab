/* Moments from real matches. Everything here is generic over data/stories.json: a story step names
 * a DSL question as a template with {slots}. This file knows no particular story, deck or card.
 *
 *   Stories.load()                       fetch the story data (decks include their registered list text)
 *   Stories.expand(template, bind)       -> query text
 *   Stories.matchTemplate(template, q)   -> bind, from a query that still has the template's shape
 *   Stories.gallery(host, onPick)        the first-run picker
 *   Stories.card(entry, handlers)        the story card for one step of one story
 */
(function () {
  "use strict";
  var lib = null;

  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function load() {
    return fetch("/api/stories").then(function (r) { if (!r.ok) throw new Error("no stories"); return r.json(); }).then(function (d) { lib = d; splitAndrew(d); return d; });
  }
  // The Andrew story is about the trade, not about Prize cards. The Prize question is its own runnable moment, and the Prize
  // paragraph and its explanation leave the trade story.
  function splitAndrew(d) {
    var i = d.stories.findIndex(function (s) { return s.id === "andrew-second-budew"; }), s = d.stories[i];
    if (!s || s.steps.length < 2 || d.stories.some(function (x) { return x.id === "andrew-both-prized"; })) return;
    var prize = s.steps[1], trade = s.steps[0];
    var both = Object.assign({}, s, { id: "andrew-both-prized", title: prize.label, teaser: "Andrew Hedrick · Worlds 2026, Game 2", steps: [prize] });
    s.steps = [Object.assign({}, trade, { moment: Object.assign({}, trade.moment, { paragraphs: trade.moment.paragraphs.slice(1), distinction: "" }) })];
    d.stories.splice(i + 1, 0, both);
  }
  function deck(id) { return lib && lib.decks.filter(function (d) { return d.id === id; })[0]; }
  function story(id) { return lib && lib.stories.filter(function (s) { return s.id === id; })[0]; }
  function deckIds() { return lib ? lib.decks.map(function (d) { return d.id; }) : []; }
  // library decks a typed query names, so typing `prob(andrew_worlds, ...)` after a story just works
  function mentioned(text) {
    return deckIds().filter(function (id) { return new RegExp("(^|[^a-z0-9_])" + id + "($|[^a-z0-9_])").test(text); });
  }

  /* ---------- question templates ---------- */
  function expand(template, bind) {
    return template.replace(/\{([a-z_]+)\}/g, function (m, k) { return bind[k] != null ? bind[k] : m; });
  }
  function matchTemplate(template, query) {
    var strip = function (s) { return s.replace(/\s+/g, ""); }, parts = strip(template).split(/\{([a-z_]+)\}/), slots = [], re = "^";
    parts.forEach(function (p, i) {
      if (i % 2) { slots.push(p); re += "([a-z][a-z0-9_]*)"; } else re += p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    });
    var m = new RegExp(re + "$").exec(strip(query));
    if (!m) return null;
    var bind = {}; slots.forEach(function (s, i) { bind[s] = m[i + 1]; });
    return bind;
  }

  /* ---------- sources ---------- */
  var KIND = { footage: "▶", report: "↗", list: "≡" };
  function sourceLink(src) {
    var a = el("a", "src src-" + src.kind); a.href = src.url; a.target = "_blank"; a.rel = "noopener noreferrer";
    var g = el("span", "src-g", KIND[src.kind] || "↗"); g.setAttribute("aria-hidden", "true");
    a.appendChild(g); a.appendChild(document.createTextNode(src.label));
    if (src.at) a.appendChild(el("span", "src-at", " " + src.at));
    if (src.kind === "footage") a.setAttribute("aria-label", src.label + " on video, from " + src.at + " (opens in a new tab)");
    else a.setAttribute("aria-label", src.label + " (opens in a new tab)");
    return a;
  }

  /* ---------- gallery ---------- */
  function gallery(host, onPick) {
    host.textContent = "";
    if (!lib) return;
    lib.stories.forEach(function (s) {
      var b = el("button", "moment"); b.type = "button"; b.dataset.story = s.id;
      b.appendChild(el("span", "moment-t", ((COPY[s.id] || [])[0] || {}).head || s.title));
      b.appendChild(el("span", "moment-s", s.teaser));
      var go = el("span", "moment-go", s.id === "andrew-second-budew" ? "Make the call and see what changes" : "See the moment and run the question"); go.setAttribute("aria-hidden", "true");
      b.appendChild(go);
      b.addEventListener("click", function () { onPick(s.id); });
      host.appendChild(b);
    });
  }

  /* ---------- the story card ---------- */
  // B: the card leads with the claim to test, in one or two sentences. The match background, sources and list links sit
  // behind one disclosure ("Match context"), and the expert-level explanation of what the question measures is gone.
  // The claims are framed from the data in data/stories.json only (list contents, results); nothing is attributed to commentators.
  var COPY = {
    "andrew-second-budew": [
      { head: "Would you cut the fourth Ultra Ball for a second Budew?", body: "At NAIC Andrew ran one Budew and four Ultra Ball. At Worlds he ran two and three. Make the call, then see what the trade changes." }
    ],
    "andrew-both-prized": [
      { head: "How rare is it for both Budew to be Prized?", body: "In Game 2 both of his Budew were in the Prizes, and he still won. With two copies, how often does that happen?" }
    ],
    "brent-no-poffin": [
      { head: "Four Poffin and none in his opening hand: how unusual?", body: "Brent opened Game 2 of Round 3 without one. Run it to see how often a kept seven misses Poffin on this list." },
      { head: "Brent’s list against Andrew’s", body: "Both lists run four Poffin. Switch the deck to Andrew’s, then the card to Ultra Ball, to compare their opening sevens." }
    ]
  };
  // entry: {kind: "story", story, step}. h: {run(entry), mine(entry), next(entry)}.
  function card(entry, h) {
    var s = story(entry.story), li = el("li", "entry story-card"); li.dataset.id = entry.id;
    if (!s) { li.appendChild(el("p", "note", "This moment is not in the story data any more.")); return li; }
    var step = s.steps[entry.step] || s.steps[0], mo = step.moment, copy = (COPY[s.id] || [])[entry.step] || {};
    var art = el("article", "story"); art.setAttribute("aria-labelledby", "story-h-" + entry.id);
    art.appendChild(el("p", "story-kicker", mo.kicker));
    var hd = el("h3", null, copy.head || (s.steps.length > 1 && entry.step > 0 ? step.label : s.title)); hd.id = "story-h-" + entry.id; art.appendChild(hd);
    art.appendChild(el("p", "story-claim", copy.body || step.prompt));
    var decision = s.id === "andrew-second-budew" && window.UX && window.UX.decisionInto;
    if (decision) window.UX.decisionInto(art, entry, h.saveDecision);
    var row = el("div", "story-actions");
    var run = el("button", "story-run", decision ? "Open as an editable question" : "Run the question"); run.type = "button";
    run.addEventListener("click", function () { h.run(entry); });
    row.appendChild(run);
    var mine = el("button", "story-mine", "Try it on my list"); mine.type = "button";
    mine.addEventListener("click", function () { h.mine(entry); });
    row.appendChild(mine);
    if (s.steps[entry.step + 1]) {
      var nx = el("button", "story-next", "Next: " + (((COPY[s.id] || [])[entry.step + 1] || {}).head || s.steps[entry.step + 1].label)); nx.type = "button";
      nx.addEventListener("click", function () { h.next(entry); });
      row.appendChild(nx);
    }
    art.appendChild(row);
    art.appendChild(el("p", "story-mine-note"));
    var ctx = el("details", "story-context"); ctx.appendChild(el("summary", null, "Match context and sources"));
    mo.paragraphs.forEach(function (p) {
      ctx.appendChild(el("p", "story-p", p.text));
      var ul = el("ul", "src-list"); ul.setAttribute("aria-label", "Sources");
      p.sources.forEach(function (src) { var li2 = el("li"); li2.appendChild(sourceLink(src)); ul.appendChild(li2); });
      ctx.appendChild(ul);
    });
    if (mo.distinction) ctx.appendChild(el("p", "story-p story-distinction", mo.distinction));
    var lists = el("p", "story-lists"); lists.appendChild(document.createTextNode("Lists: "));
    s.decks.forEach(function (id, i) {
      var d = deck(id); if (!d) return;
      if (i) lists.appendChild(document.createTextNode(" · "));
      var a = el("a", "src-plain", d.label); a.href = d.source.url; a.target = "_blank"; a.rel = "noopener noreferrer"; lists.appendChild(a);
    });
    ctx.appendChild(lists);
    art.appendChild(ctx);
    li.appendChild(art);
    return li;
  }

  function heading(id, step) { var c = (COPY[id] || [])[step || 0]; var st = story(id); return (c && c.head) || (st && st.title) || id; }

  window.Stories = {
    heading: heading,
    load: load, deck: deck, story: story, deckIds: deckIds, mentioned: mentioned,
    expand: expand, matchTemplate: matchTemplate, gallery: gallery, card: card,
    ready: function () { return !!lib; }, data: function () { return lib; }
  };
})();
