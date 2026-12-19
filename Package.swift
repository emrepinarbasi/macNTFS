// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacNTFS",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "MacNTFS", targets: ["MacNTFS"]),
               .executable(name: "MountHelper", targets: ["MountHelper"])],
    targets: [
        .target(name: "MacNTFSCore", path: "Sources/Core"),
        .target(name: "MacNTFSIPC", dependencies: ["MacNTFSCore"], path: "Sources/IPC"),
        .executableTarget(name: "MacNTFS", dependencies: ["MacNTFSCore", "MacNTFSIPC"], path: "Sources/App"),
        .executableTarget(name: "MountHelper", dependencies: ["MacNTFSCore", "MacNTFSIPC"], path: "Sources/Helper"),
        .testTarget(name: "MacNTFSCoreTests", dependencies: ["MacNTFSCore"]),
        .testTarget(name: "MacNTFSIPCTests", dependencies: ["MacNTFSCore", "MacNTFSIPC"])
    ]
)
