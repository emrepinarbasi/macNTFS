import Foundation
import AppKit
#if canImport(MacNTFSCore)
import MacNTFSCore
import MacNTFSIPC
#endif

enum SetupActions {
    static var installStamp: String? {
        var state = stat()
        guard lstat(WriteSetup.installedPath, &state) == 0 else { return nil }
        return "\(state.st_ino)-\(state.st_birthtimespec.tv_sec)-\(state.st_birthtimespec.tv_nsec)"
    }
    static var componentsPresent: Bool {
        let fm = FileManager.default
        guard MacFUSEInstaller.embeddedImage != nil else { return false }
        let root = Bundle.main.bundleURL.appendingPathComponent("Contents")
        return ["Resources/Engine/ntfs-3g", "Resources/Engine/macntfs-health",
                "Library/HelperTools/org.macntfs.MountHelper"].allSatisfy {
            fm.isExecutableFile(atPath:root.appendingPathComponent($0).path)
        } && ["Resources/Components/macFUSE-License.rtf", "Resources/Engine/validation.json",
              "Library/LaunchDaemons/org.macntfs.MountHelper.plist"].allSatisfy {
            fm.isReadableFile(atPath:root.appendingPathComponent($0).path)
        }
    }
    static func verifyDestination() throws {
        let url = URL(fileURLWithPath:WriteSetup.installedPath)
        guard protectedPath(url), let team = HelperConnection.ownTeam() else { throw MountFailure.unsafeDevice }
        let req = HelperConnection.requirement(identifier:HelperConnection.appIdentifier,team:team)
        let result = try ProcessRunner.run(URL(fileURLWithPath:"/usr/bin/codesign"),
            ["--verify","--deep","--strict","--all-architectures","-R="+req,url.path])
        guard result.status == 0 else { throw MountFailure.verificationFailed }
    }

    static var installed: Bool {
        let url = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard url.path == WriteSetup.installedPath else { return false }
        return protectedPath(url)
    }

    static func protectedPath(_ file: URL) -> Bool {
        var url = file.standardizedFileURL
        while url.path != "/" {
            var info = stat()
            guard lstat(url.path,&info) == 0, info.st_uid == 0,
                  info.st_mode & S_IFMT != S_IFLNK, info.st_mode & 0o022 == 0 else { return false }
            url.deleteLastPathComponent()
        }
        return true
    }

