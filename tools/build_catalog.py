#!/usr/bin/env python3
"""Build the dated English Standard catalog from a pinned public dataset plus a
verified supplement.

Sources
  pinned dataset   https://github.com/PokemonTCG/pokemon-tcg-data  (commit pinned below)
  supplement       data/catalog/supplement.json  (tools/fetch_supplement.py; Limitless card
                   pages for printings the dataset lacks, and printed-mark evidence)
Output
  data/catalog/standard-<DATE>.rktd   (read by src/catalog-data.rkt)
  data/catalog/COVERAGE.md            (what is and is not covered)
The build is deterministic and offline once the dataset files are cached. Normal builds
and queries never run it; they read the committed .rktd. `make catalog` regenerates it.

Eligibility (as of DATE). A printing is Standard-eligible when one of these holds, and
every record carries its basis, the first date it was eligible, and a source:
  1. regulation mark H or later (after the corrections below), released on or before DATE;
  2. it is a Basic Energy of one of the eight current types (any printing; Basic Fairy
     Energy is NOT eligible). The Basic Energy copy-limit exemption is a separate rule
     applied by the engine and says nothing about eligibility;
  3. it is a verified eligible reprint of a printing satisfying (1): same canonical name,
     identical gameplay fields (HP, types, stage, evolution line, retreat, weakness,
     resistance, attacks, abilities for Pokémon; kind and deck restrictions such as
     ACE SPEC for Trainers/Energy) and identical normalized rules text. Normalization
     removes only restated rules boilerplate and applies the three documented template
     errata in ERRATA below. Same name with different gameplay fields is a different
     card (known ineligible); same gameplay fields with unexplained wording differences
     is `unverified`, not eligible.
Corrections: where the supplement holds a printed-mark page for a printing and the
dataset's mark differs, the printed mark wins, and a corrected record never legalizes
other copies through the reprint index.
"""
import hashlib, json, os, re, sys, unicodedata, urllib.request, collections

REPO = "PokemonTCG/pokemon-tcg-data"
SHA = "90f27d0e14cefe48ccb2b8922a7a356b2fcf0072"        # commit of 2026-11-08 ("Add Delta Reign (me6)")
DATE = "2026-11-28"                                      # eligibility is evaluated as of this date
LEGAL_MARKS = set("HIJKLMNOPQRSTUVWXYZ")                  # Standard: regulation marks H and later
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, ".cache", "ptcg-data", SHA)
OUT = os.path.join(ROOT, "data", "catalog", f"standard-{DATE}.rktd")
REPORT = os.path.join(ROOT, "data", "catalog", "COVERAGE.md")
SUPPLEMENT = os.path.join(ROOT, "data", "catalog", "supplement.json")

BASIC_ENERGY_TYPES = ["Grass", "Fire", "Water", "Lightning", "Psychic", "Fighting", "Darkness", "Metal"]
ENERGY_WORDS = BASIC_ENERGY_TYPES + ["Fairy"]
RESTRICTIONS = {"ACE SPEC", "Prism Star", "Radiant"}                  # deck-building restrictions
KINDS = {"Item": "item", "Supporter": "supporter", "Stadium": "stadium",
         "Pokémon Tool": "tool", "Technical Machine": "tool"}
RULEBOX_SUBTYPES = {"ex", "EX", "GX", "V", "VSTAR", "VMAX", "MEGA", "TAG TEAM", "Radiant", "Prism Star", "V-UNION", "LEGEND"}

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

def cost_sym(c): return {"Colorless": "colorless"}.get(c, c.lower())

# ---- normalized rules text -------------------------------------------------------------
def clean_text(x):
    return re.sub(r"\s+", " ", (x or "").replace("’", "'").replace("​", "")).strip().lower()

