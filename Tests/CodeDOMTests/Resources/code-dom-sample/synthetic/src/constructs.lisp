;;;; constructs.lisp — every construct of the S1 list, for the differential.
;;;; Not meant to load: it is READ, never evaluated.

(in-package #:cl-user)

#| a block comment
   #| nested |# still inside
|#

;;; numbers in every radix and format
(list 0 -0 +5 007 1. 1.5 -0.5 .5 +.5 1e7 9999999.0 1.0e10 1e-3 1e-4 1.5e-5
      1d0 1.5d0 1d-5 123456789d0 1.5s0 1.5f0 1.5l0 1.e5 16777216.0 0.1 3.4028235e38
      1/2 4/2 -6/4 100000000000000001/100000000000000000 1/0
      #x1F #X-ff #b101 #o17 #3r12 #36rZZ #b101/11 #*101 #* #3*1 #R #2x10
      123456789012345678901234567890 1e39 1.5e)

;;; characters
(list #\a #\A #\( #\) #\; #\" #\\ #\Space #\space #\Newline #\Tab #\Return #\Page
      #\Backspace #\Rubout #\Linefeed #\Nul #\Null #\Esc #\U+41 #\u41
      #\GREEK_SMALL_LETTER_LAMDA #\λ #\» #\no-such-name #\x)

;;; strings with escapes
(defvar *s* "a \"quoted\" \\ backslash \n not a newline	tab é ☃" "docstring")

;;; symbols: packages, keywords, uninterned, |quoted|, escapes
(list foo cl:car cl-user::foo :key ::key #:gensym |Mixed Case| |a\|b| a\ b
      pkg:|x y| nil NIL cl:nil () t |NIL| 1+ -> . ..x)

;;; feature expressions, read-eval, labels
(list #+sbcl sbcl-only #-sbcl not-sbcl #+(or sbcl ccl) either #-(and a (not b)) x
      #.(+ 1 2) #1=(a b) #1# #p"/tmp/" #P"x" #S(point :x 1) #C(1 2) #2A((1 2) (3 4))
      #(1 2 3) #'car #'(lambda (x) x) (function car) 'x '(a . b) (quote q))

;;; backquote, comma, splicing, dotted pairs
(defmacro m (a &rest body)
  "Doc."
  (declare (ignorable a))
  `(progn ,a ,@body ,.body (k . ,a) (k . ,@body) (k . #(1)) (k . `x) (a . (b c)) (a . 'b) (a . b)))

;;; definers
(defun (setf foo) (new x) (setf (car x) new))
(defun f () "only a docstring")
(defun g (x &optional (y 1) &key ((:z zz) 2)) (declare (fixnum x)) ;; trailing
  ;; leading comment of the body form
  (let* ((a 1) b (c)) #+sbcl (d 4) (list a b c)))
(defmethod h :around ((x integer) y) (call-next-method))
(defmethod h2 :before :after (x) x)
(defgeneric gen (a b) (:documentation "d") (:method ((a t) b) b))
(defclass point (base mixin) ((x :initarg :x) y #+sbcl (z)) (:documentation "pt"))
(defclass nosupers () ())
(defstruct (pt (:conc-name p-) (:constructor make-pt (x y))) "A point." x (y 0 :type fixnum))
(defstruct simple a b)
(defstruct (,name (:include ,base)) a)
(define-record rec "r" (a 0))
(defpackage "STRING-NAMED" (:use :cl))
(defparameter *p* 10 "doc")
(defconstant +c+ 1)
(deftype small () '(integer 0 10))
(define-condition oops (error) ())
(defvar)
(defun)
(:defun not-a-definer 1)
(foo:defun qualified-definer () 1)

;;; special forms
(cond ((= 1 1) 'a) ,@more #+sbcl (x y) (t 'b) atom-clause)
(case k ((1 2) :a) (#\a :b) ("s" :c) ('q :d) (otherwise :e) (t :f) (:t :g) ,@more)
(typecase x (integer 1))
(if a b)
(if a b c)
(if)
(lambda (a . rest) a)
(flet ((f (x) x)) (f 1))
(loop for x in y collect x)
(do* ((i 0 (1+ i))) ((> i 2)))
(when x y) (unless x y) (and) (or a b) (progn) (block b) (handler-case (f) (error (e) e))
(let (#+sbcl (a 1) ,@more (b 2)) a)
(let ((a 1)) . body)
(nil 1 2)
((lambda (x) x) 1)
("string-headed" 1)
(:keyword-headed 1)
(let) (cond) (case)
