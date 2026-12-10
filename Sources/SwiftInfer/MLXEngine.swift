import Foundation
#if canImport(MLXLLM)
import Hub
import MLXLLM
import MLXLMCommon

/// The real backend: Apple MLX via mlx-swift-examples (version-locked 2.25.9).
/// Loads from HuggingFace (mlx-community 4-bit repos), runs on Metal with
/// unified memory. One instance = one loaded model.
///
/// All upstream API usage here mirrors Applications/MLXChatExample/Services/
/// MLXService.swift at tag 2.25.9 - do not "upgrade" calls casually, MLX
/// renames things between releases (LLMRegistry etc. moved in 2.29.x).
public final class MLXEngine: ChatEngine, @unchecked Sendable {
    public let modelName: String
    private let container: ModelContainer

    private init(modelName: String, container: ModelContainer) {
        self.modelName = modelName
        self.container = container
    }

    /// Load (and if needed download) a model from HuggingFace.
    /// - Parameters:
    ///   - modelID: alias ("qwen3:1.7b") or full id ("mlx-community/...").
    ///   - progress: download progress, 0.0...1.0 (nil when already cached).
    public static func load(
        _ modelID: String, progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> MLXEngine {
        let resolved = ModelRegistry.resolve(modelID)
        try MemoryGuard.assertCanLoad(modelID: resolved)

        // All swiftinfer downloads live under one root so `ls` / `rm` are exact.
        let root = ModelStore.cacheRoot
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let hub = HubApi(downloadBase: root)

        let configuration = ModelConfiguration(id: resolved)
        let container = try await LLMModelFactory.shared.loadContainer(
            hub: hub, configuration: configuration
        ) { p in
            progress?(p.fractionCompleted)
        }
        return MLXEngine(modelName: resolved, container: container)
    }

    public func stream(
        messages: [ChatMessage], parameters: ChatParameters
    ) -> AsyncThrowingStream<ChatDelta, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let chat: [Chat.Message] = messages.map { message in
                        let role: Chat.Message.Role =
                            switch message.role {
                            case .system: .system
                            case .user: .user
                            case .assistant: .assistant
                            }
                        return Chat.Message(role: role, content: message.content, images: [], videos: [])
                    }

                    let generationStream: AsyncStream<Generation> = try await self.container.perform {
                        (context: ModelContext) in
                        let input = UserInput(chat: chat)
                        let prepared = try await context.processor.prepare(input: input)
                        let genParameters = GenerateParameters(
                            maxTokens: parameters.maxTokens,
                            temperature: parameters.temperature,
                            topP: parameters.topP
                        )
                        return try MLXLMCommon.generate(
                            input: prepared, parameters: genParameters, context: context
                        )
                    }

                    var finalInfo: GenerationStats?
                    for try await step in generationStream {
                        switch step {
                        case .chunk(let text):
                            continuation.yield(.text(text))
                        case .info(let info):
                            finalInfo = GenerationStats(
                                promptTokens: info.promptTokenCount,
                                generatedTokens: info.generationTokenCount,
                                promptSeconds: info.promptTime,
                                generateSeconds: info.generateTime
                            )
                        case .toolCall:
                            // Function calling is P2; surface nothing for now.
                            continue
                        }
                    }
                    continuation.yield(.finished(finalInfo ?? GenerationStats(
                        promptTokens: 0, generatedTokens: 0,
                        promptSeconds: 0, generateSeconds: 0
                    )))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
