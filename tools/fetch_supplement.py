#!/usr/bin/env python3
"""Fetch the printings that the pinned PokemonTCG/pokemon-tcg-data snapshot lacks
(verified one by one against Limitless card pages) and the printed-mark evidence for
corrected records. Output: data/catalog/supplement.json (committed; the catalog build
reads it offline). Re-run `make supplement` (network) only to refresh.

Each record keeps its source URL, the sha256 of the page that was parsed, and the
retrieval date, so a reviewer can re-fetch and compare. Pages are cached in
.cache/limitless/ (not committed).
"""
import hashlib, html, json, os, re, sys, time, urllib.request, datetime

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE = os.path.join(ROOT, ".cache", "limitless")
OUT = os.path.join(ROOT, "data", "catalog", "supplement.json")
RETRIEVED = "2026-11-29"
BASE = "https://limitlesstcg.com"

# (set code, numbers): the sets/ranges the pinned dataset lacks, found by comparing
# Limitless set lists with the dataset (see COVERAGE.md "Sets the source lacks").
WANTED = [("MEE", range(1, 17)), ("MEP", range(1, 118)), ("SVP", range(166, 225))]
# printings whose source record carries the wrong regulation mark: fetched as evidence
EVIDENCE = [("SSP", 252), ("TWM", 226), ("PAL", 190), ("PAL", 191),
            ("TEF", 22), ("TEF", 140), ("TEF", 149), ("TWM", 161),         # printed G, dataset says H
            ("BLK", 80), ("BLK", 60),
            ("WHT", 50), ("WHT", 131), ("30C", 96)]                          # evolution line: dataset typo / missing                                         # Antique Cover Fossil vs Escavalier
# a Fairy Energy printing, to document that Basic Fairy Energy is not Standard-legal
LEGALITY_EVIDENCE = [("XY", 140)]

def fetch(path):
    p = os.path.join(CACHE, path.strip("/").replace("/", "_") + ".html")
    if not os.path.exists(p):
        os.makedirs(CACHE, exist_ok=True)
        req = urllib.request.Request(BASE + path, headers={"User-Agent": "Mozilla/5.0"})
        try:
            data = urllib.request.urlopen(req, timeout=60).read()
        except Exception as e:
            return None
        open(p, "wb").write(data)
        time.sleep(0.25)
    return open(p, "rb").read()

def clean(s):
    return html.unescape(re.sub(r"\s+", " ", re.sub(r"<[^>]+>", " ", s))).strip()

SYMS = {"G": "grass", "R": "fire", "W": "water", "L": "lightning", "P": "psychic", "F": "fighting",
        "D": "darkness", "M": "metal", "C": "colorless", "N": "dragon", "Y": "fairy"}

def slug(name):
    import unicodedata
    s = "".join(c for c in unicodedata.normalize("NFD", name) if unicodedata.category(c) != "Mn")
    s = re.sub(r"[^a-z0-9]+", "_", s.lower().replace("'", "").replace("’", "")).strip("_")
    return ("c_" + s) if s[:1].isdigit() else s

def parse(raw, code, num):
    t = raw.decode("utf-8", "ignore")
    m = re.search(r'<span class="card-text-name"><a href="[^"]*">([^<]+)</a></span>(.*?)</p>', t, re.S)
    if not m:
        return None
    name = html.unescape(m.group(1)).strip()
    rest = clean(m.group(2))
    tm = re.search(r'<p class="card-text-type">\s*(.*?)\s*</p>', t, re.S)
    typeline = clean(tm.group(1)) if tm else ""
    mk = re.search(r"\b([A-Z]) Regulation Mark", t)
    std = re.search(r'format:standard">Standard</a>\s*</div>\s*<div class="([a-z-]+)">\s*([^<]*?)\s*</div>', t, re.S)
    hp = re.search(r"(\d+) HP", rest)
    ptype = re.search(r"- (\w+) - \d+ HP", rest)
    attacks = []
    for a in re.finditer(r'<p class="card-text-attack-info">(.*?)</p>', t, re.S):
        body = a.group(1)
        sm = re.search(r'<span class="ptcg-symbol">([A-Z]*)</span>', body)
        cost = [SYMS.get(ch, ch.lower()) for ch in (sm.group(1) if sm else "")]
        txt = clean(re.sub(r'<span class="ptcg-symbol">[A-Z]*</span>', "", body))
        dm = re.match(r"^(.*?)\s*([0-9]+[+×x-]?)?$", txt)
        attacks.append({"name": dm.group(1).strip(), "cost": cost, "damage": dm.group(2) or ""})
    body_text = clean(" ".join(re.findall(r'<div class="card-text-section">(.*?)</div>', t, re.S)))
    return {
        "name": name, "set": code, "number": str(num), "typeline": typeline,
        "mark": mk.group(1) if mk else None,
        "limitless_standard": (std.group(2).strip() if std else None),
        "hp": int(hp.group(1)) if hp else None, "ptype": ptype.group(1).lower() if ptype else None,
        "attacks": attacks, "has_ability": "Ability" in t and "card-text-ability" in t,
        "text": body_text[:600], "name_id": slug(name),
    }

def main():
    records, evidence, missing = [], [], []
    def get(code, n):
        path = f"/cards/{code}/{n}"
        raw = fetch(path)
        if raw is None:
            return None
        rec = parse(raw, code, n)
        if rec:
            rec.update({"url": BASE + path, "sha256": hashlib.sha256(raw).hexdigest(), "retrieved": RETRIEVED})
        return rec
    for code, nums in WANTED:
        for n in nums:
            r = get(code, n)
            if r is None: missing.append(f"{code} {n}")
            else: records.append(r)
    for code, n in EVIDENCE + LEGALITY_EVIDENCE:
        r = get(code, n)
        if r: evidence.append(r)
    out = {"retrieved": RETRIEVED, "source": BASE, "records": records, "evidence": evidence, "not_found": missing}
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=1, sort_keys=True)
    print("records", len(records), "evidence", len(evidence), "not found", len(missing), missing[:10])

if __name__ == "__main__":
    main()
