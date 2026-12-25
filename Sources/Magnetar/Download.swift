import Foundation

/// Small things from the web: .torrent files, feeds and block lists.
enum Download {
    enum Result { case data(Data), magnet(String) }

    /// Some pages answer the address of a .torrent with a redirection to a magnet link, which URLSession cannot follow.
    private final class Redirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        var magnet: String?
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            if request.url?.scheme?.lowercased() == "magnet" { magnet = request.url?.absoluteString; return nil }
            return request
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.httpAdditionalHeaders = ["User-Agent": "Magnetar/1.0"]
        return URLSession(configuration: configuration)
    }()

    static func torrent(_ url: URL) async throws -> Result {
        let redirects = Redirects()
        let (data, response) = try await session.data(from: url, delegate: redirects)
        if let magnet = redirects.magnet { return .magnet(magnet) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return .data(data)
    }

    static func feed(_ address: String) async -> (title: String, entries: [FeedEntry])? {
        guard let url = URL(string: address), let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return FeedParser.parse(data)
    }

    static func blocklist(_ place: String) async -> Data? {
        var data: Data?
        if let url = URL(string: place), let scheme = url.scheme, scheme.hasPrefix("http") { data = try? await session.data(from: url).0 } else { data = try? Data(contentsOf: URL(fileURLWithPath: place)) }
        guard let data, data.count > 2 else { return nil }
        if data.starts(with: [0x1F, 0x8B]) { return await unpack(data, "/usr/bin/gunzip", ["-c"]) }
        if data.starts(with: [0x50, 0x4B]) { return await unpack(data, "/usr/bin/unzip", ["-p"]) }
        return data
    }

    private static func unpack(_ data: Data, _ tool: String, _ arguments: [String]) async -> Data? {
        await Task.detached {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("magnetar-\(UUID().uuidString).gz")
            defer { try? FileManager.default.removeItem(at: file) }
            guard (try? data.write(to: file)) != nil else { return nil }
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments + [file.path]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return output.isEmpty ? nil : output
        }.value
    }
}
