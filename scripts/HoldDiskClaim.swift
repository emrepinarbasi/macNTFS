// Diagnostic claim holder. Never mounts, unmounts, opens or writes a device.
import Foundation
import DiskArbitration
import Darwin

private var target: DADisk!
private var session: DASession!
private var claimed = false
private let explicitRelease = CommandLine.arguments.last == "--explicit-release"

private func deny(_ reason: String) -> Unmanaged<DADissenter> {
    Unmanaged.passRetained(DADissenterCreate(nil, DAReturn(kDAReturnBusy), reason as CFString))
}

guard (CommandLine.arguments.count == 3 || (CommandLine.arguments.count == 4 && explicitRelease)), geteuid() == 0,
      CommandLine.arguments[1].range(of: "^disk[0-9]+s[0-9]+$", options: .regularExpression) != nil,
      let created = DASessionCreate(nil),
      let disk = DADiskCreateFromBSDName(nil, created, CommandLine.arguments[1]),
      let description = DADiskCopyDescription(disk) as? [String: Any],
      let uuid = description[kDADiskDescriptionVolumeUUIDKey as String],
      CFGetTypeID(uuid as CFTypeRef) == CFUUIDGetTypeID(),
      (CFUUIDCreateString(nil, unsafeBitCast(uuid as CFTypeRef, to: CFUUID.self)) as String)
        == CommandLine.arguments[2],
      description[kDADiskDescriptionVolumePathKey as String] == nil,
      description[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false,
      description[kDADiskDescriptionDeviceProtocolKey as String] as? String == "USB"
else { fputs("Refusing disk claim: identity or initial state differs.\n", stderr); exit(1) }
session = created; target = disk
DASessionScheduleWithRunLoop(created, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
DARegisterDiskMountApprovalCallback(created, nil, { candidate, _ in
    guard let target, CFEqual(candidate, target) else { return nil }
    return deny("MacNTFS test owns this partition")
}, nil)
DADiskClaim(disk, 0, { _, _ in deny("MacNTFS test is active") }, nil, { _, dissenter, _ in
    guard dissenter == nil else { fputs("Disk claim was denied.\n", stderr); exit(1) }
    claimed = true
    print("READY"); fflush(stdout)
}, nil)
// Write tests require explicit release. If the parent dies, retain the claim
// rather than allowing another driver to mount a potentially active volume.
DispatchQueue.global().async {
    var byte: UInt8 = 0
    var request = Data()
    while read(STDIN_FILENO, &byte, 1) > 0 {
        request.append(byte)
        if request == Data("RELEASE\n".utf8) { break }
        if request.count > 32 { break }
    }
    if explicitRelease && request != Data("RELEASE\n".utf8) {
        fputs("Parent exited without safe release; disk claim retained. Inspect mounts before stopping this holder.\n", stderr)
        return
    }
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
        if claimed { DADiskUnclaim(target) }
        exit(0)
    }
    CFRunLoopWakeUp(CFRunLoopGetMain())
}
CFRunLoopRun()
