import SegueKit
import SwiftUI

@main
struct SegueApp: App {
    @State private var model = Result { try Model() }

    var body: some Scene {
        WindowGroup {
            switch model {
            case .success(let model):
                SearchView().environment(model).environment(model.player)
            case .failure(let error):
                ContentUnavailableView("No library", systemImage: "externaldrive.badge.xmark",
                                       description: Text("\(error.localizedDescription)\nRun bin/snapshot and build again."))
            }
        }
    }
}
