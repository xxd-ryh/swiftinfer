import Foundation

/// One chat message, OpenAI-shaped. The public SDK surface stays free of
/// any MLX type so embedding apps never link the inference stack twice.
public struct ChatMessage: Sendable, Equatable {
    public enum Role: String, Sendable {
        case system
        case user
        case assistant
    }

    public var role: Role
    public var content: String

    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }
}

/// Sampling controls. Mirrors the OpenAI fields people actually use.
public struct ChatParameters: Sendable {
    /// Sampling temperature. Default 0.7 (the upstream example default).
    public var temperature: Float
    /// Nucleus sampling probability mass.
    public var topP: Float
    /// Hard cap on generated tokens. `nil` = model/system default.
    public var maxTokens: Int?

    public init(temperature: Float = 0.7, topP: Float = 1.0, maxTokens: Int? = nil) {
        self.temperature = temperature
        self.topP = topP
        self.maxTokens = maxTokens
    }
}

/// One step of a streamed generation.
public enum ChatDelta: Sendable {
    /// A piece of generated text.
    case text(String)
    /// Terminal event: the request finished, with measurable stats attached.
    case finished(GenerationStats)
}

/// Measured performance for one generation. Sourced from the MLX
/// completion info - these are the numbers `swiftinfer bench` publishes.
public struct GenerationStats: Sendable {
    /// Prompt tokens processed before the first generated token.
    public let promptTokens: Int
    /// Tokens generated.
    public let generatedTokens: Int
    /// Seconds spent processing the prompt (time-to-first-token territory).
    public let promptSeconds: Double
    /// Seconds spent generating.
    public let generateSeconds: Double

    /// Tokens per second over the generation phase.
    public var tokensPerSecond: Double {
        generateSeconds > 0 ? Double(generatedTokens) / generateSeconds : 0
    }

    /// Seconds until the first generated token (approximate: prompt phase).
    public var timeToFirstToken: Double { promptSeconds }

    public init(
        promptTokens: Int, generatedTokens: Int,
        promptSeconds: Double, generateSeconds: Double
    ) {
        self.promptTokens = promptTokens
        self.generatedTokens = generatedTokens
        self.promptSeconds = promptSeconds
        self.generateSeconds = generateSeconds
    }
}
