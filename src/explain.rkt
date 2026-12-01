#lang racket/base
;; Annotated pretty-printer for the query UI.
;;
;; Input: a query string (parsed by parse.rkt with source spans) and a session. Output: a
;; description that the web renderer animates without knowing any query form:
;;
;;   terms     every meaningful occurrence, in source order: a stable id (its path in the
;;             parse tree, so two occurrences of the same card are distinct), its source span,
;;             a role (colour), its English phrase, and its typed edits (legal alternatives
;;             with the phrase each would produce).
;;   sentence  the same phrases in natural English order: a list of {t: text} glue and
;;             {ref: id} references, each term referenced exactly once.
;;   result    the structured evaluation: variable bindings (exact values and display text),
;;             true/false, printed engine output (reports, estimates), or the engine's error.
;;
;; Output variables are bound to evaluated values: with exactly one solution the variable's
;; phrase is its value (28.48%); with several, the phrase is the variable and the rows list
;; every solution; after an engine error the phrase is "undefined".
(require racket/list racket/string racket/port racket/match json
         "errors.rkt" "parse.rkt" "catalog.rkt" "deck.rkt" "expr.rkt" "importer.rkt"
         "repl.rkt" "engine-goals.rkt" "engine.rkt" "pilot.rkt" "lean-check.rkt")
(provide explain-request explain-main describe-query)

