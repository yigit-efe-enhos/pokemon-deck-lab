#!/usr/bin/env python3
"""CLI and workspace regressions for exact numeric joins and partial constraints.

Run from the repository root with `python3 ui/direction-b/tests/language-fixes.test.py`.
PDL_LANGUAGE_FIX_ARTIFACTS optionally saves public CLI and HTTP replies.
"""

import contextlib
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request
from fractions import Fraction
from math import comb


WORKSPACE = Path(__file__).resolve().parents[1]
ROOT = WORKSPACE.parents[1]
RILEY = (ROOT / "data/riley.txt").read_text(encoding="utf-8")
FRESH_NAME = "audit_fresh"
FRESH = "2 Dreepy TWM 128\n1 Budew ASC 16\n57 Fire Energy MEE 10\n"
RILEY_SINGLETONS = [
    {"C": card, "N": "1"}
    for card in (
        "dudunsparce", "dunsparce", "fezandipiti_ex", "judge", "meowth_ex",
        "rosas_encouragement", "unfair_stamp",
    )
]
ORIGINAL_PARTIAL = "partial(notes, size(60), exactly(2, bosss_orders), basics(0))."
ORIGINAL_RAW = "prob(notes, raw_seven, in_hand(bosss_orders), R)."
ORIGINAL_KEPT = "prob(notes, kept_seven, in_hand(bosss_orders), K)."
FRESH_PARTIAL = "partial(notes, size(60), exactly(2, dreepy), exactly(57, fire_energy), basics(3))."
FRESH_KEPT = "prob(notes, kept_seven, in_hand(dreepy), P)."
TWO_OF_THREE = str(Fraction(comb(60, 7) - comb(58, 7), comb(60, 7) - comb(57, 7)))
PRINTING = "partial(printing_probe, size(60), exactly(2, meg_114))."
UNKNOWN = "partial(unknown_probe, size(60), exactly(2, no_such_pokemon_card))."
ZERO_MASS = "keep condition has probability 0"


def both_orders(label, first, second, rows):
    return [
        (f"{label}-forward", f"{first}, {second}.", rows),
        (f"{label}-reverse", f"{second}, {first}.", rows),
    ]


RILEY_JOINS = [
    *both_orders("riley-singletons", "prob(riley, draw(60), in_hand(budew), N)",
                 "in_deck(riley, C, N)", RILEY_SINGLETONS),
    *both_orders("riley-zero", "prob(riley, draw(0), in_hand(budew), N)",
                 "count(riley, special_energy, N)", [{"N": "0"}]),
    *both_orders("riley-equal-fraction", "prob(riley, raw_seven, in_hand(budew), N)",
                 "eval(riley, 196/885, N)", [{"N": "196/885"}]),
    *both_orders("riley-unequal-fraction", "prob(riley, raw_seven, in_hand(budew), N)",
                 "eval(riley, 197/885, N)", []),
]
FRESH_JOINS = [
    *both_orders("fresh-singleton", "prob(audit_fresh, draw(60), in_hand(budew), N)",
                 "in_deck(audit_fresh, C, N)", [{"C": "budew", "N": "1"}]),
    *both_orders("fresh-equal-fraction", "prob(audit_fresh, raw_seven, in_hand(budew), N)",
                 "eval(audit_fresh, 7/60, N)", [{"N": "7/60"}]),
]


def capture(name, text):
    configured = os.environ.get("PDL_LANGUAGE_FIX_ARTIFACTS")
    if configured:
        folder = Path(configured)
        folder.mkdir(parents=True, exist_ok=True)
        (folder / name).write_text(text, encoding="utf-8")


def repl(name, script, catalog="standard"):
    result = subprocess.run(["bin/pdl", "repl", "--catalog", catalog], cwd=ROOT,
                            input=script, capture_output=True, text=True, check=True, timeout=30)
    capture(f"{name}.repl.txt", result.stdout)
    capture(f"{name}.repl.stderr.txt", result.stderr)
    answers = {}
    for block in re.split(r"^\?- ", result.stdout, flags=re.MULTILINE)[1:]:
        query, _, answer = block.partition("\n")
        answers[query] = answer.strip()
    return answers


