import SegueKit
import SwiftUI

extension Source {
    static let exposedTitle = "Anyone can play and copy this music"
    static let exposedMessage = "It's on the internet with nothing to keep strangers out. Unless you have the right to share all of it, make the bucket private or have the server ask for a password first."
}

/// Asks about a source that a link offered, then checks it as if it had been typed in.
private struct SourceOffer: ViewModifier {
    private enum Step {
        case offered(Source), exposed(Source), failed(String)

        var title: String {
            switch self {
            case .offered: "Play the music this code is for?"
            case .exposed: Source.exposedTitle
            case .failed: "That code didn't work"
            }
        }
    }

    @Environment(Model.self) private var model
    @State private var step: Step?
    @State private var isChecking = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isChecking {
                    ProgressView("Checking…").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .disabled(isChecking)
            .onChange(of: model.offered, initial: true) {
                guard let offered = model.offered else { return }
                model.offered = nil
                step = .offered(offered)
            }
            .alert(step?.title ?? "", isPresented: Binding { step != nil } set: { if !$0 { step = nil } }, presenting: step) { step in
                switch step {
                case .offered(let source):
                    Button("Use it") { Task { await check(source) } }
                    Button("Cancel", role: .cancel) {}
                case .exposed(let source):
                    Button("Use it anyway", role: .destructive) { Task { await use(source) } }
                    Button("Cancel", role: .cancel) {}
                case .failed:
                    Button("OK") {}
                }
            } message: { step in
                switch step {
                case .offered(let source): Text(question(source))
                case .exposed: Text(Source.exposedMessage)
                case .failed(let problem): Text(problem)
                }
            }
    }

    private func question(_ source: Source) -> String {
        // Anyone can make a code, so say where it goes.
        let place = switch source {
        case .demo, .backblaze: ""
        case .s3, .web: "It's at \(source.server.host() ?? source.server.absoluteString). "
        }
        let warning = "\(place)Only use one from segue setup, or from another device of yours."
        guard let saved = SavedSources.load(source.kind), saved != source else { return warning }
        return "\(warning) It takes the place of what you've saved for \(source.kind.title)."
    }

    private func check(_ source: Source) async {
        isChecking = true
        defer { isChecking = false }
        do {
            if try await model.check(source) { step = .exposed(source) } else { await use(source) }
        } catch {
            step = .failed(error.localizedDescription)
        }
    }

    private func use(_ source: Source) async {
        do { try await model.use(source) } catch { step = .failed(error.localizedDescription) }
    }
}

extension View {
    /// Takes up whatever source a link has offered.
    func asksAboutOfferedSource() -> some View { modifier(SourceOffer()) }
}
