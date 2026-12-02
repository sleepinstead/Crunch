// swift-tools-version:5.9
// The native Crunch app: AppKit and SwiftUI around the canvas, with the library server and update
// checks from the Rust core (../ffi, built as target/release/libcrunch_ffi.a).
// Build the whole app with ../scripts/build-native.sh.
import PackageDescription

let package = Package(
    name: "Crunch",
    platforms: [.macOS(.v13)],
    targets: [
        .systemLibrary(name: "CCrunch", path: "Sources/CCrunch"),
        .executableTarget(
            name: "Crunch",
            dependencies: ["CCrunch"],
            linkerSettings: [
                .unsafeFlags(["-L", "../target/release"]),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("CoreFoundation"),
                .linkedLibrary("iconv"),
            ]
        ),
    ]
)
