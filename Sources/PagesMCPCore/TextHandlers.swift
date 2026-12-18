import Foundation

extension PageTools {

    func textHolder(_ arguments: Arguments, document: Specifier) async throws -> Specifier {
        let container = try await containerSpecifier(try arguments.container(), in: document)
        if let itemClass = try arguments.itemClass("itemClass", among: [.shape, .textItem]) {
            let item = try await itemSpecifier(itemClass, try arguments.requiredNumber("itemIndex"), in: container)
            return item.property(PagesTerms.objectText)
        }
        if arguments.has("itemIndex") {
            throw ToolError.badArgument(name: "itemIndex", reason: "it needs 'itemClass'")
        }
        return container.property(PagesTerms.bodyText)
    }

    func textProperties(of element: Specifier, textClass: TextClass) async throws -> [String: Value] {
        let values = try await session.readProperties(textClass.properties, of: element)
        var clipped = false
        return Format.properties(textClass.properties, values, clipped: &clipped)
    }

    func textPlace(_ arguments: Arguments) throws -> String {
        let container = try arguments.container()
        guard let itemClass = try arguments.itemClass("itemClass", among: [.shape, .textItem]) else {
            return "body text of the \(container.label)"
        }
        let index = try arguments.requiredNumber("itemIndex")
        return "object text of \(itemClass.rawValue) \(index) in the \(container.label)"
    }

    func listText(_ arguments: Arguments) async throws -> Reply {
        let textClass = try arguments.textClass("class")
        let page = try arguments.page(defaultLimit: Configuration.defaultTextRowLimit, limits: Configuration.textRowLimitRange)
        let place = try textPlace(arguments)
        let single = try arguments.number("index")
        if single != nil, arguments.has("limit") || arguments.has("offset") {
            throw ToolError.badArgument(name: "index", reason: "it reads one element; limit and offset page a listing, so give one or the other")
        }
        let window = try arguments.window()
        let handle = try await documentTarget(arguments)
        let holder = try await textHolder(arguments, document: handle.specifier)
        let total = try await session.count(textClass.code, of: holder)
        if let single {
            let element = try await existing(textClass.code, single, in: holder, name: textClass.rawValue)
            let whole = try await session.get(element, asText: true).textValue ?? ""
            var row = try await textProperties(of: element, textClass: textClass)
            row["index"] = .int(single)
            let rendered = ToolStandard.fitting(window.maxCharacters) { size in
                let cut = ToolStandard.window(of: whole, characterOffset: window.characterOffset, maxCharacters: size)
                var shown = row
                shown["text"] = .string(cut.text)
                let fields: [String: Value] = [
                    "document": handle.value, "place": .string(place), "class": .string(textClass.rawValue), "element": .object(shown),
                ]
                return ToolStandard.withNotices(arguments.notices + [cut.notice].compactMap { $0 }, Format.json(.object(fields)))
            }
            return Reply(text: rendered, objects: [handle.touched], count: 1)
        }
        let deadline = ContinuousClock.now + readBudget
        var rows: [Value] = []
        var clippedAny = false
        var stopped = false
        for number in (page.offset + 1)...max(page.offset + 1, min(total, page.offset + page.limit)) where number <= total {
            if ContinuousClock.now > deadline { stopped = true; break }
            let element = holder.element(textClass.code, number)
            let text = try await session.get(element, asText: true).textValue ?? ""
            let cut = Format.clip(text, width: Configuration.rowFieldWidth)
            clippedAny = clippedAny || cut.clipped
            var row = try await textProperties(of: element, textClass: textClass)
            row["index"] = .int(number)
            row["text"] = .string(cut.text)
            rows.append(.object(row))
        }
        var notices = arguments.notices
        if stopped { notices.append(Notice.partial(after: rows.count, things: "elements", narrowBy: "limit")) }
        if clippedAny { notices.append(Notice.clipped(field: "text", width: Configuration.rowFieldWidth, tool: "pages_list_text (argument index)")) }
        let text = ToolStandard.fitting(rows.count) { size in
            let shown = Array(rows.prefix(size))
            let position = Notice.page(offset: page.offset, count: shown.count, total: total, things: "elements")
            let fields: [String: Value] = [
                "document": handle.value, "place": .string(place), "class": .string(textClass.rawValue), "elements": .array(shown),
            ]
            return ToolStandard.withNotices(notices + [position].compactMap { $0 }, Format.json(.object(fields)))
        }
        return Reply(text: text, objects: [handle.touched], count: rows.count)
    }

