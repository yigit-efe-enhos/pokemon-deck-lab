# Using Deck Lab

Riley McKay played two Budew, four Lillie’s Determination and three Boss’s Orders. If you trade the fourth Lillie for a fourth Boss, how often can you still get Budew into play on turn one?

Open the [conversation UI](../../README.md#start-the-browser). In the **Deck** dropdown (**List** tab on a phone), select **My deck**, leave **Called** set to `mine`, and paste [Riley’s deck list](../../data/riley.txt). Once you see “The engine accepts this list,” switch back to **Queries** if you’re on a phone. Paste one block at a time into the query box beside **Run**, then press **Run**. The period ends the question.

## Is Budew in my opening hand?

```prolog
prob(mine, kept_seven, in_hand(budew), P).
```

`P` is a blank for Deck Lab to fill. Among the sevens you keep after mulligans (those with at least one Basic), the exact chance of holding Budew is **80997/284381**. That’s **28.48%** rounded, before you draw for turn or play a card.

To ask about every Basic in the list, use a variable, `C`, wherever you mean the same Pokémon.

```prolog
basic(C), in_deck(mine, C, N), prob(mine, kept_seven, in_hand(C), P).
```

Read the commas as “and.” When `C` is Budew, the next two parts look up Budew’s copy count (`N = 2`) and Budew’s odds (`P = 28.48%` rounded). The row for Dreepy uses Dreepy in all three places and gives 4 copies and 51.38%.

## Can I get Budew into play if I cut a Lillie?

Each **Run** starts fresh. Paste the whole block so the engine can make a temporary copy, check the edited 60 and play out both lists.

```prolog
copy(mine, swap),
remove(swap, 1, lillies_determination),
add(swap, 1, bosss_orders),
finalize(swap),
report(mine, on_the_draw, in_play(budew), reach_basic(budew)),
report(swap, on_the_draw, in_play(budew), reach_basic(budew)).
```

**71.49% → 69.33%**, a drop of **2.17 percentage points** using the unrounded odds. That’s exact for going second against a quiet opponent with this *pilot*, a set of play instructions. It starts Budew Active if possible. After drawing for turn, it tries to bench Budew from hand or find it with Buddy-Buddy Poffin. If it still needs Budew, it tries Lillie and looks again.

Open **Full report** to see where Budew first reached play. Both lists do equally well before Lillie. The fourth Lillie buys extra chances to draw Budew or Poffin on the retry. The pilot never plays Boss and stops after turn one. Whether a later Boss can pull up a Benched Pokémon for a knockout is still an open question.

## What if I aim for Dreepy?

Choose **Edit and rerun** on the comparison. Change the Pokémon you count (`in_play`) and the one the pilot seeks (`reach_basic`) in both reports, then press **Run** in the same chat.

```prolog
copy(mine, swap),
remove(swap, 1, lillies_determination),
add(swap, 1, bosss_orders),
finalize(swap),
report(mine, on_the_draw, in_play(dreepy), reach_basic(dreepy)),
report(swap, on_the_draw, in_play(dreepy), reach_basic(dreepy)).
```

Dreepy in play goes from **83.45% to 81.75%**. Follow that evolution line on Riley’s original list with a pilot that uses Drakloak’s Recon Directive.

```prolog
simulate(mine, dragapult_by_three, in_play(dragapult_ex),
         dragapult_with_recon, 10000, 2026).
```

Going second, Dragapult ex was in play at the end of turn three in **5,000 of 10,000 trials (50%)**. Seed `2026` lets you repeat those deals. Read the **95% Wilson interval of 49.02%–50.98%** as “about half under this pilot, with roughly a percentage point of sampling uncertainty either way.”

## Could both Budew be Prized?

```prolog
prob(mine, prizes, exactly(2, budew), P).
```

**0.78%** (`1525380/195938509`). After keeping a seven with a Basic, Deck Lab deals six Prizes from the remaining 53 cards and counts how often both Budew land there.

For opening-hand odds, **Checked by Lean** means the checker also checked how your event was compiled. In Riley’s “exactly two Items including a Hammer” query, Lean uses the supplied printing names and Trainer types to count a Hammer both as a Hammer and as one of the two Items. Its proof connects that reading of each hand to the exact draw probability. For Prize odds, the badge checks the exact fraction for the supplied deck and resolved conditions. Open **Why?** to see the inputs. Turn-one simulations report estimates from the games played.
