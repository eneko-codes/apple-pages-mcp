import Foundation
import Synchronization

@testable import PagesMCPCore

func describe(_ specifier: Specifier) -> String {
    switch specifier {
    case .application:
        return "app"
    case .property(let code, let container):
        return "\(describe(container)).\(code)"
    case .element(let kind, let selector, let container):
        let chosen: String
        switch selector {
        case .index(let position): chosen = "[\(position)]"
        case .all: chosen = "[*]"
        case .name(let name): chosen = "[\"\(name)\"]"
        case .other(let form): chosen = "[\(form)]"
        }
        return "\(describe(container)).\(kind)\(chosen)"
    }
}

final class FakePagesConnection: PagesConnection, @unchecked Sendable {
    private let state = Mutex<State>(State())

    struct State {
        var events: [ScriptEvent] = []
        var makesNothing = false
        var answers: [String: EventValue] = [:]
        var failures: [String: EventFailure] = [:]
        var availability = PagesAvailability.ready
        var onEvent: (@Sendable (ScriptEvent) -> EventValue?)?

        func countingWhatWasMade(_ value: EventValue, for event: ScriptEvent) -> EventValue {
            guard event.eventID == "cnte", case .integer(let total) = value, case .specifier(let container)? = event.directObject,
                !makesNothing
            else { return value }
            let made = events.filter { $0.eventID == "crel" && $0.subject == container && $0.parameter("kocl") == event.parameter("kocl") }
            return .integer(total + made.count)
        }
    }

    func makeNothing() { state.withLock { $0.makesNothing = true } }

    var events: [ScriptEvent] { state.withLock { $0.events } }

    func answer(_ path: String, _ value: EventValue) { state.withLock { $0.answers[path] = value } }
    func fail(_ path: String, _ failure: EventFailure) { state.withLock { $0.failures[path] = failure } }
    func setAvailability(_ value: PagesAvailability) { state.withLock { $0.availability = value } }
    func react(_ handler: @escaping @Sendable (ScriptEvent) -> EventValue?) { state.withLock { $0.onEvent = handler } }

    func availability() -> PagesAvailability { state.withLock { $0.availability } }

    func key(_ event: ScriptEvent) -> String {
        guard case .specifier(let target)? = event.directObject else { return "\(event.eventClass)\(event.eventID)" }
        let verb = event.eventID == "getd" ? "get" : event.eventID == "cnte" ? "count" : "\(event.eventID)"
        return "\(verb) \(describe(target))"
    }

    func send(_ event: ScriptEvent, timeout: Duration) async throws -> EventValue {
        let outcome: (EventValue?, EventFailure?) = state.withLock { state in
            state.events.append(event)
            if event.eventID == "crel", event.subject == nil { return (nil, EventFailure(number: -1700, message: nil)) }
            if let reaction = state.onEvent, let value = reaction(event) { return (state.countingWhatWasMade(value, for: event), nil) }
            let name = key(event)
            if let failure = state.failures[name] { return (nil, failure) }
            return (state.answers[name], nil)
        }
        if let failure = outcome.1 { throw failure }
        return outcome.0 ?? .missing
    }

    func sent(_ name: String) -> [ScriptEvent] { events.filter { key($0) == name } }
}

struct FakeFiles: FileInspector {
    var states: [String: FileState]

    func hasDraftMark(atPath path: String) -> Bool? { false }
    func clearDraftMark(atPath path: String) -> Bool { true }
    func state(atPath path: String) throws -> FileState? { states[path] }
}

final class MutableFiles: FileInspector, @unchecked Sendable {
    private let table = Mutex<[String: FileState]>(["/Users/user/Downloads": FileState(modified: nil, size: 0, inode: 1)])
    private let drafts = Mutex<Set<String>>([])
    private let unreadable = Mutex<Set<String>>([])

    func markDraft(_ path: String) { drafts.withLock { _ = $0.insert(path) } }
    private let stuck = Mutex<Set<String>>([])
    func markStuck(_ path: String) { stuck.withLock { _ = $0.insert(path) } }
    func clearDraftMark(atPath path: String) -> Bool {
        if stuck.withLock({ $0.contains(path) }) { return false }
        drafts.withLock { _ = $0.remove(path) }
        return true
    }

    func markUnreadable(_ path: String) { unreadable.withLock { _ = $0.insert(path) } }
    func hasDraftMark(atPath path: String) -> Bool? {
        unreadable.withLock { $0.contains(path) } ? nil : drafts.withLock { $0.contains(path) }
    }

    func put(_ path: String, _ state: FileState?) { table.withLock { $0[path] = state } }
    func state(atPath path: String) throws -> FileState? { table.withLock { $0[path] } }
}

struct ToolResult {
    let text: String
    let isError: Bool
    let objects: [TouchedObject]
    let failure: String?
    let count: Int
}

func call(
    _ name: String, _ arguments: [String: Value] = [:], connection: FakePagesConnection = FakePagesConnection(),
    files: any FileInspector = MutableFiles(), timeout: Duration = .seconds(5), readBudget: Duration = .seconds(5)) async -> ToolResult {
    let tools = PageTools(connection: connection, files: files, folders: ChosenFolders(paths: ["/Users/user/Downloads"], canWrite: true), timeout: timeout, readBudget: readBudget)
    let output = await tools.handle(ToolCall(name: name, arguments: arguments)).withinTheStandard()
    return ToolResult(text: output.text, isError: output.isError, objects: output.objects, failure: output.failure, count: output.count)
}

enum Fixtures {
    static let documentName = "Report"

    static func oneDocument(_ connection: FakePagesConnection, id: String = "DOC-1", name: String = documentName) {
        connection.answer("get app.docu[*].ID  ", .list([.text(id)]))
        connection.answer("get app.docu[1].ID  ", .text(id))
        connection.answer("get app.docu[1].pnam", .text(name))
    }

    static let document = "app.docu[1]"
}
