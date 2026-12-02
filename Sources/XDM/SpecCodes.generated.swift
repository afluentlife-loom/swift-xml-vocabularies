// W3C spec error codes — the shared code space.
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

extension ErrorCode {

    /// Under *STRICT-READINGS*, a schema holding an XSD 1.1 assertion (xs:assert or xs:assertion), which this processor does not evaluate, is refused (DOM:+SKIPPED-REC-FEATURES+ :xsd-assertions).
    public static let CXSR0001 = ErrorCode("CXSR0001")

    /// Under *STRICT-READINGS*, a schema holding an identity constraint (xs:unique, xs:key, xs:keyref) whose selector or field is outside the restricted XPath of XSD 1.1 Part 1 §3.11.6, or names an unresolved prefix or refer, or a refer that names no key or unique, is refused (DOM:+SKIPPED-REC-FEATURES+ :xsd-identity-constraint-paths).
    public static let CXSR0002 = ErrorCode("CXSR0002")

    /// Under *STRICT-READINGS*, a schema holding an identity constraint (xs:unique, xs:key, xs:keyref) whose selector or field has a step in the xmlns namespace, which selects nothing, is refused (DOM:+SKIPPED-REC-FEATURES+ :xsd-identity-constraint-xmlns-steps).
    public static let CXSR0003 = ErrorCode("CXSR0003")

    /// fn:apply supplied the wrong number of arguments.
    public static let FOAP0001 = ErrorCode("FOAP0001")

    /// Division by zero (exact-typed operands).
    public static let FOAR0001 = ErrorCode("FOAR0001")

    /// Numeric operation overflow or underflow.
    public static let FOAR0002 = ErrorCode("FOAR0002")

    /// Array index out of bounds.
    public static let FOAY0001 = ErrorCode("FOAY0001")

    /// Negative array length requested.
    public static let FOAY0002 = ErrorCode("FOAY0002")

    /// Invalid lexical value: a value has the lexical form of neither a QName nor a URI where one is required (fn:QName, fn:resolve-QName), OR a float/double NaN/INF/-INF is cast to xs:decimal or to the xs:integer family (F&O 18.1.2.3, 18.1.2.4).
    public static let FOCA0002 = ErrorCode("FOCA0002")

    /// NaN supplied as a float/double value in a context that forbids it.
    public static let FOCA0005 = ErrorCode("FOCA0005")

    /// Codepoint not valid.
    public static let FOCH0001 = ErrorCode("FOCH0001")

    /// Unsupported collation.
    public static let FOCH0002 = ErrorCode("FOCH0002")

    /// Unsupported normalization form.
    public static let FOCH0003 = ErrorCode("FOCH0003")

    /// Raised by fn:char if the supplied character name is not recognized, or if it represents a codepoint that is not a permitted character.
    public static let FOCH0005 = ErrorCode("FOCH0005")

    /// CSV data does not conform to the required grammar (F&O 4.0).
    public static let FOCV0001 = ErrorCode("FOCV0001")

    /// A CSV separator, quote character or comment marker is not one character, is a newline, or has two roles (F&O 4.0).
    public static let FOCV0002 = ErrorCode("FOCV0002")

    /// A column name passed to a parsed CSV's get function is not in its column index (F&O 4.0).
    public static let FOCV0004 = ErrorCode("FOCV0004")

    /// No context document: fn:id, fn:idref or fn:element-with-id given a node whose tree's root is not a document node.
    public static let FODC0001 = ErrorCode("FODC0001")

    /// Error retrieving a resource.
    public static let FODC0002 = ErrorCode("FODC0002")

    /// Raised (optionally) by fn:doc and fn:doc-available if the argument is not a valid URI reference.
    public static let FODC0005 = ErrorCode("FODC0005")

    /// String passed to fn:parse-xml is not well-formed.
    public static let FODC0006 = ErrorCode("FODC0006")

    /// Raised by fn:parse-xml if DTD validation is requested and the supplied string has no DTD or is not valid against the DTD (and by fn:doc and fn:document likewise, F&O 4.0).
    public static let FODC0007 = ErrorCode("FODC0007")

    /// Raised when the xsd-validation option to fn:parse-xml is supplied, and the value is not one of the permitted values; for example if the option type Q{U}NNN is used, and Q{U}NNN does not identify a type in the static context.
    public static let FODC0008 = ErrorCode("FODC0008")

    /// String passed to fn:parse-html is not a well-formed HTML document (F&O 4.0).
    public static let FODC0011 = ErrorCode("FODC0011")

    /// Raised when the options supplied to functions such as fn:doc or fn:parse-xml request features that are not available, for example DTD validation or XInclude processing.
    public static let FODC0013 = ErrorCode("FODC0013")

    /// Raised by fn:parse-xml if XSD validation is requested and the XML document represented by the supplied string is not valid against the relevant XSD schema (and by fn:doc likewise, F&O 4.0).
    public static let FODC0014 = ErrorCode("FODC0014")

    /// Unable to compile schema for fn:xsd-validator (F&O 4.0).
    public static let FODC0015 = ErrorCode("FODC0015")

    /// Raised by (for example) fn:doc and fn:parse-xml if external resources are required (such as external entities) and the trust-external option is not set to true.
    public static let FODC0016 = ErrorCode("FODC0016")

    /// Unknown decimal format name.
    public static let FODF1280 = ErrorCode("FODF1280")

    /// This error is raised if a decimal format value supplied to fn:format-number is not valid for the associated property, or if the properties of the decimal format resulting from a supplied map do not have distinct values (F&O 4.0).
    public static let FODF1290 = ErrorCode("FODF1290")

    /// Invalid fn:format-number picture string.
    public static let FODF1310 = ErrorCode("FODF1310")

    /// Overflow/underflow in date/time arithmetic.
    public static let FODT0001 = ErrorCode("FODT0001")

    /// Overflow/underflow in duration arithmetic.
    public static let FODT0002 = ErrorCode("FODT0002")

    /// Invalid timezone value.
    public static let FODT0003 = ErrorCode("FODT0003")

    /// No timezone data available for the given date/time and place (F&O 4.0, fn:civil-timezone).
    public static let FODT0004 = ErrorCode("FODT0004")

    /// Invalid combination of date/time fields (F&O 4.0, fn:build-dateTime).
    public static let FODT0005 = ErrorCode("FODT0005")

    /// Unidentified error (fn:error with no arguments).
    public static let FOER0000 = ErrorCode("FOER0000")

    /// Invalid date/time formatting picture string.
    public static let FOFD1340 = ErrorCode("FOFD1340")

    /// Component specifier not available in picture.
    public static let FOFD1350 = ErrorCode("FOFD1350")

    /// Unknown hash algorithm: not one the implementation supports (F&O 4.0).
    public static let FOHA0001 = ErrorCode("FOHA0001")

    /// JSON syntax error.
    public static let FOJS0001 = ErrorCode("FOJS0001")

    /// Duplicate key in JSON, with duplicates=reject.
    public static let FOJS0003 = ErrorCode("FOJS0003")

    /// Invalid option for a JSON function.
    public static let FOJS0005 = ErrorCode("FOJS0005")

    /// Invalid XML representation of JSON.
    public static let FOJS0006 = ErrorCode("FOJS0006")

    /// fn:xml-to-json: a string labeled escaped="true", or a key labeled escaped-key="true", contains an invalid JSON escape sequence (F&O 3.1 §17.5.4).
    public static let FOJS0007 = ErrorCode("FOJS0007")

    /// Cannot convert element to map: the selected layout is unsuitable for the element, or the plan makes it an error (F&O 4.0).
    public static let FOJS0008 = ErrorCode("FOJS0008")

    /// Cannot convert map to element (F&O 4.0).
    public static let FOJS0009 = ErrorCode("FOJS0009")

    /// Value not convertible to the type its conversion plan prescribes (F&O 4.0).
    public static let FOJS0010 = ErrorCode("FOJS0010")

    /// No namespace binding found for prefix.
    public static let FONS0004 = ErrorCode("FONS0004")

    /// Base URI not defined in the static context.
    public static let FONS0005 = ErrorCode("FONS0005")

    /// Raised by fn:path if the node supplied in the origin option is not an ancestor of the $node whose relative path is required.
    public static let FOPA0001 = ErrorCode("FOPA0001")

    /// Raised by fn:load-xquery-module if the supplied module URI is zero-length.
    public static let FOQM0001 = ErrorCode("FOQM0001")

    /// Raised by fn:load-xquery-module if no module can be found with the supplied module URI.
    public static let FOQM0002 = ErrorCode("FOQM0002")

    /// Raised by fn:load-xquery-module if a static error (including a statically-detected type error) is encountered when processing the library module.
    public static let FOQM0003 = ErrorCode("FOQM0003")

    /// Raised by fn:load-xquery-module if a value is supplied for the initial context item or for an external variable, and the value does not conform to the required type declared in the dynamically loaded module.
    public static let FOQM0005 = ErrorCode("FOQM0005")

    /// Raised by fn:load-xquery-module if no XQuery processor is available supporting the requested XQuery version (or if none is available at all).
    public static let FOQM0006 = ErrorCode("FOQM0006")

    /// Invalid value for cast or constructor.
    public static let FORG0001 = ErrorCode("FORG0001")

    /// Invalid argument to fn:resolve-uri.
    public static let FORG0002 = ErrorCode("FORG0002")

    /// fn:zero-or-one called with a sequence of more than one item.
    public static let FORG0003 = ErrorCode("FORG0003")

    /// fn:one-or-more called with an empty sequence.
    public static let FORG0004 = ErrorCode("FORG0004")

    /// fn:exactly-one called with a sequence of other than one item.
    public static let FORG0005 = ErrorCode("FORG0005")

    /// Effective boolean value undefined for this operand.
    public static let FORG0006 = ErrorCode("FORG0006")

    /// Raised by fn:dateTime if the two arguments both have timezones and the timezones are different.
    public static let FORG0008 = ErrorCode("FORG0008")

    /// Raised when the input to fn:parse-ietf-date does not match the prescribed grammar, or when it represents an invalid date/time such as 31 February.
    public static let FORG0010 = ErrorCode("FORG0010")

    /// Raised when the radix supplied to fn:parse-integer is not in the range 2 to 36.
    public static let FORG0011 = ErrorCode("FORG0011")

    /// Raised when the digits in the string supplied to fn:parse-integer are not in the range appropriate to the chosen radix.
    public static let FORG0012 = ErrorCode("FORG0012")

    /// Invalid regular-expression flags.
    public static let FORX0001 = ErrorCode("FORX0001")

    /// Invalid regular expression.
    public static let FORX0002 = ErrorCode("FORX0002")

    /// Regular expression matches the zero-length string.
    public static let FORX0003 = ErrorCode("FORX0003")

    /// Invalid replacement string.
    public static let FORX0004 = ErrorCode("FORX0004")

    /// Raised by fn:data, or by implicit atomization, if applied to a node with no typed value, the main example being an element validated against a complex type that defines it to have element-only content.
    public static let FOTY0012 = ErrorCode("FOTY0012")

    /// A map has no typed value; it cannot be atomized.
    public static let FOTY0013 = ErrorCode("FOTY0013")

    /// A function item has no string value.
    public static let FOTY0014 = ErrorCode("FOTY0014")

    /// A function item cannot be compared with fn:deep-equal.
    public static let FOTY0015 = ErrorCode("FOTY0015")

    /// It is a dynamic error if the first operand of fn:put is not a node of a supported kind.
    public static let FOUP0001 = ErrorCode("FOUP0001")

    /// It is a dynamic error if the second operand of fn:put is not a valid lexical representation of the xs:anyURI type.
    public static let FOUP0002 = ErrorCode("FOUP0002")

    /// Selected node does not belong to the supplied value (fn:update, F&O 4.0).
    public static let FOUP0003 = ErrorCode("FOUP0003")

    /// Invalid replacement (fn:update, F&O 4.0).
    public static let FOUP0004 = ErrorCode("FOUP0004")

    /// A URI's authority has an open square bracket with no close square bracket (F&O 4.0).
    public static let FOUR0001 = ErrorCode("FOUR0001")

    /// Cannot read a resource for fn:unparsed-text.
    public static let FOUT1170 = ErrorCode("FOUT1170")

    /// Cannot decode resource content.
    public static let FOUT1190 = ErrorCode("FOUT1190")

    /// A dynamic error is raised if $encoding is absent and the processor cannot infer the encoding using external information and the encoding is not UTF-8.
    public static let FOUT1200 = ErrorCode("FOUT1200")

    /// fn:transform: no suitable XSLT processor is available, or its API does not support a requested feature (F&O 3.1 §16.3.2).
    public static let FOXT0001 = ErrorCode("FOXT0001")

    /// fn:transform: an error in the supplied options, such as two mutually exclusive ones (F&O 3.1 §16.3.2).
    public static let FOXT0002 = ErrorCode("FOXT0002")

    /// Invalid options passed to a function.
    public static let FOXX0001 = ErrorCode("FOXX0001")

    /// Sequence normalization: an attribute node, a namespace node or a function item in the sequence to serialize.
    public static let SENR0001 = ErrorCode("SENR0001")

    /// doctype-system, or standalone other than omit, with a result whose root has text-node children or more than one element child.
    public static let SEPM0004 = ErrorCode("SEPM0004")

    /// omit-xml-declaration=yes with standalone other than omit, or with a version other than 1.0 and a doctype-system.
    public static let SEPM0009 = ErrorCode("SEPM0009")

    /// The xml or xhtml output method with undeclare-prefixes=yes and version 1.0: prefix undeclaration is not possible in Namespaces in XML 1.0.
    public static let SEPM0010 = ErrorCode("SEPM0010")

    /// A serialization parameter value is invalid for its defined domain.
    public static let SEPM0016 = ErrorCode("SEPM0016")

    /// A serialization parameter document is not an output:serialization-parameters instance.
    public static let SEPM0017 = ErrorCode("SEPM0017")

    /// The use-character-maps setting extracted from a serialization-parameters instance maps a character to more than one string.
    public static let SEPM0018 = ErrorCode("SEPM0018")

    /// A serialization-parameters instance specifies the value of the same parameter more than once.
    public static let SEPM0019 = ErrorCode("SEPM0019")

    /// The serialized result would not be well-formed under the requested XML version: a C0 control character under version 1.0.
    public static let SERE0006 = ErrorCode("SERE0006")

    /// A character cannot be represented in the output encoding where a character reference is not allowed.
    public static let SERE0008 = ErrorCode("SERE0008")

    /// normalization-form is fully-normalized and a relevant construct of the result begins with a composing character.
    public static let SERE0012 = ErrorCode("SERE0012")

    /// The html output method below HTML5 with a control character HTML does not permit.
    public static let SERE0014 = ErrorCode("SERE0014")

    /// The html output method with `>' inside a processing instruction.
    public static let SERE0015 = ErrorCode("SERE0015")

    /// JSON output method: a numeric value (NaN, INF) cannot be represented as a JSON number.
    public static let SERE0020 = ErrorCode("SERE0020")

    /// JSON output method: an item of a type the method does not serialize (a function item).
    public static let SERE0021 = ErrorCode("SERE0021")

    /// JSON output method: two keys of a map have the same string value and allow-duplicate-names is no.
    public static let SERE0022 = ErrorCode("SERE0022")

    /// JSON output method: a sequence of more than one item cannot be one JSON value.
    public static let SERE0023 = ErrorCode("SERE0023")

    /// Canonicalization failed: the output is not a well-formed XML document, or it binds a relative namespace URI (Serialization 4.0).
    public static let SERE0024 = ErrorCode("SERE0024")

    /// It is an error if the value being serialized using the CSV output method is not a supported CSV structure; in particular, if it is neither a map containing a rows entry nor a sequence of arrays, or if a member of a row array is not a single atomic item (Serialization 4.0).
    public static let SERE0025 = ErrorCode("SERE0025")

    /// The serializer does not support the requested encoding.
    public static let SESU0007 = ErrorCode("SESU0007")

    /// The serializer does not support the requested normalization form.
    public static let SESU0011 = ErrorCode("SESU0011")

    /// The serializer does not support the requested XML or HTML version.
    public static let SESU0013 = ErrorCode("SESU0013")

    /// Dynamic error (unclassified).
    public static let XPDY0000 = ErrorCode("XPDY0000")

    /// Context item is absent.
    public static let XPDY0002 = ErrorCode("XPDY0002")

    /// Operand of `treat as` does not match the type.
    public static let XPDY0050 = ErrorCode("XPDY0050")

    /// Implementation-defined limit exceeded.
    public static let XPDY0130 = ErrorCode("XPDY0130")

    /// Expression is not a valid instance of the grammar.
    public static let XPST0003 = ErrorCode("XPST0003")

