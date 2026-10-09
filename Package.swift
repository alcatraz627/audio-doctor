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
    targets: [
        .executableTarget(
            name: "audio-doctor",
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
