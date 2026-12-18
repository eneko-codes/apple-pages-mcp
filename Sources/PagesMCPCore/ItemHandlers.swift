import Foundation

extension PageTools {

    func clipNotice(_ clipped: Bool) -> [String] {
        clipped ? [Notice.clipped(field: "objectText", width: Configuration.objectTextWidth, tool: "pages_get_item")] : []
    }

    func itemContainer(_ arguments: Arguments, document: Specifier) async throws -> Specifier {
        try await containerSpecifier(try arguments.container(), in: document)
    }

    func itemRow(
        _ itemClass: ItemClass, _ index: Int, _ item: Specifier, listing: Bool, textWidth: Int = Configuration.objectTextWidth,
        clipped: inout Bool
    ) async throws -> [String: Value] {
        var definitions = itemClass.properties
        if listing {
            let listed = ItemClass.listedProperties + ItemClass.namingProperties
            definitions = definitions.filter { listed.contains($0.name) || (itemClass == .table && $0.name != "locked" && !["position", "width", "height"].contains($0.name)) }
        }
        let values = try await session.readProperties(definitions, of: item)
        var row = Format.properties(definitions, values, textWidth: textWidth, clipped: &clipped)
        if listing, case .string(let description)? = row["description"] {
            let cut = Format.clip(description, width: textWidth)
            clipped = clipped || cut.clipped
            row["description"] = .string(cut.text)
        }
        row["class"] = .string(itemClass.rawValue)
        row["index"] = .int(index)
        return row
    }

    func itemLabel(_ itemClass: ItemClass, _ index: Int, _ item: Specifier) async -> Label {
        func read(_ code: Code, asText: Bool = false) async -> String? {
            let value = try? await session.get(item.property(code), asText: asText)
            return value?.textValue.map { Format.clip($0, width: Configuration.labelWidth).text }
        }
        switch itemClass {
        case .table: return Label(itemClass.rawValue, index, name: await read(PagesTerms.name))
        case .shape, .textItem: return Label(itemClass.rawValue, index, text: await read(PagesTerms.objectText, asText: true))
        case .image: return Label(itemClass.rawValue, index, text: await read(PagesTerms.imageDescription))
        default: return Label(itemClass.rawValue, index)
        }
    }

    func listItems(_ arguments: Arguments) async throws -> Reply {
        let only = try arguments.itemClass("class")
        let page = try arguments.page(defaultLimit: Configuration.defaultItemLimit, limits: Configuration.itemLimitRange)
        let handle = try await documentTarget(arguments)
        let container = try await itemContainer(arguments, document: handle.specifier)
        var counts: [(ItemClass, Int)] = []
        for itemClass in only.map({ [$0] }) ?? ItemClass.allCases {
            counts.append((itemClass, try await session.count(itemClass.code, of: container)))
        }
        let total = counts.reduce(0) { $0 + $1.1 }
        var rows: [Value] = []
        var position = 0
        let deadline = ContinuousClock.now + readBudget
        var stopped = false
        var clippedAny = false
        scan: for (itemClass, count) in counts {
            for index in stride(from: 1, through: count, by: 1) {
                position += 1
                guard position > page.offset else { continue }
                guard rows.count < page.limit else { break scan }
                if ContinuousClock.now > deadline { stopped = true; break scan }
                rows.append(.object(try await itemRow(
                    itemClass, index, container.element(itemClass.code, index), listing: true,
                    textWidth: Configuration.labelWidth, clipped: &clippedAny)))
            }
        }
        var notices = arguments.notices
        if stopped { notices.append(Notice.partial(after: rows.count, things: "items", narrowBy: "limit")) }
        if clippedAny { notices.append(Notice.clipped(field: "objectText and description", width: Configuration.labelWidth, tool: "pages_get_item")) }
        let place = try arguments.container().label
        let text = ToolStandard.fitting(rows.count) { size in
            let shown = Array(rows.prefix(size))
            let position = Notice.page(offset: page.offset, count: shown.count, total: total, things: "items")
            let fields: [String: Value] = ["document": handle.value, "place": .string(place), "items": .array(shown)]
            return ToolStandard.withNotices(notices + [position].compactMap { $0 }, Format.json(.object(fields)))
        }
        return Reply(text: text, objects: [handle.touched], count: rows.count)
    }

    func itemTarget(_ arguments: Arguments, named: Bool = false) async throws -> (
        handle: DocumentHandle, container: Specifier, itemClass: ItemClass, index: Int, item: Specifier, label: Label
    ) {
        let handle = try await documentTarget(arguments, named: named)
        let container = try await itemContainer(arguments, document: handle.specifier)
        guard let itemClass = try arguments.itemClass("class") else { throw ToolError.missingArgument("class") }
        let index = try arguments.requiredNumber("index")
        let item = try await itemSpecifier(itemClass, index, in: container)
        return (handle, container, itemClass, index, item, await itemLabel(itemClass, index, item))
    }

