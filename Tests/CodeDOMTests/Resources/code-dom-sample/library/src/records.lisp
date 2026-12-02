;;;; records.lisp — the counts as records, and the macros that build them.

(in-package #:tally)

;;; The records

(define-record (counts (:conc-name counts-)
                       (:constructor make-counts)
                       (:copier copy-counts)
                       (:predicate counts-p))
  "Words, lines and characters of one input."
  (words 0 :type fixnum)
  (lines 0 :type fixnum)
  (chars 0 :type fixnum)
  (cache nil :equality nil))

(define-record (named-counts (:include counts)
                             (:print-object print-named-counts)
                             (:mode :dev))
  "COUNTS with the name of the input they came from."
  (name "" :type string :read-only t))

(define-record (pair) left right)

(defun print-named-counts (record stream)
  (print-unreadable-object (record stream :type t)
    (format stream "~A: ~D words" (named-counts-name record) (counts-words record))))

(defclass report ()
  ((title :initarg :title :initform "Report" :accessor report-title
          :documentation "Printed above the table.")
   (rows :initform (make-array 0 :adjustable t :fill-pointer t) :reader report-rows))
  (:documentation "A table of named counts, in the order they were added."))

(defclass csv-report (report)
  ((separator :initarg :separator :initform #\,)))

;;; Macros

(defmacro with-counts ((var &rest initargs) &body body)
  "Bind VAR to fresh COUNTS made from INITARGS around BODY."
  `(let ((,var (make-counts ,@initargs)))
     ,@body
     ,var))

(defmacro define-counter (name (text) &body body)
  "Define NAME as a function of TEXT returning a fixnum count."
  (let ((doc (format nil "Count ~(~A~) in TEXT." name)))
    `(progn
       (declaim (ftype (function (string) fixnum) ,name))
       (defun ,name (,text)
         ,doc
         (the fixnum (progn ,@body))))))

(define-counter count-vowels (text)
  (count-if (lambda (char) (find char "aeiou")) text))

(defmacro tally-case (kind &body clauses)
  "CASE over KIND, with an error clause added when none is given."
  `(case ,kind
     ,@clauses
     ,@(unless (assoc 'otherwise clauses)
         `((otherwise (error "no clause for ~S" ,kind))))))

;;; Adding up

(defun add-counts (a b)
  "A new COUNTS holding the sums of A's and B's."
  (make-counts :words (+ (counts-words a) (counts-words b))
               :lines (+ (counts-lines a) (counts-lines b))
               :chars (+ (counts-chars a) (counts-chars b))))

(defun total (records)
  "The sum of RECORDS, a list of COUNTS."
  (let ((sum (make-counts)))
    (dolist (record records sum)
      (setf sum (add-counts sum record)))))

(defun repeat-counts (record times)
  "RECORD added to itself TIMES times."
  (let ((sum (make-counts)))
    (dotimes (i times sum)
      (declare (ignorable i))
      (setf sum (add-counts sum record)))))

(defun counts-from-plist (plist)
  (destructuring-bind (&key (words 0) (lines 0) (chars 0) &allow-other-keys) plist
    (make-counts :words words :lines lines :chars chars)))

(defun split-counts (record)
  (multiple-value-bind (quotient remainder) (floor (counts-words record) 2)
    (values (make-counts :words quotient)
            (make-counts :words (+ quotient remainder)))))

(defun counts-alist (record)
  "RECORD as a dotted alist, the shape a CSV writer wants."
  `((words . ,(counts-words record))
    (lines . ,(counts-lines record))
    (chars . ,(counts-chars record))))

(defun record-key (record)
  (case (type-of record)
    ((named-counts) (named-counts-name record))
    ((counts pair) "")
    (otherwise nil)))

(defun same-counts-p (a b)
  (record= a b))

(defun counts-table ()
  (make-record-table))
