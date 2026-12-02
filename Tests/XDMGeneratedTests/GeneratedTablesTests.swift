import XCTest
@testable import XDMGenerated
@testable import XDM

/// Tests over the EMITTED tables.
///
/// These do not re-assert the data — that would just be a second copy
/// of it, and copies are the thing generation exists to avoid. They
/// assert the table's SHAPE and a handful of spec rules that would
/// have to survive any regeneration, so a broken emitter is caught
/// here rather than at some distant call site.
final class GeneratedTablesTests: XCTestCase {

    // MARK: - Casting matrix

    func testEveryTypeNameMapsToAFamilyInTheMatrix() {
        // Every family reachable from familyByTypeName must be a
        // family the matrix actually has a row or column for —
        // otherwise a cast of that type could never be decided.
        for (typeName, family) in CastMatrix.familyByTypeName {
            let appearsAsSource = CastMatrix.allowed[family] != nil
            let appearsAsTarget = CastMatrix.allowed.values.contains { $0.contains(family) }
            XCTAssertTrue(appearsAsSource || appearsAsTarget,
                          "\(typeName) maps to \(family), which the matrix never mentions")
        }
    }

    func testCastingIsReflexiveWhereTheFamilyIsASource() {
        // Casting a value to its own family is always permitted.
        for (family, targets) in CastMatrix.allowed {
            XCTAssertTrue(targets.contains(family),
                          "\(family) cannot cast to itself")
        }
    }

    func testKnownSpecRulesSurvivedTheCrossing() {
        // Spot-checks against XSD's casting table. If the emitter
        // mangled the matrix, these are the cheapest way to notice.
        XCTAssertTrue(CastMatrix.isAllowed(from: .string, to: .boolean))
        XCTAssertTrue(CastMatrix.isAllowed(from: .numeric, to: .boolean))
        XCTAssertTrue(CastMatrix.isAllowed(from: .dateTime, to: .time))
        XCTAssertTrue(CastMatrix.isAllowed(from: .hexBinary, to: .base64Binary))

        // date -> time is NOT permitted: a date has no time components
        // to carry over. The neighbouring dateTime -> time IS.
        XCTAssertFalse(CastMatrix.isAllowed(from: .date, to: .time))
        XCTAssertFalse(CastMatrix.isAllowed(from: .boolean, to: .date))
    }

    func testNumericSubtypesAllShareOneFamily() {
        for name in ["integer", "int", "long", "short", "byte", "decimal",
                     "double", "float", "positiveInteger", "unsignedLong"] {
            XCTAssertEqual(CastMatrix.familyByTypeName[name], .numeric, name)
        }
    }

    func testWhitespaceFacetsAreDeclaredForTheTypesThatNeedThem() {
        XCTAssertEqual(CastMatrix.whitespaceFacet["string"], .preserve)
        XCTAssertEqual(CastMatrix.whitespaceFacet["untypedAtomic"], .preserve)
        XCTAssertEqual(CastMatrix.whitespaceFacet["normalizedString"], .replace)
    }

    // MARK: - Argument conventions

    func testConventionsCoverTheFunctionsThatNeedThem() {
        // A convention table that lost its entries would still compile
        // and would silently stop coercing anything.
        XCTAssertGreaterThan(ArgConventions.byFunctionName.count, 90)
        XCTAssertEqual(ArgConventions.byFunctionName["abs"], [.numeric])
        XCTAssertEqual(ArgConventions.byFunctionName["boolean"], [.itemStar])
        XCTAssertEqual(ArgConventions.byFunctionName["local-name"], [.node])
    }

    func testTheAtomicPairFormSurvivedAsItsOwnCase() {
        // The emitter's first run collapsed the bare `:ATOMIC` keyword
        // and the `(:ATOMIC :XS-TYPE)` pair onto one Swift case name,
        // which would not compile. This is that bug, pinned.
        guard let conventions = ArgConventions.byFunctionName["adjust-date-to-timezone"] else {
            return XCTFail("missing entry")
        }
        XCTAssertEqual(conventions.first, .atomicOf("xs-date"))
        XCTAssertNotEqual(conventions.first, .atomic)
    }

    // MARK: - Spec codes

    func testGeneratedCodesAreTheOnesTheKernelThrows() {
        // The kernel's guards reference these by name; if the emitter
        // dropped one, the package would not build. This asserts the
        // catalogue agrees with the constants.
        for code in [ErrorCode.FORG0006, .XPTY0004, .FOAR0001,
                     .FOAR0002, .XPST0008, .XPDY0002, .FORG0001] {
            XCTAssertNotNil(ErrorCode.catalogue[code.value],
                            "\(code) has no gloss in the catalogue")
        }
    }

    func testCatalogueIsTheWholeDeclaredCodeSpace() {
        XCTAssertGreaterThan(ErrorCode.catalogue.count, 40)
        // Codes are spelled as the specs spell them.
        for code in ErrorCode.catalogue.keys {
            XCTAssertEqual(code.count, 8, code)
            XCTAssertTrue(code.prefix(4).allSatisfy { $0.isUppercase }, code)
            XCTAssertTrue(code.suffix(4).allSatisfy { $0.isNumber }, code)
        }
    }
}
