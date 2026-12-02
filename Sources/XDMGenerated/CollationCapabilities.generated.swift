// Collation capabilities — which UCA parameters are honoured.
//
// GENERATED — DO NOT EDIT.
//
// Emitted from cl-xml-vocabularies by tools/emit-swift.lisp
//   engine revision : 6552562a
//   emitter version : 5
//
// Both commands are run FROM THE PROJECT ROOT — the
// load is a relative pathname.
// Regenerate:  sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:emit-all)'
// Verify:      sbcl --non-interactive --eval '(load "tools/emit-swift.lisp")' --eval '(cl-xml-vocabularies/swift-emit:check-drift)'

/// What this family of implementations claims about UCA
/// collation parameters.
///
/// F&O gives `fallback=no` its meaning by reference to this
/// distinction: honour the request exactly, or fail. So the
/// two engines have to agree on the list, which is why it is
/// declared once in the CL engine and emitted here.
public enum CollationCapabilities {
    /// Parameters applied exactly.
    public static let honoured: Set<String> = ["alternate", "backwards", "caseFirst", "caseLevel", "fallback", "maxVariable", "normalization", "numeric", "strength"]

    /// Parameters accepted and NOT applied. Requesting one of
    /// these with fallback=no must raise FOCH0002.
    public static let lax: Set<String> = ["lang", "reorder"]
}
