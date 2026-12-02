import Foundation

/// A thread with a stack of a size the caller names, whose creation can
/// FAIL AND SAY SO (cl plan-0387).
///
/// Foundation's `Thread` cannot: `start()` returns nothing, and when the
/// system refuses the thread it logs "Thread creation failed with error
/// 35" and the body simply never runs. A caller that then waits for the
/// body waits for ever. That is what held the iPad for ~22 hours at
/// decision 521: the address space had no room left for another 1 GB
/// stack, pthread_create answered EAGAIN, and the XSLT deep-stack worker
/// that should have run the transform did not exist. Here the refusal is
/// an error the caller throws, catches and reports.
///
/// Off Darwin (the Android package builds the libraries too) the thread
/// is Foundation's, as before: there the refusal is still silent.
public enum BigStackThread {

    /// The system would not create the thread: `code` is pthread_create's
    /// answer (EAGAIN when the stack does not fit the address space).
    public struct Unavailable: Error, CustomStringConvertible {
        public let stackSize: Int
        public let code: Int32
        public var description: String {
            "a thread with a \(stackSize >> 20) MB stack could not be created: "
                + "\(String(cString: strerror(code))) (\(code))"
        }
    }

    /// BODY on a new detached thread whose stack is STACKSIZE bytes of
    /// address space (a stack commits only the pages it touches).
    public static func start(stackSize: Int, name: String? = nil,
                             _ body: @escaping @Sendable () -> Void) throws {
        #if canImport(Darwin)
        final class Start {
            let name: String?
            let body: @Sendable () -> Void
            init(_ name: String?, _ body: @escaping @Sendable () -> Void) { self.name = name; self.body = body }
        }
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        defer { pthread_attr_destroy(&attributes) }
        pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED)
        var status = pthread_attr_setstacksize(&attributes, stackSize)
        if status == 0 {
            let context = Unmanaged.passRetained(Start(name, body)).toOpaque()
            var thread: pthread_t?
            status = pthread_create(&thread, &attributes, { raw in
                let start = Unmanaged<Start>.fromOpaque(raw).takeRetainedValue()
                if let name = start.name { pthread_setname_np(name) }
                start.body()
                return nil
            }, context)
            if status != 0 { Unmanaged<Start>.fromOpaque(context).release() }
        }
        if status != 0 { throw Unavailable(stackSize: stackSize, code: status) }
        #else
        let thread = Thread(block: body)
        thread.stackSize = stackSize
        if let name { thread.name = name }
        thread.start()
        #endif
    }
}
