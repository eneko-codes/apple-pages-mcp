import Foundation
import Synchronization

/// Routes a `tools/call` to the store and renders the answer.
///
/// Never sends an Apple event itself — everything goes through `PageStore`, which is
/// what lets the tests drive every branch below with Pages closed and no document
/// touched.
public struct PageTools: ToolHandler {
    private let store: any PageStore
    private let files: any FileInspector
    private let timeout: Duration
    private let format = Format()

    /// The bridge gives each Apple event 30 seconds, and a call that meets a dialog in
    /// Pages spends them on one event and then reports what happened. Twice that lets such
    /// a call give its own, clearer error, and still answers a call that is stuck on event
    /// after event well inside `ToolStandard.timeLimit`.
    public static let defaultTimeout = Duration.seconds(60)

    /// How long `pages_open_document` waits for Pages to answer, which it does only once a
    /// password prompt is answered. Short of the call's deadline by enough for the reads
    /// that follow the open, so the call can say what happened instead of being abandoned.
    public static let openWait = Duration.seconds(45)

    public init(
        store: any PageStore, files: any FileInspector = LocalFileInspector(),
        timeout: Duration = PageTools.defaultTimeout
    ) {
        self.store = store
        self.files = files
        self.timeout = timeout
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let outcome = await Deadline.run(within: timeout) {
            do {
                return Result<String, any Error>.success(try await run(parameters))
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let text)?:
            return ToolOutput(text: text, isError: false)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started)
        case nil:
            let tool = ToolCatalog.all().first { $0.name == parameters.name }
            return failure(
                ToolError.timedOut(
                    seconds: Int(timeout.components.seconds),
                    changes: tool?.annotations.readOnlyHint != true),
                tool: parameters.name, since: started)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let message =
            (error as? ToolError)?.message
            ?? ToolError.storeFailure(error.localizedDescription).message
        return ToolOutput(text: message, isError: true)
    }

    private func run(_ parameters: ToolCall) async throws -> String {
        let arguments = Arguments(parameters.arguments)

        // Checked before availability, so a mistyped name or argument is named as such
        // whatever state Pages is in.
        guard let tool = ToolCatalog.all().first(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        // An argument the tool does not take is refused, not ignored: a call that still
        // uses a renamed argument would otherwise run without it and look like an answer.
        let taken = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
        if let stray = (parameters.arguments ?? [:]).keys.sorted().first(where: { !taken.contains($0) }) {
            throw ToolError.unknownArgument(name: stray, tool: tool.name, taken: taken)
        }

        // Reports availability instead of failing on it: this is the tool you reach for
        // precisely when the others are refusing to work.
        if parameters.name == ToolCatalog.statusName {
            return format.status(
                store.availability(), binaryPath: Self.binaryPath, deadline: timeout)
        }

        let state = store.availability()
        // A call whose consent has never been asked for still has to go through: sending
        // the Apple event is what raises the dialog.
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }

        switch parameters.name {
        case ToolCatalog.documentsListName:
            return try await documents(arguments)

        case ToolCatalog.getName:
            return try await get(arguments)

        case ToolCatalog.createName:
            return try await create(arguments)

        case ToolCatalog.openName:
            let document = try await store.open(
                path: try arguments.requiredPath("path"), wait: Self.openWait)
            return format.opened(document)

        case ToolCatalog.updateName:
            return try await update(arguments)

        case ToolCatalog.saveName:
            return try await save(arguments)

        case ToolCatalog.closeName:
            return try await close(arguments)

        case ToolCatalog.exportName:
            return try await export(arguments)

        default:
            throw ToolError.unknownTool(parameters.name)
        }
    }

    // MARK: Reads