    static func loadVFS() throws {
        let executable = URL(fileURLWithPath: "/Library/Filesystems/macfuse.fs/Contents/Resources/macfuse.app/Contents/MacOS/macfuse")
        guard MacFUSEBackend.current == .vfs, protectedPath(executable),
              MacFUSEBackend.loadedVFSVersion == nil else { throw MountFailure.backendUnavailable }
        func run(_ path: String, _ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw MountFailure.backendUnavailable }
        }
        try run("/usr/bin/codesign", ["--verify","--strict","--all-architectures",
            "-R=anchor apple generic and certificate leaf[subject.OU] = \"3T5GSNBU6W\" and identifier \"io.macfuse.app\"",executable.path])
        try run(executable.path, ["kernel-extension","--output","json","load"])
    }

    /// One explicit admin approval per partition and user. The helper recomputes
    /// the fixed filename itself. It never consumes a user-supplied path or script.
    static func setApproval(key: String, enabled: Bool) throws {
        guard installed, HelperConnection.ownTeam() != nil, DriveApproval.validKey(key) else {
            throw MountFailure.unsafeDevice
        }
        let command = #"""
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        umask 022
        base='/Library/Application Support/MacNTFS'
        dir="$base/DriveApprovals"
        test -d "$base" && test ! -L "$base" && test "$(stat -f %u "$base")" = 0 || exit 10
        test "$#" = 3 && test "$(/usr/bin/printf '%s' "$1" | wc -c | tr -d ' ')" = 64 || exit 11
        case "$1" in ''|*[!0-9a-f]*) exit 12;; esac
        if test ! -e "$dir"; then mkdir -m 0755 "$dir"; fi
        test -d "$dir" && test ! -L "$dir" && test "$(stat -f '%u:%Lp' "$dir")" = 0:755 || exit 13
        case "$3" in ''|*[!0-9]*) exit 14;; esac
        test "$3" -ge 501
        file="$dir/user-$3"
        test ! -L "$file" && test ! -d "$file" || exit 15
        if test "$2" = allow; then
            tmp=$(mktemp "$dir/.select.XXXXXXXX")
            trap 'rm -f "$tmp"' EXIT
            printf '%s' "$1" > "$tmp"
            chmod 0644 "$tmp"
            mv -f "$tmp" "$file"
        elif test "$2" = revoke; then
            test -f "$file" && test "$(cat "$file")" = "$1" || exit 16
            rm "$file"
        else exit 16
        fi
        """#
        let script = """
        on run args
            set cmd to "/bin/sh -c " & quoted form of (item 1 of args) & " MacNTFS " & quoted form of (item 2 of args) & " " & quoted form of (item 3 of args) & " " & quoted form of (item 4 of args)
            do shell script cmd with administrator privileges with prompt (item 5 of args)
        end run
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e",script,command,key,enabled ? "allow" : "revoke",String(geteuid()),
                          enabled ? "MacNTFS • Enable automatic NTFS writing for this partition" :
                                    "MacNTFS • Revoke automatic NTFS writing for this partition"]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, DriveApproval.granted(key) == enabled else { throw MountFailure.systemError }
    }

    /// First install only. Never replace existing bundles, daemons or user files.
    /// Source and team are passed as data, never interpolated in AppleScript.
    static func installApplication() throws {
        guard let team = HelperConnection.ownTeam(), !installed,
              !FileManager.default.fileExists(atPath: WriteSetup.installedPath),
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              version.range(of: #"^[0-9]{1,9}$"#, options:.regularExpression) != nil else {
            throw MountFailure.backendUnavailable
        }
        let requirement = HelperConnection.requirement(identifier: HelperConnection.appIdentifier, team: team)
        let command = #"""
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        umask 022
        parent='/Library/Application Support'
        dest="$parent/MacNTFS"
        test ! -e "$dest" && test ! -L "$dest" || exit 11
        test ! -L "$parent" && test "$(stat -f %u "$parent")" = 0 || exit 12
        tmp=$(mktemp -d "$parent/.MacNTFS.XXXXXXXX")
        trap 'rm -rf "$tmp"' EXIT
        app="$tmp/MacNTFS.app"
        ditto --noacl "$1" "$app"
        test -d "$app" && test ! -L "$app" || exit 13
        test -z "$(find "$app" ! -type f ! -type d -print)" || exit 14
        chown -R root:wheel "$app"
        chmod -R u-s,g-s,go-w "$app"
        codesign --verify --deep --strict --all-architectures "-R=$2" "$app"
        test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" = "$3"
        mkdir -m 0755 "$dest"
        mv "$app" "$dest/MacNTFS.app"
        if test ! -e /Applications/MacNTFS.app && test ! -L /Applications/MacNTFS.app; then
            ln -s "$dest/MacNTFS.app" /Applications/MacNTFS.app
        fi
        """#
        let script = """
        on run args
            set cmd to "/bin/sh -c " & quoted form of (item 1 of args) & " MacNTFS " & quoted form of (item 2 of args) & " " & quoted form of (item 3 of args) & " " & quoted form of (item 4 of args)
            do shell script cmd with administrator privileges with prompt "MacNTFS • /Library/Application Support/MacNTFS"
        end run
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e",script,command,Bundle.main.bundleURL.path,requirement,version]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MountFailure.systemError }
    }
}

#if arch(x86_64)
import Foundation
import Darwin

