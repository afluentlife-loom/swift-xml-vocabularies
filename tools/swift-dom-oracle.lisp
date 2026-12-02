;;;; tools/swift-dom-oracle.lisp — what the CL swift-dom editor (the
;;;; REFERENCE, cl-xml-vocabularies/swift-dom) does over an edit script, as
;;;; the XML the Swift SwiftSyntaxEditor is compared against
;;;; (Tests/SwiftSyntaxDOMTests/EditorDifferentialTests).
;;;;
;;;; NEVER A BUILD STEP; the Swift package never runs it. It loads into a
;;;; cold engine image, in two modes:
;;;;   RUN    — regenerate expected.xml, driven by tools/swift-dom-oracle.sh.
;;;;   CHECK  — is the committed expected.xml still what the reference
;;;;            produces? Called by the engine's gate under :INCLUDE-SWIFT.
;;;; RENDER is the text both share. A generator whose only mode is `write'
;;;; cannot answer whether what is committed is still right, which is why
;;;; the two are split — the engine's tools/emit-swift.lisp split RENDER
;;;; from CHECK-DRIFT for the same reason.
;;;;
;;;; The CL editor reads Swift through this package's own swift-syntax-xml,
;;;; so what is compared is the EDITOR — spans, matching, identity, batches,
;;;; refusals — not the parser, which both sides share.
;;;;
;;;; The script (script.xml) is a list of <step op=… select=… …/>; each
;;;; step's result is written as
;;;;   <step n name status="ok|refused|nothing" reason revision
;;;;         created retired inserted changed>   (NodeIDs, space-separated)
;;;;     <splice offset removed inserted/>*
;;;;     <text>the whole text after the step</text>
;;;;   </step>
;;;; Refusal reasons are written as CodeEditRefusal.Reason spells them.

(defpackage #:swift-dom-oracle
  (:use #:cl)
  (:local-nicknames (#:sd #:cl-xml-vocabularies/swift-dom)
                    (#:nav #:cl-xml-vocabularies/dom))
  (:export #:run #:render #:check))

(in-package #:swift-dom-oracle)

(defun attr (node name)
  (loop for a in (coerce (nav:attributes node) 'list)
        when (string= (nav:local-name a) name) return (nav:string-value a)))

(defun elements (node)
  (remove-if-not (lambda (c) (eq (nav:node-type c) :element))
                 (coerce (nav:child-nodes node) 'list)))

(defun camel (keyword)
  "STRUCTURE-CHANGED → structureChanged."
  (let ((parts (uiop:split-string (string-downcase (symbol-name keyword)) :separator "-")))
    (format nil "~A~{~:(~A~)~}" (first parts) (rest parts))))

(defun escape (s attribute)
  (with-output-to-string (o)
    (loop for c across s
          do (case c
               (#\& (write-string "&amp;" o))
               (#\< (write-string "&lt;" o))
               (#\> (write-string "&gt;" o))
               (#\Return (write-string "&#13;" o))
               (t (cond ((and attribute (char= c #\")) (write-string "&quot;" o))
                        ((and attribute (char= c #\Newline)) (write-string "&#10;" o))
                        ((and attribute (char= c #\Tab)) (write-string "&#9;" o))
                        (t (write-char c o))))))))

(defun target (editor step)
  (or (sd:editor-first editor (attr step "select"))
      (error "swift-dom-oracle: step ~S selects nothing" (attr step "name"))))

(defun perform (editor step)
  "Run STEP; its batch, or NIL."
  (let ((op (attr step "op")))
    (cond
      ((string= op "undo") (sd:swift-undo editor))
      ((string= op "redo") (sd:swift-redo editor))
      ((string= op "transaction")
       (sd:swift-transaction editor (lambda (e) (dolist (s (elements step)) (perform e s)))))
      (t
       (let ((id (target editor step)))
         (cond
           ((string= op "set-atom") (sd:swift-set-atom editor id (attr step "value")))
           ((string= op "replace") (sd:swift-replace editor id (attr step "source")))
           ((string= op "replace-text") (sd:swift-replace-text editor id (attr step "old") (attr step "new")))
           ((string= op "insert-before") (sd:swift-insert-before editor id (attr step "source")))
           ((string= op "insert-after") (sd:swift-insert-after editor id (attr step "source")))
           ((string= op "append") (sd:swift-append editor id (attr step "source")))
           ((string= op "delete") (sd:swift-delete editor id))
           ((string= op "set-property") (sd:swift-set-property editor (attr step "key") (attr step "source") id))
           (t (error "swift-dom-oracle: unknown op ~A" op))))))))

(defun ids (list) (format nil "~{~D~^ ~}" list))

(defun render (dir)
  "DIR/script.xml run over DIR/<its file> by the CL editor, as the XML text
   EditorDifferentialTests compares against. Returns the text, the number of
   steps, and the number refused.

   Separate from RUN so the oracle can be CHECKED and not only regenerated:
   a generator whose only mode is `write' cannot answer whether the committed
   file is still what the reference produces. Same split, for the same
   reason, as the engine's tools/emit-swift.lisp (RENDER / CHECK-DRIFT)."
  (let* ((script (find-if (lambda (c) (eq (nav:node-type c) :element))
                          (coerce (nav:child-nodes (nav:parse-xml (uiop:read-file-string
                                                                   (merge-pathnames "script.xml" dir)
                                                                   :external-format :utf-8)))
                                  'list)))
         (file (attr script "file"))
         (editor (sd:open-swift-file (merge-pathnames file dir) :path file))
         (n 0) (refused 0)
         (text
           (with-output-to-string (o)
             (format o "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%<!-- Written by tools/swift-dom-oracle.sh from the CL swift-dom editor: do not edit. -->~%<results file=\"~A\">~%"
                     (escape file t))
             (dolist (step (elements script))
               (incf n)
               (multiple-value-bind (batch condition)
                   (handler-case (values (perform editor step) nil)
                     (sd:swift-edit-refused (c) (values nil c)))
                 (format o "  <step n=\"~D\" name=\"~A\"" n (escape (or (attr step "name") "") t))
                 (cond
                   (condition
                    (incf refused)
                    (format o " status=\"refused\" reason=\"~A\" revision=\"~D\">~%"
                            (camel (sd:refusal-reason condition)) (sd:editor-revision editor)))
                   ((null batch)
                    (format o " status=\"nothing\" revision=\"~D\">~%" (sd:editor-revision editor)))
                   (t
                    (format o " status=\"ok\" reason=\"~(~A~)\" revision=\"~D\" created=\"~A\" retired=\"~A\" inserted=\"~A\" changed=\"~A\">~%"
                            (sd:batch-reason batch) (sd:batch-revision batch)
                            (ids (sd:batch-created batch)) (ids (sd:batch-retired batch))
                            (ids (sd:batch-inserted batch)) (ids (sd:batch-changed batch)))
                    (dolist (sp (sd:batch-splices batch))
                      (format o "    <splice offset=\"~D\" removed=\"~A\" inserted=\"~A\"/>~%"
                              (sd:splice-offset sp) (escape (sd:splice-removed sp) t)
                              (escape (sd:splice-inserted sp) t)))))
                 (format o "    <text>~A</text>~%  </step>~%" (escape (sd:editor-text editor) nil))))
             (format o "</results>~%"))))
    (values text n refused)))

(defun run (dir)
  "Run DIR/script.xml over DIR/<its file>, writing DIR/expected.xml.
   Development time only, driven by tools/swift-dom-oracle.sh."
  (multiple-value-bind (text n refused) (render dir)
    (with-open-file (o (merge-pathnames "expected.xml" dir) :direction :output
                       :if-exists :supersede :external-format :utf-8)
      (write-string text o))
    (format t "~&swift-dom-oracle: ~D steps, ~D refused, ~A~%" n refused
            (namestring (merge-pathnames "expected.xml" dir)))))

(defun check (dir)
  "Is the committed DIR/expected.xml still what the CL reference produces?
   Returns :OK; :MISSING, with a reason, when there is nothing committed to
   compare against; or :STALE and the FIRST line that differs, both sides
   shown.

   The first differing line, not merely `differs': this file is one line per
   step plus the whole text after it, so the line number localises the
   disagreement to a step, and the two sides say whether the editor moved a
   splice, renumbered a NodeID or changed a refusal reason. A verdict that
   does not say where is a diagnosis the reader has to perform."
  (let ((committed (merge-pathnames "expected.xml" dir)))
    (if (not (probe-file committed))
        (values :missing (format nil "no committed oracle at ~A"
                                 (namestring committed)))
        (let ((want (uiop:read-file-string committed :external-format :utf-8))
              (got  (render dir)))
          (if (string= want got)
              (values :ok nil)
              (flet ((window (s col)
                       ;; A window AROUND the divergence, not the head of the
                       ;; line. Measured the other way first: clipping to the
                       ;; leading 110 characters printed the two sides
                       ;; identically for a changed NodeID, because a step's
                       ;; attributes agree far past that — a verdict that
                       ;; claims to say where, and does not.
                       (let* ((from (max 0 (- col 40)))
                              (to (min (length s) (+ from 110))))
                         (format nil "~:[~;…~]~A~:[~;…~]"
                                 (plusp from) (subseq s from to) (< to (length s))))))
                (let ((wl (uiop:split-string want :separator '(#\Newline)))
                      (gl (uiop:split-string got  :separator '(#\Newline))))
                  (loop for a in wl for b in gl for ln from 1
                        unless (string= a b)
                          return (let ((col (or (mismatch a b) 0)))
                                   (values :stale
                                           (format nil "line ~D, column ~D~%    committed: ~A~%    fresh:     ~A"
                                                   ln (1+ col) (window a col) (window b col))))
                        finally (return
                                  (values :stale
                                          (format nil "same ~D lines then a length difference: committed ~D lines, fresh ~D"
                                                  (min (length wl) (length gl))
                                                  (length wl) (length gl))))))))))))
