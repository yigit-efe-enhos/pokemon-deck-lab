#lang racket/base
;; Deck discovery over a finite space: a named core, candidate count ranges, a
;; reproducible filler, and an exact objective. Every candidate list is a legal
;; 60 built through the ordinary deck operations. The ranking is
;; "best among the evaluated candidates for this objective" and says nothing
;; about matchups or tournament results.
(require racket/list racket/string
         "errors.rkt" "catalog.rkt" "deck.rkt" "parse.rkt" "prob.rkt")
(provide run-discover rows->printing-rows)

(define MAX-EVALUATIONS 400)

;; Rows here are (name-id . count). Decks are built from the name's designated
;; printing (a legal, newest printing; in the Riley slice, its only printing).
(define (rows->printing-rows rows)
  (for/list ([r (in-list rows)])
    (cons (or (designated-printing (car r)) (car r)) (cdr r))))

(define (card-label id) (card-name (lookup-name id)))

(define (diff-string rows base-rows)
  (define ids (remove-duplicates (append (map car rows) (map car base-rows))))
  (define parts
    (for/list ([id (sort ids symbol<?)]
               #:unless (= (cdr (or (assq id rows) (cons id 0))) (cdr (or (assq id base-rows) (cons id 0)))))
      (define d (- (cdr (or (assq id rows) (cons id 0))) (cdr (or (assq id base-rows) (cons id 0)))))
      (format "~a~a ~a" (if (> d 0) "+" "") d (card-label id))))
  (if (null? parts) "(same as baseline)" (string-join parts ", ")))

;; eval-obj : deck -> (cons exact-rational routes-or-#f)
(define (run-discover name args eval-obj register-deck! baseline-rows baseline-name)
  (define core '()) (define cands '()) (define fill #f) (define obj #f) (define top 5)
  (for ([a (in-list args)])
    (unless (cmp? a) (pdl-fail "discover: unexpected `~a`" (term->string a)))
    (define v (cmp-args a))
    (case (cmp-f a)
      [(core) (unless (and (= 2 (length v)) (symbol? (car v)) (exact-integer? (cadr v)) (> (cadr v) 0))
                (pdl-fail "core(Card, N) needs a card name and a positive count"))
              (set! core (append core (list (cons (car v) (cadr v)))))]
      [(candidate) (unless (and (= 3 (length v)) (symbol? (car v)) (exact-integer? (cadr v)) (exact-integer? (caddr v))
                                (<= 0 (cadr v) (caddr v)))
                     (pdl-fail "candidate(Card, Min, Max) needs 0 <= Min <= Max"))
                   (set! cands (append cands (list (list (car v) (cadr v) (caddr v)))))]
      [(fill) (unless (and (= 1 (length v)) (symbol? (car v))) (pdl-fail "fill(Card) names the card that fills the remaining slots"))
              (set! fill (car v))]
      [(objective) (unless (= 1 (length v)) (pdl-fail "objective(Term) takes one term"))
                   (set! obj (car v))]
      [(top) (unless (and (= 1 (length v)) (exact-integer? (car v)) (> (car v) 0)) (pdl-fail "top(K) needs a positive integer"))
             (set! top (car v))]
      [else (pdl-fail "discover: unknown clause `~a`" (cmp-f a))]))
  (when (null? core) (pdl-fail "discover needs at least one core(Card, N)"))
  (unless fill (pdl-fail "discover needs fill(Card): the reproducible filler for the remaining slots"))
  (unless obj (pdl-fail "discover needs objective(Term)"))
  (for ([id (append (map car core) (map car cands) (list fill))])
    (unless (lookup-name id) (pdl-fail "discover: ~a is not a card name in the catalog slice" id)))
  (define names (append (map car core) (map car cands) (list fill)))
  (unless (= (length names) (length (remove-duplicates names)))
    (pdl-fail "discover: a card may appear only once among core, candidate and fill"))
  (define total-space (for/product ([c cands]) (add1 (- (caddr c) (cadr c)))))
  (when (> total-space MAX-EVALUATIONS)
    (pdl-fail "discover: ~a candidate assignments exceed the evaluation limit of ~a; narrow the ranges" total-space MAX-EVALUATIONS))
  ;; enumerate every assignment in a fixed order
  (define assignments
    (let loop ([cs cands])
      (if (null? cs) '(())
          (for*/list ([n (in-range (cadr (car cs)) (add1 (caddr (car cs))))]
                      [rest (in-list (loop (cdr cs)))])
            (cons (cons (car (car cs)) n) rest)))))
  (define illegal 0)
  (define evaluated
    (for/fold ([acc '()] #:result (reverse acc)) ([asg (in-list assignments)])
      (define used (+ (apply + (map cdr core)) (apply + (map cdr asg))))
      (define filler (- 60 used))
      (cond
        [(< filler 0) (set! illegal (add1 illegal)) acc]
        [else
         (define rows (filter (lambda (r) (> (cdr r) 0)) (append core asg (list (cons fill filler)))))
         (define d (with-handlers ([exn:pdl? (lambda (e) #f)])
                     (build-deck 'candidate (rows->printing-rows rows))))
         (cond [(not d) (set! illegal (add1 illegal)) acc]
               [else (define r (eval-obj d))
                     (cons (list rows (car r) (cdr r) asg) acc)])])))
  (when (null? evaluated) (pdl-fail "discover: no legal 60-card list in the search space (~a assignments rejected)" illegal))
  (define ranked (sort evaluated (lambda (a b) (> (cadr a) (cadr b)))))   ; stable: ties keep enumeration order
  (printf "Deck discovery ~a: best among the ~a evaluated legal candidates for this objective\n" name (length evaluated))
  (printf "  (a setup/opening metric only: it says nothing about matchups or tournament win rate)\n")
  (printf "Objective: ~a (exact)\n" (term->string obj))
  (printf "Core: ~a; filler: ~a to 60; candidates: ~a\n"
          (string-join (map (lambda (r) (format "~a x~a" (card-label (car r)) (cdr r))) core) ", ")
          (card-label fill)
          (string-join (map (lambda (c) (format "~a ~a..~a" (card-label (car c)) (cadr c) (caddr c))) cands) ", "))
  (printf "Rejected as illegal or over 60 cards: ~a\n" illegal)
  (define base-rows (or baseline-rows
                        (let ([asg0 (for/list ([c cands]) (cons (car c) (cadr c)))])
                          (filter (lambda (r) (> (cdr r) 0))
                                  (append core asg0 (list (cons fill (- 60 (apply + (map cdr core)) (apply + (map cdr asg0))))))))))
  (printf "Baseline for substitutions: ~a\n" (or baseline-name "every candidate at its minimum"))
  (for ([r (in-list ranked)] [i (in-range 1 (add1 top))])
    (printf "  #~a  ~a  (~a)   ~a\n" i (cadr r) (format-percent (cadr r)) (diff-string (car r) base-rows))
    (register-deck! (string->symbol (format "~a_~a" name i)) (car r)))
  (printf "Decks registered as ~a_1 .. ~a_~a; query them like any deck.\n" name name (min top (length ranked)))
  (define best (car ranked))
  (define base-eval (and baseline-rows (eval-obj (build-deck 'baseline (rows->printing-rows baseline-rows)))))
  (when (and (caddr best) base-eval (cdr base-eval))
    (printf "Routes, #1 vs baseline (share of kept games; +/- percentage points):\n")
    (for ([r (in-list (caddr best))])
      (define b (cdr (or (assoc (car r) (cdr base-eval)) (cons (car r) 0))))
      (printf "    ~a  ~a vs ~a  (~a pp)\n"
              (let ([s (car r)]) (string-append s (make-string (max 0 (- 18 (string-length s))) #\space)))
              (format-percent (cdr r)) (format-percent b)
              (let* ([d (* 100 (- (cdr r) b))] [x (/ (round (* 1000000 d)) 1000000)])
                (format "~a~a" (if (>= x 0) "+" "") (exact->inexact x))))))
  ranked)
