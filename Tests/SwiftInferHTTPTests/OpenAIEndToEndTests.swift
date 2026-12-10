import XCTest
@testable import SwiftInferHTTP
import SwiftInfer
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The parser contract: Content-Length bodies, Connection: close semantics.
final class HTTPParserTests: XCTestCase {
    func testParsesSimpleGet() {
        let raw = "GET /health HTTP/1.1\r\nHost: x\r\n\r\n"
        let data = Data(raw.utf8)
        let request = HTTPServer.parse(buffer: data)
        XCTAssertNotNil(request)
        XCTAssertEqual(request?.method, "GET")
        XCTAssertEqual(request?.path, "/health")
        XCTAssertTrue(request?.body.isEmpty ?? false)
        XCTAssertEqual(request?.header("host"), "x")
    }

    func testParsesPostWithBody() throws {
        let body = #"{"model":"mock","messages":[{"role":"user","content":"hi"}]}"#
        let raw = "POST /v1/chat/completions HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let request = HTTPServer.parse(buffer: Data(raw.utf8))
        XCTAssertNotNil(request)
        XCTAssertEqual(request?.method, "POST")
        let json = try XCTUnwrap(try request?.jsonDictionary())
        XCTAssertEqual(json["model"] as? String, "mock")
    }

    func testReturnsNilWhenBodyIncomplete() {
        let body = "1234567890"
        let raw = "POST /x HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n12345" // half the body
        XCTAssertNil(HTTPServer.parse(buffer: Data(raw.utf8)))
    }

    func testReturnsNilWhenHeadersIncomplete() {
        let raw = "GET / HTTP/1.1\r\nHost: x\r" // cut mid-headers
        XCTAssertNil(HTTPServer.parse(buffer: Data(raw.utf8)))
    }
}

/// End-to-end through the real server: routing, contract shapes, SSE.
final class OpenAIEndToEndTests: XCTestCase {
    private func makeServer() throws -> (HTTPServer, UInt16) {
        let engine = MockEngine(modelName: "mock", reply: "swift infer works")
        let server = HTTPServer { request in
            await OpenAIHandler(engine: engine).route(request)
        }
        return (server, 0) // port resolved after start
    }

    func testHealthAndModelsAndChatCompletion() async throws {
        let (server, _) = try makeServer()
        let port = try await server.start(port: 0)
        defer { server.stop() }

        // /health
        let health = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/health")!).0
        let healthJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: health) as? [String: Any])
        XCTAssertEqual(healthJSON["status"] as? String, "ok")

        // /v1/models
        let models = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/v1/models")!).0
        let modelsJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: models) as? [String: Any])
        XCTAssertEqual(modelsJSON["object"] as? String, "list")
        let items = try XCTUnwrap(modelsJSON["data"] as? [[String: Any]])
        XCTAssertEqual(items.first?["id"] as? String, "mock")

        // POST /v1/chat/completions (non-stream): full OpenAI shape
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"model":"mock","messages":[{"role":"user","content":"hello"}]}"#.utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["object"] as? String, "chat.completion")
        let choices = try XCTUnwrap(json["choices"] as? [[String: Any]])
        let message = try XCTUnwrap(choices.first?["message"] as? [String: Any])
        XCTAssertEqual(message["role"] as? String, "assistant")
        XCTAssertEqual(message["content"] as? String, "swift infer works")
        let usage = try XCTUnwrap(json["usage"] as? [String: Any])
        XCTAssertGreaterThan(usage["total_tokens"] as? Int ?? 0, 0)
    }

    func testStreamingSSE() async throws {
        let (server, _) = try makeServer()
        let port = try await server.start(port: 0)
        defer { server.stop() }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"model":"mock","stream":true,"messages":[{"role":"user","content":"hello"}]}"#.utf8)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

        var lines: [String] = []
        for try await line in bytes.lines {
            lines.append(line)
        }

        // Contract: multiple data: chunks, a final one with finish_reason stop, then [DONE].
        let dataLines = lines.filter { $0.hasPrefix("data: ") }
        XCTAssertGreaterThan(dataLines.count, 2)
        XCTAssertTrue(lines.contains { $0.contains("chat.completion.chunk") })
        XCTAssertEqual(dataLines.last, "data: [DONE]")

        // Concatenated deltas reconstruct the full reply.
        let contents = dataLines.dropLast().compactMap { line -> String? in
            guard line.contains("chat.completion.chunk"),
                  let obj = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any],
                  let choices = obj["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any] else { return nil }
            return delta["content"] as? String
        }
        XCTAssertEqual(contents.joined(), "swift infer works")
    }

    func testUnknownRouteIs404() async throws {
        let (server, _) = try makeServer()
        let port = try await server.start(port: 0)
        defer { server.stop() }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/nope")!)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 404)
    }

    func testBadMessagesAre400() async throws {
        let (server, _) = try makeServer()
        let port = try await server.start(port: 0)
        defer { server.stop() }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"messages":[]}"#.utf8)
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 400)
    }
}
