#lang racket/base
;; Dated catalog slice: only the cards in the Riley Louisville list.
;; Hand-transcribed from MASTER_PROPOSAL.md section 3. Printings are pinned only
;; where the proposal's source links name one; the rest are #f (unpinned).
;; No card effect is executable in milestone 1, so every effect is 'unmodeled.
(require racket/list)
(provide (struct-out card)
         catalog-date catalog-source
         catalog-cards lookup-card card-or-fail
         basic-pokemon? basic-energy? copy-limit
         riley-rows)

(struct card (id name category stage subcategory printing provenance effect)
  #:transparent)
;; category: 'pokemon | 'trainer | 'energy
;; stage: 'basic | 'stage1 | 'stage2 | #f
;; subcategory: trainer kind ('item 'supporter 'stadium) or 'basic-energy | #f

(define catalog-date "2026-11-28")
(define catalog-source "MASTER_PROPOSAL.md section 3 (Riley McKay, Louisville, October 2026)")

(define (mk id name cat stage sub [printing #f])
  (card id name cat stage sub printing catalog-source 'unmodeled))

(define catalog-cards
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

(define by-id
  (for/hasheq ([c (in-list catalog-cards)]) (values (card-id c) c)))

(define (lookup-card id) (hash-ref by-id id #f))
(define (card-or-fail id)
  (or (lookup-card id)
      (raise-argument-error 'card-or-fail "a catalog card id" id)))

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
