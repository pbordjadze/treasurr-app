import SwiftUI
import TreasurrKit

extension View {
    /// Shows how a write went for a moment at the bottom of the screen, with a
    /// success or error haptic.
    func outcomeToast(_ outcome: WriteOutcome?) -> some View {
        modifier(OutcomeToast(outcome: outcome))
    }
}

private struct OutcomeToast: ViewModifier {
    let outcome: WriteOutcome?
    @State private var shown: WriteOutcome?

    init(outcome: WriteOutcome?) {
        self.outcome = outcome
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let shown {
                    Label(shown.message, systemImage: shown.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(shown.succeeded ? Color.primary : Color.red)
                        .lineLimit(3)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        // Rounded, not a capsule, so a two-line error keeps its corners.
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.2)) { self.shown = nil }
                        }
                }
            }
            .sensoryFeedback(trigger: outcome) { _, new in
                guard let new else { return nil }
                return new.succeeded ? .success : .error
            }
            // Only a new outcome shows: the models keep their last one, and a list
            // that reappears (back from a detail, another tab) mustn't repeat it.
            .onChange(of: outcome?.id) { _, _ in
                guard let outcome else { return }
                withAnimation(.spring(duration: 0.35)) { shown = outcome }
                AccessibilityNotification.Announcement(outcome.message).post()
            }
            .task(id: shown?.id) {
                guard let shown else { return }
                try? await Task.sleep(for: .seconds(shown.succeeded ? 2.5 : 5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { self.shown = nil }
            }
    }
}