    private func documents(_ arguments: Arguments) async throws -> String {
        let page = try arguments.page(
            defaultLimit: ToolCatalog.defaultDocumentLimit, limits: ToolCatalog.documentLimitRange)
        // Pages lists its documents front window first, which changes whenever someone
        // clicks one. A page boundary needs an order that does not.
        let open = try await store.documents().sorted(by: Self.precedes)
        return ToolStandard.page(
            of: open, limit: page.limit, offset: page.offset, things: "documents",
            notices: arguments.notices
        ) {
            format.documents($0, matching: open.count)
        }
    }

    /// By name as the Finder would order it, then by id, so that two documents never tie:
    /// several untitled ones share a name.
    static func precedes(_ first: DocumentListing, _ second: DocumentListing) -> Bool {
        let order = first.name.compare(second.name, options: [.caseInsensitive, .numeric])
        if order != .orderedSame { return order == .orderedAscending }
        if first.name != second.name { return first.name < second.name }
        return first.identifier < second.identifier
    }

    private func get(_ arguments: Arguments) async throws -> String {
        let identifier = try arguments.requiredString("id")
        let window = try arguments.window()
        let firstAsked = try arguments.wholeNumber("first_page")
        let lastAsked = try arguments.wholeNumber("last_page")
        var notices = arguments.notices

        guard firstAsked != nil || lastAsked != nil else {
            let document = try await requireOpenDocument(identifier, content: .body)
            return ToolStandard.fitting(window.maxCharacters) {
                format.detail(
                    document, characterOffset: window.characterOffset, maxCharacters: $0,
                    notices: notices)
            }
        }

        if let firstAsked, let lastAsked, lastAsked < firstAsked {
            throw ToolError.badArgument(
                name: "last_page",
                reason: "\(lastAsked) is before first_page=\(firstAsked). Pages are numbered "
                    + "from \(ToolCatalog.firstPageNumber) and both ends are included, so "
                    + "last_page must be first_page or a later page.")
        }

        // The page count is only known once the document has been read, so the pages are
        // asked for as sent and moved into the document afterwards. Only a first_page
        // past the last page makes the store return none of what the moved range holds,
        // and costs a second read. Pages are read only until they hold the characters the
        // window can show, since each page is one Apple event.
        let lowest = ToolCatalog.firstPageNumber
        let askedFirst = max(firstAsked ?? lowest, lowest)
        let askedLast = max(lastAsked ?? Int.max, askedFirst)
        let needed = window.characterOffset + window.maxCharacters
        var budget = needed
        var document = try await requireOpenDocument(
            identifier, content: .pages(askedFirst...askedLast, characterBudget: budget))
        let pageCount = document.summary.pageCount

        guard pageCount >= lowest, !document.summary.isPasswordProtected else {
            return format.detail(
                document, firstPage: lowest, characterOffset: window.characterOffset,
                maxCharacters: window.maxCharacters, notices: notices)
        }
        let existing = lowest...pageCount
        let first = firstAsked.map {
            ToolStandard.clamp($0, to: existing, argument: "first_page", notices: &notices)
        } ?? lowest
        let last = lastAsked.map {
            ToolStandard.clamp($0, to: existing, argument: "last_page", notices: &notices)
        } ?? pageCount
        if first != askedFirst {
            document = try await requireOpenDocument(
                identifier, content: .pages(first...last, characterBudget: budget))
        }
        // The store counts the pages' own characters; the listing adds headings, so it
        // only ever holds more. Read again with a larger budget in the rare case where
        // the two counts of a character disagree and the listing still falls short.
        while !document.pagesComplete,
            Format.pageListing(document.pageTexts ?? [], firstPage: first).count < needed
        {
            budget *= 2
            document = try await requireOpenDocument(
                identifier, content: .pages(first...last, characterBudget: budget))
        }

        return ToolStandard.fitting(window.maxCharacters) {
            format.detail(
                document, firstPage: first, lastPage: last,
                characterOffset: window.characterOffset, maxCharacters: $0, notices: notices)
        }
    }

    // MARK: Writes

