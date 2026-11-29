# Catalog acceptance cases

The expected outcomes below are the acceptance criteria. The recorded observations are from commit `5cac7ca`. Inputs and evidence crops are bundled for offline review. See [README.md](README.md) for the runner and scan output.

## Nidoran♀ identity and evolution

| Input | Expected | Observed at `5cac7ca` |
| --- | --- | --- |
| [nidoran-five.pdl](fixtures/nidoran-five.pdl) | Four DLR 55 copies and one 30C 87 copy share the four-copy limit. Reject the fifth copy and leave the draft at 59 cards after the Energy addition. | The two printings have different canonical IDs. The fifth copy enters the draft, which finalizes and returns true for `legal`. |
| [nidoran-import.txt](fixtures/nidoran-import.txt) | Resolve the printed name `Nidoran♀` and collector number `30C 87` to that exact printing and finalize. | Says 30C 87 is “Nidoran ♀, not Nidoran♀.” |
| [nidorina.pdl](fixtures/nidorina.pdl) and [nidorina.txt](fixtures/nidorina.txt) | Count one copy matching `pre(nidorina)`. Its raw-seven probability is exactly `7/60`. The pilot evolves the sole Basic into Nidorina by own turn two with exact probability `14659/32509` (about 45.09%). The simulator estimates that probability. | `pre(nidorina)` counts zero and reports probability zero, while the exact `in_hand(basic)` control gives `7/60`. The seeded 20,000-trial simulation reports zero successes by turn two. |

