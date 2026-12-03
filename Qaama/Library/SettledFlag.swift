import SwiftUI

extension View {
    /// Copies `value` into `shown`: at once when it turns false, only once it has held for `delay`
    /// when it turns true. An indicator of work under way then shows for work that takes a while,
    /// and doesn't flash for what is over in a moment.
    func settled(_ value: Bool, after delay: Duration = .milliseconds(300), into shown: Binding<Bool>) -> some View {
        task(id: value) {
            if value {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            if shown.wrappedValue != value {
                shown.wrappedValue = value
            }
        }
    }
}
