import Foundation
import Network

/// Serves files that are still downloading to a player on this Mac. Only 127.0.0.1, and only to who knows the address.
final class Streamer: @unchecked Sendable {
    struct Source: Sendable {
        var name: String, size: Int64
        /// At most `length` bytes from `offset`. Waits until they are there. nil: it will not happen.
        var read: @Sendable (_ offset: Int64, _ length: Int) async -> Data?
    }

    private let queue = DispatchQueue(label: "magnetar.streamer")
    private var listener: NWListener?
    private var sources: [String: Source] = [:]

    /// The address to give to a player.
    func share(_ source: Source) async throws -> URL {
        let port = try await start()
        let token = UUID().uuidString.replacing("-", with: "")
        queue.sync { sources[token] = source }
        var address = URLComponents()
        address.scheme = "http"
        address.host = "127.0.0.1"
        address.port = Int(port)
        address.path = "/\(token)/\(source.name)"
        return address.url!
    }

    private func start() async throws -> UInt16 {
        if let port = queue.sync(execute: { self.listener?.port?.rawValue }), port > 0 { return port }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            Task { await self.serve(connection) }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { done in
            nonisolated(unsafe) var isDone = false        // only touched on `queue`
            listener.stateUpdateHandler = { state in
                guard !isDone else { return }
                switch state {
                case .ready: isDone = true; done.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): isDone = true; done.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: self.queue)
        }
        queue.sync { self.listener = listener }
        return port
    }

    func stop() { queue.sync { listener?.cancel(); listener = nil; sources = [:] } }

    /// "bytes=0-499", "bytes=500-", "bytes=-500". nil when it cannot be satisfied.
    static func range(_ header: String?, size: Int64) -> ClosedRange<Int64>? {
        guard size > 0 else { return nil }
        guard let header, let match = header.firstMatch(of: #/^bytes=(\d*)-(\d*)$/#) else { return 0...(size - 1) }
        switch (Int64(match.1), Int64(match.2)) {
        case (let first?, let last?): return first <= last && first < size ? first...min(last, size - 1) : nil
        case (let first?, nil): return first < size ? first...(size - 1) : nil
        case (nil, let count?): return count > 0 ? max(0, size - count)...(size - 1) : nil
        default: return nil
        }
    }

    private static let types = ["mp4": "video/mp4", "m4v": "video/x-m4v", "mov": "video/quicktime", "mkv": "video/x-matroska", "webm": "video/webm", "avi": "video/x-msvideo",
                                "ts": "video/mp2t", "mp3": "audio/mpeg", "m4a": "audio/mp4", "flac": "audio/flac", "ogg": "audio/ogg", "wav": "audio/wav"]

    private func serve(_ connection: NWConnection) async {
        defer { connection.cancel() }
        var request = Data()
        while request.range(of: Data("\r\n\r\n".utf8)) == nil {
            guard request.count < 16_384, let more = await receive(connection) else { return }
            request += more
        }
        let lines = String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
        guard first.count >= 2, first[0] == "GET" || first[0] == "HEAD" else { return await fail(connection, "405 Method Not Allowed") }
        let token = first[1].split(separator: "/").first.map(String.init) ?? ""
        guard let source = queue.sync(execute: { sources[token] }) else { return await fail(connection, "404 Not Found") }
        let header = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }?.dropFirst(6).trimmingCharacters(in: .whitespaces)
        guard let range = Self.range(header, size: source.size) else { return await fail(connection, "416 Range Not Satisfiable") }

        let length = range.upperBound - range.lowerBound + 1
        var head = header == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(range.lowerBound)-\(range.upperBound)/\(source.size)\r\n"
        head += "Content-Type: \(Self.types[Media.kind(source.name)] ?? "application/octet-stream")\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n"
        guard await send(connection, Data(head.utf8)), first[0] == "GET" else { return }
        var offset = range.lowerBound
        while offset <= range.upperBound {
            guard let data = await source.read(offset, Int(min(range.upperBound - offset + 1, 1 << 20))), !data.isEmpty, await send(connection, data) else { return }
            offset += Int64(data.count)
        }
        // Lets the last bytes out before the connection goes.
        await withCheckedContinuation { done in connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in done.resume() }) }
    }

    private func fail(_ connection: NWConnection, _ status: String) async { _ = await send(connection, Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)) }

    private func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { done in connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in done.resume(returning: data) } }
    }

    private func send(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { done in connection.send(content: data, completion: .contentProcessed { done.resume(returning: $0 == nil) }) }
    }
}
