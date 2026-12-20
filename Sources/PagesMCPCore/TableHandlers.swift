import Foundation

extension PageTools {

    func tableTarget(_ arguments: Arguments, named: Bool = false) async throws -> (handle: DocumentHandle, table: Specifier, label: Label) {
        let handle = try await documentTarget(arguments, named: named)
        let table = try await tableSpecifier(arguments, document: handle.specifier)
        let name = try? await session.get(table.property(PagesTerms.name)).textValue
        return (handle, table, Label("table", try arguments.requiredNumber("table"), name: name))
    }

    func rangeSpecifier(_ table: Specifier, _ range: CellRange) -> Specifier {
        table.named(PagesTerms.range, range.name)
    }

    func tableRow(_ table: Specifier) async throws -> [String: Value] {
        let values = try await session.readProperties(PagesTerms.tableProperties, of: table)
        var clipped = false
        var row = Format.properties(PagesTerms.tableProperties, values, clipped: &clipped)
        for reference in [PagesTerms.tableCellRange, PagesTerms.tableSelectionRange] {
            row[reference.name] = (try? await session.get(table.property(reference.code).property(PagesTerms.name))).map { Format.value($0) } ?? .null
        }
        return row
    }

    func getTable(_ arguments: Arguments) async throws -> Reply {
        let target = try await tableTarget(arguments)
        return reply(target.handle, target.label, try await tableRow(target.table), notices: arguments.notices)
    }

    func updateTable(_ arguments: Arguments) async throws -> Reply {
        let assignments = try arguments.assignments(for: PagesTerms.tableProperties)
        let selection = try arguments.optionalCellRange("selectionRange")
        guard !assignments.isEmpty || selection != nil else {
            throw ToolError.badArgument(name: "table", reason: "give a property to set; nothing was asked to change")
        }
        let target = try await tableTarget(arguments)
        let table = target.table
        for (key, kind, tool) in [("rowCount", PagesTerms.row, "pages_delete_row_or_column"), ("columnCount", PagesTerms.column, "pages_delete_row_or_column")] {
            if let smaller = arguments.rawValue(key)?.intValue {
                let present = try await session.count(kind, of: table)
                if smaller < present {
                    throw ToolError.badArgument(
                        name: key,
                        reason: "\(smaller) is fewer than the table's \(present), and updating never removes rows or columns. Call \(tool) to delete a row or column with its cells.")
                }
            }
        }
        for assignment in assignments {
            try await session.set(table.property(assignment.definition.code), to: assignment.value)
        }
        if let selection {
            try await session.set(table.property(PagesTerms.tableSelectionRange.code), to: .specifier(rangeSpecifier(table, selection)))
        }
        return reply(target.handle, target.label, try await tableRow(table), notices: arguments.notices)
    }

    private func requireWithin(_ range: CellRange, table: Specifier) async throws {
        let rows = try await session.count(PagesTerms.row, of: table)
        let columns = try await session.count(PagesTerms.column, of: table)
        guard range.lastRow <= rows, range.lastColumn <= columns else {
            throw ToolError.badArgument(
                name: "range", reason: "\(range.name) reaches past the table, which has \(rows) rows and \(columns) columns")
        }
    }

