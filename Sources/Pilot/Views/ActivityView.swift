import SwiftUI

/// Toolbar button that shows how far transfers are and opens the list of them.
struct ActivityButton: View {
    private let queue = TransferQueue.shared
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            Label("Activity", systemImage: queue.activeJobs.isEmpty ? "arrow.up.arrow.down.circle" : "arrow.up.arrow.down.circle.fill")
        }
        .help(queue.activeJobs.isEmpty ? "Activity" : "\(queue.activeJobs.count) running")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) { ActivityList() }
    }
}

struct ActivityList: View {
    private let queue = TransferQueue.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Activity").font(.headline)
                Spacer()
                Button("Clear") { queue.clearFinished() }
                    .controlSize(.small)
                    .disabled(queue.jobs.allSatisfy(\.isActive))
            }
            if queue.jobs.isEmpty {
                Text("Copies, moves and uploads show up here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(queue.jobs) { job in row(job) }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .padding(14)
        .frame(width: 400)
    }

    private func row(_ job: TransferJob) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon(for: job))
                .foregroundStyle(color(for: job))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.title).lineLimit(1).truncationMode(.middle)
                if job.state == .running {
                    if let fraction = job.fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
                }
                Text(job.detail)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(job.isActive ? 1 : 4)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            if job.isActive {
                Button { queue.cancel(job) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help("Stop")
            }
        }
    }

    private func icon(for job: TransferJob) -> String {
        switch job.state {
        case .waiting, .running: job.symbol
        case .finished: "checkmark.circle.fill"
        case .stopped: "stop.circle"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private func color(for job: TransferJob) -> Color {
        switch job.state {
        case .finished: .green
        case .failed: .red
        default: .secondary
        }
    }
}
