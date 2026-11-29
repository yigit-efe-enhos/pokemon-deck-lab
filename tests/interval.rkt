#lang racket/base
;; Paired uncertainty: exact two-sided 97.5% Clopper-Pearson intervals for the A-only and B-only
;; counts, combined as [Lb - Uc, Ub - Lc]. See the derivation in src/sim.rkt: each marginal interval
;; misses with probability <= 2.5%, so the chance either misses is <= 5% (no independence needed
;; between the two counts), giving >= 95% pointwise coverage under independent trial pairs.
(require rackunit racket/list racket/port racket/string racket/file racket/runtime-path math/distributions
         "../src/catalog.rkt" "../src/catalog-data.rkt" "../src/repl.rkt" "../src/sim.rkt"
         "../src/engine-goals.rkt" "../src/pilot.rkt" "../src/parse.rkt")

(define-runtime-path fx "fixtures/audit-16a2e4e")
(define std (standard-catalog))
(define (has rx str) (check-true (regexp-match? rx str) (format "no match for ~s in:\n~a" rx (if (> (string-length str) 1500) (substring str 0 1500) str))))
(define (run-text text)
  (parameterize ([current-catalog std])
    (define sess (make-session))
    (with-output-to-string (lambda () (parameterize ([current-input-port (open-input-string text)]) (run-repl #:session sess))))))
(define (choose n k) (for/fold ([x 1]) ([i (in-range 1 (add1 (min k (- n k))))]) (/ (* x (- (add1 n) i)) i)))

;; reference Clopper-Pearson (Beta quantiles from the math library)
(define (ref-cp n k)
  (values (if (zero? k) 0 (inv-cdf (beta-dist k (+ (- n k) 1)) 1/80))
          (if (= n k) 1 (inv-cdf (beta-dist (add1 k) (- n k)) 79/80))))

(test-case "the production Clopper-Pearson bounds match the Beta-quantile definition"
  (for ([nk '((2 0) (2 1) (2 2) (5 0) (5 5) (30 0) (30 1) (30 5) (30 10) (30 29) (30 30) (200 17) (20000 0) (20000 3) (20000 2000) (20000 19999) (20000 20000))])
    (define-values (lo hi) (clopper-pearson (cadr nk) (car nk)))
    (define-values (rlo rhi) (ref-cp (car nk) (cadr nk)))
    ;; the production bounds are the reference, widened by at most 2e-12 for floating-point safety
    (check-true (and (<= lo (+ rlo 1e-9)) (>= lo (- rlo 3e-12 1e-9)) (>= hi (- rhi 1e-9)) (<= hi (+ rhi 3e-12 1e-9)))
                (format "n=~a k=~a: ~a ~a vs ~a ~a" (car nk) (cadr nk) lo hi (exact->inexact rlo) (exact->inexact rhi)))
    (check-true (<= lo hi))))

(test-case "zero and all-success counts: lower bound 0 and upper bound 1 exactly"
  (for ([n '(2 3 10 20000)])
    (define-values (lo0 hi0) (clopper-pearson 0 n))
    (define-values (lo1 hi1) (clopper-pearson n n))
    (check-equal? lo0 0.0) (check-true (< 0.0 hi0 1.0))
    (check-equal? hi1 1.0) (check-true (< 0.0 lo1 1.0))))

;; build matched-trial results with b A-only, c B-only and the rest ties (alternating both/neither)
(define (res n b c)
  (define (vec side)
    (for/vector ([i n])
      (vector (cond [(< i b) (eq? side 'a)]
                    [(< i (+ b c)) (eq? side 'b)]
                    [else (even? i)]))))
  (values (simres n 1 (vector 0) (vector 0) (vec 'a) (vec 'a) 0) (simres n 1 (vector 0) (vector 0) (vec 'b) (vec 'b) 0)))
(define (interval n b c)
  (define-values (ra rb) (res n b c))
  (paired-interval ra rb 0))

(test-case "raw paired gain (b-c)/n is preserved; the interval is [Lb-Uc, Ub-Lc]"
  (for ([nbc '((2 0 0) (2 1 0) (2 2 0) (29 29 0) (30 30 0) (30 9 0) (30 10 0) (30 5 5) (40 3 11) (20000 2900 400))])
    (define-values (n b c) (apply values nbc))
    (define-values (gain half method lo hi) (interval n b c))
    (check-equal? method 'clopper-pearson)
    (check-true (< (abs (- gain (exact->inexact (/ (- b c) n)))) 1e-15))
    (define-values (lb ub) (clopper-pearson b n))
    (define-values (lc uc) (clopper-pearson c n))
    (check-true (< (abs (- lo (max -1.0 (- lb uc)))) 1e-15) (format "~a lo" nbc))
    (check-true (< (abs (- hi (min 1.0 (- ub lc)))) 1e-15) (format "~a hi" nbc))
    (check-true (<= lo gain hi) (format "~a contains its own gain" nbc))))

(test-case "n = 1 is unavailable; n = 2 with no discordant pairs is wide, not zero"
  (define-values (ra rb) (res 1 1 0))
  (define-values (g h m lo hi) (paired-interval ra rb 0))
  (check-equal? g 1.0) (check-equal? m 'unavailable) (check-false lo) (check-false hi)
  (define-values (g2 h2 m2 lo2 hi2) (interval 2 0 0))
  (check-equal? g2 0.0)
  (check-true (and (< lo2 -0.88) (> hi2 0.88))))             ; [-0.888, 0.888]

(test-case "all-A-only: the old interval claimed certainty; the new one does not"
  ;; old (Wald / adjusted): n=30,b=30 -> [1.000000, 1.000000]; n=29,b=29 -> [0.828355, 1.000000]
  (define-values (g30 h30 m30 lo30 hi30) (interval 30 30 0))
  (check-true (and (< 0.7281 lo30 0.7283) (= hi30 1.0)))     ; [0.728199, 1.0]
  (define-values (g29 h29 m29 lo29 hi29) (interval 29 29 0))
  (check-true (and (< 0.7195 lo29 0.7197) (= hi29 1.0)))     ; [0.719516, 1.0]
  (check-true (< lo29 0.828355)))

;; exact coverage by enumeration (independent of the implementation's own bounds)
(define (coverage n plus minus)
  (define tie (- 1 plus minus))
  (define delta (- plus minus))
  (for*/fold ([covered 0]) ([b (in-range (add1 n))] [c (in-range (add1 (- n b)))])
    (define mass (* (choose n b) (choose (- n b) c) (expt plus b) (expt minus c) (expt tie (- n b c))))
    (cond [(zero? mass) covered]
          [else (define-values (g h m lo hi) (interval n b c))
                (+ covered (if (<= lo delta hi) mass 0))])))

(test-case "at least 95% pointwise coverage, exactly enumerated (including boundary and dependent cases)"
  (for ([case '((2 1/2 0) (4 3/10 0) (10 9/50 0) (10 9/100 1/100) (20 3/25 1/200) (29 99/100 0)
                (30 99/100 0) (30 2/5 1/20) (30 3/10 1/20) (40 1/20 0) (40 0 0) (12 3/10 1/10) (8 1/2 1/2))])
    (define cov (apply coverage case))
    (check-true (>= cov 19/20) (format "~a coverage ~a" case (exact->inexact cov)))))

(test-case "public fixtures: wald-boundary and sparse, with outward-rounded endpoints shown"
  (define wb (run-text (file->string (build-path fx "wald-boundary.pdl"))))
  ;; all-A-only (30 of 30): the old line was "100.0 points (+/- 0.0 ...)"
  (has #rx"A - B  at end of turn 1: 100.0 points  \\(95% interval \\[72.819, 100.0\\] points; exact Clopper-Pearson on the A-only and B-only counts, combined\\)" wb)
  (has #rx"A - B  ever reached by turn 1: 100.0 points  \\(95% interval \\[72.819, 100.0\\] points" wb)
  (check-false (regexp-match? #rx"\\+/- 0.0" wb))
  (define sp (run-text (file->string (build-path fx "sparse.pdl"))))
  (has #rx"A - B  at end of turn 1: [-0-9.]+ points  \\(95% interval \\[-?[0-9.]+, [0-9.]+\\] points" sp))

(test-case "displayed endpoints are rounded outward and both are shown"
  (define out (run-text "scenario(t, seat(second), through(own_turn(1)), effects(bench_from_hand)).\npilot(pa, setup(active(prefer(budew), otherwise(first_basic)), bench(none)), turn(1, try(bench_from_hand(dreepy)))).\npilot(pb, setup(active(prefer(budew), otherwise(first_basic)), bench(none)), turn(1, finish)).\nsimulate_compare(riley, t, in_play(dreepy), pa, pb, 2, 2026).\n"))
  (define m (regexp-match #rx"A - B  at end of turn 1: ([-0-9.]+) points  \\(95% interval \\[(-?[0-9.]+), ([0-9.]+)\\]" out))
  (check-true (and m #t) out)
  (define-values (g h meth lo hi) (interval 2 0 0))
  (check-true (<= (string->number (caddr m)) (* 100.0 lo)))          ; displayed lower <= true lower
  (check-true (>= (string->number (cadddr m)) (* 100.0 hi)))         ; displayed upper >= true upper
  (check-true (< (- (* 100.0 lo) (string->number (caddr m))) 0.0011)))

(test-case "the 20,000-trial Dragapult comparison: point estimate unchanged, new interval shown"
  (define out (run-text "simulate_compare(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, dragapult_recon_unused, 20000, 2026).\n"))
  (has #rx"A - B  at end of turn 3: 14.06 points  \\(95% interval \\[13.288, 14.827\\] points; exact Clopper-Pearson" out)   ; old: 14.06 (+/- 0.537)
  (has #rx"A - B  ever reached by turn 3: 14.06 points  \\(95% interval \\[13.288, 14.827\\]" out)
  ;; independent recomputation of the raw gain (b-c)/n and the interval from the per-trial outcomes
  (parameterize ([current-catalog std])
    (define s (make-session))
    (define (compile name) (est-compile (session-eng s) name))
    (define ev (norm-cond (car (parse-query "in_play(dragapult_ex)."))))
    (define d (hash-ref (session-env s) 'riley))
    (define ra (simulate-trials d 'second 3 (compile 'dragapult_with_recon) ev 20000 2026))
    (define rb (simulate-trials d 'second 3 (compile 'dragapult_recon_unused) ev 20000 2026))
    (define ds (for/list ([a (simres-trials ra)] [b (simres-trials rb)]) (- (if (vector-ref a 2) 1 0) (if (vector-ref b 2) 1 0))))
    (define b (count (lambda (x) (= x 1)) ds)) (define c (count (lambda (x) (= x -1)) ds))
    (define-values (gain half method lo hi) (paired-interval ra rb 2))
    (check-equal? method 'clopper-pearson)
    (check-true (< (abs (- gain (exact->inexact (/ (- b c) 20000)))) 1e-15))
    (check-equal? (/ (round (* 100000.0 gain)) 1000.0) 14.06)
    (define-values (lb ub) (ref-cp 20000 b)) (define-values (lc uc) (ref-cp 20000 c))
    (check-true (< (abs (- lo (exact->inexact (- lb uc)))) 1e-9))
    (check-true (< (abs (- hi (exact->inexact (- ub lc)))) 1e-9))))

(test-case "ever-reached is documented in the REPL output (the Recon activation counts)"
  (define out (run-text "simulate(riley, dragapult_by_three, in_play(dragapult_ex), dragapult_with_recon, 50, 1).\n"))
  (has #rx"Observed moments: after setup, after each own-turn draw, after each completed action, after each individual Recon activation, and at turn end\\." out))
