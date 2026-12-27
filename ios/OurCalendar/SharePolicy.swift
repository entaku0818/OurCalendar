import Foundation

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
