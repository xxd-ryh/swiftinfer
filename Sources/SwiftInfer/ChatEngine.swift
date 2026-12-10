/// The abstraction every backend conforms to - the MLX engine in production,
/// the mock engine in tests, demos and CI (where there is no model and no GPU).
public protocol ChatEngine: Sendable {
    /// Human-readable model identifier surfaced through /v1/models.
    var modelName: String { get }

    /// Stream a chat completion. The stream always ends with exactly one
    /// `.finished(ChatDelta)` carrying stats, then finishes normally.
    func stream(
        messages: [ChatMessage], parameters: ChatParameters
    ) -> AsyncThrowingStream<ChatDelta, Error>
}
