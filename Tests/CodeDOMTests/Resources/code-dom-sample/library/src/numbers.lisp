;;;; numbers.lisp — constants and tables, written in every syntax the
;;;; reader has for them.

(in-package #:tally)

#|
  The tables below are data, not logic. Each is written the way a
  person would write it, so this file reads every literal syntax:
  #| nested block comments |# included.
|#

;;; Numbers, in every radix

(defparameter *limits*
  (list 0 -1 +42 007 1. 123456789012345678901234567890
        3/4 -6/8 4/2
        1.5 -0.25 .5 6.02e23 1e7 1.0d0 2.5f-3 1.0s0 1.0l0
        #b1011 #B-101 #o777 #O17 #x1F #XfF #3r12 #36rZZ #2r1/11)
  "A list of numbers that exercises each reader syntax.")

(defconstant +read-time-width+ #.(* 8 10)
  "Computed when the file is read, never by the code DOM.")

(defparameter *radixes* #(2 8 10 16 36))

(defparameter *matrix* #2A((1 0) (0 1)))

(defparameter *bits* #*10110)

(defparameter *complex* #C(1 -2))

(defparameter *home* #P"/tmp/tally/")

;;; Characters and strings

(defparameter *separators*
  (list #\Space #\Tab #\Newline #\Return #\Page #\Backspace #\Rubout
        #\Nul #\Esc #\a #\A #\( #\) #\; #\" #\\ #\| #\#
        #\U+41 #\LATIN_SMALL_LETTER_E_WITH_ACUTE #\é)
  "Every character that ends a word.")

(defparameter *quoting*
  (list "plain"
        "with \"quotes\" inside"
        "a backslash \\ and an escaped \a letter"
        "two
lines"
        "")
  "Strings whose escapes the reader removes.")

(defun banner (title)
  "TITLE between two rules of `=' — the backquote here is text."
  (format nil "~&~V,,,'=A~%~A~%~V,,,'=A~%"
          (length title) "" title (length title) ""))

;;; Symbols written with bars and escapes

(defparameter *odd-names*
  (list '|Mixed Case| '|with space| 'back\ slash 'tally::|internal one|
        :|Keyword Bar| '#:uninterned '|| 'a\(b))

;;; Feature expressions

(defparameter *line-ending*
  #+(or windows win32) (format nil "~C~C" #\Return #\Linefeed)
  #-(or windows win32) (string #\Newline))

(defun native-width ()
  #+(and sbcl 64-bit) 64
  #+(and sbcl (not 64-bit)) 32
  #-sbcl most-positive-fixnum)

#+(not tally-no-docs)
(defparameter *documented* t)

;;; Read-time references

(defparameter *cycle* '#1=(a b . #1#))

(defparameter *shared* '(#2=(x) #2#))

(defparameter *structure* '#S(token :kind :word :text "w" :start 0))
