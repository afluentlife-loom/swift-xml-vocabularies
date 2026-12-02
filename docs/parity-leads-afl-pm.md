# Parity leads from the canonical piece document matrix (afl-pm, 2026-10-22)

The CL x Swift x Rust parity matrix is described in cl-xml-vocabularies
`docs/canonical-piece-document.xhtml` and run by `tools/canonical-piece-matrix.lisp`.
Its first full run covered 2,527 documents: the four real-workload volumes
and every `*.xml` of the XSLT 3.0 test corpus. It found the disagreements
below on this port's side. Each lead is judged against the XDM, XML and
Serialization specifications. The CL engine and the Rust tier agree with
the specification on every lead below except SPM5, where the Rust tier is
also wrong (its lead RPM2).

The `xpd` executable (`swift build -c release --product xpd`) is this port's
leg of the matrix. `XPD_SWIFT=.build/release/xpd` lets the CL gate suite
`test-xquery-reader-canonical-piece-matrix` run it. The suite books SPM3 and
SPM8 on its test vectors by name, and a fix shows as a stale booking there.

## The scaffold (producer row: 138 documents differ, 21 refused)

**SPM1. A byte order mark is kept as a text node.** About 103 documents,
for example every `_*-test-set.xml` catalogue. A UTF-8 BOM becomes a
document-level text node `U+FEFF`. XML 1.0 (Fifth Edition) §4.3.3 and
Appendix F treat the BOM as an encoding signature, not part of the
document's character data. In any case no character data is allowed
outside the document element (XML 1.0 §2.1, `Misc`).

**SPM2. Element-content whitespace is kept.** About 27 documents, for
example `match1011.xml`, `striptype038.xml` and `embed006.xml`, whose DTDs
declare element-only content. XDM 3.1 §6.7.3: "If the resulting Text Node
consists entirely of whitespace and the [element content whitespace]
property of the character information items used to construct this node
are true, the content of the Text Node is the zero-length string", and an
empty text node is discarded.

**SPM3. Internal-subset general entities are refused.** 16 corpus
documents and the `internal-subset` vector. The parse fails with
`FODC0006: scaffold: DTD internal subset defines entities — not modelled`.
XML 1.0 §5.1 says a non-validating processor "MUST use the information in
those declarations to normalize attribute values, include the replacement
text of internal entities, and supply default attribute values".

**SPM4. DTD attribute defaults are not applied.** Seen in `attribute-05.xml`
(`attfixed`) and in the `internal-subset` vector once its entity is removed.
XML 1.0 §3.3.2 and §5.1 both require it.

**SPM5. `xml:id` is not normalised.** Seen in `key241.xml`: `"id3 "` where
the value should be `"id3"`. XDM 3.1 §6.3.3: "[xml:id] processing is
performed. This will assure that the value does have the type ID and that
it is properly normalized."

**SPM6. The encoding declaration is ignored.** Six documents declaring
`iso-8859-1`, for example `sort018.xml` and `unicode001.xml`, are decoded as
UTF-8, with U+FFFD in place of each Latin-1 octet. XML 1.0 §4.3.3 says it is
a fatal error to present an entity in an encoding other than the one its
declaration names. A processor must read the declared encoding or refuse.
It must never misread silently.

**SPM7. Ill-formed input is accepted.** 11 of the corpus's 16 documents
that are ill-formed by design are accepted:
- more than one document element: `chunk00{1..4}.xml`, `data.xml`;
- no document element: `pi.xml`, `account01826370.xml`;
- character data outside the document element: `ent22.xml`, `xiso-646.xml`,
  `xiso-8859-1.xml`, `xutf-8.xml`.

The last three become adjacent document-level text nodes, which every
reader refuses (`adjacent-text`). XML 1.0 §2.1 production [1] `document`
requires exactly one element and nothing but `Misc` around it.

## The serializer (consumer column: 18–21 cells differ per row)

**SPM8. NL, TAB and CR in attribute values are written raw.** Seen in the
`attribute-values` vector and about 12 corpus documents (`report-changes-since-xslt2.xml`,
`man.string.subst.map.xml`, ...). A re-parse normalises them to spaces.
Serialization 3.1 §5 (XML Output Method): "CR, NL, TAB, NEL and LINE
SEPARATOR characters in attribute nodes MUST be output respectively as
"&#xD;", "&#xA;", "&#x9;", "&#x85;", and "&#x2028;", or their equivalents".

**SPM9. An element's prefix is changed.** In all four real-workload volumes
`xs:schema` comes out as `xsd:schema`, where both prefixes are bound to the
same URI. In `roundtrip/specifications.xml` `db:para` is moved into the
default namespace. Serialization 3.1 §5: "The result of serialization MUST
be such that the reconstructed tree is the same as the result tree except
for the following permitted differences". A changed node-name prefix is not
among those differences.

**SPM10. A namespace is declared twice on one element.** Seen in
`report/all-test-xsl.xml` and `_initial-function-test-set.xml`. The output
is not well-formed (XML 1.0 §3.1, WFC: Unique Att Spec; Namespaces in XML
1.0 §6.3), so the CL and Rust parsers refuse it.

**SPM11. Control characters are written raw.** Seen in `xml-version-03.xml`
(an XML 1.1 document with U+0001). Serialization 3.1 §5: "the non-whitespace
control characters #x1 through #x1F and #x7F through #x9F in text nodes and
attribute nodes MUST be output as character references". With version 1.0
there is no such reference, and the CL serializer raises SERE0006.
