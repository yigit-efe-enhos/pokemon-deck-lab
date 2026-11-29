#lang racket/base
;; Dated catalog slice: only the cards in the Riley Louisville list.
;; Hand-transcribed from MASTER_PROPOSAL.md section 3. Printings are pinned only
;; where the proposal's source links name one; the rest are #f (unpinned).
;; Printings are the ones in Riley's winning list (Limitless, Louisville). HP,
;; attack and evolution data were first typed from memory and then checked against
;; the pinned PokemonTCG/pokemon-tcg-data snapshot (2026-11-29); the one correction
;; was Dunsparce HP 70 -> 60, which does not change any result (it stays
;; Poffin-eligible). Every card's effect is
;; 'unmodeled unless an engine action implements it (see engine.rkt).
(require racket/list)
(provide (struct-out card) (struct-out cat)
         catalog-date catalog-source
         base-catalog current-catalog extend-catalog make-cat
         test-only-printing test-only-conditional-energy
         catalog-cards primary-cards lookup-card card-or-fail lookup-name name-printings
         catalog-names catalog-meta card-legal? legality-note designated-printing
         find-by-code-number known-set-code? legality-class evolution-status unresolved-evolutions
         basic-pokemon? basic-energy? copy-limit
         riley-rows)

;; id identifies a PRINTING. name-id is the canonical card-name key shared by
;; every printing of the same name; the primary printing's id equals its name-id.
;; evolves-from: name-id of the previous stage or #f.  attacks: list of
;; (attack-id cost-list) with cost items 'colorless | an energy type.
;; energy-type: type a Basic Energy provides.  energy-effect: #f | 'conditional.
;; tags: effect categories used only for honest "excluded effects" reporting.
;; Standard-catalog fields: set-code/number (PTCGL style, e.g. "ASC" "16"), mark
;; (regulation mark or #f), legality ('legal | 'legal-basic-energy | 'legal-reprint |
;; 'unverified | 'not-legal), limits (e.g. ("ACE SPEC")), fid (functional signature),
;; reldate (release date of the set; the series start for promos), and the eligibility record: basis
;; (why), eligible-from (first tournament-eligible date, or #f when unknown), eligible-from-basis (why
;; that date, or why it is unknown), source, and observed (the day the source was read).  'unverified means equivalence to an eligible card could not be
;; established; it is not eligible, but it is not claimed to be known-ineligible either.
(struct card (id name-id name category stage subcategory printing provenance effect
                 hp rulebox evolves-from attacks energy-type energy-effect tags
                 set-code number mark legality limits fid reldate
                 basis eligible-from source eligible-from-basis observed)
  #:transparent)

(define catalog-date "2026-11-28")
(define catalog-source "MASTER_PROPOSAL.md section 3 (Riley McKay, Louisville, October 2026)")

(define (mk id name cat stage sub [printing #f]
            #:hp [hp #f] #:rulebox [rb #f] #:from [from #f] #:attacks [atk '()]
            #:etype [et #f] #:tags [tags '()])
  (define-values (code num)
    (if printing
        (let ([m (regexp-match #rx"^([^ ]+) (.+)$" printing)]) (values (cadr m) (caddr m)))
        (values #f #f)))
  (card id id name cat stage sub printing catalog-source 'unmodeled
        hp rb from atk et #f tags code num #f 'legal '() #f #f
        "Riley slice printing (every slice card is treated as eligible)" #f "MASTER_PROPOSAL.md section 3"
        "not recorded in the slice" "2026-11-28"))

(define base-cards
  (list
   (mk 'dreepy "Dreepy" 'pokemon 'basic #f "TWM 128" #:hp 70)
   (mk 'drakloak "Drakloak" 'pokemon 'stage1 #f "TWM 129" #:hp 90 #:from 'dreepy #:tags '(ability-recon-directive))
   (mk 'dragapult_ex "Dragapult ex" 'pokemon 'stage2 #f "TWM 130" #:hp 320 #:rulebox #t #:from 'drakloak
       #:attacks '((jet_headbutt (colorless)) (phantom_dive (fire psychic))))
   (mk 'munkidori "Munkidori" 'pokemon 'basic #f "TWM 95" #:hp 110)
   (mk 'budew "Budew" 'pokemon 'basic #f "ASC 16" #:hp 30)
   (mk 'dunsparce "Dunsparce" 'pokemon 'basic #f "TEF 128" #:hp 60)
   (mk 'dudunsparce "Dudunsparce" 'pokemon 'stage1 #f "TEF 129" #:hp 140 #:from 'dunsparce #:tags '(ability-draw))
   (mk 'meowth_ex "Meowth ex" 'pokemon 'basic #f "POR 62" #:hp 170 #:rulebox #t #:tags '(bench-trigger-search))
   (mk 'fezandipiti_ex "Fezandipiti ex" 'pokemon 'basic #f "ASC 142" #:hp 210 #:rulebox #t)
   (mk 'lillies_determination "Lillie's Determination" 'trainer #f 'supporter "MEG 119" #:tags '(draw))
   (mk 'bosss_orders "Boss's Orders" 'trainer #f 'supporter "MEG 114")
   (mk 'crispin "Crispin" 'trainer #f 'supporter "SCR 133" #:tags '(search-energy))
   (mk 'rosas_encouragement "Rosa's Encouragement" 'trainer #f 'supporter "POR 84")
   (mk 'judge "Judge" 'trainer #f 'supporter "POR 76" #:tags '(hand-shuffle-draw))
   (mk 'buddy_buddy_poffin "Buddy-Buddy Poffin" 'trainer #f 'item "TEF 144" #:tags '(search))
   (mk 'poke_pad "Poké Pad" 'trainer #f 'item "POR 81" #:tags '(search))
   (mk 'crushing_hammer "Crushing Hammer" 'trainer #f 'item "POR 71")
   (mk 'ultra_ball "Ultra Ball" 'trainer #f 'item "MEG 131" #:tags '(search))
   (mk 'night_stretcher "Night Stretcher" 'trainer #f 'item "ASC 196" #:tags '(recover))
   (mk 'unfair_stamp "Unfair Stamp" 'trainer #f 'item "TWM 165" #:tags '(hand-shuffle-draw))
   (mk 'risky_ruins "Risky Ruins" 'trainer #f 'stadium "MEG 127")
   (mk 'fire_energy "Basic Fire Energy" 'energy #f 'basic-energy "MEE 10" #:etype 'fire)
   (mk 'psychic_energy "Basic Psychic Energy" 'energy #f 'basic-energy "MEE 13" #:etype 'psychic)
   (mk 'darkness_energy "Basic Darkness Energy" 'energy #f 'basic-energy "MEE 15" #:etype 'darkness)))

;; A catalog is a value; the session reads the current-catalog parameter.
;; by-id: printing id -> card.  by-name: name-id -> list of printing ids (stable order).
;; reps: name-id -> the designated printing used for name-level attributes.
;; by-code: "CODE NUMBER" -> printing ids.  meta: provenance association list.
(struct cat (cards by-id by-name reps primary by-code meta codes))

(define (legal-rank c) (if (memq (card-legality c) '(legal legal-basic-energy legal-reprint)) 0 1))

;; Designated printing of a name: prefer the printing whose id is the name itself
;; (slice catalogs), then a legal printing, then the newest release, then id order.
(define (pick-designated cs)
  (car (sort cs (lambda (a b)
                  (define (key c) (list (if (eq? (card-id c) (card-name-id c)) 0 1)
                                        (legal-rank c)))
                  (define ka (key a)) (define kb (key b))
                  (cond [(not (equal? ka kb)) (< (+ (* 10 (car ka)) (cadr ka)) (+ (* 10 (car kb)) (cadr kb)))]
                        [(not (equal? (card-reldate a) (card-reldate b)))
                         (string>? (or (card-reldate a) "") (or (card-reldate b) ""))]
                        [else (symbol<? (card-id a) (card-id b))])))))

(define (make-cat cards [meta '()])
  (define sorted (sort cards symbol<? #:key card-id))
  (define by-id (for/hasheq ([c (in-list sorted)]) (values (card-id c) c)))
  (define by-name-cards (make-hasheq))
  (for ([c (in-list sorted)]) (hash-update! by-name-cards (card-name-id c) (lambda (l) (cons c l)) '()))
  (define by-name (for/hasheq ([(k v) (in-hash by-name-cards)]) (values k (map card-id (reverse v)))))
  (define reps (for/hasheq ([(k v) (in-hash by-name-cards)]) (values k (pick-designated v))))
  (define primary (sort (hash-values reps) symbol<? #:key card-name-id))
  (define by-code (make-hash))
  (for ([c (in-list sorted)] #:when (card-set-code c))
    (hash-update! by-code (code-key (card-set-code c) (card-number c)) (lambda (l) (append l (list (card-id c)))) '()))
  (define codes (make-hash))
  (for ([c (in-list sorted)] #:when (card-set-code c)) (hash-set! codes (string-upcase (card-set-code c)) #t))
  (cat sorted by-id by-name reps primary by-code meta codes))

(define (norm-number n)   ; "016" == "16"; letters kept
  (define s (string-upcase n))
  (if (regexp-match? #px"^[0-9]+$" s) (number->string (string->number s)) s))
(define (code-key code num) (string-append (string-upcase code) " " (norm-number num)))
;; PTCGL/Limitless set codes that the source data spells differently.
(define code-aliases '(("SVP" . "PR-SV") ("SWSHP" . "PR-SW") ("SMP" . "PR-SM") ("XYP" . "PR-XY")))
;; Is CODE a set code this catalog knows (directly or through a PTCGL alias)?
(define (known-set-code? code)
  (define h (cat-codes (current-catalog)))
  (or (hash-ref h (string-upcase code) #f)
      (let ([a (assoc (string-upcase code) code-aliases)]) (and a (hash-ref h (cdr a) #f)))))
(define (find-by-code-number code num)
  (define h (cat-by-code (current-catalog)))
  (define direct (hash-ref h (code-key code num) '()))
  (if (pair? direct)
      direct
      (let ([a (assoc (string-upcase code) code-aliases)])
        (if a (hash-ref h (code-key (cdr a) num) '()) '()))))

(define slice-cat-cards base-cards)
(define base-catalog (make-cat slice-cat-cards '((name . "Riley slice") (date . "2026-11-28"))))
(define current-catalog (make-parameter base-catalog))
(define (extend-catalog c extra) (make-cat (append (cat-cards c) extra) (cat-meta c)))

;; A clearly labeled fake printing for tests. It never appears in base-catalog.
(define (test-only-printing name-id new-id)
  (define c (hash-ref (cat-by-id base-catalog) name-id))
  (struct-copy card c [id new-id] [printing "TEST 1"] [set-code "TEST"] [number "1"]
               [provenance "TEST-ONLY printing, not a real card"]))

;; A clearly labeled fake Special Energy whose effect is conditional, used to
;; exercise the "unsupported conditional Energy effect" coverage error.
(define (test-only-conditional-energy)
  (card 'test_conditional_energy 'test_conditional_energy "TEST-ONLY Conditional Energy"
        'energy #f 'special-energy "TEST-ONLY"
        "TEST-ONLY card, not a real card" 'unmodeled #f #f #f '() #f 'conditional '()
        #f #f #f 'legal '() #f #f "TEST-ONLY" #f "TEST-ONLY" #f #f))

(define (catalog-cards) (cat-cards (current-catalog)))
(define (catalog-meta) (cat-meta (current-catalog)))
;; One designated card per name, sorted by name-id.
(define (primary-cards) (cat-primary (current-catalog)))
(define (catalog-names) (map card-name-id (primary-cards)))
(define (lookup-card id) (hash-ref (cat-by-id (current-catalog)) id #f))
(define (card-or-fail id)
  (or (lookup-card id)
      (raise-argument-error 'card-or-fail "a catalog card id" id)))
;; Name-based lookup: a canonical name-id (not a printing id) -> its designated printing.
(define (lookup-name id)
  (hash-ref (cat-reps (current-catalog)) id #f))
(define (name-printings name-id)
  (hash-ref (cat-by-name (current-catalog)) name-id '()))
(define (designated-printing name-id) (let ([c (lookup-name name-id)]) (and c (card-id c))))

(define (card-legal? c) (and (memq (card-legality c) '(legal legal-basic-energy legal-reprint)) #t))
;; 'eligible | 'unverified | 'ineligible
(define (legality-class c)
  (case (card-legality c)
    [(legal legal-basic-energy legal-reprint) 'eligible]
    [(unverified) 'unverified]
    [else 'ineligible]))
(define (legality-note c)
  (define b (or (card-basis c) ""))
  (case (card-legality c)
    [(legal) (format "legal (~a)" (if (string=? b "") (format "regulation mark ~a" (or (card-mark c) "?")) b))]
    [(legal-basic-energy) "legal (Basic Energy of a current type)"]
    [(legal-reprint) (format "legal (eligible reprint: ~a)" b)]
    [(unverified) (format "UNVERIFIED, not shown eligible: ~a" b)]
    [else (format "NOT Standard-legal: ~a" (if (string=? b "") "not eligible" b))]))

;; What the catalog knows about the card's evolution predecessor:
;;   'none (not an evolution) | 'pokemon | 'trainer (a Fossil-style line) | 'unresolved
;; 'unresolved means the source names a predecessor that is not in the catalog, or an evolution
;; has none recorded. Queries that depend on it must say so instead of treating it as absent.
(define (evolution-status c)
  (define key (card-evolves-from c))
  (cond
    [(and (not key) (eq? (card-category c) 'pokemon) (memq (card-stage c) '(stage1 stage2))) 'unresolved]
    [(not key) 'none]
    [else (define p (lookup-name key))
          (cond [(not p) 'unresolved] [(eq? (card-category p) 'pokemon) 'pokemon] [else 'trainer])]))
(define (unresolved-evolutions)
  (filter (lambda (c) (eq? 'unresolved (evolution-status c))) (catalog-cards)))

(define (basic-pokemon? c)
  (and (eq? (card-category c) 'pokemon) (eq? (card-stage c) 'basic)))
(define (basic-energy? c) (eq? (card-subcategory c) 'basic-energy))
;; Four copies per card name, except Basic Energy.
(define (copy-limit c) (if (basic-energy? c) 60 4))

;; The 60-card fixture, 19 Pokemon / 32 Trainers / 9 Energy.
(define riley-rows
  '((dreepy . 4) (drakloak . 4) (dragapult_ex . 3)
    (munkidori . 2) (budew . 2) (dunsparce . 1)
    (dudunsparce . 1) (meowth_ex . 1) (fezandipiti_ex . 1)
    (lillies_determination . 4) (bosss_orders . 3) (crispin . 2)
    (rosas_encouragement . 1) (judge . 1)
    (buddy_buddy_poffin . 4) (poke_pad . 4) (crushing_hammer . 4)
    (ultra_ball . 3) (night_stretcher . 3) (unfair_stamp . 1)
    (risky_ruins . 2)
    (fire_energy . 3) (psychic_energy . 3) (darkness_energy . 3)))
