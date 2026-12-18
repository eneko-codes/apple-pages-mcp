import Foundation

extension PageTools {

    private var windows: Specifier { Specifier.application.every(PagesTerms.window) }

    func windowRow(_ position: Int, _ columns: [String: [EventValue]]) -> [String: Value] {
        var row: [String: Value] = [:]
        for definition in PagesTerms.windowProperties {
            if let values = columns[definition.name], values.indices.contains(position) {
                row[definition.name] = Format.value(values[position], kind: definition.kind)
            }
        }
        return row
    }

    private func columns() async throws -> [String: [EventValue]] {
        var columns: [String: [EventValue]] = [:]
        for definition in PagesTerms.windowProperties {
            do {
                columns[definition.name] = try await session.readEach(definition.code, of: windows)
            } catch let failure as EventFailure where !failure.pagesIsLost {
                continue
            }
        }
        return columns
    }

    private func windowDocument(_ position: Int) async -> Value {
        let window = Specifier.application.element(PagesTerms.window, position + 1).property(PagesTerms.windowDocument.code)
        let name = try? await session.get(window.property(PagesTerms.name))
        let identifier = try? await session.get(window.property(PagesTerms.identifier))
        return .object([
            "id": identifier.map { Format.value($0) } ?? .null, "name": name.map { Format.value($0) } ?? .null,
        ])
    }

    private func touchedWindow(_ row: [String: Value]) -> TouchedObject {
        let document = row["document"]?.objectValue?["name"]?.stringValue
        let title = row["name"]?.stringValue ?? ""
        let name = title.isEmpty ? (document ?? "(unnamed window)") : title
        return TouchedObject(name: name, identifier: row["id"]?.intValue.map { "window \($0)" })
    }

    func listWindows(_ arguments: Arguments) async throws -> Reply {
        let page = try arguments.page(defaultLimit: Configuration.defaultWindowLimit, limits: Configuration.windowLimitRange)
        let columns = try await columns()
        let total = columns["id"]?.count ?? 0
        var rows: [Value] = []
        var listed: [TouchedObject] = []
        for position in page.offset..<max(page.offset, min(total, page.offset + page.limit)) {
            var row = windowRow(position, columns)
            row["document"] = await windowDocument(position)
            rows.append(.object(row))
            listed.append(touchedWindow(row))
        }
        let text = ToolStandard.fitting(rows.count) { size in
            let shown = Array(rows.prefix(size))
            let place = Notice.page(offset: page.offset, count: shown.count, total: total, things: "windows")
            return ToolStandard.withNotices(arguments.notices + [place].compactMap { $0 }, Format.json(.array(shown)))
        }
        return Reply(text: text, objects: listed, count: nil)
    }

    func updateWindow(_ arguments: Arguments) async throws -> Reply {
        guard let identifier = try arguments.wholeNumber("id") else { throw ToolError.missingArgument("id") }
        let assignments = try arguments.assignments(for: PagesTerms.windowProperties)
        guard !assignments.isEmpty else {
            throw ToolError.badArgument(name: "id", reason: "give a property to set; nothing was asked to change")
        }
        let identifiers = try await session.readEach(PagesTerms.identifier, of: windows)
        guard let position = identifiers.firstIndex(where: { $0.integerValue == identifier }) else {
            throw ToolError.badArgument(name: "id", reason: "no window has the id \(identifier); pages_list_windows lists them")
        }
        let window = Specifier.application.element(PagesTerms.window, position + 1)
        for assignment in assignments.sorted(by: { $0.definition.name != "index" && $1.definition.name == "index" }) {
            try await session.set(window.property(assignment.definition.code), to: assignment.value)
        }
        let after = try await session.readEach(PagesTerms.identifier, of: windows)
        guard let moved = after.firstIndex(where: { $0.integerValue == identifier }) else {
            throw ToolError.unexpectedReply("Pages no longer lists the window with the id \(identifier); call pages_list_windows")
        }
        let values = try await session.readProperties(
            PagesTerms.windowProperties, of: Specifier.application.element(PagesTerms.window, moved + 1))
        var clipped = false
        var row = Format.properties(PagesTerms.windowProperties, values, clipped: &clipped)
        row["document"] = await windowDocument(moved)
        return Reply(
            text: ToolStandard.withNotices(arguments.notices, Format.json(.object(row))), objects: [touchedWindow(row)], count: nil)
    }
}
