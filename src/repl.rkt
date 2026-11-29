#lang racket/base
;; Thin Prolog-style session: finite enumeration over the catalog and decks,
;; ground probability events, and deck/partial-deck directives. No rules,
;; negation or backtracking search beyond enumerating finite domains.
(require racket/list racket/string racket/port
         "errors.rkt" "catalog.rkt" "deck.rkt" "partial.rkt" "prob.rkt" "parse.rkt")
(provide (struct-out pval) make-session run-repl run-query-string)

;; A probability result, so the REPL can show exact fraction + rounded percent.
(struct pval (q) #:transparent)

;; env: mutable hasheq name -> deck | partial. Values themselves are immutable;
;; edits rebind a name to a new value.
(struct session (env))

(define (make-session)
  (define env (make-hasheq))
  (hash-set! env 'riley (build-deck 'riley riley-rows))
  (session env))

;; ---- substitutions ------------------------------------------------------
(define (walk t s)
  (if (var? t) (hash-ref s (var-name t) t) t))

(define (unify t v s)
  (define w (walk t s))
  (cond [(var? w) (if (equal? (var-name w) "_") s (hash-set s (var-name w) v))]
        [(and (pval? v) (number? w)) (and (= w (pval-q v)) s)]
        [else (and (equal? w v) s)]))

(define (ground-atom t s what)
  (define w (walk t s))
  (cond [(var? w) (pdl-fail "~a must be bound (events and directives need ground arguments), found variable ~a" what (var-name w))]
        [(symbol? w) w]
        [else (pdl-fail "~a must be an atom, got ~a" what w)]))

(define (ground-int t s what)
  (define w (walk t s))
  (unless (exact-integer? w) (pdl-fail "~a must be an integer, got ~a" what (if (var? w) (var-name w) w)))
  w)

(define (lookup sess name)
  (hash-ref (session-env sess) name
            (lambda () (pdl-fail "no deck named ~a in this session" name))))

(define (fresh-name! sess name)
  (when (hash-has-key? (session-env sess) name)
    (pdl-fail "name ~a is already bound; decks and partial decks are immutable values, choose a new name" name)))

(define (need-card id)
  (or (lookup-name id)
      (let ([pr (lookup-card id)])
        (if pr
            (pdl-fail "~a is a printing of ~a; name-based queries use the card name ~a" id (card-name-id pr) (card-name-id pr))
            (pdl-fail "~a is not in the ~a catalog slice (unknown to our catalog)" id catalog-date)))))

