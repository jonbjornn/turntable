import SwiftUI
import Turntable
import UniformTypeIdentifiers

/// Opens the sample model or any GLB file.
@main struct DemoApp: App {
    var body: some Scene { WindowGroup { ModelList() } }
}

private struct ModelList: View {
    private struct Chosen: Identifiable { let url: URL; var id: URL { url } }

    @State private var chosen: Chosen?
    @State private var picks = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Button("Boom box") { chosen = Bundle.main.url(forResource: "BoomBox", withExtension: "glb").map(Chosen.init) }
                Button("Desk") { chosen = Bundle.main.url(forResource: "Desk", withExtension: "glb").map(Chosen.init) }
                Button("Open a File") { picks = true }
            }
            .navigationTitle("Turntable")
        }
        .fileImporter(isPresented: $picks, allowedContentTypes: [UTType(filenameExtension: "glb") ?? .data]) { result in
            do { chosen = Chosen(url: try copy(try result.get())) } catch { problem = error.localizedDescription }
        }
        .alert("Couldn't open the file", isPresented: .constant(problem != nil)) { Button("OK") { problem = nil } } message: { Text(problem ?? "") }
        .fullScreenCover(item: $chosen) { model in
            TurntableView(model.url) {
                Button { chosen = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44).background(.ultraThinMaterial, in: .circle) }
                    .buttonStyle(.plain).accessibilityLabel("Close")
            }
        }
    }

    /// A file from elsewhere can only be read while it's being handed over, so the viewer gets a copy.
    private func copy(_ file: URL) throws -> URL {
        let allowed = file.startAccessingSecurityScopedResource()
        defer { if allowed { file.stopAccessingSecurityScopedResource() } }
        let own = URL.temporaryDirectory.appending(path: file.lastPathComponent)
        try? FileManager.default.removeItem(at: own)
        try FileManager.default.copyItem(at: file, to: own)
        return own
    }
}
