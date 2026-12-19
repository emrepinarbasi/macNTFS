import AppKit
import SwiftUI
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

/// Keep system prompts separate from the transient menu bar popover.
@MainActor final class InstallationWindow {
    static let shared = InstallationWindow()
    private var window: NSWindow?
    func present(_ model: AppModel) {
        if window == nil {
            let controller = NSHostingController(rootView: InstallationView(model: model))
            let w = NSWindow(contentViewController: controller)
            w.styleMask = [.titled, .miniaturizable]
            w.title = model.text("MacNTFS Kurulumu", "MacNTFS Setup")
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func finish() {
        window?.close()
        window = nil
    }
    var showing: Bool { window != nil }
}

struct InstallationView: View {
    @ObservedObject var model: AppModel
    private func t(_ tr: String, _ en: String) -> String { model.text(tr, en) }
    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment:.leading, spacing: 4) {
                    Text("MacNTFS \(model.buildLabel)").font(.title.bold())
                    Text(t("Kişisel kullanım için kurulum", "Setup for personal use")).foregroundStyle(.secondary)
                }
                Spacer()
            }
            let steps = [t("Uygulama ve NTFS araçları", "Application and NTFS tools"),
                         t("Oturum açıldığında çalıştırma", "Launch at login"),
                         t("macFUSE ve sistem uzantısı", "macFUSE and system extension"),
                         t("Arka plan yazma hizmeti", "Background write service")]
            VStack(alignment: .leading, spacing: 10) {
                ForEach(steps.indices, id: \.self) { index in
                    let phase = model.setup.phase
                    let done = index+1 < phase && model.setup != .checking
                    HStack(spacing: 10) {
                        Image(systemName: done ? "checkmark.circle.fill" : "\(index+1).circle")
                            .font(.title3).foregroundColor(done ? .green : (index+1 == phase ? .accentColor : .secondary))
                        Text(steps[index]).fontWeight(index+1 == phase ? .semibold : .regular)
                    }
                }
            }.padding(.horizontal, 5)
            SetupView(model: model)
            HStack {
                if model.setup.complete {
                    Spacer()
                    Button(t("Bitir", "Finish")) { InstallationWindow.shared.finish() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button(t("Kurulumdan Çık", "Quit Setup")) { NSApp.terminate(nil) }.disabled(model.configuring)
                    Spacer()
                    Button(t("Yeniden Denetle", "Check Again")) { model.refresh() }.disabled(model.configuring)
                }
            }
        }
        .padding(26).frame(width: 498)
        .alert("MacNTFS", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button(t("Tamam", "OK")) { model.message = nil }
        } message: { Text(model.message ?? "") }
    }
}
