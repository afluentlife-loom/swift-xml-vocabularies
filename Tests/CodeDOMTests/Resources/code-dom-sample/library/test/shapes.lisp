;;;; shapes.lisp — the shapes a reader gets wrong first.
;;;; Dotted tails, keyword heads, (setf NAME) definitions, and constructs
;;;; where a name or a list stands in a definer's own positions.
(in-package #:tally/test)

;;; Dotted tails. A tail the reader makes an atom — ,x ,@x #(…) — and a
;;; backquoted tail stay whole; a tail the reader makes a list splices.
(defparameter *unquoted-tails* `((ka . ,x) (kb . ,@y)))

(defparameter *other-tails* `((kc . #(1 2)) (kd . `z)))

(defparameter *list-tail* '(a . (b c)))

(defparameter *proper-twin* '(a b c))

(defparameter *atom-tail* '(e . f))

;;; A keyword names no operator: a list it heads is data, whatever the
;;; keyword's name.
(defparameter *keyword-heads*
  '((:let "let" ":=" "return") (:let* "a" "b") (:defun "f" "g")
    (:when "w" "x") (:quote "q") (:function "h") (:lambda "l" "m")))

;;; Definer shapes.
(defstruct (point (:constructor make-point (x y)))
  "A point."
  (x 0 :type fixnum)
  y)

(defstruct bare a b)

(defun (setf point-pair) (value point)
  (setf (point-x point) (car value)
        (point-y point) (cdr value)))

(defmethod (setf slot-of) :after (value (object cons))
  value)

(defmacro define-thing (name params supers bindings clauses)
  `(progn
     (defun ,name ,params (let ,bindings (list ,@params)))
     (defclass ,name ,supers ())
     (let (#+sbcl (b 1)) b)
     (case k ,@clauses)))

(defun sequential (a)
  (let* ((b a) (c b))
    (do* ((i 0 (1+ i))) ((> i c)) (print b))))

(defun conditional ()
  #+sbcl (sbcl-only)
  #-sbcl (elsewhere)
  `(a ,(b) ,@(c)))

(deftest scan-counts-words ()
  (is (= 3 (tally:count-words "one two three")))
  (is (equal '() (tally:scan ""))))

(deftest summaries-add-up ()
  (let ((records (list (tally:make-counts :words 2) (tally:make-counts :words 5))))
    (is (= 7 (tally:counts-words (tally::total records))))))
