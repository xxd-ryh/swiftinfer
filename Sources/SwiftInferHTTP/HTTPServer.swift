import Foundation
#if os(macOS)
import Network
#elseif canImport(Glibc)
import Glibc
#else
import Darwin.C
#endif

// MARK: - Shared wire types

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

/// Write-side handle for streaming responses (SSE). Implementations write
/// raw bytes; the response is delimited by connection close.
public protocol ResponseWriter: AnyObject, Sendable {
    func write(_ data: Data) async throws
}

extension ResponseWriter {
    public func write(_ text: String) async throws {
        try await write(Data(text.utf8))
    }
}

/// What a route can answer with: a complete response, or a stream.
public enum ResponseAction: Sendable {
    case complete(HTTPResponse)
    case stream(status: Int, write: @Sendable (ResponseWriter) async throws -> Void)
}

// MARK: - Shared parser

extension HTTPServer {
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
}

// MARK: - Server (macOS: Network.framework / Linux: POSIX sockets)

/// Minimal HTTP/1.1 server - zero third-party dependencies, one request per
/// connection (`Connection: close`). Deliberate scope: a local inference
/// endpoint talks to one client at a time; SDKs and curl handle
/// connection-close fine. macOS uses Apple's Network.framework; Linux uses
/// plain POSIX sockets so the whole wire contract stays container-testable.
public final class HTTPServer: @unchecked Sendable {
    public typealias Handler = @Sendable (HTTPRequest) async -> ResponseAction

    private let handler: Handler

