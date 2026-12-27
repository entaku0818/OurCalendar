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
