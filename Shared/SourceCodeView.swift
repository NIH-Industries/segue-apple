import SegueKit
import SwiftUI

/// A code that sets up another device with the same music, for its camera to read.
struct SourceCodeView: View {
    let source: Source
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 20) {
            Text("Play this on another device").font(.title2.bold())
            if let code = source.code {
                Image(decorative: code, scale: 1)
                    .interpolation(.none).resizable().scaledToFit()
                    .frame(maxWidth: 320, maxHeight: 320)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityElement()
                    .accessibilityLabel("Code for another device's camera")
            }
            Text("Install Segue on your other phone or iPad, then point its camera at this.")
            Text("It holds your key or password. Don't share it or keep a picture of it, as anyone with it could get at your music too.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        #if os(macOS)
        .frame(width: 400)
        #endif
        // Or it would be in the picture of the app that's shown when switching between them.
        .onChange(of: phase) { if phase == .background { dismiss() } }
    }
}
