import Foundation

@testable import PagesMCPCore

/// An in-memory file system, as far as the tools look at one: what is at a path, and
/// whether a write changed it. No test touches a real file through it.
final class FakeFiles: FileInspector, @unchecked Sendable {
    private var states: [String: FileState] = [:]
    private var writes = 0

    func state(atPath path: String) throws -> FileState? { states[path] }

    /// Puts a file at `path`, or changes the one there, as a real write would.
    func write(_ path: String) {
        writes += 1
        states[path] = FileState(
            modified: Date(timeIntervalSinceReferenceDate: Double(writes)), size: writes, inode: writes)
    }
}

/// An in-memory `PageStore`.
///
/// Every test in this suite runs against this double, so the suite never sends an Apple
/// event and never touches a document the owner wrote. Every fixture below is invented.
final class FakePageStore: PageStore, @unchecked Sendable {

    var availabilityValue: PagesAvailability = .ready
    var documentsValue: [String: DocumentDetail] = [:]
    var templateNames: [String] = ["Blank", "Essay", "Letter"]

    /// Where saves and exports land.
    let files = FakeFiles()

    /// Set to make the next call fail, so the error path is reachable.
    var failure: (any Error)?

    /// Set to make listing and creating never answer, as Pages does while it shows a dialog.
    var hangs = false

    /// Set to make saves and exports report success and write nothing, as Pages can.
    var writesNothing = false

    /// Set to make a save to a new path leave the document where it was, as Pages can.
    var saveKeepsOldPath = false

    /// Set to make reading the body fail, as the bridge does when Pages hands back no text.
    var bodyUnreadable = false

    /// Set to make `open` wait out its time, as Pages does behind a password prompt.
    var openGoesUnanswered = false
    private(set) var openWaits: [Duration] = []

    /// What every `fetch` asked to read, so a test can prove which text was read.
    private(set) var fetched: [DocumentContent] = []

    // Recorded so a test can prove what a tool actually asked the store to do.
    private(set) var created: [DocumentDraft] = []
    private(set) var opened: [String] = []
    private(set) var updatedBodies: [(identifier: String, text: String)] = []
    private(set) var restyled: [(identifier: String, paragraphs: [StyledParagraph])] = []
    private(set) var saved: [(identifier: String, path: String?)] = []
    private(set) var closed: [(identifier: String, saving: Bool)] = []
    private(set) var exported: [(identifier: String, path: String, format: ExportFormat)] = []

    func availability() -> PagesAvailability { availabilityValue }

    func documents() async throws -> [DocumentListing] {
        if let failure { throw failure }
        if hangs { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }
        // In no useful order, as Pages hands them over: the tool is what orders them.
        return documentsValue.values.map(\.summary).map {
            DocumentListing(
                identifier: $0.identifier, name: $0.name, path: $0.path, pageCount: $0.pageCount,
                isPasswordProtected: $0.isPasswordProtected, isModified: $0.isModified)
        }
    }

    /// Reads pages as the bridge does: from the first asked for, stopping after the page
    /// that brings the characters read to the budget while more pages were asked for.
    func fetch(identifier: String, content: DocumentContent) async throws -> DocumentDetail? {
        if let failure { throw failure }
        fetched.append(content)
        guard let document = documentsValue[identifier] else { return nil }
        switch content {
        case .none:
            return DocumentDetail(summary: document.summary, bodyText: nil)
        case .body:
            if bodyUnreadable {
                throw ToolError.storeFailure("Pages did not hand back the document's text.")
            }
            return DocumentDetail(summary: document.summary, bodyText: document.bodyText)
        case .pages(let pages, let budget):
            let all = document.pageTexts ?? []
            var read: [String] = []
            var characters = 0
            var complete = true
            for (index, text) in all.enumerated() where pages.contains(index + 1) {
                read.append(text)
                characters += text.count
                if budget > 0, characters >= budget, index + 1 < pages.upperBound, index + 1 < all.count {
                    complete = false
                    break
                }
            }
            return DocumentDetail(
                summary: document.summary, bodyText: nil, pageTexts: read, pagesComplete: complete)
        }
    }

    func create(_ draft: DocumentDraft) async throws -> DocumentDetail {
        if let failure { throw failure }
        if hangs { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }
        if let name = draft.templateName,
            !templateNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
        {
            throw ToolError.templateNotFound(name: name, available: templateNames)
        }
        created.append(draft)
        let identifier = "x-invented-\(created.count)"
        let text = draft.paragraphs.map { $0.map(\.text).joined(separator: "\n") } ?? draft.initialBodyText
        let document = Fixtures.document(
            id: identifier, name: text.map { String($0.prefix(40)) } ?? "Untitled",
            text: text ?? "", templateName: draft.templateName)
        documentsValue[identifier] = document
        return DocumentDetail(summary: document.summary, bodyText: nil)
    }

