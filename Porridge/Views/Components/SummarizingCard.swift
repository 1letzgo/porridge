import SwiftUI

/// What the Summary tab shows while a summary is being written (same for meetings and notes).
struct SummarizingCard: View {
    let message: String
    let status: String?
    var model: String?

    var body: some View {
        VStack(spacing: Space.l) {
            Image(systemName: "sparkles")
                .font(.system(size: 40))
                .foregroundStyle(Color.brandSkyText)
                .symbolEffect(.pulse)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            ProgressView().tint(Color.brandNavy)
            VStack(spacing: Space.xxs) {
                if let status { Text(status) }
                if let model { Text(model) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxl)
    }
}
