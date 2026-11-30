// Turn reports use the engine result saved with this answer, including its original printed output.
window.TurnReports = (function () {
  "use strict";
  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text != null) node.textContent = text;
    return node;
  }
  function fraction(text) {
    const [numerator, denominator = "1"] = text.split("/");
    return { n: BigInt(numerator), d: BigInt(denominator) };
  }
  function difference(a, b) {
    return { n: a.n * b.d - b.n * a.d, d: a.d * b.d };
  }
  function percent(q) {
    const abs = q.n < 0n ? -q.n : q.n;
    const rounded = (2n * abs * 10000n + q.d) / (2n * q.d);
    return (rounded / 100n) + "." + String(rounded % 100n).padStart(2, "0");
  }
  const turns = ["", "one", "two", "three", "four", "five", "six"];
  function deadline(r) {
    return (r.kind === "exact" && r.routes ? " by" : " at") + " the end of turn " + (turns[r.horizon] || r.horizon);
  }
  function comparable(a, b) {
    // Setup is always a kept seven, six prizes, zero bonus draws and a quiet opponent.
    return a.kind === b.kind && a.event === b.event && a.seat === b.seat && a.horizon === b.horizon &&
      JSON.stringify(a.effects) === JSON.stringify(b.effects) &&
      JSON.stringify(a.steps) === JSON.stringify(b.steps);
  }
  function changeSubject(a, b, deckLabel) {
    // A printing can change selector matches even if its card name is unchanged.
    const cards = new Map(a.deckCards.map(c => [c.printing || c.id, { name: c.name, delta: -c.count }]));
    b.deckCards.forEach(c => {
      const id = c.printing || c.id;
      const net = cards.get(id) || { name: c.name, delta: 0 };
      net.delta += c.count;
      cards.set(id, net);
    });
    const changes = [...cards.values()].filter(c => c.delta);
    const lost = changes.find(c => c.delta === -1), gained = changes.find(c => c.delta === 1);
    if (changes.length === 2 && lost && gained && lost.name !== gained.name) {
      return "Replacing one " + lost.name.replace(/'/g, "’") + " with one " + gained.name.replace(/'/g, "’");
    }
    return "Switching from " + deckLabel(a.deck) + " to " + deckLabel(b.deck);
  }
  function routeExplanation(a, b) {
    // These built-in pilots put the Lillie attempt between these two sets of first-success routes.
    if (!a.routes || !b.routes || !/^reach_basic(?:_with_pad)?\(/.test(a.pilots[0]) || a.pilots[0] !== b.pilots[0]) return "";
    const left = new Map(a.routes.map(r => [r.label, r.fraction]));
    const right = new Map(b.routes.map(r => [r.label, r.fraction]));
    const labels = [...new Set([...left.keys(), ...right.keys()])];
    const post = label => label.startsWith("post_lillie/");
    const changed = label => left.get(label) !== right.get(label);
    if (labels.some(l => l.startsWith("pre_lillie/")) && labels.some(l => post(l) && changed(l)) &&
        labels.filter(l => !post(l)).every(l => !changed(l))) {
      return "Both lists have the same chance before the pilot tries Lillie’s Determination. The entire difference comes afterward.";
    }
    return "";
  }
  function summaryLine(host, sentence, context, explanation) {
    const section = el("div", "turn-summary");
    section.append(el("p", "turn-headline", sentence), el("p", "turn-context", context));
    if (explanation) section.append(el("p", "turn-explanation", explanation));
    host.append(section);
  }
  function exactPair(host, a, b, deckLabel) {
    const from = fraction(a.fraction), to = fraction(b.fraction), delta = difference(to, from);
    const goal = a.goal + deadline(a), subject = changeSubject(a, b, deckLabel);
    let text;
    if (delta.n === 0n && a.deck === b.deck) text = "Both reports give the same chance of " + goal + " on " + deckLabel(a.deck) + ", " + percent(from) + "%.";
    else if (delta.n === 0n) text = subject + " leaves your chance of " + goal + " unchanged at " + percent(from) + "%.";
    else {
      const rise = delta.n > 0n, points = percent(delta);
      text = subject + (rise ? " raises" : " lowers") + " your chance of " + goal + " from " +
        percent(from) + "% to " + percent(to) + "%, " + (rise ? "a gain" : "a drop") + " of " +
        (points === "0.00" ? "less than 0.01" : points) + " percentage " + (points === "1.00" ? "point." : "points.");
    }
    summaryLine(host, text, "Going " + a.seat + " · exact under this pilot", delta.n ? routeExplanation(a, b) : "");
  }
  function rate(x) { return (x * 100).toFixed(3).replace(/\.?0+$/, "") + "%"; }
  function trialCount(n) { return n.toLocaleString("en-US") + (n === 1 ? " trial" : " trials"); }
  function ratesAtEnd(r) { return r.measures.filter(m => m.turn === r.horizon && m.measure === "at end of turn"); }
  function measured(m, trials) {
    return rate(m.hits / trials) + " (95% Wilson interval " + rate(m.low) + "–" + rate(m.high) + ")";
  }
  function simSummary(host, r, deckLabel) {
    const paired = r.pilots.length > 1;
    const rates = ratesAtEnd(r).map(m => measured(m, r.trials) +
      (paired ? " with " + r.pilots[m.pilotIndex].replace(/_/g, " ") : ""));
    const difference = r.paired.find(p => p.turn === r.horizon && p.measure === "at end of turn");
    const explanation = difference && ("Paired difference (first pilot minus second) " + difference.points +
      " percentage points" + (difference.low === false ? ". Uncertainty is unavailable for one trial." :
        " (95% interval " + difference.low + " to " + difference.high + " points)."));
    summaryLine(host, "On " + deckLabel(r.deck) + ", the estimated chance of " + r.endGoal + deadline(r) +
      " is " + rates.join(" versus ") + ".", "Going " + r.seat + " · estimate from " + trialCount(r.trials), explanation);
  }
  function summaries(host, reports, deckLabel) {
    const groups = [];
    for (const report of reports) {
      const group = report.kind === "exact" && groups.find(g => comparable(g[0], report));
      if (group) group.push(report);
      else groups.push([report]);
    }
    for (const [first, ...others] of groups) {
      if (others.length) {
        others.forEach(other => exactPair(host, first, other, deckLabel));
      } else if (first.kind === "simulation") {
        simSummary(host, first, deckLabel);
      } else {
        summaryLine(host, "On " + deckLabel(first.deck) + ", your chance of " + first.goal + deadline(first) +
          " is " + percent(fraction(first.fraction)) + "%.", "Going " + first.seat + " · exact under this pilot");
      }
    }
  }
  function simulationTable(parent, r, label) {
    const section = el("section", "estimate-report");
    section.append(el("p", "est-h", "Estimate on " + label + " · " + r.trials + (r.trials === 1 ? " trial, seed " : " trials, seed ") + r.seed + " · 95% Wilson intervals"));
    const table = el("table", "est-t"), header = el("tr");
    ["Measure", "Estimate", "Interval"].forEach(t => header.append(el("th", "", t)));
    table.append(header);
    function row(a, b, c) {
      const tr = el("tr");
      tr.append(el("td", "", a), el("td", "mono", b), el("td", "mono", c));
      table.append(tr);
    }
    r.measures.forEach(m => row((r.pilots.length > 1 ? ["A, ", "B, "][m.pilotIndex] : "") + m.measure + " " + m.turn,
      rate(m.hits / r.trials), "[" + rate(m.low) + ", " + rate(m.high) + "]"));
    r.paired.forEach(p => row("A − B, " + p.measure + " " + p.turn, p.points + " points",
      p.low === false ? "Unavailable for one trial" : "[" + p.low + ", " + p.high + "] points"));
    section.append(table);
    parent.append(section);
  }
  const coverageLabels = {
    used: "Modeled · pilot attempts it when applicable",
    unused: "Modeled · pilot leaves it unused",
    unsupported: "Effect outside this model"
  };
  function coverageInto(parent, coverage) {
    coverage.forEach(run => {
      const section = el("section", "setup-coverage"), list = el("ul");
      section.append(el("h4", "", "Setup coverage · " + run.pilot));
      run.cards.forEach(c => {
        const li = el("li", "", c.name + " ×" + c.copies + " · " + coverageLabels[c.status]);
        li.dataset.status = c.status;
        list.append(li);
      });
      section.append(list);
      // simulate_compare's printed report expands only the first pilot.
      if (run.steps && run.steps.length) section.append(el("pre", "", run.steps.join("\n")));
      parent.append(section);
    });
  }
  function fullReport(host) {
    const d = el("details", "full-report");
    d.append(el("summary", "", "Full report"));
    host.append(d);
    return d;
  }
  function originalInto(section, text) {
    // Style the original headers in place. Even copied as plain text the full
    // record retains its wording, indentation, fractions and reported precision.
    const block = el("pre", "report-original"), lines = text.trimEnd().split("\n");
    lines.forEach((line, i) => {
      if (i) block.append("\n");
      const match = /^(Question|Hand|Opponent|Scenario [^:]+|Pilot [^:]+|Excluded[^:]*|Result|Disjoint first-success routes[^:]*|Engine|Trials|Two measures per turn|Compared pilots[^:]*):/u.exec(line);
      if (match) block.append(el("b", "report-field", match[0]), line.slice(match[0].length));
      else block.append(line);
    });
    section.append(block);
  }
  function render(result, deckLabel) {
    const reports = result.turnReports || [], text = result.output || "";
    const host = el("section", "turn-answer");
    if (!reports.length) {
      // Older transcripts have only the original engine text. Keep it available verbatim.
      if (!/^(?:Question: P\(.*\) by the end of own turn |ESTIMATE \(seeded simulation)/m.test(text)) return null;
      host.append(el("p", "turn-headline", "Saved turn report"));
      const detail = fullReport(host);
      originalInto(detail, text);
      coverageInto(detail, result.setupCoverage || []);
      return { host, rest: "" };
    }
    summaries(host, reports, deckLabel);
    const detail = fullReport(host), decks = new Map();
    const grid = el("div", "report-decks");
    detail.append(grid);
    const encoded = new TextEncoder().encode(text), decoder = new TextDecoder();
    const slice = (a, b) => decoder.decode(encoded.subarray(a, b));
    let end = 0, rest = "", coverageIndex = 0;
    for (const r of reports) {
      rest += slice(end, r.startByte);
      let section = decks.get(r.deck);
      if (!section) {
        section = el("section", "report-deck");
        section.append(el("h3", "", deckLabel(r.deck)));
        decks.set(r.deck, section);
        grid.append(section);
      }
      if (r.kind === "exact") {
        const p = el("p", "report-fraction");
        p.append(el("strong", "", percent(fraction(r.fraction)) + "%"), el("span", "", "Exact fraction " + r.fraction));
        section.append(p);
      } else {
        simulationTable(section, r, deckLabel(r.deck));
        coverageInto(section, result.setupCoverage.slice(coverageIndex, coverageIndex + r.pilots.length));
        coverageIndex += r.pilots.length;
      }
      originalInto(section, slice(r.startByte, r.endByte));
      end = r.endByte;
    }
    return { host, rest: rest + slice(end) };
  }
  return { render };
})();
