import Foundation
import XDM

/// Running a recursive interpreter without inheriting the caller's
/// stack.
///
/// A template that calls itself 500 times is ordinary XSLT — the W3C
/// suite has such a case and expects it to WORK — but each XSLT level
/// costs a dozen Swift frames, and the default 8MB stack ran out at
/// about 200 levels in release and 120 in debug. What that produced
/// was not an error: it was SIGSEGV, which a caller cannot catch, log,
/// or show a message about. In an app it is a crash report.
///
/// So the traversal runs on a thread of its own with a large stack.
///
/// THE THREAD IS REUSED. The first version created one per transform,
/// which is fine for a big document and absurd for a small one:
/// measured on a 20-row document, 0.112 ms with a fresh thread against
/// 0.058 ms without — the hop was 48% of the work, and re-rendering a
/// short list is what an app actually does. Workers are parked between
/// jobs.
///
/// THE WORKERS ARE BOUNDED (cl plan-0387). Until then each CALLING
/// thread got a worker of its own, said to live as long as its owner —
/// but the worker's thread held the worker, so neither ever ended: three
/// rounds of 16 concurrent transforms left 16, 30, then 44 parked
/// workers, each with its stack reserved, after the dispatch threads
/// that made them were gone. On macOS that hides in 128 TB of address
/// space; on the iPad it ran out, the next worker's thread could not be
/// created, and the transform waited for it for ~22 hours. Now there is
/// one pool of at most `maximumWorkers` (the active processor count,
/// at most four on iOS: more transforms at once than processors cannot
/// run at once anyway), a caller borrows an idle worker or makes one
/// while the pool is under its bound, and otherwise waits for one to
/// come back. A worker that cannot be made is an error
/// (XSLTError.deepStackUnavailable) when there is none to wait for, and
/// lowers the bound when there is.
///
/// This is a floor, not a licence: `RunLimits` still stops runaway
/// recursion with a catchable error, because a stack big enough to
/// hide an infinite recursion is a stack that eventually loses to it.
enum DeepStack {

    /// 256MB of ADDRESS SPACE, which is not 256MB of memory: a thread
    /// stack commits only the pages it touches, and a transform that
    /// never recurses touches a few.
    ///
    /// Sized from measurement, and RE-measured after the first
    /// estimate proved optimistic. 256MB was calculated to hold ~3,700
    /// debug levels from an 8MB/120 extrapolation; the actual ceiling
    /// was 2,500 — under `RunLimits.maximumDepth`, which made the
    /// guard useless in a debug build because the hardware won first.
    /// A binary search found it: 2,500 survives, 3,000 does not, so a
    /// debug level costs about 95KB rather than 70.
    ///
    /// 1GB of ADDRESS SPACE, which is not 1GB of memory — a thread
    /// stack commits only the pages it touches, and a transform that
    /// never recurses touches a few. That is ~10,000 debug levels
    /// against a 3,000 limit: the ordering the design depends on, with
    /// margin for frames growing as the interpreter does.
    ///
    /// Re-measured at cl plan-0387: a debug level now costs 179KB (the
    /// stack painted, then scanned, at 100 to 2,900 levels), so the 3,000
    /// limit needs ~540MB and 1GB holds ~5,800. The same on every platform:
    /// a smaller iOS stack (512MB was tried) lets the hardware win first.
    static let stackSize = 1 << 30

    /// At most this many workers at once, each holding `stackSize`: the
    /// active processor count, and on iOS at most four. There the address
    /// space is what the device allows a process, not 128 TB: at decision
    /// 521 the iPad refused the next 1GB stack once about seven were held
    /// (four of its dispatch threads' workers refused, the rest and the
    /// main thread's made), so four leave room for the parser's 512MB
    /// stacks and the heap. A refusal still lowers the bound (`borrow`).
    #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
    static let maximumWorkers = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))
    #else
    static let maximumWorkers = max(1, ProcessInfo.processInfo.activeProcessorCount)
    #endif

    /// The one pool every caller borrows from.
    static let pool = WorkerPool(limit: maximumWorkers, stackSize: stackSize)

    fileprivate static let onWorkerKey = "au.id.davidhart.xmlvocabularies.onDeepStack"

    /// Run BODY on a big-stack thread, or directly if already on one.
    ///
    /// The nesting check matters: a transform whose output feeds
    /// another transform would otherwise hand work to its own worker
    /// and wait for a thread that is waiting for it.
    static func run<T>(_ body: () throws -> T) throws -> T {
        if Thread.current.threadDictionary[onWorkerKey] != nil { return try body() }
        let worker = try pool.borrow()
        defer { pool.giveBack(worker) }
        return try worker.run(body)
    }
}

