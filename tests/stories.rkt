#lang racket/base
;; The story data (data/stories.json, data/decks/*.txt) is the contract for the first-run
;; experience. Every deck imports as 60 legal cards, every step's template expands to a query
;; the normal engine path answers with the expected exact fraction, and the answers behave as
;; the stories claim. Adding a story means adding data; this test then covers it.
(require rackunit racket/list racket/string racket/file racket/runtime-path json
         "../src/explain.rkt" "../src/importer.rkt" "../src/deck.rkt" "../src/errors.rkt"
         "../src/catalog.rkt" "../src/catalog-data.rkt")

;; The workspace runs on the Standard catalog (bin/pdl selects it at startup); so do these tests.
(current-catalog (standard-catalog))

(define-runtime-path root "..")
(define data (call-with-input-file (build-path root "data" "stories.json") read-json))
(define decks (hash-ref (call-with-input-file (build-path root "data" "collection.json") read-json) 'decks))
(define stories (hash-ref data 'stories))
(define (deck-by-id id) (findf (lambda (d) (equal? (hash-ref d 'id) id)) decks))
(define (deck-text d)
  (file->string (if (equal? (hash-ref d 'dir #f) "data") (build-path root "data" (hash-ref d 'file)) (build-path root "data" "decks" (hash-ref d 'file)))))
;; only the lists these stories use, so each question imports what it needs
(define story-decks (remove-duplicates (append-map (lambda (s) (hash-ref s 'decks)) stories)))
(define (request-decks) (for/list ([d decks] #:when (member (hash-ref d 'id) story-decks))
                          (hasheq 'name (hash-ref d 'id) 'text (deck-text d) 'label (hash-ref d 'label) 'note (hash-ref d 'note))))

(define (fill template bind)
  (for/fold ([s template]) ([(k v) (in-hash bind)]) (string-replace s (format "{~a}" k) v)))
(define (ask query [choices #f])
  (explain-request (let ([r (hasheq 'query query 'decks (request-decks))])
                     (if choices (hash-set r 'deckChoices choices) r))))
(define (the-value r) (car (car (hash-ref (hash-ref r 'result) 'rows))))
(define (counts text)
  (define h (make-hash))
  (for ([l (string-split text "\n")] #:when (regexp-match #px"^[0-9]+ " l))
    (define m (regexp-match #px"^([0-9]+) (.+?)( [A-Z0-9-]+ [0-9A-Za-z]+)?$" l))
    (hash-update! h (caddr m) (lambda (n) (+ n (string->number (cadr m)))) 0))
  h)

(test-case "every registered list imports as 60 legal cards"
  (for ([d decks])
    (define text (deck-text d))
    (define imported (import-deck-text 'x text "list"))
    (check-equal? (deck-size imported) 60 (hash-ref d 'id))
    (check-equal? (deck-status (deck-finalize imported)) 'final)
    (check-true (regexp-match? #rx"^https://" (hash-ref (hash-ref d 'source) 'url)))
    (check-regexp-match #rx"Source: https://" text)))

(test-case "the story files are self-consistent"
  (for ([s stories])
    (check-true (pair? (hash-ref s 'steps)) (hash-ref s 'id))
    (for ([id (hash-ref s 'decks)]) (check-true (and (deck-by-id id) #t) id))
    (for ([st (hash-ref s 'steps)])
      (define q (hash-ref st 'query))
      (define bind (hash-ref q 'bind))
      (define slots (map cadr (regexp-match* #px"\\{([a-z_]+)\\}" (hash-ref q 'template) #:match-select values)))
      (for ([slot slots]) (check-true (hash-has-key? bind (string->symbol slot)) (format "~a: slot ~a unbound" (hash-ref st 'id) slot)))
      (check-true (and (member (hash-ref bind 'deck) (hash-ref s 'decks)) #t) "the starting deck belongs to the story")
      ;; each moment has at least one source, and footage is dated with a timestamp
      (for ([p (hash-ref (hash-ref st 'moment) 'paragraphs)])
        (check-true (pair? (hash-ref p 'sources)))
        (for ([src (hash-ref p 'sources)] #:when (equal? (hash-ref src 'kind) "footage"))
          (check-regexp-match #px"youtube\\.com/watch\\?v=[\\w-]+&t=\\d+s$" (hash-ref src 'url))
          (check-regexp-match #px"^\\d+:\\d\\d(:\\d\\d)?$" (hash-ref src 'at)))))))

(test-case "every expected answer comes out of the normal query path, exactly"
  (for* ([s stories] [st (hash-ref s 'steps)] [e (hash-ref st 'expect)])
    (define q (fill (hash-ref (hash-ref st 'query) 'template) (hash-ref e 'bind)))
    (define r (ask q (hash-ref s 'decks)))
    (check-true (hash-ref r 'ok) q)
    (define v (the-value r))
    (check-equal? (hash-ref v 'exact) (hash-ref e 'fraction) q)
    (check-equal? (hash-ref v 'display) (hash-ref e 'percent) q)))

(test-case "story 1: the swap trades Budew for Ultra Ball; the lists differ as sourced"
  (define naic (counts (deck-text (deck-by-id "andrew_naic"))))
  (define worlds (counts (deck-text (deck-by-id "andrew_worlds"))))
  (check-equal? (list (hash-ref naic "Budew") (hash-ref naic "Ultra Ball")) '(1 4))
  (check-equal? (list (hash-ref worlds "Budew") (hash-ref worlds "Ultra Ball")) '(2 3))
  ;; the whole difference between the two lists, so nothing else is silently attributed to the swap
  (check-equal? (sort (for/list ([k (remove-duplicates (append (hash-keys naic) (hash-keys worlds)))]
                                 #:unless (= (hash-ref naic k 0) (hash-ref worlds k 0)))
                        (list k (hash-ref naic k 0) (hash-ref worlds k 0))) string<? #:key car)
                '(("Budew" 1 2) ("Darkness Energy" 2 3) ("Psychic Energy" 4 3) ("Ultra Ball" 4 3))))

(test-case "story 2: four Poffin, a tie on Poffin, and a gap on Ultra Ball"
  (define brent (counts (deck-text (deck-by-id "brent_worlds"))))
  (define andrew (counts (deck-text (deck-by-id "andrew_worlds"))))
  (check-equal? (hash-ref brent "Buddy-Buddy Poffin") 4)
  (check-equal? (hash-ref andrew "Buddy-Buddy Poffin") 4)
  (define (p deck card) (hash-ref (the-value (ask (format "prob(~a, kept_seven, in_hand(~a), P)." deck card))) 'exact))
  (check-equal? (p "brent_worlds" "buddy_buddy_poffin") (p "andrew_worlds" "buddy_buddy_poffin"))
  (check-not-equal? (p "brent_worlds" "ultra_ball") (p "andrew_worlds" "ultra_ball"))
  ;; missing Poffin is the complement of holding one
  (define miss (the-value (ask "prob(brent_worlds, kept_seven, not(in_hand(buddy_buddy_poffin)), P).")))
  (check-equal? (hash-ref miss 'display) "62.12%"))

(test-case "attribution: the Round 3 moment and the semifinal moment keep their own sources"
  (define brent (findf (lambda (s) (equal? (hash-ref s 'id) "brent-no-poffin")) stories))
  (define (urls step) (for*/list ([p (hash-ref (hash-ref step 'moment) 'paragraphs)] [src (hash-ref p 'sources)]) (hash-ref src 'url)))
  (define-values (r3 semi) (values (first (hash-ref brent 'steps)) (second (hash-ref brent 'steps))))
  (check-regexp-match #rx"Round 3" (hash-ref (hash-ref r3 'moment) 'kicker))
  (check-regexp-match #rx"Madsen" (hash-ref (hash-ref r3 'moment) 'kicker))
  (check-regexp-match #rx"Top 4" (hash-ref (hash-ref semi 'moment) 'kicker))
  (check-regexp-match #rx"Hedrick" (hash-ref (hash-ref semi 'moment) 'kicker))
  (check-true (ormap (lambda (u) (regexp-match? #rx"round-3-tonisson-vs-madsen" u)) (urls r3)))
  (check-false (ormap (lambda (u) (regexp-match? #rx"top-4|qwBID2ApsOY" u)) (urls r3)))
  (check-true (ormap (lambda (u) (regexp-match? #rx"top-4-tonisson-vs-hedrick" u)) (urls semi)))
  (check-false (ormap (lambda (u) (regexp-match? #rx"round-3|iEM8bQbnA90" u)) (urls semi))))

(test-case "the deck slot offers the story decks with their labels, nothing else"
  (define r (ask "prob(andrew_naic, kept_seven, in_hand(budew), P)." '("andrew_naic" "andrew_worlds")))
  (define deck-term (for/first ([t (hash-ref r 'terms)] #:when (equal? (hash-ref t 'role) "deck")) t))
  (check-equal? (hash-ref deck-term 'phrase) "Andrew’s NAIC list")
  (define options (hash-ref (car (hash-ref deck-term 'edits)) 'options))
  (check-equal? (map (lambda (o) (hash-ref o 'text)) options) '("andrew_naic" "andrew_worlds"))
  (check-equal? (map (lambda (o) (hash-ref o 'note)) options) '("NAIC · 17th" "Worlds · 1st"))
  ;; switching the deck is an ordinary validated edit and re-evaluates
  (define edited (explain-request (hasheq 'query "prob(andrew_naic, kept_seven, in_hand(budew), P)." 'decks (request-decks)
                                          'deckChoices '("andrew_naic" "andrew_worlds")
                                          'edits (list (hasheq 'term (hash-ref deck-term 'id) 'slot 0 'text "andrew_worlds")))))
  (check-equal? (hash-ref (the-value edited) 'exact) "80997/284381")
  ;; a deck outside the offered choices is refused
  (define refused (explain-request (hasheq 'query "prob(andrew_naic, kept_seven, in_hand(budew), P)." 'decks (request-decks)
                                           'deckChoices '("andrew_naic" "andrew_worlds")
                                           'edits (list (hasheq 'term (hash-ref deck-term 'id) 'slot 0 'text "brent_worlds")))))
  (check-false (hash-ref refused 'ok)))

(test-case "a list that cannot be imported is skipped and reported, the rest still answers"
  (define r (explain-request (hasheq 'query "prob(andrew_worlds, kept_seven, in_hand(budew), P)."
                                     'decks (append (request-decks) (list (hasheq 'name "broken" 'text "1 Not A Card"))))))
  (check-true (hash-ref r 'ok))
  (check-equal? (hash-ref (the-value r) 'exact) "80997/284381")
  (check-equal? (map (lambda (i) (hash-ref i 'name)) (hash-ref r 'deckIssues)) '("broken")))
