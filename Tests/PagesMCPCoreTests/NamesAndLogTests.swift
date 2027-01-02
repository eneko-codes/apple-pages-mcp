import Foundation
import Synchronization
import Testing

@testable import PagesMCPCore

private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        isOpen = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}

private struct HeldConnection: PagesConnection {
    let gate: Gate

    func availability() -> PagesAvailability { .ready }

    func send(_ event: ScriptEvent, timeout: Duration) async throws -> EventValue {
        await gate.wait()
        return .missing
    }
}

private struct UnreadableFiles: FileInspector {
    func state(atPath path: String) throws -> FileState? { throw ToolError.unreadablePath(path: path, code: EPERM) }
    func hasDraftMark(atPath path: String) -> Bool? { nil }
    func clearDraftMark(atPath path: String) -> Bool { false }
}

@Suite("Names, the call log and the time a call may take")
struct NamesAndLogTests {

    private let document = "app.docu[1]"

    private func connection() -> FakePagesConnection {
        let connection = FakePagesConnection()
        Fixtures.oneDocument(connection)
        return connection
    }

    private func rpc(_ name: String, _ arguments: [String: Value]) -> String {
        let message: Value = [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [:]], "name": .string(name), "arguments": .object(arguments)],
        ]
        return String(decoding: (try? JSONEncoder().encode(message)) ?? Data(), as: UTF8.self)
    }

    @Test("A missing confirm is refused with what it acknowledges, before Pages is even asked whether it is running")
    func confirmBeforeAvailability() async {
        for tool in ToolCatalog.all() where (tool.inputSchema.objectValue?["required"]?.arrayValue ?? []).contains("confirm") {
            let acknowledged = ToolCatalog.acknowledgement(of: tool)
            #expect(!acknowledged.hasPrefix("its effect"), "\(tool.name)")
        }
        let fake = connection()
        fake.setAvailability(.notRunning)
        let result = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report"], connection: fake)
        #expect(
            result.text == "pages_close_document requires confirm=true, which acknowledges that the document is closed and, unless saving is yes, its unsaved changes are discarded. Nothing was changed.",
            "\(result.text)")
        #expect(result.failure == "ToolError.confirmationRequired" && fake.events.isEmpty)
    }

    @Test("A call that does not finish is abandoned, and the error says whether a change may still happen")
    func abandoned() async {
        let gate = Gate()
        let tools = PageTools(connection: HeldConnection(gate: gate), timeout: .milliseconds(20))
        let write = await tools.handle(ToolCall(name: "pages_create_page", arguments: ["id": "DOC-1"]))
        let read = await tools.handle(ToolCall(name: "pages_list_documents"))
        await gate.release()
        #expect(write.isError && write.failure == "ToolError.timedOut" && write.text.contains("the change may still take effect"))
        #expect(read.isError && read.failure == "ToolError.timedOut" && read.text.contains("A read changes nothing"))
        #expect(write.objects.isEmpty && write.count == 0)
    }

    @Test("A path macOS will not let the server look at is an error that says it was not verified, before anything is sent to Pages")
    func unreadablePath() async {
        let fake = connection()
        let opened = await call("pages_open_document", ["path": "/Users/user/Downloads/Report.pages"], connection: fake, files: UnreadableFiles())
        #expect(opened.isError && opened.failure == "ToolError.unreadablePath")
        #expect(opened.text.contains("did not let this server look at '/Users/user/Downloads/Report.pages' (error \(EPERM))") && opened.text.contains("not verified"))
        let saved = await call(
            "pages_save_document",
            ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": "/Users/user/Downloads/New.pages"], connection: fake, files: UnreadableFiles())
        #expect(saved.isError && saved.failure == "ToolError.unreadablePath")
        #expect(!fake.events.contains { $0.eventID == "save" || $0.eventID == "odoc" })
    }

    @Test("A document's own file whose attributes cannot be read is saved, and the result says the draft mark was not verified")
    func saveInPlaceUnverified() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Doc.pages", FileState(modified: Date(timeIntervalSince1970: 1), size: 10, inode: 5))
        files.markUnreadable("/Users/user/Downloads/Doc.pages")
        let fake = connection()
        fake.answer("get \(document).file", .file("/Users/user/Downloads/Doc.pages"))
        fake.answer("get \(document).imod", .boolean(false))
        let result = await call(
            "pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true], connection: fake, files: files)
        #expect(!result.isError, "\(result.text)")
        #expect(result.text.hasPrefix("Not verified: whether macOS marks '/Users/user/Downloads/Doc.pages' as an unsaved draft"), "\(result.text)")
        #expect(fake.events.contains { $0.eventID == "save" })
    }

    @Test("The same file reached by two paths is the same file, told by its identity and not by its spelling")
    func samePath() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("invented-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("a.pages").path
        let link = folder.appendingPathComponent("link.pages").path
        let other = folder.appendingPathComponent("b.pages").path
        FileManager.default.createFile(atPath: file, contents: Data("x".utf8))
        FileManager.default.createFile(atPath: other, contents: Data("x".utf8))
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file)
        let tools = PageTools(connection: connection())
        #expect(try tools.samePath(file, link))
        #expect(try !tools.samePath(file, other))
        #expect(try tools.samePath(file, folder.path + "/./a.pages"))
    }

    @Test("A table and a text element are named by what tells them apart, with the document's name beside its id")
    func elementsAreNamed() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(3) : nil }
        fake.answer("get \(document).NmTb[2].pnam", .text("Totals"))
        let table = await call("pages_get_table", ["id": "DOC-1", "table": 2], connection: fake)
        #expect(table.text.contains("\"document\":{\"id\":\"DOC-1\",\"name\":\"Report\"}"), "\(table.text)")
        #expect(table.text.contains("\"target\":{\"class\":\"table\",\"index\":2,\"name\":\"Totals\"}"), "\(table.text)")
        #expect(table.objects == [TouchedObject(name: "Report: table 2 \"Totals\"", identifier: "DOC-1 table 2")])
        #expect(!table.objects[0].name.contains("Third"))

        fake.answer("get \(document).pTxt.cpar[3]", .text("Third paragraph\n"))
        let deleted = await call(
            "pages_delete_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "paragraph", "index": 3], connection: fake)
        #expect(deleted.text.contains("\"target\":{\"class\":\"paragraph\",\"index\":3,\"text\":\"Third paragraph\\n\"}"), "\(deleted.text)")
        #expect(deleted.text.contains("\"place\":\"body text of the document\""))
        #expect(deleted.objects == [TouchedObject(name: "Report: paragraph 3", identifier: "DOC-1 paragraph 3")])

        fake.answer("get \(document).sshp[1].pDTx", .text("Headline"))
        let shape = await call("pages_get_item", ["id": "DOC-1", "class": "shape", "index": 1], connection: fake)
        #expect(shape.text.contains("\"target\":{\"class\":\"shape\",\"index\":1,\"text\":\"Headline\"}"), "\(shape.text)")
        #expect(shape.objects == [TouchedObject(name: "Report: shape 1", identifier: "DOC-1 shape 1")])
    }

    @Test("A listing names the document it listed, and every object it returned")
    func listingsNameTheirObjects() async {
        let fake = connection()
        fake.react { event in
            guard event.eventID == "cnte", case .type(let kind)? = event.parameter("kocl") else { return nil }
            return .integer(kind == ItemClass.shape.code ? 2 : 0)
        }
        let items = await call("pages_list_items", ["id": "DOC-1"], connection: fake)
        #expect(items.text.contains("\"document\":{\"id\":\"DOC-1\",\"name\":\"Report\"}") && items.text.contains("\"place\":\"document\""), "\(items.text)")
        #expect(items.objects == [TouchedObject(name: "Report", identifier: "DOC-1")] && items.count == 2)

        let templates = FakePagesConnection()
        templates.answer("get app.tmpl[*].ID  ", .list([.text("T-1")]))
        templates.answer("get app.tmpl[*].pnam", .list([.text("Blank")]))
        let listed = await call("pages_list_templates", connection: templates)
        #expect(listed.objects == [TouchedObject(name: "Blank", identifier: "T-1")])

        let documents = connection()
        documents.answer("get app.docu[*].pnam", .list([.text("Report")]))
        let rows = await call("pages_list_documents", connection: documents)
        #expect(rows.objects == [TouchedObject(name: "Report", identifier: "DOC-1")])
    }

    @Test("A password is in no line of the log, and the log of a refused delete holds the name that was expected")
    func logHoldsNoPassword() async {
        let secret = "correct-horse-battery"
        let lines = Mutex<[String]>([])
        let fake = connection()
        fake.fail("NmTbPset", EventFailure(number: -10000, message: "cannot use \(secret)"))
        fake.fail("NmTbPdel", EventFailure(number: -10000, message: "rejected \(secret.reversed().map(String.init).joined())"))
        let handler = PagesMCPServer.handler(
            tools: PageTools(connection: fake, files: MutableFiles()), log: { line in lines.withLock { $0.append(line) } })
        var answers: [String] = []
        for (name, arguments): (String, [String: Value]) in [
            ("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": .string(secret)]),
            ("pages_remove_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": .string(secret)]),
            ("pages_remove_password", ["id": "DOC-1", "expected_name": "Other", "confirm": true, "password": .string(secret)]),
            ("pages_delete_item", ["id": "DOC-1", "expected_name": "Other", "confirm": true, "class": "shape", "index": 1]),
        ] {
            answers.append(await handler.respond(to: rpc(name, arguments)) ?? "")
        }
        #expect(!answers.joined().contains(secret))
        #expect(!answers.joined().contains(String(secret.reversed())))
        let logged = lines.withLock { $0 }
        #expect(!logged.joined().contains(secret))
        #expect(!logged.joined().contains(String(secret.reversed())))
        #expect(logged.contains { $0.contains("\"tool\":\"pages_delete_item\"") && $0.contains("\"phase\":\"begin\"") && $0.contains("\"name\":\"Other\"") })
        #expect(logged.contains { $0.contains("\"tool\":\"pages_delete_item\"") && $0.contains("\"phase\":\"end\"") && $0.contains("\"error\":\"ToolError.nameMismatch\"") && $0.contains("\"outcome\":\"failed\"") })
        #expect(answers.last?.contains("is named 'Report', not 'Other'. Nothing was changed.") == true)
    }

    @Test("A success is logged once for a read and twice for a delete, with the document's name and id")
    func logOfSuccess() async {
        let lines = Mutex<[String]>([])
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(2) : nil }
        let handler = PagesMCPServer.handler(
            tools: PageTools(connection: fake, files: MutableFiles()), log: { line in lines.withLock { $0.append(line) } })
        _ = await handler.respond(to: rpc("pages_get_table", ["id": "DOC-1", "table": 1]))
        _ = await handler.respond(
            to: rpc("pages_delete_row_or_column", ["id": "DOC-1", "expected_name": "report", "confirm": true, "table": 1, "class": "row", "index": 1]))
        let logged = lines.withLock { $0 }
        #expect(logged.count == 3, "\(logged)")
        #expect(logged.filter { $0.contains("pages_get_table") }.count == 1)
        let deletes = logged.filter { $0.contains("pages_delete_row_or_column") }
        #expect(deletes.count == 2 && deletes[0].contains("\"phase\":\"begin\"") && deletes[1].contains("\"phase\":\"end\""))
        #expect(deletes[1].contains("\"outcome\":\"done\"") && deletes[1].contains("\"identifier\":\"DOC-1 table 1\""), "\(deletes[1])")
        #expect(deletes[1].contains("\"effect\":\"delete\"") && deletes[1].contains("\"object\":\"row or column\""))
    }

    @Test("One text element is read whole through a window, and not together with a page of the listing")
    func oneElementWhole() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(3) : nil }
        fake.answer("get \(document).pTxt.cpar[2]", .text(String(repeating: "w", count: 500)))
        let first = await call("pages_list_text", ["id": "DOC-1", "class": "paragraph", "index": 2, "max_characters": 300], connection: fake)
        #expect(first.text.contains("Characters 1–300 of 500. Pass character_offset=300 for the rest."), "\(first.text)")
        let rest = await call("pages_list_text", ["id": "DOC-1", "class": "paragraph", "index": 2, "character_offset": 300], connection: fake)
        #expect(rest.text.contains("Characters 301–500 of 500. That is all.") && rest.text.contains("\"element\""))
        let both = await call("pages_list_text", ["id": "DOC-1", "class": "paragraph", "index": 2, "limit": 5], connection: fake)
        #expect(both.isError)
    }

    @Test("A sort of every row on a table with header rows says to pass inRows, and one without says nothing")
    func sortHeaderNote() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(3) : nil }
        fake.answer("get \(document).NmTb[1].NmHr", .integer(2))
        let headed = await call("pages_sort_table", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "by": "B"], connection: fake)
        #expect(headed.text.contains("inRows from row 3"), "\(headed.text)")
        let plain = connection()
        plain.react { $0.eventID == "cnte" ? .integer(3) : nil }
        let unheaded = await call("pages_sort_table", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "by": "B"], connection: plain)
        #expect(!unheaded.text.contains("headerRows"), "\(unheaded.text)")
    }

    @Test("A sort takes a column letter or a number and returns the sorted column, and a write returns what it read back")
    func sortAndWrite() async {
        let fake = connection()
        fake.react { $0.eventID == "cnte" ? .integer(3) : nil }
        for row in 1...3 { fake.answer("get \(document).NmTb[1].NmCl[\"B\(row)\"].NMCv", .text("v\(row)")) }
        for by: Value in ["B", 2, "b"] {
            let sorted = await call("pages_sort_table", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "by": by], connection: fake)
            #expect(!sorted.isError && sorted.text.contains("\"by\":\"B\"") && sorted.text.contains("{\"cell\":\"B3\",\"value\":\"v3\"}"), "\(sorted.text)")
        }
        let bad = await call("pages_sort_table", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "by": "B2"], connection: fake)
        #expect(bad.isError && bad.text.contains("column letter"))
        fake.answer("get \(document).NmTb[1].NmCl[\"A1\"].NMCv", .text("x"))
        let written = await call("pages_write_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1", "values": [["x"]]], connection: fake)
        #expect(written.text.contains("\"valuesReadBack\":[[\"x\"]]"), "\(written.text)")
    }

    @Test("A save path must end in .pages and sit in a folder that exists")
    func savePath() async {
        let fake = connection()
        for path in ["/Users/user/Downloads/New.pdf", "/Users/user/Downloads/Missing/New.pages"] {
            let result = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": .string(path)], connection: fake)
            #expect(result.isError && result.text.contains("path"), "\(path): \(result.text)")
        }
        #expect(!fake.events.contains { $0.eventID == "save" })
    }

    @Test("A link inside a chosen folder that leads out of it is refused, and the status shows the chosen folders")
    func linkOut() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "pages-folders-\(UUID().uuidString)")
        let work = root.appending(path: "Work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("invented".utf8).write(to: root.appending(path: "Out.pages"))
        try FileManager.default.createSymbolicLink(at: work.appending(path: "In.pages"), withDestinationURL: root.appending(path: "Out.pages"))
        let folders = ChosenFolders(paths: [work.resolvingSymlinksInPath().path], canWrite: true)
        let tools = PageTools(connection: connection(), files: LocalFileInspector(), folders: folders, timeout: .seconds(5))
        let opened = await tools.handle(ToolCall(name: "pages_open_document", arguments: ["path": .string(work.appending(path: "In.pages").path)]))
        #expect(opened.failure == "ToolError.outsideChosenFolders" && opened.text.contains("pages_choose_folder"), "\(opened.text)")
        let status = await tools.handle(ToolCall(name: "pages_status"))
        #expect(status.text.contains("pages_choose_folder") && status.text.contains("Work"))
    }

    @Test("A destination or a source outside the chosen folders is refused before any event, and the refusal names the tool that chooses one")
    func foldersPassedOn() async {
        let fake = connection()
        let files = MutableFiles()
        files.put("/Users/user/Elsewhere", FileState(modified: nil, size: 0, inode: 2))
        let save = await call("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": "/Users/user/Elsewhere/A.pages"], connection: fake, files: files)
        let export = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Documents/A.pdf", "as": "pdf"], connection: fake, files: files)
        let open = await call("pages_open_document", ["path": "/Users/user/Elsewhere/A.pages"], connection: fake, files: files)
        #expect(save.failure == "ToolError.outsideChosenFolders" && export.failure == "ToolError.outsideChosenFolders" && open.failure == "ToolError.outsideChosenFolders")
        #expect(save.text.contains("pages_choose_folder") && open.text.contains("pages_choose_folder") && save.text.contains("nothing was sent to Pages"))
        #expect(fake.events.allSatisfy { ["getd", "cnte"].contains($0.eventID.description) })
    }

    @Test("A write Pages itself fails says what to do and that an alert may need dismissing, and a name ignores .pages")
    func pagesFailsToWrite() async {
        let fake = connection()
        fake.fail("expo app.docu[1]", EventFailure(number: 6, message: nil))
        let export = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/A.pdf", "as": "pdf"], connection: fake)
        #expect(export.failure == "ToolError.pagesCouldNotWrite" && export.text.contains("alert") && export.text.contains("chosen folder"), "\(export.text)")
        #expect(DocumentHandle.sameName("Report.pages", " report ") && DocumentHandle.sameName("Report", "REPORT.pages") && !DocumentHandle.sameName("Report", "Reports"))
    }
}
