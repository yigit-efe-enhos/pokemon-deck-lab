#lang racket/base
(require racket/cmdline "repl.rkt")
(module+ main
  (command-line
   #:program "pdl"
   #:args (command)
   (cond [(equal? command "repl") (run-repl)]
         [else (eprintf "pdl: unknown command ~a (try: repl)\n" command) (exit 2)])))
