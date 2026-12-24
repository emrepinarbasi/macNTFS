import AppKit

@main final class Desktop: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let monitor = DiskMonitor()
    var volumes: [Volume] = []
    var status: NSStatusItem!
    var busy = false
    var pending = false
    var installer: URL?
    var started = false
    let menu = NSMenu()
    static func main() {
        if CommandLine.arguments.contains("--check") {
            guard SetupActions.componentsPresent, Bundle.main.bundleIdentifier == HelperConnection.appIdentifier,
                  let url = MacFUSEInstaller.embeddedImage,
                  (try? MacFUSEInstaller.check(url,size:6_476_618,digest:MacFUSEInstaller.imageDigest)) != nil,
                  (try? MountTable.read()) != nil else { exit(1) }
            print("MacNTFS v1.0.1 Catalina • x86_64 • components OK • driver \(Driver.version ?? "-")")
            if CommandLine.arguments.contains("--check-driver") {
                do { try Driver.check(load:false) } catch { print(error); exit(2) }
            }
            return
        }
        let app = NSApplication.shared
        let delegate = Desktop()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status.button?.image = BrandIcon.status
        status.button?.toolTip = "MacNTFS Catalina"
        menu.delegate = self
        status.menu = menu
        monitor.onChange = { [weak self] disks in self?.volumes = disks }
        monitor.start()
        monitor.refresh()
        if SetupActions.installed && Setup.completed && !Driver.ready && Driver.version != nil {
            run({ try Driver.check(load:true) },then:{
                if Setup.step != .ready { self.wizard() }
            },failure:{ Setup.permissions(driver:true) })
        } else if Setup.step != .ready { DispatchQueue.main.async { self.wizard() } }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !busy && Setup.step != .ready { wizard() }
        else if !busy { status.button?.performClick(nil) }
        return true
    }
    func alert(_ title: String, _ detail: String, _ confirm: String? = nil) -> Bool {
        NSApp.activate(ignoringOtherApps:true)
        let box = NSAlert()
        box.messageText = title
        box.informativeText = detail
        box.addButton(withTitle:confirm ?? "Tamam")
        if confirm != nil { box.addButton(withTitle:"Daha sonra") }
        return box.runModal() == .alertFirstButtonReturn
    }
    func run(_ operation: @escaping () throws -> Void, then: @escaping () -> Void = {},
             failure: @escaping () -> Void = {}) {
        guard !busy else { return }
        busy = true
        status.button?.title = " …"
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try operation() }
            DispatchQueue.main.async {
                self.status.button?.title = ""
                self.busy = false
                self.monitor.refresh()
                switch result {
                case .success: then()
                case .failure(let error):
                    let reason = (error as? Refusal)?.errorDescription ?? "İzin verilmedi veya doğrulama başarısız oldu. Disk meşgulse açık dosyaları kapatın."
                    _ = self.alert("İşlem tamamlanamadı",reason + "\nMenü çubuğundan tekrar deneyebilirsiniz.")
                    failure()
                }
            }
        }
    }
    @objc func wizard() {
        guard !busy, !pending else { return }
        pending = true
        defer { pending = false }
        let step = Setup.step
        let title = "MacNTFS Catalina   •   v1.0.1"
        let action = step.rawValue
        switch step {
        case .unsupported: _ = alert(title,action)
        case .install:
            let exists = FileManager.default.fileExists(atPath:WriteSetup.installedPath)
            guard alert(title,"Intel Mac için kişisel, ticari olmayan sürüm.\n\nUygulama, oturum açma, macFUSE ve yazma hizmeti ayrı ayrı doğrulanır. Yazılacak diski daha sonra siz seçersiniz.",exists ? "Kurulu kopyayı aç" : action) else { return }
            run({
                guard SetupActions.componentsPresent, HelperConnection.ownTeam() != nil else { throw MountFailure.verificationFailed }
                if !exists { try SetupActions.installApplication() }
                try SetupActions.verifyDestination()
                try command("/usr/bin/open",["-n",WriteSetup.installedPath])
            },then:{ NSApp.terminate(nil) })
        case .login:
            guard alert(title,"Her oturum açtığınızda MacNTFS menü çubuğuna eklensin. Kurulumdan sonra bu tercihi değiştirebilirsiniz.",action) else { return }
            run({ try Setup.setLogin(true) },then:wizard,failure:{ Setup.permissions(driver:false) })
        case .driver:
            guard alert(title,"Paketle gelen macFUSE 4.10.2’yi macOS Kurucu ile yükleyin. İstenirse Benjamin Fleischer’ın sistem yazılımına izin verin. Ardından menü çubuğundan kuruluma devam edin.",action) else { return }
            run({ self.installer = try MacFUSEInstaller.prepare() },then:{
                guard let url = self.installer, NSWorkspace.shared.open(url) else {
                    _ = self.alert(title,"macFUSE kurucusu açılamadı.")
                    return
                }
                Setup.permissions(driver:true)
            })
        case .verify:
            guard alert(title,"Sürücü imzası denetlendikten sonra macFUSE sistem uzantısı yüklenecek. macOS izin veya yeniden başlatma isteyebilir.",action) else { return }
            run({ try Driver.check(load:true) },then:wizard,failure:{ Setup.permissions(driver:true) })
        case .boot:
            guard alert(title,"Bir kez yönetici onayı verin. Her açılışta sistem görevi onaylı macFUSE sürücüsünü normal kullanıcı yetkileriyle yükler ve kapanır. Disk izinleri değişmez.",action) else { return }
            run({
                try SetupActions.verifyDestination()
                try Driver.check(load:false)
                try FUSEStartup.register()
            },then:wizard,failure:{ Setup.permissions(driver:false) })
        case .daemon:
            guard alert(title,"Yönetici onayıyla kurulan hizmet her açılışta çalışır. Yalnızca seçtiğiniz harici NTFS bölümünün kimliğini ve sağlığını doğruladıktan sonra yazmayı açabilir.",action) else { return }
            run({
                try Driver.check(load:false)
                try Setup.register()
            },then:wizard,failure:{ Setup.permissions(driver:false) })
        case .finish:
            run({ try Setup.finish() },then:{
                _ = self.alert(title,"Kurulum tamamlandı. Otomatik yazma kapalı. Harici diskinizi menü çubuğundan seçebilirsiniz.")
            })
        case .ready: _ = alert(title,"Kurulum tamamlandı.")
        }
    }
    func item(_ title: String, _ action: Selector? = nil, _ disk: Volume? = nil) {
        let choice = NSMenuItem(title:title,action:action,keyEquivalent:"")
        choice.target = self
        choice.representedObject = disk
        menu.addItem(choice)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if busy { item("İşlem sürüyor…"); return }
        monitor.refresh()
        let disks = volumes.filter { $0.visibleInDashboard }
        let count = disks.filter { $0.mountPath != nil }.count
        item("MacNTFS Catalina   v1.0.1   •   \(count) NTFS bağlı")
        menu.addItem(.separator())
        if Setup.step != .ready {
            item("Kuruluma devam et…",#selector(wizard))
        } else {
            if disks.isEmpty { item("NTFS disk bulunamadı") }
            for d in disks {
                let access: String
                switch d.access {
                case .readOnly: access = "Salt okunur"
                case .readWrite: access = "Yazılabilir"
                case .unmounted: access = "Bağlı değil"
                case .unknown: access = "Kontrol ediliyor"
                }
                item("\(String(d.name.prefix(50)))   •   \(access)   •   \(d.bsdName)")
                if d.mountPath != nil { item("Finder’da Aç",#selector(show(_:)),d) }
                if let action = d.partitionAction {
                    item(action == .connect ? "Diski Bağla" : "Diski Çıkar",#selector(control(_:)),d)
                }
                if DriveApproval.selectable(d,among:volumes), let key = d.approvalKey, !DriveApproval.granted(key) {
                    item("Bu bölümde otomatik yazmayı aç…",#selector(selectDisk(_:)),d)
                } else if let key = d.approvalKey, DriveApproval.granted(key) { item("Otomatik yazma seçili") }
                menu.addItem(.separator())
            }
            item(Setup.loginOn ? "Oturum açılışında çalışmayı kapat" : "Oturum açılışında çalıştır",#selector(toggleLogin))
        }
        if SetupActions.installed && Setup.savedApproval != nil { item("Otomatik yazmayı kapat…",#selector(revoke)) }
        menu.addItem(.separator())
        item("MacNTFS’ten Çık",#selector(quit))
    }
    @objc func toggleLogin() {
        let enable = !Setup.loginOn
        run({ try Setup.setLogin(enable) },failure:{ Setup.permissions(driver:false) })
    }
    @objc func show(_ sender: NSMenuItem) {
        guard let d = sender.representedObject as? Volume, let path = d.mountPath, volumes.contains(d),
              let m = try? MountTable.mounted(at:path), m.source == "/dev/" + d.bsdName else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath:path,isDirectory:true))
    }
    @objc func control(_ sender: NSMenuItem) {
        guard let d = sender.representedObject as? Volume, volumes.contains(d) else { return }
        run({ try PartitionControl.perform(d) })
    }
    @objc func selectDisk(_ sender: NSMenuItem) {
        guard let d = sender.representedObject as? Volume, let key = d.approvalKey,
              alert("Otomatik yazmayı açmak istiyor musunuz?",
              "\(d.name) • \(d.bsdName)\nÖnce güncel bir yedek alın. Bu sürüm gerçek Catalina donanımında doğrulanmadı. Önceki seçim değişir. Disk çıkarılıp yeniden bağlanır. Sağlık kontrolü başarısız olursa yazma açılmaz.",
              "Bu bölümü seç") else { return }
        monitor.refresh()
        guard volumes.contains(d), DriveApproval.selectable(d,among:volumes) else { return }
        run({
            try verifyInstall()
            try Driver.check(load:false)
            try SetupActions.setApproval(key:key,enabled:true)
        })
    }
    @objc func revoke() {
        guard let key = Setup.savedApproval,
              alert("Otomatik yazma kapatılsın mı?","Açık dosyaları kapatın. Hizmet bölümü güvenle ayırmayı deneyecek.","Kapat") else { return }
        run({ try SetupActions.setApproval(key:key,enabled:false) })
    }
    @objc func quit() { NSApp.terminate(nil) }
}
