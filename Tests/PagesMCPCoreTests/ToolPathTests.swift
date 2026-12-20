import Foundation
import Synchronization
import Testing

@testable import PagesMCPCore

@Suite("Every tool: its main path, its refusals and its bounds")
struct ToolPathTests {

    private let document = "app.docu[1]"

    private func ready(counting total: Int? = nil) -> FakePagesConnection {
        let connection = FakePagesConnection()
        Fixtures.oneDocument(connection)
        if let total { connection.react { $0.eventID == "cnte" ? .integer(total) : nil } }
        return connection
    }

    private func written(_ connection: FakePagesConnection, _ identifier: String) -> [ScriptEvent] {
        connection.events.filter { $0.eventID.description == identifier }
    }

    private func target(of event: ScriptEvent?) -> String {
        if case .specifier(let specifier)? = event?.directObject { return describe(specifier) }
        return "none"
    }

    @Test("pages_status reads the application's name, version and frontmost state, and the limits in force")
    func status() async {
        let fake = FakePagesConnection()
        fake.answer("get app.pnam", .text("Pages"))
        fake.answer("get app.vers", .text("99.0"))
        fake.answer("get app.pisf", .boolean(false))
        let result = await call("pages_status", connection: fake)
        #expect(!result.isError)
        #expect(result.text.contains("\"name\":\"Pages\"") && result.text.contains("\"version\":\"99.0\"") && result.text.contains("\"frontmost\":false"))
        #expect(result.text.contains("\"callDeadlineSeconds\":5"))
        let denied = FakePagesConnection()
        denied.setAvailability(.automationDenied)
        let refused = await call("pages_status", connection: denied)
        #expect(!refused.isError && refused.text.contains("automationDenied") && !refused.text.contains("\"version\""))
        #expect(denied.events.isEmpty)
    }

    @Test("pages_get_document reads the body of one section, refuses a section with a page range, and moves a window into its range")
    func getDocumentSection() async {
        let fake = ready(counting: 2)
        fake.answer("get \(document).cSec[2].pTxt", .text("second section"))
        let result = await call("pages_get_document", ["id": "DOC-1", "section": 2], connection: fake)
        #expect(!result.isError && result.text.contains("second section"), "\(result.text)")
        let both = await call("pages_get_document", ["id": "DOC-1", "section": 1, "first_page": 1], connection: ready(counting: 2))
        #expect(both.isError && both.text.contains("not both"))
        let missing = await call("pages_get_document", ["id": "DOC-1", "section": 3], connection: fake)
        #expect(missing.isError && missing.text.contains("There is no section 3"))
        let over = await call("pages_get_document", ["id": "DOC-1", "max_characters": 0, "character_offset": -5], connection: fake)
        #expect(over.text.contains("max_characters=0 is outside 1–\(Configuration.maxCharactersRange.upperBound); 1 was used."))
        #expect(over.text.contains("character_offset=-5 is outside 0–\(Configuration.offsetRange.upperBound); 0 was used."))
    }

