#lang racket/base
;; REPL glue for pilots, scenarios and opening-turn queries.
(require racket/list racket/string
         "errors.rkt" "catalog.rkt" "deck.rkt" "parse.rkt" "expr.rkt" "prob.rkt"
         "pilot.rkt" "engine.rkt")
(provide make-engine-state engine-goal? solve-engine-goal est-run-exact est-scenario!)

(struct est (scenarios pilots procs))
(define (make-engine-state) (est (make-hasheq) (make-hasheq) (make-hasheq)))

(define (engine-goal? f n)
  (or (eq? f 'procedure) (eq? f 'pilot) (eq? f 'scenario)
      (and (eq? f 'prob) (= n 5)) (and (eq? f 'report) (= n 4))))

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

(define (est-scenario! st sc) (hash-set! (est-scenarios st) (scenario-name sc) sc))

;; Look up the named scenario and pilot, compile, and run the exact engine.
(define (est-run-exact st deck sc-name event inst #:rules [rl default-rules])
  (define sc (hash-ref (est-scenarios st) sc-name
                       (lambda () (pdl-fail "unknown scenario ~a; define it with scenario(name, seat(first|second), through(own_turn(1)), effects(...))" sc-name))))
  (define cp (compile-pilot (est-pilots st) (est-procs st) inst))
  (values (run-exact deck sc cp event #:rules rl) cp sc))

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
       [(eq? f 'report) (print-report deck sc cp inst event res) (list s)]
       [else
        (define u (unify-last (pval (xres-prob res))))
        (if u (list u) '())])]
    [else (pdl-fail "unknown engine goal ~a" f)]))