The printed evolution line names Nidoran♀. The spelling variants of Nidoran♀ share one name while Nidoran♂ keeps its own name. The only Basic always starts Active in a kept game. Of the 59 other cards, six opening positions and two turn draws expose eight uniformly selected cards, including any of the four Nidorina. The probability is therefore `1 − C(55, 8) / C(59, 8) = 14659/32509`. The snapshot rows for DLR 55, 30C 87 and MEP 101 are at lines 4550, 11489 and 10074. [Delta Reign 55](https://www.pokemon.com/uk/features/art-of-the-pokemon-tcg-mega-evolution-delta-reign-expansion) · [30th Celebration 87](https://www.pokemon.com/de/pokemon-sammelkartenspiel/pokemon-karten/series/30th/87/) · [Nidorina MEP 101](https://www.pokemon.com/us/pokemon-tcg/pokemon-cards/series/mep/101/)

## Printed regulation marks and inherited eligibility

The four source rows below are all printed **G**. G rotated out of in-person Standard on April 10, 2026. Each source row must be rejected on November 28, as must each derived reprint whose sole eligibility basis was one of these rows. [2026 Standard rotation](https://www.pokemon.com/us/pokemon-news/2026-pokemon-tcg-standard-format-rotation-announcement) · [Tournament handbook §4.1](https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/play-pokemon/rules/play-pokemon-tcg-tournament-handbook-en.pdf)

| Source printing | Printed evidence | Dependent printing | Observed at `5cac7ca` |
| --- | --- | --- | --- |
| Scovillain ex TEF 22 | [G on card](evidence/TEF-022.png) | — | Source reported H and accepted. |
| Ancient Booster Energy Capsule TEF 140 | [G on card](evidence/TEF-140.png) | Ancient Booster Energy Capsule PAR 159 | Source reported H. PAR 159 accepted as a reprint of TEF 140. |
| Future Booster Energy Capsule TEF 149 | [G on card](evidence/TEF-149.png) | Future Booster Energy Capsule PAR 164 | Source reported H. PAR 164 accepted as a reprint of TEF 149. |
| Raifort TWM 161 | [G on card](evidence/TWM-161.png) | Raifort PRE 142 | Source reported H. PRE 142 accepted as a reprint of TWM 161. |

[marks.pdl](fixtures/marks.pdl) probes the catalog rows directly. [obsolete-g.txt](fixtures/obsolete-g.txt) puts all seven challenged rows in one 60-card list. The runner also tests each row in a separate 60-card list so one rejection cannot mask another. At `5cac7ca` all seven enter a finalized deck and the CLI reports every printing legal. [scovillain-tef22.txt](fixtures/scovillain-tef22.txt) and [raifort-pre142.txt](fixtures/raifort-pre142.txt) isolate a source row and a dependent row. The affected generator stages are `tools/build_catalog.py:214–241` and `:242–254`.

## Exact collector identifiers

| Input | Expected | Observed at `5cac7ca` |
| --- | --- | --- |
| [fossil-correct.txt](fixtures/fossil-correct.txt) | Accept Antique Cover Fossil **BLK 80**, preserving the set and collector number. | Rejects BLK 80 as unknown and suggests BLK 60. |
| [fossil-wrong.txt](fixtures/fossil-wrong.txt) | Reject Antique Cover Fossil **BLK 60**. That number identifies Escavalier. | Accepts and finalizes the mislabeled Fossil. |
| [mew-letter.txt](fixtures/mew-letter.txt) | Import and finalize the cataloged J-mark Mew **30C R**, preserving the letter collector number. | Gives “unknown card name.” The explicit-printing control in [mew-letter.pdl](fixtures/mew-letter.pdl) can already add and finalize the same card by its catalog ID. |

The BLK snapshot has both cards under number 60 at `data/catalog/standard-2026-11-28.rktd:1642–1643`. It already holds the correct Mew record at line 11508. The importer’s collector-number recognizer requires a digit at `src/importer.rkt:74–75`. [Antique Cover Fossil BLK 80](https://limitlesstcg.com/cards/BLK/80) · [Escavalier BLK 60](https://limitlesstcg.com/cards/BLK/60) · [Mew 30C R](https://limitlesstcg.com/cards/30C/R)

## Older eligible printings

| Input | Expected | Observed at `5cac7ca` |
| --- | --- | --- |
| [rare-candy-sum129.txt](fixtures/rare-candy-sum129.txt) and [rare-candy-meg125.txt](fixtures/rare-candy-meg125.txt) | Both finalize with their specified printing. The current I-mark wording makes skipping Stage 1 explicit and preserves the older printing’s operation and timing limits. | SUM 129 is refused as `UNVERIFIED`. MEG 125 finalizes. |
| [pokemon-catcher-dex111.txt](fixtures/pokemon-catcher-dex111.txt) and [pokemon-catcher-por82.txt](fixtures/pokemon-catcher-por82.txt) | Both finalize with their specified printing. The official erratum adds the same coin flip required by the current J-mark printing. | DEX 111 is refused as `UNVERIFIED`. POR 82 finalizes. |

`UNVERIFIED` is an explicit evidence status. The incorrect player outcome here is refusal despite verifiable equivalence. The generator applies its narrow text rules at `tools/build_catalog.py:88–112` and classifies unmatched wording at `:242–258`. [Rare Candy SUM 129](https://www.pokemon.com/uk/pokemon-tcg/pokemon-cards/series/sm1/129/) · [2026 rotation notice with SUM Rare Candy and Mega Evolution explicitly paired](https://www.pokemon.com/us/pokemon-news/2026-pokemon-tcg-standard-format-rotation-announcement) · [November 2026 deck list with MEG 125](https://www.pokemon.com/us/pokemon-tcg/product-gallery/mega-greninja-ex-league-battle-deck) · [Original Pokémon Catcher DEX 111](https://www.pokemon.com/us/pokemon-tcg/pokemon-cards/series/bw5/111) · [Official errata, January 22, 2026](https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/trading-card-game/tcg_errata.pdf)

## Tournament deck control

Import [sao-paulo.txt](fixtures/sao-paulo.txt) unchanged and finalize. The expected and observed result is a 60-card deck with 25 exact printing rows and 13 Basic Pokémon. Compare names, set codes, collector numbers, marks and quantities to [sao-paulo-printings.tsv](fixtures/sao-paulo-printings.tsv). Keep Basic Darkness Energy MEE 15 as submitted. [sao-paulo-odds.pdl](fixtures/sao-paulo-odds.pdl) must produce `38962/97527` raw-seven and `4675440/9797437` kept-seven for at least one N’s Zorua. The four N’s Zorua copies are Basic, so the kept-seven fraction is `[C(60,7) − C(56,7)] / [C(60,7) − C(47,7)]`. At `5cac7ca` the printing map and both fractions pass. The CLI also says “every printing is legal” while separately saying the ban list is unchecked. When the ban list has no verified result, the success line must qualify eligibility as mark/reprint-based with bans unchecked. [Submitted winning list](https://www.limitlesstcg.com/decks/list/31359)

## Eligibility dates and evidence

| Input | Expected | Observed at `5cac7ca` |
| --- | --- | --- |
| Mega Rayquaza ex DLR 84 | Record **2026-11-20** as first tournament eligibility for this printing. It was released on 2026-11-06 and is eligible on the snapshot date. | Records **2026-11-06** as both release and first eligibility. The snapshot verdict is correct and the stored first-eligibility date is wrong. |
| [kyogre.pdl](fixtures/kyogre.pdl) and [kyogre.txt](fixtures/kyogre.txt) | Preserve Kyogre **MEP 117**. Use the publisher’s verified first-eligible date **2026-11-20**. Where no historical date is supported, state that clearly and keep it unknown. A later observation alone cannot establish the earlier date. | Imports the right card and finalizes. The record has no first-eligible date. Its basis cites a Limitless reading on **2026-11-29**, one day after the snapshot. This is unsupported historical provenance in the catalog, although the snapshot verdict agrees with Play! Pokémon. The runner reports `REVIEW` for this missing date. |
| Paradise Resort SVP 150 | The specific 2024 Worlds promo cannot have been eligible before August 2024. The exact first tournament-eligible day is outside the evidence for this check. | Records the Scarlet & Violet promo series date **2023-01-01** as first eligibility for this printing. The runner reports `FAIL` for that incorrect date. |

The generator copies release into eligibility for directly eligible cards at `tools/build_catalog.py:225–241` and leaves supplement dates unknown at `:351–376`. DLR 84 and MEP 117 are at snapshot lines 4582 and 10091. [Delta Reign release](https://press.pokemon.com/en/Pokemon-TCG-Mega-EvolutionDelta-Reign) · [Tournament handbook §4.1.2](https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/play-pokemon/rules/play-pokemon-tcg-tournament-handbook-en.pdf) · [Official promo legality schedule](https://www.pokemon.com/us/pokemon-tcg-promo-card-legality-status) · [Publisher’s June 2024 announcement of the August Worlds-exclusive Paradise Resort](https://pokemon.gamespress.com/Exclusive-Pikachu-Plush-and-Paradise-Resort-Promo-Card-Revealed-for-Up) · [Paradise Resort SVP 150 card entry](https://www.pokemon.com/us/pokemon-tcg/pokemon-cards/series/svp/150/)

## Additional confirmed scanner case

Team Rocket’s Nidorino DRI 118 must point to Team Rocket’s Nidoran♂ DRI 117. At `5cac7ca`, the DRI 118 predecessor key is `team_rockets_nidoran`, which maps to the female DRI 114, while the male DRI 117 is under `team_rockets_nidoran_2`. See `data/catalog/standard-2026-11-28.rktd:4850`. [Official card entry](https://www.pokemon.com/es/jcc-pokemon/cartas-pokemon/series/sv10/118/) · [English card face](https://limitlesstcg.com/cards/DRI/118) · [Publisher’s May 30, 2025 release announcement](https://press.pokemon.com/en/Pokemon-Trading-Card-Game-Scarlet-VioletDestined-Rivals-Releases-Today)
