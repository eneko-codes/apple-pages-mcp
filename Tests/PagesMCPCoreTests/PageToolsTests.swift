import Foundation
import Synchronization
import Testing

@testable import PagesMCPCore

@Suite("Pages tools")
struct PageToolsTests {

    private let document = "app.docu[1]"

    private func connection() -> FakePagesConnection {
        let connection = FakePagesConnection()
        Fixtures.oneDocument(connection)
        return connection
    }

    @Test("The catalogue is well formed: unique names, bounded texts, no union types")
    func catalogue() {
        let tools = ToolCatalog.all()
        #expect(Set(tools.map(\.name)).count == tools.count)
        #expect(tools.allSatisfy { $0.name.hasPrefix("pages_") })
        #expect(ToolStandard.overlongTexts(instructions: PagesMCPServer.instructions, catalog: tools).isEmpty)
        for tool in tools {
            let schema = tool.inputSchema.objectValue
            #expect(schema?["additionalProperties"]?.boolValue == false, "\(tool.name)")
            let properties = schema?["properties"]?.objectValue ?? [:]
            for (name, property) in properties {
                #expect(property.objectValue?["type"] != nil || property.objectValue?["enum"] != nil, "\(tool.name).\(name)")
            }
            #expect((tool.description ?? "").contains("Returns"), "\(tool.name)")
        }
    }

    private static let namedCalls: [String: [String: Value]] = [
        "pages_update_document": ["id": "DOC-1", "bodyText": "new"],
        "pages_save_document": ["id": "DOC-1", "path": "/Users/user/Downloads/Fresh.pages"],
        "pages_close_document": ["id": "DOC-1"],
        "pages_set_password": ["id": "DOC-1", "password": "p"],
        "pages_remove_password": ["id": "DOC-1", "password": "p"],
        "pages_print_document": ["id": "DOC-1"],
        "pages_delete_text": ["id": "DOC-1", "class": "paragraph", "index": 1],
        "pages_delete_item": ["id": "DOC-1", "class": "shape", "index": 1],
        "pages_delete_row_or_column": ["id": "DOC-1", "table": 1, "class": "row", "index": 1],
        "pages_clear_range": ["id": "DOC-1", "table": 1, "range": "A1"],
        "pages_update_text": ["id": "DOC-1", "class": "word", "index": 1, "text": "x"],
        "pages_update_item": ["id": "DOC-1", "class": "shape", "index": 1, "locked": true],
        "pages_update_table": ["id": "DOC-1", "table": 1, "name": "T"],
        "pages_write_range": ["id": "DOC-1", "table": 1, "range": "A1", "values": [[1]]],
        "pages_merge_range": ["id": "DOC-1", "table": 1, "range": "A1:B2"],
        "pages_sort_table": ["id": "DOC-1", "table": 1, "by": 1],
    ]

    private static func requiring(_ argument: String) -> Set<String> {
        Set(ToolCatalog.all().filter {
            ($0.inputSchema.objectValue?["required"]?.arrayValue ?? []).contains(.string(argument))
        }.map(\.name))
    }

    @Test("Every tool that deletes, closes, saves, prints or protects requires expected_name and confirm in its schema, and is refused for a missing confirm before any event")
    func deletesNeedConfirmation() async {
        let confirming = Self.requiring("confirm")
        let naming = Self.requiring("expected_name")
        let destructive = ToolCatalog.all().filter { $0.annotations.destructiveHint == true && $0.unconfirmedBecause == nil }.map(\.name)
        #expect(Set(destructive).isSubset(of: confirming))
        #expect(Set(ToolCatalog.all().filter { $0.unconfirmedBecause != nil }.map(\.name)) == ["pages_update_document", "pages_format_range", "pages_update_row_or_column"])
        #expect(naming.union(["pages_update_document"]) == Set(Self.namedCalls.keys))
        #expect(naming == confirming)
        for (name, base) in Self.namedCalls.sorted(by: { $0.key < $1.key }) {
            var arguments = base
            arguments["expected_name"] = "Report"
            for confirm in [nil, false] as [Bool?] {
                if let confirm { arguments["confirm"] = .bool(confirm) }
                let fake = connection()
                let result = await call(name, arguments, connection: fake)
                #expect(result.isError && result.text.contains("requires confirm=true"), "\(name): \(result.text)")
                #expect(fake.events.isEmpty, "\(name)")
            }
        }
    }

    @Test("Every tool that needs expected_name refuses another name with both names, and changes nothing")
    func nameMismatch() async {
        for (name, base) in Self.namedCalls.sorted(by: { $0.key < $1.key }) {
            var arguments = base
            arguments["expected_name"] = "Another report"
            arguments["confirm"] = true
            let fake = connection()
            let result = await call(name, arguments, connection: fake)
            #expect(result.isError, "\(name): \(result.text)")
            #expect(result.text.contains("is named 'Report', not 'Another report'. Nothing was changed."), "\(name): \(result.text)")
            #expect(result.failure == "ToolError.nameMismatch", "\(name)")
            #expect(result.objects.isEmpty, "\(name)")
            #expect(fake.events.allSatisfy { ["getd", "cnte"].contains($0.eventID.description) }, "\(name): an event that changes something was sent")
        }
    }

    @Test("The name is compared ignoring letter case and surrounding spaces, and nothing else")
    func nameComparison() async {
        for expected in ["  rEpOrT ", "REPORT\n"] {
            let fake = connection()
            fake.answer("get \(document).imod", .boolean(false))
            let result = await call("pages_close_document", ["id": "DOC-1", "expected_name": .string(expected), "confirm": true], connection: fake)
            #expect(!result.isError, "\(expected): \(result.text)")
        }
        for expected in ["Rep ort", "Reports", "Repor"] {
            let result = await call("pages_close_document", ["id": "DOC-1", "expected_name": .string(expected), "confirm": true], connection: connection())
            #expect(result.isError && result.failure == "ToolError.nameMismatch", "\(expected)")
        }
    }