    /// Inferred static type is empty-sequence() for an expression other than () or data(()).
    public static let XPST0005 = ErrorCode("XPST0005")

    /// Reference to an undeclared name (variable or type).
    public static let XPST0008 = ErrorCode("XPST0008")

    /// Function name and arity do not match any in-scope signature.
    public static let XPST0017 = ErrorCode("XPST0017")

    /// It is a static error if two fields in a record declaration have the same name.
    public static let XPST0021 = ErrorCode("XPST0021")

    /// It is a static error if a recursive record type cannot be instantiated (typically because it contains a self-reference that is neither optional nor emptiable). Processors are not required to detect this error.
    public static let XPST0023 = ErrorCode("XPST0023")

    /// Unknown atomic type name in a sequence type.
    public static let XPST0051 = ErrorCode("XPST0051")

    /// Cast/castable target must not be xs:NOTATION, xs:anySimpleType or xs:anyAtomicType.
    public static let XPST0080 = ErrorCode("XPST0080")

    /// Namespace prefix cannot be resolved.
    public static let XPST0081 = ErrorCode("XPST0081")

    /// It is a static error if a key type named in a TypedMapType is not a generalized atomic type.
    public static let XPST0152 = ErrorCode("XPST0152")

    /// It is a static error if a URIQualifiedName includes a prefix but no URI.
    public static let XPST0154 = ErrorCode("XPST0154")

    /// Type error: value does not match the required type.
    public static let XPTY0004 = ErrorCode("XPTY0004")

    /// The last step of a path yielded both nodes and non-nodes.
    public static let XPTY0018 = ErrorCode("XPTY0018")

    /// Result of a non-final path step contains a non-node.
    public static let XPTY0019 = ErrorCode("XPTY0019")

    /// Context item for an axis step is not a node.
    public static let XPTY0020 = ErrorCode("XPTY0020")

    /// Function conversion: xs:untypedAtomic is not converted to xs:QName or xs:NOTATION (3.1.5.2).
    public static let XPTY0117 = ErrorCode("XPTY0117")

    /// It is a dynamic error if any attribute of a constructed element does not have a name that is distinct from the names of all other attributes of the constructed element.
    public static let XQDY0025 = ErrorCode("XQDY0025")

    /// It is a dynamic error if the result of the content expression of a computed processing instruction constructor contains the string "?>".
    public static let XQDY0026 = ErrorCode("XQDY0026")

    /// In a validate expression, it is a dynamic error if the root element information item in the PSVI resulting from validation does not have the expected validity property: valid if validation mode is strict, or either valid or notKnown if validation mode is lax.
    public static let XQDY0027 = ErrorCode("XQDY0027")

    /// It is a dynamic error if the value of the name expression in a computed processing instruction constructor cannot be cast to the type xs:NCName.
    public static let XQDY0041 = ErrorCode("XQDY0041")

    /// It is a dynamic error the node-name of a node constructed by a computed attribute constructor has any of the following properties: Its namespace prefix is xmlns. It has no namespace prefix and its local name is xmlns. Its namespace URI is http://www.w3.org/2000/xmlns/. Its namespace prefix is xml and its namespace URI is not http://www.w3.org/XML/1998/namespace. Its namespace prefix is other than xml and its namespace URI is http://www.w3.org/XML/1998/namespace.
    public static let XQDY0044 = ErrorCode("XQDY0044")

    /// It is a dynamic error if a cycle is encountered in the definition of a module's dynamic context components, for example because of a cycle in variable declarations.
    public static let XQDY0054 = ErrorCode("XQDY0054")

    /// It is a dynamic error if the operand of a validate expression is a document node whose children do not consist of exactly one element node and zero or more comment and processing instruction nodes, in any order.
    public static let XQDY0061 = ErrorCode("XQDY0061")

    /// It is a dynamic error if the value of the name expression in a computed processing instruction constructor is equal to "XML" (in any combination of upper and lower case).
    public static let XQDY0064 = ErrorCode("XQDY0064")

    /// It is a dynamic error if the result of the content expression of a computed comment constructor contains two adjacent hyphens or ends with a hyphen.
    public static let XQDY0072 = ErrorCode("XQDY0072")

    /// It is a dynamic error if the value of the name expression in a computed element or attribute constructor cannot be converted to an expanded QName (for example, because it contains a namespace prefix not found in statically known namespaces.)
    public static let XQDY0074 = ErrorCode("XQDY0074")

    /// It is a dynamic error if the element validated by a validate statement does not have a top-level element declaration in the in-scope element declarations, if validation mode is strict.
    public static let XQDY0084 = ErrorCode("XQDY0084")

    /// It is a dynamic error if the node-name of a node constructed by a computed element constructor has any of the following properties: Its namespace prefix is xmlns. Its namespace URI is http://www.w3.org/2000/xmlns/. Its namespace prefix is xml and its namespace URI is not http://www.w3.org/XML/1998/namespace. Its namespace prefix is other than xml and its namespace URI is http://www.w3.org/XML/1998/namespace.
    public static let XQDY0096 = ErrorCode("XQDY0096")

    /// An error is raised if a computed namespace constructor attempts to do any of the following: Bind the prefix xml to some namespace URI other than http://www.w3.org/XML/1998/namespace. Bind a prefix other than xml to the namespace URI http://www.w3.org/XML/1998/namespace. Bind the prefix xmlns to any namespace URI. Bind a prefix to the namespace URI http://www.w3.org/2000/xmlns/. Bind any prefix (including the empty prefix) to a zero-length namespace URI.
    public static let XQDY0101 = ErrorCode("XQDY0101")

    /// In an element constructor, if two or more namespace bindings in the in-scope bindings would have the same prefix, then an error is raised if they have different URIs; if they would have the same prefix and URI, duplicate bindings are ignored. If the name of an element in an element constructor is in no namespace, creating a default namespace for that element using a computed namespace constructor is an error.
    public static let XQDY0102 = ErrorCode("XQDY0102")

    /// Duplicate key in a map constructor.
    public static let XQDY0137 = ErrorCode("XQDY0137")

    /// It is a static error if the set of definitions contained in all schemas imported by a Prolog do not satisfy the conditions for schema validity specified in Sections 3 and 5 of Part 1 of [XML Schema 1.0] or [XML Schema 1.1] --i.e., each definition must be valid, complete, and unique.
    public static let XQST0012 = ErrorCode("XQST0012")

    /// It is a static error if a namespace declaration attribute contains an EnclosedExpr.
    public static let XQST0022 = ErrorCode("XQST0022")

    /// It is a static error if the version number specified in a version declaration is not supported by the implementation.
    public static let XQST0031 = ErrorCode("XQST0031")

    /// A static error is raised if a Prolog contains more than one base URI declaration.
    public static let XQST0032 = ErrorCode("XQST0032")

    /// It is a static error if a module contains multiple bindings for the same namespace prefix.
    public static let XQST0033 = ErrorCode("XQST0033")

    /// It is a static error if multiple functions declared or imported by a module have the same number of arguments and their expanded QNames are equal (as defined by the eq operator).
    public static let XQST0034 = ErrorCode("XQST0034")

    /// It is a static error if a Prolog contains more than one default collation declaration, or the value specified by a default collation declaration is not present in statically known collations.
    public static let XQST0038 = ErrorCode("XQST0038")

    /// It is a static error for a function declaration or an inline function expression to have more than one parameter with the same name.
    public static let XQST0039 = ErrorCode("XQST0039")

    /// It is a static error if the attributes specified by a direct element constructor do not have distinct expanded QNames.
    public static let XQST0040 = ErrorCode("XQST0040")

    /// It is a static error if the name of a variable annotation, a function annotation, or the function name in a function declaration is in a reserved namespace.
    public static let XQST0045 = ErrorCode("XQST0045")

    /// It is a static error if multiple module imports in the same Prolog specify the same target namespace.
    public static let XQST0047 = ErrorCode("XQST0047")

    /// It is a static error if a function or variable declared in a library module is not in the target namespace of the library module.
    public static let XQST0048 = ErrorCode("XQST0048")

    /// It is a static error if two or more variables declared or imported by a module have equal expanded QNames (as defined by the eq operator.)
    public static let XQST0049 = ErrorCode("XQST0049")

    /// The type named in a cast or castable expression must be the name of a type defined in the in-scope schema types, and the type must be simple.
    public static let XQST0052 = ErrorCode("XQST0052")

    /// It is a static error if a Prolog contains more than one copy-namespaces declaration.
    public static let XQST0055 = ErrorCode("XQST0055")

    /// It is a static error if a schema import binds a namespace prefix but does not specify a target namespace other than a zero-length string.
    public static let XQST0057 = ErrorCode("XQST0057")

    /// It is a static error if multiple schema imports specify the same target namespace.
    public static let XQST0058 = ErrorCode("XQST0058")

    /// It is a static error if an implementation is unable to process a schema or module import by finding a schema or module with the specified target namespace.
    public static let XQST0059 = ErrorCode("XQST0059")

    /// It is a static error if the name of a function in a function declaration is not in a namespace (expanded QName has a null namespace URI).
    public static let XQST0060 = ErrorCode("XQST0060")

    /// A static error is raised if a Prolog contains more than one ordering mode declaration.
    public static let XQST0065 = ErrorCode("XQST0065")

    /// More than one default element/type namespace declaration, or more than one default function namespace declaration, in a prolog.
    public static let XQST0066 = ErrorCode("XQST0066")

    /// A static error is raised if a Prolog contains more than one construction declaration.
    public static let XQST0067 = ErrorCode("XQST0067")

    /// A static error is raised if a Prolog contains more than one boundary-space declaration.
    public static let XQST0068 = ErrorCode("XQST0068")

    /// More than one empty order declaration in a prolog.
    public static let XQST0069 = ErrorCode("XQST0069")

    /// A static error is raised if one of the predefined prefixes xml or xmlns appears in a namespace declaration or a default namespace declaration, or if any of the following conditions is statically detected in any expression or declaration: The prefix xml is bound to some namespace URI other than http://www.w3.org/XML/1998/namespace. A prefix other than xml is bound to the namespace URI http://www.w3.org/XML/1998/namespace. The prefix xmlns is bound to any namespace URI. A prefix other than xmlns is bound to the namespace URI http://www.w3.org/2000/xmlns/.
    public static let XQST0070 = ErrorCode("XQST0070")

    /// A static error is raised if the namespace declaration attributes of a direct element constructor do not have distinct names.
    public static let XQST0071 = ErrorCode("XQST0071")

    /// It is a static error if a collation subclause in an order by clause of a FLWOR expression does not identify a collation that is present in statically known collations.
    public static let XQST0076 = ErrorCode("XQST0076")

    /// It is a static error if an extension expression contains neither a pragma that is recognized by the implementation nor an expression enclosed in curly braces.
    public static let XQST0079 = ErrorCode("XQST0079")

    /// It is a static error if the namespace URI in a namespace declaration attribute is a zero-length string, and the implementation does not support [XML Names 1.1].
    public static let XQST0085 = ErrorCode("XQST0085")

    /// It is a static error if the encoding specified in a Version Declaration does not conform to the definition of EncName specified in [XML 1.0].
    public static let XQST0087 = ErrorCode("XQST0087")

    /// It is a static error if the literal that specifies the target namespace in a module import or a module declaration is of zero length.
    public static let XQST0088 = ErrorCode("XQST0088")

    /// It is a static error if a variable bound in a for or window clause of a FLWOR expression, and its associated positional variable, do not have distinct names (expanded QNames).
    public static let XQST0089 = ErrorCode("XQST0089")

    /// It is a static error if a character reference does not identify a valid character in the version of XML that is in use.
    public static let XQST0090 = ErrorCode("XQST0090")

    /// The name of each grouping variable must be equal (by the eq operator on expanded QNames) to the name of a variable in the input tuple stream.
    public static let XQST0094 = ErrorCode("XQST0094")

    /// It is a static error for a decimal-format to specify a value that is not valid for a given property, as described in statically known decimal formats
    public static let XQST0097 = ErrorCode("XQST0097")

    /// It is a static error if, for any named or unnamed decimal format, the properties representing characters used in a picture string do not each have distinct values. The following properties represent characters used in a picture string: decimal-separator, exponent-separator, grouping-separator, percent, per-mille, the family of ten decimal digits starting with zero-digit, digit, and pattern-separator.
    public static let XQST0098 = ErrorCode("XQST0098")

    /// No module may contain more than one ContextItemDecl.
    public static let XQST0099 = ErrorCode("XQST0099")

    /// All variables in a window clause must have distinct names.
    public static let XQST0103 = ErrorCode("XQST0103")

    /// A TypeName that is specified in a validate expression must be found in the in-scope schema definitions
    public static let XQST0104 = ErrorCode("XQST0104")

    /// It is a static error if a function declaration contains both a %private and a %public annotation.
    public static let XQST0106 = ErrorCode("XQST0106")

    /// It is a static error if an output declaration occurs in a library module.
    public static let XQST0108 = ErrorCode("XQST0108")

    /// It is a static error if the local name of an output declaration in the http://www.w3.org/2010/xslt-xquery-serialization namespace is not one of the serialization parameter names listed in C.1 Static Context Components, or if the name of an output declaration is use-character-maps .
    public static let XQST0109 = ErrorCode("XQST0109")

    /// It is a static error if the same serialization parameter is used more than once in an output declaration.
    public static let XQST0110 = ErrorCode("XQST0110")

    /// It is a static error for a query prolog to contain two decimal formats with the same name, or to contain two default decimal formats.
    public static let XQST0111 = ErrorCode("XQST0111")

    /// Specifying a VarValue or VarDefaultValue for a context item declaration in a library module is a static error.
    public static let XQST0113 = ErrorCode("XQST0113")

    /// It is a static error for a decimal format declaration to define the same property more than once.
    public static let XQST0114 = ErrorCode("XQST0114")

    /// It is a static error if the document specified by the option "http://www.w3.org/2010/xslt-xquery-serialization":parameter-document raises a serialization error.
    public static let XQST0115 = ErrorCode("XQST0115")

    /// It is a static error if a variable declaration contains both a %private and a %public annotation, more than one %private annotation, or more than one %public annotation.
    public static let XQST0116 = ErrorCode("XQST0116")

    /// In a direct element constructor, the name used in the end tag must exactly match the name used in the corresponding start tag, including its prefix or absence of a prefix.
    public static let XQST0118 = ErrorCode("XQST0118")

    /// It is a static error if the implementation is not able to process the value of an output:parameter-document declaration to produce an XDM instance.
    public static let XQST0119 = ErrorCode("XQST0119")

    /// It is a static error if an inline function expression is annotated as %public or %private.
    public static let XQST0125 = ErrorCode("XQST0125")

    /// The namespace axis is not supported.
    public static let XQST0134 = ErrorCode("XQST0134")

    /// It is a static error if a named item type declaration is recursive, unless it satisfies the conditions defined in 3.2.8.3.1 Recursive Record Types.
    public static let XQST0140 = ErrorCode("XQST0140")

    /// It is a static error if two or more item types declared or imported by a module have equal expanded QNames (as defined by the eq operator.)
    public static let XQST0146 = ErrorCode("XQST0146")

    /// It is a static error if an optional parameter in a function declaration is followed by a parameter that does not have a default value.
    public static let XQST0148 = ErrorCode("XQST0148")

    /// It is a type error if the content sequence in an element constructor contains an attribute node following a node that is not an attribute node.
    public static let XQTY0024 = ErrorCode("XQTY0024")

    /// It is a type error if the argument of a validate expression does not evaluate to exactly one document or element node.
    public static let XQTY0030 = ErrorCode("XQTY0030")

    /// It is a type error if the typed value of a copied element or attribute node is namespace-sensitive when construction mode is preserve and copy-namespaces mode is no-preserve.
    public static let XQTY0086 = ErrorCode("XQTY0086")

    /// It is a type error if the content sequence in an element constructor contains a function.
    public static let XQTY0105 = ErrorCode("XQTY0105")

    /// The expression of a finally clause must return an empty sequence (XQuery 4.0).
    public static let XQTY0153 = ErrorCode("XQTY0153")

    /// Dynamic error (unclassified).
    public static let XTDE0000 = ErrorCode("XTDE0000")

    /// The effective value of an attribute value template is not one of the permitted values for that attribute.
    public static let XTDE0030 = ErrorCode("XTDE0030")

    /// The stylesheet invocation's initial-template name does not match any named template, or names one that is not public or final.
    public static let XTDE0040 = ErrorCode("XTDE0040")

    /// The initial function is not a public function with that arity.
    public static let XTDE0041 = ErrorCode("XTDE0041")

    /// The invocation names an initial mode but supplies no initial match selection.
    public static let XTDE0044 = ErrorCode("XTDE0044")

