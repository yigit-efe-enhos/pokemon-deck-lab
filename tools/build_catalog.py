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
import hashlib, html, json, os, re, sys, unicodedata, urllib.request, collections, datetime

REPO = "PokemonTCG/pokemon-tcg-data"
SHA = "90f27d0e14cefe48ccb2b8922a7a356b2fcf0072"        # commit of 2026-11-08 ("Add Delta Reign (me6)")
DATE = "2026-11-28"                                      # eligibility is evaluated as of this date
LEGAL_MARKS = set("HIJKLMNOPQRSTUVWXYZ")                  # Standard: regulation marks H and later
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, ".cache", "ptcg-data", SHA)
OUT = os.path.join(ROOT, "data", "catalog", f"standard-{DATE}.rktd")
REPORT = os.path.join(ROOT, "data", "catalog", "COVERAGE.md")
SUPPLEMENT = os.path.join(ROOT, "data", "catalog", "supplement.json")
OBSERVED = "2026-11-08"                                   # date of the pinned dataset commit

BASIC_ENERGY_TYPES = ["Grass", "Fire", "Water", "Lightning", "Psychic", "Fighting", "Darkness", "Metal"]
ENERGY_WORDS = BASIC_ENERGY_TYPES + ["Fairy"]
RESTRICTIONS = {"ACE SPEC", "Prism Star", "Radiant"}                  # deck-building restrictions
KINDS = {"Item": "item", "Supporter": "supporter", "Stadium": "stadium",
         "Pokémon Tool": "tool", "Technical Machine": "tool"}
RULEBOX_SUBTYPES = {"ex", "EX", "GX", "V", "VSTAR", "VMAX", "MEGA", "TAG TEAM", "Radiant", "Prism Star", "V-UNION", "LEGEND"}

# Collector-number corrections verified against card faces (Limitless pages kept as evidence in
# supplement.json): the dataset numbers Antique Cover Fossil 60, but its card face says BLK 80 and
# BLK 60 is Escavalier.
NUMBER_CORRECTIONS = {"zsv10pt5-80": ("80", "Antique Cover Fossil", ("BLK", "80"), ("BLK", "60", "Escavalier"))}

# Evolution lines the dataset leaves out, restored only where a card face (Limitless page kept as
# evidence) shows the predecessor. A source record whose predecessor cannot be established (e.g. the
# dataset's "Antiuqe Plume Fossil" on Archen WHT 50/131, where Limitless also has an empty link) is NOT
# guessed: it stays unresolved and the engine refuses to use it.
EVOLVES_FIXES = {"me55-96": ("Zorua", ("30C", "96"))}

# Sets that deliberately share a PTCGL code (a main set and its "classic collection"); a set/number
# collision between them is resolved by name, anything else is a conflict the build refuses.
SIBLING_SETS = [{"me55", "me55c"}, {"cel25", "cel25c"}]

# Sourced rulings. The official TCG errata restates these cards by name, so older printings play as
# the current text. Source: Pokémon TCG Errata (version of 2026-01-22 per audit 5cac7ca; the PDF
# carries no machine-readable date), retrieved 2026-11-29. Excerpts: data/catalog/rulings/.
ERRATA_URL = "https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/trading-card-game/tcg_errata.pdf"
RULINGS = {
    "Rare Candy": "errata: skipping Stage 1, not on the first turn, not on a Pokémon played this turn; every older printing plays as the current text",
    "Pokémon Catcher": "errata: now requires a coin flip, so every older printing plays as the current coin-flip text",
}
# Handbook 4.1.2 (issue of 2026-05-21): newly released cards become legal on the second Friday
# following the US market release date. Applied to the dataset's release date for sets released in
# the handbook's era; earlier sets and promos have no derived first-eligible date.
HANDBOOK_URL = "https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/play-pokemon/rules/play-pokemon-tcg-tournament-handbook-en.pdf"
HANDBOOK_RULE_FROM = "2026-01-01"
PROMO_SERIES = {"svp", "swshp", "smp", "xyp", "bwp", "hsp", "dpp", "np", "basep", "mep"}
# A date reported by the audit from the official promo legality schedule (not re-fetched: the page is
# bot-protected here). Kept only where an independent audit verified it.
REPORTED_DATES = {("MEP", "117"): ("2026-11-20", "official Promo Card Legality Status page (https://www.pokemon.com/us/pokemon-tcg-promo-card-legality-status), reported by audit 5cac7ca; not re-fetched here")}

