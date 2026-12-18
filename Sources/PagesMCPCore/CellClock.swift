import Foundation

struct CellClock: Sendable {
    let zone: TimeZone
    let now: Date

    init(zone: TimeZone = .current, now: Date = Date()) {
        self.zone = zone
        self.now = now
    }

    private var offsetPagesUses: TimeInterval { TimeInterval(zone.secondsFromGMT(for: now)) }

    func sent(for wanted: Date) -> Date {
        wanted.addingTimeInterval(TimeInterval(zone.secondsFromGMT(for: wanted)) - offsetPagesUses)
    }

    func shown(by answered: Date) -> Date {
        var universal = Calendar(identifier: .gregorian)
        universal.timeZone = TimeZone(secondsFromGMT: 0) ?? zone
        var local = universal
        local.timeZone = zone
        let wall = universal.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: answered.addingTimeInterval(offsetPagesUses))
        return local.date(from: wall) ?? answered
    }
}
