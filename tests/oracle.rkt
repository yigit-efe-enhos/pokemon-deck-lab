#lang racket/base
;; Independent labeled-card oracle for the opening-turn engine.
;; It enumerates every labeled hand, prize set, draw and reshuffle outcome
;; literally. It uses none of the engine's class grouping, lazy prizes or search
;; resolution, and it hard-codes the reference pilot in plain Racket instead of
;; interpreting the DSL.
(require racket/list)
(provide oracle-prob)

(define (binomial a b) (for/sum ([c (in-combinations (range a) b)]) 1))

;; roles: one symbol per physical card. 'target and 'basic are Basic Pokemon;
;; 'poffin 'pad 'lillie 'other are not. Returns exact P(target in play at the end
;; of own turn 1 | kept seven) for the reference pilot, or P(target in hand) when
;; goal = 'in-hand (a hand-zone observation).
(define (oracle-prob roles #:hand h #:prizes p #:lillie-draw ld #:seat seat
                     #:pad? [pad? #f] #:poffin? [poffin? #t] #:bench-max [bmax 5]
                     #:goal [goal 'in-play])
  (define n (length roles))
  (define ids (range n))
  (define (role i) (list-ref roles i))
  (define (basic? i) (memq (role i) '(target basic)))
  (define (target? i) (eq? (role i) 'target))
  (define (find zone r) (for/first ([i zone] #:when (eq? (role i) r)) i))
  (define (success? active hand bench)
    (if (eq? goal 'in-play)
        (or (target? active) (ormap target? bench))
        (and (ormap target? hand) #t)))
  (define (bench-from-hand hand bench)
    (define t (and (< (length bench) bmax) (find hand 'target)))
    (if t (values (remove t hand) (cons t bench)) (values hand bench)))
  ;; the find-basic block. Returns P(success by the end of the turn).
  (define (find-basic active hand deck bench lillie-used?)
    (define (finish-with hand deck bench)
      (cond [(success? active hand bench) 1]
            [else (maybe-lillie active hand deck bench lillie-used?)]))
    (cond
      [(and (eq? goal 'in-play) (success? active hand bench)) 1]
      [else
       (define-values (hand1 bench1) (bench-from-hand hand bench))
       (cond
         [(and (eq? goal 'in-play) (success? active hand1 bench1)) 1]
         [else
          ;; Poffin: spend the Item, search the live deck for the target, bench it
          (define pf (and poffin? (< (length bench1) bmax) (find hand1 'poffin)))
          (define-values (hand2 deck2 bench2)
            (cond
              [pf (define t (find deck 'target))
                  (if t
                      (values (remove pf hand1) (remove t deck) (cons t bench1))
                      (values (remove pf hand1) deck bench1))]
              [else (values hand1 deck bench1)]))
          (cond
            [(and (eq? goal 'in-play) (success? active hand2 bench2)) 1]
            [else
             ;; Pad: spend the Item, search for the target, put it into HAND, then bench it
             (define pd (and pad? (find hand2 'pad)))
             (define-values (hand3 deck3)
               (cond
                 [pd (define t (find deck2 'target))
                     (if t
                         (values (cons t (remove pd hand2)) (remove t deck2))
                         (values (remove pd hand2) deck2))]
                 [else (values hand2 deck2)]))
             (cond
               [(and (eq? goal 'in-play) (success? active hand3 bench2)) 1]
               [else
                (define-values (hand4 bench4)
                  (if (eq? goal 'in-play) (bench-from-hand hand3 bench2) (values hand3 bench2)))
                (finish-with hand4 deck3 bench4)])])])]))
  (define (maybe-lillie active hand deck bench lillie-used?)
    (define l (find hand 'lillie))
    (cond
      [(and (not lillie-used?) (eq? seat 'second) l)
       (define deck1 (append (remove l hand) deck))
       (define cnt (binomial (length deck1) ld))
       (for/sum ([d (in-combinations deck1 ld)])
         (/ (find-basic active d (remove* d deck1) bench #t) cnt))]
      [else 0]))
  (define kept (for/list ([hand (in-combinations ids h)] #:when (ormap basic? hand)) hand))
  (define sum
    (for/sum ([hand kept])
      (define sorted (sort hand <))
      (define active
        (or (for/first ([i sorted] #:when (target? i)) i)
            (for/first ([i sorted] #:when (basic? i)) i)))
      (define library (remove* hand ids))
      (define psets (for/list ([ps (in-combinations library p)]) ps))
      (/ (for/sum ([prizes psets])
           (define deck (remove* prizes library))
           (define hand1 (remove active hand))
           (/ (for/sum ([top deck])
                (find-basic active (cons top hand1) (remove top deck) '() #f))
              (length deck)))
         (length psets))))
  (/ sum (length kept)))

;; Hand-zone observation: the pilot only spends the named search Item (no
;; benching). Returns P(target card in hand at the end of own turn 1).
;; item: 'poffin (search result goes to the Bench) or 'pad (to the hand).
(provide oracle-search-only)
(define (oracle-search-only roles #:hand h #:prizes p #:item item #:bench-max [bmax 5])
  (define n (length roles))
  (define ids (range n))
  (define (role i) (list-ref roles i))
  (define (basic? i) (memq (role i) '(target basic)))
  (define (target? i) (eq? (role i) 'target))
  (define (find zone r) (for/first ([i zone] #:when (eq? (role i) r)) i))
  (define kept (for/list ([hand (in-combinations ids h)] #:when (ormap basic? hand)) hand))
  (define sum
    (for/sum ([hand kept])
      (define sorted (sort hand <))
      (define active
        (or (for/first ([i sorted] #:when (target? i)) i)
            (for/first ([i sorted] #:when (basic? i)) i)))
      (define library (remove* hand ids))
      (define psets (for/list ([ps (in-combinations library p)]) ps))
      (/ (for/sum ([prizes psets])
           (define deck (remove* prizes library))
           (define hand1 (remove active hand))
           (/ (for/sum ([top deck])
                (define hand2 (cons top hand1))
                (define deck2 (remove top deck))
                (define it (find hand2 item))
                (define hand-final
                  (cond
                    [it (define hand3 (remove it hand2))
                        (define t (find deck2 'target))
                        (cond [(not t) hand3]
                              [(eq? item 'pad) (cons t hand3)]
                              [else hand3])]   ; poffin: target goes to the Bench
                    [else hand2]))
                (if (ormap target? hand-final) 1 0))
              (length deck)))
         (length psets))))
  (/ sum (length kept)))
