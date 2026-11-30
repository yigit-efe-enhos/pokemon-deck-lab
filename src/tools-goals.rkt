#lang racket/base
;; Goals that describe things: printings of a card, a deck summary (composition,
;; legality, Basics and their opening odds), and effect coverage of a deck under
;; a scenario and pilot. Coverage separates three facts that are easy to conflate:
;; a card can be legal, searchable, and still have an effect the lab does not model.
(require racket/list racket/string
         "errors.rkt" "catalog.rkt" "deck.rkt" "parse.rkt" "expr.rkt" "prob.rkt"
         "pilot.rkt" "engine.rkt")
(provide print-printings print-describe print-coverage print-catalog-info setup-effect-coverage)

(define (pct q) (format-percent q))

(define (cat-counts d)
  (define (n pred) (for/sum ([e (in-list (deck-printing-entries d))]) (if (pred (card-or-fail (car e))) (cdr e) 0)))
  (values (n (lambda (c) (eq? (card-category c) 'pokemon)))
          (n (lambda (c) (eq? (card-category c) 'trainer)))
          (n (lambda (c) (eq? (card-category c) 'energy)))))

(define (print-catalog-info)
  (define m (catalog-meta))
  (define (g k) (let ([x (assq k m)]) (if x (cdr x) "?")))
  (printf "Catalog: ~a\n" (g 'name))
  (printf "  date ~a; ~a printings; ~a card names\n" (g 'date) (length (catalog-cards)) (length (primary-cards)))
  (when (assq 'commit m)
    (printf "  source ~a @ ~a\n  corpus sha256 ~a\n  legality: regulation marks ~a, Basic Energy, and eligible reprints (see data/catalog/COVERAGE.md)\n"
            (g 'source) (substring (g 'commit) 0 10) (g 'corpus-sha256) (g 'legal-marks))))

(define (print-printings name-id)
  (define c (lookup-name name-id))
  (unless c (pdl-fail "~a is not a card name in this catalog (names are lowercase with underscores, e.g. lillies_determination)" name-id))
  (define ps (sort (name-printings name-id)
                   (lambda (a b) (define ca (card-or-fail a)) (define cb (card-or-fail b))
                     (cond [(not (eq? (card-legal? ca) (card-legal? cb))) (card-legal? ca)]
                           [else (string>? (or (card-reldate ca) "") (or (card-reldate cb) ""))]))))
  (printf "~a: ~a printing(s); canonical name `~a`\n" (card-name c) (length ps) name-id)
  (for ([p (in-list ps)])
    (define pc (card-or-fail p))
    (printf "  ~a  ~a  ~a  ~a\n" p (or (card-printing pc) "-") (or (card-mark pc) "-") (legality-note pc))))

(define (basics-of d)
  (for/list ([e (in-list (deck-name-entries d))] #:when (basic-pokemon? (lookup-name (car e)))) e))

(define (print-describe d metrics)
  (define-values (po tr en) (cat-counts d))
  (printf "Deck ~a (~a): ~a cards = ~a Pokémon, ~a Trainers, ~a Energy\n" (deck-name d) (deck-status d) (deck-size d) po tr en)
  (define bad (deck-illegal-printings d))
  (define snap (let ([m (assq 'date (catalog-meta))]) (if m (cdr m) catalog-date)))
  (define entries (deck-printing-entries d))
  (define unknown-dates (for/sum ([e entries]) (if (card-eligible-from (card-or-fail (car e))) 0 1)))
  (if (null? bad)
      (begin
        (printf "  Eligibility on ~a (regulation-mark / Basic-Energy / verified-reprint rules): all ~a printings pass\n" snap (length entries))
        (when (assq 'ban-list (catalog-meta))
          (printf "  Not checked: banned list (unverified); first tournament-eligible date unknown for ~a of ~a printings\n" unknown-dates (length entries))))
      (begin
        (printf "  NOT Standard-legal: ~a printing(s)\n" (length bad))
        (for ([c (in-list bad)]) (printf "    ~a ~a: ~a\n" (card-name c) (or (card-printing c) (card-id c)) (legality-note c)))))
  (let ([b (assq 'ban-list (catalog-meta))])
    (when (and b (equal? (cdr b) "unverified"))
      (printf "  Banned list: NOT checked. Ban status for ~a is unverified (no ban data in the sources); see data/catalog/COVERAGE.md\n"
              (let ([m (assq 'date (catalog-meta))]) (if m (cdr m) catalog-date)))))
  (define bs (basics-of d))
  (printf "  Basic Pokémon (~a): ~a\n" (for/sum ([b bs]) (cdr b))
          (string-join (for/list ([b bs]) (format "~a x~a" (card-name (lookup-name (car b))) (cdr b))) ", "))
  (cond
    [(and (eq? (deck-status d) 'final) (pair? bs))
     (printf "  Opening-hand odds that a given Basic is in the opening hand (exact):\n")
     (printf "    ~a  ~a  ~a\n" (pad "Basic" 22) (pad "raw seven" 12) "kept seven (>= 1 Basic)")
     (for ([b bs])
       (define ev (cmp 'in_hand (list (car b))))
       (printf "    ~a  ~a  ~a\n" (pad (card-name (lookup-name (car b))) 22)
               (pad (pct (event-prob d 'raw_seven ev)) 12) (pct (event-prob d 'kept_seven ev))))
     (printf "  P(opening seven has a Basic) = ~a\n" (pct (event-prob d 'raw_seven (cmp 'in_hand '(basic)))))]
    [(eq? (deck-status d) 'draft)
     (printf "  (finalize(~a) to get opening-hand odds)\n" (deck-name d))]))

(define (pad s n) (string-append s (make-string (max 0 (- n (string-length s))) #\space)))

;; action -> predicate over cards that implement it
(define action-cards
  (list (cons 'bench_from_hand (lambda (c) (basic-pokemon? c)))
        (cons 'evolve (lambda (c) (and (card-evolves-from c) #t)))
        (cons 'recon (lambda (c) (and (memq 'ability-recon-directive (card-tags c)) #t)))
        (cons 'poffin (lambda (c) (eq? (card-name-id c) 'buddy_buddy_poffin)))
        (cons 'pad (lambda (c) (eq? (card-name-id c) 'poke_pad)))
        (cons 'ultra_ball (lambda (c) (eq? (card-name-id c) 'ultra_ball)))
        (cons 'lillie (lambda (c) (eq? (card-name-id c) 'lillies_determination)))))

(define (poffin-searchable? c) (and (basic-pokemon? c) (card-hp c) (<= (card-hp c) 70)))
(define (pad-searchable? c) (and (eq? (card-category c) 'pokemon) (not (card-rulebox c))))

(define (names-of d pred)
  (for/list ([e (in-list (deck-name-entries d))] #:when (pred (lookup-name (car e))))
    (format "~a x~a" (card-name (lookup-name (car e))) (cdr e))))
(define (join-or-none l) (if (null? l) "none" (string-join l ", ")))

(define setup-effect-tags
  '(search search-energy draw hand-shuffle-draw bench-trigger-search ability-search ability-draw recover))

;; Setup effects only. Basic bench placement and an evolution card's ability to
;; evolve are separate from the named effect printed on the card.
(define (setup-effect-coverage d sc cp)
  (filter-map
   (lambda (entry)
     (define c (lookup-name (car entry)))
     (define action
       (for/first ([ac (in-list action-cards)]
                   #:unless (memq (car ac) '(bench_from_hand evolve))
                   #:when ((cdr ac) c))
         (car ac)))
     (define relevant? (or action (ormap (lambda (t) (memq t setup-effect-tags)) (card-tags c))))
     (and relevant?
          (hasheq 'name (card-name c)
                  'copies (cdr entry)
                  'status
                  (cond [(not action) "unsupported"]
                        [(and (memq action (compiled-pilot-actions cp))
                              (memq action (scenario-effects sc))
                              (not (and (eq? action 'lillie) (eq? (scenario-seat sc) 'first)
                                        (= (scenario-horizon sc) 1))))
                         "used"]
                        [else "unused"]))))
   (deck-name-entries d)))

;; sc: scenario or #f; cp: compiled pilot or #f
(define (print-coverage d sc cp)
  (printf "Effect coverage for deck ~a~a\n" (deck-name d)
          (if cp (format " under pilot ~a~a" (compiled-pilot-name cp) (if sc (format ", scenario ~a" (scenario-name sc)) "")) ""))
  (define used (if cp (compiled-pilot-actions cp) '()))
  (define enabled (if sc (scenario-effects sc) '()))
  (printf "  Executable here (the pilot plays these; the scenario enables them):\n")
  (for ([a (in-list used)])
    (define ns (names-of d (cdr (assq a action-cards))))
    (printf "    ~a [~a]: ~a\n" a (if (memq a enabled) "enabled" "NOT enabled by the scenario") (join-or-none ns)))
  (when (null? used) (printf "    (no pilot given)\n"))
  (printf "  Implemented in the lab but not played by this pilot:\n")
  (define unused (for/list ([ac (in-list action-cards)] #:unless (memq (car ac) used)
                            #:when (pair? (names-of d (cdr ac))))
                   ac))
  (for ([ac (in-list unused)])
    (printf "    ~a: ~a\n" (car ac) (join-or-none (names-of d (cdr ac)))))
  (when (null? unused) (printf "    none\n"))
  (define implemented? (lambda (c) (ormap (lambda (ac) ((cdr ac) c)) action-cards)))
  (printf "  Effects NOT implemented (these cards are still legal, counted, drawn, prized and shuffled):\n")
  (define trainers (names-of d (lambda (c) (and (eq? (card-category c) 'trainer) (not (implemented? c))))))
  (define specials (names-of d (lambda (c) (eq? (card-subcategory c) 'special-energy))))
  (define pokemon (names-of d (lambda (c) (and (eq? (card-category c) 'pokemon)
                                               (or (pair? (card-tags c)) (card-rulebox c)) (not (implemented? c))))))
  (printf "    Trainers: ~a\n    Special Energy: ~a\n    Pokémon with abilities/rules (attacks and abilities are not modeled for any Pokémon): ~a\n"
          (join-or-none trainers) (join-or-none specials) (join-or-none pokemon))
  (printf "  Searchable by implemented searches (legal and fetchable, whether or not their own effect is modeled):\n")
  (printf "    Buddy-Buddy Poffin (Basic, HP <= 70): ~a\n" (join-or-none (names-of d poffin-searchable?)))
  (printf "    Poké Pad (Pokémon without a Rule Box): ~a\n" (join-or-none (names-of d pad-searchable?)))
  (printf "    Ultra Ball (any Pokémon, simulator): ~a\n"
          (join-or-none (names-of d (lambda (c) (eq? (card-category c) 'pokemon))))))
