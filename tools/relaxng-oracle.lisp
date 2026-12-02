;;;; tools/relaxng-oracle.lisp — the CL engine's RELAX NG verdicts, per
;;;; check, as the ORACLE the Swift RelaxNG target is compared against.
;;;;
;;;; DEVELOPMENT TIME ONLY, driven by tools/relaxng-oracle.sh: it loads into a
;;;; cold engine image with test/relaxng/driver.lisp and compact-driver.lisp
;;;; already loaded, and asks the SAME questions those drivers ask, one row
;;;; per check, so a difference names a case rather than a total. The Swift
;;;; package never runs it and never needs SBCL.
;;;;
;;;; spectest rows:  CASE  KIND  N  ANSWER  SECTION
;;;;   KIND incorrect | correct (the schema), valid | invalid (instance N of
;;;;   that kind, 1-based); ANSWER rejected | accepted for a schema, valid |
;;;;   invalid for an instance, crashed for either; SECTION the schema
;;;;   error's section when rejected, else empty.
;;;; compacttest rows:  CASE  KIND  PASS
;;;;   KIND as compact-driver.lisp tallies it (incorrect, correct,
;;;;   equivalent, parse-equivalent); PASS t | nil.

(defpackage #:relaxng-oracle
  (:use #:cl)
  (:local-nicknames (#:nav #:cl-xml-vocabularies/dom) (#:rng #:cl-xml-vocabularies/relaxng)
                    (#:st #:relaxng-spectest) (#:ct #:relaxng-compacttest))
  (:export #:spectest #:compacttest))

(in-package #:relaxng-oracle)

(defun row (out &rest fields) (format out "~{~a~^	~}~%" fields))

(defun one-line (s) (substitute #\Space #\Tab (substitute #\Space #\Newline s)))

(defun spectest (suite out-file)
  (let ((doc (nav:parse-xml (uiop:read-file-string suite :external-format :utf-8))))
    (with-open-file (out out-file :direction :output :if-exists :supersede :external-format :utf-8)
      (format out "# relaxng-oracle spectest: CASE KIND N ANSWER SECTION~%")
      (loop for tc in (st::test-cases doc) for k from 1
            do (let* ((rng:*resolver* (st::resolver (st::resources tc)))
                      (incorrect (first (st::named tc "incorrect")))
                      (correct (first (st::named tc "correct"))))
                 (flet ((compile-it (el)
                          (handler-case (values (rng:compile-schema (st::first-element el)) "accepted" "")
                            (rng:schema-error (e) (values nil "rejected" (rng::schema-error-section e)))
                            (error (e) (values nil "crashed" (one-line (princ-to-string e)))))))
                   (cond
                     (incorrect (multiple-value-bind (s answer section) (compile-it incorrect)
                                  (declare (ignore s))
                                  (row out k "incorrect" 1 answer section)))
                     (correct
                      (multiple-value-bind (start answer section) (compile-it correct)
                        (row out k "correct" 1 answer section)
                        (when start
                          (dolist (kind '("valid" "invalid"))
                            (loop for v in (st::named tc kind) for n from 1
                                  do (row out k kind n
                                          (handler-case (if (rng:validate start (st::first-element v)) "valid" "invalid")
                                            (error () "crashed"))
                                          "")))))))))))))

(defun compact-verdict (tc)
  "(values KIND PASS) for one testCase: COMPACT-DRIVER:RUN's loop body,
   restated per case because RUN reports only totals and FAIL lines."
  (let* ((compact (first (ct::named tc "compact")))
         (xml (first (ct::named tc "xml")))
         (c-correct (first (ct::named compact "correct")))
         (c-incorrect (first (ct::named compact "incorrect")))
         (rng:*resolver* (rng::compact-resolver (ct::resolver (ct::resources compact t)))))
    (flet ((xml-side () (ct::xml-side-resolver (ct::resources xml nil) (ct::resources compact t))))
      (cond
        (c-incorrect
         (values "incorrect"
                 (handler-case (progn (rng::compile-compact (nav:string-value c-incorrect)) nil)
                   (rng:schema-error () t)
                   (error () nil))))
        (c-correct
         (let* ((text (nav:string-value c-correct))
                (root (handler-case (rng::compact-root text) (error () :rejected))))
           (cond
             ((eq root :rejected) (values "correct" nil))
             ((null xml) (values "correct" t))
             (t (let* ((sig (handler-case (rng::schema-signature root) (error () '(:rejected))))
                       (x-correct (first (ct::named xml "correct")))
                       (xsig (let ((rng:*resolver* (xml-side)))
                               (handler-case (rng::schema-signature (ct::first-element x-correct))
                                 (error () '(:xml-rejected))))))
                  (if (and (eq (first sig) :rejected) (eq (first xsig) :xml-rejected))
                      (let ((p (ct::parse-signature root))
                            (xp (let ((rng:*resolver* (xml-side))) (ct::parse-signature (ct::first-element x-correct)))))
                        (values "parse-equivalent" (and (equal p xp) (not (eq (first p) :parse-rejected)))))
                      (values "equivalent" (equal sig xsig))))))))))))

(defun compacttest (suite out-file)
  (let* ((doc (nav:parse-xml (uiop:read-file-string suite :external-format :utf-8)))
         (cases (let ((acc '()))
                  (labels ((walk (n) (dolist (c (ct::elements n))
                                       (if (string= (nav:local-name c) "testCase") (push c acc) (walk c)))))
                    (walk doc))
                  (nreverse acc))))
    (with-open-file (out out-file :direction :output :if-exists :supersede :external-format :utf-8)
      (format out "# relaxng-oracle compacttest: CASE KIND PASS~%")
      (loop for tc in cases for k from 1
            do (multiple-value-bind (kind pass) (compact-verdict tc)
                 (row out k kind (if pass "t" "nil")))))))
