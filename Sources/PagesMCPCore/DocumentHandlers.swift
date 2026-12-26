import Foundation

extension PageTools {

    private var application: Specifier { Specifier.application }

    func documentRow(_ document: Specifier) async throws -> [String: Value] {
        let values = try await session.readProperties(PagesTerms.documentProperties, of: document)
        var clipped = false
        var row = Format.properties(PagesTerms.documentProperties, values, clipped: &clipped)
        let template = try? await session.get(
            document.property(PagesTerms.documentTemplate.code).property(PagesTerms.name))
        row["documentTemplate"] = template.map { Format.value($0) } ?? .null
        let current = try? await session.get(document.property(PagesTerms.currentPage.code))
        row["currentPage"] = current.map { Format.value($0) } ?? .null
        return row
    }

    func listDocuments(_ arguments: Arguments) async throws -> Reply {
        let page = try arguments.page(
            defaultLimit: Configuration.defaultDocumentLimit, limits: Configuration.documentLimitRange)
        let identifiers = try await session.documentIdentifiers()
        let names = try await session.readEach(PagesTerms.name, of: application.every(PagesTerms.document))
        let entries = identifiers.enumerated().map { position, identifier in
            (position: position, id: identifier, name: names.indices.contains(position) ? names[position].textValue ?? "" : "")
        }.sorted { first, second in
            let order = first.name.compare(second.name, options: [.caseInsensitive, .numeric])
            if order != .orderedSame { return order == .orderedAscending }
            if first.name != second.name { return first.name < second.name }
            return first.id < second.id
        }
        var rows: [Value] = []
        var listed: [TouchedObject] = []
        var stopped = false
        let deadline = ContinuousClock.now + readBudget
        for entry in entries.dropFirst(page.offset).prefix(page.limit) {
            if ContinuousClock.now > deadline { stopped = true; break }
            rows.append(.object(try await documentRow(application.element(PagesTerms.document, entry.position + 1))))
            listed.append(TouchedObject(name: entry.name.isEmpty ? "(unnamed document)" : entry.name, identifier: entry.id))
        }
        var notices = arguments.notices
        if stopped { notices.append(Notice.partial(after: rows.count, things: "documents", narrowBy: "limit")) }
        let text = ToolStandard.fitting(rows.count) { size in
            let shown = Array(rows.prefix(size))
            let place = Notice.page(offset: page.offset, count: shown.count, total: entries.count, things: "documents")
            return ToolStandard.withNotices(notices + [place].compactMap { $0 }, Format.json(.array(shown)))
        }
        return Reply(text: text, objects: listed, count: nil)
    }

    private static let countedClasses: [(String, Code)] =
        [("pages", PagesTerms.page), ("sections", PagesTerms.section)]
        + ItemClass.allCases.map { ($0.rawValue + "s", $0.code) }

