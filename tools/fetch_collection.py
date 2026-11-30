#!/usr/bin/env python3
"""Rebuild data/decks/*.txt and data/collection.json for the example decks. Needs network once;
normal builds and the workspace read the committed files and are offline.

    python3 tools/fetch_collection.py            # fetch, cross-check, write
    python3 tools/fetch_collection.py --check    # fetch and compare to the committed files, write nothing

Each Worlds list is read from the tournament decklists page (https://limitlesstcg.com/tournaments/515)
and cross-checked against that player's own page on Limitless Labs. What that does and does not prove:

  card counts   "confirmed" when the two pages agree on every card name and quantity and the list is
                60 cards. They are two views of one source (Limitless), so this guards against a
                parsing or page error, not against a wrong registration.
  printings     always "unverified". Neither page says which printing was registered at the event, and
                the two pages often show different ones (Dreepy TWM 128 against ASC 158). Probabilities
                depend only on names and counts, so a printing choice never changes an answer here.

Pages are untrusted input: they are parsed with regular expressions and never executed.
"""
import html, json, os, re, sys, urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
WORLDS = "https://limitlesstcg.com/tournaments/515/decklists"
LABS = "https://labs.limitlesstcg.com/0071"
UA = "pokemon-deck-dsl collection builder (reads public decklists)"

# id, deck file, tournament-page place, Labs player id, display archetype, label for sentences
WORLDS_DECKS = [
    ("andrew_worlds", "andrew-hedrick-worlds-2026.txt", 1, "0103", "Dragapult", "Andrew’s Worlds list"),
    ("diego_worlds", "diego-cassiraga-worlds-2026.txt", 2, "0686", "Alakazam Dudunsparce", "Diego’s Alakazam list"),
    ("brent_worlds", "brent-tonisson-worlds-2026.txt", 3, "0749", "Dragapult", "Brent’s Worlds list"),
    ("rune_worlds", "rune-heiremans-worlds-2026.txt", 5, "0641", "Crustle", "Rune’s Crustle list"),
    ("nathan_worlds", "nathan-spry-worlds-2026.txt", 8, "0659", "Basic Box", "Nathan’s Basic Box list"),
    ("ojvind_worlds", "ojvind-svinhufvud-worlds-2026.txt", 9, "0027", "N’s Zoroark", "Öjvind’s Zoroark list"),
    ("grant_worlds", "grant-walworth-worlds-2026.txt", 15, "0443", "Hydrapple", "Grant’s Hydrapple list"),
    ("aarni_worlds", "aarni-karjala-worlds-2026.txt", 31, "0435", "Slowking", "Aarni’s Slowking list"),
    ("boming_worlds", "boming-wang-worlds-2026.txt", 37, "0759", "Mega Excadrill", "Boming’s Excadrill list"),
    ("tomi_worlds", "tomi-markkula-worlds-2026.txt", 43, "0399", "Raging Bolt Ogerpon", "Tomi’s Raging Bolt list"),
]
WORLDS_EVENT = {"event": "World Championships 2026", "date": "August 2026", "source": {"label": "Worlds decklists (Limitless)", "url": WORLDS}}


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=90) as r:
        return r.read().decode("utf-8", "replace")


def ordinal(n):
    return "%d%s" % (n, "th" if 10 <= n % 100 <= 20 else {1: "st", 2: "nd", 3: "rd"}.get(n % 10, "th"))


def tournament_lists(page):
    """place -> (player, archetype, [(qty, name, set, number)])"""
    out = {}
    for block in re.split(r'<div class="tournament-decklist">', page)[1:]:
        m = re.search(r'data-target="decklist-(\d+)">([^<]*)</div>', block)
        if not m:
            continue
        who = html.unescape(m.group(2)).strip()
        who = re.sub(r"^\d+(st|nd|rd|th)\s+", "", who)
        title = re.search(r'data-title="([^"]*)"', block)
        rows = [(int(c.group(5)), html.unescape(c.group(4)), c.group(1), c.group(2)) for c in re.finditer(
            r'<div class="decklist-card" data-id="\d+" data-set="([A-Z0-9-]+)" data-number="([^"]+)" data-lang="en"\s+'
            r'data-type="([a-z]+)" data-name="([^"]*)"[^>]*>\s*<a class="card-link"[^>]*>\s*<span class="card-count">(\d+)</span>', block)]
        out[int(m.group(1))] = (who, html.unescape(title.group(1)) if title else "", rows)
    return out


def labs_list(page):
    return [(int(m.group(4)), html.unescape(m.group(3)), m.group(1), m.group(2)) for m in re.finditer(
        r'<a class="flex relative" href="https://limitlesstcg\.com/cards/([A-Z0-9-]+)/([0-9A-Za-z]+)"[^>]*>.*?alt="([^"]*)"[^>]*/>'
        r'\s*<img[^>]*decklist/(\d+)\.png"\s+alt="(\d+)"', page, flags=re.S)]