    /// The stylesheet invocation's initial mode is not eligible as an initial mode (not public or final).
    public static let XTDE0045 = ErrorCode("XTDE0045")

    /// A visible stylesheet parameter that is explicitly or implicitly mandatory has no value supplied when the stylesheet is primed; for a static parameter, prior to the static analysis phase.
    public static let XTDE0050 = ErrorCode("XTDE0050")

    /// Sequence constructor produced a node where one is not allowed.
    public static let XTDE0410 = ErrorCode("XTDE0410")

    /// Attribute or namespace node created after a child.
    public static let XTDE0420 = ErrorCode("XTDE0420")

    /// A namespace node conflicts with one already on the element.
    public static let XTDE0430 = ErrorCode("XTDE0430")

    /// A namespace node with no name (a default namespace) on an element in no namespace.
    public static let XTDE0440 = ErrorCode("XTDE0440")

    /// A map (or other non-node item) cannot be added to the content of a node.
    public static let XTDE0450 = ErrorCode("XTDE0450")

    /// xsl:mode on-multiple-match="fail" and more than one template rule of equal import precedence and priority matched.
    public static let XTDE0540 = ErrorCode("XTDE0540")

    /// xsl:mode on-no-match="fail" and no template matched.
    public static let XTDE0555 = ErrorCode("XTDE0555")

    /// xsl:next-match used where there is no current template rule.
    public static let XTDE0560 = ErrorCode("XTDE0560")

    /// fn:apply-templates selects a mode that is not explicitly declared in the containing package, or accepted from a used package, or whose visibility is private (XSLT 4.0).
    public static let XTDE0565 = ErrorCode("XTDE0565")

    /// A global variable, key or function definition is circular.
    public static let XTDE0640 = ErrorCode("XTDE0640")

    /// A required parameter was not supplied.
    public static let XTDE0700 = ErrorCode("XTDE0700")

    /// A computed element name is not a lexical QName.
    public static let XTDE0820 = ErrorCode("XTDE0820")

    /// A computed element name uses a prefix that is not bound.
    public static let XTDE0830 = ErrorCode("XTDE0830")

    /// xsl:element's namespace attribute is not an xs:anyURI, or is the xmlns namespace URI.
    public static let XTDE0835 = ErrorCode("XTDE0835")

    /// A computed attribute name is not a lexical QName.
    public static let XTDE0850 = ErrorCode("XTDE0850")

    /// xsl:attribute with no namespace attribute: the effective value of the name attribute is the string xmlns.
    public static let XTDE0855 = ErrorCode("XTDE0855")

    /// A computed attribute name uses a prefix that is not bound.
    public static let XTDE0860 = ErrorCode("XTDE0860")

    /// xsl:attribute's namespace attribute is not an xs:anyURI, or is the xmlns namespace URI.
    public static let XTDE0865 = ErrorCode("XTDE0865")

    /// xsl:processing-instruction: the name is not both an NCName and a PITarget (not `xml' in any case).
    public static let XTDE0890 = ErrorCode("XTDE0890")

    /// xsl:namespace: the string value is the reserved xmlns namespace URI (the anyURI-lexical half of the rule is vacuous under XSD 1.1).
    public static let XTDE0905 = ErrorCode("XTDE0905")

    /// xsl:namespace: the name is neither a zero-length string nor an NCName, or is "xmlns".
    public static let XTDE0920 = ErrorCode("XTDE0920")

    /// xsl:namespace: the "xml" prefix and the XML namespace URI must be bound to each other, not to anything else.
    public static let XTDE0925 = ErrorCode("XTDE0925")

    /// xsl:namespace: the URI evaluates to a zero-length string.
    public static let XTDE0930 = ErrorCode("XTDE0930")

    /// xsl:number: an item in the value attribute's atomized result cannot convert to a non-negative integer.
    public static let XTDE0980 = ErrorCode("XTDE0980")

    /// A pair of sort key values cannot be ordered: the XPath lt operator raises an error for them (XSLT 3.0 §13.1.2).
    public static let XTDE1030 = ErrorCode("XTDE1030")

    /// The collation attribute of xsl:sort is not a URI the processor recognises as referring to a collation.
    public static let XTDE1035 = ErrorCode("XTDE1035")

    /// The current-group function is used when the current group is absent, or in the course of evaluating a pattern.
    public static let XTDE1061 = ErrorCode("XTDE1061")

    /// The current-grouping-key function is used when the current grouping key is absent, or in the course of evaluating a pattern.
    public static let XTDE1071 = ErrorCode("XTDE1071")

    /// It is a dynamic error if the collation URI specified to xsl:for-each-group (after resolving against the base URI) is a collation that is not recognized by the implementation.
    public static let XTDE1110 = ErrorCode("XTDE1110")

    /// The effective value of xsl:analyze-string/@regex does not conform to the regular-expression syntax.
    public static let XTDE1140 = ErrorCode("XTDE1140")

    /// The effective value of xsl:analyze-string/@flags is invalid.
    public static let XTDE1145 = ErrorCode("XTDE1145")

    /// fn:document: a fragment identifier the processor does not recognise for the media type, or one selecting something other than nodes.
    public static let XTDE1160 = ErrorCode("XTDE1160")

    /// When a URI reference is a relative reference, it is a dynamic error if no base URI is available to resolve the relative reference.
    public static let XTDE1162 = ErrorCode("XTDE1162")

    /// No xsl:key declaration with the requested name is in scope.
    public static let XTDE1260 = ErrorCode("XTDE1260")

    /// fn:map-for-key names a key that uses a collation other than the Unicode Codepoint Collation, or is defined with composite=yes (spec:xslt-40#func-map-for-key “fn:map-for-key”).
    public static let XTDE1262 = ErrorCode("XTDE1262")

    /// fn:key with no context node, or over a tree whose root is not a document node.
    public static let XTDE1270 = ErrorCode("XTDE1270")

    /// No decimal-format with the requested name is in scope.
    public static let XTDE1280 = ErrorCode("XTDE1280")

    /// A format-number picture string does not conform to F&O's sub-picture rules, evaluated within an XSLT stylesheet.
    public static let XTDE1310 = ErrorCode("XTDE1310")

    /// fn:current is evaluated when the context item is absent (as in a stylesheet function's body).
    public static let XTDE1360 = ErrorCode("XTDE1360")

    /// fn:unparsed-entity-uri: $node, or the context item when it is omitted, is in a tree whose root is not a document node.
    public static let XTDE1370 = ErrorCode("XTDE1370")

    /// fn:unparsed-entity-public-id: $node, or the context item when it is omitted, is in a tree whose root is not a document node.
    public static let XTDE1380 = ErrorCode("XTDE1380")

    /// fn:system-property argument is not a QName, or its prefix is not in scope.
    public static let XTDE1390 = ErrorCode("XTDE1390")

    /// fn:function-available argument is not a QName, or its prefix is not in scope.
    public static let XTDE1400 = ErrorCode("XTDE1400")

    /// It is a dynamic error to evaluate an extension function call under XSLT 1.0 backwards-compatible behavior when no implementation of the extension function is available.
    public static let XTDE1425 = ErrorCode("XTDE1425")

    /// fn:type-available argument is not a QName, or its prefix is not in scope.
    public static let XTDE1428 = ErrorCode("XTDE1428")

    /// fn:element-available argument is not a QName, or its prefix is not in scope.
    public static let XTDE1440 = ErrorCode("XTDE1440")

    /// An extension instruction is not available and has no xsl:fallback.
    public static let XTDE1450 = ErrorCode("XTDE1450")

    /// The format attribute of xsl:result-document is not a valid EQName, or names no output definition in the containing package.
    public static let XTDE1460 = ErrorCode("XTDE1460")

    /// xsl:result-document evaluated in temporary output state.
    public static let XTDE1480 = ErrorCode("XTDE1480")

    /// Two result documents written to the same URI.
    public static let XTDE1490 = ErrorCode("XTDE1490")

    /// A resource both read and written in one transformation, by the same absolute URI.
    public static let XTDE1500 = ErrorCode("XTDE1500")

    /// Corresponding xsl:merge-key elements of two merge sources differ in the effective value, or the presence, of lang, order, collation, case-order or data-type.
    public static let XTDE2210 = ErrorCode("XTDE2210")

    /// An input sequence to xsl:merge is not sorted by its merge keys and sort-before-merge is not yes.
    public static let XTDE2220 = ErrorCode("XTDE2220")

    /// An invocation of an abstract component was evaluated; no package supplied an implementation.
    public static let XTDE3052 = ErrorCode("XTDE3052")

    /// xsl:global-context-item specifies use="required" and no global context item was supplied.
    public static let XTDE3086 = ErrorCode("XTDE3086")

    /// xsl:evaluate: the dynamic XPath expression fails to parse or has a static error.
    public static let XTDE3160 = ErrorCode("XTDE3160")

    /// xsl:evaluate is disabled in this configuration.
    public static let XTDE3175 = ErrorCode("XTDE3175")

    /// fn:accumulator-before/after names an undeclared accumulator.
    public static let XTDE3340 = ErrorCode("XTDE3340")

    /// The accumulator has no value at this node (or is not applicable).
    public static let XTDE3350 = ErrorCode("XTDE3350")

    /// fn:accumulator-before/after called on a node of a tree to which the accumulator is not applicable — the initial match selection's tree under an initial mode whose xsl:mode does not name it in use-accumulators.
    public static let XTDE3362 = ErrorCode("XTDE3362")

    /// xsl:map: two entries with the same key.
    public static let XTDE3365 = ErrorCode("XTDE3365")

    /// An accumulator's value depends on itself.
    public static let XTDE3400 = ErrorCode("XTDE3400")

    /// The current-merge-group function is used when the current merge group is absent.
    public static let XTDE3480 = ErrorCode("XTDE3480")

    /// The $source argument of current-merge-group matches the name of no xsl:merge-source of the current merge operation.
    public static let XTDE3490 = ErrorCode("XTDE3490")

    /// The current-merge-key function is used when the current merge key is absent.
    public static let XTDE3510 = ErrorCode("XTDE3510")

    /// xsl:try cannot recover the state of a final result tree because rollback-output="no" disabled recovery.
    public static let XTDE3530 = ErrorCode("XTDE3530")

    /// xsl:message terminate="yes" was reached.
    public static let XTMM9000 = ErrorCode("XTMM9000")

    /// xsl:assert: the test attribute evaluates to false.
    public static let XTMM9001 = ErrorCode("XTMM9001")

    /// An element or attribute is not permitted where it appears.
    public static let XTSE0010 = ErrorCode("XTSE0010")

    /// An attribute value is outside its declared lexical space.
    public static let XTSE0020 = ErrorCode("XTSE0020")

    /// A stylesheet declares a construct in a reserved namespace (xsl, fn, xs, xsi, math, map, array, err, xml).
    public static let XTSE0080 = ErrorCode("XTSE0080")

    /// Static error to use a reserved namespace in the name of any extension function or extension instruction, other than a function or instruction defined in this specification or in a normatively referenced specification. It is a static error to use a prefix bound to a reserved namespace in the [xsl:]extension-element-prefixes attribute.
    public static let XTSE0085 = ErrorCode("XTSE0085")

    /// An attribute is not permitted on this element.
    public static let XTSE0090 = ErrorCode("XTSE0090")

    /// The version attribute of a stylesheet module's root is not a valid xs:decimal.
    public static let XTSE0110 = ErrorCode("XTSE0110")

    /// An xsl:stylesheet, xsl:transform, or xsl:package element must not have any text node children. (This rule applies after stripping of whitespace text nodes as described in 4.3 Stripping Whitespace from the Stylesheet.)
    public static let XTSE0120 = ErrorCode("XTSE0120")

    /// A token of the fixed-namespaces attribute has no permitted form, locates no namespace well-formed XML document as a URI, or binds xmlns, or binds xml and the XML namespace other than to each other (XSLT 4.0).
    public static let XTSE0122 = ErrorCode("XTSE0122")

    /// It is a static error if the value of an [xsl:]default-collation attribute, after resolving against the base URI, contains no URI that the implementation recognizes as a collation URI.
    public static let XTSE0125 = ErrorCode("XTSE0125")

    /// An xsl:stylesheet, xsl:transform or xsl:package element has a child element whose name has a null namespace URI.
    public static let XTSE0130 = ErrorCode("XTSE0130")

    /// Stylesheet root element is not xsl:stylesheet or xsl:transform.
    public static let XTSE0150 = ErrorCode("XTSE0150")

    /// Cannot retrieve the included or imported stylesheet module.
    public static let XTSE0165 = ErrorCode("XTSE0165")

    /// An xsl:include element is not a top-level element.
    public static let XTSE0170 = ErrorCode("XTSE0170")

    /// A stylesheet module directly or indirectly includes itself.
    public static let XTSE0180 = ErrorCode("XTSE0180")

    /// An xsl:import element is not a top-level element.
    public static let XTSE0190 = ErrorCode("XTSE0190")

    /// A stylesheet module directly or indirectly imports itself.
    public static let XTSE0210 = ErrorCode("XTSE0210")

    /// xsl:import-schema contains an xs:schema element and has a schema-location attribute, or a namespace attribute conflicting with the contained schema's target namespace.
    public static let XTSE0215 = ErrorCode("XTSE0215")

    /// An imported schema document cannot be retrieved or is not a valid schema.
    public static let XTSE0220 = ErrorCode("XTSE0220")

    /// An XSLT element that is required to be empty has content other than comments or processing instructions.
    public static let XTSE0260 = ErrorCode("XTSE0260")

    /// One stylesheet module in a package specifies input-type-annotations="strip" and another specifies "preserve" (XSLT 3.0 §4.4.1).
    public static let XTSE0265 = ErrorCode("XTSE0265")

    /// The same NameTest appears in both an xsl:strip-space and an xsl:preserve-space declaration of the same import precedence.
    public static let XTSE0270 = ErrorCode("XTSE0270")

    /// A prefixed lexical QName used as an attribute value (or within an XPath expression) in the stylesheet has a prefix with no in-scope namespace declaration.
    public static let XTSE0280 = ErrorCode("XTSE0280")

    /// An XSLT pattern is not in the pattern grammar.
    public static let XTSE0340 = ErrorCode("XTSE0340")

    /// Unescaped left curly bracket in a fixed part of an attribute value template.
    public static let XTSE0350 = ErrorCode("XTSE0350")

    /// Unescaped right curly bracket in a fixed part of an attribute value template.
    public static let XTSE0370 = ErrorCode("XTSE0370")

    /// An xsl:template has neither match nor name; or mode/priority without match; or visibility without name.
    public static let XTSE0500 = ErrorCode("XTSE0500")

    /// xsl:template/@priority is not a valid xs:decimal.
    public static let XTSE0530 = ErrorCode("XTSE0530")

    /// Two xsl:mode declarations of one mode at the same import precedence give conflicting explicit values for an attribute.
    public static let XTSE0545 = ErrorCode("XTSE0545")

    /// xsl:template/@mode: empty list, repeated token, invalid token, or #all with others.
    public static let XTSE0550 = ErrorCode("XTSE0550")

    /// Two sibling xsl:param elements have name attributes representing the same expanded QName.
    public static let XTSE0580 = ErrorCode("XTSE0580")

    /// A variable-binding element (xsl:variable, xsl:param, xsl:with-param) has both select and non-empty content.
    public static let XTSE0620 = ErrorCode("XTSE0620")

    /// A package contains more than one non-hidden binding of a global variable with the same name and the same import precedence, and none with that name at a higher precedence.
    public static let XTSE0630 = ErrorCode("XTSE0630")

    /// xsl:call-template/@name does not match any named template.
    public static let XTSE0650 = ErrorCode("XTSE0650")

    /// A package contains more than one template with the same name and the same import precedence, and none with that name at a higher precedence.
    public static let XTSE0660 = ErrorCode("XTSE0660")

    /// Two sibling xsl:with-param elements have name attributes representing the same expanded QName.
    public static let XTSE0670 = ErrorCode("XTSE0670")

    /// xsl:call-template passes a non-tunnel parameter the called template does not declare as a non-tunnel parameter (not under XSLT 1.0 behavior).
    public static let XTSE0680 = ErrorCode("XTSE0680")

    /// xsl:call-template does not supply a value for a required non-tunnel parameter.
    public static let XTSE0690 = ErrorCode("XTSE0690")

    /// A use-attribute-sets reference names an undefined xsl:attribute-set.
    public static let XTSE0710 = ErrorCode("XTSE0710")

    /// An attribute set is dependent on itself.
    public static let XTSE0720 = ErrorCode("XTSE0720")

    /// An xsl:attribute-set with streamable="yes" references, in use-attribute-sets, a set that does not specify streamable="yes".
    public static let XTSE0730 = ErrorCode("XTSE0730")

