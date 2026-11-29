#lang racket/base
;; Exact opening-hand probabilities (sections 4-5 of the proposal), as rationals.
;; Hand size is a parameter only so tests can compare against a brute-force
;; labeled-card oracle on toy sizes; the REPL never changes it.
(require "errors.rkt")
(provide hand-size choose raw-seven-prob keep-prob kept-seven-prob format-percent)

(define hand-size (make-parameter 7))

(define (choose n k)
  (cond [(or (< k 0) (< n 0) (> k n)) 0]
        [else (for/fold ([r 1]) ([i (in-range 1 (add1 (min k (- n k))))])
                (/ (* r (- n (- i 1))) i))]))

;; P(a hand of h cards drawn from n contains none of m specific cards)
(define (none-prob n m) (/ (choose (- n m) (hand-size)) (choose n (hand-size))))

(define (validate n a b basic-target?)
  (unless (and (exact-integer? n) (>= n (hand-size)))
    (pdl-fail "inconsistent counts: deck size ~a is smaller than the ~a-card hand" n (hand-size)))
  (unless (and (exact-integer? a) (<= 0 a n))
    (pdl-fail "inconsistent counts: ~a target copies in a ~a-card deck" a n))
  (when b
    (unless (and (exact-integer? b) (<= 0 b n))
      (pdl-fail "inconsistent counts: ~a Basics in a ~a-card deck" b n))
    (if basic-target?
        (when (> a b)
          (pdl-fail "inconsistent counts: ~a copies of a Basic target but only ~a Basics in total" a b))
        (when (> (+ a b) n)
          (pdl-fail "inconsistent counts: ~a target copies plus ~a Basics exceed the ~a-card deck" a b n)))))

;; P(at least one of the a target copies is in the hand)
(define (raw-seven-prob n a)
  (validate n a #f #f)
  (- 1 (none-prob n a)))

;; P(at least one Basic in the hand): the keep condition
(define (keep-prob n b)
  (validate n 0 b #t)
  (- 1 (none-prob n b)))

;; P(target present | at least one Basic present), a = target copies,
;; b = total Basic Pokemon. Basic target: numerator is P(target present), since
;; the target is itself a Basic. Non-Basic target: inclusion-exclusion on
;; "no target" / "no Basic".
(define (kept-seven-prob n a b basic-target?)
  (validate n a b basic-target?)
  (define keep (keep-prob n b))
  (when (zero? keep)
    (pdl-fail "keep condition has probability 0: the deck has no Basic Pokémon, so every opening seven is a mulligan and the conditional probability is undefined"))
  (define joint
    (if basic-target?
        (- 1 (none-prob n a))
        (+ 1 (- (none-prob n a)) (- (none-prob n b)) (none-prob n (+ a b)))))
  (/ joint keep))

;; Exact rational -> "22.146893%" (half-up at six decimals).
(define (format-percent q)
  (define scaled (floor (+ (* q 100000000) 1/2)))
  (define-values (ip fp) (quotient/remainder scaled 1000000))
  (define fs (number->string fp))
  (format "~a.~a~a%" ip (make-string (- 6 (string-length fs)) #\0) fs))