def conjunction(first, second):
    return f"{first.removesuffix('.')}, {second}"


@contextlib.contextmanager
def workspace_server():
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    url = f"http://127.0.0.1:{port}"
    env = dict(os.environ, PORT=str(port), PDL_OPENING_EVAL="")
    with tempfile.TemporaryFile(mode="w+") as log:
        process = subprocess.Popen([sys.executable, str(WORKSPACE / "server.py")],
                                   cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 60
            while process.poll() is None and time.monotonic() < deadline:
                try:
                    with urllib.request.urlopen(f"{url}/api/riley", timeout=1):
                        break
                except OSError:
                    time.sleep(0.05)
            else:
                log.seek(0)
                raise RuntimeError(f"Workspace server did not start:\n{log.read()}")
            yield url
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


class CliLanguageFixes(unittest.TestCase):
    def assert_joins(self, answers, cases):
        for _, query, expected in cases:
            with self.subTest(query=query):
                answer = answers[query]
                if not expected:
                    self.assertEqual(answer, "false.", answer)
                    continue
                rows = [
                    dict(re.findall(r"([A-Z][A-Za-z0-9_]*) = (\d+(?:/\d+)?|[a-z][a-z0-9_]*)", line))
                    for line in answer.splitlines()
                ]
                self.assertCountEqual(rows, expected, answer)

    def test_riley_numeric_joins_in_both_orders(self):
        script = "\n".join(query for _, query, _ in RILEY_JOINS) + "\n"
        self.assert_joins(repl("riley-numeric", script), RILEY_JOINS)

    def test_fresh_deck_numeric_joins_in_both_orders(self):
        setup = f"paste({FRESH_NAME}).\n{FRESH}end.\nfinalize({FRESH_NAME}).\n"
        script = setup + "\n".join(query for _, query, _ in FRESH_JOINS) + "\n"
        answers = repl("fresh-numeric", script)
        self.assertEqual(answers[f"finalize({FRESH_NAME})."], "true.")
        self.assert_joins(answers, FRESH_JOINS)

    def test_original_partial_in_standard_and_slice(self):
        script = "\n".join([ORIGINAL_PARTIAL, ORIGINAL_RAW, ORIGINAL_KEPT, ""])
        for catalog in ("standard", "slice"):
            with self.subTest(catalog=catalog):
                answers = repl(f"original-partial-{catalog}", script, catalog)
                self.assertEqual(answers[ORIGINAL_PARTIAL], "true.")
                self.assert_joins(answers, [("raw", ORIGINAL_RAW, [{"R": "196/885"}])])
                self.assertTrue(answers[ORIGINAL_KEPT].startswith(f"error: {ZERO_MASS}"), answers)

    def test_standard_partial_names_and_diagnostics(self):
        multi_name = conjunction(FRESH_PARTIAL, FRESH_KEPT)
        answers = repl("standard-partial-names", "\n".join([multi_name, PRINTING, UNKNOWN, ""]))
        self.assert_joins(answers, [("known", multi_name, [{"P": TWO_OF_THREE}])])
        self.assertRegex(answers[PRINTING], r"^error: .*meg_114 is a printing of bosss_orders")
        self.assertRegex(answers[UNKNOWN], r"^error: .*no_such_pokemon_card.*(?:not in|unknown)")


class WorkspaceLanguageFixes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        stack = contextlib.ExitStack()
        cls.addClassCleanup(stack.close)
        cls.url = stack.enter_context(workspace_server())

    def post(self, endpoint, payload):
        request = urllib.request.Request(
            f"{self.url}/api/{endpoint}",
            data=json.dumps(payload).encode(),
            headers={"Content-Type": "application/json"},
        )
        with urllib.request.urlopen(request, timeout=125) as reply:
            return json.load(reply)

    def explain(self, label, query, *, name="riley", text=RILEY):
        response = self.post("explain", {"query": query, "name": name, "text": text})
        capture(f"{label}.http.json", json.dumps(response, indent=2) + "\n")
        self.assertTrue(response["ok"], response)
        self.assertEqual(response["query"], query)
        return response["result"]

    def assert_rows(self, result, expected):
        self.assertEqual(result["status"], "values" if expected else "false", result)
        rows = [{binding["var"]: binding["exact"] for binding in row} for row in result["rows"]]
        self.assertCountEqual(rows, expected, result)

    def assert_joins(self, cases, **deck):
        for label, query, expected in cases:
            with self.subTest(query=query):
                result = self.explain(label, query, **deck)
                self.assert_rows(result, expected)
                for row in result["rows"]:
                    binding = next(cell for cell in row if cell["var"] == "N")
                    self.assertEqual(binding["kind"], "probability" if query.startswith("prob(") else "number")

    def test_riley_numeric_joins_in_both_orders(self):
        self.assert_joins(RILEY_JOINS)

    def test_fresh_deck_numeric_joins_in_both_orders(self):
        self.assert_joins(FRESH_JOINS, name=FRESH_NAME, text=FRESH)

    def test_distinguishes_incompatible_variables_from_empty_joins(self):
        for query in ("card(C), in_deck(riley, C, N).", "in_deck(riley, C, N), card(C)."):
            with self.subTest(query=query):
                result = self.explain("shared-role-conflict", query)
                self.assertEqual(result["status"], "error", result)
                for detail in ("variable C", "card(C)", "printing ID", "card name", "in_deck(riley, C, N)"):
                    self.assertIn(detail, result["message"])
        result = self.explain("no-matching-roles", "basic(C), in_deck(riley, C, N), N > 4.")
        self.assert_rows(result, [])

    def test_reports_structured_corrections_and_validation_scope(self):
        typo = "\n" + RILEY.replace("2 Budew ASC 16", "  2 Budeq ASC 16  ")
        deck = {"name": "audit_draft", "text": typo}
        check = self.post("check", deck)
        self.assertEqual(check["stage"], "ready", check)
        self.assertIs(check["checks"]["bansVerified"], False)
        self.assertGreater(check["checks"]["unknownEligibilityDates"], 0)
        [note] = check["notes"]
        self.assertEqual(note["line"], 9)
        self.assertEqual(note["correction"], {
            "original": "Budeq", "resolved": "Budew", "printing": "ASC 16", "row": "  2 Budeq ASC 16  ",
        })
        query = "in_deck(audit_draft, budew, N)."
        direct = self.post("explain", {**deck, "query": query})
        lazy = self.post("explain", {"decks": [{**deck, "lazy": True}], "query": query})
        for reply in (direct, lazy):
            self.assert_rows(reply["result"], [{"N": "2"}])
            self.assertEqual(reply["deckNotes"]["audit_draft"], check["notes"])

        deck["text"] = typo.replace("Budeq", "Dreepy")
        conflict = self.post("check", deck)
        self.assertFalse(conflict["ok"])
        [issue] = conflict["issues"]
        self.assertEqual((issue["line"], issue["row"]), (9, "2 Dreepy ASC 16"))
        self.assertIn("use the printed name Budew", issue["fix"])

    def test_original_partial_and_stateless_followups(self):
        result = self.explain("original-partial", ORIGINAL_PARTIAL)
        self.assertEqual(result["status"], "true", result)
        raw = self.explain("original-partial-raw", conjunction(ORIGINAL_PARTIAL, ORIGINAL_RAW))
        self.assert_rows(raw, [{"R": "196/885"}])
        kept = self.explain("original-partial-kept", conjunction(ORIGINAL_PARTIAL, ORIGINAL_KEPT))
        self.assertEqual(kept["status"], "error", kept)
        self.assertIn(ZERO_MASS, kept["message"])

    def test_standard_partial_names_and_diagnostics(self):
        result = self.explain("partial-multi-names", conjunction(FRESH_PARTIAL, FRESH_KEPT))
        self.assert_rows(result, [{"P": TWO_OF_THREE}])
        result = self.explain("partial-printing", PRINTING)
        self.assertEqual(result["status"], "error", result)
        self.assertIn("meg_114 is a printing of bosss_orders", result["message"])
        result = self.explain("partial-unknown", UNKNOWN)
        self.assertEqual(result["status"], "error", result)
        self.assertRegex(result["message"], r"no_such_pokemon_card.*(?:not in|unknown)")


if __name__ == "__main__":
    unittest.main(verbosity=2)
