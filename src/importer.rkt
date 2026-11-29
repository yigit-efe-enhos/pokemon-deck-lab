#lang racket/base
;; Import familiar "quantity name [SET NUMBER]" rows into a draft.
(require racket/list racket/string racket/file
         "errors.rkt" "catalog.rkt" "deck.rkt")
(provide import-deck-file import-deck-text normalize-name)

(define (normalize-name s)
  (define nfd (string-normalize-nfd s))
  (list->string
   (for/list ([ch (in-string nfd)]
              #:when (and (char<=? #\0 (char-downcase ch) #\z)
                          (or (char-alphabetic? ch) (char-numeric? ch))))
     (char-downcase ch))))

(define (printing-choices name-id)
  (string-join
   (for/list ([pid (in-list (name-printings name-id))])
     (format "~a (~a)" pid (or (card-printing (card-or-fail pid)) "no set/number pinned")))
   ", "))

(define (import-deck-text name text source)
  (define by-norm
    (for/hash ([c (in-list (primary-cards))]) (values (normalize-name (card-name c)) (card-name-id c))))
  (for/fold ([d (empty-draft name)])
            ([line (in-list (string-split text "\n"))] [ln (in-naturals 1)])
    (define l (string-trim line))
    (define (fail fmt . args)
      (pdl-fail "~a:~a: ~a" source ln (apply format fmt args)))
    (cond
      [(or (string=? l "") (regexp-match? #rx"^(#|//)" l)) d]
      [(regexp-match? #px"^(?i:pok[eé]mon|trainers?|energy)\\b[^0-9]*[:(]?\\s*[0-9]*\\)?\\s*$" (string-normalize-nfc l)) d]
      [else
       (define m (regexp-match #px"^([0-9]+)\\s+(.+?)(?:\\s+([A-Z][A-Z0-9-]{1,5})\\s+([0-9]+))?$" l))
       (unless m (fail "cannot read row `~a` (expected `quantity name [SET NUMBER]`)" l))
       (define qty (string->number (cadr m)))
       (define nm (caddr m))
       (define setcode (list-ref m 3))
       (define num (list-ref m 4))
       (define name-id (hash-ref by-norm (normalize-name nm) #f))
       (unless name-id (fail "card `~a` is unknown to our ~a catalog slice" nm catalog-date))
       (define pid
         (cond
           [setcode
            (define want (format "~a ~a" setcode num))
            (or (for/first ([p (in-list (name-printings name-id))]
                            #:when (equal? (card-printing (card-or-fail p)) want))
                  p)
                (fail "no printing ~a of ~a in the catalog slice; known: ~a" want nm (printing-choices name-id)))]
           [else
            (define ps (name-printings name-id))
            (when (> (length ps) 1)
              (fail "ambiguous card name ~a: candidate printings: ~a; add `SET NUMBER` to the row" nm (printing-choices name-id)))
            (car ps)]))
       (with-handlers ([exn:pdl? (lambda (e) (fail "~a" (exn-message e)))])
         (deck-add d qty pid))])))

(define (import-deck-file name path)
  (unless (file-exists? path) (pdl-fail "import: file ~a not found" path))
  (import-deck-text name (file->string path) path))
