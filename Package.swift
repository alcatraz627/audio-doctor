// swift-tools-version: 5.9
import PackageDescription

// audio-doctor: a macOS menu-bar app that keeps audio routed to the devices
// you prefer, in the order you prefer, and shows what is actually happening.
//
// Same shape as sys-monitor: SPM builds a bare executable and build.sh wraps it
// into a .app (Info.plist carries LSUIElement and the Bluetooth usage string).
// No XCTest target because XCTest needs full Xcode; `audio-doctor --self-test`
// runs the policy assertions instead and exits 0 or 1.
let package = Package(
    name: "audio-doctor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "audio-doctor", targets: ["audio-doctor"]),
    ],
    dependencies: [
        // The shared app menu, Dock presence and translucent backdrop.
        .package(path: "../claude-mac-kit"),
    ],
    targets: [
        .executableTarget(
            name: "audio-doctor",
            dependencies: [.product(name: "ClaudeMacKit", package: "claude-mac-kit")],
            path: "Sources/audio-doctor",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