    @Test("pages_create_document makes a blank document, or one from a template file, and refuses a template file that is not there")
    func createDocument() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Letter.template", FileState(modified: nil, size: 1, inode: 1))
        let ids = Mutex(["DOC-1"])
        let fake = FakePagesConnection()
        fake.react { event in
            if event.eventID == "getd", case .specifier(let target)? = event.directObject, describe(target) == "app.docu[*].ID  " {
                return .list(ids.withLock { $0 }.map(EventValue.text))
            }
            if event.eventID == "crel" { ids.withLock { $0.append("DOC-\($0.count + 1)") }; return .missing }
            return nil
        }
        let blank = await call("pages_create_document", connection: fake, files: files)
        #expect(!blank.isError, "\(blank.text)")
        #expect(blank.text.contains("rename it within seconds") && blank.text.contains("iCloud Drive"), "\(blank.text)")
        #expect(fake.events.first { $0.eventID == "crel" }?.parameter("prdt") == nil)
        let fromFile = await call("pages_create_document", ["templateFile": "/Users/user/Downloads/Letter.template"], connection: fake, files: files)
        #expect(!fromFile.isError, "\(fromFile.text)")
        #expect(fake.events.last { $0.eventID == "crel" }?.parameter("data") == .file("/Users/user/Downloads/Letter.template"))
        let missing = await call("pages_create_document", ["templateFile": "/Users/user/Downloads/Nothing.template"], connection: fake, files: files)
        #expect(missing.isError && missing.text.contains("no file is at"))
        #expect(fake.events.filter { $0.eventID == "crel" }.count == 2)
    }

    @Test("pages_create_document says so when Pages made a document and no single new id appeared")
    func createDocumentAmbiguous() async {
        let fake = ready()
        let result = await call("pages_create_document", connection: fake)
        #expect(result.isError && result.text.contains("no single new id appeared"))
    }

    @Test("pages_open_document sends the file to Pages and answers with the document it opened")
    func openDocument() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Report.pages", FileState(modified: nil, size: 1, inode: 1))
        let fake = ready()
        fake.react { event in
            event.eventClass == "aevt" && event.eventID == "odoc" ? .specifier(Specifier.application.element(PagesTerms.document, 1)) : nil
        }
        let result = await call("pages_open_document", ["path": "/Users/user/Downloads/Report.pages"], connection: fake, files: files)
        #expect(!result.isError && result.text.contains("\"id\":\"DOC-1\""), "\(result.text)")
        #expect(fake.events.first { $0.eventID == "odoc" }?.directObject == .file("/Users/user/Downloads/Report.pages"))
        let relative = await call("pages_open_document", ["path": "Report.pages"], connection: fake, files: files)
        #expect(relative.isError && relative.text.contains("absolute path"))
    }

    @Test("pages_update_document sets facing pages, replaces the body of a section, selects items, and refuses a call that sets nothing")
    func updateDocument() async {
        let fake = ready(counting: 3)
        let facing = await call("pages_update_document", ["id": "DOC-1", "facingPages": true], connection: fake)
        #expect(!facing.isError, "\(facing.text)")
        #expect(fake.events.first { $0.eventID == "setd" }?.parameter("data") == .boolean(true))
        let section = await call("pages_update_document", ["id": "DOC-1", "section": 2, "bodyText": "Whole new text", "confirm": true, "expected_name": "Report"], connection: fake)
        #expect(!section.isError, "\(section.text)")
        let body = fake.events.last { $0.eventID == "setd" }
        #expect(target(of: body) == "\(document).cSec[2].pTxt" && body?.parameter("data") == .text("Whole new text"))
        let selecting = await call("pages_update_document", ["id": "DOC-1", "selection": [["class": "shape", "index": 2, "page": 1]]], connection: fake)
        #expect(!selecting.isError, "\(selecting.text)")
        let selected = fake.events.last { $0.eventID == "setd" }
        #expect(target(of: selected) == "\(document).sele")
        #expect(selected?.parameter("data") == .list([.specifier(Specifier.application.element(PagesTerms.document, 1).element(PagesTerms.page, 1).element(ItemClass.shape.code, 2))]))
        let nothing = await call("pages_update_document", ["id": "DOC-1"], connection: fake)
        #expect(nothing.isError && nothing.text.contains("nothing was asked to change"))
        let stray = await call("pages_update_document", ["id": "DOC-1", "selection": [["class": "shape", "index": 1, "colour": 1]]], connection: fake)
        #expect(stray.isError && stray.text.contains("colour"))
        let page = await call("pages_update_document", ["id": "DOC-1", "section": 1, "page": 1, "facingPages": true], connection: fake)
        #expect(page.isError && page.text.contains("not both"))
    }

    @Test("pages_close_document saves to a new path only, and never to one that exists")
    func closeSaving() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Taken.pages", FileState(modified: nil, size: 1, inode: 1))
        let fake = ready()
        fake.answer("get \(document).imod", .boolean(true))
        let taken = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "saving": "yes", "savingIn": "/Users/user/Downloads/Taken.pages"], connection: fake, files: files)
        #expect(taken.isError && taken.text.contains("never overwrites"))
        let stray = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "savingIn": "/Users/user/Downloads/New.pages", "confirm": true], connection: fake, files: files)
        #expect(stray.isError && stray.text.contains("only applies with saving=yes"))
        #expect(!fake.events.contains { $0.eventID == "clos" })
        fake.react { event in
            if event.eventID == "clos" { files.put("/Users/user/Downloads/New.pages", FileState(modified: nil, size: 4, inode: 4)) }
            return nil
        }
        let saved = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "saving": "yes", "savingIn": "/Users/user/Downloads/New.pages"], connection: fake, files: files)
        #expect(!saved.isError, "\(saved.text)")
        let sent = fake.events.first { $0.eventID == "clos" }
        #expect(sent?.parameter("savo") == .enumerated("yes ") && sent?.parameter("kfil") == .file("/Users/user/Downloads/New.pages"))
        let bad = await call("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "saving": "ask"], connection: fake, files: files)
        #expect(bad.isError && bad.text.contains("expected one of yes, no"))
    }

    @Test("pages_export_document sends each format's code with a destination of the extension that format takes")
    func exportFormats() async {
        let cases: [(String, String, String)] = [
            ("pdf", "pdf", "Ppdf"), ("microsoftWord", "docx", "Pwrd"), ("epub", "epub", "Pepu"),
            ("unformattedText", "txt", "Ptxf"), ("formattedText", "rtf", "Prtf"), ("pages09", "pages", "PPag"),
        ]
        for (format, ending, code) in cases {
            let files = MutableFiles()
            let fake = ready()
            let path = "/Users/user/Downloads/Copy.\(ending)"
            fake.react { event in
                if event.eventID == "expo" { files.put(path, FileState(modified: nil, size: 2, inode: 2)) }
                return nil
            }
            let result = await call("pages_export_document", ["id": "DOC-1", "to": .string(path), "as": .string(format)], connection: fake, files: files)
            #expect(!result.isError, "\(format): \(result.text)")
            let sent = fake.events.first { $0.eventID == "expo" }
            #expect(sent?.parameter("exft") == .enumerated(Code(code)) && sent?.parameter("pfil") == .file(path), "\(format)")
            #expect(sent?.parameter("expr") == nil, "\(format)")
        }
    }

    @Test("pages_export_document passes the EPUB and the common options under the codes of the dictionary")
    func exportOptions() async {
        let files = MutableFiles()
        let fake = ready()
        fake.react { event in
            if event.eventID == "expo" { files.put("/Users/user/Downloads/Book.epub", FileState(modified: nil, size: 2, inode: 2)) }
            return nil
        }
        let result = await call(
            "pages_export_document",
            [
                "id": "DOC-1", "to": "/Users/user/Downloads/Book.epub", "as": "epub", "title": "T", "author": "A", "genre": "G",
                "language": "en", "publisher": "P", "cover": true, "fixedLayout": false, "passwordHint": "hint",
                "includeComments": true, "includeAnnotations": false,
            ], connection: fake, files: files)
        #expect(!result.isError, "\(result.text)")
        guard case .record(let fields)? = fake.events.first(where: { $0.eventID == "expo" })?.parameter("expr") else {
            Issue.record("no options")
            return
        }
        let sent = Dictionary(uniqueKeysWithValues: fields.map { ($0.key.description, $0.value) })
        let expected: [String: EventValue] = [
            "Pxet": .text("T"), "Pxea": .text("A"), "Pxeg": .text("G"), "Pxel": .text("en"), "Pxep": .text("P"),
            "Pxec": .boolean(true), "Pxef": .boolean(false), "PxPH": .text("hint"), "PxRC": .boolean(true), "PxRA": .boolean(false),
        ]
        #expect(sent == expected)
        let wrongQuality = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/x.pdf", "as": "pdf", "imageQuality": "perfect"], connection: fake, files: files)
        #expect(wrongQuality.isError && wrongQuality.text.contains("good, better, best"))
        let unknownFormat = await call("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/x.pdf", "as": "html"], connection: fake, files: files)
        #expect(unknownFormat.isError)
    }

    @Test("A password is refused empty, sent as given with its hint and keychain flag, and never echoed by an error")
    func passwordsAndErrors() async {
        let fake = ready()
        let empty = await call("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": ""], connection: fake)
        let missing = await call("pages_remove_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true], connection: fake)
        let number = await call("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": 12_345], connection: fake)
        #expect(empty.isError && missing.isError && number.isError)
        #expect(!fake.events.contains { $0.eventID == "Pset" || $0.eventID == "Pdel" })
        let kept = await call("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": "  spaced pass  ", "savingInKeychain": true], connection: fake)
        #expect(!kept.isError)
        let sent = fake.events.first { $0.eventID == "Pset" }
        #expect(sent?.directObject == .text("  spaced pass  ") && sent?.parameter("Pkch") == .boolean(true) && sent?.parameter("Pdoc") != nil)

        let refusing = ready()
        refusing.fail("NmTbPset", EventFailure(number: -10000, message: "cannot use hunter-two as a password"))
        refusing.fail("NmTbPdel", EventFailure(number: -10000, message: "hunter-two is wrong"))
        refusing.fail("expo app.docu[1]", EventFailure(number: -10000, message: "export with hunter-two failed"))
        let files = MutableFiles()
        let attempts: [(String, [String: Value])] = [
            ("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": "hunter-two"]),
            ("pages_remove_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": "hunter-two"]),
            ("pages_export_document", ["id": "DOC-1", "password": "hunter-two", "to": "/Users/user/Downloads/p.pdf", "as": "pdf"]),
        ]
        for (name, arguments) in attempts {
            let result = await call(name, arguments, connection: refusing, files: files)
            #expect(result.isError && !result.text.contains("hunter-two") && result.text.contains("error -10000"), "\(name): \(result.text)")
        }
        let short = await call("pages_set_password", ["id": "GONE", "expected_name": "Report", "confirm": true, "password": "e"], connection: ready(), files: files)
        #expect(short.isError && short.text.contains("No open document has the id 'GONE'"), "\(short.text)")
        let payload = ToolError.pagesFailure(number: 1, message: "hunter-two")
        #expect(!Diagnostics.kind(of: payload).contains("hunter-two"))
    }

    @Test("pages_print_document sends the settings under the codes of the dictionary, with the dialog off unless asked")
    func printing() async {
        let fake = ready(counting: 3)
        let result = await call(
            "pages_print_document",
            [
                "id": "DOC-1", "confirm": true, "expected_name": "Report", "copies": 2, "collating": true, "startingPage": 1, "endingPage": 2,
                "pagesAcross": 2, "pagesDown": 1, "requestedPrintTime": "2026-08-12T09:00:00+02:00",
                "errorHandling": "detailed", "faxNumber": "555", "targetPrinter": "Office",
            ], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let sent = fake.events.first { $0.eventID == "pdoc" }
        #expect(sent?.parameter("pdlg") == .boolean(false))
        guard case .record(let fields)? = sent?.parameter("prdt") else {
            Issue.record("no settings")
            return
        }
        let settings = Dictionary(uniqueKeysWithValues: fields.map { ($0.key.description, $0.value) })
        #expect(Set(settings.keys) == ["lwcp", "lwcl", "lwfp", "lwlp", "lwla", "lwld", "lwqt", "lweh", "faxn", "trpr"])
        #expect(settings["lweh"] == .enumerated("lwdt") && settings["lwcp"] == .integer(2))
        #expect(settings["lwqt"] == .date(Date(timeIntervalSince1970: 1_786_518_000)))
        let dialog = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "printDialog": true], connection: fake)
        #expect(!dialog.isError)
        let last = fake.events.last { $0.eventID == "pdoc" }
        #expect(last?.parameter("pdlg") == .boolean(true) && last?.parameter("prdt") == nil)
    }

    @Test("pages_print_document refuses a page the document lacks, a bad time and an unknown error handling, and moves counts into range")
    func printingRefusals() async {
        let fake = ready(counting: 3)
        let beyond = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "endingPage": 9], connection: fake)
        #expect(beyond.isError && beyond.text.contains("There is no page 9: the container holds 3"))
        let time = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "requestedPrintTime": "tomorrow"], connection: fake)
        #expect(time.isError && time.text.contains("a date that exists"))
        let impossible = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "requestedPrintTime": "2026-02-30T09:00:00+01:00"], connection: fake)
        #expect(impossible.isError && impossible.text.contains("a date that exists"), "\(impossible.text)")
        let handling = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "errorHandling": "loud"], connection: fake)
        #expect(handling.isError)
        let layout = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "pagesAcross": 17, "copies": 0], connection: fake)
        #expect(layout.text.contains("pagesAcross=17 is outside 1–16; 16 was used.") && layout.text.contains("copies=0 is outside 1–9999; 1 was used."))
        #expect(fake.events.filter { $0.eventID == "pdoc" }.count == 1)
    }

    @Test("pages_list_text reads the object text of a shape, shows a placeholder's tag, and refuses an item index without its class")
    func listText() async {
        let fake = ready(counting: 2)
        fake.answer("get \(document).sshp[1].pDTx.cpla[1].cplt", .text("Title"))
        let placeholders = await call("pages_list_text", ["id": "DOC-1", "class": "placeholderText", "itemClass": "shape", "itemIndex": 1], connection: fake)
        #expect(!placeholders.isError, "\(placeholders.text)")
        #expect(placeholders.text.contains("\"tag\":\"Title\"") && placeholders.text.contains("\"index\":1"))
        let stray = await call("pages_list_text", ["id": "DOC-1", "class": "word", "itemIndex": 1], connection: fake)
        #expect(stray.isError && stray.text.contains("needs 'itemClass'"))
        let unknown = await call("pages_list_text", ["id": "DOC-1", "class": "sentence"], connection: fake)
        #expect(unknown.isError && unknown.text.contains("paragraph, word, character, placeholderText"))
        let image = await call("pages_list_text", ["id": "DOC-1", "class": "word", "itemClass": "image", "itemIndex": 1], connection: fake)
        #expect(image.isError)
    }

    @Test("pages_update_text sets a placeholder's tag, refuses a tag on any other text, and moves a size into its range")
    func updateTextTag() async {
        let fake = ready(counting: 3)
        let tagged = await call("pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "placeholderText", "index": 2, "tag": "Name"], connection: fake)
        #expect(!tagged.isError, "\(tagged.text)")
        let set = fake.events.first { $0.eventID == "setd" }
        #expect(target(of: set) == "\(document).pTxt.cpla[2].cplt" && set?.parameter("data") == .text("Name"))
        let wrong = await call("pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "word", "index": 1, "tag": "Name"], connection: fake)
        #expect(wrong.isError && wrong.text.contains("only a placeholderText has a tag"))
        let size = await call("pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "word", "index": 1, "size": 0.5], connection: fake)
        #expect(size.text.contains("size=0.5 is outside 1.0–10000.0; 1.0 was used."), "\(size.text)")
        let missing = await call("pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "word", "index": 9, "text": "x"], connection: fake)
        #expect(missing.isError && missing.text.contains("There is no word 9"))
    }

    @Test("pages_delete_text deletes a paragraph and reports what was deleted, and refuses a placeholder")
    func deleteText() async {
        let fake = ready(counting: 4)
        fake.answer("get \(document).pTxt.cpar[3]", .text("Third paragraph\n"))
        let result = await call("pages_delete_text", ["id": "DOC-1", "expected_name": "Report", "class": "paragraph", "index": 3, "confirm": true], connection: fake)
        #expect(!result.isError && result.text.contains("Third paragraph"), "\(result.text)")
        #expect(target(of: fake.events.first { $0.eventID == "delo" }) == "\(document).pTxt.cpar[3]")
        let placeholder = await call("pages_delete_text", ["id": "DOC-1", "expected_name": "Report", "class": "placeholderText", "index": 1, "confirm": true], connection: fake)
        #expect(placeholder.isError && placeholder.text.contains("pages_update_text"))
        #expect(fake.events.filter { $0.eventID == "delo" }.count == 1)
        let beyond = await call("pages_delete_text", ["id": "DOC-1", "expected_name": "Report", "class": "paragraph", "index": 9, "confirm": true], connection: fake)
        #expect(beyond.isError && beyond.text.contains("There is no paragraph 9"))
    }

    @Test("pages_create_page and pages_create_section make one at the end and say how many there are")
    func createPageAndSection() async {
        for (tool, kind, word) in [("pages_create_page", PagesTerms.page, "pages"), ("pages_create_section", PagesTerms.section, "sections")] {
            let fake = ready(counting: 4)
            let result = await call(tool, ["id": "DOC-1"], connection: fake)
            #expect(!result.isError && result.text.contains("\"\(word)\":5"), "\(tool): \(result.text)")
            let made = fake.events.first { $0.eventID == "crel" }
            #expect(made?.parameter("kocl") == .type(kind))
            #expect(made?.parameter("insh") == nil)
            #expect(made?.subject == Specifier.application.element(PagesTerms.document, 1))
        }
        let unknown = await call("pages_create_page", ["id": "GONE"], connection: ready())
        #expect(unknown.isError)
    }

    @Test("pages_list_documents that runs out of its time budget returns the rows it read and says so")
    func listDocumentsPartial() async {
        let fake = ready()
        let result = await call("pages_list_documents", connection: fake, readBudget: .seconds(-1))
        #expect(result.text.contains("Partial: the time limit was reached after 0 documents. Narrow by limit."), "\(result.text)")
    }

    @Test("pages_write_range refuses a date that does not exist, and accepts one with fractional seconds")
    func writeDates() async {
        let fake = ready(counting: 5)
        let impossible = await call("pages_write_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1", "values": [[["date": "2026-02-30T09:00:00Z"]]]], connection: fake)
        #expect(impossible.isError && impossible.text.contains("{\"date\": text}, with a date that exists"), "\(impossible.text)")
        #expect(!fake.events.contains { $0.eventID == "setd" })
        let fractional = await call("pages_write_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1", "values": [[["date": "2026-02-28T09:00:00.250+01:00"]]]], connection: fake)
        #expect(!fractional.isError, "\(fractional.text)")
    }

    @Test("An image's file is checked and sent the same way when it is made and when it is changed")
    func imageFile() async {
        let files = MutableFiles()
        files.put("/Users/user/Downloads/Picture.png", FileState(modified: nil, size: 1, inode: 1))
        let fake = ready(counting: 1)
        let changed = await call("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "image", "index": 1, "fileName": "/Users/user/Downloads/Picture.png"], connection: fake, files: files)
        #expect(!changed.isError, "\(changed.text)")
        #expect(fake.events.first { $0.eventID == "setd" }?.parameter("data") == .file("/Users/user/Downloads/Picture.png"))
        let missing = await call("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "image", "index": 1, "fileName": "/Users/user/Downloads/Nothing.png"], connection: fake, files: files)
        #expect(missing.isError && missing.text.contains("no file is at"))
        let relative = await call("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "image", "index": 1, "fileName": "Picture.png"], connection: fake, files: files)
        #expect(relative.isError && relative.text.contains("absolute path"))
        #expect(fake.events.filter { $0.eventID == "setd" }.count == 1)
    }

    @Test("pages_print_document refuses an empty requestedPrintTime instead of printing at once")
    func emptyPrintTime() async {
        let fake = ready(counting: 3)
        let result = await call("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "requestedPrintTime": " "], connection: fake)
        #expect(result.isError && result.text.contains("a date that exists"))
        #expect(!fake.events.contains { $0.eventID == "pdoc" })
    }

    @Test("pages_get_item reads a table's ranges, and pages_delete_item deletes the numbered item")
    func tableItemAndDelete() async {
        let fake = ready(counting: 2)
        fake.answer("get \(document).cPag[1].NmTb[2].NMTc.pnam", .text("A1:C3"))
        fake.answer("get \(document).cPag[1].NmTb[2].NMTs.pnam", .text("B2"))
        let read = await call("pages_get_item", ["id": "DOC-1", "class": "table", "index": 2, "page": 1], connection: fake)
        #expect(!read.isError, "\(read.text)")
        #expect(read.text.contains("\"cellRange\":\"A1:C3\"") && read.text.contains("\"selectionRange\":\"B2\""))
        let deleted = await call("pages_delete_item", ["id": "DOC-1", "expected_name": "Report", "class": "image", "index": 1, "confirm": true], connection: fake)
        #expect(!deleted.isError && deleted.text.contains("\"deleted\":\"image\""))
        #expect(target(of: fake.events.first { $0.eventID == "delo" }) == "\(document).imag[1]")
        let beyond = await call("pages_delete_item", ["id": "DOC-1", "expected_name": "Report", "class": "image", "index": 5, "confirm": true], connection: fake)
        #expect(beyond.isError && beyond.text.contains("There is no image 5"))
        let section = await call("pages_get_item", ["id": "DOC-1", "class": "shape", "index": 1, "section": 1, "page": 1], connection: fake)
        #expect(section.isError && section.text.contains("not both"))
    }

    @Test("pages_get_table reads the table's properties and ranges, and pages_update_table sets them within their bounds")
    func tables() async {
        let fake = ready(counting: 2)
        fake.answer("get \(document).NmTb[1].NmTr", .integer(4))
        fake.answer("get \(document).NmTb[1].NmTc", .integer(3))
        fake.answer("get \(document).NmTb[1].NMTc.pnam", .text("A1:C4"))
        let read = await call("pages_get_table", ["id": "DOC-1", "table": 1], connection: fake)
        #expect(!read.isError && read.text.contains("\"rowCount\":4") && read.text.contains("\"columnCount\":3") && read.text.contains("\"cellRange\":\"A1:C4\""), "\(read.text)")
        let changed = await call("pages_update_table", ["id": "DOC-1", "table": 1, "rowCount": 100_001, "headerRowCount": 1, "name": "Costs", "selectionRange": "b2:c3"], connection: fake)
        #expect(!changed.isError, "\(changed.text)")
        #expect(changed.text.contains("rowCount=100001 is outside 1–100000; 100000 was used."))
        let sets = fake.events.filter { $0.eventID == "setd" }
        let byTarget = Dictionary(uniqueKeysWithValues: sets.map { (target(of: $0), $0.parameter("data")) })
        #expect(byTarget["\(document).NmTb[1].NmTr"] == .integer(100_000))
        #expect(byTarget["\(document).NmTb[1].pnam"] == .text("Costs"))
        #expect(byTarget["\(document).NmTb[1].NmHr"] == .integer(1))
        #expect(byTarget["\(document).NmTb[1].NMTs"] == .specifier(Specifier.application.element(PagesTerms.document, 1).element(PagesTerms.table, 1).named(PagesTerms.range, "B2:C3")))
        let nothing = await call("pages_update_table", ["id": "DOC-1", "table": 1], connection: fake)
        #expect(nothing.isError && nothing.text.contains("nothing was asked to change"))
        let beyond = await call("pages_get_table", ["id": "DOC-1", "table": 3], connection: fake)
        #expect(beyond.isError && beyond.text.contains("There is no table 3"))
        let badRange = await call("pages_update_table", ["id": "DOC-1", "table": 1, "selectionRange": "B"], connection: fake)
        #expect(badRange.isError && badRange.text.contains("expected a cell or a range"))
    }

    @Test("pages_update_table refuses a lower rowCount or columnCount, names the tool that deletes them and changes nothing")
    func updateTableNeverDeletes() async {
        for property in ["rowCount", "columnCount"] {
            let fake = ready(counting: 2)
            fake.answer("get \(document).NmTb[1].NmTr", .integer(4))
            let result = await call("pages_update_table", ["id": "DOC-1", "table": 1, .init(stringLiteral: property): 1], connection: fake)
            #expect(result.isError && result.text.contains("pages_delete_row_or_column") && result.text.contains(property), "\(result.text)")
            #expect(!fake.events.contains { $0.eventID == "setd" })
        }
        let named = await call("pages_update_table", ["id": "DOC-1", "table": 1, "name": "T", "expected_name": "Report", "confirm": true], connection: ready(counting: 2))
        #expect(named.isError && named.text.contains("is not an argument of pages_update_table"))
    }

    @Test("pages_format_range sets each property under its code, and pages_clear_range, merge and unmerge send their commands")
    func rangeCommands() async {
        let fake = ready(counting: 5)
        let formatted = await call(
            "pages_format_range",
            ["id": "DOC-1", "table": 1, "range": "A1:B2", "fontName": "Menlo", "fontSize": 0, "format": "currency", "alignment": "right", "textColor": [0, 0, 65_535], "textWrap": true],
            connection: fake)
        #expect(!formatted.isError, "\(formatted.text)")
        #expect(formatted.text.contains("fontSize=0.0 is outside 1.0–10000.0; 1.0 was used."), "\(formatted.text)")
        let sets = Dictionary(uniqueKeysWithValues: fake.events.filter { $0.eventID == "setd" }.map { (target(of: $0).components(separatedBy: ".").last ?? "", $0.parameter("data")) })
        #expect(sets["NMfn"] == .text("Menlo") && sets["NMfs"] == .real(1) && sets["NMCT"] == .enumerated("fcur"))
        #expect(sets["texA"] == .enumerated("arit") && sets["texC"] == .list([.integer(0), .integer(0), .integer(65_535)]) && sets["wrap"] == .boolean(true))
        let nothing = await call("pages_format_range", ["id": "DOC-1", "table": 1, "range": "A1"], connection: fake)
        #expect(nothing.isError && nothing.text.contains("nothing was asked to change"))
        let invalid = await call("pages_format_range", ["id": "DOC-1", "table": 1, "range": "A1", "format": "bitcoin"], connection: fake)
        #expect(invalid.isError)

        let rangeTarget = "\(document).NmTb[1].NmCR[\"A1:B2\"]"
        let cleared = await call("pages_clear_range", ["id": "DOC-1", "expected_name": "Report", "table": 1, "range": "b2:a1", "confirm": true], connection: fake)
        let merged = await call("pages_merge_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1:B2"], connection: fake)
        let unmerged = await call("pages_unmerge_range", ["id": "DOC-1", "table": 1, "range": "A1:B2"], connection: fake)
        #expect(!cleared.isError && !merged.isError && !unmerged.isError)
        for (class_, id) in [("NmTb", "CLR "), ("NMTb", "MRGE"), ("NmTb", "SpUm")] {
            let sent = fake.events.first { $0.eventID == Code(id) }
            #expect(sent?.eventClass == Code(class_) && target(of: sent) == rangeTarget, "\(id)")
        }
        let past = await call("pages_merge_range", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "table": 1, "range": "A1:Z99"], connection: fake)
        #expect(past.isError && past.text.contains("reaches past the table"))
        let bad = await call("pages_unmerge_range", ["id": "DOC-1", "table": 1, "range": "1A"], connection: fake)
        #expect(bad.isError && bad.text.contains("expected a cell or a range"))
    }

    @Test("pages_delete_row_or_column deletes the numbered one and reports the table's sizes, and refuses what is not a row or column")
    func deleteRowOrColumn() async {
        let fake = ready(counting: 3)
        let result = await call("pages_delete_row_or_column", ["id": "DOC-1", "expected_name": "Report", "table": 1, "class": "column", "index": 2, "confirm": true], connection: fake)
        #expect(!result.isError && result.text.contains("\"rowCount\":3") && result.text.contains("\"columnCount\":3"), "\(result.text)")
        #expect(target(of: fake.events.first { $0.eventID == "delo" }) == "\(document).NmTb[1].NMCo[2]")
        let bad = await call("pages_delete_row_or_column", ["id": "DOC-1", "expected_name": "Report", "table": 1, "class": "cell", "index": 1, "confirm": true], connection: fake)
        #expect(bad.isError && bad.text.contains("expected row or column"))
        let beyond = await call("pages_delete_row_or_column", ["id": "DOC-1", "expected_name": "Report", "table": 1, "class": "row", "index": 4, "confirm": true], connection: fake)
        #expect(beyond.isError && beyond.text.contains("There is no row 4"))
        #expect(fake.events.filter { $0.eventID == "delo" }.count == 1)
    }

    @Test("pages_create_row_or_column refuses a position without an index and one that is neither before nor after")
    func createRowRefusals() async {
        let fake = ready(counting: 3)
        let withoutIndex = await call("pages_create_row_or_column", ["id": "DOC-1", "table": 1, "class": "row", "position": "before"], connection: fake)
        let wrong = await call("pages_create_row_or_column", ["id": "DOC-1", "table": 1, "class": "row", "index": 1, "position": "beside"], connection: fake)
        #expect(withoutIndex.isError && wrong.isError)
        #expect(!fake.events.contains { $0.eventID == "crel" })
    }

    @Test("pages_list_windows lists each window with its document's name, and pages_update_window moves an index into its range")
    func windows() async {
        let fake = FakePagesConnection()
        fake.answer("get app.cwin[*].ID  ", .list([.integer(7), .integer(9)]))
        fake.answer("get app.cwin[*].pnam", .list([.text("Doc A"), .text("Doc B")]))
        fake.answer("get app.cwin[*].pvis", .list([.boolean(true), .boolean(false)]))
        fake.answer("get app.cwin[1].docu.pnam", .text("Doc A"))
        fake.answer("get app.cwin[2].docu.pnam", .text("Doc B"))
        fake.answer("get app.cwin[1].docu.ID  ", .text("DOC-A"))
        fake.answer("get app.cwin[2].docu.ID  ", .text("DOC-B"))
        let list = await call("pages_list_windows", ["limit": 1, "offset": 1], connection: fake)
        #expect(list.text.hasPrefix("Showing 2–2 of 2 windows. That is all."), "\(list.text)")
        #expect(list.text.contains("\"document\":{\"id\":\"DOC-B\",\"name\":\"Doc B\"}") && list.text.contains("\"id\":9") && list.text.contains("\"visible\":false") && !list.text.contains("Doc A"))
        let moved = await call("pages_update_window", ["id": 7, "index": 0], connection: fake)
        #expect(moved.text.contains("index=0 is outside 1–10000; 1 was used."), "\(moved.text)")
        #expect(fake.events.last { $0.eventID == "setd" }?.parameter("data") == .integer(1))
        let nothing = await call("pages_update_window", ["id": 7], connection: fake)
        #expect(nothing.isError && nothing.text.contains("nothing was asked to change"))
        let readOnly = await call("pages_update_window", ["id": 7, "closeable": false], connection: fake)
        #expect(readOnly.isError && readOnly.text.contains("is not an argument of pages_update_window"))
    }

    private static let writes: [(String, [String: Value])] = [
        ("pages_update_document", ["id": "DOC-1", "facingPages": true]),
        ("pages_save_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "path": "/Users/user/Downloads/Fresh.pages"]),
        ("pages_close_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true]),
        ("pages_export_document", ["id": "DOC-1", "to": "/Users/user/Downloads/Fresh.pdf", "as": "pdf"]),
        ("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": "p"]),
        ("pages_remove_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": "p"]),
        ("pages_print_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true]),
        ("pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "word", "index": 1, "text": "x"]),
        ("pages_delete_text", ["id": "DOC-1", "expected_name": "Report", "class": "word", "index": 1, "confirm": true]),
        ("pages_create_page", ["id": "DOC-1"]),
        ("pages_create_section", ["id": "DOC-1"]),
        ("pages_create_item", ["id": "DOC-1", "page": 1, "class": "shape"]),
        ("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "shape", "index": 1, "locked": true]),
        ("pages_delete_item", ["id": "DOC-1", "expected_name": "Report", "class": "shape", "index": 1, "confirm": true]),
        ("pages_update_table", ["id": "DOC-1", "table": 1, "name": "T"]),
        ("pages_write_range", ["id": "DOC-1", "expected_name": "Report", "table": 1, "range": "A1", "values": [[1]], "confirm": true]),
        ("pages_format_range", ["id": "DOC-1", "table": 1, "range": "A1", "fontName": "Menlo"]),
        ("pages_clear_range", ["id": "DOC-1", "expected_name": "Report", "table": 1, "range": "A1", "confirm": true]),
        ("pages_merge_range", ["id": "DOC-1", "expected_name": "Report", "table": 1, "range": "A1:B2", "confirm": true]),
        ("pages_unmerge_range", ["id": "DOC-1", "table": 1, "range": "A1:B2"]),
        ("pages_sort_table", ["id": "DOC-1", "expected_name": "Report", "table": 1, "by": 1, "confirm": true]),
        ("pages_create_row_or_column", ["id": "DOC-1", "table": 1, "class": "row"]),
        ("pages_update_row_or_column", ["id": "DOC-1", "table": 1, "class": "row", "index": 1, "height": 20]),
        ("pages_delete_row_or_column", ["id": "DOC-1", "expected_name": "Report", "table": 1, "class": "row", "index": 1, "confirm": true]),
    ]

    @Test("The document is asked for its id immediately before every event that changes it, in every tool that writes", arguments: writes.map(\.0))
    func identityBeforeEveryWrite(tool: String) async throws {
        let arguments = try #require(Self.writes.first { $0.0 == tool }?.1)
        let files = MutableFiles()
        let fake = ready(counting: 3)
        fake.react { event in
            if event.eventID == "cnte" { return .integer(3) }
            if event.eventID == "crel" { return .specifier(Specifier.application.element(PagesTerms.document, 1).element(PagesTerms.page, 1).element(ItemClass.shape.code, 1)) }
            if ["expo", "save", "clos"].contains(event.eventID.description) {
                for path in ["/Users/user/Downloads/Fresh.pages", "/Users/user/Downloads/Fresh.pdf"] { files.put(path, FileState(modified: nil, size: 1, inode: 1)) }
            }
            return nil
        }
        let result = await call(tool, arguments, connection: fake, files: files)
        #expect(!result.isError, "\(tool): \(result.text)")
        #expect(result.text.contains("\"id\":\"DOC-1\"") && result.text.contains("\"name\":\"Report\""), "\(tool) does not name its document: \(result.text)")
        #expect(result.objects.count == 1 && result.objects[0].name.hasPrefix("Report") && result.objects[0].identifier?.hasPrefix("DOC-1") == true, "\(tool): \(result.objects)")
        let events = fake.events
        let changes = events.indices.filter { !["getd", "cnte"].contains(events[$0].eventID.description) }
        #expect(!changes.isEmpty, "\(tool) sent no event that changes anything")
        for index in changes {
            guard index > 0 else {
                Issue.record("\(tool) sent a change as its first event")
                continue
            }
            let before = events[index - 1]
            #expect(before.eventID == "getd" && target(of: before) == "\(document).ID  ", "\(tool): \(events[index].eventID) was not preceded by the check")
        }
    }

    @Test("A second write of the same call is refused when the document moved away after the first")
    func movedBetweenWrites() async {
        let fake = ready(counting: 3)
        let moved = Mutex(false)
        fake.react { event in
            if event.eventID == "cnte" { return .integer(3) }
            if event.eventID == "setd" { moved.withLock { $0 = true } }
            if event.eventID == "getd", case .specifier(let target)? = event.directObject, describe(target) == "app.docu[1].ID  ", moved.withLock({ $0 }) {
                return .text("OTHER")
            }
            return nil
        }
        let result = await call("pages_update_text", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "word", "index": 1, "text": "x", "font": "Menlo", "size": 12], connection: fake)
        #expect(result.isError && result.text.contains("No open document has the id 'DOC-1'"), "\(result.text)")
        #expect(fake.events.filter { $0.eventID == "setd" }.count == 1)
    }

    @Test("A password is in no result: not of a success, not of any error, and not in what the log records")
    func passwordNeverReturned() async {
        let secret = "correct-horse-battery"
        let files = MutableFiles()
        let fake = ready()
        fake.react { event in
            if event.eventID == "expo" { files.put("/Users/user/Downloads/Secret.pdf", FileState(modified: nil, size: 1, inode: 1)) }
            return nil
        }
        var outputs: [ToolResult] = []
        outputs.append(await call("pages_set_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": .string(secret), "hint": "animal"], connection: fake, files: files))
        outputs.append(await call("pages_remove_password", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "password": .string(secret)], connection: fake, files: files))
        outputs.append(await call("pages_export_document", ["id": "DOC-1", "password": .string(secret), "to": "/Users/user/Downloads/Secret.pdf", "as": "pdf"], connection: fake, files: files))
        outputs.append(await call("pages_export_document", ["id": "DOC-1", "password": .string(secret), "to": "/Users/user/Downloads/Secret.docx", "as": "pdf"], connection: fake, files: files))
        outputs.append(await call("pages_export_document", ["id": "DOC-1", "password": .string(secret), "to": "/Users/user/Downloads/Secret.pdf", "as": "pdf"], connection: fake, files: files))
        outputs.append(await call("pages_export_document", ["id": "GONE", "password": .string(secret), "to": "/Users/user/Downloads/Other.pdf", "as": "pdf"], connection: fake, files: files))
        for output in outputs { #expect(!output.text.contains(secret), "\(output.text)") }
        #expect(outputs.filter { $0.isError }.count == 3)
    }

    @Test("pages_update_item refuses a table's rowCount and columnCount and names the tools that add and delete rows and columns")
    func updateItemNeverDiscardsCells() async {
        for property in ["rowCount", "columnCount"] {
            let fake = ready(counting: 2)
            let result = await call("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "table", "index": 1, .init(stringLiteral: property): 1], connection: fake)
            #expect(result.isError && result.text.contains("pages_delete_row_or_column") && result.text.contains(property), "\(result.text)")
            #expect(!fake.events.contains { $0.eventID == "setd" })
        }
        let fake = ready(counting: 2)
        let allowed = await call("pages_update_item", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "class": "table", "index": 1, "headerRowCount": 1], connection: fake)
        #expect(!allowed.isError, "\(allowed.text)")
    }

    @Test("A window's stacking index is set last and the window is found again by its id before it is read back")
    func windowIndexLast() async {
        let moved = Mutex(false)
        let fake = FakePagesConnection()
        fake.react { event in
            guard case .specifier(let target)? = event.directObject else { return nil }
            let path = describe(target)
            if event.eventID == "setd", path.hasSuffix(".pidx") { moved.withLock { $0 = true } }
            switch path {
            case "app.cwin[*].ID  ": return .list(moved.withLock { $0 } ? [.integer(9), .integer(7)] : [.integer(7), .integer(9)])
            case "app.cwin[1].ID  ": return .integer(9)
            case "app.cwin[2].ID  ": return .integer(7)
            case "app.cwin[1].pnam": return .text("Nine")
            case "app.cwin[2].pnam": return .text("Seven")
            default: return nil
            }
        }
        let result = await call("pages_update_window", ["id": 7, "index": 2, "zoomed": true, "bounds": [0, 0, 800, 600]], connection: fake)
        #expect(!result.isError, "\(result.text)")
        let order = fake.events.filter { $0.eventID == "setd" }.compactMap { event -> String? in
            guard case .specifier(.property(let code, _))? = event.directObject else { return nil }
            return code.description
        }
        #expect(order.last == "pidx" && Set(order) == ["pidx", "pzum", "pbnd"], "\(order)")
        #expect(result.text.contains("\"name\":\"Seven\""), "\(result.text)")
        #expect(result.objects.first?.identifier == "window 7")
    }

    @Test("pages_update_document says which properties it set and which part's body text it replaced")
    func updateDocumentReceipt() async {
        let fake = ready(counting: 3)
        let result = await call(
            "pages_update_document", ["id": "DOC-1", "expected_name": "Report", "confirm": true, "section": 2, "bodyText": "x", "facingPages": true], connection: fake)
        #expect(result.text.contains("\"changed\":[\"facingPages\",\"bodyText\"]") && result.text.contains("\"bodyTextOf\":\"section 2\""), "\(result.text)")
    }

    @Test("A row's height is read back from Pages after it is set")
    func resizeReadBack() async {
        let fake = ready(counting: 3)
        fake.answer("get \(document).NmTb[1].NMRw[2].sith", .real(31))
        let result = await call("pages_update_row_or_column", ["id": "DOC-1", "table": 1, "class": "row", "index": 2, "height": 30], connection: fake)
        #expect(result.text.contains("\"height\":31"), "\(result.text)")
    }
}
