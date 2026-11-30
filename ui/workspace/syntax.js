/* Presentation lexer for the DSL in src/parse.rkt. Argument roles keep names
 * such as a deck called "basic" plain even where basic is also a keyword.
 * The evaluator still owns parsing, arity checks, and all error reporting. */
(function () {
  "use strict";

  // Signatures list the syntax allowed in each argument. A trailing * repeats
  // the last role. A blank role denotes a name, a number, or another uncolored value.
  // Sources: src/repl.rkt, expr.rkt, engine-goals.rkt, pilot.rkt, discover.rkt.
  var forms = {
    goal: {
      basic: [], card: [], in_deck: [], legal: [], printings: [], catalog_info: [],
      draft: [], import: [], paste: [], describe: [], coverage: [], copy: [], finalize: [],
      add: ["", "", "printing"], remove: ["", "", "printing"], partial: ["", "constraint*"],
      count: ["", "filter"], prob: ["", "observation", "event"],
      report: ["", "", "event"], simulate: ["", "", "event"], simulate_compare: ["", "", "event"],
      scenario: ["", "scenario*"], pilot: ["", "pilot*"], procedure: ["", "step*"],
      eval: ["", "expression"], metric: ["", "expression"], value: [],
      policy: ["", "policy*"], check: [], passes: [], compare: [], discover: ["", "discovery*"]
    },
    observation: { draw: [], prizes: ["event"] },
    event: {
      in_hand: ["filter"], in_prizes: ["filter"], in_play: ["filter"], at_least: ["", "filter"],
      at_most: ["", "filter"], exactly: ["", "filter"],
      and: ["event*"], or: ["event*"], not: ["event"]
    },
    filter: {
      type: [], hp_at_most: [], pre: [], and: ["filter*"], or: ["filter*"], not: ["filter"]
    },
    expression: {
      count: ["filter"], distinct: ["filter"], prob: ["observation", "event"], value: [],
      compatible_energy: [], attack_cost: [], all: ["", "filter", "expression"],
      some: ["", "filter", "expression"], and: ["expression*"], or: ["expression*"], not: ["expression"]
    },
    constraint: { size: [], basics: [], exactly: [] },
    printing: { printing: [] },
    policy: { clause: ["", "expression"] },
    discovery: { core: [], candidate: [], fill: [], baseline: [], top: [], objective: ["objective"] },
    objective: { opening: ["", "event"] },
    scenario: { seat: ["seat"], through: ["horizon"], effects: ["effect*"], opponent: ["opponent"], bonus_draws: [] },
    horizon: { own_turn: [] },
    pilot: { setup: ["setup*"], turn: ["", "step*"] },
    setup: { active: ["preference", "fallback"], bench: ["bench"] },
    preference: { prefer: ["filter*"] },
    fallback: { otherwise: ["active"] },
    step: { when: ["event", "step*"], unless: ["event", "step*"], phase: [], try: ["action"] },
    action: { bench_from_hand: ["filter"], poffin: ["preference", "limit"], pad: ["preference"], ultra_ball: ["ultra*"], evolve: [], recon: ["preference"] },
    ultra: { discard: ["preference"], search: ["search"] },
    search: { prefer: ["filter*"] },
    limit: { limit: [] }
  };
  var atoms = {
    goal: "catalog_info end halt", // end and halt are REPL line commands in examples.
    observation: "raw_seven kept_seven prizes",
    filter: "pokemon trainer energy basic stage1 stage2 supporter item stadium basic_energy special_energy rulebox",
    expression: "true false",
    event: "true false",
    seat: "first second",
    opponent: "quiet",
    effect: "bench_from_hand poffin pad ultra_ball lillie evolve recon",
    search: "none",
    active: "first_basic none",
    bench: "none",
    step: "finish",
    action: "lillie"
  };
  Object.keys(atoms).forEach(function (role) { atoms[role] = new Set(atoms[role].split(" ")); });

  function signature(role, name) {
    var table = forms[role];
    if (table && Object.prototype.hasOwnProperty.call(table, name)) return table[name];
    // A deck-discovery objective can also be any ordinary deck expression.
    if (role === "objective") return signature("expression", name);
  }

  function argument(slots, index) {
    var last = slots[slots.length - 1];
    return last && last.endsWith("*") && index >= slots.length - 1
      ? last.slice(0, -1)
      : slots[index] || "";
  }

  function ranges(source) {
    // Keep unfinished quotes opaque and ignore comments when locating parentheses.
    var tokens = Array.from(source.matchAll(/%[^\n]*|'[^']*(?:'|$)|[A-Za-z_][A-Za-z0-9_]*|[0-9]+|\S/g))
      .filter(function (token) { return token[0][0] !== "%"; });
    var stack = [], result = [], root = { slots: ["goal*"], index: 0 };
    var opened = new Map();
    tokens.forEach(function (token, i) {
      if (token[0] === "(") stack.push({ open: i, count: 1 });
      else if (stack.length && token[0] === ",") stack[stack.length - 1].count++;
      else if (stack.length && token[0] === ")") {
        var frame = stack.pop();
        opened.set(frame.open, frame.count);
      }
    });
    stack = [root];
    var nextSlots = null;
    tokens.forEach(function (token, i) {
      var word = token[0], next = tokens[i + 1] && tokens[i + 1][0];
      var frame = stack[stack.length - 1], role = argument(frame.slots, frame.index);
      if (word === "(") {
        stack.push({ slots: nextSlots || [role], index: 0 });
        nextSlots = null;
      } else if (word === ")") {
        if (stack.length > 1) stack.pop();
      } else if (word === ",") {
        frame.index++;
      } else if (word === ".") {
        stack = [root]; root.index = 0;
      } else if (/^[a-z']/.test(word)) {
        var quoted = word[0] === "'";
        var name = quoted ? word.slice(1, -1) : word;
        var slots = signature(role, name);
        if (next === "(") {
          nextSlots = slots || [];
          // The five-argument prob takes a scenario name in place of an observation.
          if (role === "goal" && name === "prob" && opened.get(i + 1) === 5) nextSlots = ["", "", "event"];
        }
        var keyword = next === "(" ? slots : (atoms[role] && atoms[role].has(name)) || (!next && slots);
        if (keyword && !quoted) result.push([token.index, token.index + word.length]);
      }
    });
    return result;
  }

  function append(parent, source, highlights = ranges(source), start = 0, end = source.length) {
    var cursor = start;
    for (var i = 0; i < highlights.length; i++) {
      var range = highlights[i];
      if (range[1] <= start) continue;
      if (range[0] >= end) break;
      var left = Math.max(start, range[0]), right = Math.min(end, range[1]);
      if (cursor < left) parent.append(source.slice(cursor, left));
      var span = document.createElement("span");
      span.className = "dsl-keyword";
      span.textContent = source.slice(left, right);
      parent.appendChild(span);
      cursor = right;
    }
    if (cursor < end) parent.append(source.slice(cursor, end));
  }

  window.PDLSyntax = { ranges: ranges, append: append };
})();