    func getDocument(_ arguments: Arguments) async throws -> Reply {
        let window = try arguments.window()
        let sectionNumber = try arguments.number("section")
        let firstAsked = try arguments.number("first_page")
        let lastAsked = try arguments.number("last_page")
        if let firstAsked, let lastAsked, lastAsked < firstAsked {
            throw ToolError.badArgument(
                name: "last_page", reason: "\(lastAsked) is before first_page=\(firstAsked); pages are numbered from 1 and both ends are included")
        }
        if sectionNumber != nil, firstAsked != nil || lastAsked != nil {
            throw ToolError.badArgument(name: "section", reason: "give a section or a range of pages, not both")
        }
        var notices = arguments.notices
        let handle = try await documentTarget(arguments)
        let document = handle.specifier
        var fields = try await documentRow(document)
        var counts: [String: Value] = [:]
        for (name, code) in Self.countedClasses {
            if let total = try? await session.count(code, of: document) { counts[name] = .int(total) }
        }
        fields["counts"] = .object(counts)
        let hasBody = fields["documentBody"]?.boolValue ?? true
        let pageCount = counts["pages"]?.intValue ?? 0

        var text = ""
        if firstAsked != nil || lastAsked != nil {
            for asked in [firstAsked, lastAsked].compactMap({ $0 }) where asked > pageCount {
                throw ToolError.noSuch(thing: "page", number: asked, existing: pageCount)
            }
            let first = firstAsked ?? 1
            let last = lastAsked ?? pageCount
            let deadline = ContinuousClock.now + readBudget
            var read = first - 1
            for number in first...max(first, last) where number <= pageCount {
                if ContinuousClock.now > deadline {
                    notices.append(Notice.partial(after: read - first + 1, things: "pages", narrowBy: "first_page and last_page"))
                    break
                }
                let pageText = try await session.get(
                    document.element(PagesTerms.page, number).property(PagesTerms.bodyText), asText: true)
                text += "[page \(number)]\n" + (pageText.textValue ?? "") + "\n"
                read = number
            }
            if read >= first, let pages = Notice.pages(first: first, last: read, total: pageCount) { notices.append(pages) }
        } else if let sectionNumber {
            let section = try await containerSpecifier(.section(sectionNumber), in: document)
            text = try await session.get(section.property(PagesTerms.bodyText), asText: true).textValue ?? ""
        } else if hasBody {
            text = try await session.get(document.property(PagesTerms.bodyText), asText: true).textValue ?? ""
        }
        let rendered = ToolStandard.fitting(window.maxCharacters) { size in
            let cut = ToolStandard.window(of: text, characterOffset: window.characterOffset, maxCharacters: size)
            var all = notices
            if let notice = cut.notice { all.append(notice) }
            var result = fields
            result["text"] = .string(cut.text)
            return ToolStandard.withNotices(all, Format.json(.object(result)))
        }
        return Reply(text: rendered, objects: [handle.touched], count: nil)
    }

    func listTemplates(_ arguments: Arguments) async throws -> Reply {
        let page = try arguments.page(
            defaultLimit: Configuration.defaultTemplateLimit, limits: Configuration.templateLimitRange)
        let templates = application.every(PagesTerms.template)
        let identifiers = try await session.readEach(PagesTerms.identifier, of: templates)
        let names = try await session.readEach(PagesTerms.name, of: templates)
        let rows = identifiers.enumerated().map { position, identifier -> Value in
            ["id": Format.value(identifier), "name": names.indices.contains(position) ? Format.value(names[position]) : .null]
        }
        let listed = identifiers.enumerated().dropFirst(page.offset).prefix(page.limit).map { position, identifier in
            TouchedObject(name: names.indices.contains(position) ? names[position].textValue ?? "" : "", identifier: identifier.textValue)
        }
        let text = ToolStandard.page(
            of: rows, limit: page.limit, offset: page.offset, things: "templates", notices: arguments.notices
        ) { Format.json(.array($0)) }
        return Reply(text: text, objects: Array(listed), count: nil)
    }

    static let newDocumentNotice =
        "Pages names a new document by itself and may rename it within seconds: take the name from pages_list_documents. It also saves the document into iCloud Drive within seconds, and this server cannot delete that file."

