;;;; tools/code-dom-oracle.lisp — the CL code-dom of Lisp source files, as
;;;; the CANONICAL XML the Swift CodeDOM reader is compared against.
;;;;
;;;; DEVELOPMENT TIME ONLY, driven by tools/code-dom-oracle.sh: it loads
;;;; into a cold engine image (cl-xml-vocabularies/code-dom); the Swift
;;;; package never runs it and never needs SBCL. Paths are relative to a
;;;; ROOT and are the file's @path, so the oracle does not depend on where
;;;; the checkout lives.
;;;;
;;;; THE CANONICAL FORM. The XDM view (NAV:CHILD-NODES, the mixed content
;;;; the projection makes) written by this file's own few lines, because
;;;; the comparison must be of the TREE, and the same few lines are
;;;; written again in Swift (CodeDOMXML.swift):
;;;;   - no XML declaration; the document's one element is `file';
;;;;   - attributes SORTED by name (XDM attribute order is
;;;;     implementation-dependent; the builder's alist is push order);
;;;;   - an element with no children is <x/>;
;;;;   - text: & < > escaped, and CR as &#13; (so a re-parse keeps it);
;;;;   - attribute values: & < > " escaped, TAB LF CR as &#9; &#10; &#13;;
;;;;   - a character XML 1.0 cannot carry (C0 controls but TAB LF CR) as
;;;;     &#xN; — unambiguous, though not well-formed: it is a value of the
;;;;     tree, and hiding it would be the lossy choice;
;;;;   - a comment as <!--…--> with its text VERBATIM. A Lisp comment
;;;;     holding `--' makes that ill-formed XML; the count is reported.
;;;; One file per census file, at OUT-DIR/<path>.xml, and an index
;;;; OUT-DIR/census.tsv: path, status (ok | warned | refused), warnings,
;;;; milliseconds to build.

(defpackage #:code-dom-oracle
  (:use #:cl)
  (:local-nicknames (#:cd #:cl-xml-vocabularies/code-dom)
                    (#:nav #:cl-xml-vocabularies/dom))
  (:export #:run #:census #:canonical-xml))

(in-package #:code-dom-oracle)

(defun census ()
  "Every .lisp and .asd under src/, test/, tools/ of *DEFAULT-PATHNAME-DEFAULTS*,
   and its root .asd files, as relative path strings, sorted."
  (let ((out '()))
    (dolist (dir '("src/" "test/" "tools/"))
      (dolist (ext '("lisp" "asd"))
        (dolist (p (directory (merge-pathnames (format nil "~a**/*.~a" dir ext)
                                               *default-pathname-defaults*)))
          (push (enough-namestring p (truename *default-pathname-defaults*)) out))))
    (dolist (p (directory (merge-pathnames "*.asd" *default-pathname-defaults*)))
      (push (enough-namestring p (truename *default-pathname-defaults*)) out))
    (sort (remove-duplicates out :test #'string=) #'string<)))

(defun xml-char-ok-p (c)
  (let ((code (char-code c)))
    (or (= code 9) (= code 10) (= code 13) (>= code 32))))

(defun write-escaped (s stream attribute-p)
  (loop for c across s
        do (case c
             (#\& (write-string "&amp;" stream))
             (#\< (write-string "&lt;" stream))
             (#\> (write-string "&gt;" stream))
             (#\" (if attribute-p (write-string "&quot;" stream) (write-char c stream)))
             (#\Tab (if attribute-p (write-string "&#9;" stream) (write-char c stream)))
             (#\Newline (if attribute-p (write-string "&#10;" stream) (write-char c stream)))
             (#\Return (write-string "&#13;" stream))
             (t (if (xml-char-ok-p c)
                    (write-char c stream)
                    (format stream "&#x~X;" (char-code c)))))))

(defvar *dash-comments* 0)

(defun write-node (n stream)
  (ecase (nav:node-type n)
    (:document (dolist (c (nav:child-nodes n)) (write-node c stream)))
    (:element
     (let ((attrs (sort (mapcar (lambda (a) (cons (nav:local-name a) (nav:string-value a)))
                                (nav:attributes n))
                        #'string< :key #'car))
           (kids (nav:child-nodes n)))
       (format stream "<~a" (nav:local-name n))
       (dolist (a attrs)
         (format stream " ~a=\"" (car a))
         (write-escaped (cdr a) stream t)
         (write-char #\" stream))
       (if (null kids)
           (write-string "/>" stream)
           (progn (write-char #\> stream)
                  (dolist (c kids) (write-node c stream))
                  (format stream "</~a>" (nav:local-name n))))))
    (:text (write-escaped (nav:string-value n) stream nil))
    (:comment
     (let ((s (nav:string-value n)))
       (when (or (search "--" s) (and (plusp (length s)) (char= #\- (char s (1- (length s))))))
         (incf *dash-comments*))
       (write-string "<!--" stream)
       (write-string s stream)
       (write-string "-->" stream)))))

(defun canonical-xml (document)
  (with-output-to-string (s) (write-node document s)))

(defun run (out-dir &key root files)
  "Write OUT-DIR/<path>.xml for each of FILES (default: the CENSUS of ROOT),
   relative to ROOT (default: the current directory), and OUT-DIR/census.tsv."
  (let* ((*default-pathname-defaults* (if root (uiop:ensure-directory-pathname root)
                                          *default-pathname-defaults*))
         (files (or files (census)))
         (out-dir (uiop:ensure-directory-pathname out-dir))
         (rows '()) (*dash-comments* 0))
    (dolist (path files)
      (let ((warnings '()) (t0 (get-internal-real-time)) xml status)
        (handler-case
            (handler-bind ((warning (lambda (w) (push (remove #\Newline (princ-to-string w)) warnings)
                                      (muffle-warning w))))
              (setf xml (canonical-xml (cd:file-document path))
                    status (if warnings "warned" "ok")))
          (error (e) (setf status "refused") (push (remove #\Newline (princ-to-string e)) warnings)))
        (let ((ms (round (* 1000 (- (get-internal-real-time) t0)) internal-time-units-per-second)))
          (when xml
            (let ((target (merge-pathnames (concatenate 'string path ".xml") out-dir)))
              (ensure-directories-exist target)
              (with-open-file (o target :direction :output :if-exists :supersede
                                        :external-format :utf-8)
                (write-string xml o))))
          (push (list path status ms (format nil "~{~a~^ | ~}" (reverse warnings))) rows))))
    (with-open-file (o (merge-pathnames "census.tsv" out-dir) :direction :output
                                                              :if-exists :supersede
                                                              :external-format :utf-8)
      (format o "path	status	ms	warnings~%")
      (dolist (r (reverse rows)) (format o "~{~a~^	~}~%" r)))
    (format t "~&ORACLE ~d files: ~d ok, ~d warned, ~d refused; ~d comment(s) holding --~%"
            (length rows)
            (count "ok" rows :key #'second :test #'string=)
            (count "warned" rows :key #'second :test #'string=)
            (count "refused" rows :key #'second :test #'string=)
            *dash-comments*)
    (length rows)))
