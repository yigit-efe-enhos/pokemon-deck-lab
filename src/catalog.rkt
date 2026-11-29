#lang racket/base
;; Dated catalog slice: only the cards in the Riley Louisville list.
;; Hand-transcribed from MASTER_PROPOSAL.md section 3. Printings are pinned only
;; where the proposal's source links name one; the rest are #f (unpinned).
;; No card effect is executable in milestone 1, so every effect is 'unmodeled.
(require racket/list)
(provide (struct-out card) (struct-out cat)
         catalog-date catalog-source
         base-catalog current-catalog extend-catalog test-only-printing
         catalog-cards primary-cards lookup-card card-or-fail lookup-name name-printings
         basic-pokemon? basic-energy? copy-limit
         riley-rows)

;; id identifies a PRINTING. name-id is the canonical card-name key shared by
;; every printing of the same name; the primary printing's id equals its name-id.
(struct card (id name-id name category stage subcategory printing provenance effect)
  #:transparent)
;; category: 'pokemon | 'trainer | 'energy
;; stage: 'basic | 'stage1 | 'stage2 | #f
;; subcategory: trainer kind ('item 'supporter 'stadium) or 'basic-energy | #f

(define catalog-date "2026-11-28")
(define catalog-source "MASTER_PROPOSAL.md section 3 (Riley McKay, Louisville, October 2026)")

(define (mk id name cat stage sub [printing #f])
  (card id id name cat stage sub printing catalog-source 'unmodeled))

(define base-cards
  (sort
   (list
    (mk 'dreepy "Dreepy" 'pokemon 'basic #f)
    (mk 'drakloak "Drakloak" 'pokemon 'stage1 #f)
    (mk 'dragapult_ex "Dragapult ex" 'pokemon 'stage2 #f)
    (mk 'munkidori "Munkidori" 'pokemon 'basic #f)
    (mk 'budew "Budew" 'pokemon 'basic #f "ASC 16")
    (mk 'dunsparce "Dunsparce" 'pokemon 'basic #f)
    (mk 'dudunsparce "Dudunsparce" 'pokemon 'stage1 #f)
    (mk 'meowth_ex "Meowth ex" 'pokemon 'basic #f "POR 62")
    (mk 'fezandipiti_ex "Fezandipiti ex" 'pokemon 'basic #f)
    (mk 'lillies_determination "Lillie's Determination" 'trainer #f 'supporter "MEG 119")
    (mk 'bosss_orders "Boss's Orders" 'trainer #f 'supporter)
    (mk 'crispin "Crispin" 'trainer #f 'supporter)
    (mk 'rosas_encouragement "Rosa's Encouragement" 'trainer #f 'supporter)
    (mk 'judge "Judge" 'trainer #f 'supporter)
    (mk 'buddy_buddy_poffin "Buddy-Buddy Poffin" 'trainer #f 'item "TEF 144")
    (mk 'poke_pad "Poké Pad" 'trainer #f 'item "POR 81")
    (mk 'crushing_hammer "Crushing Hammer" 'trainer #f 'item)
    (mk 'ultra_ball "Ultra Ball" 'trainer #f 'item "MEG 131")
    (mk 'night_stretcher "Night Stretcher" 'trainer #f 'item)
    (mk 'unfair_stamp "Unfair Stamp" 'trainer #f 'item)
    (mk 'risky_ruins "Risky Ruins" 'trainer #f 'stadium)
    (mk 'fire_energy "Basic Fire Energy" 'energy #f 'basic-energy)
    (mk 'psychic_energy "Basic Psychic Energy" 'energy #f 'basic-energy)
    (mk 'darkness_energy "Basic Darkness Energy" 'energy #f 'basic-energy))
   symbol<? #:key card-id))

;; A catalog is a value; the session reads the current-catalog parameter.
(struct cat (cards by-id))
(define (make-cat cards)
  (define sorted (sort cards symbol<? #:key card-id))
  (cat sorted (for/hasheq ([c (in-list sorted)]) (values (card-id c) c))))
(define base-catalog (make-cat base-cards))
(define current-catalog (make-parameter base-catalog))
(define (extend-catalog c extra) (make-cat (append (cat-cards c) extra)))

;; A clearly labeled fake printing for tests. It never appears in base-catalog.
(define (test-only-printing name-id new-id)
  (define c (hash-ref (cat-by-id base-catalog) name-id))
  (struct-copy card c [id new-id] [printing "TEST-ONLY"]
               [provenance "TEST-ONLY printing, not a real card"]))

(define (catalog-cards) (cat-cards (current-catalog)))
;; One card per name (its primary printing), sorted by name-id.
(define (primary-cards)
  (filter (lambda (c) (eq? (card-id c) (card-name-id c))) (catalog-cards)))
(define (lookup-card id) (hash-ref (cat-by-id (current-catalog)) id #f))
(define (card-or-fail id)
  (or (lookup-card id)
      (raise-argument-error 'card-or-fail "a catalog card id" id)))
;; Name-based lookup: only a canonical name, not a secondary printing id.
(define (lookup-name id)
  (define c (lookup-card id))
  (and c (eq? (card-name-id c) id) c))
(define (name-printings name-id)
  (for/list ([c (in-list (catalog-cards))] #:when (eq? (card-name-id c) name-id))
    (card-id c)))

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
