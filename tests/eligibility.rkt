#lang racket/base
;; Catalog-eligibility repair (Codex audit of 4452ff7). Fixtures are copies of the audit's
;; lists in tests/fixtures/audit-4452/ so the suite never depends on a temporary path.
;; Acceptance: when finalize says a deck is Standard-legal, every printing in it has a
;; recorded, defensible basis for eligibility on the snapshot date.
(require rackunit racket/list racket/port racket/string racket/file racket/runtime-path
         "../src/errors.rkt" "../src/catalog.rkt" "../src/catalog-data.rkt" "../src/deck.rkt"
         "../src/importer.rkt" "../src/repl.rkt")

(define-runtime-path fx "fixtures/audit-4452")
(define-runtime-path root "..")
(define std (standard-catalog))
(define-syntax-rule (in-std body ...) (parameterize ([current-catalog std]) body ...))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define (fixture name) (file->string (build-path fx name)))
(define (imp text) (in-std (import-deck-text 'x text "list.txt")))
(define (imp-fx name) (in-std (import-deck-file 'x (build-path fx name) #:label name)))
(define (err-of thunk)
  (with-handlers ([exn:pdl? exn-message]) (thunk) #f))
(define (check-rejected thunk rx)
  (define m (err-of thunk))
  (check-true (and m (regexp-match? rx m)) (format "expected an error matching ~s, got ~s" rx m)))
(define (session-output input)
  (in-std
   (define sess (make-session))
   (with-output-to-string
     (lambda () (parameterize ([current-input-port (open-input-string input)]) (run-repl #:session sess))))))
(define (card id) (in-std (card-or-fail id)))

;; ---- 1. reprint eligibility is functional equivalence ------------------------------------------------
(test-case "four Master Ball PK 78 fail: a different card (no ACE SPEC restriction, different text)"
  (check-rejected (lambda () (imp-fx "master-ball.txt")) #rx"master-ball.txt:2: `4 Master Ball PK 78`: row `add 4 pk_78` rejected: Master Ball PK 78 is not Standard-eligible on 2026-11-28: a different card that shares the name of eligible TEF 153: deck restrictions: none vs ACE SPEC differ")
  (check-rejected (lambda () (imp-fx "master-ball-one.txt")) #rx"`1 Master Ball PK 78`.*not Standard-eligible")
  (check-rejected (lambda () (imp-fx "old-master-ball.txt")) #rx"`4 Master Ball PK 78`")
  (check-equal? (card-legality (card 'pk_78)) 'not-legal))

(test-case "controls: the current Master Ball is eligible, but only one ACE SPEC fits in a deck"
  (check-equal? (card-legality (card 'tef_153)) 'legal)
  (check-rejected (lambda () (imp-fx "master-ball-current-control.txt")) #rx"`4 Master Ball TEF 153`.*a deck may hold only one ACE SPEC card")
  (check-rejected (lambda () (imp-fx "promo-ace-spec-control.txt")) #rx"promo-ace-spec-control.txt:3: `1 Prime Catcher TEF 157`.*only one ACE SPEC card, and it already holds Master Ball"))

(test-case "Cottonee EPO 9 does not inherit eligibility from WHT 4 (different HP)"
  (check-rejected (lambda () (imp-fx "promo-cottonee.txt")) #rx"`1 Cottonee EPO 9`.*a different card that shares the name of eligible WHT 4: HP 40 vs 60")
  (check-equal? (card-legality (card 'wht_4)) 'legal)
  (check-equal? (card-legality (card 'epo_9)) 'not-legal))

(test-case "same-name Pokémon with different gameplay fields stay ineligible (Solosis, Pikachu); the current ones are fine"
  (check-rejected (lambda () (imp-fx "solosis-older.txt")) #rx"`1 Solosis NVI 50`.*HP 30 vs 40")
  (check-equal? (card-legality (card 'blk_37)) 'legal)
  (check-equal? (imp-fx "solosis-current.txt") (imp-fx "solosis-current.txt"))
  (check-rejected (lambda () (imp-fx "pikachu-older.txt")) #rx"`1 Pikachu FFI 27`.*different card")
  (in-std (check-equal? (deck-count (imp-fx "pikachu-current.txt") 'p30c_23) 1)))

(test-case "genuine eligible reprints are kept, each with a recorded basis, date and source"
  (for ([pid '(rcl_154 nxd_93 bs_95)])
    (define c (card pid))
    (check-equal? (card-legality c) 'legal-reprint (symbol->string pid))
    (check-regexp-match #rx"^verified reprint of " (card-basis c))
    (check-true (string? (card-eligible-from-basis c)))        ; why the date is what it is (or why it is unknown)
    (check-regexp-match #rx"^pokemon-tcg-data@90f27d0 " (card-source c))
    (check-equal? (card-observed c) "2026-11-08"))
  (check-regexp-match #rx"MEG 114 \\(mark I\\)" (card-basis (card 'rcl_154)))
  ;; MEG 114 is a 2025 release: the handbook rule is applied only from 2026, so the date is unknown, not guessed
  (check-false (card-eligible-from (card 'rcl_154)))
  (check-regexp-match #rx"ASC 216 \\(mark I\\)|BLK 86 \\(mark I\\)" (card-basis (card 'nxd_93)))
  (for ([f '("positive-boss.txt" "positive-prism.txt" "positive-switch.txt")])
    (check-equal? (deck-size (imp-fx f)) 60 f)))

(test-case "unverified is distinct from known ineligible, and both are refused"
  ;; Master Ball PLB 94: same restrictions, but the wording differs and no verified erratum covers it
  (check-equal? (card-legality (card 'plb_94)) 'unverified)
  (check-rejected (lambda () (imp "1 Master Ball PLB 94\n")) #rx"is UNVERIFIED \\(not shown to be Standard-eligible\\) on 2026-11-28: same name and gameplay fields as eligible TEF 153, but the rules wording differs")
  (check-equal? (legality-class (card 'plb_94)) 'unverified)
  (check-equal? (legality-class (card 'pk_78)) 'ineligible)
  (check-equal? (legality-class (card 'tef_153)) 'eligible))

(test-case "Boss's Orders (Ghetsis) PAL 172 is recognized and aggregates under Boss's Orders"
  (define d (imp-fx "boss-ghestsis.txt"))
  (in-std
   (check-equal? (deck-count d 'pal_172) 1)
   (check-equal? (card-name (card-or-fail 'pal_172)) "Boss's Orders")
   (check-equal? (card-name-id (card-or-fail 'pal_172)) 'bosss_orders)
   (check-equal? (card-legality (card-or-fail 'pal_172)) 'legal-reprint)
   ;; three MEG 114 + one PAL 172 = 4 copies of one name; a fifth is rejected at its row
   (define four (imp "1 Dreepy TWM 128\n1 Boss's Orders (Ghetsis) PAL 172\n3 Boss's Orders MEG 114\n"))
   (check-equal? (deck-name-count four 'bosss_orders) 4)
   (check-rejected (lambda () (imp "1 Boss's Orders (Ghetsis) PAL 172\n3 Boss's Orders MEG 114\n1 Boss's Orders ASC 183\n"))
                   #rx"list.txt:3: `1 Boss's Orders ASC 183`.*Boss's Orders would have 5 copies \\(previous 4, adding 1\\)")))

;; ---- 2. corrected marks; Basic Energy eligibility vs the copy-limit exemption --------------------------
(test-case "Jet Energy and Luminous Energy: the printed mark is G, so no printing is eligible"
  (check-rejected (lambda () (imp-fx "rotated-special-energy.txt")) #rx"^4 rows failed; nothing was imported:")
  (define m (err-of (lambda () (imp-fx "rotated-special-energy.txt"))))
  (for ([row '("`1 Jet Energy PAL 190`" "`1 Jet Energy SSP 252`" "`1 Luminous Energy PAL 191`" "`1 Luminous Energy TWM 226`")])
    (has (regexp-quote row) m))
  (has #rx"SSP 252.*printed mark G; the dataset said H; corrected from https://limitlesstcg.com/cards/SSP/252" m)
  (has #rx"TWM 226.*printed mark G; the dataset said H; corrected from https://limitlesstcg.com/cards/TWM/226" m)
  (in-std
   (for ([c (catalog-cards)] #:when (memq (card-name-id c) '(jet_energy luminous_energy)))
     (check-false (card-legal? c) (symbol->string (card-id c))))))   ; the bad record legalizes no older copy

(test-case "the corrections are recorded in the coverage report with their evidence"
  (define report (file->string (build-path root "data" "catalog" "COVERAGE.md")))
  (has #px"`ssp_252` Jet Energy: dataset mark H -> printed mark G \\(https://limitlesstcg.com/cards/SSP/252, sha256 `[0-9a-f]{12}`\\)" report)
  (has #rx"`twm_226` Luminous Energy: dataset mark H -> printed mark G" report))

(test-case "Basic Fairy Energy is not eligible, while the Basic Energy copy-limit exemption still applies"
  (check-rejected (lambda () (imp-fx "promo-fairy-energy.txt")) #rx"`1 Basic Fairy Energy SUM 172`.*Basic Fairy Energy is not one of the eight current Basic Energy types")
  (check-rejected (lambda () (imp-fx "fairy.txt")) #rx"`59 Basic Fairy Energy XY 140`")
  (check-rejected (lambda () (imp-fx "fairy-energy.txt")) #rx"`59 Fairy Energy XY 140`")
  (in-std
   ;; eligibility and the copy limit are separate rules
   (check-equal? (card-legality (card-or-fail 'xy_140)) 'not-legal)
   (check-true (basic-energy? (card-or-fail 'xy_140)))                    ; it IS a Basic Energy card (unlimited copies)...
   (check-equal? (copy-limit (card-or-fail 'xy_140)) 60)                  ; ...so the exemption alone would let 59 copies in
   (check-equal? (deck-count (imp "1 Dreepy TWM 128\n59 Basic Fire Energy SVE 2\n") 'sve_2) 59)))   ; an eligible one does

;; ---- 3. explicit printings are never substituted; verified MEE/MEP promos ------------------------------
(test-case "Basic Fire Energy MEE 2 resolves to MEE 2; MEE 4 and MADEUP 999 give specific errors"
  (in-std
   (define d (imp-fx "mee-real.txt"))
   (check-equal? (deck-count d 'mee_2) 59)
   (check-equal? (card-set-code (card-or-fail 'mee_2)) "MEE")
   (check-equal? (card-legality (card-or-fail 'mee_2)) 'legal-basic-energy)
   (check-regexp-match #rx"Limitless lists it as Standard: legal" (card-basis (card-or-fail 'mee_2)))
   (check-regexp-match #px"^https://limitlesstcg.com/cards/MEE/2 \\(sha256 [0-9a-f]{12}, retrieved 2026-11-29\\)" (card-source (card-or-fail 'mee_2)))
   (check-false (card-eligible-from (card-or-fail 'mee_2)))                ; the first-eligible date is unknown, and says why
   (check-regexp-match #rx"cannot establish an earlier first-eligible day" (card-eligible-from-basis (card-or-fail 'mee_2)))
   (check-equal? (card-observed (card-or-fail 'mee_2)) "2026-11-29"))
  (check-rejected (lambda () (imp-fx "mee-mismatch.txt")) #rx"`59 Basic Fire Energy MEE 4`: MEE 4 is Basic Lightning Energy, not Basic Fire Energy\\. Fix:")
  (check-rejected (lambda () (imp-fx "energy-fake-set.txt")) #rx"`59 Basic Fire Energy MADEUP 999`: unknown set code MADEUP")
  (check-rejected (lambda () (imp-fx "energy-mismatch-known.txt")) #rx"SVE 4 is Basic Lightning Energy, not Basic Fire Energy"))

(test-case "documented missing legal promos resolve: Kyogre MEP 117, Mega Latias ex MEP 011, Mega Venusaur ex MEP 013"
  (in-std
   (define k (imp-fx "kyogre-promo.txt"))
   (check-equal? (deck-count k 'mep_117) 1)
   (check-equal? (card-legality (card-or-fail 'mep_117)) 'legal)
   (check-equal? (card-mark (card-or-fail 'mep_117)) "J")
   (check-equal? (card-hp (card-or-fail 'mep_117)) 150)
   (check-regexp-match #rx"printed regulation mark J; Limitless lists it as Standard: legal on 2026-11-29" (card-basis (card-or-fail 'mep_117)))
   (check-equal? (card-name-id (card-or-fail 'mep_117)) 'kyogre)           ; same canonical name as DLR 26
   (check-equal? (deck-name-count (imp "1 Kyogre MEP 117\n1 Kyogre DLR 26\n") 'kyogre) 2)
   (check-equal? (deck-count (imp-fx "promo-latias.txt") 'mep_11) 1)
   (check-equal? (deck-count (imp-fx "mep-real.txt") 'mep_13) 1)))

(test-case "promos neither source lists are unknown, distinct from known ineligible"
  (check-rejected (lambda () (imp-fx "promo-svp-190.txt")) #rx"`1 Pikachu SVP 190`: unknown printing: SVP has no card numbered 190 .*eligibility is unknown")
  (check-rejected (lambda () (imp "1 Dreepy MEP 93\n")) #rx"unknown printing: MEP has no card numbered 93")
  ;; a printing the supplement lists as rotated (printed G) is KNOWN ineligible, not unknown
  (define g (in-std (for/first ([c (catalog-cards)] #:when (and (equal? (card-set-code c) "PR-SV") (equal? (card-mark c) "G")
                                                                 (regexp-match? #rx"Limitless" (card-basis c)))) c)))
  (check-true (and g #t))
  (check-equal? (legality-class g) 'ineligible))

(test-case "an explicitly named printing is never replaced by another"
  (in-std
   (define d (imp-fx "sao-paulo-31359.txt"))
   (check-equal? (deck-count d 'mee_15) 8)
   (check-equal? (deck-count d 'sfa_98) 0)))

;; ---- 4. the draft invariant -------------------------------------------------------------------------------------
(test-case "add and import reject ineligible printings before they enter a draft; failures keep the prior value"
  (define out (session-output
    (string-append
     "draft(d).\nadd(d, 2, printing(twm_128)).\n"
     "add(d, 1, printing(pk_78)).\n"                    ; known ineligible (different card)
     "add(d, 1, printing(plb_94)).\n"                   ; unverified
     "add(d, 1, printing(ssp_252)).\n"                  ; corrected-mark special energy
     "add(d, 1, printing(xy_140)).\n"                   ; Basic Fairy Energy
     "in_deck(d, C, N).\n"
     "describe(d).\n")))
  (has #rx"error: row `add 1 pk_78` rejected: Master Ball PK 78 is not Standard-eligible" out)
  (has #rx"error: row `add 1 plb_94` rejected: Master Ball PLB 94 is UNVERIFIED" out)
  (has #rx"error: row `add 1 ssp_252` rejected: Jet Energy SSP 252 is not Standard-eligible" out)
  (has #rx"error: row `add 1 xy_140` rejected: Basic Fairy Energy XY 140 is not Standard-eligible" out)
  (has #rx"in_deck\\(d, C, N\\)\\.\nC = dreepy, N = 2\\." out)                ; only the two legal Dreepy ever entered
  (has #rx"Deck d \\(draft\\): 2 cards = 2 Pokémon, 0 Trainers, 0 Energy" out)     ; an incomplete legal draft stays queryable
  (has #rx"\\(finalize\\(d\\) to get opening-hand odds\\)" out))

(test-case "a pasted list reports every failing row at once and binds nothing"
  (define out (session-output
    (string-append
     "paste(p).\n4 Dreepy TWM 128\n4 Master Ball PK 78\n1 Cottonee EPO 9\n1 Dragapoult ex\n1 Fire Energy MEE 4\n3 Boss's Orders MEG 114\nend.\n"
     "in_deck(p, C, N).\n")))
  (has #rx"error: 4 rows failed; nothing was imported:" out)
  (has #rx"`4 Master Ball PK 78`: row `add 4 pk_78` rejected" out)
  (has #rx"`1 Cottonee EPO 9`: row `add 1 epo_9` rejected" out)
  (has #rx"`1 Dragapoult ex`: unknown card name" out)
  (has #rx"`1 Fire Energy MEE 4`: MEE 4 is Basic Lightning Energy, not Fire Energy" out)
  (has #rx"error: no deck named p in this session" out))

(test-case "a failed import leaves an existing deck of the same name untouched"
  (define out (session-output
    (string-append
     "import(mine, 'data/riley.txt').\nfinalize(mine).\n"
     "paste(mine).\n1 Master Ball PK 78\nend.\n"          ; name already bound, and the row is ineligible
     "count(mine, pokemon, N).\n")))
  (has #rx"count\\(mine, pokemon, N\\)\\.\nN = 19\\." out))

;; ---- 5. the untouched São Paulo list and Riley ----------------------------------------------------------------------
(define sao-rows
  (for/list ([l (cdr (file->lines (build-path fx "sao-paulo-printings.tsv")))])
    (define f (string-split l "\t" #:trim? #f))
    (list (string->number (car f)) (cadr f) (list-ref f 2) (list-ref f 3) (list-ref f 4))))

(test-case "São Paulo 31359: all 25 submitted rows resolve to their actual printings"
  (in-std
   (define d (deck-finalize (imp-fx "sao-paulo-31359.txt")))
   (check-equal? (deck-size d) 60)
   (check-equal? (length sao-rows) 25)
   (check-equal? (length (deck-printing-entries d)) 25)
   (for ([r sao-rows])
     (define-values (qty name code num mark) (apply values r))
     (define pid (for/first ([e (deck-printing-entries d)]
                             #:when (let ([c (card-or-fail (car e))]) (and (equal? (card-set-code c) code) (equal? (card-number c) num))))
                   (car e)))
     (check-true (and pid #t) (format "~a ~a ~a resolved" name code num))     ; the original set/number is preserved
     (when pid
       (check-equal? (deck-count d pid) qty)
       (check-true (card-legal? (card-or-fail pid)))
       (check-equal? (or (card-mark (card-or-fail pid)) "-") mark (format "printed mark of ~a ~a" code num))))
   (check-equal? (deck-count d 'mee_15) 8)))

(test-case "São Paulo: 13 Basics and N's Zorua kept-seven 4675440/9797437"
  (define out (in-std
    (define sess (make-session))
    (with-output-to-string
      (lambda ()
        (parameterize ([current-input-port (open-input-file (build-path fx "sao-paulo-odds.pdl"))])
          (session-import! sess 'sao_paulo (build-path fx "sao-paulo-31359.txt"))
          (run-repl #:session sess))))))
  (has #rx"count\\(sao_paulo, basic, N\\)\\.\nN = 13\\." out)
  (has #rx"P = 38962/97527  \\(39.949963%\\)" out)
  (has #rx"P = 4675440/9797437  \\(47.721052%\\)" out))

(test-case "Riley under Standard: every row eligible, the frozen results unchanged"
  (define out (session-output
    (string-append
     "import(mine, 'data/riley.txt').\nfinalize(mine).\n"
     "prob(mine, kept_seven, in_hand(budew), K).\n"
     "prob(mine, on_the_draw, in_play(budew), reach_basic(budew), P).\n"
     "describe(mine).\n")))
  (has #rx"K = 80997/284381" out)
  (has #rx"P = 5013141250677738267/7011895935754814104" out)
  (has #rx"all 24 printings pass" out))

;; ---- ban status stays an explicit, unresolved caveat -------------------------------------------------------------------------
(test-case "ban status is recorded as unverified and shown to the user"
  (in-std (check-equal? (cdr (assq 'ban-list (catalog-meta))) "unverified"))
  (define out (session-output "import(mine, 'data/riley.txt').\nfinalize(mine).\ndescribe(mine).\n"))
  (has #rx"Banned list: NOT checked\\. Ban status for 2026-11-28 is unverified" out)
  (define report (file->string (build-path root "data" "catalog" "COVERAGE.md")))
  (has #rx"did not verify the live Play!" report))
