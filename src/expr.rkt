#lang racket/base
;; Expressions over a finalized deck: card filters, counts, exact hand
;; and Prize probabilities for Boolean events over filters, attack/Energy primitives,
;; finite quantifiers, named metrics. Everything is exact rational arithmetic.
(require racket/list racket/string
         "errors.rkt" "catalog.rkt" "deck.rkt" "parse.rkt" "prob.rkt")
(provide (struct-out pval) (struct-out opening-pval) (struct-out ctx)
         filter->pred deck-count-matching eval-expr check-expr
         event-prob event-pval current-opening-check current-count-read prize-observation?
         subst-term draw-count-of-observation unwrap-num)

;; A probability result, so the REPL can show exact fraction + rounded percent.
(struct pval (q) #:transparent)
(struct opening-pval pval (check-id) #:transparent)
;; When enabled for a query, receives the resolved wire request and Racket outcome.
;; The callback returns the ID to attach to the probability value.
(define current-opening-check (make-parameter #f))
(define current-count-read (make-parameter #f))
;; deck: the FinalDeck being evaluated; metrics: hasheq name -> (list params body)
(struct ctx (deck metrics))

(define (unwrap-num v) (if (pval? v) (pval-q v) v))

;; ---- term substitution (for metric parameters and quantifier variables) ---
(define (subst-term t env) ; env: hash var-name(string) -> term
  (cond [(var? t) (hash-ref env (var-name t) t)]
        [(cmp? t) (cmp (cmp-f t) (map (lambda (a) (subst-term a env)) (cmp-args t)))]
        [else t]))

;; ---- card filters ------------------------------------------------------
(define category-filters '(pokemon trainer energy))
(define stage-filters '(basic stage1 stage2))
(define trainer-filters '(supporter item stadium))

(define (bad-filter t [evidence (list (if (symbol? t) 'unknown-name 'invalid-filter) t)])
  (pdl-fail/at evidence
               "unknown card name or filter `~a`; use a card name, pokemon/trainer/energy, basic/stage1/stage2, supporter/item/stadium, basic_energy, special_energy, rulebox, type(T), hp_at_most(N), pre(Card), or and/or/not of those"
               (term->string t)))

(define (filter->pred t)
  (cond
    [(var? t) (pdl-fail/at (list 'term t) "filter has an unbound variable ~a" (var-name t))]
    [(symbol? t)
     (cond
       [(memq t category-filters) (lambda (c) (eq? (card-category c) t))]
       [(eq? t 'basic) basic-pokemon?]
       [(memq t '(stage1 stage2)) (lambda (c) (and (eq? (card-category c) 'pokemon) (eq? (card-stage c) t)))]
       [(memq t trainer-filters) (lambda (c) (and (eq? (card-category c) 'trainer) (eq? (card-subcategory c) t)))]
       [(eq? t 'basic_energy) basic-energy?]
       [(eq? t 'special_energy) (lambda (c) (eq? (card-subcategory c) 'special-energy))]
       [(eq? t 'rulebox) (lambda (c) (and (card-rulebox c) #t))]
       [(lookup-name t) (lambda (c) (eq? (card-name-id c) t))]
       [(lookup-card t) (pdl-fail "`~a` is a printing of ~a; use the card name ~a in filters" t (card-name-id (lookup-card t)) (card-name-id (lookup-card t)))]
       [else (bad-filter t)])]
    [(cmp? t)
     (define a (cmp-args t))
     (case (cmp-f t)
       [(and) (let ([ps (map filter->pred a)]) (lambda (c) (andmap (lambda (p) (p c)) ps)))]
       [(or) (let ([ps (map filter->pred a)]) (lambda (c) (ormap (lambda (p) (p c)) ps)))]
       [(not) (unless (= 1 (length a)) (bad-filter t))
              (let ([p (filter->pred (car a))]) (lambda (c) (not (p c))))]
       [(type) (unless (and (= 1 (length a)) (symbol? (car a))) (bad-filter t))
               (let ([ty (car a)]) (lambda (c) (eq? (card-energy-type c) ty)))]
       [(hp_at_most) (unless (and (= 1 (length a)) (exact-integer? (car a))) (bad-filter t))
                     (let ([n (car a)])
                       (lambda (c)
                         (when (and (eq? (card-category c) 'pokemon) (not (card-hp c)))
                           (pdl-fail "coverage error: ~a ~a has no HP recorded in the catalog, so hp_at_most(~a) cannot be decided" (card-name c) (or (card-printing c) (card-id c)) n))
                         (and (card-hp c) (<= (card-hp c) n))))]
       [(pre) (unless (and (= 1 (length a)) (symbol? (car a))) (bad-filter t))
              (unless (lookup-name (car a)) (bad-filter t (list 'unknown-name (car a))))
              (let* ([x (lookup-name (car a))] [prev (card-evolves-from x)])
                (when (eq? (evolution-status x) 'unresolved)
                  (pdl-fail "coverage error: the evolution predecessor of ~a is unresolved in the catalog (~a), so pre(~a) cannot be computed; refusing to report 0 (see data/catalog/COVERAGE.md)"
                            (card-name x) (if prev (format "the source names `~a`, which is not a card here" prev) "no predecessor is recorded") (car a)))
                (lambda (c) (and prev (eq? (card-name-id c) prev))))]
       [else (bad-filter t)])]
    [else (bad-filter t)]))

;; copies in the deck of cards (any printing) matching the filter term
(define (deck-count-matching d t)
  (define p (filter->pred t))
  (define record (current-count-read))
  (define matched '())
  (define total
    (for/sum ([(id n) (in-hash (deck-rows d))] #:when (p (card-or-fail id)))
      (when record (set! matched (cons (cons id n) matched)))
      n))
  (when record (record (deck-name d) t matched))
  total)

;; ---- hand events: exact multivariate-hypergeometric enumeration ----------
(define (draw-count-of-observation obs N)
  (cond [(memq obs '(raw_seven kept_seven)) 7]
        [(and (cmp? obs) (eq? (cmp-f obs) 'draw) (= 1 (length (cmp-args obs))))
         (define k (car (cmp-args obs)))
         (unless (and (exact-integer? k) (<= 0 k N))
           (pdl-fail/at (list 'term obs) "draw(~a) rejected: the draw count must be an integer from 0 through the deck size ~a" k N))
         k]
        [else (pdl-fail/at (list 'term obs) "unknown observation `~a`; supported: raw_seven, kept_seven, draw(K), prizes, prizes(HandEvent)" (term->string obs))]))

(define (prize-observation? obs)
  (or (eq? obs 'prizes)
      (and (cmp? obs) (eq? (cmp-f obs) 'prizes) (= (length (cmp-args obs)) 1))))

;; Compile the evaluator and wire event together, sharing a single atom index.
(define (compile-event ev [atoms '()] [presence 'in_hand])
  (define zone (if (eq? presence 'in_prizes) "Prize" "hand"))
  (define (atom-index f)
    (or (for/first ([a (in-list atoms)] [i (in-naturals)] #:when (equal? a f)) i)
        (begin (set! atoms (append atoms (list f))) (sub1 (length atoms)))))
  (define (threshold k ev)
    (unless (and (exact-integer? k) (>= k 0))
      (pdl-fail "event `~a` rejected: threshold must be a nonnegative integer, got ~a" (term->string ev) (term->string k)))
    k)
  (define (test-threshold op compare k filter)
    (define i (atom-index filter))
    (values (lambda (tot) (compare (vector-ref tot i) k))
            (hasheq 'op op 'k k 'atom i)))
  (define (comp e)
    (cond
      [(eq? e 'true) (values (lambda (tot) #t) (hasheq 'op "true"))]
      [(eq? e 'false) (values (lambda (tot) #f) (hasheq 'op "false"))]
      [(cmp? e)
       (define a (cmp-args e))
       (case (cmp-f e)
         [(in_hand in_prizes)
          (unless (eq? (cmp-f e) presence)
            (pdl-fail "use ~a(Filter) in a ~a event" presence zone))
          (unless (= 1 (length a)) (pdl-fail "~a takes one filter" presence))
          (test-threshold "atLeast" >= 1 (car a))]
         [(at_least at_most exactly)
          (define op (cmp-f e))
          (unless (= 2 (length a)) (pdl-fail "~a takes (K, Filter)" op))
          (define k (threshold (car a) e))
          (case op
            [(at_least) (test-threshold "atLeast" >= k (cadr a))]
            [(at_most) (test-threshold "atMost" <= k (cadr a))]
            [(exactly) (test-threshold "exactly" = k (cadr a))])]
         [(and or)
          (define and? (eq? (cmp-f e) 'and))
          (define combine (if and? andmap ormap))
          (define op (if and? "and" "or"))
          (define-values (fs wires)
            (for/lists (fs wires) ([operand (in-list a)]) (comp operand)))
          (values (lambda (tot) (combine (lambda (f) (f tot)) fs))
                  (if (null? wires)
                      (hasheq 'op (if and? "true" "false"))
                      (for/fold ([left (car wires)]) ([right (in-list (cdr wires))])
                        (hasheq 'op op 'args (list left right)))))]
         [(not) (unless (= 1 (length a)) (pdl-fail "not takes one event"))
                (define-values (f wire) (comp (car a)))
                (values (lambda (tot) (not (f tot))) (hasheq 'op "not" 'event wire))]
         [else (pdl-fail "unsupported ~a event `~a`; use ~a, at_least, at_most, exactly, and, or, not" zone (term->string e) presence)])]
      [else (pdl-fail "unsupported ~a event `~a`" zone (term->string e))]))
  (define-values (f wire) (comp ev))
  (values atoms f wire))

(define (group-event-printings deck atoms capture?)
  (define preds (map filter->pred atoms))
  ;; Each class groups printings with identical membership across all atoms.
  (define classes (make-hash))
  (define wire-rows
    (for/fold ([rows '()]) ([e (in-list (deck-printing-entries deck))])
      (define id (car e))
      (define qty (cdr e))
      (define c (card-or-fail id))
      (define sig (map (lambda (p) (and (p c) #t)) preds))
      (hash-update! classes sig (lambda (n) (+ n qty)) 0)
      (if capture?
          (cons (hasheq 'id (symbol->string id)
                        'qty qty
                        'flags (list->string (map (lambda (hit?) (if hit? #\1 #\0)) sig)))
                rows)
          rows)))
  (values (sort (hash->list classes) > #:key cdr) (reverse wire-rows)))

;; Preserve the parsed operators, thresholds and operand order. This pass takes
;; the substituted DSL term and the deck, independently of compile-event's
;; predicate, atom table and signature bits.
(define (hand-source deck event)
  (define cards
    (for/list ([entry (in-list (deck-printing-entries deck))])
      (card-or-fail (car entry))))
  (define catalog
    (for/list ([c (in-list cards)])
      (hasheq 'id (symbol->string (card-id c))
              'name (symbol->string (card-name-id c))
              'category (symbol->string (card-category c))
              'subcategory (if (card-subcategory c) (symbol->string (card-subcategory c)) ""))))
  (define (selector term)
    (define label (term->string term))
    (cond
      [(memq term category-filters) (hasheq 'kind "category" 'label label)]
      [(memq term trainer-filters) (hasheq 'kind "trainerKind" 'label label)]
      [(and (symbol? term) (not (memq term '(basic stage1 stage2 basic_energy special_energy rulebox))))
       (hasheq 'kind "name" 'label label)]
      [else
       (define matches? (filter->pred term))
       (hasheq 'kind "rows" 'label label
               'rows (for/list ([c (in-list cards)] [i (in-naturals)] #:when (matches? c)) i))]))
  (define (walk e)
    (define op (if (cmp? e) (cmp-f e) e))
    (define args (if (cmp? e) (cmp-args e) '()))
    (hasheq 'op (symbol->string op)
            'args (case op
                    [(true false) '()]
                    [(and or not) (map walk args)]
                    [(in_hand) (map selector args)]
                    [(at_least at_most exactly) (list (car args) (selector (cadr args)))])))
  (values (walk event) catalog))

(define (resolve-event deck obs ev capture?)
  (define kept? (eq? obs 'kept_seven))
  (define-values (atoms0 f wire) (compile-event ev))
  (define atoms (if kept? (append atoms0 (list 'basic)) atoms0))
  (define keep-idx (and kept? (length atoms0)))
  (define-values (classes wire-rows) (group-event-printings deck atoms capture?))
  (define request
    (and capture?
         (let-values ([(source catalog) (hand-source deck ev)])
           (hasheq 'atoms (map term->string atoms)
                   'printings wire-rows 'catalog catalog 'sourceEvent source
                   'observation
                   (cond [kept? (hasheq 'kind "kept_seven" 'basic keep-idx)]
                         [(eq? obs 'raw_seven) (hasheq 'kind "raw_seven")]
                         [else (hasheq 'kind "draw" 'k (car (cmp-args obs)))])
                   'event wire))))
  (values classes f (length atoms) keep-idx request))

;; Draw validation precedes event compilation. Optionally check a resolved
;; oversized draw while keeping its public diagnostic even if capture fails.
(define (capture-oversized-draw deck obs ev size check)
  (when (and check (cmp? obs) (eq? (cmp-f obs) 'draw)
             (= 1 (length (cmp-args obs)))
             (exact-integer? (car (cmp-args obs))) (> (car (cmp-args obs)) size))
    (with-handlers ([exn:fail? void])
      (define-values (_classes _f _na _keep-idx request) (resolve-event deck obs ev #t))
      (check request (hasheq 'status "oversizedDraw")))))

;; A composition contributes one binomial factor per printing class. The
;; visitor sees the selector totals and can also inspect the remaining masses.
(define (for-draws classes atom-count size visit #:remaining? [remaining? #f])
  (define sizes (list->vector (map cdr classes)))
  (define n (vector-length sizes))
  (define selectors
    (list->vector
     (for/list ([class (in-list classes)])
       (for/list ([hit? (in-list (car class))] [idx (in-naturals)] #:when hit?) idx))))
  (define capacity (make-vector (add1 n) 0))
  (for ([i (in-range (sub1 n) -1 -1)])
    (vector-set! capacity i (+ (vector-ref sizes i) (vector-ref capacity (add1 i)))))
  (define totals (make-vector atom-count 0))
  (define remaining (and remaining? (make-vector n 0)))
  (define (walk i r weight)
    (cond
      [(= i n)
       (when (zero? r) (visit totals weight remaining))]
      [else
       (define sz (vector-ref sizes i))
       (define flags (vector-ref selectors i))
       (for ([x (in-range (max 0 (- r (vector-ref capacity (add1 i))))
                          (add1 (min sz r)))])
         (when remaining (vector-set! remaining i (- sz x)))
         (for ([a (in-list flags)]) (vector-set! totals a (+ (vector-ref totals a) x)))
         (walk (add1 i) (- r x) (* weight (choose sz x)))
         (for ([a (in-list flags)]) (vector-set! totals a (- (vector-ref totals a) x))))]))
  (walk 0 size 1))

(define (run-hand-prob deck obs ev check)
  (define N (deck-size deck))
  (capture-oversized-draw deck obs ev N check)
  (define K (draw-count-of-observation obs N))
  (define kept? (eq? obs 'kept_seven))
  (define-values (classes f na keep-idx request) (resolve-event deck obs ev check))
  (define num 0)
  (define keep 0)
  (for-draws classes na K
             (lambda (totals weight _remaining)
               (when (or (not kept?) (positive? (vector-ref totals keep-idx)))
                 (set! keep (+ keep weight))
                 (when (f totals) (set! num (+ num weight))))))
  (when (and kept? (zero? keep))
    (when check (check request (hasheq 'status "zeroKeptMass")))
    (pdl-fail "keep condition has probability 0: the deck has no Basic Pokémon, so every opening seven is a mulligan and the conditional probability is undefined"))
  (define q (/ num (if kept? keep (choose N K))))
  (values q (and check (check request (hasheq 'status "ok" 'fraction (number->string q))))))

(define (run-prize-prob deck obs ev check)
  (define hand-size 7)
  (define prize-size 6)
  (define size (deck-size deck))
  (define basics (deck-basic-count deck))
  (unless (>= size (+ hand-size prize-size))
    (pdl-fail "Prize probability is undefined: the deck cannot supply a seven-card hand and six Prize cards"))
  (define-values (prize-atoms prize-event? prize-wire) (compile-event ev '() 'in_prizes))
  (define-values (atoms hand-condition? hand-wire)
    (if (cmp? obs)
        (compile-event (car (cmp-args obs)) prize-atoms)
        (values prize-atoms #f #f)))
  (define keep-idx (length atoms))
  (define all-atoms (append atoms (list 'basic)))
  (define atom-count (length all-atoms))
  (define-values (classes wire-rows) (group-event-printings deck all-atoms check))
  (define request
    (and check
         (hasheq 'atoms (map term->string all-atoms)
                 'event prize-wire
                 'printings wire-rows
                 'observation (if hand-wire
                                  (hasheq 'kind "prizes" 'basic keep-idx 'handEvent hand-wire)
                                  (hasheq 'kind "prizes" 'basic keep-idx)))))
  (define (kept-mass available available-basics)
    (- (choose available hand-size) (choose (- available available-basics) hand-size)))
  (define (conditioned-hand-mass draw-classes)
    (define mass 0)
    (for-draws draw-classes atom-count hand-size
               (lambda (totals weight _remaining)
                 (when (and (positive? (vector-ref totals keep-idx)) (hand-condition? totals))
                   (set! mass (+ mass weight)))))
    mass)
  (when (zero? basics)
    (when check (check request (hasheq 'status "zeroKeptMass")))
    (pdl-fail "Prize probability is undefined: no opening seven can be kept because the deck has no Basic Pokémon"))
  (define eligible (if hand-condition? (conditioned-hand-mass classes) (kept-mass size basics)))
  (when (zero? eligible)
    (when check (check request (hasheq 'status "zeroConditionedMass")))
    (pdl-fail "Prize probability is undefined: no kept opening seven satisfies ~a"
              (term->string (car (cmp-args obs)))))
  ;; Every eligible hand has the same number of Prize sets from its remainder.
  ;; To count winning pairs efficiently, enumerate matching Prize sets and
  ;; multiply each by the number of eligible hands left in its complement.
  (define wins 0)
  (for-draws classes atom-count prize-size
             (lambda (totals weight remaining)
               (when (prize-event? totals)
                 (define hands
                   (if hand-condition?
                       (conditioned-hand-mass
                        (for/list ([class (in-list classes)] [qty (in-vector remaining)] #:when (positive? qty))
                          (cons (car class) qty)))
                       (kept-mass (- size prize-size) (- basics (vector-ref totals keep-idx)))))
                 (set! wins (+ wins (* weight hands)))))
             #:remaining? (and hand-condition? #t))
  (define q (/ wins (* eligible (choose (- size hand-size) prize-size))))
  (values q (and check (check request (hasheq 'status "ok" 'fraction (number->string q))))))

(define (run-event-prob deck obs ev check)
  ((if (prize-observation? obs) run-prize-prob run-hand-prob) deck obs ev check))

(define (event-prob deck obs ev)
  (define-values (q _id) (run-event-prob deck obs ev #f))
  q)

;; The hook receives the name of the deck the answer was computed on, so a result is tied to
;; the deck that produced it and two decks with identical cards never share one check.
(define (event-pval deck obs ev)
  (define hook (current-opening-check))
  (define-values (q id)
    (run-event-prob deck obs ev (and hook (lambda (request answer) (hook request answer (deck-name deck))))))
  (if id (opening-pval q id) (pval q)))

;; ---- attack / Energy primitives ------------------------------------------
(define (find-attack cname aname)
  (define c (lookup-name cname))
  (unless c (pdl-fail/at (list 'unknown-name cname) "unknown card `~a`" cname))
  (define a (assq aname (card-attacks c)))
  (unless a (pdl-fail "~a has no attack `~a` in the catalog slice (known: ~a)" (card-name c) aname
                      (string-join (map (lambda (x) (symbol->string (car x))) (card-attacks c)) ", ")))
  (cadr a))

(define (compatible-energy deck cname aname)
  (define cost (find-attack cname aname))
  (define colored (filter (lambda (x) (not (eq? x 'colorless))) cost))
  (define any? (and (memq 'colorless cost) #t))
  (for/sum ([(id n) (in-hash (deck-rows deck))])
    (define c (card-or-fail id))
    (cond
      [(not (eq? (card-category c) 'energy)) 0]
      [(eq? (card-energy-effect c) 'conditional)
       (pdl-fail "coverage error: ~a has a conditional Energy effect that is not modeled, so the compatible-Energy count for ~a's ~a in deck ~a cannot be computed"
                 (card-name c) cname aname (deck-name deck))]
      [(basic-energy? c) (if (or any? (memq (card-energy-type c) colored)) n 0)]
      [else (pdl-fail "coverage error: ~a is a Special Energy with no Energy model" (card-name c))])))

;; ---- evaluation --------------------------------------------------------------
(define (type-name v)
  (cond [(pval? v) "Probability"] [(boolean? v) "Bool"] [(number? v) "number"]
        [(symbol? v) "card name"] [else "value"]))

(define (num-of v e)
  (cond [(pval? v) (pval-q v)]
        [(and (number? v) (exact? v)) v]
        [else (pdl-fail "type error in `~a`: expected a number or Probability, got a ~a (~a)"
                        (term->string e) (type-name v) (if (symbol? v) v v))]))
(define (bool-of v e)
  (unless (boolean? v)
    (pdl-fail "type error in `~a`: expected Bool, got a ~a" (term->string e) (type-name v)))
  v)

(define (eval-expr t c)
  (define d (ctx-deck c))
  (define (ev x) (eval-expr x c))
  (cond
    [(or (number? t) (pval? t)) t]
    [(eq? t 'true) #t]
    [(eq? t 'false) #f]
    [(var? t) (pdl-fail "unbound variable ~a in expression" (var-name t))]
    [(symbol? t) t]
    [(cmp? t)
     (define a (cmp-args t))
     (define (arity n) (unless (= n (length a)) (pdl-fail "`~a` takes ~a argument(s)" (cmp-f t) n)))
     (case (cmp-f t)
       [(count) (arity 1) (deck-count-matching d (car a))]
       [(distinct) (arity 1)
                   (length (matching-names d (car a)))]
       [(prob) (arity 2) (event-pval d (car a) (cadr a))]
       [(value) (arity 1) (eval-metric (car a) c)]
       [(compatible_energy) (arity 2) (compatible-energy d (car a) (cadr a))]
       [(attack_cost) (arity 2) (length (find-attack (car a) (cadr a)))]
       [(+ - *) (arity 2)
        (let ([x (num-of (ev (car a)) (car a))] [y (num-of (ev (cadr a)) (cadr a))])
          (case (cmp-f t) [(+) (+ x y)] [(-) (- x y)] [else (* x y)]))]
       [(/) (arity 2)
        (let ([x (num-of (ev (car a)) (car a))] [y (num-of (ev (cadr a)) (cadr a))])
          (when (zero? y)
            (pdl-fail/at (list 'denominator t) "division by zero in `~a` for deck ~a (denominator `~a` is 0)"
                      (term->string t) (deck-name d) (term->string (cadr a))))
          (/ x y))]
       [(> >= < =< =:=) (arity 2)
        (let ([x (num-of (ev (car a)) (car a))] [y (num-of (ev (cadr a)) (cadr a))])
          (case (cmp-f t) [(>) (> x y)] [(>=) (>= x y)] [(<) (< x y)] [(=<) (<= x y)] [else (= x y)]))]
       [(and) (andmap (lambda (x) (bool-of (ev x) x)) a)]
       [(or) (ormap (lambda (x) (bool-of (ev x) x)) a)]
       [(not) (arity 1) (not (bool-of (ev (car a)) (car a)))]
       [(all some)
        (arity 3)
        (unless (var? (car a)) (pdl-fail "`~a` needs a variable as its first argument" (cmp-f t)))
        (define names (matching-names d (cadr a)))
        (define (holds? nm)
          (bool-of (ev (subst-term (caddr a) (hash (var-name (car a)) nm))) (caddr a)))
        (if (eq? (cmp-f t) 'all) (andmap holds? names) (ormap holds? names))]
       [else (pdl-fail "unknown function `~a/~a` in expression `~a`" (cmp-f t) (length a) (term->string t))])]
    [else (pdl-fail "cannot evaluate `~a`" t)]))

;; distinct card names in the deck with at least one printing matching the filter
(define (matching-names d f)
  (define p (filter->pred f))
  (sort (remove-duplicates
         (for/list ([e (in-list (deck-printing-entries d))] #:when (p (card-or-fail (car e))))
           (card-name-id (card-or-fail (car e)))))
        symbol<?))

(define (eval-metric m c)
  (define-values (name args)
    (cond [(symbol? m) (values m '())]
          [(cmp? m) (values (cmp-f m) (cmp-args m))]
          [else (pdl-fail "value(...) needs a metric name, got `~a`" (term->string m))]))
  (define def (hash-ref (ctx-metrics c) name
                        (lambda () (pdl-fail "unknown metric `~a`; define it with metric(~a, <expression>)" name name))))
  (define params (car def))
  (unless (= (length params) (length args))
    (pdl-fail "metric ~a takes ~a argument(s), got ~a" name (length params) (length args)))
  (define env (for/hash ([p (in-list params)] [a (in-list args)]) (values p a)))
  (eval-expr (subst-term (cadr def) env) c))

;; ---- static check at definition time ----------------------------------------
;; Returns the kind of the expression: 'num | 'bool | 'name. Raises on ill-typed
;; or unknown forms, so bad programs fail before producing strategic output.
(define (check-expr t metrics [bound '()])
  (define (k x) (check-expr x metrics bound))
  (define (want kind x what)
    (define got (k x))
    (unless (eq? got kind)
      (pdl-fail "type error in `~a`: ~a expects ~a, but `~a` is ~a" what what
                (if (eq? kind 'num) "a number/Probability" "a Bool")
                (term->string x)
                (case got [(name) "a card name"] [(num) "a number/Probability"] [else "a Bool"]))))
  (cond
    [(or (number? t) (pval? t)) 'num]
    [(memq t '(true false)) 'bool]
    [(var? t) (if (member (var-name t) bound) 'name (pdl-fail "unbound variable ~a in `~a`" (var-name t) (term->string t)))]
    [(symbol? t) 'name]
    [(cmp? t)
     (define a (cmp-args t))
     (define f (cmp-f t))
     (define (arity n) (unless (= n (length a)) (pdl-fail "`~a` takes ~a argument(s) in `~a`" f n (term->string t))))
     (case f
       [(count distinct) (arity 1) 'num]
       [(prob) (arity 2) 'num]
       [(value) (arity 1)
                (let ([nm (if (cmp? (car a)) (cmp-f (car a)) (car a))])
                  (unless (and (symbol? nm) (hash-has-key? metrics nm))
                    (pdl-fail "unknown metric `~a` in `~a`" (term->string (car a)) (term->string t))))
                'num]
       [(compatible_energy attack_cost) (arity 2) 'num]
       [(+ - * /) (arity 2) (want 'num (car a) f) (want 'num (cadr a) f) 'num]
       [(> >= < =< =:=) (arity 2) (want 'num (car a) f) (want 'num (cadr a) f) 'bool]
       [(and or) (for ([x (in-list a)]) (want 'bool x f)) 'bool]
       [(not) (arity 1) (want 'bool (car a) f) 'bool]
       [(all some) (arity 3)
        (unless (var? (car a)) (pdl-fail "`~a` needs a variable as its first argument" f))
        (check-expr (caddr a) metrics (cons (var-name (car a)) bound))
        (want* 'bool (caddr a) metrics (cons (var-name (car a)) bound) f)
        'bool]
       [else (pdl-fail "unknown function `~a/~a` in `~a`" f (length a) (term->string t))])]
    [else (pdl-fail "cannot check `~a`" t)]))

(define (want* kind x metrics bound what)
  (define got (check-expr x metrics bound))
  (unless (eq? got kind)
    (pdl-fail "type error in `~a`: ~a expects a Bool body, but `~a` is not one" what what (term->string x))))
