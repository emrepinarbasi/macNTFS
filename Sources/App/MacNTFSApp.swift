import SwiftUI
import AppKit

@main @MainActor
struct MacNTFSApp: App {
    @StateObject private var model: AppModel

    init() {
        let model = AppModel()
        _model = StateObject(wrappedValue: model)
        // Read-only headless integration check. Never mounts, ejects, installs or writes to disks.
        if CommandLine.arguments.contains("--diagnostics") {
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            do {
                FileHandle.standardOutput.write(try AppModel.json(model.report()))
                FileHandle.standardOutput.write(Data("\n".utf8))
                exit(model.monitorError == nil ? 0 : 1)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            DashboardView(model: model)
        } label: {
            Image(nsImage: BrandIcon.status)
                .renderingMode(.template)
                .accessibilityLabel("MacNTFS")
                .help("MacNTFS")
        }
        .menuBarExtraStyle(.window)
    }
}
