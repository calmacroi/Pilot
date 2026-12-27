import AppKit
import Observation

/// One copy, move, delete or similar task shown in the Activity list.
@MainActor
@Observable
final class TransferJob: Identifiable {
    enum State: Equatable {
        case waiting, running, finished, stopped
        case failed(String)
    }

    let id = UUID()
    let title: String
    let symbol: String
    fileprivate(set) var state = State.waiting
    fileprivate(set) var progress = TransferProgress.Snapshot()
    /// Bytes per second, averaged over the last few seconds.
    fileprivate(set) var speed: Double = 0

    @ObservationIgnored fileprivate let counters = TransferProgress()
    @ObservationIgnored fileprivate let work: @MainActor (TransferProgress) async throws -> Bool
    @ObservationIgnored fileprivate let completion: @MainActor (State) -> Void
    @ObservationIgnored fileprivate var task: Task<Void, Never>?

    fileprivate init(title: String, symbol: String, work: @escaping @MainActor (TransferProgress) async throws -> Bool,
                     completion: @escaping @MainActor (State) -> Void) {
        self.title = title
        self.symbol = symbol
        self.work = work
        self.completion = completion
    }

    var isActive: Bool { state == .waiting || state == .running }

    /// Completed share from 0 to 1, or nil while unknown.
    var fraction: Double? {
        if progress.totalBytes > 0 { return min(1, Double(progress.bytes) / Double(progress.totalBytes)) }
        if progress.totalFiles > 1 { return min(1, Double(progress.files) / Double(progress.totalFiles)) }
        return nil
    }

    var detail: String {
        switch state {
        case .waiting: return "Waiting"
        case .finished: return "Done"
        case .stopped: return "Stopped"
        case .failed(let message): return message
        case .running:
            guard progress.totalBytes > 0 else { return progress.current }
            let format = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            let rate = speed > 0 ? " · \(format(Int64(speed)))/s" : ""
            return "\(format(progress.bytes)) of \(format(progress.totalBytes))\(rate) · \(progress.current)"
        }
    }
}

/// Runs file tasks in the background, two at a time, and keeps a list of them for the user.
@MainActor
@Observable
final class TransferQueue {
    static let shared = TransferQueue()
    private static let parallelJobs = 2

    private(set) var jobs: [TransferJob] = []

    /// Decides about name conflicts; replaceable for tests.
    @ObservationIgnored var resolveConflict: @Sendable (TransferConflict) async -> ConflictAnswer = {
        await ConflictAlert.run($0)
    }

    var activeJobs: [TransferJob] { jobs.filter(\.isActive) }

    /// Copies or moves items into a folder. `completion` runs when the job has ended in any way.
    @discardableResult
    func transfer(_ sources: [URL], into folder: URL, move: Bool, completion: @escaping @MainActor (TransferJob.State) -> Void = { _ in }) -> TransferJob {
        let what = sources.count == 1 ? "“\(sources[0].lastPathComponent)”" : "\(sources.count) items"
        let symbol = folder.isRemote ? "arrow.up.circle" : sources.contains(where: \.isRemote) ? "arrow.down.circle" : "doc.on.doc"
        let resolve = resolveConflict
        return add("\(move ? "Move" : "Copy") \(what) to “\(folder.displayName)”", symbol: symbol, completion: completion) { counters in
            try await Task.detached {
                try await TransferEngine(isMove: move, progress: counters, resolve: resolve).run(sources, into: folder)
            }.cancellableValue
        }
    }

    /// Adds any other piece of work; it returns false when the user stopped it.
    @discardableResult
    func add(_ title: String, symbol: String, completion: @escaping @MainActor (TransferJob.State) -> Void = { _ in },
             work: @escaping @MainActor (TransferProgress) async throws -> Bool) -> TransferJob {
        let job = TransferJob(title: title, symbol: symbol, work: work, completion: completion)
        jobs.insert(job, at: 0)
        startWaiting()
        return job
    }

    func cancel(_ job: TransferJob) {
        if job.state == .waiting {
            finish(job, .stopped)
        } else {
            job.task?.cancel()
        }
    }

    func clearFinished() {
        jobs.removeAll { !$0.isActive }
    }

    private func startWaiting() {
        while jobs.filter({ $0.state == .running }).count < Self.parallelJobs,
              let job = jobs.last(where: { $0.state == .waiting }) {
            job.state = .running
            job.task = Task { await run(job) }
        }
    }

    private func run(_ job: TransferJob) async {
        let ticker = Task {
            var samples: [(Date, Int64)] = []
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                let snapshot = job.counters.snapshot
                samples = samples.suffix(15) + [(Date(), snapshot.bytes)]
                if let first = samples.first, let last = samples.last, last.0 > first.0 {
                    job.speed = Double(last.1 - first.1) / last.0.timeIntervalSince(first.0)
                }
                if job.progress != snapshot { job.progress = snapshot }
            }
        }
        var state = TransferJob.State.finished
        do {
            if try await !job.work(job.counters) { state = .stopped }
        } catch is CancellationError {
            state = .stopped
        } catch {
            state = job.task?.isCancelled == true ? .stopped : .failed(error.localizedDescription)
        }
        ticker.cancel()
        job.progress = job.counters.snapshot
        finish(job, state)
    }

    private func finish(_ job: TransferJob, _ state: TransferJob.State) {
        job.state = state
        job.completion(state)
        NotificationCenter.default.post(name: .pilotFilesChanged, object: nil)
        startWaiting()
    }
}

extension Notification.Name {
    /// Posted on the main thread after Pilot changed files, on disk or on a server.
    static let pilotFilesChanged = Notification.Name("PilotFilesChanged")
}

extension Task where Failure == Error {
    /// The task's value; cancelling the caller also cancels the task.
    var cancellableValue: Success {
        get async throws {
            try await withTaskCancellationHandler { try await value } onCancel: { cancel() }
        }
    }
}

/// Asks what to do when an item with the same name exists.
@MainActor
enum ConflictAlert {
    static func run(_ conflict: TransferConflict) async -> ConflictAnswer {
        let alert = NSAlert()
        let name = conflict.target.url.lastPathComponent
        let place = conflict.target.url.deletingLastPathComponent().displayName
        let options: [(String, ConflictChoice)]
        if conflict.isFolderMerge {
            alert.messageText = "A folder named “\(name)” already exists in “\(place)”"
            alert.informativeText = "Merging keeps the files that are only in the existing folder and asks about files that are in both."
            options = [("Merge", .merge), ("Keep Both", .keepBoth), ("Skip", .skip), ("Stop", .stop)]
        } else {
            let describe = { (item: TransferItem) in
                item.modified.formatted(date: .abbreviated, time: .shortened)
                    + (item.isDirectory ? "" : ", " + ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
            }
            alert.messageText = "“\(name)” already exists in “\(place)”"
            alert.informativeText = """
            New: \(describe(conflict.source))
            Existing: \(describe(conflict.target))

            \(conflict.target.url.isRemote ? "Replacing deletes the existing file on the server." : "A replaced file goes to the Trash.")
            """
            options = [("Keep Both", .keepBoth), ("Replace", .replace), ("Replace If Older", .replaceOlder), ("Skip", .skip), ("Stop", .stop)]
        }
        options.forEach { alert.addButton(withTitle: $0.0) }
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Do this for all"
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let choice = options.indices.contains(index) ? options[index].1 : .stop
        return ConflictAnswer(choice: choice, appliesToAll: alert.suppressionButton?.state == .on)
    }
}
