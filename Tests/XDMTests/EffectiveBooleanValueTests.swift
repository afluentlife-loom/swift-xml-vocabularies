import XCTest
@testable import XDM

/// The EBV table from F&O §7.3.1, as a test rather than as prose.
///
/// The CL engine arrived at this table by repair (gap 32 unified three
/// dispatch sites that had drifted). Writing it out here first is the
/// cheap version of that lesson.
final class EffectiveBooleanValueTests: XCTestCase {

    /// Was a hand-rolled stub, present only because no concrete node
    /// existed. Now that `TreeNode` does, the stub would be a second
    /// implementation of the protocol maintained solely for tests —
    /// which is how test doubles drift away from the thing they stand
    /// in for.
    private func makeNode() -> TreeNode {
        let node = TreeNode.element("e")
        node.sealDocumentOrder()
        return node
    }

    func testEmptySequenceIsFalse() throws {
        let empty: XDMSequence = []
        XCTAssertFalse(try empty.effectiveBooleanValue())
    }

    func testEmptySequenceIsNotTheSameValueAsFalse() throws {
        // Both have EBV false, and they are still different values.
        // This is the distinction gap 32 had to repair in CL; in Swift
        // it is structural — one is an empty array, the other has a
        // single boolean item, and no coercion between them exists.
        let empty: XDMSequence = []
        let falseSeq: XDMSequence = [.atomic(.boolean(false))]

        XCTAssertEqual(try empty.effectiveBooleanValue(),
                       try falseSeq.effectiveBooleanValue())
        XCTAssertNotEqual(empty.count, falseSeq.count)
    }

    func testBooleanPassesThrough() throws {
        XCTAssertTrue(try [Item.atomic(.boolean(true))].effectiveBooleanValue())
        XCTAssertFalse(try [Item.atomic(.boolean(false))].effectiveBooleanValue())
    }

    func testStringsAreFalseOnlyWhenEmpty() throws {
        XCTAssertFalse(try [Item.atomic(.string(""))].effectiveBooleanValue())
        XCTAssertTrue(try [Item.atomic(.string("x"))].effectiveBooleanValue())
        // "false" is a non-empty string, therefore true. The classic
        // trap, and the reason the string arm is tested separately
        // from the boolean arm.
        XCTAssertTrue(try [Item.atomic(.string("false"))].effectiveBooleanValue())
    }

    func testUntypedAtomicAndAnyURIFollowTheStringRule() throws {
        XCTAssertFalse(try [Item.atomic(.untypedAtomic(""))].effectiveBooleanValue())
        XCTAssertTrue(try [Item.atomic(.untypedAtomic("0"))].effectiveBooleanValue())
        XCTAssertFalse(try [Item.atomic(.anyURI(""))].effectiveBooleanValue())
        XCTAssertTrue(try [Item.atomic(.anyURI("http://example.org/"))].effectiveBooleanValue())
    }

    func testNumbersAreFalseWhenZeroOrNaN() throws {
        XCTAssertFalse(try [Item.atomic(.number(.integer(0)))].effectiveBooleanValue())
        XCTAssertTrue(try [Item.atomic(.number(.integer(1)))].effectiveBooleanValue())
        XCTAssertFalse(try [Item.atomic(.number(.double(0)))].effectiveBooleanValue())
        XCTAssertFalse(try [Item.atomic(.number(.double(.nan)))].effectiveBooleanValue())
        XCTAssertTrue(try [Item.atomic(.number(.double(-1)))].effectiveBooleanValue())
        XCTAssertFalse(try [Item.atomic(.number(.decimal(0)))].effectiveBooleanValue())
        XCTAssertTrue(try [Item.atomic(.number(.decimal(3)))].effectiveBooleanValue())
    }

    func testSequenceStartingWithANodeIsTrue() throws {
        let node = makeNode()
        XCTAssertTrue(try [Item.node(node)].effectiveBooleanValue())
        // True regardless of length, and evaluated before the
        // singleton rule — a multi-item sequence whose first item is a
        // node does NOT raise.
        XCTAssertTrue(try [Item.node(node), .atomic(.string("x"))].effectiveBooleanValue())
    }

    func testMultipleAtomicsRaiseFORG0006() {
        let seq: XDMSequence = [.atomic(.string("a")), .atomic(.string("b"))]
        XCTAssertThrowsError(try seq.effectiveBooleanValue()) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORG0006)
        }
    }

    func testQNameRaisesFORG0006() {
        let seq: XDMSequence = [.atomic(.qName(QName(localName: "n")))]
        XCTAssertThrowsError(try seq.effectiveBooleanValue()) { error in
            XCTAssertEqual((error as? XDMError)?.code, .FORG0006)
        }
    }
}
