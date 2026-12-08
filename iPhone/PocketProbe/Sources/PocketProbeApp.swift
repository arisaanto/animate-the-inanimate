import SwiftUI

@main
struct PocketProbeApp: App {
    @StateObject private var model = PocketProbeModel()
    var body: some Scene { WindowGroup { ProbeView(model: model) } }
}

