# Independent verification (Python, exact Fractions)

Written by a separate agent from the rules text only (it never saw this repo's
engine). `real.py` prints exact fractions and disjoint routes; `tiny.py` checks
three tiny decks against a labeled-card brute force.

Provenance note: the first version modeled the Active Pokémon as still in the
hand when Lillie's Determination shuffles the hand away, and so disagreed with
the engine (71.3546% vs 71.4948%). That is a spec error in the verifier (the
Active stays on the board); the fix is the `x-1` / `h.remove('B')` lines marked
in `eng.py`. After it, every number below matched the engine exactly.

Run: `python3 tests/independent/real.py`
