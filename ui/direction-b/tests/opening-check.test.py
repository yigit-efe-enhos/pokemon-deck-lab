#!/usr/bin/env python3
"""Run with Python 3 after `make` and `cd lean && lake build opening-eval`.

PDL_OPENING_EVAL overrides the evaluator in the real-evaluator tests.
PDL_OPENING_CHECK_ARTIFACTS optionally saves representative HTTP replies.
"""

import contextlib
import copy
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request
from collections import Counter
from fractions import Fraction
from itertools import combinations
from math import comb
from pathlib import Path


WORKSPACE = Path(__file__).resolve().parents[1]
ROOT = WORKSPACE.parents[1]
DEFAULT_EVAL = ROOT / "lean/.lake/build/bin/opening-eval"
RILEY = (ROOT / "data/riley.txt").read_text(encoding="utf-8")
RAW_BUDEW = "prob(riley, raw_seven, in_hand(budew), P)."
KEPT_BUDEW = "prob(riley, kept_seven, in_hand(budew), P)."
OVERLAP = "prob(riley, raw_seven, and(in_hand(budew), at_least(2, basic)), P)."
OVERLAP_RESULT = {"status": "ok", "fraction": "43610/292581"}


def hammer_query():
    examples = json.loads((ROOT / "data/examples.json").read_text(encoding="utf-8"))["examples"]
    return next(example["dsl"] for example in examples if example["id"] == "odds-02")


def checker_request(check):
    return {key: check[key] for key in ("atoms", "printings", "observation", "event", "sourceEvent", "catalog")}