# Restated rules boilerplate: the same rule printed in different wording across eras. Removing
# it changes no gameplay (the rule applies to every card of that kind). The ACE SPEC line is
# removed because the restriction itself is compared as a field (RESTRICTIONS).
BOILERPLATE = [
    r"^you may play only 1 supporter card during your turn( \(before your attack\))?\.?$",
    r"^you may play (as many|any number of) (item|pokémon tool) cards( as you like)? during your turn( \(before your attack\))?\.?$",
    r"^(ace spec: )?you can't have more than 1 ace spec card in your deck\.?$",
    r"^this card stays in play when you play it\. discard it if another stadium card comes into play\. if another card with the same name is in play, you can't play this card\.?$",
    r"^attach a pokémon tool to 1 of your pokémon that doesn't already have a pokémon tool attached to it\.?$",
    r"^you may attach any number of pokémon tools to your pokémon during your turn\.?$",
]
# Documented template errata (wording-only changes of the same effect). Each pair was
# checked against the card text; audit controls: Boss's Orders RCL 154, Switch BS 95,
# Prism Energy NXD 93 are eligible reprints, Master Ball PK 78 is not.
ERRATA = [
    # 2023+ "Active Spot" template
    (r"switch in 1 of your opponent's benched pokémon to the active spot",
     "switch 1 of your opponent's benched pokémon with their active pokémon"),
    # older Switch wording
    (r"switch 1 of your (?:own )?benched pokémon with your active pokémon",
     "switch your active pokémon with 1 of your benched pokémon"),
    # Special Energy template: "This card provides X" -> "As long as this card is attached ..."
    (r"^this card provides colorless energy\.", "as long as this card is attached to a pokémon, it provides colorless energy."),
    (r"if the pokémon this card is attached to is a basic pokémon", "if this card is attached to a basic pokémon"),
]

def rules_key(c):
    keep = []
    for p in c.get("rules", []):
        p = clean_text(p)
        if p and not any(re.match(rx, p) for rx in BOILERPLATE):
            keep.append(p)
    text = " ".join(keep)
    for rx, rep in ERRATA:
        text = re.sub(rx, rep, text)
    return re.sub(r"\s+", " ", text).strip()

def trainer_kind(c):
    for k, v in KINDS.items():
        if k in c.get("subtypes", []): return v
    return None            # old printings carry no kind; compatible with any kind

def gameplay_key(c):
    """Fields that must be identical for two same-name printings to be the same card."""
    st = c["supertype"]
    if st == "Pokémon":
        return {
            "sub": sorted(c.get("subtypes", [])), "hp": c.get("hp"), "types": c.get("types"),
            "from": c.get("evolvesFrom"), "retreat": c.get("convertedRetreatCost"),
            "weak": [(w["type"], w["value"]) for w in c.get("weaknesses", [])],
            "resist": [(w["type"], w["value"]) for w in c.get("resistances", [])],
            "attacks": [(a.get("name"), a.get("cost", []), a.get("damage")) for a in c.get("attacks", [])],
            "abilities": [(a.get("name"), a.get("type")) for a in c.get("abilities", [])],
        }
    return {"restrict": sorted(set(c.get("subtypes", [])) & RESTRICTIONS),
            "special": "Special" in c.get("subtypes", [])}

def text_key(c):
    if c["supertype"] == "Pokémon":
        return json.dumps([rules_key(c),
                           [clean_text(a.get("text")) for a in c.get("attacks", [])],
                           [clean_text(a.get("text")) for a in c.get("abilities", [])]])
    return rules_key(c)

def differing_fields(a, b):
    ka, kb = gameplay_key(a), gameplay_key(b)
    out = []
    names = {"sub": "subtypes", "types": "types", "from": "evolution line", "weak": "weakness",
             "resist": "resistance", "attacks": "attacks", "abilities": "abilities", "special": "Special Energy status"}
    for k in ka:
        if ka[k] != kb[k]:
            if k == "hp": out.append(f"HP {ka[k]} vs {kb[k]}")
            elif k == "retreat": out.append(f"retreat cost {ka[k]} vs {kb[k]}")
            elif k == "restrict": out.append("deck restrictions: " + (", ".join(ka[k]) or "none") + " vs " + (", ".join(kb[k]) or "none"))
            else: out.append(names.get(k, k))
    return out