    func open(path: String, wait: Duration) async throws -> DocumentDetail {
        if let failure { throw failure }
        openWaits.append(wait)
        if openGoesUnanswered { throw ToolError.openUnanswered(seconds: Int(wait.components.seconds)) }
        opened.append(path)
        let identifier = "x-opened-\(opened.count)"
        let document = Fixtures.document(
            id: identifier, name: (path as NSString).lastPathComponent, text: "opened contents",
            path: path)
        documentsValue[identifier] = document
        return DocumentDetail(summary: document.summary, bodyText: nil)
    }

    func updateBody(identifier: String, text: String) async throws -> DocumentDetail {
        if let failure { throw failure }
        updatedBodies.append((identifier: identifier, text: text))
        guard let existing = documentsValue[identifier] else { throw ToolError.storeFailure("gone") }
        let updated = DocumentDetail(summary: existing.summary, bodyText: text)
        documentsValue[identifier] = updated
        return updated
    }

    func replaceStyledParagraphs(identifier: String, paragraphs: [StyledParagraph]) async throws
        -> DocumentDetail
    {
        if let failure { throw failure }
        restyled.append((identifier: identifier, paragraphs: paragraphs))
        guard let existing = documentsValue[identifier] else { throw ToolError.storeFailure("gone") }
        let text = paragraphs.map(\.text).joined(separator: "\n")
        let updated = DocumentDetail(summary: existing.summary, bodyText: text)
        documentsValue[identifier] = updated
        return updated
    }

    func save(identifier: String, path: String?) async throws -> DocumentDetail {
        if let failure { throw failure }
        guard let existing = documentsValue[identifier] else { throw ToolError.storeFailure("gone") }
        guard let destination = path ?? existing.summary.path else {
            throw ToolError.storeFailure("This document has never been saved and no path was given.")
        }
        saved.append((identifier: identifier, path: path))
        if writesNothing { return DocumentDetail(summary: existing.summary, bodyText: nil) }
        files.write(destination)
        let held = saveKeepsOldPath ? existing.summary.path ?? destination : destination
        documentsValue[identifier] = DocumentDetail(
            summary: Fixtures.withPath(existing.summary, path: held),
            bodyText: existing.bodyText, pageTexts: existing.pageTexts)
        return DocumentDetail(summary: Fixtures.withPath(existing.summary, path: held), bodyText: nil)
    }

    func close(identifier: String, saving: Bool) async throws -> DocumentDetail {
        if let failure { throw failure }
        guard let existing = documentsValue[identifier] else { throw ToolError.storeFailure("gone") }
        closed.append((identifier: identifier, saving: saving))
        documentsValue.removeValue(forKey: identifier)
        return DocumentDetail(summary: existing.summary, bodyText: nil)
    }

    func export(identifier: String, toPath: String, format: ExportFormat) async throws {
        if let failure { throw failure }
        guard documentsValue[identifier] != nil else { throw ToolError.storeFailure("gone") }
        exported.append((identifier: identifier, path: toPath, format: format))
        if !writesNothing { files.write(toPath) }
    }
}

// MARK: - Calling a tool

struct ToolResult {
    var text: String
    var isError: Bool
}

/// One `tools/call` against a double, as the dispatch answers it.
func call(
    _ name: String, _ arguments: [String: Value] = [:], store: FakePageStore = FakePageStore(),
    timeout: Duration = PageTools.defaultTimeout
) async -> ToolResult {
    let output = await PageTools(store: store, files: store.files, timeout: timeout)
        .handle(.init(name: name, arguments: arguments))
    return ToolResult(text: output.text, isError: output.isError)
}

// MARK: - Fixtures

enum Fixtures {

    /// Invented throughout. Nothing here is taken from the owner's real documents.
    static func document(
        id: String, name: String, text: String, path: String? = nil, locked: Bool = false,
        templateName: String? = nil, pageTexts: [String]? = nil
    ) -> DocumentDetail {
        DocumentDetail(
            summary: DocumentSummary(
                identifier: id, name: name, path: path,
                pageCount: pageTexts?.count ?? max(1, text.count / 2000),
                sectionCount: 1, tableCount: 0, imageCount: 0, chartCount: 0,
                isPasswordProtected: locked, hasFacingPages: false,
                isModified: path == nil, templateName: templateName),
            bodyText: locked ? "" : text, pageTexts: pageTexts)
    }

    static func withPath(_ summary: DocumentSummary, path: String) -> DocumentSummary {
        DocumentSummary(
            identifier: summary.identifier, name: summary.name, path: path,
            pageCount: summary.pageCount, sectionCount: summary.sectionCount,
            tableCount: summary.tableCount, imageCount: summary.imageCount,
            chartCount: summary.chartCount, isPasswordProtected: summary.isPasswordProtected,
            hasFacingPages: summary.hasFacingPages,
            isModified: false, templateName: summary.templateName)
    }
}
