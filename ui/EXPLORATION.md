# UI exploration: two directions for Pokémon Deck Lab

Branch `ui-design-exploration`, started from release-integration `ccd6e0e`. Nothing here is merged; the tested release is untouched.

Run each from the repo root (the engine and `/api/*` are identical, only the front end differs):

    PORT=4731 python3 ui/direction-a/server.py   # A  "Notebook"
    PORT=4733 python3 ui/direction-b/server.py   # B  "Pokédex split"
    PORT=4720 python3 ui/workspace/server.py     # baseline, unchanged

`ux.js` / `ux.css` are the same in both. `dir.css` (and B's `index.html` rail and lens markup) is what differs. `app.js` has eight small hook calls into `UX`.
The optional Lean checker lives in each worktree’s `lean/.lake/build/bin/`. For a fresh worktree, follow the [Lean build instructions](../lean/README.md).

## References that influenced the work (ideas only, no code copied)

| Repo | License | Taken |
|---|---|---|
| xtermjs/xterm.js | MIT | `BufferService.isUserScrolling`: follow new output only if the user did not scroll away. Basis of "your scroll wins". |
| marimo-team/marimo | Apache-2.0 | The small floating "scroll to bottom" pill, adapted to a "New answer" pill. |
| jupyterlab/jupyterlab | BSD-3-Clause | Code Console: pinned prompt cell with executed cells around it, past cells dimmed. Basis of A's dock and B's bottom prompt. |
| graphql/graphiql | MIT | History items that reload into the editor. Basis of the reopen-a-row interaction. |
| konradthiemann/Pokekon | MIT | Palette and panel discipline for B (shell red `#d62828`-family, playmat `#eef3fb`, ink `#0f172a`, yellow `#ffcb05`), tabular numerals, flat bordered panels. Hex values only. |
| leovargasdev/pokedex | MIT | Confirmed the type-colour approach; no values copied. |

## Assets

* **pokebar (adimalkar/pokebar)** was checked: MIT covers its Linux Waybar code only; its sprites are credited to PokeAPI and The Pokémon Company and carry no reuse grant. **None were copied.** The busy runner is an original SVG creature drawn for this project. Swapping in licensed art later is a one-element change (`#runner` in `ux.js`).
* The opening animations are original CSS: A flips the deck card in, B splits a red/white shell open. Nothing is a Poké Ball, Pokédex logo, sprite or card art.
* Opening-animation repos looked at (pokeballs.css MIT, pokemon-cards-css GPL-3.0, others unlicensed) were inspiration only.

## Known gaps

* Existing `ui/workspace/tests/*` were not re-pointed at the copies; several assert text these directions deliberately remove.
* In B, reopening swaps the stage, so "row stays put" is not meaningful there (the rail item stays; the stage changes).
* A's compressed rows come after a column-reverse transcript; keyboard order inside the transcript therefore reads oldest to newest while the screen reads newest first.

## B polish round (direction-b only; A stays frozen at 63efbc4)

* Welcome sections (Andrew card, Worlds moments, Example decks) live in `#start` and step aside once you type, run, or restore a session with history or a deck draft. Header links bring them back above the stage; "Hide" dismisses them.
* Gap fix: `stage.js` now takes the hidden intermediate row out of the layout when the intro finishes (it used to stay reserved, 335 px for the long Andrew query, and Animate off never touched settled entries).
* Deck spellcheck: a resolved typo is an amber squiggle under the differing word, a compact suggestion on hover, caret or tap, Alt+Enter / Ctrl+. to accept. Conflicts such as "Dreepy ASC 16" keep the red row, gutter mark and Fix message.
* Mascot: an original owl (no Pokémon art is licensed for reuse). Starts at once on Run, Ctrl/Cmd+Enter and outlined-term reruns, finishes a stride and settles; static under reduced motion; its slot is always reserved.
* One Lean disclosure per value: "Checked by Lean · Why?"; the counting (fraction, inputs, deck revision) is inside that panel.
* Opening is in the HTML from first paint (about 1.25 s) and replays on every refresh.

## B polish, round 3

* **Menu reachability (root cause).** The term-edit menu had two real problems on B, neither a test assumption. (1) It always opened below its term; with the pinned prompt a 24-option menu ran off the screen (term at y=601, menu to y=1061, "Ultra Ball" at y=1278 on an 887 px view), so the pointer had to leave the menu to reach an option and it closed. It now stays on screen: below the term when it fits above the prompt, otherwise above it, otherwise shortened to the room below and scrolling inside. (2) Moving to another term while a menu was open switched menus with zero delay, so a diagonal path from the deck term to its own menu grazed the neighbouring term on a wrapped line and swapped to that term's menu. Switching now needs the same short dwell as the first open (150 ms). Verified with a human-speed pointer (16 ms steps) on B and on the baseline; no forced clicks.
* Story cards: one at a time, claim first ("Did trading an Ultra Ball for a second Budew cost Andrew his opening hand?"), match context and sources behind one disclosure, shrink to a title once run, step aside when you ask something else, and *Next* replaces the card. The wording uses only what is in `data/stories.json` (list contents and results); nothing is attributed to commentators.
* Full-width panels, compact deck status with a "What was checked" disclosure, one-line "Depends on the imported printings" disclosures, red error blocks, owl runs until the sentence has formed, no arrows when Animate is off (a two-way term/phrase highlight instead), duplicate text removed (deck named once, exact result stated once).

Known gaps: none in the browser suites. `ui/direction-b/tests/*` were adapted where B changed on purpose: one answer at a time (rail), welcome doors replaced by the deck dropdown and header links, story context behind a disclosure, counting inside each value's Why panel, the settled sentence directly under the query.

## b-usability-polish (from 2bee671)

Three reported problems, then the five voted findings from the usability pass.

1. **Composer covers answers.** The composer is its own layout row (`.composer` under `#scroll` inside `.stage-main`), no longer sticky over the answer. The answer pane scrolls in the space above it and a taller draft takes room from the pane (capped at 34% of the console, 24% on a phone) instead of covering it. Checked at 1440×900 and 390×844 with a 1, 5 and 9 line draft: the last line of a fully expanded Lean "Why?" stays inside the pane and its last control activates.
2. **Example decks link.** It opens a panel over the conversation (always open, never the old toggled-shut summary), whatever the scroll position. Choosing a deck shows it and focuses the composer; nothing is run and the draft and chat are untouched. Esc, the same link, "Hide", or going back to the composer closes it.
3. **Worlds story.** The Andrew moment leads with "Would you cut the fourth Ultra Ball for a second Budew?". You choose, the engine compares both lists, and the card shows Budew and Ultra Ball in the kept seven and Budew in play by the end of turn one, with point differences taken from the unrounded values. The Prize tangent is its own moment, "How rare is it for both Budew to be Prized?", with its own runnable question.

Findings: "Ask about this deck" focuses the composer (no auto-run, draft kept); keyboard selection highlights the option clearly, matches typed text from the top of the list, Enter takes what is highlighted, and focus returns to the rebuilt term; the post-answer chip reads "Run variation: …" and runs one click as a new turn without touching a draft; Full report shows the route comparison first, shared assumptions once and differences beside each deck; decks are named by what produced them ("Riley’s deck · −1 Lillie, +1 Boss") and a result computed on a deck other than the editor's says "Queried …".
