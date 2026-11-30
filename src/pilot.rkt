#lang racket/base
;; Player-authored, bounded pilots: parsing, checking and expansion.
;;
;; Surface (Prolog terms, see lib/pilots.pdl):
;;   procedure(find_basic(T), Stmt...)
;;   pilot(reach_basic(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)),
;;                         turn(1, Stmt...))
;;   Stmt ::= try(Action) | unless(Cond, Stmt...) | when(Cond, Stmt...) | phase(Label) | proc(args)
;;   Action ::= bench_from_hand(F) | poffin(prefer(F...), limit(N)) | pad(prefer(F...)) | lillie
;;            | ultra_ball(discard(prefer(F...)), search(prefer(F...) | none))
;;            | evolve(F) | recon(prefer(F...))     (Ultra Ball, evolve and Recon: simulator only)
;;   Cond   ::= in_play(F) | in_hand(F) | not(C) | and(C...) | or(C...) | true
;; Conditions may only read what the player has observed: hand and board.
;; There is no recursion and no loop, so every pilot is a finite script.
(require racket/list racket/string "errors.rkt" "parse.rkt" "expr.rkt")
(provide (struct-out pilot-def) (struct-out procedure-def) (struct-out compiled-pilot)
         parse-pilot-def parse-procedure-def compile-pilot norm-cond cond-atoms render-compiled
         action-kinds)

