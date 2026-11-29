#!/usr/bin/env python3
"""Build the dated English Standard catalog from a pinned public dataset.

Source:   https://github.com/PokemonTCG/pokemon-tcg-data  (commit pinned below)
Output:   data/catalog/standard-<DATE>.rktd   (read by src/catalog-data.rkt)
          data/catalog/COVERAGE.md            (what is and is not covered)
The build is deterministic: same pinned commit + same rules => byte-identical
output. Normal builds and queries never run this script; they read the
committed .rktd file offline. Re-run `make catalog` (needs network) only to
refresh. Python 3 standard library only.
"""
import hashlib, json, os, re, sys, unicodedata, urllib.request, collections

REPO = "PokemonTCG/pokemon-tcg-data"
SHA = "90f27d0e14cefe48ccb2b8922a7a356b2fcf0072"        # commit of 2026-11-08 ("Add Delta Reign (me6)")
DATE = "2026-11-28"                                      # legality is evaluated as of this date
LEGAL_MARKS = set("HIJKLMNOPQRSTUVWXYZ")                  # Standard: regulation marks H and later
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, ".cache", "ptcg-data", SHA)
OUT = os.path.join(ROOT, "data", "catalog", f"standard-{DATE}.rktd")
REPORT = os.path.join(ROOT, "data", "catalog", "COVERAGE.md")

def fetch(rel):
    path = os.path.join(CACHE, rel)
    if not os.path.exists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        url = f"https://raw.githubusercontent.com/{REPO}/{SHA}/{rel}"
        data = urllib.request.urlopen(url, timeout=120).read()
        open(path, "wb").write(data)
    return open(path, "rb").read()

def strip_accents(s):
    return "".join(c for c in unicodedata.normalize("NFD", s) if unicodedata.category(c) != "Mn")

def slug(name):
    s = strip_accents(name).lower().replace("'", "").replace("’", "")
    s = re.sub(r"[^a-z0-9]+", "_", s).strip("_")
    if not s: s = "card"
    if s[0].isdigit(): s = "c_" + s
    return s

ENERGY_TYPES = ["Grass", "Fire", "Water", "Lightning", "Psychic", "Fighting", "Darkness", "Metal"]
COST = {"Colorless": "colorless"}
def cost_sym(c): return COST.get(c, c.lower())

RULEBOX_SUBTYPES = {"ex", "EX", "GX", "V", "VSTAR", "VMAX", "MEGA", "TAG TEAM", "Radiant", "Prism Star", "V-UNION", "LEGEND", "BREAK-not"}

def norm_text(x):
    return re.sub(r"\s+", " ", (x or "").replace("\u2019", "'")).strip().lower()

def functional_signature(c):
    """Same name (+ same attacks/abilities for Pokémon) = same functional card, so a
    printing without a legal mark is an 'eligible reprint' of a legal one.
    Trainers and Energy are matched by name alone: newer printings reword the same
    effect (e.g. Boss's Orders 'Switch in ... to the Active Spot'), and wording
    changes are errata'd to the newest text. Pokémon must have identical attacks and
    abilities; HP, art and rarity are ignored."""
    if c["supertype"] != "Pokémon":
        return hashlib.sha1(json.dumps([c["name"], c["supertype"]]).encode()).hexdigest()[:12]
    atk = [(a.get("name"), tuple(a.get("cost", [])), a.get("damage"), norm_text(a.get("text"))) for a in c.get("attacks", [])]
    abl = [(a.get("name"), norm_text(a.get("text"))) for a in c.get("abilities", [])]
    return hashlib.sha1(json.dumps([c["name"], c["supertype"], [norm_text(r) for r in c.get("rules", [])], atk, abl],
                                   sort_keys=True).encode()).hexdigest()[:12]