    func createDocument(_ arguments: Arguments) async throws -> Reply {
        let templateID = try arguments.optionalString("template")
        let templateFile = try arguments.path("templateFile")
        guard templateID == nil || templateFile == nil else {
            throw ToolError.badArgument(name: "templateFile", reason: "give 'template' or 'templateFile', not both")
        }
        var properties: [RecordField] = []
        var data: EventValue?
        var used: [String: Value] = [:]
        if let templateID {
            let templates = application.every(PagesTerms.template)
            let identifiers = try await session.readEach(PagesTerms.identifier, of: templates)
            guard let position = identifiers.firstIndex(where: { $0.textValue == templateID }) else {
                throw ToolError.badArgument(
                    name: "template", reason: "no template has the id \"\(ToolStandard.echo(templateID))\"; pages_list_templates lists them")
            }
            let names = try await session.readEach(PagesTerms.name, of: templates)
            used["template"] = ["id": .string(templateID), "name": .string(names.indices.contains(position) ? names[position].textValue ?? "" : "")]
            properties = [RecordField(PagesTerms.documentTemplate.code, .specifier(application.element(PagesTerms.template, position + 1)))]
        }
        if let templateFile {
            try requireReadableFolder(templateFile, argument: "templateFile")
            guard try files.exists(atPath: templateFile) else {
                throw ToolError.badArgument(name: "templateFile", reason: "no file is at \"\(ToolStandard.echo(templateFile))\"")
            }
            data = .file(templateFile)
            used["templateFile"] = .string(templateFile)
        }
        let before = Set(try await session.documentIdentifiers())
        let reply = try await session.make(PagesTerms.document, in: application, properties: properties, data: data)
        if case .specifier(let made) = reply, let identifier = try? await session.get(made.property(PagesTerms.identifier)).textValue,
            !before.contains(identifier)
        {
            return try await documentReply(try await session.document(identifier), extra: used, notices: arguments.notices + [Self.newDocumentNotice])
        }
        let created = try await session.documentIdentifiers().filter { !before.contains($0) }
        guard let identifier = created.first, created.count == 1 else {
            throw ToolError.unexpectedReply("Pages made a document but no single new id appeared; call pages_list_documents before trying again")
        }
        return try await documentReply(try await session.document(identifier), extra: used, notices: arguments.notices + [Self.newDocumentNotice])
    }

    func openDocument(_ arguments: Arguments) async throws -> Reply {
        let path = try arguments.requiredPath("path")
        try requireReadableFolder(path, argument: "path")
        guard try files.exists(atPath: path) else {
            throw ToolError.badArgument(name: "path", reason: "no file is at \"\(ToolStandard.echo(path))\"")
        }
        let before = Set(try await session.documentIdentifiers())
        let reply: EventValue
        do {
            reply = try await session.send(
                PagesTerms.Commands.open.event(direct: .file(path)), timeout: Configuration.openWait)
        } catch let failure as EventFailure where failure.number == EventFailure.timedOut {
            throw ToolError.openUnanswered(seconds: Int(Configuration.openWait.components.seconds))
        }
        if case .specifier(let opened) = reply, let identifier = try? await session.get(opened.property(PagesTerms.identifier)).textValue {
            return try await documentReply(try await session.document(identifier))
        }
        let now = try await session.documentIdentifiers()
        let created = now.filter { !before.contains($0) }
        if let identifier = created.first, created.count == 1 {
            return try await documentReply(try await session.document(identifier))
        }
        for identifier in now {
            let candidate = try await session.document(identifier)
            if case .file(let held)? = try? await session.get(candidate.specifier.property(PagesTerms.file)), try samePath(held, path) {
                return try await documentReply(candidate)
            }
        }
        throw ToolError.unexpectedReply("Pages opened the file but did not say which document it is; call pages_list_documents")
    }

    func updateDocument(_ arguments: Arguments) async throws -> Reply {
        let container = try arguments.container()
        let facing = try arguments.optionalBool("facingPages")
        let newBody = try arguments.verbatim("bodyText")
        let selection = try selectionItems(arguments)
        guard facing != nil || newBody != nil || selection != nil else {
            throw ToolError.badArgument(name: "bodyText", reason: "give facingPages, bodyText or selection; nothing was asked to change")
        }
        if newBody != nil, !(try arguments.bool("confirm")) {
            throw ToolError.confirmationRequired(
                tool: "pages_update_document", acknowledges: "the body text is replaced and what was there is discarded")
        }
        let handle = try await documentTarget(arguments, named: newBody != nil)
        let document = handle.specifier
        let target = try await containerSpecifier(container, in: document)
        if let facing { try await session.set(document.property(PagesTerms.facingPages), to: .boolean(facing)) }
        if let newBody {
            try await session.set(target.property(PagesTerms.bodyText), to: .text(newBody))
        }
        if let selection {
            var specifiers: [EventValue] = []
            for entry in selection {
                let holder = try await containerSpecifier(entry.container, in: document)
                specifiers.append(.specifier(try await itemSpecifier(entry.itemClass, entry.index, in: holder)))
            }
            try await session.set(document.property(PagesTerms.selection.code), to: .list(specifiers))
        }
        var fields = try await documentRow(document)
        var changed: [Value] = []
        if facing != nil { changed.append("facingPages") }
        if newBody != nil {
            changed.append("bodyText")
            fields["bodyTextOf"] = .string(container.label)
        }
        if selection != nil { changed.append("selection") }
        fields["changed"] = .array(changed)
        return Reply(
            text: ToolStandard.withNotices(arguments.notices, Format.json(.object(fields))),
            objects: [handle.touched], count: nil)
    }