    func textElement(_ arguments: Arguments, in handle: DocumentHandle) async throws -> (element: Specifier, textClass: TextClass, index: Int) {
        let textClass = try arguments.textClass("class")
        let index = try arguments.requiredNumber("index")
        let holder = try await textHolder(arguments, document: handle.specifier)
        return (try await existing(textClass.code, index, in: holder, name: textClass.rawValue), textClass, index)
    }

    func updateText(_ arguments: Arguments) async throws -> Reply {
        let newText = try arguments.verbatim("text")
        let textClass = try arguments.textClass("class")
        if textClass != .placeholderText, arguments.has(PagesTerms.placeholderTag.name) {
            throw ToolError.badArgument(name: PagesTerms.placeholderTag.name, reason: "only a placeholderText has a tag")
        }
        let assignments = try arguments.assignments(for: textClass.properties)
        guard newText != nil || !assignments.isEmpty else {
            throw ToolError.badArgument(name: "text", reason: "give text, font, size, color or, for a placeholderText, tag; nothing was asked to change")
        }
        let place = try textPlace(arguments)
        let handle = try await documentTarget(arguments, named: true)
        let target = try await textElement(arguments, in: handle)
        if let newText { try await session.set(target.element, to: .text(newText)) }
        for assignment in assignments {
            try await session.set(target.element.property(assignment.definition.code), to: assignment.value)
        }
        var row = try await textProperties(of: target.element, textClass: target.textClass)
        let text = try await session.get(target.element, asText: true).textValue ?? ""
        let cut = Format.clip(text, width: Configuration.rowFieldWidth)
        row["text"] = .string(cut.text)
        row["index"] = .int(target.index)
        row["place"] = .string(place)
        let notice = cut.clipped ? [Notice.clipped(field: "text", width: Configuration.rowFieldWidth, tool: "pages_list_text (argument index)")] : []
        let label = Label(target.textClass.rawValue, target.index, text: Format.clip(text, width: Configuration.labelWidth).text)
        return reply(handle, label, row, notices: arguments.notices + notice)
    }

    func deleteText(_ arguments: Arguments) async throws -> Reply {
        let place = try textPlace(arguments)
        let handle = try await documentTarget(arguments, named: true)
        let target = try await textElement(arguments, in: handle)
        guard target.textClass != .placeholderText else {
            throw ToolError.badArgument(name: "class", reason: "Pages deletes paragraphs, words and characters; use pages_update_text on a placeholder")
        }
        let text = try await session.get(target.element, asText: true).textValue ?? ""
        try await session.delete(target.element)
        let cut = Format.clip(text, width: Configuration.objectTextWidth)
        let label = Label(target.textClass.rawValue, target.index, text: Format.clip(text, width: Configuration.labelWidth).text)
        return reply(
            handle, label, ["deleted": .string(cut.text), "index": .int(target.index), "place": .string(place)],
            notices: cut.clipped ? [Notice.cutForGood(limit: Configuration.objectTextWidth, total: text.count)] : [])
    }

    func createPage(_ arguments: Arguments) async throws -> Reply {
        try await createElement(arguments, kind: PagesTerms.page, label: "page", counted: "pages")
    }

    func createSection(_ arguments: Arguments) async throws -> Reply {
        try await createElement(arguments, kind: PagesTerms.section, label: "section", counted: "sections")
    }

    private func createElement(_ arguments: Arguments, kind: Code, label: String, counted: String) async throws -> Reply {
        let handle = try await documentTarget(arguments)
        _ = try await session.make(kind, in: handle.specifier)
        let total = try await session.count(kind, of: handle.specifier)
        return reply(handle, Label(label, total), [counted: .int(total)], notices: arguments.notices)
    }
}
