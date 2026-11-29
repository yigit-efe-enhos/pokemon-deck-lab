#lang racket/base
;; Immutable decks. Every edit returns a new value, so editing a copy can never
;; touch the original, and a failed edit leaves its input untouched.
(require racket/list racket/string "errors.rkt" "catalog.rkt")
(provide (struct-out deck)
         deck-size deck-count deck-name-count deck-basic-count deck-entries deck-name-entries deck-printing-entries deck-illegal-printings
         empty-draft deck-add deck-remove deck-finalize deck-copy
         build-deck deck-limit resolve-edit-card)

(define deck-limit 60)

;; status: 'draft | 'final.  rows: immutable hasheq card-id -> positive count.
(struct deck (name status rows) #:transparent)

(define (deck-size d) (for/sum ([(_ n) (in-hash (deck-rows d))]) n))
(define (deck-count d id) (hash-ref (deck-rows d) id 0))
(define (deck-basic-count d)
  (for/sum ([(id n) (in-hash (deck-rows d))])
    (if (basic-pokemon? (card-or-fail id)) n 0)))
;; Copies of a card NAME, summed over all its printings.
(define (deck-name-count d name-id)
  (for/sum ([(id n) (in-hash (deck-rows d))])
    (if (eq? (card-name-id (card-or-fail id)) name-id) n 0)))
;; One entry per card name (name-id . total copies), sorted by name-id.
(define (deck-name-entries d)
  (define agg
    (for/fold ([h (hasheq)]) ([(id n) (in-hash (deck-rows d))])
      (define k (card-name-id (card-or-fail id)))
      (hash-set h k (+ n (hash-ref h k 0)))))
  (sort (hash->list agg) symbol<? #:key car))
;; One entry per printing (printing-id . copies), sorted by printing id.
(define (deck-printing-entries d)
  (sort (hash->list (deck-rows d)) symbol<? #:key car))
;; Printings in the deck that are not Standard-legal in the current catalog.
(define (deck-illegal-printings d)
  (for/list ([e (in-list (deck-printing-entries d))]
             #:unless (card-legal? (card-or-fail (car e))))
    (card-or-fail (car e))))
;; Sorted by printing id, so enumeration order is stable.
(define (deck-entries d)
  (sort (hash->list (deck-rows d)) symbol<? #:key car))

(define (empty-draft name) (deck name 'draft (hasheq)))

(define (check-editable d what)
  (when (eq? (deck-status d) 'final)
    (pdl-fail "~a rejected: deck ~a is final; use copy(~a, NewName) to get an editable draft"
              what (deck-name d) (deck-name d))))

(define (check-quantity n what)
  (unless (and (exact-integer? n) (> n 0))
    (pdl-fail "~a rejected: quantity must be a positive integer, got ~a" what n)))

(define (deck-add d n id)
  (define what (format "row `add ~a ~a`" n id))
  (check-quantity n what)
  (define c (lookup-card id))
  (unless c
    (pdl-fail "~a rejected: ~a is not in the ~a catalog slice (unknown to our catalog)"
              what id catalog-date))
  ;; eligibility first: an ineligible printing never enters a draft
  (unless (card-legal? c)
    (pdl-fail "~a rejected: ~a ~a is ~a on ~a: ~a. Fix: use an eligible printing of the card (list them with printings(~a))"
              what (card-name c) (or (card-printing c) id)
              (if (eq? (legality-class c) 'unverified) "UNVERIFIED (not shown to be Standard-eligible)" "not Standard-eligible")
              (let ([m (assq 'date (catalog-meta))]) (if m (cdr m) catalog-date))
              (or (card-basis c) "no recorded basis") (card-name-id c)))
  (define prev-printing (deck-count d id))
  (define prev (deck-name-count d (card-name-id c)))  ; shared-name limit
  (define limit (copy-limit c))
  (when (> (+ prev n) limit)
    (pdl-fail "~a rejected in deck ~a: ~a would have ~a copies (previous ~a, adding ~a); limit is ~a per card name"
              what (deck-name d) (card-name c) (+ prev n) prev n limit))
  ;; one ACE SPEC and one Radiant Pokémon per deck, whatever their names
  (for ([lim (in-list (card-limits c))])
    (define others
      (for/sum ([(rid rn) (in-hash (deck-rows d))])
        (define rc (card-or-fail rid))
        (if (and (member lim (card-limits rc)) (not (eq? (card-name-id rc) (card-name-id c)))) rn 0)))
    (when (> (+ others prev n) 1)
      (pdl-fail "~a rejected in deck ~a: a deck may hold only one ~a card, and it already holds ~a"
                what (deck-name d) lim
                (string-join (for/list ([(rid rn) (in-hash (deck-rows d))]
                                        #:when (member lim (card-limits (card-or-fail rid))))
                               (card-name (card-or-fail rid)))
                             ", "))))
  (define total (deck-size d))
  (when (> (+ total n) deck-limit)
    (pdl-fail "~a rejected in deck ~a: deck would have ~a cards (previous ~a, adding ~a); limit is ~a"
              what (deck-name d) (+ total n) total n deck-limit))
  (check-editable d what)
  (deck (deck-name d) 'draft (hash-set (deck-rows d) id (+ prev-printing n))))

;; Candidate printings of a name, legal ones first, as "id (SET NUM[; not Standard-legal])".
(provide printing-candidates)
(define (printing-candidates name-id [cap 10])
  (define ps (sort (name-printings name-id)
                   (lambda (a b)
                     (define ca (card-or-fail a)) (define cb (card-or-fail b))
                     (cond [(not (eq? (card-legal? ca) (card-legal? cb))) (card-legal? ca)]
                           [else (symbol<? a b)]))))
  (define shown
    (for/list ([pid (in-list (if (> (length ps) cap) (take ps cap) ps))])
      (define pc (card-or-fail pid))
      (format "~a (~a~a)" pid (or (card-printing pc) "no set/number pinned")
              (if (card-legal? pc) "" "; not Standard-eligible"))))
  (string-join (if (> (length ps) cap)
                   (append shown (list (format "... and ~a more: list them with printings(~a)" (- (length ps) cap) name-id)))
                   shown)
               ", "))

;; Resolve a card reference in an edit to a printing id. `printing(Id)` is explicit.
;; A bare name with one printing resolves to it; with several, to the printing this
;; deck already holds if that is unambiguous, else the edit is ambiguous and the
;; candidates are listed.
(define (resolve-edit-card ref [d #f])
  (define explicit? (and (pair? ref) (eq? (car ref) 'printing)))
  (define a (if explicit? (cadr ref) ref))
  (define ps (name-printings a))
  (cond
    [(and explicit? (lookup-card a)) a]
    [explicit? (pdl-fail "printing(~a): no such printing in the ~a catalog slice; list them with printings(CardName)" a catalog-date)]
    [(pair? ps)
     (cond
       [(= 1 (length ps)) (car ps)]
       [else
        (define held (if d (filter (lambda (p) (> (deck-count d p) 0)) ps) '()))
        (cond
          [(= 1 (length held)) (car held)]
          [else (pdl-fail "ambiguous card name ~a: ~a printings exist: ~a; choose one with printing(<id>)"
                          a (length ps) (printing-candidates a))])])]
    [(lookup-card a) a]
    [else (pdl-fail "~a is not in the ~a catalog slice (unknown to our catalog)" a catalog-date)]))

(define (deck-remove d n id)
  (define what (format "row `remove ~a ~a`" n id))
  (check-editable d what)
  (check-quantity n what)
  (define prev (deck-count d id))
  (when (> n prev)
    (pdl-fail "~a rejected in deck ~a: only ~a copies present (previous ~a, removing ~a)"
              what (deck-name d) prev prev n))
  (deck (deck-name d) 'draft
        (if (= n prev)
            (hash-remove (deck-rows d) id)
            (hash-set (deck-rows d) id (- prev n)))))

(define (deck-finalize d)
  (when (eq? (deck-status d) 'final)
    (pdl-fail "deck ~a is already final" (deck-name d)))
  (define total (deck-size d))
  (unless (= total deck-limit)
    (pdl-fail "cannot finalize ~a: ~a cards, need exactly ~a" (deck-name d) total deck-limit))
  (when (zero? (deck-basic-count d))
    (pdl-fail "cannot finalize ~a: no Basic Pokémon" (deck-name d)))
  (define bad (deck-illegal-printings d))
  (unless (null? bad)
    (pdl-fail "cannot finalize ~a: ~a printing(s) are not Standard-legal on ~a: ~a. Fix: swap each for a legal printing of the same card (see `printings(CardName)` in the REPL) or remove it"
              (deck-name d) (length bad) (let ([m (assq 'date (catalog-meta))]) (if m (cdr m) catalog-date))
              (string-join (for/list ([c (in-list bad)])
                             (format "~a ~a (~a)" (card-name c) (or (card-printing c) (card-id c)) (legality-note c)))
                           "; ")))
  (deck (deck-name d) 'final (deck-rows d)))

;; A copy is always a fresh draft, even from a final deck.
(define (deck-copy d new-name) (deck new-name 'draft (deck-rows d)))

;; Build from (id . count) rows; finalizes when `final?`.
(define (build-deck name rows #:final? [final? #t])
  (define d (for/fold ([d (empty-draft name)]) ([r (in-list rows)])
              (deck-add d (cdr r) (car r))))
  (if final? (deck-finalize d) d))
