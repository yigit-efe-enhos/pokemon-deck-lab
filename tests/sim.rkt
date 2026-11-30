#lang racket/base
;; Milestone D: the seeded simulator and the Dragapult-by-turn-three experiment.
(require rackunit racket/list racket/port racket/string
         "../src/errors.rkt" "../src/catalog.rkt" "../src/deck.rkt" "../src/parse.rkt"
         "../src/prob.rkt" "../src/repl.rkt" "../src/engine.rkt" "../src/engine-goals.rkt" "../src/sim.rkt")

(define (term s) (car (parse-query (string-append s "."))))
(define sess (make-session))
(define (session-output input)
  (with-output-to-string
    (lambda () (parameterize ([current-input-port (open-input-string input)]) (run-repl #:session sess)))))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define riley (hash-ref (session-env sess) 'riley))
(define (compile inst) (est-compile (session-eng sess) (term inst)))

;; ---- the simulator reproduces known exact opening answers -------------------------
(define (sim-count pilot ev seat trials seed [deck riley])
  (define cp (compile pilot))
  (define r (simulate-trials deck seat 1 cp (norm-cond* ev) trials seed))
  (vector-ref (simres-counts r) 0))
(define (norm-cond* s) (let-values ([(x) (term s)]) ((dynamic-require "../src/pilot.rkt" 'norm-cond) x)))

(test-case "simulation agrees with the exact engine within four standard errors"
  (for ([case (list (list "reach_basic(budew)" 'second 5013141250677738267/7011895935754814104)
                    (list "reach_basic(budew)" 'first 356232716413/586248018928)
                    (list "reach_basic_with_pad(budew)" 'second 352485941827275907019/406572117283262330400))])
    (define n 60000)
    (define k (sim-count (car case) "in_play(budew)" (cadr case) n 2026))
    (define p (exact->inexact (caddr case)))
    (define se (sqrt (/ (* p (- 1 p)) n)))
    (check-true (< (abs (- (/ k n) p)) (* 4 se))
                (format "~a ~a: simulated ~a vs exact ~a (se ~a)" (car case) (cadr case) (/ k n 1.0) p se))))

(test-case "same seed, same estimate; different seed, different estimate"
  (define a (sim-count "reach_basic(budew)" "in_play(budew)" 'second 5000 5))
  (define b (sim-count "reach_basic(budew)" "in_play(budew)" 'second 5000 5))
  (define c (sim-count "reach_basic(budew)" "in_play(budew)" 'second 5000 6))
  (check-equal? a b)
  (check-not-equal? a c))

;; ---- deterministic fixtures (no shuffles involved) ----------------------------------
(define serial 0)
(define (inst name) (set! serial (add1 serial)) (ci name serial name))
(define (order . groups)  ; hand(7) prizes(6) deck... as lists of names
  (map inst (append* groups)))
(define fillers (list 'judge 'crispin 'night_stretcher 'ultra_ball 'unfair_stamp 'risky_ruins 'rosas_encouragement 'bosss_orders))
(define (fill n) (for/list ([i n]) (list-ref fillers (modulo i (length fillers)))))
(define prizes6 '(crushing_hammer crushing_hammer crushing_hammer crushing_hammer fire_energy fire_energy))

(define (run order-list seat horizon pilot [ev "in_play(dragapult_ex)"])
  (define cards order-list)
  (run-trial cards (compile pilot) (norm-cond* ev) seat horizon #:order order-list))

(define (slot-tops g) (for/list ([s (gs-slots g)]) (map ci-name (slot-stack s))))

(test-case "evolution timing: nothing on own turn 1, Drakloak turn 2, Dragapult ex turn 3 (earliest possible)"
  (define o (order '(dreepy drakloak dragapult_ex judge judge crispin crispin) prizes6 (fill 40)))
  (define-values (r g) (run o 'second 3 "dragapult_recon_unused"))
  (check-equal? r #(#f #f #t))
  (check-equal? (slot-tops g) '((dragapult_ex drakloak dreepy)))
  ;; step by step
  (define-values (r1 g1) (run o 'second 1 "dragapult_recon_unused"))
  (check-equal? (slot-tops g1) '((dreepy)))                        ; no evolution on own turn 1
  (define-values (r2 g2) (run o 'second 2 "dragapult_recon_unused"))
  (check-equal? (slot-tops g2) '((drakloak dreepy)))               ; Drakloak evolved turn 2...
  (check-false (vector-ref r2 1))                                   ; ...Dragapult ex cannot follow the same turn
  (check-equal? (slot-changed (car (gs-slots g2))) 2))

(test-case "a Pokemon placed this turn cannot evolve; a Basic benched on turn 2 evolves on turn 3 only"
  (define o (order '(dreepy dreepy drakloak drakloak dragapult_ex judge judge) prizes6 (fill 40)))
  (define-values (r g) (run o 'second 3 "dragapult_recon_unused"))
  (check-true (vector-ref r 2))
  ;; Dreepy benched turn 1; both evolve turn 2; Dragapult ex turn 3
  (define-values (r2 g2) (run o 'second 2 "dragapult_recon_unused"))
  (check-equal? (sort (map car (slot-tops g2)) symbol<?) '(drakloak drakloak)))

(test-case "two Drakloak use Recon Directive independently; the bottomed cards keep their order"
  ;; hand: Dreepy x2, Drakloak x2. Deck after the two turn draws: a b | c d | ...
  (define a (inst 'unfair_stamp)) (define b (inst 'dragapult_ex))
  (define c (inst 'risky_ruins)) (define d (inst 'dreepy))
  (define hand (map inst '(dreepy dreepy drakloak drakloak judge judge crispin)))
  (define pr (map inst prizes6))
  (define d1 (inst 'judge)) (define d2 (inst 'crispin))
  (define rest (map inst (fill 30)))
  (define o (append hand pr (list d1 d2 a b c d) rest))
  (define-values (r g) (run o 'second 2 "dragapult_with_recon"))
  ;; Drakloak 1 sees (a b): takes Dragapult ex, bottoms a. Drakloak 2 sees (c d): takes Dreepy, bottoms c.
  (check-true (and (memq b (gs-hand g)) #t))
  (check-true (and (memq d (gs-hand g)) #t))
  (define deck (gs-deck g))
  (check-equal? (take-right deck 2) (list a c))                    ; bottom order: a then c
  (check-equal? (length deck) (- 36 2 2))                          ; fixture deck = 36: two turn draws, then each Recon nets -1 (takes one, bottoms one)
  ;; Dragapult ex in hand: both Drakloak evolved this turn, so it cannot evolve yet
  (check-false (vector-ref r 1))
  ;; turn 3: each Drakloak looks again; earlier bottom cards are still the last two before the new ones
  (define-values (r3 g3) (run o 'second 3 "dragapult_with_recon"))
  (check-true (vector-ref r3 2))
  (define deck3 (gs-deck g3))
  (check-true (and (memq a deck3) (memq c deck3) #t))
  (check-true (< (index-of deck3 a eq?) (index-of deck3 c eq?)))
  (check-equal? (take-right deck3 1) (list (last deck3))))

(test-case "Recon Directive is once per Drakloak per turn: one Drakloak consumes one pair"
  (define hand (map inst '(dreepy drakloak judge judge crispin crispin judge)))
  (define o (append hand (map inst prizes6)
                    (map inst '(judge crispin)) (map inst '(unfair_stamp dreepy risky_ruins crispin)) (map inst (fill 30))))
  (define-values (r g) (run o 'second 2 "dragapult_with_recon"))
  (check-equal? (length (gs-deck g)) (- 36 2 1))   ; fixture deck = 36: two draws, one Recon (net -1: one taken, the other bottomed)
    ;; Recon kept the Dreepy (priority), and the pilot then benched it
  (check-equal? (map (lambda (s) (ci-name (car (slot-stack s)))) (gs-slots g)) '(drakloak dreepy)))

(test-case "a shuffle (Poffin) legitimately destroys the known bottom order"
  (define bottoms
    (for/list ([seed (in-range 1 25)])
      (define a (inst 'unfair_stamp)) (define b (inst 'dragapult_ex)) (define c (inst 'risky_ruins)) (define d (inst 'judge))
      (define hand (map inst '(dreepy drakloak buddy_buddy_poffin dreepy judge judge crispin)))
      (define o (append hand (map inst prizes6) (map inst '(judge crispin)) (list a b c d) (map inst (fill 30))))
      (parameterize ([current-pseudo-random-generator (make-pseudo-random-generator)])
        (random-seed seed)
        (define-values (r g) (run o 'second 2 "dragapult_with_recon"))
        (ci-serial (last (gs-deck g))))))
  (check-true (> (length (remove-duplicates bottoms)) 3)))

(test-case "turn-three is the earliest possible success even with an ideal hand and Recon"
  (define o (order '(dreepy dreepy drakloak drakloak dragapult_ex dragapult_ex judge) prizes6 (fill 40)))
  (define-values (r g) (run o 'second 3 "dragapult_with_recon"))
  (check-equal? (vector-ref r 0) #f) (check-equal? (vector-ref r 1) #f) (check-equal? (vector-ref r 2) #t))

(test-case "the first player cannot use Lillie on own turn 1"
  (define o (order '(dreepy lillies_determination judge judge crispin crispin crispin) prizes6 (fill 40)))
  (define-values (r g) (run o 'first 1 "dragapult_recon_unused" "in_play(dragapult_ex)"))
  (check-true (and (memq 'lillies_determination (map ci-name (gs-hand g))) #t))
  (define-values (r2 g2) (run o 'second 1 "dragapult_recon_unused" "in_play(dragapult_ex)"))
  (check-false (and (memq 'lillies_determination (map ci-name (gs-hand g2))) #t)))

(define (define-ultra-pilot name preceding discard search)
  (define source
    (format "pilot(~a, setup(active(prefer(dreepy), otherwise(first_basic)), bench(none)), turn(1, ~atry(ultra_ball(discard(prefer(~a)), search(~a))))).\n"
            name preceding discard search))
  (has #rx"true" (session-output source)))

(test-case "Ultra Ball cannot spend itself or pay only one other card"
  (define-ultra-pilot "ultra_short" (apply string-append (make-list 5 "try(bench_from_hand(basic)), "))
    "or(pokemon, trainer, energy)" "prefer(budew)")
  (define o (order '(dreepy dreepy dreepy dreepy dunsparce budew ultra_ball)
                   prizes6 '(psychic_energy budew crispin)))
  (define-values (_ g) (run o 'first 1 "ultra_short"))
  (check-equal? (length (gs-slots g)) 6)
  (check-equal? (map ci-name (gs-hand g)) '(psychic_energy ultra_ball))
  (check-equal? (gs-discard g) '())
  (check-equal? (map ci-name (gs-deck g)) '(budew crispin)))

(test-case "Ultra Ball pays visible priorities and can fetch an Evolution with a Rule Box"
  (define-ultra-pilot "ultra_find" "" "basic_energy, judge" "prefer(crispin, dragapult_ex, budew)")
  (define o (order '(dreepy ultra_ball fire_energy judge night_stretcher risky_ruins bosss_orders)
                   prizes6 '(unfair_stamp budew crispin dragapult_ex)))
  (define-values (r g) (run o 'first 1 "ultra_find" "in_hand(dragapult_ex)"))
  (check-equal? r #(#t))
  (check-equal? (map ci-name (gs-discard g)) '(judge fire_energy ultra_ball))
  (check-equal? (sort (map ci-name (gs-deck g)) symbol<?) '(budew crispin))
  (check-equal? (slot-tops g) '((dreepy))))

(test-case "same visible hand pays the same Ultra Ball cost when the target is prized"
  (define hand (map inst '(dreepy ultra_ball fire_energy psychic_energy judge night_stretcher risky_ruins)))
  (define shared-prizes (map inst (take prizes6 5)))
  (define budew (inst 'budew))
  (define filler (inst 'crispin))
  (define draw (inst 'unfair_stamp))
  (define (deal prize live) (append hand shared-prizes (list prize draw live)))
  (define-values (live-result live) (run (deal filler budew) 'first 1 "reach_basic_with_ultra(budew)" "in_play(budew)"))
  (define-values (prized-result prized) (run (deal budew filler) 'first 1 "reach_basic_with_ultra(budew)" "in_play(budew)"))
  (check-equal? live-result #(#t))
  (check-equal? prized-result #(#f))
  (check-equal? (gs-discard live) (gs-discard prized))
  (check-equal? (length (gs-discard prized)) 3)
  (check-equal? (last (gs-prizes prized)) budew)
  (check-equal? (map car (slot-tops live)) '(dreepy budew)))

(test-case "Ultra Ball can take nothing with a legal target, but still pays and shuffles"
  (define-ultra-pilot "ultra_fail" "" "ultra_ball" "none")
  (define o (order '(dreepy ultra_ball ultra_ball ultra_ball judge night_stretcher risky_ruins)
                   prizes6 '(unfair_stamp budew judge crispin darkness_energy drakloak)))
  (define deck-orders
    (for/list ([seed (in-range 1 9)])
      (parameterize ([current-pseudo-random-generator (make-pseudo-random-generator)])
        (random-seed seed)
        (define-values (r g) (run o 'first 1 "ultra_fail" "in_hand(budew)"))
        (check-equal? r #(#f))
        (check-equal? (map ci-name (gs-discard g)) '(ultra_ball ultra_ball ultra_ball))
        (check-equal? (sort (map ci-name (gs-deck g)) symbol<?)
                      '(budew crispin darkness_energy drakloak judge))
        (map ci-serial (gs-deck g)))))
  (check-true (> (length (remove-duplicates deck-orders)) 1))
  (define o-empty (order '(dreepy ultra_ball ultra_ball ultra_ball judge night_stretcher risky_ruins)
                         prizes6 '(unfair_stamp)))
  (define-values (_ g) (run o-empty 'first 1 "ultra_fail"))
  (check-equal? (gs-discard g) '())
  (check-equal? (count (lambda (c) (eq? (ci-name c) 'ultra_ball)) (gs-hand g)) 3))

(test-case "Ultra Ball cannot use hidden conditions and requires the simulator"
  (define out
    (session-output
     (string-append
      "pilot(peek_ultra, setup(active(prefer(budew), otherwise(first_basic)), bench(none)), turn(1, unless(in_prizes(budew), try(ultra_ball(discard(prefer(basic_energy)), search(prefer(budew))))))).\n"
      "prob(riley, on_the_play_ultra, in_play(budew), reach_basic_with_ultra(budew), P).\n")))
  (has #rx"hidden-information reference `in_prizes" out)
  (has #rx"exact opening-turn engine does not implement Ultra Ball.*labeled estimate" out))

;; ---- public REPL: estimates are labeled, with trials, seed and uncertainty ---------------------
(test-case "simulate prints a labeled estimate with trials, seed and intervals"
  (define out (session-output "simulate(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, 3000, 99).\n"))
  (has #rx"ESTIMATE \\(seeded simulation" out)
  (has #rx"Trials: 3000   seed: 99   interval: 95% Wilson" out)
  (has #rx"at end of turn 1: 0.0%" out)
  (has #rx"ever reached by turn 2: 0.0%" out)
  (has #rx"at end of turn 3: [0-9.]+%   \\[[0-9.]+%, [0-9.]+%\\]" out)
  (has #rx"ever reached by turn 3: [0-9.]+%   \\[[0-9.]+%, [0-9.]+%\\]" out)
  (has #rx"Excluded effects that could matter.*Ultra Ball x3" out))

(test-case "Recon enabled vs deliberately unused, paired on the same deals"
  (define out (session-output "simulate_compare(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, dragapult_recon_unused, 20000, 4242).\n"))
  (has #rx"paired by trial" out)
  (has #rx"A - B  ever reached by turn 3: -?[0-9.]+ points  \\(95% interval \\[-?[0-9.]+, -?[0-9.]+\\] points; exact Clopper-Pearson" out)
  (define m (regexp-match #rx"A - B  at end of turn 3: (-?[0-9.]+) points  \\(95% interval \\[(-?[0-9.]+), (-?[0-9.]+)\\]" out))
  (define d (string->number (cadr m))) (define lo (string->number (caddr m)))
  (check-true (> lo 0) (format "Recon should help by turn 3: diff ~a, interval lower bound ~a" d lo)))

(test-case "evolve and recon are simulator-only; scenarios must enable them"
  (define out (session-output
    (string-append
     "prob(riley, on_the_draw, in_play(dreepy), dragapult_with_recon, P).\n"
     "scenario(opening_only, seat(second), through(own_turn(3)), effects(bench_from_hand, poffin, lillie)).\n"
     "simulate(riley, opening_only, in_play(dragapult_ex), dragapult_with_recon, 100, 1).\n"
     "simulate(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, 0, 1).\n")))
  (has #rx"error: pilot dragapult_with_recon uses action `evolve`, which scenario on_the_draw does not enable" out)
  (has #rx"uses action `evolve`, which scenario opening_only does not enable" out)
  (has #rx"error: trials must be a positive integer" out))
