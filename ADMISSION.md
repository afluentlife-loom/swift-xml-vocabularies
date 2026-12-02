# Admission — what this port carries

A port carries only what a
named host scenario needs. Everything else is a **named refusal** — one
cause name — not "not yet".

## The host scenario

**The Apple-native library**: the products of `Package.swift` — `XDM`,
`XPath`, `XSLT`, `XQueryParser`, `XQuery`, `RelaxNG`, `Schematron`,
`CodeDOM`, `SwiftSyntaxDOM` and the `xpd` and `swift-syntax-xml` tools —
consumed by an app on an **iOS or macOS host** (`.iOS(.v16)`, `.macOS(.v13)`;
`ios/` holds the device test host). What a product does, it does for that
host; `swift test` green and `tools/warnings-check.sh` (macos, ios) at 0 are
its tiers.

## Refused by name

| cause name | what | where it is |
|---|---|---|
| `non-apple-host` | a host that is not iOS or macOS: the Android device engine and its JNI library, a Linux build as a shipped target | `Android/` (its own package, never built by the root `swift build`); the Linux build stays a portability guard (README, "Platform headroom"), not a host |
| `unclaimed-feature` | a feature no product claims: a refusal the library already names (`xsl:merge`, `xsl:evaluate`, packages, schema awareness, …, README "Conformance") is the feature's refusal, by its name, not "not yet" | the products' named refusals |

A surface outside the scenario is not maintained against the engine: a change
there is not owed. Admitting one is a decision, with its host named.

## The oracle

Every applicable case CL does not pass is judged here too
(`Tests/XPathTests/OutsideUniverseTests.swift`, over `Tests/qt3-outside-universe.json`
and `Tests/qt4-outside-universe.json`): the W3C expectation, CL's verdict,
this port's, each case where this port beats CL named. The XSLT survey
(`W3CSuiteTests`) counts agreement with a CL that fails the suite (the
export's `clVerdict` FAIL or ERR) as `CL-FAIL`, never as a pass.

## Device owner — proposed, for David to confirm

The **development Mac** (with its iPad: iOS, iPadOS and macOS) runs this port's tiers and
the device host in `ios/`.