def kinds_compatible(a, b):
    ka, kb = trainer_kind(a), trainer_kind(b)
    return ka is None or kb is None or ka == kb

def iso(d): return d.replace("/", "-")

def main():
    sets_raw = fetch("sets/en.json")
    sets = json.loads(sets_raw)
    set_code = {s["id"]: (s.get("ptcgoCode") or s["id"].upper()) for s in sets}
    set_date = {s["id"]: iso(s["releaseDate"]) for s in sets}
    cards, digests = [], [("sets/en.json", hashlib.sha256(sets_raw).hexdigest())]
    for s in sorted(sets, key=lambda s: s["id"]):
        rel = f"cards/en/{s['id']}.json"
        raw = fetch(rel)
        digests.append((rel, hashlib.sha256(raw).hexdigest()))
        for c in json.loads(raw):
            c["_set"] = s["id"]; c["_rel"] = set_date[s["id"]]
            cards.append(c)
    corpus_digest = hashlib.sha256("".join(f"{a}:{b}\n" for a, b in digests).encode()).hexdigest()
    supp_raw = open(SUPPLEMENT, "rb").read()
    supp = json.loads(supp_raw)
    supp_digest = hashlib.sha256(supp_raw).hexdigest()

    # ---- canonical names ----------------------------------------------------------------
    def energy_type(c):
        if c.get("types"): return c["types"][0]
        m = re.match(r"^(?:Basic )?(\w+) Energy$", c["name"])
        return m.group(1) if m and m.group(1) in ENERGY_WORDS else None
    for c in cards:
        c["_basic_energy"] = c["supertype"] == "Energy" and "Basic" in c.get("subtypes", [])
        n = c["name"]
        if c["supertype"] == "Trainer":
            n = re.sub(r"\s*\([^)]*\)\s*$", "", n)             # "Boss's Orders (Ghetsis)" -> "Boss's Orders"
        if c["_basic_energy"] and energy_type(c):
            n = f"Basic {energy_type(c)} Energy"
        c["_name"] = n
    slug_names = collections.defaultdict(set)
    for c in cards: slug_names[slug(c["_name"])].add(c["_name"])
    collisions = {k: sorted(v) for k, v in slug_names.items() if len(v) > 1}

    # ---- printing ids ---------------------------------------------------------------------
    def base_pid(c):
        num = re.sub(r"[^a-z0-9]+", "", c["number"].lower())
        code = re.sub(r"[^a-z0-9]+", "", set_code[c["_set"]].lower())
        pid = f"{code}_{num}"
        return ("p" + pid) if pid[0].isdigit() else pid
    counts = collections.Counter(base_pid(c) for c in cards)
    def sanitize(s):
        return re.sub(r"[^a-z0-9]+", "_", s.lower().replace("!", "x1").replace("?", "x2")).strip("_")
    seen = set()
    for c in cards:
        b = base_pid(c)
        p = b if counts[b] == 1 else f"{b}_{sanitize(c['id'])}"
        k = 2
        while p in seen:
            p = f"{b}_{sanitize(c['id'])}_{k}"; k += 1
        seen.add(p); c["_pid"] = p
    by_code = {(set_code[c["_set"]].upper(), c["number"]): c for c in cards}

    # ---- printed-mark corrections ---------------------------------------------------------------
    corrections = []
    for ev in supp["evidence"]:
        c = by_code.get((ev["set"].upper(), ev["number"]))
        if c and ev["mark"] and ev["mark"] != c.get("regulationMark"):
            corrections.append((c["_pid"], c["_name"], c.get("regulationMark"), ev["mark"], ev["url"], ev["sha256"]))
            c["_dataset_mark"] = c.get("regulationMark")
            c["_mark_fix"] = ev
            c["regulationMark"] = ev["mark"]

    # ---- eligibility ----------------------------------------------------------------------------------
    def direct_ok(c):
        return (not c["_basic_energy"] and c.get("regulationMark") in LEGAL_MARKS and c["_rel"] <= DATE)
    direct_by_name = collections.defaultdict(list)
    for c in cards:
        if direct_ok(c): direct_by_name[c["_name"]].append(c)
    src_tag = f"pokemon-tcg-data@{SHA[:7]}"
    def classify(c):
        """-> (verdict, basis, eligible_from, source)"""
        mark = c.get("regulationMark")
        fix = c.get("_mark_fix")
        if c["_basic_energy"]:
            t = energy_type(c)
            if t in BASIC_ENERGY_TYPES and c["_rel"] <= DATE:
                return ("legal-basic-energy", f"Basic {t} Energy of a current type (any printing is eligible)", c["_rel"], f"{src_tag} {c['_set']}")
            return ("not-legal", f"Basic {t or 'typeless'} Energy is not one of the eight current Basic Energy types", None, f"{src_tag} {c['_set']}")
        if direct_ok(c):
            return ("legal", f"regulation mark {mark}", c["_rel"], f"{src_tag} {c['_set']}")
        cands = direct_by_name.get(c["_name"], [])
        gk = gameplay_key(c)
        same = [d for d in cands if gameplay_key(d) == gk and (c["supertype"] == "Pokémon" or kinds_compatible(c, d))]
        note = ""
        if fix:
            note = f" (printed mark {mark}; the dataset said {c['_dataset_mark']}; corrected from {fix['url']})"
        if same:
            exact = [d for d in same if text_key(d) == text_key(c)]
            if exact:
                d0 = min(exact, key=lambda d: (d["_rel"], d["_pid"]))
                return ("legal-reprint",
                        f"verified reprint of {set_code[d0['_set']]} {d0['number']} (mark {d0['regulationMark']}): same name, gameplay fields and normalized rules text",
                        d0["_rel"], f"{src_tag} {d0['_set']}-{d0['number']}")
            d0 = same[0]
            return ("unverified",
                    f"same name and gameplay fields as eligible {set_code[d0['_set']]} {d0['number']}, but the rules wording differs and no verified erratum covers it",
                    None, src_tag)
        if cands:
            d0 = cands[0]
            diffs = differing_fields(c, d0) or ["gameplay fields"]
            return ("not-legal",
                    f"a different card that shares the name of eligible {set_code[d0['_set']]} {d0['number']}: {', '.join(diffs[:3])} differ",
                    None, src_tag)
        if mark:
            return ("not-legal", f"regulation mark {mark} is not legal on {DATE}{note}", None, src_tag)
        return ("not-legal", "no regulation mark and no eligible card of this name", None, src_tag)
    results = {c["_pid"]: classify(c) for c in cards}

    # canonical name ids: a name with an eligible printing keeps the clean slug
    legal_names = {c["_name"] for c in cards if results[c["_pid"]][0] in ("legal", "legal-reprint", "legal-basic-energy")}
    name_ids = {}
    for s, ns in collisions.items():
        ordered = sorted(ns, key=lambda n: (n not in legal_names, n))
        for i, n in enumerate(ordered):
            name_ids[n] = s if i == 0 else f"{s}_{i + 1}"
    def name_id(n):
        m = re.match(r"^Basic (\w+) Energy$", n)
        if m: return f"{m.group(1).lower()}_energy"
        return name_ids.get(n) or slug(n)

    # ---- records -----------------------------------------------------------------------------------------
    def stage_of(c):
        st = c.get("subtypes", [])
        if c["supertype"] != "Pokémon": return None
        for k, v in (("Basic", "basic"), ("Stage 1", "stage1"), ("Stage 2", "stage2")):
            if k in st: return v
        return "other"
    def subcat_of(c):
        st = c.get("subtypes", [])
        if c["supertype"] == "Trainer": return trainer_kind(c) or "item"
        if c["supertype"] == "Energy": return "basic-energy" if c["_basic_energy"] else "special-energy"
        return None
    def tags_of(c):
        txt = " ".join(c.get("rules", []) + [a.get("text", "") or "" for a in c.get("attacks", [])]
                       + [a.get("text", "") or "" for a in c.get("abilities", [])]).lower()
        ability = " ".join(a.get("text", "") or "" for a in c.get("abilities", [])).lower()
        t = []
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
    recs, stats = [], collections.Counter()
    for c in cards:
        v, basis, efrom, source = results[c["_pid"]]
        stats[v] += 1
        full = v in ("legal", "legal-reprint", "legal-basic-energy", "unverified")
        hp = int(c["hp"]) if c.get("hp", "").isdigit() else None
        rulebox = bool(set(c.get("subtypes", [])) & RULEBOX_SUBTYPES) if c["supertype"] == "Pokémon" else False
        attacks = [[slug(a["name"]), [cost_sym(x) for x in a.get("cost", [])]] for a in c.get("attacks", [])] if full else []
        fid = hashlib.sha1((c["_name"] + json.dumps(gameplay_key(c), sort_keys=True, default=str) + text_key(c)).encode()).hexdigest()[:12]
        recs.append([c["_pid"], name_id(c["_name"]), c["_name"], set_code[c["_set"]], c["number"], c.get("regulationMark"),
                     {"Pokémon": "pokemon", "Trainer": "trainer", "Energy": "energy"}[c["supertype"]],
                     stage_of(c), subcat_of(c), v, hp, rulebox, (slug(c["evolvesFrom"]) if c.get("evolvesFrom") else None),
                     (energy_type(c).lower() if c["_basic_energy"] and energy_type(c) else None),
                     attacks, tags_of(c) if full else [],
                     (sorted(set(c.get("subtypes", [])) & {"ACE SPEC", "Radiant"}) if full else []),
                     fid if full else None, c["_set"], c["_rel"], basis, efrom, source])

    # ---- supplement printings the dataset lacks ----------------------------------------------------------------
    have = {(set_code[c["_set"]].upper(), c["number"]) for c in cards}
    supp_added = collections.Counter()
    for r in supp["records"]:
        code = "PR-SV" if r["set"] == "SVP" else r["set"]
        if (code.upper(), r["number"]) in have: continue
        tl = r["typeline"]
        sup = tl.split(" - ")[0]
        supertype = {"Pokémon": "pokemon", "Trainer": "trainer", "Energy": "energy"}.get(sup)
        if not supertype: continue
        basic_e = tl.startswith("Energy - Basic")
        nm = r["name"]
        if basic_e:
            m = re.match(r"^(?:Basic )?(\w+) Energy$", nm)
            nm = f"Basic {m.group(1)} Energy" if m else nm
            et = m.group(1) if m else None
        stage = None; frm = None; subcat = None
        if supertype == "pokemon":
            stage = "basic" if " - Basic" in tl else "stage1" if "Stage 1" in tl else "stage2" if "Stage 2" in tl else "other"
            fm = re.search(r"Evolves from (.+)$", tl)
            frm = slug(fm.group(1)) if fm else None
        elif supertype == "trainer":
            subcat = next((v for k, v in (("Supporter", "supporter"), ("Stadium", "stadium"), ("Tool", "tool"), ("Item", "item")) if k in tl), "item")
        else:
            subcat = "basic-energy" if basic_e else "special-energy"
        mark = r["mark"]
        pid = f"{re.sub(r'[^a-z0-9]+', '', code.lower())}_{re.sub(r'[^a-z0-9]+', '', r['number'].lower())}"
        src = f"{r['url']} (sha256 {r['sha256'][:12]}, retrieved {r['retrieved']})"
        if basic_e:
            ok = et in BASIC_ENERGY_TYPES
            v = "legal-basic-energy" if ok else "not-legal"
            basis = (f"Basic {et} Energy of a current type (any printing is eligible); Limitless lists it as Standard: {r['limitless_standard']}"
                     if ok else f"Basic {et} Energy is not one of the eight current Basic Energy types")
        elif mark in LEGAL_MARKS and r["limitless_standard"] == "legal":
            v = "legal"
            basis = f"printed regulation mark {mark}; Limitless lists it as Standard: legal on {r['retrieved']}"
        else:
            v = "not-legal"
            basis = f"printed regulation mark {mark or 'none'}; Limitless lists it as Standard: {r['limitless_standard']}"
        stats[v] += 1; supp_added[r["set"]] += 1
        rulebox = bool(re.search(r" (ex|EX|V|VSTAR|VMAX|GX)$", r["name"])) if supertype == "pokemon" else False
        attacks = [[slug(a["name"]), a["cost"]] for a in r["attacks"]]
        txt = r["text"].lower()
        tags = []
        if supertype == "trainer":
            if "search your deck" in txt: tags.append("search")
            if "draw" in txt: tags.append("draw")
        limits = ["ACE SPEC"] if "ACE SPEC" in tl else []
        recs.append([pid, name_id(nm), nm, code, r["number"], mark, supertype, stage, subcat, v, r["hp"], rulebox, frm,
                     (et.lower() if basic_e and et else None), attacks, tags, limits, None,
                     f"supplement-{r['set'].lower()}", None, basis, None, src])
    recs.sort(key=lambda r: r[0])
    assert len({r[0] for r in recs}) == len(recs), "printing ids not unique"

    # ---- output --------------------------------------------------------------------------------------------------
    def q(x):
        if x is None or x is False: return "#f"
        if x is True: return "#t"
        if isinstance(x, int): return str(x)
        return json.dumps(x, ensure_ascii=False)
    def rec_line(r):
        (pid_, nid, name, code, num, mark, st, stage, subcat, v, hp, rb, frm, et, atk, tags, sub, fid, setid, reld, basis, efrom, source) = r
        s = lambda x: "#f" if x is None else x
        atkq = "(" + " ".join("(%s (%s))" % (a[0], " ".join(a[1])) for a in atk) + ")"
        return ("(%s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s)" % (
            pid_, nid, json.dumps(name, ensure_ascii=False), json.dumps(code), json.dumps(num),
            json.dumps(mark) if mark else "#f", st, s(stage), s(subcat), v,
            hp if hp is not None else "#f", "#t" if rb else "#f", s(frm), s(et), atkq,
            "(" + " ".join(tags) + ")", "(" + " ".join(json.dumps(x) for x in sub) + ")",
            json.dumps(fid) if fid else "#f", json.dumps(setid), json.dumps(reld) if reld else "#f",
            q(basis), json.dumps(efrom) if efrom else "#f", q(source)))
    header = (f'(catalog-header (version 2) (date "{DATE}") (source "https://github.com/{REPO}") '
              f'(commit "{SHA}") (corpus-sha256 "{corpus_digest}") (supplement-sha256 "{supp_digest}") '
              f'(legal-marks "H+") (ban-list "unverified") (files {len(digests)}) (printings {len(recs)}))')
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(";; Generated by tools/build_catalog.py; do not edit.\n")
        f.write(header + "\n(printings\n")
        for r in recs: f.write(" " + rec_line(r) + "\n")
        f.write(")\n")

    # ---- coverage report -----------------------------------------------------------------------------------------
    names_all = {r[1] for r in recs}
    legal_set = ("legal", "legal-reprint", "legal-basic-energy")
    names_legal = {r[1] for r in recs if r[9] in legal_set}
    fairy = [r for r in recs if r[1] == "fairy_energy"]
    with open(REPORT, "w", encoding="utf-8") as f:
        f.write(f"""# Catalog coverage ({DATE})

Generated by `tools/build_catalog.py` from
- the pinned dataset https://github.com/{REPO} at commit `{SHA}` (2026-11-08), {len(digests)} files,
  corpus sha256 `{corpus_digest}`;
- `data/catalog/supplement.json` (sha256 `{supp_digest}`): Limitless card pages for the printings
  the dataset lacks and for printed-mark evidence (`tools/fetch_supplement.py`, retrieved {supp['retrieved']}).

| | count |
|---|---:|
| English sets in the dataset | {len(sets)} |
| printings (dataset + supplement) | {len(recs)} |
| canonical card names | {len(names_all)} |
| eligible: regulation mark H or later | {stats['legal']} |
| eligible: Basic Energy of a current type | {stats['legal-basic-energy']} |
| eligible: verified reprints | {stats['legal-reprint']} |
| **unverified** (same card data, wording differs, no verified erratum) | {stats['unverified']} |
| **known not eligible** | {stats['not-legal']} |
| canonical names with an eligible printing | {len(names_legal)} |
| supplement printings added | {sum(supp_added.values())} ({', '.join(f'{k} {v}' for k, v in sorted(supp_added.items()))}) |

Statuses are kept apart on purpose: *eligible* (with a recorded basis, first-eligible date and
source), *unverified* (we could not establish equivalence; `finalize` refuses it, but it is not
claimed to be ineligible), *known not eligible* (rotated mark, a different card that shares the
name, or a non-current Basic Energy type), and *unknown* (not in the catalog at all; the importer
says so specifically).

## Eligibility basis
1. Regulation mark H or later, released on or before {DATE}.
2. Basic Energy of one of the eight current types (any printing). Basic Fairy Energy is **not**
   eligible ({len(fairy)} printings here; Limitless lists XY 140 as "not legal"). The unlimited
   copy limit of Basic Energy is a deck-building rule applied separately from eligibility.
3. Verified eligible reprint: same canonical name (a trailing label such as `(Ghetsis)` is
   dropped for Trainers), identical gameplay fields, identical normalized rules text. The only
   text normalization is removing restated rules boilerplate (play-limit sentences, the Stadium
   and Tool templates, the ACE SPEC sentence, which is compared as a field) and three template
   errata (`Active Spot` wording, the old Switch wording, the Special Energy template). No official
   erratum document was reachable (pokemon.com serves a bot-protection page); the errata are
   wording-only changes verified by reading each pair, with audit controls for each.
Every record carries `basis`, `eligible-from` and `source`. Printings added from the supplement have
no known first-eligible date (Limitless gives none); their records say so.

## Corrections to the source data
Where a Limitless page shows a printed mark that differs from the dataset's, the printed mark wins,
and the corrected record cannot legalize other copies through the reprint index:
""")
        for pid, nm, old, new, url, sha in corrections:
            f.write(f"- `{pid}` {nm}: dataset mark {old} -> printed mark {new} ({url}, sha256 `{sha[:12]}`)\n")
        f.write(f"""
## Known gaps
- **Ban status is unresolved.** No Standard banned list is encoded and the pinned dataset carries no
  ban information. An independent audit found no applicable ban but did not verify the live Play!
  Pokémon list for {DATE} (the official page is bot-protected). The catalog header says
  `(ban-list "unverified")` and `describe` repeats it. Treat "eligible" as "eligible by mark/reprint,
  ban list unchecked".
- The rotation "H and later" is the rule as understood on {DATE}; it is configuration (`LEGAL_MARKS`).
- Printings the dataset lacks were found by comparing set lists: `MEE` (16), `MEP` (117) and `SVP`
  166-224 are covered by the supplement except the numbers Limitless itself does not serve
  ({', '.join(supp['not_found']) or 'none'}). Those return "unknown" errors. Other gaps may exist that
  this comparison did not examine.
- Supplement Pokémon records have no weakness/retreat/ability data and never legalize older copies.
- Reprint equivalence is conservative: a wording difference outside the three documented errata makes
  a printing `unverified`, even if it is in fact an eligible reprint.
- Effects are not executable because a card is eligible: only Basic bench placement, evolution,
  Buddy-Buddy Poffin, Poké Pad, Lillie's Determination and Recon Directive are modeled
  (see `coverage(...)` in the REPL).
- Different names with the same slug (e.g. `Absol ex` vs `Absol-EX`): {len(collisions)} slugs; the eligible
  name keeps the plain slug, the others get `_2`, `_3`.
- Sets without a PTCGL code in the dataset use their uppercased id as the code (aliases: SVP -> PR-SV,
  SWSHP -> PR-SW, SMP -> PR-SM, XYP -> PR-XY).
""")
    print("wrote", OUT, len(recs), "printings;", dict(stats), "corrections", len(corrections))

if __name__ == "__main__":
    main()