    private func selectionItems(_ arguments: Arguments) throws -> [(itemClass: ItemClass, index: Int, container: Container)]? {
        guard let raw = try? arguments.verbatimValue("selection") else { return nil }
        guard let entries = raw.arrayValue else {
            throw ToolError.badArgument(name: "selection", reason: "an array was expected")
        }
        return try entries.enumerated().map { position, entry in
            guard let object = entry.objectValue else {
                throw ToolError.badArgument(name: "selection", reason: "entry \(position) is not an object")
            }
            if let stray = object.keys.sorted().first(where: { !["class", "index", "section", "page"].contains($0) }) {
                throw ToolError.badArgument(name: "selection", reason: "entry \(position) has '\(ToolStandard.echo(stray))'; an entry takes: class, index, page, section")
            }
            let nested = Arguments(object)
            guard let itemClass = try nested.itemClass("class"), let index = try nested.number("index") else {
                throw ToolError.badArgument(name: "selection", reason: "entry \(position) needs 'class' and 'index'")
            }
            return (itemClass, index, try nested.container())
        }
    }

    func writing(to path: String, _ send: () async throws -> Void) async throws {
        do { try await send() } catch let failure as EventFailure where failure.number == -10000 || failure.number == 6 {
            throw ToolError.pagesCouldNotWrite(number: failure.number, path: path)
        }
    }

    static func draftMarkRemains(_ path: String) -> String {
        """
        '\(ToolStandard.echo(path))' carries macOS's unsaved-draft mark, which Pages copies from a draft, and this \
        server could not remove it. A later save of this document without 'path' is refused, because Pages would show \
        its own save panel and wait.
        """
    }

    static func draftMarkUnread(_ path: String) -> String {
        """
        Not verified: whether macOS marks '\(ToolStandard.echo(path))' as an unsaved draft, because this server could \
        not read its attributes. A draft makes Pages show its own save panel and wait.
        """
    }

    func saveDocument(_ arguments: Arguments) async throws -> Reply {
        let requested = try arguments.path("path", forNewFile: true)
        let handle = try await documentTarget(arguments, named: true)
        let document = handle.specifier
        let current = try await session.readProperties(
            PagesTerms.documentProperties.filter { ["name", "file", "modified"].contains($0.name) }, of: document)
        let currentFile: String? = if case .file(let path)? = current["file"] { path } else { nil }
        let modified = current["modified"]?.booleanValue ?? true
        var notices = arguments.notices
        guard let requested else {
            guard let currentFile else {
                throw ToolError.badArgument(name: "path", reason: "nobody has saved this document yet, so Pages would show its own save panel and wait; give a path")
            }
            switch files.hasDraftMark(atPath: currentFile) {
            case true?:
                throw ToolError.badArgument(
                    name: "path",
                    reason: "this document's file is marked by macOS as an unsaved draft, so Pages would show its own save panel and wait; give a path")
            case nil: notices.append(Self.draftMarkUnread(currentFile))
            case false?: break
            }
            return try await saveInPlace(handle, file: currentFile, modified: modified, notices: notices)
        }
        try requireNewFileInDownloads(requested, argument: "path")
        guard (requested as NSString).pathExtension.lowercased() == "pages" else {
            throw ToolError.badArgument(name: "path", reason: "a path ending in .pages was expected, got \"\(ToolStandard.echo(requested))\"")
        }
        if try files.state(atPath: requested) != nil { throw ToolError.alreadyExists(path: requested) }
        let folder = (requested as NSString).deletingLastPathComponent
        guard try files.state(atPath: folder) != nil else {
            throw ToolError.badArgument(name: "path", reason: "the folder \"\(ToolStandard.echo(folder))\" does not exist; this server makes none")
        }
        try await writing(to: requested) {
            try await session.send(PagesTerms.Commands.save.event(direct: .specifier(document), [("in", .file(requested))]))
        }
        try requireWritten(requested, before: nil, changeRequired: true)
        switch files.hasDraftMark(atPath: requested) {
        case true? where files.clearDraftMark(atPath: requested): break
        case true?: notices.append(Self.draftMarkRemains(requested))
        case nil: notices.append(Self.draftMarkUnread(requested))
        case false?: break
        }
        return try await documentReply(handle, extra: ["savedTo": .string(requested)], notices: notices)
    }

