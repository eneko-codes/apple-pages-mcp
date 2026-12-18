import Foundation

enum Format {

    static func json(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    static func date(_ date: Date, in zone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        return formatter.string(from: date)
    }

    static let dateForms = "2026-08-12 (midnight starting that day), 2026-08-12T09:00 (this Mac's time zone) or 2026-08-12T09:00:00+02:00"

    static func parseDate(_ text: String, in zone: TimeZone = .current) -> Date? {
        localDate(text, in: zone) ?? absoluteDate(text)
    }

    private static func localDate(_ text: String, in zone: TimeZone) -> Date? {
        guard let parts = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2})(?::(\d{2}))?)?/)?.output else { return nil }
        let asked = DateComponents(
            year: Int(parts.1), month: Int(parts.2), day: Int(parts.3), hour: parts.4.flatMap { Int($0) } ?? 0,
            minute: parts.5.flatMap { Int($0) } ?? 0, second: parts.6.flatMap { Int($0) } ?? 0)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let moment = calendar.date(from: asked) else { return nil }
        let found = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: moment)
        return found == asked ? moment : nil
    }

    private static func absoluteDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let moment = formatter.date(from: text) ?? { () -> Date? in
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: text)
        }() else { return nil }
        guard let zone = zone(endingWith: text) else { return nil }
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        return formatter.string(from: moment).prefix(19) == text.prefix(19) ? moment : nil
    }

    private static func zone(endingWith text: String) -> TimeZone? {
        if text.hasSuffix("Z") { return TimeZone(secondsFromGMT: 0) }
        let tail = text.suffix(6)
        guard tail.count == 6, let sign = tail.first, sign == "+" || sign == "-",
            let hours = Int(tail.dropFirst().prefix(2)), let minutes = Int(tail.suffix(2))
        else { return nil }
        return TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * (hours * 3600 + minutes * 60))
    }

    static func value(_ event: EventValue, kind: Kind? = nil) -> Value {
        switch event {
        case .missing: return .null
        case .boolean(let flag): return .bool(flag)
        case .integer(let number): return .int(number)
        case .real(let number): return number == number.rounded() && abs(number) < 1e15 ? .int(Int(number)) : .double(number)
        case .text(let text): return .string(text)
        case .date(let moment): return .string(date(moment))
        case .file(let path): return .string(path)
        case .type(let code), .enumerated(let code):
            if case .choice(let enumeration)? = kind, let name = enumeration.name(for: code) { return .string(name) }
            return .string(code.description)
        case .list(let items): return .array(items.map { value($0, kind: nil) })
        case .record(let fields):
            return .object(Swift.Dictionary(fields.map { ($0.key.description, value($0.value)) }, uniquingKeysWith: { first, _ in first }))
        case .specifier(let specifier): return specifier.lastIndex.map(Value.int) ?? .null
        case .insertion: return .null
        }
    }

    static func clip(_ text: String, width: Int) -> (text: String, clipped: Bool) {
        text.count > width ? (String(text.prefix(width)), true) : (text, false)
    }

    static func properties(
        _ definitions: [PropertyDefinition], _ values: [String: EventValue], textWidth: Int = Configuration.objectTextWidth,
        clipped: inout Bool
    ) -> [String: Value] {
        var fields: [String: Value] = [:]
        for definition in definitions {
            guard let raw = values[definition.name] else { continue }
            if definition.isRichText, case .text(let text) = raw {
                let cut = clip(text, width: textWidth)
                clipped = clipped || cut.clipped
                fields[definition.name] = .string(cut.text)
            } else {
                fields[definition.name] = value(raw, kind: definition.kind)
            }
        }
        return fields
    }
}
