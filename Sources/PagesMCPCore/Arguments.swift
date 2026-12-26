import Foundation

public enum Container: Sendable, Equatable {
    case document
    case section(Int)
    case page(Int)

    public var label: String {
        switch self {
        case .document: return "document"
        case .section(let number): return "section \(number)"
        case .page(let number): return "page \(number)"
        }
    }
}

public final class Arguments {
    private let values: [String: Value]

    public private(set) var notices: [String] = []

    private let access: AccessFolders

    public init(_ values: [String: Value]?, access: AccessFolders = AccessFolders()) {
        self.values = values ?? [:]
        self.access = access
    }

    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }

    public func has(_ name: String) -> Bool { given(name) != nil }

    func rawValue(_ name: String) -> Value? { given(name) }

    private func text(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        return text
    }

    public func requiredString(_ name: String) throws -> String {
        guard let raw = try text(name) else { throw ToolError.missingArgument(name) }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ToolError.badArgument(name: name, reason: "it is empty") }
        return trimmed
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = try text(name) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func verbatim(_ name: String) throws -> String? {
        try text(name)
    }

    public func path(_ name: String, forNewFile: Bool = false) throws -> String? {
        guard let raw = try optionalString(name) else { return nil }
        let expanded = UserHome.expandingTilde(in: raw)
        guard expanded.hasPrefix("/") else {
            throw ToolError.badArgument(
                name: name, reason: "an absolute path was expected, got \"\(ToolStandard.echo(raw))\"")
        }
        let folders = forNewFile ? [access.downloads] : access.readable
        do {
            return try FinderAlias.following(expanded, includingLast: !forNewFile) { original in
                FinderAlias.processCanRead(original) && folders.contains { access.holds(original, in: $0) }
            }
        } catch let problem as FinderAlias.Problem {
            throw ToolError.aliasNotFollowed(problem)
        }
    }

    public func requiredPath(_ name: String, forNewFile: Bool = false) throws -> String {
        guard let path = try path(name, forNewFile: forNewFile) else { throw ToolError.missingArgument(name) }
        return path
    }

    public func bool(_ name: String, default fallback: Bool = false) throws -> Bool {
        guard let raw = given(name) else { return fallback }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }

    public func optionalBool(_ name: String) throws -> Bool? {
        guard given(name) != nil else { return nil }
        return try bool(name)
    }

    public func wholeNumber(_ name: String) throws -> Int? {
        guard let raw = given(name) else { return nil }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return number
    }

    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws -> Int {
        guard let number = try wholeNumber(name) else { return fallback }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    public func optionalInt(_ name: String, in range: ClosedRange<Int>) throws -> Int? {
        guard let number = try wholeNumber(name) else { return nil }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    public func optionalReal(_ name: String, in range: ClosedRange<Double>) throws -> Double? {
        guard let raw = given(name) else { return nil }
        guard let number = raw.doubleValue else {
            throw ToolError.badArgument(name: name, reason: "a number was expected")
        }
        let used = min(max(number, range.lowerBound), range.upperBound)
        if used != number {
            notices.append(Notice.adjusted(argument: name, asked: number, range: range, used: used))
        }
        return used
    }

    public func optionalDate(_ name: String) throws -> Date? {
        guard let raw = try verbatim(name) else { return nil }
        guard let moment = Format.parseDate(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw ToolError.badArgument(
                name: name, reason: "expected a date that exists, as \(Format.dateForms), got \"\(ToolStandard.echo(raw))\"")
        }
        return moment
    }

    public func number(_ name: String) throws -> Int? {
        guard let number = try wholeNumber(name) else { return nil }
        guard number >= 1 else {
            throw ToolError.badArgument(name: name, reason: "numbering starts at 1, got \(number)")
        }
        return number
    }

    public func columnNumber(_ name: String) throws -> Int {
        guard let raw = rawValue(name) else { throw ToolError.missingArgument(name) }
        if let number = raw.intValue {
            guard number >= 1 else { throw ToolError.badArgument(name: name, reason: "numbering starts at 1, got \(number)") }
            return number
        }
        let text = (raw.stringValue ?? "").trimmingCharacters(in: .whitespaces)
        if let number = Int(text), number >= 1 { return number }
        guard let range = CellRange(text + "1"), range.firstColumn == range.lastColumn, text.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            throw ToolError.badArgument(name: name, reason: "expected a column letter such as \"B\" or a number from 1, got \"\(ToolStandard.echo(text))\"")
        }
        return range.firstColumn
    }

    public func requiredNumber(_ name: String) throws -> Int {
        guard let number = try number(name) else { throw ToolError.missingArgument(name) }
        return number
    }

    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: Configuration.offsetRange)
        )
    }

    public func window() throws -> (characterOffset: Int, maxCharacters: Int) {
        (
            try int("character_offset", default: 0, in: Configuration.offsetRange),
            try int(
                "max_characters", default: Configuration.defaultMaxCharacters,
                in: Configuration.maxCharactersRange)
        )
    }

    public func choice(_ name: String, in enumeration: Enumeration) throws -> (name: String, code: Code)? {
        guard let raw = try optionalString(name) else { return nil }
        guard let code = enumeration.code(for: raw) else {
            throw ToolError.badArgument(
                name: name,
                reason: "expected one of \(enumeration.names.joined(separator: ", ")), got \"\(ToolStandard.echo(raw))\"")
        }
        return (raw, code)
    }

    public func requiredChoice(_ name: String, in enumeration: Enumeration) throws -> (name: String, code: Code) {
        guard let picked = try choice(name, in: enumeration) else { throw ToolError.missingArgument(name) }
        return picked
    }

    public func container() throws -> Container {
        let section = try number("section")
        let page = try number("page")
        switch (section, page) {
        case (nil, nil): return .document
        case (let number?, nil): return .section(number)
        case (nil, let number?): return .page(number)
        case (.some, .some):
            throw ToolError.badArgument(name: "page", reason: "give 'section' or 'page', not both")
        }
    }

    public func itemClass(_ name: String, among allowed: [ItemClass] = ItemClass.allCases) throws -> ItemClass? {
        guard let raw = try optionalString(name) else { return nil }
        guard let itemClass = ItemClass(rawValue: raw), allowed.contains(itemClass) else {
            throw ToolError.badArgument(
                name: name,
                reason: "expected one of \(allowed.map(\.rawValue).joined(separator: ", ")), got \"\(ToolStandard.echo(raw))\"")
        }
        return itemClass
    }

    public func textClass(_ name: String) throws -> TextClass {
        guard let raw = try optionalString(name) else { throw ToolError.missingArgument(name) }
        guard let textClass = TextClass(rawValue: raw) else {
            throw ToolError.badArgument(
                name: name,
                reason: "expected one of \(TextClass.allCases.map(\.rawValue).joined(separator: ", ")), got \"\(ToolStandard.echo(raw))\"")
        }
        return textClass
    }

    public func cellRange(_ name: String) throws -> CellRange {
        let raw = try requiredString(name)
        guard let range = CellRange(raw) else {
            throw ToolError.badArgument(
                name: name, reason: "expected a cell or a range such as \"B2\" or \"A1:C9\", got \"\(ToolStandard.echo(raw))\"")
        }
        return range
    }

    public func optionalCellRange(_ name: String) throws -> CellRange? {
        guard has(name) else { return nil }
        return try cellRange(name)
    }

    public func eventValue(for definition: PropertyDefinition, argument name: String) throws -> EventValue? {
        guard let raw = given(name) else { return nil }
        switch definition.kind {
        case .integer(let range):
            guard let number = try wholeNumber(name) else { return nil }
            return .integer(ToolStandard.clamp(number, to: range, argument: name, notices: &notices))
        case .real(let range):
            return try optionalReal(name, in: range).map(EventValue.real)
        case .boolean:
            return .boolean(try bool(name))
        case .text, .richText:
            guard let text = try verbatim(name) else { return nil }
            return .text(text)
        case .fileOrText:
            return .file(try requiredPath(name))
        case .file:
            return .file(try requiredPath(name))
        case .choice(let enumeration):
            return try choice(name, in: enumeration).map { .enumerated($0.code) }
        case .point:
            guard let pair = raw.arrayValue, pair.count == 2,
                let first = pair[0].doubleValue, let second = pair[1].doubleValue
            else { throw ToolError.badArgument(name: name, reason: "a list of two numbers was expected") }
            return .list([.real(first), .real(second)])
        case .rectangle:
            guard let corners = raw.arrayValue, corners.count == 4,
                let numbers = Optional(corners.compactMap(\.doubleValue)), numbers.count == 4
            else { throw ToolError.badArgument(name: name, reason: "a list of four numbers (left, top, right, bottom) was expected") }
            return .list(numbers.map(EventValue.real))
        case .color:
            guard let triple = raw.arrayValue, triple.count == 3,
                let parts = Optional(triple.compactMap(\.intValue)), parts.count == 3
            else {
                throw ToolError.badArgument(
                    name: name, reason: "a list of three whole numbers from 0 to 65535 was expected")
            }
            let range = 0...65_535
            return .list(
                parts.enumerated().map { position, part in
                    .integer(ToolStandard.clamp(part, to: range, argument: "\(name)[\(position)]", notices: &notices))
                })
        }
    }

    public func assignments(
        for definitions: [PropertyDefinition], creating: Bool = false
    ) throws -> [(definition: PropertyDefinition, value: EventValue)] {
        try definitions.compactMap { definition in
            guard creating ? definition.creatable : definition.writable else { return nil }
            return try eventValue(for: definition, argument: definition.name).map { (definition, $0) }
        }
    }
}

extension Arguments {
    func verbatimValue(_ name: String) throws -> Value {
        guard let raw = rawValue(name) else { throw ToolError.missingArgument(name) }
        return raw
    }
}
