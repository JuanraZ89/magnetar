import Foundation
import Network
import Security
import TorrentBridge

/// When slow mode turns itself on and off.
struct Schedule: Codable, Equatable {
    var isOn = false
    var from = 9 * 60, to = 18 * 60                    // minutes of the day
    var days: Set<Int> = [2, 3, 4, 5, 6]               // Calendar's: 1 is Sunday

    /// A range that crosses midnight belongs to the day it starts on.
    func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        guard isOn else { return false }
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let minute = parts.hour! * 60 + parts.minute!, today = parts.weekday!, yesterday = today == 1 ? 7 : today - 1
        if from == to { return days.contains(today) }
        if from < to { return days.contains(today) && minute >= from && minute < to }
        return minute >= from ? days.contains(today) : minute < to && days.contains(yesterday)
    }
}

struct Preferences: Codable, Equatable {
    enum Network: Codable, Hashable { case any, vpn, interface(String) }
    enum Encryption: String, Codable { case allowed, required, off }
    enum Proxy: String, Codable { case none, socks5, http }

    var downloadFolder = NSHomeDirectory() + "/Downloads", incompleteFolder = "", watchFolder = ""
    var asksBeforeAdding = true

    // Kilobytes per second. 0: no limit.
    var downloadLimit = 0, uploadLimit = 0, slowDownload = 500, slowUpload = 100
    var isSlow = false
    var schedule = Schedule()

    var queues = true, activeDownloads = 5, activeSeeds = 10
    var stopsAtRatio = false, ratioLimit = 2.0, stopsAfterTime = false, hourLimit = 72

    var port = Int.random(in: 49_160...65_000)
    var network = Network.any
    var maxConnections = 500
    var usesPortMapping = true, usesDHT = true, usesLocalDiscovery = true, isAnonymous = false
    var encryption = Encryption.allowed
    var proxy = Proxy.none, proxyHost = "", proxyPort = 1080, proxyUser = ""
    var blocklist = ""

    var notifies = true, keepsAwake = true, showsMenuBar = false
    var player = ""                                    // bundle identifier; empty: the best one there is

    private static let key = "preferences"

    /// Values that a newer version added keep their default when the saved ones do not have them.
    static func decode(_ data: Data) -> Preferences? {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let base = try? JSONEncoder().encode(Preferences()),
              let defaults = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: defaults.merging(saved) { $1 }) else { return nil }
        guard let preferences = try? JSONDecoder().decode(Preferences.self, from: merged) else { return nil }
        // What the built-in player was called before the app changed its name.
        return preferences
    }

    static func load() -> Preferences {
        if let data = UserDefaults.standard.data(forKey: key), let saved = decode(data) { return saved }
        let fresh = Preferences()
        fresh.save()
        return fresh
    }

    func save() { if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) } }

    /// nil when only the VPN may be used and there is none.
    func engineSettings(interfaces: [NetworkInterface]) -> EngineSettings {
        let settings = EngineSettings()
        settings.downloadLimit = (isSlow ? slowDownload : downloadLimit) * 1000
        settings.uploadLimit = (isSlow ? slowUpload : uploadLimit) * 1000
        settings.maxConnections = maxConnections
        settings.activeDownloads = queues ? activeDownloads : -1
        settings.activeSeeds = queues ? activeSeeds : -1
        settings.port = port
        // A name that does not exist lets nothing in or out, which is the point.
        settings.interfaceName = usableInterface(interfaces) ?? "none0"
        settings.usesPortMapping = usesPortMapping
        settings.usesDHT = usesDHT
        settings.usesLocalDiscovery = usesLocalDiscovery
        settings.isAnonymous = isAnonymous
        settings.encryption = switch encryption {
        case .allowed: .allowed
        case .required: .required
        case .off: .off
        }
        settings.proxyKind = switch proxy {
        case .none: .none
        case .socks5: .socks5
        case .http: .HTTP
        }
        settings.proxyHost = proxyHost
        settings.proxyPort = proxyPort
        settings.proxyUser = proxyUser
        settings.proxyPassword = proxy == .none || proxyUser.isEmpty ? "" : ProxyPassword.read()
        return settings
    }

    /// The interface to tie the traffic to: "" is any, nil is that the chosen one is not there now.
    func usableInterface(_ interfaces: [NetworkInterface]) -> String? {
        switch network {
        case .any: ""
        case .vpn: interfaces.first(where: \.isVPN)?.name
        case .interface(let name): interfaces.contains { $0.name == name } ? name : nil
        }
    }
}

struct NetworkInterface: Equatable, Identifiable {
    var name: String, address: String
    var id: String { name }
    /// VPN programs make these. macOS keeps some of its own, but without an IPv4 address.
    var isVPN: Bool { ["utun", "ipsec", "ppp", "tun", "wg"].contains { name.hasPrefix($0) } }

    /// The ones that are up and have an IPv4 address other than this Mac's own.
    static func current() -> [NetworkInterface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [NetworkInterface] = []
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let entry = entry?.pointee, let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), Int32(entry.ifa_flags) & IFF_UP != 0,
                  Int32(entry.ifa_flags) & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            if !found.contains(where: { $0.name == name }) { found.append(NetworkInterface(name: name, address: String(cString: host))) }
        }
        return found
    }
}

/// The proxy's password lives in the keychain, not with the other settings.
enum ProxyPassword {
    private static let query = query("com.juanraz89.magnetar.proxy")
    private static func query(_ service: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "proxy"] }

    static func read() -> String { read(query) ?? "" }

    private static func read(_ query: [String: Any]) -> String? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        return status == errSecSuccess ? String(decoding: result as? Data ?? Data(), as: UTF8.self) : nil
    }

    static func write(_ password: String) {
        SecItemDelete(query as CFDictionary)
        if !password.isEmpty { SecItemAdd(query.merging([kSecValueData as String: Data(password.utf8)]) { $1 } as CFDictionary, nil) }
    }
}

/// Stopping by itself once enough has been shared.
struct ShareLimit: Equatable {
    var ratio: Double?, seconds: Int?

    init(_ preferences: Preferences, override: Double?) {
        // An override of 0 means never.
        if let override { ratio = override > 0 ? override : nil; return }
        ratio = preferences.stopsAtRatio ? preferences.ratioLimit : nil
        seconds = preferences.stopsAfterTime ? preferences.hourLimit * 3600 : nil
    }

    func isReached(by torrent: Torrent) -> Bool {
        guard torrent.phase == .seeding else { return false }
        if let ratio, torrent.ratio >= ratio { return true }
        if let seconds, torrent.seedingSeconds >= seconds { return true }
        return false
    }
}
