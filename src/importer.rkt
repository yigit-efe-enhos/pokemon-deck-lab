#lang racket/base
;; Import tournament-style decklists: "quantity name [SET NUMBER]" rows (the format
;; Limitless and the Pokémon TCG Live export use). Printings are resolved
;; explicitly from set code + collector number; bare names are accepted only when
;; they are unambiguous; every failure names the row and says how to fix it.
(require racket/list racket/string racket/file
         "errors.rkt" "catalog.rkt" "deck.rkt")
(provide import-deck-file import-deck-text normalize-name name-lookup levenshtein)

(define (normalize-name s)
  (define nfd (string-normalize-nfd s))
  (list->string
   (for/list ([ch (in-string nfd)]
              ;; the gender signs are part of a name (Nidoran♀ is not Nidoran♂); other symbols are not
              #:when (or (memv ch '(#\u2640 #\u2642))
                         (and (char<=? #\0 (char-downcase ch) #\z)
                              (or (char-alphabetic? ch) (char-numeric? ch)))))
     (char-downcase ch))))

;; normalized display name -> name-id, for the CURRENT catalog; cached per catalog value
(define lookup-cache (make-weak-hasheq))
(define energy-letters '(("grass" . "g") ("fire" . "r") ("water" . "w") ("lightning" . "l")
                         ("psychic" . "p") ("fighting" . "f") ("darkness" . "d") ("metal" . "m")))

