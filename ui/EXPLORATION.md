# UI exploration: two directions for Pokémon Deck Lab

Branch `ui-design-exploration`, started from release-integration `ccd6e0e`. Nothing here is merged; the tested release is untouched.

Run each from the repo root (the engine and `/api/*` are identical, only the front end differs):

    PORT=4731 python3 ui/direction-a/server.py   # A  "Notebook"
    PORT=4732 python3 ui/direction-b/server.py   # B  "Pokédex split"
    PORT=4720 python3 ui/workspace/server.py     # baseline, unchanged

`ux.js` / `ux.css` are the same in both. `dir.css` (and B's `index.html` rail and lens markup) is what differs. `app.js` has eight small hook calls into `UX`.
Lean checks need `lean/.lake` (gitignored; link it from a built checkout).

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
