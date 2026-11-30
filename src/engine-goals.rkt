#lang racket/base
;; REPL glue for pilots, scenarios and opening-turn queries.
(require racket/list racket/string
         "errors.rkt" "catalog.rkt" "deck.rkt" "parse.rkt" "expr.rkt" "prob.rkt"
         "pilot.rkt" "engine.rkt" "sim.rkt" "tools-goals.rkt")
(provide make-engine-state engine-goal? solve-engine-goal est-run-exact est-scenario! est-compile est-scenario+pilot
         est-scenario-list est-pilot-list current-setup-coverage current-turn-report)

(struct est (scenarios pilots procs))
;; The byte range identifies this report's exact CLI output within a conjunction.
(define current-turn-report (make-parameter #f))
(define (report-start) (and (current-turn-report) (file-position (current-output-port))))
(define (record-report! start deck sc event insts cps fields)
  ((current-turn-report)
   event
   (hash-set* fields
              'startByte start 'endByte (file-position (current-output-port))
              'deck (symbol->string (deck-name deck))
              'deckCards (for/list ([e (in-list (deck-printing-entries deck))])
                           (define card (card-or-fail (car e)))
                           (hasheq 'printing (symbol->string (car e))
                                   'id (symbol->string (card-name-id card))
                                   'name (card-name card) 'count (cdr e)))
              'event (term->string event)
              'seat (symbol->string (scenario-seat sc)) 'horizon (scenario-horizon sc)
              'scenario (symbol->string (scenario-name sc))
              'effects (sort (map symbol->string (scenario-effects sc)) string<?)
              'pilots (map term->string insts) 'steps (map render-compiled cps))))
(define current-setup-coverage (make-parameter #f))
(define (make-engine-state) (est (make-hasheq) (make-hasheq) (make-hasheq)))
;; Defined scenarios and pilot definitions, for listing legal alternatives (sorted by name).
(define (est-scenario-list st) (sort (hash-values (est-scenarios st)) symbol<? #:key scenario-name))
(define (est-pilot-list st) (sort (hash-values (est-pilots st)) symbol<? #:key pilot-def-name))

(define (engine-goal? f n)
  (or (eq? f 'procedure) (eq? f 'pilot) (eq? f 'scenario)
      (and (eq? f 'prob) (= n 5)) (and (eq? f 'report) (= n 4))
      (and (eq? f 'simulate) (= n 6)) (and (eq? f 'simulate_compare) (= n 7))))

(define (atom! t what)
  (unless (symbol? t) (pdl-fail "~a must be an atom, got `~a`" what (term->string t)))
  t)

(define (parse-scenario args)
  (when (null? args) (pdl-fail "scenario needs a name"))
  (define name (atom! (car args) "scenario name"))
  (define seat #f) (define horizon #f) (define effects #f)
  (for ([a (in-list (cdr args))])
    (unless (cmp? a) (pdl-fail "scenario ~a: unexpected `~a`" name (term->string a)))
    (define v (cmp-args a))
    (case (cmp-f a)
      [(seat) (unless (and (= 1 (length v)) (memq (car v) '(first second)))
                (pdl-fail "scenario ~a: seat(first) or seat(second)" name))
              (set! seat (car v))]
      [(through) (unless (and (= 1 (length v)) (cmp? (car v)) (eq? (cmp-f (car v)) 'own_turn)
                              (= 1 (length (cmp-args (car v)))) (exact-integer? (car (cmp-args (car v))))
                              (>= (car (cmp-args (car v))) 1))
                   (pdl-fail "scenario ~a: through(own_turn(N)) with N >= 1; a bare turn number is ambiguous and is rejected" name))
                 (set! horizon (car (cmp-args (car v))))]
      [(effects) (for ([e (in-list v)])
                   (unless (memq e action-kinds)
                     (pdl-fail "scenario ~a: unknown effect `~a`; known: ~a" name (term->string e)
                               (string-join (map symbol->string action-kinds) ", "))))
                 (set! effects v)]
      [(opponent) (unless (equal? v '(quiet))
                    (pdl-fail "scenario ~a: only opponent(quiet) is supported (the opponent makes no state-changing play)" name))]
      [(bonus_draws) (unless (equal? v '(0))
                       (pdl-fail "scenario ~a: only bonus_draws(0) is supported" name))]
      [else (pdl-fail "scenario ~a: unknown clause `~a`" name (cmp-f a))]))
  (unless seat (pdl-fail "scenario ~a needs seat(first) or seat(second)" name))
  (unless horizon (pdl-fail "scenario ~a needs through(own_turn(N))" name))
  (unless effects (pdl-fail "scenario ~a needs effects(...) listing the enabled actions" name))
  (scenario name seat horizon effects))

(define (seat-words s) (if (eq? s 'first) "going first (on the play)" "going second (on the draw)"))

(define (pct q) (format-percent q))

(define (print-report deck sc cp inst event res)
  (printf "Question: P(~a) by the end of own turn ~a, ~a\n" (term->string event) (scenario-horizon sc) (seat-words (scenario-seat sc)))
  (printf "Hand: kept seven (reshuffle until the seven holds a Basic Pokémon); opponent mulligan bonus draws: 0; deck ~a, ~a cards, six hidden prizes\n"
          (deck-name deck) (deck-size deck))
  (printf "Opponent: quiet (no state-changing play, no restriction on you)\n")
  (printf "Scenario ~a: enabled actions: ~a\n" (scenario-name sc) (string-join (map symbol->string (scenario-effects sc)) ", "))
  (printf "Pilot ~a (expanded; it reads only the hand and the board):\n" (term->string inst))
  (for ([l (in-list (render-compiled cp))])
    (printf "    ~a\n" l))
  ;; effects excluded from this experiment
  (define enabled-cards
    (append (if (memq 'poffin (scenario-effects sc)) '(buddy_buddy_poffin) '())
            (if (memq 'pad (scenario-effects sc)) '(poke_pad) '())
            (if (memq 'lillie (scenario-effects sc)) '(lillies_determination) '())))
  (define (card-list pred)
    (string-join
     (for/list ([e (in-list (deck-name-entries deck))]
                #:when (let ([c (lookup-name (car e))]) (and (not (memq (car e) enabled-cards)) (pred c))))
       (format "~a x~a" (card-name (lookup-name (car e))) (cdr e)))
     ", "))
  (define matter-tags (if (> (scenario-horizon sc) 1)
                          '(search draw hand-shuffle-draw bench-trigger-search ability-recon-directive ability-draw)
                          '(search draw hand-shuffle-draw bench-trigger-search)))
  (define (matters? c) (ormap (lambda (t) (memq t matter-tags)) (card-tags c)))
  (define relevant (card-list matters?))
  (define others (card-list (lambda (c) (and (not (matters? c))
                                             (eq? (card-category c) 'trainer)))))
  (printf "Excluded (counted, drawn, prized and shuffled, but their effects are never played):\n")
  (printf "    effects that could matter: ~a\n" (if (string=? relevant "") "none" relevant))
  (printf "    other unmodeled trainers: ~a\n" (if (string=? others "") "none" others))
  (printf "Result: P = ~a  (~a)\n" (xres-prob res) (pct (xres-prob res)))
  (cond
    [(xres-routes res)
     (printf "Disjoint first-success routes (share of kept games):\n")
     (for ([r (in-list (xres-routes res))])
       (printf "    ~a  ~a\n" (let ([s (car r)]) (string-append s (make-string (max 0 (- 18 (string-length s))) #\space)))
               (pct (cdr r))))
     (printf "    ~a  ~a   (failure ~a)\n" (string-append "total" (make-string 13 #\space))
             (pct (xres-prob res)) (pct (- 1 (xres-prob res))))]
    [else (printf "(end-state event: route attribution applies to monotone in_play goals only)\n")])
  (printf "Engine: ~a classes, ~a states explored, ~a ms\n" (xres-classes res) (xres-states res)
          (inexact->exact (round (xres-ms res)))))

(define (est-scenario+pilot st sc-name inst)
  (define sc (hash-ref (est-scenarios st) sc-name
                       (lambda () (pdl-fail "unknown scenario ~a" sc-name))))
  (values sc (compile-pilot (est-pilots st) (est-procs st) inst)))
(define (est-compile st inst) (compile-pilot (est-pilots st) (est-procs st) inst))
(define (est-scenario! st sc) (hash-set! (est-scenarios st) (scenario-name sc) sc))

;; Look up the named scenario and pilot, compile, and run the exact engine.
(define (est-run-exact st deck sc-name event inst #:rules [rl default-rules])
  (define sc (hash-ref (est-scenarios st) sc-name
                       (lambda () (pdl-fail "unknown scenario ~a; define it with scenario(name, seat(first|second), through(own_turn(1)), effects(...))" sc-name))))
  (define cp (compile-pilot (est-pilots st) (est-procs st) inst))
  (values (run-exact deck sc cp event #:rules rl) cp sc))

(define (check-enabled cp sc)
  (for ([a (in-list (compiled-pilot-actions cp))])
    (unless (memq a (scenario-effects sc))
      (pdl-fail "pilot ~a uses action `~a`, which scenario ~a does not enable (enabled: ~a)"
                (compiled-pilot-name cp) a (scenario-name sc)
                (string-join (map symbol->string (scenario-effects sc)) ", ")))))

(define (pct1 x) (let ([v (/ (round (* 100000.0 x)) 1000.0)]) (format "~a%" (if (zero? v) 0.0 v))))

(define (print-sim-header deck sc event inst cp trials seed)
  (printf "ESTIMATE (seeded simulation on labeled cards; not an exact value)\n")
  (printf "Question: P(~a) for each own turn 1..~a, ~a\n" (term->string event) (scenario-horizon sc) (seat-words (scenario-seat sc)))
  (printf "Deck ~a (~a cards), kept seven, six hidden prizes, opponent quiet (no state-changing play)\n" (deck-name deck) (deck-size deck))
  (printf "Scenario ~a: enabled actions: ~a\n" (scenario-name sc) (string-join (map symbol->string (scenario-effects sc)) ", "))
  (printf "Pilot ~a (expanded; it reads only the hand and the board):\n" (term->string inst))
  (for ([l (in-list (render-compiled cp))]) (printf "    ~a\n" l))
  (printf "Trials: ~a   seed: ~a   interval: 95% Wilson\n" trials seed))

(define (print-excluded deck sc)
  (define enabled-cards
    (append (if (memq 'poffin (scenario-effects sc)) '(buddy_buddy_poffin) '())
            (if (memq 'pad (scenario-effects sc)) '(poke_pad) '())
            (if (memq 'ultra_ball (scenario-effects sc)) '(ultra_ball) '())
            (if (memq 'lillie (scenario-effects sc)) '(lillies_determination) '())))
  (define names
    (for/list ([e (in-list (deck-name-entries deck))]
               #:when (let ([c (lookup-name (car e))])
                        (and (not (memq (car e) enabled-cards))
                             (ormap (lambda (t) (memq t '(search draw hand-shuffle-draw bench-trigger-search ability-draw))) (card-tags c)))))
      (format "~a x~a" (card-name (lookup-name (car e))) (cdr e))))
  (printf "Excluded effects that could matter (counted, drawn, prized, shuffled, never played): ~a\n"
          (if (null? names) "none" (string-join names ", "))))

(define (solve-engine-goal st f args s get-deck unify-last)
  (case f
    [(procedure)
     (when (null? args) (pdl-fail "procedure needs a head and a body"))
     (define pd (parse-procedure-def (car args) (cdr args)))
     (when (hash-has-key? (est-procs st) (procedure-def-name pd))
       (pdl-fail "procedure ~a is already defined" (procedure-def-name pd)))
     (hash-set! (est-procs st) (procedure-def-name pd) pd)
     (list s)]
    [(pilot)
     (when (null? args) (pdl-fail "pilot needs a head and clauses"))
     (define pd (parse-pilot-def (car args) (cdr args)))
     (when (hash-has-key? (est-pilots st) (pilot-def-name pd))
       (pdl-fail "pilot ~a is already defined" (pilot-def-name pd)))
     ;; check the whole pilot expands (unknown statements, recursion, hidden reads) before accepting it
     (compile-pilot (let ([h (make-hasheq)]) (hash-set! h (pilot-def-name pd) pd) h)
                    (est-procs st)
                    (if (null? (pilot-def-params pd)) (pilot-def-name pd)
                        (cmp (pilot-def-name pd) (map var (pilot-def-params pd)))))
     (hash-set! (est-pilots st) (pilot-def-name pd) pd)
     (list s)]
    [(scenario)
     (define sc (parse-scenario args))
     (when (hash-has-key? (est-scenarios st) (scenario-name sc))
       (pdl-fail "scenario ~a is already defined" (scenario-name sc)))
     (hash-set! (est-scenarios st) (scenario-name sc) sc)
     (list s)]
    [(prob report)
     (define deck (get-deck (car args)))
     (define event (caddr args))
     (define inst (cadddr args))
     (define-values (res cp sc) (est-run-exact st deck (cadr args) event inst))
     (cond
       [(eq? f 'report)
        (define start (report-start))
        (print-report deck sc cp inst event res)
        (when start
          (record-report! start deck sc event (list inst) (list cp)
                          (hasheq 'kind "exact" 'fraction (number->string (xres-prob res))
                                  'routes (and (xres-routes res)
                                               (for/list ([route (in-list (xres-routes res))])
                                                 (hasheq 'label (car route) 'fraction (number->string (cdr route))))))))
        (list s)]
       [else
        (define u (unify-last (pval (xres-prob res))))
        (if u (list u) '())])]
    [(simulate simulate_compare)
     (define deck (get-deck (car args)))
     (define sc (hash-ref (est-scenarios st) (cadr args)
                          (lambda () (pdl-fail "unknown scenario ~a" (cadr args)))))
     (define event (caddr args))
     (define cmp? (eq? f 'simulate_compare))
     (define insts (if cmp? (list (cadddr args) (list-ref args 4)) (list (cadddr args))))
     (define trials (list-ref args (if cmp? 5 4)))
     (define seed (list-ref args (if cmp? 6 5)))
     (unless (and (exact-integer? trials) (> trials 0)) (pdl-fail "trials must be a positive integer"))
     (unless (and (exact-integer? seed) (>= seed 0)) (pdl-fail "seed must be a nonnegative integer"))
     (define ev (norm-cond event))
     (define cps (for/list ([i insts]) (compile-pilot (est-pilots st) (est-procs st) i)))
     (for ([cp cps]) (check-enabled cp sc))
     (define H (scenario-horizon sc))
     (define rs (for/list ([cp cps]) (simulate-trials deck (scenario-seat sc) H cp ev trials seed)))
     (define record-coverage (current-setup-coverage))
     (when record-coverage
       (for ([inst (in-list insts)] [cp (in-list cps)])
         (record-coverage
          (hasheq 'deck (symbol->string (deck-name deck))
                  'scenario (symbol->string (scenario-name sc))
                  'seat (symbol->string (scenario-seat sc))
                  'horizon H
                  'pilot (term->string inst)
                  'cards (setup-effect-coverage deck sc cp)
                  'steps (render-compiled cp)
                  'trials trials
                  'seed seed))))
     (define start (report-start))
     (define measures '())
     (define paired '())
     (print-sim-header deck sc event (car insts) (car cps) trials seed)
     (define (rate-line label what counts k)
       (define-values (p lo hi) (wilson-interval (vector-ref counts k) trials))
       (when start
         (set! measures (cons (hasheq 'pilotIndex (if (equal? label "B ") 1 0)
                                      'measure what 'turn (add1 k) 'hits (vector-ref counts k)
                                      'low (max 0.0 lo) 'high (min 1.0 hi))
                              measures)))
       (printf "    ~a~a ~a: ~a   [~a, ~a]\n" label what (add1 k) (pct1 p) (pct1 (max 0.0 lo)) (pct1 hi)))
     (define (row label r k)
       (rate-line label "at end of turn" (simres-counts r) k)
       (rate-line label "ever reached by turn" (simres-ever-counts r) k))
     (define (diff-line kind what k)
       (define-values (d hw method lo hi) (paired-interval (car rs) (cadr rs) k #:kind kind))
       (define (pp x) (let ([v (/ (round (* 100000.0 x)) 1000.0)]) (if (zero? v) 0.0 v)))
       ;; endpoints are rounded OUTWARD to 3 decimals so the displayed interval never shrinks
       (define (out-lo x) (let ([v (/ (floor (* 100000.0 x)) 1000.0)]) (if (zero? v) 0.0 v)))
       (define (out-hi x) (let ([v (/ (ceiling (* 100000.0 x)) 1000.0)]) (if (zero? v) 0.0 v)))
       (when start
         (set! paired (cons (hasheq 'measure what 'turn (add1 k) 'points (pp d)
                                    'low (and lo (out-lo lo)) 'high (and hi (out-hi hi))
                                    'method (symbol->string method)) paired)))
       (printf "    A - B  ~a ~a: ~a points  (~a)\n" what (add1 k) (pp d)
               (case method
                 [(clopper-pearson) (format "95% interval [~a, ~a] points; exact Clopper-Pearson on the A-only and B-only counts, combined" (out-lo lo) (out-hi hi))]
                 [else "uncertainty unavailable: a paired interval needs at least 2 trials"])))
     (printf "Two measures per turn: `at end of turn n` = the event holds when turn n ends; `ever reached by turn n` = it held at some observed moment up to then. Observed moments: after setup, after each own-turn draw, after each completed action, after each individual Recon activation, and at turn end.\n")
     (cond
       [(not cmp?)
        (for ([k (in-range H)]) (row "" (car rs) k))]
       [else
        (printf "Compared pilots, same deals (paired by trial):\n  A = ~a\n  B = ~a\n"
                (term->string (car insts)) (term->string (cadr insts)))
        (for ([k (in-range H)])
          (row "A " (car rs) k) (row "B " (cadr rs) k)
          (diff-line 'end "at end of turn" k)
          (diff-line 'ever "ever reached by turn" k))])
     (print-excluded deck sc)
     (when start
       (record-report! start deck sc event insts cps
                       (hasheq 'kind "simulation" 'trials trials 'seed seed
                               'measures (reverse measures) 'paired (reverse paired))))
     (list s)]
    [else (pdl-fail "unknown engine goal ~a" f)]))
