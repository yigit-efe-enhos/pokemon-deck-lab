# Catalog fixture sources

The [regression tests](../../catalog-repair.rkt) exercise card identities, printing numbers and eligibility in the 2026-11-28 catalog. See [catalog coverage](../../../data/catalog/COVERAGE.md) for the recorded basis and unresolved first-eligible dates, including Kyogre MEP 117.

| Fixture | Sources |
| --- | --- |
| Nidoran♀ and its evolution | [DLR 55](https://www.pokemon.com/uk/features/art-of-the-pokemon-tcg-mega-evolution-delta-reign-expansion) · [30C 87](https://www.pokemon.com/de/pokemon-sammelkartenspiel/pokemon-karten/series/30th/87/) · [Nidorina MEP 101](https://www.pokemon.com/us/pokemon-tcg/pokemon-cards/series/mep/101/) |
| Team Rocket’s Nidorino and its male predecessor | [Printed evolution line](https://www.pokemon.com/es/jcc-pokemon/cartas-pokemon/series/sv10/118/) · [English card face](https://limitlesstcg.com/cards/DRI/118) · [Set release](https://press.pokemon.com/en/Pokemon-Trading-Card-Game-Scarlet-VioletDestined-Rivals-Releases-Today) |
| Set and collector number | [Fossil BLK 80](https://limitlesstcg.com/cards/BLK/80) · [Escavalier BLK 60](https://limitlesstcg.com/cards/BLK/60) · [Mew 30C R](https://limitlesstcg.com/cards/30C/R) |
| Regulation marks and eligible reprints | [2026 Standard rotation](https://www.pokemon.com/us/pokemon-news/2026-pokemon-tcg-standard-format-rotation-announcement) · [Rare Candy SUM 129](https://www.pokemon.com/uk/pokemon-tcg/pokemon-cards/series/sm1/129/) · [MEG 125 deck list](https://www.pokemon.com/us/pokemon-tcg/product-gallery/mega-greninja-ex-league-battle-deck) · [Pokémon Catcher DEX 111](https://www.pokemon.com/us/pokemon-tcg/pokemon-cards/series/bw5/111) · [Official errata](https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/trading-card-game/tcg_errata.pdf) |
| Expansion and promo eligibility dates | [Delta Reign release](https://press.pokemon.com/en/Pokemon-TCG-Mega-EvolutionDelta-Reign) · [Tournament handbook §4.1.2](https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/play-pokemon/rules/play-pokemon-tcg-tournament-handbook-en.pdf) · [Promo schedule](https://www.pokemon.com/us/pokemon-tcg-promo-card-legality-status) · [2024 Worlds promo announcement](https://pokemon.gamespress.com/Exclusive-Pikachu-Plush-and-Paradise-Resort-Promo-Card-Revealed-for-Up) · [Paradise Resort SVP 150](https://www.pokemon.com/us/pokemon-tcg/pokemon-cards/series/svp/150/) |
| São Paulo control deck | [Submitted list](https://www.limitlesstcg.com/decks/list/31359) |

## Exact controls

- In the [Nidorina deck](nidorina.txt), the only Basic starts Active in every kept game. The other six opening cards and two turn draws give eight chances among the remaining 59 cards to see one of four Nidorina. The [turn-two query](nidorina.pdl) can be checked against `1 − C(55,8)/C(59,8) = 14659/32509`.
- The [São Paulo list](sao-paulo.txt) contains 13 Basics, including four N’s Zorua. Any seven with Zorua can be kept. Divide the number of sevens with Zorua by the number with any Basic to get `[C(60,7) − C(56,7)] / [C(60,7) − C(47,7)] = 4675440/9797437`. [Opening-hand query](sao-paulo-odds.pdl)