    /// A stylesheet function's name is not in a namespace.
    public static let XTSE0740 = ErrorCode("XTSE0740")

    /// An xsl:param of an xsl:function has a select attribute or content; a function's parameters take their values from the call.
    public static let XTSE0760 = ErrorCode("XTSE0760")

    /// An xsl:param child of an xsl:function specifies required="no" while a following-sibling xsl:param does not (XSLT 4.0: optional parameters come last).
    public static let XTSE0761 = ErrorCode("XTSE0761")

    /// Two xsl:function declarations have the same name and arity at the same import precedence, with no declaration of higher precedence.
    public static let XTSE0770 = ErrorCode("XTSE0770")

    /// Static error if an attribute on a literal result element is in the XSLT namespace, unless it is one of the attributes explicitly defined in this specification.
    public static let XTSE0805 = ErrorCode("XTSE0805")

    /// Static error if a namespace prefix is used within the [xsl:]exclude-result-prefixes attribute and there is no namespace binding in scope for that prefix.
    public static let XTSE0808 = ErrorCode("XTSE0808")

    /// Static error if the value #default is used within the [xsl:]exclude-result-prefixes attribute and the parent element of the [xsl:]exclude-result-prefixes attribute has no default namespace.
    public static let XTSE0809 = ErrorCode("XTSE0809")

    /// Two xsl:namespace-alias declarations share a literal namespace URI and import precedence but disagree on the target.
    public static let XTSE0810 = ErrorCode("XTSE0810")

    /// xsl:namespace-alias prefix has no in-scope declaration.
    public static let XTSE0812 = ErrorCode("XTSE0812")

    /// Static error if the select attribute of the xsl:attribute element is present unless the element has empty content.
    public static let XTSE0840 = ErrorCode("XTSE0840")

    /// Static error if the select attribute of the xsl:value-of element is present when the content of the element is non-empty.
    public static let XTSE0870 = ErrorCode("XTSE0870")

    /// Static error if the select attribute of the xsl:processing-instruction element is present unless the element has empty content.
    public static let XTSE0880 = ErrorCode("XTSE0880")

    /// xsl:namespace has select together with non-fallback content, or neither select nor content.
    public static let XTSE0910 = ErrorCode("XTSE0910")

    /// Static error if the select attribute of the xsl:comment element is present unless the element has empty content.
    public static let XTSE0940 = ErrorCode("XTSE0940")

    /// Static error if the value attribute of xsl:number is present unless the select, level, count, and from attributes are all absent.
    public static let XTSE0975 = ErrorCode("XTSE0975")

    /// An xsl:sort element with a select attribute has non-empty content.
    public static let XTSE1015 = ErrorCode("XTSE1015")

    /// Static error if an xsl:sort element other than the first in a sequence of sibling xsl:sort elements has a stable attribute.
    public static let XTSE1017 = ErrorCode("XTSE1017")

    /// An xsl:perform-sort instruction with a select attribute has content other than xsl:sort and xsl:fallback.
    public static let XTSE1040 = ErrorCode("XTSE1040")

    /// Static error if the current-group function is used within a pattern.
    public static let XTSE1060 = ErrorCode("XTSE1060")

    /// Static error if the current-grouping-key function is used within a pattern.
    public static let XTSE1070 = ErrorCode("XTSE1070")

    /// xsl:for-each-group needs exactly one grouping attribute.
    public static let XTSE1080 = ErrorCode("XTSE1080")

    /// It is a static error to specify the collation attribute or the composite attribute if neither the group-by attribute nor group-adjacent attribute is specified.
    public static let XTSE1090 = ErrorCode("XTSE1090")

    /// Static error if the xsl:analyze-string instruction contains neither an xsl:matching-substring nor an xsl:non-matching-substring element.
    public static let XTSE1130 = ErrorCode("XTSE1130")

    /// xsl:key requires exactly one of `use` or non-empty content.
    public static let XTSE1205 = ErrorCode("XTSE1205")

    /// It is a static error if the xsl:key declaration has a collation attribute whose value (after resolving against the base URI) is not a URI recognized by the implementation as referring to a collation.
    public static let XTSE1210 = ErrorCode("XTSE1210")

    /// It is a static error if there are several xsl:key declarations in the same package with the same key name and different effective collations.
    public static let XTSE1220 = ErrorCode("XTSE1220")

    /// Static error if there are several xsl:key declarations in a package with the same key name and different effective values for the composite attribute.
    public static let XTSE1222 = ErrorCode("XTSE1222")

    /// Static error if a named or unnamed decimal format contains two conflicting values for the same attribute in different xsl:decimal-format declarations having the same import precedence, unless there is another definition of the same attribute with higher import precedence.
    public static let XTSE1290 = ErrorCode("XTSE1290")

    /// Static error if the character specified in the zero-digit attribute is not a digit or is a digit that does not have the numeric value zero.
    public static let XTSE1295 = ErrorCode("XTSE1295")

    /// Static error if, for any named or unnamed decimal format, the variables representing characters used in a picture string do not each have distinct values. These variables are decimal-separator-sign, grouping-sign, percent-sign, per-mille-sign, digit-zero-sign, digit-sign, and pattern-separator-sign.
    public static let XTSE1300 = ErrorCode("XTSE1300")

    /// Static error if there is no namespace bound to the prefix on the element bearing the [xsl:]extension-element-prefixes attribute or, when #default is specified, if there is no default namespace.
    public static let XTSE1430 = ErrorCode("XTSE1430")

    /// An instruction (xsl:source-document, xsl:element, xsl:attribute, xsl:copy, xsl:copy-of, or a literal result element) has both a `type` and a `validation` attribute.
    public static let XTSE1505 = ErrorCode("XTSE1505")

    /// The type attribute of xsl:element/attribute/copy/copy-of/document (or xsl:type on a literal result element) is not a valid, resolvable type name.
    public static let XTSE1520 = ErrorCode("XTSE1520")

    /// xsl:attribute's type attribute refers to a complex type definition.
    public static let XTSE1530 = ErrorCode("XTSE1530")

    /// Static error if two xsl:output declarations within an output definition specify explicit values for the same attribute (other than cdata-section-elements, suppress-indentation, and use-character-maps), with the values of the attributes being not equal, unless there is another xsl:output declaration within the same output definition that has higher import precedence and that specifies an explicit value for the same attribute.
    public static let XTSE1560 = ErrorCode("XTSE1560")

    /// xsl:output's method is no valid EQName, or an unprefixed one names no Serialization 3.1 method.
    public static let XTSE1570 = ErrorCode("XTSE1570")

    /// Two or more xsl:character-map declarations with the same name and the same import precedence, and none higher.
    public static let XTSE1580 = ErrorCode("XTSE1580")

    /// A use-character-maps name on xsl:output or xsl:character-map matches no xsl:character-map in the containing package.
    public static let XTSE1590 = ErrorCode("XTSE1590")

    /// An xsl:character-map references itself, directly or indirectly, through use-character-maps.
    public static let XTSE1600 = ErrorCode("XTSE1600")

    /// xsl:import-schema in a processor that is not schema-aware.
    public static let XTSE1650 = ErrorCode("XTSE1650")

    /// xsl:element requires a name attribute.
    public static let XTSE1660 = ErrorCode("XTSE1660")

    /// Two xsl:merge-source children of one xsl:merge have different numbers of xsl:merge-key children.
    public static let XTSE2200 = ErrorCode("XTSE2200")

    /// xsl:use-package names a package that is not available at the requested version.
    public static let XTSE3000 = ErrorCode("XTSE3000")

    /// An xsl:use-package appears in a stylesheet module not at the stylesheet level of the package's principal module.
    public static let XTSE3008 = ErrorCode("XTSE3008")

    /// A component's explicit exposed visibility (xsl:expose naming it) is inconsistent with its declared visibility.
    public static let XTSE3010 = ErrorCode("XTSE3010")

    /// A non-wildcard token in xsl:expose/@names matches no component in the containing package.
    public static let XTSE3020 = ErrorCode("XTSE3020")

    /// xsl:expose with component="*" has a `names` attribute that is not a wildcard.
    public static let XTSE3022 = ErrorCode("XTSE3022")

    /// An xsl:expose declaration would make a component abstract when it is not declared abstract.
    public static let XTSE3025 = ErrorCode("XTSE3025")

    /// A non-wildcard token in xsl:accept/@names matches no component in the used package.
    public static let XTSE3030 = ErrorCode("XTSE3030")

    /// The component attribute of xsl:accept specifies * (all component kinds) and the names attribute is not a wildcard.
    public static let XTSE3032 = ErrorCode("XTSE3032")

    /// The visibility an xsl:accept assigns is incompatible with the component's visibility in the used package.
    public static let XTSE3040 = ErrorCode("XTSE3040")

    /// Two or more homonymous components are accepted into one package with a visibility other than hidden.
    public static let XTSE3050 = ErrorCode("XTSE3050")

    /// A non-wildcard token in xsl:accept/@names matches a component declared in an xsl:override child of the same xsl:use-package.
    public static let XTSE3051 = ErrorCode("XTSE3051")

    /// A component declaration in xsl:override is homonymous with another declaration of the using package, regardless of import precedence.
    public static let XTSE3055 = ErrorCode("XTSE3055")

    /// An xsl:override child is not homonymous with any component of the used package.
    public static let XTSE3058 = ErrorCode("XTSE3058")

    /// The component an xsl:override declaration refers to has a visibility other than public or abstract.
    public static let XTSE3060 = ErrorCode("XTSE3060")

    /// The signature of an overriding component is not compatible with the component it overrides.
    public static let XTSE3070 = ErrorCode("XTSE3070")

    /// A top-level package (as distinct from a library package) contains a component whose visibility is abstract.
    public static let XTSE3080 = ErrorCode("XTSE3080")

    /// An xsl:package with declared-modes="yes" refers to a mode (explicitly, or the unnamed mode implicitly) that it neither declares with xsl:mode nor accepts from a used package.
    public static let XTSE3085 = ErrorCode("XTSE3085")

    /// More than one xsl:global-context-item declaration within one stylesheet module, or inconsistent declarations across modules.
    public static let XTSE3087 = ErrorCode("XTSE3087")

    /// xsl:context-item has both an `as` attribute and use="absent".
    public static let XTSE3088 = ErrorCode("XTSE3088")

    /// xsl:global-context-item has both an `as` attribute and use="absent".
    public static let XTSE3089 = ErrorCode("XTSE3089")

    /// A template rule in a mode declared typed="strict" has a match pattern whose leading element-axis EQName names no global element declaration in the in-scope schema components.
    public static let XTSE3105 = ErrorCode("XTSE3105")

    /// xsl:break/xsl:next-iteration appears outside tail position in an xsl:iterate body.
    public static let XTSE3120 = ErrorCode("XTSE3120")

    /// xsl:break/xsl:on-completion cannot have both select and body.
    public static let XTSE3125 = ErrorCode("XTSE3125")

    /// An xsl:with-param of xsl:next-iteration names no xsl:param of the innermost containing xsl:iterate.
    public static let XTSE3130 = ErrorCode("XTSE3130")

    /// Static error if the select attribute of the xsl:try element is present and the element has children other than xsl:catch and xsl:fallback elements.
    public static let XTSE3140 = ErrorCode("XTSE3140")

    /// Static error if the select attribute of the xsl:catch element is present unless the element has empty content.
    public static let XTSE3150 = ErrorCode("XTSE3150")

    /// An xsl:function with no xsl:param children has a streamability attribute with a value other than unclassified.
    public static let XTSE3155 = ErrorCode("XTSE3155")

    /// xsl:sequence, xsl:on-empty or xsl:on-non-empty has both a select attribute and a sequence constructor.
    public static let XTSE3185 = ErrorCode("XTSE3185")

    /// Two sibling xsl:merge-source elements have the same name.
    public static let XTSE3190 = ErrorCode("XTSE3190")

    /// An xsl:merge-source combines for-each-item with for-each-source, use-accumulators or streamable, or has use-accumulators without for-each-source.
    public static let XTSE3195 = ErrorCode("XTSE3195")

    /// An xsl:merge-key element with a select attribute has non-empty content.
    public static let XTSE3200 = ErrorCode("XTSE3200")

    /// xsl:map-entry has both a select attribute and content.
    public static let XTSE3280 = ErrorCode("XTSE3280")

    /// A use-accumulators list contains an invalid token, a duplicate, #all beside another value, or a name that is not a declared-streamable accumulator visible in the package.
    public static let XTSE3300 = ErrorCode("XTSE3300")

    /// A package contains two or more non-hidden accumulators with the same expanded QName and the same import precedence, and none at a higher precedence.
    public static let XTSE3350 = ErrorCode("XTSE3350")

    /// An xsl:accumulator-rule specifies capture="yes" without phase="end" (spec:xslt-40#capturing-accumulators “Capturing Accumulators”).
    public static let XTSE3355 = ErrorCode("XTSE3355")

    /// A package contains a construct declared streamable that is not guaranteed-streamable by the streamability analysis.
    public static let XTSE3430 = ErrorCode("XTSE3430")

    /// A template rule inside xsl:override names #all or the unnamed mode (explicitly, via #default, or by omitting mode=).
    public static let XTSE3440 = ErrorCode("XTSE3440")

    /// Static error if a variable declared with static="yes" is inconsistent with another static variable of the same name that is declared earlier in stylesheet tree order and that has lower import precedence.
    public static let XTSE3450 = ErrorCode("XTSE3450")

    /// xsl:apply-imports in a template rule declared within xsl:override.
    public static let XTSE3460 = ErrorCode("XTSE3460")

    /// The current-merge-group function is used within a pattern.
    public static let XTSE3470 = ErrorCode("XTSE3470")

    /// The current-merge-key function is used within a pattern.
    public static let XTSE3500 = ErrorCode("XTSE3500")

    /// A parameter to xsl:iterate is implicitly mandatory.
    public static let XTSE3520 = ErrorCode("XTSE3520")

    /// An xsl:mode declaration with one or more xsl:template children has no name attribute (XSLT 4.0 enclosing modes).
    public static let XTSE4005 = ErrorCode("XTSE4005")

    /// An xsl:mode declaration has a child xsl:template with a name attribute, with a mode attribute, or with no match attribute (XSLT 4.0).
    public static let XTSE4010 = ErrorCode("XTSE4010")

    /// An enclosing xsl:mode, or one of its child xsl:template elements, has a default-mode attribute differing from the mode's name (XSLT 4.0).
    public static let XTSE4015 = ErrorCode("XTSE4015")

    /// A package contains an enclosing xsl:mode and an xsl:template outside it that references that mode in its mode attribute (XSLT 4.0).
    public static let XTSE4020 = ErrorCode("XTSE4020")

    /// A package contains an enclosing xsl:mode and a second xsl:mode with the same name and the same import precedence (XSLT 4.0).
    public static let XTSE4025 = ErrorCode("XTSE4025")

    /// A package contains two xsl:item-type or xsl:record-type declarations having the same name and the same import precedence (XSLT 4.0).
    public static let XTSE4030 = ErrorCode("XTSE4030")

    /// An item type named N contains in its as attribute a reference to N, or to an item type that references N directly or indirectly (XSLT 4.0).
    public static let XTSE4035 = ErrorCode("XTSE4035")

    /// A template rule has an as attribute S and is applicable to a mode declared with an as attribute T, and S is not a subtype of T (XSLT 4.0).
    public static let XTSE4040 = ErrorCode("XTSE4040")

    /// The value of an [xsl:]schema-role in a stylesheet package does not match the value of the role attribute on some xsl:import-schema element in the same package (XSLT 4.0).
    public static let XTSE4045 = ErrorCode("XTSE4045")

    /// The result of evaluating an xsl:template's sequence constructor does not match the template's declared `as` type. XSLT 3.0 §6.1: "It is a type error if the result of evaluating the sequence constructor cannot be converted to the required type". Declared, NOT yet raised — xsl:template/@as performs no conversion at all in this engine (measured 2026-08-30 against Saxon, 3 cells NO-ERROR vs XTTE0505; chipped as task_6f2620af, a different judgment from the code-assignment arc that found it).
    public static let XTTE0505 = ErrorCode("XTTE0505")

    /// xsl:apply-templates with no select attribute evaluated when the context item is not a node.
    public static let XTTE0510 = ErrorCode("XTTE0510")

    /// Value does not match the declared `as` type.
    public static let XTTE0570 = ErrorCode("XTTE0570")

    /// Conversion of a supplied parameter value to its required type fails; also reused when a supplied context item does not match xsl:context-item / xsl:global-context-item's declared type.
    public static let XTTE0590 = ErrorCode("XTTE0590")