    private func create(_ arguments: Arguments) async throws -> String {
        let templateName = try arguments.optionalString("template")

        let body = try arguments.optionalBody("body")
        let paragraphs = try arguments.optionalParagraphs("paragraphs")
        guard body == nil || paragraphs == nil else {
            throw ToolError.badArgument(
                name: "paragraphs", reason: "cannot be given together with 'body' — pick one")
        }

        let draft = DocumentDraft(
            templateName: templateName, initialBodyText: body, paragraphs: paragraphs)
        return format.created(try await store.create(draft))
    }

    private func update(_ arguments: Arguments) async throws -> String {
        let identifier = try arguments.requiredString("id")
        // Decoded before the document is fetched so a missing or misspelt mode is
        // reported without a round trip, and so no path can reach the store with mode
        // unresolved.
        let mode = try arguments.updateMode("mode")
        let body = try arguments.optionalBody("body")
        let paragraphs = try arguments.optionalParagraphs("paragraphs")
        switch (body, paragraphs) {
        case (nil, nil):
            throw ToolError.badArgument(
                name: "body", reason: "either 'body' or 'paragraphs' is required")
        case (.some, .some):
            throw ToolError.badArgument(
                name: "paragraphs", reason: "cannot be given together with 'body' — pick one")
        default:
            break
        }
        if paragraphs != nil, mode != .replace {
            throw ToolError.badArgument(
                name: "paragraphs",
                reason: "only works with mode=replace — splicing styled paragraphs into "
                    + "an existing body at the right position is not implemented")
        }

        let existing = try await requireOpenDocument(identifier, content: .body)
        guard !existing.summary.isPasswordProtected else {
            throw ToolError.documentPasswordProtected(
                name: existing.name, action: mode == .append ? "appending to it" : "replacing it")
        }
        // The store hands back the body or fails; the guard keeps an append from ever
        // being built on a body that was not read, which would erase the document.
        guard let current = existing.bodyText else {
            throw ToolError.storeFailure(
                "Pages did not hand back the document's text, so nothing was changed.")
        }
        let previousLength = current.count

        if let paragraphs {
            let updated = try await store.replaceStyledParagraphs(
                identifier: identifier, paragraphs: paragraphs)
            return format.updated(updated, mode: mode, previousLength: previousLength)
        }

        // Read, compose, write. A document edited in Pages.app between those two steps
        // loses that edit, which is inherent to a scripting interface with no
        // compare-and-swap — it is why append exists rather than making the caller send
        // the whole body back. `body` is not empty here: an empty one reads as not given.
        let text = body ?? ""
        let composed = mode == .append ? current + text : text
        let updated = try await store.updateBody(identifier: identifier, text: composed)
        return format.updated(updated, mode: mode, previousLength: previousLength)
    }

    private func save(_ arguments: Arguments) async throws -> String {
        let identifier = try arguments.requiredString("id")
        let requestedPath = try arguments.path("path")
        let confirmed = try arguments.bool("confirm")
        let existing = try await requireOpenDocument(identifier, content: .none)
        guard !existing.summary.isPasswordProtected else {
            throw ToolError.documentPasswordProtected(name: existing.name, action: "saving it")
        }
        guard requestedPath != nil || existing.summary.path != nil else {
            throw ToolError.neverSaved(name: existing.name, action: "there is nowhere to save it")
        }

        let destination = requestedPath ?? existing.summary.path ?? ""
        let before = try files.state(atPath: destination)
        if before != nil, !confirmed {
            // A path the caller sent is repeated clipped; the document's own path is
            // Pages' data, not the caller's text, and is what the person has to recognise.
            let named = requestedPath.map(ToolStandard.echo) ?? destination
            throw ToolError.confirmationRequired(action: "Saving over '\(named)'")
        }

        let saved = try await store.save(identifier: identifier, path: requestedPath)
        // Pages can report a save it did not make. A save in place of a document with no
        // unsaved changes may rightly leave the file as it was; every other save must
        // leave a file that changed, and one to a new path must move the document there.
        let inPlace = requestedPath.map { Self.samePath($0, existing.summary.path) } ?? true
        try requireWritten(
            destination, before: before, changeRequired: !(inPlace && !existing.summary.isModified))
        if !inPlace, !Self.samePath(destination, saved.summary.path) {
            throw ToolError.notWritten(
                path: destination,
                reason: "the document is still held in \(saved.summary.path ?? "no file")")
        }
        return format.saved(saved)
    }

