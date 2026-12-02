# The canonical piece document's ten vectors

Copied from cl-xml-vocabularies `test/data/canonical-piece/` at commit
13771572 (afl-pm P4), unchanged: each `NAME.xml` with `NAME.xpd`, the bytes
the CL engine writes for it (docs/canonical-piece-document.xhtml). The CL
suite `test-xquery-reader-canonical-piece-writers` holds the CL engine to
them; `CanonicalPieceTests.testTheTenVectors` holds this package's scaffold
to the same bytes.
