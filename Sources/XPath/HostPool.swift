import Foundation
import XDM

// THE HOST GUARD (cl plan-0526, decision 859; cl plan-0506 R3): ADMISSION
// RESERVATION as the CL engine's pool is (DOM's HOST-POOL,
// RESERVE-EVALUATION, RELEASE-EVALUATION) — a pool of bytes the host sizes
// for the evaluations it runs at once, each reserving before it starts and
// releasing after; with room it starts at once, past the pool the host is
// told to wait, or waits. Refused, it is the HOST's condition, `HostRefused',
// not an XDMError: a busy host exceeded no limit of the evaluation's, so no
// XPDY0130 (XPath 3.1 §2.3.1) and nothing an expression's try/catch could
// take. No allocator-level guard. This port meters no memory, so the bytes
// an evaluation reserves are the host's own measure of it.

/// A reservation's answer: granted, or the pool has no room and the host
/// is to wait (the CL engine's :GRANTED and :WAIT).
public enum HostReservation: Sendable, Equatable {
    case granted
    case wait
}

/// A host's pool of bytes for the evaluations it runs at once. Shared
/// between threads: every read and write of what is reserved is under its
/// condition's lock.
public final class HostPool: @unchecked Sendable {
    /// The bytes the pool grants in all.
    public let capacity: Int
    private var held = 0
    private let condition = NSCondition()

    public init(bytes: Int) {
        capacity = bytes
    }

    /// The bytes reserved now.
    public var reserved: Int {
        condition.lock()
        defer { condition.unlock() }
        return held
    }

    /// Reserve `bytes`: `.granted` while the pool has room, else `.wait` —
    /// or, with `wait`, block until a release makes room, then `.granted`.
    public func reserve(_ bytes: Int, wait: Bool = false) -> HostReservation {
        condition.lock()
        defer { condition.unlock() }
        while held + bytes > capacity {
            guard wait else { return .wait }
            condition.wait()
        }
        held += bytes
        return .granted
    }

    /// Release `bytes` reserved, waking every host waiting to reserve.
    public func release(_ bytes: Int) {
        condition.lock()
        held = Swift.max(0, held - bytes)
        condition.broadcast()
        condition.unlock()
    }
}

/// The host's refusal: the pool had no room, so the evaluation was not
/// started — `quota-host: …; the machine is busy, retry'. Not an XDMError
/// and no code; retryable, the same evaluation admitted once the pool has
/// room.
public struct HostRefused: Error, Sendable, CustomStringConvertible {
    public let detail: String
    /// The guard's name, first in the text.
    public var quota: String { "quota-host" }
    /// True: a verdict on the machine, not on the text.
    public var retryable: Bool { true }

    public init(detail: String) {
        self.detail = detail
    }

    public var description: String { "\(quota): \(detail)" }
}

extension XPathQuery {
    /// `evaluate(contextItem:variables:environment:)` ADMITTED BY `pool`:
    /// `bytes` reserved before the evaluation starts and released after,
    /// whatever it answers. No room: `HostRefused`, the evaluation not
    /// started — or, with `wait`, blocked until a release.
    public func evaluate(contextItem: Item?,
                         variables: [String: XDMSequence] = [:],
                         environment: XPathEnvironment? = nil,
                         reserving bytes: Int,
                         from pool: HostPool,
                         wait: Bool = false) throws -> XDMSequence {
        guard pool.reserve(bytes, wait: wait) == .granted else {
            throw HostRefused(detail: "the pool holds \(pool.reserved) of its \(pool.capacity) bytes, "
                              + "and this evaluation reserves \(bytes); the machine is busy, retry")
        }
        defer { pool.release(bytes) }
        return try evaluate(contextItem: contextItem, variables: variables, environment: environment)
    }
}
