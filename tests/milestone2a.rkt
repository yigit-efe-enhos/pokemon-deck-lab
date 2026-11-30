#lang racket/base
(require rackunit racket/list racket/port
         "../src/errors.rkt" "../src/catalog.rkt" "../src/deck.rkt"
         "../src/prob.rkt" "../src/repl.rkt"
         (only-in "../src/expr.rkt" current-opening-check opening-pval)
         (only-in "../src/parse.rkt" parse-query))

(define (session-output input)
  (with-output-to-string
    (lambda ()
      (parameterize ([current-input-port (open-input-string input)])
        (run-repl)))))

(define-syntax-rule (check-pdl-error rx expr)
  (check-exn (lambda (e) (and (exn:pdl? e) (regexp-match? rx (exn-message e))))
             (lambda () expr)))

(define (check-has rx str)
  (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))

;; Independent exact value for Dreepy: 4 copies, 11 Basics, 60 cards.
(define (c n k) (if (or (< k 0) (> k n)) 0 (/ (for/product ([i k]) (- n i)) (for/product ([i k]) (add1 i)))))
(define dreepy-kept
  (/ (- 1 (/ (c 56 7) (c 60 7)))
     (- 1 (/ (c 49 7) (c 60 7)))))

;; ---- 1. relational query ------------------------------------------------
(test-case "dreepy is the only Basic with kept-seven odds above 3/10"
  (check-equal? dreepy-kept 292215/568762)
  (check-equal?
   (session-output "basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P), P > 3/10.\n")
   (string-append
    "?- basic(C), in_deck(riley, C), prob(riley, kept_seven, in_hand(C), P), P > 3/10.\n"
    "C = dreepy, P = 292215/568762  (51.377378%).\n\n")))

