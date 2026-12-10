// swift-tools-version: 5.9
// SwiftInfer - embeddable MLX inference for Apple Silicon.
//
// MLX dependencies are declared only on macOS hosts (manifest-level
// #if): on Linux the package still builds so the HTTP surface, mock
// engine and CLI are CI-testable in containers. MLX-specific code is
// guarded by canImport and reports "unsupported platform" explicitly.
// MLX stack is version-locked (see docs/ARCHITECTURE.md).

import PackageDescription

#if os(macOS)
let platformDependencies: [Package.Dependency] = [
    // Apple's MLX Swift examples stack (LLM loading, chat templates, generation).
    // Version-locked on purpose: MLX APIs move fast (LLMRegistry moved in 2.29.x).
    .package(
        url: "https://github.com/ml-explore/mlx-swift-examples.git",
        exact: "2.25.9"
    ),
    // Product "Hub" (HubApi etc.) comes from swift-transformers at this
    // version of the MLX examples stack.
    .package(
        url: "https://github.com/huggingface/swift-transformers.git",
        .upToNextMinor(from: "1.0.0")
    ),
]
let swiftInferDependencies: [Target.Dependency] = [
    .product(name: "MLXLLM", package: "mlx-swift-examples"),
    .product(name: "MLXLMCommon", package: "mlx-swift-examples"),
    .product(name: "Hub", package: "swift-transformers"),
]
#else
let platformDependencies: [Package.Dependency] = []
let swiftInferDependencies: [Target.Dependency] = []
#endif

let package = Package(
    name: "swiftinfer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        // The SDK: embed in-process MLX inference in any Swift app.
        .library(
            name: "SwiftInfer",
            targets: ["SwiftInfer"]
        ),
        // The server: one binary, OpenAI-compatible endpoint.
        // (Target dir is swiftinfer-cli: on case-insensitive filesystems it
        // cannot share a name with the SwiftInfer library target.)
        .executable(
            name: "swiftinfer",
            targets: ["swiftinfer-cli"]
        ),
    ],
    dependencies: platformDependencies,
    targets: [
        .target(
            name: "SwiftInfer",
            dependencies: swiftInferDependencies
        ),
        .target(
            name: "SwiftInferHTTP",
            dependencies: [
                "SwiftInfer"
            ]
        ),
        .executableTarget(
            name: "swiftinfer-cli",
            path: "Sources/swiftinfer-cli",
            dependencies: [
                "SwiftInfer",
                "SwiftInferHTTP",
            ]
        ),
        .testTarget(
            name: "SwiftInferTests",
            dependencies: [
                "SwiftInfer"
            ]
        ),
        .testTarget(
            name: "SwiftInferHTTPTests",
            dependencies: [
                "SwiftInfer",
                "SwiftInferHTTP",
            ]
        ),
    ]
)
