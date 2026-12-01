#lang racket/base
;; User-facing errors. Anything raised through pdl-fail is shown to the player
;; as "error: ..." and never crashes the REPL.
(provide (struct-out exn:pdl) pdl-fail (struct-out exn:pdl:located) pdl-fail/at
         query-goal-key)

(struct exn:pdl exn:fail:user ())
;; Syntax errors carry character ranges; semantic errors carry terms or argument
;; positions. The explainer maps that evidence to the submitted query.
(struct exn:pdl:located exn:pdl (evidence))
(define query-goal-key (make-continuation-mark-key 'query-goal))
(define (pdl-fail/at evidence fmt . args)
  (raise (exn:pdl:located (apply format fmt args) (current-continuation-marks) evidence)))

(define (pdl-fail fmt . args)
  (raise (exn:pdl (apply format fmt args) (current-continuation-marks))))