;; ---------------------------------------------------------------------------------------
;; text helpers
(define (typo s) (regexp-replace* #rx"'" s "’"))
(define (humanize x) (string-join (string-split (format "~a" x) "_") " "))
(define (capitalize s) (if (string=? s "") s (string-append (string-upcase (substring s 0 1)) (substring s 1))))
(define (card-label id)
  (define c (and (symbol? id) (lookup-name id)))
  (if c (typo (card-name c)) (humanize id)))
(define (copies n) (if (= n 1) "1 copy" (format "~a copies" n)))

;; exact rational -> fixed decimals, half up, for display only
(define (fixed q digits)
  (define scale (expt 10 digits))
  (define neg? (negative? q))
  (define scaled (floor (+ (* (abs q) scale) 1/2)))
  (define-values (ip fp) (quotient/remainder scaled scale))
  (define fs (number->string fp))
  (string-append (if (and neg? (positive? scaled)) "−" "") (number->string ip)
                 (if (zero? digits) "" (string-append "." (make-string (- digits (string-length fs)) #\0) fs))))
(define (pct-text q) (string-append (fixed (* 100 q) 2) "%"))
(define (num-text q)
  (cond [(exact-integer? q) (number->string q)]
        [(and (exact? q) (rational? q)) (format "~a (≈ ~a)" q (fixed q 4))]
        [else (format "~a" q)]))
;; a literal fraction inside a probability context reads as a percentage
(define (literal-text q prob?)
  (cond [(and prob? (exact? q) (rational? q) (<= 0 q 1) (not (exact-integer? q)))
         (if (integer? (* 100 q)) (format "~a%" (* 100 q)) (pct-text q))]
        [(and (exact? q) (rational? q) (not (exact-integer? q))) (number->string q)]
        [else (number->string q)]))

(define (value-display v)
  (cond [(pval? v) (pct-text (pval-q v))]
        [(symbol? v) (card-label v)]
        [(boolean? v) (if v "true" "false")]
        [(number? v) (num-text v)]
        [else (format "~a" v)]))
(define (value-exact v)
  (cond [(pval? v) (number->string (pval-q v))]
        [(symbol? v) (symbol->string v)]
        [(boolean? v) (if v "true" "false")]
        [(number? v) (number->string v)]
        [else (format "~a" v)]))
(define (value-kind v)
  (cond [(pval? v) "probability"] [(symbol? v) "atom"] [(boolean? v) "bool"] [(number? v) "number"] [else "value"]))

;; ---------------------------------------------------------------------------------------
;; description context
(struct cx (src sess sol failed? [terms #:mutable] [prob-vars #:auto #:mutable]))
(define text-mode (make-parameter #f))   ; #t: build plain text, register no terms

(define (sub path i) (format "~a.~a" path i))
(define (head-id path) (string-append path ".f"))

;; parts: strings and (hasheq 'ref id); nested lists are flattened by `P`
(define (P . xs)
  (let loop ([xs xs])
    (cond [(null? xs) '()]
          [(list? (car xs)) (append (loop (car xs)) (loop (cdr xs)))]
          [(not (car xs)) (loop (cdr xs))]
          [else (cons (car xs) (loop (cdr xs)))])))
(define (parts->text ps)
  (apply string-append (for/list ([p ps]) (if (string? p) p (hash-ref p 'phrase)))))

;; Register a term; returns its parts. In text mode returns just the phrase.
(define (term! c id start end role phrase #:edits [edits '()] #:value [value #f])
  (cond
    [(text-mode) (list phrase)]
    [else
     (set-cx-terms! c (cons (hasheq 'id id 'start start 'end end
                                    'text (substring (cx-src c) start end)
                                    'role role 'phrase phrase 'edits edits
                                    'value (or value (json-null)))
                            (cx-terms c)))
     (list (hasheq 'ref id 'phrase phrase))]))
(define (node-term! c n id role phrase #:edits [edits '()] #:value [value #f])
  (term! c id (node-start n) (node-end n) role phrase #:edits edits #:value value))
(define (head-term! c n path role phrase)
  (term! c (head-id path) (node-head-start n) (node-head-end n) role phrase))

;; an edit slot over node n; options: list of (list text label note [disabled-reason])
;; An option with a reason is shown but cannot be chosen (a list that is not ready yet).
(define (edit c n label options)
  (define cur (substring (cx-src c) (node-start n) (node-end n)))
  (define opts
    (for/list ([o options])
      (define base (hasheq 'text (car o) 'label (cadr o) 'note (caddr o) 'current (equal? (car o) cur)))
      (if (and (pair? (cdddr o)) (cadddr o)) (hash-set base 'disabled (cadddr o)) base)))
  (define opts2 (if (ormap (lambda (o) (hash-ref o 'current)) opts)
                    opts
                    (cons (hasheq 'text cur 'label cur 'note "current" 'current #t) opts)))
  (if (not (for/or ([o opts2]) (not (hash-ref o 'current)))) #f
      (hasheq 'label label 'start (node-start n) 'end (node-end n) 'options opts2)))
(define (edits . es) (filter values es))

;; ---------------------------------------------------------------------------------------
;; session data for legal alternatives
(define (env c) (session-env (cx-sess c)))
(define (bound c t) ; resolve a variable through the solution (if any)
  (if (and (var? t) (cx-sol c)) (hash-ref (cx-sol c) (var-name t) t) t))
(define (deck-of c t)
  (define d (and (symbol? (bound c t)) (hash-ref (env c) (bound c t) #f)))
  (and (deck? d) d))
;; Extra named decks sent with a request (the story library, the player's own list): friendly
;; labels and notes for their phrases and choices, and an optional restriction of the deck slot's
;; choices to the decks the question is about (the preloaded riley is otherwise always offered).
(define deck-labels (make-parameter (hasheq)))
(define deck-notes (make-parameter (hasheq)))
(define deck-choices (make-parameter #f))
;; Library decks are registered by name and text and imported only when a query names one, so the
;; deck slot can offer a whole collection without importing it on every question.
(define deck-registry (make-parameter (hasheq)))
;; name -> why that list cannot be used (shown as a disabled choice, and in the error if it is asked about)
(define deck-problems (make-parameter (make-hasheq)))
(define (final-deck-names c)
  (define finals (for/list ([(k v) (in-hash (env c))] #:when (and (deck? v) (eq? (deck-status v) 'final))) k))
  (define all (remove-duplicates (append finals (hash-keys (deck-registry)) (hash-keys (deck-problems))) eq?))
  (if (deck-choices)
      (filter (lambda (n) (memq n all)) (deck-choices))     ; in the order the caller gave
      (sort all symbol<?)))
(define (short-reason msg)
  (cond [(regexp-match #px"cannot finalize [^:]+: (0 cards[^.]*)" msg) "empty"]
        [(regexp-match #px"cannot finalize [^:]+: ([^.\n]+)" msg) => cadr]
        [(regexp-match #px"^([0-9]+) rows failed" msg) => (lambda (m) (format "~a rows need fixing" (cadr m)))]
        [(regexp-match? #px"^[^:\n]*:[0-9]+:" msg) "a row needs fixing"]
        [else (let ([l (car (string-split msg "\n"))]) (if (> (string-length l) 70) (string-append (substring l 0 67) "…") l))]))
(define (deck-card-options c deck-t pred)
  (define d (deck-of c deck-t))
  (if d
      (let* ([es (for/list ([e (deck-name-entries d)] #:when (let ([x (lookup-name (car e))]) (and x (pred x)))) e)]
             [rank (lambda (e) (case (card-category (lookup-name (car e))) [(pokemon) 0] [(trainer) 1] [else 2]))]
             [es (sort es (lambda (a b) (or (< (rank a) (rank b))
                                            (and (= (rank a) (rank b)) (string<? (card-label (car a)) (card-label (car b)))))))])
        (for/list ([e es]) (list (symbol->string (car e)) (card-label (car e)) (copies (cdr e)))))
      '()))
(define (any-card c) #t)
(define (pokemon? c) (eq? (card-category c) 'pokemon))

(define filter-keywords
  '((basic "a Basic Pokémon" "Basic Pokémon")
    (pokemon "a Pokémon" "Pokémon")
    (stage1 "a Stage 1 Pokémon" "Stage 1 Pokémon")
    (stage2 "a Stage 2 Pokémon" "Stage 2 Pokémon")
    (trainer "a Trainer" "Trainers")
    (supporter "a Supporter" "Supporters")
    (item "an Item" "Items")
    (stadium "a Stadium" "Stadiums")
    (energy "an Energy card" "Energy cards")
    (basic_energy "a Basic Energy card" "Basic Energy cards")
    (special_energy "a Special Energy card" "Special Energy cards")
    (rulebox "a Rule Box card" "Rule Box cards")))

;; edits for a filter occurrence f inside a term
(define (filter-edit c f deck-t label pred)
  (define t (node-term f))
  (cond
    [(and (symbol? t) (assq t filter-keywords))
     (edit c f "Kind of card"
           (for/list ([k filter-keywords]) (list (symbol->string (car k)) (capitalize (caddr k)) "")))]
    [(and (symbol? t) (lookup-name t))
     (edit c f label (deck-card-options c deck-t pred))]
    [else #f]))

;; ---------------------------------------------------------------------------------------
;; noun phrases
;; mode: 'sg (with article), 'count1 (one, no article), 'pl
(define (filter-np c t mode)
  (define t* (bound c t))
  (cond
    [(var? t*) (if (eq? mode 'pl) (format "cards ~a" (var-name t*)) (var-name t*))]
    [(and (symbol? t*) (assq t* filter-keywords))
     => (lambda (k) (case mode [(pl) (caddr k)] [(count1) (regexp-replace #rx"^an? " (cadr k) "")] [else (cadr k)]))]
    [(and (symbol? t*) (lookup-name t*))
     (case mode [(pl) (format "copies of ~a" (card-label t*))] [(count1) (format "copy of ~a" (card-label t*))] [else (card-label t*)])]
    [(symbol? t*) (humanize t*)]
    [(cmp? t*)
     (define a (cmp-args t*))
     (case (cmp-f t*)
       [(type) (if (eq? mode 'pl) (format "~a-type cards" (capitalize (humanize (car a))))
                   (format "~a~a-type card" (if (eq? mode 'sg) "a " "") (capitalize (humanize (car a)))))]
       [(hp_at_most) (if (eq? mode 'pl) (format "cards with at most ~a HP" (car a))
                         (format "~acard with at most ~a HP" (if (eq? mode 'sg) "a " "") (car a)))]
       [(pre) (format "~athe card ~a evolves from" (if (eq? mode 'pl) "copies of " "") (card-label (car a)))]
       [(and) (if (eq? mode 'pl)
                  (format "cards that are ~a" (join-words (map (lambda (x) (filter-np c x 'pl)) a) "and"))
                  (format "~acard that is ~a" (if (eq? mode 'sg) "a " "") (join-words (map (lambda (x) (filter-np c x 'sg)) a) "and")))]
       [(or) (join-words (map (lambda (x) (filter-np c x mode)) a) "or")]
       [(not) (if (eq? mode 'pl) (format "cards that are not ~a" (filter-np c (car a) 'pl))
                  (format "~acard that is not ~a" (if (eq? mode 'sg) "a " "") (filter-np c (car a) 'sg)))]
       [else (term->string t*)])]
    [else (term->string t*)]))
(define (join-words ws conj)
  (cond [(null? ws) ""] [(null? (cdr ws)) (car ws)]
        [else (string-append (string-join (drop-right ws 1) ", ") " " conj " " (last ws))]))

(define (deck-np name)
  (or (hash-ref (deck-labels) name #f)
      (if (eq? name 'riley) "Riley’s deck" (format "the deck ~a" name))))

(define (observation-np t)
  (cond [(eq? t 'kept_seven) (values "kept opening hand" #f)]
        [(eq? t 'raw_seven) (values "first seven cards" #t)]
        [(prize-observation? t) (values "six Prize cards" #t)]
        [(and (cmp? t) (eq? (cmp-f t) 'draw) (= 1 (length (cmp-args t))) (exact-integer? (car (cmp-args t))))
         (define k (car (cmp-args t)))
         (values (if (= k 1) "first card" (format "first ~a cards" k)) (not (= k 1)))]
        [(var? t) (values (format "hand ~a" (var-name t)) #f)]
        [else (values (term->string t) #f)]))

(define (scenario-of c name)
  (for/first ([s (est-scenario-list (session-eng (cx-sess c)))] #:when (eq? (scenario-name s) name)) s))
(define (scenario-np c name)
  (case name
    [(on_the_draw) "going second"] [(on_the_play) "going first"]
    [(on_the_draw_pad) "going second with Poké Pad"] [(on_the_play_pad) "going first with Poké Pad"]
    [else
     (define s (and (symbol? name) (scenario-of c name)))
     (cond [s (format "going ~a through my turn ~a" (if (eq? (scenario-seat s) 'first) "first" "second") (scenario-horizon s))]
           [else (humanize name)])]))

(define (pilot-np c t)
  (define t* (bound c t))
  (define-values (name args) (if (cmp? t*) (values (cmp-f t*) (cmp-args t*)) (values t* '())))
  (format "the ~a pilot~a" (humanize name)
          (if (and (= 1 (length args)) (symbol? (car args))) (format " aiming for ~a" (card-label (car args))) "")))

;; ---------------------------------------------------------------------------------------
;; terms for common argument kinds
(define (var-term c n id)
  (define t (node-term n))
  (define name (var-name t))
  (define v (and (cx-sol c) (hash-ref (cx-sol c) name #f)))
  (cond
    [(equal? name "_") (node-term! c n id "var" "anything")]
    [v (node-term! c n id "result" (value-display v)
                   #:value (hasheq 'exact (value-exact v) 'kind (value-kind v)))]
    [(cx-failed? c) (node-term! c n id "result" "undefined")]
    [else (node-term! c n id "result" name)]))

(define (deck-term c n id)
  (define t (node-term n))
  (cond
    [(var? t) (var-term c n id)]
    [else
     ;; alternatives only for a position that already names a final deck of this session
     (define names (final-deck-names c))
     (node-term! c n id "deck" (if (symbol? t) (deck-np t) (term->string t))
                 #:edits (edits (and (memq t names) (edit c n "Deck"
                                      (for/list ([nm names])
                                        (let* ([reason (hash-ref (deck-problems) nm #f)]
                                               [why (and reason (short-reason reason))])
                                          (list (symbol->string nm) (deck-np nm)
                                                (or why (hash-ref (deck-notes) nm
                                                                  (lambda () (let ([d (hash-ref (env c) nm #f)]) (if d (format "~a cards" (deck-size d)) "")))))
                                                why)))))))]))

(define (observation-term c n id)
  (define t (node-term n))
  (cond
    [(var? t) (var-term c n id)]
    [(prize-observation? t)
     (if (cmp? t)
         (head-term! c n id "obs" "six Prize cards")
         (node-term! c n id "obs" "six Prize cards"))]
    [else
     (define-values (np pl?) (observation-np t))
     (node-term! c n id "obs" np
                 #:edits (edits (edit c n "Which cards"
                                      '(("kept_seven" "Kept opening hand" "seven that holds a Basic")
                                        ("raw_seven" "First seven cards" "before any mulligan")
                                        ("draw(8)" "First 8 cards" "")
                                        ("draw(10)" "First 10 cards" "")))))]))

(define (number-term c n id prob?)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [(number? t) (node-term! c n id "num" (literal-text t prob?))]
        [else (generic-term c n id)]))

(define (scenario-term c n id horizon-1?)
  (define t (node-term n))
  (cond
    [(var? t) (var-term c n id)]
    [else
     (node-term! c n id "obs" (scenario-np c t)
                 #:edits (edits (edit c n "Seat and enabled cards"
                                      (for/list ([s (est-scenario-list (session-eng (cx-sess c)))]
                                                 #:when (or (not horizon-1?) (= 1 (scenario-horizon s))))
                                        (list (symbol->string (scenario-name s)) (capitalize (scenario-np c (scenario-name s)))
                                              (string-join (map symbol->string (scenario-effects s)) ", "))))))]))

;; pilot instance; alternatives must compile and use only actions the scenario enables
(define (pilot-term c n id deck-t scen-t)
  (define t (node-term n))
  (cond
    [(var? t) (var-term c n id)]
    [else
     (define st (session-eng (cx-sess c)))
     (define sc (and (symbol? scen-t) (scenario-of c scen-t)))
     (define args (if (cmp? t) (cmp-args t) '()))
     (define (usable? inst)
       (with-handlers ([exn:pdl? (lambda (e) #f)])
         (define cp (est-compile st inst))
         (or (not sc) (andmap (lambda (a) (memq a (scenario-effects sc))) (compiled-pilot-actions cp)))))
     (define name-edit
       (and (or (cmp? t) (symbol? t))
            (let ([hn (node (if (cmp? t) (cmp-f t) t) (node-head-start n) (node-head-end n) (node-head-start n) (node-head-end n) '())])
              (edit c hn "Pilot"
                    (for/list ([pd (est-pilot-list st)]
                               #:when (= (length (pilot-def-params pd)) (length args))
                               #:when (usable? (if (null? args) (pilot-def-name pd) (cmp (pilot-def-name pd) args))))
                      (list (symbol->string (pilot-def-name pd)) (capitalize (humanize (pilot-def-name pd))) ""))))))
     (define target-edit
       (and (cmp? t) (= 1 (length args)) (symbol? (car args)) (lookup-name (car args))
            (edit c (car (node-kids n)) "Pilot aims for"
                  (deck-card-options c deck-t basic-pokemon?))))
     (node-term! c n id "pilot" (pilot-np c t) #:edits (edits name-edit target-edit))]))

;; ---------------------------------------------------------------------------------------
;; events
(define (join-conn kids conn)
  (cond [(null? (cdr kids)) (car kids)]
        [(null? (cddr kids)) (P (car kids) " " conn " " (cadr kids))]
        [else (P (add-between (drop-right kids 1) ", ") " " conn " " (last kids))]))

;; Hand and Prize events (prob/4, metric expressions). pl?: plural subject; base?: under "does not"
(define (hand-event c n path deck-t pl? base?)
  (define t (node-term n))
  (define verb (if (or pl? base?) "contain" "contains"))
  (define a (and (cmp? t) (cmp-args t)))
  (define (count-leaf word)
    (define kn (car (node-kids n))) (define fn (cadr (node-kids n)))
    (define k (bound c (node-term kn)))
    (node-term! c n path "event"
                (format "~a ~a ~a ~a" verb word (if (var? k) (var-name k) k)
                        (filter-np c (node-term fn) (if (equal? k 1) 'count1 'pl)))
                #:edits (edits (and (exact-integer? (node-term kn))
                                    (edit c kn "How many" (for/list ([i (in-range 0 5)]) (list (number->string i) (number->string i) ""))))
                               (filter-edit c fn deck-t "Card" any-card))))
  (cond
    [(var? t) (var-term c n path)]
    [(and (cmp? t) (memq (cmp-f t) '(and or)) (>= (length a) 2))
     (define conn (head-term! c n path "logic" (symbol->string (cmp-f t))))
     (join-conn (for/list ([k (node-kids n)] [i (in-naturals)]) (hand-event c k (sub path i) deck-t pl? base?)) conn)]
    [(and (cmp? t) (eq? (cmp-f t) 'not) (= 1 (length a)))
     (define ct (car a))
     (define both (and (cmp? ct) (memq (cmp-f ct) '(and or)) (if (eq? (cmp-f ct) 'and) " both" " either")))
     (P (head-term! c n path "logic" (string-append (if pl? "do not" "does not") (or both "")))
        " " (hand-event c (car (node-kids n)) (sub path 0) deck-t pl? #t))]
    [(and (cmp? t) (memq (cmp-f t) '(in_hand in_prizes)) (= 1 (length a)))
     (define fn (car (node-kids n)))
     (node-term! c n path "event" (format "~a ~a" verb (filter-np c (node-term fn) 'sg))
                 #:edits (edits (filter-edit c fn deck-t (if (eq? (cmp-f t) 'in_prizes) "Card in Prizes" "Card in hand") any-card)))]
    [(and (cmp? t) (eq? (cmp-f t) 'at_least) (= 2 (length a))) (count-leaf "at least")]
    [(and (cmp? t) (eq? (cmp-f t) 'at_most) (= 2 (length a))) (count-leaf "at most")]
    [(and (cmp? t) (eq? (cmp-f t) 'exactly) (= 2 (length a))) (count-leaf "exactly")]
    [(eq? t 'true) (node-term! c n path "event" (if pl? "are any cards at all" "is any hand at all"))]
    [(eq? t 'false) (node-term! c n path "event" "is impossible")]
    [else (node-term! c n path "event" (format "~a ~a" verb (term->string t)))]))

(define (prize-condition c n id deck-t)
  (define t (node-term n))
  (and (cmp? t) (prize-observation? t)
       (P ", given that my kept opening hand "
          (hand-event c (car (node-kids n)) (sub id 0) deck-t #f #f))))

;; board conditions (opening-turn engine, simulation): in_play / in_hand over the board
(define (board-event c n path deck-t)
  (define t (node-term n))
  (define a (and (cmp? t) (cmp-args t)))
  (cond
    [(var? t) (var-term c n path)]
    [(and (cmp? t) (memq (cmp-f t) '(and or)) (>= (length a) 2))
     (define conn (head-term! c n path "logic" (symbol->string (cmp-f t))))
     (join-conn (for/list ([k (node-kids n)] [i (in-naturals)]) (board-event c k (sub path i) deck-t)) conn)]
    [(and (cmp? t) (eq? (cmp-f t) 'not) (= 1 (length a)))
     (P (head-term! c n path "logic" "it is not the case that") " " (board-event c (car (node-kids n)) (sub path 0) deck-t))]
    [(and (cmp? t) (memq (cmp-f t) '(in_play in_hand)) (= 1 (length a)))
     (define fn (car (node-kids n)))
     (define play? (eq? (cmp-f t) 'in_play))
     (node-term! c n path "event"
                 (format "~a is ~a" (capitalize (filter-np c (node-term fn) 'sg)) (if play? "in play" "in my hand"))
                 #:edits (edits (filter-edit c fn deck-t (if play? "Pokémon in play" "Card in hand") (if play? pokemon? any-card))))]
    [else (node-term! c n path "event" (term->string t))]))

;; ---------------------------------------------------------------------------------------
;; expressions (metrics, eval, policy conditions): one phrase, composed recursively
(define op-words
  '((> . "is above") (>= . "is at least") (< . "is below") (=< . "is at most") (=:= . "equals")
    (+ . "plus") (- . "minus") (* . "times") (/ . "divided by")))
(define (expr-text c t [prob? #f])
  (define t* (bound c t))
  (cond
    [(pval? t*) (pct-text (pval-q t*))]
    [(number? t*) (literal-text t* prob?)]
    [(var? t*) (var-name t*)]
    [(eq? t* 'true) "true"] [(eq? t* 'false) "false"]
    [(symbol? t*) (card-label t*)]
    [(cmp? t*)
     (define a (cmp-args t*))
     (define f (cmp-f t*))
     (case f
       [(prob) (if (= 2 (length a))
                   (let-values ([(np pl?) (observation-np (car a))])
                     (parameterize ([text-mode #t])
                       (define obs (node (car a) 0 0 0 0 (fake-kids (car a))))
                       (define event (node (cadr a) 0 0 0 0 (fake-kids (cadr a))))
                       (parts->text (P "the probability that my " np " "
                                       (hand-event c event "event" #f pl? #f)
                                       (prize-condition c obs "obs" #f)))))
                   (term->string t*))]
       [(count) (format "the number of ~a" (filter-np c (car a) 'pl))]
       [(distinct) (format "the number of different ~a" (filter-np c (car a) 'pl))]
       [(value) (format "the metric ~a" (term->string (car a)))]
       [(compatible_energy) (format "the Energy that can pay for ~a’s ~a" (card-label (car a)) (humanize (cadr a)))]
       [(attack_cost) (format "the Energy cost of ~a’s ~a" (card-label (car a)) (humanize (cadr a)))]
       [(> >= < =< =:= + - * /)
        (define p? (or (prob-expr? (car a)) (prob-expr? (cadr a))))
        (format "~a ~a ~a" (expr-text c (car a) p?) (cdr (assq f op-words)) (expr-text c (cadr a) p?))]
       [(and or) (join-words (map (lambda (x) (expr-text c x)) a) (symbol->string f))]
       [(not) (format "not (~a)" (expr-text c (car a)))]
       [(all some) (format "~a ~a ~a, ~a" (if (eq? f 'all) "for every" "for some")
                           (filter-np c (cadr a) 'count1) (term->string (car a)) (expr-text c (caddr a)))]
       [else (term->string t*)])]
    [else (format "~a" t*)]))
(define (prob-expr? t)
  (or (pval? t) (and (cmp? t) (memq (cmp-f t) '(prob value)))))
;; text-mode helper: a node tree without spans, for phrases built from plain terms
(define (fake-kids t)
  (if (cmp? t) (for/list ([x (cmp-args t)]) (node x 0 0 0 0 (fake-kids x))) '()))

;; ---------------------------------------------------------------------------------------
;; goals -> clause parts
(define (arg-node n i) (list-ref (node-kids n) i))

(define (goal-parts c n path)
  (define t (node-term n))
  (define (A i) (arg-node n i))
  (define (I i) (sub path i))
  (define (head phrase [role "pred"]) (head-term! c n path role phrase))
  (define (deck i) (deck-term c (A i) (I i)))
  (define (any-arg i) (generic-term c (A i) (I i)))
  (cond
    [(symbol? t)
     (case t
       [(catalog_info) (node-term! c n path "pred" "describe the card catalog")]
       [else (node-term! c n path "pred" (humanize t))])]
    [(not (cmp? t)) (generic-term c n path)]
    [else
     (define f (cmp-f t))
     (define ar (length (cmp-args t)))
     (case (list f ar)
       [((prob 4))
        (define-values (np pl?) (observation-np (node-term (A 1))))
        (define deck-t (node-term (A 0)))
        (define condition (prize-condition c (A 1) (I 1) deck-t))
        (P "with " (deck 0) ", " (head "the probability") " that my " (observation-term c (A 1) (I 1)) " "
           (hand-event c (A 2) (I 2) deck-t pl? #f)
           condition (if condition ", is " " is ") (result-term c (A 3) (I 3) #t))]
       [((prob 5))
        (P "with " (deck 0) ", " (head "the probability") " that " (board-event c (A 2) (I 2) (node-term (A 0)))
           " at the end of my first turn " (scenario-term c (A 1) (I 1) #t) ", when I follow "
           (pilot-term c (A 3) (I 3) (node-term (A 0)) (node-term (A 1))) ", is " (result-term c (A 4) (I 4) #t))]
       [((report 4))
        (P (head "explain") " how often " (board-event c (A 2) (I 2) (node-term (A 0)))
           " at the end of my first turn with " (deck 0) " " (scenario-term c (A 1) (I 1) #t)
           ", when I follow " (pilot-term c (A 3) (I 3) (node-term (A 0)) (node-term (A 1))))]
       [((simulate 6) (simulate_compare 7))
        (define cmp? (eq? f 'simulate_compare))
        (P (head (if cmp? "compare by simulation" "estimate by simulation")) " how often "
           (board-event c (A 2) (I 2) (node-term (A 0))) " with " (deck 0) " " (scenario-term c (A 1) (I 1) #f)
           ", when I follow " (pilot-term c (A 3) (I 3) (node-term (A 0)) (node-term (A 1)))
           (and cmp? (list " versus " (pilot-term c (A 4) (I 4) (node-term (A 0)) (node-term (A 1)))))
           ", over " (number-term c (A (if cmp? 5 4)) (I (if cmp? 5 4)) #f) (if cmp? " paired games" " games")
           " with seed " (number-term c (A (if cmp? 6 5)) (I (if cmp? 6 5)) #f))]
       [((count 3))
        (P "in " (deck 0) ", " (head "the number of") " " (filter-term c (A 1) (I 1) (node-term (A 0)) 'pl)
           " is " (result-term c (A 2) (I 2) #f))]
       [((in_deck 2))
        (P (card-term c (A 1) (I 1)) " " (head "is a card in") " " (deck 0))]
       [((in_deck 3))
        (P (deck 0) " has " (result-term c (A 2) (I 2) #f) " " (head "copies of") " " (card-term c (A 1) (I 1)))]
       [((basic 1)) (P (card-term c (A 0) (I 0)) " " (head "is a Basic Pokémon"))]
       [((card 1)) (P (card-term c (A 0) (I 0)) " " (head "is a printing in the catalog"))]
       [((legal 1)) (P (deck 0) " " (head "is a finished, legal list"))]
       [((describe 1)) (P (head "describe") " " (deck 0))]
       [((coverage 1)) (P (head "list which effects are modeled for") " " (deck 0))]
       [((coverage 3))
        (P (head "list which effects are modeled for") " " (deck 0) " " (scenario-term c (A 1) (I 1) #f)
           ", when I follow " (pilot-term c (A 2) (I 2) (node-term (A 0)) (node-term (A 1))))]
       [((printings 1)) (P (head "list every printing of") " " (card-term c (A 0) (I 0)))]
       [((copy 2)) (P (head "copy") " " (deck 0) " as a new deck named " (name-term c (A 1) (I 1)))]
       [((add 3) (remove 3))
        (P (head (symbol->string f)) " " (number-term c (A 1) (I 1) #f) " " (card-term c (A 2) (I 2))
           (if (eq? f 'add) " to " " from ") (deck 0))]
       [((finalize 1)) (P (head "finalize") " " (deck 0))]
       [((draft 1)) (P (head "start an empty draft named") " " (name-term c (A 0) (I 0)))]
       [((import 2)) (P (head "import") " the list in " (name-term c (A 1) (I 1)) " as " (name-term c (A 0) (I 0)))]
       [((eval 3))
        (P "in " (deck 0) ", " (expr-term c (A 1) (I 1)) " " (head "comes to") " " (result-term c (A 2) (I 2) (prob-expr? (node-term (A 1)))))]
       [((value 3))
        (P "in " (deck 0) ", " (head "the metric") " " (name-term c (A 1) (I 1)) " is " (result-term c (A 2) (I 2) #t))]
       [((metric 2)) (P (head "define the metric") " " (name-term c (A 0) (I 0)) " as " (expr-term c (A 1) (I 1)))]
       [((check 2)) (P (head "check") " " (deck 0) " against the policy " (name-term c (A 1) (I 1)) ", clause by clause")]
       [((passes 2)) (P (deck 0) " " (head "passes") " the policy " (name-term c (A 1) (I 1)))]
       [((compare 3)) (P (head "compare") " " (deck 0) " with " (deck 1) " on " (name-term c (A 2) (I 2)))]
       [((> 2) (>= 2) (< 2) (=< 2) (=:= 2))
        (define p? (or (prob-value? c (node-term (A 0))) (prob-value? c (node-term (A 1)))))
        (P (operand-term c (A 0) (I 0) p?) " " (head (cdr (assq f op-words)) "logic") " " (operand-term c (A 1) (I 1) p?))]
       [else
        (case f
          [(policy)
           (P (head "define the policy") " " (name-term c (A 0) (I 0)) ": "
              (add-between (for/list ([k (cdr (node-kids n))] [i (in-naturals 1)]) (clause-term c k (sub path i))) "; "))]
          [(pilot procedure scenario)
           (P (head (format "define the ~a" f)) " " (name-term c (A 0) (I 0))
              (if (> ar 1) (list " as " (add-between (for/list ([i (in-range 1 ar)]) (any-arg i)) ", ")) '()))]
          [(discover)
           (P (head "rank candidate lists") " named " (name-term c (A 0) (I 0)) " by "
              (add-between (for/list ([i (in-range 1 ar)]) (any-arg i)) ", "))]
          [(partial)
           (P (head "start a partial deck") " named " (name-term c (A 0) (I 0))
              (if (> ar 1) (list " with " (add-between (for/list ([i (in-range 1 ar)]) (any-arg i)) ", ")) '()))]
          [else
           (P (head (humanize f)) (if (> ar 0) (list " " (add-between (for/list ([i (in-range ar)]) (any-arg i)) ", ")) '()))])])]))

(define (prob-value? c t)
  (define t* (bound c t))
  (or (pval? t*) (prob-expr? t*)
      (and (var? t*) (member (var-name t*) (or (cx-prob-vars c) '())) #t)))
;; variables in the result position of a probability-valued goal
(define (probability-vars goals)
  (for/list ([g goals]
             #:when (let ([t (node-term g)])
                      (and (cmp? t) (pair? (cmp-args t)) (var? (last (cmp-args t)))
                           (member (list (cmp-f t) (length (cmp-args t))) '((prob 4) (prob 5) (value 3))))))
    (var-name (last (cmp-args (node-term g))))))

;; variable or literal in a result position
(define (result-term c n id prob?)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [(number? t) (number-term c n id prob?)]
        [else (generic-term c n id)]))
(define (operand-term c n id prob?)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [(number? t) (number-term c n id prob?)]
        [else (expr-term c n id)]))
(define (card-term c n id)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [else (node-term! c n id "event" (card-label t))]))
(define (filter-term c n id deck-t mode)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [else (node-term! c n id "event" (filter-np c t mode)
                          #:edits (edits (filter-edit c n deck-t "Card" any-card)))]))
(define (name-term c n id)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [else (node-term! c n id "name" (if (symbol? t) (symbol->string t) (term->string t)))]))
(define (expr-term c n id)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [else (node-term! c n id "event" (expr-text c t))]))
(define (clause-term c n id)
  (define t (node-term n))
  (if (and (cmp? t) (eq? (cmp-f t) 'clause) (= 2 (length (cmp-args t))))
      (node-term! c n id "event" (format "~a requires that ~a" (humanize (car (cmp-args t))) (expr-text c (cadr (cmp-args t)))))
      (generic-term c n id)))
(define (generic-term c n id)
  (define t (node-term n))
  (cond [(var? t) (var-term c n id)]
        [(number? t) (number-term c n id #f)]
        [(and (symbol? t) (deck-of c t)) (deck-term c n id)]
        [(and (symbol? t) (lookup-name t)) (card-term c n id)]
        [(symbol? t) (node-term! c n id "name" (humanize t))]
        [else (node-term! c n id "event" (term->string t))]))

;; ---------------------------------------------------------------------------------------
;; whole query
(define (merge-glue parts)
  ;; -> list of jsexpr parts; adjacent strings merged
  (let loop ([ps parts] [acc '()])
    (cond [(null? ps) (reverse acc)]
          [(string? (car ps))
           (if (and (pair? acc) (hash-has-key? (car acc) 't))
               (loop (cdr ps) (cons (hasheq 't (string-append (hash-ref (car acc) 't) (car ps))) (cdr acc)))
               (loop (cdr ps) (cons (hasheq 't (car ps)) acc)))]
          [else (loop (cdr ps) (cons (hasheq 'ref (hash-ref (car ps) 'ref)) acc))])))

(define (sentence-of c goals)
  (define clauses (for/list ([g goals] [i (in-naturals)]) (goal-parts c g (format "g~a" i))))
  (define body
    (cond [(null? (cdr clauses)) (car clauses)]
          [else (P (add-between (drop-right clauses 1) "; ") "; and " (last clauses))]))
  (define parts (merge-glue (P body ".")))
  ;; capitalise the sentence start: glue directly, a leading term by a flag the renderer applies
  (cond [(null? parts) parts]
        [(hash-has-key? (car parts) 't) (cons (hasheq 't (capitalize (hash-ref (car parts) 't))) (cdr parts))]
        [else (cons (hash-set (car parts) 'cap #t) (cdr parts))]))

;; -> (values terms sentence); sol: #f or a solution hash
(define (describe-nodes sess src goals sol failed?)
  (define c (cx src sess sol failed? '()))
  (set-cx-prob-vars! c (probability-vars goals))
  (define sentence (sentence-of c goals))
  (define terms (sort (reverse (cx-terms c)) < #:key (lambda (h) (hash-ref h 'start))))
  (values terms sentence))

;; Description without evaluation (used for legal alternatives and their phrases).
(define (describe-query sess src)
  (describe-nodes sess src (parse-query/nodes src) #f #f))

(define (splice src start end text)
  (string-append (substring src 0 start) text (substring src end)))

;; attach to each option the phrase its term would have after the edit
(define (with-option-phrases sess src terms)
  (for/list ([tm terms])
    (define es (hash-ref tm 'edits))
    (if (null? es) tm
        (hash-set tm 'edits
                  (for/list ([e es])
                    (hash-set e 'options
                              (for/list ([o (hash-ref e 'options)])
                                (define phrase (and (not (hash-ref o 'disabled #f))
                                  (with-handlers ([exn:pdl? (lambda (x) #f)])
                                    (define-values (ts _s) (describe-query sess (splice src (hash-ref e 'start) (hash-ref e 'end) (hash-ref o 'text))))
                                    (for/first ([x ts] #:when (equal? (hash-ref x 'id) (hash-ref tm 'id))) (hash-ref x 'phrase)))))
                                (hash-set o 'phrase (or phrase (json-null))))))))))

;; Validate an edit against the legal alternatives of the current query and apply it.
(define (apply-edit sess src ed)
  (define-values (terms _s) (describe-query sess src))
  (define id (hash-ref ed 'term #f))
  (define tm (for/first ([x terms] #:when (equal? (hash-ref x 'id) id)) x))
  (unless tm (pdl-fail "edit refused: no term ~a in this query" id))
  (define slot (hash-ref ed 'slot 0))
  (define es (hash-ref tm 'edits))
  (unless (and (exact-integer? slot) (< -1 slot (length es)))
    (pdl-fail/at (list 'range (hash-ref tm 'start) (hash-ref tm 'end))
                 "edit refused: `~a` has no edit slot ~a" (hash-ref tm 'text) slot))
  (define e (list-ref es slot))
  (define text (hash-ref ed 'text #f))
  (define chosen (for/first ([o (hash-ref e 'options)] #:when (equal? (hash-ref o 'text) text)) o))
  (unless chosen
    (pdl-fail/at (list 'range (hash-ref e 'start) (hash-ref e 'end))
                 "edit refused: `~a` is not a legal choice for ~a" text (hash-ref e 'label)))
  (when (hash-ref chosen 'disabled #f)
    (pdl-fail/at (list 'range (hash-ref e 'start) (hash-ref e 'end))
                 "edit refused: `~a` cannot be chosen yet: ~a" text (hash-ref chosen 'disabled)))
  (splice src (hash-ref e 'start) (hash-ref e 'end) text))

(define (evaluate sess goals)
  (define out (open-output-string))
  (with-handlers ([exn:fail? (lambda (e) (values 'error '() '() (get-output-string out) e))])
    (define-values (vars sols)
      (parameterize ([current-output-port out] [current-input-port (open-input-string "")])
        (solve-goals sess goals)))
    (values (cond [(null? sols) 'false] [(null? vars) 'true] [else 'values]) vars sols (get-output-string out) #f)))

;; Diagnostic spans index the exact submitted string as a browser sees it, including
;; astral characters in comments or quoted atoms. Racket's parser counts code points.
(define (diagnostic src message ranges)
  (define (utf16-offset end)
    (for/sum ([ch (in-string src 0 end)]) (if (> (char->integer ch) #xffff) 2 1)))
  (hasheq 'message message
          'spans (for/list ([r ranges] #:when (< (car r) (cdr r)))
                   (hasheq 'start (utf16-offset (car r)) 'end (utf16-offset (cdr r))))))

(define (closest-deck-name name d)
  (define typed (symbol->string name))
  (define candidates
    (sort (for/list ([entry (in-list (deck-name-entries d))])
            (define candidate (symbol->string (car entry)))
            (cons (levenshtein typed candidate) candidate))
          < #:key car))
  (and (pair? candidates)
       (let ([best (caar candidates)])
         (and (<= best (max 1 (quotient (string-length typed) 4)))
              (or (null? (cdr candidates)) (< best (caadr candidates)))
              (cdar candidates)))))

(define (query-diagnostic src goals sess e message)
  (define evidence (and (exn:pdl:located? e) (exn:pdl:located-evidence e)))
  ;; Identity restricts witnesses to this parse, even when evaluating a stored metric.
  (define (goal-node t) (findf (lambda (n) (eq? (node-term n) t)) goals))
  (define goal (goal-node (continuation-mark-set-first (exn-continuation-marks e) query-goal-key)))
  (define (span n) (cons (node-start n) (node-end n)))
  (define (find-term n t)
    (and n (if (equal? (node-term n) t) n
               (for/or ([kid (node-kids n)]) (find-term kid t)))))
  (define (at n [msg message])
    (define chosen (or n goal))
    (diagnostic src msg (if chosen (list (span chosen)) '())))
  (match evidence
    [(list 'range start end)
     ;; A parse performed during evaluation can refer to text outside the submitted query.
     (if (and (null? goals) (<= 0 start end (string-length src)))
         (diagnostic src message (list (cons start end)))
         (at goal))]
    [(list 'roles name (list g1 arg1 role1) (list g2 arg2 role2))
     (define left (goal-node g1))
     (define right (goal-node g2))
     (define message
       (if (eq? g1 g2)
           (format "In ~a, argument ~a expects a ~a and argument ~a expects a ~a. ~a cannot be both."
                   (cmp-f g1) (add1 arg1) role1 (add1 arg2) role2 name)
           (format "~a expects ~a to be a ~a. ~a expects the same variable to be a ~a. One value cannot be both."
                   (term->string g1) name role1 (term->string g2) role2)))
     (diagnostic src message
                 (for/list ([n (list left right)] [arg (list arg1 arg2)]
                            #:when (and n (< arg (length (node-kids n)))))
                   (span (list-ref (node-kids n) arg))))]
    [(list 'unknown-name name)
     (define args (if goal (node-kids goal) '()))
     (define deck (and (pair? args) (hash-ref (session-env sess) (node-term (car args)) #f)))
     (define repair (and (deck? deck) (symbol? name) (closest-deck-name name deck)))
     ;; The deck can itself be named after the misspelling.
     (define occurrence (for/or ([arg (if (deck? deck) (cdr args) args)]) (find-term arg name)))
     (at occurrence (if repair (format "I couldn’t find ‘~a’. Did you mean ‘~a’?" name repair)
                        (format "I couldn’t find ‘~a’ in the catalog. Check the spelling of the card or filter." name)))]
    [(list 'denominator expr)
     (define n (find-term goal expr))
     (at (and n (cadr (node-kids n)))
         (format "This division is undefined because ~a evaluates to zero." (term->string (cadr (cmp-args expr)))))]
    [(list 'invalid-filter t)
     (define usage (and (cmp? t)
                        (case (cmp-f t)
                          [(pre) "pre takes one card name."]
                          [(type) "type takes one Energy type."]
                          [(hp_at_most) "hp_at_most takes one integer."]
                          [(not) "not takes one filter."]
                          [else #f])))
     (at (find-term goal t) (format "I couldn’t use ‘~a’ as a card filter. ~a" (term->string t)
                                    (or usage "Use a card name or a filter such as basic.")))]
    [(list 'term t) (at (find-term goal t))]
    ['head #:when goal
     (define start (node-head-start goal))
     (define end (node-head-end goal))
     (define n (length (node-kids goal)))
     (diagnostic src (format "I couldn’t find a goal named ‘~a’ that takes ~a argument~a."
                             (substring src start end) n (if (= n 1) "" "s"))
                 (list (cons start end)))]
    [_ (at goal)]))

;; Track selectors that consult catalog attributes, including inside a Boolean filter.
;; Name-only selectors compare canonical names. The Basic flag added by the keep condition
;; is an internal input, so it does not trigger a selector warning by itself.
(define (printing-sensitive? filter)
  (cond
    [(symbol? filter)
     (memq filter '(pokemon trainer energy basic stage1 stage2 supporter item stadium
                           basic_energy special_energy rulebox))]
    [(cmp? filter)
     (case (cmp-f filter)
       [(hp_at_most type pre) #t]
       [(and or not) (ormap printing-sensitive? (cmp-args filter))]
       [else #f])]
    [else #f]))

(define (printing-detail id qty)
  (define c (card-or-fail id))
  (hasheq 'id (symbol->string id) 'qty qty 'name (card-name c)
          'printing (if (card-set-code c) (format "~a ~a" (card-set-code c) (card-number c))
                        (symbol->string id))))

(define (printing-matches request)
  (define atoms (hash-ref request 'atoms '()))
  (define rows (hash-ref request 'printings '()))
  (define implicit-basic (hash-ref (hash-ref request 'observation) 'basic #f))
  (for/list ([a (in-list atoms)] [i (in-naturals)]
             #:unless (equal? i implicit-basic)
             #:when (with-handlers ([exn:pdl? (lambda (e) #f)])
                      (printing-sensitive? (car (parse-query (string-append a "."))))))
    (hasheq 'atom a
            'printings (for/list ([r (in-list rows)]
                                  #:when (char=? #\1 (string-ref (hash-ref r 'flags) i)))
                         (printing-detail (string->symbol (hash-ref r 'id)) (hash-ref r 'qty))))))

;; Explain and evaluate one query in a session.
(define (explain-query sess src #:check-opening? [check-opening? #f])
  (define goals
    (with-handlers ([exn:pdl? (lambda (e) e)]) (parse-query/nodes src)))
  (cond
    [(exn? goals)
     (hasheq 'ok #f 'stage "syntax" 'query src 'message (exn-message goals)
             'diagnostic (query-diagnostic src '() sess goals (exn-message goals)))]
    [else
     ;; legal alternatives come from the session as it was before this query ran
     (define-values (pre-terms _pre) (describe-nodes sess src goals #f #f))
     (define options (for/hash ([t (with-option-phrases sess src pre-terms)]) (values (hash-ref t 'id) (hash-ref t 'edits))))
     (define checks '())
     (define setup-coverage '())
     (define reports '())
     (define (record-turn! event report)
       (define ctx (cx src sess #f #f '()))
       (define condition (norm-cond event))
       (define (end-words expr)
         (match expr
           [(list 'in-play filter) (format "having ~a in play" (filter-np ctx filter 'sg))]
           [(list 'in-hand filter) (format "holding ~a in your hand" (filter-np ctx filter 'sg))]
           [(list 'not inner) (format "not ~a" (end-words inner))]
           [(list op args ...)
            (cond [(null? args) (if (eq? op 'or) "meeting the always-false condition" "meeting the always-true condition")]
                  [(null? (cdr args)) (end-words (car args))]
                  [else (format "(~a)" (join-words (map end-words args) (symbol->string op)))])]))
       (define end-goal (end-words condition))
       (define goal
         (match condition
           [(list 'in-play filter) (format "getting ~a into play" (filter-np ctx filter 'sg))]
           [_ end-goal]))
       (set! reports (cons (hash-set* report 'goal goal 'endGoal end-goal) reports)))
     (define checked-requests (make-hash))
     (define (record-opening! request racket-answer deck-name)
       (hash-ref! checked-requests (list request racket-answer deck-name)
                  (lambda ()
                    (define id (hash-count checked-requests))
                    (define observation (hash-ref request 'observation))
                    (define check
                      (if (and (equal? (hash-ref observation 'kind) "prizes")
                               (or (hash-has-key? observation 'handEvent)
                                   (not (equal? (hash-ref (hash-ref request 'event) 'op) "exactly"))))
                          (hasheq 'status "unsupported" 'reason "prize-observation" 'racket racket-answer)
                          (compare-opening-check request racket-answer)))
                    (set! checks
                          (cons (hash-set* check
                                           'id id
                                           'deck (symbol->string deck-name)
                                           'printingMatches (printing-matches request)
                                           'scope "opening_probability"
                                           'observation observation
                                           'event (hash-ref request 'event)
                                           'atoms (hash-ref request 'atoms)
                                           'printings (hash-ref request 'printings))
                                checks))
                    id)))
     (define printing-reads '())
     (define (record-count! deck filter rows)
       (when (printing-sensitive? filter)
         (set! printing-reads
               (cons (hasheq 'deck (symbol->string deck)
                             'printingMatches
                             (list (hasheq 'atom (term->string filter)
                                           'printings (for/list ([r (in-list (sort rows symbol<? #:key car))])
                                                        (printing-detail (car r) (cdr r))))))
                     printing-reads))))
     (define-values (status vars sols output failure)
       (parameterize ([current-opening-check (and check-opening? record-opening!)]
                      [current-count-read record-count!]
                      [current-turn-report record-turn!]
                      [current-setup-coverage (lambda (coverage) (set! setup-coverage (cons coverage setup-coverage)))])
         (evaluate sess (map node-term goals))))
     (define message
       (and failure (if (exn:pdl? failure) (exn-message failure)
                        (format "internal error: ~a" (exn-message failure)))))
     (define sol (and (eq? status 'values) (= 1 (length sols)) (car sols)))
     (define-values (terms sentence) (describe-nodes sess src goals sol (eq? status 'error)))
     (define result
       (hasheq 'status (symbol->string status)
               'vars vars
               'rows (for/list ([s sols])
                       (for/list ([v vars])
                         (define x (hash-ref s v))
                         (define binding
                           (hasheq 'var v 'display (value-display x)
                                   'exact (value-exact x) 'kind (value-kind x)))
                         (if (opening-pval? x)
                             (hash-set binding 'openingCheck (opening-pval-check-id x))
                             binding)))
               'output output
               'estimate (pair? setup-coverage)
               'setupCoverage (reverse setup-coverage)
               'turnReports (reverse reports)
               'message (or message (json-null))))
     (define with-reads
       (if (null? printing-reads) result
           (hash-set result 'printingReads (remove-duplicates (reverse printing-reads)))))
     (define reply (hasheq 'ok #t 'query src
             'terms (for/list ([t terms]) (hash-set t 'edits (hash-ref options (hash-ref t 'id) '())))
             'sentence sentence
             'result (if check-opening?
                         (hash-set with-reads 'openingChecks
                                   (if (null? checks)
                                       (list (hasheq 'scope "query" 'status "unsupported"
                                                     'reason "no-checkable-opening-probability"))
                                       (reverse checks)))
                         with-reads)))
     (if failure (hash-set reply 'diagnostic (query-diagnostic src goals sess failure message)) reply)]))

;; Request: {query, deck?: {name, text}, edit?: {term, slot, text}, edits?: [{term, slot, text}, ...]}
;; What the importer did that the pasted text does not say (a mistyped name read from its set and
;; number, a bare Basic Energy name, one eligible printing chosen among several): per deck, per row.
(define import-notes (make-parameter (make-hasheq)))
(define (record-import-notes! name notes)
  (when (pair? notes) (hash-set! (import-notes) name notes)))

;; The list editor and queries use the same importer and finalizer.
(define (import-workspace-deck name text notes)
  (with-handlers ([exn:pdl? (lambda (e) (values #f (hasheq 'stage "rows" 'message (exn-message e))))])
    (define draft (import-deck-text name text "list" #:details notes))
    (with-handlers ([exn:pdl? (lambda (e) (values #f (hasheq 'stage "size" 'message (exn-message e))))])
      (values (deck-finalize draft) #f))))

(define (check-workspace-deck spec)
  (define notes (box '()))
  (define-values (deck err)
    (import-workspace-deck (string->symbol (hash-ref spec 'name "mine")) (hash-ref spec 'text "") notes))
  (cond
    [err (hasheq 'ok #f 'deck err 'notes (unbox notes))]
    [else
     (define entries (deck-printing-entries deck))
     (define unknown-dates
       (for/sum ([entry (in-list entries)])
         (if (card-eligible-from (card-or-fail (car entry))) 0 1)))
     (define date (assq 'date (catalog-meta)))
     (hasheq 'ok #t 'notes (unbox notes)
             'checks (hasheq 'catalogDate (if date (cdr date) catalog-date)
                             'unknownEligibilityDates unknown-dates
                             'bansVerified #f))]))

(define (explain-request req)
  (define check (hash-ref req 'checkDeck #f))
  (if (hash? check) (check-workspace-deck check) (run-explain-request req)))

(define (run-explain-request req)
  (define extra (extra-decks req))
  (parameterize ([deck-labels (hash-ref extra 'labels)] [deck-notes (hash-ref extra 'notes)]
                 [deck-choices (hash-ref extra 'choices)] [deck-registry (hash-ref extra 'lazy)]
                 [deck-problems (make-hasheq)] [import-notes (make-hasheq)])
    (define skipped (box (hash-ref extra 'issues)))
    (define r0 (explain-problem-message (explain-request* req (hash-ref extra 'decks) skipped)))
    (define r (if (and (hash-ref r0 'ok #f) (positive? (hash-count (import-notes))))
                  (hash-set r0 'deckNotes (for/hasheq ([(k v) (in-hash (import-notes))]) (values k v)))
                  r0))
    (if (and (hash-ref r 'ok #f) (pair? (unbox skipped)))
        (hash-set r 'deckIssues (reverse (unbox skipped)))
        r)))

;; A question about a list that could not be used says why, instead of "no deck named ...".
(define (explain-problem-message r)
  (define res (hash-ref r 'result #f))
  (define m (and res (hash-ref res 'message #f)))
  (define hit (and (string? m) (regexp-match #px"no deck named ([a-z][a-z0-9_]*) in this session" m)))
  (define why (and hit (hash-ref (deck-problems) (string->symbol (cadr hit)) #f)))
  (if why
      (let* ([msg (format "The list ~a could not be used: ~a." (cadr hit) (short-reason why))]
             [row (regexp-match #px"(?m:^[^:\n]+:([0-9]+): `([^`\n]*)`: ([^\n]+))" why)]
             [detail (if row (format "The list ~a could not be used: Row ~a (`~a`): ~a"
                                     (cadr hit) (cadr row) (caddr row) (cadddr row))
                         msg)])
        (hash-set* r 'result (hash-set res 'message msg)
                   'diagnostic (hash-set (hash-ref r 'diagnostic) 'message detail)))
      r))

;; every deck name a parsed query mentions, so library decks are imported only when named
(define (query-symbols goals)
  (let loop ([t goals])
    (cond [(list? t) (append-map loop t)]
          [(cmp? t) (loop (cmp-args t))]
          [(symbol? t) (list t)]
          [else '()])))
(define (note-problem! name msg)
  (hash-set! (deck-problems) name msg))
(define (import-into! sess name text)
  (define notes (box '()))
  (define-values (deck err) (import-workspace-deck name text notes))
  (cond
    [err (note-problem! name (if (string=? (string-trim text) "") "empty" (hash-ref err 'message)))]
    [else
     (hash-set! (session-env sess) name deck)
     (record-import-notes! name (unbox notes))])
  err)
(define (ensure-refs! sess q)
  (define syms (with-handlers ([exn:pdl? (lambda (e) '())]) (query-symbols (parse-query q))))
  (for ([s (remove-duplicates syms eq?)])
    (define text (hash-ref (deck-registry) s #f))
    (when (and text (not (hash-has-key? (session-env sess) s)) (not (hash-ref (deck-problems) s #f)))
      (import-into! sess s text))))

;; Request fields `decks` ([{name, text, label?, note?}]) and `deckChoices` ([name]). A deck that
;; cannot be imported is skipped and reported, so one bad extra list never blocks a question
;; about the others.
(define (extra-decks req)
  (define specs (let ([d (hash-ref req 'decks '())]) (if (list? d) (filter hash? d) '())))
  (define choices (let ([c (hash-ref req 'deckChoices #f)])
                    (and (list? c) (for/list ([x c] #:when (and (string? x) (regexp-match? #px"^[a-z][a-z0-9_]*$" x))) (string->symbol x)))))
  (define labels (make-hasheq)) (define notes (make-hasheq)) (define issues '()) (define lazy (make-hasheq))
  (define decks
    (for/list ([sp specs]
               #:when (let ([n (hash-ref sp 'name #f)])
                        (or (and (string? n) (regexp-match? #px"^[a-z][a-z0-9_]*$" n))
                            (begin (set! issues (cons (hasheq 'name (format "~a" n) 'message "not a valid deck name") issues)) #f))))
      (define name (string->symbol (hash-ref sp 'name)))
      (when (string? (hash-ref sp 'label #f)) (hash-set! labels name (hash-ref sp 'label)))
      (when (string? (hash-ref sp 'note #f)) (hash-set! notes name (hash-ref sp 'note)))
      (when (eq? (hash-ref sp 'lazy #f) #t) (hash-set! lazy name (hash-ref sp 'text "")))
      (cons name (hash-ref sp 'text ""))))
  (hasheq 'decks (filter (lambda (nt) (not (hash-has-key? lazy (car nt)))) decks)
          'lazy (for/hasheq ([(k v) (in-hash lazy)]) (values k v))
          'labels labels 'notes notes 'choices choices 'issues issues))

(define (explain-request* req extra-list skipped)
  (define sess (make-session))
  (for ([nt extra-list])
    (define err (import-into! sess (car nt) (cdr nt)))
    (when err
      (set-box! skipped
                (cons (hasheq 'name (symbol->string (car nt)) 'message (hash-ref err 'message))
                      (unbox skipped)))))
  (define dk (hash-ref req 'deck #f))
  (define deck-error
    (and (hash? dk)
         (import-into! sess (string->symbol (hash-ref dk 'name "mine")) (hash-ref dk 'text ""))))
  (define q0 (hash-ref req 'query ""))
  (cond
    [deck-error (hasheq 'ok #f 'stage "deck" 'query q0 'deck deck-error 'message (hash-ref deck-error 'message))]
    [else
     ;; one edit, or several in order (rapid edits are resent together against the last
     ;; confirmed query; each is validated against the query the previous one produced)
     (define eds (let ([one (hash-ref req 'edit #f)] [many (hash-ref req 'edits '())])
                   (append (if (hash? one) (list one) '()) (if (list? many) (filter hash? many) '()))))
     (let loop ([q q0] [remaining eds])
       (ensure-refs! sess q)
       (cond
         [(null? remaining) (explain-query sess q #:check-opening? (eq? (hash-ref req 'checkOpening #f) #t))]
         [else
          (define next (with-handlers ([exn:pdl? values]) (apply-edit sess q (car remaining))))
          (if (exn? next)
              (hasheq 'ok #f 'stage "edit" 'query q 'message (exn-message next)
                      'diagnostic (query-diagnostic q '() sess next (exn-message next)))
              (loop next (cdr remaining)))]))]))

;; `pdl explain`: one JSON request on stdin, one JSON reply on stdout.
(define (explain-main)
  (define req (read-json (current-input-port)))
  (write-json (explain-request (if (hash? req) req (hasheq))))
  (newline))
