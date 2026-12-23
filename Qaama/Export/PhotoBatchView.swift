import EditorKit
import SwiftUI

/// The sheet of a command that goes through photos one at a time (Export Unmodified Original,
/// Convert to JPEG): its progress, with Stop; then the photos that failed.
struct PhotoBatchView: View {
    let title: String
    /// What was done, once finished.
    let summary: String
    let completedCount: Int
    let count: Int
    let isFinished: Bool
    let failures: [ExportFailure]
    /// Nil while the command can no longer be stopped.
    let onStop: (() -> Void)?
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            if isFinished {
                Text(summary)
                List(failures) { failure in
                    Label {
                        Text("\(Text(failure.name).bold()): \(failure.message)")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                .frame(minHeight: 120)
            } else {
                ProgressView(value: Double(completedCount), total: Double(max(count, 1)))
                // Originals in iCloud are downloaded first: the count says it is still going.
                Text("\(completedCount) of \(count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            HStack {
                Spacer()
                if isFinished {
                    Button("Done", action: onDone)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Stop") { onStop?() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(onStop == nil)
                }
            }
        }
        .padding()
        .frame(width: 420)
    }
}
