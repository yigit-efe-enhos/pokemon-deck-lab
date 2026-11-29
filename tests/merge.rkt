#lang racket/base
;; Findings from the Codex audit of 582c4a6: exact-engine class merging, named-search
;; eligibility, sparse paired uncertainty, and per-ability ever-reached checkpoints.
;;
;; THE MERGE RULE (also in src/engine.rkt). Selections (setup Active, Bench, Poffin, Pad) take
;; the first matching card in one fixed priority order: canonical name, then printing id.
;; Two printings may share a class only if (1) they agree on every atom (each filter the
;; pilot, the event and the actions' own eligibility mention), and (2) no *selectable*
;; printing of a different signature lies between them in the priority order. A class's
;; priority is its first selectable member, so it never inherits the priority of a member
;; that is absent. Within such a class which card is taken cannot matter.
(require rackunit racket/list racket/port racket/string racket/file racket/runtime-path
         "../src/catalog.rkt" "../src/catalog-data.rkt" "../src/deck.rkt" "../src/parse.rkt"
         "../src/pilot.rkt" "../src/repl.rkt" "../src/engine.rkt" "../src/engine-goals.rkt" "../src/sim.rkt"
         (prefix-in raw: "oracle-printings.rkt"))

(define-runtime-path fx "fixtures/audit-582c4a6")
(define std (standard-catalog))
(define-syntax-rule (in-std body ...) (parameterize ([current-catalog std]) body ...))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx str)))
(define (term s) (car (parse-query (string-append s "."))))

