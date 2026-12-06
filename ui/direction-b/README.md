# The Deck Lab browser workspace

For players, [Using Deck Lab](USING_DECK_LAB.md) covers the controls, example decks and DSL. To launch the workspace from the repository root, run `./ui/direction-b/open.sh`. It prints the URL of the server for this checkout.

## Run the test suites

Build the [optional Lean checker](../../README-technical.md#start-the-browser) before running the checks that expect a badge. Use Python 3.9 or later for the tests and Node.js with built-in `fetch`. Install Playwright and its Chromium browser. If Playwright is installed outside the project, set `PLAYWRIGHT` to the module directory.

```sh
b_url=$(./ui/direction-b/open.sh)
(
  set -e
  make test
  python3 ui/tests/launcher.test.py
  for suite in ui/direction-b/tests/*.test.py; do python3 "$suite"; done
  for suite in ui/direction-b/tests/*.test.js; do node "$suite" "$b_url"; done
)
```

## Where to make a change

| Change | Source |
| --- | --- |
| Add a tournament list | Add its deck text and source to the [collection](../../data/collection.json). The picker reads this manifest. |
| Add an example or variation | The [example catalog](../../data/examples.json) holds the question, DSL, prerequisites, expected output and variations. [Example tests](../../tests/examples.rkt) run those questions against the engine. |
| Add a Worlds moment | The [stories](../../data/stories.json) contain the sources, editable question and expected answers. The [story tests](../../tests/stories.rkt) check the registered lists and results. |
| Change how a query becomes English | The [explainer](../../src/explain.rkt) emits the English text and term mappings. The [answer stage](stage.js) renders the links between them. |
| Change a report or the conversation history | [Reports](reports.js) render the engine response. [Conversations](conversations.js) keep the questions, results and drafts. |
| Inspect a Lean badge | The [server](server.py) handles the workspace request. [Lean verification](../../lean/README.md) documents what the checker proves. |

The running owl and shell-opening animation were drawn for this project. PokéBar inspired the runner, Pokekon informed the palette, and the console and history interactions drew on xterm.js, marimo, JupyterLab and GraphiQL. [PokéBar](https://github.com/adimalkar/pokebar) · [Pokekon](https://github.com/konradthiemann/Pokekon)
