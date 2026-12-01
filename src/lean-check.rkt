#lang racket/base

(require json racket/port racket/runtime-path)

(provide compare-opening-check)

(define-runtime-path bundled-checker "../lean/.lake/build/bin/opening-eval")
(define checker-timeout 3)

;; The checker is a local executable chosen at server startup. Use an argv
;; call and a request-specific custodian so a stalled checker cannot hang the
;; workspace or outlive a timeout. Drain both pipes while it runs.
(define (call-checker exe request)
  (define cust (make-custodian))
  (dynamic-wind
    void
    (lambda ()
      (with-handlers ([exn:fail? (lambda (_) 'checker-failed)])
        (parameterize ([current-custodian cust] [current-subprocess-custodian-mode 'kill])
          (define-values (process child-out child-in child-err)
            (subprocess #f #f #f exe "workspace-json"))
          (define reply (make-channel))
          (thread
           (lambda ()
             (with-handlers ([exn:fail? void])
               (write-json request child-in)
               (newline child-in)
               (close-output-port child-in))))
          (thread (lambda () (copy-port child-err (open-output-nowhere))))
          (thread
           (lambda ()
             (define response
               (with-handlers ([exn:fail? (lambda (_) 'invalid-response)])
                 (define bytes (port->bytes child-out))
                 (subprocess-wait process)
                 (cond [(not (equal? (subprocess-status process) 0)) 'checker-failed]
                       [else
                        (call-with-input-bytes bytes
                          (lambda (in)
                            (define j (read-json in))
                            (if (and (hash? j) (eof-object? (read-json in)))
                                j
                                'invalid-response)))])))
             (channel-put reply response)))
          (or (sync/timeout checker-timeout reply) 'checker-timeout))))
    (lambda () (custodian-shutdown-all cust))))

(define (decimal-integer s)
  (and (string? s) (regexp-match? #px"^-?[0-9]+$" s) (string->number s)))

(define (decode-answer j)
  (and (hash? j)
       (let ([status (hash-ref j 'status #f)])
         (cond
           [(equal? status "ok")
            (define num (decimal-integer (hash-ref j 'num #f)))
            (define den (decimal-integer (hash-ref j 'den #f)))
            (and num den (positive? den)
                 (hasheq 'status status 'fraction (number->string (/ num den))))]
           [(member status '("oversizedDraw" "zeroKeptMass" "zeroConditionedMass"))
            (hasheq 'status status)]
           [else #f]))))

;; Both the parser's structural echo and its exact answer must agree. Object
;; keys are unordered in JSON. Racket's decoded arrays are ordered lists.
(define (compare-opening-check request racket-answer)
  (define (unavailable reason)
    (hasheq 'status "unavailable" 'reason (symbol->string reason) 'racket racket-answer))
  (define override (getenv "PDL_OPENING_EVAL"))
  (cond
    [(equal? override "") (unavailable 'checker-disabled)]
    [else
     (define exe (if override (path->complete-path override) bundled-checker))
     (cond
       [(not (file-exists? exe)) (unavailable 'checker-not-found)]
       [else
        (define response (call-checker exe request))
        (cond
          [(symbol? response) (unavailable response)]
          [else
           (define echo (hash-ref response 'request #f))
           (define lean-answer (decode-answer (hash-ref response 'result #f)))
           (cond
             [(not (and (equal? (hash-ref response 'protocol #f) 1) (hash? echo) lean-answer))
              (unavailable 'invalid-response)]
             [else
              (define mismatch
                (cond [(not (equal? request echo)) "request-mismatch"]
                      [(not (equal? racket-answer lean-answer)) "result-mismatch"]
                      [else #f]))
              (define check
                (hasheq 'status (if mismatch "disagreement" "agreement")
                        'racket racket-answer 'lean lean-answer))
              (if mismatch
                  (hash-set* check 'reason mismatch 'replay (hasheq 'request request 'echo echo))
                  check)])])])]))
