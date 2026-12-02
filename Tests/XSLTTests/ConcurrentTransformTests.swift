import XCTest
import Foundation
import os
import XDM
import XPath
@testable import XSLT

/// ONE compiled stylesheet, MANY transforms — sequentially, and at the
/// same time on several threads.
///
/// The reference wrapper this engine is measured against (Saxon C HE
/// through a Graal isolate) is single-threaded by construction. This
/// engine has no such excuse, and these are the tests that say so out
/// loud rather than leaving it to be discovered by a caller.
///
/// What they are really testing is that the compiled stylesheet holds
/// NO PER-RUN STATE. Until 2026-08-16 it held one piece: a general
/// pattern's match memo lived on the compiled pattern, so two
/// transforms sharing a compiled stylesheet wrote one table. Strict
/// concurrency could not see it (a `Pattern` never claims `Sendable`),
/// and a single-threaded test could not either — which is why the test
/// that would have caught it is a CONCURRENT one, and why it is here.
final class ConcurrentTransformTests: XCTestCase {

    /// `group/item` is a GENERAL pattern — two steps, so it is matched
    /// by evaluation and memoised. A single-step pattern (`item`) takes
    /// the node-test path and never touches the memo, so a test written
    /// with one would pass no matter where the memo lived.
    private static let sheet = """
    <xsl:stylesheet version="3.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
      <xsl:output method="xml"/>
      <xsl:template match="/"><out><xsl:apply-templates select="//item"/></out></xsl:template>
      <xsl:template match="group/item"><hit><xsl:value-of select="@id"/></hit></xsl:template>
    </xsl:stylesheet>
    """

    /// Each document has its own ids, so an answer memoised for one
    /// document is VISIBLY wrong if it is served for another.
    private static func document(_ n: Int) -> String {
        let items = (1...3).map { "<item id=\"d\(n)i\($0)\"/>" }.joined()
        return "<doc><group>\(items)</group></doc>"
    }

    private static func expected(_ n: Int) -> String {
        "<out>" + (1...3).map { "<hit>d\(n)i\($0)</hit>" }.joined() + "</out>"
    }

    private static func transform(_ compiled: Stylesheet, document n: Int) throws -> String {
        let input = try XMLLoader.load(string: document(n))
        let result = try Transformer(compiled).run(on: input)
        return Serializer.serialize(result, method: compiled.outputMethod,
                                    characterMap: compiled.characterMap)
    }

    /// Sequential reuse of one compiled stylesheet.
    func testOneCompiledStylesheetTransformsManyDocuments() throws {
        let compiled = try StylesheetCompiler.compile(source: Self.sheet)
        for n in 1...6 {
            XCTAssertTrue(try Self.transform(compiled, document: n).contains(Self.expected(n)),
                          "document \(n) transformed with a stale or shared memo")
        }
    }

    /// The same, CONCURRENTLY: three rounds of 16 transforms, each round on
    /// at most activeProcessorCount fresh threads at once, each thread
    /// taking every width-th transform (cl plan-0387: what the platform runs
    /// at once, not a thread an item). A shared memo shows up here as a
    /// wrong answer or a crash; with the memo on the run there is nothing
    /// shared to race on. And the deep-stack workers stay within their
    /// bound, on macOS and on iOS: until the bound every calling thread kept
    /// a worker with a 1 GB stack for ever (three rounds left 16, 30 and 44
    /// on macOS), and on the iPad the next one could not be created.
    func testConcurrentTransformsOfOneCompiledStylesheet() throws {
        // Shared UNCHECKED, deliberately: a Stylesheet is not Sendable (it
        // holds patterns and instructions the compiler cannot see into), and
        // that it is nonetheless safe to share is the claim this test checks
        // at run time — so here, and only here, the compiler is told to take
        // it on trust (cl plan-0301).
        nonisolated(unsafe) let compiled = try StylesheetCompiler.compile(source: Self.sheet)
        let iterations = 16
        let width = min(iterations, ProcessInfo.processInfo.activeProcessorCount)
        for round in 1...3 {
            let answersLock = OSAllocatedUnfairLock(initialState: [Int: String]())
            let failuresLock = OSAllocatedUnfairLock(initialState: [String]())
            let lanes = DispatchGroup()
            for lane in 0..<width {
                lanes.enter()
                Thread.detachNewThread {
                    for i in stride(from: lane, to: iterations, by: width) {
                        let n = (i % 6) + 1
                        do {
                            let output = try Self.transform(compiled, document: n)
                            answersLock.withLock { $0[i] = output }
                        } catch {
                            let failure = "\(i): \(error)"
                            failuresLock.withLock { $0.append(failure) }
                        }
                    }
                    lanes.leave()
                }
            }
            lanes.wait()
            let answers = answersLock.withLock { $0 }
            let failures = failuresLock.withLock { $0 }

            XCTAssertTrue(failures.isEmpty, "round \(round): transforms threw: \(failures)")
            XCTAssertEqual(answers.count, iterations)
            for (i, output) in answers {
                let n = (i % 6) + 1
                XCTAssertTrue(output.contains(Self.expected(n)),
                              "round \(round), iteration \(i) (document \(n)) got: \(output)")
            }
            XCTAssertLessThanOrEqual(DeepStack.pool.made, DeepStack.maximumWorkers,
                                     "round \(round): deep-stack workers past their bound")
        }
        print("deep-stack workers \(DeepStack.pool.made) of at most \(DeepStack.maximumWorkers), "
              + "\(DeepStack.stackSize >> 20) MB each; \(width) threads a round")
    }

