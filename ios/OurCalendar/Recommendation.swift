import Foundation

struct Suggestion: Equatable {
    let score: Int
    let reason: String
    var timeOnly = false
}

struct Candidate {
    let id: String
    let series: String?
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let previous: [String]

    enum Assessment: Equatable {
        case skip
        case recommend(Suggestion)
        case uncertain(Suggestion?)
    }

    func assess(now: Date, calendar: Calendar) -> Assessment {
        guard end > now else { return .skip }
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: start)).day ?? 0
        let hour = calendar.component(.hour, from: start)
        let weekend = calendar.isDateInWeekend(start)
        let evening = !allDay && (hour >= 18 || calendar.component(.hour, from: end) >= 19)
        func matches(_ terms: [String]) -> Bool {
            terms.contains { title.localizedCaseInsensitiveContains($0) }
        }
        // An all-day event ends at exclusive midnight.
        let overnight = !calendar.isDate(start, inSameDayAs: end.addingTimeInterval(-1))
        let trip = matches(["出張","旅行","帰省","宿泊","泊まり","遠征","フライト","flight","business trip"])
        guard days < 7 || trip || overnight else { return .skip }
        if !previous.isEmpty && previous.allSatisfy({ $0 == "private" }) { return .skip }
        let soon = days < 2 ? 12 : 0
        if matches(["通院","歯医者","歯科","診察","検診","病院","健診","健康診断","クリニック"]) {
            return .recommend(Suggestion(score: 74 + soon, reason: "受診の予定は時間だけ知らせると調整しやすくなります", timeOnly: true))
        }
        if trip || overnight {
            return .recommend(Suggestion(score: days < 7 ? 95 : 77,
                reason: "遠出や日をまたぐ予定は早めに相談できると安心です"))
        }
        if previous.contains("detail") || previous.contains("busy") {
            return .recommend(Suggestion(score: 79 + soon, reason: "以前も同じ件名の予定を共有しています",
                                         timeOnly: previous.contains("busy")))
        }
        if matches(["飲み会","忘年会","新年会","会食","歓送迎会","懇親会","送迎","お迎え","保護者会","結婚式","観戦"]) {
            return .recommend(Suggestion(score: 85 + soon, reason: "食事や外出、家族の予定と重なる可能性があります"))
        }
        if matches(["作業時間","集中時間","昼休み","リマインダー","focus time","ブロック"]) { return .skip }
        if !weekend && !evening && matches(["定例","朝会","会議","1on1","1:1","mtg","meeting","standup","ミーティング"]) {
            return .skip
        }
        if weekend || evening {
            return .uncertain(Suggestion(score: 54 + soon, reason: weekend
                ? "週末の予定を一緒に調整できそうです" : "夕食や帰宅時間に影響する可能性があります", timeOnly: true))
        }
        if series != nil { return .skip }
        return .uncertain(nil)
    }

    static func shortlist(_ candidates: [Self]) -> [Self] {
        var seen = Set<String>()
        return candidates.sorted { $0.start < $1.start }.filter {
            guard let series = $0.series else { return true }
            return seen.insert(series).inserted
        }
    }

    static func ranked(_ candidates: [Self], suggestions: [String: Suggestion], limit: Int) -> [Self] {
        let sorted = candidates.filter { suggestions[$0.id] != nil }.sorted {
            let a = suggestions[$0.id]?.score ?? 0
            let b = suggestions[$1.id]?.score ?? 0
            return a == b ? $0.start < $1.start : a > b
        }
        return Array(sorted.prefix(max(0, limit)))
    }
}