def counts(rows):
    d = {}
    for q, n, _s, _u in rows:
        d[n] = d.get(n, 0) + q
    return d


def deck_text(header, rows):
    return "".join("# %s\n" % h for h in header) + "".join("%d %s %s %s\n" % r for r in rows)


def build(write):
    page = get(WORLDS)
    lists = tournament_lists(page)
    entries, report = [], []
    for did, fname, place, labs_id, archetype, label in WORLDS_DECKS:
        who, title, rows = lists[place]
        labs_url = "%s/player/%s/decklist" % (LABS, labs_id)
        labs_rows = labs_list(get(labs_url))
        total = sum(r[0] for r in rows)
        same_counts = counts(rows) == counts(labs_rows) and total == 60 and sum(r[0] for r in labs_rows) == 60
        lp = {n: (s, u) for _q, n, s, u in labs_rows}
        differ = sorted(n for _q, n, s, u in rows if lp.get(n) not in (None, (s, u)))
        header = ["%s, %s place, %s, %s (\"%s\")" % (who, ordinal(place), WORLDS_EVENT["event"], WORLDS_EVENT["date"], title),
                  "Source: %s" % WORLDS,
                  "Counts cross-checked against %s (%s)." % (labs_url, "identical" if same_counts else "DIFFER"),
                  "Printings are as displayed by Limitless and are not verified as the ones registered."]
        text = deck_text(header, rows)
        path = os.path.join(ROOT, "data", "decks", fname)
        if write:
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
        elif not os.path.exists(path) or open(path, encoding="utf-8").read() != text:
            report.append("DIFFERS from committed file: " + fname)
        entries.append({
            "id": did, "label": label, "note": "Worlds · %s" % ordinal(place), "archetype": archetype, "player": who, "place": ordinal(place),
            "event": WORLDS_EVENT["event"], "date": WORLDS_EVENT["date"], "file": fname,
            "source": WORLDS_EVENT["source"],
            "counts": {"status": "confirmed" if same_counts else "unconfirmed", "total": total,
                       "crossCheck": {"label": "%s on Limitless Labs" % who, "url": labs_url}},
            "printings": {"status": "unverified", "disagree": differ, "note": "As displayed by Limitless; neither page says which printings were registered."},
        })
        report.append("%-14s %-22s %-22s counts=%s  printings that differ between the two pages: %d" % (
            did, archetype, who, "confirmed" if same_counts else "UNCONFIRMED", len(differ)))
    return entries, report


# Lists from other sources, entered by hand: one source each, so their counts are not cross-checked.
SINGLE_SOURCE = [
    {"id": "riley", "label": "Riley’s deck", "note": "Louisville · 1st", "archetype": "Dragapult", "player": "Riley McKay", "place": "1st",
     "event": "Regional Louisville KY", "date": "October 2026", "file": "riley.txt", "dir": "data",
     "source": {"label": "Limitless decklists", "url": "https://limitlesstcg.com/tournaments/581/decklists"},
     "counts": {"status": "single-source", "total": 60},
     "printings": {"status": "unverified", "disagree": [], "note": "As exported by Limitless; not verified as the ones registered."}},
    {"id": "andrew_naic", "label": "Andrew’s NAIC list", "note": "NAIC · 17th", "archetype": "Dragapult", "player": "Andrew Hedrick", "place": "17th",
     "event": "International Championship New Orleans (NAIC)", "date": "June 2026", "file": "andrew-hedrick-naic-2026.txt",
     "source": {"label": "Limitless Labs decklist", "url": "https://labs.limitlesstcg.com/0070/player/3196/decklist"},
     "counts": {"status": "single-source", "total": 60},
     "printings": {"status": "unverified", "disagree": [], "note": "As displayed by Limitless Labs; not verified as the ones registered."}},
]
ORDER = ["riley", "andrew_worlds", "andrew_naic", "brent_worlds", "diego_worlds", "rune_worlds", "nathan_worlds",
         "ojvind_worlds", "grant_worlds", "aarni_worlds", "boming_worlds", "tomi_worlds"]


def main():
    write = "--check" not in sys.argv
    entries, report = build(write)
    print("\n".join(report))
    by_id = {e["id"]: e for e in entries + SINGLE_SOURCE}
    manifest = {"version": 1, "note": "Example decks. Generated by tools/fetch_collection.py; edit the tool, not this file. "
                "counts.status: confirmed = two Limitless pages agree on every name and quantity; single-source = one page. "
                "printings.status is always unverified: no source says which printings were registered.",
                "decks": [by_id[i] for i in ORDER]}
    path = os.path.join(ROOT, "data", "collection.json")
    text = json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"
    if write:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        print("wrote %d deck files and data/collection.json (%d decks)" % (len(entries), len(manifest["decks"])))
    elif not os.path.exists(path) or open(path, encoding="utf-8").read() != text:
        print("DIFFERS from committed data/collection.json")


if __name__ == "__main__":
    main()