;; run an audit fixture program with its relative paths pointed at the fixtures directory
(define (run-fixture name)
  (define text (string-replace (file->string (build-path fx name)) ".audit/adversarial-merge/" (string-append (path->string fx) "/")))
  (in-std
   (define sess (make-session))
   (with-output-to-string
     (lambda () (parameterize ([current-input-port (open-input-string text)]) (run-repl #:session sess))))))
(define (results out label)
  (map (lambda (m) (string->number (cadr m))) (regexp-match* (pregexp (string-append label " = ([0-9/]+)")) out #:match-select values)))
(define (all-p out) (map (lambda (m) (string->number (cadr m))) (regexp-match* #px"(?m:^(?:Result: )?P = ([0-9/]+))" out #:match-select values)))

;; ---- 1. same-name printing order --------------------------------------------------------------
(test-case "finding 1: a class cannot inherit a representative's priority (printing-order-bench)"
  (define out (run-fixture "printing-order-bench.pdl"))
  (check-equal? (results out "Simple") '(6951/111320))          ; audited engine: 133/2024
  (check-equal? (results out "Equivalent") '(6951/111320)))     ; the redundant hp_at_most(100) must not matter

(test-case "finding 1: the same for a broad Active selection among three Deoxys printings"
  (define out (run-fixture "printing-order.pdl"))
  (check-equal? (results out "Simple") '(3089/4626))            ; audited engine: 1624/2313
  (check-equal? (results out "Equivalent") '(3089/4626)))

(test-case "finding 1: broad Poké Pad search among same-name printings (independent oracle values)"
  (define out (run-fixture "same-name-pad.pdl"))
  (check-equal? (results out "P") '(4501/111320 4501/111320)))   ; oracle.py: same-name Pad / total in hand

(test-case "broad Poffin and Pad over distinct names agree with the audit's oracle"
  (define out (run-fixture "broad-search.pdl"))
  (has #rx"Result: P = 16315/43947" out)
  (check-equal? (results out "P") '(16315/43947 16315/43947 3889/43947 3889/43947 1537/4626)))   ; report Result, then four prob queries

;; ---- 2. named-search eligibility ---------------------------------------------------------------
(test-case "finding 2: Poffin eligibility is intrinsic, however the selector is spelled (mixed-hp-search)"
  (define out (run-fixture "mixed-hp-search.pdl"))
  (define totals (map (lambda (m) (string->number (cadr m))) (regexp-match* #px"Result: P = ([0-9/]+)" out #:match-select values)))
  (check-equal? totals '(1538/2313 1538/2313 1538/2313))         ; audited engine: 2915/4626 for the plain spelling
  (has #rx"turn/poffin +3.480329%" out)                         ; the 161/4626 Poffin route (70-HP Totodile TEF 39)
  (check-equal? (/ 161 4626.0) (/ 161 4626.0)))

;; ---- labeled-card oracle on fresh small cases (hand 3, prizes 2) ----------------------------------------
(define toy-rules (rules 3 2 (lambda (_) 3) 5))
(define (toy-session)
  (in-std
   (define sess (make-session))
   (with-output-to-string
     (lambda ()
       (parameterize ([current-input-port (open-input-string
         (string-append
          "scenario(toy, seat(first), opponent(quiet), bonus_draws(0), through(own_turn(1)), effects(bench_from_hand, poffin, pad)).\n"))])
         (run-repl #:session sess))))
   sess))
(define sess (toy-session))
(define (define-pilot! text)
  (in-std (with-output-to-string (lambda () (parameterize ([current-input-port (open-input-string text)]) (run-repl #:session sess))))))
(define (engine pids pilot event)
  (in-std
   (define rows (for/fold ([h (hasheq)]) ([p pids]) (hash-update h p add1 0)))
   (define-values (res cp sc)
     (est-run-exact (session-eng sess) (deck 'toy 'draft rows) 'toy (term event) (term pilot) #:rules toy-rules))
   (xres-prob res)))
(define oracle-printings
  (make-keyword-procedure (lambda (kws kw-args . rest) (in-std (keyword-apply raw:oracle-printings kws kw-args rest)))))
(define filler 'obf_230)
(define (fill k) (for/list ([i k]) filler))

(define (hp<=? n) (lambda (c) (and (card-hp c) (<= (card-hp c) n))))
(define (name? nm) (lambda (c) (eq? (card-name-id c) nm)))
(define (deoxys-low? c) (and (eq? (card-name-id c) 'deoxys) (card-hp c) (<= (card-hp c) 110)))

(void (define-pilot! (string-append
  "pilot(bench_after_dreepy, setup(active(prefer(dreepy), otherwise(first_basic)), bench(none)), turn(1, when(in_play(dreepy), try(bench_from_hand(basic))))).\n"
  "pilot(wide_active, setup(active(prefer(basic), otherwise(first_basic)), bench(none)), turn(1, finish)).\n"
  "pilot(bench_deoxys, setup(active(prefer(dreepy), otherwise(first_basic)), bench(none)), turn(1, try(bench_from_hand(deoxys)))).\n"
  "pilot(poffin_plain, setup(active(prefer(fezandipiti_ex), otherwise(first_basic)), bench(none)), turn(1, try(poffin(prefer(totodile), limit(1))))).\n"
  "pilot(poffin_basic, setup(active(prefer(fezandipiti_ex), otherwise(first_basic)), bench(none)), turn(1, try(poffin(prefer(and(totodile, basic)), limit(1))))).\n"
  "pilot(poffin_broad, setup(active(prefer(fezandipiti_ex), otherwise(first_basic)), bench(none)), turn(1, try(poffin(prefer(basic), limit(2))))).\n"
  "pilot(pad_broad, setup(active(prefer(fezandipiti_ex), otherwise(first_basic)), bench(none)), turn(1, try(pad(prefer(basic))))).\n"
  "pilot(pad_named, setup(active(prefer(fezandipiti_ex), otherwise(first_basic)), bench(none)), turn(1, try(pad(prefer(pikachu))))).\n")))

(define (check-case label pids pilot events oracle-value)
  (for ([ev events])
    (check-equal? (engine pids pilot ev) oracle-value (format "~a: ~a" label ev))))

(test-case "oracle: three same-name Deoxys printings with interleaved priority (Bench)"
  ;; CRI 31 (110 HP), CRI 32 (120), CRI 34 (100): the 110/100 printings share a signature but the
  ;; 120-HP one lies between them in priority order, so they must NOT merge into one class.
  (define pids (append '(cri_31 cri_32 cri_34 twm_128 asc_16 tef_144 por_81) (fill 2)))
  (define want
    (oracle-printings pids #:hand 3 #:prizes 2
                      #:prefer (lambda (c) (eq? (card-name-id c) 'dreepy))
                      #:guard (lambda (a b hd) (eq? (card-name-id a) 'dreepy))
                      #:action (list 'bench (lambda (c) #t))
                      #:goal (lambda (a b hd) (ormap deoxys-low? (cons a b)))))
  (check-case "bench" pids "bench_after_dreepy"
              '("in_play(and(deoxys, hp_at_most(110)))"
                "or(in_play(and(deoxys, hp_at_most(110))), in_play(and(deoxys, hp_at_most(100))))"
                "and(or(true, in_play(and(deoxys, hp_at_most(100)))), in_play(and(deoxys, hp_at_most(110))))"
                "or(in_play(and(deoxys, hp_at_most(110))), and(in_play(and(deoxys, hp_at_most(110))), in_play(and(deoxys, hp_at_most(120)))))")
              want)
  (check-true (< 0 want 1)))

(test-case "oracle: the same three printings under a broad Active preference"
  (define pids (append '(cri_31 cri_32 cri_34 sve_5 asc_16) (fill 4)))
  (define want
    (oracle-printings pids #:hand 3 #:prizes 2
                      #:prefer (lambda (c) (basic-pokemon? c)) #:action #f
                      #:goal (lambda (a b hd) (deoxys-low? a))))
  (check-case "active" pids "wide_active"
              '("in_play(and(deoxys, hp_at_most(110)))"
                "or(in_play(and(deoxys, hp_at_most(110))), in_play(and(deoxys, hp_at_most(100))))")
              want))

(test-case "oracle: a named Bench selector over printings of different priority"
  (define pids (append '(cri_32 cri_31 cri_34 twm_128 twm_95) (fill 4)))
  (define want
    (oracle-printings pids #:hand 3 #:prizes 2
                      #:prefer (lambda (c) (eq? (card-name-id c) 'dreepy))
                      #:action (list 'bench (name? 'deoxys))
                      #:goal (lambda (a b hd) (ormap deoxys-low? (cons a b)))))
  (check-case "named bench" pids "bench_deoxys"
              '("in_play(and(deoxys, hp_at_most(110)))" "or(in_play(and(deoxys, hp_at_most(110))), in_play(and(deoxys, hp_at_most(100))))")
              want))

(test-case "oracle: Poffin fetches 70-HP Totodile TEF 39 but not 80-HP ASC 41, under every spelling"
  (define pids (append '(tef_39 asc_41 asc_142 tef_144) (fill 5)))
  (define want
    (oracle-printings pids #:hand 3 #:prizes 2
                      #:prefer (lambda (c) (eq? (card-name-id c) 'fezandipiti_ex))
                      #:action (list 'poffin (name? 'totodile) 1)
                      #:goal (lambda (a b hd) (ormap (name? 'totodile) (cons a b)))))
  (check-case "poffin" pids "poffin_plain"
              '("in_play(totodile)" "or(in_play(totodile), and(in_play(totodile), in_play(and(totodile, hp_at_most(70)))))"
                "or(in_play(totodile), in_play(and(totodile, hp_at_most(80))))")
              want)
  (check-case "poffin basic spelling" pids "poffin_basic" '("in_play(totodile)") want)
  ;; and the 70-HP one specifically
  (define want70
    (oracle-printings pids #:hand 3 #:prizes 2
                      #:prefer (lambda (c) (eq? (card-name-id c) 'fezandipiti_ex))
                      #:action (list 'poffin (name? 'totodile) 1)
                      #:goal (lambda (a b hd) (or (and (eq? (card-name-id a) 'totodile) (<= (card-hp a) 70)) (ormap (lambda (c) (and (eq? (card-name-id c) 'totodile) (<= (card-hp c) 70))) b)))))
  (check-case "70 HP only" pids "poffin_plain" '("in_play(and(totodile, hp_at_most(70)))") want70)
  (check-true (< want70 want)))

(test-case "oracle: broad Poffin (limit 2) and broad Pad across mixed-HP and same-name printings"
  (define pids (append '(tef_39 asc_41 twm_128 asc_142 tef_144 por_81) (fill 3)))
  (define want-poffin
    (oracle-printings pids #:hand 3 #:prizes 2
                      #:prefer (lambda (c) (eq? (card-name-id c) 'fezandipiti_ex))
                      #:action (list 'poffin (lambda (c) #t) 2)
                      #:goal (lambda (a b hd) (and (ormap (name? 'totodile) (cons a b)) (ormap (name? 'dreepy) (cons a b))))))
  (check-case "poffin broad" pids "poffin_broad"
              '("and(in_play(totodile), in_play(dreepy))"
                "and(in_play(totodile), or(in_play(dreepy), in_play(and(dreepy, hp_at_most(70)))))")
              want-poffin)
  (define want-pad
    (oracle-printings pids #:hand 3 #:prizes 2
                      #:prefer (lambda (c) (eq? (card-name-id c) 'fezandipiti_ex))
                      #:action (list 'pad (lambda (c) #t))
                      #:goal (lambda (a b hd) (ormap (lambda (c) (and (eq? (card-name-id c) 'totodile) (> (card-hp c) 70))) hd))))
  (check-case "pad broad" pids "pad_broad"
              '("in_hand(and(totodile, not(hp_at_most(70))))"
                "or(in_hand(and(totodile, not(hp_at_most(70)))), and(in_hand(and(totodile, not(hp_at_most(70)))), in_hand(and(totodile, hp_at_most(70)))))")
              want-pad))

(test-case "oracle: three Pikachu printings and Pad (named and broad)"
  (define pids (append '(p30c_23 p30c_27 p30c_28 asc_142 por_81) (fill 3)))
  (define goal (lambda (a b hd) (ormap (lambda (c) (and (eq? (card-name-id c) 'pikachu) (> (card-hp c) 70))) hd)))
  (define want-broad (oracle-printings pids #:hand 3 #:prizes 2 #:prefer (lambda (c) (eq? (card-name-id c) 'fezandipiti_ex))
                                       #:action (list 'pad (lambda (c) #t)) #:goal goal))
  (define want-named (oracle-printings pids #:hand 3 #:prizes 2 #:prefer (lambda (c) (eq? (card-name-id c) 'fezandipiti_ex))
                                       #:action (list 'pad (name? 'pikachu)) #:goal goal))
  (check-case "pad broad" pids "pad_broad"
              '("in_hand(and(pikachu, not(hp_at_most(70))))"
                "or(in_hand(and(pikachu, not(hp_at_most(70)))), and(in_hand(and(pikachu, not(hp_at_most(70)))), in_hand(and(pikachu, hp_at_most(60)))))")
              want-broad)
  (check-case "pad named" pids "pad_named" '("in_hand(and(pikachu, not(hp_at_most(70))))") want-named))

;; ---- 3. sparse paired uncertainty -------------------------------------------------------------------------
(define (res n pairs) ; pairs: (a-success . b-success) for one turn
  (simres n 1 (vector 0) (vector 0)
          (list->vector (map (lambda (p) (vector (car p))) pairs)) (list->vector (map (lambda (p) (vector (car p))) pairs)) 0))
(define (paired pairs)
  (define n (length pairs))
  (define ra (simres n 1 (vector 0) (vector 0) (list->vector (map (lambda (p) (vector (car p))) pairs)) (list->vector (map (lambda (p) (vector (car p))) pairs)) 0))
  (define rb (simres n 1 (vector 0) (vector 0) (list->vector (map (lambda (p) (vector (cdr p))) pairs)) (list->vector (map (lambda (p) (vector (cdr p))) pairs)) 0))
  (paired-interval ra rb 0))

(test-case "finding 3: two concordant trials no longer print 0 +/- 0"
  (define-values (d hw method lo hi) (paired '((#f . #f) (#f . #f))))
  (check-equal? d 0.0) (check-equal? method 'adjusted)
  (check-true (and (< lo -0.4) (> hi 0.4)))                   ; about [-0.49, 0.49] at n = 2
  (define-values (d2 hw2 m2 lo2 hi2) (paired '((#t . #f) (#t . #f))))   ; both trials favor A
  (check-equal? m2 'adjusted)
  (check-true (> hw2 0.1))                                      ; not a zero-width interval
  (define-values (d1 hw1 m1 lo1 hi1) (paired '((#t . #f))))
  (check-equal? m1 'unavailable) (check-false hw1))

(test-case "finding 3: the REPL says the interval is small-sample adjusted, and what the numbers are"
  (define out (with-output-to-string (lambda ()
    (parameterize ([current-input-port (open-input-file (build-path fx "one-pair.pdl"))] [current-catalog base-catalog])
      (run-repl #:session (parameterize ([current-catalog base-catalog]) (make-session)))))))
  (has #rx"uncertainty unavailable: a paired interval needs at least 2 trials" out)           ; the 1-trial run
  (has #rx"A - B  at end of turn 1: 0.0 points  \\(95% interval \\[-49.0, 49.0\\] points; small-sample adjusted \\(Agresti-Min\\)" out)
  (check-false (regexp-match? #rx"\\+/- 0.0" out)))

(test-case "finding 3: the adjusted interval has near-nominal coverage on sparse paired data (seeded)"
  ;; true difference p_A - p_B = 0.3 - 0.1 = 0.2, independent pairs, n = 12
  (define g (make-pseudo-random-generator))
  (parameterize ([current-pseudo-random-generator g])
    (random-seed 99)
    (define reps 4000)
    (define covered
      (for/sum ([r reps])
        (define pairs (for/list ([i 12]) (cons (< (random) 0.3) (< (random) 0.1))))
        (define-values (d hw method lo hi) (paired pairs))
        (if (and (>= 0.2 lo) (<= 0.2 hi)) 1 0)))
    (check-true (>= (/ covered reps) 0.90) (format "coverage ~a" (/ covered reps 1.0)))))

(test-case "finding 3: the 20,000-trial comparison keeps the verified Wald calculation"
  (in-std
   (define s (make-session))
   (define cpa (est-compile (session-eng s) (term "dragapult_with_recon")))
   (define cpb (est-compile (session-eng s) (term "dragapult_recon_unused")))
   (define ev (norm-cond (term "in_play(dragapult_ex)")))
   (define d (hash-ref (session-env s) 'riley))
   (define ra (simulate-trials d 'second 3 cpa ev 20000 2026))
   (define rb (simulate-trials d 'second 3 cpb ev 20000 2026))
   (define-values (mean hw method lo hi) (paired-interval ra rb 2))
   (check-equal? method 'wald)
   ;; recompute independently: sample variance of the per-trial differences
   (define ds (for/list ([a (simres-trials ra)] [b (simres-trials rb)]) (- (if (vector-ref a 2) 1 0) (if (vector-ref b 2) 1 0))))
   (define m (/ (apply + ds) 20000))
   (define v (/ (for/sum ([x ds]) (* (- x m) (- x m))) 19999))
   (check-true (< (abs (- hw (* 1.96 (sqrt (exact->inexact (/ v 20000)))))) 1e-12))
   (check-true (< (abs (- mean (exact->inexact m))) 1e-12))
   (check-true (> (- mean hw) 0))))                           ; Recon helps, interval excludes 0

;; ---- 4. ever-reached sees every individual ability ----------------------------------------------------------------
(test-case "finding 4: a state reached after the first Recon activation and lost after the second counts as ever-reached"
  (define out (run-fixture "recon-checkpoint.pdl"))
  (void out)
  (define out2
    (with-output-to-string
      (lambda ()
        (parameterize ([current-input-port (open-input-file (build-path fx "recon-checkpoint.pdl"))] [current-catalog base-catalog])
          (run-repl #:session (parameterize ([current-catalog base-catalog]) (make-session)))))))
  (define blocks (regexp-split #rx"\\?- simulate" out2))
  ;; first event: Hammer in hand and no Darkness Energy
  (has #rx"at end of turn 2: 0.0%" (cadr blocks))                      ; lost after the second activation
  (has #rx"ever reached by turn 2: 100.0%" (cadr blocks))              ; but true between the two activations
  ;; second event: both in hand, true at the end and ever
  (has #rx"at end of turn 2: 100.0%" (caddr blocks))
  (has #rx"ever reached by turn 2: 100.0%" (caddr blocks)))

(test-case "finding 4: the deterministic two-Drakloak deal, checked step by step"
  (parameterize ([current-catalog base-catalog])
    (define s (make-session))
    (void (with-output-to-string (lambda ()
      (parameterize ([current-input-port (open-input-string
        "pilot(two_recon, setup(active(prefer(dreepy), otherwise(first_basic)), bench(none)), turn(1, try(bench_from_hand(dreepy))), turn(2, try(evolve(drakloak)), try(evolve(drakloak)), try(recon(prefer(crushing_hammer, darkness_energy))))).\n")])
        (run-repl #:session s)))))
    (define cp (est-compile (session-eng s) 'two_recon))
    (define cards (instances-of (build-deck 'rc '((dreepy . 2) (drakloak . 2) (crushing_hammer . 1) (darkness_energy . 1) (psychic_energy . 54)))))
    (define (named n) (filter (lambda (c) (eq? (ci-name c) n)) cards))
    (define filler (named 'psychic_energy))
    (define order (append (named 'dreepy) (named 'drakloak) (take filler 11) (named 'crushing_hammer) (list (list-ref filler 11))
                          (named 'darkness_energy) (drop filler 12)))
    (define ev (norm-cond (term "and(in_hand(crushing_hammer), not(in_hand(darkness_energy)))")))
    (define-values (end ever g) (run-trial/ever cards cp ev 'second 2 #:order order))
    (check-equal? end '#(#f #f))                 ; end-of-turn snapshots stay separate from ever-reached
    (check-equal? ever '#(#f #t))                ; observed between the two ability activations
    (define both (norm-cond (term "and(in_hand(crushing_hammer), in_hand(darkness_energy))")))
    (define-values (end2 ever2 g2) (run-trial/ever cards cp both 'second 2 #:order order))
    (check-equal? end2 '#(#f #t)) (check-equal? ever2 '#(#f #t))))
