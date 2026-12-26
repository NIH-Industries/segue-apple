import SegueKit
import SwiftUI

/// Covers from the library, decoded away from the main thread and kept for a while.
final class Covers: @unchecked Sendable {
    private let library: Library
    private let kept = NSCache<NSString, UIImage>()

    init(library: Library) {
        self.library = library
        kept.countLimit = 200
    }

    /// The library has changed, and the covers may have with it.
    func forget() { kept.removeAllObjects() }

    func image(for track: Track) async -> UIImage? {
        let name = "\(track.folder)/\(track.album)" as NSString
        if let image = kept.object(forKey: name) { return image }
        return await Task.detached { [library, kept] in
            guard let data = try? library.cover(for: track),
                  let image = UIImage(data: data)?.preparingForDisplay() else { return nil }
            kept.setObject(image, forKey: name)
            return image
        }.value
    }
}

struct CoverView: View {
    @Environment(Model.self) private var model
    let track: Track
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true)
        .task(id: "\(track.id) \(model.installed?.library.lastPathComponent ?? "")") { image = await model.covers.image(for: track) }
    }
}
