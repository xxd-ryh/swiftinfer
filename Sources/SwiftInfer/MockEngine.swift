import Foundation

/// Zero-dependency engine for demos, tests and CI: deterministic replies,
/// token-like chunking, honest stats. Also what `swiftinfer serve --engine mock`
/// runs so anyone can verify the API surface in one minute without a model.
public final class MockEngine: ChatEngine, @unchecked Sendable {
    public let modelName: String
    private let reply: String

    public init(modelName: String = "mock", reply: String? = nil) {
        self.modelName = modelName
        self.reply = reply ??
            "Hello from SwiftInfer's mock engine. The API surface you are hitting is identical to the real MLX backend - swap --engine mock for a model id when you are ready."
    }

    public func stream(
        messages: [ChatMessage], parameters: ChatParameters
    ) -> AsyncThrowingStream<ChatDelta, Error> {
        let reply = self.reply
        return AsyncThrowingStream { continuation in
            let task = Task {
                // Emit in ~2-word chunks so streaming behavior is visible.
                let words = reply.split(separator: " ", omittingEmptySubsequences: true)
                let started = ContinuousClock.now
                for (index, word) in words.enumerated() {
                    if Task.isCancelled { break }
                    if index == 0 { try? await Task.sleep(for: .milliseconds(5)) }
                    continuation.yield(.text(index == words.count - 1 ? String(word) : "\(word) "))
                }
                let elapsed = ContinuousClock.now - started
                let seconds = Double(elapsed.components.seconds)
                    + Double(elapsed.components.attoseconds) * 1e-18
                let stats = GenerationStats(
                    promptTokens: messages.reduce(0) { $0 + $1.content.count / 4 + 1 },
                    generatedTokens: words.count,
                    promptSeconds: 0.001,
                    generateSeconds: max(seconds, 0.001)
                )
                continuation.yield(.finished(stats))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
