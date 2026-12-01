#!/usr/bin/env python3
"""Local server for the Deck Lab workspace.

Serves the static page and the JSON workspace API. Normal queries and edits use
`bin/pdl explain`, which evaluates the query and supplies any Lean check metadata.
The legacy Why? view uses the REPL and compares its display-only binomial
explanation with the Racket result.
"""
import errno, hashlib, json, os, re, subprocess, sys, tempfile, time
from fractions import Fraction
from functools import lru_cache
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from math import comb

HERE = os.path.dirname(os.path.realpath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
PDL = os.path.join(ROOT, "bin", "pdl")
TMP = os.path.join(HERE, ".tmp")
PORT = int(os.environ.get("PORT", "4720"))
ATOM = r"[a-z][a-z0-9_]*"
ALLOWED_HEADS = {"prob", "report", "count", "in_deck", "basic", "describe", "coverage", "printings"}
SCEN = {
    "on_the_draw": "going second", "on_the_play": "going first",
    "on_the_draw_pad": "going second, with Poké Pad", "on_the_play_pad": "going first, with Poké Pad",
}

def pretty(atom, names):
    return names.get(atom) or " ".join(w.capitalize() for w in atom.split("_"))

def card_names(text):
    names = {}
    for line in text.splitlines():
        m = re.match(r"^\s*\d+\s+(.+?)(?:\s+[A-Z][A-Z0-9-]{1,4}\s+\S+)?\s*$", line)
        if m:
            n = m.group(1)
            key = re.sub(r"[^a-z0-9]+", "_", n.lower().replace("'", "").replace("’", "")).strip("_")
            names.setdefault(key, n)
    return names

def run_repl(statements, timeout=120):
    os.makedirs(TMP, exist_ok=True)
    t0 = time.time()
    p = subprocess.run([PDL, "repl"], input="\n".join(statements) + "\n", capture_output=True, text=True, timeout=timeout, cwd=ROOT)
    out = p.stdout
    segs, cur = [], None
    for line in out.splitlines():
        if line.startswith("?- "):
            cur = {"stmt": line[3:], "out": []}
            segs.append(cur)
        elif cur is not None:
            cur["out"].append(line)
    for s in segs:
        while s["out"] and not s["out"][-1].strip():
            s["out"].pop()
    return segs, int((time.time() - t0) * 1000)

def load_deck(name, text):
    """-> (internal id, statements, tmpfile). The user's deck name is mapped to a fresh internal name
    so that editing a list named `riley` never collides with the preloaded original."""
    os.makedirs(TMP, exist_ok=True)
    internal = "d" + hashlib.sha1((name + "\0" + text).encode()).hexdigest()[:10]
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", suffix=".txt", dir=TMP, delete=False) as f:
        f.write(text)
    return internal, [f"import({internal}, '{f.name}').", f"finalize({internal})."], f.name

ROWERR = re.compile(r"^\s*.*?:(\d+): `(.*?)`: (.*)$")

def deck_state(segs):
    """Read the import and finalize replies. -> dict(ok, issues[], message)"""
    issues, message = [], None
    imp, fin = segs[0]["out"], segs[1]["out"]
    if imp and imp[0].startswith("error:"):
        message = imp[0][6:].strip()
        for line in [message] + imp[1:]:
            m = ROWERR.match(line)
            if m:
                msg = m.group(3).strip()
                fix = None
                if ". Fix:" in msg:
                    msg, fix = msg.split(". Fix:", 1)
                    fix = fix.strip()
                msg = re.sub(r"^row `[^`]*` rejected in deck \w+: ", "", msg)
                over = re.search(r"deck would have (\d+) cards", msg)
                if over:  # the engine blames the row that crossed 60, not the row the player changed
                    extra = int(over.group(1)) - 60
                    issues.append({"line": None, "row": None, "message": "The list has %d cards, %d too many" % (int(over.group(1)), extra), "fix": "remove %d card%s" % (extra, "" if extra == 1 else "s")})
                    continue
                issues.append({"line": int(m.group(1)), "row": m.group(2), "message": msg.strip(), "fix": fix})
        if not issues:
            issues.append({"line": None, "row": None, "message": message, "fix": None})
        else:
            message = "%d row%s in the list need%s fixing" % (len(issues), "" if len(issues) == 1 else "s", "s" if len(issues) == 1 else "")
        return {"ok": False, "stage": "rows", "issues": issues, "message": message}
    if fin and fin[0].startswith("error:"):
        return {"ok": False, "stage": "size", "issues": [], "message": fin[0][6:].strip().replace("cannot finalize " + segs[1]["stmt"][9:-2] + ": ", "")}
    return {"ok": True, "stage": "ready", "issues": [], "message": None}

def deck_failure(error, name):
    lines = ("error: " + error["message"]).splitlines()
    row_error = error["stage"] == "rows"
    return deck_state([
        {"stmt": "import.", "out": lines if row_error else []},
        {"stmt": f"finalize({name}).", "out": [] if row_error else lines},
    ])

def run_explainer(request):
    started = time.monotonic()
    process = subprocess.run(
        [PDL, "explain"], input=json.dumps(request), capture_output=True,
        text=True, timeout=120, cwd=ROOT,
    )
    try:
        result = json.loads(process.stdout)
    except ValueError:
        reason = (process.stderr or process.stdout).strip() or "no reply"
        return {"ok": False, "stage": "engine", "message": reason.splitlines()[-1]}
    result["ms"] = int((time.monotonic() - started) * 1000)
    return result

def api_check(body):
    name, text = body.get("name", "deck"), body.get("text", "")
    result = run_explainer({"checkDeck": {"name": name, "text": text}})
    error = result.pop("deck", None)
    if error:
        result.update(deck_failure(error, name))
    elif result["ok"]:
        result.update(stage="ready", issues=[], message=None)
    return result

def pct(fr):
    return "%.2f%%" % (float(fr) * 100)

def parse_p(out):
    for line in out:
        m = re.match(r"^P = (\d+(?:/\d+)?)\s+\(([\d.]+)%\)", line)
        if m:
            return Fraction(m.group(1))
    return None

def hand_why(sampler, target_label, t, basics, n, k, target_is_basic, engine_p):
    N = n
    total = comb(N, 7)
    with_target = total - comb(N - t, 7)
    if sampler == "raw_seven":
        den_expr, den = f"C({N},7)", total
        num_expr, num = f"C({N},7) − C({N - t},7)", with_target
    else:
        den_expr, den = f"C({N},7) − C({N - basics},7)", total - comb(N - basics, 7)
        if target_is_basic:
            num_expr, num = f"C({N},7) − C({N - t},7)", with_target
        else:
            num = total - comb(N - t, 7) - comb(N - basics, 7) + comb(N - t - basics, 7)
            num_expr = f"C({N},7) − C({N - t},7) − C({N - basics},7) + C({N - t - basics},7)"
    ok = den > 0 and Fraction(num, den) == engine_p
    return {
        "numeratorExpr": num_expr, "denominatorExpr": den_expr, "numerator": num, "denominator": den,
        "checked": ok, "reduced": f"{engine_p.numerator}/{engine_p.denominator}",
    }

def segments(query, spans):
    """spans: list of (start, end, pair). -> parts covering the whole query"""
    parts, pos = [], 0
    for s, e, p in sorted(spans):
        if s > pos:
            parts.append({"t": query[pos:s]})
        parts.append({"t": query[s:e], "p": p})
        pos = e
    if pos < len(query):
        parts.append({"t": query[pos:]})
    return parts

HAND_RE = re.compile(rf"^\s*prob\(\s*({ATOM})\s*,\s*(kept_seven|raw_seven)\s*,\s*(in_hand\(\s*({ATOM})\s*\))\s*,\s*P\s*\)\s*\.\s*$")
OPEN_RE = re.compile(rf"^\s*prob\(\s*({ATOM})\s*,\s*({ATOM})\s*,\s*(in_play\(\s*({ATOM})\s*\))\s*,\s*((reach_basic(?:_with_pad)?)\(\s*({ATOM})\s*\))\s*,\s*P\s*\)\s*\.\s*$")

def run_report_why(segs_report, card):
    out = segs_report["out"]
    why = {"assumptions": [], "routes": [], "excluded": [], "pilot": []}
    mode = None
    for line in out:
        s = line.strip()
        if line.startswith("Hand:"):
            why["assumptions"].append(s[5:].strip())
        elif line.startswith("Opponent:"):
            why["assumptions"].append("Opponent: " + s[9:].strip())
        elif line.startswith("Scenario"):
            why["assumptions"].append(s)
        elif line.startswith("Pilot"):
            mode = "pilot"; why["pilotTitle"] = s; continue
        elif line.startswith("Excluded"):
            mode = "excl"; continue
        elif line.startswith("Result:"):
            mode = None
        elif line.startswith("Disjoint first-success routes"):
            mode = "routes"; continue
        elif line.startswith("Engine:"):
            why["engine"] = s; mode = None
        if mode == "pilot" and line.startswith(" "):
            why["pilot"].append(line)
        elif mode == "excl" and line.startswith(" "):
            why["excluded"].append(s)
        elif mode == "routes" and line.startswith(" "):
            m = re.match(r"^\s*(\S+)\s+([\d.]+)%(?:\s+\(failure ([\d.]+)%\))?", line)
            if m:
                if m.group(1) == "total":
                    why["total"] = float(m.group(2)); why["failure"] = float(m.group(3)) if m.group(3) else None
                else:
                    why["routes"].append({"label": m.group(1), "pct": float(m.group(2))})
    return why

def api_run(body):
    name, text, q = body.get("name", "deck"), body.get("text", ""), body.get("query", "").strip()
    if not q:
        return {"ok": False, "error": "Type a query first."}
    if not q.endswith("."):
        return {"ok": False, "kind": "query", "error": "End the query with a period."}
    head = re.match(r"^(\w+)\(", q)
    if not head or head.group(1) not in ALLOWED_HEADS:
        return {"ok": False, "kind": "query", "error": "This workspace runs " + ", ".join(sorted(ALLOWED_HEADS)) + " queries."}
    names = card_names(text)
    nm = re.escape(name)
    deck_tok = re.compile(rf"(?<![\w]){nm}(?![\w])")
    hm, om = HAND_RE.match(q), OPEN_RE.match(q)
    shape = "hand" if hm else "open" if om else "raw"
    if (hm and hm.group(1) != name) or (om and om.group(1) != name):
        wrong = (hm or om).group(1)
        return {"ok": False, "kind": "query", "error": f"No list named {wrong}. The list in the editor is named {name}."}
    internal, stmts, path = load_deck(name, text)
    engine_q = deck_tok.sub(internal, q)
    extra = []
    target = (hm.group(4) if hm else om.group(4) if om else None)
    if hm:
        extra += [f"count({internal}, {target}, N).", f"count({internal}, basic, B).", f"count({internal}, or({target}, not({target})), T).", f"count({internal}, and(basic, {target}), K)."]
    extra.append(engine_q)
    if om:
        extra.append(f"report({internal}, {om.group(2)}, {om.group(3)}, {om.group(5)}).")
    try:
        segs, ms = run_repl(stmts + extra)
    finally:
        os.unlink(path)
    st = deck_state(segs)
    if not st["ok"]:
        return {"ok": False, "kind": "deck", "deck": st, "error": "The list is not ready, so nothing was run. " + (st["message"] or "").capitalize() + "."}
    rest = segs[2:]
    qseg = rest[4] if hm else rest[0]
    result = {"ok": True, "shape": shape, "ms": ms, "engineOut": qseg["out"]}
    p = parse_p(qseg["out"])
    if shape == "raw" or p is None:
        if qseg["out"] and qseg["out"][0].startswith("error:"):
            return {"ok": False, "kind": "engine", "error": qseg["out"][0][6:].strip(), "engineOut": qseg["out"]}
        result["shape"] = "raw"
        result["raw"] = [deck_tok.sub(name, l) for l in qseg["out"]]
        result["parts"] = [{"t": q}]
        return result
    result["fraction"] = f"{p.numerator}/{p.denominator}" if p.denominator != 1 else str(p.numerator)
    result["percent"] = pct(p)
    result["value"] = float(p)
    if hm:
        def num(i):
            m = re.match(r"^[A-Z] = (\d+)", rest[i]["out"][0]) if rest[i]["out"] else None
            return int(m.group(1)) if m else None
        t, basics, n = num(0), num(1), num(2)
        sampler = hm.group(2)
        spans = [(hm.start(2), hm.end(2), "s"), (hm.start(3), hm.end(3), "e")]
        card = pretty(target, names)
        phrase = "the seven cards I keep after mulligans" if sampler == "kept_seven" else "the first seven cards I draw"
        result["parts"] = segments(q, spans)
        result["english"] = [{"t": "How often do "}, {"t": phrase, "p": "s"}, {"t": " "}, {"t": f"contain {card}", "p": "e"}, {"t": "?"}]
        result["why"] = {"kind": "hand", "sampler": sampler, "card": card, "copies": t, "basics": basics, "size": n}
        if t is not None and basics is not None and n is not None:
            is_basic = False
            m = re.match(r"^K = (\d+)", rest[3]["out"][0]) if rest[3]["out"] else None
            is_basic = bool(m and int(m.group(1)) == t and t > 0)
            result["why"]["targetIsBasic"] = is_basic
            result["why"].update(hand_why(sampler, card, t, basics, n, 7, is_basic, p))
    else:
        scen, ev, pil, fn, pc = om.group(2), om.group(3), om.group(5), om.group(6), om.group(7)
        spans = [(om.start(2), om.end(2), "s"), (om.start(3), om.end(3), "e"), (om.start(5), om.end(5), "p")]
        card = pretty(om.group(4), names)
        pcard = pretty(pc, names)
        pad = " and Poké Pad" if fn.endswith("pad") else ""
        result["parts"] = segments(q, spans)
        result["english"] = [
            {"t": SCEN.get(scen, scen.replace("_", " ")).capitalize(), "p": "s"}, {"t": ", how often is "},
            {"t": f"{card} in play", "p": "e"}, {"t": " at the end of my first turn, if "},
            {"t": f"I try for {pcard} with the bench, Buddy-Buddy Poffin{pad} and Lillie’s Determination", "p": "p"}, {"t": "?"}]
        rep = rest[1]
        why = json.loads(json.dumps(run_report_why(rep, card)).replace(internal, name))
        why["kind"] = "open"
        why["card"] = card
        why["scenario"] = scen
        result["why"] = why
    result["raw"] = [deck_tok.sub(name, l) for l in qseg["out"]]
    return result

def load_collection():
    """data/collection.json (the example decks) with each deck's list text attached. A deck's file is
    read from data/decks, or from data/ when the entry says dir: data (Riley's list lives there)."""
    with open(os.path.join(ROOT, "data", "collection.json"), encoding="utf-8") as f:
        data = json.load(f)
    for d in data["decks"]:
        folder = os.path.join(ROOT, "data") if d.get("dir") == "data" else os.path.join(ROOT, "data", "decks")
        with open(os.path.join(folder, os.path.basename(d["file"])), encoding="utf-8") as f:
            d["text"] = f.read()
    return data

def load_stories():
    """The story data plus the whole deck collection, so the workspace needs one request."""
    with open(os.path.join(ROOT, "data", "stories.json"), encoding="utf-8") as f:
        data = json.load(f)
    data["decks"] = load_collection()["decks"]
    return data

def load_examples():
    """data/examples.json for the Insert example picker. The recorded results (observed) stay on the
    server for the tests, except a recipe's transcript, which the picker shows as its expected output."""
    with open(os.path.join(ROOT, "data", "examples.json"), encoding="utf-8") as f:
        data = json.load(f)
    for e in data["examples"]:
        obs = e.pop("observed", {})
        if e["mode"] == "repl":
            e["transcript"] = obs.get("transcript", "")
    data.pop("verifiedWith", None)
    return data

def api_explain(body):
    """Annotated description + evaluation from the Racket explainer (`bin/pdl explain`).
    The query, the optional edits and the editor's list go to the engine unchanged; the engine
    validates every edit against the legal alternatives it generated for that query."""
    name, text, q = body.get("name"), body.get("text", ""), (body.get("query") or "").strip()
    decks = body.get("decks") if isinstance(body.get("decks"), list) else None
    if not q:
        return {"ok": False, "stage": "syntax", "message": "Type a query first."}
    req = {"query": q, "checkOpening": True}
    if decks is not None:
        # Named lists sent together (the story library, the player's own list). The engine skips and
        # reports a list it cannot import, so one bad list never blocks a question about the others.
        req["decks"] = [
            {k: v for k, v in d.items()
             if (k in ("name", "text", "label", "note") and isinstance(v, str)) or (k == "lazy" and v is True)}
            for d in decks if isinstance(d, dict)
        ]
        if isinstance(body.get("deckChoices"), list):
            req["deckChoices"] = [c for c in body["deckChoices"] if isinstance(c, str)]
    if name is not None or decks is None:
        name = name or "deck"
        if not re.match(rf"^{ATOM}$", name):
            return {"ok": False, "stage": "deck", "message": "The list name must start with a lowercase letter and use only lowercase letters, digits and underscores."}
        req["deck"] = {"name": name, "text": text}
    if isinstance(body.get("edits"), list):
        req["edits"] = body["edits"]
    res = run_explainer(req)
    if not res.get("ok") and res.get("stage") == "deck" and isinstance(res.get("deck"), dict):
        state = deck_failure(res["deck"], name)
        res["deckState"] = state
        res["message"] = "The list is not ready, so nothing was run. " + (state["message"] or "") + "."
    return res

class H(SimpleHTTPRequestHandler):
    def __init__(self, *a, **kw):
        super().__init__(*a, directory=HERE, **kw)
    def log_message(self, *a):
        pass
    def _json(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        if self.path == "/api/riley":
            with open(os.path.join(ROOT, "data", "riley.txt"), encoding="utf-8") as f:
                return self._json(200, {"name": "riley", "text": f.read()})
        if self.path == "/api/examples":
            return self._json(200, load_examples())
        if self.path == "/api/stories":
            return self._json(200, load_stories())
        if self.path == "/api/engine":
            return self._json(200, {
                "checkout": ROOT,
                "ui": os.path.basename(HERE),
                "commit": subprocess.run(["git", "rev-parse", "--short", "HEAD"], capture_output=True, text=True, cwd=ROOT).stdout.strip(),
            })
        self.send_header_no_cache = True
        return super().do_GET()
    def end_headers(self):
        if not self.path.startswith("/api/"):
            self.send_header("Cache-Control", "no-cache")
        super().end_headers()
    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        try:
            body = json.loads(self.rfile.read(n) or b"{}")
            if self.path == "/api/check":
                return self._json(200, api_check(body))
            if self.path == "/api/run":
                return self._json(200, api_run(body))
            if self.path == "/api/explain":
                return self._json(200, api_explain(body))
            return self._json(404, {"error": "not found"})
        except subprocess.TimeoutExpired:
            return self._json(200, {"ok": False, "kind": "engine", "error": "The engine took longer than two minutes and was stopped."})
        except Exception as e:
            return self._json(500, {"ok": False, "kind": "server", "error": f"{type(e).__name__}: {e}"})

if __name__ == "__main__":
    launching = sys.argv[1:] == ["--launch"]
    if not os.path.exists(os.path.join(ROOT, "src", "compiled")):
        subprocess.run(["make"], cwd=ROOT, check=True, stdout=sys.stderr if launching else None)
    try:
        server = ThreadingHTTPServer(("127.0.0.1", PORT), H)
    except OSError as exc:
        if not launching or exc.errno != errno.EADDRINUSE:
            raise
        server = ThreadingHTTPServer(("127.0.0.1", 0), H)
    if launching:
        print(server.server_port, flush=True)
    server.serve_forever()
