import Foundation
import SwiftInfer

/// OpenAI-compatible surface:
///   GET  /health
///   GET  /v1/models
///   POST /v1/chat/completions   (stream: true -> SSE, else JSON)
///
/// Wire shapes follow the OpenAI chat completion contract so any SDK
/// works with a base_url swap and zero code changes.
public struct OpenAIHandler: Sendable {
    let engine: ChatEngine

    public init(engine: ChatEngine) {
        self.engine = engine
    }

    public func route(_ request: HTTPRequest) async -> ResponseAction {
        switch (request.method, request.path) {
        case ("GET", "/health"):
            return .complete(.json(200, ["status": "ok", "model": engine.modelName]))

        case ("GET", "/v1/models"):
            return .complete(.json(200, Self.modelsJSON(model: engine.modelName)))

        case ("POST", "/v1/chat/completions"):
            do {
                let body = try request.jsonDictionary()
                let messages = try Self.parseMessages(body)
                let parameters = Self.parseParameters(body)
                let stream = (body["stream"] as? Bool) ?? false
                if stream {
                    return Self.chatStream(engine: engine, messages: messages, parameters: parameters)
                } else {
                    return await Self.chatComplete(engine: engine, messages: messages, parameters: parameters)
                }
            } catch let error as SwiftInferError {
                return .complete(.error(400, error.localizedDescription))
            } catch {
                return .complete(.error(400, "Malformed request body: \(error.localizedDescription)"))
            }

        default:
            return .complete(.error(404, "No route for \(request.method) \(request.path)"))
        }
    }

    // MARK: - Request parsing

    static func parseMessages(_ body: [String: Any]) throws -> [ChatMessage] {
        guard let rawMessages = body["messages"] as? [[String: Any]], !rawMessages.isEmpty else {
            throw SwiftInferError.invalidRequest("`messages` must be a non-empty array")
        }
        return try rawMessages.map { raw in
            guard let roleString = raw["role"] as? String,
                  let role = ChatMessage.Role(rawValue: roleString) else {
                throw SwiftInferError.invalidRequest("each message needs role: system|user|assistant")
            }
            let content = raw["content"] as? String ?? ""
            return ChatMessage(role: role, content: content)
        }
    }

    static func parseParameters(_ body: [String: Any]) -> ChatParameters {
        var parameters = ChatParameters()
        if let t = body["temperature"] as? Double { parameters.temperature = Float(t) }
        if let p = body["top_p"] as? Double { parameters.topP = Float(p) }
        if let m = body["max_tokens"] as? Int { parameters.maxTokens = m }
        return parameters
    }

    // MARK: - Responses

    static func modelsJSON(model: String) -> [String: Any] {
        [
            "object": "list",
            "data": [
                ["id": model, "object": "model", "created": Int(Date().timeIntervalSince1970), "owned_by": "swiftinfer"]
            ],
        ]
    }

    static func chatStream(
        engine: ChatEngine, messages: [ChatMessage], parameters: ChatParameters
    ) -> ResponseAction {
        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int(Date().timeIntervalSince1970)
        let model = engine.modelName

        return .stream(status: 200) { writer in
            let stream = engine.stream(messages: messages, parameters: parameters)
            for try await delta in stream {
                switch delta {
                case .text(let text):
                    let chunk: [String: Any] = [
                        "id": id,
                        "object": "chat.completion.chunk",
                        "created": created,
                        "model": model,
                        "choices": [
                            ["index": 0, "delta": ["content": text], "finish_reason": NSNull()]
                        ],
                    ]
                    try await writer.write("data: \(Self.toJSON(chunk))\n\n")
                case .finished:
                    let final: [String: Any] = [
                        "id": id,
                        "object": "chat.completion.chunk",
                        "created": created,
                        "model": model,
                        "choices": [
                            ["index": 0, "delta": [String: Any](), "finish_reason": "stop"]
                        ],
                    ]
                    try await writer.write("data: \(Self.toJSON(final))\n\n")
                    try await writer.write("data: [DONE]\n\n")
                }
            }
        }
    }

    static func chatComplete(
        engine: ChatEngine, messages: [ChatMessage], parameters: ChatParameters
    ) async -> ResponseAction {
        let id = "chatcmpl-\(UUID().uuidString.prefix(8))"
        let created = Int(Date().timeIntervalSince1970)
        var text = ""
        var stats: GenerationStats?

        do {
            let stream = engine.stream(messages: messages, parameters: parameters)
            for try await delta in stream {
                switch delta {
                case .text(let t): text += t
                case .finished(let s): stats = s
                }
            }
        } catch {
            return .complete(.error(500, "Generation failed: \(error.localizedDescription)"))
        }

        let usage: [String: Any] = [
            "prompt_tokens": stats?.promptTokens ?? 0,
            "completion_tokens": stats?.generatedTokens ?? 0,
            "total_tokens": (stats?.promptTokens ?? 0) + (stats?.generatedTokens ?? 0),
        ]
        let response: [String: Any] = [
            "id": id,
            "object": "chat.completion",
            "created": created,
            "model": engine.modelName,
            "choices": [
                [
                    "index": 0,
                    "message": ["role": "assistant", "content": text],
                    "finish_reason": "stop",
                ]
            ],
            "usage": usage,
        ]
        return .complete(.json(200, response))
    }

    static func toJSON(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }
}
