// swift-tools-version: 5.10
import PackageDescription

// No external dependencies on purpose: a selection panel should be a few
// thousand lines of first-party code, not a dependency tree.
let package = Package(
    name: "Glint",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Glint",
            path: "Sources/Glint"
        )
    ]
)