(define (build-name-table)
  (define h (make-hash))
  (define (put! key nid [prefer? #f])
    (define old (hash-ref h key #f))
    (when (or (not old) prefer?) (hash-set! h key nid)))
  ;; names of legal cards win a normalization collision (e.g. "Absol ex" vs "Absol-EX")
  (for ([c (in-list (primary-cards))])
    (put! (normalize-name (card-name c)) (card-name-id c) (card-legal? c)))
  ;; Basic Energy aliases: "Fire Energy", "Basic Fire Energy", "Basic {R} Energy"
  (for ([c (in-list (primary-cards))] #:when (and (basic-energy? c) (card-energy-type c)))
    (define ty (symbol->string (card-energy-type c)))
    (define letter (cdr (or (assoc ty energy-letters) (cons ty ty))))
    (for ([alias (list (format "~a energy" ty) (format "basic ~a energy" ty)
                       (format "basic ~a energy" letter) (format "~a energy" letter))])
      (put! (normalize-name alias) (card-name-id c) #t)))   ; in a decklist "Darkness Energy" means the Basic
  h)

(define (name-lookup s)
  (define tbl (or (hash-ref lookup-cache (current-catalog) #f)
                  (let ([t (build-name-table)]) (hash-set! lookup-cache (current-catalog) t) t)))
  (or (hash-ref tbl (normalize-name s) #f)
      ;; "Boss's Orders (Ghetsis)": a printing label after the card name is not part of the name
      (let ([m (regexp-match #px"^(.*\\S)\\s*\\([^)]*\\)\\s*$" s)])
        (and m (hash-ref tbl (normalize-name (cadr m)) #f)))))

;; suggestions for an unknown name: names that contain, or are contained in, the typed text,
;; else the closest by edit distance
(define (levenshtein a b)
  (define la (string-length a)) (define lb (string-length b))
  (define prev (build-vector (add1 lb) values))
  (for ([i (in-range 1 (add1 la))])
    (define cur (make-vector (add1 lb) i))
    (for ([j (in-range 1 (add1 lb))])
      (vector-set! cur j (min (add1 (vector-ref prev j)) (add1 (vector-ref cur (sub1 j)))
                              (+ (vector-ref prev (sub1 j)) (if (char=? (string-ref a (sub1 i)) (string-ref b (sub1 j))) 0 1)))))
    (set! prev cur))
  (vector-ref prev lb))
(define (suggest s)
  (define k (normalize-name s))
  (define scored
    (for/list ([c (in-list (primary-cards))])
      (define n (normalize-name (card-name c)))
      (cons (cond [(and (> (string-length k) 3) (or (string-contains? n k) (string-contains? k n))) 0]
                  [else (levenshtein k n)])
            (card-name c))))
  (define best (sort scored < #:key car))
  (for/list ([b (in-list (take best (min 3 (length best))))]
             #:when (<= (car b) (max 1 (quotient (string-length k) 4)))
             #:when (> (string-length (normalize-name (cdr b))) 3))
    (cdr b)))

(define code-rx #px"^[A-Z0-9][A-Z0-9-]{1,7}$")
(define num-rx #px"^[A-Za-z]{0,5}[0-9]+[A-Za-z]?$")
;; a letter-only collector number (Mew 30C R) is accepted only after a known set code, so a word
;; ending a card name is never mistaken for one
(define letter-num-rx #px"^[A-Za-z]{1,5}$")
(define header-rx #px"^(?i:pok[eé]mon|trainers?|energy|total cards)\\b[^0-9]*[:(]?\\s*[0-9]*\\)?\\s*$")

(define (cand-text name-id)
  (printing-candidates name-id))

;; Import a decklist. Every row is resolved independently: all failing rows are reported
;; together (a pasted list can have several), and nothing is bound unless every row is
;; accepted. An explicitly named printing is never replaced by another one. Rows naming
;; an ineligible printing are rejected before they reach the draft.
(define (import-deck-text name text source #:notes [notes-box #f]
                         #:details [details-box #f])
  (define notes '())
  (define details '())
  (define errors '())
  (define (note! ln #:correction [correction #f] fmt . args)
    (define message (apply format fmt args))
    (when notes-box
      (set! notes (cons (format "~a:~a: note: ~a" source ln message) notes)))
    (when details-box
      (define note (hasheq 'line ln 'message message))
      (set! details (cons (if correction (hash-set note 'correction correction) note) details))))
  (define d
    (for/fold ([d (empty-draft name)])
              ([line (in-list (string-split text "\n" #:trim? #f))] [ln (in-naturals 1)])
      (define l (string-trim line))
      (define (fail fmt . args)
        (pdl-fail "~a:~a: `~a`: ~a" source ln l (apply format fmt args)))
      (with-handlers ([exn:pdl? (lambda (e) (set! errors (cons (exn-message e) errors)) d)])
        (cond
          [(or (string=? l "") (regexp-match? #rx"^(#|//)" l)) d]
          [(regexp-match? header-rx (string-normalize-nfc l)) d]
          [else
           (define m (regexp-match #px"^([0-9]+)\\s+(.+)$" l))
           (unless m (fail "cannot read this row. Fix: write it as `quantity name SET number`, e.g. `4 Dreepy TWM 128`"))
           (define qty (string->number (cadr m)))
           (when (< qty 1) (fail "quantity must be at least 1"))
           (define toks (string-split (caddr m)))
           (define has-pair?
             (and (>= (length toks) 3)
                  (regexp-match? code-rx (list-ref toks (- (length toks) 2)))
                  (or (regexp-match? num-rx (list-ref toks (- (length toks) 1)))
                      (and (regexp-match? letter-num-rx (list-ref toks (- (length toks) 1)))
                           (known-set-code? (list-ref toks (- (length toks) 2)))))))
           (define name-part (if has-pair? (string-join (take toks (- (length toks) 2)) " ") (string-join toks " ")))
           (define code (and has-pair? (list-ref toks (- (length toks) 2))))
           (define num (and has-pair? (list-ref toks (- (length toks) 1))))
           (define name-id (name-lookup name-part))
           (define whole-id (and has-pair? (name-lookup (caddr m))))
           (define pid
             (cond
               [(and has-pair? (pair? (find-by-code-number code num)))
                (define keys (find-by-code-number code num))
                ;; the printing named by SET NUMBER decides; the row's name must be that card's name (same canonical
                ;; name, or the same name once spacing/punctuation is ignored: "Dialga-EX" vs "Dialga ex" normalize alike)
                (define hits (filter (lambda (k)
                                       (define cc (card-or-fail k))
                                       (or (and name-id (eq? (card-name-id cc) name-id))
                                           (equal? (normalize-name (card-name cc)) (normalize-name name-part))))
                                     keys))
                (cond
                  [(= 1 (length hits)) (car hits)]
                  [(> (length hits) 1) (fail "~a ~a matches several printings (~a). Fix: report this row's set/number" code num (string-join (map symbol->string hits) ", "))]
                  [name-id
                   (define printed-names (string-join (map (lambda (k) (card-name (card-or-fail k))) keys) " / "))
                   (fail "~a ~a is ~a, not ~a. Fix: correct the set code/number for ~a, or use the printed name ~a with ~a ~a"
                         code num printed-names name-part name-part printed-names code num)]
                  [(= 1 (length keys))
                   (define resolved (card-name (card-or-fail (car keys))))
                   (note! ln #:correction (hasheq 'original name-part 'resolved resolved
                                                 'printing (format "~a ~a" code num) 'row line)
                          "name `~a` is unknown, but ~a ~a identifies exactly one printing: using ~a"
                          name-part code num resolved)
                   (car keys)]
                  [else (fail "~a ~a is ambiguous and `~a` is not a known card name. Fix: check the name spelling" code num name-part)])]
               [has-pair?
                ;; explicit printing the catalog does not hold: say which part is unknown; never substitute
                (cond
                  [(not (known-set-code? code))
                   (fail "unknown set code ~a: it is not a set in the ~a catalog. Fix: check the code (PTCGL codes such as TWM, MEG, ASC, PR-SV)" code catalog-date)]
                  [else
                   (fail "unknown printing: ~a has no card numbered ~a in the ~a catalog snapshot or its verified supplement, so its eligibility is unknown (the printing may be a promo the sources lack). Fix: check the number~a"
                         code num catalog-date
                         (if name-id (format ", or give an eligible printing of ~a: ~a" (card-name (lookup-name name-id)) (cand-text name-id)) ""))])]
               [else
                (define nid (or name-id (name-lookup (string-join toks " "))))
                (unless nid
                  (define sug (suggest name-part))
                  (fail "unknown card name. Fix: check the spelling~a"
                        (if (null? sug) "" (format " (did you mean: ~a?)" (string-join sug ", ")))))
                (define ps (name-printings nid))
                (define legal (filter (lambda (p) (card-legal? (card-or-fail p))) ps))
                (cond
                  [(= 1 (length ps)) (car ps)]
                  [(and (eq? (card-subcategory (lookup-name nid)) 'basic-energy) (pair? legal))
                   ;; a bare Basic Energy name names no printing; the designated eligible one is used and said so
                   (define dp (designated-printing nid))
                   (note! ln "bare Basic Energy name: using ~a (~a); name a set and number to choose another" dp (card-printing (card-or-fail dp)))
                   dp]
                  [(= 1 (length legal))
                   (note! ln "`~a` has ~a printings but only ~a is Standard-eligible; using it" (card-name (lookup-name nid)) (length ps) (car legal))
                   (car legal)]
                  [else
                   (fail "ambiguous card name ~a: ~a printings exist: ~a. Fix: add the set code and number, e.g. `~a ~a ~a ~a`"
                         (card-name (lookup-name nid)) (length ps) (cand-text nid)
                         qty (card-name (lookup-name nid))
                         (let ([c (lookup-name nid)]) (or (card-set-code c) "SET")) (let ([c (lookup-name nid)]) (or (card-number c) "NUMBER")))])]))
           (with-handlers ([exn:pdl? (lambda (e) (fail "~a" (exn-message e)))])
             (deck-add d qty pid))]))))
  (when notes-box (set-box! notes-box (reverse notes)))
  (when details-box (set-box! details-box (reverse details)))
  (cond
    [(null? errors) d]
    [(null? (cdr errors)) (raise (exn:pdl (car errors) (current-continuation-marks)))]
    [else (raise (exn:pdl (format "~a rows failed; nothing was imported:\n  ~a" (length errors)
                                  (string-join (reverse errors) "\n  "))
                          (current-continuation-marks)))]))

(define (import-deck-file name path #:notes [notes-box #f] #:label [label #f])
  (unless (file-exists? path) (pdl-fail "import: file ~a not found; give a path relative to where you run pdl, or an absolute one" path))
  (import-deck-text name (file->string path) (or label path) #:notes notes-box))
