import SegueKit
import SwiftUI

#if os(macOS)
typealias PlatformImage = NSImage
#else
typealias PlatformImage = UIImage
#endif

/// Covers from the library, decoded away from the main thread and kept for a while.
final class Covers: @unchecked Sendable {
    private let library: Library
    private let kept = NSCache<NSString, PlatformImage>()

    init(library: Library) {
        self.library = library
        kept.countLimit = 200
    }

    /// The library has changed, and the covers may have with it.
    func forget() { kept.removeAllObjects() }

    func image(for track: Track) async -> PlatformImage? {
        let name = "\(track.folder)/\(track.album)" as NSString
        if let image = kept.object(forKey: name) { return image }
        return await Task.detached { [library, kept] in
            guard let data = try? library.cover(for: track),
                  let image = Covers.decoded(data) else { return nil }
            kept.setObject(image, forKey: name)
            return image
        }.value
    }

    private static func decoded(_ data: Data) -> PlatformImage? {
        #if os(macOS)
        NSImage(data: data)
        #else
        UIImage(data: data)?.preparingForDisplay()
        #endif
    }
}

struct CoverView: View {
    @Environment(Model.self) private var model
    let track: Track
    @State private var image: PlatformImage?

    var body: some View {
        ZStack {
            if let image {
                picture(image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true)
        .task(id: "\(track.id) \(model.installed?.library.lastPathComponent ?? "")") { image = await model.covers.image(for: track) }
    }
    private func picture(_ image: PlatformImage) -> Image {
        #if os(macOS)
        Image(nsImage: image)
        #else
        Image(uiImage: image)
        #endif
    }
}
