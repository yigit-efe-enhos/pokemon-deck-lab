#lang racket/base
;; Regressions for the four audit findings (Codex audit of 1ead2f5), all through the
;; public REPL or public simulator API.
(require rackunit racket/list racket/port racket/string
         "../src/errors.rkt" "../src/catalog.rkt" "../src/catalog-data.rkt" "../src/deck.rkt" "../src/parse.rkt"
         "../src/pilot.rkt" "../src/repl.rkt" "../src/engine.rkt" "../src/engine-goals.rkt" "../src/sim.rkt")

(define (c n k) (if (or (< k 0) (> k n)) 0 (/ (for/product ([i k]) (- n i)) (for/product ([i k]) (add1 i)))))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define (out-of input #:catalog [cat base-catalog])
  (parameterize ([current-catalog cat])
    (define sess (make-session))
    (with-output-to-string
      (lambda () (parameterize ([current-input-port (open-input-string input)]) (run-repl #:session sess))))))
(define (prob-of out) (string->number (cadr (regexp-match #rx"P = ([0-9/]+)" out))))

;; ---- 1. bench_from_hand puts only Basic Pokémon onto the Bench --------------------------
(define bench-setup
  (string-append
   "draft(d1).\nadd(d1, 1, dreepy).\nadd(d1, 1, drakloak).\nadd(d1, 58, psychic_energy).\nfinalize(d1).\n"
   "pilot(broad, setup(active(prefer(dreepy), otherwise(first_basic)), bench(none)), turn(1, try(bench_from_hand(pokemon)))).\n"))

(test-case "finding 1: a Stage 1 never goes to the Bench from hand (exact and simulated agree)"
  (define out (out-of (string-append bench-setup
    "prob(d1, on_the_draw, in_play(drakloak), broad, P).\n"
    "prob(d1, on_the_draw, in_play(dreepy), broad, Q).\n"
    "simulate(d1, on_the_draw, in_play(drakloak), broad, 3000, 1).\n")))
  (has #rx"P = 0  \\(0.000000%\\)" out)                       ; audited version: 7/59
  (has #rx"Q = 1  \\(100.000000%\\)" out)                     ; Dreepy is the only Basic, so it starts Active
  (has #rx"at end of turn 1: 0.0%" out))

(test-case "finding 1 with explicit Standard printings"
  (define out (out-of
   (string-append
    "draft(d1).\nadd(d1, 1, printing(twm_128)).\nadd(d1, 1, printing(twm_129)).\nadd(d1, 58, printing(sfa_98)).\nfinalize(d1).\n"
    "pilot(broad, setup(active(prefer(dreepy), otherwise(first_basic)), bench(none)), turn(1, try(bench_from_hand(pokemon)))).\n"
    "prob(d1, on_the_draw, in_play(drakloak), broad, P).\n") #:catalog (standard-catalog)))
  (has #rx"P = 0  \\(0.000000%\\)" out))

;; ---- 2. selection ties follow one documented rule, whatever else the query mentions -----------
(define tie-setup
  (string-append
   "draft(d2).\nadd(d2, 1, budew).\nadd(d2, 1, dreepy).\nadd(d2, 1, munkidori).\nadd(d2, 57, psychic_energy).\nfinalize(d2).\n"
   "pilot(fb, setup(active(prefer(meowth_ex), otherwise(first_basic)), bench(none)), turn(1, finish)).\n"))

(test-case "finding 2: first_basic is alphabetical, and mentioning another card cannot change the answer"
  (define out (out-of (string-append tie-setup
    "prob(d2, on_the_draw, in_play(dreepy), fb, A).\n"
    "prob(d2, on_the_draw, and(in_play(dreepy), not(in_play(budew))), fb, B).\n"
    "prob(d2, on_the_draw, in_play(budew), fb, C).\n"
    "prob(d2, on_the_draw, in_play(munkidori), fb, D).\n"
    "prob(d2, on_the_draw, or(in_play(dreepy), and(in_play(budew), in_play(munkidori))), fb, E).\n")))
  ;; independent count: Active is the alphabetically first Basic in the kept hand
  (define total (c 60 7))
  (define keep (/ (- total (c 57 7)) total))
  (define p-budew (/ (/ (c 59 6) total) keep))
  (define p-dreepy (/ (/ (c 58 6) total) keep))        ; Dreepy in hand, Budew not
  (define p-munk (/ (/ (c 57 6) total) keep))          ; Munkidori in hand, neither of the others
  (define (get v) (string->number (cadr (regexp-match (pregexp (format "~a = ([0-9/]+)" v)) out))))
  (check-equal? (get "A") 1537/4626)
  (check-equal? (get "A") p-dreepy)
  (check-equal? (get "B") (get "A"))                    ; audited version: 689/2313 vs 1537/4626
  (check-equal? (get "C") p-budew)
  (check-equal? (get "D") p-munk)
  (check-equal? (get "E") (get "A")))                   ; Budew & Munkidori never both Active/Bench with an empty Bench

(test-case "finding 2: broad selectors (basic) are tie-broken the same way by exact engine and simulator"
  (define setup (string-append tie-setup
    "pilot(wide, setup(active(prefer(meowth_ex), otherwise(first_basic)), bench(none)), turn(1, try(bench_from_hand(basic)))).\n"))
  (define out (out-of (string-append setup
    "prob(d2, on_the_draw, and(in_play(dreepy), in_play(munkidori)), wide, P).\n"
    "prob(d2, on_the_draw, and(in_play(budew), in_play(munkidori)), wide, Q).\n")))
  ;; Active = alphabetical first Basic in hand, the bench slot takes the next one alphabetically
  (define total (c 60 7))
  (define keep (/ (- total (c 57 7)) total))
  ;; Dreepy+Munkidori both in play (no Budew in hand), or Budew+Munkidori (Budew in hand, no Dreepy)
  (define dm (/ (/ (c 57 5) total) keep))     ; hand has Dreepy and Munkidori, not Budew (the 5 others from 57)
  (define bm (/ (/ (c 57 5) total) keep))     ; hand has Budew and Munkidori, not Dreepy
  ;; the turn draw can also supply the second Basic: the exact engine answer must contain these hands
  (check-true (>= (prob-of out) dm))
  ;; simulator agrees within four standard errors
  (define sim (out-of (string-append setup
    "simulate(d2, on_the_draw, and(in_play(dreepy), in_play(munkidori)), wide, 60000, 7).\n")))
  (define m (regexp-match #rx"at end of turn 1: ([0-9.]+)%" sim))
  (define est (/ (string->number (cadr m)) 100.0))
  (define p (exact->inexact (prob-of out)))
  (check-true (< (abs (- est p)) (* 4 (sqrt (/ (* p (- 1 p)) 60000)))) (format "sim ~a vs exact ~a" est p)))

(test-case "finding 2: the frozen Riley opening results are unchanged by the grouping fix"
  (define out (out-of
    (string-append
     "prob(riley, on_the_play, in_play(budew), reach_basic(budew), A).\n"
     "prob(riley, on_the_draw, in_play(budew), reach_basic(budew), B).\n"
     "prob(riley, on_the_draw_pad, in_play(budew), reach_basic_with_pad(budew), C).\n"
     "prob(riley, on_the_draw_pad, in_play(dreepy), reach_basic_with_pad(dreepy), D).\n")))
  (has #rx"A = 356232716413/586248018928" out)
  (has #rx"B = 5013141250677738267/7011895935754814104" out)
  (has #rx"C = 352485941827275907019/406572117283262330400" out)
  (has #rx"D = 3616550863218731372729/3907783542657202167960" out))

;; ---- 3. uncertainty that cannot be estimated is reported as unavailable ----------------------
(test-case "finding 3: a one-trial paired comparison reports uncertainty as unavailable"
  (define out (out-of "simulate_compare(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, dragapult_recon_unused, 1, 2026).\n"))
  (has #rx"A - B  at end of turn 3: [-0-9.]+ points  \\(uncertainty unavailable: a paired interval needs at least 2 trials\\)" out)
  (check-false (regexp-match? #rx"\\+/- 0.0" out)))

(define (fake-res n pairs) ; pairs: list of end-of-turn booleans for a single turn
  (simres n 1 (vector 0) (vector 0) (list->vector (map vector pairs)) (list->vector (map vector pairs)) 0))
(test-case "finding 3: the large-sample paired calculation is preserved (Wald when n >= 30 and >= 10 discordant pairs)"
  ;; 40 trials: A succeeds alone in 16, B alone in 4, both in 8, neither in 12
  (define pairs (append (for/list ([i 16]) '(#t . #f)) (for/list ([i 4]) '(#f . #t)) (for/list ([i 8]) '(#t . #t)) (for/list ([i 12]) '(#f . #f))))
  (define (mk sel) (simres 40 1 (vector 0) (vector 0) (list->vector (map (lambda (p) (vector (sel p))) pairs)) (list->vector (map (lambda (p) (vector (sel p))) pairs)) 0))
  (define-values (d hw method lo hi) (paired-interval (mk car) (mk cdr) 0))
  (check-equal? method 'wald)
  (check-equal? d 0.3)                                   ; (16 - 4) / 40
  ;; sample variance of the differences (16 ones, 4 minus-ones, 20 zeros), half-width 1.96*sqrt(var/n)
  (define m 3/10)
  (define var (/ (+ (* 16 (expt (- 1 m) 2)) (* 4 (expt (- -1 m) 2)) (* 20 (expt (- 0 m) 2))) 39))
  (check-true (< (abs (- hw (* 1.96 (sqrt (exact->inexact (/ var 40)))))) 1e-12)))

(test-case "finding 3: one trial is unavailable; sparse or identical-pilot data get an adjusted, non-zero-width interval"
  (define (mk n sel pairs) (simres n 1 (vector 0) (vector 0) (list->vector (map (lambda (p) (vector (sel p))) pairs)) (list->vector (map (lambda (p) (vector (sel p))) pairs)) 0))
  (define-values (d1 hw1 m1 lo1 hi1) (paired-interval (mk 1 car '((#t . #f))) (mk 1 cdr '((#t . #f))) 0))
  (check-equal? d1 1.0) (check-equal? m1 'unavailable) (check-false hw1)
  (define same (for/list ([i 40]) '(#f . #f)))
  (define-values (d2 hw2 m2 lo2 hi2) (paired-interval (mk 40 car same) (mk 40 cdr same) 0))
  (check-equal? d2 0.0) (check-equal? m2 'adjusted) (check-true (> hw2 0.0)))

;; ---- 4. "at end of turn n" and "ever reached by turn n" are different measures -----------------
(test-case "finding 4: a starting Dreepy that later evolves stays ever-reached while end-of-turn occupancy falls"
  (define out (out-of
    (string-append
     "draft(dd).\nadd(dd, 1, dreepy).\nadd(dd, 4, drakloak).\nadd(dd, 55, psychic_energy).\nfinalize(dd).\n"
     "simulate(dd, dragapult_by_three, in_play(dreepy), dragapult_recon_unused, 4000, 3).\n")))
  (has #rx"at end of turn 1: 100.0%" out)
  (has #rx"ever reached by turn 1: 100.0%" out)
  (has #rx"ever reached by turn 2: 100.0%" out)
  (has #rx"ever reached by turn 3: 100.0%" out)
  (define (rate rx) (string->number (cadr (regexp-match rx out))))
  (check-true (< (rate #rx"at end of turn 2: ([0-9.]+)%") 100.0))
  (check-true (< (rate #rx"at end of turn 3: ([0-9.]+)%") (rate #rx"at end of turn 1: ([0-9.]+)%")))
  (has #rx"`ever reached by turn n` = it held at some moment up to then" out))

(define sess (make-session))
(define (compile inst) (est-compile (session-eng sess) (car (parse-query (string-append inst ".")))))
(define (norm s) (norm-cond (car (parse-query (string-append s ".")))))
(define serial 0)
(define (inst name) (set! serial (add1 serial)) (ci name serial name))
(define prizes6 '(crushing_hammer crushing_hammer crushing_hammer crushing_hammer fire_energy fire_energy))
(define (fill n) (for/list ([i n]) 'night_stretcher))

(test-case "finding 4: an event that becomes true and false within one turn is remembered by ever-reached"
  ;; turn 1 draws a filler, turn 2 draws Drakloak, which the pilot evolves onto Dreepy the same turn
  (define o (map inst (append '(dreepy judge judge judge crispin crispin crispin) prizes6
                              '(night_stretcher drakloak) (fill 30))))
  (define-values (end ever g) (run-trial/ever o (compile "dragapult_recon_unused") (norm "in_hand(drakloak)") 'second 2 #:order o))
  (check-equal? end #(#f #f))                  ; Drakloak is not in hand when either turn ends
  (check-equal? ever #(#f #t))                 ; but it was in hand at the turn-2 draw
  (define-values (end2 ever2 g2) (run-trial/ever o (compile "dragapult_recon_unused") (norm "in_play(dreepy)") 'second 3 #:order o))
  (check-equal? end2 #(#t #f #f))              ; Dreepy evolves on turn 2
  (check-equal? ever2 #(#t #t #t)))
