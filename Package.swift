// swift-tools-version: 5.9
// SwiftInfer - embeddable MLX inference for Apple Silicon.
// MLX stack is version-locked (see docs/ARCHITECTURE.md - upstream tracking).

import PackageDescription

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
        .executable(
            name: "swiftinfer",
            targets: ["swiftinfer"]
        ),
    ],
    dependencies: [
        // Apple's MLX Swift examples stack (LLM loading, chat templates, generation).
        // Version-locked on purpose: MLX APIs move fast. CI tracks upstream separately.
        .package(
            url: "https://github.com/ml-explore/mlx-swift-examples.git",
            exact: "2.25.9"
        ),
        // Product "Hub" (HubApi etc.) comes from swift-transformers at this
        // version of the MLX examples stack; declared directly because
        // SwiftInfer imports it.
        .package(
            url: "https://github.com/huggingface/swift-transformers.git",
            .upToNextMinor(from: "1.0.0")
        ),
    ],
    targets: [
        .target(
            name: "SwiftInfer",
            dependencies: [
                .product(name: "MLXLLM", package: "mlx-swift-examples"),
                .product(name: "MLXLMCommon", package: "mlx-swift-examples"),
                .product(name: "Hub", package: "swift-transformers"),
            ]
        ),
        .target(
            name: "SwiftInferHTTP",
            dependencies: [
                "SwiftInfer"
            ]
        ),
        .executableTarget(
            name: "swiftinfer",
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
