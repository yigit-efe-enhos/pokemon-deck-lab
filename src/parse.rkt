#lang racket/base
;; Prolog-style terms: atoms, 'quoted atoms', Variables, integers, fractions
;; (70/100), compounds f(a, b), infix arithmetic (+ - * /) and comparisons
;; (> >= < =< =:=). One statement per ".": ["?-"] goal {"," goal} ".".
;; Statements may span lines; `%` starts a comment.
(require racket/list "errors.rkt")
(provide (struct-out var) (struct-out cmp) parse-query complete-statement? term->string)

(struct var (name) #:transparent)
(struct cmp (f args) #:transparent)

(define tok-rx
  #px"^(?:\\s|%[^\n]*)*(?:(\\?-)|([0-9]+)|'([^']*)'|([a-z][A-Za-z0-9_]*)|([A-Z_][A-Za-z0-9_]*)|(=:=|>=|=<|>|<)|([-+*/(),.]))")

;; -> list of (cons kind value) with kind in qmark num atom var op punct
(define (tokenize s)
  (let loop ([pos 0] [acc '()])
    (cond
      [(regexp-match? #px"^(?:\\s|%[^\n]*)*$" s pos) (reverse acc)]
      [else
       (define m (regexp-match tok-rx s pos))
       (unless m
         (pdl-fail "syntax error at column ~a: unexpected `~a`"
                   (add1 pos) (substring s pos (min (string-length s) (+ pos 8)))))
       (define tok
         (cond [(list-ref m 1) (cons 'qmark "?-")]
               [(list-ref m 2) (cons 'num (string->number (list-ref m 2)))]
               [(list-ref m 3) (cons 'atom (string->symbol (list-ref m 3)))]
               [(list-ref m 4) (cons 'atom (string->symbol (list-ref m 4)))]
               [(list-ref m 5) (cons 'var (list-ref m 5))]
               [(list-ref m 6) (cons 'op (string->symbol (list-ref m 6)))]
               [else (cons 'punct (string->symbol (list-ref m 7)))]))
       (loop (+ pos (string-length (car m))) (cons tok acc))])))

;; True once the text holds a full statement: last token is "." and parens balance.
(define (complete-statement? s)
  (with-handlers ([exn:pdl? (lambda (e) #t)])
    (define toks (tokenize s))
    (and (pair? toks)
         (let ([last (car (reverse toks))])
           (and (eq? (car last) 'punct) (eq? (cdr last) '|.|)))
         (let loop ([ts toks] [d 0])
           (cond [(null? ts) (<= d 0)]
                 [(equal? (car ts) '(punct . |(|)) (loop (cdr ts) (add1 d))]
                 [(equal? (car ts) '(punct . |)|)) (loop (cdr ts) (sub1 d))]
                 [else (loop (cdr ts) d)])))))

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
  ;; expr := add [cmpop add];  add := mul {(+|-) mul};  mul := primary {(*|/) primary}
  (define (expr)
    (define l (add-expr))
    (cond [(and (peek) (eq? (car (peek)) 'op))
           (define op (cdr (next!)))
           (cmp op (list l (add-expr)))]
          [else l]))
  (define (add-expr)
    (let loop ([l (mul-expr)])
      (cond [(or (punct? (peek) '+) (punct? (peek) '-))
             (define op (cdr (next!)))
             (loop (cmp op (list l (mul-expr))))]
            [else l])))
  (define (mul-expr)
    (let loop ([l (primary)])
      (cond [(or (punct? (peek) '*) (punct? (peek) '/))
             (define op (cdr (next!)))
             (loop (cmp op (list l (primary))))]
            [else l])))
  (define (primary)
    (define t (peek))
    (unless t (pdl-fail "syntax error: unexpected end of input"))
    (next!)
    (case (car t)
      [(var) (var (cdr t))]
      [(num)
       ;; literal fraction 70/100 (number "/" number) folds to an exact rational
       (cond [(and (punct? (peek) '/) (pair? (cdr toks)) (eq? (car (cadr toks)) 'num))
              (next!)
              (define d (next!))
              (when (zero? (cdr d)) (pdl-fail "syntax error: zero denominator in fraction"))
              (/ (cdr t) (cdr d))]
             [else (cdr t)])]
      [(atom)
       (cond [(punct? (peek) '|(|)
              (next!)
              (define args
                (let loop ([acc (list (expr))])
                  (cond [(punct? (peek) '|,|) (next!) (loop (cons (expr) acc))]
                        [else (reverse acc)])))
              (expect! '|)|)
              (cmp (cdr t) args)]
             [else (cdr t)])]
      [(punct)
       (cond [(and (eq? (cdr t) '-) (peek) (eq? (car (peek)) 'num))
              (define n (cdr (next!)))
              (cond [(and (punct? (peek) '/) (pair? (cdr toks)) (eq? (car (cadr toks)) 'num))
                     (next!)
                     (define d (next!))
                     (when (zero? (cdr d)) (pdl-fail "syntax error: zero denominator in fraction"))
                     (- (/ n (cdr d)))]
                    [else (- n)])]
             [(eq? (cdr t) '|(|)
              (define e (expr))
              (expect! '|)|)
              e]
             [else (pdl-fail "syntax error: unexpected `~a`" (cdr t))])]
      [else (pdl-fail "syntax error: unexpected `~a`" (cdr t))]))
  (when (and (peek) (eq? (car (peek)) 'qmark)) (next!))
  (define goals
    (let loop ([acc (list (expr))])
      (cond [(punct? (peek) '|,|) (next!) (loop (cons (expr) acc))]
            [else (reverse acc)])))
  (expect! '|.|)
  (when (peek) (pdl-fail "syntax error: unexpected text after the final `.`"))
  goals)

;; Render a term back to text (for reports).
(define (term->string t)
  (cond [(var? t) (var-name t)]
        [(symbol? t) (symbol->string t)]
        [(cmp? t)
         (define f (cmp-f t))
         (if (and (memq f '(+ - * / > >= < =< =:=)) (= 2 (length (cmp-args t))))
             (format "~a ~a ~a" (term->string (car (cmp-args t))) f (term->string (cadr (cmp-args t))))
             (format "~a(~a)" f
                     (apply string-append
                            (add-between (map term->string (cmp-args t)) ", "))))]
        [(and (number? t) (exact? t)) (number->string t)]
        [else (format "~a" t)]))
