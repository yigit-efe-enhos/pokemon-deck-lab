#lang racket/base
;; Exact opening-turn engine.
;;
;; Cards are grouped into classes that every predicate, selector and tie-break
;; in the pilot, the enabled effects and the query treat identically. State is a
;; vector of class counts: hand, bench, known-deck (kd), unresolved pool, resolved
;; prizes (prz), plus Active class and the Supporter flag.
;;
;; Hidden prizes are resolved lazily. "pool" cards are an exchangeable mix of
;; deck and prizes (Prem of them are prizes). Drawing the top card is uniform
;; over deck cards: kd_c/D from known-deck cards, or (M-Prem)/D * pool_c/M from
;; the pool. A search resolves the prize counts of only the classes it can
;; choose among (multivariate hypergeometric), so the pilot's earlier decisions
;; never depend on hidden information. Distributions are weighted sets of
;; states with exact rational weights; identical states merge.
(require racket/list racket/string
         "errors.rkt" "catalog.rkt" "deck.rkt" "parse.rkt" "expr.rkt" "prob.rkt" "pilot.rkt")
(provide (struct-out rules) (struct-out scenario) (struct-out xres)
         default-rules run-exact)

(struct rules (hand prizes lillie-draw bench-max))
(define default-rules
  (rules 7 6 (lambda (prizes-remaining) (if (= prizes-remaining 6) 8 6)) 5))

;; seat: 'first | 'second;  horizon: own-turn count;  effects: list of action kinds
(struct scenario (name seat horizon effects))

;; routes: list of (label . exact weight) in first-appearance order, or #f
(struct xres (prob routes early-exit? states classes class-sizes ms))