(struct procedure-def (name params body) #:transparent)
(struct pilot-def (name params setup turns source) #:transparent)
;; setup: (list prefer-filters otherwise) ; turns: hash n -> list of stmt terms
;; nodes: expanded list of (try ACT) | (if COND NODES) | (phase L)
(struct compiled-pilot (name setup nodes-by-turn actions) #:transparent)

(define action-kinds '(bench_from_hand poffin pad ultra_ball lillie evolve recon))

(define hidden-functors '(in_deck in_prizes prizes deck top_card deck_order library))

(define (head-parts head what)
  (cond [(symbol? head) (values head '())]
        [(and (cmp? head) (andmap var? (cmp-args head)))
         (values (cmp-f head) (map var-name (cmp-args head)))]
        [else (pdl-fail "~a head must be a name or name(Var, ...), got `~a`" what (term->string head))]))

(define (parse-procedure-def head body)
  (define-values (name params) (head-parts head "procedure"))
  (procedure-def name params body))

(define (parse-pilot-def head clauses)
  (define-values (name params) (head-parts head "pilot"))
  (define setup #f)
  (define turns (make-hasheqv))
  (for ([c (in-list clauses)])
    (cond
      [(and (cmp? c) (eq? (cmp-f c) 'setup) (= 2 (length (cmp-args c))))
       (when setup (pdl-fail "pilot ~a: more than one setup(...)" name))
       (define a (car (cmp-args c)))
       (define b (cadr (cmp-args c)))
       (unless (and (cmp? a) (eq? (cmp-f a) 'active) (= 2 (length (cmp-args a))))
         (pdl-fail "pilot ~a: setup needs active(prefer(F...), otherwise(first_basic)) as its first part" name))
       (define pref (car (cmp-args a)))
       (define oth (cadr (cmp-args a)))
       (unless (and (cmp? pref) (eq? (cmp-f pref) 'prefer))
         (pdl-fail "pilot ~a: active(...) needs prefer(F...) first" name))
       (unless (and (cmp? oth) (eq? (cmp-f oth) 'otherwise) (= 1 (length (cmp-args oth)))
                    (memq (car (cmp-args oth)) '(first_basic none)))
         (pdl-fail "pilot ~a: otherwise(...) must be first_basic or none" name))
       (unless (equal? b (cmp 'bench '(none)))
         (pdl-fail "pilot ~a: only bench(none) is supported in setup (the reference pilot places nothing on the Bench at setup)" name))
       (set! setup (list (cmp-args pref) (car (cmp-args oth))))]
      [(and (cmp? c) (eq? (cmp-f c) 'turn) (pair? (cmp-args c)) (exact-integer? (car (cmp-args c))))
       (define n (car (cmp-args c)))
       (when (hash-has-key? turns n) (pdl-fail "pilot ~a: turn(~a, ...) given twice" name n))
       (hash-set! turns n (cdr (cmp-args c)))]
      [else (pdl-fail "pilot ~a: expected setup(...) or turn(N, ...), got `~a`" name (term->string c))]))
  (unless setup (pdl-fail "pilot ~a needs a setup(active(prefer(...), otherwise(...)), bench(none)) clause" name))
  (pilot-def name params setup turns (cmp 'pilot (cons head clauses))))

;; ---- conditions: observed information only --------------------------------
(define (norm-cond t)
  (cond
    [(eq? t 'true) '(true)]
    [(cmp? t)
     (define a (cmp-args t))
     (define f (cmp-f t))
     (cond
       [(memq f hidden-functors)
        (pdl-fail "hidden-information reference `~a`: pilots and events may only read the hand and the board (cards the player has observed), never the deck, prizes or deck order" (term->string t))]
       [else
        (case f
          [(in_play) (unless (= 1 (length a)) (pdl-fail "in_play takes one filter")) (list 'in-play (car a))]
          [(in_hand) (unless (= 1 (length a)) (pdl-fail "in_hand takes one filter")) (list 'in-hand (car a))]
          [(not) (unless (= 1 (length a)) (pdl-fail "not takes one condition")) (list 'not (norm-cond (car a)))]
          [(and) (cons 'and (map norm-cond a))]
          [(or) (cons 'or (map norm-cond a))]
          [else (pdl-fail "unknown condition `~a`; conditions are in_play(F), in_hand(F), not, and, or, true" (term->string t))])])]
    [else (pdl-fail "unknown condition `~a`" (term->string t))]))

;; all filter terms mentioned by a normalized condition
(define (cond-atoms c)
  (case (car c)
    [(in-play in-hand) (list (cadr c))]
    [(not and or) (append-map cond-atoms (if (eq? (car c) 'not) (list (cadr c)) (cdr c)))]
    [else '()]))

(define (single-option t label)
  (and (cmp? t) (eq? (cmp-f t) label) (= 1 (length (cmp-args t))) (car (cmp-args t))))
(define (preferences t)
  (and (cmp? t) (eq? (cmp-f t) 'prefer) (pair? (cmp-args t)) (cmp-args t)))

(define (norm-action t)
  (cond
    [(eq? t 'lillie) '(lillie)]
    [(cmp? t)
     (define a (cmp-args t))
     (case (cmp-f t)
       [(bench_from_hand)
        (unless (= 1 (length a)) (pdl-fail "bench_from_hand takes one filter"))
        (list 'bench_from_hand (car a))]
       [(poffin)
        (unless (and (<= 1 (length a) 2) (cmp? (car a)) (eq? (cmp-f (car a)) 'prefer))
          (pdl-fail "poffin needs prefer(F...) and optionally limit(N), got `~a`" (term->string t)))
        (define lim
          (if (= 2 (length a))
              (let ([l (cadr a)])
                (unless (and (cmp? l) (eq? (cmp-f l) 'limit) (= 1 (length (cmp-args l)))
                             (memv (car (cmp-args l)) '(1 2)))
                  (pdl-fail "poffin limit must be limit(1) or limit(2)"))
                (car (cmp-args l)))
              2))
        (list 'poffin (cmp-args (car a)) lim)]
       [(pad)
        (unless (and (= 1 (length a)) (cmp? (car a)) (eq? (cmp-f (car a)) 'prefer))
          (pdl-fail "pad needs prefer(F...), got `~a`" (term->string t)))
        (list 'pad (cmp-args (car a)))]
       [(ultra_ball)
        (define discard-prefs (and (= 2 (length a)) (preferences (single-option (car a) 'discard))))
        (define search-option (and (= 2 (length a)) (single-option (cadr a) 'search)))
        (define search-prefs (if (eq? search-option 'none) '() (preferences search-option)))
        (unless (and discard-prefs search-prefs)
          (pdl-fail "ultra_ball needs discard(prefer(F...)) and search(prefer(F...)) or search(none), got `~a`" (term->string t)))
        (list 'ultra_ball discard-prefs search-prefs)]
       [(evolve)
        (unless (= 1 (length a)) (pdl-fail "evolve takes the card to evolve into, e.g. evolve(drakloak)"))
        (list 'evolve (car a))]
       [(recon)
        (unless (and (= 1 (length a)) (cmp? (car a)) (eq? (cmp-f (car a)) 'prefer))
          (pdl-fail "recon needs prefer(F...): the priority list for the card taken into hand, got `~a`" (term->string t)))
        (list 'recon (cmp-args (car a)))]
       [else (pdl-fail "unknown action `~a`; actions are ~a" (cmp-f t)
                       (string-join (map symbol->string action-kinds) ", "))])]
    [else (pdl-fail "unknown action `~a`; actions are ~a" (term->string t)
                    (string-join (map symbol->string action-kinds) ", "))]))

;; ---- expansion ---------------------------------------------------------------
(define (expand-stmts stmts procs stack)
  (append-map (lambda (s) (expand-stmt s procs stack)) stmts))

(define (expand-stmt s procs stack)
  (cond
    [(eq? s 'finish) '()]
    [(cmp? s)
     (define a (cmp-args s))
     (case (cmp-f s)
       [(try) (unless (= 1 (length a)) (pdl-fail "try takes one action"))
              (list (list 'try (norm-action (car a))))]
       [(unless when)
        (when (null? a) (pdl-fail "~a needs a condition" (cmp-f s)))
        (define c (norm-cond (car a)))
        (list (list 'if (if (eq? (cmp-f s) 'unless) (list 'not c) c)
                    (expand-stmts (cdr a) procs stack)))]
       [(phase) (unless (and (= 1 (length a)) (symbol? (car a))) (pdl-fail "phase takes one label"))
                (list (list 'phase (car a)))]
       [else (expand-call (cmp-f s) a procs stack s)])]
    [(symbol? s) (expand-call s '() procs stack s)]
    [else (pdl-fail "bad statement `~a`" (term->string s))]))

(define (expand-call name args procs stack s)
  (define p (hash-ref procs name #f))
  (unless p (pdl-fail "unknown statement or procedure `~a` (statements: try, unless, when, phase; define procedures with procedure(name(Params), ...))" (term->string s)))
  (when (memq name stack)
    (pdl-fail "procedure ~a calls itself (via ~a): recursion and unbounded repetition are not allowed" name (string-join (map symbol->string (reverse (cons name stack))) " -> ")))
  (unless (= (length args) (length (procedure-def-params p)))
    (pdl-fail "procedure ~a takes ~a argument(s), got ~a" name (length (procedure-def-params p)) (length args)))
  (define env (for/hash ([pn (in-list (procedure-def-params p))] [a (in-list args)]) (values pn a)))
  (expand-stmts (map (lambda (b) (subst-term b env)) (procedure-def-body p)) procs (cons name stack)))

;; Instantiate a pilot with arguments and expand to nodes per own turn.
(define (compile-pilot defs-pilots procs inst)
  (define-values (name args)
    (cond [(symbol? inst) (values inst '())]
          [(cmp? inst) (values (cmp-f inst) (cmp-args inst))]
          [else (pdl-fail "pilot must be a name or name(args), got `~a`" (term->string inst))]))
  (define pd (hash-ref defs-pilots name
                       (lambda () (pdl-fail "unknown pilot `~a`; define it with pilot(~a(...), setup(...), turn(1, ...))" name name))))
  (unless (= (length args) (length (pilot-def-params pd)))
    (pdl-fail "pilot ~a takes ~a argument(s), got ~a" name (length (pilot-def-params pd)) (length args)))
  (define env (for/hash ([pn (in-list (pilot-def-params pd))] [a (in-list args)]) (values pn a)))
  (define setup (let ([s (pilot-def-setup pd)])
                  (list (map (lambda (f) (subst-term f env)) (car s)) (cadr s))))
  (define nodes
    (for/hash ([(n stmts) (in-hash (pilot-def-turns pd))])
      (values n (expand-stmts (map (lambda (b) (subst-term b env)) stmts) procs '()))))
  (define actions
    (remove-duplicates
     (let walk ([ns (append* (hash-values nodes))])
       (append-map (lambda (n)
                     (case (car n)
                       [(try) (list (car (cadr n)))]
                       [(if) (walk (caddr n))]
                       [else '()]))
                   ns))))
  (compiled-pilot name setup nodes actions))

;; ---- show exactly what will run ------------------------------------------------
(define (render-filters fs) (string-join (map term->string fs) ", "))
(define (render-cond c)
  (case (car c)
    [(true) "true"]
    [(in-play) (format "in_play(~a)" (term->string (cadr c)))]
    [(in-hand) (format "in_hand(~a)" (term->string (cadr c)))]
    [(not) (format "not(~a)" (render-cond (cadr c)))]
    [(and or) (format "~a(~a)" (car c) (string-join (map render-cond (cdr c)) ", "))]))
(define (render-action a)
  (case (car a)
    [(bench_from_hand) (format "bench_from_hand(~a)" (term->string (cadr a)))]
    [(poffin) (format "poffin(prefer(~a), limit(~a))" (render-filters (cadr a)) (caddr a))]
    [(pad) (format "pad(prefer(~a))" (render-filters (cadr a)))]
    [(ultra_ball)
     (format "ultra_ball(discard(prefer(~a)), search(~a))"
             (render-filters (cadr a))
             (if (null? (caddr a)) "none" (format "prefer(~a)" (render-filters (caddr a)))))]
    [(evolve) (format "evolve(~a)" (term->string (cadr a)))]
    [(recon) (format "recon(prefer(~a))" (render-filters (cadr a)))]
    [(lillie) "lillie"]))
(define (render-nodes ns indent)
  (append-map
   (lambda (n)
     (define pad (make-string indent #\space))
     (case (car n)
       [(phase) (list (format "~aphase ~a" pad (cadr n)))]
       [(try) (list (format "~atry ~a" pad (render-action (cadr n))))]
       [(if) (cons (format "~aif ~a:" pad (render-cond (cadr n)))
                   (render-nodes (caddr n) (+ indent 4)))]))
   ns))
;; lines describing the instantiated pilot: setup, then each own turn
(define (render-compiled cp)
  (define s (compiled-pilot-setup cp))
  (append
   (list (format "setup: Active = first of [~a] held, otherwise ~a; Bench: nothing"
                 (render-filters (car s)) (cadr s)))
   (append-map (lambda (n)
                 (cons (format "own turn ~a:" n)
                       (render-nodes (hash-ref (compiled-pilot-nodes-by-turn cp) n) 4)))
               (sort (hash-keys (compiled-pilot-nodes-by-turn cp)) <))))
