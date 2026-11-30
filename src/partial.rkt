#lang racket/base
;; Partial decks: a set of constraints, immutable. A query is answered only when
;; the constraints determine it; otherwise we report exactly which count is
;; missing. No bounds solving, no completion search.
(require racket/list "errors.rkt" "catalog.rkt" "deck.rkt")
(provide (struct-out partial) empty-partial partial-add-constraint)

;; size: #f | 60.  counts: hasheq name ID -> exact copies.  basics: #f | total Basic Pokémon.
(struct partial (name size counts basics) #:transparent)

(define (empty-partial name) (partial name #f (hasheq) #f))

(define (check-feasible p)
  (define-values (named-basic named-other)
    (for/fold ([basics 0] [other 0]) ([(name-id n) (in-hash (partial-counts p))])
      (if (basic-pokemon? (lookup-name name-id))
          (values (+ basics n) other)
          (values basics (+ other n)))))
  (define b (partial-basics p))
  (when (> (+ named-basic named-other) deck-limit)
    (pdl-fail "inconsistent constraints on ~a: ~a named cards exceed the ~a-card deck"
              (partial-name p) (+ named-basic named-other) deck-limit))
  (when b
    (when (< b named-basic)
      (pdl-fail "inconsistent constraints on ~a: basics(~a) but ~a Basic Pokémon copies are already named"
                (partial-name p) b named-basic))
    (when (> (+ named-other b) deck-limit)
      (pdl-fail "inconsistent constraints on ~a: ~a Basics plus ~a named non-Basic cards exceed the ~a-card deck"
                (partial-name p) b named-other deck-limit))))

;; c is an already-parsed constraint: (list 'size n) | (list 'exactly k id) | (list 'basics n)
(define (partial-add-constraint p c)
  (define who (partial-name p))
  (define p2
    (case (car c)
      [(size)
       (define n (cadr c))
       (unless (equal? n deck-limit)
         (pdl-fail "size(~a) rejected: only legal 60-card decks are supported, use size(60)" n))
       (struct-copy partial p [size n])]
      [(basics)
       (define n (cadr c))
       (unless (and (exact-integer? n) (<= 0 n deck-limit))
         (pdl-fail "basics(~a) rejected: must be an integer from 0 to ~a" n deck-limit))
       (when (and (partial-basics p) (not (= n (partial-basics p))))
         (pdl-fail "conflicting constraint on ~a: basics(~a) but basics(~a) already supplied"
                   who n (partial-basics p)))
       (struct-copy partial p [basics n])]
      [(exactly)
       (define k (cadr c))
       (define id (caddr c))
       (define cd (lookup-name id))
       (unless cd
         (define pr (lookup-card id))
         (if pr
             (pdl-fail "exactly(~a, ~a) rejected: ~a is a printing of ~a; name-based constraints use the card name" k id id (card-name-id pr))
             (pdl-fail "exactly(~a, ~a) rejected: ~a is not in the ~a catalog slice" k id id catalog-date)))
       (unless (and (exact-integer? k) (<= 0 k))
         (pdl-fail "exactly(~a, ~a) rejected: count must be a nonnegative integer" k id))
       (when (> k (copy-limit cd))
         (pdl-fail "exactly(~a, ~a) rejected: ~a would have ~a copies; limit is ~a per card name"
                   k id (card-name cd) k (copy-limit cd)))
       (define old (hash-ref (partial-counts p) id #f))
       (when (and old (not (= old k)))
         (pdl-fail "conflicting constraint on ~a: exactly(~a, ~a) but exactly(~a, ~a) already supplied"
                   who k id old id))
       (struct-copy partial p [counts (hash-set (partial-counts p) id k)])]
      [else (pdl-fail "unknown constraint ~a" (car c))]))
  (check-feasible p2)
  p2)
