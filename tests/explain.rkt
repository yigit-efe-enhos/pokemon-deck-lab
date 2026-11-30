#lang racket/base
;; The annotated pretty-printer behind the query UI (src/explain.rkt): every query form the
;; REPL accepts gets terms with exact source spans, distinct ids, one sentence reference per
;; term, legal edits that re-validate, and output variables bound to the engine's values.
(require rackunit racket/list racket/string racket/file racket/runtime-path
         "../src/parse.rkt" "../src/explain.rkt" "../src/repl.rkt" "../src/catalog.rkt")

(define-runtime-path root "..")

;; statements of a player program, as the REPL reads them
(define (statements path)
  (let loop ([lines (file->lines path)] [acc '()] [out '()])
    (cond [(null? lines) (reverse out)]
          [else
           (define l (car lines))
           (define acc2 (if (and (null? acc) (regexp-match? #px"^\\s*(%.*)?$" l)) acc (cons l acc)))
           (define text (string-join (reverse acc2) "\n"))
           (if (and (pair? acc2) (complete-statement? text))
               (loop (cdr lines) '() (cons text out))
               (loop (cdr lines) acc2 out))])))

(define own-forms
  '("prob(riley, kept_seven, in_hand(budew), P)."
    "prob(riley, prizes, exactly(2, budew), P)."
    "prob(riley, prizes(not(in_hand(budew))), in_prizes(budew), P)."
    "eval(riley, 2 * prob(prizes(exactly(1, budew)), exactly(2, budew)), V)."
    "prob(riley, draw(10), and(in_hand(budew), in_hand(dragapult_ex)), P)."
    "prob(riley, raw_seven, at_least(2, crushing_hammer), P)."
    "prob(riley, raw_seven, not(or(in_hand(budew), at_most(0, supporter))), P)."
    "basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P), P > 3/10."
    "prob(riley, on_the_draw, in_play(budew), reach_basic(budew), P)."
    "report(riley, on_the_draw, in_play(budew), reach_basic(budew))."
    "count(riley, and(basic, type(psychic)), N)."
    "in_deck(riley, C, N)."
    "in_deck(riley, budew)."
    "card(X)." "legal(riley)." "describe(riley)." "printings(dreepy)." "catalog_info."
    "coverage(riley)." "coverage(riley, on_the_draw, reach_basic(budew))."
    "eval(riley, count(dreepy) / count(type(water)), V)."
    "eval(riley, all(X, basic, prob(kept_seven, in_hand(X)) > 1/100), B)."
    "simulate(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, 50, 7)."
    "draft(d), partial(pd, size(60)), copy(riley, m), remove(m, 1, judge), add(m, 1, bosss_orders), finalize(m)."
    "prob(riley, kept_seven, in_hand(X), P)."
    "frobnicate(riley, 3)."))

(define program-forms
  (filter (lambda (s) (not (regexp-match? #rx"simulate_compare|discover\\(" s)))
          (append (statements (build-path root "examples" "accepted.pdl"))
                  (statements (build-path root "examples" "demo.pdl")))))

(define (term-ids r) (map (lambda (t) (hash-ref t 'id)) (hash-ref r 'terms)))
(define (refs r) (for/list ([p (hash-ref r 'sentence)] #:when (hash-has-key? p 'ref)) (hash-ref p 'ref)))

(test-case "every query form: spans, ids, one sentence reference per term, legal edits"
  (for ([q (append own-forms program-forms)])
    (define r (explain-request (hasheq 'query q)))
    (check-true (hash-ref r 'ok) (format "~a: ~a" q (hash-ref r 'message #f)))
    (define terms (hash-ref r 'terms))
    (check-true (pair? terms) q)
    (for ([t terms])
      (check-equal? (substring q (hash-ref t 'start) (hash-ref t 'end)) (hash-ref t 'text) q)
      (check-true (> (string-length (hash-ref t 'phrase)) 0) q))
    ;; occurrences are disjoint, so the renderer can colour each one on its own
    (for ([a terms] [b (cdr terms)])
      (check-true (<= (hash-ref a 'end) (hash-ref b 'start)) (format "~a: overlap ~a ~a" q (hash-ref a 'id) (hash-ref b 'id))))
    (check-equal? (length (remove-duplicates (term-ids r))) (length terms) q)
    (check-equal? (sort (refs r) string<?) (sort (term-ids r) string<?) q)
    ;; each legal alternative re-validates and names the phrase it would produce
    (for* ([t terms] [e (hash-ref t 'edits)] [o (hash-ref e 'options)] #:unless (hash-ref o 'current))
      (check-true (string? (hash-ref o 'phrase)) (format "~a: option ~a has no phrase" q (hash-ref o 'text))))))

(define (result-of q) (hash-ref (explain-request (hasheq 'query q)) 'result))
(define (only-row q) (car (hash-ref (result-of q) 'rows)))

(test-case "output variables are bound to the engine's exact values (Lean regression fixtures)"
  (define budew (car (only-row "prob(riley, kept_seven, in_hand(budew), P).")))
  (check-equal? (hash-ref budew 'exact) "80997/284381")
  (check-equal? (hash-ref budew 'display) "28.48%")
  (check-equal? (hash-ref (car (only-row "prob(riley, kept_seven, in_hand(lillies_determination), P).")) 'exact)
                "861883/2275048")
  (define r (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew), P).")))
  (define p (for/first ([t (hash-ref r 'terms)] #:when (equal? (hash-ref t 'id) "g0.3")) t))
  (check-equal? (hash-ref p 'phrase) "28.48%")
  (check-equal? (hash-ref (hash-ref p 'value) 'exact) "80997/284381"))

(test-case "the Riley sentence and its real edits"
  (define r (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew), P).")))
  (define ph (for/hash ([t (hash-ref r 'terms)]) (values (hash-ref t 'id) (hash-ref t 'phrase))))
  (check-equal? (apply string-append (for/list ([p (hash-ref r 'sentence)]) (if (hash-has-key? p 't) (hash-ref p 't) (hash-ref ph (hash-ref p 'ref)))))
                "With Riley’s deck, the probability that my kept opening hand contains Budew is 28.48%.")
  (check-equal? (map (lambda (t) (hash-ref t 'text)) (hash-ref r 'terms)) '("prob" "riley" "kept_seven" "in_hand(budew)" "P"))
  ;; only one deck in the session: the deck slot has no real alternative, so it is not editable
  (check-equal? (for/list ([t (hash-ref r 'terms)] #:when (pair? (hash-ref t 'edits))) (hash-ref t 'text)) '("kept_seven" "in_hand(budew)"))
  (define card-edit (car (hash-ref (list-ref (hash-ref r 'terms) 3) 'edits)))
  (define dreepy (for/first ([o (hash-ref card-edit 'options)] #:when (equal? (hash-ref o 'text) "dreepy")) o))
  (check-equal? (hash-ref dreepy 'phrase) "contains Dreepy")
  (check-equal? (hash-ref dreepy 'note) "4 copies"))

(test-case "edits are validated, applied to the right occurrence and evaluated"
  (define r (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew), P)."
                                     'edit (hasheq 'term "g0.2" 'slot 0 'text "dreepy"))))
  (check-equal? (hash-ref r 'query) "prob(riley, kept_seven, in_hand(dreepy), P).")
  (check-equal? (hash-ref (car (car (hash-ref (hash-ref r 'result) 'rows))) 'exact) "292215/568762")
  (define bad (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew), P)."
                                       'edit (hasheq 'term "g0.2" 'slot 0 'text "pikachu"))))
  (check-false (hash-ref bad 'ok))
  (check-equal? (hash-ref bad 'stage) "edit")
  ;; several edits in order, each against the query the previous one produced
  (define two (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew), P)."
                                       'edits (list (hasheq 'term "g0.2" 'slot 0 'text "lillies_determination")
                                                    (hasheq 'term "g0.1" 'slot 0 'text "raw_seven")))))
  (check-equal? (hash-ref two 'query) "prob(riley, raw_seven, in_hand(lillies_determination), P).")
  (check-equal? (hash-ref (car (car (hash-ref (hash-ref two 'result) 'rows))) 'exact) "38962/97527"))

(test-case "the same card in two roles keeps two identities"
  (define r (explain-request (hasheq 'query "prob(riley, on_the_draw, in_play(budew), reach_basic(budew), P).")))
  (define budews (filter (lambda (t) (regexp-match? #rx"budew" (hash-ref t 'text))) (hash-ref r 'terms)))
  (check-equal? (map (lambda (t) (hash-ref t 'id)) budews) '("g0.2" "g0.3"))
  (check-equal? (map (lambda (t) (hash-ref t 'phrase)) budews) '("Budew is in play" "the reach basic pilot aiming for Budew")))

(test-case "several answers, false, diagnostics and estimates are kept"
  (check-equal? (length (hash-ref (result-of "in_deck(riley, C, N).") 'rows)) 24)
  (check-equal? (hash-ref (result-of "prob(riley, kept_seven, in_hand(budew), P), P > 1/2.") 'status) "false")
  (define dz (result-of "eval(riley, count(dreepy) / count(type(water)), V)."))
  (check-equal? (hash-ref dz 'status) "error")
  (check-regexp-match #rx"division by zero" (hash-ref dz 'message))
  (check-true (hash-ref (result-of "simulate(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, 50, 7).") 'estimate))
  (define syn (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew, P).")))
  (check-equal? (hash-ref syn 'stage) "syntax"))

(test-case "a list from the editor is evaluated under its own name"
  (define text (file->string (build-path root "data" "riley.txt")))
  (define r (explain-request (hasheq 'query "prob(mine, kept_seven, in_hand(budew), P)."
                                     'deck (hasheq 'name "mine" 'text text))))
  (check-equal? (hash-ref (car (car (hash-ref (hash-ref r 'result) 'rows))) 'exact) "80997/284381")
  ;; two final decks now: the deck slot has a real alternative
  (check-true (pair? (hash-ref (cadr (hash-ref r 'terms)) 'edits)))
  (define short (explain-request (hasheq 'query "count(mine, supporter, N)."
                                         'deck (hasheq 'name "mine" 'text "4 Dreepy TWM 128"))))
  (check-equal? (hash-ref short 'stage) "deck"))

;; ---- which deck produced each answer, what the importer did, printing-dependent answers ----
(define riley-text (file->string (build-path root "data" "riley.txt")))
(define (checks-of r) (hash-ref (hash-ref r 'result) 'openingChecks))

(test-case "each opening check names the deck that produced it, even for identical lists"
  (define r (explain-request
             (hasheq 'query "prob(a, raw_seven, in_hand(budew), X), prob(b, raw_seven, in_hand(budew), Y), prob(riley, raw_seven, in_hand(budew), Z)."
                     'checkOpening #t
                     'decks (list (hasheq 'name "a" 'text riley-text) (hasheq 'name "b" 'text riley-text)))))
  (define cs (checks-of r))
  ;; a and b hold the same cards, so both answers are 196/885, but they are two checks, one per deck
  (check-equal? (map (lambda (c) (hash-ref c 'deck)) cs) '("a" "b" "riley"))
  (check-equal? (length (remove-duplicates (map (lambda (c) (hash-ref c 'id)) cs))) 3))

(test-case "an accepted typo is reported with its row; the text is the player's"
  (define typo (regexp-replace #rx"2 Budew ASC 16" riley-text "2 Budeq ASC 16"))
  (check-true (string-contains? typo "Budeq"))
  (define r (explain-request (hasheq 'query "prob(mine, kept_seven, in_hand(budew), P)."
                                     'decks (list (hasheq 'name "mine" 'text typo)))))
  (check-equal? (hash-ref (car (car (hash-ref (hash-ref r 'result) 'rows))) 'exact) "80997/284381")
  (define notes (hash-ref (hash-ref r 'deckNotes) 'mine))
  (check-equal? (length notes) 1)
  (check-regexp-match #rx"Budeq.*using Budew" (hash-ref (car notes) 'message))
  (check-equal? (hash-ref (car notes) 'line) 8)
  (check-equal? (hash-ref (car notes) 'correction)
                (hasheq 'original "Budeq" 'resolved "Budew" 'printing "ASC 16" 'row "2 Budeq ASC 16"))
  ;; a list with nothing to report carries no notes
  (check-false (hash-has-key? (explain-request (hasheq 'query "prob(mine, kept_seven, in_hand(budew), P)."
                                                       'decks (list (hasheq 'name "mine" 'text riley-text))))
                              'deckNotes)))

(test-case "HP questions name the imported printings they read"
  (define r (explain-request (hasheq 'query "prob(riley, raw_seven, in_hand(hp_at_most(60)), P)." 'checkOpening #t)))
  (define pm (hash-ref (car (checks-of r)) 'printingMatches))
  (check-equal? (length pm) 1)
  (check-equal? (hash-ref (car pm) 'atom) "hp_at_most(60)")
  (define named (for/list ([p (hash-ref (car pm) 'printings)]) (list (hash-ref p 'name) (hash-ref p 'printing) (hash-ref p 'qty))))
  (check-not-false (member '("Budew" "ASC 16" 2) named))
  ;; a name-only question reads no printing data
  (check-equal? (hash-ref (car (checks-of (explain-request (hasheq 'query "prob(riley, raw_seven, in_hand(budew), P)." 'checkOpening #t)))) 'printingMatches) '()))

(test-case "catalog selector notes cover nested attributes and direct counts"
  (define opening
    (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(and(type(psychic), basic_energy)), P)."
                             'checkOpening #t)))
  (define check (car (checks-of opening)))
  (define pm (hash-ref check 'printingMatches))
  (check-equal? (map (lambda (entry) (hash-ref entry 'atom)) pm) '("and(type(psychic), basic_energy)"))
  (check-equal? (map (lambda (entry) (hash-ref entry 'printing)) (hash-ref (car pm) 'printings))
                (list (card-printing (lookup-name 'psychic_energy))))
  (check-not-false (member (symbol->string (card-id (lookup-name 'budew)))
                           (map (lambda (entry) (hash-ref entry 'id)) (hash-ref check 'printings))))
  (define count-result
    (hash-ref (explain-request (hasheq 'query "count(riley, pre(dudunsparce), C).")) 'result))
  (define predecessor (car (hash-ref (car (hash-ref count-result 'printingReads)) 'printingMatches)))
  (check-equal? (hash-ref predecessor 'atom) "pre(dudunsparce)")
  (check-equal? (map (lambda (entry) (hash-ref entry 'printing)) (hash-ref predecessor 'printings)) '("TEF 128")))

(test-case "turn reports retain their exact inputs, routes and original UTF-8 output slices"
  (define r
    (result-of (string-append
                "describe(riley), copy(riley, changed), remove(changed, 1, lillies_determination), "
                "add(changed, 1, bosss_orders), finalize(changed), "
                "report(riley, on_the_draw, in_play(budew), reach_basic(budew)), "
                "report(changed, on_the_draw, in_play(budew), reach_basic(budew)).")))
  (define reports (hash-ref r 'turnReports))
  (check-equal? (map (lambda (r) (hash-ref r 'deck)) reports) '("riley" "changed"))
  (define left (car reports))
  (define right (cadr reports))
  (for ([report (in-list reports)] [copies '(4 3)])
    (define routes (hash-ref report 'routes))
    (define p (string->number (hash-ref report 'fraction)))
    (check-equal? p (for/sum ([route (in-list routes)]) (string->number (hash-ref route 'fraction))))
    (check-equal? (hash-ref report 'goal) "getting Budew into play")
    (check-equal? (hash-ref report 'seat) "second")
    (define lillie (findf (lambda (c) (equal? (hash-ref c 'id) "lillies_determination"))
                          (hash-ref report 'deckCards)))
    (check-equal? (hash-ref lillie 'count) copies)
    (define original (bytes->string/utf-8
                      (subbytes (string->bytes/utf-8 (hash-ref r 'output))
                                (hash-ref report 'startByte) (hash-ref report 'endByte))))
    (check-true (string-prefix? original "Question: P(in_play(budew))"))
    (check-true (string-contains? original (hash-ref report 'fraction)))
    (check-regexp-match #rx"Engine: .* ms\n$" original))
  (check-true (> (hash-ref left 'startByte) 0))
  (check-equal? (hash-ref left 'endByte) (hash-ref right 'startByte))
  (define diff (- (string->number (hash-ref left 'fraction)) (string->number (hash-ref right 'fraction))))
  (check-equal? (round (* 10000 diff)) 217))

(test-case "paired simulation measures retain the turn, counts, uncertainty and seed"
  (define simulation (car (hash-ref (result-of
    "simulate_compare(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, dragapult_recon_unused, 1, 7).")
                                    'turnReports)))
  (check-equal? (hash-ref simulation 'trials) 1)
  (check-equal? (hash-ref simulation 'seed) 7)
  (check-equal? (hash-ref simulation 'endGoal) "having Dragapult ex in play")
  (check-equal? (length (hash-ref simulation 'measures)) 12)
  (for ([m (in-list (hash-ref simulation 'measures))])
    (check-true (<= 0 (hash-ref m 'low) (hash-ref m 'hits) (hash-ref m 'high) 1)))
  (for ([p (in-list (hash-ref simulation 'paired))])
    (check-equal? (hash-ref p 'method) "unavailable")
    (check-false (hash-ref p 'low))
    (check-false (hash-ref p 'high))))

(test-case "compound turn goals preserve nested conditions in the player's summary"
  (define r (result-of (string-append
                        "simulate(riley, dragapult_by_three, "
                        "not(and(in_play(budew), or(in_hand(dreepy), in_hand(drakloak)))), "
                        "dragapult_with_recon, 1, 7).")))
  (check-equal? (hash-ref (car (hash-ref r 'turnReports)) 'endGoal)
                "not (having Budew in play and (holding Dreepy in your hand or holding Drakloak in your hand))"))
