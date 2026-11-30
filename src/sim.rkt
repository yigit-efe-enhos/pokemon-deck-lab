#lang racket/base
;; Seeded simulation on explicit labeled cards, for multi-turn questions the exact
;; engine does not cover. It interprets the SAME compiled pilots as the exact
;; engine (bench_from_hand, poffin, pad, lillie) plus Ultra Ball, evolve and recon, over
;; physical decks with real shuffles, real prizes and a real deck order.
;;
;; Results are ESTIMATES: every report prints trial count, seed and a 95% interval.
(require racket/list racket/math racket/string
         "errors.rkt" "catalog.rkt" "deck.rkt" "parse.rkt" "expr.rkt" "pilot.rkt")
(provide (struct-out ci) (struct-out slot) (struct-out gs) (struct-out simres)
         simulate-trials run-one-trial run-trial run-trial/ever wilson-interval paired-interval clopper-pearson instances-of
         make-gs gs-top-names)

(struct ci (name serial pid) #:transparent)                ; card instance: name-id, serial, printing id
(struct slot (stack changed recon) #:mutable #:transparent) ; stack: top-first
(struct gs (deck hand discard slots supp turn prizes) #:mutable #:transparent)

;; trials: list of per-trial vectors of booleans (one per own turn)
;; counts / trials: the event at the END of own turn k.  ever-counts / ever-trials:
;; the event held at SOME checkpoint up to turn k (after setup, after each turn's draw,
;; and after every action), so a hit that is undone later in the same turn is remembered.
(struct simres (n horizon counts ever-counts trials ever-trials seed))

(define PRIZES 6)
(define BENCH-MAX 5)

(define (shuffle-list l)
  (define v (list->vector l))
  (for ([i (in-range (sub1 (vector-length v)) 0 -1)])
    (define j (random (add1 i)))
    (define t (vector-ref v i))
    (vector-set! v i (vector-ref v j))
    (vector-set! v j t))
  (vector->list v))

(define (card-of c) (card-or-fail (ci-pid c)))

;; filter predicates over card instances, cached per filter term
(define pred-cache (make-parameter #f))
(define (matches? f c)
  (define cache (pred-cache))
  (define p (or (hash-ref cache f #f)
                (let ([p (filter->pred f)]) (hash-set! cache f p) p)))
  (p (card-of c)))

(define (basic-card? c) (basic-pokemon? (card-of c)))
(define (poffin-eligible? c) (let ([k (card-of c)]) (and (basic-pokemon? k) (card-hp k) (<= (card-hp k) 70))))
(define (pad-eligible? c) (let ([k (card-of c)]) (and (eq? (card-category k) 'pokemon) (not (card-rulebox k)))))

(define (bench-space g) (- (add1 BENCH-MAX) (length (gs-slots g))))   ; slots = Active + Bench
(define (slot-top s) (car (slot-stack s)))

;; ---- conditions -------------------------------------------------------------------
(define (cond-eval c g)
  (case (car c)
    [(true) #t]
    [(in-play) (for/or ([s (in-list (gs-slots g))]) (matches? (cadr c) (slot-top s)))]
    [(in-hand) (for/or ([k (in-list (gs-hand g))]) (matches? (cadr c) k))]
    [(not) (not (cond-eval (cadr c) g))]
    [(and) (andmap (lambda (x) (cond-eval x g)) (cdr c))]
    [(or) (ormap (lambda (x) (cond-eval x g)) (cdr c))]))

;; ---- primitive operations ------------------------------------------------------------
(define (draw! g n)
  (for ([_ (in-range n)])
    (unless (null? (gs-deck g))
      (set-gs-hand! g (cons (car (gs-deck g)) (gs-hand g)))
      (set-gs-deck! g (cdr (gs-deck g))))))

(define (remove-first pred lst)
  (let loop ([l lst] [acc '()])
    (cond [(null? l) (values #f lst)]
          [(pred (car l)) (values (car l) (append (reverse acc) (cdr l)))]
          [else (loop (cdr l) (cons (car l) acc))])))

;; Tie-break rule shared with the exact engine: when a selector's filter matches
;; several cards, the alphabetically first canonical name wins (then printing id).
(define (card<? a b)
  (define na (symbol->string (ci-name a))) (define nb (symbol->string (ci-name b)))
  (cond [(string<? na nb) #t] [(string<? nb na) #f]
        [else (symbol<? (ci-pid a) (ci-pid b))]))
(define (pick-first cards) (and (pair? cards) (car (sort cards card<?))))
(define (pick-preferred cards prefs [eligible? (lambda (c) #t)])
  (for/or ([f (in-list prefs)])
    (pick-first (filter (lambda (c) (and (eligible? c) (matches? f c))) cards))))
(define (hand-find g pred) (pick-first (filter pred (gs-hand g))))
(define (hand-remove! g c) (set-gs-hand! g (remove c (gs-hand g) eq?)))
(define (discard! g c) (set-gs-discard! g (cons c (gs-discard g))))

(define (put-on-bench! g c)
  (set-gs-slots! g (append (gs-slots g) (list (slot (list c) (gs-turn g) #f)))))

;; ---- actions ---------------------------------------------------------------------------
(define (do-bench g f)
  (define c (and (> (bench-space g) 0)
                 (hand-find g (lambda (k) (and (matches? f k) (basic-card? k))))))
  (when c (hand-remove! g c) (put-on-bench! g c)))

(define (do-poffin g prefs limit)
  (define pf (and (> (bench-space g) 0) (hand-find g (lambda (k) (eq? (ci-name k) 'buddy_buddy_poffin)))))
  (when pf
    (hand-remove! g pf) (discard! g pf)
    (let loop ([ps prefs] [remaining (min limit (bench-space g))])
      (unless (or (null? ps) (<= remaining 0))
        (define found (pick-first (filter (lambda (k) (and (poffin-eligible? k) (matches? (car ps) k))) (gs-deck g))))
        (cond
          [found (set-gs-deck! g (remove found (gs-deck g) eq?))
                 (put-on-bench! g found)
                 (loop ps (sub1 remaining))]
          [else (loop (cdr ps) remaining)])))
    (set-gs-deck! g (shuffle-list (gs-deck g)))))

(define (search-to-hand! g prefs eligible?)
  (define found (pick-preferred (gs-deck g) prefs eligible?))
  (when found
    ;; The found card is revealed before it enters hand. The quiet opponent
    ;; has no actions or state that respond to that reveal.
    (set-gs-deck! g (remove found (gs-deck g) eq?))
    (set-gs-hand! g (cons found (gs-hand g))))
  (set-gs-deck! g (shuffle-list (gs-deck g))))

(define (do-pad g prefs)
  (define pd (hand-find g (lambda (k) (eq? (ci-name k) 'poke_pad))))
  (when pd
    (hand-remove! g pd) (discard! g pd)
    (search-to-hand! g prefs pad-eligible?)))

(define (do-ultra-ball g discard-prefs search-prefs)
  (define ball (hand-find g (lambda (c) (eq? (ci-name c) 'ultra_ball))))
  (when (and ball (pair? (gs-deck g)))
    ;; Commit only once two other cards have been chosen from the hand.
    ;; Neither choice depends on the content of the deck or the Prizes.
    (define remaining (remove ball (gs-hand g) eq?))
    (define first (pick-preferred remaining discard-prefs))
    (define second (and first (pick-preferred (remove first remaining eq?) discard-prefs)))
    (when second
      (for ([c (in-list (list ball first second))])
        (hand-remove! g c)
        (discard! g c))
      (search-to-hand! g search-prefs (lambda (c) (eq? 'pokemon (card-category (card-of c))))))))

(define (do-lillie g seat)
  (define l (hand-find g (lambda (k) (eq? (ci-name k) 'lillies_determination))))
  (when (and l (not (gs-supp g)) (not (and (eq? seat 'first) (= (gs-turn g) 1))))
    (hand-remove! g l) (discard! g l)
    (set-gs-supp! g #t)
    (set-gs-deck! g (shuffle-list (append (gs-hand g) (gs-deck g))))
    (set-gs-hand! g '())
    (draw! g (if (= PRIZES 6) 8 6))))

;; Evolve: the named card from hand onto a Pokémon in play that is its previous
;; stage, that did not enter play or evolve this turn; never on a player's first turn.
(define (do-evolve g f)
  (unless (= (gs-turn g) 1)
    (define c (hand-find g (lambda (k) (and (matches? f k) (memq (card-stage (card-of k)) '(stage1 stage2))))))
    (when c
      ;; an unknown or non-Pokémon predecessor is an error, not "never evolves"
      (case (evolution-status (card-of c))
        [(unresolved) (pdl-fail "coverage error: the evolution predecessor of ~a is unresolved in the catalog; the simulator will not treat it as absent" (card-name (card-of c)))]
        [(trainer) (pdl-fail "~a evolves from a Trainer (a Fossil-style line); playing a Fossil as a Pokémon is not modeled" (card-name (card-of c)))]
        [else (void)])
      (define prev (card-evolves-from (card-of c)))
      (define s (for/first ([s (in-list (gs-slots g))]
                            #:when (and (eq? (ci-name (slot-top s)) prev)
                                        (< (slot-changed s) (gs-turn g))))
                  s))
      (when s
        (hand-remove! g c)
        (set-slot-stack! s (cons c (slot-stack s)))
        (set-slot-changed! s (gs-turn g))))))

;; Recon Directive: once per turn for each Drakloak in play. Look at the top two
;; cards, take one into hand by the declared priority (first matching filter;
;; ties and no-match go to the top card), put the other on the bottom.
(define (do-recon g prefs [checkpoint void])
  (for ([s (in-list (gs-slots g))])
    (when (and (eq? (ci-name (slot-top s)) 'drakloak) (not (slot-recon s))
               (pair? (gs-deck g)))
      (set-slot-recon! s #t)
      (define two (let ([d (gs-deck g)]) (if (pair? (cdr d)) (list (car d) (cadr d)) (list (car d)))))
      (define (prio k) (or (for/first ([f (in-list prefs)] [i (in-naturals)] #:when (matches? f k)) i) 999))
      (define chosen (if (and (pair? (cdr two)) (< (prio (cadr two)) (prio (car two)))) (cadr two) (car two)))
      (define other (for/first ([k (in-list two)] #:unless (eq? k chosen)) k))
      (set-gs-deck! g (append (list-tail (gs-deck g) (length two)) (if other (list other) '())))
      (set-gs-hand! g (cons chosen (gs-hand g)))
      (checkpoint))))                     ; each Drakloak's ability is its own observable step

(define (do-action g act seat [checkpoint void])
  (case (car act)
    [(bench_from_hand) (do-bench g (cadr act))]
    [(poffin) (do-poffin g (cadr act) (caddr act))]
    [(pad) (do-pad g (cadr act))]
    [(ultra_ball) (do-ultra-ball g (cadr act) (caddr act))]
    [(lillie) (do-lillie g seat)]
    [(evolve) (do-evolve g (cadr act))]
    [(recon) (do-recon g (cadr act) checkpoint)]))

(define (exec! ns g seat [checkpoint void])
  (for ([n (in-list ns)])
    (case (car n)
      [(phase) (void)]
      [(try) (do-action g (cadr n) seat checkpoint) (checkpoint)]
      [(if) (when (cond-eval (cadr n) g) (exec! (caddr n) g seat checkpoint))])))

;; ---- one trial -------------------------------------------------------------------------
;; deck-cards: list of card instances. order: #f (shuffle) or an explicit list of
;; instances in "shuffled" order (first 7 = hand, next 6 = prizes, rest = deck top-first).
(define (make-gs deck-cards setup order)
  (define basic-idx? basic-card?)
  (define shuffled
    (or order
        (let loop ([cards deck-cards])
          (define s (shuffle-list cards))
          (if (ormap basic-idx? (take s 7)) s (loop cards)))))
  (define hand (take shuffled 7))
  (define prizes (take (drop shuffled 7) PRIZES))
  (define deck (drop shuffled (+ 7 PRIZES)))
  (define prefs (car setup))
  (define otherwise (cadr setup))
  (define active
    (or (for/or ([f (in-list prefs)])
          (pick-first (filter (lambda (k) (and (basic-card? k) (matches? f k))) hand)))
        (and (eq? otherwise 'first_basic)
             (pick-first (filter basic-card? hand)))))
  (unless active (pdl-fail "setup: the kept hand has no Basic the pilot's `active(...)` accepts"))
  (gs deck (remove active hand eq?) '() (list (slot (list active) 0 #f)) #f 0 prizes))

;; event-per-turn: vector of booleans for turns 1..horizon
(define (run-one-trial deck-cards cp ev seat horizon #:order [order #f])
  (define-values (r g) (run-trial deck-cards cp ev seat horizon #:order order))
  r)

;; like run-one-trial, but also returns the final game state (for fixtures)
(define (run-trial deck-cards cp ev seat horizon #:order [order #f])
  (define-values (end ever g) (run-trial/ever deck-cards cp ev seat horizon #:order order))
  (values end g))

;; -> (values end-of-turn-vector ever-reached-vector final-state), each vector of booleans per own turn
(define (run-trial/ever deck-cards cp ev seat horizon #:order [order #f])
  (parameterize ([pred-cache (make-hash)])
    (define g (make-gs deck-cards (compiled-pilot-setup cp) order))
    (define seen #f)
    (define (checkpoint) (when (and (not seen) (cond-eval ev g)) (set! seen #t)))
    (checkpoint)                                     ; the setup position counts
    (define ends (make-vector horizon #f))
    (define evers (make-vector horizon #f))
    (for ([k (in-range 1 (add1 horizon))])
      (set-gs-turn! g k)
      (set-gs-supp! g #f)
      (for ([s (in-list (gs-slots g))]) (set-slot-recon! s #f))
      (draw! g 1)
      (checkpoint)
      (define ns (hash-ref (compiled-pilot-nodes-by-turn cp) k
                           (lambda () (pdl-fail "pilot ~a has no turn(~a, ...) program" (compiled-pilot-name cp) k))))
      (exec! ns g seat checkpoint)
      (vector-set! ends (sub1 k) (cond-eval ev g))
      (checkpoint)
      (vector-set! evers (sub1 k) seen))
    (values ends evers g)))

(define (gs-top-names g n) (map ci-name (take (gs-deck g) (min n (length (gs-deck g))))))

(define (instances-of deck)
  (define n 0)
  (for*/list ([e (in-list (deck-printing-entries deck))]
              [i (in-range (cdr e))])
    (set! n (add1 n))
    (ci (card-name-id (card-or-fail (car e))) n (car e))))

;; ---- many trials -----------------------------------------------------------------------
;; Returns simres; trial seeds are derived from (seed, trial index), so a given
;; (seed, trial) deals identically for any pilot (paired comparisons).
(define (trial-seed seed i) (modulo (+ (* seed 1000003) (* i 7919) 12345) 2147483647))

(define (simulate-trials deck scen-seat horizon cp event-cond trials seed)
  (define cards (instances-of deck))
  (define counts (make-vector horizon 0))
  (define ever-counts (make-vector horizon 0))
  (define-values (ends evers)
    (for/lists (es vs) ([i (in-range trials)])
      (parameterize ([current-pseudo-random-generator (make-pseudo-random-generator)])
        (random-seed (trial-seed seed i))
        (define-values (e v g) (run-trial/ever cards cp event-cond scen-seat horizon))
        (for ([b (in-vector e)] [k (in-naturals)]) (when b (vector-set! counts k (add1 (vector-ref counts k)))))
        (for ([b (in-vector v)] [k (in-naturals)]) (when b (vector-set! ever-counts k (add1 (vector-ref ever-counts k)))))
        (values e v))))
  (simres trials horizon counts ever-counts (list->vector ends) (list->vector evers) seed))

;; ---- statistics --------------------------------------------------------------------------
(define (wilson-interval k n [z 1.96])
  (define p (/ k n))
  (define denom (+ 1 (/ (* z z) n)))
  (define center (/ (+ p (/ (* z z) (* 2 n))) denom))
  (define half (/ (* z (sqrt (+ (/ (* p (- 1 p)) n) (/ (* z z) (* 4 n n))))) denom))
  (values (exact->inexact p) (- center half) (+ center half)))

;; ---- uncertainty of the paired gain ------------------------------------------------------------------
;; Over matched trials let b = trials where only A succeeded, c = trials where only B did, n = trials.
;; The point estimate is the raw paired gain (b - c) / n. For n >= 2 the interval for E[A - B] is
;;     [ Lb - Uc , Ub - Lc ]
;; where [Lb, Ub] and [Lc, Uc] are exact two-sided 97.5% Clopper-Pearson intervals for b/n and c/n
;; (1.25% in each tail; an all-failure count has lower bound 0 and an all-success count upper bound 1).
;; Why this covers at least 95%, pointwise, for a fixed checkpoint when the trial pairs are independent:
;; b ~ Binomial(n, p+) and c ~ Binomial(n, p-) (p+ = P(only A), p- = P(only B)), and E[A - B] = p+ - p-.
;; Each Clopper-Pearson interval contains its true probability with probability at least 97.5%, so each
;; misses with probability at most 2.5%. If p+ is in [Lb, Ub] and p- is in [Lc, Uc] then
;; p+ - p- is in [Lb - Uc, Ub - Lc]. By the union bound the chance that EITHER marginal misses is at most
;; 2.5% + 2.5% = 5%, so the difference interval covers with probability at least 95%. b and c are
;; negatively dependent (they share n trials), and the union bound does not need independence.
;; A single trial gives no usable uncertainty, so n = 1 is reported as unavailable.
(define (log-gamma x)      ; Lanczos approximation, |error| < 1e-13 for x > 0
  (define g 7)
  (define cs '(0.99999999999980993 676.5203681218851 -1259.1392167224028 771.32342877765313
               -176.61502916214059 12.507343278686905 -0.13857109526572012
               9.9843695780195716e-6 1.5056327351493116e-7))
  (define x* (- x 1.0))
  (define a (for/fold ([a (car cs)]) ([c (in-list (cdr cs))] [i (in-naturals 1)]) (+ a (/ c (+ x* i)))))
  (define tt (+ x* g 0.5))
  (+ (* 0.5 (log (* 2 3.141592653589793))) (* (+ x* 0.5) (log tt)) (- tt) (log a)))

;; regularized incomplete beta I_x(a, b), by Lentz's continued fraction
(define (betai a b x)
  (cond
    [(<= x 0.0) 0.0]
    [(>= x 1.0) 1.0]
    [else
     (define (cf a b x)
       (define tiny 1e-300)
       (let loop ([m 1] [c 1.0] [d (let ([d (- 1.0 (/ (* (+ a b) x) (+ a 1.0)))]) (/ 1.0 (if (< (abs d) tiny) tiny d)))] [h #f])
         (define h0 (or h d))
         (define m2 (* 2 m))
         (define aa1 (/ (* m (- b m) x) (* (+ a m2 -1.0) (+ a m2))))
         (define d1 (let ([v (+ 1.0 (* aa1 d))]) (/ 1.0 (if (< (abs v) tiny) tiny v))))
         (define c1 (let ([v (+ 1.0 (/ aa1 c))]) (if (< (abs v) tiny) tiny v)))
         (define h1 (* h0 d1 c1))
         (define aa2 (/ (* (- (+ a m)) (+ a b m) x) (* (+ a m2) (+ a m2 1.0))))
         (define d2 (let ([v (+ 1.0 (* aa2 d1))]) (/ 1.0 (if (< (abs v) tiny) tiny v))))
         (define c2 (let ([v (+ 1.0 (/ aa2 c1))]) (if (< (abs v) tiny) tiny v)))
         (define del (* d2 c2))
         (define h2 (* h1 del))
         (if (or (< (abs (- del 1.0)) 1e-15) (> m 5000)) h2 (loop (add1 m) c2 d2 h2))))
     (define bt (exp (+ (- (log-gamma (+ a b)) (log-gamma a) (log-gamma b)) (* a (log x)) (* b (log (- 1.0 x))))))
     (if (< x (/ (+ a 1.0) (+ a b 2.0)))
         (/ (* bt (cf a b x)) a)
         (- 1.0 (/ (* bt (cf b a (- 1.0 x))) b)))]))

;; the p in [0,1] with I_p(a, b) = target (bisection; I is increasing in p)
(define (beta-quantile target a b)
  (let loop ([lo 0.0] [hi 1.0] [i 0])
    (define mid (/ (+ lo hi) 2.0))
    (cond [(or (> i 200) (< (- hi lo) 1e-15)) mid]
          [(< (betai a b mid) target) (loop mid hi (add1 i))]
          [else (loop lo mid (add1 i))])))

;; exact two-sided 97.5% Clopper-Pearson interval for k successes in n trials (1.25% per tail).
;; Widened by 1e-12 to keep the bounds conservative against floating-point error.
(define (clopper-pearson k n)
  (define tail 1/80)
  (define lo (if (zero? k) 0.0 (beta-quantile tail (exact->inexact k) (exact->inexact (+ (- n k) 1)))))
  (define hi (if (= k n) 1.0 (beta-quantile (- 1 tail) (exact->inexact (add1 k)) (exact->inexact (- n k)))))
  (values (if (zero? k) 0.0 (max 0.0 (- lo 1e-12))) (if (= k n) 1.0 (min 1.0 (+ hi 1e-12)))))

;; -> (values raw-gain half-width method lo hi); method is 'clopper-pearson or 'unavailable (n = 1).
;; kind: 'end (event at the end of turn k) or 'ever (held at some observed moment by turn k).
(define (paired-interval ra rb turn-index [z #f] #:kind [kind 'end])
  (define n (simres-n ra))
  (define va (if (eq? kind 'ever) (simres-ever-trials ra) (simres-trials ra)))
  (define vb (if (eq? kind 'ever) (simres-ever-trials rb) (simres-trials rb)))
  (define ds (for/list ([a (in-vector va)] [b (in-vector vb)])
               (- (if (vector-ref a turn-index) 1 0) (if (vector-ref b turn-index) 1 0))))
  (define b (count (lambda (d) (= d 1)) ds))
  (define c (count (lambda (d) (= d -1)) ds))
  (define gain (exact->inexact (/ (- b c) n)))
  (cond
    [(< n 2) (values gain #f 'unavailable #f #f)]
    [else
     (define-values (lb ub) (clopper-pearson b n))
     (define-values (lc uc) (clopper-pearson c n))
     (define lo (max -1.0 (- lb uc)))
     (define hi (min 1.0 (- ub lc)))
     (values gain (/ (- hi lo) 2.0) 'clopper-pearson lo hi)]))
