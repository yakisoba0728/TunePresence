import Foundation

/// A per-player AppleScript queue. A hung script may finish after its deadline on a different
/// worker, so each execution owns its script and parses its result on the same worker thread.
/// Only the serialized state queue can finish a request and resume its continuation.
final class AppleScriptRunner: @unchecked Sendable {
    /// Result of one AppleScript execution attempt.
    enum ScriptOutcome<T: Sendable>: Sendable {
        case value(T)
        case failed(number: Int, message: String)
        case timedOut
    }

    private let stateQueue: DispatchQueue
    private let workerQueue: DispatchQueue
    private var timer: DispatchSourceTimer?

    init(label: String) {
        stateQueue = DispatchQueue(label: "com.tunepresence.\(label).state")
        workerQueue = DispatchQueue(
            label: "com.tunepresence.\(label).worker", qos: .userInitiated, attributes: .concurrent
        )
    }

    // The following three properties are confined to `stateQueue`.
    private var generation: UInt64 = 0
    private var isExecuting = false
    private var pendingStarters: [() -> Void] = []

    /// Runs `source` off the main thread, serialized with every other script of this bridge, and
    /// hands the raw result descriptor to `parse` on the worker thread.
    ///
    /// - Returns: `.value` with the parsed result, `.failed` with the AppleScript error number and
    ///   message, or `.timedOut` when `timeout` elapses first. Never throws, never blocks the caller
    ///   longer than roughly `timeout` plus any time spent queued behind earlier calls.
    func runScript<T: Sendable>(
        _ source: String,
        timeout: TimeInterval,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T
    ) async -> ScriptOutcome<T> {
        await withCheckedContinuation { (continuation: CheckedContinuation<ScriptOutcome<T>, Never>) in
            stateQueue.async {
                self.enqueue(source: source, timeout: timeout, parse: parse, continuation: continuation)
            }
        }
    }

    // MARK: Gate (all called on `stateQueue`)

    private func enqueue<T: Sendable>(
        source: String,
        timeout: TimeInterval,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T,
        continuation: CheckedContinuation<ScriptOutcome<T>, Never>
    ) {
        guard isExecuting else {
            beginExecution(source: source, timeout: timeout, parse: parse, continuation: continuation)
            return
        }
        pendingStarters.append { [weak self] in
            guard let self else {
                continuation.resume(returning: .timedOut)
                return
            }
            self.beginExecution(source: source, timeout: timeout, parse: parse, continuation: continuation)
        }
    }

    private func beginExecution<T: Sendable>(
        source: String,
        timeout: TimeInterval,
        parse: @escaping @Sendable (NSAppleEventDescriptor) -> T,
        continuation: CheckedContinuation<ScriptOutcome<T>, Never>
    ) {
        generation &+= 1
        let token = generation
        isExecuting = true

        // The worker deliberately captures `self` strongly. It keeps the bridge alive until the
        // script returns, so a late result is always routed through `finish`, which drops it when
        // this execution has already timed out (token/generation check). Capturing weakly and
        // resuming the continuation here when `self` was gone would resume a continuation that the
        // timeout timer had already resumed — a fatal "resumed more than once" crash whenever a
        // bridge was released while an abandoned script was still running.
        workerQueue.async {
            let outcome = autoreleasepool { Self.execute(source: source, parse: parse) }
            self.stateQueue.async {
                self.finish(token: token, outcome: outcome, continuation: continuation)
            }
        }

        // Cancel the deadline on normal completion. Otherwise every successful query wakes
        // the process a second time several seconds later.
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now() + max(0.01, timeout))
        timer.setEventHandler { [weak self] in
            self?.finish(token: token, outcome: .timedOut, continuation: continuation)
        }
        self.timer = timer
        timer.resume()
    }

    private func finish<T: Sendable>(
        token: UInt64,
        outcome: ScriptOutcome<T>,
        continuation: CheckedContinuation<ScriptOutcome<T>, Never>
    ) {
        // A late result from an execution that already timed out is stale and ignored; the
        // continuation was resumed by the timeout and the gate has moved on (generation changed).
        guard isExecuting, token == generation else { return }
        timer?.cancel()
        timer = nil
        isExecuting = false
        continuation.resume(returning: outcome)
        if !pendingStarters.isEmpty {
            let startNext = pendingStarters.removeFirst()
            startNext()
        }
    }

    /// Compiles and runs a fresh `NSAppleScript` on the calling worker thread. This is the only
    /// place an `NSAppleScript` is touched, and it never leaves that thread.
    private static func execute<T: Sendable>(
        source: String,
        parse: @Sendable (NSAppleEventDescriptor) -> T
    ) -> ScriptOutcome<T> {
        guard let script = NSAppleScript(source: source) else {
            return .failed(number: -1, message: "Unable to compile AppleScript source.")
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let rawNumber = errorInfo[NSAppleScript.errorNumber]
            let number = (rawNumber as? NSNumber)?.intValue
                ?? (rawNumber as? Int)
                ?? Int((rawNumber as? String) ?? "")
                ?? 0
            let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? ""
            return .failed(number: number, message: message)
        }
        return .value(parse(descriptor))
    }
}