    /// A parameter's DEFAULT value does not match its declared `as` type. NOT AN XSLT 3.0 CODE — a plain substring search over specs/xslt-rec30.xml finds nothing; it is XSLT 2.0's: "If a default value is given explicitly, that is, if there is either a select attribute or a non-empty sequence constructor, then it is a type error if the default value cannot be converted to the required type, using the function conversion rules". Adopted for 3.0 too on three agreeing warrants — XSLT30TS pins it (tests/misc/error/error-0600a.xsl), Saxon raises it for a 3.0 stylesheet and is internally consistent (with-param -> XTTE0590, param default -> XTTE0600), and XTTE0590's own wording is "the SUPPLIED value of a parameter", which a default is not. Raised via COERCE-DEFAULT-PARAM-FOR-AS.
    public static let XTTE0600 = ErrorCode("XTTE0600")

    /// The result of an xsl:function does not match the function's declared `as` type. XSLT 3.0 assigns this code to the FUNCTION RESULT specifically, where XTTE0570 is the VARIABLE's: "If the as attribute [of xsl:function] is specified, then the result evaluated by the sequence constructor ... is converted to the required type, using the function conversion rules. It is a type error if this conversion fails". RAISED since 2026-08-30: APPLY-USER-XSL-FUNCTION binds *AS-CONVERSION-CODE* to it around the shared COERCE-PARAM-VALUE-FOR-AS, arbitrated against Saxon-HE 12.9 (3 cells, all three failure modes).
    public static let XTTE0780 = ErrorCode("XTTE0780")

    /// xsl:copy with no `select` evaluated when the context item is absent.
    public static let XTTE0945 = ErrorCode("XTTE0945")

    /// xsl:copy or xsl:copy-of with validation="preserve" copies a node with namespace-sensitive content (a typed value holding xs:QName or xs:NOTATION) under copy-namespaces="no", or such an attribute without its parent element.
    public static let XTTE0950 = ErrorCode("XTTE0950")

    /// xsl:number with no value or select attribute is evaluated when the context item is not a node.
    public static let XTTE0990 = ErrorCode("XTTE0990")

    /// xsl:number: the result of evaluating the select attribute is anything other than a single node.
    public static let XTTE1000 = ErrorCode("XTTE1000")

    /// xsl:sort: a sort key value is a sequence of more than one item (XSLT 3.0 §13.1.3; XSLT 1.0 behaviour would take the first).
    public static let XTTE1020 = ErrorCode("XTTE1020")

    /// group-adjacent did not yield exactly one grouping key.
    public static let XTTE1100 = ErrorCode("XTTE1100")

    /// group-starting-with/group-ending-with population is not nodes.
    public static let XTTE1120 = ErrorCode("XTTE1120")

    /// validation=strict: schema validity assessment found the constructed node invalid.
    public static let XTTE1510 = ErrorCode("XTTE1510")

    /// validation=strict: no matching top-level declaration in the schema.
    public static let XTTE1512 = ErrorCode("XTTE1512")

    /// validation=lax: schema validity assessment found the constructed node invalid.
    public static let XTTE1515 = ErrorCode("XTTE1515")

    /// xsl:copy or xsl:copy-of's type attribute refers to a complex type definition and an item being copied is an attribute node.
    public static let XTTE1535 = ErrorCode("XTTE1535")

    /// type= names a type the constructed element/attribute fails schema validity assessment against.
    public static let XTTE1540 = ErrorCode("XTTE1540")

    /// A constructed attribute cannot be validated against a type derived from xs:QName or xs:NOTATION.
    public static let XTTE1545 = ErrorCode("XTTE1545")

    /// A validated document node's children are not exactly one element, no text, and any comments and processing instructions.
    public static let XTTE1550 = ErrorCode("XTTE1550")

    /// When validating a document node, document-level constraints (such as ID/IDREF constraints) are not satisfied.
    public static let XTTE1555 = ErrorCode("XTTE1555")

    /// An item selected by a merge key in one input sequence is not comparable using the XPath le operator with one selected by the corresponding key in another.
    public static let XTTE2230 = ErrorCode("XTTE2230")

    /// A required context item (xsl:context-item use="required") was not supplied to a template invoked by name.
    public static let XTTE3090 = ErrorCode("XTTE3090")

    /// xsl:apply-templates in a mode declared typed="yes", "strict" or "lax" selected an element or attribute whose type annotation is xs:untyped or xs:untypedAtomic.
    public static let XTTE3100 = ErrorCode("XTTE3100")

    /// xsl:apply-templates in a mode declared typed="no" selected an element or attribute whose type annotation is anything other than xs:untyped or xs:untypedAtomic.
    public static let XTTE3110 = ErrorCode("XTTE3110")

    /// xsl:evaluate: the with-params expression is not a single map of type map(xs:QName, item()*).
    public static let XTTE3165 = ErrorCode("XTTE3165")

    /// xsl:evaluate: the namespace-context expression is not a single node.
    public static let XTTE3170 = ErrorCode("XTTE3170")

    /// xsl:copy/@select selected more than one item.
    public static let XTTE3180 = ErrorCode("XTTE3180")

    /// xsl:evaluate: the result does not match the `as` type.
    public static let XTTE3210 = ErrorCode("XTTE3210")

    /// fn:accumulator-before/after called when the context item is not a node, or is an attribute/namespace node.
    public static let XTTE3360 = ErrorCode("XTTE3360")

    /// xsl:map content is not a sequence of maps, or a map-entry key is not one atomic value.
    public static let XTTE3375 = ErrorCode("XTTE3375")

    /// An xsl:array instruction with a for-each attribute includes JNode items mixed (in the same array member) with non-JNode items (XSLT 4.0).
    public static let XTTE4060 = ErrorCode("XTTE4060")

    /// In a replace expression where value of is not specified, it is a dynamic error if the node returned by the target expression does not have a parent.
    public static let XUDY0009 = ErrorCode("XUDY0009")

    /// In a copy modify expression, it is a dynamic error if the modify clause modifies any node that was not created by the copy clause.
    public static let XUDY0014 = ErrorCode("XUDY0014")

    /// It is a dynamic error if any node is the target of more than one rename expression within the same query.
    public static let XUDY0015 = ErrorCode("XUDY0015")

    /// It is a dynamic error if any node is the target of more than one replace expression (without value of being specified) within the same query.
    public static let XUDY0016 = ErrorCode("XUDY0016")

    /// It is a dynamic error if any node is the target of more than one replace value of expression within the same query.
    public static let XUDY0017 = ErrorCode("XUDY0017")

    /// It is a dynamic error if the XDM instance that would result from applying all the updates in a query violates any constraint specified in [XQuery and XPath Data Model (XDM) 3.0]. In this case, none of the updates in the query are made effective.
    public static let XUDY0021 = ErrorCode("XUDY0021")

    /// It is a dynamic error if an insert, replace, or rename expression affects an element node by introducing a new namespace binding that conflicts with one of its existing namespace bindings.
    public static let XUDY0023 = ErrorCode("XUDY0023")

    /// It is a dynamic error if the effect of a set of updating expressions is to introduce conflicting namespace bindings into an element node.
    public static let XUDY0024 = ErrorCode("XUDY0024")

    /// It is a dynamic error if the target expression of an insert, replace, or rename expression evaluates to an empty sequence.
    public static let XUDY0027 = ErrorCode("XUDY0027")

    /// In an insert expression where before or after is specified, it is a dynamic error if the node returned by the target expression does not have a parent.
    public static let XUDY0029 = ErrorCode("XUDY0029")

    /// It is a dynamic error if an insert expression specifies the insertion of an attribute node before or after a child of a document node.
    public static let XUDY0030 = ErrorCode("XUDY0030")

    /// It is a dynamic error if multiple calls to fn:put in the same snapshot specify the same URI (after resolution of relative URIs).
    public static let XUDY0031 = ErrorCode("XUDY0031")

    /// It is a dynamic error if the pending update list returned by the modify expression of a CopyModifyExpr or TransformWithExpr contains a upd:put update primitive.
    public static let XUDY0037 = ErrorCode("XUDY0037")

    /// It is a dynamic error if the function returned by the PrimaryExpr of a dynamic function invocation is an updating function, and the dynamic function invocation is not a partial function application.
    public static let XUDY0038 = ErrorCode("XUDY0038")

    /// It is a static error if an updating expression is used where the expression category rules prohibit it.
    public static let XUST0001 = ErrorCode("XUST0001")

    /// It is a static error if a Prolog contains more than one revalidation declaration.
    public static let XUST0003 = ErrorCode("XUST0003")

    /// It is a static error if a revalidation declaration in a Prolog specifies a revalidation mode that is not supported by the current implementation.
    public static let XUST0026 = ErrorCode("XUST0026")

    /// It is a static error if an %updating or %simple annotation is used on a VarDecl.
    public static let XUST0032 = ErrorCode("XUST0032")

    /// It is a static error to use more than one %updating or %simple annotation in a given annotation set.
    public static let XUST0033 = ErrorCode("XUST0033")

    /// It is a type error if the insertion sequence of an insert expression contains an attribute node following a node that is not an attribute node.
    public static let XUTY0004 = ErrorCode("XUTY0004")

    /// In an insert expression where into, as first into, or as last into is specified, it is a type error if the target expression returns a non-empty result that does not consist of a single element or document node.
    public static let XUTY0005 = ErrorCode("XUTY0005")

    /// In an insert expression where before or after is specified, it is a type error if the target expression returns a non-empty result that does not consist of a single element, text, comment, or processing instruction node.
    public static let XUTY0006 = ErrorCode("XUTY0006")

    /// It is a type error if the target expression of a delete expression does not return a sequence of zero or more nodes.
    public static let XUTY0007 = ErrorCode("XUTY0007")

    /// In a replace expression, it is a type error if the target expression returns a non-empty result that does not consist of a single element, attribute, text, comment, or processing instruction node.
    public static let XUTY0008 = ErrorCode("XUTY0008")

    /// In a replace expression where value of is not specified and the target is an element, text, comment, or processing instruction node, it is a type error if the replacement sequence does not consist of zero or more element, text, comment, or processing instruction nodes.
    public static let XUTY0010 = ErrorCode("XUTY0010")

    /// In a replace expression where value of is not specified and the target is an attribute node, it is a type error if the replacement sequence does not consist of zero or more attribute nodes.
    public static let XUTY0011 = ErrorCode("XUTY0011")

    /// In a rename expression, it is a type error if the target expression returns a non-empty result that does not consist of a single element, attribute, or processing instruction node.
    public static let XUTY0012 = ErrorCode("XUTY0012")

    /// In a copy modify expression, it is a type error if a source expression in the copy clause does not return a single node.
    public static let XUTY0013 = ErrorCode("XUTY0013")

    /// It is a type error if an insert expression specifies the insertion of an attribute node into a document node.
    public static let XUTY0022 = ErrorCode("XUTY0022")

