#lang racket/base
;; Milestone C: the exact opening-turn engine.
(require rackunit racket/list racket/port racket/string
         "../src/errors.rkt" "../src/catalog.rkt" "../src/deck.rkt" "../src/parse.rkt"
         "../src/prob.rkt" "../src/repl.rkt" "../src/engine.rkt" "../src/engine-goals.rkt"
         "oracle.rkt")

(define (c n k) (if (or (< k 0) (> k n)) 0 (/ (for/product ([i k]) (- n i)) (for/product ([i k]) (add1 i)))))
(define (session-output input #:session [sess (make-session)])
  (with-output-to-string
    (lambda ()
      (parameterize ([current-input-port (open-input-string input)])
        (run-repl #:session sess)))))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define (term s) (car (parse-query (string-append s "."))))

(define sess (make-session))
(void (session-output (string-append
  "copy(riley, three_lillie).\nremove(three_lillie, 1, lillies_determination).\n"
  "add(three_lillie, 1, bosss_orders).\nfinalize(three_lillie).\n") #:session sess))

(define (final-deck name) (let ([d (hash-ref (session-env sess) name)]) d))
(define (exact deck sc event inst #:rules [rl default-rules])
  (define-values (res cp sce) (est-run-exact (session-eng sess) deck sc (term event) (term inst) #:rules rl))
  res)

;; ---- golden results (exact fractions, then percentages) -----------------------
(test-case "Experiment A: Poffin + Lillie, Riley vs three-Lillie, exact fractions"
  (define riley (final-deck 'riley)) (define var (final-deck 'three_lillie))
  (check-equal? (xres-prob (exact riley 'on_the_play "in_play(budew)" "reach_basic(budew)")) 356232716413/586248018928)
  (check-equal? (xres-prob (exact var 'on_the_play "in_play(budew)" "reach_basic(budew)")) 356232716413/586248018928)
  (check-equal? (xres-prob (exact riley 'on_the_draw "in_play(budew)" "reach_basic(budew)")) 5013141250677738267/7011895935754814104)
  (check-equal? (xres-prob (exact var 'on_the_draw "in_play(budew)" "reach_basic(budew)")) 176764633951315434041/254978034027447785600))

(test-case "Experiment B: Poffin + Lillie + Pad, exact fractions"
  (check-equal? (xres-prob (exact (final-deck 'riley) 'on_the_draw_pad "in_play(budew)" "reach_basic_with_pad(budew)"))
                352485941827275907019/406572117283262330400)
  (check-equal? (xres-prob (exact (final-deck 'three_lillie) 'on_the_draw_pad "in_play(budew)" "reach_basic_with_pad(budew)"))
                25024752777301568861/29411599973682806880))

(define (pct q) (format-percent q))
(test-case "golden percentages through the public REPL"
  (define out (session-output
    (string-append
     "prob(riley, kept_seven, in_hand(budew), K).\n"
     "prob(three_lillie, kept_seven, in_hand(budew), K).\n"
     "prob(riley, on_the_play, in_play(budew), reach_basic(budew), P).\n"
     "prob(three_lillie, on_the_play, in_play(budew), reach_basic(budew), P).\n"
     "prob(riley, on_the_draw, in_play(budew), reach_basic(budew), P).\n"
     "prob(three_lillie, on_the_draw, in_play(budew), reach_basic(budew), P).\n"
     "prob(riley, on_the_draw_pad, in_play(budew), reach_basic_with_pad(budew), P).\n"
     "prob(three_lillie, on_the_draw_pad, in_play(budew), reach_basic_with_pad(budew), P).\n")
    #:session sess))
  (for ([p '("28.481861%" "60.764848%" "71.494804%" "69.325436%" "86.697028%" "85.084636%")])
    (has (regexp-quote p) out))
  (check-equal? (length (regexp-match* #rx"28.481861%" out)) 2)
  (check-equal? (length (regexp-match* #rx"60.764848%" out)) 2))

(test-case "disjoint first-success routes sum to the total and isolate the effect of the fourth Lillie"
  (define r (exact (final-deck 'riley) 'on_the_draw "in_play(budew)" "reach_basic(budew)"))
  (define routes (xres-routes r))
  (check-equal? (apply + (map cdr routes)) (xres-prob r))
  (check-equal? (map car routes)
                '("setup/active" "pre_lillie/bench" "pre_lillie/poffin" "post_lillie/bench" "post_lillie/poffin"))
  (check-equal? (map (lambda (x) (pct (cdr x))) routes)
                '("28.481861%" "2.698798%" "29.584189%" "4.598965%" "6.130991%"))
  (define v (exact (final-deck 'three_lillie) 'on_the_draw "in_play(budew)" "reach_basic(budew)"))
  (check-equal? (map (lambda (x) (pct (cdr x))) (xres-routes v))
                '("28.481861%" "2.698798%" "29.584189%" "3.669153%" "4.891435%"))
  ;; the fourth Lillie only changes the two post-Lillie routes
  (check-equal? (take (xres-routes r) 3) (take (xres-routes v) 3)))

(test-case "same operators, Dreepy as the target (no evaluator edit)"
  (define out (session-output
    (string-append "prob(riley, kept_seven, in_hand(dreepy), K).\n"
                   "prob(riley, on_the_draw_pad, in_play(dreepy), reach_basic_with_pad(dreepy), P).\n"
                   "prob(riley, raw_seven, in_hand(dreepy), R).\n") #:session sess))
  (has #rx"R = 38962/97527  \\(39.949963%\\)" out)
  (has #rx"K = 292215/568762  \\(51.377378%\\)" out)
  (has #rx"P = [0-9]+/[0-9]+  \\(92.547369%\\)" out))

;; ---- independent counting argument for the full-size benchmark -------------------
;; Group the first seven and the turn draw as an unordered eight.
(define (counting-going-second L #:seat [seat 'second])
  (define R (- 60 2 4 L 9))
  (define keep (- 1 (/ (c 49 7) (c 60 7))))
  (define fail-both-prized (/ (c 50 4) (c 52 6)))
  (define (rescue)
    ;; neither Budew nor Poffin seen, Lillie seen: prizes split over the 52 unseen cards
    (for*/sum ([b (in-range 0 3)] [pp (in-range 0 5)])
      (define w (/ (* (c 2 b) (c 4 pp) (c 46 (- 6 b pp))) (c 52 6)))
      (if (= b 2) 0
          (* w (- 1 (/ (c (- 52 (+ (- 2 b) (- 4 pp))) 8) (c 52 8)))))))
  (define resc (rescue))
  (/ (for*/sum ([b8 (in-range 0 3)] [p8 (in-range 0 5)] [l8 (in-range 0 (add1 (min L 8)))] [o8 (in-range 0 10)]
                #:when (<= (+ b8 p8 l8 o8) 8))
       (define rest (- 8 b8 p8 l8 o8))
       (define basics (+ b8 o8))
       (define factor (cond [(= basics 0) 0] [(= basics 1) 7/8] [else 1]))
       (define w (/ (* (c 2 b8) (c 4 p8) (c L l8) (c 9 o8) (c R rest)) (c 60 8)))
       (define succ
         (cond [(>= b8 1) 1]
               [(>= p8 1) (- 1 fail-both-prized)]
               [(and (eq? seat 'second) (>= l8 1)) resc]
               [else 0]))
       (* w factor succ))
     keep))

(test-case "engine agrees with the independent counting derivation (full 60-card decks)"
  (check-equal? (counting-going-second 4) 5013141250677738267/7011895935754814104)
  (check-equal? (counting-going-second 3) 176764633951315434041/254978034027447785600)
  (check-equal? (counting-going-second 4 #:seat 'first) 356232716413/586248018928)
  (check-equal? (xres-prob (exact (final-deck 'riley) 'on_the_draw "in_play(budew)" "reach_basic(budew)"))
                (counting-going-second 4)))

(test-case "class merging is safe: forcing every Basic name into its own class changes nothing"
  (define ev "and(in_play(budew), or(true, in_play(dreepy), in_play(dunsparce), in_play(munkidori), in_play(meowth_ex), in_play(fezandipiti_ex)))")
  (define merged (exact (final-deck 'riley) 'on_the_draw "in_play(budew)" "reach_basic(budew)"))
  (define split (exact (final-deck 'riley) 'on_the_draw ev "reach_basic(budew)"))
  (check-true (> (xres-classes split) (xres-classes merged)))
  (check-equal? (xres-prob split) (xres-prob merged)))

(test-case "early exit on a monotone goal equals evaluating the end state"
  (define a (exact (final-deck 'riley) 'on_the_draw "in_play(budew)" "reach_basic(budew)"))
  (define b (exact (final-deck 'riley) 'on_the_draw "not(not(in_play(budew)))" "reach_basic(budew)"))
  (check-true (xres-early-exit? a)) (check-false (xres-early-exit? b))
  (check-equal? (xres-prob a) (xres-prob b)))

;; ---- labeled-card oracle on tiny decks --------------------------------------------
(define role-names
  (hash 'basic '(dunsparce munkidori meowth_ex) 'other '(judge crispin night_stretcher ultra_ball)
        'poffin '(buddy_buddy_poffin) 'pad '(poke_pad) 'lillie '(lillies_determination)))
(define (toy-roles spec) (append-map (lambda (e) (for/list ([i (cdr e)]) (car e))) spec))
(define (toy-deck spec target)
  (define counter (make-hasheq))
  (define rows
    (for/fold ([h (hasheq)]) ([r (in-list (toy-roles spec))])
      (define name (if (eq? r 'target) target
                       (let ([names (hash-ref role-names r)]
                             [k (hash-ref counter r 0)])
                         (hash-set! counter r (add1 k))
                         (list-ref names (modulo k (length names))))))
      (hash-update h name add1 0)))
  (deck 'toy 'draft rows))
(define (toy-rules h p ld [bmax 5]) (rules h p (lambda (_) ld) bmax))

(define toy-specs
  (list '((target . 2) (basic . 2) (poffin . 2) (lillie . 1) (other . 2))
        '((target . 1) (basic . 3) (poffin . 1) (pad . 1) (lillie . 2) (other . 1))
        '((target . 3) (basic . 1) (poffin . 1) (lillie . 1) (other . 3))
        '((target . 1) (basic . 2) (poffin . 2) (pad . 2) (lillie . 1) (other . 1))
        '((target . 2) (basic . 1) (pad . 2) (lillie . 2) (other . 2))))

(test-case "engine equals the labeled-card oracle on tiny decks (both seats, with and without Pad)"
  (for* ([spec toy-specs] [seat '(second first)] [pad? '(#f #t)] [target '(budew dreepy)])
    (define roles (toy-roles spec))
    (define want (oracle-prob roles #:hand 3 #:prizes 2 #:lillie-draw 3 #:seat seat #:pad? pad?))
    (define sc (if pad? (if (eq? seat 'second) 'on_the_draw_pad 'on_the_play_pad)
                   (if (eq? seat 'second) 'on_the_draw 'on_the_play)))
    (define pilot (format "~a(~a)" (if pad? "reach_basic_with_pad" "reach_basic") target))
    (define got (xres-prob (exact (toy-deck spec target) sc (format "in_play(~a)" target) pilot
                                  #:rules (toy-rules 3 2 3))))
    (check-equal? got want (format "spec ~a seat ~a pad ~a target ~a" spec seat pad? target))))

(test-case "tiny deck with a small Bench limit"
  (define spec '((target . 3) (basic . 1) (poffin . 2) (other . 2)))
  (for ([bmax '(1 2)])
    (define want (oracle-prob (toy-roles spec) #:hand 3 #:prizes 2 #:lillie-draw 3 #:seat 'first #:bench-max bmax))
    (define got (xres-prob (exact (toy-deck spec 'budew) 'on_the_play "in_play(budew)" "reach_basic(budew)"
                                  #:rules (toy-rules 3 2 3 bmax))))
    (check-equal? got want)))

;; ---- hand zone: Poffin benches, Pad adds to hand ---------------------------------
(void (session-output
  (string-append
   "pilot(poffin_only(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, try(poffin(prefer(T), limit(1))))).\n"
   "pilot(pad_only(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, try(pad(prefer(T))))).\n")
  #:session sess))

(test-case "hand-zone event separates Poffin (to the Bench) from Pad (to the hand)"
  (define spec '((target . 2) (basic . 2) (poffin . 1) (pad . 1) (other . 3)))
  (define roles (toy-roles spec))
  (define d (toy-deck spec 'budew))
  (define want-poffin (oracle-search-only roles #:hand 3 #:prizes 2 #:item 'poffin))
  (define want-pad (oracle-search-only roles #:hand 3 #:prizes 2 #:item 'pad))
  (define got-poffin (xres-prob (exact d 'on_the_draw "in_hand(budew)" "poffin_only(budew)" #:rules (toy-rules 3 2 3))))
  (define got-pad (xres-prob (exact d 'on_the_draw_pad "in_hand(budew)" "pad_only(budew)" #:rules (toy-rules 3 2 3))))
  (check-equal? got-poffin want-poffin)
  (check-equal? got-pad want-pad)
  (check-true (> got-pad got-poffin))
  ;; ...while both put the same goal "in play" only through different zones
  (define inplay-poffin (xres-prob (exact d 'on_the_draw "in_play(budew)" "poffin_only(budew)" #:rules (toy-rules 3 2 3))))
  (define inplay-pad (xres-prob (exact d 'on_the_draw_pad "in_play(budew)" "pad_only(budew)" #:rules (toy-rules 3 2 3))))
  (check-true (> inplay-poffin inplay-pad)))

;; ---- hidden information, enabled actions, boundedness -----------------------------
(test-case "pilots may read only observed information; disabled and unknown actions are rejected"
  (define out (session-output
    (string-append
     "pilot(peek(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, unless(in_deck(T), try(lillie)))).\n"
     "pilot(sneaky(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, unless(in_prizes(T), try(lillie)))).\n"
     "pilot(uses_pad(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, try(pad(prefer(T))))).\n"
     "prob(riley, on_the_draw, in_play(budew), uses_pad(budew), P).\n"
     "pilot(bogus(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, try(teleport(T)))).\n"
     "prob(riley, on_the_draw, in_play(budew), bogus(budew), P).\n"
     "procedure(loop(T), try(lillie), loop(T)).\n"
     "pilot(forever(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, loop(T))).\n"
     "prob(riley, on_the_draw, in_hand(deck_top(budew)), reach_basic(budew), P).\n"
     "prob(riley, on_the_draw, in_prizes(budew), reach_basic(budew), P).\n"
     "scenario(later, seat(second), through(own_turn(2)), effects(lillie)).\n"
     "prob(riley, later, in_play(budew), reach_basic(budew), P).\n"
     "scenario(bare, seat(second), through(turn(3)), effects(lillie)).\n")
    #:session sess))
  (has #rx"error: hidden-information reference `in_deck\\(T\\)`" out)
  (has #rx"error: hidden-information reference `in_prizes\\(T\\)`" out)
  (has #rx"error: pilot uses_pad uses action `pad`, which scenario on_the_draw does not enable" out)
  (has #rx"error: unknown action `teleport`" out)
  (has #rx"error: procedure loop calls itself" out)
  (has #rx"error: hidden-information reference `in_prizes\\(budew\\)`" out)
  (has #rx"error: the exact engine supports through\\(own_turn\\(1\\)\\)" out)
  (has #rx"error: scenario bare: through\\(own_turn\\(N\\)\\) with N >= 1; a bare turn number is ambiguous" out))

(test-case "a player can reorder the search Items in source and get a different, exact answer"
  (define out (session-output
    (string-append
     "procedure(pad_first(T), unless(in_play(T), try(bench_from_hand(T))), unless(in_play(T), try(pad(prefer(T)))), unless(in_play(T), try(bench_from_hand(T))), unless(in_play(T), try(poffin(prefer(T), limit(1))))).\n"
     "pilot(pad_then_poffin(T), setup(active(prefer(T), otherwise(first_basic)), bench(none)), turn(1, pad_first(T), unless(in_play(T), try(lillie), pad_first(T)))).\n"
     "prob(riley, on_the_draw_pad, in_play(budew), pad_then_poffin(budew), P).\n"
     "prob(riley, on_the_draw_pad, in_play(budew), reach_basic_with_pad(budew), Q).\n")
    #:session sess))
  (has #rx"Q = 352485941827275907019/406572117283262330400" out)
  (has #rx"P = [0-9]+/[0-9]+" out))

(test-case "report prints seat, horizon, pilot, enabled and excluded effects"
  (define out (session-output "report(riley, on_the_draw, in_play(budew), reach_basic(budew)).\n" #:session sess))
  (has #rx"going second \\(on the draw\\)" out)
  (has #rx"by the end of own turn 1" out)
  (has #rx"enabled actions: bench_from_hand, poffin, lillie" out)
  (has #rx"effects that could matter: .*Ultra Ball x3" out)
  (has #rx"Poké Pad x4" out)
  (has #rx"setup/active +28.481861%" out)
  (has #rx"post_lillie/poffin +6.130991%" out))