    #if os(macOS)
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "swiftinfer.http")
    #else
    private var listenFD: Int32 = -1
    private var running = false
    #endif

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Bind and start. Returns the actual port (pass 0 to pick one).
    @discardableResult
    public func start(port: UInt16 = 8080) async throws -> UInt16 {
        #if os(macOS)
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
        #else
        return try Self.startPOSIX(server: self, port: port)
        #endif
    }

    public func stop() {
        #if os(macOS)
        listener?.cancel()
        #else
        running = false
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
        #endif
    }

    // MARK: macOS transport (Network.framework)

    #if os(macOS)
    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(connection: connection, buffer: Data())
    }

    private func receiveRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }

            if let request = HTTPServer.parse(buffer: buf) {
                self.respond(connection: connection, request: request)
            } else if error == nil && !isComplete && buf.count < 32 << 20 {
                // Headers or body incomplete; keep reading.
                self.receiveRequest(connection: connection, buffer: buf)
            } else {
                // Malformed or oversized request.
                let response = HTTPResponse.error(400, "Malformed request")
                self.send(connection: connection, response: response)
            }
        }
    }

    private func respond(connection: NWConnection, request: HTTPRequest) {
        Task { [handler] in
            let action = await handler(request)
            switch action {
            case .complete(let response):
                self.send(connection: connection, response: response)
            case .stream(let status, let write):
                self.startStream(connection: connection, status: status, write: write)
            }
        }
    }

    private func startStream(
        connection: NWConnection, status: Int, write: @Sendable (ResponseWriter) async throws -> Void
    ) {
        let head = Self.streamHead(status: status)
        let writer = NWWriter(connection: connection)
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

    private func send(connection: NWConnection, response: HTTPResponse) {
        connection.send(content: Self.payload(response: response), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
    #endif

    // MARK: Linux transport (POSIX sockets)

    #if !os(macOS)
    fileprivate static func startPOSIX(server: HTTPServer, port: UInt16) throws -> UInt16 {
        signal(SIGPIPE, SIG_IGN)

        #if canImport(Glibc)
        let sockStream = Int32(SOCK_STREAM.rawValue)
        #else
        let sockStream = SOCK_STREAM
        #endif
        let fd = socket(AF_INET, sockStream, 0)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr = in_addr(s_addr: 0) // INADDR_ANY

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }

        // Read back the bound port (supports port: 0).
        var bound = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let sockResult = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(fd, sa, &boundLen)
            }
        }
        let actualPort: UInt16 = sockResult == 0 ? UInt16(bigEndian: bound.sin_port) : port

        server.listenFD = fd
        server.running = true

        let thread = Thread { [weak server] in
            server?.acceptLoop(fd: fd)
        }
        thread.name = "swiftinfer.http"
        thread.start()

        return actualPort
    }

    fileprivate func acceptLoop(fd: Int32) {
        while running {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(fd, sa, &len)
                }
            }
            guard running, clientFD >= 0 else { break }

            DispatchQueue.global().async { [weak self] in
                guard let self else { return }
                // Blocking read of the request on this queue thread.
                guard let request = self.readRequest(fd: clientFD) else {
                    close(clientFD)
                    return
                }
                // Respond asynchronously, closing only after the response
                // (or stream) has been fully written.
                Task {
                    await self.respondAndClose(fd: clientFD, request: request)
                }
            }
        }
    }

    /// Blocking read until a full request is available, or nil on error.
    fileprivate func readRequest(fd: Int32) -> HTTPRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 1 << 16)

        while true {
            let n = recv(fd, &chunk, chunk.count, 0)
            guard n > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<n])

            if let request = HTTPServer.parse(buffer: buffer) {
                return request
            }
            if buffer.count > 32 << 20 {
                let response = HTTPResponse.error(400, "Malformed request")
                Self.send(fd: fd, payload: Self.payload(response: response))
                return nil
            }
        }
    }

    fileprivate func respondAndClose(fd: Int32, request: HTTPRequest) async {
        let action = await handler(request)
        switch action {
        case .complete(let response):
            Self.send(fd: fd, payload: Self.payload(response: response))
            close(fd)
        case .stream(let status, let write):
            let headOK = Self.send(fd: fd, payload: Data(Self.streamHead(status: status).utf8))
            if headOK {
                let writer = SocketWriter(fd: fd)
                do {
                    try await write(writer)
                } catch {
                    // Client disconnects mid-stream are normal.
                }
            }
            close(fd)
        }
    }

    fileprivate static func send(fd: Int32, payload: Data) -> Bool {
        payload.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < payload.count {
                #if canImport(Glibc)
                let flags = Int32(MSG_NOSIGNAL)
                #else
                let flags: Int32 = 0
                #endif
                let n = Glibc.send(fd, raw.baseAddress!.advanced(by: offset), payload.count - offset, flags)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }
    #endif

    // MARK: Shared response building

    static func streamHead(status: Int) -> String {
        "HTTP/1.1 \(status) \(HTTPResponse.statusText(status))\r\n" +
            "Connection: close\r\n" +
            "Content-Type: text/event-stream\r\n" +
            "Cache-Control: no-cache\r\n" +
            "\r\n"
    }

    static func payload(response: HTTPResponse) -> Data {
        var head = "HTTP/1.1 \(response.status) \(HTTPResponse.statusText(response.status))\r\n"
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Connection: close\r\n"
        for (name, value) in response.headers.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"

        var payload = Data(head.utf8)
        payload.append(response.body)
        return payload
    }
}

// MARK: - Platform writers

#if os(macOS)
final class NWWriter: ResponseWriter, @unchecked Sendable {
    let connection: NWConnection

    init(connection: NWConnection) {
        self.connection = connection
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }
}
#else
final class SocketWriter: ResponseWriter, @unchecked Sendable {
    let fd: Int32
    private let lock = NSLock()

    init(fd: Int32) {
        self.fd = fd
    }

    func write(_ data: Data) async throws {
        var result = 0
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < data.count {
                lock.lock()
                #if canImport(Glibc)
                let flags = Int32(MSG_NOSIGNAL)
                #else
                let flags: Int32 = 0
                #endif
                let n = Glibc.send(fd, raw.baseAddress!.advanced(by: offset), data.count - offset, flags)
                lock.unlock()
                if n <= 0 {
                    result = -1
                    break
                }
                offset += n
            }
        }
        if result < 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
#endif