    private func saveInPlace(_ handle: DocumentHandle, file: String, modified: Bool, notices: [String]) async throws -> Reply {
        let before = try files.state(atPath: file)
        try await session.send(PagesTerms.Commands.save.event(direct: .specifier(handle.specifier)))
        let after = try await session.readProperties(
            PagesTerms.documentProperties.filter { ["file", "modified"].contains($0.name) }, of: handle.specifier)
        guard case .file(let held)? = after["file"] else {
            throw ToolError.notWritten(path: file, reason: "the document is in no file")
        }
        let settled = after["modified"]?.booleanValue == false
        try requireWritten(
            held, before: try samePath(held, file) ? before : nil, changeRequired: modified && !settled)
        return try await documentReply(handle, notices: notices)
    }

    func requireWritten(_ path: String, before: FileState?, changeRequired: Bool) throws {
        guard let after = try files.state(atPath: path) else {
            throw ToolError.notWritten(path: path, reason: "no file is there")
        }
        if changeRequired, let before, before == after {
            throw ToolError.notWritten(path: path, reason: "the file there did not change")
        }
    }

    func samePath(_ first: String, _ second: String) throws -> Bool {
        if let one = try files.state(atPath: first), let other = try files.state(atPath: second),
            let oneDevice = one.device, let otherDevice = other.device, let oneInode = one.inode, let otherInode = other.inode
        {
            return oneDevice == otherDevice && oneInode == otherInode
        }
        return URL(fileURLWithPath: first).standardizedFileURL.path == URL(fileURLWithPath: second).standardizedFileURL.path
    }

    func closeDocument(_ arguments: Arguments) async throws -> Reply {
        let saving = try arguments.choice("saving", in: PagesTerms.saveOptions) ?? (name: "no", code: PagesTerms.saveOptions.code(named: "no"))
        let savingIn = try arguments.path("savingIn", forNewFile: true)
        let handle = try await documentTarget(arguments, named: true)
        let document = handle.specifier
        let record = try await documentRow(document)
        var notices = arguments.notices
        var parameters: [(String, EventValue)] = [("saving", .enumerated(saving.code))]
        var landing: (path: String, before: FileState?)?
        if saving.name == "yes" {
            if let savingIn {
                try requireNewFileInDownloads(savingIn, argument: "savingIn")
                if try files.state(atPath: savingIn) != nil { throw ToolError.alreadyExists(path: savingIn) }
                parameters.append(("saving in", .file(savingIn)))
                landing = (savingIn, nil)
            } else if let held = record["file"]?.stringValue {
                switch files.hasDraftMark(atPath: held) {
                case true?:
                    throw ToolError.badArgument(name: "savingIn", reason: "the document's file is marked by macOS as an unsaved draft; closing with saving=yes would make Pages show its own save panel. Give a path")
                case nil: notices.append(Self.draftMarkUnread(held))
                case false?: break
                }
                landing = (held, try files.state(atPath: held))
            } else {
                throw ToolError.badArgument(name: "savingIn", reason: "the document has never been saved; closing with saving=yes would make Pages show its own save panel. Give a path")
            }
        } else if savingIn != nil {
            throw ToolError.badArgument(name: "savingIn", reason: "it only applies with saving=yes")
        }
        try await writing(to: landing?.path ?? "the document's file") {
            try await session.send(PagesTerms.Commands.close.event(direct: .specifier(document), parameters))
        }
        if let landing {
            try requireWritten(landing.path, before: landing.before, changeRequired: landing.before != nil && (record["modified"]?.boolValue ?? true))
            if landing.before == nil, files.hasDraftMark(atPath: landing.path) == true, !files.clearDraftMark(atPath: landing.path) {
                notices.append(Self.draftMarkRemains(landing.path))
            }
        }
        var fields = record
        fields["closed"] = .bool(true)
        fields["savedBeforeClosing"] = .bool(saving.name == "yes")
        return Reply(text: ToolStandard.withNotices(notices, Format.json(.object(fields))), objects: [handle.touched], count: nil)
    }

