import Foundation
import Observation

/// A long-running job shown in the Activity popover.
@MainActor @Observable
final class BackgroundJob: @MainActor Identifiable {
    enum State: Equatable { case running, finished, failed(String), cancelled }

    let id = UUID()
    let title: String
    let symbol: String
    var detail: String = ""
    var progress: Double? = nil   // nil = indeterminate
    var state: State = .running
    var log: [String] = []
    let started = Date()
    @ObservationIgnored private let cancelFlag = CancelFlag()

    init(title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var isRunning: Bool { state == .running }
    nonisolated var isCancelled: Bool { cancelFlag.value }
    nonisolated var cancellationCheck: @Sendable () -> Bool { { [cancelFlag] in cancelFlag.value } }

    func cancel() {
        cancelFlag.value = true
        detail = "Cancelling…"
    }

    func append(_ line: String) {
        log.append(line)
        detail = line
    }
}

/// Thread-safe cancellation flag readable from background work.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

@MainActor @Observable
final class TaskCenter {
    var jobs: [BackgroundJob] = []
    var lastError: String?

    var running: [BackgroundJob] { jobs.filter(\.isRunning) }
    var hasRunning: Bool { jobs.contains(where: \.isRunning) }

    /// Overall progress of running jobs that report progress.
    var aggregateProgress: Double? {
        let p = running.compactMap(\.progress)
        guard !p.isEmpty else { return nil }
        return p.reduce(0, +) / Double(p.count)
    }

    @discardableResult
    func start(_ title: String, symbol: String = "gearshape.2",
               _ work: @escaping @MainActor (BackgroundJob) async throws -> Void) -> BackgroundJob {
        let job = BackgroundJob(title: title, symbol: symbol)
        jobs.insert(job, at: 0)
        Task { @MainActor in
            do {
                try await work(job)
                if job.isCancelled { job.state = .cancelled } else {
                    job.state = .finished
                    job.progress = 1
                }
            } catch {
                if job.isCancelled { job.state = .cancelled; job.detail = "Cancelled" } else {
                    job.state = .failed(error.localizedDescription)
                    job.detail = error.localizedDescription
                    self.lastError = "\(title): \(error.localizedDescription)"
                }
            }
        }
        return job
    }

    func clearFinished() {
        jobs.removeAll { !$0.isRunning }
    }
}
