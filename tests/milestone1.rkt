#lang racket/base
(require rackunit racket/list racket/port racket/string
         "../src/errors.rkt" "../src/catalog.rkt" "../src/deck.rkt"
         "../src/prob.rkt" "../src/repl.rkt")

;; Run a whole session from a string; return the transcript.
(define (session-output input)
  (with-output-to-string
    (lambda ()
      (parameterize ([current-input-port (open-input-string input)])
        (run-repl)))))

(define-syntax-rule (check-regexp rx str)
  (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))

(define-syntax-rule (check-pdl-error rx expr)
  (check-exn (lambda (e) (and (exn:pdl? e) (regexp-match? rx (exn-message e))))
             (lambda () expr)))

(define riley (build-deck 'riley riley-rows))

;; ---- fixture ------------------------------------------------------------
(test-case "Riley finalizes at 19/32/9 with 11 Basics"
  (check-equal? (deck-size riley) 60)
  (define (cat-total c)
    (for/sum ([e (deck-entries riley)]) (if (eq? (card-category (card-or-fail (car e))) c) (cdr e) 0)))
  (check-equal? (list (cat-total 'pokemon) (cat-total 'trainer) (cat-total 'energy)) '(19 32 9))
  (check-equal? (deck-basic-count riley) 11))

(test-case "59 cards fail to finalize"
  (check-pdl-error #rx"59 cards, need exactly 60"
    (deck-finalize (deck-remove (deck-copy riley 'x) 1 'judge))))

;; ---- immutable copies and the fifth-copy rule ---------------------------
(test-case "fifth copy is rejected at the offending row; original survives"
  (define copy (deck-copy riley 'c))
  (check-pdl-error #rx"add 1 crushing_hammer.*5 copies \\(previous 4, adding 1\\); limit is 4"
    (deck-add copy 1 'crushing_hammer))
  (check-equal? (deck-count riley 'crushing_hammer) 4)
  (check-equal? (deck-size riley) 60))

(test-case "editing a copy leaves the original unchanged"
  (define c1 (deck-add (deck-remove (deck-copy riley 'c) 1 'crushing_hammer) 1 'bosss_orders))
  (check-equal? (deck-count c1 'bosss_orders) 4)
  (check-equal? (deck-count c1 'crushing_hammer) 3)
  (check-equal? (deck-count riley 'bosss_orders) 3)
  (check-equal? (deck-count riley 'crushing_hammer) 4)
  ;; the reverse swap on (a fork of) the original rejects the fifth Hammer
  (check-pdl-error #rx"5 copies \\(previous 4, adding 1\\)"
    (deck-add (deck-remove (deck-copy riley 'rev) 1 'bosss_orders) 1 'crushing_hammer))
  ;; editing a final deck directly is refused outright
  (check-pdl-error #rx"is final" (deck-remove riley 1 'judge)))

(test-case "unknown card, over-removal and basic energy exemption"
  (check-pdl-error #rx"unknown to our catalog" (deck-add (empty-draft 'd) 1 'charizard))
  (check-pdl-error #rx"only 0 copies" (deck-remove (empty-draft 'd) 1 'judge))
  (check-equal? (deck-count (deck-add (empty-draft 'd) 7 'fire_energy) 'fire_energy) 7))

;; ---- exact fractions ----------------------------------------------------
(test-case "raw and kept seven for two Budew match the proposal"
  (check-equal? (raw-seven-prob 60 2) 196/885)
  (check-equal? (kept-seven-prob 60 2 11 #t) 80997/284381)
  (check-equal? (format-percent 196/885) "22.146893%")
  (check-equal? (format-percent 80997/284381) "28.481861%")
  (check-equal? (format-percent 1) "100.000000%")
  (check-equal? (format-percent 0) "0.000000%"))

(test-case "Basic target kept odds are the raw target odds over the keep odds"
  (check-equal? (kept-seven-prob 60 2 11 #t)
                (/ (raw-seven-prob 60 2) (keep-prob 60 11))))

(test-case "regression: only Basic is one Budew, singleton non-Basic is 6/59"
  (check-equal? (kept-seven-prob 60 1 1 #f) 6/59)
  ;; every kept seven contains the lone Budew
  (check-equal? (kept-seven-prob 60 1 1 #t) 1))

;; ---- labeled-card oracle (toy sizes, no production probability code) ----
;; Cards 0..n-1. Basics are the first b cards. A non-Basic target set is the
;; last a cards; a Basic target set is the first a cards.
(define (oracle n h a b basic-target?)
  (define hands (in-combinations (range n) h))
  (define-values (joint keep)
    (for/fold ([joint 0] [keep 0]) ([hand hands])
      (define has-basic (ormap (lambda (c) (< c b)) hand))
      (define has-target
        (ormap (lambda (c) (if basic-target? (< c a) (>= c (- n a)))) hand))
      (values (+ joint (if (and has-basic has-target) 1 0))
              (+ keep (if has-basic 1 0)))))
  (/ joint keep))

(test-case "closed form agrees with brute-force enumeration on toy decks"
  (for* ([n '(6 7 8)] [h '(3 4)] [b (in-range 1 (add1 n))] [a (in-range 0 (add1 n))])
    (parameterize ([hand-size h])
      (when (<= a b)
        (check-equal? (kept-seven-prob n a b #t) (oracle n h a b #t)
                      (format "basic target n=~a h=~a a=~a b=~a" n h a b)))
      (when (<= (+ a b) n)
        (check-equal? (kept-seven-prob n a b #f) (oracle n h a b #f)
                      (format "non-basic target n=~a h=~a a=~a b=~a" n h a b))))))

;; ---- diagnostics --------------------------------------------------------
(test-case "zero-probability keep condition is diagnosed"
  (check-pdl-error #rx"keep condition has probability 0" (kept-seven-prob 60 4 0 #f))
  (check-pdl-error #rx"keep condition has probability 0" (kept-seven-prob 60 0 0 #t)))

(test-case "inconsistent counts are rejected"
  (check-pdl-error #rx"inconsistent counts" (kept-seven-prob 60 3 2 #t))    ; more Basic targets than Basics
  (check-pdl-error #rx"inconsistent counts" (kept-seven-prob 60 40 30 #f))  ; overlap beyond deck
  (check-pdl-error #rx"inconsistent counts" (raw-seven-prob 60 61))
  (check-pdl-error #rx"inconsistent counts" (raw-seven-prob 5 1)))

;; ---- REPL ---------------------------------------------------------------
(test-case "enumerating Riley Basics is stable and complete"
  (check-equal?
   (session-output "basic(C), in_deck(riley, C).\n")
   (string-append
    "?- basic(C), in_deck(riley, C).\n"
    "C = budew ;\nC = dreepy ;\nC = dunsparce ;\nC = fezandipiti_ex ;\nC = meowth_ex ;\nC = munkidori.\n\n")))

(test-case "raw-seven for a partial deck, kept-seven asks for the Basic count"
  (define out (session-output
               (string-append "partial(p, size(60), exactly(2, budew)).\n"
                              "prob(p, raw_seven, in_hand(budew), P).\n"
                              "prob(p, kept_seven, in_hand(budew), P).\n"
                              "basics(11).\n")))
  (check-regexp #rx"P = 196/885  \\(22.146893%\\)" out)
  (check-regexp #rx"needs: total Basic count in p\n\\| basics\\(11\\)\\.\nP = 80997/284381  \\(28.481861%\\)" out))

(test-case "kept-seven works for a non-Basic target, matching the final deck"
  (define final-q (kept-seven-prob 60 4 11 #f))
  (define out (session-output
               (string-append "partial(q, size(60), exactly(4, lillies_determination)).\n"
                              "prob(q, kept_seven, in_hand(lillies_determination), P).\n"
                              "basics(11).\n"
                              "prob(riley, kept_seven, in_hand(lillies_determination), R).\n")))
  (define expected (format "~a" final-q))
  (check-equal? (length (regexp-match* (regexp-quote (format "= ~a  (" expected)) out)) 2))

(test-case "a missing count with no answer is reported as undetermined"
  (define out (session-output "partial(p, size(60), exactly(2, budew)).\nprob(p, kept_seven, in_hand(budew), P).\n"))
  (check-regexp #rx"error: undetermined: total Basic count in p" out))

(test-case "missing size and missing copy count are asked for"
  (define out (session-output "partial(p, exactly(2, budew)).\nprob(p, raw_seven, in_hand(budew), P).\nsize(60).\n"))
  (check-regexp #rx"needs: final deck size of p\n\\| size\\(60\\)\\.\nP = 196/885" out)
  (define out2 (session-output "partial(p, size(60)).\nprob(p, raw_seven, in_hand(budew), P).\nexactly(2, budew).\n"))
  (check-regexp #rx"needs: copies of budew in p\n\\| exactly\\(2, budew\\)\\.\nP = 196/885" out2))

(test-case "inconsistent partial constraints are rejected"
  (check-regexp #rx"error: inconsistent constraints on p: basics\\(1\\)"
    (session-output "partial(p, exactly(2, budew), basics(1)).\n"))
  (check-regexp #rx"error: inconsistent constraints on p"
    (session-output "partial(p, exactly(2, budew)).\nprob(p, kept_seven, in_hand(budew), P).\nbasics(1).\n"))
  (check-regexp #rx"error: conflicting constraint"
    (session-output "partial(p, exactly(2, budew), exactly(3, budew)).\n"))
  (check-regexp #rx"error: exactly\\(5, budew\\) rejected"
    (session-output "partial(p, exactly(5, budew)).\n"))
  (check-regexp #rx"error: inconsistent constraints on p: 60 Basics plus 4 named non-Basic"
    (session-output "partial(p, exactly(4, judge), basics(60)).\n")))

(test-case "zero Basics in a partial deck gives the keep-condition diagnostic"
  (check-regexp #rx"error: keep condition has probability 0"
    (session-output "partial(p, size(60), exactly(4, judge), basics(0)).\nprob(p, kept_seven, in_hand(judge), P).\n")))

(test-case "REPL fifth-copy rejection and copy isolation"
  (define out (session-output
               (string-append "copy(riley, c).\n"
                              "add(c, 1, crushing_hammer).\n"
                              "remove(c, 1, crushing_hammer).\n"
                              "add(c, 1, bosss_orders).\n"
                              "finalize(c).\n"
                              "in_deck(riley, bosss_orders, N).\n"
                              "in_deck(c, bosss_orders, N).\n"
                              "copy(riley, c).\n")))
  (check-regexp #rx"error: row `add 1 crushing_hammer` rejected in deck c: Crushing Hammer would have 5 copies" out)
  (check-regexp #rx"in_deck\\(riley, bosss_orders, N\\)\\.\nN = 3\\." out)
  (check-regexp #rx"in_deck\\(c, bosss_orders, N\\)\\.\nN = 4\\." out)
  (check-regexp #rx"error: name c is already bound" out))

(test-case "unbound events are not silently enumerated"
  (check-regexp #rx"error: in_hand card must be bound"
    (session-output "prob(riley, raw_seven, in_hand(X), P).\n")))
