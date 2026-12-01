#lang racket/base
;; Prolog-style terms: atoms, 'quoted atoms', Variables, integers, fractions
;; (70/100), compounds f(a, b), infix arithmetic (+ - * /) and comparisons
;; (> >= < =< =:=). One statement per ".": ["?-"] goal {"," goal} ".".
;; Statements may span lines; `%` starts a comment.
(require racket/list "errors.rkt")
(provide (struct-out var) (struct-out cmp) (struct-out node)
         parse-query parse-query/nodes complete-statement? term->string)

(struct var (name) #:transparent)
(struct cmp (f args) #:transparent)
;; A parsed occurrence with its source span [start, end) (character offsets).
;; head-start/head-end: the functor (or operator) token for a compound, else the term's span.
;; kids: argument nodes of a compound, in argument order; '() for atoms, numbers, variables.
(struct node (term start end head-start head-end kids) #:transparent)

(define tok-rx
  #px"^(?:\\s|%[^\n]*)*(?:(\\?-)|([0-9]+)|'([^']*)'|([a-z][A-Za-z0-9_]*)|([A-Z_][A-Za-z0-9_]*)|(=:=|>=|=<|>|<)|([-+*/(),.]))")

;; -> list of (cons kind value) with kind in qmark num atom var op punct
(define (tokenize s) (map car (tokenize/pos s)))

;; -> list of (list (cons kind value) start end)
(define (tokenize/pos s)
  (let loop ([pos 0] [acc '()])
    (cond
      [(regexp-match? #px"^(?:\\s|%[^\n]*)*$" s pos) (reverse acc)]
      [else
       (define m (regexp-match tok-rx s pos))
       (unless m
         (define start (cdar (regexp-match-positions #px"^(?:\\s|%[^\n]*)*" s pos)))
         (pdl-fail/at (list 'range start (add1 start)) "syntax error at column ~a: unexpected `~a`"
                      (add1 start) (substring s start (min (string-length s) (+ start 8)))))
       (define tok
         (cond [(list-ref m 1) (cons 'qmark "?-")]
               [(list-ref m 2) (cons 'num (string->number (list-ref m 2)))]
               [(list-ref m 3) (cons 'atom (string->symbol (list-ref m 3)))]
               [(list-ref m 4) (cons 'atom (string->symbol (list-ref m 4)))]
               [(list-ref m 5) (cons 'var (list-ref m 5))]
               [(list-ref m 6) (cons 'op (string->symbol (list-ref m 6)))]
               [else (cons 'punct (string->symbol (list-ref m 7)))]))
       (define end (+ pos (string-length (car m))))
       (define lexeme-len
         (cond [(list-ref m 3) (+ 2 (string-length (list-ref m 3)))]
               [else (string-length (for/first ([g (in-list (cdr m))] #:when g) g))]))
       (loop end (cons (list tok (- end lexeme-len) end) acc))])))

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

;; The parser builds span-carrying nodes; parse-query strips them, so every consumer of
;; plain terms sees exactly the same values as before.
(define (parse-query s) (map node-term (parse-query/nodes s)))

(define (parse-query/nodes s)
  (define toks (tokenize/pos s))
  (define (peek) (and (pair? toks) (car (car toks))))
  (define (peek-start) (cadr (car toks)))
  (define last-end 0)
  (define (next!) (begin0 (car (car toks)) (set! last-end (caddr (car toks))) (set! toks (cdr toks))))
  (define (punct? t p) (and t (eq? (car t) 'punct) (eq? (cdr t) p)))
  (define (second-kind) (and (pair? toks) (pair? (cdr toks)) (car (car (cadr toks)))))
  (define (at-token)
    (if (pair? toks) (list 'range (cadar toks) (caddar toks))
        (list 'range (max 0 (sub1 last-end)) last-end)))
  (define (expect! p)
    (unless (punct? (peek) p)
      (pdl-fail/at (at-token) "syntax error: expected `~a` but found ~a" p
                (if (peek) (format "`~a`" (cdr (peek))) "end of input")))
    (next!))
  (define (binary op hs he l r)
    (node (cmp op (list (node-term l) (node-term r))) (node-start l) (node-end r) hs he (list l r)))
  ;; expr := add [cmpop add];  add := mul {(+|-) mul};  mul := primary {(*|/) primary}
  (define (expr)
    (define l (add-expr))
    (cond [(and (peek) (eq? (car (peek)) 'op))
           (define hs (peek-start))
           (define op (cdr (next!)))
           (define he last-end)
           (binary op hs he l (add-expr))]
          [else l]))
  (define (add-expr)
    (let loop ([l (mul-expr)])
      (cond [(or (punct? (peek) '+) (punct? (peek) '-))
             (define hs (peek-start))
             (define op (cdr (next!)))
             (define he last-end)
             (loop (binary op hs he l (mul-expr)))]
            [else l])))
  (define (mul-expr)
    (let loop ([l (primary)])
      (cond [(or (punct? (peek) '*) (punct? (peek) '/))
             (define hs (peek-start))
             (define op (cdr (next!)))
             (define he last-end)
             (loop (binary op hs he l (primary)))]
            [else l])))
  (define (leaf v st) (node v st last-end st last-end '()))
  (define (primary)
    (define t (peek))
    (unless t (pdl-fail/at (at-token) "syntax error: unexpected end of input"))
    (define st (peek-start))
    (next!)
    (define he last-end)
    (case (car t)
      [(var) (leaf (var (cdr t)) st)]
      [(num)
       ;; literal fraction 70/100 (number "/" number) folds to an exact rational
       (cond [(and (punct? (peek) '/) (eq? (second-kind) 'num))
              (next!)
              (define d (next!))
              (when (zero? (cdr d)) (pdl-fail/at (list 'range st last-end) "syntax error: zero denominator in fraction"))
              (leaf (/ (cdr t) (cdr d)) st)]
             [else (leaf (cdr t) st)])]
      [(atom)
       (cond [(punct? (peek) '|(|)
              (next!)
              (define args
                (let loop ([acc (list (expr))])
                  (cond [(punct? (peek) '|,|) (next!) (loop (cons (expr) acc))]
                        [else (reverse acc)])))
              (expect! '|)|)
              (node (cmp (cdr t) (map node-term args)) st last-end st he args)]
             [else (leaf (cdr t) st)])]
      [(punct)
       (cond [(and (eq? (cdr t) '-) (peek) (eq? (car (peek)) 'num))
              (define n (cdr (next!)))
              (cond [(and (punct? (peek) '/) (eq? (second-kind) 'num))
                     (next!)
                     (define d (next!))
                     (when (zero? (cdr d)) (pdl-fail/at (list 'range st last-end) "syntax error: zero denominator in fraction"))
                     (leaf (- (/ n (cdr d))) st)]
                    [else (leaf (- n) st)])]
             [(eq? (cdr t) '|(|)
              (define e (expr))
              (expect! '|)|)
              e]
             [else (pdl-fail/at (list 'range st he) "syntax error: unexpected `~a`" (cdr t))])]
      [else (pdl-fail/at (list 'range st he) "syntax error: unexpected `~a`" (cdr t))]))
  (when (and (peek) (eq? (car (peek)) 'qmark)) (next!))
  (define goals
    (let loop ([acc (list (expr))])
      (cond [(punct? (peek) '|,|) (next!) (loop (cons (expr) acc))]
            [else (reverse acc)])))
  (expect! '|.|)
  (when (peek) (pdl-fail/at (at-token) "syntax error: unexpected text after the final `.`"))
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
