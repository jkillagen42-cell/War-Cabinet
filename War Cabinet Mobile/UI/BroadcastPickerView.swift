import SwiftUI
import ReplayKit

/// The system's broadcast picker, set to this app's capture extension.
///
/// iOS never starts a system broadcast silently. Every time, the player taps
/// this picker and then taps Start Broadcast; the broadcast is stopped from
/// the status bar or Control Centre, or by the stop button in the Collection
/// screen, which asks the extension to end it.
struct BroadcastPickerView: UIViewRepresentable {
    var preferredExtension: String

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = preferredExtension
        picker.showsMicrophoneButton = false
        picker.tintColor = UIColor(CommandTheme.brass)
        return picker
    }

    func updateUIView(_ view: RPSystemBroadcastPickerView, context: Context) {
        view.preferredExtension = preferredExtension
    }
}
