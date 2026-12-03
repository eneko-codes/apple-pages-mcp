import Foundation
import Testing

@testable import PagesMCPCore

/// Drives the tool layer end to end against `FakePageStore`. No test here sends an
/// Apple event, so the suite runs with Pages closed, no Automation consent, and nothing
/// the owner wrote at risk.
@Suite("Tool dispatch")
struct PageToolsTests {

    private func call(
        _ name: String, _ arguments: [String: Value] = [:],
        store: FakePageStore = FakePageStore()
    ) async -> (text: String, isError: Bool) {
        let tools = PageTools(store: store, files: store.files)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else {
            return ("(no text content)", true)
        }
        return (text, result.isError)
    }

    private func stocked() -> FakePageStore {
        let store = FakePageStore()
        store.documentsValue = [
            "d1": Fixtures.document(
                id: "d1", name: "Report.pages", text: "Quarterly figures follow.",
                path: "/Users/user/Documents/Report.pages"),
            "d2": Fixtures.document(id: "d2", name: "Untitled", text: "draft thoughts"),
            "d3": Fixtures.document(id: "d3", name: "Sealed.pages", text: "", locked: true),
        ]
        return store
    }

    // MARK: Catalogue

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let tools = ToolCatalog.all()
        let names = tools.map(\.name)
        #expect(names.count == Set(names).count)
        for tool in tools {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    /// Claude Desktop's schema sanitiser drops a property whose `type` is a union and
    /// hands the model a bare `{}` instead, which stays invisible until a caller happens
    /// to use that field.
    @Test("No property declares a union type")
    func noUnionTypesInSchemas() {
        for tool in ToolCatalog.all() {
            guard case .object(let schema) = tool.inputSchema,
                case .object(let properties)? = schema["properties"]
            else { continue }
            for (property, definition) in properties {
                guard case .object(let fields) = definition else { continue }
                if case .array = fields["type"] {
                    Issue.record("\(tool.name).\(property) declares a union type")
                }
            }
        }
    }

    @Test("Only the writing tools are marked as writes")
    func annotationsAreHonest() {
        let writes = [
            ToolCatalog.createName, ToolCatalog.openName, ToolCatalog.updateName,
            ToolCatalog.saveName, ToolCatalog.closeName, ToolCatalog.exportName,
        ]
        for tool in ToolCatalog.all() {
            #expect(
                tool.annotations.readOnlyHint == !writes.contains(tool.name),
                "\(tool.name) is mis-annotated")
        }
    }

    // MARK: Availability

    @Test("A tool call is refused when Pages is not running")
    func refusesWhenNotRunning() async {
        let store = stocked()
        store.availabilityValue = .notRunning
        let (text, isError) = await call(ToolCatalog.documentsListName, store: store)
        #expect(isError)
        #expect(text == ToolError.availabilityMessage(.notRunning))
    }

    /// macOS only raises the Automation dialog when a real Apple event is sent, so
    /// refusing this state would mean the dialog never appears and consent could never
    /// be granted at all.
    @Test("Ungranted consent does not block the call that would trigger the prompt")
    func consentNotGrantedStillProceeds() async {
        let store = stocked()
        store.availabilityValue = .consentNotGranted
        let (_, isError) = await call(ToolCatalog.documentsListName, store: store)
        #expect(!isError)
    }

    @Test("pages_status works while Pages is unreachable, and says how to fix it")
    func statusWorksWhenUnavailable() async {
        let store = stocked()
        store.availabilityValue = .automationDenied
        let (text, isError) = await call(ToolCatalog.statusName, store: store)
        #expect(!isError)
        #expect(text.hasPrefix("Pages automation: DENIED.\n"))
        #expect(text.hasSuffix(ToolError.availabilityMessage(.automationDenied)))
    }

    @Test("pages_status reports a ready Pages without a fix to apply")
    func statusWhenReady() async {
        let (text, isError) = await call(ToolCatalog.statusName, store: stocked())
        #expect(!isError)
        #expect(text.hasPrefix("Pages: RUNNING, automation permitted.\n"))
        #expect(!text.contains(ToolError.availabilityMessage(.ready)))
    }

    // MARK: Reads

