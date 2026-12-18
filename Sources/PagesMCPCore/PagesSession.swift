import Foundation
import Synchronization

public struct PagesSession: Sendable {
    public let connection: any PagesConnection
    public let eventTimeout: Duration
    private let guardState = GuardBox()

    final class GuardBox: Sendable {
        let state = Mutex<DocumentGuard>(DocumentGuard())
        func withLock<Result: Sendable>(_ body: (inout sending DocumentGuard) -> sending Result) -> sending Result { state.withLock(body) }
    }

    struct DocumentGuard {
        var identifiers: [Int: String] = [:]
    }

    public init(
        connection: any PagesConnection, eventTimeout: Duration = PagesSession.defaultEventTimeout
    ) {
        self.connection = connection
        self.eventTimeout = eventTimeout
    }

    public static let defaultEventTimeout = Duration.seconds(30)

    public static let application = Specifier.application

    @discardableResult
    func send(_ event: ScriptEvent, timeout: Duration? = nil) async throws -> EventValue {
        if event.eventID != PagesTerms.Commands.get.eventID, event.eventID != PagesTerms.Commands.count.eventID {
            try await verifyDocument(of: event)
        }
        return try await connection.send(event, timeout: timeout ?? eventTimeout)
    }

    private static func documentPosition(of specifier: Specifier) -> Int? {
        switch specifier {
        case .application: return nil
        case .element(let kind, .index(let position), .application) where kind == PagesTerms.document: return position
        case .element(_, _, let container), .property(_, let container): return documentPosition(of: container)
        }
    }

    private func verifyDocument(of event: ScriptEvent) async throws {
        var specifiers = [event.subject].compactMap { $0 }
        if case .specifier(let target)? = event.directObject { specifiers.append(target) }
        for parameter in event.parameters {
            switch parameter.value {
            case .insertion(_, let target), .specifier(let target): specifiers.append(target)
            default: break
            }
        }
        guard let position = specifiers.compactMap(Self.documentPosition).first else { return }
        guard let expected = guardState.withLock({ $0.identifiers[position] }) else { return }
        let current = try await connection.send(
            PagesTerms.Commands.get.event(
                direct: .specifier(Specifier.application.element(PagesTerms.document, position).property(PagesTerms.identifier))),
            timeout: eventTimeout)
        guard current.textValue == expected else { throw ToolError.notFound(identifier: expected) }
    }

    func get(_ target: Specifier, asText: Bool = false) async throws -> EventValue {
        try await send(
            PagesTerms.Commands.get.event(
                direct: .specifier(target), asText ? [("as", .type(PagesTerms.unicodeText))] : []))
    }

    func set(_ target: Specifier, to value: EventValue) async throws {
        try await send(PagesTerms.Commands.set.event(direct: .specifier(target), [("to", value)]))
    }

    func count(_ kind: Code, of container: Specifier) async throws -> Int {
        let reply = try await send(
            PagesTerms.Commands.count.event(direct: .specifier(container), [("each", .type(kind))]))
        guard let total = reply.integerValue else {
            throw ToolError.unexpectedReply("a count was expected")
        }
        return total
    }

    func delete(_ target: Specifier) async throws {
        try await send(PagesTerms.Commands.delete.event(direct: .specifier(target)))
    }

    func make(
        _ kind: Code, in container: Specifier, next neighbour: (position: Code, to: Specifier)? = nil,
        properties: [RecordField] = [], data: EventValue? = nil
    ) async throws -> EventValue {
        var parameters: [(String, EventValue)] = [("new", .type(kind))]
        if let neighbour { parameters.append(("at", .insertion(position: neighbour.position, of: neighbour.to))) }
        if let data { parameters.append(("with data", data)) }
        if !properties.isEmpty { parameters.append(("with properties", .record(properties))) }
        let event = PagesTerms.Commands.make.event(parameters, subject: container)
        guard container != .application else { return try await send(event) }
        let before = try await count(kind, of: container)
        let reply = try await send(event)
        guard try await count(kind, of: container) > before else { throw ToolError.nothingMade }
        return reply
    }

    func documentIdentifiers() async throws -> [String] {
        let reply = try await get(
            Specifier.application.every(PagesTerms.document).property(PagesTerms.identifier))
        return (reply.listValue ?? []).compactMap(\.textValue)
    }

    func document(_ identifier: String, expecting expectedName: String? = nil) async throws -> DocumentHandle {
        let identifiers = try await documentIdentifiers()
        guard let position = identifiers.firstIndex(of: identifier) else {
            throw ToolError.notFound(identifier: identifier)
        }
        let specifier = Specifier.application.element(PagesTerms.document, position + 1)
        let name = try await get(specifier.property(PagesTerms.name)).textValue ?? ""
        if let expectedName, !DocumentHandle.sameName(expectedName, name) {
            throw ToolError.nameMismatch(expected: expectedName, present: name, identifier: identifier)
        }
        guardState.withLock { $0.identifiers[position + 1] = identifier }
        return DocumentHandle(specifier: specifier, identifier: identifier, name: name)
    }

    func readEach(_ code: Code, of elements: Specifier, asText: Bool = false) async throws -> [EventValue] {
        let reply = try await get(elements.property(code), asText: asText)
        return reply.listValue ?? [reply]
    }

    func readProperties(
        _ definitions: [PropertyDefinition], of target: Specifier
    ) async throws -> [String: EventValue] {
        var values: [String: EventValue] = [:]
        for definition in definitions {
            do {
                values[definition.name] = try await get(
                    target.property(definition.code), asText: definition.isRichText)
            } catch let failure as EventFailure where !failure.pagesIsLost {
                values[definition.name] = .missing
            }
        }
        return values
    }
}

extension PropertyDefinition {
    var isRichText: Bool {
        if case .richText = kind { return true }
        return false
    }
}

public struct DocumentHandle: Sendable {
    let specifier: Specifier
    let identifier: String
    let name: String

    var value: Value { ["id": .string(identifier), "name": .string(name)] }
    var touched: TouchedObject { TouchedObject(name: name.isEmpty ? "(unnamed document)" : name, identifier: identifier) }

    static func sameName(_ first: String, _ second: String) -> Bool {
        func folded(_ text: String) -> String {
            let plain = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return plain.hasSuffix(".pages") ? String(plain.dropLast(6)).trimmingCharacters(in: .whitespaces) : plain
        }
        return folded(first) == folded(second)
    }
}