(define poffin-elig '(and basic (hp_at_most 70)))

(define (name-filter? f) (and (symbol? f) (lookup-name f) #t))
(define poffin-eligible-filter (cmp 'and (list 'basic (cmp 'hp_at_most '(70)))))
(define pad-eligible-filter (cmp 'and (list 'pokemon (cmp 'not '(rulebox)))))

(define (run-exact deck scen cp event-term #:rules [rl default-rules])
  (define t0 (current-inexact-milliseconds))
  (define N (deck-size deck))
  (define HAND (rules-hand rl))
  (define PRIZES (rules-prizes rl))
  (define BENCH-MAX (rules-bench-max rl))
  (unless (= 1 (scenario-horizon scen))
    (pdl-fail "the exact engine supports through(own_turn(1)); for later turns use simulate(...), which is a labeled estimate"))
  (define nodes (hash-ref (compiled-pilot-nodes-by-turn cp) 1
                          (lambda () (pdl-fail "pilot ~a has no turn(1, ...) program" (compiled-pilot-name cp)))))
  (define actions (compiled-pilot-actions cp))
  (for ([a (in-list actions)])
    (unless (memq a (scenario-effects scen))
      (pdl-fail "pilot ~a uses action `~a`, which scenario ~a does not enable (enabled: ~a)"
                (compiled-pilot-name cp) a (scenario-name scen)
                (string-join (map symbol->string (scenario-effects scen)) ", "))))
  (define ev (norm-cond event-term))
  ;; ---- atoms and classes ----------------------------------------------------
  (define atoms '())
  (define (atom-idx f)
    (or (for/first ([a (in-list atoms)] [i (in-naturals)] #:when (equal? a f)) i)
        (begin (set! atoms (append atoms (list f))) (sub1 (length atoms)))))
  (define (collect-nodes ns)
    (for ([n (in-list ns)])
      (case (car n)
        [(try) (define a (cadr n))
               (case (car a)
                 [(bench_from_hand) (atom-idx (cadr a))]
                 [(poffin) (for-each atom-idx (cadr a))
                           (unless (andmap name-filter? (cadr a)) (atom-idx poffin-eligible-filter))
                           (atom-idx 'buddy_buddy_poffin)]
                 [(pad) (for-each atom-idx (cadr a))
                        (unless (andmap name-filter? (cadr a)) (atom-idx pad-eligible-filter))
                        (atom-idx 'poke_pad)]
                 [(lillie) (atom-idx 'lillies_determination)]
                 [else (pdl-fail "the exact engine does not implement `~a` (it needs evolution timing and deck order); use simulate(...), which gives a labeled estimate" (car a))])]
        [(if) (for-each atom-idx (cond-atoms (cadr n))) (collect-nodes (caddr n))]
        [else (void)])))
  (atom-idx 'basic)
  (for-each atom-idx (car (compiled-pilot-setup cp)))
  (collect-nodes nodes)
  (for-each atom-idx (cond-atoms ev))
  ;; Tie-break rule (documented): when a selector's filter can match several card
  ;; names, the alphabetically first canonical name wins. For that to be exact, every
  ;; name such a selector could choose among must be its own class, so add a name atom
  ;; for each. Plain-name selectors need nothing; `first_basic` selects among `basic`.
  (define (selector-filters ns)
    (append-map
     (lambda (n)
       (case (car n)
         [(try) (define a (cadr n))
                (case (car a)
                  [(bench_from_hand) (list (cadr a))]
                  [(poffin pad) (cadr a)]
                  [else '()])]
         [(if) (selector-filters (caddr n))]
         [else '()]))
     ns))
  (define (refine-names! fs)
    (for ([f (in-list fs)] #:unless (name-filter? f))
      (define p (filter->pred f))
      (for ([e (in-list (deck-printing-entries deck))])
        (define c (card-or-fail (car e)))
        (when (p c) (atom-idx (card-name-id c))))))
  (refine-names! (selector-filters nodes))        ; needed while playing
  (define n-play (length atoms))
  ;; Only the choice of Active at setup also needs them; afterwards those names are
  ;; merged again (coarse classes), which keeps the play-phase state space small.
  (refine-names! (append (car (compiled-pilot-setup cp))
                         (if (eq? (cadr (compiled-pilot-setup cp)) 'first_basic) '(basic) '())))
  (define preds (map filter->pred atoms))
  (define (class-key e)   ; alphabetical by the class's least canonical name, then printing id
    (define pids (sort (cddr e) symbol<?))
    (define names (sort (map (lambda (p) (card-name-id (card-or-fail p))) pids) symbol<?))
    (string-append (symbol->string (car names)) " " (symbol->string (car pids))))
  ;; group printings by the truth of the first n atoms; entries: (sig size . printing-ids)
  (define (group n)
    (define h (make-hash))
    (for ([e (in-list (deck-printing-entries deck))])
      (define c (card-or-fail (car e)))
      (define sig (for/list ([p (in-list preds)] [i (in-range n)]) (and (p c) #t)))
      (hash-update! h sig (lambda (v) (cons (+ (car v) (cdr e)) (cons (car e) (cdr v)))) (cons 0 '())))
    (sort (hash->list h) string<? #:key class-key))
  (define fine-list (group (length atoms)))
  (define cls-list (group n-play))
  ;; cls-list entries: (sig size . names)
  (define K (length cls-list))
  (define sizes (for/vector ([e cls-list]) (cadr e)))
  (define sigs (for/vector ([e cls-list]) (list->vector (car e))))
  (define class-names (for/list ([e cls-list]) (sort (cddr e) symbol<?)))
  (define (memb c ai) (vector-ref (vector-ref sigs c) ai))
  (define (classes-matching f)
    (define ai (atom-idx f))
    (for/list ([c (in-range K)] #:when (memb c ai)) c))
  ;; fine classes, used only to enumerate the opening hand and choose the Active
  (define fK (length fine-list))
  (define fsizes (for/vector ([e fine-list]) (cadr e)))
  (define fsigs (for/vector ([e fine-list]) (list->vector (car e))))
  (define (fmemb c ai) (vector-ref (vector-ref fsigs c) ai))
  (define (fclasses-matching f)
    (define ai (atom-idx f))
    (for/list ([c (in-range fK)] #:when (fmemb c ai)) c))
  (define coarse-index
    (for/hash ([e cls-list] [i (in-naturals)]) (values (car e) i)))
  (define (coarse-of fc)    ; fine class index -> coarse class index
    (hash-ref coarse-index (take (vector->list (vector-ref fsigs fc)) n-play)))
  (define basic-idx (atom-idx 'basic))
  (define (classes-of name) (classes-matching name))
  (define (first-in-hand st cs) (for/first ([c (in-list cs)] #:when (> (H st c) 0)) c))
  ;; ---- state layout ---------------------------------------------------------
  (define (H st c) (vector-ref st c))
  (define (B st c) (vector-ref st (+ K c)))
  (define (KD st c) (vector-ref st (+ (* 2 K) c)))
  (define (PL st c) (vector-ref st (+ (* 3 K) c)))
  (define (PZ st c) (vector-ref st (+ (* 4 K) c)))
  (define ACTIVE (* 5 K))
  (define SUPP (+ (* 5 K) 1))
  (define (ioff zone c) (+ (* zone K) c))
  (define (upd st . pairs)
    (define v (vector-copy* st))
    (let loop ([p pairs])
      (unless (null? p)
        (vector-set! v (car p) (+ (vector-ref v (car p)) (cadr p)))
        (loop (cddr p))))
    v)
  (define (set-at st i x) (let ([v (vector-copy* st)]) (vector-set! v i x) v))
  (define (sum-zone st zone) (for/sum ([c (in-range K)]) (vector-ref st (ioff zone c))))
  (define (bench-count st) (sum-zone st 1))
  (define (bench-space st) (- BENCH-MAX (bench-count st)))
  (define (prem st) (- PRIZES (sum-zone st 4)))
  ;; ---- conditions (observed information only) -------------------------------
  (define (cond-eval c st)
    (case (car c)
      [(true) #t]
      [(in-play) (for/or ([k (in-list (classes-matching (cadr c)))])
                   (or (> (B st k) 0) (= (vector-ref st ACTIVE) k)))]
      [(in-hand) (for/or ([k (in-list (classes-matching (cadr c)))]) (> (H st k) 0))]
      [(not) (not (cond-eval (cadr c) st))]
      [(and) (andmap (lambda (x) (cond-eval x st)) (cdr c))]
      [(or) (ormap (lambda (x) (cond-eval x st)) (cdr c))]))
  (define (monotone? c)
    (case (car c)
      [(in-play) #t]
      [(and or) (andmap monotone? (cdr c))]
      [else #f]))
  (define early-exit? (monotone? ev))
  ;; ---- distributions --------------------------------------------------------
  (define explored 0)
  (define (dist-add! h st w) (hash-update! h st (lambda (x) (+ x w)) 0))
  (define (note! h) (set! explored (+ explored (hash-count h))) h)
  (define (draw-dist dist)
    (define out (make-hash))
    (for ([(st w) (in-hash dist)])
      (define kdsum (sum-zone st 2))
      (define M (sum-zone st 3))
      (define pr (prem st))
      (define D (+ kdsum (- M pr)))
      (cond
        [(<= D 0) (dist-add! out st w)]
        [else
         (for ([c (in-range K)])
           (define kd (KD st c))
           (when (> kd 0)
             (dist-add! out (upd st c 1 (ioff 2 c) -1) (* w (/ kd D))))
           (define pl (PL st c))
           (when (and (> pl 0) (> (- M pr) 0))
             (dist-add! out (upd st c 1 (ioff 3 c) -1) (* w (/ (- M pr) D) (/ pl M)))))]))
    (note! out))
  ;; resolve prize counts of the candidate classes; returns list of (state . weight)
  (define (resolve-state st cand)
    (define cs (filter (lambda (c) (> (PL st c) 0)) cand))
    (cond
      [(null? cs) (list (cons st 1))]
      [else
       (define M (sum-zone st 3))
       (define pr (prem st))
       (define cand-pool (for/sum ([c cs]) (PL st c)))
       (define denom (choose M pr))
       (define results '())
       (let loop ([rest cs] [chosen '()] [used 0] [wnum 1])
         (cond
           [(null? rest)
            (define rem (- pr used))
            (define w (/ (* wnum (choose (- M cand-pool) rem)) denom))
            (when (> w 0)
              (define st2
                (for/fold ([s st]) ([c cs] [p (reverse chosen)])
                  (upd s (ioff 4 c) p (ioff 2 c) (- (PL st c) p) (ioff 3 c) (- (PL st c)))))
              (set! results (cons (cons st2 w) results)))]
           [else
            (define c (car rest))
            (for ([p (in-range 0 (add1 (min (PL st c) (- pr used))))])
              (loop (cdr rest) (cons p chosen) (+ used p) (* wnum (choose (PL st c) p))))]))
       results]))
  (define (merge-into! out other) (for ([(st w) (in-hash other)]) (dist-add! out st w)) out)
  ;; ---- actions --------------------------------------------------------------
  (define (first-with-hand st cs) (for/first ([c (in-list cs)] #:when (> (H st c) 0)) c))
  (define (apply-bench f dist)
    ;; only Basic Pokémon go to the Bench from hand (a Stage 1 must evolve onto one)
    (define cs (filter (lambda (c) (memb c basic-idx)) (classes-matching f)))
    (define out (make-hash))
    (for ([(st w) (in-hash dist)])
      (define c (and (> (bench-space st) 0) (first-with-hand st cs)))
      (dist-add! out (if c (upd st (ioff 0 c) -1 (ioff 1 c) 1) st) w))
    (note! out))
  ;; A class is eligible when every card name in it is. When a prefer filter is
  ;; not a plain card name the eligibility predicate was added as an atom, so
  ;; classes are uniform; for plain names the class is that single name.
  (define (class-eligible? c pred)
    (for/and ([pid (in-list (list-ref class-names c))]) (pred (card-or-fail pid))))
  (define (candidates prefs elig-filter)
    (define pred (filter->pred elig-filter))
    (remove-duplicates
     (append-map (lambda (f) (filter (lambda (c) (class-eligible? c pred)) (classes-matching f))) prefs)))
  (define (apply-poffin prefs limit dist)
    (define pcs (classes-of 'buddy_buddy_poffin))
    (define cand (candidates prefs poffin-eligible-filter))
    (define out (make-hash))
    (for ([(st w) (in-hash dist)])
      (cond
        [(and (first-in-hand st pcs) (> (bench-space st) 0))
         (define pc (first-in-hand st pcs))
         (define st1 (upd st (ioff 0 pc) -1))
         (for ([r (in-list (resolve-state st1 cand))])
           (define st2
             (let loop ([cs cand] [s (car r)] [remaining (min limit (bench-space (car r)))])
               (cond [(or (null? cs) (<= remaining 0)) s]
                     [else (define n (min (KD s (car cs)) remaining))
                           (loop (cdr cs)
                                 (if (> n 0) (upd s (ioff 2 (car cs)) (- n) (ioff 1 (car cs)) n) s)
                                 (- remaining n))])))
           (dist-add! out st2 (* w (cdr r))))]
        [else (dist-add! out st w)]))
    (note! out))
  (define (apply-pad prefs dist)
    (define pcs (classes-of 'poke_pad))
    (define cand (candidates prefs pad-eligible-filter))
    (define out (make-hash))
    (for ([(st w) (in-hash dist)])
      (cond
        [(first-in-hand st pcs)
         (define pc (first-in-hand st pcs))
         (define st1 (upd st (ioff 0 pc) -1))
         (for ([r (in-list (resolve-state st1 cand))])
           (define s (car r))
           (define pick (for/first ([c (in-list cand)] #:when (> (KD s c) 0)) c))
           (dist-add! out (if pick (upd s (ioff 2 pick) -1 (ioff 0 pick) 1) s) (* w (cdr r))))]
        [else (dist-add! out st w)]))
    (note! out))
  (define (apply-lillie dist)
    (define lcs (classes-of 'lillies_determination))
    (define legal-seat? (not (eq? (scenario-seat scen) 'first)))   ; first player: no Supporter on turn 1
    (define can (make-hash))
    (define out (make-hash))
    (for ([(st w) (in-hash dist)])
      (cond
        [(and legal-seat? (first-in-hand st lcs) (= (vector-ref st SUPP) 0))
         (define lc (first-in-hand st lcs))
         (define st1 (upd (set-at st SUPP 1) (ioff 0 lc) -1))
         ;; shuffle the remaining hand into the deck
         (define st2
           (for/fold ([s st1]) ([c (in-range K)])
             (define n (H s c))
             (if (> n 0) (upd s (ioff 0 c) (- n) (ioff 2 c) n) s)))
         (dist-add! can st2 w)]
        [else (dist-add! out st w)]))
    (define n-draw ((rules-lillie-draw rl) PRIZES))
    (define drawn (for/fold ([d can]) ([i (in-range n-draw)]) (draw-dist d)))
    (merge-into! out drawn)
    (note! out))
  (define (apply-action act dist)
    (case (car act)
      [(bench_from_hand) (apply-bench (cadr act) dist)]
      [(poffin) (apply-poffin (cadr act) (caddr act) dist)]
      [(pad) (apply-pad (cadr act) dist)]
      [(lillie) (apply-lillie dist)]))
  ;; ---- routes ---------------------------------------------------------------
  (define route-order '())
  (define route-weight (make-hash))
  (define (route-add! label w)
    (unless (hash-has-key? route-weight label) (set! route-order (append route-order (list label))))
    (hash-update! route-weight label (lambda (x) (+ x w)) 0))
  (define (extract-success dist label)
    (cond
      [early-exit?
       (define out (make-hash))
       (for ([(st w) (in-hash dist)])
         (if (cond-eval ev st) (route-add! label w) (hash-set! out st w)))
       out]
      [else dist]))
  ;; ---- execute the pilot ------------------------------------------------------
  (define (exec ns dist phase)
    (let loop ([ns ns] [d dist] [ph phase])
      (cond
        [(null? ns) d]
        [else
         (define n (car ns))
         (case (car n)
           [(phase) (loop (cdr ns) d (cadr n))]
           [(try)
            (define act (cadr n))
            (define d2 (apply-action act d))
            (define kind (case (car act) [(bench_from_hand) 'bench] [else (car act)]))
            (define d3 (extract-success d2 (format "~a/~a" ph kind)))
            (loop (cdr ns) d3 ph)]
           [(if)
            (define yes (make-hash)) (define no (make-hash))
            (for ([(st w) (in-hash d)])
              (hash-set! (if (cond-eval (cadr n) st) yes no) st w))
            (define inner (exec (caddr n) yes ph))
            (loop (cdr ns) (merge-into! no inner) ph)])])))
  ;; ---- initial hands (kept seven), setup, prizes -----------------------------------
  (define keep-weight 0)
  (define hands '())  ; list of (x-vector . numerator)
  (let ([x (make-vector fK 0)])
    (let loop ([i 0] [r HAND] [wnum 1])
      (cond
        [(= i fK)
         (when (= r 0)
           (define has-basic (for/or ([c (in-range fK)]) (and (fmemb c basic-idx) (> (vector-ref x c) 0))))
           (when has-basic
             (set! keep-weight (+ keep-weight wnum))
             (set! hands (cons (cons (vector-copy* x) wnum) hands))))]
        [else
         (define rest-cap (for/sum ([j (in-range (add1 i) fK)]) (vector-ref fsizes j)))
         (for ([k (in-range 0 (add1 (min (vector-ref fsizes i) r)))])
           (when (<= (- r k) rest-cap)
             (vector-set! x i k)
             (loop (add1 i) (- r k) (* wnum (choose (vector-ref fsizes i) k)))
             (vector-set! x i 0)))])))
  (when (zero? keep-weight)
    (pdl-fail "keep condition has probability 0: the deck has no Basic Pokémon, so every opening seven is a mulligan"))
  (define prefer-classes
    (remove-duplicates
     (append-map (lambda (f) (filter (lambda (c) (fmemb c basic-idx)) (fclasses-matching f)))
                 (car (compiled-pilot-setup cp)))))
  (define otherwise (cadr (compiled-pilot-setup cp)))
  (define first-basic-classes (for/list ([c (in-range fK)] #:when (fmemb c basic-idx)) c))
  (define init (make-hash))
  (for ([h (in-list hands)])
    (define x (car h))
    (define active
      (or (for/first ([c (in-list prefer-classes)] #:when (> (vector-ref x c) 0)) c)
          (and (eq? otherwise 'first_basic)
               (for/first ([c (in-list first-basic-classes)] #:when (> (vector-ref x c) 0)) c))))
    (unless active
      (pdl-fail "setup: the kept hand has no Basic the pilot's `active(...)` accepts (add otherwise(first_basic))"))
    (define st (make-vector (+ (* 5 K) 2) 0))
    (for ([fc (in-range fK)])
      (define c (coarse-of fc))
      (vector-set! st c (+ (vector-ref st c) (- (vector-ref x fc) (if (= fc active) 1 0))))
      (vector-set! st (ioff 3 c) (+ (vector-ref st (ioff 3 c)) (- (vector-ref fsizes fc) (vector-ref x fc)))))
    (vector-set! st ACTIVE (coarse-of active))
    (dist-add! init st (/ (cdr h) keep-weight)))
  (note! init)
  ;; setup success, then the turn: draw, then the pilot's statements
  (define d0 (extract-success init "setup/active"))
  (define d1 (draw-dist d0))
  (define d2 (extract-success d1 "draw/none"))   ; a drawn card never changes the board by itself
  (define final (exec nodes d2 'turn))
  (define total
    (cond
      [early-exit? (for/sum ([(l w) (in-hash route-weight)]) w)]
      [else (for/sum ([(st w) (in-hash final)] #:when (cond-eval ev st)) w)]))
  (xres total
        (and early-exit? (for/list ([l route-order]) (cons l (hash-ref route-weight l))))
        early-exit? explored K
        (for/list ([n class-names] [i (in-naturals)]) (cons n (vector-ref sizes i)))
        (- (current-inexact-milliseconds) t0)))

(define (vector-copy* v)
  (define n (vector-length v))
  (define out (make-vector n 0))
  (for ([i (in-range n)]) (vector-set! out i (vector-ref v i)))
  out)
