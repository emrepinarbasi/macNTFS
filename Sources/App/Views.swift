import SwiftUI
import ServiceManagement
#if canImport(MacNTFSCore)
import MacNTFSCore
#endif

struct DashboardView: View {
    @ObservedObject var model: AppModel
    @State private var detachCandidate: Volume?
    @State private var ejectCandidate: Volume?
    @State private var approvalCandidate: Volume?
    @State private var enabling = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().interpolation(.high).frame(width: 54, height: 54)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("MacNTFS").font(.title2.bold())
                        Text(model.buildLabel).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Text(model.driveSummary).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help(model.text("Yenile", "Refresh"))
                Menu {
                    Picker(model.text("Dil", "Language"), selection: $model.language) {
                        Text(model.text("Sistem", "System")).tag("system")
                        Text("Türkçe").tag("tr")
                        Text("English").tag("en")
                    }
                    Button(model.text("Tanılama raporunu kaydet", "Save diagnostics")) { model.exportDiagnostics() }
                    if model.backendReady || model.scopedReady {
                        Button(model.text("Bağlamayı yeniden dene", "Retry mounting")) { model.retryAutomaticMounts() }
                    }
                    Divider()
                    Button(model.text("MacNTFS’ten Çık", "Quit MacNTFS")) { NSApplication.shared.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(model.text("Diğer seçenekler", "More options"))
            }
            if !model.setup.complete {
                Button(model.text("Kurulumu Aç", "Open Setup")) { model.showInstallation() }
                    .buttonStyle(.borderedProminent)
            } else {
            if let error = model.monitorError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if !model.ntfsVolumes.isEmpty {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(model.ntfsVolumes) { volume in row(volume) }
                    }
                }.frame(height: model.ntfsVolumes.count > 1 ? 242 :
                            (model.ntfsVolumes.first?.canEject == true ? 183 : 138))
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Toggle(model.text("Harici disklerde otomatik yazma", "Automatic writing on external drives"),
                       isOn: $model.automaticWrite)
                .help(model.text("Yalnızca izin verdiğiniz harici NTFS bölümünü etkiler.", "Applies only to the approved external NTFS partition."))
                Toggle(model.text("Oturum açıldığında çalıştır", "Launch at login"),
                       isOn: Binding(get: { model.loginEnabled || model.loginRequiresApproval }, set: { model.setLogin($0) }))
                if model.loginRequiresApproval {
                    Button(model.text("Sistem Ayarları’nda onayla", "Approve in System Settings")) { model.openLoginSettings() }
                }
            }.toggleStyle(.switch).controlSize(.small)
            }
        }
        .padding(16).frame(width: 424)
        .background(Color(nsColor: .windowBackgroundColor))
        .alert(model.text("Diski Çıkar", "Unmount Drive"), isPresented: Binding(
            get: { detachCandidate != nil }, set: { if !$0 { detachCandidate = nil } }
        ), presenting: detachCandidate) { volume in
            Button(model.text("Vazgeç", "Cancel"), role:.cancel) {}
            Button(model.text("Diski Çıkar", "Unmount Drive")) { model.togglePartition(volume) }
        } message: { volume in
            Text(model.text("Yalnızca “\(volume.name)” bölümü ayrılacak. Açık dosyaları kapatın. Daha sonra Diski Bağla ile yeniden bağlayabilirsiniz.",
                            "Only “\(volume.name)” will be unmounted. Close open files first. You can mount it again later."))
        }
        .alert(model.text("Diski güvenle çıkar", "Safely eject drive"), isPresented: Binding(
            get: { ejectCandidate != nil }, set: { if !$0 { ejectCandidate = nil } }
        )) {
            Button(model.text("Vazgeç", "Cancel"), role: .cancel) { ejectCandidate = nil }
            Button(model.text("Diski Çıkar", "Eject Drive")) {
                if let volume = ejectCandidate { model.eject(volume) }
                ejectCandidate = nil
            }
        } message: {
            Text(model.text("Bu fiziksel diskteki tüm birimler çıkarılacak. Önce açık dosyalarınızı kaydedin.",
                            "All volumes on this physical drive will be ejected. Save open files first."))
        }
        .alert(enabling ? model.text("Otomatik yazma izni", "Allow automatic writing") :
                   model.text("Disk iznini kaldır", "Revoke drive permission"),
               isPresented: Binding(get: { approvalCandidate != nil }, set: { if !$0 { approvalCandidate = nil } }),
               presenting: approvalCandidate) { volume in
            Button(model.text("Vazgeç", "Cancel"), role: .cancel) {}
            Button(enabling ? model.text("Bu Bölüme İzin Ver", "Allow This Partition") : model.text("İzni Kaldır", "Revoke")) {
                model.changeApproval(volume, enable: enabling)
            }
        } message: { volume in
            Text("\(volume.name) • \(volume.bsdName) • \(bytes(volume.capacity))\n" +
                 (enabling ? model.text("Bu seçim önceki iznin yerine geçer. Windows bütünlüğü doğrulanmadı. Veri kaybı riski vardır. Önce yedek alın ve dosyaları kapatın. Otomatik yazma açıksa bu bölüm şimdi ve sonraki bağlantılarda denetimden sonra yazılabilir bağlanır.",
                                         "This replaces any previous selection. Windows integrity is unverified. Data loss is possible. Back up first and close open files. When automatic writing is on, this partition will be checked and mounted for writing now and on future connections.") :
                            model.text("Yeni otomatik bağlantılar durur. Mevcut bağlantı korunur.", "Stops future automatic mounts. The current mount stays active.")))
        }
        .alert(model.text("MacNTFS", "MacNTFS"), isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } }
        )) {
            Button(model.text("Tamam", "OK")) { model.message = nil }
        } message: { Text(model.message ?? "") }
    }

    private func row(_ volume: Volume) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: volume.isInternal == true ? "internaldrive.fill" : "externaldrive.fill").font(.title2).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(volume.name).font(.headline).lineLimit(1).help(volume.name)
                    Text(volume.isInternal == true ? model.text("NTFS · Dahili", "NTFS · Internal") : model.text("NTFS · Harici", "NTFS · External"))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Text(model.accessLabel(volume.access)).font(.caption.weight(.medium))
                    .foregroundStyle(volume.access == .readWrite ? Color.green : Color.secondary)
            }
            if volume.capacity > 0 {
                if let free = volume.available {
                    ProgressView(value: Double(max(0, volume.capacity - free)), total: Double(volume.capacity))
                    Text(model.text("\(bytes(free)) boş / \(bytes(volume.capacity))", "\(bytes(free)) free / \(bytes(volume.capacity))"))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(bytes(volume.capacity)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if model.setup == .validationRequired && volume.canEject && volume.isNTFS {
                let granted = volume.approvalKey.map(model.approvedKeys.contains) == true
                if granted || DriveApproval.selectable(volume, among: model.volumes) {
                    Button {
                        enabling = !granted
                        approvalCandidate = volume
                    } label: {
                        Label(granted ? model.text("Yazma iznini kaldır", "Revoke write permission") :
                            model.text("Bu diske izin ver", "Allow this drive"),
                            systemImage: granted ? "lock.open" : "lock.shield")
                    }.disabled(model.configuring || !model.busy.isEmpty).controlSize(.small)
                } else if volume.access == .readOnly {
                    Text(model.text("Benzersiz kimliğe sahip, salt okunur bağlı bir NTFS bölümü gerekir.",
                                    "Requires a uniquely identified, read-only mounted NTFS partition."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let result = model.mountResults[volume.id] {
                if let failure = result.failure {
                    Text(model.failureText(failure)).font(.caption).foregroundStyle(.orange)
                    if result.restoredReadOnly { Text(model.text("Salt okunur bağlantı geri yüklendi.", "Read-only access restored.")).font(.caption).foregroundStyle(.secondary) }
                } else if result.stage == .inspecting {
                    Text(model.text("Güvenlik denetimi yapılıyor…", "Checking drive safety…")).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                if volume.mountPath != nil {
                    Button(model.text("Finder’da Aç", "Open in Finder")) { model.openInFinder(volume) }
                }
                Spacer()
                if model.busy.contains(volume.id) { ProgressView().controlSize(.small) }
                if let action = volume.partitionAction {
                    Button {
                        if action == .connect { model.togglePartition(volume) }
                        else { detachCandidate = volume }
                    } label: {
                        Label(action == .connect ? model.text("Diski Bağla", "Mount Drive") : model.text("Diski Çıkar", "Unmount Drive"),
                              systemImage: action == .connect ? "externaldrive.badge.plus" : "eject")
                    }
                }
                if volume.canEject && volume.identity != nil {
                    Menu {
                        Button(model.text("Aygıtın Tümünü Çıkar", "Eject Entire Device")) { ejectCandidate = volume }
                    } label: { Image(systemName:"ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help(model.text("Aygıt seçenekleri", "Device options"))
                }
            }.controlSize(.small).disabled(model.configuring || !model.busy.isEmpty)
        }
        .padding(12).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