    func exportDocument(_ arguments: Arguments) async throws -> Reply {
        let destination = try arguments.requiredPath("to", forNewFile: true)
        try requireNewFileInDownloads(destination, argument: "to")
        let format = try arguments.requiredChoice("as", in: PagesTerms.exportFormats)
        let extensions = PagesTerms.exportExtensions[format.name] ?? []
        guard extensions.contains((destination as NSString).pathExtension.lowercased()) else {
            throw ToolError.badArgument(
                name: "to", reason: "a '\(format.name)' export needs a destination ending in \(extensions.map { "'.\($0)'" }.joined(separator: " or ")); Pages writes no file and reports no error for another one")
        }
        var options: [RecordField] = []
        func add(_ field: String, _ value: EventValue?) {
            if let value { options.append(RecordField(PagesTerms.exportOptions.field(field), value)) }
        }
        let epubFlags: [(argument: String, field: String)] = [("cover", "cover"), ("fixedLayout", "fixed layout")]
        let epubTexts = ["title", "author", "genre", "language", "publisher"]
        for name in epubTexts { add(name, try arguments.optionalString(name).map(EventValue.text)) }
        for flag in epubFlags { add(flag.field, try arguments.optionalBool(flag.argument).map(EventValue.boolean)) }
        let epubGiven = epubTexts.contains { arguments.has($0) } || epubFlags.contains { arguments.has($0.argument) }
        if epubGiven, format.name != "epub" {
            throw ToolError.badArgument(name: "as", reason: "title, author, genre, language, publisher, cover and fixedLayout apply to epub only")
        }
        add("password", try arguments.verbatim("password").map(EventValue.text))
        add("password hint", try arguments.verbatim("passwordHint").map(EventValue.text))
        add("image quality", try arguments.choice("imageQuality", in: PagesTerms.imageQualities).map { .enumerated($0.code) })
        add("include comments", try arguments.optionalBool("includeComments").map(EventValue.boolean))
        add("include annotations", try arguments.optionalBool("includeAnnotations").map(EventValue.boolean))
        let handle = try await documentTarget(arguments)
        if try files.state(atPath: destination) != nil { throw ToolError.alreadyExists(path: destination) }
        var parameters: [(String, EventValue)] = [("to", .file(destination)), ("as", .enumerated(format.code))]
        if !options.isEmpty { parameters.append(("with properties", .record(options))) }
        try await writing(to: destination) {
            try await session.send(PagesTerms.Commands.export.event(direct: .specifier(handle.specifier), parameters))
        }
        try requireWritten(destination, before: nil, changeRequired: false)
        return reply(
            handle, nil,
            [
                "to": .string(destination), "as": .string(format.name),
                "protectedByPassword": .bool(arguments.has("password")),
            ], notices: arguments.notices)
    }

