/* Query stage: one renderer for every description the engine's explainer returns.
 *
 * A description is {query, terms[], sentence[]} (see src/explain.rkt). Every term has an id,
 * a source span, a role (colour), an English phrase and its typed edits. This file knows no
 * query form: it lays out three rows with real DOM (the query, the phrases in query order,
 * the sentence), measures the rendered characters, and animates copies of those characters
 * between the measured positions (the v5 choreography). At rest only terms with real edits
 * keep a highlight and an arrow; hovering or focusing one opens its local choices.
 */
(function () {
  "use strict";
  var SVGNS = "http://www.w3.org/2000/svg";
  function clamp(x) { return Math.min(1, Math.max(0, x)); }
  function mix(a, b, t) { return a + (b - a) * t; }
  function smooth(u) { u = clamp(u); return u * u * (3 - 2 * u); }
  function ease(kind, u) {
    u = clamp(u);
    if (kind === "none") return u;
    var p = kind === "p1" ? 2 : 3;   // power1.inOut, power2.inOut (as sampled by the v5 scene)
    return u < .5 ? Math.pow(2 * u, p) / 2 : 1 - Math.pow(2 * (1 - u), p) / 2;
  }
  function tween(tw, t) { return tw ? ease(tw[2], (t - tw[0]) / tw[1]) : 0; }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function cap(s) { return s ? s.charAt(0).toUpperCase() + s.slice(1) : s; }
  function editable(T) { return T.edits && T.edits.length > 0; }

  /* ---------- character geometry ---------- */
  // One box per character of root's text (null for whitespace), relative to the stage.
  function charBoxes(root, base) {
    var out = [], walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT), node, r = document.createRange();
    while ((node = walker.nextNode())) {
      var s = node.data, keyword = node.parentElement.classList.contains("dsl-keyword");
      for (var i = 0; i < s.length; i++) {
        if (/\s/.test(s[i])) { out.push(null); continue; }
        r.setStart(node, i); r.setEnd(node, i + 1);
        var rs = r.getClientRects(), b = null;
        for (var k = 0; k < rs.length; k++) if (rs[k].width > 0) { b = rs[k]; break; }
        if (!b) b = r.getBoundingClientRect();
        out.push({ x: b.left - base.left, y: b.top - base.top, w: b.width, h: b.height, ch: s[i], keyword: keyword });
      }
    }
    return out;
  }
  function firstBox(bs) { for (var i = 0; i < bs.length; i++) if (bs[i]) return bs[i]; return { x: 0, y: 0, w: 0, h: 0 }; }
  function lastBox(bs) { for (var i = bs.length - 1; i >= 0; i--) if (bs[i]) return bs[i]; return firstBox(bs); }
  function rel(r, base) { return { x: r.left - base.left, y: r.top - base.top, w: r.width, h: r.height, r: r.right - base.left, b: r.bottom - base.top }; }
  function firstRect(e, base) { var rs = e.getClientRects(); return rel(rs.length ? rs[0] : e.getBoundingClientRect(), base); }

  // longest common subsequence pairs, case-insensitive (the v5 matcher)
  function lcsPairs(s, t) {
    var a = s.toLowerCase(), b = t.toLowerCase(), dp = [], i, j;
    for (i = 0; i <= a.length; i++) { dp.push(new Array(b.length + 1).fill(0)); }
    for (i = a.length - 1; i >= 0; i--) for (j = b.length - 1; j >= 0; j--)
      dp[i][j] = a[i] === b[j] ? 1 + dp[i + 1][j + 1] : Math.max(dp[i + 1][j], dp[i][j + 1]);
    var res = []; i = 0; j = 0;
    while (i < a.length && j < b.length) {
      if (a[i] === b[j]) { if (!/\s/.test(a[i])) res.push([i, j]); i++; j++; }
      else if (dp[i + 1][j] >= dp[i][j + 1]) i++; else j++;
    }
    return res;
  }

  function arrowD(ax, ay, bx, by) {
    var d = by - ay;
    return "M" + ax + " " + ay + " C" + ax + " " + (ay + d * .43) + " " + bx + " " + (ay + d * .61) + " " + bx + " " + (by - 3) +
           " M" + (bx - 3.7) + " " + (by - 7) + " L" + bx + " " + by + " L" + (bx + 3.7) + " " + (by - 7);
  }

  /* ---------- the v5 schedule, from the number of terms ---------- */
  function schedule(terms, glueCount) {
    var n = terms.length, f = n > 5 ? Math.max(.45, 5 / n) : 1, next = .30, settled = 0;
    terms.forEach(function (T) {
      var anchor = T.mode === "anchor";
      var start = next, drop = start + .43 * f;
      var travel = (anchor ? .70 : .85) * f, morph = (anchor ? .64 : .82) * f;
      var morphStart = anchor ? drop + travel + .06 * f : drop + .24 * f;
      T.tl = { wipe: [start, .34 * f, "p1"], travel: [drop, travel, "p2"], change: [morphStart, morph, "none"] };
      settled = morphStart + morph;
      next = settled + .27 * f;
    });
    // hold the meanings in query order, then move them into sentence order
    var reorder = settled + 1.20, stagger = Math.min(.05, .4 / Math.max(1, n - 1)), lastJoin = reorder;
    terms.forEach(function (T, i) { T.tl.join = [reorder + stagger * i, 1.09, "p2"]; lastJoin = reorder + stagger * i + 1.09; });
    var sentenceReady = Math.max(reorder + 1.46, lastJoin + .05);
    var cleanup = [sentenceReady + .48, .84, "p1"];
    return {
      glue: [reorder + .50, .96, "none"], glueStagger: Math.min(.065, .42 / Math.max(1, glueCount - 1)),
      sentenceReady: sentenceReady, cleanup: cleanup, total: cleanup[0] + cleanup[1], middleReady: settled, reorder: reorder
    };
  }

  /* ---------- local edit (shown at once; the engine's reply replaces it) ---------- */
  function applyEditLocally(desc, termId, slot, option) {
    var d = JSON.parse(JSON.stringify(desc));
    var T = d.terms.filter(function (x) { return x.id === termId; })[0];
    if (!T) return d;
    var e = T.edits[slot], s = e.start, en = e.end, delta = option.text.length - (en - s);
    d.query = d.query.slice(0, s) + option.text + d.query.slice(en);
    d.terms.forEach(function (x) {
      if (x.start >= en) { x.start += delta; x.end += delta; } else if (x.start <= s && x.end >= en) x.end += delta;
      x.text = d.query.slice(x.start, x.end);
      x.edits.forEach(function (ed) {
        if (ed.start >= en) { ed.start += delta; ed.end += delta; } else if (ed.start <= s && ed.end >= en) ed.end += delta;
      });
    });
    e.options.forEach(function (o) { o.current = o.text === option.text; });
    if (option.phrase) T.phrase = option.phrase;
    d.terms.forEach(function (x) { if (x.role === "result") x.pending = true; });
    return d;
  }

  /* ---------- stage ---------- */
  function create(host, desc, opts) {
    opts = opts || {};
    var reduced = opts.reduced || function () { return false; };
    var root = el("div", "xq"), src = el("div", "xq-src"), code = el("code", "xq-code");
    var mid = el("div", "xq-mid"), en = el("p", "xq-en"), actors = el("div", "xq-actors");
    var svg = document.createElementNS(SVGNS, "svg"), menu = el("div", "xq-menu"), menuLine = el("div", "xq-menu-line");
    svg.setAttribute("class", "xq-arrows"); svg.setAttribute("aria-hidden", "true");
    mid.setAttribute("aria-hidden", "true"); actors.setAttribute("aria-hidden", "true");
    menu.setAttribute("role", "listbox"); menu.hidden = true; menuLine.hidden = true;
    var pre = el("span", "xq-pre", "?-"); pre.setAttribute("aria-hidden", "true");
    src.appendChild(pre); src.appendChild(code);
    var aside = opts.aside;
    if (aside) src.appendChild(aside);
    root.appendChild(svg); root.appendChild(src); root.appendChild(mid); root.appendChild(en);
    root.appendChild(actors); root.appendChild(menuLine); root.appendChild(menu);
    host.appendChild(root);

    var D = null, terms = [], byId = {}, glue = [], arrows = {}, raf = 0, phase = "rest", geo = null, plan = null, t0 = 0;
    var onComplete = null;
    function complete() {
      var done = onComplete;
      onComplete = null;
      if (done) done();
    }
    var uid = "xq" + Math.random().toString(36).slice(2, 8);

    /* ----- DOM for a description ----- */
    function build(d) {
      D = d; terms = d.terms.map(function (t) { return Object.assign({}, t); }).sort(function (a, b) { return a.start - b.start; }); byId = {};
      terms.forEach(function (T) { byId[T.id] = T; });
      // source row
      code.textContent = "";
      var pos = 0, q = d.query, highlights = PDLSyntax.ranges(q);
      function append(parent, start, end) { PDLSyntax.append(parent, q, highlights, start, end); }
      function plain(start, end) {
        var span = el("span", "xq-plain"); append(span, start, end); code.appendChild(span);
      }
      terms.forEach(function (T) {
        if (T.start > pos) plain(pos, T.start);
        var outer = el("span", "t r-" + T.role), inner = el("span", "ti");
        outer.dataset.id = T.id; T.srcEl = outer; T.srcInner = inner;
        var cuts = [];
        (T.edits || []).forEach(function (e, i) { cuts.push([e.start, e.end, i]); });
        cuts.sort(function (a, b) { return a[0] - b[0]; });
        var p = T.start;
        cuts.forEach(function (c) {
          if (c[0] < p) return;
          if (c[0] > p) append(inner, p, c[0]);
          var sl = el("span", "slot"); append(sl, c[0], c[1]);
          sl.dataset.slot = c[2]; inner.appendChild(sl); p = c[1];
        });
        if (p < T.end) append(inner, p, T.end);
        outer.appendChild(inner);
        if (editable(T)) {
          outer.classList.add("edt");
          outer.tabIndex = 0;
          outer.setAttribute("role", "button");
          outer.setAttribute("aria-haspopup", "listbox");
          outer.setAttribute("aria-expanded", "false");
          outer.setAttribute("aria-label", T.text + ": " + T.phrase + ". Change " + T.edits.map(function (e) { return e.label.toLowerCase(); }).join(" or "));
        }
        code.appendChild(outer);
        pos = T.end;
      });
      if (pos < q.length) plain(pos, q.length);
      // phrases in query order
      mid.textContent = "";
      terms.forEach(function (T) {
        var m = el("span", "mp r-" + T.role, T.phrase); m.dataset.id = T.id; T.midEl = m; mid.appendChild(m);
        T.mode = T.text.length >= 2 && T.phrase.indexOf(T.text) >= 0 ? "anchor" : "lcs";
      });
      // the sentence
      en.textContent = ""; glue = [];
      d.sentence.forEach(function (p) {
        if (p.ref) {
          var T = byId[p.ref]; if (!T) return;
          T.finalText = p.cap ? cap(T.phrase) : T.phrase;
          var s = el("span", "ph r-" + T.role, T.finalText); s.dataset.id = T.id; T.phEl = s;
          if (T.pending) s.classList.add("pending");
          if (editable(T)) s.classList.add("edt");
          en.appendChild(s);
        } else {
          var g = el("span", "gl", p.t); glue.push(g); en.appendChild(g);
        }
      });
      // arrows
      svg.textContent = ""; arrows = {};
      terms.forEach(function (T) {
        var path = document.createElementNS(SVGNS, "path");
        path.setAttribute("class", "r-" + T.role); path.dataset.id = T.id; svg.appendChild(path); arrows[T.id] = path;
      });
      wireHot();
    }
    // Pointing at a Prolog term lights its phrase in the sentence, and the other way round: this is the mapping when
    // the arrows are off (Animate explanations off). Touch has no hover, so it does nothing there.
    function wireHot() {
      terms.forEach(function (T) {
        [T.srcEl, T.phEl].forEach(function (n) {
          if (!n) return;
          n.addEventListener("pointerenter", function (e) { if (e.pointerType !== "touch") setHot(T, true); });
          n.addEventListener("pointerleave", function () { if (openT !== T) setHot(T, false); });
        });
      });
    }

    /* ----- layout of the query-order row: each meaning under its term, never overlapping ----- */
    function placeMiddle() {
      if (root.classList.contains("xq-static")) return;   // no intermediate row without animation
      var base = root.getBoundingClientRect(), width = root.clientWidth, gap = 22, items = [];
      mid.classList.remove("flow");
      terms.forEach(function (T) { T.midEl.style.left = "0px"; T.midEl.style.top = "0px"; });
      terms.forEach(function (T) {
        var s = firstRect(T.srcEl, base), w = T.midEl.getBoundingClientRect().width;
        items.push({ T: T, w: w, x: s.x + s.w / 2 - w / 2 });
      });
      var total = items.reduce(function (a, it) { return a + it.w + gap; }, -gap);
      if (total > width) { mid.classList.add("flow"); terms.forEach(function (T) { T.midEl.style.left = ""; T.midEl.style.top = ""; }); return; }
      var x = 0;
      items.forEach(function (it) { it.x = Math.max(it.x, x, 0); x = it.x + it.w + gap; });
      var over = items.length ? items[items.length - 1].x + items[items.length - 1].w - width : 0;
      if (over > 0) {   // push back from the right edge, keeping the gaps
        var lim = width;
        for (var i = items.length - 1; i >= 0; i--) { items[i].x = Math.min(items[i].x, lim - items[i].w); lim = items[i].x - gap; }
      }
      items.forEach(function (it) { it.T.midEl.style.left = it.x + "px"; });
    }

    /* ----- measurement (after fonts, on resize, after edits) ----- */
    function measure() {
      placeMiddle();
      var base = root.getBoundingClientRect();
      var codeSize = parseFloat(getComputedStyle(code).fontSize), proseSize = parseFloat(getComputedStyle(en).fontSize);
      var hidden = en.classList.contains("hide-ph");
      geo = { ratio: proseSize / codeSize };
      terms.forEach(function (T) {
        T.src = charBoxes(T.srcInner, base);
        T.mid = charBoxes(T.midEl, base);
        T.fin = charBoxes(T.phEl, base);
        var s0 = firstBox(T.src), s1 = lastBox(T.src), m0 = firstBox(T.mid), m1 = lastBox(T.mid);
        T.srcO = { x: s0.x, y: s0.y }; T.srcW = s1.x + s1.w - s0.x; T.srcH = s0.h;
        T.midO = { x: m0.x, y: m0.y }; T.midW = m1.x + m1.w - m0.x; T.proseH = m0.h;
        T.srcR = firstRect(T.srcEl, base);
        var fr = firstRect(T.phEl, base);
        T.tipFin = { x: fr.x + fr.w / 2, y: fr.y - 3 };
        T.arrowFrom = { x: T.srcR.x + T.srcR.w * .52, y: T.srcR.b + 3 };
        if (T.mode === "anchor") {
          T.ai = T.phrase.indexOf(T.text);
          var a0 = T.mid[T.ai] || m0, a1 = T.mid[T.ai + T.text.length - 1] || m1;
          T.anchorW = a1.x + a1.w - a0.x; T.anchorO = { x: a0.x, y: a0.y };
        } else {
          T.pairs = lcsPairs(T.text, T.phrase);
        }
      });
      void hidden;
    }

    /* ----- glyph actors ----- */
    function glyph(ch, cls, role, box) {
      var g = el("span", "g " + cls + " r-" + role, ch);
      if (box.keyword) g.classList.add("dsl-keyword");
      g.style.lineHeight = box.h + "px";
      actors.appendChild(g);
      return g;
    }
    function put(g, x, y, sx, sy, a) {
      g.style.transform = "translate(" + x.toFixed(2) + "px," + y.toFixed(2) + "px)" + (sx !== 1 || sy !== 1 ? " scale(" + sx.toFixed(4) + "," + sy.toFixed(4) + ")" : "");
      g.style.opacity = a <= .002 ? 0 : a.toFixed(3);
    }
    function makeActors() {
      actors.textContent = "";
      terms.forEach(function (T) {
        T.oldG = T.text.split("").map(function (ch, i) { return T.src[i] ? glyph(ch, "code", T.role, T.src[i]) : null; });
        T.newG = T.phrase.split("").map(function (ch, i) { return T.mid[i] ? glyph(ch, "prose", T.role, T.mid[i]) : null; });
        T.pairedOld = {}; T.pairedNew = {};
        (T.pairs || []).forEach(function (p) { T.pairedOld[p[0]] = p[1]; T.pairedNew[p[1]] = p[0]; });
      });
    }

    function drawTerm(T, i, t) {
      var k = tween(T.tl.travel, t), z = tween(T.tl.change, t), j = tween(T.tl.join, t);
      var A = clamp(k * 12), ratio = geo.ratio;
      var bx = mix(T.srcO.x, T.midO.x, k), by = mix(T.srcO.y, T.midO.y, k);
      var len = T.phrase.length, tip;
      function fin(l, x, y) { var f = T.fin[l]; return f ? [mix(x, f.x, j), mix(y, f.y, j)] : [x, y]; }
      if (T.mode === "anchor") {
        var sx = T.anchorW ? T.srcW / T.anchorW : 1, sy = T.srcH && T.proseH ? T.srcH / T.proseH : 1 / ratio;
        var a0 = T.mid[T.ai] || firstBox(T.mid);
        T.newG.forEach(function (g, l) {
          if (!g) return;
          var m = T.mid[l], x, y, a, gx = 1, gy = 1;
          if (l >= T.ai && l < T.ai + T.text.length) {
            x = mix(T.srcO.x + (m.x - a0.x) * sx, m.x, k); y = mix(T.srcO.y + (m.y - a0.y), m.y, k);
            gx = mix(sx, 1, k); gy = mix(sy, 1, k); a = A;
          } else if (l < T.ai) {
            var left = smooth(z / .69); x = m.x + 3.5 * (1 - left); y = m.y; a = left;
          } else {
            var s = l - T.ai - T.text.length, b = smooth((z - .072 * s) / .55); x = m.x - 2 * (1 - b); y = m.y; a = b;
          }
          var p = fin(l, x, y); put(g, p[0], p[1], gx, gy, k > 0 ? a : 0);
        });
        T.oldG.forEach(function (g) { if (g) put(g, 0, 0, 1, 1, 0); });
        var anchorC = mix(T.srcO.x + T.srcW / 2, T.anchorO.x + T.anchorW / 2, k);
        tip = { x: anchorC + (T.midO.x + T.midW / 2 - (T.anchorO.x + T.anchorW / 2)) * z, y: by - 3 };
      } else {
        T.oldG.forEach(function (g, i2) {
          if (!g) return;
          var o = T.src[i2], ox = o.x - T.srcO.x, oy = o.y - T.srcO.y, l = T.pairedOld[i2];
          if (l != null && T.mid[l]) {
            var n = T.mid[l], x = bx + mix(ox, n.x - T.midO.x, z), y = by + mix(oy, n.y - T.midO.y, z);
            var p = fin(l, x, y);
            put(g, p[0], p[1], mix(1, ratio, z), mix(1, ratio, z), k > 0 ? A * (1 - z) : 0);
            var ng = T.newG[l]; if (ng) put(ng, p[0], p[1], 1, 1, k > 0 ? A * z : 0);
          } else {
            put(g, bx + ox, by + oy, mix(1, ratio, z), mix(1, ratio, z), k > 0 ? A * (1 - clamp(z * 2.65)) : 0);
          }
        });
        T.newG.forEach(function (g, l) {
          if (!g || T.pairedNew[l] != null) return;
          var n = T.mid[l], a = clamp((z - .09 - l / len * .58) * 3.7);
          var p = fin(l, bx + (n.x - T.midO.x), by + (n.y - T.midO.y) + 2 * (1 - a));
          put(g, p[0], p[1], 1, 1, k > 0 ? A * a : 0);
        });
        tip = { x: bx + mix(T.srcW, T.midW, z) / 2, y: by - 3 };
      }
      tip = { x: mix(tip.x, T.tipFin.x, j), y: mix(tip.y, T.tipFin.y, j) };
      var alpha = clamp(k * 6) * (.61 - .17 * j);
      if (!editable(T)) alpha *= 1 - j;
      var path = arrows[T.id];
      if (k > 0 && tip.y > T.arrowFrom.y + 8 && alpha > .002) { path.setAttribute("d", arrowD(T.arrowFrom.x, T.arrowFrom.y, tip.x, tip.y)); path.style.opacity = alpha; }
      else { path.removeAttribute("d"); }
      // source highlight: wipes in left to right, temporary ones clear right to left
      var w = tween(T.tl.wipe, t) * (editable(T) ? 1 : 1 - tween(plan.cleanup, t));
      T.srcEl.style.setProperty("--w", w.toFixed(4));
      T.srcEl.style.setProperty("--boost", k > 0 && z < 1 ? ".055" : "0");
    }

    function frame(t) {
      terms.forEach(function (T, i) { drawTerm(T, i, t); });
      var g = tween(plan.glue, t);
      glue.forEach(function (s, i) {
        var p = clamp((g - i * plan.glueStagger) / .58);
        s.style.clipPath = "inset(-0.3em " + ((1 - p) * 100).toFixed(2) + "% -0.4em -1px)";
        s.style.opacity = Math.min(1, p * 2);
      });
      var ready = t >= plan.sentenceReady;
      en.classList.toggle("hide-ph", !ready);
      actors.style.visibility = ready ? "hidden" : "";
      var c = tween(plan.cleanup, t);
      terms.forEach(function (T) { T.phEl.style.setProperty("--w", editable(T) ? "1" : (1 - c).toFixed(4)); });
      if (ready && !root.dataset.ready) { root.dataset.ready = "1"; if (opts.onSentenceReady) opts.onSentenceReady(); }
    }

    function loop(now) {
      var t = (now - t0) / 1000;
      if (t >= plan.total) { rest(true); return; }
      frame(t);
      raf = requestAnimationFrame(loop);
    }

    function playIntro(done) {
      settle();
      onComplete = done;
      if (reduced()) { rest(); if (opts.onSentenceReady) opts.onSentenceReady(); return; }
      phase = "intro"; root.classList.add("intro"); delete root.dataset.ready;
      // The intermediate row is only in the layout while it is being played through.
      clearTimeout(collapseT); mid.style.cssText = ""; root.classList.remove("xq-static", "xq-collapsing");
      measure();
      plan = schedule(terms, glue.length);
      makeActors();
      frame(0);
      t0 = performance.now();
      raf = requestAnimationFrame(loop);
    }

    /* ----- rest ----- */
    function restArrows() {
      var base = root.getBoundingClientRect();
      terms.forEach(function (T) {
        var path = arrows[T.id];
        if (!editable(T)) { path.removeAttribute("d"); return; }
        var s = firstRect(T.srcEl, base), f = firstRect(T.phEl, base);
        var ax = s.x + s.w * .52, ay = s.b + 3, bx = f.x + f.w / 2, by = f.y - 3;
        if (by < ay + 8) { path.removeAttribute("d"); return; }
        path.setAttribute("d", arrowD(ax, ay, bx, by)); path.style.opacity = "";
      });
    }
    var collapseT = 0;
    function collapseMid(smooth) {
      if (root.classList.contains("xq-static")) return;
      var h = mid.offsetHeight;
      if (!smooth || h < 2) { clearTimeout(collapseT); mid.style.cssText = ""; root.classList.remove("xq-collapsing"); root.classList.add("xq-static"); return; }
      // the sentence has just appeared: close the empty row under it instead of jumping
      root.classList.add("xq-collapsing");
      mid.style.height = h + "px"; mid.style.overflow = "hidden";
      mid.style.transition = "height .32s cubic-bezier(.2,.8,.2,1), margin-top .32s cubic-bezier(.2,.8,.2,1)";
      void mid.offsetHeight; mid.style.height = "0px"; mid.style.marginTop = "0px";
      clearTimeout(collapseT);
      collapseT = setTimeout(function () { mid.style.cssText = ""; root.classList.add("xq-static"); root.classList.remove("xq-collapsing"); relayout(); complete(); }, 360);
    }
    function rest(animateCollapse) {
      cancelAnimationFrame(raf); phase = "rest";
      // At rest the intermediate row is never in the layout: it only exists to play the intro through. Leaving it
      // reserved made a settled answer keep a hidden row (335 px for a long query) between the code and the sentence.
      var wasIntro = root.classList.contains("intro");
      root.classList.remove("intro", "flipping"); en.classList.remove("hide-ph");
      collapseMid(animateCollapse && wasIntro && !reduced());
      actors.textContent = ""; actors.style.visibility = "";
      glue.forEach(function (s) { s.style.clipPath = ""; s.style.opacity = ""; });
      terms.forEach(function (T) {
        T.srcEl.style.setProperty("--w", editable(T) ? "1" : "0");
        T.srcEl.style.setProperty("--boost", "0");
        T.phEl.style.setProperty("--w", editable(T) ? "1" : "0");
      });
      root.dataset.ready = "1";
      placeMiddle();
      restArrows();
      if (!root.classList.contains("xq-collapsing")) complete();
      // A story can finish animating under a stationary pointer. Its earlier hover
      // happened during the intro, when the menu could not yet open.
      if (wasIntro && window.matchMedia("(hover: hover)").matches) {
        var hovered = code.querySelector(".t.edt:hover");
        // only a pointer that moved onto the term during the intro counts: an answer that appears under a resting pointer does not
        if (hovered && hoverIntent && hoverIntent.id === hovered.dataset.id) offerAfterHover(byId[hovered.dataset.id]);
      }
    }

    /* ----- edits: move what stayed, hand off what changed ----- */
    function snapshot() {
      var base = root.getBoundingClientRect(), snap = { terms: {}, glue: [], plain: [] };
      terms.forEach(function (T) {
        snap.terms[T.id] = {
          role: editable(T) ? T.role : "plain", ed: editable(T), text: T.text, fin: T.finalText, pending: !!T.pending,
          src: charBoxes(T.srcInner, base), ph: charBoxes(T.phEl, base),
          srcR: firstRect(T.srcEl, base), phR: firstRect(T.phEl, base)
        };
      });
      glue.forEach(function (g) { snap.glue.push({ text: g.textContent, boxes: charBoxes(g, base) }); });
      code.querySelectorAll(".xq-plain").forEach(function (p) { snap.plain.push({ text: p.textContent, boxes: charBoxes(p, base) }); });
      return snap;
    }
    // characters that stayed (common prefix and suffix) move; the middle hands off
    function handoffActors(oldText, oldB, newText, newB, cls, role, list, dimFrom, dimTo) {
      var p = 0, s = 0;
      while (p < oldText.length && p < newText.length && oldText[p] === newText[p]) p++;
      while (s < oldText.length - p && s < newText.length - p && oldText[oldText.length - 1 - s] === newText[newText.length - 1 - s]) s++;
      function add(ch, from, to, kind) {
        var b = from || to; if (!b) return;
        if (kind === "move" && !(from && to)) return;   // whitespace has no box
        list.push({ g: glyph(ch, cls, role, b), from: from, to: to, kind: kind, a0: dimFrom ? .3 : 1, a1: dimTo ? .3 : 1 });
      }
      for (var i = 0; i < oldText.length; i++) {
        var keep = i < p || i >= oldText.length - s;
        if (keep) { var ni = i < p ? i : newText.length - (oldText.length - i); add(oldText[i], oldB[i], newB[ni], "move"); }
        else if (oldB[i]) add(oldText[i], oldB[i], null, "out");
      }
      for (var k = p; k < newText.length - s; k++) if (newB[k]) add(newText[k], null, newB[k], "in");
    }
    var quietFocus = false;
    function focusedTermId() { var a = document.activeElement; return a && a.classList && a.classList.contains("t") && root.contains(a) ? a.dataset.id : null; }
    function refocus(id) {
      var T = id && byId[id]; if (!T || !T.srcEl.isConnected || document.activeElement === T.srcEl) return;
      quietFocus = true; try { T.srcEl.focus({ preventScroll: true }); } finally { quietFocus = false; }   // focusing must not reopen the menu that was just used
    }
    function update(d, info) {
      info = info || {};
      var hadIntro = phase === "intro";
      settle();
      var instant = reduced() || hadIntro || info.instant;
      var before = instant ? null : snapshot();
      closeMenu(true);
      var fid = focusedTermId();          // an edit rebuilds every term: keep the keyboard on the one it was on
      build(d);
      rest();
      refocus(fid);
      onComplete = info.onComplete;
      if (instant) { complete(); return; }
      var after = snapshot(), list = [], washes = [], arrowPairs = [];
      actors.textContent = "";
      Object.keys(after.terms).forEach(function (id) {
        var a = after.terms[id], b = before.terms[id];
        if (b) {
          handoffActors(b.text, b.src, a.text, a.src, "code", a.role, list);
          handoffActors(b.fin, b.ph, a.fin, a.ph, "prose", a.role, list, b.pending, a.pending);
          if (a.ed && b.ed) { washes.push({ from: b.srcR, to: a.srcR, role: a.role }); arrowPairs.push({ id: id, b: b, a: a }); }
        } else {
          handoffActors("", [], a.text, a.src, "code", a.role, list);
          handoffActors("", [], a.fin, a.ph, "prose", a.role, list);
        }
      });
      Object.keys(before.terms).forEach(function (id) {
        if (!after.terms[id]) { var b = before.terms[id]; handoffActors(b.text, b.src, "", [], "code", b.role, list); handoffActors(b.fin, b.ph, "", [], "prose", b.role, list); }
      });
      after.glue.forEach(function (g, i) { var o = before.glue[i] || { text: "", boxes: [] }; handoffActors(o.text, o.boxes, g.text, g.boxes, "prose", "glue", list); });
      after.plain.forEach(function (g, i) { var o = before.plain[i] || { text: "", boxes: [] }; handoffActors(o.text, o.boxes, g.text, g.boxes, "code", "plain", list); });
      washes.forEach(function (w) { var e = el("div", "wash r-" + w.role); actors.insertBefore(e, actors.firstChild); w.e = e; });
      root.classList.add("flipping");
      var start = performance.now(), changed = info.result ? { out: [0, .12], in: [.39, .22] } : { out: [.09, .17], in: [.22, .24] };
      function step(now) {
        var t = (now - start) / 1000, k = smooth((t - .09) / .40);
        var out = smooth((t - changed.out[0]) / changed.out[1]), inn = smooth((t - changed.in[0]) / changed.in[1]);
        list.forEach(function (a) {
          if (a.kind === "move") put(a.g, mix(a.from.x, a.to.x, k), mix(a.from.y, a.to.y, k), 1, 1, mix(a.a0, a.a1, k));
          else if (a.kind === "out") put(a.g, a.from.x, a.from.y - 3 * out, 1, 1, a.a0 * (1 - out));
          else put(a.g, a.to.x, a.to.y + 3 * (1 - inn), 1, 1, a.a1 * inn);
        });
        washes.forEach(function (w) {
          var x = mix(w.from.x, w.to.x, k), y = mix(w.from.y, w.to.y, k), wd = mix(w.from.w, w.to.w, k), h = mix(w.from.h, w.to.h, k);
          w.e.style.transform = "translate(" + x + "px," + y + "px)"; w.e.style.width = wd + "px"; w.e.style.height = h + "px";
        });
        arrowPairs.forEach(function (p) {
          var ax = mix(p.b.srcR.x + p.b.srcR.w * .52, p.a.srcR.x + p.a.srcR.w * .52, k), ay = mix(p.b.srcR.b, p.a.srcR.b, k) + 3;
          var bx = mix(p.b.phR.x + p.b.phR.w / 2, p.a.phR.x + p.a.phR.w / 2, k), by = mix(p.b.phR.y, p.a.phR.y, k) - 3;
          arrows[p.id].setAttribute("d", arrowD(ax, ay, bx, by));
        });
        if (t < .75) raf = requestAnimationFrame(step);
        else { actors.textContent = ""; root.classList.remove("flipping"); restArrows(); complete(); }
      }
      raf = requestAnimationFrame(step);
    }

    /* ----- choices: hover, focus, touch, keyboard ----- */
    var openT = null, active = -1, openTimer = 0, closeTimer = 0, optEls = [];
    function setHot(T, on) {
      if (!T) return;
      T.srcEl.classList.toggle("hot", on); T.phEl.classList.toggle("hot", on);
      if (arrows[T.id]) arrows[T.id].classList.toggle("hot", on);
    }
    function openMenu(T, focusFirst) {
      clearTimeout(closeTimer); clearTimeout(openTimer);
      if (!editable(T) || phase !== "rest") return;
      if (openT === T) return;
      if (openT) closeMenu(true);
      openT = T; setHot(T, true);
      T.srcEl.setAttribute("aria-expanded", "true");
      menu.textContent = ""; optEls = [];
      menu.id = uid + "-menu"; T.srcEl.setAttribute("aria-controls", menu.id);
      menu.setAttribute("aria-label", T.edits.map(function (e) { return e.label; }).join(", "));
      menu.className = "xq-menu r-" + T.role;
      T.edits.forEach(function (e, si) {
        var h = el("div", "xq-mh", e.label); h.setAttribute("role", "presentation"); menu.appendChild(h);
        e.options.forEach(function (o) {
          var row = el("div", "xq-opt" + (o.disabled ? " off" : "")); row.setAttribute("role", "option"); row.id = uid + "-o" + optEls.length;
          row.setAttribute("aria-selected", o.current ? "true" : "false");
          if (o.disabled) { row.setAttribute("aria-disabled", "true"); row.title = "Not available yet: " + o.disabled; }
          var tick = el("span", "tick"); tick.setAttribute("aria-hidden", "true");
          row.appendChild(tick); row.appendChild(el("span", "lab", o.label)); if (o.note) row.appendChild(el("span", "note", o.note));
          row.dataset.i = optEls.length;
          optEls.push({ row: row, slot: si, option: o });
          menu.appendChild(row);
        });
      });
      menu.hidden = false; menuLine.hidden = false;
      positionMenu();
      active = -1;
      if (focusFirst) setActive(optEls.findIndex(function (x) { return x.option.current; }));
      if (!reduced()) { menu.classList.remove("in"); void menu.offsetWidth; menu.classList.add("in"); }
    }
    function positionMenu() {
      if (!openT) return;
      var base = root.getBoundingClientRect(), r = firstRect(openT.srcEl, base), W = root.clientWidth;
      var mw = Math.min(296, W - 8);
      menu.style.width = mw + "px";
      var x = Math.max(0, Math.min(r.r - 76, W - mw)), y = r.b + 14;
      // Keep the whole menu on screen: below the term if it fits above the pinned prompt, otherwise above it, otherwise
      // shortened to the room below (it scrolls inside). A menu that runs off the screen cannot be reached with the pointer.
      menu.style.maxHeight = ""; menu.style.left = x + "px"; menu.style.top = y + "px";
      var scroller = root.closest(".scroll"), pin = document.querySelector(".prompt"), flip = false;
      if (scroller) {
        var sc = scroller.getBoundingClientRect(), pr = pin && pin.getBoundingClientRect(), bottom = Math.min(sc.bottom, pr && pr.top > sc.top ? pr.top : sc.bottom) - 10, top = sc.top + 10;
        var natural = menu.scrollHeight, termTop = base.top + r.y, termBottom = base.top + r.b;
        var below = bottom - (termBottom + 14), above = termTop - 14 - top;
        if (natural > below) {
          if (above > below && above >= Math.min(natural, 200)) { flip = true; menu.style.maxHeight = Math.min(natural, above, 420) + "px"; y = r.y - 14 - Math.min(natural, above, 420); }
          else menu.style.maxHeight = Math.max(120, Math.min(natural, below)) + "px";
        }
        menu.style.top = y + "px";
      }
      var lx = Math.max(x + 14, Math.min(r.r - 39, x + mw - 14));
      menuLine.style.left = lx + "px"; menuLine.style.top = (flip ? r.y - 13 : r.b + 1) + "px"; menuLine.style.height = "13px";
      menuLine.className = "xq-menu-line r-" + openT.role;
    }
    function closeMenu(now) {
      clearTimeout(openTimer); clearTimeout(closeTimer);
      if (!openT) return;
      var T = openT; openT = null; active = -1;
      setHot(T, false);
      T.srcEl.setAttribute("aria-expanded", "false"); T.srcEl.removeAttribute("aria-activedescendant");
      menu.hidden = true; menuLine.hidden = true;
      void now;
    }
    function setActive(i) {
      if (!optEls.length) return;
      if (i < 0) i = 0;
      if (i >= optEls.length) i = optEls.length - 1;
      optEls.forEach(function (o, k) { o.row.classList.toggle("active", k === i); });
      active = i;
      if (openT) openT.srcEl.setAttribute("aria-activedescendant", optEls[i].row.id);
      var row = optEls[i].row, top = row.offsetTop, bottom = top + row.offsetHeight;
      if (top < menu.scrollTop) menu.scrollTop = top - 4; else if (bottom > menu.scrollTop + menu.clientHeight) menu.scrollTop = bottom - menu.clientHeight + 4;
    }
    function choose(i) {
      var T = openT, o = optEls[i];
      if (!T || !o) return;
      if (o.option.disabled) return;      // shown so the player can see why; nothing to choose yet
      var hadFocus = document.activeElement === T.srcEl || root.contains(document.activeElement);
      closeMenu(true);
      if (o.option.current) return;
      if (opts.onEdit) opts.onEdit(T.id, o.slot, o.option);
      if (hadFocus) refocus(T.id);
    }
    function termOf(e) { var t = e.target.closest && e.target.closest(".t.edt"); return t && root.contains(t) ? byId[t.dataset.id] : null; }
    var lastTouch = 0;
    function offerAfterHover(T) {
      clearTimeout(closeTimer);
      if (openT === T) return;
      setHot(T, true);
      clearTimeout(openTimer);
      // Switching from an open menu to another term needs a short dwell too: on a wrapped line the pointer grazes the
      // neighbouring term on its way down to its own menu, and must not lose that menu to a pass-by.
      openTimer = setTimeout(function () { openMenu(T); }, openT ? 150 : 180);
    }
    // Content that lands under a resting pointer (an answer appearing where a button was clicked) must not open a menu by itself:
    // hover opens a menu only when the pointer actually moved.
    var lastMove = 0;
    document.addEventListener("pointermove", function () { lastMove = Date.now(); }, true);
    code.addEventListener("pointerover", function (e) {
      if (e.pointerType === "touch" || Date.now() - lastTouch < 600) return;
      var T = termOf(e); if (!T) return;
      if (Date.now() - lastMove > 250) { staleOver = T; return; }       // it arrived under a resting pointer: wait for a real move
      staleOver = null; hoverIntent = T;
      offerAfterHover(T);
    });
    var staleOver = null, hoverIntent = null;
    code.addEventListener("pointermove", function (e) {
      if (e.pointerType === "touch" || !staleOver) return;
      var T = termOf(e); if (T && T === staleOver) { staleOver = null; hoverIntent = T; offerAfterHover(T); }
    });
    code.addEventListener("pointerout", function (e) {
      if (e.pointerType === "touch") return;
      var T = termOf(e); if (!T) return;
      if (e.relatedTarget && T.srcEl.contains(e.relatedTarget)) return;
      if (hoverIntent === T) hoverIntent = null; if (staleOver === T) staleOver = null;
      clearTimeout(openTimer);
      if (openT !== T) setHot(T, false);
      closeTimer = setTimeout(function () { if (!root.contains(document.activeElement) || document.activeElement !== (openT && openT.srcEl)) closeMenu(); }, 260);
    });
    menu.addEventListener("pointerenter", function () { clearTimeout(closeTimer); });
    menu.addEventListener("pointerleave", function (e) {
      if (e.pointerType === "touch") return;
      closeTimer = setTimeout(function () { if (!(openT && document.activeElement === openT.srcEl)) closeMenu(); }, 260);
    });
    menu.addEventListener("pointermove", function (e) { var r = e.target.closest(".xq-opt"); if (r) setActive(+r.dataset.i); });
    menu.addEventListener("pointerdown", function (e) { e.preventDefault(); });   // keep focus on the term
    menu.addEventListener("click", function (e) { var r = e.target.closest(".xq-opt"); if (r) choose(+r.dataset.i); });
    code.addEventListener("pointerdown", function (e) {
      if (e.pointerType !== "touch") return;
      lastTouch = Date.now();
      var T = termOf(e); if (!T) { closeMenu(); return; }
      e.preventDefault();
      if (openT === T) closeMenu(); else openMenu(T);
    });
    function outsideMenu(e) {
      if (openT && !root.contains(e.target)) closeMenu();
    }
    document.addEventListener("pointerdown", outsideMenu);
    code.addEventListener("focusin", function (e) { var T = termOf(e); if (T && !quietFocus && Date.now() - lastTouch > 600) openMenu(T, true); });
    code.addEventListener("focusout", function (e) {
      var T = termOf(e); if (!T) return;
      if (e.relatedTarget && (menu.contains(e.relatedTarget) || T.srcEl.contains(e.relatedTarget))) return;
      closeTimer = setTimeout(function () { if (openT === T) closeMenu(); }, 120);
    });
    // type-ahead: typing "ul" jumps to Ultra Ball, as in a native select
    var typed = "", typedAt = 0;
    function typeahead(T, ch) {
      var now = Date.now(); typed = (now - typedAt > 800 ? "" : typed) + ch.toLowerCase(); typedAt = now;
      if (openT !== T) openMenu(T, true);
      if (!optEls.length) return;
      // One letter steps to the next option starting with it; more letters narrow from the top of the list, so "bu" shows Budew
      // first and "budd" moves on to Buddy-Buddy Poffin. What is highlighted is exactly what Enter picks.
      var start = typed.length === 1 ? Math.max(0, active) : 0, i, n = optEls.length;
      for (var k = 0; k < n; k++) {
        i = (start + (typed.length === 1 ? k + 1 : k)) % n;
        if (optEls[i].option.label.toLowerCase().replace(/[^a-z0-9]/g, "").indexOf(typed.replace(/[^a-z0-9]/g, "")) === 0) { setActive(i); return; }
      }
    }
    code.addEventListener("keydown", function (e) {
      var T = termOf(e); if (!T) return;
      var open = openT === T;
      if (e.key.length === 1 && /[a-z0-9]/i.test(e.key) && !e.ctrlKey && !e.metaKey && !e.altKey) { e.preventDefault(); typeahead(T, e.key); return; }
      if (e.key === "Escape") { if (open) { e.preventDefault(); e.stopPropagation(); closeMenu(); } return; }
      if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        e.preventDefault();
        if (!open) { openMenu(T, true); return; }
        setActive(active < 0 ? optEls.findIndex(function (x) { return x.option.current; }) : active + (e.key === "ArrowDown" ? 1 : -1));
      } else if (e.key === "Home" && open) { e.preventDefault(); setActive(0); }
      else if (e.key === "End" && open) { e.preventDefault(); setActive(optEls.length - 1); }
      else if (e.key === "Enter" || e.key === " ") {
        e.preventDefault(); e.stopPropagation();
        if (open && active >= 0) choose(active); else if (!open) openMenu(T, true);
      }
    });

    /* ----- relayout on font load, resize, width changes ----- */
    function relayout() {
      if (phase === "intro") { measure(); return; }
      placeMiddle(); restArrows(); positionMenu();
    }
    var ro = window.ResizeObserver ? new ResizeObserver(function () { relayout(); }) : null;
    if (ro) ro.observe(root);
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(relayout);

    function settle() {
      if (phase === "intro" || root.classList.contains("flipping") || root.classList.contains("xq-collapsing")) {
        var wasIntro = phase === "intro";
        rest();
        if (wasIntro && opts.onSentenceReady) opts.onSentenceReady();
      }
    }
    build(desc);
    rest();
    return {
      el: root, playIntro: playIntro, rest: rest, update: update, relayout: relayout,
      setAside: function (next) {
        if (aside) aside.remove();
        aside = next;
        if (aside) src.appendChild(aside);
      },
      desc: function () { return D; }, closeMenu: closeMenu,
      settle: settle,
      destroy: function () {
        cancelAnimationFrame(raf); clearTimeout(collapseT); closeMenu(true);
        document.removeEventListener("pointerdown", outsideMenu);
        if (ro) ro.disconnect();
        root.remove();
        complete();
      }
    };
  }

  window.QueryStage = { create: create, applyEditLocally: applyEditLocally, schedule: schedule };
})();