/// The deep-stack workers: at most `limit`, made when borrowed and none
/// is idle, parked when given back, never more than the bound.
final class WorkerPool: @unchecked Sendable {
    private let condition = NSCondition()
    private var idle: [Worker] = []
    private(set) var limit: Int
    /// Workers made and alive, idle or lent.
    private(set) var made = 0
    let stackSize: Int

    init(limit: Int, stackSize: Int) {
        self.limit = limit
        self.stackSize = stackSize
    }

    func borrow() throws -> Worker {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if let worker = idle.popLast() { return worker }
            if made < limit {
                do {
                    let worker = try Worker(stackSize: stackSize)
                    made += 1
                    return worker
                } catch let refused as BigStackThread.Unavailable {
                    // the address space is fuller than the bound assumed:
                    // with no worker to wait for, the caller is told;
                    // otherwise the bound is what fitted, and it waits
                    guard made > 0 else { throw XSLTError.deepStackUnavailable(refused.description) }
                    limit = made
                }
            }
            condition.wait()
        }
    }

    func giveBack(_ worker: Worker) {
        condition.lock()
        idle.append(worker)
        condition.signal()
        condition.unlock()
    }
}

/// A parked thread that runs one job at a time for whoever borrowed it.
///
/// The borrower BLOCKS for the whole job, so the closure never outlives
/// the call and nothing is shared concurrently — which is why a
/// non-Sendable body is safe here and would not be in a queue that
/// returned immediately.
final class Worker: @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private let finished = DispatchSemaphore(value: 0)
    private var job: (() -> Void)?

    /// Throws BigStackThread.Unavailable when the system will not create
    /// the thread — where Foundation's Thread said nothing and the first
    /// job waited for ever.
    init(stackSize: Int) throws {
        try BigStackThread.start(stackSize: stackSize, name: "xml-vocabularies.deep-stack") { [self] in
            Thread.current.threadDictionary[DeepStack.onWorkerKey] = true
            while true {
                ready.wait()
                job?()
                job = nil
                finished.signal()
            }
        }
    }

    func run<T>(_ body: () throws -> T) throws -> T {
        let box = OutcomeBox<T>()
        // withoutActuallyEscaping: the closure is called and completed
        // before `run` returns — the semaphore is the proof — so it
        // does not escape in the sense the checker means.
        withoutActuallyEscaping(body) { escapable in
            job = { box.outcome = Result { try escapable() } }
            ready.signal()
            finished.wait()
        }
        return try box.outcome!.get()
    }
}

/// Carries a thread's result back to the thread that waited for it.
private final class OutcomeBox<T> {
    var outcome: Result<T, Error>?
}

/// How deep a transform may recurse before it is stopped.
///
/// A CLASS because the transformer is a struct copied at every `var
/// scope = focus`; a value would count each branch's depth separately
/// and never reach any limit.
final class RunLimits {
    /// Template invocations currently on the stack.
    private(set) var depth = 0

    /// Generously past anything a real stylesheet does — the deepest
    /// case in the W3C suite is 500 — and far enough inside the
    /// 256MB stack that this limit is what an infinite recursion meets
    /// rather than the hardware.
    let maximumDepth = 3000

    func enter() throws {
        depth += 1
        if depth > maximumDepth {
            depth -= 1
            throw XSLTError.recursionLimit(maximumDepth)
        }
    }

    func leave() { depth -= 1 }
}