    func readRange(_ arguments: Arguments) async throws -> Reply {
        let range = try arguments.cellRange("range")
        let page = try arguments.page(defaultLimit: Configuration.defaultCellLimit, limits: Configuration.cellLimitRange)
        let known = PagesTerms.cellContents + PagesTerms.rangeFormatting
        var wanted = PagesTerms.cellContents
        if let raw = arguments.rawValue("properties") {
            guard let names = raw.arrayValue?.compactMap(\.stringValue), names.count == raw.arrayValue?.count, !names.isEmpty else {
                throw ToolError.badArgument(name: "properties", reason: "a list of property names was expected")
            }
            wanted = try names.map { name in
                guard let definition = known.first(where: { $0.name == name }) else {
                    throw ToolError.badArgument(name: "properties", reason: "\"\(ToolStandard.echo(name))\" is not one of \(known.map(\.name).joined(separator: ", "))")
                }
                return definition
            }
        }
        let target = try await tableTarget(arguments)
        let table = target.table
        try await requireWithin(range, table: table)
        let addresses = range.cellAddresses()
        let deadline = ContinuousClock.now + readBudget
        var rows: [Value] = []
        var stopped = false
        for address in addresses.dropFirst(page.offset).prefix(page.limit) {
            if ContinuousClock.now > deadline { stopped = true; break }
            let values = try await session.readProperties(wanted, of: table.named(PagesTerms.cell, address)).mapValues { value -> EventValue in
                if case .date(let answered) = value { return .date(CellClock().shown(by: answered)) }
                return value
            }
            var clipped = false
            var row = Format.properties(wanted, values, clipped: &clipped)
            row["cell"] = .string(address)
            rows.append(.object(row))
        }
        var notices = arguments.notices
        if stopped { notices.append(Notice.partial(after: rows.count, things: "cells", narrowBy: "limit or range")) }
        let text = ToolStandard.fitting(rows.count) { size in
            let shown = Array(rows.prefix(size))
            let place = Notice.page(offset: page.offset, count: shown.count, total: addresses.count, things: "cells")
            return reply(
                target.handle, target.label, ["range": .string(range.name), "cells": .array(shown)],
                notices: notices + [place].compactMap { $0 }
            ).text
        }
        return Reply(text: text, objects: [touched(target.handle, target.label)], count: rows.count)
    }

    static func shownCell(_ value: EventValue) -> Value {
        if case .date(let answered) = value { return Format.value(.date(CellClock().shown(by: answered))) }
        return Format.value(value)
    }

    static func cellValue(_ value: Value, row: Int, column: Int) throws -> EventValue {
        switch value {
        case .null: return .missing
        case .bool(let flag): return .boolean(flag)
        case .int(let number): return .integer(number)
        case .double(let number): return .real(number)
        case .string(let text): return .text(text)
        case .object(let fields):
            if fields.count == 1, let text = fields["date"]?.stringValue, let moment = Format.parseDate(text) {
                return .date(CellClock().sent(for: moment))
            }
            throw ToolError.badArgument(name: "values", reason: "row \(row), column \(column): an object must be {\"date\": text}, with a date that exists, as \(Format.dateForms)")
        case .array:
            throw ToolError.badArgument(name: "values", reason: "row \(row), column \(column): a cell takes a number, boolean, text, null or a date object")
        }
    }

    func writeRange(_ arguments: Arguments) async throws -> Reply {
        let range = try arguments.cellRange("range")
        guard range.cellCount <= Configuration.writeCellLimit else {
            throw ToolError.badArgument(name: "range", reason: "\(range.cellCount) cells; at most \(Configuration.writeCellLimit) in one call")
        }
        guard let grid = arguments.rawValue("values")?.arrayValue else { throw ToolError.missingArgument("values") }
        guard grid.count == range.rowCount else {
            throw ToolError.badArgument(name: "values", reason: "\(grid.count) rows were given for the \(range.rowCount) rows of \(range.name)")
        }
        var cells: [(address: String, value: EventValue)] = []
        for (rowOffset, line) in grid.enumerated() {
            guard let items = line.arrayValue, items.count == range.columnCount else {
                throw ToolError.badArgument(name: "values", reason: "row \(rowOffset + 1) is not an array of the \(range.columnCount) columns of \(range.name)")
            }
            for (columnOffset, item) in items.enumerated() {
                cells.append((
                    CellRange.address(column: range.firstColumn + columnOffset, row: range.firstRow + rowOffset),
                    try Self.cellValue(item, row: rowOffset + 1, column: columnOffset + 1)))
            }
        }
        let target = try await tableTarget(arguments, named: true)
        let table = target.table
        try await requireWithin(range, table: table)
        let deadline = ContinuousClock.now + readBudget
        var written = 0
        for cell in cells {
            if ContinuousClock.now > deadline { break }
            try await session.set(table.named(PagesTerms.cell, cell.address).property(PagesTerms.cellValue.code), to: cell.value)
            written += 1
        }
        var readBack: [Value] = []
        for line in 0..<range.rowCount {
            var values: [Value] = []
            for column in 0..<range.columnCount where line * range.columnCount + column < written {
                let address = CellRange.address(column: range.firstColumn + column, row: range.firstRow + line)
                values.append(Self.shownCell(try await session.get(table.named(PagesTerms.cell, address).property(PagesTerms.cellValue.code))))
            }
            if !values.isEmpty { readBack.append(.array(values)) }
        }
        var notices = arguments.notices
        if written < cells.count {
            notices.append(Notice.partial(after: written, things: "cells", narrowBy: "range") + " The cells from \(cells[written].address) on were not written.")
        }
        return reply(
            target.handle, target.label, ["written": .int(written), "range": .string(range.name), "valuesReadBack": .array(readBack)], notices: notices,
            count: written)
    }

