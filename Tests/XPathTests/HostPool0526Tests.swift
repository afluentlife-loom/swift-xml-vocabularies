import Foundation
import XCTest
import XDM
import XPath

/// cl plan-0526 (decision 859; cl plan-0506 R3; Rust's host_pool_0526):
/// the host guard is ADMISSION RESERVATION as the CL engine's pool is
/// (DOM's HOST-POOL, RESERVE-EVALUATION, RELEASE-EVALUATION) — a pool the
/// host sizes, each evaluation reserving before it starts and releasing
/// after (`XPathQuery.evaluate(…reserving:from:wait:)'); past the pool it is
/// refused by the HOST's condition, `HostRefused' `quota-host', retryable —
/// not an XDMError, not XPDY0130, which is a limit the evaluation exceeded
/// (XPath 3.1 §2.3.1), and a busy host exceeded none. No allocator-level
/// guard (NOGUARD). A plain `import XPath': every name is the host's. The
/// cells mirror cl plan-0506's POOL and plan-0471's CONCUR.
final class HostPool0526Tests: XCTestCase {
    static let mib = 1 << 20

    private static func integer(_ s: XDMSequence) -> String? {
        s.count == 1 ? s[0].stringValue : nil
    }

    private func integer(_ s: XDMSequence) -> String? { Self.integer(s) }

    /// What the cells' threads share, under its lock.
    private final class Shared: @unchecked Sendable {
        let lock = NSLock()
        var now = 0, most = 0, done = false
        var answer: String?
        func with<T>(_ body: (Shared) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }
    }

    /// POOL (cl plan-0506's): 3 × 64 MiB grants three, then waits, then
    /// grants after a release.
    func testPoolGrantsThreeThenWaitsThenGrantsAfterARelease() {
        let pool = HostPool(bytes: 3 * 64 * Self.mib)
        var answers = (0..<4).map { _ in pool.reserve(64 * Self.mib) }
        pool.release(64 * Self.mib)
        answers.append(pool.reserve(64 * Self.mib))
        XCTAssertEqual(answers, [.granted, .granted, .granted, .wait, .granted])
        XCTAssertEqual(pool.reserved, 3 * 64 * Self.mib)
        XCTAssertEqual(pool.capacity, 3 * 64 * Self.mib)
    }

