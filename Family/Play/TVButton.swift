import AVKit
import SwiftUI

/// The system's list of TVs and speakers nearby (AirPlay).
struct TVButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .white
        view.activeTintColor = UIColor(Look.accent)
        view.backgroundColor = .clear
        view.accessibilityLabel = "Play on your TV"
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
