#lang racket/base
;; Milestone E: deck discovery over a finite, reproducible space.
(require rackunit racket/list racket/port racket/string "../src/repl.rkt")
(define (out-of input)
  (define sess (make-session))
  (with-output-to-string
    (lambda () (parameterize ([current-input-port (open-input-string input)]) (run-repl #:session sess)))))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))

(define core "core(dreepy,4),core(drakloak,4),core(dragapult_ex,3),core(munkidori,2),core(budew,2),core(dunsparce,1),core(dudunsparce,1),core(meowth_ex,1),core(fezandipiti_ex,1),core(crispin,2),core(rosas_encouragement,1),core(judge,1),core(poke_pad,4),core(buddy_buddy_poffin,4),core(crushing_hammer,4),core(ultra_ball,3),core(night_stretcher,3),core(unfair_stamp,1),core(risky_ruins,2),core(fire_energy,3),core(psychic_energy,3)")

(test-case "discovery ranks distinct legal lists, shows substitutions, and says what the ranking is"
  (define out (out-of (string-append
    "copy(riley, base).\nfinalize(base).\n"   ; a draft copy of a final deck is not final until finalized
    "discover(d, " core ", candidate(lillies_determination, 3, 4), candidate(bosss_orders, 3, 4), fill(darkness_energy), objective(prob(raw_seven, in_hand(bosss_orders))), baseline(riley), top(3)).\n")))
  (has #rx"best among the 4 evaluated legal candidates for this objective" out)
  (has #rx"says nothing about matchups or tournament win rate" out)
  ;; Boss access: 4 Boss beats 3 Boss; the best list is a 4-Boss list
  (has #rx"#1  38962/97527  \\(39.949963%\\)   .*\\+1 Boss's Orders" out)
  (has #rx"Decks registered as d_1 .. d_3" out))

(test-case "ranked decks are ordinary decks: query them and re-use the names"
  (define out (out-of (string-append
    "discover(d, " core ", candidate(lillies_determination, 3, 4), candidate(bosss_orders, 3, 4), fill(darkness_energy), objective(prob(raw_seven, in_hand(bosss_orders))), top(2)).\n"
    "legal(d_1), in_deck(d_1, bosss_orders, N).\n"
    "discover(d, " core ", candidate(bosss_orders, 3, 4), fill(darkness_energy), objective(prob(raw_seven, in_hand(judge)))).\n")))
  (has #rx"legal\\(d_1\\), in_deck\\(d_1, bosss_orders, N\\)\\.\nN = 4\\." out)
  (has #rx"error: name d_1 is already bound" out))

(test-case "discovery is reproducible and rejects over-large or malformed spaces"
  (define q (string-append "discover(d, " core ", candidate(lillies_determination, 2, 4), candidate(bosss_orders, 2, 4), fill(darkness_energy), objective(prob(raw_seven, in_hand(judge))), top(9)).\n"))
  (check-equal? (out-of q) (out-of q))
  (has #rx"error: discover: 78125 candidate assignments exceed the evaluation limit"
       (out-of (string-append "discover(x, core(dreepy,4), candidate(judge,0,4), candidate(crispin,0,4), candidate(ultra_ball,0,4), candidate(night_stretcher,0,4), candidate(poke_pad,0,4), candidate(crushing_hammer,0,4), candidate(bosss_orders,0,4), fill(fire_energy), objective(prob(raw_seven, in_hand(judge)))).\n")))
  (has #rx"error: discover needs fill" (out-of "discover(x, core(dreepy,4), objective(prob(raw_seven, in_hand(judge)))).\n"))
  (has #rx"error: discover: a card may appear only once" (out-of "discover(x, core(dreepy,4), candidate(dreepy,0,2), fill(fire_energy), objective(prob(raw_seven, in_hand(judge)))).\n")))

(test-case "opening objective: route deltas against a baseline, best among evaluated candidates"
  (define out (out-of (string-append
    "copy(riley, tl).\nremove(tl, 1, lillies_determination).\nadd(tl, 1, bosss_orders).\nfinalize(tl).\n"
    "discover(o, " core ", core(bosss_orders, 3), candidate(lillies_determination, 3, 4), fill(darkness_energy), objective(opening(on_the_draw, in_play(budew), reach_basic(budew))), baseline(tl), top(2)).\n")))
  (has #rx"#1  5013141250677738267/7011895935754814104  \\(71.494804%\\)" out)
  (has #rx"post_lillie/poffin +6.130991% vs 4.891435%" out)
  (has #rx"pre_lillie/poffin +29.584189% vs 29.584189%  \\(\\+0.0 pp\\)" out))