/// A single, unprivileged load request at system boot. No device paths,
/// mounts, credentials, persistent process, or changes to OS driver policy.
enum FUSEStartup {
    static let label = "org.macntfs.FUSEStartup"
    static let destination = "/Library/LaunchDaemons/" + label + ".plist"
    static let boot = #"""
    set -eu
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    test "$(/usr/bin/id -u)" -ge 501 || exit 77
    test "$(/usr/bin/uname -m)" = x86_64 || exit 0
    test "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || true)" != 1 || exit 0
    os=$(/usr/bin/sw_vers -productVersion)
    case "$os" in 10.15|10.15.*|11.*|12.*|13.*|14.*|15.*) ;; *) exit 0;; esac
    fs=/Library/Filesystems/macfuse.fs
    test -d "$fs" || exit 0
    version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$fs/Contents/Info.plist")
    loaded() { /usr/sbin/sysctl -n vfs.generic.macfuse.version.number 2>/dev/null || true; }
    current=$(loaded)
    test "$current" != "$version" || exit 0
    test -z "$current" || exit 78
    verify() {
        /usr/bin/codesign --verify --strict --all-architectures \
          "-R=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and identifier \"$2\" and certificate leaf[subject.OU] = \"$3\"" "$1"
    }
    standard='/Library/Application Support/MacNTFS/MacNTFS.app'
    legacy='/Library/Application Support/MacNTFS-Catalina/MacNTFS.app'
    if test "$version" = 5.5.0 && test -d "$standard" && test "$(printf %s "$os" | /usr/bin/cut -d. -f1)" = 15; then
        verify "$standard" org.macntfs.MacNTFS 8L6466N7PQ
    elif test -d "$legacy"; then
        verify "$legacy" org.macntfs.MacNTFS.Catalina 8L6466N7PQ
    else
        exit 0
    fi
    verify "$fs" io.macfuse.filesystems.fs.macfuse 3T5GSNBU6W
    case "$version" in
        5.5.0)
            cli="$fs/Contents/Resources/macfuse.app/Contents/MacOS/macfuse"
            verify "$cli" io.macfuse.app 3T5GSNBU6W
            verify /Library/PrivilegedHelperTools/io.macfuse.app.launchservice.daemon io.macfuse.app.launchservice.daemon 3T5GSNBU6W
            "$cli" kernel-extension --output json load ;;
        4.10.2)
            cli="$fs/Contents/Resources/load_macfuse"
            verify "$cli" load_macfuse 3T5GSNBU6W
            "$cli" ;;
        *) exit 78 ;;
    esac
    for n in 1 2 3 4 5; do
        test "$(loaded)" != "$version" || exit 0
        /bin/sleep 1
    done
    exit 69
    """#
    static func job(user: String) -> [String:Any] {
        ["Label":label, "ProgramArguments":["/bin/sh","-c",boot],
         "RunAtLoad":true, "UserName":user, "GroupName":"staff",
         "AssociatedBundleIdentifiers":["org.macntfs.MacNTFS","org.macntfs.MacNTFS.Catalina"]]
    }
    static func matches(_ data: Data) -> Bool {
        guard let item = try? PropertyListSerialization.propertyList(from:data,format:nil) as? NSDictionary,
              let user = item["UserName"] as? String, let account = getpwnam(user),
              account.pointee.pw_uid >= 501, account.pointee.pw_uid < 0x7fffffff else { return false }
        return item.isEqual(to:job(user:user))
    }
    static var registered: Bool {
        var s = stat()
        guard lstat(destination,&s) == 0, s.st_mode & S_IFMT == S_IFREG,
              s.st_uid == 0, s.st_gid == 0, s.st_nlink == 1, s.st_mode & 0o022 == 0,
              s.st_size < 32768, let bytes = try? Data(contentsOf:URL(fileURLWithPath:destination)),
              matches(bytes) else { return false }
        let check = Process()
        check.executableURL = URL(fileURLWithPath:"/bin/launchctl")
        check.arguments = ["print","system/" + label]
        check.standardOutput = FileHandle.nullDevice
        check.standardError = FileHandle.nullDevice
        do { try check.run(); check.waitUntilExit() } catch { return false }
        return check.terminationStatus == 0
    }

    static let installCommand = #"""
    set -eu
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    umask 022
    folder=/Library/LaunchDaemons
    target="$folder/org.macntfs.FUSEStartup.plist"
    test ! -L "$folder" && test "$(stat -f '%u:%Lp' "$folder")" = 0:755 || exit 10
    test ! -L "$target" && test ! -e "$target" || exit 11
    temp=$(mktemp "$folder/.macntfs-boot.XXXXXXXX")
    trap 'rm -f "$temp"' EXIT
    printf '%s' "$1" | /usr/bin/base64 -D > "$temp"
    /usr/bin/plutil -lint "$temp" >/dev/null
    chown root:wheel "$temp"
    chmod 0644 "$temp"
    ln "$temp" "$target"
    if ! /bin/launchctl bootstrap system "$target"; then
        if [ "$target" -ef "$temp" ]; then rm "$target"; fi
        exit 12
    fi
    """#
    static func register() throws {
        guard getuid() == geteuid(), getuid() >= 501, let user = getpwuid(getuid()) else { throw CocoaError(.fileWriteNoPermission) }
        if registered { return }
        let data = try PropertyListSerialization.data(fromPropertyList:job(user:String(cString:user.pointee.pw_name)),format:.xml,options:0)
        guard matches(data) else { throw CocoaError(.fileReadCorruptFile) }
        let authorization = #"""
        on run args
            set cmd to "/bin/sh -c " & quoted form of (item 1 of args) & " MacNTFS " & quoted form of (item 2 of args)
            do shell script cmd with administrator privileges with prompt "MacNTFS • Onaylı macFUSE sürücüsünü her açılışta hazırlayan tek seferlik sistem görevini kurun."
        end run
        """#
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
        p.arguments = ["-e",authorization,installCommand,data.base64EncodedString()]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0, registered else { throw CocoaError(.fileWriteNoPermission) }
    }
}

#else
// FSKit uses the system extension state. No VFS boot job on Apple Silicon.
enum FUSEStartup {
    static var registered: Bool { false }
    static func register() throws { throw MountFailure.backendUnavailable }
}
#endif
