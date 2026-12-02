;;;; tally.asd — system definitions for TALLY, a small made-up library
;;;; that counts words, lines and characters in text. Written as a
;;;; fixture for the code DOM reader: one file shaped like a real
;;;; multi-system .asd, with nothing in it that belongs to anyone.

(defsystem "tally"
  :description "Word, line and character statistics over text."
  :version "0.3.1"
  :author "Example Author"
  :license "MIT"
  :serial t
  :depends-on ("tally/core" "tally/records" "tally/report")
  :in-order-to ((test-op (test-op "tally/test"))))

(defsystem "tally/core"
  :description "The scanner and the counting loop."
  :author "Example Author"
  :license "MIT"
  :pathname "src/"
  :components ((:file "package")
               (:file "reader" :depends-on ("package"))
               (:file "numbers" :depends-on ("package"))))

(defsystem "tally/records"
  :description "Records for the counts, with their own equality."
  :author "Example Author"
  :license "MIT"
  :depends-on ("tally/core")
  :pathname "src/"
  :components ((:file "records")))

(defsystem "tally/report"
  :description "Plain-text and CSV reports."
  :author "Example Author"
  :license "MIT"
  :depends-on ("tally/records")
  :components ((:module "report"
                :pathname "src/report/"
                :serial t
                :components ((:file "text")
                             (:file "csv")))))

;;; Optional back ends. A feature expression decides which one loads;
;;; the reader keeps both branches whatever the image's features are.
(defsystem "tally/fast-io"
  :description "Byte-level input, where the implementation allows it."
  :author "Example Author"
  :license "MIT"
  :depends-on ("tally/core"
               #+sbcl "sb-posix"
               #-sbcl "tally/portable-io")
  :components (#+(or sbcl ccl) (:file "src/fast-io")
               #-(or sbcl ccl) (:file "src/slow-io")))

(defsystem "tally/portable-io"
  :description "Character-level input, everywhere."
  :author "Example Author"
  :license "MIT"
  :components ((:file "src/slow-io")))

(defsystem "tally/cli"
  :description "A command-line front end."
  :author "Example Author"
  :license "MIT"
  :depends-on ("tally" "tally/report")
  :build-operation "program-op"
  :build-pathname "bin/tally"
  :entry-point "tally/cli:main"
  :components ((:file "src/cli")))

(defsystem "tally/test"
  :description "Unit tests."
  :author "Example Author"
  :license "MIT"
  :depends-on ("tally" "tally/fixtures")
  :pathname "test/"
  :components ((:file "suite")
               (:file "reader-tests" :depends-on ("suite"))
               (:file "records-tests" :depends-on ("suite")))
  :perform (test-op (o c)
             (declare (ignore o c))
             (uiop:symbol-call :tally/test '#:run-all)))

(defsystem "tally/fixtures"
  :description "Source files the tests read."
  :author "Example Author"
  :license "MIT"
  :pathname "test/fixtures/"
  :components ((:static-file "short.txt")
               (:static-file "long.txt")))

(defsystem "tally/bench"
  :description "Throughput over generated text."
  :author "Example Author"
  :license "MIT"
  :depends-on ("tally")
  :components ((:file "bench/generate")
               (:file "bench/run" :depends-on ("bench/generate"))))

(defsystem "tally/docs"
  :description "The manual, built from docstrings."
  :author "Example Author"
  :license "MIT"
  :defsystem-depends-on ("tally/core")
  :components ((:file "docs/extract")))

(defsystem "tally/all"
  :description "Everything above, for a full build."
  :author "Example Author"
  :license "MIT"
  :depends-on ("tally" "tally/cli" "tally/test" "tally/bench" "tally/docs"))