    @Test("pages_list_documents shows each open document with its page count, state and id")
    func documentsListShowsOpenDocuments() async {
        let (text, isError) = await call(ToolCatalog.documentsListName, store: stocked())
        #expect(!isError)
        let lines = text.components(separatedBy: "\n")
        #expect(lines.first == "3 documents open in Pages, ordered by name, then id:")
        #expect(lines.contains { $0.hasPrefix("   Report.pages") && $0.hasSuffix("  1 page  id=d1") })
        #expect(lines.contains { $0.hasPrefix("🔒 Sealed.pages") && $0.hasSuffix("id=d3") })
        #expect(
            lines.contains {
                $0.hasPrefix("   Untitled") && $0.hasSuffix("(never saved)  •unsaved changes  id=d2")
            })
    }

    @Test("pages_get_document returns the body as plain text, reading the body and no page")
    func documentGetReturnsPlainText() async {
        let store = stocked()
        let (text, isError) = await call(ToolCatalog.getName, ["id": .string("d1")], store: store)
        #expect(!isError)
        #expect(text.hasPrefix("Report.pages\n"))
        #expect(text.hasSuffix("  id       d1\n\nQuarterly figures follow."))
        #expect(store.fetched == [.body])
    }

    /// A locked document is visible but unreadable. Returning empty text would look
    /// like an empty document rather than a sealed one.
    @Test("A password-protected document says it is locked rather than returning nothing")
    func lockedDocumentIsReported() async {
        let (text, isError) = await call(ToolCatalog.getName, ["id": .string("d3")], store: stocked())
        #expect(!isError)
        #expect(
            text.components(separatedBy: "\n").contains {
                $0.hasPrefix("  locked ") && $0.hasSuffix(" yes — password protected")
            })
        #expect(text.hasSuffix("open it in Pages to read it there."))
        #expect(!text.contains("(the body is empty)"))
    }

    @Test("An unknown id says so")
    func unknownIDIsNamed() async {
        let (text, isError) = await call(
            ToolCatalog.getName, ["id": .string("nope")], store: stocked())
        #expect(isError)
        #expect(text.hasPrefix("No open document has the id 'nope'."))
    }

    @Test("An unknown tool name is refused as such, even while Pages is not running")
    func unknownToolIsRefused() async {
        let store = stocked()
        store.availabilityValue = .notRunning
        let (text, isError) = await call("pages_delete_everything", store: store)
        #expect(isError)
        #expect(text == "'pages_delete_everything' is not a tool of this server.")
    }

    @Test("An argument a tool does not take is refused with the ones it takes, and nothing is read")
    func unknownArgumentIsRefused() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.getName, ["id": .string("d1"), "page": 2], store: store)
        #expect(isError)
        #expect(
            text == "'page' is not an argument of pages_get_document. It takes: character_offset, "
                + "first_page, id, last_page, max_characters.")
        #expect(store.fetched.isEmpty)

        let (status, statusError) = await call(ToolCatalog.statusName, ["verbose": true], store: store)
        #expect(statusError)
        #expect(status == "'verbose' is not an argument of pages_status. It takes no arguments.")
    }

    // MARK: Writes

    @Test("pages_create_document reaches the store with the template and body it was given")
    func createPassesThrough() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.createName,
            ["template": .string("essay"), "body": .string(" ZZTest fixture body")], store: store)
        #expect(!isError)
        #expect(
            store.created
                == [DocumentDraft(templateName: "essay", initialBodyText: " ZZTest fixture body")])
        #expect(text.hasPrefix("Created 'ZZTest fixture body'.\n"))
        #expect(text.contains("  id       x-invented-1"))
        #expect(text.contains("whether or not pages_save_document is ever called"))
    }

    @Test("pages_create_document refuses a template that is not installed")
    func createRefusesUnknownTemplate() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.createName, ["template": .string("Nonexistent")], store: store)
        #expect(isError)
        #expect(store.created.isEmpty)
        #expect(
            text == """
                No template 'Nonexistent'.

                Templates installed: Blank, Essay, Letter.

                Matching ignores case but nothing else. The template chooser in Pages \
                (File > New) shows every name; leave 'template' out for a blank document.
                """)
    }

    @Test("pages_create_document accepts styled paragraphs as an alternative to body")
    func createAcceptsStyledParagraphs() async {
        let store = stocked()
        let (_, isError) = await call(
            ToolCatalog.createName,
            [
                "paragraphs": .array([
                    .object(["text": .string("ZZTest Title"), "style": .string("title")]),
                    .object(["text": .string("Plain paragraph")]),
                ])
            ], store: store)
        #expect(!isError)
        #expect(store.created.count == 1)
        #expect(store.created.first?.paragraphs?.map(\.style) == [.title, .body])
        #expect(store.created.first?.paragraphs?.map(\.text) == ["ZZTest Title", "Plain paragraph"])
    }

    @Test("pages_create_document refuses body and paragraphs together")
    func createRefusesBodyAndParagraphsTogether() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.createName,
            [
                "body": .string("x"),
                "paragraphs": .array([.object(["text": .string("y")])]),
            ], store: store)
        #expect(isError)
        #expect(store.created.isEmpty)
        #expect(
            text == "Argument 'paragraphs' is not valid: cannot be given together with 'body' — pick one")
    }

    @Test("pages_create_document refuses an unknown paragraph style")
    func createRefusesUnknownParagraphStyle() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.createName,
            [
                "paragraphs": .array([
                    .object(["text": .string("x"), "style": .string("h1")])
                ])
            ], store: store)
        #expect(isError)
        #expect(store.created.isEmpty)
        #expect(
            text == "Argument 'paragraphs' is not valid: entry 0 has style \"h1\", expected one of "
                + "title, heading1, heading2, heading3, quote, body")
    }

    @Test("pages_create_document refuses a paragraph key it does not know rather than ignore it")
    func createRefusesUnknownParagraphKey() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.createName,
            ["paragraphs": .array([.object(["text": .string("x"), "styel": .string("title")])])],
            store: store)
        #expect(isError)
        #expect(store.created.isEmpty)
        #expect(
            text == "Argument 'paragraphs' is not valid: entry 0 has 'styel', which is not a key "
                + "of a paragraph. It takes: style, text.")
    }

    @Test("pages_create_document refuses a paragraph whose text holds a line break of any kind")
    func createRefusesEmbeddedNewline() async {
        for lineBreak in ["\n", "\r", "\r\n", "\u{2028}", "\u{2029}", "\u{0B}"] {
            let store = stocked()
            let (text, isError) = await call(
                ToolCatalog.createName,
                ["paragraphs": .array([.object(["text": .string("line one\(lineBreak)line two")])])],
                store: store)
            #expect(isError, "\(lineBreak.unicodeScalars.map(\.value))")
            #expect(store.created.isEmpty)
            #expect(
                text == "Argument 'paragraphs' is not valid: entry 0's text contains a line break. "
                    + "Each array entry is one Pages paragraph — split multi-line content into "
                    + "separate entries instead.")
        }
    }

    /// The footgun this server is designed against: silently replacing a whole body.
    /// `mode` is required, so neither the model nor a slip can default into destruction.
    @Test("pages_update_document refuses to guess between appending and replacing")
    func updateRequiresAnExplicitMode() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.updateName,
            ["id": .string("d2"), "body": .string("more text")], store: store)
        #expect(isError)
        #expect(store.updatedBodies.isEmpty)
        #expect(text == "Missing required argument 'mode'.")
    }

    @Test("pages_update_document in append mode adds the text exactly as given to what was there")
    func appendKeepsExistingText() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.updateName,
            [
                "id": .string("d2"), "body": .string(" and more."), "mode": .string("append"),
            ],
            store: store)
        #expect(!isError)
        #expect(store.updatedBodies.map(\.text) == ["draft thoughts and more."])
        #expect(text.hasPrefix("Updated 'Untitled' (append).\n"))
        #expect(text.contains("text length 14 → 24 characters"))
        #expect(!text.contains("previous body is gone"))
    }

    @Test("pages_update_document in replace mode replaces")
    func replaceReplaces() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.updateName,
            ["id": .string("d2"), "body": .string("only this"), "mode": .string("replace")],
            store: store)
        #expect(!isError)
        #expect(store.updatedBodies.map(\.text) == ["only this"])
        #expect(text.contains("text length 14 → 9 characters"))
        #expect(text.hasSuffix("The previous body is gone; this server cannot bring it back."))
    }

    @Test("pages_update_document replace accepts styled paragraphs as an alternative to body")
    func updateReplaceAcceptsStyledParagraphs() async {
        let store = stocked()
        let (_, isError) = await call(
            ToolCatalog.updateName,
            [
                "id": .string("d2"), "mode": .string("replace"),
                "paragraphs": .array([
                    .object(["text": .string("Heading"), "style": .string("heading1")]),
                    .object(["text": .string("A quote"), "style": .string("quote")]),
                ]),
            ], store: store)
        #expect(!isError)
        #expect(store.restyled.first?.identifier == "d2")
        #expect(store.restyled.first?.paragraphs.map(\.style) == [.heading1, .quote])
    }

    @Test("pages_update_document refuses paragraphs with mode=append")
    func updateRefusesParagraphsWithAppend() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.updateName,
            [
                "id": .string("d2"), "mode": .string("append"),
                "paragraphs": .array([.object(["text": .string("x")])]),
            ], store: store)
        #expect(isError)
        #expect(store.restyled.isEmpty)
        #expect(
            text == "Argument 'paragraphs' is not valid: only works with mode=replace — splicing "
                + "styled paragraphs into an existing body at the right position is not implemented")
    }

    @Test("pages_update_document requires exactly one of body or paragraphs")
    func updateRequiresBodyOrParagraphs() async {
        let store = stocked()
        let (neitherText, missingBoth) = await call(
            ToolCatalog.updateName, ["id": .string("d2"), "mode": .string("replace")], store: store)
        #expect(missingBoth)
        #expect(neitherText == "Argument 'body' is not valid: either 'body' or 'paragraphs' is required")

        let (bothText, both) = await call(
            ToolCatalog.updateName,
            [
                "id": .string("d2"), "mode": .string("replace"), "body": .string("x"),
                "paragraphs": .array([.object(["text": .string("y")])]),
            ], store: store)
        #expect(both)
        #expect(bothText.hasPrefix("Argument 'paragraphs' is not valid: cannot be given together"))
        #expect(store.updatedBodies.isEmpty && store.restyled.isEmpty)
    }

    @Test("pages_update_document refuses a password-protected document")
    func updateRefusesLocked() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.updateName,
            ["id": .string("d3"), "body": .string("x"), "mode": .string("replace")], store: store)
        #expect(isError)
        #expect(store.updatedBodies.isEmpty)
        #expect(text.hasPrefix("'Sealed.pages' is a password-protected document, so replacing it is refused."))
    }

    @Test("pages_open_document passes the path to the store and answers with name, path, pages and id")
    func openPassesThrough() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.openName, ["path": .string("/Users/user/Documents/Other.pages")],
            store: store)
        #expect(!isError)
        #expect(store.opened == ["/Users/user/Documents/Other.pages"])
        #expect(
            text == """
                Opened 'Other.pages'.
                  path  /Users/user/Documents/Other.pages
                  pages 1
                  id    x-opened-1
                """)
    }

    @Test("pages_save_document without confirm refuses to overwrite an existing file")
    func saveRequiresConfirmOverExisting() async {
        let store = stocked()
        let existing = "/Users/user/Documents/Existing.pages"
        store.files.write(existing)

        let (text, isError) = await call(
            ToolCatalog.saveName,
            ["id": .string("d2"), "path": .string(existing)], store: store)
        #expect(isError)
        #expect(store.saved.isEmpty)
        #expect(
            text.hasPrefix(
                "Saving over '/Users/user/Documents/Existing.pages' requires confirm=true."))
    }

    @Test("pages_save_document proceeds without confirm when nothing exists at the destination")
    func saveProceedsWhenDestinationIsClear() async {
        let store = stocked()
        let destination = "/Users/user/Documents/Invented.pages"
        let (text, isError) = await call(
            ToolCatalog.saveName, ["id": .string("d2"), "path": .string(destination)], store: store)
        #expect(!isError)
        #expect(store.saved.first?.path == destination)
        #expect(text == "Saved 'Untitled'.\n  path \(destination)\n  id   d2")
        #expect(store.fetched == [.none], "saving reads no text")
    }

    @Test("pages_save_document with confirm=true saves over an existing file")
    func saveOverExistingWhenConfirmed() async {
        let store = stocked()
        let existing = "/Users/user/Documents/Existing.pages"
        store.files.write(existing)

        let (_, isError) = await call(
            ToolCatalog.saveName,
            ["id": .string("d2"), "path": .string(existing), "confirm": true], store: store)
        #expect(!isError)
        #expect(store.saved.map(\.path) == [existing])
    }

    @Test("pages_save_document with no path saves over the document's own file, which needs confirm")
    func saveInPlace() async {
        let store = stocked()
        let own = "/Users/user/Documents/Report.pages"
        store.files.write(own)

        let (refusal, refused) = await call(ToolCatalog.saveName, ["id": "d1"], store: store)
        #expect(refused)
        #expect(refusal.hasPrefix("Saving over '\(own)' requires confirm=true."))
        #expect(store.saved.isEmpty)

        let (text, isError) = await call(ToolCatalog.saveName, ["id": "d1", "confirm": true], store: store)
        #expect(!isError)
        #expect(store.saved.map(\.path) == [nil])
        #expect(text == "Saved 'Report.pages'.\n  path \(own)\n  id   d1")
    }

    @Test("A save Pages reports done but that left no file, or left the file unchanged, fails")
    func saveThatWroteNothingFails() async {
        let store = stocked()
        store.writesNothing = true
        let (missing, missingError) = await call(
            ToolCatalog.saveName, ["id": "d2", "path": "/Users/user/Documents/New.pages"], store: store)
        #expect(missingError)
        #expect(
            missing.hasPrefix(
                "Pages reported no error, but '/Users/user/Documents/New.pages' was not written: "
                    + "no file is there."))

        let existing = "/Users/user/Documents/Existing.pages"
        store.files.write(existing)
        let (unchanged, unchangedError) = await call(
            ToolCatalog.saveName, ["id": "d2", "path": .string(existing), "confirm": true], store: store)
        #expect(unchangedError)
        #expect(
            unchanged.hasPrefix(
                "Pages reported no error, but '\(existing)' was not written: the file there did not change."))
    }

    @Test("A save to a new path that leaves the document where it was fails, though a file landed")
    func saveThatDidNotMoveTheDocumentFails() async {
        let store = stocked()
        store.saveKeepsOldPath = true
        let (text, isError) = await call(
            ToolCatalog.saveName, ["id": "d1", "path": "/Users/user/Documents/Copy.pages"], store: store)
        #expect(isError)
        #expect(
            text.hasPrefix(
                "Pages reported no error, but '/Users/user/Documents/Copy.pages' was not written: "
                    + "the document is still held in /Users/user/Documents/Report.pages."))
    }

    @Test("A save in place of a document with no unsaved changes may leave the file as it was")
    func saveInPlaceOfAnUnchangedDocument() async {
        let store = stocked()
        let own = "/Users/user/Documents/Report.pages"
        store.files.write(own)
        store.writesNothing = true
        let (_, isError) = await call(ToolCatalog.saveName, ["id": "d1", "confirm": true], store: store)
        #expect(!isError)
    }

    @Test("pages_save_document refuses a document that was never saved when no path is given")
    func saveRefusesNeverSavedWithoutPath() async {
        let store = stocked()
        let (text, isError) = await call(ToolCatalog.saveName, ["id": .string("d2")], store: store)
        #expect(isError)
        #expect(store.saved.isEmpty)
        #expect(text.hasPrefix("'Untitled' has never been saved, so there is nowhere to save it."))
    }

    @Test("pages_save_document refuses a password-protected document")
    func saveRefusesLocked() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.saveName, ["id": .string("d3"), "path": .string("/tmp/x.pages")],
            store: store)
        #expect(isError)
        #expect(store.saved.isEmpty)
        #expect(text.hasPrefix("'Sealed.pages' is a password-protected document, so saving it is refused."))
    }

    @Test("pages_close_document defaults to discarding, no confirm required")
    func closeDefaultsToDiscarding() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.closeName, ["id": .string("d1")], store: store)
        #expect(!isError)
        #expect(store.closed.first?.saving == false)
        #expect(
            text == "Closed 'Report.pages', discarding any unsaved changes.\n"
                + "  path /Users/user/Documents/Report.pages\n  id   d1")
    }

    @Test("pages_close_document with saving=true requires confirm=true")
    func closeRequiresConfirmWhenSaving() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.closeName, ["id": .string("d1"), "saving": .bool(true)], store: store)
        #expect(isError)
        #expect(store.closed.isEmpty)
        #expect(text.contains("confirm"))
    }

    @Test("pages_close_document with saving=true and confirm=true saves first")
    func closeSavesWhenConfirmed() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.closeName,
            ["id": .string("d1"), "saving": .bool(true), "confirm": .bool(true)], store: store)
        #expect(!isError)
        #expect(store.closed.first?.saving == true)
        #expect(text.hasPrefix("Closed 'Report.pages', saving changes.\n"))
        #expect(store.fetched == [.none], "closing reads no text")
    }

    @Test("pages_close_document refuses saving=true on a password-protected document")
    func closeRefusesSavingLocked() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.closeName,
            ["id": .string("d3"), "saving": .bool(true), "confirm": .bool(true)], store: store)
        #expect(isError)
        #expect(store.closed.isEmpty)
        #expect(
            text.hasPrefix(
                "'Sealed.pages' is a password-protected document, so saving it as it closes is refused."))

        let (_, discardError) = await call(ToolCatalog.closeName, ["id": .string("d3")], store: store)
        #expect(!discardError, "closing without saving touches no content")
    }

    @Test("pages_close_document refuses saving=true on a document that was never saved")
    func closeRefusesSavingNeverSaved() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.closeName,
            ["id": .string("d2"), "saving": .bool(true), "confirm": .bool(true)], store: store)
        #expect(isError)
        #expect(store.closed.isEmpty)
        #expect(
            text.hasPrefix(
                "'Untitled' has never been saved, so closing with saving=true would make Pages "
                    + "show its own save panel."))
    }

    @Test("pages_export_document without confirm refuses to overwrite an existing file")
    func exportRequiresConfirmOverExisting() async {
        let store = stocked()
        let existing = "/Users/user/Documents/Existing.pdf"
        store.files.write(existing)

        let (text, isError) = await call(
            ToolCatalog.exportName,
            ["id": .string("d1"), "to": .string(existing), "format": .string("pdf")],
            store: store)
        #expect(isError)
        #expect(store.exported.isEmpty)
        #expect(text.hasPrefix("Exporting over '\(existing)' requires confirm=true."))

        let (_, confirmedError) = await call(
            ToolCatalog.exportName,
            ["id": .string("d1"), "to": .string(existing), "format": .string("pdf"), "confirm": true],
            store: store)
        #expect(!confirmedError)
        #expect(store.exported.map(\.path) == [existing])
    }

    @Test("An export Pages reports done but that left no file, or left the file unchanged, fails")
    func exportThatWroteNothingFails() async {
        let store = stocked()
        store.writesNothing = true
        let (missing, missingError) = await call(
            ToolCatalog.exportName,
            ["id": "d1", "to": "/Users/user/Documents/New.pdf", "format": "pdf"], store: store)
        #expect(missingError)
        #expect(
            missing.hasPrefix(
                "Pages reported no error, but '/Users/user/Documents/New.pdf' was not written: "
                    + "no file is there."))

        let existing = "/Users/user/Documents/Existing.pdf"
        store.files.write(existing)
        let (unchanged, unchangedError) = await call(
            ToolCatalog.exportName,
            ["id": "d1", "to": .string(existing), "format": "pdf", "confirm": true], store: store)
        #expect(unchangedError)
        #expect(
            unchanged.hasPrefix(
                "Pages reported no error, but '\(existing)' was not written: the file there did not change."))
    }

    @Test("pages_export_document refuses a password-protected document")
    func exportRefusesLocked() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.exportName,
            ["id": .string("d3"), "to": .string("/tmp/x.pdf"), "format": .string("pdf")],
            store: store)
        #expect(isError)
        #expect(store.exported.isEmpty)
        #expect(text.hasPrefix("'Sealed.pages' is a password-protected document, so exporting it is refused."))
    }

    @Test("pages_export_document rejects a format that is not one of Pages' own")
    func exportRejectsUnknownFormat() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.exportName,
            ["id": .string("d1"), "to": .string("/tmp/x.zzz"), "format": .string("zzz")],
            store: store)
        #expect(isError)
        #expect(store.exported.isEmpty)
        #expect(
            text == "Argument 'format' is not valid: expected one of pdf, word, epub, rtf, "
                + "plain_text, pages09, got \"zzz\"")
    }

    @Test("pages_export_document writes each format to a path with its own extension")
    func exportWritesEveryFormat() async {
        for format in ExportFormat.allCases {
            let store = stocked()
            let destination = "/Users/user/Documents/invented.\(format.fileExtension)"
            let (text, isError) = await call(
                ToolCatalog.exportName,
                ["id": .string("d1"), "to": .string(destination), "format": .string(format.rawValue)],
                store: store)
            #expect(!isError, "\(format)")
            #expect(store.exported.map(\.format) == [format])
            #expect(text == "Exported 'Report.pages'.\n  format \(format.rawValue)\n  to     \(destination)")
            #expect(store.fetched == [.none], "exporting reads no text")
        }
    }

    @Test("pages_export_document refuses a destination whose extension the format does not take, before reading anything")
    func exportRefusesMismatchedExtension() async {
        let store = stocked()
        let (text, isError) = await call(
            ToolCatalog.exportName,
            ["id": .string("d1"), "to": .string("/Users/user/invented.txt"), "format": .string("word")],
            store: store)
        #expect(isError)
        #expect(
            text == "Argument 'to' is not valid: a 'word' export needs a destination ending in "
                + "'.docx'. Pages writes no file and reports no error for another one.")
        #expect(store.fetched.isEmpty && store.exported.isEmpty)
    }

    /// The description is fixed text, so it cannot quote `ExportFormat.fileExtension`; this
    /// holds the two to each other.
    @Test("pages_export_document's description names the extension the code requires for each format")
    func exportDescriptionStatesTheExtensions() throws {
        let description = try #require(ToolCatalog.export.description)
        let listed = ExportFormat.allCases
            .map { "\($0.rawValue) .\($0.fileExtension)" }.joined(separator: ", ")
        #expect(description.contains(listed))
    }

    @Test("An append is refused, and nothing written, when Pages does not hand back the body")
    func appendRefusedWhenBodyUnreadable() async {
        let store = stocked()
        store.bodyUnreadable = true
        let (text, isError) = await call(
            ToolCatalog.updateName, ["id": "d1", "mode": "append", "body": " more"], store: store)
        #expect(isError)
        #expect(text == "Pages returned an error: Pages did not hand back the document's text.")
        #expect(store.updatedBodies.isEmpty)

        let (read, readError) = await call(ToolCatalog.getName, ["id": "d1"], store: store)
        #expect(readError, "an unreadable body is an error, not an empty one")
        #expect(!read.contains("(the body is empty)"))
    }

    @Test("pages_open_document waits its set time for Pages to answer, then says why it stopped")
    func openThatPagesNeverAnswers() async {
        let store = stocked()
        store.openGoesUnanswered = true
        let (text, isError) = await call(
            ToolCatalog.openName, ["path": "/Users/user/Documents/Sealed.pages"], store: store)
        #expect(isError)
        #expect(store.openWaits == [PageTools.openWait])
        #expect(PageTools.openWait < PageTools.defaultTimeout)
        let seconds = PageTools.openWait.components.seconds
        #expect(
            text.hasPrefix(
                "Pages did not finish opening the file within \(seconds) seconds, so this call "
                    + "stopped waiting.\n\nIf the file is password protected, Pages is showing its "
                    + "own password prompt"))
        #expect(PagesMCPServer.instructions.contains("waits up to \(seconds) seconds for someone to"))
    }

    @Test("A store failure is reported rather than swallowed")
    func storeFailureIsReported() async {
        let store = stocked()
        store.failure = ToolError.storeFailure("Pages stopped responding")
        let (text, isError) = await call(ToolCatalog.documentsListName, store: store)
        #expect(isError)
        #expect(text == "Pages returned an error: Pages stopped responding")
    }
}
