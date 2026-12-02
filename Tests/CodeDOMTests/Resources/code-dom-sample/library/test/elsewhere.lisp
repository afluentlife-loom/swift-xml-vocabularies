;;;; elsewhere.lisp — a file whose package, and one qualifier, exist in
;;;; no image. A reader that interns as it goes stops at the first form.
(in-package #:tally-fixture-no-such-package)

(defun calls-elsewhere (x)
  (tally-fixture-no-such-qualifier:frob x
                                        :key 1))

(defun after-the-unknown-token ()
  tally-fixture-unique-token-7q)
