#lang racket/base
;; Prolog-style session: finite enumeration over the catalog and decks, ground
;; probability events, named metrics/policies, deck edit directives, partial
;; decks, and (via engine.rkt) opening-turn queries under player-authored pilots.
(require racket/list racket/string racket/port racket/promise racket/runtime-path
         "errors.rkt" "catalog.rkt" "deck.rkt" "partial.rkt" "prob.rkt"
         "parse.rkt" "expr.rkt" "importer.rkt" "report.rkt" "engine-goals.rkt" "discover.rkt" "engine.rkt"
         "pilot.rkt" "tools-goals.rkt" "catalog-data.rkt")
(provide (struct-out pval) make-session run-repl run-script run-query-string session-env session-eng
         session-metrics session-policies session-import! session-summary solve-goals)

(define-runtime-path project-root "..")

;; env: mutable hasheq name -> deck | partial. Values themselves are immutable;
;; edits rebind a name to a new value.
(struct session (env metrics policies eng))

(define (make-session #:load-lib? [load-lib? #t])
  (define env (make-hasheq))
  (hash-set! env 'riley
             (if (andmap (lambda (r) (lookup-card (car r))) riley-rows)
                 (build-deck 'riley riley-rows)
                 (deck-finalize (import-deck-file 'riley (build-path project-root "data" "riley.txt")))))
  (define s (session env (make-hasheq) (make-hasheq) (make-engine-state)))
  (when load-lib?
    (define lib (build-path project-root "lib" "pilots.pdl"))
    (when (file-exists? lib)
      (parameterize ([current-output-port (open-output-nowhere)])
        (run-script lib #:session s #:quiet? #f))))
  s)

;; ---- substitutions ------------------------------------------------------
(define (walk t s)
  (if (var? t) (hash-ref s (var-name t) t) t))

;; replace every bound variable inside a term by its value
(define (resolve t s)
  (cond [(var? t) (let ([v (hash-ref s (var-name t) t)]) (if (var? v) v v))]
        [(cmp? t) (cmp (cmp-f t) (map (lambda (a) (resolve a s)) (cmp-args t)))]
        [else t]))

(define (first-var t)
  (cond [(var? t) t]
        [(cmp? t) (ormap first-var (cmp-args t))]
        [else #f]))

(define (unify t v s)
  (define w (walk t s))
  (cond [(var? w) (if (equal? (var-name w) "_") s (hash-set s (var-name w) v))]
        [(or (pval? w) (pval? v))
         ;; Keep the first binding, including its display kind and any check ID.
         (define bound (unwrap-num w))
         (define incoming (unwrap-num v))
         (and (number? bound) (number? incoming) (= bound incoming) s)]
        [else (and (equal? w v) s)]))

(define (ground-atom t s what)
  (define w (walk t s))
  (cond [(var? w) (pdl-fail "~a must be bound (events and directives need ground arguments), found variable ~a" what (var-name w))]
        [(symbol? w) w]
        [else (pdl-fail "~a must be an atom, got ~a" what (term->string w))]))

(define (ground-int t s what)
  (define w (walk t s))
  (unless (exact-integer? w) (pdl-fail "~a must be an integer, got ~a" what (if (var? w) (var-name w) (term->string w))))
  w)

(define (lookup sess name)
  (hash-ref (session-env sess) name
            (lambda () (pdl-fail/at (list 'term name) "no deck named ~a in this session" name))))

(define (final-deck sess name what)
  (define d (lookup sess name))
  (unless (deck? d) (pdl-fail "~a is a partial deck; ~a needs a full final deck" name what))
  (unless (eq? (deck-status d) 'final)
    (pdl-fail "~a is a draft; finalize it before ~a" name what))
  d)

(define (fresh-name! sess name)
  (when (hash-has-key? (session-env sess) name)
    (pdl-fail "name ~a is already bound; decks and partial decks are immutable values, choose a new name" name)))

(define (need-card id)
  (or (lookup-name id)
      (let ([pr (lookup-card id)])
        (if pr
            (pdl-fail "~a is a printing of ~a; name-based queries use the card name ~a" id (card-name-id pr) (card-name-id pr))
            (pdl-fail/at (list 'unknown-name id) "~a is not in the ~a catalog slice (unknown to our catalog)" id catalog-date)))))

(define (edit-card-ref t s)
  (define w (walk t s))
  (cond [(and (cmp? w) (eq? (cmp-f w) 'printing) (= 1 (length (cmp-args w))))
         (list 'printing (ground-atom (car (cmp-args w)) s "printing id"))]
        [else (ground-atom w s "card")]))

(define (ctx-for sess d) (ctx d (session-metrics sess)))

;; Import a decklist file into the session as a draft named `name` (used by the CLI).
;; Returns the list of notes.
(define (session-import! sess name path)
  (define notes (box '()))
  (define d (import-deck-file name path #:notes notes))
  (hash-set! (session-env sess) name d)
  (unbox notes))

;; Run finalize + describe for a session deck; returns #t on success.
(define (session-summary sess name)
  (define d (hash-ref (session-env sess) name))
  (define ok?
    (with-handlers ([exn:pdl? (lambda (e) (printf "error: ~a\n" (exn-message e)) #f)])
      (hash-set! (session-env sess) name (deck-finalize d))
      #t))
  (print-describe (hash-ref (session-env sess) name) (session-metrics sess))
  ok?)

;; ---- goals --------------------------------------------------------------
;; solve : session goal subst -> list of subst
(define (solve sess g s)
  (cond
    [(and (symbol? g) (memq g '(catalog_info))) (solve sess (cmp g '()) s)]
    [(symbol? g) (pdl-fail/at 'head "unknown predicate ~a/0" g)]
    [(not (cmp? g)) (pdl-fail "not a goal: ~a" g)]
    [else
     (define f (cmp-f g))
     (define args (cmp-args g))
     (define n (length args))
     (define (arg i) (list-ref args i))
     (case (list f n)
       [((basic 1))
        (filter values (for/list ([c (in-list (primary-cards))] #:when (basic-pokemon? c))
                         (unify (arg 0) (card-name-id c) s)))]
       [((card 1))
        (filter values (for/list ([c (in-list (primary-cards))]) (unify (arg 0) (card-id c) s)))]
       [((in_deck 2) (in_deck 3))
        (define name (ground-atom (arg 0) s "in_deck deck"))
        (define d (lookup sess name))
        (unless (deck? d)
          (pdl-fail "~a is a partial deck; in_deck needs a deck with a full card list" name))
        (filter values
                (for/list ([e (in-list (deck-name-entries d))])
                  (define s1 (unify (arg 1) (car e) s))
                  (and s1 (if (= n 3) (unify (arg 2) (cdr e) s1) s1))))]
       [((count 3))
        (define d (final-deck sess (ground-atom (arg 0) s "deck") "counting"))
        (define flt (resolve (arg 1) s))
        (define u (unify (arg 2) (deck-count-matching d flt) s))
        (if u (list u) '())]
       [((legal 1))
        (define d (lookup sess (ground-atom (arg 0) s "deck")))
        (if (and (deck? d) (eq? (deck-status d) 'final)) (list s) '())]
       [((draft 1))
        (define name (ground-atom (arg 0) s "draft name"))
        (fresh-name! sess name)
        (hash-set! (session-env sess) name (empty-draft name))
        (list s)]
       [((import 2))
        (define name (ground-atom (arg 0) s "import name"))
        (fresh-name! sess name)
        (define path (ground-atom (arg 1) s "import path"))
        (define p1 (symbol->string path))
        (define full (if (file-exists? p1) p1 (path->string (build-path project-root p1))))
        (define notes (box '()))
        (hash-set! (session-env sess) name (import-deck-file name full #:notes notes #:label p1))
        (for ([n (in-list (unbox notes))]) (displayln n))
        (list s)]
       [((paste 1))
        ;; read the following lines, up to a line `end.`, as a pasted decklist
        (define name (ground-atom (arg 0) s "paste name"))
        (fresh-name! sess name)
        (define in (current-input-port))
        (define lines
          (let loop ([acc '()])
            (define l (read-line in))
            (cond [(eof-object? l) (reverse acc)]
                  [(regexp-match? #px"^\\s*end\\s*\\.\\s*$" l) (reverse acc)]
                  [else (loop (cons l acc))])))
        (define notes (box '()))
        (hash-set! (session-env sess) name
                   (import-deck-text name (string-join lines "\n") "pasted list" #:notes notes))
        (for ([n (in-list (unbox notes))]) (displayln n))
        (list s)]
       [((printings 1)) (print-printings (ground-atom (arg 0) s "card name")) (list s)]
       [((catalog_info 0)) (print-catalog-info) (list s)]
       [((describe 1))
        (define name (ground-atom (arg 0) s "deck"))
        (define d (lookup sess name))
        (unless (deck? d) (pdl-fail "~a is a partial deck; describe needs a full deck" name))
        (print-describe d (session-metrics sess))
        (list s)]
       [((coverage 1) (coverage 3))
        (define name (ground-atom (arg 0) s "deck"))
        (define d (lookup sess name))
        (unless (deck? d) (pdl-fail "~a is a partial deck; coverage needs a full deck" name))
        (cond
          [(= n 1) (print-coverage d #f #f)]
          [else
           (define-values (sc cp) (est-scenario+pilot (session-eng sess) (ground-atom (arg 1) s "scenario") (resolve (arg 2) s)))
           (print-coverage d sc cp)])
        (list s)]
       [((copy 2))
        (define src (lookup sess (ground-atom (arg 0) s "copy source")))
        (define dst (ground-atom (arg 1) s "copy name"))
        (unless (deck? src) (pdl-fail "~a is a partial deck and cannot be copied as a deck" (ground-atom (arg 0) s "copy source")))
        (fresh-name! sess dst)
        (hash-set! (session-env sess) dst (deck-copy src dst))
        (list s)]
       [((add 3) (remove 3))
        (define name (ground-atom (arg 0) s "deck"))
        (define d (lookup sess name))
        (unless (deck? d) (pdl-fail "~a is a partial deck; add/remove edit full decks" name))
        (define k (ground-int (arg 1) s "quantity"))
        (define ref (resolve-edit-card (edit-card-ref (arg 2) s) d))
        (hash-set! (session-env sess) name
                   ((if (eq? f 'add) deck-add deck-remove) d k ref))
        (list s)]
       [((finalize 1))
        (define name (ground-atom (arg 0) s "deck"))
        (define d (lookup sess name))
        (unless (deck? d) (pdl-fail "~a is a partial deck and cannot be finalized" name))
        (hash-set! (session-env sess) name (deck-finalize d))
        (list s)]
       [((prob 4)) (solve-prob sess args s)]
       [((discover_baseline 1)) (pdl-fail "use discover(Name, ..., baseline(Deck))")]
       [((eval 3))
        (define d (final-deck sess (ground-atom (arg 0) s "deck") "evaluating"))
        (define t (resolve (arg 1) s))
        (check-expr t (session-metrics sess))
        (define u (unify (arg 2) (eval-expr t (ctx-for sess d)) s))
        (if u (list u) '())]
       [((metric 2)) (define-metric! sess (resolve (arg 0) s) (arg 1)) (list s)]
       [((value 3))
        (define d (final-deck sess (ground-atom (arg 0) s "deck") "evaluating a metric"))
        (define u (unify (arg 2) (eval-expr (cmp 'value (list (resolve (arg 1) s))) (ctx-for sess d)) s))
        (if u (list u) '())]
       [((check 2) (passes 2))
        (define d (final-deck sess (ground-atom (arg 0) s "deck") "checking a policy"))
        (define pol (policy-of sess (ground-atom (arg 1) s "policy")))
        (define rows (eval-policy pol (ctx-for sess d)))
        (when (eq? f 'check) (print-policy-report pol (deck-name d) rows))
        (if (andmap (lambda (r) (clause-result-pass? r)) rows) (list s) '())]
       [((compare 3))
        (define d1 (final-deck sess (ground-atom (arg 0) s "deck") "comparing"))
        (define d2 (final-deck sess (ground-atom (arg 1) s "deck") "comparing"))
        (define what (walk (arg 2) s))
        (cond
          [(and (symbol? what) (hash-has-key? (session-policies sess) what))
           (define pol (policy-of sess what))
           (print-policy-comparison pol
                                    (deck-name d1) (eval-policy pol (ctx-for sess d1))
                                    (deck-name d2) (eval-policy pol (ctx-for sess d2)))]
          [else
           (define m (resolve what s))
           (define v1 (eval-expr (cmp 'value (list m)) (ctx-for sess d1)))
           (define v2 (eval-expr (cmp 'value (list m)) (ctx-for sess d2)))
           (print-metric-comparison (term->string m) (deck-name d1) v1 (deck-name d2) v2)])
        (list s)]
       [else
        (cond
          [(eq? f 'partial) (solve-partial sess args s)]
          [(eq? f 'discover) (solve-discover sess args s) (list s)]
          [(eq? f 'policy) (define-policy! sess args s) (list s)]
          [(memq f '(> >= < =< =:=)) (if (= n 2) (solve-compare f args s) (pdl-fail "unknown predicate ~a/~a" f n))]
          [(engine-goal? f n) (solve-engine-goal (session-eng sess) f (map (lambda (a) (resolve a s)) args) s
                                                  (lambda (name) (final-deck sess name "an opening-turn query"))
                                                  (lambda (v) (unify (list-ref args (sub1 n)) v s)))]
          [else (pdl-fail/at 'head "unknown predicate ~a/~a" f n)])])]))

;; ---- deck discovery -----------------------------------------------------
(define (solve-discover sess args s)
  (when (null? args) (pdl-fail "discover needs a name"))
  (define name (ground-atom (car args) s "discover name"))
  (define rest0 (map (lambda (a) (resolve a s)) (cdr args)))
  ;; baseline(Deck) is optional: substitutions and route deltas are shown against it
  (define-values (bl others)
    (partition (lambda (a) (and (cmp? a) (eq? (cmp-f a) 'baseline))) rest0))
  (define baseline-name (and (pair? bl) (car (cmp-args (car bl)))))
  (define baseline-deck (and baseline-name (final-deck sess baseline-name "discovery baseline")))
  (define obj (let ([o (findf (lambda (a) (and (cmp? a) (eq? (cmp-f a) 'objective))) others)])
                (and o (car (cmp-args o)))))
  (let ([k (or (let ([tp (findf (lambda (a) (and (cmp? a) (eq? (cmp-f a) 'top))) others)])
                 (and tp (car (cmp-args tp)))) 5)])
    (for ([i (in-range 1 (add1 (if (exact-integer? k) k 5)))])
      (fresh-name! sess (string->symbol (format "~a_~a" name i)))))
  (define (eval-obj d)
    (cond
      [(and (cmp? obj) (eq? (cmp-f obj) 'opening) (= 3 (length (cmp-args obj))))
       (define-values (res cp sc)
         (est-run-exact (session-eng sess) d (car (cmp-args obj)) (cadr (cmp-args obj)) (caddr (cmp-args obj))))
       (cons (xres-prob res) (xres-routes res))]
      [else
       (check-expr obj (session-metrics sess))
       (cons (unwrap-num (eval-expr obj (ctx-for sess d))) #f)]))
  (define (register! nm rows)
    (fresh-name! sess nm)
    (hash-set! (session-env sess) nm (build-deck nm (rows->printing-rows rows))))
  (run-discover name others eval-obj register!
                (and baseline-deck (for/list ([e (deck-name-entries baseline-deck)]) e))
                baseline-name))

;; ---- definitions --------------------------------------------------------
(define (define-metric! sess head body)
  (define-values (name params)
    (cond [(symbol? head) (values head '())]
          [(and (cmp? head) (andmap var? (cmp-args head)))
           (values (cmp-f head) (map var-name (cmp-args head)))]
          [else (pdl-fail "metric head must be a name or name(Var, ...), got `~a`" (term->string head))]))
  (when (hash-has-key? (session-metrics sess) name)
    (pdl-fail "metric ~a is already defined" name))
  (define kind (check-expr body (session-metrics sess) params))
  (unless (eq? kind 'num)
    (pdl-fail "metric ~a must be a number or Probability, but `~a` is not" name (term->string body)))
  (hash-set! (session-metrics sess) name (list params body)))

(define (define-policy! sess args s)
  (when (null? args) (pdl-fail "policy needs a name and clauses"))
  (define name (ground-atom (car args) s "policy name"))
  (when (hash-has-key? (session-policies sess) name)
    (pdl-fail "policy ~a is already defined" name))
  (define clauses
    (for/list ([c (in-list (cdr args))])
      (unless (and (cmp? c) (eq? (cmp-f c) 'clause) (= 2 (length (cmp-args c))) (symbol? (car (cmp-args c))))
        (pdl-fail "policy ~a: each clause must look like clause(label, condition), got `~a`" name (term->string c)))
      (define cond-t (cadr (cmp-args c)))
      (define kind (check-expr cond-t (session-metrics sess)))
      (unless (eq? kind 'bool)
        (pdl-fail "policy ~a, clause ~a: condition `~a` must be a Bool" name (car (cmp-args c)) (term->string cond-t)))
      (list (car (cmp-args c)) cond-t)))
  (hash-set! (session-policies sess) name (policy name clauses)))

(define (policy-of sess name)
  (hash-ref (session-policies sess) name
            (lambda () (pdl-fail "unknown policy ~a; define it with policy(~a, clause(label, condition), ...)" name name))))

(define (term->constraint t s)
  (define w (walk t s))
  (define (int x) (let ([v (walk x s)])
                    (unless (exact-integer? v) (pdl-fail "constraint argument must be an integer, got ~a" (if (var? v) (var-name v) v)))
                    v))
  (cond
    [(and (cmp? w) (eq? (cmp-f w) 'size) (= 1 (length (cmp-args w))))
     (list 'size (int (car (cmp-args w))))]
    [(and (cmp? w) (eq? (cmp-f w) 'basics) (= 1 (length (cmp-args w))))
     (list 'basics (int (car (cmp-args w))))]
    [(and (cmp? w) (eq? (cmp-f w) 'exactly) (= 2 (length (cmp-args w))))
     (list 'exactly (int (car (cmp-args w))) (ground-atom (cadr (cmp-args w)) s "exactly card"))]
    [else (pdl-fail "unsupported constraint ~a; use size(60), basics(N) or exactly(K, card)"
                    (if (cmp? w) (cmp-f w) w))]))

(define (solve-partial sess args s)
  (when (null? args) (pdl-fail "partial needs a name"))
  (define name (ground-atom (car args) s "partial name"))
  (fresh-name! sess name)
  (define p (for/fold ([p (empty-partial name)]) ([t (in-list (cdr args))])
              (partial-add-constraint p (term->constraint t s))))
  (hash-set! (session-env sess) name p)
  (list s))

;; ---- comparison: exact rationals, both sides must already be bound --------
(define (compare-value t s)
  (define w (resolve t s))
  (cond [(first-var w) => (lambda (v) (pdl-fail "comparison needs both sides bound, but ~a is unbound (put the goal that binds it earlier in the query)" (var-name v)))]
        [(pval? w) (pval-q w)]
        [(and (number? w) (exact? w)) w]
        [(cmp? w) (let ([v (eval-expr w (ctx #f (make-hasheq)))]) (unwrap-num v))]
        [else (pdl-fail "cannot compare ~a: expected a number or probability" (term->string w))]))

(define (solve-compare op args s)
  (define l (compare-value (car args) s))
  (define r (compare-value (cadr args) s))
  (define ok? (case op [(>) (> l r)] [(>=) (>= l r)] [(<) (< l r)] [(=<) (<= l r)] [(=:=) (= l r)]))
  (if ok? (list s) '()))

;; ---- probability --------------------------------------------------------
(define (ask-for what)
  (define in (current-input-port))
  (define out (current-output-port))
  (fprintf out "needs: ~a\n| " what)
  (flush-output out)
  (define line (read-line in))
  (when (eof-object? line)
    (newline out)
    (pdl-fail "undetermined: ~a; no answer supplied" what))
  (unless (terminal-port? in) (displayln line out))
  (define goals (parse-query line))
  (unless (= 1 (length goals)) (pdl-fail "expected a single constraint"))
  (term->constraint (car goals) (hash)))

(define (solve-prob sess args s)
  (define name (ground-atom (car args) s "deck"))
  (define kind (resolve (cadr args) s))
  (define ev (resolve (caddr args) s))
  (define subject (lookup sess name))
  (cond
    [(deck? subject)
     (unless (eq? (deck-status subject) 'final)
       (pdl-fail "~a is a draft; finalize it before asking probabilities" name))
     (let ([v (first-var ev)])
       (when v
         (pdl-fail/at (list 'term v) "~a must be bound (events and directives need ground arguments), found variable ~a"
                   (if (and (cmp? ev) (eq? (cmp-f ev) 'in_hand)) "in_hand card" "event argument")
                   (var-name v))))
     (define s1 (unify (cadddr args) (event-pval subject kind ev) s))
     (if s1 (list s1) '())]
    [else (solve-prob-partial subject name kind ev (cadddr args) s)]))

;; Partial decks: answered only when the constraints determine the result, and
;; only for single-card in_hand events at raw_seven / kept_seven.
(define (solve-prob-partial subject name kind ev p-term s)
  (unless (memq kind '(raw_seven kept_seven))
    (pdl-fail "partial deck ~a: unknown observation ~a; supported: raw_seven, kept_seven" name (term->string kind)))
  (unless (and (cmp? ev) (eq? (cmp-f ev) 'in_hand) (= 1 (length (cmp-args ev))))
    (pdl-fail "partial deck ~a: only in_hand(Card) events are supported" name))
  (define target-t (car (cmp-args ev)))
  (when (var? target-t)
    (pdl-fail "in_hand card must be bound (events and directives need ground arguments), found variable ~a" (var-name target-t)))
  (define target (ground-atom target-t s "in_hand card"))
  (define tc (need-card target))
  (define-values (n a b)
    (let loop ([p subject])
      (cond
        [(not (partial-size p)) (loop (partial-add-constraint p (ask-for (format "final deck size of ~a" name))))]
        [(not (hash-has-key? (partial-counts p) target))
         (loop (partial-add-constraint p (ask-for (format "copies of ~a in ~a" target name))))]
        [(and (eq? kind 'kept_seven) (not (partial-basics p)))
         (loop (partial-add-constraint p (ask-for (format "total Basic count in ~a" name))))]
        [else (values (partial-size p) (hash-ref (partial-counts p) target) (partial-basics p))])))
  (define q
    (if (eq? kind 'raw_seven)
        (raw-seven-prob n a)
        (kept-seven-prob n a b (basic-pokemon? tc))))
  (define s1 (unify p-term (pval q) s))
  (if s1 (list s1) '()))

;; ---- output -------------------------------------------------------------
(define (show-value v)
  (cond [(symbol? v) (symbol->string v)]
        [(pval? v) (format "~a  (~a)" (pval-q v) (format-percent (pval-q v)))]
        [(boolean? v) (if v "true" "false")]
        [else (format "~a" v)]))

(define (query-vars goals)
  (define seen '())
  (define (walk-t t)
    (cond [(var? t) (unless (or (member (var-name t) seen) (string=? (substring (var-name t) 0 1) "_"))
                      (set! seen (append seen (list (var-name t)))))]
          [(cmp? t) (for-each walk-t (cmp-args t))]))
  (for-each walk-t goals)
  seen)

;; These argument positions are guaranteed to bind values of the indicated kind.
;; Filters, deck names, and expressions remain ordinary terms.
(define (binding-roles goal)
  (if (cmp? goal)
      (case (list (cmp-f goal) (length (cmp-args goal)))
        [((card 1)) '((0 . printing-id))]
        [((basic 1)) '((0 . card-name))]
        [((in_deck 2)) '((1 . card-name))]
        [((in_deck 3)) '((1 . card-name) (2 . number))]
        [((count 3) (value 3)) '((2 . number))]
        [((prob 4)) '((3 . number))]
        [((prob 5)) '((4 . number))]
        [else '()])
      '()))

(define (check-shared-variables goals)
  (define seen (make-hash))
  ;; Slice and test catalogs can use a card name as its printing ID.
  (define disjoint-ids?
    (delay (for/and ([c (in-list (primary-cards))]) (not (lookup-name (card-id c))))))
  (define (role-label role)
    (case role [(printing-id) "printing ID"] [(card-name) "card name"] [(number) "number"]))
  (for* ([goal (in-list goals)] [binding (in-list (binding-roles goal))])
    (define term (list-ref (cmp-args goal) (car binding)))
    (define role (cdr binding))
    (when (and (var? term) (not (string=? (var-name term) "_")))
      (define name (var-name term))
      (define previous (hash-ref seen name '()))
      (for ([other (in-list previous)]
            #:when (and (not (eq? role (car other)))
                        (or (eq? role 'number) (eq? (car other) 'number) (force disjoint-ids?))))
        (pdl-fail/at (list 'roles name
                           (list (cadr other) (caddr other) (role-label (car other)))
                           (list goal (car binding) (role-label role)))
                     "shared variable ~a has incompatible roles: ~a binds a ~a, while ~a binds a ~a"
                     name (term->string (cadr other)) (role-label (car other))
                     (term->string goal) (role-label role)))
      (hash-set! seen name (cons (list role goal (car binding)) previous)))))

;; Solve a parsed conjunction. -> (values shown-variable-names solutions); each solution is
;; a hash from variable name to its value (symbol, exact number, pval, ...).
(define (solve-goals sess goals)
  (check-shared-variables goals)
  (define all-vars (query-vars goals))
  (define sols
    (for/fold ([ss (list (hash))]) ([g (in-list goals)])
      (with-continuation-mark query-goal-key g
        (append-map (lambda (s) (solve sess g s)) ss))))
  ;; show only variables that some goal actually bound (e.g. not a quantifier's X)
  (values (filter (lambda (v) (and (pair? sols) (hash-has-key? (car sols) v))) all-vars) sols))

(define (run-query-string sess line)
  (define-values (vars sols) (solve-goals sess (parse-query line)))
  (cond
    [(null? sols) (displayln "false.")]
    [(null? vars) (displayln "true.")]
    [else
     (for ([s (in-list sols)] [i (in-naturals)])
       (define last? (= i (sub1 (length sols))))
       (printf "~a~a\n"
               (string-join (for/list ([v (in-list vars)])
                              (format "~a = ~a" v (show-value (hash-ref s v))))
                            ", ")
               (if last? "." " ;")))]))

;; ---- statement loops -----------------------------------------------------
;; Read one statement (possibly several lines). Returns (values text first-line) or eof.
(define (read-statement in tty?)
  (let loop ([acc '()] [first-ln #f])
    (define line (read-line in))
    (cond
      [(eof-object? line) (if (null? acc) (values eof #f) (values (string-join (reverse acc) "\n") first-ln))]
      [(and (null? acc) (regexp-match? #px"^\\s*(%.*)?$" line)) (loop acc first-ln)]
      [else
       (define acc2 (cons line acc))
       (define text (string-join (reverse acc2) "\n"))
       (if (complete-statement? text)
           (values text (or first-ln #t))
           (begin (when tty? (display "|    ") (flush-output))
                  (loop acc2 (or first-ln #t))))])))

(define (run-statement sess text echo? where)
  (when echo?
    (define lines (string-split text "\n" #:trim? #f))
    (printf "?- ~a\n" (car lines))
    (for ([l (in-list (cdr lines))]) (printf "   ~a\n" l)))
  (with-handlers ([exn:pdl? (lambda (e) (printf "error: ~a~a\n" where (exn-message e)))]
                  [exn:fail? (lambda (e) (printf "internal error: ~a~a\n" where (exn-message e)))])
    (run-query-string sess text)))

(define (run-repl #:session [sess (make-session)])
  (define in (current-input-port))
  (define tty? (terminal-port? in))
  (let loop ()
    (when tty? (display "?- ") (flush-output))
    (define-values (text _ln) (read-statement in tty?))
    (cond
      [(eof-object? text) (newline)]
      [(regexp-match? #px"^\\s*halt\\s*\\.\\s*$" text) (void)]
      [else (run-statement sess text (not tty?) "")
            (loop)])))

;; Run a script file as an ordinary player program; errors carry file:line.
(define (run-script path #:session [sess (make-session)] #:quiet? [quiet? #f])
  (define in (open-input-file path))
  (define line-no 0)
  (let loop ()
    (define-values (text ln) (read-statement-counting in (lambda () line-no) (lambda (n) (set! line-no n))))
    (unless (eof-object? text)
      (define start (cdr ln))
      (cond
        [(regexp-match? #px"^\\s*halt\\s*\\.\\s*$" text) (void)]
        [else
         (run-statement sess text (not quiet?) (format "~a:~a: " (let-values ([(b n d) (split-path path)]) n) start))
         (loop)])))
  (close-input-port in))

;; like read-statement, but tracks line numbers; returns (values text (cons _ start-line))
(define (read-statement-counting in get-line set-line!)
  (let loop ([acc '()] [start #f])
    (define line (read-line in))
    (cond
      [(eof-object? line) (if (null? acc) (values eof #f)
                              (values (string-join (reverse acc) "\n") (cons 0 start)))]
      [else
       (set-line! (add1 (get-line)))
       (cond
         [(and (null? acc) (regexp-match? #px"^\\s*(%.*)?$" line)) (loop acc start)]
         [else
          (define acc2 (cons line acc))
          (define text (string-join (reverse acc2) "\n"))
          (define st (or start (get-line)))
          (if (complete-statement? text)
              (values text (cons 0 st))
              (loop acc2 st))])])))
