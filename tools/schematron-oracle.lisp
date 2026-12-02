;;;; tools/schematron-oracle.lisp — the CL engine's Schematron answers, as
;;;; the ORACLE the Swift Schematron target is checked against.
;;;;
;;;; DEVELOPMENT TIME ONLY, driven by tools/schematron-oracle.sh: it loads
;;;; into a cold engine image (cl-xml-vocabularies/schematron, plus
;;;; cl-xml-vocabularies/relaxng for the editions) and runs the engine's
;;;; own test drivers (test/schematron/driver.lisp, editions.lisp). The
;;;; Swift package never runs it and never needs SBCL.
;;;;
;;;; What it writes, under OUT-DIR:
;;;;   cases.tsv     one row per (suite, case, schema): the CL outcome
;;;;                 (valid | invalid | error | crash), the refusing stage
;;;;                 for an error, the SVRL's counts of fired-rule,
;;;;                 failed-assert and successful-report, and the case's
;;;;                 verdict under driver.lisp's RUN-CASE (pass | fail).
;;;;   findings.tsv  one row per svrl:failed-assert / successful-report of
;;;;                 each schema row, in SVRL order: KIND LOCATION TEST ID
;;;;                 ROLE FLAG SEVERITY TEXT (svrl:text's string value, tab
;;;;                 newline and backslash escaped) — so a difference names
;;;;                 a finding, not a count.
;;;;   editions.tsv  per edition transition and schema, the elements whose
;;;;                 simplified RELAX NG model was added, removed or
;;;;                 changed (editions.lisp's TRANSITION) — the half of the
;;;;                 editions check that needs a RELAX NG reader.
;;;;   stages/       with :STAGES T, every stage's output per schema
;;;;                 (k.include.xml, k.expand.xml, k.xsl, k.svrl.xml):
;;;;                 the generated stylesheets the inventory reads.

(defpackage #:schematron-oracle
  (:use #:cl)
  (:local-nicknames (#:nav #:cl-xml-vocabularies/dom)
                    (#:sch #:cl-xml-vocabularies/schematron)
                    (#:sc #:schematron-conformance)
                    (#:se #:schematron-editions)
                    (#:xslt #:cl-xml-vocabularies/xslt))
  (:export #:run))

(in-package #:schematron-oracle)

(defun count-svrl (svrl name)
  (let ((n 0))
    (labels ((walk (x)
               (when (and (eq (nav:node-type x) :element)
                          (string= (nav:namespace-uri x) "http://purl.oclc.org/dsdl/svrl")
                          (string= (nav:local-name x) name))
                 (incf n))
               (mapc #'walk (nav:child-nodes x))))
      (walk svrl))
    n))

(defun svrl-children (n name)
  (remove-if-not (lambda (c) (and (eq (nav:node-type c) :element)
                                  (string= (nav:namespace-uri c) "http://purl.oclc.org/dsdl/svrl")
                                  (string= (nav:local-name c) name)))
                 (nav:child-nodes n)))

(defun escape (s)
  (with-output-to-string (o)
    (loop for c across s
          do (case c (#\Tab (write-string "\\t" o)) (#\Newline (write-string "\\n" o))
                   (#\\ (write-string "\\\\" o)) (t (write-char c o))))))

(defun findings (svrl)
  "(KIND LOCATION TEST ID ROLE FLAG SEVERITY TEXT) per finding, in SVRL order."
  (let ((out '()))
    (labels ((walk (x)
               (dolist (c (nav:child-nodes x))
                 (when (and (eq (nav:node-type c) :element)
                            (string= (nav:namespace-uri c) "http://purl.oclc.org/dsdl/svrl"))
                   (let ((kind (nav:local-name c)))
                     (if (member kind '("failed-assert" "successful-report") :test #'string=)
                         (push (list kind
                                     (or (sc::attr c "location") "") (or (sc::attr c "test") "")
                                     (or (sc::attr c "id") "") (or (sc::attr c "role") "")
                                     (or (sc::attr c "flag") "") (or (sc::attr c "severity") "")
                                     (escape (apply #'concatenate 'string
                                                    (mapcar #'nav:string-value (svrl-children c "text")))))
                               out)
                         (walk c)))))))
      (walk svrl))
    (nreverse out)))

(defvar *findings* '() "(SUITE CASE SCHEMA . FINDING) rows, newest first.")

(defun save (dir name node)
  (when dir (sc::write-file dir name node)))

(defvar *current* '() "The schema row being run: :SVRL once it validated.")

(defun schema-row (path instance phase parameters stages k)
  "(OUTCOME STAGE FIRED FAILED REPORTS) for one schema, as driver.lisp
   decides OUTCOME; with STAGES, each stage's output saved there."
  (handler-case
      (let* ((included (sch::run-stage :include (sch::as-document path)))
             (expanded (progn (save stages (format nil "~d.include.xml" k) included)
                              (sch::run-stage :expand included)))
             (xsl (progn (save stages (format nil "~d.expand.xml" k) expanded)
                         (sch::run-stage :compile expanded (list (cons "phase" phase)))))
             (compiled (progn (save stages (format nil "~d.xsl" k) xsl)
                              (sch::refusing-as :generated (xslt:compile-stylesheet xsl))))
             (svrl (sch:validate compiled instance :parameters parameters)))
        (save stages (format nil "~d.svrl.xml" k) svrl)
        (setf (getf *current* :svrl) svrl)
        (list (if (sch:svrl-valid-p svrl) "valid" "invalid") ""
              (count-svrl svrl "fired-rule") (count-svrl svrl "failed-assert")
              (count-svrl svrl "successful-report")))
    (sch:schematron-error (e) (list "error" (string-downcase (sch:schematron-error-stage e)) 0 0 0))
    (error () (list "crash" "" 0 0 0))))

(defun case-rows (suite file work stages-root)
  (let* ((tc (first (sc::elements (nav:parse-file-with-base-uri file))))
         (id (sc::attr tc "id"))
         (dir (uiop:ensure-directory-pathname (merge-pathnames id work)))
         (docs (sc::child tc "documents"))
         (primary (sc::child docs "primary"))
         (schemas (sc::child tc "schemas"))
         (phase (or (sc::attr schemas "phase") ""))
         (parameters (loop for p in (sc::elements tc)
                           when (and (string= (nav:local-name p) "parameter")
                                     (string= (nav:namespace-uri p) sc::+x+))
                             collect (cons (sc::attr p "name") (sc::attr p "value"))))
         (stages (and stages-root (uiop:ensure-directory-pathname
                                   (merge-pathnames (format nil "~a/~a/" suite id) stages-root))))
         (verdict (string-downcase (sc::run-case tc work)))
         (instance (merge-pathnames (sc::attr primary "filename") dir)))
    ;; run-case wrote the case's files — but it stops at the first schema
    ;; that misses the expectation, leaving later schema-K.sch unwritten:
    ;; each schema is written again here, then recorded
    (loop for s in (sc::elements schemas) for k from 1
          collect (let* ((*current* (list :svrl nil))
                         (row (schema-row (sc::write-file dir (format nil "schema-~d.sch" k) s)
                                          instance phase parameters stages k)))
                    (let ((svrl (getf *current* :svrl)))
                      (when svrl
                        (dolist (f (findings svrl)) (push (list* suite id k f) *findings*))))
                    (list* suite id k verdict row)))))

(defun run (out-dir &key stages)
  (let* ((out (uiop:ensure-directory-pathname out-dir))
         (here (make-pathname :name nil :type nil :defaults (asdf:system-relative-pathname
                                                             :cl-xml-vocabularies "test/schematron/")))
         (work (merge-pathnames "schematron-oracle/" (uiop:temporary-directory)))
         (rows '()))
    (setf *findings* '())
    (ensure-directories-exist out)
    (dolist (suite '("conformance" "cases-2025"))
      (dolist (f (sort (directory (merge-pathnames (format nil "~a/**/*.xml" suite) here))
                       #'string< :key #'namestring))
        (setf rows (append rows (case-rows suite f work (and stages (merge-pathnames "stages/" out)))))))
    (with-open-file (o (merge-pathnames "cases.tsv" out) :direction :output :if-exists :supersede
                                                         :external-format :utf-8)
      (format o "suite	case	schema	verdict	outcome	stage	fired	failed	reports~%")
      (dolist (r rows) (format o "~{~a~^	~}~%" r)))
    (with-open-file (o (merge-pathnames "findings.tsv" out) :direction :output :if-exists :supersede
                                                            :external-format :utf-8)
      (format o "suite	case	schema	kind	location	test	id	role	flag	severity	text~%")
      (dolist (r (reverse *findings*)) (format o "~{~a~^	~}~%" r)))
    (with-open-file (o (merge-pathnames "editions.tsv" out) :direction :output :if-exists :supersede
                                                            :external-format :utf-8)
      (format o "schema	from	to	added	removed	changed~%")
      (loop for (from to) on se::*editions* while to
            do (dolist (schema se::*schemas*)
                 (multiple-value-bind (added removed changed) (se:transition from to schema)
                   (format o "~a	~a	~a	~{~a~^ ~}	~{~a~^ ~}	~{~a~^ ~}~%"
                           schema from to added removed changed)))))
    (format t "~&schematron-oracle: ~d schema rows, ~d cases~%" (length rows)
            (length (remove-duplicates rows :key #'second :test #'string=)))))
