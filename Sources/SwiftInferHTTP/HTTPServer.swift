import Foundation
import Network

/// A parsed HTTP/1.1 request (subset: method, path, headers, body).
public struct HTTPRequest: Sendable {
    public let method: String
    public let path: String
    /// Header keys lowercased.
    public let headers: [String: String]
    public let body: Data

    public func header(_ name: String) -> String? { headers[name.lowercased()] }

    public func jsonDictionary() throws -> [String: Any] {
        guard !body.isEmpty else { return [:] }
        let object = try JSONSerialization.jsonObject(with: body, options: [])
        return (object as? [String: Any]) ?? [:]
    }
}

/// A complete (non-streaming) response.
public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func json(_ status: Int, _ object: Any) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return HTTPResponse(
            status: status,
            headers: ["Content-Type": "application/json"],
            body: data
        )
    }

    public static func error(_ status: Int, _ message: String) -> HTTPResponse {
        json(status, ["error": ["message": message, "type": "invalid_request_error"]])
    }

    static func statusText(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 500: return "Internal Server Error"
        case 503: return "Service Unavailable"
        default: return "Status \(code)"
        }
    }
}

/// Write-side handle for streaming responses (SSE). The connection stays
/// open until the handler returns; no Content-Length is sent, the response
/// is delimited by connection close (`Connection: close` is set for you).
public final class StreamingWriter: @unchecked Sendable {
    let connection: NWConnection
    let queue: DispatchQueue

    init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    public func write(_ text: String) async throws {
        try await write(Data(text.utf8))
    }

    public func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }
}

/// What a route can answer with: a complete response, or a stream.
public enum ResponseAction: Sendable {
    case complete(HTTPResponse)
    case stream(status: Int, write: @Sendable (StreamingWriter) async throws -> Void)
}

/// Minimal HTTP/1.1 server on Apple's Network.framework - zero third-party
/// dependencies, one request per connection (`Connection: close`). Deliberate
/// scope: a local inference endpoint talks to one client at a time; SDKs and
/// curl all handle connection-close fine.
public final class HTTPServer: @unchecked Sendable {
    public typealias Handler = @Sendable (HTTPRequest) async -> ResponseAction

    private let handler: Handler
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "swiftinfer.http")

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Bind and start. Returns the actual port (pass 0 to pick one).
    @discardableResult
    public func start(port: UInt16 = 8080) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
        self.listener = listener

        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection: connection)
        }

        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if !resumed {
                        resumed = true
                        cont.resume(returning: listener.port?.rawValue ?? port)
                    }
                case .failed(let error):
                    if !resumed {
                        resumed = true
                        cont.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.start(queue: self.queue)
        }
    }

    public func stop() {
        listener?.cancel()
    }

    // MARK: - Connection handling

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(connection: connection, buffer: Data())
    }

    private func receiveRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }

            if let request = Self.parse(buffer: buf) {
                self.respond(connection: connection, request: request)
            } else if error == nil && !isComplete && buf.count < 32 << 20 {
                // Headers or body incomplete; keep reading.
                self.receiveRequest(connection: connection, buffer: buf)
            } else {
                // Malformed or oversized request.
                let response = HTTPResponse.error(400, "Malformed request")
                self.send(connection: connection, response: response, close: true)
            }
        }
    }

    /// Parse a complete request out of the buffer, or nil when more bytes
    /// are needed. Supports Content-Length bodies (no chunked encoding).
    static func parse(buffer: Data) -> HTTPRequest? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = buffer.subdata(in: buffer.startIndex..<headerEnd.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }

        var lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines {
            guard let idx = line.firstIndex(of: ":") else { continue }
            let name = String(line[line.startIndex..<idx]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        let available = buffer.distance(from: bodyStart, to: buffer.endIndex)
        guard available >= contentLength else { return nil } // need more bytes
        let body = buffer.subdata(in: bodyStart..<buffer.index(bodyStart, offsetBy: contentLength))

        return HTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func respond(connection: NWConnection, request: HTTPRequest) {
        Task { [handler] in
            let action = await handler(request)
            switch action {
            case .complete(let response):
                self.send(connection: connection, response: response, close: true)
            case .stream(let status, let write):
                self.startStream(connection: connection, status: status, write: write)
            }
        }
    }

    private func startStream(
        connection: NWConnection, status: Int, write: @Sendable (StreamingWriter) async throws -> Void
    ) {
        let head = "HTTP/1.1 \(status) \(HTTPResponse.statusText(status))\r\n" +
            "Connection: close\r\n" +
            "Content-Type: text/event-stream\r\n" +
            "Cache-Control: no-cache\r\n" +
            "\r\n"
        let writer = StreamingWriter(connection: connection, queue: queue)
        connection.send(content: Data(head.utf8), completion: .contentProcessed { error in
            guard error == nil else { connection.cancel(); return }
            Task {
                do {
                    try await write(writer)
                } catch {
                    // Client disconnects mid-stream are normal; don't log a wall of errors.
                }
                connection.cancel()
            }
        })
    }

    private func send(connection: NWConnection, response: HTTPResponse, close: Bool) {
        var head = "HTTP/1.1 \(response.status) \(HTTPResponse.statusText(response.status))\r\n"
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Connection: \(close ? "close" : "keep-alive")\r\n"
        for (name, value) in response.headers.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"

        var payload = Data(head.utf8)
        payload.append(response.body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
