import Foundation

/// Known model shortcuts. Values point at 4-bit mlx-community repos that
/// exist upstream (mirroring the models the official MLX examples ship).
/// Full HuggingFace ids also work everywhere an alias does.
public enum ModelRegistry {
    public static let aliases: [String: String] = [
        "llama3.2:1b": "mlx-community/Llama-3.2-1B-Instruct-4bit",
        "qwen3:0.6b": "mlx-community/Qwen3-0.6B-4bit",
        "qwen3:1.7b": "mlx-community/Qwen3-1.7B-4bit",
        "qwen3:4b": "mlx-community/Qwen3-4B-4bit",
        "qwen3:8b": "mlx-community/Qwen3-8B-4bit",
        "qwen2.5:1.5b": "mlx-community/Qwen2.5-1.5B-Instruct-4bit",
        "smollm:135m": "mlx-community/SmolLM-135M-Instruct-4bit",
    ]

    /// Resolve an alias or pass through a full "mlx-community/..." id.
    public static func resolve(_ idOrAlias: String) -> String {
        aliases[idOrAlias] ?? idOrAlias
    }

    /// Roughly how much unified memory a 4-bit model needs, from the name.
    /// A 4-bit model is ~0.6 bytes/param plus activations; we stay conservative.
    public static func estimatedMemoryGB(_ resolvedID: String) -> Int {
        let lower = resolvedID.lowercased()
        let patterns: [(String, Int)] = [
            ("135m", 1), ("360m", 1), ("0.6b", 1), ("1b", 2), ("1.5b", 3),
            ("1.7b", 3), ("2b", 3), ("3b", 4), ("4b", 5), ("7b", 8), ("8b", 9),
        ]
        for (marker, gb) in patterns where lower.contains(marker) {
            return gb
        }
        return 8 // unknown: assume a mid-size model
    }
}