def main():
    sets_raw = fetch("sets/en.json")
    sets = json.loads(sets_raw)
    set_code = {}
    for s in sets:
        set_code[s["id"]] = s.get("ptcgoCode") or s["id"].upper()
    set_date = {s["id"]: s["releaseDate"] for s in sets}
    cards, digests = [], [("sets/en.json", hashlib.sha256(sets_raw).hexdigest())]
    for s in sorted(sets, key=lambda s: s["id"]):
        rel = f"cards/en/{s['id']}.json"
        raw = fetch(rel)
        digests.append((rel, hashlib.sha256(raw).hexdigest()))
        for c in json.loads(raw):
            c["_set"] = s["id"]
            cards.append(c)
    corpus_digest = hashlib.sha256("".join(f"{a}:{b}\n" for a, b in digests).encode()).hexdigest()

    # canonical names ----------------------------------------------------------
    ENERGY_WORDS = ENERGY_TYPES + ["Fairy"]
    def energy_type(c):
        """Type of a Basic Energy printing: the data's `types`, else the word in its name."""
        if c.get("types"): return c["types"][0]
        m = re.match(r"^(?:Basic )?(\w+) Energy$", c["name"])
        return m.group(1) if m and m.group(1) in ENERGY_WORDS else None
    def canon(c):
        if c["supertype"] == "Energy" and "Basic" in c.get("subtypes", []) and energy_type(c):
            return f"Basic {energy_type(c)} Energy"
        return c["name"]
    for c in cards: c["_name"] = canon(c)
    slug_names = collections.defaultdict(set)
    for c in cards: slug_names[slug(c["_name"])].add(c["_name"])
    collisions = {k: sorted(v) for k, v in slug_names.items() if len(v) > 1}

    # legality -------------------------------------------------------------------
    sig = {id(c): functional_signature(c) for c in cards}
    direct_by_sig = collections.defaultdict(list)
    for c in cards:
        c["_basic_energy"] = c["supertype"] == "Energy" and "Basic" in c.get("subtypes", [])
        c["_direct"] = (c.get("regulationMark") in LEGAL_MARKS)
        if c["_direct"]: direct_by_sig[(c["_name"], sig[id(c)])].append(c)
    def verdict(c):
        if c["_basic_energy"]: return "legal-basic-energy", "Basic Energy of any printing is Standard-legal"
        if c["_direct"]: return "legal", f"regulation mark {c['regulationMark']}"
        if (c["_name"], sig[id(c)]) in direct_by_sig:
            return "legal-reprint", "same name and identical rules/attacks/abilities as a mark-legal printing"
        return "not-legal", ("rotated: regulation mark %s" % c["regulationMark"] if c.get("regulationMark")
                             else "no regulation mark and no identical mark-legal printing")

    # canonical name ids: a legal name keeps the clean slug; colliding illegal variants get a suffix
    legal_names = {c["_name"] for c in cards if verdict(c)[0] != "not-legal"}
    name_ids = {}
    for s, ns in collisions.items():
        ordered = sorted(ns, key=lambda n: (n not in legal_names, n))   # legal names first, then alphabetical
        for i, n in enumerate(ordered):
            name_ids[n] = s if i == 0 else f"{s}_{i + 1}"
    def name_id(c):
        n = c["_name"]
        m = re.match(r"^Basic (\w+) Energy$", n)
        if m: return f"{m.group(1).lower()}_energy"          # fire_energy, psychic_energy, ...
        return name_ids.get(n) or slug(n)

    # printing ids ---------------------------------------------------------------
    def base_pid(c):
        num = re.sub(r"[^a-z0-9]+", "", c["number"].lower())
        code = re.sub(r"[^a-z0-9]+", "", set_code[c["_set"]].lower())
        pid = f"{code}_{num}"
        return ("p" + pid) if pid[0].isdigit() else pid
    counts = collections.Counter(base_pid(c) for c in cards)
    def sanitize(s):
        return re.sub(r"[^a-z0-9]+", "_", s.lower().replace("!", "x1").replace("?", "x2")).strip("_")
    ids, seen = [], set()
    for c in cards:
        b = base_pid(c)
        p = b if counts[b] == 1 else f"{b}_{sanitize(c['id'])}"   # same code+number: add the source card id
        k = 2
        while p in seen:                                           # last resort: stable ordinal
            p = f"{b}_{sanitize(c['id'])}_{k}"; k += 1
        seen.add(p); ids.append(p)
    assert len(set(ids)) == len(ids), "printing ids not unique"

    # records ------------------------------------------------------------------
    def stage_of(c):
        st = c.get("subtypes", [])
        if c["supertype"] != "Pokémon": return None
        for k, v in (("Basic", "basic"), ("Stage 1", "stage1"), ("Stage 2", "stage2")):
            if k in st: return v
        return "other"
    def subcat_of(c):
        st = c.get("subtypes", [])
        if c["supertype"] == "Trainer":
            for k, v in (("Supporter", "supporter"), ("Stadium", "stadium"), ("Pokémon Tool", "tool"),
                         ("Technical Machine", "tool"), ("Item", "item")):
                if k in st: return v
            return "item"
        if c["supertype"] == "Energy":
            return "basic-energy" if c["_basic_energy"] else "special-energy"
        return None
    def tags_of(c):
        txt = " ".join(c.get("rules", []) + [a.get("text", "") or "" for a in c.get("attacks", [])]
                       + [a.get("text", "") or "" for a in c.get("abilities", [])]).lower()
        t = []
        ability = " ".join(a.get("text", "") or "" for a in c.get("abilities", [])).lower()
        if c["supertype"] == "Trainer":
            if "search your deck" in txt: t.append("search")
            if "draw" in txt: t.append("draw")
            if "shuffle your hand" in txt: t.append("hand-shuffle-draw")
        else:
            if "search your deck" in ability: t.append("ability-search")
            if "draw" in ability: t.append("ability-draw")
            if c.get("abilities") and "top 2 cards" in ability: t.append("ability-recon-directive")
            if "search your deck" in txt and "ability-search" not in t: t.append("bench-trigger-search")
        return t
    recs = []
    stats = collections.Counter()
    disagree = []
    for c, p in zip(cards, ids):
        v, why = verdict(c)
        stats[v] += 1
        flag = c.get("legalities", {}).get("standard")
        if flag and ((flag == "Legal") != (v != "not-legal")):
            disagree.append((p, c["_name"], flag, v))
        full = v != "not-legal"
        hp = int(c["hp"]) if c.get("hp", "").isdigit() else None
        rulebox = bool(set(c.get("subtypes", [])) & RULEBOX_SUBTYPES) if c["supertype"] == "Pokémon" else False
        if c["supertype"] == "Trainer" and "ACE SPEC" in c.get("subtypes", []): rulebox = True
        attacks = [[slug(a["name"]), [cost_sym(x) for x in a.get("cost", [])]] for a in c.get("attacks", [])] if full else []
        recs.append([p, name_id(c), c["_name"], set_code[c["_set"]], c["number"], c.get("regulationMark"),
                     {"Pokémon": "pokemon", "Trainer": "trainer", "Energy": "energy"}[c["supertype"]],
                     stage_of(c), subcat_of(c), v, hp, rulebox,
                     (slug(c["evolvesFrom"]) if c.get("evolvesFrom") else None),
                     (energy_type(c).lower() if c["_basic_energy"] and energy_type(c) else None),
                     attacks, tags_of(c) if full else [],
                     (sorted(set(c.get("subtypes", [])) & {"ACE SPEC", "Radiant"}) if full else []),
                     sig[id(c)] if full else None,
                     c["_set"], set_date[c["_set"]]])
    recs.sort(key=lambda r: r[0])

    def q(x):
        if x is None: return "#f"
        if x is True: return "#t"
        if x is False: return "#f"
        if isinstance(x, int): return str(x)
        if isinstance(x, str): return json.dumps(x, ensure_ascii=False)
        if isinstance(x, list): return "(" + " ".join(q(i) for i in x) + ")"
        raise TypeError(x)
    SYM = {"supertype", "stage", "subcat", "verdict", "type"}
    def rec_line(r):
        (pid_, nid, name, code, num, mark, st, stage, subcat, v, hp, rb, frm, et, atk, tags, sub, fid, setid, reld) = r
        s = lambda x: "#f" if x is None else x
        atkq = "(" + " ".join("(%s (%s))" % (a[0], " ".join(a[1])) for a in atk) + ")"
        return ("(%s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s)" % (
            pid_, nid, json.dumps(name, ensure_ascii=False), json.dumps(code), json.dumps(num),
            json.dumps(mark) if mark else "#f", st, s(stage), s(subcat), v,
            hp if hp is not None else "#f", "#t" if rb else "#f", s(frm), s(et), atkq,
            "(" + " ".join(tags) + ")", "(" + " ".join(json.dumps(x) for x in sub) + ")",
            json.dumps(fid) if fid else "#f", json.dumps(setid), json.dumps(reld)))
    header = (f'(catalog-header (version 1) (date "{DATE}") (source "https://github.com/{REPO}") '
              f'(commit "{SHA}") (corpus-sha256 "{corpus_digest}") (legal-marks "H+") '
              f'(files {len(digests)}) (printings {len(recs)}))')
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(";; Generated by tools/build_catalog.py; do not edit.\n")
        f.write(header + "\n(printings\n")
        for r in recs: f.write(" " + rec_line(r) + "\n")
        f.write(")\n")

    # coverage report -------------------------------------------------------------
    names_all = {r[1] for r in recs}
    names_legal = {r[1] for r in recs if r[9] != "not-legal"}
    sup = collections.Counter((r[6]) for r in recs if r[9] != "not-legal")
    no_code = [s["id"] for s in sets if not s.get("ptcgoCode")]
    with open(REPORT, "w", encoding="utf-8") as f:
        f.write(f"""# Catalog coverage ({DATE})

Generated by `tools/build_catalog.py`. Source: https://github.com/{REPO} at commit `{SHA}`
(committed 2026-11-08), {len(digests)} files, corpus sha256 `{corpus_digest}`.

| | count |
|---|---:|
| English sets in the source | {len(sets)} |
| printings (cards) | {len(recs)} |
| canonical card names | {len(names_all)} |
| printings legal by regulation mark (H and later) | {stats['legal']} |
| printings legal as Basic Energy (any printing) | {stats['legal-basic-energy']} |
| printings legal as eligible reprints | {stats['legal-reprint']} |
| printings not Standard-legal | {stats['not-legal']} |
| canonical names with at least one legal printing | {len(names_legal)} |
| legal-name split | Pokémon {sup['pokemon']} printings, Trainer {sup['trainer']}, Energy {sup['energy']} (legal printings) |

## Legality basis
A printing is Standard-legal on {DATE} if (1) its regulation mark is H or later, or
(2) it is a Basic Energy, or (3) it is an *eligible reprint* of a printing satisfying (1): the same name, and for
Pokémon identical attacks and abilities (Trainers and Energy match by name alone, since
newer printings reword the same effect; HP, art and rarity are ignored). Everything
else is *known but not legal*.
The dataset's own per-card `legalities.standard` flag is NOT used: it disagrees with
this rule on {len(disagree)} printings (for example it marks POR 81 Poké Pad, which won
Louisville, as "Not Legal", and still marks rotated G-mark cards "Legal").

## Known gaps
- No Standard banned list is encoded (none is present in the source).
- The rule "H and later" is the rotation as understood on {DATE}; it is configuration
  in `tools/build_catalog.py` (`LEGAL_MARKS`), not read from an official feed.
- Trainer/Energy reprints are matched by name alone; a same-name Trainer whose effect
  truly differs between printings would be wrongly treated as legal. Pokémon
  reprint matching ignores HP and type.
- Effects are NOT executable just because a card is in the catalog: only Basic bench
  placement, evolution, Buddy-Buddy Poffin, Poké Pad, Lillie's Determination and
  Recon Directive are modeled (see `coverage(...)` in the REPL).
- Different names with the same slug (e.g. `Absol ex` vs `Absol-EX`): {len(collisions)} slugs; the Standard-legal name keeps the plain slug, the others get `_2`, `_3`.
- Sets without a PTCGL code in the source (their id uppercased is used as the code): {len(no_code)} ({', '.join(no_code[:12])}{'...' if len(no_code) > 12 else ''}).
- Printings sharing set code and number were disambiguated with the source set id.
- **Sets the source lacks** (found by importing 40 real Louisville decklists): `MEE` (Mega Evolution Basic Energy) and `MEP` (Mega Evolution promos). Basic Energy rows from these sets are accepted with a note (printings of Basic Energy are interchangeable); other rows from them fail with an explanatory error.
- Promo codes are aliased from the PTCGL/Limitless spelling (`SVP` -> `PR-SV`, `SWSHP` -> `PR-SW`).
""")
    print("wrote", OUT, len(recs), "printings;", dict(stats), "disagreements", len(disagree))

if __name__ == "__main__":
    main()
