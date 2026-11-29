from fractions import Fraction
from itertools import product
from math import perm

# Place four labeled special cards in seven opening slots, one fixed draw slot,
# or 52 other slots (the six prizes are among these). Filler does not affect play.
slots = {'opening': 7, 'draw': 1, 'unseen': 52}

def deals(cards):
    for regions in product(slots, repeat=len(cards)):
        locations = dict(zip(cards, regions))
        weight = 1
        for region, capacity in slots.items():
            weight *= perm(capacity, regions.count(region))
        opening = [c for c in cards if locations[c] == 'opening']
        seen = [c for c in cards if locations[c] in {'opening', 'draw'}]
        if weight and opening:
            yield weight, opening, seen

kept = success = contests = 0
for weight, opening, seen in deals(('budew', 'dreepy', 'fezandipiti_ex', 'munkidori')):
    setup_preferred = set(opening) & {'fezandipiti_ex', 'munkidori'}
    active = min(setup_preferred or opening)
    eligible = set(seen) & {'budew', 'dreepy'} - {active}
    benched = min(eligible, default=None)
    kept += weight
    success += weight * ('dreepy' in (active, benched))
    contests += weight * (len(eligible) == 2)
print('Distinct-name Bench:', Fraction(success, kept))
print('Bench choices where both Budew and Dreepy present, so Budew wins:', Fraction(contests, kept))
print('Wrong-order Dreepy probability:', Fraction(success + contests, kept))

kept = success = misplaced = 0
for weight, opening, seen in deals(('cri_31', 'cri_32', 'cri_34', 'dreepy')):
    kept += weight
    if 'dreepy' not in opening:
        continue  # The pilot only Benches while Dreepy is the one Active.
    available = set(seen) - {'dreepy'}
    benched = min(available, default=None)
    success += weight * (benched in ('cri_31', 'cri_34'))
    misplaced += weight * (available == {'cri_32', 'cri_34'})
print('Same-name printing order:', Fraction(success, kept))
print('Wrongly grouped printing order:', Fraction(success + misplaced, kept))
print('Printing order error:', Fraction(misplaced, kept))
