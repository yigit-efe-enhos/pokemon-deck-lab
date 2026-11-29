#lang racket/base
;; pdl: public command line.
;;   pdl repl  [--catalog standard|slice] [--import FILE[=NAME]]...
;;   pdl run FILE [--catalog standard|slice]
;;   pdl check FILE [--name NAME] [--catalog standard|slice]   (import, finalize, summarize; exit 1 on failure)
;;   pdl explain [--catalog standard|slice]   (one JSON request on stdin -> annotated description + result; used by the web UI)
(require racket/list racket/string racket/port
         "repl.rkt" "catalog.rkt" "catalog-data.rkt" "errors.rkt" "explain.rkt")

(define (usage)
  (eprintf "usage:\n  pdl repl  [--catalog standard|slice] [--import FILE[=NAME]]...\n  pdl run FILE [--catalog standard|slice]\n  pdl check FILE [--name NAME] [--catalog standard|slice]\n")
  (exit 2))

;; -> (values positional-args options-hash)
(define (parse-opts args)
  (let loop ([as args] [pos '()] [opts (hash 'imports '())])
    (cond
      [(null? as) (values (reverse pos) opts)]
      [(member (car as) '("--catalog" "--name" "--import"))
       (when (null? (cdr as)) (eprintf "~a needs a value\n" (car as)) (usage))
       (define v (cadr as))
       (loop (cddr as) pos
             (case (car as)
               [("--catalog") (hash-set opts 'catalog v)]
               [("--name") (hash-set opts 'name v)]
               [else (hash-set opts 'imports (append (hash-ref opts 'imports) (list v)))]))]
      [(regexp-match? #rx"^--" (car as)) (eprintf "unknown option ~a\n" (car as)) (usage)]
      [else (loop (cdr as) (cons (car as) pos) opts)])))

(define (chosen-catalog opts)
  (define which (hash-ref opts 'catalog (if (standard-catalog-available?) "standard" "slice")))
  (cond [(equal? which "standard") (standard-catalog)]
        [(equal? which "slice") base-catalog]
        [else (eprintf "--catalog must be standard or slice\n") (usage)]))

(define (describe-catalog)
  (define m (catalog-meta))
  (define (g k) (let ([x (assq k m)]) (if x (cdr x) "?")))
  (eprintf "catalog: ~a, ~a (~a names, ~a printings); type `catalog_info.` for provenance\n"
           (g 'name) (g 'date) (length (primary-cards)) (length (catalog-cards))))

(module+ main
  (define args (vector->list (current-command-line-arguments)))
  (when (null? args) (usage))
  (define-values (pos opts) (parse-opts (cdr args)))
  (parameterize ([current-catalog (chosen-catalog opts)])
    (with-handlers ([exn:pdl? (lambda (e) (eprintf "error: ~a\n" (exn-message e)) (exit 1))])
      (case (car args)
        [("repl")
         (describe-catalog)
         (define sess (make-session))
         (for ([spec (hash-ref opts 'imports)])
           (define m (regexp-match #rx"^(.*)=([a-z][A-Za-z0-9_]*)$" spec))
           (define path (if m (cadr m) spec))
           (define name (string->symbol (if m (caddr m) "mine")))
           (for ([n (session-import! sess name path)]) (displayln n))
           (printf "imported ~a as deck `~a` (a draft: type finalize(~a). then describe(~a).)\n" path name name name))
         (run-repl #:session sess)]
        [("explain") (explain-main)]
        [("run")
         (unless (= 1 (length pos)) (usage))
         (run-script (car pos))]
        [("check")
         (unless (= 1 (length pos)) (usage))
         (describe-catalog)
         (define sess (make-session))
         (define name (string->symbol (hash-ref opts 'name "mine")))
         (for ([n (session-import! sess name (car pos))]) (displayln n))
         (unless (session-summary sess name) (exit 1))]
        [else (usage)]))))
