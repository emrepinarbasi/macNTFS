import AppKit
import Combine
import Foundation
import ServiceManagement
import OSLog
#if canImport(MacNTFSCore)
import MacNTFSCore
import MacNTFSIPC
#endif

struct ComponentInfo: Codable, Identifiable {
    var id: String { name }
    let name: String
    let path: String
    let present: Bool
    let version: String?
}

struct DiagnosticReport: Codable {
    let loginEnabled: Bool
    let loginRequiresApproval: Bool
    let installationComplete: Bool
    let dashboardBSDNames: [String]
    let approvedVolumeCount: Int
    let setup: WriteSetup
    let build: String
    let appVersion: String
    let generatedAt: Date
    let operatingSystem: String
    let architecture: String
    let selectedMacFUSEBackend: MacFUSEBackend?
    let loadedMacFUSEVFSVersion: String?
    let writeBackendVerified: Bool
    let privilegedHelperInstalled: Bool
    let engineBundled: Bool
    let backendFailure: MountFailure?
    let mountResults: [String: MountOutcome]
    let automaticWriteRequested: Bool
    let automaticMountSuspended: Bool
    let freshDiscoveryRequired: Bool
    let activeAutomaticMount: MountRequest?
    let monitorError: String?
    let components: [ComponentInfo]
    let volumes: [Volume]
    let writeBlocks: [String: [WriteBlock]]
    let events: [String]
}

@MainActor final class AppModel: ObservableObject {
    @Published private(set) var volumes: [Volume] = []
    @Published private(set) var events: [String] = []
    @Published private(set) var busy: Set<String> = []
    @Published var message: String?
    @Published var language: String {
        didSet { UserDefaults.standard.set(language, forKey: "language") }
    }
    @Published var automaticWrite: Bool {
        didSet {
            UserDefaults.standard.set(automaticWrite, forKey: "automaticWrite")
            if !automaticWrite { automaticTask?.cancel(); for identity in activeMounts { helper.cancel(identity) } }
            if automaticWrite { schedule.retry(); scheduleMounts() }
        }
    }
    @Published private(set) var loginEnabled = false
    @Published private(set) var loginRequiresApproval = false
    @Published private(set) var components: [ComponentInfo] = []
    @Published private(set) var monitorError: String?
    @Published private(set) var backendReady = false
    @Published private(set) var backendFailure: MountFailure? = .backendUnavailable
    @Published private(set) var mountResults: [String: MountOutcome] = [:]
    @Published private(set) var approvedKeys: Set<String> = []
    @Published private(set) var setup: WriteSetup = .checking
    @Published private(set) var configuring = false
    @Published private(set) var setupMessage: String?
    @Published private(set) var helperNeedsApproval = false
    @Published private(set) var helperInstalled = false
    private let helper = HelperClient()
    private var schedule = AutomaticMountLifecycle()
    private var checkingBackend = false
    private var automaticTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var backendTask: Task<Void, Never>?
    private var backendProbe: UUID?
    private var ejectTask: Task<Void, Never>?
    private var activeMounts: Set<String> = []
    private var powerObservers: [NSObjectProtocol] = []
    var engineBundled: Bool { Bundle.main.url(forResource: "ntfs-3g", withExtension: nil, subdirectory: "Engine") != nil }
    private let monitor = DiskMonitor()
    private let logger = Logger(subsystem: "org.macntfs.MacNTFS", category: "disks")
    private var timer: Timer?
    private var setupTimer: Timer?
    private var startupChecked = false
    private var bootRegistrationVerified = false
    private var packageInUse: URL?
    private var isDiagnostic: Bool { CommandLine.arguments.contains("--diagnostics") }
    // Honor a deliberate post-install opt-out only for this exact installed bundle.
    private var optedOut: Bool {
        guard SetupActions.installed, let stamp = SetupActions.installStamp else { return false }
        return UserDefaults.standard.string(forKey:"loginOptOutForInstallation") == stamp
    }
    private var monitorGeneration = 0

