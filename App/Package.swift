// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Internos",
    platforms: [.macOS(.v27)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0")
    ],
    targets: [
        // llama.cpp v1.1.1 (build b12977), the runtime for the optional S1-mini
        // cleanup model. Pinned by build tag and checksum: bump both together,
        // then rerun LiveS1MiniCleanupTests (the C API moves between releases).
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b12977/llama-b12977-xcframework.zip",
            checksum: "d67f2446d7ba353cd7145f4fc5ff36f1b92698334ee1fefed81de4bacfbad322"
        ),
        .executableTarget(
            name: "Internos",
            dependencies: [.product(name: "Sparkle", package: "Sparkle"), "llama"],
            path: "Sources",
            // Sparkle.framework and llama.framework are embedded in Contents/Frameworks
            // by make-app.sh; the binary needs the matching rpath to find them inside
            // the bundle.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "InternosTests", dependencies: ["Internos"], path: "Tests")
    ]
)
