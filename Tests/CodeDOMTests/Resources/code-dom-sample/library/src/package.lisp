;;;; package.lisp — the packages of TALLY.

(defpackage #:tally
  (:use #:cl)
  (:nicknames #:tly)
  (:import-from #:uiop #:read-file-string #:getenv)
  (:shadow #:count)
  (:export #:scan #:summarise #:count-words
           #:counts #:make-counts #:counts-words #:counts-lines #:counts-chars
           #:report #:csv-report))

(defpackage #:tally/cli
  (:use #:cl #:tally)
  (:local-nicknames (#:a #:alexandria))
  (:export #:main))

(in-package #:tally/cli)

(defun main (&optional (arguments (uiop:command-line-arguments)))
  "Print a summary for each file named in ARGUMENTS."
  (alexandria:when-let ((paths (remove-if #'uiop:directory-pathname-p arguments)))
    (dolist (path paths)
      (format t "~A~%" (tally:summarise (uiop:read-file-string path))))
    (uiop:quit 0)))

(defun environment-width ()
  (let ((value (tally::getenv "COLUMNS")))
    (or (and value (parse-integer value :junk-allowed t)) 80)))
