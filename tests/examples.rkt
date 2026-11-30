#lang racket/base
;; The Insert example picker's data (data/examples.json) against this commit. Every workspace example
;; is rerun through the same explainer the browser calls and compared with the result recorded when it
;; was first executed; every REPL recipe is run as the exact copyable shell command; every suggested
;; variation must still be a valid question. Adding an example adds its own test here.
(require rackunit racket/list racket/string racket/file racket/port racket/system racket/runtime-path json
         "../src/explain.rkt" "../src/parse.rkt" "../src/errors.rkt" "../src/catalog.rkt" "../src/catalog-data.rkt")

(current-catalog (standard-catalog))
(define-runtime-path root "..")
(define data (call-with-input-file (build-path root "data" "examples.json") read-json))
(define examples (hash-ref data 'examples))
(define groups (hash-ref data 'groups))
(define collection (hash-ref (call-with-input-file (build-path root "data" "collection.json") read-json) 'decks))
(define (workspace) (filter (lambda (e) (equal? (hash-ref e 'mode) "workspace")) examples))
(define (recipes) (filter (lambda (e) (equal? (hash-ref e 'mode) "repl")) examples))
(define (by-id id) (findf (lambda (e) (equal? (hash-ref e 'id) id)) examples))

;; the library as the browser sends it: every example deck registered, imported only when named
(define (deck-text d)
  (file->string (if (equal? (hash-ref d 'dir #f) "data") (build-path root "data" (hash-ref d 'file)) (build-path root "data" "decks" (hash-ref d 'file)))))
(define library
  (for/list ([d collection]) (hasheq 'name (hash-ref d 'id) 'text (deck-text d) 'label (hash-ref d 'label) 'note (hash-ref d 'note) 'lazy #t)))
(define (ask query) (explain-request (hasheq 'query query 'decks library 'deckChoices (map (lambda (d) (hash-ref d 'id)) collection))))

;; the same rewriting the picker does when the player's deck is not Riley's
(define (for-deck text deck) (if (equal? deck "riley") text (regexp-replace* #px"\\briley\\b" text deck)))
;; timings differ between runs; everything else must match
(define (norm s) (string-trim (regexp-replace* #px"[0-9]+ ms" s "N ms")))

;; ---- the data itself
(test-case "the inventory is all here: 24 workspace examples and 7 REPL recipes, unique ids"
  (check-equal? (length examples) 31)
  (check-equal? (length (workspace)) 24)
  (check-equal? (length (recipes)) 7)
  (check-equal? (length (remove-duplicates (map (lambda (e) (hash-ref e 'id)) examples))) 31))

(test-case "the Andrew comparison reports both deck inputs and each pilot's setup coverage"
  (define e (by-id "andrew-budew-ultra-ball"))
  (define result (hash-ref (ask (hash-ref e 'dsl)) 'result))
  (define coverage (hash-ref result 'setupCoverage))
  (check-equal? (map (lambda (c) (hash-ref c 'deck)) coverage) '("andrew_worlds" "andrew_budew_swap"))
  (for ([c coverage] [balls '(3 4)])
    (define cards (hash-ref c 'cards))
    (define (card name) (findf (lambda (row) (equal? (hash-ref row 'name) name)) cards))
    (check-equal? (hash-ref c 'seat) "first")
    (check-equal? (hash-ref c 'horizon) 1)
    (check-equal? (hash-ref c 'trials) 10000)
    (check-equal? (hash-ref (card "Ultra Ball") 'copies) balls)
    (check-equal? (hash-ref (card "Ultra Ball") 'status) "used")
    (check-equal? (hash-ref (card "Lillie's Determination") 'status) "unused")
    (check-equal? (hash-ref (card "Meowth ex") 'status) "unsupported")))

(test-case "every example belongs to a group, has a question, what it needs, a result and a cost"
  (define gids (map (lambda (g) (hash-ref g 'id)) groups))
  (for ([e examples])
    (define id (hash-ref e 'id))
    (check-true (and (member (hash-ref e 'group) gids) #t) id)
    (for ([k '(question dsl expected category)]) (check-true (and (string? (hash-ref e k #f)) (> (string-length (hash-ref e k)) 0)) (format "~a ~a" id k)))
    (check-true (pair? (hash-ref e 'prerequisites)) id)
    (check-true (and (member (hash-ref (hash-ref e 'cost) 'classification) '("quick" "moderate" "expensive")) #t) id)
    (check-true (and (member (hash-ref e 'resultKind) '("exact" "estimate" "mixed" "deterministic")) #t) id)
    (for ([d (hash-ref e 'workspaceDecks '())])
      (check-true (and (member d (map (lambda (c) (hash-ref c 'id)) collection)) #t) (format "~a: deck ~a is in the collection" id d))))
  (for ([g groups]) (check-true (pair? (filter (lambda (e) (equal? (hash-ref e 'group) (hash-ref g 'id))) examples)) (hash-ref g 'id))))

(test-case "the picker leads with a relational query that returns several rows"
  (define lead (findf (lambda (e) (equal? (hash-ref e 'group) (hash-ref (car groups) 'id))) examples))
  (check-equal? (hash-ref (car groups) 'id) "relational")
  (check-equal? (hash-ref lead 'id) "riley-basic-pairs")
  (check-true (>= (length (hash-ref (hash-ref lead 'observed) 'rows)) 2))
  ;; and the next one shows that an empty answer is a result too
  (check-equal? (hash-ref (hash-ref (by-id "riley-no-three-of-basic") 'observed) 'status) "false"))

(test-case "every capability the player should discover is in the picker"
  (define chips (map (lambda (g) (hash-ref g 'chip)) groups))
  (for ([want '("Shared variables" "Catalog" "Deck edits & legality" "Opening-hand odds" "Simulations" "Metrics & policies")])
    (check-true (and (member want chips) #t) want))
  (define caps (append-map (lambda (e) (hash-ref e 'capabilities)) examples))
  (for ([want '("shared variables" "legal/1" "metric definition" "labeled clauses" "compare policy" "compare metric" "simulate/6" "simulate_compare/7" "partial")])
    (check-true (ormap (lambda (c) (regexp-match? (regexp-quote want) c)) caps) want)))

(test-case "workspace DSL is one query; a question that names a deck can be rewritten for another"
  (for ([e (workspace)])
    (define goals (parse-query (hash-ref e 'dsl)))
    (check-true (pair? goals) (hash-ref e 'id))
    (when (hash-ref e 'questionTemplate #f)
      (check-regexp-match #rx"{deck}" (hash-ref e 'questionTemplate)))
    (for ([d '("riley")] #:when (member d (hash-ref e 'workspaceDecks '())))
      (check-regexp-match #px"\\briley\\b" (hash-ref e 'dsl)))))

;; ---- re-run all 23 against this commit
(test-case "all 24 workspace examples give the recorded result"
  (for ([e (workspace)])
    (define id (hash-ref e 'id))
    (define want (hash-ref e 'observed))
    (define r (ask (hash-ref e 'dsl)))
    (check-true (hash-ref r 'ok) id)
    (define res (hash-ref r 'result))
    (check-equal? (hash-ref res 'status) (hash-ref want 'status) (format "~a status" id))
    (case (hash-ref want 'status)
      [("values")
       (check-equal? (hash-ref res 'vars) (hash-ref want 'variables) (format "~a variables" id))
       (check-equal? (for/list ([row (hash-ref res 'rows)])
                       (for/hasheq ([b row]) (values (string->symbol (hash-ref b 'var)) (hash-ref b 'exact))))
                     (hash-ref want 'rows) (format "~a rows" id))]
      [("error") (check-equal? (hash-ref res 'message) (hash-ref want 'diagnostic) (format "~a diagnostic" id))]
      [else (void)])
    (when (hash-ref want 'printed #f)
      (check-equal? (norm (hash-ref res 'output)) (norm (hash-ref want 'printed)) (format "~a printed output" id)))
    ;; an estimate says so
    (when (equal? (hash-ref e 'resultKind) "estimate") (check-true (hash-ref res 'estimate) id))))

(test-case "the same examples answer for another deck (the picker rewrites riley to the chosen deck)"
  ;; a question about someone else's list answers about that list, exactly as typing it would
  (define e (by-id "riley-basic-pairs"))
  (define r (ask (for-deck (hash-ref e 'dsl) "diego_worlds")))
  (check-true (hash-ref r 'ok))
  (define rows (hash-ref (hash-ref r 'result) 'rows))
  (check-true (> (length rows) 0))
  (check-not-equal? (for/list ([row rows]) (hash-ref (car row) 'exact)) (for/list ([row (hash-ref (hash-ref e 'observed) 'rows)]) (hash-ref row 'Card)))
  ;; a card this deck does not play is an honest zero, not a failure
  (define z (ask (for-deck "prob(riley, kept_seven, in_hand(budew), P)." "diego_worlds")))
  (check-equal? (hash-ref (car (car (hash-ref (hash-ref z 'result) 'rows))) 'exact) "0"))

(test-case "deck-changing examples work on a temporary copy: nothing is left behind"
  (for ([id '("second-ace-spec" "budew-lillie-routes")])
    (define e (by-id id))
    (check-true (regexp-match? #px"\\bcopy\\(" (hash-ref e 'dsl)) id)
    (check-true (hash-ref (ask (hash-ref e 'dsl)) 'ok) id))
  ;; each run is its own session, so the copy made by the example is gone afterwards
  (define leaked (ask "in_deck(ace_probe, C)."))
  (check-equal? (hash-ref (hash-ref leaked 'result) 'status) "error")
  (check-regexp-match #rx"no deck named ace_probe" (hash-ref (hash-ref leaked 'result) 'message))
  ;; and the same example runs against a different source deck
  (define on-diego (ask (for-deck (hash-ref (by-id "second-ace-spec") 'dsl) "diego_worlds")))
  (check-true (hash-ref on-diego 'ok)))

(test-case "every suggested change is still a valid question, and the quick ones run"
  (for* ([e (workspace)] [v (hash-ref e 'variations)])
    (define id (hash-ref e 'id))
    (define from (hash-ref v 'from)) (define to (hash-ref v 'to))
    (define dsl (hash-ref e 'dsl))
    (define ex (lambda (s) (string-replace s "{deck}" "riley")))
    (check-true (string-contains? dsl (ex from)) (format "~a: ~a applies" id (hash-ref v 'label)))
    (define changed (string-replace dsl (ex from) (ex to)))
    (check-not-equal? changed dsl)
    (check-true (pair? (parse-query changed)) (format "~a: ~a parses" id (hash-ref v 'label)))
    (when (equal? (hash-ref (hash-ref e 'cost) 'classification) "quick")
      (define r (ask changed))
      (check-true (hash-ref r 'ok) (format "~a: ~a" id (hash-ref v 'label)))
      (check-not-equal? (hash-ref (hash-ref r 'result) 'status) "error" (format "~a: ~a runs" id (hash-ref v 'label))))))

;; ---- the REPL recipes: the exact command the picker copies
(define (command e)
  (format "./bin/pdl repl~a <<'PDL'\n~a\nPDL\n" (if (equal? (hash-ref e 'catalog) "slice") " --catalog slice" "") (hash-ref e 'dsl)))
(test-case "all 7 REPL recipes, run as the copyable command, give the recorded transcript"
  (for ([e (recipes)])
    (define id (hash-ref e 'id))
    (define out (with-output-to-string (lambda () (parameterize ([current-directory root] [current-error-port (open-output-nowhere)])
                                                    (system* "/bin/sh" "-c" (command e))))))
    (check-equal? (norm out) (norm (hash-ref (hash-ref e 'observed) 'transcript)) id)))

(test-case "recipes say what they need, and the odd ones say so"
  (for ([e (recipes)])
    (check-true (pair? (hash-ref e 'prerequisites)) (hash-ref e 'id)))
  (check-equal? (hash-ref (by-id "odds-04") 'catalog) "slice")
  (check-true (ormap (lambda (p) (regexp-match? #rx"stdin|input" p)) (hash-ref (by-id "paste-a-list") 'prerequisites)))
  (check-regexp-match #rx"\nend\\." (hash-ref (by-id "paste-a-list") 'dsl)))
