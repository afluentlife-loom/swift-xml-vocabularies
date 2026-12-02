import XCTest

/// The function-space suite — phase B of `docs/function-space-brief.md`.
///
/// Written from phase A's `docs/function-space-spec.md` and nothing
/// else, deliberately: the
/// point of a test author who has only the spec is that they find the
/// places the spec does not say what its author thinks it says, and a
/// suite written from the author's reasoning cannot do that. Every
/// ambiguity met here is filed in `docs/function-space-test-findings.md`
/// for phase C, never resolved by asking.
///
/// ## The gate posture, and the one thing it cannot cover
///
/// Brief §6.2: `swift test` is green now and stays green; behaviour
/// that is not built yet is `XCTSkip`ped with ONE reason string until
/// phase D lands. That works for every law expressible through API
/// that exists TODAY — parse, evaluate, compile, transform — because
/// such a test compiles and merely fails, so skipping it is honest.
///
/// It does NOT work for a law over API that does not exist yet:
/// `FunctionSpace`, `Builder.register`, `FunctionID`, `FunctionTable`
/// are types Swift cannot compile a reference to before D writes
/// them, and an XCTSkip does not help a file that will not build. Those
/// laws are therefore written inside `#if FUNCTION_SPACE` and are
/// invisible until the flag is on:
///
/// ```bash
/// swift test -Xswiftc -DFUNCTION_SPACE        # D, while building
/// ```
///
/// and when D lands, the flag becomes permanent in `Package.swift`
/// (the commented line is there, beside this target). Until then those
/// laws are REVIEWED but not COMPILED — phase C should read them as
/// prose against the spec's §9 table, and D should expect to fix
/// mechanical type errors in them. `ManifestTests` checks by text scan
/// that they have not been quietly deleted while invisible.
///
/// This split is a finding, not a preference: see finding B-1.
enum Pending {
    /// Brief §6.2: "XCTSkipped with ONE reason string". One string,
    /// used by every pending law, so a grep for the skip reason finds
    /// exactly the work D has left and `swift test` prints one
    /// distinct reason rather than forty.
    static let reason =
        "function space not built yet — see docs/function-space-spec.md"
}

extension XCTestCase {
    /// Every law that describes behaviour phase D has yet to build
    /// opens with this. It is a `throw`, so the assertions below it are
    /// unreachable until D deletes the call — which is the definition
    /// of done for that law.
    func pendingUntilD() throws {
        throw XCTSkip(Pending.reason)
    }
}