def explain(url, query, *, name="riley", text=RILEY, edits=None):
    body = {"name": name, "text": text, "query": query}
    if edits is not None:
        body["edits"] = edits
    request = urllib.request.Request(
        f"{url}/api/explain",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(request, timeout=125) as reply:
        return json.load(reply)


@contextlib.contextmanager
def workspace_server(evaluator):
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    url = f"http://127.0.0.1:{port}"
    env = dict(os.environ, PORT=str(port))
    if evaluator is None:
        env.pop("PDL_OPENING_EVAL", None)
    else:
        env["PDL_OPENING_EVAL"] = str(evaluator)
    with tempfile.TemporaryFile(mode="w+") as log:
        process = subprocess.Popen(
            [sys.executable, str(WORKSPACE / "server.py")],
            cwd=ROOT,
            env=env,
            stdout=log,
            stderr=subprocess.STDOUT,
        )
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


def capture(name, response):
    directory = os.environ.get("PDL_OPENING_CHECK_ARTIFACTS")
    if directory:
        path = Path(directory)
        path.mkdir(parents=True, exist_ok=True)
        (path / f"{name}.json").write_text(json.dumps(response, indent=2) + "\n", encoding="utf-8")


def pair_hit(draw, first, second):
    """Inclusion–exclusion for two disjoint name filters in Riley's 60."""
    all_hands = comb(60, draw)
    hits = all_hands - comb(60 - first, draw) - comb(60 - second, draw)
    return Fraction(hits + comb(60 - first - second, draw), all_hands)


class OpeningChecks(unittest.TestCase):
    def result(self, response):
        self.assertTrue(response["ok"], response)
        return response["result"]

    def checks(self, result):
        checks = result["openingChecks"]
        ids = [check["id"] for check in checks if check["scope"] == "opening_probability"]
        for check_id in ids:
            self.assertIs(type(check_id), int)
        self.assertEqual(len(set(ids)), len(ids))
        return checks

    def only_check(self, result, status="agreement", scope="opening_probability"):
        checks = self.checks(result)
        self.assertEqual(len(checks), 1, checks)
        check = checks[0]
        self.assertEqual(check["status"], status, check)
        self.assertEqual(check["scope"], scope, check)
        return check

    def same_probability(self, check, fraction):
        self.assertEqual(check["status"], "agreement", check)
        self.assertEqual(check["scope"], "opening_probability", check)
        expected = {"status": "ok", "fraction": str(fraction)}
        self.assertEqual(check["racket"], expected)
        self.assertEqual(check["lean"], expected)
        if "replay" in check:
            self.assertEqual(check["replay"]["request"], check["replay"]["echo"])

    def only_binding(self, result, *, var="P"):
        self.assertEqual(result["status"], "values", result)
        [[binding]] = result["rows"]
        self.assertEqual(binding["var"], var)
        return binding

    def checked_binding(self, result, expected):
        check = self.only_check(result)
        self.same_probability(check, expected)
        binding = self.only_binding(result)
        self.assertEqual(binding["exact"], str(expected))
        self.assertEqual(binding["openingCheck"], check["id"])
        return check


class RealEvaluator(OpeningChecks):
    @classmethod
    def setUpClass(cls):
        override = os.environ.get("PDL_OPENING_EVAL")
        evaluator = Path(override if override is not None else DEFAULT_EVAL).resolve()
        if not evaluator.is_file() or not os.access(evaluator, os.X_OK):
            raise RuntimeError(f"Build the opening evaluator before running this test: {evaluator}")
        stack = contextlib.ExitStack()
        cls.addClassCleanup(stack.close)
        cls.url = stack.enter_context(workspace_server(evaluator if override is not None else None))
        cls.evaluator = evaluator

    def test_hammer_example_and_seven_card_edit(self):
        query = hammer_query()
        for size, expected in [(10, "525/53159"), (7, "7/190")]:
            with self.subTest(size=size):
                result = self.result(explain(self.url, query.replace("draw(10)", f"draw({size})")))
                check = self.checked_binding(result, expected)
                source = check["sourceEvent"]
                self.assertEqual([arg["op"] for arg in source["args"]], ["exactly", "at_least", "or"])
                self.assertEqual(source["args"][0]["args"][1], {"kind": "trainerKind", "label": "item"})
                self.assertEqual(source["args"][1]["args"][1], {"kind": "name", "label": "crushing_hammer"})

    def test_hammer_printings_against_distinct_physical_cards(self):
        # Keep the catalog facts and both representations produced by the live DSL.
        # Shrink only the Energy quantity for exhaustive enumeration on tiny decks.
        text = ("1 Crushing Hammer POR 71\n1 Crushing Hammer SVI 168\n1 Buddy-Buddy Poffin TEF 144\n"
                "1 Ultra Ball MEG 131\n1 Judge POR 76\n1 Budew ASC 16\n54 Fire Energy MEE 10\n")
        result = self.result(explain(self.url, hammer_query().replace("draw(10)", "draw(2)"), text=text))
        wire = checker_request(self.checked_binding(result, "1/354"))
        items = {"por_71", "svi_168", "tef_144", "meg_131"}
        hammers = {"por_71", "svi_168"}
        def wins(hand):
            ids = [printing for printing, _ in hand]
            supporters = ids.count("por_76")
            return (sum(p in items for p in ids) == 2 and any(p in hammers for p in ids)
                    and (supporters == 0 or (supporters == 1 and "tef_144" in ids)))

        for energy in (2, 5):
            next(row for row in wire["printings"] if row["id"] == "mee_10")["qty"] = energy
            cards = [(row["id"], i) for row in wire["printings"] for i in range(row["qty"])]
            for size in range(len(cards) + 1):
                with self.subTest(energy=energy, size=size):
                    expected = Fraction(sum(wins(hand) for hand in combinations(cards, size)), comb(len(cards), size))
                    wire["observation"]["k"] = size
                    proc = subprocess.run([str(self.evaluator), "workspace-json"], input=json.dumps(wire),
                                          text=True, capture_output=True, check=True, timeout=10)
                    response = json.loads(proc.stdout)
                    self.assertEqual(response["request"], wire)
                    self.assertEqual(response["result"], {"status": "ok", "num": str(expected.numerator),
                                                         "den": str(expected.denominator)})

    def test_mismatched_inputs_cannot_badge_even_at_the_same_probability(self):
        # Five and six Hammers are both impossible. An exact-answer comparison alone accepts the mistake.
        result = self.result(explain(self.url, "prob(riley, draw(7), at_least(5, crushing_hammer), P)."))
        wire = checker_request(self.checked_binding(result, 0))
        wrong_event = copy.deepcopy(wire)
        wrong_event["event"]["k"] = 6
        wrong_facts = copy.deepcopy(wire)
        next(row for row in wrong_facts["catalog"] if row["name"] == "crushing_hammer")["name"] = "ultra_ball"
        downgraded = copy.deepcopy(wire)
        downgraded["sourceEvent"]["args"][1] = {
            "label": "crushing_hammer", "kind": "rows",
            "rows": [i for i, row in enumerate(wire["catalog"]) if row["name"] == "crushing_hammer"],
        }
        missing_source = {key: value for key, value in wire.items() if key != "sourceEvent"}
        # Give the actual agreement gate each pair as its own original input. A faithful echo
        # of a corrupt pair and the correct numeric zero must still be insufficient for a badge.
        compare = ('(begin (require json "src/lean-check.rkt") '
                   '(write-json (compare-opening-check (read-json) (hasheq (quote status) "ok" (quote fraction) "0"))))')
        for label, req in [("event", wrong_event), ("catalog", wrong_facts),
                           ("downgraded name", downgraded), ("missing source", missing_source)]:
            with self.subTest(label=label):
                proc = subprocess.run(["racket", "-e", compare], cwd=ROOT, input=json.dumps(req),
                                      env=dict(os.environ, PDL_OPENING_EVAL=str(self.evaluator)),
                                      text=True, capture_output=True, check=True, timeout=15)
                outcome = json.loads(proc.stdout)
                self.assertIn(outcome["status"], ("unavailable", "disagreement"), outcome)
                self.assertEqual(outcome["racket"], {"status": "ok", "fraction": "0"})

    def test_exact_probabilities(self):
        raw = "raw_seven"
        kept = "kept_seven"
        cases = [
            (raw, "in_hand(budew)", "196/885"),
            (kept, "in_hand(budew)", "80997/284381"),
            (raw, "in_hand(lillies_determination)", "38962/97527"),
            (kept, "in_hand(lillies_determination)", "861883/2275048"),
            (raw, "and(in_hand(budew), at_least(2, basic))", "43610/292581"),
            (raw, "and(in_hand(budew), at_least(2, and(basic, not(budew))))", "2744/54549"),
            ("draw(2)", "and(in_hand(or(budew, dreepy)), in_hand(or(budew, lillies_determination)))", "133/1770"),
            ("draw(10)", "and(in_hand(budew), in_hand(dragapult_ex))", pair_hit(10, 2, 3)),
            (raw, "and(in_hand(budew), not(at_most(0, budew)))", "196/885"),
            (raw, "or(in_hand(budew), not(in_hand(budew)))", 1),
            (raw, "and(in_hand(budew), not(in_hand(budew)))", 0),
            (raw, "and(true, or(false, in_hand(budew)), not(false))", "196/885"),
            (raw, "at_least(2, budew)", "7/590"),
            (raw, "at_most(1, budew)", "583/590"),
            (raw, "exactly(1, budew)", Fraction(2 * comb(58, 6), comb(60, 7))),
            (raw, "exactly(3, budew)", 0),
            (raw, "true", 1),
            (raw, "false", 0),
            (kept, "true", 1),
            (kept, "at_most(0, basic)", 0),
            ("draw(0)", "and(at_least(0, basic), exactly(0, budew))", 1),
            ("draw(0)", "in_hand(budew)", 0),
            ("draw(60)", "and(exactly(2, budew), exactly(11, basic))", 1),
            ("draw(60)", "at_most(10, basic)", 0),
            ("draw(1)", "in_hand(and(energy, type(fire)))", "1/20"),
        ]
        for sampler, event, expected in cases:
            query = f"prob(riley, {sampler}, {event}, P)."
            with self.subTest(query=query):
                response = explain(self.url, query)
                self.checked_binding(self.result(response), expected)
                if query == OVERLAP:
                    capture("agreement", response)

    def test_andrew_worlds_prizes(self):
        worlds = (ROOT / "data/decks/andrew-hedrick-worlds-2026.txt").read_text(encoding="utf-8")
        def query(observation, event="exactly(2, budew)"):
            source = f"prob(andrew_worlds, {observation}, {event}, P)."
            return self.result(explain(self.url, source, name="andrew_worlds", text=worlds))

        check = self.checked_binding(query("prizes"), "1525380/195938509")
        self.assertEqual(check["deck"], "andrew_worlds")
        self.assertEqual(check["observation"], {"kind": "prizes", "basic": 1})
        fixture = json.loads((ROOT / "lean/fixtures/andrew-worlds-budew.json").read_text(encoding="utf-8"))
        self.assertEqual({key: check[key] for key in ("atoms", "event", "observation", "printings")}, fixture)
        for hand, expected in [("not(in_hand(budew))", "15/1378"), ("exactly(1, budew)", "0")]:
            check = self.checked_binding(query(f"prizes({hand})"), expected)
            self.assertIn("handEvent", check["observation"])

        compound = "and(exactly(2, budew), at_least(2, basic))"
        self.checked_binding(query("prizes", compound), "1525380/195938509")
        self.checked_binding(query("prizes(exactly(1, budew))", compound), "0")
        result = query("prizes(exactly(3, budew))")
        self.assertEqual(result["status"], "error")
        check = self.only_check(result)
        self.assertEqual(check["racket"], {"status": "zeroConditionedMass"})
        self.assertEqual(check["lean"], check["racket"])

    def test_replays_the_deck_and_query_edits(self):
        baseline = self.checked_binding(self.result(explain(self.url, KEPT_BUDEW)), "80997/284381")
        edits = [
            {"term": "g0.2", "slot": 0, "text": "lillies_determination"},
            {"term": "g0.1", "slot": 0, "text": "raw_seven"},
        ]
        response = explain(self.url, KEPT_BUDEW, edits=edits)
        self.assertEqual(response["query"], "prob(riley, raw_seven, in_hand(lillies_determination), P).")
        edited = self.checked_binding(self.result(response), "38962/97527")
        self.assertEqual(edited["atoms"], ["lillies_determination"])
        self.assertNotEqual(edited["observation"], baseline["observation"])
        capture("edited", response)

        edited_list = RILEY.replace("2 Budew ASC 16", "1 Budew ASC 16").replace("3 Fire Energy MEE 10", "4 Fire Energy MEE 10")
        response = explain(self.url, RAW_BUDEW, text=edited_list)
        self.checked_binding(self.result(response), "7/60")

    def test_multiple_probabilities_link_to_their_bindings(self):
        query = "prob(riley, raw_seven, in_hand(budew), P), prob(riley, kept_seven, in_hand(lillies_determination), Q)."
        result = self.result(explain(self.url, query))
        checks = {check["id"]: check for check in self.checks(result)}
        self.assertEqual(len(checks), 2)
        [row] = result["rows"]
        self.assertEqual({binding["var"] for binding in row}, {"P", "Q"})
        expected = {"P": "196/885", "Q": "861883/2275048"}
        for binding in row:
            probability = expected[binding["var"]]
            self.assertEqual(binding["exact"], probability)
            self.same_probability(checks[binding["openingCheck"]], probability)

    def test_selector_can_distinguish_printings_of_one_name(self):
        text = "1 Dunsparce TEF 128\n3 Dunsparce JTG 120\n56 Fire Energy MEE 10\n"
        query = "prob(riley, draw(1), in_hand(and(dunsparce, hp_at_most(60))), P)."
        response = explain(self.url, query, text=text)
        self.checked_binding(self.result(response), "1/60")

    def test_variable_selector_rows_link_to_resolved_requests(self):
        query = "basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P)."
        result = self.result(explain(self.url, query))
        checks = {check["id"]: check for check in self.checks(result)}
        self.assertEqual(len(result["rows"]), 6)
        copies = {"budew": 2, "dreepy": 4, "dunsparce": 1, "fezandipiti_ex": 1, "meowth_ex": 1, "munkidori": 2}
        seen = set()
        for row in result["rows"]:
            bindings = {binding["var"]: binding for binding in row}
            card = bindings["C"]["exact"]
            seen.add(card)
            probability = bindings["P"]
            expected = Fraction(comb(60, 7) - comb(60 - copies[card], 7), comb(60, 7) - comb(49, 7))
            self.assertEqual(probability["exact"], str(expected))
            self.assertNotIn("openingCheck", bindings["C"])
            self.same_probability(checks[probability["openingCheck"]], expected)
        self.assertEqual(seen, set(copies))

    def test_checks_subprobability_but_does_not_certify_arithmetic(self):
        queries = {
            "arithmetic": "eval(riley, 2 * prob(raw_seven, in_hand(budew)), V).",
            "metric": "metric(doubled, 2 * prob(raw_seven, in_hand(budew))), value(riley, doubled, V).",
        }
        for name, query in queries.items():
            with self.subTest(query=query):
                response = explain(self.url, query)
                result = self.result(response)
                self.same_probability(self.only_check(result), "196/885")
                binding = self.only_binding(result, var="V")
                self.assertEqual(binding["exact"], "392/885")
                self.assertNotIn("openingCheck", binding)
                capture(name, response)

    def test_oversized_draw_has_the_same_typed_error(self):
        response = explain(self.url, "prob(riley, draw(61), in_hand(budew), P).")
        result = self.result(response)
        self.assertEqual(result["status"], "error")
        check = self.only_check(result)
        self.assertEqual(check["racket"], {"status": "oversizedDraw"})
        self.assertEqual(check["lean"], check["racket"])
        capture("oversized", response)

    def test_opening_turn_query_is_unsupported(self):
        query = "prob(riley, on_the_draw, in_play(budew), reach_basic(budew), P)."
        response = explain(self.url, query)
        result = self.result(response)
        check = self.only_check(result, status="unsupported", scope="query")
        self.assertEqual(check["reason"], "no-checkable-opening-probability")
        self.assertNotIn("openingCheck", self.only_binding(result))
        capture("unsupported", response)


def make_stub(directory, mutation, numerator, denominator):
    stub = directory / "fixture-evaluator"
    stub.write_text(
        f"#!{sys.executable}\n"
        "import json, sys\n"
        "request = json.load(sys.stdin)\n"
        f"{mutation}\n"
        "json.dump({\"protocol\": 1, \"request\": request, \"result\": "
        f"{{\"status\": \"ok\", \"num\": \"{numerator}\", \"den\": \"{denominator}\"}}}}, sys.stdout)\n",
        encoding="utf-8",
    )
    stub.chmod(0o755)
    return stub


class EvaluatorFailures(OpeningChecks):
    def explain_with_stub(self, mutation, numerator, denominator, query=OVERLAP):
        with tempfile.TemporaryDirectory() as tmp:
            executable = make_stub(Path(tmp), mutation, numerator, denominator)
            with workspace_server(executable) as url:
                return explain(url, query)

    def test_disagreement_preserves_the_racket_binding(self):
        response = self.explain_with_stub("", 1, 2)
        result = self.result(response)
        check = self.only_check(result, status="disagreement")
        self.assertEqual(check["reason"], "result-mismatch")
        self.assertEqual(check["racket"], OVERLAP_RESULT)
        self.assertEqual(check["lean"], {"status": "ok", "fraction": "1/2"})
        self.assertEqual(check["replay"]["request"], check["replay"]["echo"])
        quantities = Counter()
        for row in check["replay"]["request"]["printings"]:
            quantities[row["flags"]] += row["qty"]
        self.assertEqual(quantities, {"00": 49, "01": 9, "11": 2})
        binding = self.only_binding(result)
        self.assertEqual(binding["exact"], OVERLAP_RESULT["fraction"])
        self.assertEqual(binding["openingCheck"], check["id"])
        capture("disagreement", response)

    def test_reordered_echo_is_a_disagreement_even_if_fraction_matches(self):
        response = self.explain_with_stub('request["atoms"].reverse()', 43610, 292581)
        result = self.result(response)
        check = self.only_check(result, status="disagreement")
        self.assertEqual(check["reason"], "request-mismatch")
        self.assertEqual(check["racket"], OVERLAP_RESULT)
        self.assertEqual(check["lean"], OVERLAP_RESULT)
        request = check["replay"]["request"]
        echo = check["replay"]["echo"]
        self.assertNotEqual(echo, request)
        self.assertEqual(echo, dict(request, atoms=list(reversed(request["atoms"]))))
        binding = self.only_binding(result)
        self.assertEqual(binding["exact"], OVERLAP_RESULT["fraction"])
        self.assertEqual(binding["openingCheck"], check["id"])
        capture("request-mismatch", response)

    def test_prize_fraction_requires_the_same_hand_condition(self):
        result = self.result(self.explain_with_stub(
            'del request["observation"]["handEvent"]', 15, 1378,
            "prob(riley, prizes(not(in_hand(budew))), exactly(2, budew), P)."))
        check = self.only_check(result, status="disagreement")
        self.assertEqual(check["reason"], "request-mismatch")
        self.assertEqual(check["racket"], check["lean"])
        self.assertEqual(self.only_binding(result)["exact"], "15/1378")

    def test_missing_evaluator_preserves_the_racket_binding(self):
        with tempfile.TemporaryDirectory() as tmp:
            with workspace_server(Path(tmp) / "nonexistent") as url:
                response = explain(url, OVERLAP)
        result = self.result(response)
        check = self.only_check(result, status="unavailable")
        self.assertEqual(check["reason"], "checker-not-found")
        self.assertEqual(check["racket"], OVERLAP_RESULT)
        binding = self.only_binding(result)
        self.assertEqual(binding["exact"], OVERLAP_RESULT["fraction"])
        self.assertEqual(binding["openingCheck"], check["id"])
        capture("unavailable", response)


if __name__ == "__main__":
    unittest.main(verbosity=2)