(test-case "exact comparison: a threshold equal to the answer is >=, not >"
  (define out (session-output
               (string-append "prob(riley, kept_seven, in_hand(dreepy), P), P > 292215/568762.\n"
                              "prob(riley, kept_seven, in_hand(dreepy), P), P >= 292215/568762.\n"
                              "prob(riley, kept_seven, in_hand(dreepy), P), P > 292214/568762.\n"
                              "prob(riley, kept_seven, in_hand(dreepy), P), P =< 292215/568762.\n"
                              "prob(riley, kept_seven, in_hand(dreepy), P), P < 292215/568762.\n")))
  (check-equal? (length (regexp-match* #rx"false\\." out)) 2)
  (check-equal? (length (regexp-match* #rx"P = 292215/568762" out)) 3))

(test-case "prob requires a ground event when it runs (left-to-right)"
  (check-has #rx"error: in_hand card must be bound"
             (session-output "prob(riley, kept_seven, in_hand(C), P), basic(C).\n"))
  (check-has #rx"error: comparison needs both sides bound, but P is unbound"
             (session-output "P > 3/10, prob(riley, kept_seven, in_hand(dreepy), P).\n")))

;; Regression for the string-key/hasheq bug: bindings made by one goal were
;; invisible to the next, so every in_deck row matched and answers multiplied.
(test-case "bound variables restrict later goals (old hasheq-keyed-by-string bug)"
  (define basics-out (session-output "basic(C), in_deck(riley, C).\n"))
  (check-equal? (length (regexp-match* #rx"C = " basics-out)) 6)
  (check-equal? (length (regexp-match* #rx"C = budew" basics-out)) 1)
  (check-equal? (session-output "basic(C), in_deck(riley, C, N), N > 3.\n")
                "?- basic(C), in_deck(riley, C, N), N > 3.\nC = dreepy, N = 4.\n\n")
  (check-equal? (session-output "in_deck(riley, dreepy, N).\n")
                "?- in_deck(riley, dreepy, N).\nN = 4.\n\n"))

(define (query-solutions sess query)
  (define-values (_vars sols) (solve-goals sess (parse-query query)))
  sols)

(test-case "a probability of one joins to the same seven one-copy cards in either order"
  (define sess (make-session #:load-lib? #f))
  (define one-copy-cards
    '(dudunsparce dunsparce fezandipiti_ex judge meowth_ex rosas_encouragement unfair_stamp))
  (for ([query (in-list '("prob(riley, draw(60), in_hand(budew), N), in_deck(riley, C, N)."
                          "in_deck(riley, C, N), prob(riley, draw(60), in_hand(budew), N)."))]
        [first-binding (in-list (list (pval 1) 1))])
    (define sols (query-solutions sess query))
    (check-equal? (map (lambda (s) (hash-ref s "C")) sols) one-copy-cards)
    (check-equal? (map (lambda (s) (hash-ref s "N")) sols) (make-list 7 first-binding))))

(test-case "wrapped probabilities unify with exact zero and fractions without rebinding"
  (define sess (make-session #:load-lib? #f))
  (define (check-binding query var expected)
    (check-equal? (map (lambda (s) (hash-ref s var)) (query-solutions sess query))
                  (list expected)))
  (parameterize ([current-opening-check (lambda (_request _answer _deck-name) 17)])
    (check-binding "prob(riley, draw(0), in_hand(budew), N), count(riley, special_energy, N)."
                   "N" (opening-pval 0 17))
    (check-binding "count(riley, special_energy, N), prob(riley, draw(0), in_hand(budew), N)."
                   "N" 0)
    (check-binding "prob(riley, raw_seven, in_hand(budew), P), eval(riley, 196/885, P)."
                   "P" (opening-pval 196/885 17))
    (check-binding "eval(riley, 196/885, P), prob(riley, raw_seven, in_hand(budew), P)."
                   "P" 196/885)
    (check-equal? (query-solutions sess "prob(riley, raw_seven, in_hand(budew), P), eval(riley, 196/886, P).") '())
    (check-equal? (query-solutions sess "eval(riley, 196/886, P), prob(riley, raw_seven, in_hand(budew), P).") '())))

;; ---- 2. cross-printing legality ----------------------------------------
(define test-catalog
  (extend-catalog base-catalog (list (test-only-printing 'budew 'budew_alt))))

(define-syntax-rule (with-test-catalog body ...)
  (parameterize ([current-catalog test-catalog]) body ...))

(test-case "the test-only printing is labeled and absent from the production catalog"
  (check-false (lookup-card 'budew_alt))
  (with-test-catalog
    (define c (lookup-card 'budew_alt))
    (check-equal? (card-name-id c) 'budew)
    (check-equal? (card-printing c) "TEST 1")
    (check-regexp-match #rx"TEST-ONLY" (card-provenance c))
    (check-equal? (name-printings 'budew) '(budew budew_alt))
    (check-false (lookup-name 'budew_alt))))

(define (draft-with a b)   ; a of one printing, b of the other, in an otherwise empty draft
  (deck-add (deck-add (empty-draft 'd) a 'budew) b 'budew_alt))

(test-case "2+2 across two printings is accepted; 2+3 is rejected by the shared-name limit"
  (with-test-catalog
    (define ok (draft-with 2 2))
    (check-equal? (deck-size ok) 4)                       ; deck has plenty of room
    (check-equal? (deck-name-count ok 'budew) 4)
    (check-equal? (deck-count ok 'budew) 2)
    (check-equal? (deck-count ok 'budew_alt) 2)
    ;; 2+3: draft has 2 cards, room for 58 more, so only the name limit can reject it
    (define two (deck-add (empty-draft 'd) 2 'budew))
    (check-pdl-error #rx"Budew would have 5 copies \\(previous 2, adding 3\\); limit is 4"
                     (deck-add two 3 'budew_alt))
    (check-pdl-error #rx"Budew would have 5 copies \\(previous 4, adding 1\\); limit is 4"
                     (deck-add ok 1 'budew))
    (check-pdl-error #rx"Budew would have 5 copies \\(previous 4, adding 1\\); limit is 4"
                     (deck-add ok 1 'budew_alt))
    (check-equal? (deck-size two) 2)))                     ; failed edit left the input untouched

(test-case "name-based queries aggregate printings and return the name once"
  (with-test-catalog
    (define out
      (session-output
       (string-append
        "copy(riley, c).\n"
        "remove(c, 2, printing(budew)).\nremove(c, 2, crispin).\n"
        "add(c, 2, printing(budew)).\nadd(c, 2, budew_alt).\n"
        "finalize(c).\n"
        "basic(C), in_deck(c, C, N).\n"
        "prob(c, raw_seven, in_hand(budew), P).\n"
        "prob(c, raw_seven, in_hand(budew_alt), P).\n"
        "partial(q, size(60), exactly(2, budew_alt)).\n"
        "basic(C).\n")))
    (check-has #rx"C = budew, N = 4 ;\n" out)
    (check-equal? (length (regexp-match* #rx"C = budew" out)) 2)  ; once in in_deck, once in basic/1
    (check-has (regexp (format "P = ~a" (regexp-quote (number->string (- 1 (/ (c 56 7) (c 60 7))))))) out)
    (check-has #rx"error: `budew_alt` is a printing of budew; use the card name budew in filters" out)
    (check-has #rx"error: exactly\\(2, budew_alt\\) rejected: budew_alt is a printing of budew" out)))