    func formatRange(_ arguments: Arguments) async throws -> Reply {
        let range = try arguments.cellRange("range")
        let assignments = try arguments.assignments(for: PagesTerms.rangeFormatting)
        guard !assignments.isEmpty else {
            throw ToolError.badArgument(name: "range", reason: "give a property to set; nothing was asked to change")
        }
        let target = try await tableTarget(arguments)
        let table = target.table
        try await requireWithin(range, table: table)
        for assignment in assignments {
            try await session.set(rangeSpecifier(table, range).property(assignment.definition.code), to: assignment.value)
        }
        return reply(
            target.handle, target.label,
            ["range": .string(range.name), "set": .array(assignments.map { .string($0.definition.name) })], notices: arguments.notices)
    }

    func clearRange(_ arguments: Arguments) async throws -> Reply {
        return try await rangeCommand(arguments, command: PagesTerms.Commands.clear, done: "cleared", named: true)
    }

    func mergeRange(_ arguments: Arguments, merge: Bool) async throws -> Reply {
        return try await rangeCommand(
            arguments, command: merge ? PagesTerms.Commands.merge : PagesTerms.Commands.unmerge, done: merge ? "merged" : "unmerged",
            named: merge)
    }

    private func rangeCommand(_ arguments: Arguments, command: CommandTerm, done: String, named: Bool = false) async throws -> Reply {
        let range = try arguments.cellRange("range")
        let target = try await tableTarget(arguments, named: named)
        try await requireWithin(range, table: target.table)
        try await session.send(command.event(direct: .specifier(rangeSpecifier(target.table, range))))
        return reply(target.handle, target.label, [done: .string(range.name)], notices: arguments.notices)
    }

    func sortTable(_ arguments: Arguments) async throws -> Reply {
        let column = try arguments.columnNumber("by")
        let direction = try arguments.choice("direction", in: PagesTerms.sortDirections)
        let rows = try arguments.optionalCellRange("inRows")
        let target = try await tableTarget(arguments, named: true)
        let table = target.table
        _ = try await existing(PagesTerms.column, column, in: table, name: "column")
        var parameters: [(String, EventValue)] = [("by", .specifier(table.element(PagesTerms.column, column)))]
        if let direction { parameters.append(("direction", .enumerated(direction.code))) }
        if let rows {
            try await requireWithin(rows, table: table)
            parameters.append(("in rows", .specifier(rangeSpecifier(table, rows))))
        }
        try await session.send(PagesTerms.Commands.sort.event(direct: .specifier(table), parameters))
        let firstRow = rows?.firstRow ?? 1
        var lastRow = rows?.lastRow ?? 0
        if rows == nil { lastRow = try await session.count(PagesTerms.row, of: table) }
        let shownRows = min(lastRow - firstRow + 1, Configuration.sortedValuesShown)
        var sorted: [Value] = []
        let deadline = ContinuousClock.now + readBudget
        for row in firstRow..<(firstRow + max(shownRows, 0)) {
            if ContinuousClock.now > deadline { break }
            let address = CellRange.address(column: column, row: row)
            let value = try await session.get(table.named(PagesTerms.cell, address).property(PagesTerms.cellValue.code))
            sorted.append(["cell": .string(address), "value": Self.shownCell(value)])
        }
        var notices = arguments.notices
        if sorted.count < lastRow - firstRow + 1 {
            notices.append("Only the first \(sorted.count) of \(lastRow - firstRow + 1) sorted rows are shown. Read the rest with pages_read_range.")
        }
        var fields: [String: Value] = [
            "by": .string(String(CellRange.address(column: column, row: 1).dropLast(1))), "direction": .string(direction?.name ?? "ascending"),
            "rows": .string(rows?.name ?? "every row"), "sortedColumn": .array(sorted),
        ]
        if rows == nil, let headers = try? await session.get(table.property("NmHr")).integerValue, headers > 0 {
            fields["headerRows"] = .string(
                "The table has \(headers) header rows and Pages was sent no row range, so it decided which rows moved. To sort only the rows below the header rows, pass inRows from row \(headers + 1).")
        }
        return reply(target.handle, target.label, fields, notices: notices)
    }

