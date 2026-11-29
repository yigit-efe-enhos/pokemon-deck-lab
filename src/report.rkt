#lang racket/base
;; Policies (named sets of clauses) and clause-by-clause reports.
(require racket/list racket/string "parse.rkt" "expr.rkt" "prob.rkt" "errors.rkt")
(provide (struct-out policy) (struct-out clause-result)
         eval-policy print-policy-report print-policy-comparison print-metric-comparison
         fmt-quantity)

(struct policy (name clauses))   ; clauses: list of (list label cond-term)
(struct clause-result (label pass? observed op threshold margin text))

(define (dec6 q) ; exact rational -> signed decimal with 6 places, half away from zero
  (define neg? (< q 0))
  (define scaled (floor (+ (* (abs q) 1000000) 1/2)))
  (define-values (ip fp) (quotient/remainder scaled 1000000))
  (define fs (number->string fp))
  (format "~a~a.~a~a" (if neg? "-" "") ip (make-string (- 6 (string-length fs)) #\0) fs))

(define (trim-percent s) (regexp-replace #rx"\\.?0+%$" s "%"))

(define (fmt-quantity v [as-prob? (pval? v)] #:trim? [trim? #f])
  (define q (unwrap-num v))
  (cond [as-prob? (if trim? (trim-percent (format-percent q)) (format-percent q))]
        [(boolean? q) (if q "true" "false")]
        [(integer? q) (number->string q)]
        [else (format "~a (~a)" q (dec6 q))]))

(define (signed s) (if (regexp-match? #rx"^-" s) s (string-append "+" s)))

(define (eval-clause label cond-t c)
  (define op (and (cmp? cond-t) (memq (cmp-f cond-t) '(> >= < =< =:=)) (= 2 (length (cmp-args cond-t))) (cmp-f cond-t)))
  (cond
    [op
     (define lt (car (cmp-args cond-t)))
     (define rt (cadr (cmp-args cond-t)))
     (define l (eval-expr lt c))
     (define r (eval-expr rt c))
     (define x (unwrap-num l))
     (define y (unwrap-num r))
     (define pass? (case op [(>) (> x y)] [(>=) (>= x y)] [(<) (< x y)] [(=<) (<= x y)] [else (= x y)]))
     (define prob? (or (pval? l) (pval? r)))
     (define diff (case op [(> >=) (- x y)] [(< =<) (- y x)] [else (- (abs (- x y)))]))
     (clause-result label pass?
                    (fmt-quantity l prob?) op (fmt-quantity r prob? #:trim? #t)
                    (if prob?
                        (format "~a pp" (signed (dec6 (* 100 diff))))
                        (signed (if (integer? diff) (number->string diff) (dec6 diff))))
                    (term->string cond-t))]
    [else
     (define v (eval-expr cond-t c))
     (unless (boolean? v)
       (pdl-fail "clause ~a: `~a` is not a Bool" label (term->string cond-t)))
     (clause-result label v (if v "true" "false") '= "true" "" (term->string cond-t))]))

(define (eval-policy pol c)
  (for/list ([cl (in-list (policy-clauses pol))])
    (eval-clause (car cl) (cadr cl) c)))

(define (pad s n) (string-append s (make-string (max 0 (- n (string-length s))) #\space)))
(define (cell r)
  (if (string=? (clause-result-margin r) "")
      (format "~a  ~a" (if (clause-result-pass? r) "PASS" "FAIL") (clause-result-observed r))
      (format "~a  ~a ~a ~a" (if (clause-result-pass? r) "PASS" "FAIL")
              (clause-result-observed r) (clause-result-op r) (clause-result-threshold r))))

(define (print-policy-report pol deck-name rows)
  (define all? (andmap clause-result-pass? rows))
  (printf "Policy ~a on ~a: ~a\n" (policy-name pol) deck-name (if all? "PASS" "FAIL"))
  (define w (apply max 0 (map (lambda (r) (string-length (symbol->string (clause-result-label r)))) rows)))
  (for ([r (in-list rows)])
    (printf "  ~a  ~a   margin ~a\n"
            (pad (symbol->string (clause-result-label r)) w)
            (cell r)
            (if (string=? (clause-result-margin r) "") "n/a" (clause-result-margin r)))))

(define (print-policy-comparison pol n1* rows1 n2* rows2)
  (define n1 (format "~a" n1*))
  (define n2 (format "~a" n2*))
  (printf "Policy ~a: ~a vs ~a\n" (policy-name pol) n1 n2)
  (define w (apply max 6 (map (lambda (r) (string-length (symbol->string (clause-result-label r)))) rows1)))
  (define cells1 (map cell rows1))
  (define w1 (apply max (string-length n1) (map string-length cells1)))
  (printf "  ~a  ~a  ~a\n" (pad "clause" w) (pad n1 w1) n2)
  (for ([r1 (in-list rows1)] [r2 (in-list rows2)] [c1 (in-list cells1)])
    (printf "  ~a  ~a  ~a\n" (pad (symbol->string (clause-result-label r1)) w) (pad c1 w1) (cell r2)))
  (define p1 (andmap clause-result-pass? rows1))
  (define p2 (andmap clause-result-pass? rows2))
  (printf "  ~a satisfies policy: ~a\n" n1 (if p1 "true" "false"))
  (printf "  ~a satisfies policy: ~a\n" n2 (if p2 "true" "false"))
  (printf "  both decks satisfy policy: ~a\n" (if (and p1 p2) "true" "false")))

(define (print-metric-comparison mname n1* v1 n2* v2)
  (define n1 (format "~a" n1*))
  (define n2 (format "~a" n2*))
  (define prob? (or (pval? v1) (pval? v2)))
  (define x (unwrap-num v1))
  (define y (unwrap-num v2))
  (printf "Metric ~a: ~a = ~a, ~a = ~a\n" mname n1 (fmt-quantity v1 prob?) n2 (fmt-quantity v2 prob?))
  (printf "  delta (~a - ~a) = ~a\n" n2 n1
          (if prob?
              (format "~a pp" (signed (dec6 (* 100 (- y x)))))
              (signed (dec6 (- y x))))))