    /// Every code the engine declares, with its one-line
    /// gloss. Present so a Swift-side diagnostic can say what
    /// a code MEANS without a second copy of the table.
    public static let catalogue: [String: String] = [
        "CXSR0001": "Under *STRICT-READINGS*, a schema holding an XSD 1.1 assertion (xs:assert or xs:assertion), which this processor does not evaluate, is refused (DOM:+SKIPPED-REC-FEATURES+ :xsd-assertions).",
        "CXSR0002": "Under *STRICT-READINGS*, a schema holding an identity constraint (xs:unique, xs:key, xs:keyref) whose selector or field is outside the restricted XPath of XSD 1.1 Part 1 §3.11.6, or names an unresolved prefix or refer, or a refer that names no key or unique, is refused (DOM:+SKIPPED-REC-FEATURES+ :xsd-identity-constraint-paths).",
        "CXSR0003": "Under *STRICT-READINGS*, a schema holding an identity constraint (xs:unique, xs:key, xs:keyref) whose selector or field has a step in the xmlns namespace, which selects nothing, is refused (DOM:+SKIPPED-REC-FEATURES+ :xsd-identity-constraint-xmlns-steps).",
        "FOAP0001": "fn:apply supplied the wrong number of arguments.",
        "FOAR0001": "Division by zero (exact-typed operands).",
        "FOAR0002": "Numeric operation overflow or underflow.",
        "FOAY0001": "Array index out of bounds.",
        "FOAY0002": "Negative array length requested.",
        "FOCA0002": "Invalid lexical value: a value has the lexical form of neither a QName nor a URI where one is required (fn:QName, fn:resolve-QName), OR a float/double NaN/INF/-INF is cast to xs:decimal or to the xs:integer family (F&O 18.1.2.3, 18.1.2.4).",
        "FOCA0005": "NaN supplied as a float/double value in a context that forbids it.",
        "FOCH0001": "Codepoint not valid.",
        "FOCH0002": "Unsupported collation.",
        "FOCH0003": "Unsupported normalization form.",
        "FOCH0005": "Raised by fn:char if the supplied character name is not recognized, or if it represents a codepoint that is not a permitted character.",
        "FOCV0001": "CSV data does not conform to the required grammar (F&O 4.0).",
        "FOCV0002": "A CSV separator, quote character or comment marker is not one character, is a newline, or has two roles (F&O 4.0).",
        "FOCV0004": "A column name passed to a parsed CSV's get function is not in its column index (F&O 4.0).",
        "FODC0001": "No context document: fn:id, fn:idref or fn:element-with-id given a node whose tree's root is not a document node.",
        "FODC0002": "Error retrieving a resource.",
        "FODC0005": "Raised (optionally) by fn:doc and fn:doc-available if the argument is not a valid URI reference.",
        "FODC0006": "String passed to fn:parse-xml is not well-formed.",
        "FODC0007": "Raised by fn:parse-xml if DTD validation is requested and the supplied string has no DTD or is not valid against the DTD (and by fn:doc and fn:document likewise, F&O 4.0).",
        "FODC0008": "Raised when the xsd-validation option to fn:parse-xml is supplied, and the value is not one of the permitted values; for example if the option type Q{U}NNN is used, and Q{U}NNN does not identify a type in the static context.",
        "FODC0011": "String passed to fn:parse-html is not a well-formed HTML document (F&O 4.0).",
        "FODC0013": "Raised when the options supplied to functions such as fn:doc or fn:parse-xml request features that are not available, for example DTD validation or XInclude processing.",
        "FODC0014": "Raised by fn:parse-xml if XSD validation is requested and the XML document represented by the supplied string is not valid against the relevant XSD schema (and by fn:doc likewise, F&O 4.0).",
        "FODC0015": "Unable to compile schema for fn:xsd-validator (F&O 4.0).",
        "FODC0016": "Raised by (for example) fn:doc and fn:parse-xml if external resources are required (such as external entities) and the trust-external option is not set to true.",
        "FODF1280": "Unknown decimal format name.",
        "FODF1290": "This error is raised if a decimal format value supplied to fn:format-number is not valid for the associated property, or if the properties of the decimal format resulting from a supplied map do not have distinct values (F&O 4.0).",
        "FODF1310": "Invalid fn:format-number picture string.",
        "FODT0001": "Overflow/underflow in date/time arithmetic.",
        "FODT0002": "Overflow/underflow in duration arithmetic.",
        "FODT0003": "Invalid timezone value.",
        "FODT0004": "No timezone data available for the given date/time and place (F&O 4.0, fn:civil-timezone).",
        "FODT0005": "Invalid combination of date/time fields (F&O 4.0, fn:build-dateTime).",
        "FOER0000": "Unidentified error (fn:error with no arguments).",
        "FOFD1340": "Invalid date/time formatting picture string.",
        "FOFD1350": "Component specifier not available in picture.",
        "FOHA0001": "Unknown hash algorithm: not one the implementation supports (F&O 4.0).",
        "FOJS0001": "JSON syntax error.",
        "FOJS0003": "Duplicate key in JSON, with duplicates=reject.",
        "FOJS0005": "Invalid option for a JSON function.",
        "FOJS0006": "Invalid XML representation of JSON.",
        "FOJS0007": "fn:xml-to-json: a string labeled escaped=\"true\", or a key labeled escaped-key=\"true\", contains an invalid JSON escape sequence (F&O 3.1 §17.5.4).",
        "FOJS0008": "Cannot convert element to map: the selected layout is unsuitable for the element, or the plan makes it an error (F&O 4.0).",
        "FOJS0009": "Cannot convert map to element (F&O 4.0).",
        "FOJS0010": "Value not convertible to the type its conversion plan prescribes (F&O 4.0).",
        "FONS0004": "No namespace binding found for prefix.",
        "FONS0005": "Base URI not defined in the static context.",
        "FOPA0001": "Raised by fn:path if the node supplied in the origin option is not an ancestor of the $node whose relative path is required.",
        "FOQM0001": "Raised by fn:load-xquery-module if the supplied module URI is zero-length.",
        "FOQM0002": "Raised by fn:load-xquery-module if no module can be found with the supplied module URI.",
        "FOQM0003": "Raised by fn:load-xquery-module if a static error (including a statically-detected type error) is encountered when processing the library module.",
        "FOQM0005": "Raised by fn:load-xquery-module if a value is supplied for the initial context item or for an external variable, and the value does not conform to the required type declared in the dynamically loaded module.",
        "FOQM0006": "Raised by fn:load-xquery-module if no XQuery processor is available supporting the requested XQuery version (or if none is available at all).",
        "FORG0001": "Invalid value for cast or constructor.",
        "FORG0002": "Invalid argument to fn:resolve-uri.",
        "FORG0003": "fn:zero-or-one called with a sequence of more than one item.",
        "FORG0004": "fn:one-or-more called with an empty sequence.",
        "FORG0005": "fn:exactly-one called with a sequence of other than one item.",
        "FORG0006": "Effective boolean value undefined for this operand.",
        "FORG0008": "Raised by fn:dateTime if the two arguments both have timezones and the timezones are different.",
        "FORG0010": "Raised when the input to fn:parse-ietf-date does not match the prescribed grammar, or when it represents an invalid date/time such as 31 February.",
        "FORG0011": "Raised when the radix supplied to fn:parse-integer is not in the range 2 to 36.",
        "FORG0012": "Raised when the digits in the string supplied to fn:parse-integer are not in the range appropriate to the chosen radix.",
        "FORX0001": "Invalid regular-expression flags.",
        "FORX0002": "Invalid regular expression.",
        "FORX0003": "Regular expression matches the zero-length string.",
        "FORX0004": "Invalid replacement string.",
        "FOTY0012": "Raised by fn:data, or by implicit atomization, if applied to a node with no typed value, the main example being an element validated against a complex type that defines it to have element-only content.",
        "FOTY0013": "A map has no typed value; it cannot be atomized.",
        "FOTY0014": "A function item has no string value.",
        "FOTY0015": "A function item cannot be compared with fn:deep-equal.",
        "FOUP0001": "It is a dynamic error if the first operand of fn:put is not a node of a supported kind.",
        "FOUP0002": "It is a dynamic error if the second operand of fn:put is not a valid lexical representation of the xs:anyURI type.",
        "FOUP0003": "Selected node does not belong to the supplied value (fn:update, F&O 4.0).",
        "FOUP0004": "Invalid replacement (fn:update, F&O 4.0).",
        "FOUR0001": "A URI's authority has an open square bracket with no close square bracket (F&O 4.0).",
        "FOUT1170": "Cannot read a resource for fn:unparsed-text.",
        "FOUT1190": "Cannot decode resource content.",
        "FOUT1200": "A dynamic error is raised if $encoding is absent and the processor cannot infer the encoding using external information and the encoding is not UTF-8.",
        "FOXT0001": "fn:transform: no suitable XSLT processor is available, or its API does not support a requested feature (F&O 3.1 §16.3.2).",
        "FOXT0002": "fn:transform: an error in the supplied options, such as two mutually exclusive ones (F&O 3.1 §16.3.2).",
        "FOXX0001": "Invalid options passed to a function.",
        "SENR0001": "Sequence normalization: an attribute node, a namespace node or a function item in the sequence to serialize.",
        "SEPM0004": "doctype-system, or standalone other than omit, with a result whose root has text-node children or more than one element child.",
        "SEPM0009": "omit-xml-declaration=yes with standalone other than omit, or with a version other than 1.0 and a doctype-system.",
        "SEPM0010": "The xml or xhtml output method with undeclare-prefixes=yes and version 1.0: prefix undeclaration is not possible in Namespaces in XML 1.0.",
        "SEPM0016": "A serialization parameter value is invalid for its defined domain.",
        "SEPM0017": "A serialization parameter document is not an output:serialization-parameters instance.",
        "SEPM0018": "The use-character-maps setting extracted from a serialization-parameters instance maps a character to more than one string.",
        "SEPM0019": "A serialization-parameters instance specifies the value of the same parameter more than once.",
        "SERE0006": "The serialized result would not be well-formed under the requested XML version: a C0 control character under version 1.0.",
        "SERE0008": "A character cannot be represented in the output encoding where a character reference is not allowed.",
        "SERE0012": "normalization-form is fully-normalized and a relevant construct of the result begins with a composing character.",
        "SERE0014": "The html output method below HTML5 with a control character HTML does not permit.",
        "SERE0015": "The html output method with `>' inside a processing instruction.",
        "SERE0020": "JSON output method: a numeric value (NaN, INF) cannot be represented as a JSON number.",
        "SERE0021": "JSON output method: an item of a type the method does not serialize (a function item).",
        "SERE0022": "JSON output method: two keys of a map have the same string value and allow-duplicate-names is no.",
        "SERE0023": "JSON output method: a sequence of more than one item cannot be one JSON value.",
        "SERE0024": "Canonicalization failed: the output is not a well-formed XML document, or it binds a relative namespace URI (Serialization 4.0).",
        "SERE0025": "It is an error if the value being serialized using the CSV output method is not a supported CSV structure; in particular, if it is neither a map containing a rows entry nor a sequence of arrays, or if a member of a row array is not a single atomic item (Serialization 4.0).",
        "SESU0007": "The serializer does not support the requested encoding.",
        "SESU0011": "The serializer does not support the requested normalization form.",
        "SESU0013": "The serializer does not support the requested XML or HTML version.",
        "XPDY0000": "Dynamic error (unclassified).",
        "XPDY0002": "Context item is absent.",
        "XPDY0050": "Operand of `treat as` does not match the type.",
        "XPDY0130": "Implementation-defined limit exceeded.",
        "XPST0003": "Expression is not a valid instance of the grammar.",
        "XPST0005": "Inferred static type is empty-sequence() for an expression other than () or data(()).",
        "XPST0008": "Reference to an undeclared name (variable or type).",
        "XPST0017": "Function name and arity do not match any in-scope signature.",
        "XPST0021": "It is a static error if two fields in a record declaration have the same name.",
        "XPST0023": "It is a static error if a recursive record type cannot be instantiated (typically because it contains a self-reference that is neither optional nor emptiable). Processors are not required to detect this error.",
        "XPST0051": "Unknown atomic type name in a sequence type.",
        "XPST0080": "Cast/castable target must not be xs:NOTATION, xs:anySimpleType or xs:anyAtomicType.",
        "XPST0081": "Namespace prefix cannot be resolved.",
        "XPST0152": "It is a static error if a key type named in a TypedMapType is not a generalized atomic type.",
        "XPST0154": "It is a static error if a URIQualifiedName includes a prefix but no URI.",
        "XPTY0004": "Type error: value does not match the required type.",
        "XPTY0018": "The last step of a path yielded both nodes and non-nodes.",
        "XPTY0019": "Result of a non-final path step contains a non-node.",
        "XPTY0020": "Context item for an axis step is not a node.",
        "XPTY0117": "Function conversion: xs:untypedAtomic is not converted to xs:QName or xs:NOTATION (3.1.5.2).",
        "XQDY0025": "It is a dynamic error if any attribute of a constructed element does not have a name that is distinct from the names of all other attributes of the constructed element.",
        "XQDY0026": "It is a dynamic error if the result of the content expression of a computed processing instruction constructor contains the string \"?>\".",
        "XQDY0027": "In a validate expression, it is a dynamic error if the root element information item in the PSVI resulting from validation does not have the expected validity property: valid if validation mode is strict, or either valid or notKnown if validation mode is lax.",
        "XQDY0041": "It is a dynamic error if the value of the name expression in a computed processing instruction constructor cannot be cast to the type xs:NCName.",
        "XQDY0044": "It is a dynamic error the node-name of a node constructed by a computed attribute constructor has any of the following properties: Its namespace prefix is xmlns. It has no namespace prefix and its local name is xmlns. Its namespace URI is http://www.w3.org/2000/xmlns/. Its namespace prefix is xml and its namespace URI is not http://www.w3.org/XML/1998/namespace. Its namespace prefix is other than xml and its namespace URI is http://www.w3.org/XML/1998/namespace.",
        "XQDY0054": "It is a dynamic error if a cycle is encountered in the definition of a module's dynamic context components, for example because of a cycle in variable declarations.",
        "XQDY0061": "It is a dynamic error if the operand of a validate expression is a document node whose children do not consist of exactly one element node and zero or more comment and processing instruction nodes, in any order.",
        "XQDY0064": "It is a dynamic error if the value of the name expression in a computed processing instruction constructor is equal to \"XML\" (in any combination of upper and lower case).",
        "XQDY0072": "It is a dynamic error if the result of the content expression of a computed comment constructor contains two adjacent hyphens or ends with a hyphen.",
        "XQDY0074": "It is a dynamic error if the value of the name expression in a computed element or attribute constructor cannot be converted to an expanded QName (for example, because it contains a namespace prefix not found in statically known namespaces.)",
        "XQDY0084": "It is a dynamic error if the element validated by a validate statement does not have a top-level element declaration in the in-scope element declarations, if validation mode is strict.",
        "XQDY0096": "It is a dynamic error if the node-name of a node constructed by a computed element constructor has any of the following properties: Its namespace prefix is xmlns. Its namespace URI is http://www.w3.org/2000/xmlns/. Its namespace prefix is xml and its namespace URI is not http://www.w3.org/XML/1998/namespace. Its namespace prefix is other than xml and its namespace URI is http://www.w3.org/XML/1998/namespace.",
        "XQDY0101": "An error is raised if a computed namespace constructor attempts to do any of the following: Bind the prefix xml to some namespace URI other than http://www.w3.org/XML/1998/namespace. Bind a prefix other than xml to the namespace URI http://www.w3.org/XML/1998/namespace. Bind the prefix xmlns to any namespace URI. Bind a prefix to the namespace URI http://www.w3.org/2000/xmlns/. Bind any prefix (including the empty prefix) to a zero-length namespace URI.",
        "XQDY0102": "In an element constructor, if two or more namespace bindings in the in-scope bindings would have the same prefix, then an error is raised if they have different URIs; if they would have the same prefix and URI, duplicate bindings are ignored. If the name of an element in an element constructor is in no namespace, creating a default namespace for that element using a computed namespace constructor is an error.",
        "XQDY0137": "Duplicate key in a map constructor.",
        "XQST0012": "It is a static error if the set of definitions contained in all schemas imported by a Prolog do not satisfy the conditions for schema validity specified in Sections 3 and 5 of Part 1 of [XML Schema 1.0] or [XML Schema 1.1] --i.e., each definition must be valid, complete, and unique.",
        "XQST0022": "It is a static error if a namespace declaration attribute contains an EnclosedExpr.",
        "XQST0031": "It is a static error if the version number specified in a version declaration is not supported by the implementation.",
        "XQST0032": "A static error is raised if a Prolog contains more than one base URI declaration.",
        "XQST0033": "It is a static error if a module contains multiple bindings for the same namespace prefix.",
        "XQST0034": "It is a static error if multiple functions declared or imported by a module have the same number of arguments and their expanded QNames are equal (as defined by the eq operator).",
        "XQST0038": "It is a static error if a Prolog contains more than one default collation declaration, or the value specified by a default collation declaration is not present in statically known collations.",
        "XQST0039": "It is a static error for a function declaration or an inline function expression to have more than one parameter with the same name.",
        "XQST0040": "It is a static error if the attributes specified by a direct element constructor do not have distinct expanded QNames.",
        "XQST0045": "It is a static error if the name of a variable annotation, a function annotation, or the function name in a function declaration is in a reserved namespace.",
        "XQST0047": "It is a static error if multiple module imports in the same Prolog specify the same target namespace.",
        "XQST0048": "It is a static error if a function or variable declared in a library module is not in the target namespace of the library module.",
        "XQST0049": "It is a static error if two or more variables declared or imported by a module have equal expanded QNames (as defined by the eq operator.)",
        "XQST0052": "The type named in a cast or castable expression must be the name of a type defined in the in-scope schema types, and the type must be simple.",
        "XQST0055": "It is a static error if a Prolog contains more than one copy-namespaces declaration.",
        "XQST0057": "It is a static error if a schema import binds a namespace prefix but does not specify a target namespace other than a zero-length string.",
        "XQST0058": "It is a static error if multiple schema imports specify the same target namespace.",
        "XQST0059": "It is a static error if an implementation is unable to process a schema or module import by finding a schema or module with the specified target namespace.",
        "XQST0060": "It is a static error if the name of a function in a function declaration is not in a namespace (expanded QName has a null namespace URI).",
        "XQST0065": "A static error is raised if a Prolog contains more than one ordering mode declaration.",
        "XQST0066": "More than one default element/type namespace declaration, or more than one default function namespace declaration, in a prolog.",
        "XQST0067": "A static error is raised if a Prolog contains more than one construction declaration.",
        "XQST0068": "A static error is raised if a Prolog contains more than one boundary-space declaration.",
        "XQST0069": "More than one empty order declaration in a prolog.",
        "XQST0070": "A static error is raised if one of the predefined prefixes xml or xmlns appears in a namespace declaration or a default namespace declaration, or if any of the following conditions is statically detected in any expression or declaration: The prefix xml is bound to some namespace URI other than http://www.w3.org/XML/1998/namespace. A prefix other than xml is bound to the namespace URI http://www.w3.org/XML/1998/namespace. The prefix xmlns is bound to any namespace URI. A prefix other than xmlns is bound to the namespace URI http://www.w3.org/2000/xmlns/.",
        "XQST0071": "A static error is raised if the namespace declaration attributes of a direct element constructor do not have distinct names.",
        "XQST0076": "It is a static error if a collation subclause in an order by clause of a FLWOR expression does not identify a collation that is present in statically known collations.",
        "XQST0079": "It is a static error if an extension expression contains neither a pragma that is recognized by the implementation nor an expression enclosed in curly braces.",
        "XQST0085": "It is a static error if the namespace URI in a namespace declaration attribute is a zero-length string, and the implementation does not support [XML Names 1.1].",
        "XQST0087": "It is a static error if the encoding specified in a Version Declaration does not conform to the definition of EncName specified in [XML 1.0].",
        "XQST0088": "It is a static error if the literal that specifies the target namespace in a module import or a module declaration is of zero length.",
        "XQST0089": "It is a static error if a variable bound in a for or window clause of a FLWOR expression, and its associated positional variable, do not have distinct names (expanded QNames).",
        "XQST0090": "It is a static error if a character reference does not identify a valid character in the version of XML that is in use.",
        "XQST0094": "The name of each grouping variable must be equal (by the eq operator on expanded QNames) to the name of a variable in the input tuple stream.",
        "XQST0097": "It is a static error for a decimal-format to specify a value that is not valid for a given property, as described in statically known decimal formats",
        "XQST0098": "It is a static error if, for any named or unnamed decimal format, the properties representing characters used in a picture string do not each have distinct values. The following properties represent characters used in a picture string: decimal-separator, exponent-separator, grouping-separator, percent, per-mille, the family of ten decimal digits starting with zero-digit, digit, and pattern-separator.",
        "XQST0099": "No module may contain more than one ContextItemDecl.",
        "XQST0103": "All variables in a window clause must have distinct names.",
        "XQST0104": "A TypeName that is specified in a validate expression must be found in the in-scope schema definitions",
        "XQST0106": "It is a static error if a function declaration contains both a %private and a %public annotation.",
        "XQST0108": "It is a static error if an output declaration occurs in a library module.",
        "XQST0109": "It is a static error if the local name of an output declaration in the http://www.w3.org/2010/xslt-xquery-serialization namespace is not one of the serialization parameter names listed in C.1 Static Context Components, or if the name of an output declaration is use-character-maps .",
        "XQST0110": "It is a static error if the same serialization parameter is used more than once in an output declaration.",
        "XQST0111": "It is a static error for a query prolog to contain two decimal formats with the same name, or to contain two default decimal formats.",
        "XQST0113": "Specifying a VarValue or VarDefaultValue for a context item declaration in a library module is a static error.",
        "XQST0114": "It is a static error for a decimal format declaration to define the same property more than once.",
        "XQST0115": "It is a static error if the document specified by the option \"http://www.w3.org/2010/xslt-xquery-serialization\":parameter-document raises a serialization error.",
        "XQST0116": "It is a static error if a variable declaration contains both a %private and a %public annotation, more than one %private annotation, or more than one %public annotation.",
        "XQST0118": "In a direct element constructor, the name used in the end tag must exactly match the name used in the corresponding start tag, including its prefix or absence of a prefix.",
        "XQST0119": "It is a static error if the implementation is not able to process the value of an output:parameter-document declaration to produce an XDM instance.",
        "XQST0125": "It is a static error if an inline function expression is annotated as %public or %private.",
        "XQST0134": "The namespace axis is not supported.",
        "XQST0140": "It is a static error if a named item type declaration is recursive, unless it satisfies the conditions defined in 3.2.8.3.1 Recursive Record Types.",
        "XQST0146": "It is a static error if two or more item types declared or imported by a module have equal expanded QNames (as defined by the eq operator.)",
        "XQST0148": "It is a static error if an optional parameter in a function declaration is followed by a parameter that does not have a default value.",
        "XQTY0024": "It is a type error if the content sequence in an element constructor contains an attribute node following a node that is not an attribute node.",
        "XQTY0030": "It is a type error if the argument of a validate expression does not evaluate to exactly one document or element node.",
        "XQTY0086": "It is a type error if the typed value of a copied element or attribute node is namespace-sensitive when construction mode is preserve and copy-namespaces mode is no-preserve.",
        "XQTY0105": "It is a type error if the content sequence in an element constructor contains a function.",
        "XQTY0153": "The expression of a finally clause must return an empty sequence (XQuery 4.0).",
        "XTDE0000": "Dynamic error (unclassified).",
        "XTDE0030": "The effective value of an attribute value template is not one of the permitted values for that attribute.",
        "XTDE0040": "The stylesheet invocation's initial-template name does not match any named template, or names one that is not public or final.",
        "XTDE0041": "The initial function is not a public function with that arity.",
        "XTDE0044": "The invocation names an initial mode but supplies no initial match selection.",
        "XTDE0045": "The stylesheet invocation's initial mode is not eligible as an initial mode (not public or final).",
        "XTDE0050": "A visible stylesheet parameter that is explicitly or implicitly mandatory has no value supplied when the stylesheet is primed; for a static parameter, prior to the static analysis phase.",
        "XTDE0410": "Sequence constructor produced a node where one is not allowed.",
        "XTDE0420": "Attribute or namespace node created after a child.",
        "XTDE0430": "A namespace node conflicts with one already on the element.",
        "XTDE0440": "A namespace node with no name (a default namespace) on an element in no namespace.",
        "XTDE0450": "A map (or other non-node item) cannot be added to the content of a node.",
        "XTDE0540": "xsl:mode on-multiple-match=\"fail\" and more than one template rule of equal import precedence and priority matched.",
        "XTDE0555": "xsl:mode on-no-match=\"fail\" and no template matched.",
        "XTDE0560": "xsl:next-match used where there is no current template rule.",
        "XTDE0565": "fn:apply-templates selects a mode that is not explicitly declared in the containing package, or accepted from a used package, or whose visibility is private (XSLT 4.0).",
        "XTDE0640": "A global variable, key or function definition is circular.",
        "XTDE0700": "A required parameter was not supplied.",
        "XTDE0820": "A computed element name is not a lexical QName.",
        "XTDE0830": "A computed element name uses a prefix that is not bound.",
        "XTDE0835": "xsl:element's namespace attribute is not an xs:anyURI, or is the xmlns namespace URI.",
        "XTDE0850": "A computed attribute name is not a lexical QName.",
        "XTDE0855": "xsl:attribute with no namespace attribute: the effective value of the name attribute is the string xmlns.",
        "XTDE0860": "A computed attribute name uses a prefix that is not bound.",
        "XTDE0865": "xsl:attribute's namespace attribute is not an xs:anyURI, or is the xmlns namespace URI.",
        "XTDE0890": "xsl:processing-instruction: the name is not both an NCName and a PITarget (not `xml' in any case).",
        "XTDE0905": "xsl:namespace: the string value is the reserved xmlns namespace URI (the anyURI-lexical half of the rule is vacuous under XSD 1.1).",
        "XTDE0920": "xsl:namespace: the name is neither a zero-length string nor an NCName, or is \"xmlns\".",
        "XTDE0925": "xsl:namespace: the \"xml\" prefix and the XML namespace URI must be bound to each other, not to anything else.",
        "XTDE0930": "xsl:namespace: the URI evaluates to a zero-length string.",
        "XTDE0980": "xsl:number: an item in the value attribute's atomized result cannot convert to a non-negative integer.",
        "XTDE1030": "A pair of sort key values cannot be ordered: the XPath lt operator raises an error for them (XSLT 3.0 §13.1.2).",
        "XTDE1035": "The collation attribute of xsl:sort is not a URI the processor recognises as referring to a collation.",
        "XTDE1061": "The current-group function is used when the current group is absent, or in the course of evaluating a pattern.",
        "XTDE1071": "The current-grouping-key function is used when the current grouping key is absent, or in the course of evaluating a pattern.",
        "XTDE1110": "It is a dynamic error if the collation URI specified to xsl:for-each-group (after resolving against the base URI) is a collation that is not recognized by the implementation.",
        "XTDE1140": "The effective value of xsl:analyze-string/@regex does not conform to the regular-expression syntax.",
        "XTDE1145": "The effective value of xsl:analyze-string/@flags is invalid.",
        "XTDE1160": "fn:document: a fragment identifier the processor does not recognise for the media type, or one selecting something other than nodes.",
        "XTDE1162": "When a URI reference is a relative reference, it is a dynamic error if no base URI is available to resolve the relative reference.",
        "XTDE1260": "No xsl:key declaration with the requested name is in scope.",
        "XTDE1262": "fn:map-for-key names a key that uses a collation other than the Unicode Codepoint Collation, or is defined with composite=yes (spec:xslt-40#func-map-for-key “fn:map-for-key”).",
        "XTDE1270": "fn:key with no context node, or over a tree whose root is not a document node.",
        "XTDE1280": "No decimal-format with the requested name is in scope.",
        "XTDE1310": "A format-number picture string does not conform to F&O's sub-picture rules, evaluated within an XSLT stylesheet.",
        "XTDE1360": "fn:current is evaluated when the context item is absent (as in a stylesheet function's body).",
        "XTDE1370": "fn:unparsed-entity-uri: $node, or the context item when it is omitted, is in a tree whose root is not a document node.",
        "XTDE1380": "fn:unparsed-entity-public-id: $node, or the context item when it is omitted, is in a tree whose root is not a document node.",
        "XTDE1390": "fn:system-property argument is not a QName, or its prefix is not in scope.",
        "XTDE1400": "fn:function-available argument is not a QName, or its prefix is not in scope.",
        "XTDE1425": "It is a dynamic error to evaluate an extension function call under XSLT 1.0 backwards-compatible behavior when no implementation of the extension function is available.",
        "XTDE1428": "fn:type-available argument is not a QName, or its prefix is not in scope.",
        "XTDE1440": "fn:element-available argument is not a QName, or its prefix is not in scope.",
        "XTDE1450": "An extension instruction is not available and has no xsl:fallback.",
        "XTDE1460": "The format attribute of xsl:result-document is not a valid EQName, or names no output definition in the containing package.",
        "XTDE1480": "xsl:result-document evaluated in temporary output state.",
        "XTDE1490": "Two result documents written to the same URI.",
        "XTDE1500": "A resource both read and written in one transformation, by the same absolute URI.",
        "XTDE2210": "Corresponding xsl:merge-key elements of two merge sources differ in the effective value, or the presence, of lang, order, collation, case-order or data-type.",
        "XTDE2220": "An input sequence to xsl:merge is not sorted by its merge keys and sort-before-merge is not yes.",
        "XTDE3052": "An invocation of an abstract component was evaluated; no package supplied an implementation.",
        "XTDE3086": "xsl:global-context-item specifies use=\"required\" and no global context item was supplied.",
        "XTDE3160": "xsl:evaluate: the dynamic XPath expression fails to parse or has a static error.",
        "XTDE3175": "xsl:evaluate is disabled in this configuration.",
        "XTDE3340": "fn:accumulator-before/after names an undeclared accumulator.",
        "XTDE3350": "The accumulator has no value at this node (or is not applicable).",
        "XTDE3362": "fn:accumulator-before/after called on a node of a tree to which the accumulator is not applicable — the initial match selection's tree under an initial mode whose xsl:mode does not name it in use-accumulators.",
        "XTDE3365": "xsl:map: two entries with the same key.",
        "XTDE3400": "An accumulator's value depends on itself.",
        "XTDE3480": "The current-merge-group function is used when the current merge group is absent.",
        "XTDE3490": "The $source argument of current-merge-group matches the name of no xsl:merge-source of the current merge operation.",
        "XTDE3510": "The current-merge-key function is used when the current merge key is absent.",
        "XTDE3530": "xsl:try cannot recover the state of a final result tree because rollback-output=\"no\" disabled recovery.",
        "XTMM9000": "xsl:message terminate=\"yes\" was reached.",
        "XTMM9001": "xsl:assert: the test attribute evaluates to false.",
        "XTSE0010": "An element or attribute is not permitted where it appears.",
        "XTSE0020": "An attribute value is outside its declared lexical space.",
        "XTSE0080": "A stylesheet declares a construct in a reserved namespace (xsl, fn, xs, xsi, math, map, array, err, xml).",
        "XTSE0085": "Static error to use a reserved namespace in the name of any extension function or extension instruction, other than a function or instruction defined in this specification or in a normatively referenced specification. It is a static error to use a prefix bound to a reserved namespace in the [xsl:]extension-element-prefixes attribute.",
        "XTSE0090": "An attribute is not permitted on this element.",
        "XTSE0110": "The version attribute of a stylesheet module's root is not a valid xs:decimal.",
        "XTSE0120": "An xsl:stylesheet, xsl:transform, or xsl:package element must not have any text node children. (This rule applies after stripping of whitespace text nodes as described in 4.3 Stripping Whitespace from the Stylesheet.)",
        "XTSE0122": "A token of the fixed-namespaces attribute has no permitted form, locates no namespace well-formed XML document as a URI, or binds xmlns, or binds xml and the XML namespace other than to each other (XSLT 4.0).",
        "XTSE0125": "It is a static error if the value of an [xsl:]default-collation attribute, after resolving against the base URI, contains no URI that the implementation recognizes as a collation URI.",
        "XTSE0130": "An xsl:stylesheet, xsl:transform or xsl:package element has a child element whose name has a null namespace URI.",
        "XTSE0150": "Stylesheet root element is not xsl:stylesheet or xsl:transform.",
        "XTSE0165": "Cannot retrieve the included or imported stylesheet module.",
        "XTSE0170": "An xsl:include element is not a top-level element.",
        "XTSE0180": "A stylesheet module directly or indirectly includes itself.",
        "XTSE0190": "An xsl:import element is not a top-level element.",
        "XTSE0210": "A stylesheet module directly or indirectly imports itself.",
        "XTSE0215": "xsl:import-schema contains an xs:schema element and has a schema-location attribute, or a namespace attribute conflicting with the contained schema's target namespace.",
        "XTSE0220": "An imported schema document cannot be retrieved or is not a valid schema.",
        "XTSE0260": "An XSLT element that is required to be empty has content other than comments or processing instructions.",
        "XTSE0265": "One stylesheet module in a package specifies input-type-annotations=\"strip\" and another specifies \"preserve\" (XSLT 3.0 §4.4.1).",
        "XTSE0270": "The same NameTest appears in both an xsl:strip-space and an xsl:preserve-space declaration of the same import precedence.",
        "XTSE0280": "A prefixed lexical QName used as an attribute value (or within an XPath expression) in the stylesheet has a prefix with no in-scope namespace declaration.",
        "XTSE0340": "An XSLT pattern is not in the pattern grammar.",
        "XTSE0350": "Unescaped left curly bracket in a fixed part of an attribute value template.",
        "XTSE0370": "Unescaped right curly bracket in a fixed part of an attribute value template.",
        "XTSE0500": "An xsl:template has neither match nor name; or mode/priority without match; or visibility without name.",
        "XTSE0530": "xsl:template/@priority is not a valid xs:decimal.",
        "XTSE0545": "Two xsl:mode declarations of one mode at the same import precedence give conflicting explicit values for an attribute.",
        "XTSE0550": "xsl:template/@mode: empty list, repeated token, invalid token, or #all with others.",
        "XTSE0580": "Two sibling xsl:param elements have name attributes representing the same expanded QName.",
        "XTSE0620": "A variable-binding element (xsl:variable, xsl:param, xsl:with-param) has both select and non-empty content.",
        "XTSE0630": "A package contains more than one non-hidden binding of a global variable with the same name and the same import precedence, and none with that name at a higher precedence.",
        "XTSE0650": "xsl:call-template/@name does not match any named template.",
        "XTSE0660": "A package contains more than one template with the same name and the same import precedence, and none with that name at a higher precedence.",
        "XTSE0670": "Two sibling xsl:with-param elements have name attributes representing the same expanded QName.",
        "XTSE0680": "xsl:call-template passes a non-tunnel parameter the called template does not declare as a non-tunnel parameter (not under XSLT 1.0 behavior).",
        "XTSE0690": "xsl:call-template does not supply a value for a required non-tunnel parameter.",
        "XTSE0710": "A use-attribute-sets reference names an undefined xsl:attribute-set.",
        "XTSE0720": "An attribute set is dependent on itself.",
        "XTSE0730": "An xsl:attribute-set with streamable=\"yes\" references, in use-attribute-sets, a set that does not specify streamable=\"yes\".",
        "XTSE0740": "A stylesheet function's name is not in a namespace.",
        "XTSE0760": "An xsl:param of an xsl:function has a select attribute or content; a function's parameters take their values from the call.",
        "XTSE0761": "An xsl:param child of an xsl:function specifies required=\"no\" while a following-sibling xsl:param does not (XSLT 4.0: optional parameters come last).",
        "XTSE0770": "Two xsl:function declarations have the same name and arity at the same import precedence, with no declaration of higher precedence.",
        "XTSE0805": "Static error if an attribute on a literal result element is in the XSLT namespace, unless it is one of the attributes explicitly defined in this specification.",
        "XTSE0808": "Static error if a namespace prefix is used within the [xsl:]exclude-result-prefixes attribute and there is no namespace binding in scope for that prefix.",
        "XTSE0809": "Static error if the value #default is used within the [xsl:]exclude-result-prefixes attribute and the parent element of the [xsl:]exclude-result-prefixes attribute has no default namespace.",
        "XTSE0810": "Two xsl:namespace-alias declarations share a literal namespace URI and import precedence but disagree on the target.",
        "XTSE0812": "xsl:namespace-alias prefix has no in-scope declaration.",
        "XTSE0840": "Static error if the select attribute of the xsl:attribute element is present unless the element has empty content.",
        "XTSE0870": "Static error if the select attribute of the xsl:value-of element is present when the content of the element is non-empty.",
        "XTSE0880": "Static error if the select attribute of the xsl:processing-instruction element is present unless the element has empty content.",
        "XTSE0910": "xsl:namespace has select together with non-fallback content, or neither select nor content.",
        "XTSE0940": "Static error if the select attribute of the xsl:comment element is present unless the element has empty content.",
        "XTSE0975": "Static error if the value attribute of xsl:number is present unless the select, level, count, and from attributes are all absent.",
        "XTSE1015": "An xsl:sort element with a select attribute has non-empty content.",
        "XTSE1017": "Static error if an xsl:sort element other than the first in a sequence of sibling xsl:sort elements has a stable attribute.",
        "XTSE1040": "An xsl:perform-sort instruction with a select attribute has content other than xsl:sort and xsl:fallback.",
        "XTSE1060": "Static error if the current-group function is used within a pattern.",
        "XTSE1070": "Static error if the current-grouping-key function is used within a pattern.",
        "XTSE1080": "xsl:for-each-group needs exactly one grouping attribute.",
        "XTSE1090": "It is a static error to specify the collation attribute or the composite attribute if neither the group-by attribute nor group-adjacent attribute is specified.",
        "XTSE1130": "Static error if the xsl:analyze-string instruction contains neither an xsl:matching-substring nor an xsl:non-matching-substring element.",
        "XTSE1205": "xsl:key requires exactly one of `use` or non-empty content.",
        "XTSE1210": "It is a static error if the xsl:key declaration has a collation attribute whose value (after resolving against the base URI) is not a URI recognized by the implementation as referring to a collation.",
        "XTSE1220": "It is a static error if there are several xsl:key declarations in the same package with the same key name and different effective collations.",
        "XTSE1222": "Static error if there are several xsl:key declarations in a package with the same key name and different effective values for the composite attribute.",
        "XTSE1290": "Static error if a named or unnamed decimal format contains two conflicting values for the same attribute in different xsl:decimal-format declarations having the same import precedence, unless there is another definition of the same attribute with higher import precedence.",
        "XTSE1295": "Static error if the character specified in the zero-digit attribute is not a digit or is a digit that does not have the numeric value zero.",
        "XTSE1300": "Static error if, for any named or unnamed decimal format, the variables representing characters used in a picture string do not each have distinct values. These variables are decimal-separator-sign, grouping-sign, percent-sign, per-mille-sign, digit-zero-sign, digit-sign, and pattern-separator-sign.",
        "XTSE1430": "Static error if there is no namespace bound to the prefix on the element bearing the [xsl:]extension-element-prefixes attribute or, when #default is specified, if there is no default namespace.",
        "XTSE1505": "An instruction (xsl:source-document, xsl:element, xsl:attribute, xsl:copy, xsl:copy-of, or a literal result element) has both a `type` and a `validation` attribute.",
        "XTSE1520": "The type attribute of xsl:element/attribute/copy/copy-of/document (or xsl:type on a literal result element) is not a valid, resolvable type name.",
        "XTSE1530": "xsl:attribute's type attribute refers to a complex type definition.",
        "XTSE1560": "Static error if two xsl:output declarations within an output definition specify explicit values for the same attribute (other than cdata-section-elements, suppress-indentation, and use-character-maps), with the values of the attributes being not equal, unless there is another xsl:output declaration within the same output definition that has higher import precedence and that specifies an explicit value for the same attribute.",
        "XTSE1570": "xsl:output's method is no valid EQName, or an unprefixed one names no Serialization 3.1 method.",
        "XTSE1580": "Two or more xsl:character-map declarations with the same name and the same import precedence, and none higher.",
        "XTSE1590": "A use-character-maps name on xsl:output or xsl:character-map matches no xsl:character-map in the containing package.",
        "XTSE1600": "An xsl:character-map references itself, directly or indirectly, through use-character-maps.",
        "XTSE1650": "xsl:import-schema in a processor that is not schema-aware.",
        "XTSE1660": "xsl:element requires a name attribute.",
        "XTSE2200": "Two xsl:merge-source children of one xsl:merge have different numbers of xsl:merge-key children.",
        "XTSE3000": "xsl:use-package names a package that is not available at the requested version.",
        "XTSE3008": "An xsl:use-package appears in a stylesheet module not at the stylesheet level of the package's principal module.",
        "XTSE3010": "A component's explicit exposed visibility (xsl:expose naming it) is inconsistent with its declared visibility.",
        "XTSE3020": "A non-wildcard token in xsl:expose/@names matches no component in the containing package.",
        "XTSE3022": "xsl:expose with component=\"*\" has a `names` attribute that is not a wildcard.",
        "XTSE3025": "An xsl:expose declaration would make a component abstract when it is not declared abstract.",
        "XTSE3030": "A non-wildcard token in xsl:accept/@names matches no component in the used package.",
        "XTSE3032": "The component attribute of xsl:accept specifies * (all component kinds) and the names attribute is not a wildcard.",
        "XTSE3040": "The visibility an xsl:accept assigns is incompatible with the component's visibility in the used package.",
        "XTSE3050": "Two or more homonymous components are accepted into one package with a visibility other than hidden.",
        "XTSE3051": "A non-wildcard token in xsl:accept/@names matches a component declared in an xsl:override child of the same xsl:use-package.",
        "XTSE3055": "A component declaration in xsl:override is homonymous with another declaration of the using package, regardless of import precedence.",
        "XTSE3058": "An xsl:override child is not homonymous with any component of the used package.",
        "XTSE3060": "The component an xsl:override declaration refers to has a visibility other than public or abstract.",
        "XTSE3070": "The signature of an overriding component is not compatible with the component it overrides.",
        "XTSE3080": "A top-level package (as distinct from a library package) contains a component whose visibility is abstract.",
        "XTSE3085": "An xsl:package with declared-modes=\"yes\" refers to a mode (explicitly, or the unnamed mode implicitly) that it neither declares with xsl:mode nor accepts from a used package.",
        "XTSE3087": "More than one xsl:global-context-item declaration within one stylesheet module, or inconsistent declarations across modules.",
        "XTSE3088": "xsl:context-item has both an `as` attribute and use=\"absent\".",
        "XTSE3089": "xsl:global-context-item has both an `as` attribute and use=\"absent\".",
        "XTSE3105": "A template rule in a mode declared typed=\"strict\" has a match pattern whose leading element-axis EQName names no global element declaration in the in-scope schema components.",
        "XTSE3120": "xsl:break/xsl:next-iteration appears outside tail position in an xsl:iterate body.",
        "XTSE3125": "xsl:break/xsl:on-completion cannot have both select and body.",
        "XTSE3130": "An xsl:with-param of xsl:next-iteration names no xsl:param of the innermost containing xsl:iterate.",
        "XTSE3140": "Static error if the select attribute of the xsl:try element is present and the element has children other than xsl:catch and xsl:fallback elements.",
        "XTSE3150": "Static error if the select attribute of the xsl:catch element is present unless the element has empty content.",
        "XTSE3155": "An xsl:function with no xsl:param children has a streamability attribute with a value other than unclassified.",
        "XTSE3185": "xsl:sequence, xsl:on-empty or xsl:on-non-empty has both a select attribute and a sequence constructor.",
        "XTSE3190": "Two sibling xsl:merge-source elements have the same name.",
        "XTSE3195": "An xsl:merge-source combines for-each-item with for-each-source, use-accumulators or streamable, or has use-accumulators without for-each-source.",
        "XTSE3200": "An xsl:merge-key element with a select attribute has non-empty content.",
        "XTSE3280": "xsl:map-entry has both a select attribute and content.",
        "XTSE3300": "A use-accumulators list contains an invalid token, a duplicate, #all beside another value, or a name that is not a declared-streamable accumulator visible in the package.",
        "XTSE3350": "A package contains two or more non-hidden accumulators with the same expanded QName and the same import precedence, and none at a higher precedence.",
        "XTSE3355": "An xsl:accumulator-rule specifies capture=\"yes\" without phase=\"end\" (spec:xslt-40#capturing-accumulators “Capturing Accumulators”).",
        "XTSE3430": "A package contains a construct declared streamable that is not guaranteed-streamable by the streamability analysis.",
        "XTSE3440": "A template rule inside xsl:override names #all or the unnamed mode (explicitly, via #default, or by omitting mode=).",
        "XTSE3450": "Static error if a variable declared with static=\"yes\" is inconsistent with another static variable of the same name that is declared earlier in stylesheet tree order and that has lower import precedence.",
        "XTSE3460": "xsl:apply-imports in a template rule declared within xsl:override.",
        "XTSE3470": "The current-merge-group function is used within a pattern.",
        "XTSE3500": "The current-merge-key function is used within a pattern.",
        "XTSE3520": "A parameter to xsl:iterate is implicitly mandatory.",
        "XTSE4005": "An xsl:mode declaration with one or more xsl:template children has no name attribute (XSLT 4.0 enclosing modes).",
        "XTSE4010": "An xsl:mode declaration has a child xsl:template with a name attribute, with a mode attribute, or with no match attribute (XSLT 4.0).",
        "XTSE4015": "An enclosing xsl:mode, or one of its child xsl:template elements, has a default-mode attribute differing from the mode's name (XSLT 4.0).",
        "XTSE4020": "A package contains an enclosing xsl:mode and an xsl:template outside it that references that mode in its mode attribute (XSLT 4.0).",
        "XTSE4025": "A package contains an enclosing xsl:mode and a second xsl:mode with the same name and the same import precedence (XSLT 4.0).",
        "XTSE4030": "A package contains two xsl:item-type or xsl:record-type declarations having the same name and the same import precedence (XSLT 4.0).",
        "XTSE4035": "An item type named N contains in its as attribute a reference to N, or to an item type that references N directly or indirectly (XSLT 4.0).",
        "XTSE4040": "A template rule has an as attribute S and is applicable to a mode declared with an as attribute T, and S is not a subtype of T (XSLT 4.0).",
        "XTSE4045": "The value of an [xsl:]schema-role in a stylesheet package does not match the value of the role attribute on some xsl:import-schema element in the same package (XSLT 4.0).",
        "XTTE0505": "The result of evaluating an xsl:template's sequence constructor does not match the template's declared `as` type. XSLT 3.0 §6.1: \"It is a type error if the result of evaluating the sequence constructor cannot be converted to the required type\". Declared, NOT yet raised — xsl:template/@as performs no conversion at all in this engine (measured 2026-08-30 against Saxon, 3 cells NO-ERROR vs XTTE0505; chipped as task_6f2620af, a different judgment from the code-assignment arc that found it).",
        "XTTE0510": "xsl:apply-templates with no select attribute evaluated when the context item is not a node.",
        "XTTE0570": "Value does not match the declared `as` type.",
        "XTTE0590": "Conversion of a supplied parameter value to its required type fails; also reused when a supplied context item does not match xsl:context-item / xsl:global-context-item's declared type.",
        "XTTE0600": "A parameter's DEFAULT value does not match its declared `as` type. NOT AN XSLT 3.0 CODE — a plain substring search over specs/xslt-rec30.xml finds nothing; it is XSLT 2.0's: \"If a default value is given explicitly, that is, if there is either a select attribute or a non-empty sequence constructor, then it is a type error if the default value cannot be converted to the required type, using the function conversion rules\". Adopted for 3.0 too on three agreeing warrants — XSLT30TS pins it (tests/misc/error/error-0600a.xsl), Saxon raises it for a 3.0 stylesheet and is internally consistent (with-param -> XTTE0590, param default -> XTTE0600), and XTTE0590's own wording is \"the SUPPLIED value of a parameter\", which a default is not. Raised via COERCE-DEFAULT-PARAM-FOR-AS.",
        "XTTE0780": "The result of an xsl:function does not match the function's declared `as` type. XSLT 3.0 assigns this code to the FUNCTION RESULT specifically, where XTTE0570 is the VARIABLE's: \"If the as attribute [of xsl:function] is specified, then the result evaluated by the sequence constructor ... is converted to the required type, using the function conversion rules. It is a type error if this conversion fails\". RAISED since 2026-08-30: APPLY-USER-XSL-FUNCTION binds *AS-CONVERSION-CODE* to it around the shared COERCE-PARAM-VALUE-FOR-AS, arbitrated against Saxon-HE 12.9 (3 cells, all three failure modes).",
        "XTTE0945": "xsl:copy with no `select` evaluated when the context item is absent.",
        "XTTE0950": "xsl:copy or xsl:copy-of with validation=\"preserve\" copies a node with namespace-sensitive content (a typed value holding xs:QName or xs:NOTATION) under copy-namespaces=\"no\", or such an attribute without its parent element.",
        "XTTE0990": "xsl:number with no value or select attribute is evaluated when the context item is not a node.",
        "XTTE1000": "xsl:number: the result of evaluating the select attribute is anything other than a single node.",
        "XTTE1020": "xsl:sort: a sort key value is a sequence of more than one item (XSLT 3.0 §13.1.3; XSLT 1.0 behaviour would take the first).",
        "XTTE1100": "group-adjacent did not yield exactly one grouping key.",
        "XTTE1120": "group-starting-with/group-ending-with population is not nodes.",
        "XTTE1510": "validation=strict: schema validity assessment found the constructed node invalid.",
        "XTTE1512": "validation=strict: no matching top-level declaration in the schema.",
        "XTTE1515": "validation=lax: schema validity assessment found the constructed node invalid.",
        "XTTE1535": "xsl:copy or xsl:copy-of's type attribute refers to a complex type definition and an item being copied is an attribute node.",
        "XTTE1540": "type= names a type the constructed element/attribute fails schema validity assessment against.",
        "XTTE1545": "A constructed attribute cannot be validated against a type derived from xs:QName or xs:NOTATION.",
        "XTTE1550": "A validated document node's children are not exactly one element, no text, and any comments and processing instructions.",
        "XTTE1555": "When validating a document node, document-level constraints (such as ID/IDREF constraints) are not satisfied.",
        "XTTE2230": "An item selected by a merge key in one input sequence is not comparable using the XPath le operator with one selected by the corresponding key in another.",
        "XTTE3090": "A required context item (xsl:context-item use=\"required\") was not supplied to a template invoked by name.",
        "XTTE3100": "xsl:apply-templates in a mode declared typed=\"yes\", \"strict\" or \"lax\" selected an element or attribute whose type annotation is xs:untyped or xs:untypedAtomic.",
        "XTTE3110": "xsl:apply-templates in a mode declared typed=\"no\" selected an element or attribute whose type annotation is anything other than xs:untyped or xs:untypedAtomic.",
        "XTTE3165": "xsl:evaluate: the with-params expression is not a single map of type map(xs:QName, item()*).",
        "XTTE3170": "xsl:evaluate: the namespace-context expression is not a single node.",
        "XTTE3180": "xsl:copy/@select selected more than one item.",
        "XTTE3210": "xsl:evaluate: the result does not match the `as` type.",
        "XTTE3360": "fn:accumulator-before/after called when the context item is not a node, or is an attribute/namespace node.",
        "XTTE3375": "xsl:map content is not a sequence of maps, or a map-entry key is not one atomic value.",
        "XTTE4060": "An xsl:array instruction with a for-each attribute includes JNode items mixed (in the same array member) with non-JNode items (XSLT 4.0).",
        "XUDY0009": "In a replace expression where value of is not specified, it is a dynamic error if the node returned by the target expression does not have a parent.",
        "XUDY0014": "In a copy modify expression, it is a dynamic error if the modify clause modifies any node that was not created by the copy clause.",
        "XUDY0015": "It is a dynamic error if any node is the target of more than one rename expression within the same query.",
        "XUDY0016": "It is a dynamic error if any node is the target of more than one replace expression (without value of being specified) within the same query.",
        "XUDY0017": "It is a dynamic error if any node is the target of more than one replace value of expression within the same query.",
        "XUDY0021": "It is a dynamic error if the XDM instance that would result from applying all the updates in a query violates any constraint specified in [XQuery and XPath Data Model (XDM) 3.0]. In this case, none of the updates in the query are made effective.",
        "XUDY0023": "It is a dynamic error if an insert, replace, or rename expression affects an element node by introducing a new namespace binding that conflicts with one of its existing namespace bindings.",
        "XUDY0024": "It is a dynamic error if the effect of a set of updating expressions is to introduce conflicting namespace bindings into an element node.",
        "XUDY0027": "It is a dynamic error if the target expression of an insert, replace, or rename expression evaluates to an empty sequence.",
        "XUDY0029": "In an insert expression where before or after is specified, it is a dynamic error if the node returned by the target expression does not have a parent.",
        "XUDY0030": "It is a dynamic error if an insert expression specifies the insertion of an attribute node before or after a child of a document node.",
        "XUDY0031": "It is a dynamic error if multiple calls to fn:put in the same snapshot specify the same URI (after resolution of relative URIs).",
        "XUDY0037": "It is a dynamic error if the pending update list returned by the modify expression of a CopyModifyExpr or TransformWithExpr contains a upd:put update primitive.",
        "XUDY0038": "It is a dynamic error if the function returned by the PrimaryExpr of a dynamic function invocation is an updating function, and the dynamic function invocation is not a partial function application.",
        "XUST0001": "It is a static error if an updating expression is used where the expression category rules prohibit it.",
        "XUST0003": "It is a static error if a Prolog contains more than one revalidation declaration.",
        "XUST0026": "It is a static error if a revalidation declaration in a Prolog specifies a revalidation mode that is not supported by the current implementation.",
        "XUST0032": "It is a static error if an %updating or %simple annotation is used on a VarDecl.",
        "XUST0033": "It is a static error to use more than one %updating or %simple annotation in a given annotation set.",
        "XUTY0004": "It is a type error if the insertion sequence of an insert expression contains an attribute node following a node that is not an attribute node.",
        "XUTY0005": "In an insert expression where into, as first into, or as last into is specified, it is a type error if the target expression returns a non-empty result that does not consist of a single element or document node.",
        "XUTY0006": "In an insert expression where before or after is specified, it is a type error if the target expression returns a non-empty result that does not consist of a single element, text, comment, or processing instruction node.",
        "XUTY0007": "It is a type error if the target expression of a delete expression does not return a sequence of zero or more nodes.",
        "XUTY0008": "In a replace expression, it is a type error if the target expression returns a non-empty result that does not consist of a single element, attribute, text, comment, or processing instruction node.",
        "XUTY0010": "In a replace expression where value of is not specified and the target is an element, text, comment, or processing instruction node, it is a type error if the replacement sequence does not consist of zero or more element, text, comment, or processing instruction nodes.",
        "XUTY0011": "In a replace expression where value of is not specified and the target is an attribute node, it is a type error if the replacement sequence does not consist of zero or more attribute nodes.",
        "XUTY0012": "In a rename expression, it is a type error if the target expression returns a non-empty result that does not consist of a single element, attribute, or processing instruction node.",
        "XUTY0013": "In a copy modify expression, it is a type error if a source expression in the copy clause does not return a single node.",
        "XUTY0022": "It is a type error if an insert expression specifies the insertion of an attribute node into a document node.",
    ]
}