    var isTurkish: Bool {
        language == "tr" || (language == "system" && Locale.preferredLanguages.first?.hasPrefix("tr") == true)
    }
    func text(_ tr: String, _ en: String) -> String { isTurkish ? tr : en }
    var ntfsVolumes: [Volume] { volumes.filter(\.visibleInDashboard) }
    var driveSummary: String {
        let count = ntfsVolumes.filter { $0.mountPath != nil && $0.access != .unmounted }.count
        if count == 0 { return text("Bağlı NTFS diski yok", "No NTFS drives connected") }
        return text("\(count) NTFS diski bağlı", count == 1 ? "1 NTFS drive connected" : "\(count) NTFS drives connected")
    }

    init() {
        language = UserDefaults.standard.string(forKey: "language") ?? "system"
        automaticWrite = UserDefaults.standard.object(forKey: "automaticWrite") as? Bool ?? true
        monitor.onChange = { [weak self] volumes in
            guard let self else { return }
            self.monitorGeneration += 1
            let generation = self.monitorGeneration
            Task { @MainActor [weak self] in
                guard let self else { return }
                let volumes = await self.helper.mergedVolumes(volumes)
                guard self.monitorGeneration == generation else { return }
                self.schedule.observe(volumes)
                if let active = self.schedule.active, !self.schedule.isCurrent(active) {
                    self.helper.cancel(active.request.identity); self.automaticTask?.cancel()
                }
                let removed = self.volumes.filter { old in !volumes.contains(where: {
                    $0.bsdName == old.bsdName && $0.identity == old.identity && $0.mediaRegistryID == old.mediaRegistryID
                }) }
                for volume in removed {
                    if let identity = volume.identity { self.helper.cancel(identity) }
                    self.mountResults.removeValue(forKey: volume.bsdName)
                }
                self.volumes = volumes
                self.refreshApprovals()
                self.scheduleMounts()
            }
        }
        monitor.onRemoval = { [weak self] removed in
            guard let self else { return }
            self.monitorGeneration += 1
            self.schedule.detach(bsd: removed.bsdName, identity: removed.identity, mediaRegistryID: removed.mediaRegistryID)
            if let active = self.schedule.active, active.request.bsdName == removed.bsdName,
               active.request.identity == removed.identity && active.request.mediaRegistryID == removed.mediaRegistryID {
                self.helper.cancel(active.request.identity); self.automaticTask?.cancel()
            }
        }
        monitor.onEvent = { [weak self] event in self?.record(event) }
        monitor.start()
        monitorError = monitor.error
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.monitor.refresh()
                self?.refreshLoginStatus()
                self?.checkBackend()
            }
        }
        if !isDiagnostic {
            setupTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats:true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.setup.complete, !self.configuring else { return }
                    self.refreshLoginStatus()
                    self.checkBackend()
                }
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        powerObservers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == "com.apple.installer" else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.discardInstaller()
                self.refresh()
            }
        })
        powerObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.willSleep()
            }
        })
        powerObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.didWake() }
        })
        record("monitor_started; engine_version=2026.9.28")
    }

    deinit {
        setupTimer?.invalidate(); timer?.invalidate(); automaticTask?.cancel(); retryTask?.cancel(); backendTask?.cancel(); ejectTask?.cancel()
        for observer in powerObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    func refresh() {
        monitor.refresh()
        monitorError = monitor.error
        components = Self.inspectComponents()
        refreshLoginStatus()
        checkBackend()
    }

    private func willSleep() {
        guard !schedule.sleeping else { return }
        schedule.sleep(); monitorGeneration += 1; backendReady = false
        backendProbe = nil; checkingBackend = false; backendTask?.cancel()
        retryTask?.cancel(); retryTask = nil; automaticTask?.cancel(); ejectTask?.cancel()
        for identity in activeMounts { helper.cancel(identity) }
        record("system_sleep; queued_work_suspended")
    }
    private func didWake() {
        guard schedule.sleeping else { refresh(); return }
        schedule.wake(); monitorGeneration += 1; backendReady = false
        backendProbe = nil; checkingBackend = false; backendTask?.cancel()
        retryTask?.cancel(); retryTask = nil
        record("system_wake; fresh_discovery_and_backend_required")
        refresh()
    }

    private func checkBackend() {
        guard !checkingBackend, !schedule.sleeping else { return }
        checkingBackend = true
        components = Self.inspectComponents()
        let probe = UUID(), power = schedule.powerGeneration
        backendProbe = probe
        helperInstalled = helper.installed; helperNeedsApproval = helper.needsApproval
        backendTask = Task { [weak self] in
            guard let self else { return }
            let backend = MacFUSEBackend.current
            let version = components.first { $0.name == "macFUSE" }?.version
            var active = false
            let installed = SetupActions.installed && self.helper.signed
            let firstProbe = installed && !self.isDiagnostic && !self.startupChecked
            if #available(macOS 15.4, *), version == MacFUSEBackend.requiredVersion, let backend {
                if backend == .vfs && installed && !self.bootRegistrationVerified {
                    self.bootRegistrationVerified = await Task.detached { FUSEStartup.registered }.value
                }
                active = (try? await backend.availableToUser()) == true
                // At login macOS can still be starting FSKit or the approved Intel driver.
                // Wait before presenting setup. Never load a kext on the FSKit path.
                if firstProbe && !active && (self.helperInstalled || self.bootRegistrationVerified) {
                    let reload = backend == .vfs && self.bootRegistrationVerified
                    for i in 0..<(reload ? 12 : 20) {
                        if Task.isCancelled { return }
                        if i == 3 && reload && MacFUSEBackend.loadedVFSVersion == nil {
                            try? await Task.detached { try SetupActions.loadVFS() }.value
                        }
                        try? await Task.sleep(nanoseconds:500_000_000)
                        if (try? await backend.availableToUser()) == true { active = true; break }
                    }
                }
            }
            guard self.backendProbe == probe, !Task.isCancelled else { return }
            self.startupChecked = true
            let status = active && (loginEnabled || optedOut) && !loginRequiresApproval ? await helper.status() : MountOutcome(.blocked, failure: .backendUnavailable)
            await MainActor.run {
                guard self.backendProbe == probe, self.schedule.powerGeneration == power, !self.schedule.sleeping else { return }
                self.refreshLoginStatus()
                self.helperInstalled = self.helper.installed
                self.helperNeedsApproval = self.helper.needsApproval
                let step = WriteSetup.evaluate(backend: backend, version: version, active: active, signed: self.helper.signed,
                                               protected: SetupActions.installed, registered: self.helper.installed,
                                               pending: self.helper.needsApproval, reply: status,
                                               completeBundle: SetupActions.componentsPresent,
                                               loginEnabled: self.loginEnabled || self.optedOut,
                                               loginPending: self.loginRequiresApproval,
                                               bootRegistered: self.bootRegistrationVerified)
                let changed = step != self.setup
                if step != self.setup { self.setupMessage = nil }
                self.setup = step
                self.schedule.backend(step == .ready || step == .validationRequired, generation: power)
                self.backendReady = step == .ready
                self.refreshApprovals()
                self.backendFailure = status.failure
                self.checkingBackend = false
                self.backendProbe = nil; self.backendTask = nil
                if changed && !self.isDiagnostic {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.setup == step else { return }
                        if !step.complete || InstallationWindow.shared.showing {
                            InstallationWindow.shared.present(self)
                        }
                        if [.loginApproval, .approveHelper, .fsKitApproval].contains(step) {
                            self.openLoginSettings()
                        }
                    }
                }
                self.scheduleMounts()
            }
        }
    }

    var scopedReady: Bool { setup == .validationRequired && !approvedKeys.isEmpty }
    private func refreshApprovals() {
        let allowed = Set(ntfsVolumes.compactMap { v -> String? in
            guard v.canEject, let key = v.approvalKey, DriveApproval.granted(key) else { return nil }
            return key
        })
        if allowed != approvedKeys { approvedKeys = allowed }
    }

    func changeApproval(_ original: Volume, enable: Bool) {
        guard setup == .validationRequired, !configuring, !schedule.sleeping, busy.isEmpty,
              !CommandLine.arguments.contains("--diagnostics"),
              let key = original.approvalKey,
              let current = volumes.first(where: { $0.id == original.id && $0.mediaRegistryID == original.mediaRegistryID &&
                                                    $0.approvalKey == key && $0.identity == original.identity }),
              !enable || DriveApproval.selectable(current, among:volumes) else {
            message = text("Disk durumu değişti. Yeniden denetleyin.", "Drive changed. Check again.")
            return
        }
        configuring = true
        Task { @MainActor in
            defer {
                self.configuring = false
                self.refreshApprovals()
                self.refresh()
            }
            do {
                try await Task.detached { try SetupActions.setApproval(key:key,enabled:enable) }.value
                record(enable ? "partition_approved" : "partition_approval_removed")
                if enable {
                    schedule.retry(resetSuppression:false)
                } else {
                    message = text("Yeni yazma bağlantıları için izin kaldırıldı. Açık dosyaları kapatıp diski güvenle çıkarın.",
                                   "Future write access revoked. Close files and eject the drive safely.")
                }
            } catch {
                message = text("Disk izni değiştirilmedi.", "Drive permission was not changed.")
            }
        }
    }

    var buildLabel: String {
        "v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
    }

    func showInstallation() {
        if !isDiagnostic { InstallationWindow.shared.present(self) }
    }

    func openSecuritySettings() {
        guard !isDiagnostic else { return }
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }

    private func discardInstaller() {
        guard let file = packageInUse else { return }
        try? FileManager.default.removeItem(at: file)
        _ = rmdir(file.deletingLastPathComponent().path)
        packageInUse = nil
    }

    func configure() {
        guard !configuring, !isDiagnostic, !setup.complete, !schedule.sleeping else { return }
        refreshLoginStatus()
        if setup.phase > 2 && ((!loginEnabled && !optedOut) || loginRequiresApproval) { refresh(); return }
        let step = setup
        configuring = true
        setupMessage = nil
        Task { @MainActor in
            defer { self.configuring = false; self.refresh() }
            do {
                guard self.setup == step else { return }
                switch step {
                case .loginRegistration:
                    setLogin(true)
                case .driverMissing, .driverMismatch:
                    let pkg: URL
                    if let current = packageInUse, FileManager.default.fileExists(atPath: current.path) {
                        pkg = current
                    } else {
                        pkg = try await MacFUSEInstaller.prepare()
                        packageInUse = pkg
                    }
                    refreshLoginStatus()
                    guard self.setup == step, loginEnabled || optedOut, !loginRequiresApproval else { discardInstaller(); return }
                    guard NSWorkspace.shared.open(pkg) else { throw MacFUSEInstaller.Failure.package }
                    setupMessage = text("Yükleyici’de işlemi tamamlayıp tekrar denetleyin.", "Finish in Installer, then check again.")
                case .bootRegistration:
                    guard SetupActions.installed, helper.signed, MacFUSEBackend.current == .vfs,
                          MacFUSEBackend.loadedVFSVersion == MacFUSEBackend.requiredVersion else { return }
                    try await Task.detached {
                        try SetupActions.verifyDestination()
                        try FUSEStartup.register()
                    }.value
                    bootRegistrationVerified = true
                case .vfsApproval:
                    try await Task.detached { try SetupActions.loadVFS() }.value
                case .fsKitApproval, .approveHelper, .loginApproval:
                    openLoginSettings()
                case .protectedInstall:
                    if !FileManager.default.fileExists(atPath:WriteSetup.installedPath) {
                        try await Task.detached { try SetupActions.installApplication() }.value
                    }
                    try await Task.detached { try SetupActions.verifyDestination() }.value
                    let config = NSWorkspace.OpenConfiguration()
                    config.createsNewApplicationInstance = !NSRunningApplication.runningApplications(withBundleIdentifier:"org.macntfs.MacNTFS").contains {
                        $0.bundleURL?.resolvingSymlinksInPath().path == WriteSetup.installedPath
                    }
                    _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: WriteSetup.installedPath), configuration: config)
                    NSApplication.shared.terminate(nil)
                case .authorizeHelper:
                    guard let backend = MacFUSEBackend.current, #available(macOS 15.4, *),
                          try await backend.availableToUser(), setup == step,
                          SMAppService.mainApp.status == .enabled || optedOut else { return }
                    installMountHelper()
                case .ready, .blocked, .checking:
                    retryAutomaticMounts()
                default: break
                }
            } catch {
                switch step {
                case .driverMissing, .driverMismatch:
                    discardInstaller()
                    setupMessage = text("Paket doğrulanamadı veya açılamadı. Kurulum durdu.", "The installer could not be verified or opened. Setup is paused.")
                case .bootRegistration:
                    setupMessage = text("Başlangıç görevi kurulamadı. Arka plan iznini denetleyin.", "Check background permission for the startup job.")
                    if #available(macOS 13.0, *) { openLoginSettings() }
                case .vfsApproval:
                    openSecuritySettings()
                    setupMessage = text("Gizlilik ve Güvenlik’te Benjamin Fleischer için onayı denetleyin. macOS yeniden başlatma isteyebilir.", "Check approval for Benjamin Fleischer under Privacy & Security. macOS may require a restart.")
                default:
                    setupMessage = text("İşlem tamamlanamadı. Mevcut bir kurulumu değiştirmeden önce hizmetleri kontrol edin.", "Setup did not complete. Check existing services before replacing an installation.")
                }
                record("setup_failed \(step.rawValue)")
            }
        }
    }

    func installMountHelper() {
        do {
            try helper.register()
            refresh()
        } catch {
            if helper.needsApproval { return }
            message = text("Yazma hizmeti etkinleştirilemedi. ", "Unable to register the write service. ") + error.localizedDescription
        }
    }

    func retryAutomaticMounts() {
        guard !schedule.sleeping else { return }
        schedule.retry(); checkBackend(); scheduleMounts()
    }

    func failureText(_ failure: MountFailure) -> String {
        switch failure {
        case .hibernated: return text("Windows hazırda bekliyor. Windows’u tamamen kapatın.", "Windows is hibernated. Fully shut down Windows.")
        case .dirty, .damaged: return text("Dosya sistemi temiz değil. Windows’ta disk denetimi yapın.", "The filesystem is not clean. Check the drive in Windows.")
        case .healthUnknown: return text("Disk sağlığı doğrulanamadı; yazma engellendi.", "Health could not be verified; writing is blocked.")
        case .validationRequired: return text("Bu sistemde fiziksel disk testi henüz onaylanmadı.", "Physical drive validation is still required on this system.")
        case .backendUnavailable: return text("Harici disk yazma hizmeti doğrulanamadı. Yeniden deneyin.", "The external drive service could not be verified. Try again.")
        case .foreignDriver: return text("Disk başka bir NTFS sürücüsü tarafından yönetiliyor.", "The drive is managed by another NTFS driver.")
        case .identityChanged, .unsafeDevice, .invalidRequest: return text("Disk kimliği veya güvenlik koşulları değişti.", "The drive identity or safety conditions changed.")
        case .cancelled, .disabled: return text("Otomatik bağlama durduruldu.", "Automatic mounting was stopped.")
        case .busy, .stillMounted: return text("Disk kullanımda. Dosyaları kapatıp yeniden deneyin.", "The drive is busy. Close files and try again.")
        case .rollbackFailed: return text("Salt okunur geri dönüş doğrulanamadı. Diski kullanmadan önce durumu kontrol edin.", "Read-only recovery could not be verified. Check the drive before using it.")
        case .verificationFailed, .systemError: return text("Bağlama tamamlanamadı. Tanılama raporunu inceleyin.", "Mounting could not be completed. Check the diagnostic report.")
        }
    }

    private func scheduleMounts() {
        // Diagnostic mode is observation only, even if a fully configured helper is installed later.
        guard !CommandLine.arguments.contains("--diagnostics"), !configuring, automaticWrite, (backendReady || scopedReady), schedule.ready, automaticTask == nil, ejectTask == nil, busy.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let filter: Set<String>? = backendReady ? nil : approvedKeys
        guard let ticket = schedule.next(now: now, only: filter) else {
            if retryTask == nil, let delay = schedule.nextDelay(now: now, only: filter), delay > 0 {
                let power = schedule.powerGeneration
                retryTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(nanoseconds: UInt64(min(delay, 8) * 1_000_000_000)) } catch { return }
                    guard let self, self.schedule.powerGeneration == power else { return }
                    self.retryTask = nil; self.scheduleMounts()
                }
            }
            return
        }
        automaticTask = Task { [weak self] in
            guard let self else { return }
            let request = ticket.request
            self.busy.insert(request.bsdName); self.activeMounts.insert(request.identity)
            let result: MountOutcome
            if !Task.isCancelled && automaticWrite && schedule.isCurrent(ticket) {
                self.mountResults[request.bsdName] = MountOutcome(.inspecting)
                result = await helper.mount(request)
            } else { result = MountOutcome(.blocked, failure: .cancelled) }
            self.busy.remove(request.bsdName); self.activeMounts.remove(request.identity)
            let current = schedule.complete(ticket, outcome: result, now: ProcessInfo.processInfo.systemUptime)
            if current {
                self.mountResults[request.bsdName] = result
                self.record("automount_completed \(request.bsdName) stage=\(result.stage.rawValue) failure=\(result.failure?.rawValue ?? "none")")
                self.monitor.refresh()
                if result.failure == .backendUnavailable { self.backendReady = false; self.checkBackend() }
            } else {
                self.record("automount_stale_result_ignored \(request.bsdName)")
            }
            self.automaticTask = nil; self.scheduleMounts()
        }
    }

    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled
        loginRequiresApproval = status == .requiresApproval
    }

    func setLogin(_ enabled: Bool) {
        guard !isDiagnostic, SetupActions.installed, helper.signed,
              setup.complete || (enabled && setup == .loginRegistration) else { return }
        defer { refreshLoginStatus(); checkBackend() }
        do {
            if enabled {
                UserDefaults.standard.removeObject(forKey:"loginOptOutForInstallation")
                if SMAppService.mainApp.status == .requiresApproval { openLoginSettings(); return }
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                try SMAppService.mainApp.unregister()
                if let stamp = SetupActions.installStamp {
                    UserDefaults.standard.set(stamp, forKey:"loginOptOutForInstallation")
                }
            }
            record("login_item_requested enabled=\(enabled)")
        } catch {
            if SMAppService.mainApp.status != .requiresApproval {
                message = text("Oturum açma izni değiştirilemedi. Giriş Öğeleri’ni kontrol edin.",
                               "Could not change login permission. Check Login Items.")
                openLoginSettings()
            }
        }
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    func accessLabel(_ access: AccessMode) -> String {
        switch access {
        case .readOnly: return text("Salt okunur", "Read only")
        case .readWrite: return text("Okuma–Yazma", "Read & write")
        case .unmounted: return text("Bağlı değil", "Unmounted")
        case .unknown: return text("Durum bilinmiyor", "Unknown access")
        }
    }

    func openInFinder(_ volume: Volume) {
        // Revalidate after a possible disconnect or device-name reuse.
        guard let current = volumes.first(where: { $0.id == volume.id }),
              current.mountPath == volume.mountPath,
              current.identity == volume.identity,
              current.mediaRegistryID == volume.mediaRegistryID,
              let path = current.mountPath, let mount = try? MountTable.mounted(at: path),
              current.isInternal != true || mount.source == "/dev/" + current.bsdName else {
            message = text("Birim artık bağlı değil. Listeyi yenileyin.", "Volume is no longer mounted. Refresh the list.")
            return
        }
        if !NSWorkspace.shared.open(URL(fileURLWithPath: path)) {
            message = text("Finder birimi açamadı.", "Finder could not open the volume.")
        }
    }

    func togglePartition(_ volume: Volume) {
        guard setup.complete, !isDiagnostic, !configuring, busy.isEmpty, automaticTask == nil, ejectTask == nil,
              !schedule.sleeping, let action = volume.partitionAction, volumes.contains(where: {
                $0.id == volume.id && $0.identity == volume.identity && $0.mediaRegistryID == volume.mediaRegistryID &&
                $0.partitionAction == action && $0.mountPath == volume.mountPath && $0.fileSystem == volume.fileSystem
              }) else { refresh(); return }
        let power = schedule.powerGeneration
        busy.insert(volume.id)
        mountResults.removeValue(forKey: volume.id)
        retryTask?.cancel(); retryTask = nil
        if action == .disconnect { schedule.manualDisconnect(volume,disconnected:true) }
        ejectTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.busy.remove(volume.id); self.ejectTask = nil; self.refresh() }
            do {
                try Task.checkCancellation()
                guard self.schedule.powerGeneration == power else { return }
                if volume.canEject && volume.fileSystem == "ntfs-3g" && action == .disconnect {
                    guard let id = volume.identity else { throw MountFailure.identityChanged }
                    let result = await self.helper.unmountOwned(MountRequest(bsdName:volume.id,identity:id,mediaRegistryID:volume.mediaRegistryID))
                    guard result.stage == .waiting, result.failure == nil else { throw result.failure ?? MountFailure.busy }
                } else { try await PartitionControl.perform(volume) }
                guard !Task.isCancelled, self.schedule.powerGeneration == power else { return }
                if action == .connect { self.schedule.manualDisconnect(volume,disconnected:false) }
                self.record("partition_\(action.rawValue) \(volume.id)")
            } catch {
                if self.schedule.powerGeneration == power && !Task.isCancelled {
                    self.message = self.failureText(error as? MountFailure ?? .systemError)
                }
            }
        }
    }

    func eject(_ volume: Volume) {
        guard volume.canEject, busy.isEmpty, automaticTask == nil, ejectTask == nil, !schedule.sleeping, let identity = volume.identity else { return }
        let request = MountRequest(bsdName: volume.bsdName, identity: identity, mediaRegistryID: volume.mediaRegistryID)
        guard let attachment = schedule.attachmentID(for: request) else { return }
        let power = schedule.powerGeneration
        schedule.suppressEject(of: volume)
        retryTask?.cancel(); retryTask = nil
        busy.insert(volume.id)
        record("eject_requested \(volume.id)")
        ejectTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.busy.remove(volume.id); self.ejectTask = nil; self.refresh(); self.scheduleMounts() }
            do {
                guard !Task.isCancelled, self.schedule.powerGeneration == power,
                      self.schedule.attachmentID(for: request) == attachment else { throw MountFailure.cancelled }
                let whole = Volume.wholeDiskBSDName(volume.bsdName)
                let owned = self.volumes.first {
                    $0.fileSystem == "ntfs-3g" && whole != nil && Volume.wholeDiskBSDName($0.bsdName) == whole && $0.identity != nil
                }
                if let owned, let ownedIdentity = owned.identity {
                    let result = await self.helper.unmountOwned(MountRequest(bsdName: owned.bsdName, identity: ownedIdentity, mediaRegistryID: owned.mediaRegistryID))
                    guard result.stage == .waiting, result.failure == nil else { throw result.failure ?? MountFailure.systemError }
                }
                guard !Task.isCancelled, self.schedule.powerGeneration == power,
                      self.schedule.attachmentID(for: request) == attachment else { throw MountFailure.cancelled }
                try await DiskEjector.eject(volume)
                guard self.schedule.powerGeneration == power,
                      !self.schedule.hasReplacement(for: request, attachment: attachment) else {
                    self.record("eject_stale_result_ignored \(volume.id)"); return
                }
                self.record("eject_succeeded \(volume.id)")
                self.message = self.text("Disk güvenle çıkarıldı.", "Disk safely ejected.")
            } catch {
                self.record("eject_failed \(volume.id)")
                if self.schedule.powerGeneration == power && !self.schedule.hasReplacement(for: request, attachment: attachment) {
                    self.message = self.text("Çıkarılamadı. Açık dosyaları kapatıp tekrar deneyin.\n", "Could not eject. Close open files and try again.\n") + error.localizedDescription
                }
            }
        }
    }

    func report() -> DiagnosticReport {
        DiagnosticReport(loginEnabled: loginEnabled, loginRequiresApproval: loginRequiresApproval,
                         installationComplete: setup.complete, dashboardBSDNames: ntfsVolumes.map(\.bsdName), approvedVolumeCount: approvedKeys.count, setup: setup, build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown", appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0", generatedAt: Date(),
                         operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                         architecture: Self.architecture, selectedMacFUSEBackend: MacFUSEBackend.current,
                         loadedMacFUSEVFSVersion: MacFUSEBackend.loadedVFSVersion, writeBackendVerified: backendReady,
                         privilegedHelperInstalled: helperInstalled, engineBundled: engineBundled, backendFailure: backendFailure,
                         mountResults: mountResults, automaticWriteRequested: automaticWrite,
                         automaticMountSuspended: schedule.sleeping, freshDiscoveryRequired: schedule.needsFreshDiscovery,
                         activeAutomaticMount: schedule.active?.request,
                         monitorError: monitorError, components: components, volumes: volumes,
                         writeBlocks: Dictionary(uniqueKeysWithValues: ntfsVolumes.filter { $0.canEject }.map {
                             ($0.id, WritePolicy.blocks(for: $0, preflight: WritePreflight(
                                 automaticEnabled: automaticWrite, verifiedDriver: backendReady || (scopedReady && $0.approvalKey.map(approvedKeys.contains) == true),
                                 authenticatedHelper: helperInstalled, health: .unknown)))
                         }), events: events)
    }

    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacNTFS-diagnostics.json"
        panel.title = text("Tanılama kaydını kaydet", "Save diagnostic report")
        panel.message = text("Rapor disk adlarını, kimliklerini ve bağlantı yollarını içerir.",
                             "The report includes volume names, identifiers and mount paths.")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Self.json(report()).write(to: url, options: .atomic) }
        catch { message = error.localizedDescription }
    }

    private func record(_ event: String) {
        logger.info("\(event, privacy: .public)")
        events.append("\(ISO8601DateFormatter().string(from: Date())) \(event)")
        if events.count > 200 { events.removeFirst(events.count - 200) }
    }

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    private static func inspectComponents() -> [ComponentInfo] {
        let candidates = [
            ("macFUSE", "/Library/Filesystems/macfuse.fs"),
            ("Existing NTFS driver", "/Library/Filesystems/ufsd_NTFS.fs"),
            ("NTFS-3G (Apple Silicon)", "/opt/homebrew/bin/ntfs-3g"),
            ("NTFS-3G (Intel)", "/usr/local/bin/ntfs-3g")
        ]
        return candidates.map { name, path in
            let plistURL = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
            let info = NSDictionary(contentsOf: plistURL)
            return ComponentInfo(name: name, path: path, present: FileManager.default.fileExists(atPath: path),
                                 version: info?["CFBundleShortVersionString"] as? String)
        }
    }
}
