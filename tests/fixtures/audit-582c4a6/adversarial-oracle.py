"""Independent opening hand / prizes / turn draw / live deck enumeration."""
from collections import Counter
from fractions import Fraction
from itertools import product

OPEN, PRIZE, DRAW, LIVE = range(4)
CAPACITY = (7, 6, 1, 46)


def deals(*cards):
    for zones in product(range(4), repeat=len(cards)):
        available = list(CAPACITY)
        weight = 1
        for zone in zones:
            weight *= available[zone]
            available[zone] -= 1
        if weight:
            yield dict(zip(cards, zones)), weight


def print_probabilities(tallies):
    for label, weight in tallies.items():
        if label != "kept":
            prob = Fraction(weight, tallies["kept"])
            print(f"{label:44} {str(prob):>13}  {float(prob):12.9%}")


def broad_names():
    tallies = Counter()
    for d, weight in deals("budew", "dreepy", "dunsparce", "poffin", "pad"):
        basics = ("budew", "dreepy", "dunsparce")
        hand_basics = [card for card in basics if d[card] == OPEN]
        if not hand_basics:
            continue
        tallies["kept"] += weight
        active = min(hand_basics)
        initial = active == "dreepy"
        available_search = {card for card in basics if d[card] == LIVE}
        picked = min(available_search, default=None)
        handles_poffin = d["poffin"] in (OPEN, DRAW)
        handles_pad = d["pad"] in (OPEN, DRAW)
        initial_hand = d["dreepy"] in (OPEN, DRAW) and not initial
        if initial:
            tallies["broad setup/play"] += weight
            tallies["broad Poffin / total in play"] += weight
        elif handles_poffin and picked == "dreepy":
            tallies["broad Poffin / first-success route"] += weight
            tallies["broad Poffin / total in play"] += weight
        if initial_hand:
            tallies["broad initial / in hand"] += weight
            tallies["broad Pad / total in hand"] += weight
        elif handles_pad and picked == "dreepy":
            tallies["broad Pad / successful search route"] += weight
            tallies["broad Pad / total in hand"] += weight
        if (
            picked == "dreepy" and "dunsparce" in available_search
            and (handles_poffin or handles_pad)
        ):
            tallies["broad case exposing old name tie-break"] += weight
    print_probabilities(tallies)


def mixed_hp():
    tallies = Counter()
    for d, weight in deals("fez", "toto70", "toto80", "poffin"):
        if all(d[card] != OPEN for card in ("fez", "toto70", "toto80")):
            continue
        tallies["kept"] += weight
        if d["fez"] != OPEN:
            tallies["mixed HP setup/play"] += weight
            tallies["mixed HP total / in play"] += weight
        elif d["poffin"] in (OPEN, DRAW) and d["toto70"] == LIVE:
            tallies["mixed HP Poffin / first-success route"] += weight
            tallies["mixed HP total / in play"] += weight
    print_probabilities(tallies)


def same_name_pad():
    tallies = Counter()
    for d, weight in deals("fez", "pikachu23", "pikachu27", "pikachu28", "pad"):
        pikachus = ("pikachu23", "pikachu27", "pikachu28")
        if all(d[card] != OPEN for card in ("fez", *pikachus)):
            continue
        tallies["kept"] += weight
        if d["fez"] != OPEN:
            continue
        if d["pikachu27"] in (OPEN, DRAW):
            tallies["same-name Pad / already in hand"] += weight
            tallies["same-name Pad / total in hand"] += weight
        elif d["pad"] in (OPEN, DRAW):
            available = {card for card in pikachus if d[card] == LIVE}
            if min(available, default=None) == "pikachu27":
                tallies["same-name Pad / correct search route"] += weight
                tallies["same-name Pad / total in hand"] += weight
                if "pikachu28" in available:
                    tallies["same-name Pad / falsely lost mass"] += weight
    print_probabilities(tallies)


broad_names()
mixed_hp()
same_name_pad()