def second_friday_after(release_iso):
    d = datetime.date.fromisoformat(release_iso)
    first = d + datetime.timedelta(days=((4 - d.weekday()) % 7) or 7)
    return (first + datetime.timedelta(days=7)).isoformat()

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

def ident(name):
    """Canonical display identity: NFC, single spaces, and no space before a gender sign, so
    "Nidoran ♀" and "Nidoran♀" are one name while Nidoran♂ stays a different one."""
    s = re.sub(r"\s+", " ", unicodedata.normalize("NFC", name)).strip()
    return re.sub(r" +([♀♂])", r"\1", s)

def slug(name):
    name = ident(name).replace("♀", " female").replace("♂", " male")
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

def check_conflicts(cards, set_code):
    """Set/number conflicts: two printings claiming the same PTCGL code and number. Allowed only
    between sibling sets that deliberately share a code (resolved by name at import); anything else
    means one of the records is mislabeled. -> (sibling_keys, unexplained [(key, [(id, name)])])"""
    groups = collections.defaultdict(list)
    for c in cards:
        groups[(set_code[c["_set"]].upper(), re.sub(r"^0+(?=\d)", "", c["number"].upper()))].append(c)
    siblings, conflicts = [], []
    for key, cs in groups.items():
        if len(cs) < 2: continue
        sets_in = {c["_set"] for c in cs}
        within_siblings = any(sets_in <= s for s in SIBLING_SETS)
        if within_siblings and (len(sets_in) == 1 or len({c["_name"] for c in cs}) == len(cs)):
            siblings.append(key)
        else:
            conflicts.append((key, [(c["id"], c["_name"]) for c in cs]))
    return siblings, conflicts

