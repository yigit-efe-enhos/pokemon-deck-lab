#lang racket/base
;; User-facing errors. Anything raised through pdl-fail is shown to the player
;; as "error: ..." and never crashes the REPL.
(provide (struct-out exn:pdl) pdl-fail)

(struct exn:pdl exn:fail:user ())

(define (pdl-fail fmt . args)
  (raise (exn:pdl (apply format fmt args) (current-continuation-marks))))
