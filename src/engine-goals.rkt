#lang racket/base
;; Placeholder: opening-turn engine goals are added in the engine milestone.
(provide make-engine-state engine-goal? solve-engine-goal)
(define (make-engine-state) (make-hasheq))
(define (engine-goal? f n) #f)
(define (solve-engine-goal . _) '())