def selftest():
    """Offline checks of the conflict detector: the BLK 60 mislabel must be caught, sibling sets must not be."""
    codes = {"zsv10pt5": "BLK", "me55": "30C", "me55c": "30C", "sv1": "SVI"}
    def card(i, sid, num, name): return {"id": i, "_set": sid, "number": num, "_name": name}
    bad = [card("zsv10pt5-60", "zsv10pt5", "60", "Escavalier"), card("zsv10pt5-80", "zsv10pt5", "60", "Antique Cover Fossil")]
    _, conflicts = check_conflicts(bad, codes)
    assert [k for k, _ in conflicts] == [("BLK", "60")], conflicts
    sib = [card("me55-106", "me55", "106", "Zacian"), card("me55c-106", "me55c", "106", "Shining Celebi")]
    s, conflicts = check_conflicts(sib, codes)
    assert s == [("30C", "106")] and not conflicts
    twin = [card("sv1-1", "sv1", "001", "A"), card("sv1-1b", "sv1", "1", "B")]       # leading zeros are the same number
    assert check_conflicts(twin, codes)[1], "leading-zero twins must conflict"
    assert ident("Nidoran ♀") == ident("Nidoran♀") != ident("Nidoran♂")
    assert slug("Nidoran ♀") == slug("Nidoran♀") == "nidoran_female" and slug("Nidoran♂") == "nidoran_male"
    print("selftest ok")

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
    ev_by = {(e["set"], e["number"]): e for e in supp["evidence"]}
    evolves_fixes = []
    for c in cards:
        fix = EVOLVES_FIXES.get(c["id"])
        if not fix: continue
        want, (code, num) = fix
        e = ev_by.get((code, num))
        assert e and re.search(r"Evolves from " + re.escape(want) + r"$", e["typeline"]), f"no card-face evidence that {c['id']} evolves from {want}"
        evolves_fixes.append((c["id"], c["name"], c.get("evolvesFrom"), want, e["url"]))
        c["evolvesFrom"] = want
    number_fixes = []
    for c in cards:
        fix = NUMBER_CORRECTIONS.get(c["id"])
        if not fix: continue
        new, name, good, bad = fix
        e_good, e_bad = ev_by.get((good[0], good[1])), ev_by.get((bad[0], bad[1]))
        assert e_good and e_good["name"] == name == c["name"], f"no evidence that {c['id']} is {good}"
        assert e_bad and e_bad["name"] == bad[2], f"no evidence that {bad[:2]} is {bad[2]}"
        number_fixes.append((c["id"], c["name"], c["number"], new, e_good["url"], e_bad["url"]))
        c["_dataset_number"] = c["number"]; c["number"] = new

    # ---- canonical names ----------------------------------------------------------------
    def energy_type(c):
        if c.get("types"): return c["types"][0]
        m = re.match(r"^(?:Basic )?(\w+) Energy$", c["name"])
        return m.group(1) if m and m.group(1) in ENERGY_WORDS else None
    for c in cards:
        c["_basic_energy"] = c["supertype"] == "Energy" and "Basic" in c.get("subtypes", [])
        n = ident(c["name"])
        if c["supertype"] == "Trainer":
            n = re.sub(r"\s*\([^)]*\)\s*$", "", n)             # "Boss's Orders (Ghetsis)" -> "Boss's Orders"
        if c["_basic_energy"] and energy_type(c):
            n = f"Basic {energy_type(c)} Energy"
        c["_name"] = n
    # Supplement printings take part in naming: they must not collide with, or split from, dataset names.
    def supp_canon(r):
        if r["typeline"].startswith("Energy - Basic"):
            m = re.match(r"^(?:Basic )?(\w+) Energy$", ident(r["name"]))
            return f"Basic {m.group(1)} Energy" if m else ident(r["name"])
        return ident(r["name"])
    def supp_is_legal(r):
        if r["typeline"].startswith("Energy - Basic"):
            m = re.match(r"^(?:Basic )?(\w+) Energy$", ident(r["name"]))
            return bool(m and m.group(1) in BASIC_ENERGY_TYPES)
        return r["mark"] in LEGAL_MARKS and r["limitless_standard"] == "legal"
    # Names that differ only in letter case are one name ("Ho-Oh" / "Ho-oh"); keep the spelling used by an
    # eligible printing, else the most common one.
    spell = collections.defaultdict(collections.Counter)
    for c in cards:
        spell[c["_name"].casefold()][c["_name"]] += 1 + (3 if c.get("regulationMark") in LEGAL_MARKS else 0)
    for r in supp["records"]:
        spell[supp_canon(r).casefold()][supp_canon(r)] += 1 + (3 if supp_is_legal(r) else 0)
    display = {k: sorted(v.items(), key=lambda kv: (-kv[1], kv[0]))[0][0] for k, v in spell.items()}
    for c in cards: c["_name"] = display[c["_name"].casefold()]
    slug_names = collections.defaultdict(set)
    for c in cards: slug_names[slug(c["_name"])].add(c["_name"])
    for r in supp["records"]: slug_names[slug(display[supp_canon(r).casefold()])].add(display[supp_canon(r).casefold()])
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
    sibling_collisions, conflicts = check_conflicts(cards, set_code)
    if conflicts:
        for key, cs in conflicts: print("CONFLICT", key, cs)
        sys.exit("set/number conflicts the build cannot explain (see CONFLICT lines)")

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
    def first_elig(c):
        """-> (date or None, basis): the first day this printing could be played in sanctioned
        Standard, kept apart from its release date and from the day a source was read."""
        key = (set_code[c["_set"]].upper(), c["number"])
        if key in REPORTED_DATES:
            d, why = REPORTED_DATES[key]
            return (d, f"reported: {why}")
        if c["_set"] in PROMO_SERIES:
            return (None, "promo: the first tournament-eligible day comes from the monthly promo legality schedule and is not recorded")
        if c["_rel"] >= HANDBOOK_RULE_FROM:
            return (second_friday_after(c["_rel"]),
                    f"Tournament Handbook 4.1.2 (issue of 2026-05-21): the second Friday following the US market release; the dataset's release date {c['_rel']} is used as that date")
        return (None, "not derived: the handbook rule is applied only to releases from " + HANDBOOK_RULE_FROM)
    def classify(c):
        """-> (verdict, basis, eligible_from, eligible_from_basis, source)"""
        mark = c.get("regulationMark")
        fix = c.get("_mark_fix")
        if c["_basic_energy"]:
            t = energy_type(c)
            if t in BASIC_ENERGY_TYPES and c["_rel"] <= DATE:
                d, db = first_elig(c)
                return ("legal-basic-energy", f"Basic {t} Energy of a current type (any printing is eligible)", d, db, f"{src_tag} {c['_set']}")
            return ("not-legal", f"Basic {t or 'typeless'} Energy is not one of the eight current Basic Energy types", None, None, f"{src_tag} {c['_set']}")
        if direct_ok(c):
            d, db = first_elig(c)
            return ("legal", f"regulation mark {mark}", d, db, f"{src_tag} {c['_set']}")
        cands = direct_by_name.get(c["_name"], [])
        gk = gameplay_key(c)
        same = [d for d in cands if gameplay_key(d) == gk and (c["supertype"] == "Pokémon" or kinds_compatible(c, d))]
        note = ""
        if fix:
            note = f" (printed mark {mark}; the dataset said {c['_dataset_mark']}; corrected from {fix['url']})"
        if same and c["_name"] in RULINGS:
            d0 = min(same, key=lambda d: (d["_rel"], d["_pid"]))
            d, db = first_elig(d0)
            return ("legal-reprint",
                    f"sourced ruling ({RULINGS[c['_name']]}; {ERRATA_URL}): plays as {set_code[d0['_set']]} {d0['number']} (mark {d0['regulationMark']})",
                    d, db, ERRATA_URL)
        if same:
            exact = [d for d in same if text_key(d) == text_key(c)]
            if exact:
                d0 = min(exact, key=lambda d: (d["_rel"], d["_pid"]))
                d, db = first_elig(d0)
                return ("legal-reprint",
                        f"verified reprint of {set_code[d0['_set']]} {d0['number']} (mark {d0['regulationMark']}): same name, gameplay fields and normalized rules text",
                        d, db, f"{src_tag} {d0['_set']}-{d0['number']}")
            d0 = same[0]
            return ("unverified",
                    f"same name and gameplay fields as eligible {set_code[d0['_set']]} {d0['number']}, but the rules wording differs and no verified erratum covers it",
                    None, None, src_tag)
        if cands:
            d0 = cands[0]
            diffs = differing_fields(c, d0) or ["gameplay fields"]
            return ("not-legal",
                    f"a different card that shares the name of eligible {set_code[d0['_set']]} {d0['number']}: {', '.join(diffs[:3])} differ{note}",
                    None, None, src_tag)
        if mark:
            return ("not-legal", f"regulation mark {mark} is not legal on {DATE}{note}", None, None, src_tag)
        return ("not-legal", "no regulation mark and no eligible card of this name", None, None, src_tag)
    def classify_dated(c):
        r = classify(c)
        v, basis, d, db, src = r
        if v in ("legal", "legal-reprint", "legal-basic-energy") and d and d > DATE:
            return ("not-legal", f"released {c['_rel']} but not tournament-eligible until {d}, after {DATE}", d, db, src)
        return r
    results = {c["_pid"]: classify_dated(c) for c in cards}

    # canonical name ids: a name with an eligible printing keeps the clean slug
    legal_names = {c["_name"] for c in cards if results[c["_pid"]][0] in ("legal", "legal-reprint", "legal-basic-energy")}
    legal_names |= {display[supp_canon(r).casefold()] for r in supp["records"] if supp_is_legal(r)}
    name_ids = {}
    for s, ns in collisions.items():
        ordered = sorted(ns, key=lambda n: (n not in legal_names, n))
        for i, n in enumerate(ordered):
            name_ids[n] = s if i == 0 else f"{s}_{i + 1}"
    def name_id(n):
        m = re.match(r"^Basic (\w+) Energy$", n)
        if m: return f"{m.group(1).lower()}_energy"
        # a Special Energy that happens to be called "<Type> Energy" is a different card from Basic <Type> Energy
        m = re.match(r"^(\w+) Energy$", n)
        if m and m.group(1) in ENERGY_WORDS: return f"{m.group(1).lower()}_energy_special"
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
        v, basis, efrom, efrom_basis, source = results[c["_pid"]]
        stats[v] += 1
        full = v in ("legal", "legal-reprint", "legal-basic-energy", "unverified")
        hp = int(c["hp"]) if c.get("hp", "").isdigit() else None
        rulebox = bool(set(c.get("subtypes", [])) & RULEBOX_SUBTYPES) if c["supertype"] == "Pokémon" else False
        attacks = [[slug(a["name"]), [cost_sym(x) for x in a.get("cost", [])]] for a in c.get("attacks", [])] if full else []
        fid = hashlib.sha1((c["_name"] + json.dumps(gameplay_key(c), sort_keys=True, default=str) + text_key(c)).encode()).hexdigest()[:12]
        recs.append([c["_pid"], name_id(c["_name"]), c["_name"], set_code[c["_set"]], c["number"], c.get("regulationMark"),
                     {"Pokémon": "pokemon", "Trainer": "trainer", "Energy": "energy"}[c["supertype"]],
                     stage_of(c), subcat_of(c), v, hp, rulebox, (slug(ident(c["evolvesFrom"])) if c.get("evolvesFrom") else None),
                     (energy_type(c).lower() if c["_basic_energy"] and energy_type(c) else None),
                     attacks, tags_of(c) if full else [],
                     (sorted(set(c.get("subtypes", [])) & {"ACE SPEC", "Radiant"}) if full else []),
                     fid if full else None, c["_set"], c["_rel"], basis, efrom, source, efrom_basis, OBSERVED])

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
        nm = display[supp_canon(r).casefold()]
        if basic_e:
            m = re.match(r"^(?:Basic )?(\w+) Energy$", nm)
            et = m.group(1) if m else None
        stage = None; frm = None; subcat = None
        if supertype == "pokemon":
            stage = "basic" if " - Basic" in tl else "stage1" if "Stage 1" in tl else "stage2" if "Stage 2" in tl else "other"
            fm = re.search(r"Evolves from (.+)$", tl)
            frm = slug(ident(html.unescape(fm.group(1)))) if fm else None
        elif supertype == "trainer":
            subcat = next((v for k, v in (("Supporter", "supporter"), ("Stadium", "stadium"), ("Tool", "tool"), ("Item", "item")) if k in tl), "item")
        else:
            subcat = "basic-energy" if basic_e else "special-energy"
        mark = r["mark"]
        rep = REPORTED_DATES.get((r["set"], r["number"]))
        sd = rep[0] if rep else None
        sdb = (f"reported: {rep[1]}" if rep else
               f"not recorded: Limitless only shows the state on {r['retrieved']}, which cannot establish an earlier first-eligible day")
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
                     f"supplement-{r['set'].lower()}", None, basis, sd, src, sdb, r["retrieved"]])
    recs.sort(key=lambda r: r[0])
    assert len({r[0] for r in recs}) == len(recs), "printing ids not unique"

    # ---- output --------------------------------------------------------------------------------------------------
    def q(x):
        if x is None or x is False: return "#f"
        if x is True: return "#t"
        if isinstance(x, int): return str(x)
        return json.dumps(x, ensure_ascii=False)
    def rec_line(r):
        (pid_, nid, name, code, num, mark, st, stage, subcat, v, hp, rb, frm, et, atk, tags, sub, fid, setid, reld, basis, efrom, source, efbasis, observed) = r
        s = lambda x: "#f" if x is None else x
        atkq = "(" + " ".join("(%s (%s))" % (a[0], " ".join(a[1])) for a in atk) + ")"
        return ("(%s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s)" % (
            pid_, nid, json.dumps(name, ensure_ascii=False), json.dumps(code), json.dumps(num),
            json.dumps(mark) if mark else "#f", st, s(stage), s(subcat), v,
            hp if hp is not None else "#f", "#t" if rb else "#f", s(frm), s(et), atkq,
            "(" + " ".join(tags) + ")", "(" + " ".join(json.dumps(x) for x in sub) + ")",
            json.dumps(fid) if fid else "#f", json.dumps(setid), json.dumps(reld) if reld else "#f",
            q(basis), json.dumps(efrom) if efrom else "#f", q(source), q(efbasis), json.dumps(observed)))
    header = (f'(catalog-header (version 3) (date "{DATE}") (source "https://github.com/{REPO}") '
              f'(commit "{SHA}") (corpus-sha256 "{corpus_digest}") (supplement-sha256 "{supp_digest}") '
              f'(legal-marks "H+") (ban-list "unverified") (files {len(digests)}) (printings {len(recs)}))')
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(";; Generated by tools/build_catalog.py; do not edit.\n")
        f.write(header + "\n(printings\n")
        for r in recs: f.write(" " + rec_line(r) + "\n")
        f.write(")\n")

    # ---- evolution predecessors that do not resolve to any Pokémon name in the catalog --------------------------
    poke_names = {r[1] for r in recs if r[6] == "pokemon"}
    trainer_names = {r[1] for r in recs if r[6] == "trainer"}
    special_lines = [r for r in recs if r[12] and r[12] in trainer_names]                 # Fossil-style lines: a Trainer is the predecessor
    unresolved = [r for r in recs if (r[12] and r[12] not in poke_names and r[12] not in trainer_names)
                  or (not r[12] and r[6] == "pokemon" and r[7] in ("stage1", "stage2"))]
    unresolved_eligible = [r for r in unresolved if r[9] in ("legal", "legal-reprint", "legal-basic-energy")]
    unresolved_keys = collections.Counter(r[12] for r in unresolved)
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
   errata (`Active Spot` wording, the old Switch wording, the Special Energy template); these are
   wording-only changes verified by reading each pair, with audit controls for each. Separately, two
   *sourced rulings* from the official TCG errata PDF apply (see Rulings applied). The pokemon.com pages
   are bot-protected here; the official PDFs on mcdn.pokemon.com are reachable and are the sources used.