    private func rowOrColumn(_ arguments: Arguments) throws -> (kind: Code, name: String) {
        switch try arguments.requiredString("class") {
        case "row": return (PagesTerms.row, "row")
        case "column": return (PagesTerms.column, "column")
        default: throw ToolError.badArgument(name: "class", reason: "expected row or column")
        }
    }

    private func sizes(_ table: Specifier) async throws -> [String: Value] {
        .init(uniqueKeysWithValues: [
            ("rowCount", Value.int(try await session.count(PagesTerms.row, of: table))),
            ("columnCount", Value.int(try await session.count(PagesTerms.column, of: table))),
        ])
    }

    func createRowOrColumn(_ arguments: Arguments) async throws -> Reply {
        let target = try rowOrColumn(arguments)
        let index = try arguments.number("index")
        let position = try arguments.optionalString("position") ?? "after"
        guard ["before", "after"].contains(position) else {
            throw ToolError.badArgument(name: "position", reason: "expected before or after")
        }
        let located = try await tableTarget(arguments)
        let table = located.table
        if let index {
            let neighbour = try await existing(target.kind, index, in: table, name: target.name)
            _ = try await session.make(
                target.kind, in: table, next: (position == "before" ? PagesTerms.before : PagesTerms.after, neighbour))
        } else {
            if arguments.has("position") { throw ToolError.badArgument(name: "position", reason: "it needs 'index'") }
            _ = try await session.make(target.kind, in: table)
        }
        var fields = try await sizes(table)
        fields["made"] = .string(target.name)
        fields["nextTo"] = index.map { .int($0) } ?? .string("the end")
        fields["position"] = .string(index == nil ? "end" : position)
        return reply(located.handle, located.label, fields, notices: arguments.notices)
    }

    func updateRowOrColumn(_ arguments: Arguments) async throws -> Reply {
        let target = try rowOrColumn(arguments)
        let index = try arguments.requiredNumber("index")
        let height = try arguments.optionalReal("height", in: Configuration.sizeRange)
        let width = try arguments.optionalReal("width", in: Configuration.sizeRange)
        let size: (code: Code, value: Double, argument: String)
        switch (target.name, height, width) {
        case ("row", let value?, nil): size = (PagesTerms.rowHeight.code, value, "height")
        case ("column", nil, let value?): size = (PagesTerms.columnWidth.code, value, "width")
        default: throw ToolError.badArgument(name: "height", reason: "give 'height' for a row or 'width' for a column, one of them")
        }
        let located = try await tableTarget(arguments)
        let element = try await existing(target.kind, index, in: located.table, name: target.name)
        try await session.set(element.property(size.code), to: .real(size.value))
        let now = try await session.get(element.property(size.code))
        return reply(
            located.handle, located.label,
            [size.argument: Format.value(now), "class": .string(target.name), "index": .int(index)], notices: arguments.notices)
    }

    func deleteRowOrColumn(_ arguments: Arguments) async throws -> Reply {
        let target = try rowOrColumn(arguments)
        let index = try arguments.requiredNumber("index")
        let located = try await tableTarget(arguments, named: true)
        let element = try await existing(target.kind, index, in: located.table, name: target.name)
        try await session.delete(element)
        var fields = try await sizes(located.table)
        fields["deleted"] = .string(target.name)
        fields["index"] = .int(index)
        return reply(located.handle, located.label, fields, notices: arguments.notices)
    }
}
