import Foundation
#if canImport(MLXLMCommon)
import Hub
import MLXLMCommon
#endif

/// Model lifecycle: pull / list / remove, all under one cache root
/// (`~/.cache/swiftinfer/huggingface`) so nothing is ambiguous.
public enum ModelStore {
    public static var cacheRoot: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".cache/swiftinfer/huggingface", isDirectory: true)
    }

    /// Download a model (safetensors + config) from HuggingFace with progress.
    /// Downloads land under the swiftinfer cache root, hash-verified by the
    /// Hub client (safetensors integrity is part of the upstream download path).
    public static func pull(
        _ idOrAlias: String, progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        #if canImport(MLXLMCommon)
        let resolved = ModelRegistry.resolve(idOrAlias)
        try MemoryGuard.assertCanLoad(modelID: resolved)

        try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let hub = HubApi(downloadBase: cacheRoot)
        let configuration = ModelConfiguration(id: resolved)
        return try await downloadModel(
            hub: hub, configuration: configuration,
            progressHandler: { p in progress?(p.fractionCompleted) }
        )
        #else
        throw SwiftInferError.engineUnavailable(
            "MLX model downloads require macOS (Apple Silicon). This platform build has the MLX backend compiled out."
        )
        #endif
    }

    /// Models present in the local cache, pretty-printed ids.
    public static func list() -> [String] {
        let hubDir = cacheRoot.appendingPathComponent("hub", isDirectory: true)
        let fallbacks = [cacheRoot, hubDir]
        var found = Set<String>()
        for base in fallbacks {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: base, includingPropertiesForKeys: nil
            ) else { continue }
            for entry in entries where entry.lastPathComponent.hasPrefix("models--") {
                // models--mlx-community--Qwen3-1.7B-4bit -> mlx-community/Qwen3-1.7B-4bit
                let raw = entry.lastPathComponent
                let id = raw
                    .replacingOccurrences(of: "models--", with: "")
                    .replacingOccurrences(of: "--", with: "/")
                found.insert(id)
            }
        }
        return found.sorted()
    }

    /// Remove a cached model. Returns false when it was not present.
    @discardableResult
    public static func remove(_ idOrAlias: String) throws -> Bool {
        let resolved = ModelRegistry.resolve(idOrAlias)
        let dirName = "models--" + resolved.replacingOccurrences(of: "/", with: "--")
        let hubDir = cacheRoot.appendingPathComponent("hub", isDirectory: true)
        for candidate in [cacheRoot.appendingPathComponent(dirName), hubDir.appendingPathComponent(dirName)] {
            if FileManager.default.fileExists(atPath: candidate.path) {
                try FileManager.default.removeItem(at: candidate)
                return true
            }
        }
        return false
    }
}
