#lang racket/base
;; Confirmed cases from Codex's catalog acceptance audit of 5cac7ca, promoted to permanent tests.
;; Fixtures are copies in tests/fixtures/audit-5cac7ca/ (no dependence on /private/tmp).
;; Order follows the repair: canonical identity, printing identity, dated eligibility.
(require rackunit racket/list racket/port racket/string racket/file racket/system racket/runtime-path
         "../src/errors.rkt" "../src/catalog.rkt" "../src/catalog-data.rkt" "../src/deck.rkt" "../src/parse.rkt"
         "../src/importer.rkt" "../src/repl.rkt" "../src/engine-goals.rkt" "../src/sim.rkt" "../src/pilot.rkt")

(define-runtime-path fx "fixtures/audit-5cac7ca")
(define-runtime-path root "..")
(define std (standard-catalog))
(define-syntax-rule (in-std body ...) (parameterize ([current-catalog std]) body ...))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define (c n k) (if (or (< k 0) (> k n)) 0 (/ (for/product ([i k]) (- n i)) (for/product ([i k]) (add1 i)))))
(define (card id) (in-std (card-or-fail id)))
(define (fixture-text name)
  (string-replace (file->string (build-path fx name)) "fixtures/" (string-append (path->string fx) "/")))
(define (session-output input)
  (in-std
   (define sess (make-session))
   (with-output-to-string
     (lambda () (parameterize ([current-input-port (open-input-string input)]) (run-repl #:session sess))))))
(define (imp-file name) (in-std (import-deck-file 'x (build-path fx name) #:label name)))
(define (rejected? thunk rx)
  (define m (with-handlers ([exn:pdl? exn-message]) (thunk) #f))
  (check-true (and m (regexp-match? rx m)) (format "expected an error matching ~s, got ~s" rx m)))

(define (find-by-code-number-id name)
  (in-std
   (for/first ([c (in-list (catalog-cards))] #:when (and (equal? (card-name c) name) (equal? (card-set-code c) "BLK") (equal? (card-number c) "60")))
     (card-id c))))

;; ===== 1. canonical identity ======================================================================
(test-case "Nidoran♀ is one name across printings and spellings; Nidoran♂ stays distinct"
  (in-std
   ;; generation: DLR 55 spells it "Nidoran♀", 30C 87 and the older cards "Nidoran ♀"
   (check-equal? (card-name (card-or-fail 'dlr_55)) "Nidoran♀")
   (for ([pid '(dlr_55 p30c_87 lc_82 mew_29 b2_82)])
     (check-equal? (card-name-id (card-or-fail pid)) 'nidoran_female (symbol->string pid)))
   (check-not-equal? (card-name-id (card-or-fail 'dri_117)) (card-name-id (card-or-fail 'dri_114)))    ; Team Rocket's ♂ vs ♀
   (check-equal? (card-name-id (card-or-fail 'dri_117)) 'team_rockets_nidoran_male)
   (check-equal? (card-name-id (card-or-fail 'dri_114)) 'team_rockets_nidoran_female)
   ;; query lookup: one canonical name lists printings of both spellings
   (check-true (and (memq 'dlr_55 (name-printings 'nidoran_female)) (memq 'p30c_87 (name-printings 'nidoran_female)) #t))
   ;; import: both spellings resolve to the exact printing named
   (check-equal? (deck-count (import-deck-text 'x "1 Nidoran♀ 30C 87\n1 Nidoran ♀ DLR 55\n" "l.txt") 'p30c_87) 1)
   (check-equal? (deck-name-count (import-deck-text 'x "1 Nidoran♀ 30C 87\n1 Nidoran ♀ DLR 55\n" "l.txt") 'nidoran_female) 2)
   ;; ♀ and ♂ differ for the importer too
   (check-not-equal? (name-lookup "Team Rocket's Nidoran♂") (name-lookup "Team Rocket's Nidoran♀"))
   ;; both genders in one list: 4 + 1 is fine (two names), the fifth of ONE gender is not
   (check-equal? (deck-size (import-deck-text 'x "4 Team Rocket's Nidoran♀ DRI 114\n1 Team Rocket's Nidoran♂ DRI 117\n" "l.txt")) 5)))

(test-case "the fifth Nidoran♀ across printings is rejected, atomically (nidoran-five.pdl)"
  (define out (session-output (fixture-text "nidoran-five.pdl")))
  (has #rx"add\\(five_nidoran, 1, printing\\(p30c_87\\)\\)\\.\nerror: row `add 1 p30c_87` rejected in deck five_nidoran: Nidoran♀ would have 5 copies \\(previous 4, adding 1\\); limit is 4 per card name" out)
  (has #rx"finalize\\(five_nidoran\\)\\.\nerror: cannot finalize five_nidoran: 59 cards, need exactly 60" out)   ; the rejected copy never entered
  (has #rx"legal\\(five_nidoran\\)\\.\nfalse\\." out)
  (has #rx"in_deck\\(five_nidoran, C, N\\)\\.\nC = fire_energy, N = 55 ;\nC = nidoran_female, N = 4\\." out))

(test-case "the Nidorina predecessor query is exactly 7/60 and the turn-two simulation agrees with 14659/32509"
  (define out (session-output (fixture-text "nidorina.pdl")))
  (has #rx"count\\(nido, pre\\(nidorina\\), C\\)\\.\nC = 1\\." out)
  (has #rx"prob\\(nido, raw_seven, in_hand\\(pre\\(nidorina\\)\\), P\\)\\.\nP = 7/60  \\(11.666667%\\)\\." out)
  (has #rx"prob\\(nido, raw_seven, in_hand\\(basic\\), P\\)\\.\nP = 7/60" out)
  ;; independent derivation: the sole Basic starts Active; 6 opening cards + 2 draws are 8 of the other 59
  (define bench (- 1 (/ (c 55 8) (c 59 8))))
  (check-equal? bench 14659/32509)
  (define m (regexp-match #rx"at end of turn 2: ([0-9.]+)%" out))
  (check-true (< (abs (- (/ (string->number (cadr m)) 100.0) (exact->inexact bench))) 0.015) (format "simulated ~a vs ~a" (cadr m) (exact->inexact bench)))
  (has #rx"Trials: 20000   seed: 2026" out))

(test-case "evolution predecessors use the same identity: Nidorina, Nidorino and Zoroark"
  (in-std
   (check-equal? (card-evolves-from (card-or-fail 'mep_101)) 'nidoran_female)
   (check-equal? (evolution-status (card-or-fail 'mep_101)) 'pokemon)
   (check-equal? (card-name-id (card-or-fail 'dlr_55)) (card-evolves-from (card-or-fail 'mep_101)))
   ;; Team Rocket's Nidorino DRI 118 comes from the male Nidoran DRI 117, not the female DRI 114
   (check-equal? (card-evolves-from (card-or-fail 'dri_118)) 'team_rockets_nidoran_male)
   (check-equal? (card-name-id (card-or-fail 'dri_117)) 'team_rockets_nidoran_male)
   ;; Zoroark 30C 96 lacked its predecessor in the source; the card face says Zorua
   (check-equal? (card-evolves-from (card-or-fail 'p30c_96)) 'zorua)
   (check-equal? (evolution-status (card-or-fail 'p30c_96)) 'pokemon)))

;; ===== 2. printing identity ========================================================================
(test-case "Antique Cover Fossil is BLK 80; BLK 60 is Escavalier; the wrong row is rejected"
  (in-std
   (check-equal? (card-number (card-or-fail 'blk_80)) "80")
   (check-equal? (card-name (card-or-fail 'blk_80)) "Antique Cover Fossil")
   (check-equal? (find-by-code-number "BLK" "60") (list (find-by-code-number-id "Escavalier")))
   (check-equal? (deck-count (imp-file "fossil-correct.txt") 'blk_80) 1))
  (rejected? (lambda () (imp-file "fossil-wrong.txt")) #rx"`1 Antique Cover Fossil BLK 60`: BLK 60 is Escavalier, not Antique Cover Fossil"))

(test-case "names that normalize alike are told apart by their printing (Dialga-EX vs Dialga ex)"
  (in-std
   (check-not-equal? (card-name-id (card-or-fail 'phf_62)) (card-name-id (card-or-fail 'prsv_180)))     ; Dialga-EX / Dialga ex
   (check-not-equal? (card-name-id (card-or-fail 'cri_10)) 'ho_oh_2)                                    ; Ho-Oh / Ho-oh are one name
   (check-equal? (card-name-id (card-or-fail 'n3_18)) (card-name-id (card-or-fail 'cri_10)))
   ;; the explicit printing decides: the old card is identified, then refused for the right reason
   (rejected? (lambda () (import-deck-text 'x "1 Dialga-EX PHF 62\n" "l.txt")) #rx"Dialga-EX PHF 62 is not Standard-eligible")
   (check-equal? (deck-count (import-deck-text 'x "1 Dialga ex PR-SV 180\n" "l.txt") 'prsv_180) 1)
   ;; a Special Energy called "Darkness Energy" is not Basic Darkness Energy
   (check-equal? (name-lookup "Darkness Energy") 'darkness_energy)            ; a decklist's "Darkness Energy" is the Basic
   (check-equal? (name-lookup "Basic Darkness Energy") 'darkness_energy)
   (check-not-equal? (card-name-id (for/first ([c (catalog-cards)] #:when (and (equal? (card-name c) "Darkness Energy") (eq? (card-subcategory c) 'special-energy))) c))
                     'darkness_energy)))

(test-case "a letter-only collector number imports: Mew 30C R"
  (in-std
   (check-equal? (deck-count (imp-file "mew-letter.txt") 'p30c_r) 1)
   (check-equal? (card-legality (card-or-fail 'p30c_r)) 'legal)
   ;; a letter-only token is a number only after a KNOWN set code; otherwise it stays part of the name
   (rejected? (lambda () (import-deck-text 'x "1 Mew ZZZ R\n" "l.txt")) #rx"unknown card name")
   (check-equal? (deck-count (import-deck-text 'x "1 Mew 30C R\n" "l.txt") 'p30c_r) 1)))

(test-case "no two printings share a set code and number unless sibling sets deliberately share the code"
  (in-std
   (define groups (cat-by-code std))
   (for ([(key ids) (in-hash groups)] #:when (> (length ids) 1))
     (define sets (remove-duplicates (map (lambda (i) (card-set-code (card-or-fail i))) ids)))
     (check-true (and (member (car sets) '("30C" "CEL")) #t)
                 (format "~a is shared by ~a outside the sibling sets" key ids)))))

(test-case "the generator detects conflicting set/number assignments (offline selftest)"
  (when (find-executable-path "python3")
    (define out (open-output-string))
    (define code (parameterize ([current-output-port out] [current-error-port out])
                   (system*/exit-code (find-executable-path "python3") (path->string (build-path root "tools" "build_catalog.py")) "--selftest")))
    (check-equal? code 0 (get-output-string out))
    (has #rx"selftest ok" (get-output-string out))))

;; unresolved or special evolution lines must be an error, never a silent zero
(define (fixture-deck-session extra)
  (session-output extra))

(test-case "unresolved evolution predecessors are errors, not zero probabilities"
  (in-std
   ;; exactly the two Archen printings whose source names `Antiuqe Plume Fossil`
   (check-equal? (sort (map card-id (unresolved-evolutions)) symbol<?) '(wht_131 wht_50))
   (check-equal? (evolution-status (card-or-fail 'wht_50)) 'unresolved))
  (define out (session-output
    (string-append "draft(d).\nadd(d, 1, printing(wht_50)).\nadd(d, 1, printing(twm_128)).\nadd(d, 58, printing(mee_2)).\nfinalize(d).\n"
                   "count(d, pre(archen), N).\nprob(d, raw_seven, in_hand(pre(archen)), P).\n")))
  (has #rx"count\\(d, pre\\(archen\\), N\\)\\.\nerror: coverage error: the evolution predecessor of Archen is unresolved in the catalog \\(the source names `antiuqe_plume_fossil`, which is not a card here\\)" out)
  (has #rx"prob\\(d, raw_seven, in_hand\\(pre\\(archen\\)\\), P\\)\\.\nerror: coverage error" out)
  (check-false (regexp-match? #rx"N = 0|P = 0" out))                               ; never a quiet zero
  ;; the simulator refuses to evolve from an unresolved predecessor, deterministically
  (in-std
   (define s (make-session))
   (void (with-output-to-string (lambda () (parameterize ([current-input-port (open-input-string
     "pilot(evo_archen, setup(active(prefer(dreepy), otherwise(first_basic)), bench(none)), turn(1, finish), turn(2, try(evolve(archen)))).\n")]) (run-repl #:session s)))))
   (define cp (est-compile (session-eng s) 'evo_archen))
   (define deck (deck-add (deck-add (deck-add (empty-draft 'd) 1 'wht_50) 1 'twm_128) 58 'mee_2))
   (define cards (instances-of deck))
   (define (named n) (filter (lambda (x) (eq? (ci-name x) n)) cards))
   (define order (append (named 'dreepy) (named 'archen) (take (named 'fire_energy) 5) (drop (named 'fire_energy) 5)))
   (check-exn (lambda (e) (and (exn:pdl? e) (regexp-match? #rx"the evolution predecessor of Archen is unresolved" (exn-message e))))
              (lambda () (run-trial/ever cards cp (norm-cond 'true) 'second 2 #:order order)))))

(test-case "a Fossil-style line is a special line: counted by pre(...), refused by the simulator"
  (define out (session-output
    (string-append "draft(d).\nadd(d, 1, printing(blk_80)).\nadd(d, 1, printing(scr_37)).\nadd(d, 1, printing(twm_128)).\nadd(d, 57, printing(mee_2)).\nfinalize(d).\n"
                   "count(d, pre(tirtouga), N).\n")))
  (has #rx"count\\(d, pre\\(tirtouga\\), N\\)\\.\nN = 1\\." out)                       ; the Antique Cover Fossil
  (in-std (check-equal? (evolution-status (card-or-fail 'scr_37)) 'trainer)))

;; ===== 3. dated eligibility =============================================================================
(test-case "verified regulation-mark errors are corrected before eligibility is derived"
  (in-std
   (for ([pid '(tef_22 tef_140 tef_149 twm_161)])
     (check-equal? (card-mark (card-or-fail pid)) "G" (symbol->string pid))
     (check-equal? (legality-class (card-or-fail pid)) 'ineligible (symbol->string pid))
     (check-regexp-match #rx"printed mark G; the dataset said H" (card-basis (card-or-fail pid))))
   ;; derived reprints whose only basis was a corrected row are no longer eligible
   (for ([pid '(par_159 par_164 pre_142)])
     (check-false (card-legal? (card-or-fail pid)) (symbol->string pid))))
  (rejected? (lambda () (imp-file "obsolete-g.txt")) #rx"7 rows failed; nothing was imported:")
  (for ([row (rest (file->lines (build-path fx "obsolete-g.txt")))] #:when (regexp-match? #rx"^1 " row))
    (rejected? (lambda () (import-deck-text 'x (string-append "1 Dreepy TWM 128\n" row "\n") "l.txt")) (regexp (regexp-quote row)))))

(test-case "positive controls: eligible G-adjacent cards are untouched (a reprint with a legal source stays legal)"
  (in-std
   (check-equal? (card-legality (card-or-fail 'twm_128)) 'legal)
   (check-equal? (card-legality (card-or-fail 'rcl_154)) 'legal-reprint)      ; Boss's Orders, sourced by MEG 114
   (check-equal? (card-legality (card-or-fail 'nxd_93)) 'legal-reprint)))

(test-case "sourced rulings: Rare Candy SUM 129 and Pokémon Catcher DEX 111 are eligible reprints"
  (in-std
   (for ([pid '(sum_129 dex_111)])
     (define c (card-or-fail pid))
     (check-equal? (card-legality c) 'legal-reprint (symbol->string pid))
     (check-regexp-match #rx"sourced ruling" (card-basis c))
     (check-regexp-match #rx"tcg_errata.pdf" (card-basis c))
     (check-equal? (card-source c) "https://mcdn.pokemon.com/pokemon-prod/raw/upload/v1/live/static-assets/content-assets/cms2/pdf/trading-card-game/tcg_errata.pdf"))
   (check-regexp-match #rx"plays as MEG 125 \\(mark I\\)" (card-basis (card-or-fail 'sum_129)))
   (check-regexp-match #rx"plays as POR 82 \\(mark J\\)" (card-basis (card-or-fail 'dex_111)))
   (check-equal? (deck-count (imp-file "rare-candy-sum129.txt") 'sum_129) 1)
   (check-equal? (deck-count (imp-file "pokemon-catcher-dex111.txt") 'dex_111) 1)
   ;; negative control: a same-name card whose gameplay differs is not rescued by the ruling
   (check-equal? (card-legality (card-or-fail 'pk_78)) 'not-legal))
  (define excerpts (file->string (build-path root "data" "catalog" "rulings" "errata-excerpts.txt")))
  (has #rx"Changes: This card now requires a coin flip" excerpts)
  (has #rx"skipping the Stage 1" excerpts)
  (has #rx"second Friday following" excerpts))

(test-case "release date, first tournament-eligible date and observation date are separate"
  (in-std
   (define dlr (card-or-fail 'dlr_84))                         ; Mega Rayquaza ex
   (check-equal? (card-reldate dlr) "2026-11-06")
   (check-equal? (card-eligible-from dlr) "2026-11-20")        ; handbook 4.1.2: the second Friday after release
   (check-regexp-match #rx"Tournament Handbook 4.1.2" (card-eligible-from-basis dlr))
   (check-equal? (card-observed dlr) "2026-11-08")
   ;; the rule, applied to another 2026 release (ASC, Friday 2026-01-30)
   (check-equal? (card-eligible-from (card-or-fail 'asc_16)) "2026-02-13")
   ;; releases before the handbook's era are not guessed
   (check-false (card-eligible-from (card-or-fail 'meg_114)))
   (check-regexp-match #rx"not derived" (card-eligible-from-basis (card-or-fail 'meg_114)))
   ;; Kyogre MEP 117: the date the audit reported from the official schedule, labeled as such; observation is later
   (define k (card-or-fail 'mep_117))
   (check-equal? (card-eligible-from k) "2026-11-20")
   (check-regexp-match #rx"^reported: " (card-eligible-from-basis k))
   (check-equal? (card-observed k) "2026-11-29")
   ;; Paradise Resort SVP 150: the series date is a release date, never a first-eligible date
   (define pr (card-or-fail 'prsv_150))
   (check-false (card-eligible-from pr))
   (check-regexp-match #rx"promo" (card-eligible-from-basis pr))
   ;; a later observation alone never fills an earlier date: supplement printings carry a date only where reported
   (for ([c (catalog-cards)] #:when (regexp-match? #rx"limitlesstcg.com" (or (card-source c) "")))
     (when (and (card-eligible-from c) (not (eq? (card-id c) 'mep_117)))
       (fail (format "~a has a first-eligible date from a later observation" (card-id c)))))))

(test-case "the CLI headline says exactly what was checked when dates or bans are unresolved"
  (define out (session-output (string-append "import(sp, '" (path->string (build-path fx "sao-paulo.txt")) "').\nfinalize(sp).\ndescribe(sp).\n")))
  (has #rx"\n  Eligibility on 2026-11-28 \\(regulation-mark / Basic-Energy / verified-reprint rules\\): all 25 printings pass\n" out)
  (has #rx"\n  Not checked: banned list \\(unverified\\); first tournament-eligible date unknown for 17 of 25 printings\n" out)
  (has #rx"\n  Banned list: NOT checked\\. Ban status for 2026-11-28 is unverified" out)
  (check-false (regexp-match? #rx"every printing is legal" out)))

;; ===== preserved goldens ==================================================================================
(test-case "São Paulo keeps its 25 printing rows and the exact N's Zorua odds"
  (define out (in-std
    (define sess (make-session))
    (with-output-to-string (lambda ()
      (parameterize ([current-input-port (open-input-string (fixture-text "sao-paulo-odds.pdl"))])
        (session-import! sess 'sao_paulo (build-path fx "sao-paulo.txt"))
        (run-repl #:session sess))))))
  (has #rx"N = 13\\." out)
  (has #rx"P = 38962/97527  \\(39.949963%\\)" out)
  (has #rx"P = 4675440/9797437  \\(47.721052%\\)" out)
  (in-std
   (define d (deck-finalize (imp-file "sao-paulo.txt")))
   (check-equal? (length (deck-printing-entries d)) 25)
   (check-equal? (deck-count d 'mee_15) 8)))

(test-case "Riley goldens survive the catalog repair"
  (define out (session-output
    (string-append "import(mine, 'data/riley.txt').\nfinalize(mine).\n"
                   "prob(mine, on_the_draw, in_play(budew), reach_basic(budew), P).\n"
                   "prob(mine, kept_seven, in_hand(budew), K).\n")))
  (has #rx"P = 5013141250677738267/7011895935754814104" out)
  (has #rx"K = 80997/284381" out))
