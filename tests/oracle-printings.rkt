#lang racket/base
;; Independent labeled-card oracle for printing-level selections. It enumerates every
;; labeled hand, prize set and turn draw literally and applies one pilot step with
;; plain Racket predicates over card attributes. It shares no code with the engine's
;; classes, atoms, merge rule or lazy prizes.
(require racket/list "../src/catalog.rkt")
(provide oracle-printings)

;; pids: list of printing ids (the whole deck, duplicates allowed as separate cards).
;; Priority order of every selection: canonical name, then printing id.
;; prefer?: card -> bool for the setup preference (else the first Basic).
;; action: #f | (list 'bench pred) | (list 'poffin pred limit) | (list 'pad pred)
;; guard: (active bench hand) -> bool, evaluated after setup and the draw (or #t)
;; goal: (active bench hand) -> bool at the end of the turn
(define (oracle-printings pids #:hand h #:prizes p #:prefer prefer? #:action action
                          #:guard [guard (lambda (a b hd) #t)] #:goal goal #:bench-max [bmax 5])
  (define n (length pids))
  (define cards (for/vector ([p pids]) (card-or-fail p)))
  (define (c i) (vector-ref cards i))
  (define (key i) (string-append (symbol->string (card-name-id (c i))) " " (symbol->string (card-id (c i))) (format " ~a" i)))
  (define (first-by-priority idxs) (and (pair? idxs) (car (sort idxs string<? #:key key))))
  (define (basic? i) (basic-pokemon? (c i)))
  (define (named? i nm) (eq? (card-name-id (c i)) nm))
  (define (poffin-eligible? i) (and (basic? i) (card-hp (c i)) (<= (card-hp (c i)) 70)))
  (define (pad-eligible? i) (and (eq? (card-category (c i)) 'pokemon) (not (card-rulebox (c i)))))
  (define ids (range n))
  (define total 0) (define kept 0)
  (for ([hand (in-combinations ids h)] #:when (ormap basic? hand))
    (set! kept (add1 kept))
    (define basics (filter basic? hand))
    (define active (or (first-by-priority (filter (lambda (i) (prefer? (c i))) basics))
                       (first-by-priority basics)))
    (define library (remove* hand ids))
    (define psets (for/list ([ps (in-combinations library p)]) ps))
    (define sub
      (for/sum ([prizes psets])
        (define deck (remove* prizes library))
        (for/sum ([top deck])
          (define hand1 (cons top (remove active hand)))
          (define deck1 (remove top deck))
          (define-values (bench hand2 deck2)
            (cond
              [(not (guard (c active) '() (map c hand1))) (values '() hand1 deck1)]
              [else
               (case (and action (car action))
                 [(bench)
                  (define pick (first-by-priority (filter (lambda (i) (and (basic? i) ((cadr action) (c i)))) hand1)))
                  (if pick (values (list pick) (remove pick hand1) deck1) (values '() hand1 deck1))]
                 [(poffin)
                  (define pf (first-by-priority (filter (lambda (i) (named? i 'buddy_buddy_poffin)) hand1)))
                  (cond
                    [(and pf (> bmax 0))
                     (define hand3 (remove pf hand1))
                     (define cands (sort (filter (lambda (i) (and (poffin-eligible? i) ((cadr action) (c i)))) deck1) string<? #:key key))
                     (define took (take cands (min (caddr action) bmax (length cands))))
                     (values took hand3 (remove* took deck1))]
                    [else (values '() hand1 deck1)])]
                 [(pad)
                  (define pd (first-by-priority (filter (lambda (i) (named? i 'poke_pad)) hand1)))
                  (cond
                    [pd
                     (define hand3 (remove pd hand1))
                     (define pick (first-by-priority (filter (lambda (i) (and (pad-eligible? i) ((cadr action) (c i)))) deck1)))
                     (if pick (values '() (cons pick hand3) (remove pick deck1)) (values '() hand3 deck1))]
                    [else (values '() hand1 deck1)])]
                 [else (values '() hand1 deck1)])]))
          (if (goal (c active) (map c bench) (map c hand2)) 1 0))))
    (set! total (+ total (/ sub (* (length psets) (- (length ids) h p))))))
  (/ total kept))
