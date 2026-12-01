#lang racket/base
(require rackunit racket/list racket/runtime-path
         "../src/catalog.rkt" "../src/catalog-data.rkt" "../src/deck.rkt"
         "../src/explain.rkt" "../src/expr.rkt"
         "../src/importer.rkt" "../src/parse.rkt")

(current-catalog (standard-catalog))

(define-runtime-path worlds-path "../data/decks/andrew-hedrick-worlds-2026.txt")
(define worlds (deck-finalize (import-deck-file 'andrew_worlds worlds-path)))
(define (probability deck observation event)
  (define args (cmp-args (car (parse-query (format "prob(test, ~a, ~a, P)." observation event)))))
  (event-prob deck (cadr args) (caddr args)))

;; Each physical card has its own label, even when cards share a name. This
;; oracle enumerates complete deals in play order and uses no grouped counts.
(define tiny-labels (range 14))
(define (budew? id) (< id 2))
(define (basic? id) (< id 4))
(define (enumerated-prize-prob hand-qualifies? prize-qualifies?)
  (define-values (wins deals)
    (for*/fold ([wins 0] [deals 0])
               ([hand (in-combinations tiny-labels 7)]
                #:when (and (ormap basic? hand) (hand-qualifies? hand))
                [prizes (in-combinations (remove* hand tiny-labels) 6)])
      (values (if (prize-qualifies? prizes) (add1 wins) wins) (add1 deals))))
  (/ wins deals))

(define tiny
  (build-deck 'tiny
              (for/list ([name '(budew dreepy fire_energy)] [n '(2 2 10)])
                (cons (designated-printing name) n))
              #:final? #f))

(test-case "Prize observations match independent enumeration of labeled deals"
  (define (both-budew? prizes) (= (count budew? prizes) 2))
  (check-equal? (probability tiny "prizes" "exactly(2, budew)")
                (enumerated-prize-prob (lambda (_) #t) both-budew?))
  (define (one-basic? hand) (= (count basic? hand) 1))
  (define (one-budew-among-basics? prizes) (and (= (count budew? prizes) 1) (>= (count basic? prizes) 2)))
  (check-equal? (probability tiny "prizes(exactly(1, basic))" "and(exactly(1, budew), at_least(2, basic))")
                (enumerated-prize-prob one-basic? one-budew-among-basics?)))

(test-case "60-card controls depend on the cards left after the keep"
  (check-equal? (deck-size worlds) 60)
  (check-equal? (deck-name-count worlds 'budew) 2)
  (check-equal? (probability worlds "prizes(not(in_hand(budew)))" "exactly(2, budew)")
                (* 6/53 5/52))
  (check-equal? (probability worlds "prizes(exactly(1, budew))" "exactly(2, budew)") 0)
  (check-equal? (probability worlds "prizes" "in_prizes(budew)")
                (- 1 (probability worlds "prizes" "exactly(0, budew)"))))

(test-case "Prize observations distinguish undefined from zero and keep the zones separate"
  (define no-basic (build-deck 'no_basic (list (cons (designated-printing 'fire_energy) 60)) #:final? #f))
  (check-exn #rx"undefined: no opening seven can be kept.*no Basic"
             (lambda () (probability no-basic "prizes" "true")))
  (check-exn #rx"undefined: no kept opening seven satisfies"
             (lambda () (probability worlds "prizes(exactly(3, budew))" "in_prizes(budew)")))
  (check-exn #rx"use in_prizes" (lambda () (probability worlds "prizes" "in_hand(budew)")))
  (check-exn #rx"use in_hand" (lambda () (probability worlds "kept_seven" "in_prizes(budew)")))
  (for ([condition '("in_prizes(budew)" "prizes(in_hand(budew))")])
    (define r
      (explain-request
       (hasheq 'query
               (format "pilot(spy, setup(active(prefer(budew), otherwise(first_basic)), bench(none)), turn(1, when(~a, finish)))."
                       condition))))
    (check-regexp-match #rx"hidden-information reference" (hash-ref (hash-ref r 'result) 'message))))

(test-case "Prize check coverage follows each resolved observation and event"
  (define env (environment-variables-copy (current-environment-variables)))
  (environment-variables-set! env #"PDL_OPENING_EVAL" #"")
  (define r
    (parameterize ([current-environment-variables env])
      (explain-request
       (hasheq 'query (string-append "prob(riley, prizes, exactly(2, budew), P), "
                                     "prob(riley, prizes(not(in_hand(budew))), exactly(2, budew), Q), "
                                     "prob(riley, prizes, in_prizes(budew), R).")
               'checkOpening #t))))
  (define result (hash-ref r 'result))
  (define checks (hash-ref result 'openingChecks))
  (define (binding-check binding) (list-ref checks (hash-ref binding 'openingCheck)))
  (define-values (p q r-binding) (apply values (car (hash-ref result 'rows))))
  (check-equal? (hash-ref p 'exact) "1525380/195938509")
  (check-equal? (hash-ref (binding-check p) 'status) "unavailable")
  (check-equal? (hash-ref (binding-check p) 'reason) "checker-disabled")
  (check-equal? (hash-ref q 'exact) "15/1378")
  (for ([binding (list q r-binding)])
    (define check (binding-check binding))
    (check-equal? (hash-ref check 'status) "unsupported")
    (check-equal? (hash-ref check 'reason) "prize-observation")
    (check-false (hash-has-key? check 'lean))))
