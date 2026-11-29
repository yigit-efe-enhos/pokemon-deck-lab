#lang racket/base
;; Milestone B: the accepted language end to end (player programs, not built-ins).
(require rackunit racket/list racket/port racket/string racket/runtime-path
         "../src/errors.rkt" "../src/catalog.rkt" "../src/deck.rkt"
         "../src/prob.rkt" "../src/repl.rkt" "../src/importer.rkt")

(define-runtime-path root "..")

(define (session-output input)
  (with-output-to-string
    (lambda ()
      (parameterize ([current-input-port (open-input-string input)])
        (run-repl)))))

(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define (c n k) (if (or (< k 0) (> k n)) 0 (/ (for/product ([i k]) (- n i)) (for/product ([i k]) (add1 i)))))
(define (at-least-1 n a) (- 1 (/ (c (- n a) 7) (c n 7))))

(define accepted (with-output-to-string (lambda () (run-script (build-path root "examples" "accepted.pdl")))))

;; ---- the five accepted examples, as ordinary player programs ---------------
(test-case "1. construct Dragapult: 19/32/9, and a 59-card draft fails"
  (has #rx"P = 19, T = 32, E = 9\\." accepted)
  (has #rx"error: accepted.pdl:[0-9]+: cannot finalize short: 59 cards, need exactly 60" accepted))

(test-case "2. edit a copy: 3/4 vs 4/3, and the reverse swap rejects the fifth Hammer"
  (has #rx"Boss = 3, Hammer = 4\\." accepted)
  (has #rx"Boss = 4, Hammer = 3\\." accepted)
  (has #rx"error: accepted.pdl:[0-9]+: row `add 1 crushing_hammer` rejected in deck reverse: Crushing Hammer would have 5 copies \\(previous 4, adding 1\\)" accepted)
  ;; the rejected edit left the previous draft intact
  (has #rx"in_deck\\(reverse, crushing_hammer, Hammer\\)\\.\nHammer = 4\\." accepted))

(test-case "3. DragapultCore: every clause passes in both decks"
  (has #rx"both decks satisfy policy: true" accepted)
  (has #rx"dragapult_copies  +PASS  3 >= 3  +PASS  3 >= 3" accepted))

(test-case "4. BossConsistency: exact values, strict comparison, 35% flips fail -> pass"
  (has #rx"A = 5397/17110  \\(31.542957%\\), B = 38962/97527  \\(39.949963%\\)\\." accepted)
  (has #rx"boss_35  +FAIL  31.542957% >= 35%  +PASS  39.949963% >= 35%" accepted))

(test-case "5. DisruptionBalance: Boss and Hammer clauses, overall false"
  (has #rx"boss_30 +PASS +31.542957% >= 30%  +PASS +39.949963% >= 30%" accepted)
  (has #rx"hammer_35 +PASS +39.949963% >= 35%  +FAIL +31.542957% >= 35%" accepted)
  (has #rx"both decks satisfy policy: false\n.*passes\\(riley, disruption_balance\\), passes\\(more_boss, disruption_balance\\)\\.\nfalse\\." accepted))

(test-case "swap takes Boss above 35% and Hammer below 35%, both decks legal"
  (define out (session-output
    (string-append
     "copy(riley, mb).\nremove(mb, 1, crushing_hammer).\nadd(mb, 1, bosss_orders).\nfinalize(mb).\n"
     "legal(riley), legal(mb).\n"
     "prob(mb, raw_seven, in_hand(bosss_orders), B), B > 35/100.\n"
     "prob(mb, raw_seven, in_hand(crushing_hammer), H), H < 35/100.\n")))
  (has #rx"legal\\(riley\\), legal\\(mb\\)\\.\ntrue\\." out)
  (has #rx"B = 38962/97527" out)
  (has #rx"H = 5397/17110" out))

;; ---- exactness at the boundary ------------------------------------------------
(test-case "thresholds equal to / just above the exact value; rounding never flips a Boolean"
  (define exact 5397/17110)                       ; riley Boss access
  (define out (session-output
    (string-append
     "metric(boss, prob(raw_seven, in_hand(bosss_orders))).\n"
     "policy(eq, clause(c, value(boss) >= 5397/17110)).\n"
     "policy(gt, clause(c, value(boss) > 5397/17110)).\n"
     "policy(above, clause(c, value(boss) >= 5398/17110)).\n"
     ;; 31.542957% is the *rounded display* of the exact value; the exact value is larger
     "policy(shown, clause(c, value(boss) >= 31542957/100000000)).\n"
     "policy(shown_up, clause(c, value(boss) >= 31542958/100000000)).\n"
     "passes(riley, eq).\npasses(riley, gt).\npasses(riley, above).\npasses(riley, shown).\npasses(riley, shown_up).\n")))
  (define results (regexp-match* #rx"passes\\(riley, ([a-z_]+)\\)\\.\n(true|false)\\." out #:match-select cdr))
  (check-equal? results '(("eq" "true") ("gt" "false") ("above" "false") ("shown" "true") ("shown_up" "false")))
  (check-true (> exact 31542957/100000000))
  (check-true (< exact 31542958/100000000)))

;; ---- generic operations ---------------------------------------------------------
(test-case "joint events agree with inclusion-exclusion, marginals with closed forms"
  (define out (session-output
    (string-append
     "prob(riley, raw_seven, and(in_hand(dragapult_ex), in_hand(budew)), J).\n"
     "prob(riley, raw_seven, in_hand(dragapult_ex), A).\n"
     "prob(riley, raw_seven, in_hand(budew), B).\n"
     "prob(riley, raw_seven, or(in_hand(dragapult_ex), in_hand(budew)), U).\n")))
  (define (get v) (string->number (cadr (regexp-match (pregexp (format "~a = ([0-9/]+)" v)) out))))
  (define A (at-least-1 60 3)) (define B (at-least-1 60 2))
  (define U (- 1 (/ (c 55 7) (c 60 7))))
  (check-equal? (get "A") A) (check-equal? (get "B") B) (check-equal? (get "U") U)
  (check-equal? (get "J") (- (+ A B) U)))

(test-case "generic engine reproduces the closed forms for raw and kept seven"
  (define out (session-output
    (string-append "prob(riley, raw_seven, in_hand(budew), R).\n"
                   "prob(riley, kept_seven, in_hand(budew), K).\n"
                   "prob(riley, kept_seven, in_hand(lillies_determination), L).\n")))
  (has #rx"R = 196/885" out) (has #rx"K = 80997/284381" out)
  (has (regexp (format "L = ~a" (kept-seven-prob 60 4 11 #f))) out))

(test-case "at-least-k draws and edge cases"
  (define out (session-output
    (string-append
     "prob(riley, raw_seven, at_least(2, crushing_hammer), P).\n"
     "prob(riley, raw_seven, at_least(5, crushing_hammer), P).\n"
     "prob(riley, raw_seven, at_least(0, crushing_hammer), P).\n"
     "prob(riley, draw(0), in_hand(crushing_hammer), P).\n"
     "prob(riley, draw(0), at_least(0, crushing_hammer), P).\n"
     "prob(riley, draw(60), in_hand(judge), P).\n"
     "prob(riley, draw(61), in_hand(judge), P).\n"
     "prob(riley, draw(-1), in_hand(judge), P).\n"
     "prob(riley, raw_seven, at_least(-1, judge), P).\n"
     "prob(riley, draw(3), at_least(3, crushing_hammer), P).\n")))
  ;; P(at least 2 of 4 hammers in 7 of 60), independent count
  (define two (- 1 (/ (+ (c 56 7) (* 4 (c 56 6))) (c 60 7))))
  (has (regexp (format "P = ~a" two)) out)
  (has #rx"at_least\\(5, crushing_hammer\\), P\\)\\.\nP = 0  \\(0.000000%\\)" out)
  (has #rx"at_least\\(0, crushing_hammer\\), P\\)\\.\nP = 1  \\(100.000000%\\)" out)
  (has #rx"draw\\(0\\), in_hand\\(crushing_hammer\\), P\\)\\.\nP = 0 " out)
  (has #rx"draw\\(0\\), at_least\\(0, crushing_hammer\\), P\\)\\.\nP = 1 " out)
  (has #rx"draw\\(60\\), in_hand\\(judge\\), P\\)\\.\nP = 1 " out)
  (has #rx"error: draw\\(61\\) rejected" out)
  (has #rx"error: draw\\(-1\\)|error: syntax" out)
  (has #rx"error: event `at_least\\(-1, judge\\)` rejected: threshold must be a nonnegative integer" out)
  (has (regexp (format "draw\\(3\\), at_least\\(3, crushing_hammer\\), P\\)\\.\nP = ~a" (/ (c 4 3) (c 60 3)))) out))

(test-case "trainer subcategories, name filters and composition filters"
  (define out (session-output
    (string-append "count(riley, supporter, S), count(riley, item, I), count(riley, stadium, T).\n"
                   "count(riley, and(pokemon, not(rulebox)), N).\n"
                   "count(riley, basic_energy, E), count(riley, type(fire), F).\n"
                   "count(riley, or(budew, dreepy), BD).\n")))
  (has #rx"S = 11, I = 19, T = 2\\." out)
  (has #rx"N = 14\\." out)                    ; 19 Pokemon minus Dragapult ex x3, Meowth ex, Fezandipiti ex
  (has #rx"E = 9, F = 3\\." out)
  (has #rx"BD = 6\\." out))

(test-case "finite quantifiers over distinct present names, empty cases, evolution requirements"
  (define out (session-output
    (string-append
     "eval(riley, all(X, or(stage1, stage2), count(pre(X)) >= count(X)), V).\n"
     "eval(riley, all(X, and(basic, stage2), false), V).\n"       ; empty universal -> true
     "eval(riley, some(X, and(basic, stage2), true), V).\n"       ; empty existential -> false
     "eval(riley, some(X, stage2, count(X) >= 3), V).\n"
     "copy(riley, bad).\nremove(bad, 3, dreepy).\nadd(bad, 3, fire_energy).\nfinalize(bad).\n"
     "eval(bad, all(X, or(stage1, stage2), count(pre(X)) >= count(X)), V).\n"
     "eval(riley, distinct(basic), D).\n")))
  (define vs (regexp-match* #rx"V = (true|false)" out #:match-select cadr))
  (check-equal? vs '("true" "true" "false" "true" "false"))
  (has #rx"D = 6" out))

(test-case "Energy ratio: named direction, printed cost separate, failure modes"
  (define out (session-output
    (string-append
     "eval(riley, compatible_energy(dragapult_ex, phantom_dive), N).\n"
     "eval(riley, attack_cost(dragapult_ex, phantom_dive), C).\n"
     "eval(riley, compatible_energy(dragapult_ex, phantom_dive) / attack_cost(dragapult_ex, phantom_dive), R).\n"
     "eval(riley, attack_cost(dragapult_ex, phantom_dive) / compatible_energy(dragapult_ex, phantom_dive), R).\n"
     "eval(riley, compatible_energy(dragapult_ex, jet_headbutt), J).\n"
     "copy(riley, nofire).\nremove(nofire, 3, fire_energy).\nremove(nofire, 3, psychic_energy).\nadd(nofire, 6, darkness_energy).\nfinalize(nofire).\n"
     "eval(nofire, attack_cost(dragapult_ex, phantom_dive) / compatible_energy(dragapult_ex, phantom_dive), R).\n"
     "eval(nofire, compatible_energy(dragapult_ex, phantom_dive) / attack_cost(dragapult_ex, phantom_dive), R).\n"
     "eval(riley, compatible_energy(dragapult_ex, nonsense), N).\n")))
  (has #rx"N = 6\\." out) (has #rx"C = 2\\." out)
  (has #rx"R = 3\\." out) (has #rx"R = 1/3" out) (has #rx"J = 9\\." out)
  (has #rx"error: division by zero in `attack_cost\\(dragapult_ex, phantom_dive\\) / compatible_energy\\(dragapult_ex, phantom_dive\\)` for deck nofire" out)
  (has #rx"R = 0\\." out)
  (has #rx"error: Dragapult ex has no attack `nonsense`" out))

(test-case "a conditional Energy effect is a coverage error only when the calculation depends on it"
  (parameterize ([current-catalog (extend-catalog base-catalog (list (test-only-conditional-energy)))])
    (define out (session-output
      (string-append
       "eval(riley, compatible_energy(dragapult_ex, phantom_dive), N).\n"
       "copy(riley, c).\nremove(c, 1, judge).\nadd(c, 1, test_conditional_energy).\nfinalize(c).\n"
       "eval(c, count(supporter), S).\n"
       "eval(c, compatible_energy(dragapult_ex, phantom_dive), N).\n")))
    (has #rx"N = 6\\." out)
    (has #rx"S = 10\\." out)
    (has #rx"error: coverage error: TEST-ONLY Conditional Energy has a conditional Energy effect that is not modeled" out)))

(test-case "static errors point at the form; no strategic output for an ill-typed program"
  (define out (session-output
    (string-append
     "metric(bad, bosss_orders > prob(raw_seven, in_hand(bosss_orders))).\n"
     "metric(loop, value(loop) + 1).\n"
     "metric(ok(X), prob(raw_seven, in_hand(X))).\n"
     "value(riley, ok(budew), V).\n"
     "value(riley, ok(budew, dreepy), V).\n"
     "policy(p, clause(c, count(budew))).\n"
     "check(riley, p).\n")))
  (has #rx"error: type error in `>`: > expects a number/Probability, but `bosss_orders` is a card name" out)
  (has #rx"error: unknown metric `loop`" out)
  (has #rx"value\\(riley, ok\\(budew\\), V\\)\\.\nV = 196/885" out)
  (has #rx"error: metric ok takes 1 argument" out)
  (has #rx"error: policy p, clause c: condition `count\\(budew\\)` must be a Bool" out)
  (has #rx"error: unknown policy p" out))

;; ---- importer and printing ambiguity --------------------------------------------
(test-case "importing data/riley.txt gives exactly the built-in Riley list"
  (define d (import-deck-file 'imp (build-path root "data" "riley.txt")))
  (check-equal? (deck-rows d) (deck-rows (build-deck 'riley riley-rows))))

(test-case "import errors carry file:line; fifth copy rejected at the offending row"
  (define (imp text) (import-deck-text 'x text "list.txt"))
  (check-exn #rx"list.txt:2: .*Budew would have 5 copies" (lambda () (imp "4 Budew\n1 Budew\n")))
  (check-exn #rx"list.txt:1: `1 Pikachu`: unknown card name" (lambda () (imp "1 Pikachu\n")))
  (check-exn #rx"list.txt:1: `1 Budew XYZ 9`: XYZ 9 is not in the 2026-11-28 catalog snapshot" (lambda () (imp "1 Budew XYZ 9\n")))
  (check-exn #rx"list.txt:1: `four Budew`: cannot read this row" (lambda () (imp "four Budew\n"))))

(define test-catalog (extend-catalog base-catalog (list (test-only-printing 'budew 'budew_alt))))

(test-case "ambiguous bare name in an edit reports candidates and accepts an explicit choice"
  (parameterize ([current-catalog test-catalog])
    (define out (session-output
      (string-append
       "copy(riley, c).\nremove(c, 2, printing(budew)).\n"
       "add(c, 1, budew).\n"
       "add(c, 1, printing(budew)).\nadd(c, 1, printing(budew_alt)).\n"
       "in_deck(c, budew, N).\n"
       "prob(c, raw_seven, in_hand(budew), P).\n")))
    (has #rx"error: ambiguous card name budew: 2 printings exist: budew \\(ASC 16\\), budew_alt \\(TEST 1\\); choose one with printing\\(<id>\\)" out)
    (has #rx"in_deck\\(c, budew, N\\)\\.\nN = 2\\." out)))     ; one of each printing, aggregated by name

(test-case "import with an ambiguous name lists candidates; SET NUMBER chooses"
  (parameterize ([current-catalog test-catalog])
    (check-exn #rx"ambiguous card name Budew: 2 printings exist: budew \\(ASC 16\\), budew_alt \\(TEST 1\\)\\. Fix: add the set code"
               (lambda () (import-deck-text 'x "2 Budew\n" "l.txt")))
    (check-equal? (deck-count (import-deck-text 'x "2 Budew ASC 16\n" "l.txt") 'budew) 2)
    (check-equal? (deck-count (import-deck-text 'x "2 Budew TEST 1\n" "l.txt") 'budew_alt) 2)))
