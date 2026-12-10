import Foundation

/// Memory protection, per the PRD: refuse before load with a helpful
/// suggestion instead of crashing inside Metal.
public enum MemoryGuard {
    /// Unified memory of this Mac.
    public static var physicalMemoryGB: Int {
        Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024))
    }

    /// Throws `insufficientMemory` when the model cannot possibly fit.
    /// Rule of thumb: a 4-bit model needs roughly 1.3x its weights in
    /// memory (activations + KV cache). We require 2x the estimate to be safe.
    public static func assertCanLoad(modelID: String) throws {
        let needed = ModelRegistry.estimatedMemoryGB(modelID)
        let have = physicalMemoryGB
        if have < needed * 2 {
            throw SwiftInferError.insufficientMemory(
                neededGB: needed, haveGB: have,
                suggestion: smallerModelSuggestion(for: needed)
            )
        }
    }

    static func smallerModelSuggestion(for neededGB: Int) -> String {
        if neededGB > 8 {
            return "Try a smaller quant: `swiftinfer pull qwen3:4b` (~5 GB) or `qwen3:1.7b` (~3 GB)."
        } else if neededGB > 4 {
            return "Try `swiftinfer pull qwen3:1.7b` (~3 GB) or `qwen3:0.6b` (~1 GB)."
        } else {
            return "Try `swiftinfer pull smollm:135m` (~0.5 GB)."
        }
    }
}