;; ---- goals --------------------------------------------------------------
;; solve : session goal subst -> list of subst
(define (solve sess g s)
  (cond
    [(symbol? g) (pdl-fail "unknown predicate ~a/0" g)]
    [(not (cmp? g)) (pdl-fail "not a goal: ~a" g)]
    [else
     (define f (cmp-f g))
     (define args (cmp-args g))
     (define n (length args))
     (define (arg i) (list-ref args i))
     (case (list f n)
       [((basic 1))
        (filter values (for/list ([c (in-list (primary-cards))] #:when (basic-pokemon? c))
                         (unify (arg 0) (card-id c) s)))]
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
        (define id (ground-atom (arg 2) s "card"))
        (hash-set! (session-env sess) name
                   ((if (eq? f 'add) deck-add deck-remove) d k id))
        (list s)]
       [((finalize 1))
        (define name (ground-atom (arg 0) s "deck"))
        (define d (lookup sess name))
        (unless (deck? d) (pdl-fail "~a is a partial deck and cannot be finalized" name))
        (hash-set! (session-env sess) name (deck-finalize d))
        (list s)]
       [((prob 4)) (solve-prob sess args s)]
       [((> 2) (>= 2) (< 2) (=< 2)) (solve-compare f args s)]
       [else
        (if (eq? f 'partial)
            (solve-partial sess args s)
            (pdl-fail "unknown predicate ~a/~a" f n))])]))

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
  (define w (walk t s))
  (cond [(var? w) (pdl-fail "comparison needs both sides bound, but ~a is unbound (put the goal that binds it earlier in the query)" (var-name w))]
        [(pval? w) (pval-q w)]
        [(and (number? w) (exact? w)) w]
        [else (pdl-fail "cannot compare ~a: expected a number or probability" w)]))

(define (solve-compare op args s)
  (define l (compare-value (car args) s))
  (define r (compare-value (cadr args) s))
  (define ok? (case op [(>) (> l r)] [(>=) (>= l r)] [(<) (< l r)] [(=<) (<= l r)]))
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
  (define kind (ground-atom (cadr args) s "query kind"))
  (unless (memq kind '(raw_seven kept_seven))
    (pdl-fail "unknown observation ~a; supported: raw_seven, kept_seven" kind))
  (define ev (walk (caddr args) s))
  (unless (and (cmp? ev) (eq? (cmp-f ev) 'in_hand) (= 1 (length (cmp-args ev))))
    (pdl-fail "unsupported event; milestone 1 supports in_hand(Card) only"))
  (define target (ground-atom (car (cmp-args ev)) s "in_hand card"))
  (define tc (need-card target))
  (define subject (lookup sess name))
  (define-values (n a b)
    (cond
      [(deck? subject)
       (unless (eq? (deck-status subject) 'final)
         (pdl-fail "~a is a draft; finalize it before asking probabilities" name))
       (values (deck-size subject) (deck-name-count subject target) (deck-basic-count subject))]
      [else
       (let loop ([p subject])
         (cond
           [(not (partial-size p)) (loop (partial-add-constraint p (ask-for (format "final deck size of ~a" name))))]
           [(not (hash-has-key? (partial-counts p) target))
            (loop (partial-add-constraint p (ask-for (format "copies of ~a in ~a" target name))))]
           [(and (eq? kind 'kept_seven) (not (partial-basics p)))
            (loop (partial-add-constraint p (ask-for (format "total Basic count in ~a" name))))]
           [else (values (partial-size p) (hash-ref (partial-counts p) target) (partial-basics p))]))]))
  (define q
    (if (eq? kind 'raw_seven)
        (raw-seven-prob n a)
        (kept-seven-prob n a b (basic-pokemon? tc))))
  (define s1 (unify (cadddr args) (pval q) s))
  (if s1 (list s1) '()))

;; ---- output -------------------------------------------------------------
(define (show-value v)
  (cond [(symbol? v) (symbol->string v)]
        [(pval? v) (format "~a  (~a)" (pval-q v) (format-percent (pval-q v)))]
        [else (format "~a" v)]))

(define (query-vars goals)
  (define seen '())
  (define (walk-t t)
    (cond [(var? t) (unless (or (member (var-name t) seen) (string=? (substring (var-name t) 0 1) "_"))
                      (set! seen (append seen (list (var-name t)))))]
          [(cmp? t) (for-each walk-t (cmp-args t))]))
  (for-each walk-t goals)
  seen)

(define (run-query-string sess line)
  (define goals (parse-query line))
  (define vars (query-vars goals))
  (define sols
    (for/fold ([ss (list (hash))]) ([g (in-list goals)])
      (append-map (lambda (s) (solve sess g s)) ss)))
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

;; ---- loop ---------------------------------------------------------------
(define (run-repl #:session [sess (make-session)])
  (define in (current-input-port))
  (define tty? (terminal-port? in))
  (let loop ()
    (when tty? (display "?- ") (flush-output))
    (define line (read-line in))
    (cond
      [(eof-object? line) (unless tty? (void)) (newline)]
      [(regexp-match? #px"^\\s*(%.*)?$" line) (loop)]
      [(regexp-match? #px"^\\s*halt\\s*\\.\\s*$" line) (void)]
      [else
       (unless tty? (printf "?- ~a\n" line))
       (with-handlers ([exn:pdl? (lambda (e) (printf "error: ~a\n" (exn-message e)))]
                       [exn:fail? (lambda (e) (printf "internal error: ~a\n" (exn-message e)))])
         (run-query-string sess line))
       (loop)])))
