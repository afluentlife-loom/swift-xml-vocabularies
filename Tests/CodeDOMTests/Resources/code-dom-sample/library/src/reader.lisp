;;;; reader.lisp — the scanner: text in, tokens and counts out.

(in-package #:tally)

;;; Conditions and state

(define-condition tally-warning (warning)
  ((where :initarg :where :reader tally-warning-where))
  (:report (lambda (condition stream)
             (format stream "tally: odd input at ~A"
                     (tally-warning-where condition))))
  (:documentation "Signalled for input that is counted, but oddly."))

(defun warn-at (where)
  "Signal a TALLY-WARNING for position WHERE and carry on."
  (warn 'tally-warning :where where))

(defvar *position* 0
  "How far the current scan has read, in characters.")

(defvar *line* 1)

(defparameter *word-constituents* "abcdefghijklmnopqrstuvwxyz'-"
  "Characters that continue a word once one has started.")

(defconstant +tab-width+ 8)

(defstruct token
  (kind :word :type keyword)
  (text "" :type string)
  (start 0 :type fixnum))

(defstruct (scan-state (:conc-name scan-))
  (tokens '())
  (lines 1)
  (chars 0))

(deftype token-kind () '(member :word :number :punctuation :space))

;;; Classifying characters

(defun word-char-p (char)
  "True when CHAR may continue a word."
  (and (characterp char)
       (or (alpha-char-p char)
           (find (char-downcase char) *word-constituents*))))

(defun char-kind (char)
  "The token kind CHAR starts."
  (case char
    ((#\Space #\Tab) :space)
    (#\Newline :newline)
    ((#\( #\) #\[ #\]) :bracket)
    ((#\" #\') :quote)
    ((#\; #\# #\` #\,) :punctuation)
    (otherwise (cond ((digit-char-p char) :number)
                     ((word-char-p char) :word)
                     (t :punctuation)))))

(defun tab-stop (column)
  "The column a tab at COLUMN moves to."
  (* +tab-width+ (1+ (floor column +tab-width+))))

(defun weight (kind)
  "How much a token of KIND counts towards the total."
  (ecase kind
    (:word 1)
    ((:number :punctuation) 0)
    (:space 0)))

(defun level-name (level)
  (ecase level
    (1 "chapter")
    (2 "section")
    (3 "paragraph")))

;;; Scanning

(defun scan (text)
  "Scan TEXT and return its tokens, in order, as a list."
  (let ((state (make-scan-state))
        (start nil))
    (flet ((finish (end)
             (when start
               (push (make-token :text (subseq text start end) :start start)
                     (scan-tokens state))
               (setf start nil))))
      (dotimes (i (length text))
        (let ((char (char text i)))
          (incf (scan-chars state))
          (if (word-char-p char)
              (unless start (setf start i))
              (finish i))
          (when (char= char #\Newline)
            (incf (scan-lines state)))))
      (finish (length text)))
    (nreverse (scan-tokens state))))

(defun scan-lines-of (stream)
  "Every line of STREAM, as a list of strings."
  (loop for line = (read-line stream nil)
        while line
        collect line))

(defun split-key (string)
  "A key of the form NAME=VALUE as two values; VALUE is NIL without `='."
  (let ((at (position #\= string)))
    (if at
        (values (subseq string 0 at) (subseq string (1+ at)))
        (values string nil))))

(defun read-settings (lines)
  "An alist of the NAME=VALUE lines among LINES."
  (let ((settings '()))
    (dolist (line lines (nreverse settings))
      (multiple-value-bind (name value) (split-key line)
        (when value
          (push (cons name value) settings))))))

(defun span-length (span)
  (destructuring-bind (start . end) span
    (- end start)))

(defun count-words (text)
  "How many words TEXT holds."
  (labels ((walk (tokens n)
             (if (null tokens)
                 n
                 (walk (rest tokens)
                       (+ n (weight (token-kind (first tokens))))))))
    (walk (scan text) 0)))

(defun widest (lines)
  "The length of the longest of LINES, with tabs expanded."
  (do* ((rest lines (cdr rest))
        (best 0 (max best (expanded-length (car rest)))))
       ((null (cdr rest)) best)))

(defun expanded-length (line)
  (let* ((column 0))
    (loop for char across (or line "")
          do (setf column (if (char= char #\Tab) (tab-stop column) (1+ column))))
    column))

(defun read-file-text (path)
  "The whole of the file at PATH as a string, or NIL when it is missing."
  (handler-case
      (with-open-file (in path :external-format :utf-8)
        (let ((text (make-string (file-length in))))
          (subseq text 0 (read-sequence text in))))
    (file-error () nil)))

(defun scan-file (path)
  "Scan the file at PATH; a missing file scans as empty text."
  (let ((stream (open path :if-does-not-exist nil)))
    (unwind-protect
         (if stream (scan-lines-of stream) '())
      (when stream (close stream)))))

;;; Describing values — one method per kind of thing

(defgeneric describe-value (value)
  (:documentation "A one-line description of VALUE for a report."))

(defmethod describe-value ((value cons))
  (format nil "a list of ~D" (length value)))

(defmethod describe-value ((value symbol))
  (format nil "the symbol ~A" value))

(defmethod describe-value ((value number))
  (format nil "the number ~A" value))

(defmethod describe-value ((value string))
  (format nil "a string of ~D characters" (length value)))

(defmethod describe-value ((value character))
  (format nil "the character ~S" value))

(defmethod describe-value ((value token))
  (format nil "a ~(~A~) token" (token-kind value)))

(defmethod describe-value ((value t))
  "something else")

(defmethod describe-value :around ((value scan-state))
  (format nil "a scan of ~D lines" (scan-lines value)))

(defun type-label (value)
  (typecase value
    (character "character")
    (float "float")
    (ratio "ratio")
    (number "number")
    (string "string")
    (symbol "symbol")
    (t "other")))

(defun origin-label (kind)
  "Where a component of KIND comes from, in a build plan."
  (case kind
    (asdf:cl-source-file "source")
    (asdf:module "module")
    (uiop::temporary "scratch")
    (otherwise "other")))

(defun report-line (label count)
  "One line of a report: LABEL, padded, then COUNT."
  (let ((width 12))
    (if (> (length label) width)
        (format nil "~A ~D" label count)
        (format nil "~VA ~D" width label count))))

(defun summarise (text)
  "Words, lines and characters of TEXT as a property list."
  (let ((tokens (scan text)))
    (list :words (count-if (lambda (token) (eq (token-kind token) :word)) tokens)
          :lines (1+ (count #\Newline text))
          :chars (length text))))

(defun summarise-file (path)
  "SUMMARISE the file at PATH; NIL when it cannot be read."
  (let ((text (read-file-text path)))
    (when text (summarise text))))

(defun process-all (paths &key (on-error #'warn-at))
  "Summaries for each of PATHS, warning through ON-ERROR for the unreadable."
  (mapcar (lambda (path)
            (or (summarise-file path)
                (progn (funcall on-error path) nil)))
          paths))
