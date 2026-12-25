import Foundation

/// A channel (RSS or Atom) of torrents, with what to pick from it by itself.
struct Feed: Codable, Equatable, Identifiable {
    var id = UUID()
    var url: String
    var title = "", label = ""
    var isAutomatic = false, include = "", exclude = ""
    /// Entries that were already there or already taken.
    var seen: Set<String> = []

    /// Commas separate alternatives; every word of one of them has to be in the title. Case and accents do not matter.
    func wants(_ title: String) -> Bool {
        let title = Self.simple(title)
        func matches(_ pattern: Substring) -> Bool {
            let words = Self.simple(String(pattern)).split(separator: " ")
            return !words.isEmpty && words.allSatisfy { title.contains($0) }
        }
        let wanted = include.split(separator: ","), unwanted = exclude.split(separator: ",")
        return (wanted.allSatisfy { $0.allSatisfy(\.isWhitespace) } || wanted.contains(where: matches)) && !unwanted.contains(where: matches)
    }

    private static func simple(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es_ES")).replacing(#/[._]/#, with: " ")
    }

    /// "Some.Show.S02E05.1080p" and "Some Show 2x05 720p" are the same episode: it is taken once.
    static func episode(_ title: String) -> String? {
        let title = simple(title)
        guard let match = title.firstMatch(of: #/^(.*?)\bs?(\d{1,2})[ex](\d{1,3})\b/#), let season = Int(match.2), let number = Int(match.3) else { return nil }
        let name = match.1.filter { $0.isLetter || $0.isNumber }
        return name.isEmpty ? nil : "\(name) \(season)x\(number)"
    }

    /// The new entries it should take, once per episode. Marks them as seen.
    mutating func pick(from entries: [FeedEntry]) -> [FeedEntry] {
        var picked: [FeedEntry] = []
        for entry in entries where !seen.contains(entry.id) {
            seen.insert(entry.id)
            guard isAutomatic, wants(entry.title) else { continue }
            if let episode = Self.episode(entry.title) {
                if seen.contains(episode) { continue }
                seen.insert(episode)
            }
            picked.append(entry)
        }
        return picked
    }
}

struct FeedEntry: Identifiable, Equatable {
    var id: String, title: String, link: String, date: Date? = nil, size: Int64 = 0
}

final class FeedParser: NSObject, XMLParserDelegate {
    private(set) var title = "", entries: [FeedEntry] = []
    private var entry: [String: String]?, text = ""

    static func parse(_ data: Data) -> (title: String, entries: [FeedEntry])? {
        let reader = FeedParser(), parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse() || !reader.entries.isEmpty else { return nil }
        return (reader.title, reader.entries)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        text = ""
        switch name {
        case "item", "entry": entry = [:]
        case "enclosure":
            if let url = attributes["url"] { entry?["enclosure"] = url }
            if let length = attributes["length"] { entry?["size"] = length }
        case "link": if let link = attributes["href"], attributes["rel"] != "self" { entry?["link"] = link }
        case "torznab:attr", "newznab:attr": if let name = attributes["name"], ["size", "magneturl"].contains(name) { entry?[name] = attributes["value"] }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard entry != nil else {
            if name == "title", title.isEmpty { title = value }
            return
        }
        switch name {
        case "item", "entry":
            defer { entry = nil }
            let magnet = entry!["magneturl"] ?? entry!["torrent:magnetURI"] ?? entry!["magnetURI"]
            guard let title = entry!["title"], let link = magnet ?? entry!["enclosure"] ?? entry!["link"], !link.isEmpty else { return }
            let size = Int64(entry!["size"] ?? entry!["torrent:contentLength"] ?? entry!["contentLength"] ?? "") ?? 0
            entries.append(FeedEntry(id: entry!["guid"] ?? entry!["id"] ?? link, title: title, link: link, date: Self.date(entry!["pubDate"] ?? entry!["updated"] ?? ""), size: size))
        default: if !value.isEmpty { entry![name] = value }
        }
    }

    private static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
