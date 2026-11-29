#lang racket/base
(require racket/cmdline racket/port "repl.rkt")
(module+ main
  (define args (vector->list (current-command-line-arguments)))
  (cond
    [(equal? args '("repl")) (run-repl)]
    [(and (pair? args) (equal? (car args) "run") (= 2 (length args)))
     (run-script (cadr args))]
    [else (eprintf "usage: pdl repl | pdl run FILE.pdl\n") (exit 2)]))
