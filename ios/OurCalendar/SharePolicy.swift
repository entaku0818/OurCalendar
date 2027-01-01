import Foundation
import CryptoKit

struct CopyFields: Equatable {
    let title: String
    let location: String?

    init(mode: String, title: String, location: String?) {
        self.title = mode == "detail" ? title : "予定あり"
        self.location = mode == "detail" ? location : nil
    }
}

struct Link: Codable {
    let source: String
    let target: String
    let original: String
    let start: Date
    let end: Date
    let mode: String
    let revision: String
    var copyID: String?
    var fingerprint: String?
}

enum SharePolicy {
    static func status(link: Link?, revision: String?, copy: String?, duplicate: Bool) -> String {
        if let link {
            if link.mode == "private" { return duplicate ? "duplicate" : "private" }
            guard copy != nil, copy == link.fingerprint else { return "conflict" }
            if revision == nil { return "missing" }
            if duplicate { return "duplicate" }
            return revision == link.revision ? link.mode : "changed"
        }
        return duplicate ? "duplicate" : "new"
    }

    static func swipe(right: Bool, status: String) -> [String] {
        (right ? ["detail", "busy"] : ["private"]).filter {
            $0 != status && allows($0, status: status)
        }
    }

    static func allows(_ action: String, status: String) -> Bool {
        if status == "missing" { return action == "remove" }
        return ["new", "changed", "private", "detail", "busy"].contains(status)
            && ["detail", "busy", "private"].contains(action)
    }
}

struct PendingItem {
    let event: String
    let status: String
    let start: Date
    let index: Int

    static func groups(_ items: [Self], today: Date) -> [[Int]] {
        let sorted = items.filter { $0.status == "new" }.sorted {
            let past = $0.start < today
            if past != ($1.start < today) { return !past }
            return past ? $0.start > $1.start : $0.start < $1.start
        }
        var positions: [String: Int] = [:]
        var result: [[Int]] = []
        for item in sorted {
            if let position = positions[item.event] {
                result[position].append(item.index)
            } else {
                positions[item.event] = result.count
                result.append([item.index])
            }
        }
        return result
    }
}

struct SortPreview: Identifiable {
    struct Destination: Identifiable {
        let id: String
        let name: String
        var action: String
    }
    let id: String
    let title: String
    let time: String
    let location: String
    var destinations: [Destination]
}

struct DraftBatch {
    var items: [SortPreview] = []
    var ids: Set<String> { Set(items.map(\.id)) }
    var decisions: [String: String] {
        var result = [String: String]()
        for destination in items.flatMap(\.destinations) {
            result[destination.id] = destination.action
        }
        return result
    }

    mutating func stage(_ item: SortPreview) {
        guard !ids.contains(item.id), !item.destinations.isEmpty else { return }
        items.append(item)
    }

    mutating func undo() { _ = items.popLast() }

    mutating func reconcile(valid: Set<String>) {
        items.removeAll { item in
            !item.destinations.allSatisfy { valid.contains($0.id) }
        }
    }
}

struct SortRule: Codable, Identifiable {
    let id: UUID
    let keyword: String
    let action: String
    let source: String
    let targets: Set<String>

    func matches(_ title: String, source: String, targets: Set<String>) -> Bool {
        self.source == source && self.targets == targets && !keyword.isEmpty &&
            title.localizedStandardContains(keyword)
    }
}

enum ShareWriteError: LocalizedError {
    case unresolved
    var errorDescription: String? { "共有結果が未確認です。「変更と履歴」で共有先を確認してください。" }
}

struct Settings: Codable {
    // A new EventKit copy and the local JSON file cannot be committed atomically.
    // Store only the hashed occurrence + destination ID, never an event title.
    var pendingCreates: Set<String>?

    func commitCreation(id: String, persist: (Settings) throws -> Void,
                        write: (inout Settings) throws -> Void) throws -> Settings {
        guard pendingCreates?.contains(id) != true, links[id]?.copyID == nil else {
            throw ShareWriteError.unresolved
        }
        var next = self
        next.pendingCreates = (pendingCreates ?? []).union([id])
        try persist(next)
        try write(&next)
        guard next.links[id]?.copyID != nil, next.links[id]?.fingerprint != nil else {
            throw ShareWriteError.unresolved
        }
        next.pendingCreates?.remove(id)
        try persist(next)
        return next
    }

    func creationStatus(id: String, otherwise status: String) -> String {
        guard pendingCreates?.contains(id) == true else { return status }
        return status == "duplicate" ? "duplicate" : "unresolved"
    }

    var rules: [SortRule]?
    var pendingOnly: Bool?
    var source = ""
    var targets: [String] = []
    var notify = false
    var preferences: [String: String]?
    var reviewedToday: [String: Date]?
    var links: [String: Link] = [:]

    func preferenceKey(title: String, target: String) -> String {
        digest(source, target, title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    mutating func recordPreference(title: String, target: String, action: String) {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Finish reading the source before taking mutable access to preferences.
        let key = preferenceKey(title: title, target: target)
        if preferences == nil { preferences = [:] }
        preferences?[key] = action
    }
}

func digest(_ values: String...) -> String {
    let data = Data(values.map { "\($0.utf8.count):\($0)" }.joined().utf8)
    return Data(SHA256.hash(data: data)).base64EncodedString()
}

final class ShareHistory {
    private let file: URL
    private var snapshot: Data?
    private var loaded = false

    init(file: URL) { self.file = file }

    private func read() throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    func load() throws -> Settings {
        loaded = false
        let data = try read()
        let settings = try data.map { try JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        snapshot = data
        loaded = true
        return settings
    }

    func validate() throws {
        guard loaded, try read() == snapshot else {
            throw NSError(domain: "ShareHistory", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "仕分け履歴を再読み込みしてから、もう一度お試しください。"
            ])
        }
    }

    func save(_ settings: Settings) throws {
        try validate()
        let data = try JSONEncoder().encode(settings)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        snapshot = data
    }
}