    @Test("Every tool answers: none is listed without a handler")
    func everyToolHasAHandler() async {
        for tool in ToolCatalog.all() where tool.name != "pages_status" {
            let result = await call(tool.name, [:], connection: connection())
            #expect(!result.text.contains("is not a tool of this server"), "\(tool.name)")
        }
    }

    @Test("An argument a tool does not take is refused with the ones it takes, before Pages is asked")
    func unknownArgument() async {
        let fake = connection()
        let result = await call("pages_list_documents", ["mode": "append"], connection: fake)
        #expect(result.isError)
        #expect(result.text.contains("'mode' is not an argument of pages_list_documents"))
        #expect(result.text.contains("limit, offset"))
        #expect(fake.events.isEmpty)
    }

    @Test("A call is refused when Pages is not running, and the status tool says why")
    func notRunning() async {
        let fake = connection()
        fake.setAvailability(.notRunning)
        let refused = await call("pages_list_documents", connection: fake)
        #expect(refused.isError && refused.text.contains("not running"))
        let status = await call("pages_status", connection: fake)
        #expect(!status.isError && status.text.contains("notRunning"))
        #expect(fake.events.isEmpty)
    }

    @Test("A refused Apple event is explained as a permission, and a timeout of a write says it may still happen")
    func eventFailures() async {
        let denied = connection()
        denied.fail("get app.docu[*].ID  ", EventFailure(number: EventFailure.permissionRefused, message: nil))
        let refused = await call("pages_list_documents", connection: denied)
        #expect(refused.isError && refused.text.contains("Automation"))

        let slow = connection()
        slow.fail("get app.docu[*].ID  ", EventFailure(number: EventFailure.timedOut, message: nil))
        let timed = await call("pages_create_page", ["id": "DOC-1"], connection: slow)
        #expect(timed.text.contains("may still take effect"))
    }

    @Test("A document list is sorted by name then id, paged, and says where the page sits")
    func listDocuments() async {
        let fake = FakePagesConnection()
        let ids = (0..<12).map { "ID-\($0)" }
        fake.answer("get app.docu[*].ID  ", .list(ids.map(EventValue.text)))
        fake.answer("get app.docu[*].pnam", .list(ids.indices.map { .text("Doc \(11 - $0)") }))
        for position in 1...12 { 
            fake.answer("get app.docu[\(position)].ID  ", .text("ID-\(position - 1)"))
            fake.answer("get app.docu[\(position)].pnam", .text("Doc \(12 - position)"))
        }
        let result = await call("pages_list_documents", ["limit": 5, "offset": 0], connection: fake)
        #expect(result.text.hasPrefix("Showing 1–5 of 12 documents. Pass offset=5 for the next page.\n\n"))
        #expect(result.text.contains("\"id\":\"ID-11\""))
        let after = result.text.components(separatedBy: "\n\n").last ?? ""
        #expect(after.hasPrefix("[{") && after.contains("Doc 0") && !after.contains("Doc 5"))
        let outside = await call("pages_list_documents", ["limit": 500], connection: fake)
        #expect(outside.text.contains("limit=500 is outside 1–\(Configuration.documentLimitRange.upperBound)"))
    }

    @Test("A document is found by position among the ids Pages lists, and an unknown id is refused")
    func unknownDocument() async {
        let fake = connection()
        let result = await call("pages_get_document", ["id": "GONE"], connection: fake)
        #expect(result.isError && result.text.contains("No open document has the id 'GONE'"))
        #expect(fake.events.count == 1)
    }

    @Test("A document's text is windowed and the next window starts where this one ended")
    func documentWindow() async {
        let fake = connection()
        fake.answer("get \(document).pTxt", .text(String(repeating: "abcdefghij", count: 50)))
        fake.answer("get \(document).pDbo", .boolean(true))
        let first = await call("pages_get_document", ["id": "DOC-1", "max_characters": 100], connection: fake)
        #expect(first.text.contains("Characters 1–100 of 500. Pass character_offset=100 for the rest."))
        let second = await call("pages_get_document", ["id": "DOC-1", "max_characters": 100, "character_offset": 100], connection: fake)
        #expect(second.text.contains("Characters 101–200 of 500."))
    }

    @Test("A range of pages is read page by page under headings, and a last page before the first is refused")
    func pageRange() async {
        let fake = connection()
        fake.answer("count \(document)", .integer(3))
        fake.answer("get \(document).cPag[1].pTxt", .text("one"))
        fake.answer("get \(document).cPag[2].pTxt", .text("two"))
        fake.answer("get \(document).cPag[3].pTxt", .text("three"))
        fake.react { event in
            if event.eventID == "cnte", case .type(let kind)? = event.parameter("kocl") { return kind == PagesTerms.page ? .integer(3) : .integer(0) }
            return nil
        }
        let result = await call("pages_get_document", ["id": "DOC-1", "first_page": 2, "last_page": 3], connection: fake)
        #expect(result.text.contains("Pages 2–3 of 3. That is all."))
        #expect(result.text.contains("[page 2]\\ntwo\\n[page 3]\\nthree"))
        let beyond = await call("pages_get_document", ["id": "DOC-1", "first_page": 2, "last_page": 9], connection: fake)
        #expect(beyond.isError && beyond.text.contains("There is no page 9: the container holds 3"))
        let backwards = await call("pages_get_document", ["id": "DOC-1", "first_page": 3, "last_page": 2], connection: fake)
        #expect(backwards.isError)
    }

