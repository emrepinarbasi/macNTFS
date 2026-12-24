import AppKit

enum Setup {
    static let label = "org.macntfs.Catalina.login"
    static let domain = "gui/" + String(getuid())
    static let login = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/" + label + ".plist")
    static let loginConfig: [String:Any] = [
        "Label":label, "RunAtLoad":true, "LimitLoadToSessionType":"Aqua",
        "ProgramArguments":["/usr/bin/open","-g",WriteSetup.installedPath]
    ]
    static var loginValid: Bool {
        guard let data = try? Data(contentsOf:login),
              let config = try? PropertyListSerialization.propertyList(from:data,format:nil) as? NSDictionary
        else { return false }
        return config.isEqual(to:loginConfig)
    }
    static func job(_ name: String) -> String? {
        guard let bytes = try? command("/bin/launchctl",["print",name]) else { return nil }
        return String(data:bytes,encoding:.utf8)
    }
    static var loginOn: Bool {
        guard loginValid, let status = job(domain + "/" + label) else { return false }
        return status.contains(login.path) && status.contains(WriteSetup.installedPath)
    }
    static func setLogin(_ enabled: Bool) throws {
        try SetupActions.verifyDestination()
        let jobName = domain + "/" + label
        let fm = FileManager.default
        if fm.fileExists(atPath:login.path) && !loginValid { throw Refusal("Başlangıç kaydı başka bir uygulamaya ait.") }
        if !enabled {
            guard loginValid else { return }
            if job(jobName) != nil { try command("/bin/launchctl",["bootout",jobName]) }
            try fm.removeItem(at:login)
            return
        }
        try fm.createDirectory(at:login.deletingLastPathComponent(),withIntermediateDirectories:true)
        if !loginValid {
            let data = try PropertyListSerialization.data(fromPropertyList:loginConfig,format:.xml,options:0)
            try data.write(to:login,options:.withoutOverwriting)
        }
        if job(jobName) == nil { try command("/bin/launchctl",["bootstrap",domain,login.path]) }
        try require(loginOn,"Oturum açma iznini kontrol edin.")
    }

    static var running: Bool {
        guard let text = job("system/" + HelperConnection.serviceName) else { return false }
        return text.contains("state = running") && text.contains(service)
    }
    static func register() throws {
        try SetupActions.verifyDestination()
        try protected(daemonSource)
        let script = #"""
        on run args
            set cmd to "/bin/sh -c " & quoted form of (item 1 of args)
            do shell script cmd with administrator privileges with prompt "MacNTFS Catalina • Seçtiğiniz NTFS bölümü için yazma hizmetini kurun"
        end run
        """#
        let shell = #"""
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        src='/Library/Application Support/MacNTFS-Catalina/MacNTFS.app/Contents/Library/LaunchDaemons/org.macntfs.Catalina.MountHelper.plist'
        dir=/Library/LaunchDaemons
        dst="$dir/org.macntfs.Catalina.MountHelper.plist"
        test ! -L "$dir" && test "$(stat -f %u "$dir")" = 0 && test ! -L "$dst" || exit 10
        if test -e "$dst"; then
            test -f "$dst" && cmp -s "$src" "$dst" || exit 11
        else
            /usr/bin/install -o root -g wheel -m 644 "$src" "$dst"
        fi
        launchctl bootstrap system "$dst"
        """#
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
        p.arguments = ["-e",script,shell]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Refusal("Yazma hizmeti için sistem onayı gerekiyor.") }
        for _ in 0..<10 where !running { usleep(300000) }
        try verifyInstall()
        try require(running,"Yazma hizmeti çalışmıyor.")
    }
    static var savedApproval: String? {
        let url = URL(fileURLWithPath:DriveApproval.directory + "/user-" + String(geteuid()))
        guard let key = try? String(contentsOf:url,encoding:.utf8), DriveApproval.granted(key) else { return nil }
        return key
    }
    enum Step: String {
        case unsupported = "Bu paket macOS 10.15–15 yüklü Intel Mac’ler içindir."
        case install = "Bu Mac’e Kur"
        case login = "Oturum açıldığında çalıştır"
        case driver = "macFUSE 4.10.2 kurucusunu aç"
        case verify = "macFUSE’u doğrula ve etkinleştir"
        case boot = "Başlangıç görevini kur"
        case daemon = "Yazma hizmetini kur ve doğrula"
        case finish = "Kurulumu tamamla"
        case ready = "Hazır"
    }
    static func next(supported: Bool, installed: Bool, consent: Bool, driver: Bool,
                     loaded: Bool, helper: Bool, completed: Bool, boot: Bool = false) -> Step {
        if !supported { return .unsupported }
        if !installed { return .install }
        if !consent { return .login }
        if !driver { return .driver }
        if !loaded { return .verify }
        if !boot { return .boot }
        if !helper { return .daemon }
        return completed ? .ready : .finish
    }
    static var completed: Bool { UserDefaults.standard.bool(forKey:"SetupComplete") }
    static var step: Step {
        guard MacFUSEBackend.current != nil else { return .unsupported }
        guard SetupActions.installed else { return .install }
        return next(supported:true,installed:true,consent:completed || loginOn,
                    driver:FileManager.default.fileExists(atPath:Driver.folder),
                    loaded:Driver.ready,helper:running,completed:completed,boot:FUSEStartup.registered)
    }
    static func finish() throws {
        guard SetupActions.installed, SetupActions.componentsPresent, loginOn, FUSEStartup.registered, running else { throw MountFailure.verificationFailed }
        try verifyInstall()
        try Driver.check(load:false)
        UserDefaults.standard.set(true,forKey:"SetupComplete")
    }
    static func permissions(driver: Bool) {
        let modern = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 13
        let pane = driver ? (modern ? "com.apple.settings.PrivacySecurity.extension" : "com.apple.preference.security?General")
            : (modern ? "com.apple.LoginItems-Settings.extension" : "com.apple.preferences.users?LoginItems")
        if let url = URL(string:"x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
}
