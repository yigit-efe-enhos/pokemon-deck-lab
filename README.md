# Pokémon Deck Lab

I play Pokémon TCG obsessively and attend World Championship almost every year and my competitive edge has always been math. How likely am I to draw Dragapult ex? Given a deck list that’s a counting question. How likely am I to *get Dragapult ex into play by turn three*? Now it matters (1) what I search for (2) which cards I’m willing to discard (3) in what order I play them (4) what my opponent does (5) what I prized (6) other factors. Its unimaginable (for now) to calculate all but **Deck Lab** serves as a heathy simplification. It is a domain specific language (DSL) where one can (1) write down their deck (2) their strategy (referred to as policy througout), change one and ask what happens to the odds of achieving a certain game state.

**The syntax is heavy. I expect a Pokémon TCG player to describe their strategy + deck to an agent and have the agent write the program.** Of course they can choose to write their own code if they so please. There are three reasons I still want a language in the middle:

**(1) I can see what the agent asked:** Take `prob(andrew_worlds, prizes, exactly(2, budew), P).` The UI connects each term to the English question it produces. Did I mean *exactly two* Budew in my six Prize cards? Click the `2`, change it to `1`, and watch the sentence and the answer change together.

**(2) The engine has a lot of math baked in:** The agent (assisted by the human) specifies (in code) when to play a certain item card, the order of discards, which Pokémon to search for and more. Deck Lab executes that policy. The agent never has to invent a probability or write its own simulator.

**(3) I can promise certain gurantees:** The deck checker catches errors like a fifth Ultra Ball. For supported draw queries I proved in Lean that the checker returns the fraction of physical hands satisfying the decoded query. A second theorem covers named-card Prize counts after keeping an opening hand with a Basic Pokémon. Both assume accurate card data. Multi-turn results are simulation estimates and the deck checks cover only the tournament rules in the catalog. [Hand theorem](lean/Pokemon/HandSourceSound.lean#L67) · [Prize theorem](lean/Pokemon/PrizeName.lean#L30)

[![Deck Lab turns a Budew query into English, then reruns it when the count changes](docs/media/deck-lab-preview.gif)](docs/media/deck-lab-demo.mp4)

[Watch the narrated demo (7:46)](docs/media/deck-lab-demo.mp4)

## Why would I cut the Pokémon I’m trying to play?

Andrew Hedrick played three Dragapult ex and three Ultra Ball at Worlds. I took out one Dragapult for a fourth Ultra Ball. With the same policy, going first against a quiet opponent, that **raised** the chance of having Dragapult ex in play at the end of turn three from **74.412% to 76.285%** over 100,000 games per list. [Andrew’s list](https://limitlesstcg.com/tournaments/515/decklists) · [My experiment](examples/studies/andrew-worlds/confirmation.pdl) · [Results](examples/studies/andrew-worlds/confirmation-output.txt)

Why might that happen? If I have Dreepy on the board and Dragapult in my hand, the card I need is Drakloak, the evolution in between. Ultra Ball can find it. Would I still want four Ultra Ball if your Budew stops me from playing Items? I can still draw Drakloak. I can also draw Ultra Ball and be stuck holding it. That’s the part I haven’t measured.

## Run it!

```sh
make
./ui/direction-b/open.sh
```

To rerun all three Dragapult / Ultra Ball splits from the repository root:

```sh
./bin/pdl run examples/studies/andrew-worlds/confirmation.pdl
```

[Player guide](ui/direction-b/USING_DECK_LAB.md) · [Setup and language reference](README-technical.md)
