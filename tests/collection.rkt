#lang racket/base
;; The example-deck collection (data/collection.json, data/decks/*.txt): enough sourced lists across
;; enough different archetypes, every one importing as a legal 60-card deck on the supported catalog,
;; with card counts and printings reported honestly. Also the engine's handling of a whole library:
;; lazy registration, disabled choices with reasons, and zero results shown as zero.
(require rackunit racket/list racket/string racket/file racket/runtime-path json
         "../src/explain.rkt" "../src/importer.rkt" "../src/deck.rkt" "../src/errors.rkt"
         "../src/catalog.rkt" "../src/catalog-data.rkt")

(current-catalog (standard-catalog))
(define-runtime-path root "..")
(define manifest (call-with-input-file (build-path root "data" "collection.json") read-json))
(define decks (hash-ref manifest 'decks))
(define (deck-text d)
  (file->string (if (equal? (hash-ref d 'dir #f) "data") (build-path root "data" (hash-ref d 'file)) (build-path root "data" "decks" (hash-ref d 'file)))))
(define (by-id id) (findf (lambda (d) (equal? (hash-ref d 'id) id)) decks))

(test-case "only a nearby name in the queried deck supports a spelling repair"
  (define d (string-replace (deck-text (by-id "riley")) "2 Budew ASC 16" "2 Duraludon PFL 74"))
  (define (ask q)
    (explain-request (hasheq 'query q 'decks (list (hasheq 'name "duraldon" 'text d)))))
  (define r (ask " % 🦉 duraldon\n count(duraldon, duraldon, N). "))
  (define diagnostic (hash-ref r 'diagnostic))
  (check-equal? (hash-ref diagnostic 'message) "I couldn’t find ‘duraldon’. Did you mean ‘duraludon’?")
  (define predecessor (ask "count(duraldon, pre(duraldon), N)."))
  (check-equal? (hash-ref (hash-ref predecessor 'diagnostic) 'message) (hash-ref diagnostic 'message))
  ;; The comment and deck name are not the failed selector. The owl is two UTF-16 units.
  (check-equal? (hash-ref diagnostic 'spans) (list (hasheq 'start 32 'end 40)))
  (define absent (ask "count(riley, duraldon, N)."))
  (check-false (string-contains? (hash-ref (hash-ref absent 'diagnostic) 'message) "Did you mean"))
  (for ([q '("in_deck(riley, duraludon)." "prob(riley, raw_seven, in_hand(duraludon), P).")]
        [status '("false" "values")])
    (define answer (ask q))
    (check-equal? (hash-ref (hash-ref answer 'result) 'status) status)
    (check-false (hash-has-key? answer 'diagnostic))))

(test-case "role failures point at the conflicting arguments even inside the same goal"
  (for ([q '("card(C), % C in a comment\n in_deck(riley, C, N)."
             "in_deck(riley, C, N), card(C)." "in_deck(riley, C, C).")])
    (define diagnostic (hash-ref (explain-request (hasheq 'query q)) 'diagnostic))
    (define spans (hash-ref diagnostic 'spans))
    (check-equal? (map (lambda (s) (substring q (hash-ref s 'start) (hash-ref s 'end))) spans) '("C" "C"))
    (check-equal? (hash-ref (cadr spans) 'start) (caar (reverse (regexp-match-positions* #rx"C" q))))
    (check-true (string-contains? (hash-ref diagnostic 'message) "card name"))
    (check-regexp-match #rx"printing ID|number" (hash-ref diagnostic 'message))))

(test-case "syntax, runtime and invalid-list diagnostics preserve the source of the failure"
  (for ([q '("count(riley, budew, N)   @." "count(riley, budew N)."
             "legal(riley), eval(riley, 1 / count(type(water)), N)."
             "legal(riley), frobnicate(riley)." "prob(mine, raw_seven, in_hand(budew), P)."
             "count(riley, hp_at_most(water), N).")]
        [fragment '("@" "N" "count(type(water))" "frobnicate" "mine" "hp_at_most(water)")])
    (define r (explain-request (hasheq 'query q 'decks (list (hasheq 'name "mine" 'text "recheck damage" 'lazy #t)))))
    (define diagnostic (hash-ref r 'diagnostic))
    (define span (car (hash-ref diagnostic 'spans)))
    (check-equal? (substring q (hash-ref span 'start) (hash-ref span 'end)) fragment)
    (when (equal? fragment "hp_at_most(water)")
      (check-regexp-match #rx"takes one integer" (hash-ref diagnostic 'message)))
    (when (equal? fragment "mine")
      (check-regexp-match #rx"Row 1 .*recheck damage.*cannot read this row" (hash-ref diagnostic 'message)))))

(test-case "the collection is big and varied enough"
  (check-true (<= 10 (length decks) 12) (format "~a decks" (length decks)))
  (check-true (>= (length (remove-duplicates (map (lambda (d) (hash-ref d 'archetype)) decks))) 6))
  (check-equal? (length (remove-duplicates (map (lambda (d) (hash-ref d 'id)) decks))) (length decks) "unique ids")
  (check-equal? (length (remove-duplicates (map (lambda (d) (hash-ref d 'label)) decks))) (length decks) "unique labels"))

(test-case "every deck is named, dated and sourced, and says what is and is not confirmed"
  (for ([d decks])
    (define id (hash-ref d 'id))
    (check-regexp-match #px"^[a-z][a-z0-9_]*$" id)
    (for ([k '(label note archetype player place event date file)])
      (check-true (and (string? (hash-ref d k #f)) (> (string-length (hash-ref d k)) 0)) (format "~a ~a" id k)))
    (check-regexp-match #rx"^https://" (hash-ref (hash-ref d 'source) 'url) id)
    (define counts (hash-ref d 'counts))
    (check-true (and (member (hash-ref counts 'status) '("confirmed" "single-source")) #t) id)
    (check-equal? (hash-ref counts 'total) 60 id)
    ;; confirmed means a second page agreed, so the second page must be named
    (when (equal? (hash-ref counts 'status) "confirmed")
      (check-regexp-match #rx"^https://" (hash-ref (hash-ref counts 'crossCheck) 'url) id))
    ;; no source says which printings were registered, so no deck may claim it
    (check-equal? (hash-ref (hash-ref d 'printings) 'status) "unverified" id)
    (unless (equal? (hash-ref d 'dir #f) "data")
      (check-true (and (member (hash-ref d 'file) (map path->string (directory-list (build-path root "data" "decks")))) #t)
                  (format "~a: file exists in data/decks" id)))))

(test-case "every list imports on the supported catalog as a legal 60-card deck with a Basic"
  (for ([d decks])
    (define imported (import-deck-text 'x (deck-text d) "list"))
    (check-equal? (deck-size imported) 60 (hash-ref d 'id))
    (define final (deck-finalize imported))     ; exactly 60, a Basic, every printing eligible
    (check-equal? (deck-status final) 'final)
    (check-true (> (deck-basic-count final) 0) (hash-ref d 'id))
    (check-regexp-match #rx"Source: https://" (deck-text d))))

(test-case "the library is registered, not imported: the deck slot offers all of it at once"
  (define lib (for/list ([d decks]) (hasheq 'name (hash-ref d 'id) 'text (deck-text d) 'label (hash-ref d 'label) 'note (hash-ref d 'note) 'lazy #t)))
  (define ids (map (lambda (d) (hash-ref d 'id)) decks))
  (define r (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew), P)." 'decks lib 'deckChoices ids)))
  (check-true (hash-ref r 'ok))
  (define dt (for/first ([t (hash-ref r 'terms)] #:when (equal? (hash-ref t 'role) "deck")) t))
  (check-equal? (map (lambda (o) (hash-ref o 'text)) (hash-ref (car (hash-ref dt 'edits)) 'options)) ids)
  ;; switching to a library deck imports it then, and only changes the deck
  (define sw (explain-request (hasheq 'query "prob(riley, kept_seven, in_hand(budew), P)." 'decks lib 'deckChoices ids
                                      'edits (list (hasheq 'term (hash-ref dt 'id) 'slot 0 'text "aarni_worlds")))))
  (check-equal? (hash-ref sw 'query) "prob(aarni_worlds, kept_seven, in_hand(budew), P).")
  (check-true (hash-ref sw 'ok)))

(test-case "a question that legitimately has no cards behind it answers zero, not an error"
  (define lib (for/list ([d decks]) (hasheq 'name (hash-ref d 'id) 'text (deck-text d) 'label (hash-ref d 'label) 'note (hash-ref d 'note) 'lazy #t)))
  ;; Diego plays Alakazam: no Budew at all
  (define r (explain-request (hasheq 'query "prob(diego_worlds, kept_seven, in_hand(budew), P)." 'decks lib)))
  (define v (car (car (hash-ref (hash-ref r 'result) 'rows))))
  (check-equal? (hash-ref v 'exact) "0")
  (check-equal? (hash-ref v 'display) "0.00%")
  ;; and a query with no solutions says so
  (define none (explain-request (hasheq 'query "in_deck(diego_worlds, budew)." 'decks lib)))
  (check-equal? (hash-ref (hash-ref none 'result) 'status) "false"))

(test-case "the player's list: usable, or a disabled choice that says why, never silently missing"
  (define lib (for/list ([d decks]) (hasheq 'name (hash-ref d 'id) 'text (deck-text d) 'label (hash-ref d 'label) 'note (hash-ref d 'note) 'lazy #t)))
  (define ids (append (map (lambda (d) (hash-ref d 'id)) decks) '("mine")))
  (define (ask mine-text query [edits '()])
    (explain-request (hasheq 'query query 'deckChoices ids 'edits edits
                             'decks (append lib (list (hasheq 'name "mine" 'text mine-text 'label "my list" 'note "yours"))))))
  (define (deck-options r)
    (hash-ref (car (hash-ref (for/first ([t (hash-ref r 'terms)] #:when (equal? (hash-ref t 'role) "deck")) t) 'edits)) 'options))
  (define (mine-option r) (for/first ([o (deck-options r)] #:when (equal? (hash-ref o 'text) "mine")) o))
  (define good (deck-text (by-id "andrew_worlds")))
  (define ok (ask good "prob(riley, kept_seven, in_hand(budew), P)."))
  (check-false (hash-ref (mine-option ok) 'disabled #f))
  (check-equal? (hash-ref (mine-option ok) 'note) "yours")
  ;; unfinished: 59 cards, then blank, then a row the catalog does not know
  (for ([text (list (string-join (drop-right (string-split good "\n") 1) "\n") "" "4 Nonexistent Card")]
        [why '(#rx"cards, need exactly 60" #rx"^empty$" #rx"row")])
    (define r (ask text "prob(riley, kept_seven, in_hand(budew), P)."))
    (check-true (hash-ref r 'ok))
    (check-regexp-match why (hash-ref (mine-option r) 'disabled))
    ;; the choice is shown but cannot be taken
    (define refused (ask text "prob(riley, kept_seven, in_hand(budew), P)."
                         (list (hasheq 'term (hash-ref (for/first ([t (hash-ref r 'terms)] #:when (equal? (hash-ref t 'role) "deck")) t) 'id) 'slot 0 'text "mine"))))
    (check-false (hash-ref refused 'ok))
    ;; asking about it explains, and the rest of the question is untouched
    (define about (ask text "prob(mine, kept_seven, in_hand(budew), P)."))
    (check-regexp-match #rx"^The list mine could not be used: " (hash-ref (hash-ref about 'result) 'message))))
