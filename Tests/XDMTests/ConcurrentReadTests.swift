import XCTest
import Foundation
import os
@testable import XDM

/// ONE document, read by many threads.
///
/// Level 1 made one compiled stylesheet usable by many transforms; this
/// is the other half. A scaffold is immutable after the scan except for
/// the wrapper cache, which `node(at:)` fills on first touch so that
/// `is` can be index identity — one write, on a read, and that is the
/// whole hazard. `seal()` does the filling up front.
///
/// These tests are written to FAIL without the seal: the concurrent one
/// is clean under Thread Sanitizer with it and reports races on
/// `wrappers` without it (verified 2026-08-16 by removing the
/// seal). A concurrency test that cannot fail is
/// decoration.
final class ConcurrentReadTests: XCTestCase {

    /// Wide and deep enough that threads touch different records at the
    /// same moment — a two-node document would serialise by accident
    /// and prove nothing.
    private static func document() -> String {
        let sections = (1...40).map { s -> String in
            let paras = (1...25).map { p in
                "<p id=\"s\(s)p\(p)\"><run>text \(s).\(p)</run></p>"
            }.joined()
            return "<section n=\"\(s)\">\(paras)</section>"
        }.joined()
        return "<doc xmlns=\"urn:test\">\(sections)</doc>"
    }

    private static func loadFixture() throws -> ScaffoldDocument {
        try ScaffoldLoader.load(string: document())
    }

    /// Walk the whole tree, touching every accessor a reader uses —
    /// wrappers, names, string values, attributes, parents.
    private static func walk(_ node: any XDMNode) -> (nodes: Int, chars: Int) {
        var nodes = 1
        var chars = node.nodeKind == .text ? node.stringValue.count : 0
        _ = node.nodeName
        for attribute in node.attributes {
            nodes += 1
            _ = attribute.nodeName
            chars += attribute.stringValue.count
        }
        for child in node.children {
            let inner = walk(child)
            nodes += inner.nodes
            chars += inner.chars
        }
        return (nodes, chars)
    }

    func testSealIsIdempotentAndPreservesIdentity() throws {
        let document = try Self.loadFixture()
        // A node taken BEFORE sealing must stay the same object after:
        // `is` is index identity, and sealing must not replace what it
        // did not create.
        let before = document.node(at: 1)
        let sealed = document.seal()
        XCTAssertTrue(document.node(at: 1) === before)
        XCTAssertTrue(sealed.root === document.root)
        _ = document.seal()                       // sealing twice is harmless
        XCTAssertTrue(document.node(at: 1) === before)
    }

    func testSealedDocumentReadsIdenticallyToUnsealed(  ) throws {
        let plain = try Self.loadFixture()
        let expected = Self.walk(plain.root)
        let sealed = try Self.loadFixture().seal()
        let actual = Self.walk(sealed.root)
        XCTAssertEqual(actual.nodes, expected.nodes)
        XCTAssertEqual(actual.chars, expected.chars)
        XCTAssertGreaterThan(expected.nodes, 2000, "the fixture stopped being wide")
    }

    /// THE LEVEL-2 PROPERTY: N threads reading one document, each
    /// getting the answer a single thread gets.
    func testConcurrentReadersOfOneSealedDocument() throws {
        let sealed = try Self.loadFixture().seal()
        let expected = Self.walk(sealed.root)

        let iterations = 16
        // the lock HOLDS what it guards, so strict concurrency checks the
        // guarding (cl plan-0301): a var beside an NSLock it cannot see
        let collected = OSAllocatedUnfairLock(initialState: [(nodes: Int, chars: Int)]())
        DispatchQueue.concurrentPerform(iterations: iterations) { _ in
            let seen = Self.walk(sealed.root)
            collected.withLock { $0.append(seen) }
        }
        let answers = collected.withLock { $0 }

        XCTAssertEqual(answers.count, iterations)
        for seen in answers {
            XCTAssertEqual(seen.nodes, expected.nodes)
            XCTAssertEqual(seen.chars, expected.chars)
        }
    }

    /// Identity holds ACROSS threads: two threads asking for the same
    /// record get the same object, which is what `is` and every
    /// ObjectIdentifier-keyed memo in the engine depend on.
    func testIdentityIsStableAcrossThreads() throws {
        let sealed = try Self.loadFixture().seal()
        let collected = OSAllocatedUnfairLock(initialState: [Int: [ObjectIdentifier]]())
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            var mine: [Int: ObjectIdentifier] = [:]
            var node: (any XDMNode)? = sealed.root
            var index = 0
            while let current = node, index < 6 {
                mine[index] = ObjectIdentifier(current)
                node = current.children.first
                index += 1
            }
            collected.withLock { [mine] seen in
                for (depth, id) in mine { seen[depth, default: []].append(id) }
            }
        }
        for (depth, ids) in collected.withLock({ $0 }) {
            XCTAssertEqual(Set(ids).count, 1, "depth \(depth) handed out two objects")
        }
    }
}
