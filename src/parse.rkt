#lang racket/base
;; Prolog-style terms: atoms, Variables, integers, fractions (70/100) and
;; compounds f(a, b). One query per line: ["?-"] goal {"," goal} "."
(require racket/list "errors.rkt")
(provide (struct-out var) (struct-out cmp) parse-query)

(struct var (name) #:transparent)
(struct cmp (f args) #:transparent)

(define tok-rx
  #px"^\\s*(?:(\\?-)|([0-9]+)|([a-z][A-Za-z0-9_]*)|([A-Z_][A-Za-z0-9_]*)|(>=|=<|>|<)|([(),./]))")

;; -> list of (cons kind value) with kind in qmark num atom var punct
(define (tokenize s)
  (let loop ([pos 0] [acc '()])
    (cond
      [(regexp-match? #px"^\\s*$" s pos) (reverse acc)]
      [else
       (define m (regexp-match tok-rx s pos))
       (unless m
         (pdl-fail "syntax error at column ~a: unexpected `~a`"
                   (add1 pos) (substring s pos (min (string-length s) (+ pos 8)))))
       (define tok
         (cond [(list-ref m 1) (cons 'qmark "?-")]
               [(list-ref m 2) (cons 'num (string->number (list-ref m 2)))]
               [(list-ref m 3) (cons 'atom (string->symbol (list-ref m 3)))]
               [(list-ref m 4) (cons 'var (list-ref m 4))]
               [(list-ref m 5) (cons 'op (string->symbol (list-ref m 5)))]
               [else (cons 'punct (string->symbol (list-ref m 6)))]))
       (loop (+ pos (string-length (car m))) (cons tok acc))])))

(define (parse-query s)
  (define toks (tokenize s))
  (define (peek) (and (pair? toks) (car toks)))
  (define (next!) (begin0 (car toks) (set! toks (cdr toks))))
  (define (punct? t p) (and t (eq? (car t) 'punct) (eq? (cdr t) p)))
  (define (expect! p)
    (unless (punct? (peek) p)
      (pdl-fail "syntax error: expected `~a` but found ~a" p
                (if (peek) (format "`~a`" (cdr (peek))) "end of input")))
    (next!))
  (define (term)
    (define t (peek))
    (unless t (pdl-fail "syntax error: unexpected end of input"))
    (next!)
    (case (car t)
      [(var) (var (cdr t))]
      [(num)
       (cond [(punct? (peek) '/)
              (next!)
              (define d (peek))
              (unless (and d (eq? (car d) 'num)) (pdl-fail "syntax error: expected an integer after `/`"))
              (next!)
              (when (zero? (cdr d)) (pdl-fail "syntax error: zero denominator in fraction"))
              (/ (cdr t) (cdr d))]
             [else (cdr t)])]
      [(atom)
       (cond [(punct? (peek) '|(|)
              (next!)
              (define args
                (let loop ([acc (list (term))])
                  (cond [(punct? (peek) '|,|) (next!) (loop (cons (term) acc))]
                        [else (reverse acc)])))
              (expect! '|)|)
              (cmp (cdr t) args)]
             [else (cdr t)])]
      [else (pdl-fail "syntax error: unexpected `~a`" (cdr t))]))
  ;; A goal is a term, or an infix comparison: term op term.
  (define (goal)
    (define l (term))
    (cond [(and (peek) (eq? (car (peek)) 'op))
           (define op (cdr (next!)))
           (cmp op (list l (term)))]
          [else l]))
  (when (and (peek) (eq? (car (peek)) 'qmark)) (next!))
  (define goals
    (let loop ([acc (list (goal))])
      (cond [(punct? (peek) '|,|) (next!) (loop (cons (goal) acc))]
            [else (reverse acc)])))
  (expect! '|.|)
  (when (peek) (pdl-fail "syntax error: unexpected text after the final `.`"))
  goals)