    func getItem(_ arguments: Arguments) async throws -> Reply {
        let window = try arguments.window()
        let target = try await itemTarget(arguments)
        var unused = false
        var row = try await itemRow(target.itemClass, target.index, target.item, listing: false, textWidth: Int.max, clipped: &unused)
        if target.itemClass == .table {
            for reference in [PagesTerms.tableCellRange, PagesTerms.tableSelectionRange] {
                row[reference.name] = (try? await session.get(target.item.property(reference.code).property(PagesTerms.name))).map { Format.value($0) } ?? .null
            }
        }
        let text = row["objectText"]?.stringValue
        let rendered = ToolStandard.fitting(window.maxCharacters) { size in
            var shown = row
            var notices = arguments.notices
            if let text {
                let cut = ToolStandard.window(of: text, characterOffset: window.characterOffset, maxCharacters: size, label: "objectText")
                shown["objectText"] = .string(cut.text)
                if let notice = cut.notice { notices.append(notice) }
            }
            return reply(target.handle, target.label, shown, notices: notices).text
        }
        return Reply(text: rendered, objects: [touched(target.handle, target.label)], count: nil)
    }

    func createItem(_ arguments: Arguments) async throws -> Reply {
        let pageNumber = try arguments.requiredNumber("page")
        guard let itemClass = try arguments.itemClass("class", among: ItemClass.allCases.filter(\.creatable)) else {
            throw ToolError.missingArgument("class")
        }
        let assignments = try arguments.assignments(for: itemClass.properties, creating: true)
        let supplied = Set(ToolCatalog.creationProperties().keys).filter { arguments.has($0) }
        if let name = supplied.subtracting(assignments.map(\.definition.name)).sorted().first {
            throw ToolError.badArgument(name: name, reason: "a \(itemClass.rawValue) cannot be made with a property of that name")
        }
        try requireExistingFiles(assignments)
        let handle = try await documentTarget(arguments)
        let page = try await existing(PagesTerms.page, pageNumber, in: handle.specifier, name: "page")
        let before = try await session.count(itemClass.code, of: page)
        let created = try await session.make(
            itemClass.code, in: page,
            properties: assignments.map { RecordField(itemClass == .image && $0.definition.code == PagesTerms.fileName ? PagesTerms.file : $0.definition.code, $0.value) })
        let index: Int
        if case .specifier(let made) = created, let number = made.lastIndex { index = number } else { index = before + 1 }
        var clipped = false
        let made = page.element(itemClass.code, index)
        let row = try await itemRow(itemClass, index, made, listing: false, clipped: &clipped)
        var fields = row
        fields["page"] = .int(pageNumber)
        return reply(handle, await itemLabel(itemClass, index, made), fields, notices: arguments.notices + clipNotice(clipped))
    }

    func requireExistingFiles(_ assignments: [(definition: PropertyDefinition, value: EventValue)]) throws {
        for assignment in assignments {
            guard case .fileOrText = assignment.definition.kind, case .file(let path) = assignment.value else { continue }
            try requireReadableFolder(path, argument: assignment.definition.name)
            guard try files.exists(atPath: path) else {
                throw ToolError.badArgument(name: assignment.definition.name, reason: "no file is at \"\(ToolStandard.echo(path))\"")
            }
        }
    }

    func updateItem(_ arguments: Arguments) async throws -> Reply {
        guard let itemClass = try arguments.itemClass("class") else { throw ToolError.missingArgument("class") }
        let assignments = try arguments.assignments(for: itemClass.properties)
        let supplied = Set(ToolCatalog.updatableItemProperties().keys).filter { arguments.has($0) }
        let unsupported = supplied.subtracting(assignments.map(\.definition.name)).sorted()
        if let name = unsupported.first {
            throw ToolError.badArgument(name: name, reason: "a \(itemClass.rawValue) has no writable property of that name")
        }
        if itemClass == .table, let name = ["rowCount", "columnCount"].first(where: { arguments.has($0) }) {
            throw ToolError.badArgument(
                name: name,
                reason: "a table's rows and columns are changed with pages_update_table, which asks for confirm=true because lowering them discards cells")
        }
        guard !assignments.isEmpty else {
            throw ToolError.badArgument(name: "class", reason: "give a property to set; nothing was asked to change")
        }
        try requireExistingFiles(assignments)
        let target = try await itemTarget(arguments, named: true)
        for assignment in assignments {
            try await session.set(target.item.property(assignment.definition.code), to: assignment.value)
        }
        var clipped = false
        let row = try await itemRow(target.itemClass, target.index, target.item, listing: false, clipped: &clipped)
        return reply(target.handle, await itemLabel(target.itemClass, target.index, target.item), row, notices: arguments.notices + clipNotice(clipped))
    }

    func deleteItem(_ arguments: Arguments) async throws -> Reply {
        let target = try await itemTarget(arguments, named: true)
        try await session.delete(target.item)
        return reply(
            target.handle, target.label, ["deleted": .string(target.itemClass.rawValue), "index": .int(target.index)],
            notices: arguments.notices)
    }
}