    @Test("A new item is made at the end of its class on one page, with its properties")
    func createItem() async {
        let fake = connection()
        fake.react { event in
            if event.eventID == "cnte" { return .integer(2) }
            if event.eventID == "crel" { return .specifier(Specifier.application.element(PagesTerms.document, 1).element(PagesTerms.page, 1).element(ItemClass.shape.code, 1)) }
            return nil
        }
        let result = await call(
            "pages_create_item", ["id": "DOC-1", "page": 1, "class": "shape", "width": 100, "position": [10, 20]], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let made = fake.events.first { $0.eventID == "crel" }
        #expect(made?.parameter("kocl") == .type(ItemClass.shape.code))
        #expect(made?.parameter("insh") == nil)
        #expect(made?.subject == Specifier.application.element(PagesTerms.document, 1).element(PagesTerms.page, 1))
        guard case .record(let fields)? = made?.parameter("prdt") else {
            Issue.record("no properties")
            return
        }
        #expect(Set(fields.map { $0.key.description }) == ["sitw", "sipo"])
    }

    @Test("An item that cannot be made, or an image file that is not there, is refused before Pages is asked to make it")
    func createItemRefusals() async {
        for arguments: [String: Value] in [["id": "DOC-1", "page": 1, "class": "movie"], ["id": "DOC-1", "page": 1, "class": "image", "fileName": "/missing/picture.png"]] {
            let fake = connection()
            let result = await call("pages_create_item", arguments, connection: fake)
            #expect(result.isError)
            #expect(!fake.events.contains { $0.eventID == "crel" })
        }
    }

    @Test("A page that does not exist is refused with how many there are")
    func missingPage() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(2) : nil }
        let result = await call("pages_create_item", ["id": "DOC-1", "page": 5, "class": "shape"], connection: fake)
        #expect(result.text.contains("There is no page 5: the container holds 2, numbered from 1."))
        #expect(!fake.events.contains { $0.eventID == "crel" })
    }

    @Test("Text is replaced first and styled after, each as a set on the element")
    func updateText() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(4) : nil }
        let result = await call(
            "pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "paragraph", "index": 2, "text": "New\n", "font": "Helvetica", "size": 14], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let sets = fake.events.filter { $0.eventID == "setd" }
        #expect(sets.count == 3)
        #expect(sets[0].directObject == .specifier(Specifier.application.element(PagesTerms.document, 1).property(PagesTerms.bodyText).element(PagesTerms.paragraph, 2)))
        #expect(sets[0].parameter("data") == .text("New\n"))
        #expect(sets[1].parameter("data") == .text("Helvetica"))
        #expect(sets[2].parameter("data") == .real(14))
        let nothing = await call("pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "paragraph", "index": 2], connection: fake)
        #expect(nothing.isError)
    }

    @Test("Reading a range goes cell by cell in row order, and a page of cells says where it sits")
    func readRange() async {
        let fake = connection()
        fake.react { event in
            if event.eventID == "cnte" { return .integer(10) }
            return nil
        }
        let result = await call("pages_read_range", ["id": "DOC-1", "table": 1, "range": "A1:C2", "limit": 4], connection: fake)
        #expect(!result.isError, "\(result.text)")
        #expect(result.text.hasPrefix("Showing 1–4 of 6 cells. Pass offset=4 for the next page.\n\n"))
        let cells = fake.events.compactMap { event -> String? in
            guard case .specifier(.property(let code, .element(_, .name(let name), _)))? = event.directObject, code == "NMCv" else { return nil }
            return name
        }
        #expect(cells == ["A1", "B1", "C1", "A2"])
        let past = await call("pages_read_range", ["id": "DOC-1", "table": 1, "range": "A1:Z99"], connection: fake)
        #expect(past.text.contains("reaches past the table"))
    }

    @Test("Writing a range needs values that fit it exactly, and sets one value per cell")
    func writeRange() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(10) : nil }
        let wrong = await call("pages_write_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1:B2", "values": [[1, 2]]], connection: fake)
        #expect(wrong.isError && wrong.text.contains("1 rows were given for the 2 rows of A1:B2"))
        #expect(!fake.events.contains { $0.eventID == "setd" })
        let result = await call(
            "pages_write_range",
            ["id": "DOC-1", "expected_name": "Report", "table": 1, "range": "A1:B2", "confirm": true, "values": [[1, "x"], [true, ["date": "2026-01-02T03:04:05Z"]]]], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let values = fake.events.filter { $0.eventID == "setd" }.compactMap { $0.parameter("data") }
        #expect(values.count == 4)
        #expect(values[0] == .integer(1) && values[1] == .text("x") && values[2] == .boolean(true))
        guard case .date? = values.last else {
            Issue.record("not a date")
            return
        }
    }

    @Test("A write that runs out of time says how many cells it wrote and where to continue")
    func writeRangePartial() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(10) : nil }
        let result = await call(
            "pages_write_range", ["id": "DOC-1", "expected_name": "Report", "table": 1, "range": "A1:A2", "values": [[1], [2]], "confirm": true], connection: fake, readBudget: .seconds(-1))
        #expect(result.text.contains("Partial: the time limit was reached after 0 cells.") && result.text.contains("from A1 on"))
    }

    @Test("A table is sorted by the column given, with the direction and the rows restricted")
    func sortTable() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(5) : nil }
        let result = await call("pages_sort_table", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "by": 2, "direction": "descending", "inRows": "A2:C5"], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let sort = fake.events.first { $0.eventID == "SORT" }
        #expect(sort?.eventClass == "NmTb")
        #expect(sort?.parameter("NMsd") == .enumerated("dscn"))
        #expect(sort?.parameter("NMsb") != nil && sort?.parameter("NMCr") != nil)
    }

    @Test("A row is made next to another, or at the end when no index is given")
    func createRow() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(5) : nil }
        _ = await call("pages_create_row_or_column", ["id": "DOC-1", "table": 1, "class": "row", "index": 2, "position": "before"], connection: fake)
        _ = await call("pages_create_row_or_column", ["id": "DOC-1", "table": 1, "class": "column"], connection: fake)
        let made = fake.events.filter { $0.eventID == "crel" }
        let table = Specifier.application.element(PagesTerms.document, 1).element(ItemClass.table.code, 1)
        #expect(made.first?.parameter("insh") == .insertion(position: PagesTerms.before, of: table.element(PagesTerms.row, 2)))
        #expect(made.last?.parameter("insh") == nil)
        #expect(made.allSatisfy { $0.subject == table })
        #expect(made.last?.parameter("kocl") == .type(PagesTerms.column))
    }

    @Test("A save never overwrites, and a save that wrote nothing is reported")
    func save() async {
        let files = MutableFiles()
        let fake = connection()
        fake.answer("get \(document).file", .file("/Users/user/Downloads/Doc.pages"))
        fake.answer("get \(document).imod", .boolean(true))
        let existing = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": "/Users/user/Downloads/Taken.pages"], connection: fake, files: { files.put("/Users/user/Downloads/Taken.pages", FileState(modified: nil, size: 1, inode: 1)); return files }())
        #expect(existing.isError && existing.text.contains("never overwrites"))
        #expect(!fake.events.contains { $0.eventID == "save" })

        files.put("/Users/user/Downloads/Doc.pages", FileState(modified: Date(timeIntervalSince1970: 1), size: 10, inode: 5))
        let unchanged = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true], connection: fake, files: files)
        #expect(unchanged.isError && unchanged.text.contains("did not change"))

        fake.react { event in
            if event.eventID == "save" { files.put("/Users/user/Downloads/Doc.pages", FileState(modified: Date(timeIntervalSince1970: 2), size: 12, inode: 6)) }
            return nil
        }
        let saved = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true], connection: fake, files: files)
        #expect(!saved.isError, "\(saved.text)")
        #expect(fake.events.filter { $0.eventID == "save" }.allSatisfy { $0.parameters.isEmpty })
    }

    @Test("Something Pages says it made and did not is an error, never a row of nulls", arguments: [
        ("pages_create_item", ["id": "DOC-1", "page": 1, "class": "shape"] as [String: Value]),
        ("pages_create_section", ["id": "DOC-1"]), ("pages_create_page", ["id": "DOC-1"]),
        ("pages_create_row_or_column", ["id": "DOC-1", "table": 1, "class": "row"]),
    ])
    func nothingMade(_ tool: String, _ arguments: [String: Value]) async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(2) : nil }
        fake.makeNothing()
        let result = await call(tool, arguments, connection: fake)
        #expect(result.isError && result.text.contains("nothing was made"), "\(tool): \(result.text)")
    }

    @Test("A new image is given its file as the property file, which is the one Pages makes it from")
    func createImage() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Picture.png", FileState(modified: nil, size: 1, inode: 1))
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(2) : nil }
        _ = await call(
            "pages_create_item", ["id": "DOC-1", "page": 1, "class": "image", "fileName": "/Users/user/Downloads/Picture.png"], connection: fake, files: files)
        let made = fake.events.first { $0.eventID == "crel" }
        #expect(made?.parameter("prdt") == .record([RecordField("file", .file("/Users/user/Downloads/Picture.png"))]))
    }

    @Test("A save to a new path writes a copy there, says where the document itself still is, and says when macOS marks the copy as a draft")
    func saveElsewhere() async {
        let files = MutableFiles()
        let fake = connection()
        fake.answer("get \(document).file", .file("/Users/user/Downloads/Old.pages"))
        fake.react { event in
            if event.eventID == "save" {
                files.put("/Users/user/Downloads/New.pages", FileState(modified: nil, size: 3, inode: 9))
                files.markDraft("/Users/user/Downloads/New.pages")
            }
            return nil
        }
        let result = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": "/Users/user/Downloads/New.pages"], connection: fake, files: files)
        #expect(!result.isError && result.text.contains("\"savedTo\":\"/Users/user/Downloads/New.pages\"") && result.text.contains("\"file\":\"/Users/user/Downloads/Old.pages\""), "\(result.text)")
        #expect(fake.events.first { $0.eventID == "save" }?.parameters == [RecordField("kfil", .file("/Users/user/Downloads/New.pages"))])
        #expect(!result.text.contains("unsaved-draft mark"))
        #expect(files.hasDraftMark(atPath: "/Users/user/Downloads/New.pages") == false)
        files.put("/Users/user/Downloads/Stuck.pages", nil)
        files.markStuck("/Users/user/Downloads/New2.pages")
        files.markDraft("/Users/user/Downloads/New2.pages")
        fake.react { event in
            if event.eventID == "save" { files.put("/Users/user/Downloads/New2.pages", FileState(modified: nil, size: 3, inode: 9)) }
            return nil
        }
        let stuck = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": "/Users/user/Downloads/New2.pages"], connection: fake, files: files)
        #expect(stuck.text.contains("carries macOS's unsaved-draft mark") && stuck.text.contains("could not remove it"), "\(stuck.text)")
    }

    @Test("When the file's attributes cannot be read, the result says the draft mark was not verified")
    func draftMarkUnread() async {
        let files = MutableFiles()
        let fake = connection()
        fake.answer("get \(document).file", .file("/Users/user/Downloads/Old.pages"))
        fake.react { event in
            if event.eventID == "save" { files.put("/Users/user/Downloads/New.pages", FileState(modified: nil, size: 3, inode: 9)) }
            return nil
        }
        files.markUnreadable("/Users/user/Downloads/New.pages")
        let result = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": "/Users/user/Downloads/New.pages"], connection: fake, files: files)
        #expect(!result.isError && result.text.contains("Not verified: whether macOS marks '/Users/user/Downloads/New.pages' as an unsaved draft"), "\(result.text)")
    }

    @Test("A draft is never saved or closed with saving without a path, because Pages would show its panel")
    func drafts() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Draft.pages", FileState(modified: nil, size: 1, inode: 1))
        files.markDraft("/Users/user/Downloads/Draft.pages")
        let fake = connection()
        fake.answer("get \(document).file", .file("/Users/user/Downloads/Draft.pages"))
        fake.answer("get \(document).imod", .boolean(true))
        for (tool, arguments) in [
            ("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true] as [String: Value]),
            ("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "saving": "yes"]),
        ] {
            let result = await call(tool, arguments, connection: fake, files: files)
            #expect(result.isError && result.text.lowercased().contains("give a path"), "\(tool): \(result.text)")
        }
        #expect(!fake.events.contains { ["save", "clos"].contains($0.eventID.description) })
    }

    @Test("A draft is told by the mark macOS puts on its file, and a file that cannot be looked at is not guessed about")
    func draftMark() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("invented-\(UUID().uuidString).pages").path
        FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(LocalFileInspector().hasDraftMark(atPath: path) == false)
        #expect(setxattr(path, "com.apple.document.draft#PS", "1", 1, 0, 0) == 0)
        #expect(LocalFileInspector().hasDraftMark(atPath: path) == true)
        #expect(LocalFileInspector().hasDraftMark(atPath: path + "-absent") == nil)
    }

    @Test("A file is looked at without opening it: absent is nil, present has its identity, and a path that cannot be looked at is an error")
    func fileState() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("invented-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.pages").path
        let link = folder.appendingPathComponent("dangling.pages").path
        FileManager.default.createFile(atPath: file, contents: Data("xy".utf8))
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder.appendingPathComponent("none").path)
        let inspector = LocalFileInspector()
        #expect(try inspector.state(atPath: file)?.size == 2)
        #expect(try inspector.state(atPath: folder.appendingPathComponent("b.pages").path) == nil)
        #expect(try inspector.state(atPath: file + "/inside") == nil)
        #expect(try inspector.state(atPath: link) != nil)
        #expect(try inspector.exists(atPath: file))
        #expect(try inspector.state(atPath: file)?.device != nil && inspector.state(atPath: file)?.inode != nil)
        let tooLong = "/" + String(repeating: "a", count: 2000)
        #expect(throws: ToolError.unreadablePath(path: tooLong, code: ENAMETOOLONG)) { try inspector.state(atPath: tooLong) }
    }

    @Test("An export refuses an existing file and a wrong extension, and checks that the file landed")
    func export() async {
        let files = MutableFiles()
        let fake = connection()
        let wrong = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/a.docx", "as": "pdf"], connection: fake, files: files)
        #expect(wrong.isError && wrong.text.contains("'.pdf'"))
        files.put("/Users/user/Downloads/a.pdf", FileState(modified: nil, size: 1, inode: 1))
        let taken = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/a.pdf", "as": "pdf"], connection: fake, files: files)
        #expect(taken.text.contains("never overwrites"))
        let nothing = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/b.pdf", "as": "pdf"], connection: fake, files: files)
        #expect(nothing.isError && nothing.text.contains("no file is there"))
        fake.react { event in
            if event.eventID == "expo" { files.put("/Users/user/Downloads/c.pdf", FileState(modified: nil, size: 3, inode: 3)) }
            return nil
        }
        let done = await call(
            "pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/c.pdf", "as": "pdf", "password": "secret-value", "imageQuality": "best"], connection: fake, files: files)
        #expect(!done.isError && !done.text.contains("secret-value"))
        let sent = fake.events.last { $0.eventID == "expo" }
        #expect(sent?.parameter("exft") == .enumerated("Ppdf"))
        guard case .record(let options)? = sent?.parameter("expr") else {
            Issue.record("no options")
            return
        }
        #expect(options.contains { $0.key == "PxPI" && $0.value == .enumerated("PgP2") })
        let epub = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/d.pdf", "as": "pdf", "title": "T"], connection: fake, files: files)
        #expect(epub.isError && epub.text.contains("epub only"))
    }

    @Test("Closing needs confirm, and saving needs somewhere to save")
    func close() async {
        let fake = connection()
        fake.answer("get \(document).imod", .boolean(true))
        let refused = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report"], connection: fake)
        #expect(refused.isError && refused.text.contains("confirm=true"))
        #expect(!fake.events.contains { $0.eventID == "clos" })
        let neverSaved = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "saving": "yes"], connection: fake)
        #expect(neverSaved.isError && neverSaved.text.contains("never been saved"))
        let closed = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true], connection: fake)
        #expect(!closed.isError)
        #expect(closed.text.contains("\"closed\":true") && closed.text.contains("\"name\":\"Report\""))
        #expect(fake.events.first { $0.eventID == "clos" }?.parameter("savo") == .enumerated("no  "))
    }

    @Test("A password goes to Pages as the direct text and never comes back in a result")
    func passwords() async {
        let fake = connection()
        fake.answer("get \(document).pwpt", .boolean(true))
        let result = await call("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": "hunter-two", "hint": "pet"], connection: fake)
        #expect(!result.isError && !result.text.contains("hunter-two"))
        let sent = fake.events.first { $0.eventID == "Pset" }
        #expect(sent?.directObject == .text("hunter-two"))
        #expect(sent?.parameter("Phin") == .text("pet"))
        let removed = await call("pages_remove_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": "hunter-two"], connection: fake)
        #expect(fake.events.contains { $0.eventID == "Pdel" } && !removed.text.contains("hunter-two"))
    }

    @Test("A new document from a template names it by its position among the templates and finds the new id")
    func createDocument() async {
        let fake = FakePagesConnection()
        let ids = Mutex(["DOC-1"])
        fake.react { event in
            switch (event.eventID.description, describe(.application)) {
            case ("getd", _):
                guard case .specifier(let target)? = event.directObject else { return nil }
                let path = describe(target)
                if path == "app.docu[*].ID  " { return .list(ids.withLock { $0 }.map(EventValue.text)) }
                if path == "app.tmpl[*].ID  " { return .list([.text("T-A"), .text("T-B")]) }
                return nil
            case ("crel", _):
                ids.withLock { $0.append("DOC-2") }
                return .missing
            default:
                return nil
            }
        }
        let result = await call("pages_create_document", ["template": "T-B"], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let made = fake.events.first { $0.eventID == "crel" }
        #expect(made?.parameter("kocl") == .type(PagesTerms.document))
        guard case .record(let properties)? = made?.parameter("prdt") else {
            Issue.record("no properties")
            return
        }
        #expect(properties.first?.value == .specifier(Specifier.application.element(PagesTerms.template, 2)))
        let unknown = await call("pages_create_document", ["template": "T-Z"], connection: fake)
        #expect(unknown.isError)
        let both = await call("pages_create_document", ["template": "T-A", "templateFile": "/Users/user/Downloads/a.template"], connection: fake)
        #expect(both.isError)
    }

    @Test("An open that waits for a password prompt is reported as unanswered")
    func openUnanswered() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Locked.pages", FileState(modified: nil, size: 1, inode: 1))
        let fake = connection()
        fake.fail("aevtodoc", EventFailure(number: EventFailure.timedOut, message: nil))
        let result = await call("pages_open_document", ["path": "/Users/user/Downloads/Locked.pages"], connection: fake, files: files)
        #expect(result.isError && result.text.contains("did not finish opening"))
        let missing = await call("pages_open_document", ["path": "/Users/user/Downloads/Nothing.pages"], connection: fake, files: files)
        #expect(missing.text.contains("no file is at"))
    }

    @Test("A window is addressed by the id it was listed with")
    func updateWindow() async {
        let fake = FakePagesConnection()
        fake.answer("get app.cwin[*].ID  ", .list([.integer(7), .integer(9)]))
        let result = await call("pages_update_window", ["id": 9, "zoomed": true, "bounds": [0, 0, 800, 600]], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let sets = fake.events.filter { $0.eventID == "setd" }
        #expect(sets.count == 2)
        #expect(sets.allSatisfy { if case .specifier(.property(_, .element(_, .index(2), _)))? = $0.directObject { return true } else { return false } })
        let unknown = await call("pages_update_window", ["id": 1, "zoomed": true], connection: fake)
        #expect(unknown.isError)
    }

    @Test("Items are listed class by class in pages, announced before the data")
    func listItems() async {
        let fake = connection()
        fake.react { event in
            guard event.eventID == "cnte", case .type(let kind)? = event.parameter("kocl") else { return nil }
            return .integer(kind == ItemClass.shape.code ? 3 : kind == ItemClass.table.code ? 2 : 0)
        }
        let result = await call("pages_list_items", ["id": "DOC-1", "limit": 2, "offset": 2], connection: fake)
        #expect(result.text.hasPrefix("Showing 3–4 of 5 items. Pass offset=4 for the next page.\n\n"), "\(result.text)")
        #expect(result.text.contains("\"class\":\"shape\"") && result.text.contains("\"class\":\"table\""))
    }

    @Test("A range of pages longer than the window is cut with the standard notice, and the next window continues it")
    func pageRangeWindow() async {
        let fake = connection()
        fake.react { event in
            if event.eventID == "cnte", case .type(let kind)? = event.parameter("kocl") { return kind == PagesTerms.page ? .integer(3) : .integer(0) }
            return nil
        }
        for number in 1...3 { fake.answer("get \(document).cPag[\(number)].pTxt", .text(String(repeating: "x", count: 8000))) }
        let first = await call("pages_get_document", ["id": "DOC-1", "first_page": 1, "last_page": 3, "max_characters": 10_000], connection: fake)
        #expect(first.text.contains("Characters 1–10000 of 24"))
        #expect(first.text.contains("Pass character_offset=10000 for the rest."))
        let second = await call("pages_get_document", ["id": "DOC-1", "first_page": 1, "last_page": 3, "character_offset": 10_000, "max_characters": 10_000], connection: fake)
        #expect(second.text.contains("Characters 10001–20000 of 24"))
    }

    @Test("Replacing a body and printing send nothing without confirm, and print refuses what cannot be printed")
    func confirmations() async {
        let fake = connection()
        let body = await call("pages_update_document", ["id": "DOC-1", "bodyText": "new", "expected_name": "Report"], connection: fake)
        let printing = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report"], connection: fake)
        #expect(body.isError && body.text.contains("requires confirm=true") && printing.isError && printing.text.contains("requires confirm=true"))
        #expect(!fake.events.contains { $0.eventID == "setd" || $0.eventID == "pdoc" })
        let unnamed = await call("pages_update_document", ["id": "DOC-1", "bodyText": "new", "confirm": true], connection: fake)
        #expect(unnamed.isError && unnamed.text == "Missing required argument 'expected_name'.", "\(unnamed.text)")
        let done = await call("pages_update_document", ["id": "DOC-1", "bodyText": "new", "confirm": true, "expected_name": "Report"], connection: fake)
        #expect(!done.isError, "\(done.text)")
        let rangeBackwards = await call("pages_print_document", ["id": "DOC-1", "startingPage": 3, "endingPage": 1, "confirm": true, "expected_name": "Report"], connection: fake)
        #expect(rangeBackwards.isError)
        let copies = await call("pages_print_document", ["id": "DOC-1", "copies": 99_999, "confirm": true, "expected_name": "Report"], connection: fake)
        #expect(copies.text.contains("copies=99999 is outside 1–9999"))
    }

    @Test("A write to a document stops when the document at that position is no longer the one asked for")
    func documentMovedAway() async {
        let fake = connection()
        fake.react { event in
            if event.eventID == "getd", case .specifier(let target)? = event.directObject, describe(target) == "app.docu[1].ID  " { return .text("OTHER") }
            return nil
        }
        fake.answer("get app.docu[*].ID  ", .list([.text("DOC-1")]))
        let result = await call("pages_update_document", ["id": "DOC-1", "facingPages": true], connection: fake)
        #expect(result.isError && result.text.contains("No open document has the id 'DOC-1'"))
        #expect(!fake.events.contains { $0.eventID == "setd" })
    }

    @Test("Closing with saving checks that the file landed")
    func closeSavingLanded() async {
        let files = MutableFiles()
        let fake = connection()
        fake.answer("get \(document).imod", .boolean(true))
        fake.answer("get \(document).file", .file("/Users/user/Downloads/Doc.pages"))
        files.put("/Users/user/Downloads/Doc.pages", FileState(modified: Date(timeIntervalSince1970: 1), size: 1, inode: 1))
        let result = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "saving": "yes"], connection: fake, files: files)
        #expect(result.isError && result.text.contains("did not change"))
    }

    @Test("An object text is read through a window and a property the class lacks is refused on creation")
    func itemText() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(1) : nil }
        fake.answer("get \(document).shtx[1].pDTx", .text(String(repeating: "t", count: 30)))
        let result = await call("pages_get_item", ["id": "DOC-1", "class": "textItem", "index": 1, "max_characters": 10], connection: fake)
        #expect(result.text.contains("objectText: characters 1–10 of 30. Pass character_offset=10 for the rest."), "\(result.text)")
        let refused = await call("pages_create_item", ["id": "DOC-1", "page": 1, "class": "shape", "rowCount": 3], connection: fake)
        #expect(refused.isError && refused.text.contains("rowCount"))
    }

    @Test("A listing of text elements clips each row and says so, naming the tool that reads the rest")
    func textClip() async {
        let fake = connection()
        fake.react { event in
            if event.eventID == "cnte" { return .integer(1) }
            return nil
        }
        fake.answer("get \(document).pTxt.cpar[1]", .text(String(repeating: "w", count: 500)))
        let result = await call("pages_list_text", ["id": "DOC-1", "class": "paragraph"], connection: fake)
        #expect(result.text.contains("text is clipped to \(Configuration.rowFieldWidth) characters in each row. Read one in full with pages_list_text (argument index)."), "\(result.text)")
    }

    @Test("A text listing that runs out of its time budget returns what it read and says so")
    func textPartial() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(5) : nil }
        let result = await call("pages_list_text", ["id": "DOC-1", "class": "word"], connection: fake, readBudget: .seconds(-1))
        #expect(result.text.contains("Partial: the time limit was reached after 0 elements. Narrow by limit."))
    }

    @Test("The bound of each listing's limit is stated, and one past it is moved and reported")
    func limits() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(300) : nil }
        let cases: [(String, [String: Value], ClosedRange<Int>)] = [
            ("pages_list_templates", [:], Configuration.templateLimitRange),
            ("pages_list_windows", [:], Configuration.windowLimitRange),
            ("pages_list_items", ["id": "DOC-1"], Configuration.itemLimitRange),
            ("pages_list_text", ["id": "DOC-1", "class": "paragraph"], Configuration.textRowLimitRange),
            ("pages_read_range", ["id": "DOC-1", "table": 1, "range": "A1"], Configuration.cellLimitRange),
        ]
        for (name, base, range) in cases {
            var arguments = base
            arguments["limit"] = .int(range.upperBound + 1)
            let over = await call(name, arguments, connection: fake)
            #expect(over.text.contains("limit=\(range.upperBound + 1) is outside \(range.lowerBound)–\(range.upperBound); \(range.upperBound) was used."), "\(name): \(over.text)")
            arguments["limit"] = .int(range.upperBound)
            let at = await call(name, arguments, connection: fake)
            #expect(!at.text.contains("is outside"), "\(name)")
        }
    }

    @Test("The manifest lists exactly the server's tools and the three version strings agree")
    func manifestAndVersion() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifestData = try Data(contentsOf: root.appendingPathComponent("extension/manifest.json"))
        let manifest = try #require(try JSONDecoder().decode(Value.self, from: manifestData).objectValue)
        let listed = (manifest["tools"]?.arrayValue ?? []).compactMap { $0.objectValue?["name"]?.stringValue }
        #expect(Set(listed) == Set(ToolCatalog.all().map(\.name)) && listed.count == ToolCatalog.all().count)
        #expect(manifest["version"]?.stringValue == PagesMCPServer.version)
        let plist = try String(contentsOf: root.appendingPathComponent("Resources/Info.plist"), encoding: .utf8)
        #expect(plist.contains("<key>CFBundleShortVersionString</key>\n\t<string>\(PagesMCPServer.version)</string>"))
    }

    @Test("The manifest and the README say about each tool what the server says")
    func textsAgree() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifestData = try Data(contentsOf: root.appendingPathComponent("extension/manifest.json"))
        let manifest = try #require(try JSONDecoder().decode(Value.self, from: manifestData).objectValue)
        let described = Dictionary(
            uniqueKeysWithValues: (manifest["tools"]?.arrayValue ?? []).compactMap { entry -> (String, String)? in
                guard let name = entry.objectValue?["name"]?.stringValue, let text = entry.objectValue?["description"]?.stringValue else { return nil }
                return (name, text)
            })
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        for tool in ToolCatalog.all() {
            let does = (tool.description ?? "").components(separatedBy: "\n\nReturns").first ?? ""
            #expect(described[tool.name] == does, "manifest: \(tool.name)")
            #expect(readme.contains("| `\(tool.name)` | \(does) |"), "README: \(tool.name)")
        }
    }

    @Test("Instructions and every description are within the standard's length, as the server sends them")
    func lengths() {
        #expect(PagesMCPServer.instructions.utf16.count <= ToolStandard.longestDescription)
        for tool in ToolCatalog.all() { #expect((tool.description ?? "").utf16.count <= ToolStandard.longestDescription, "\(tool.name)") }
    }

    @Test("The second page of templates starts where the first ended")
    func templatePages() async {
        let fake = FakePagesConnection()
        let ids = (0..<7).map { EventValue.text("T-\($0)") }
        fake.answer("get app.tmpl[*].ID  ", .list(ids))
        fake.answer("get app.tmpl[*].pnam", .list(ids.indices.map { .text("Name \($0)") }))
        let first = await call("pages_list_templates", ["limit": 4], connection: fake)
        let second = await call("pages_list_templates", ["limit": 4, "offset": 4], connection: fake)
        #expect(first.text.hasPrefix("Showing 1–4 of 7 templates. Pass offset=4 for the next page."))
        #expect(second.text.hasPrefix("Showing 5–7 of 7 templates. That is all."))
        #expect(first.text.contains("T-3") && !first.text.contains("T-4") && second.text.contains("T-4"))
    }

    @Test("A row or column is resized within its bounds, and the wrong dimension for its class is refused")
    func resize() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(5) : nil }
        let over = await call("pages_update_row_or_column", ["id": "DOC-1", "table": 1, "class": "row", "index": 2, "height": 100_001], connection: fake)
        #expect(over.text.contains("height=100001.0 is outside 0.0–100000.0; 100000.0 was used."), "\(over.text)")
        #expect(fake.events.last { $0.eventID == "setd" }?.parameter("data") == .real(100_000))
        let wrong = await call("pages_update_row_or_column", ["id": "DOC-1", "table": 1, "class": "column", "index": 2, "height": 5], connection: fake)
        #expect(wrong.isError)
        let missing = await call("pages_update_row_or_column", ["id": "DOC-1", "table": 1, "class": "row", "index": 9, "height": 5], connection: FakePagesConnection())
        #expect(missing.isError)
    }

    @Test("An item is changed only with properties its class has, moved into range and reported")
    func updateItem() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(2) : nil }
        fake.answer("get \(document).sshp[2].pDTx", .text(String(repeating: "o", count: 600)))
        let result = await call("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "shape", "index": 2, "rotation": 400, "width": 50], connection: fake)
        #expect(result.text.contains("rotation=400 is outside 0–359; 359 was used."), "\(result.text)")
        #expect(result.text.contains("objectText is clipped to \(Configuration.objectTextWidth) characters"))
        let lacking = await call("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "chart", "index": 1, "rotation": 5], connection: fake)
        #expect(lacking.isError && lacking.text.contains("rotation"))
    }

    @Test("A write of the most cells is accepted and one more is refused before any event")
    func writeLimit() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(1000) : nil }
        let limit = Configuration.writeCellLimit
        let fitting = await call("pages_write_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1:A\(limit)", "values": .array((0..<limit).map { [.int($0)] })], connection: fake)
        #expect(!fitting.isError, "\(fitting.text)")
        let before = fake.events.count
        let over = await call("pages_write_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1:A\(limit + 1)", "values": .array((0...limit).map { [.int($0)] })], connection: fake)
        #expect(over.isError && over.text.contains("at most \(limit)"))
        #expect(fake.events.count == before)
    }

    @Test("The second page of text elements starts where the first ended, and an offset past the end says so")
    func textPages() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(7) : nil }
        let first = await call("pages_list_text", ["id": "DOC-1", "class": "word", "limit": 4], connection: fake)
        let second = await call("pages_list_text", ["id": "DOC-1", "class": "word", "limit": 4, "offset": 4], connection: fake)
        let past = await call("pages_list_text", ["id": "DOC-1", "class": "word", "offset": 9], connection: fake)
        #expect(first.text.hasPrefix("Showing 1–4 of 7 elements. Pass offset=4 for the next page."))
        #expect(second.text.hasPrefix("Showing 5–7 of 7 elements. That is all."))
        #expect(past.text.hasPrefix("Showing 0 of 7 elements: offset=9 is past the end. That is all."))
    }
}
