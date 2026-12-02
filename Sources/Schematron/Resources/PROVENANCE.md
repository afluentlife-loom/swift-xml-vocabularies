# Provenance of the Schematron stylesheets

The four files beside this one are VERBATIM copies of the CL engine's
Schematron (cl-xml-vocabularies), which is their source of truth:

| File here | CL repository path | sha256 |
|---|---|---|
| include.xsl | src/schematron/include.xsl | 319691e1de52e6b42544a034ec708a159b282eef7bc4d4351cc8025e23bd3428 |
| expand.xsl  | src/schematron/expand.xsl  | fee905332b9139db2edeebe0607d3a6ab06b155210f42453d759357571c66a89 |
| compile.xsl | src/schematron/compile.xsl | 796d0da3ce33e76a2995b18eb2e6a214282215855e9573a3d12f11b6aac63da9 |
| deltas.xml  | src/schematron/deltas.xml  | 020890e628ce93ee3faaeeeab34d3d20bc551a649db883ad3d467fd41d7a21ae |

Copied 2026-10-18 from the engine at commit 7517ed11; the last commit to
touch `src/schematron/` there is 149a87be8d069f95bca3da79a2b1440ac4fe351c
("schematron + test: subject and language — the two absent 2025 deltas
whose outcome the editor recorded").

The engine's driver (`src/schematron/schematron.lisp`) says of them:
"Everything Schematron MEANS lives in the stylesheets". So the Swift
driver (`Schematron.swift`) only runs them — include → expand → compile,
each stage's output serialized and reparsed for the next — and a
difference between the two engines is a difference between their XSLT
processors, fixed in this package's XSLT target, never here.

`deltas.xml` is not read by the driver: it is the ledger of what changed
between the 2016, 2020 and 2025 editions and where the implementation
stands on each, carried so the claims travel with the stylesheets.

NEVER EDIT THESE FILES HERE. Change the engine's, then copy them again
and update this table; `Tests/SchematronTests/DriftGuardTests.swift` fails
while the copies differ from the engine checkout it can find.