Every record carries `basis`, `eligible-from` (with `eligible-from-basis`), `source` and `observed`.
Printings added from the supplement have no known first-eligible date (Limitless gives none); their
records say so.

## Corrections to the source data
Where a Limitless page shows a printed mark that differs from the dataset's, the printed mark wins,
and the corrected record cannot legalize other copies through the reprint index:
""")
        for pid, nm, old, new, url, sha in corrections:
            f.write(f"- `{pid}` {nm}: dataset mark {old} -> printed mark {new} ({url}, sha256 `{sha[:12]}`)\n")
        f.write(f"""
## Identity and printing repairs (confirmed)
- **Gender signs are part of a name.** `Nidoran♀` and `Nidoran ♀` are one name (`nidoran_female`);
  `Nidoran♂` is another (`nidoran_male`). Generation, the importer, copy limits, name lookup and
  evolution predecessors all use the same identity (the evolution line's printed name is normalized the same way).
- **Case-only spelling differences are one name** (`Ho-Oh` / `Ho-oh`); supplement names take part in naming, so
  `Dialga ex` (a promo) and `Dialga-EX` get distinct keys; a Special Energy called `Darkness Energy` is
  `darkness_energy_special`, not Basic Darkness Energy.
- **Collector numbers corrected from card faces:**
@@NUMBERFIXES@@
- **Set/number conflicts:** the build refuses any two printings that claim the same PTCGL code and
  number unless they are in sibling sets that deliberately share a code (30C and its classic collection,
  CEL and its classic collection): @@SIBLING@@ such keys remain, resolved by name at import.

## Dates
Every record keeps three dates apart: *released* (the set's release date in the dataset; for promo
series, the series start), *first tournament-eligible* (`eligible-from`, with its own basis), and
*observed* (when the source was read: 2026-11-08 for the dataset commit, 2026-11-29 for Limitless pages).
First-eligible days are recorded only where a source supports them: the Tournament Handbook (4.1.2,
issue of 2026-05-21) makes new expansions legal on the second Friday after the US release, applied here
to releases from 2026-01-01 (for example Delta Reign, released 2026-11-06, is eligible from 2026-11-20).
Promo legality follows the monthly promo schedule, so promos are unknown unless a date was reported
(Kyogre MEP 117: 2026-11-20, from the schedule as reported by the audit; not re-fetched here, the page is
bot-protected; note that 2026-11-20 is the second Friday after 2026-11-06 while the handbook says promos are legal on
the first or third Friday after the associated expansion's release, so the date is kept as reported and flagged
unresolved). A later observation never stands in for an earlier date. Everything else is unknown, and
unknown is not a refusal: eligibility on the snapshot date rests on the basis, not on the date.

## Rulings applied
The official TCG errata restates **Rare Candy** and **Pokémon Catcher** by name; every printing of those
names with the same gameplay fields plays as the current text, so older printings are eligible reprints
(source and excerpts: `data/catalog/rulings/`).

## Evolution predecessors
@@EVOLUTION@@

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
    rep = open(REPORT, encoding="utf-8").read()
    rep = rep.replace("@@NUMBERFIXES@@", "".join(f"  - `{i}` {n}: dataset number {o} -> **{new}** (card face {gu}; BLK 60 is Escavalier, {bu})\n" for i, n, o, new, gu, bu in number_fixes))
    rep = rep.replace("@@SIBLING@@", str(len(sibling_collisions)))
    unresolved_keys = collections.Counter(r[12] or "(missing)" for r in unresolved)
    ev = (f"Confirmed and repaired from card faces: " + "; ".join(f"`{i}` {n}: evolves from {w} (dataset: {o or 'missing'}; {u})" for i, n, o, w, u in evolves_fixes) + ". "
          f"{len(special_lines)} printings evolve from a Trainer (Fossil-style lines; a special line, not an error: `pre(...)` counts the Fossil cards, "
          "but the simulator does not model playing a Fossil as a Pokémon and refuses to evolve from it). "
          f"**Unresolved:** {len(unresolved)} printings name no resolvable predecessor "
          f"({len(unresolved_keys)} distinct keys; {len(unresolved_eligible)} of those printings are eligible). "
          "The engine refuses to compute `pre(...)`/`evolve` for them instead of treating the predecessor as absent "
          "(an unresolved gameplay field is an error, never a zero probability). Unresolved predecessor keys: "
          + ", ".join(f"`{k}` ({n})" for k, n in unresolved_keys.most_common(12)) + ". Example: Archen WHT 50/131 names `Antiuqe Plume Fossil` in the dataset (Limitless has an empty link); it is not guessed.")
    open(REPORT, "w", encoding="utf-8").write(rep.replace("@@EVOLUTION@@", ev))
    print("wrote", OUT, len(recs), "printings;", dict(stats), "corrections", len(corrections))

if __name__ == "__main__":
    if "--selftest" in sys.argv: selftest()
    else: main()
