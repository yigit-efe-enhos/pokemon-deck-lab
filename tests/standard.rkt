#lang racket/base
;; Milestone F: the dated Standard catalog, tournament-list import, and the REPL on imported decks.
(require rackunit racket/list racket/port racket/string racket/system racket/file racket/runtime-path
         "../src/errors.rkt" "../src/catalog.rkt" "../src/catalog-data.rkt" "../src/deck.rkt"
         "../src/importer.rkt" "../src/repl.rkt" "../src/prob.rkt" "../src/expr.rkt" "../src/parse.rkt")

(define-runtime-path root "..")
(define std (standard-catalog))

(define-syntax-rule (in-std body ...) (parameterize ([current-catalog std]) body ...))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define (session-output input)
  (in-std
   (define sess (make-session))
   (with-output-to-string
     (lambda () (parameterize ([current-input-port (open-input-string input)]) (run-repl #:session sess))))))
(define riley-text (file->string (build-path root "data" "riley.txt")))
(define (imp text) (in-std (import-deck-text 'x text "list.txt")))
(define (check-pdl-error rx thunk)
  (check-exn (lambda (e) (and (exn:pdl? e) (regexp-match? rx (exn-message e)))) thunk))

;; ---- the catalog: pinned, dated, distinguishing names / printings / legality ---------
(test-case "catalog provenance is pinned and the numbers match the generated coverage report"
  (in-std
   (define (g k) (cdr (assq k (catalog-meta))))
   (check-equal? (g 'date) "2026-11-28")
   (check-equal? (g 'commit) "90f27d0e14cefe48ccb2b8922a7a356b2fcf0072")
   (check-equal? (g 'source) "https://github.com/PokemonTCG/pokemon-tcg-data")
   (check-equal? (length (catalog-cards)) 20961)       ; 20776 dataset printings + 185 supplement printings
   (check-equal? (length (primary-cards)) 4462)      ; Nidoran♀ spellings merge; case variants merge; Special Energy and supplement names split out
   (define by (for/fold ([h (hasheq)]) ([c (catalog-cards)]) (hash-update h (card-legality c) add1 0)))
   (check-equal? (hash-ref by 'legal) 3375)
   (check-equal? (hash-ref by 'legal-reprint) 129)
   (check-equal? (hash-ref by 'legal-basic-energy) 194)
   (check-equal? (hash-ref by 'unverified) 115)
   (check-equal? (hash-ref by 'not-legal) 17148)
   (define report (file->string (build-path root "data" "catalog" "COVERAGE.md")))
   (has #rx"eligible: regulation mark H or later \\| 3375" report)
   (has #rx"eligible: verified reprints \\| 129" report)
   (has #rx"Ban status is unresolved" report)))

(test-case "canonical names, printings and legality are separate things"
  (in-std
   ;; one name, several printings, only some legal
   (define ps (name-printings 'dreepy))
   (check-true (> (length ps) 4))
   (check-true (card-legal? (card-or-fail 'twm_128)))
   (check-false (card-legal? (card-or-fail 'fst_128)))               ; Fusion Strike Dreepy has rotated
   (check-equal? (card-name-id (card-or-fail 'fst_128)) 'dreepy)
   (check-equal? (card-mark (card-or-fail 'twm_128)) "H")
   ;; the data's own flag marks POR 81 "Not Legal"; the mark rule says legal (and it won Louisville)
   (check-equal? (card-legality (card-or-fail 'por_81)) 'legal)
   ;; eligible reprints: an F-mark Ultra Ball and a D-mark Boss's Orders play like the legal ones
   (check-equal? (card-legality (card-or-fail 'brs_150)) 'legal-reprint)
   (check-equal? (card-legality (card-or-fail 'rcl_154)) 'legal-reprint)
   ;; no mark and no legal reprint
   (check-equal? (card-legality (card-or-fail 'aor_1)) 'not-legal)
   (check-regexp-match #rx"NOT Standard-legal: regulation mark G is not legal on 2026-11-28"
                       (legality-note (let ([c (for/first ([c (catalog-cards)] #:when (equal? (card-mark c) "G")
                                                                              #:unless (card-legal? c)) c)]) c)))
   ;; slice names still resolve to the same canonical ids
   (for ([n '(budew dreepy bosss_orders lillies_determination poke_pad fire_energy dragapult_ex)])
     (check-true (and (lookup-name n) #t) (symbol->string n)))
   (check-equal? (find-by-code-number "ASC" "016") '(asc_16))      ; leading zeros do not matter
   (check-equal? (find-by-code-number "asc" "16") '(asc_16))))

(test-case "Riley's real Louisville list resolves entirely to Standard-legal printings"
  (in-std
   (define notes (box '()))
   (define d (import-deck-text 'riley_real riley-text "riley.txt" #:notes notes))
   (check-equal? (deck-size d) 60)
   (check-equal? (deck-illegal-printings d) '())
   (check-equal? (deck-count d 'twm_128) 4)
   (check-equal? (deck-count d 'asc_16) 2)
   (check-equal? (deck-count d 'por_81) 4)
   ;; the MEE basic Energy printings are in the verified supplement: resolved as named, ids preserved
   (check-equal? (unbox notes) '())
   (check-equal? (deck-count d 'mee_10) 3)
   (check-equal? (deck-count d 'mee_13) 3)
   (check-equal? (deck-count d 'mee_15) 3)))

;; ---- import: explicit printings, ambiguity, row errors with fixes ----------------------
(test-case "explicit printings across two printings of one name: 2+2 accepted, fifth rejected at its row"
  (define d (imp "2 Dreepy TWM 128\n2 Dreepy ASC 158\n"))
  (in-std (check-equal? (deck-name-count d 'dreepy) 4)
          (check-equal? (deck-count d 'twm_128) 2) (check-equal? (deck-count d 'asc_158) 2))
  (check-pdl-error #rx"list.txt:3: `1 Dreepy PRE 71`: .*Dreepy would have 5 copies \\(previous 4, adding 1\\)"
                   (lambda () (imp "2 Dreepy TWM 128\n2 Dreepy ASC 158\n1 Dreepy PRE 71\n"))))

(test-case "a bare name that is ambiguous lists the candidates and says how to fix the row"
  (check-pdl-error #rx"list.txt:1: `4 Dreepy`: ambiguous card name Dreepy: [0-9]+ printings exist: .*twm_128 \\(TWM 128\\).*fst_128 \\(FST 128; not Standard-eligible\\).*Fix: add the set code and number, e.g. `4 Dreepy [A-Z0-9]+ [0-9]+`"
                   (lambda () (imp "4 Dreepy\n")))
  ;; a name with exactly one legal printing among several resolves, with a visible note
  (define found
    (in-std
     (for/first ([c (primary-cards)]
                 #:when (let ([ps (name-printings (card-name-id c))])
                          (and (> (length ps) 1)
                               (= 1 (length (filter (lambda (p) (card-legal? (card-or-fail p))) ps))))))
       (cons (card-name-id c)
             (car (filter (lambda (p) (card-legal? (card-or-fail p))) (name-printings (card-name-id c))))))))
  (define nid (car found)) (define only (cdr found))
  (define notes (box '()))
  (define d (in-std (import-deck-text 'x (format "1 ~a\n" (in-std (card-name (lookup-name nid)))) "l.txt" #:notes notes)))
  (in-std (check-equal? (deck-count d only) 1))
  (check-regexp-match #rx"only .* is Standard-eligible; using it" (car (unbox notes))))

(test-case "row failures name the row and explain the fix"
  (check-pdl-error #rx"list.txt:1: `4 Dreepy TWM 129`: TWM 129 is Drakloak, not Dreepy\\. Fix: correct the set code/number"
                   (lambda () (imp "4 Dreepy TWM 129\n")))
  (check-pdl-error #rx"list.txt:1: `1 Dreepy ZZZ 5`: unknown set code ZZZ: it is not a set in the 2026-11-28 catalog\\. Fix: check the code"
                   (lambda () (imp "1 Dreepy ZZZ 5\n")))
  (check-pdl-error #rx"list.txt:2: `1 Dragapoult ex`: unknown card name\\. Fix: check the spelling \\(did you mean: Dragapult ex,"
                   (lambda () (imp "4 Dreepy TWM 128\n1 Dragapoult ex\n")))
  (check-pdl-error #rx"list.txt:1: `three Dreepy`: cannot read this row\\. Fix: write it as `quantity name SET number`"
                   (lambda () (imp "three Dreepy\n")))
  (check-pdl-error #rx"list.txt:1: `0 Dreepy TWM 128`: quantity must be at least 1"
                   (lambda () (imp "0 Dreepy TWM 128\n"))))

(test-case "PTCGL promo spellings; promos the sources lack are unknown, not silently accepted"
  (define d (imp "1 Pecharunt SVP 149\n"))                               ; SVP is PR-SV in the data
  (in-std (check-equal? (deck-count d 'prsv_149) 1))
  (check-pdl-error #rx"`1 Pikachu SVP 190`: unknown printing: SVP has no card numbered 190 .*eligibility is unknown"
                   (lambda () (imp "1 Pikachu SVP 190\n"))))

(test-case "an ineligible printing is rejected at import (the accepted draft invariant)"
  (define text (string-replace riley-text "4 Dreepy TWM 128" "4 Dreepy FST 128"))
  (check-pdl-error #rx"list.txt:[0-9]+: `4 Dreepy FST 128`: row `add 4 fst_128` rejected: Dreepy FST 128 is not Standard-eligible on 2026-11-28: a different card that shares the name of eligible"
                   (lambda () (imp text))))

(test-case "only one ACE SPEC per deck, whatever the names"
  (in-std
   (define d (deck-add (empty-draft 'x) 1 'pre_116))                   ; Max Rod
   (check-pdl-error #rx"a deck may hold only one ACE SPEC card, and it already holds Max Rod"
                    (lambda () (deck-add d 1 'pre_117)))                ; Maximum Belt
   (check-equal? (deck-count (deck-add (empty-draft 'x) 1 'pre_116) 'pre_116) 1)))

(test-case "printings of one name that differ functionally stay different classes"
  (in-std
   ;; Gastly TEF 102 has 60 HP, Gastly ASC 123 has 70 HP
   (define d (deck-add (deck-add (deck-add (empty-draft 'g) 1 'tef_102) 1 'asc_123) 58 'obf_230))
   (check-equal? (deck-size d) 60)
   (check-equal? (deck-count-matching d (cmp 'and (list 'gastly (cmp 'hp_at_most '(60))))) 1)
   (check-equal? (event-prob d 'raw_seven (cmp 'in_hand (list (cmp 'and (list 'gastly (cmp 'hp_at_most '(60))))))) 7/60)
   (check-equal? (event-prob d 'raw_seven (cmp 'in_hand '(gastly))) (- 1 (/ (* 58 57 56 55 54 53 52) (* 60 59 58 57 56 55 54))))))

;; ---- imported decks work in the existing REPL -------------------------------------------
(test-case "import, finalize, enumerate Basics, raw/kept odds, exact opening query: same numbers as the frozen Riley"
  (define out (session-output
    (string-append
     "import(mine, 'data/riley.txt').\nfinalize(mine).\n"
     "basic(C), in_deck(mine, C).\n"
     "prob(mine, raw_seven, in_hand(budew), R), prob(mine, kept_seven, in_hand(budew), K).\n"
     "prob(mine, on_the_draw, in_play(budew), reach_basic(budew), P).\n"
     "prob(riley, on_the_draw, in_play(budew), reach_basic(budew), Q).\n")))
  (has #rx"C = budew ;\nC = dreepy ;\nC = dunsparce ;\nC = fezandipiti_ex ;\nC = meowth_ex ;\nC = munkidori\\." out)
  (has #rx"R = 196/885  \\(22.146893%\\), K = 80997/284381  \\(28.481861%\\)" out)
  (has #rx"P = 5013141250677738267/7011895935754814104  \\(71.494804%\\)" out)
  (has #rx"Q = 5013141250677738267/7011895935754814104" out))

(test-case "partial deck counts use canonical Trainer names in Standard"
  (define out (session-output
    (string-append
     "partial(notes, size(60), exactly(2, bosss_orders), basics(0)).\n"
     "prob(notes, raw_seven, in_hand(bosss_orders), P).\n"
     "prob(notes, kept_seven, in_hand(bosss_orders), P).\n")))
  (has #rx"basics\\(0\\)\\)\\.\ntrue\\." out)
  (has #rx"P = 196/885  \\(22\\.146893%\\)" out)
  (has #rx"error: keep condition has probability 0: .*conditional probability is undefined" out))

(test-case "partial Basic counts combine all printings of a name in Standard"
  (define out (session-output
    (string-append
     "partial(notes, size(60), basics(11)).\n"
     "prob(notes, kept_seven, in_hand(gastly), P).\n"
     "exactly(2, gastly).\n"
     "partial(inconsistent, size(60), exactly(2, gastly), basics(1)).\n")))
  (has #rx"needs: copies of gastly in notes\n\\| exactly\\(2, gastly\\)\\.\nP = 80997/284381" out)
  (has #rx"error: inconsistent constraints on inconsistent: basics\\(1\\) but 2 Basic Pokémon copies are already named" out))

(test-case "partial Standard constraints reject unknown names and printing IDs"
  (define out (session-output
    (string-append
     "partial(unknown, size(60), exactly(2, test_unknown_card)).\n"
     "partial(by_printing, size(60), exactly(2, tef_102)).\n")))
  (has #rx"error: exactly\\(2, test_unknown_card\\) rejected: test_unknown_card is not in the .* catalog slice" out)
  (has #rx"error: exactly\\(2, tef_102\\) rejected: tef_102 is a printing of gastly; name-based constraints use the card name" out))

(test-case "frozen Riley under the Standard catalog: the five accepted examples keep their results"
  (in-std
   (define out (with-output-to-string (lambda () (run-script (build-path root "examples" "accepted.pdl")))))
   (has #rx"P = 19, T = 32, E = 9\\." out)
   (has #rx"Boss = 3, Hammer = 4\\." out)
   (has #rx"Boss = 4, Hammer = 3\\." out)
   (has #rx"Crushing Hammer would have 5 copies \\(previous 4, adding 1\\)" out)
   (has #rx"A = 5397/17110  \\(31.542957%\\), B = 38962/97527  \\(39.949963%\\)" out)
   (has #rx"hammer_35 +PASS +39.949963% >= 35%  +FAIL +31.542957% >= 35%" out)))

(test-case "describe: composition, legality, Basics and their odds"
  (define out (session-output "import(mine, 'data/riley.txt').\nfinalize(mine).\ndescribe(mine).\n"))
  (has #rx"Deck mine \\(final\\): 60 cards = 19 Pokémon, 32 Trainers, 9 Energy" out)
  (has #rx"Eligibility on 2026-11-28 \\(regulation-mark / Basic-Energy / verified-reprint rules\\): all 24 printings pass" out)
  (has #rx"Not checked: banned list \\(unverified\\); first tournament-eligible date unknown for 16 of 24 printings" out)
  (check-false (regexp-match? #rx"every printing is legal" out))
  (has #rx"Basic Pokémon \\(11\\): Budew x2, Dreepy x4, Dunsparce x1, Fezandipiti ex x1, Meowth ex x1, Munkidori x2" out)
  (has #rx"Budew +22.146893% +28.481861%" out)
  (has #rx"P\\(opening seven has a Basic\\) = 77.757886%" out))

(test-case "coverage: legal and searchable even though the effect is not implemented"
  (define out (session-output "import(mine, 'data/riley.txt').\nfinalize(mine).\ncoverage(mine, on_the_draw, reach_basic(budew)).\n"))
  (has #rx"poffin \\[enabled\\]: Buddy-Buddy Poffin x4" out)
  (has #rx"lillie \\[enabled\\]: Lillie's Determination x4" out)
  (has #rx"bench_from_hand \\[enabled\\]: .*Budew x2" out)
  (has #rx"Implemented in the lab but not played by this pilot:.*\n *pad: Poké Pad x4" out)
  (has #rx"ultra_ball: Ultra Ball x3" out)
  (has #rx"Trainers: .*Judge x1" out)
  ;; Dunsparce's effects are unmodeled, yet it is searchable by Poffin (Basic, HP 60)
  (has #rx"Buddy-Buddy Poffin \\(Basic, HP <= 70\\): .*Dunsparce x1" out)
  (has #rx"Poké Pad \\(Pokémon without a Rule Box\\): .*Drakloak x4" out)
  (check-false (regexp-match? #rx"Dragapult ex x3" (cadr (regexp-match #rx"Poké Pad \\(Pokémon without a Rule Box\\): ([^\n]*)" out))))
  (has #rx"Ultra Ball \\(any Pokémon, simulator\\): .*Dragapult ex x3" out))

(test-case "paste a decklist straight into the REPL"
  (define out (session-output (string-append "paste(p).\n" riley-text "\nend.\nfinalize(p).\ncount(p, pokemon, N).\n")))
  (has #rx"count\\(p, pokemon, N\\)\\.\nN = 19\\." out))

(test-case "printings and catalog_info goals"
  (define out (session-output "printings(budew).\ncatalog_info.\n"))
  (has #rx"Budew: [0-9]+ printing\\(s\\)" out)
  (has #rx"asc_16 +ASC 16 +H +legal \\(regulation mark H\\)" out)
  (has #rx"source https://github.com/PokemonTCG/pokemon-tcg-data @ 90f27d0e14" out))

;; ---- the public CLI ---------------------------------------------------------------------------
(define (cli . args)
  (define out (open-output-string))
  (define code (parameterize ([current-output-port out] [current-error-port out])
                 (apply system*/exit-code (find-executable-path "racket") (path->string (build-path root "src" "main.rkt")) args)))
  (values code (get-output-string out)))

(test-case "CLI: `pdl check` imports, finalizes and summarizes a tournament list"
  (define-values (code out) (cli "check" (path->string (build-path root "data" "riley.txt"))))
  (check-equal? code 0)
  (has #rx"catalog: Standard \\(English, international\\), 2026-11-28" out)
  (has #rx"Deck mine \\(final\\): 60 cards" out))

(test-case "CLI: a bad list exits 1 and names the row"
  (define tmp (make-temporary-file "list~a.txt"))
  (display-to-file "4 Dreepy TWM 128\n2 Budew TWM 129\n" tmp #:exists 'truncate)
  (define-values (code out) (cli "check" (path->string tmp)))
  (check-equal? code 1)
  (has #rx"`2 Budew TWM 129`: TWM 129 is Drakloak, not Budew" out)
  (delete-file tmp))

(test-case "CLI: an incomplete list reports why it cannot be finalized"
  (define tmp (make-temporary-file "list~a.txt"))
  (display-to-file "4 Dreepy TWM 128\n" tmp #:exists 'truncate)
  (define-values (code out) (cli "check" (path->string tmp)))
  (check-equal? code 1)
  (has #rx"cannot finalize mine: 4 cards, need exactly 60" out)
  (delete-file tmp))

(test-case "CLI: --catalog slice still runs the frozen examples"
  (define-values (code out) (cli "run" "--catalog" "slice" (path->string (build-path root "examples" "accepted.pdl"))))
  (check-equal? code 0)
  (has #rx"P = 19, T = 32, E = 9\\." out))
