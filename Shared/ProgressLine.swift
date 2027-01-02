import SwiftUI

/// A thin progress bar that animates to its value.
struct ProgressLine: View {
    let value: Double
    var tint: Color = Look.accent

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Look.fill)
                Capsule()
                    .fill(tint)
                    .frame(width: max(proxy.size.width * min(max(value, 0), 1), 4))
            }
        }
        .frame(height: 5)
        .animation(.easeOut(duration: 0.4), value: value)
    }
}