    func setPassword(_ arguments: Arguments) async throws -> Reply {
        guard let password = try arguments.verbatim("password"), !password.isEmpty else { throw ToolError.missingArgument("password") }
        let hint = try arguments.verbatim("hint")
        let keychain = try arguments.optionalBool("savingInKeychain")
        let handle = try await documentTarget(arguments, named: true)
        var parameters: [(String, EventValue)] = [("to", .specifier(handle.specifier))]
        if let hint { parameters.append(("hint", .text(hint))) }
        if let keychain { parameters.append(("saving in keychain", .boolean(keychain))) }
        try await session.send(PagesTerms.Commands.setPassword.event(direct: .text(password), parameters))
        return try await documentReply(handle, notices: arguments.notices)
    }

    func removePassword(_ arguments: Arguments) async throws -> Reply {
        guard let password = try arguments.verbatim("password"), !password.isEmpty else { throw ToolError.missingArgument("password") }
        let handle = try await documentTarget(arguments, named: true)
        try await session.send(
            PagesTerms.Commands.removePassword.event(direct: .text(password), [("from", .specifier(handle.specifier))]))
        return try await documentReply(handle, notices: arguments.notices)
    }

    func printDocument(_ arguments: Arguments) async throws -> Reply {
        var settings: [RecordField] = []
        var echoed: [String: Value] = [:]
        func add(_ field: String, _ value: EventValue?) {
            if let value { settings.append(RecordField(PagesTerms.printSettings.field(field), value)) }
        }
        let copies = try arguments.optionalInt("copies", in: Configuration.copiesRange)
        add("copies", copies.map(EventValue.integer))
        let collating = try arguments.optionalBool("collating")
        add("collating", collating.map(EventValue.boolean))
        let starting = try arguments.number("startingPage")
        let ending = try arguments.number("endingPage")
        if let starting, let ending, ending < starting {
            throw ToolError.badArgument(name: "endingPage", reason: "\(ending) is before startingPage=\(starting)")
        }
        add("starting page", starting.map(EventValue.integer))
        add("ending page", ending.map(EventValue.integer))
        let across = try arguments.optionalInt("pagesAcross", in: Configuration.sheetLayoutRange)
        add("pages across", across.map(EventValue.integer))
        let down = try arguments.optionalInt("pagesDown", in: Configuration.sheetLayoutRange)
        add("pages down", down.map(EventValue.integer))
        let printTime = try arguments.optionalDate("requestedPrintTime")
        add("requested print time", printTime.map(EventValue.date))
        let handling = try arguments.choice("errorHandling", in: PagesTerms.errorHandling)
        add("error handling", handling.map { .enumerated($0.code) })
        let fax = try arguments.verbatim("faxNumber")
        add("fax number", fax.map(EventValue.text))
        let printer = try arguments.verbatim("targetPrinter")
        add("target printer", printer.map(EventValue.text))
        let dialog = try arguments.bool("printDialog")
        let handle = try await documentTarget(arguments, named: true)
        if starting != nil || ending != nil {
            let total = try await session.count(PagesTerms.page, of: handle.specifier)
            for asked in [starting, ending].compactMap({ $0 }) where asked > total {
                throw ToolError.noSuch(thing: "page", number: asked, existing: total)
            }
        }
        var parameters: [(String, EventValue)] = [("print dialog", .boolean(dialog))]
        if !settings.isEmpty { parameters.append(("with properties", .record(settings))) }
        try await session.send(PagesTerms.Commands.print.event(direct: .specifier(handle.specifier), parameters))
        echoed["printed"] = .bool(true)
        echoed["printDialog"] = .bool(dialog)
        if let copies { echoed["copies"] = .int(copies) }
        if let collating { echoed["collating"] = .bool(collating) }
        if let across { echoed["pagesAcross"] = .int(across) }
        if let down { echoed["pagesDown"] = .int(down) }
        if let printTime { echoed["requestedPrintTime"] = .string(Format.date(printTime)) }
        if let handling { echoed["errorHandling"] = .string(handling.name) }
        echoed["printer"] = .string(printer ?? "the printer Pages uses by default")
        if fax != nil { echoed["faxed"] = .bool(true) }
        if let starting { echoed["startingPage"] = .int(starting) }
        if let ending { echoed["endingPage"] = .int(ending) }
        return reply(handle, nil, echoed, notices: arguments.notices)
    }
}