    /// The address space reserved in regions until one of `stackSize` no
    /// longer fits; BODY given how many `stackSize` regions that took; then
    /// all given back. A reservation commits no memory. The device's
    /// condition at decision 521, made on purpose and for a moment.
    private static func withAddressSpaceFull(_ body: (Int) -> Void) {
        var regions: [(vm_address_t, vm_size_t)] = []
        regions.reserveCapacity(4096)
        var reserved = 0
        for size in [1 << 40, 1 << 36, 1 << 32, DeepStack.stackSize] {
            while regions.count < regions.capacity {
                var address: vm_address_t = 0
                guard vm_allocate(mach_task_self_, &address, vm_size_t(size), VM_FLAGS_ANYWHERE) == KERN_SUCCESS
                else { break }
                regions.append((address, vm_size_t(size)))
                reserved += size
            }
        }
        body(reserved / DeepStack.stackSize)
        for (address, size) in regions { vm_deallocate(mach_task_self_, address, size) }
    }

    /// A worker whose thread the system will not create (no room left for
    /// its stack) is an ERROR the caller gets at once — where until cl
    /// plan-0387 the transform waited for ever for a thread that did not
    /// exist (EAGAIN on the iPad, ~22 hours).
    func testAWorkerThatCannotBeMadeIsAnErrorNotAWait() throws {
        final class Outcome: @unchecked Sendable { var error: Error? }
        let outcome = Outcome()
        let go = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        // the caller exists before the space is full: it needs a stack too
        Thread.detachNewThread {
            go.wait()
            do { try WorkerPool(limit: 1, stackSize: DeepStack.stackSize).borrow().run {} } catch { outcome.error = error }
            done.signal()
        }
        var ended = DispatchTimeoutResult.timedOut
        Self.withAddressSpaceFull { _ in
            go.signal()
            ended = done.wait(timeout: .now() + 30)
        }
        guard ended == .success else {
            return XCTFail("borrowing a worker that cannot be made did not end in 30 s")
        }
        guard case .deepStackUnavailable(let why)? = outcome.error as? XSLTError else {
            return XCTFail("expected .deepStackUnavailable, got \(String(describing: outcome.error))")
        }
        print(why)
    }

    /// The address space holds the pool: at least `maximumWorkers` stacks
    /// of `stackSize` beside what the process already has — the device's
    /// limit, measured.
    func testTheAddressSpaceHoldsTheDeepStackPool() {
        Self.withAddressSpaceFull { more in
            print("the address space held \(more) more regions of \(DeepStack.stackSize >> 20) MB "
                  + "(workers made \(DeepStack.pool.made), bound \(DeepStack.maximumWorkers))")
            XCTAssertGreaterThanOrEqual(more + DeepStack.pool.made, DeepStack.maximumWorkers)
        }
    }

    /// Two documents through ONE `Transformer`, which is the case the
    /// memo is keyed for: entries are per (pattern, document), so the
    /// second document must not receive the first one's answer.
    func testOneTransformerAcrossTwoDocumentsKeepsThemApart() throws {
        let compiled = try StylesheetCompiler.compile(source: Self.sheet)
        let engine = Transformer(compiled)
        let first = try engine.run(on: try XMLLoader.load(string: Self.document(1)))
        let second = try engine.run(on: try XMLLoader.load(string: Self.document(2)))
        XCTAssertTrue(Serializer.serialize(first, method: .xml).contains(Self.expected(1)))
        XCTAssertTrue(Serializer.serialize(second, method: .xml).contains(Self.expected(2)))
    }
}