    /// Fails with `ToolError.notWritten` unless a file is at `path` and, when
    /// `changeRequired`, differs from `before`.
    private func requireWritten(_ path: String, before: FileState?, changeRequired: Bool) throws {
        guard let after = try files.state(atPath: path) else {
            throw ToolError.notWritten(path: path, reason: "no file is there")
        }
        if changeRequired, let before, before == after {
            throw ToolError.notWritten(path: path, reason: "the file there did not change")
        }
    }

    /// Whether two paths name the same file, whatever symbolic links lie between them, such
    /// as /tmp and /private/tmp.
    static func samePath(_ first: String, _ second: String?) -> Bool {
        guard let second else { return false }
        func resolved(_ path: String) -> String {
            URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        }
        return resolved(first) == resolved(second)
    }

    private func close(_ arguments: Arguments) async throws -> String {
        let identifier = try arguments.requiredString("id")
        let saving = try arguments.bool("saving")
        // Read whether or not it is needed, so that a confirm of the wrong type is refused
        // on every call and not only on the one that would overwrite something.
        let confirmed = try arguments.bool("confirm")
        if saving, !confirmed {
            throw ToolError.confirmationRequired(
                action: "Closing '\(ToolStandard.echo(identifier))' with saving=true")
        }
        if saving {
            let existing = try await requireOpenDocument(identifier, content: .none)
            guard !existing.summary.isPasswordProtected else {
                throw ToolError.documentPasswordProtected(
                    name: existing.name, action: "saving it as it closes")
            }
            guard existing.summary.path != nil else {
                throw ToolError.neverSaved(
                    name: existing.name,
                    action: "closing with saving=true would make Pages show its own save panel")
            }
        }
        return format.closed(try await store.close(identifier: identifier, saving: saving), saved: saving)
    }

    private func export(_ arguments: Arguments) async throws -> String {
        let identifier = try arguments.requiredString("id")
        let destination = try arguments.requiredPath("to")
        let exportFormat = try arguments.exportFormat("format")
        let confirmed = try arguments.bool("confirm")
        let expected = exportFormat.fileExtension
        guard (destination as NSString).pathExtension.lowercased() == expected else {
            throw ToolError.badArgument(
                name: "to",
                reason: "a '\(exportFormat.rawValue)' export needs a destination ending in "
                    + "'.\(expected)'. Pages writes no file and reports no error for another one.")
        }

        let existing = try await requireOpenDocument(identifier, content: .none)
        guard !existing.summary.isPasswordProtected else {
            throw ToolError.documentPasswordProtected(name: existing.name, action: "exporting it")
        }
        let before = try files.state(atPath: destination)
        if before != nil, !confirmed {
            throw ToolError.confirmationRequired(
                action: "Exporting over '\(ToolStandard.echo(destination))'")
        }

        try await store.export(identifier: identifier, toPath: destination, format: exportFormat)
        try requireWritten(destination, before: before, changeRequired: true)
        return format.exported(existing, to: destination, format: exportFormat)
    }

    // MARK: Documents

    /// Loads a document. Every tool that takes an id goes through here.
    private func requireOpenDocument(_ identifier: String, content: DocumentContent) async throws
        -> DocumentDetail
    {
        guard let document = try await store.fetch(identifier: identifier, content: content)
        else { throw ToolError.notFound(identifier: identifier) }
        return document
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }
}