    /// CONCUR (cl plan-0471's): four threads blocking on a pool of two
    /// reservations all finish, at most two holding at once.
    func testFourWaitingOnTwoRunAtMostTwoAtOnce() {
        let pool = HostPool(bytes: 2 * 64 * Self.mib)
        let shared = Shared()
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            XCTAssertEqual(pool.reserve(64 * Self.mib, wait: true), .granted)
            shared.with { $0.now += 1; $0.most = Swift.max($0.most, $0.now) }
            Thread.sleep(forTimeInterval: 0.05)
            shared.with { $0.now -= 1 }
            pool.release(64 * Self.mib)
        }
        XCTAssertEqual(shared.with { $0.most }, 2)
        XCTAssertEqual(pool.reserved, 0)
    }

    /// REFUSED: the door on a full pool is refused by the host's condition,
    /// before the evaluation runs (`error()' would be FOER0000), the pool
    /// unchanged.
    func testAFullPoolRefusesQuotaHostNotAQuota() throws {
        let pool = HostPool(bytes: 64 * Self.mib)
        XCTAssertEqual(pool.reserve(64 * Self.mib), .granted)
        let q = try XPathQuery.compile("error()")
        XCTAssertThrowsError(try q.evaluate(contextItem: nil, reserving: 16 * Self.mib, from: pool)) { e in
            XCTAssertFalse(e is XDMError, "\(e)")
            guard let refused = e as? HostRefused else { return XCTFail("not the host's refusal: \(e)") }
            XCTAssertEqual(refused.quota, "quota-host")
            XCTAssertTrue(refused.retryable)
            XCTAssertTrue("\(refused)".hasPrefix("quota-host: "), "\(refused)")
            XCTAssertFalse("\(refused)".contains("XPDY0130"))
        }
        XCTAssertEqual(pool.reserved, 64 * Self.mib)
    }

    /// RETRY: refused while the pool is full, the same door answers after
    /// a release.
    func testTheRefusalIsRetryableAfterARelease() throws {
        let pool = HostPool(bytes: 64 * Self.mib)
        let q = try XPathQuery.compile("count(1 to 1000)")
        XCTAssertEqual(pool.reserve(48 * Self.mib), .granted)
        XCTAssertThrowsError(try q.evaluate(contextItem: nil, reserving: 32 * Self.mib, from: pool)) { e in
            XCTAssertTrue(e is HostRefused, "\(e)")
        }
        pool.release(48 * Self.mib)
        XCTAssertEqual(integer(try q.evaluate(contextItem: nil, reserving: 32 * Self.mib, from: pool)), "1000")
    }

    /// RELEASED: whatever the evaluation answers — a value, the port's
    /// declared limit's XPDY0130, a dynamic error — its reservation is
    /// released after.
    func testTheReservationIsReleasedWhateverTheEvaluationAnswers() throws {
        let pool = HostPool(bytes: 64 * Self.mib)
        XCTAssertEqual(integer(try XPathQuery.compile("count(1 to 1000)")
            .evaluate(contextItem: nil, reserving: 16 * Self.mib, from: pool)), "1000")
        XCTAssertEqual(pool.reserved, 0)
        for (text, code) in [("count(1 to 3000000000)", "XPDY0130"), ("error()", "FOER0000")] {
            XCTAssertThrowsError(try XPathQuery.compile(text).evaluate(contextItem: nil, reserving: 16 * Self.mib, from: pool)) { e in
                XCTAssertEqual((e as? XDMError)?.code.value, code, "\(text): \(e)")
            }
            XCTAssertEqual(pool.reserved, 0, text)
        }
    }

    /// WAIT: told to wait, the door blocks until another thread releases,
    /// then answers.
    func testToldToWaitTheDoorBlocksUntilARelease() throws {
        let pool = HostPool(bytes: 64 * Self.mib)
        XCTAssertEqual(pool.reserve(64 * Self.mib), .granted)
        let shared = Shared()
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let r = try? XPathQuery.compile("count(1 to 1000)")
                .evaluate(contextItem: nil, reserving: 32 * Self.mib, from: pool, wait: true)
            shared.with { $0.done = true; $0.answer = r.flatMap(Self.integer) }
            finished.signal()
        }
        Thread.sleep(forTimeInterval: 0.2)
        let before = shared.with { $0.done }
        pool.release(64 * Self.mib)
        XCTAssertEqual(finished.wait(timeout: .now() + 10), .success)
        XCTAssertFalse(before, "it ran before the release")
        XCTAssertEqual(shared.with { $0.answer }, "1000")
        XCTAssertEqual(pool.reserved, 0)
    }

    /// EXTERNAL: every name a host needs is public (this file imports
    /// XPath plainly, not @testable).
    func testEveryNameIsTheHosts() {
        let pool: HostPool = HostPool(bytes: Self.mib)
        let reserve: (Int, Bool) -> HostReservation = pool.reserve
        let release: (Int) -> Void = pool.release
        _ = (reserve, release, pool.capacity, pool.reserved, HostReservation.wait)
        let refused: any Error = HostRefused(detail: "")
        XCTAssertTrue(refused is HostRefused)
    }

    /// NOGUARD: no allocator-level guard — an evaluation beside a thread
    /// holding 128 MiB answers.
    func testNoAllocatorLevelGuard() throws {
        let held = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0), gone = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let block = [UInt8](repeating: 1, count: 128 << 20)
            held.signal()
            go.wait()
            withExtendedLifetime(block) { _ = gone.signal() }
        }
        held.wait()
        let r = try XPathQuery.compile("count(1 to 1000)").evaluate(contextItem: nil)
        go.signal()
        gone.wait()
        XCTAssertEqual(integer(r), "1000")
    }
}
