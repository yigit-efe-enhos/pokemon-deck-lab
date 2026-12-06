# Pokémon Deck Lab

I qualified for Worlds and I still sit there thinking, “Please, anything except another Energy.” Easy to call that bad luck. But I picked the sixty cards I brought, and I picked what to search for last turn. How much of what I’m calling luck did I actually choose?

Deck Lab is a domain-specific language for asking that question. Give it a deck, a strategy, and something you want to happen. Then change one of them and see what it costs you. My favorite result so far? **I took a Dragapult ex out of a deck and got Dragapult ex into play more often.**

<video controls src="docs/media/deck-lab-demo.mp4"></video>

[Watch the narrated demo (7 min 46 s)](docs/media/deck-lab-demo.mp4)

## Why a language? Why would I want an agent writing it?

I’ll be honest, the syntax is heavy. I meant for a player to tell an agent what they want and have the agent write the query. You can write it yourself, of course. What I care about is what happens *after* the agent hands you the code.

**(1) I can tell what question actually ran.** Say I ask, “What are the odds both my Budew are stuck in my Prize cards?” Six cards get set aside as Prizes at the start of the game. Here’s the whole query for Andrew’s Worlds list:

```prolog
prob(andrew_worlds, prizes, exactly(2, budew), P).
```

Deck Lab draws arrows from the terms to the English sentence it constructed from them. I can see the deck, the six Prizes, and the word *exactly*. Click the 2 and change it to 1. The question still makes sense, the English changes, and I get a different answer. A perfectly valid program can answer the wrong question. Reading it back is how I catch that.

**(2) The agent writes down my strategy. Deck Lab does the math.** Drawing a Dragapult is a counting question. Getting one *into play* is more interesting. Say I already have Dragapult ex and Dreepy, but I’m missing Drakloak, the evolution in between. An Ultra Ball can find Drakloak. Which two cards am I willing to discard to pay for it? What should I try first? Those are decisions I put in the pilot. The engine follows the policy, counts supported events exactly or runs a seeded simulation, and reports the result. The agent never needs to calculate a probability or write a one-off simulator.

**(3) I can ask what justifies the answer.** Try adding two Ultra Ball to a list that already has three. The deck still has sixty cards if I cut two others, but five Ultra Ball breaks the copy limit. The importer checks rules like deck size, Basic Pokémon, copy limits and supported printing eligibility. The pinned catalog leaves some bans and tournament eligibility dates unresolved, so passing these checks alone cannot certify a deck for a particular tournament.

There’s a separate guarantee for the math. For supported draw conditions on a resolved deck, I proved in Lean that the checker’s exact fraction counts the physical hands satisfying the condition under a uniform draw without replacement. A Crushing Hammer can count as both the named card and one of the Items in that same hand. A second theorem handles named-card Prize counts after a kept seven containing a Basic. That first Budew query gives **1525380/195938509**, about **0.78%**. The live badge checks agreement on the request and the exact answer. The proofs assume the supplied card data is accurate. Multi-turn simulations report estimates and uncertainty. [Hand theorem](lean/Pokemon/HandSourceSound.lean#L67) · [Prize theorem](lean/Pokemon/PrizeName.lean#L30)

## So why did cutting a Dragapult help?

Andrew Hedrick played three Dragapult ex and three Ultra Ball. I tried all three splits below, going first against an opponent who lets my cards work. I kept the pilot fixed and asked one question. Is a Dragapult ex in the Active Spot or on the Bench **at the end of my third turn**? Each row is 100,000 simulated games. These swaps are my experiment. [Andrew’s Worlds list](https://limitlesstcg.com/tournaments/515/decklists) · [His discussion of the list](https://www.youtube.com/watch?v=eeHvbC8bpXQ&t=673s)

| Dragapult ex | Ultra Ball | Turn-three success |
| ---: | ---: | ---: |
| 3 | 3 | 74.412% |
| 4 | 2 | 71.986% |
| 2 | 4 | **76.285%** |

The fourth Ultra Ball gained **1.873 percentage points** over Andrew’s list. The simultaneous 95% interval for that difference was **+1.22 to +2.53 points**. Open the [full report](examples/studies/andrew-worlds/confirmation-output.txt) to see what the pilot could do. Ultra Ball could fetch whichever evolution stage was missing. How much of the gain came specifically from finding Drakloak? That would take another experiment.

You can [read and rerun the actual comparison](examples/studies/andrew-worlds/confirmation.pdl). From the repository root, run `./bin/pdl run examples/studies/andrew-worlds/confirmation.pdl`. The deck edits, pilot, turn limit, trials and seeds are all there.

Would I register four Ultra Ball after seeing this? What if you hit me with Budew and I can’t play Items from my hand next turn? I can still draw Drakloak naturally. I can draw Ultra Ball too. I just can’t play it. That’s a different experiment, and it’s exactly the assumption I want a player to be able to spot.

## Try it

From the repository root, build Deck Lab and open its browser workspace.

```sh
make
./ui/direction-b/open.sh
```

Select Andrew’s Worlds deck and paste the Budew query above. Or open **Examples** and switch to Riley’s deck. You can ask for every Basic Pokémon that appears in more than a quarter of kept opening hands, or for ten-card hands satisfying several conditions at once. A variable can stand for the card you’re looking for.

[Player guide](ui/direction-b/USING_DECK_LAB.md) · [Setup, CLI and language reference](README-technical.md)
