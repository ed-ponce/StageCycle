// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [
    .library(name: "StageCycleCore", targets: ["StageCycleCore"])
]

var targets: [Target] = [
    .target(name: "StageCycleCore", path: "Sources/StageCycleCore"),
    .testTarget(
        name: "StageCycleCoreTests",
        dependencies: ["StageCycleCore"],
        path: "Tests/StageCycleCoreTests"
    )
]

#if os(macOS)
products.append(.executable(name: "StageCycle", targets: ["StageCycle"]))
targets.append(
    .executableTarget(
        name: "StageCycle",
        dependencies: ["StageCycleCore"],
        path: "Sources/StageCycle"
    )
)
#endif

let package = Package(
    name: "StageCycle",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
