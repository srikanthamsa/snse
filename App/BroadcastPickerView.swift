import ReplayKit
import SwiftUI
import UIKit

/// Reliably hosts Apple's `RPSystemBroadcastPickerView` and exposes a programmatic trigger
/// so tapping anywhere on a SwiftUI button always opens the ReplayKit Broadcast sheet.
final class BroadcastPickerHostView: UIView {
    let picker = RPSystemBroadcastPickerView(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        picker.preferredExtension = "ai.snse.app.broadcast"
        picker.showsMicrophoneButton = false
        picker.backgroundColor = .clear
        addSubview(picker)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        picker.frame = bounds
        for subview in picker.subviews {
            if let button = subview as? UIButton {
                button.frame = bounds
                button.setImage(nil, for: .normal)
                button.setTitle(nil, for: .normal)
                button.tintColor = .clear
                button.backgroundColor = .clear
            }
        }
    }

    func triggerBroadcastSheet() {
        for subview in picker.subviews {
            if let button = subview as? UIButton {
                button.sendActions(for: .allTouchEvents)
                return
            }
        }
    }
}

struct BroadcastPickerView: UIViewRepresentable {
    var preferredExtension: String = "ai.snse.app.broadcast"
    @Binding var triggerCount: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(lastTrigger: triggerCount)
    }

    func makeUIView(context: Context) -> BroadcastPickerHostView {
        let host = BroadcastPickerHostView(frame: .zero)
        host.picker.preferredExtension = preferredExtension
        host.picker.showsMicrophoneButton = false
        context.coordinator.host = host
        return host
    }

    func updateUIView(_ uiView: BroadcastPickerHostView, context: Context) {
        uiView.picker.preferredExtension = preferredExtension
        uiView.picker.showsMicrophoneButton = false
        uiView.setNeedsLayout()
        if context.coordinator.lastTrigger != triggerCount {
            context.coordinator.lastTrigger = triggerCount
            DispatchQueue.main.async {
                uiView.triggerBroadcastSheet()
            }
        }
    }

    final class Coordinator {
        var lastTrigger: Int
        weak var host: BroadcastPickerHostView?

        init(lastTrigger: Int) {
            self.lastTrigger = lastTrigger
        }
    }
}
