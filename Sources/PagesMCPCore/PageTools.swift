import Foundation

struct Reply: Sendable {
    var text: String
    var objects: [TouchedObject]
    var count: Int?
}

public struct PageTools: ToolHandler {
    let session: PagesSession
    let files: any FileInspector
    let timeout: Duration
    let readBudget: Duration
    let access: AccessFolders

    public init(
        connection: any PagesConnection, files: any FileInspector = LocalFileInspector(), access: AccessFolders = AccessFolders(),
        timeout: Duration = Configuration.callTimeout, eventTimeout: Duration = Configuration.eventTimeout,
        readBudget: Duration = Configuration.readBudget
    ) {
        self.session = PagesSession(connection: connection, eventTimeout: eventTimeout)
        self.files = files
        self.timeout = timeout
        self.readBudget = readBudget
        self.access = access
    }

    func requireNewFileInDownloads(_ path: String, argument: String) throws {
        guard access.isInside(path, of: access.downloads) else {
            let followed = FinderAlias.trail?.notices.isEmpty == false
            throw ToolError.folderNotPassedOn(argument: argument, path: followed ? nil : path, writing: true)
        }
    }

    func requireReadableFolder(_ path: String, argument: String) throws {
        guard access.readable.contains(where: { access.isInside(path, of: $0) }) else {
            throw ToolError.folderNotPassedOn(argument: argument, path: path, writing: false)
        }
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let trail = FinderAlias.Trail()
        let outcome = await FinderAlias.$trail.withValue(trail) {
            await ToolStandard.$noticesAddedLater.withValue({ trail.notices }) {
                await Deadline.run(within: timeout) {
                    do {
                        return Result<Reply, any Error>.success(try await run(parameters))
                    } catch {
                        return .failure(error)
                    }
                }
            }
        }
        switch outcome {
        case .success(let reply)?:
            return ToolOutput(text: ToolStandard.withNotices(trail.notices, reply.text), objects: reply.objects, count: reply.count)
        case .failure(let error)?:
            return failure(error, call: parameters, since: started, notices: trail.notices)
        case nil:
            let tool = ToolCatalog.all().first { $0.name == parameters.name }
            return failure(
                ToolError.timedOut(seconds: Int(timeout.components.seconds), changes: tool?.annotations.readOnlyHint != true),
                call: parameters, since: started, notices: trail.notices)
        }
    }

    static func carriesPassword(_ arguments: [String: Value]?) -> Bool {
        guard let password = arguments?["password"]?.stringValue else { return false }
        return !password.isEmpty
    }

    private func failure(_ error: any Error, call: ToolCall, since started: ContinuousClock.Instant, notices: [String]) -> ToolOutput {
        Diagnostics.toolFailed(call.name, error: error, since: started)
        let withheld = Self.carriesPassword(call.arguments)
        let message: String
        if let toolError = error as? ToolError {
            message = toolError.withholdingPagesText(withheld).message
        } else if let failure = error as? EventFailure {
            message = Self.message(for: failure.withholdingMessage(withheld), tool: call.name)
        } else {
            message = ToolError.unexpectedReply("an error of a kind this server does not know").message
        }
        return ToolOutput(failure: Diagnostics.kind(of: error), text: ToolStandard.withNotices(notices, message))
    }

    static func message(for failure: EventFailure, tool: String) -> String {
        switch failure.number {
        case EventFailure.permissionRefused:
            return ToolError.availabilityMessage(.automationDenied)
        case EventFailure.consentRequired:
            return ToolError.availabilityMessage(.consentNotGranted)
        case EventFailure.notRunning, EventFailure.connectionInvalid:
            return ToolError.availabilityMessage(.notRunning)
        case EventFailure.timedOut:
            let changes = ToolCatalog.all().first { $0.name == tool }?.annotations.readOnlyHint != true
            return ToolError.timedOut(seconds: Int(Configuration.eventTimeout.components.seconds), changes: changes).message
        default:
            return ToolError(failure).message
        }
    }

    typealias Handler = @Sendable (PageTools, Arguments) async throws -> Reply

    private static let handlers: [String: Handler] = [
        "pages_list_documents": { try await $0.listDocuments($1) },
        "pages_get_document": { try await $0.getDocument($1) },
        "pages_list_templates": { try await $0.listTemplates($1) },
        "pages_create_document": { try await $0.createDocument($1) },
        "pages_open_document": { try await $0.openDocument($1) },
        "pages_update_document": { try await $0.updateDocument($1) },
        "pages_save_document": { try await $0.saveDocument($1) },
        "pages_close_document": { try await $0.closeDocument($1) },
        "pages_export_document": { try await $0.exportDocument($1) },
        "pages_set_password": { try await $0.setPassword($1) },
        "pages_remove_password": { try await $0.removePassword($1) },
        "pages_print_document": { try await $0.printDocument($1) },
        "pages_list_text": { try await $0.listText($1) },
        "pages_update_text": { try await $0.updateText($1) },
        "pages_delete_text": { try await $0.deleteText($1) },
        "pages_create_page": { try await $0.createPage($1) },
        "pages_create_section": { try await $0.createSection($1) },
        "pages_list_items": { try await $0.listItems($1) },
        "pages_get_item": { try await $0.getItem($1) },
        "pages_create_item": { try await $0.createItem($1) },
        "pages_update_item": { try await $0.updateItem($1) },
        "pages_delete_item": { try await $0.deleteItem($1) },
        "pages_get_table": { try await $0.getTable($1) },
        "pages_update_table": { try await $0.updateTable($1) },
        "pages_read_range": { try await $0.readRange($1) },
        "pages_write_range": { try await $0.writeRange($1) },
        "pages_format_range": { try await $0.formatRange($1) },
        "pages_clear_range": { try await $0.clearRange($1) },
        "pages_merge_range": { try await $0.mergeRange($1, merge: true) },
        "pages_unmerge_range": { try await $0.mergeRange($1, merge: false) },
        "pages_sort_table": { try await $0.sortTable($1) },
        "pages_create_row_or_column": { try await $0.createRowOrColumn($1) },
        "pages_update_row_or_column": { try await $0.updateRowOrColumn($1) },
        "pages_delete_row_or_column": { try await $0.deleteRowOrColumn($1) },
        "pages_list_windows": { try await $0.listWindows($1) },
        "pages_update_window": { try await $0.updateWindow($1) },
    ]

    private func run(_ parameters: ToolCall) async throws -> Reply {
        guard let tool = ToolCatalog.all().first(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        let taken = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
        if let stray = (parameters.arguments ?? [:]).keys.sorted().first(where: { !taken.contains($0) }) {
            throw ToolError.unknownArgument(name: stray, tool: tool.name, taken: taken)
        }
        let arguments = Arguments(parameters.arguments, access: access)
        let required = tool.inputSchema.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        if let missing = required.first(where: { $0 != "confirm" && !arguments.has($0) }) { throw ToolError.missingArgument(missing) }
        if required.contains("confirm"), !(try arguments.bool("confirm")) {
            throw ToolError.confirmationRequired(tool: tool.name, acknowledges: ToolCatalog.acknowledgement(of: tool))
        }
        if parameters.name == "pages_status" { return await status() }
        let state = session.connection.availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }
        guard let handler = Self.handlers[parameters.name] else { throw ToolError.unknownTool(parameters.name) }
        return try await handler(self, arguments)
    }

    func status() async -> Reply {
        let state = session.connection.availability()
        var fields: [String: Value] = [
            "availability": .string(String(describing: state)), "message": .string(ToolError.availabilityMessage(state)),
            "binary": .string(Self.binaryPath),
            "limits": [
                "documentsPerPage": .int(Configuration.defaultDocumentLimit),
                "textWindowCharacters": .int(Configuration.defaultMaxCharacters),
                "longestResultCharacters": .int(ToolStandard.longestResult),
                "callDeadlineSeconds": .int(Int(timeout.components.seconds)),
            ],
        ]
        if state == .ready {
            for (key, code) in [("name", PagesTerms.name), ("version", PagesTerms.version), ("frontmost", PagesTerms.frontmost)] {
                if let value = try? await session.get(Specifier.application.property(code)) {
                    fields[key] = Format.value(value)
                }
            }
        }
        return Reply(text: Format.json(.object(fields)), objects: [], count: nil)
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? "(unknown)"
    }

    func documentTarget(_ arguments: Arguments, named: Bool = false) async throws -> DocumentHandle {
        let identifier = try arguments.requiredString("id")
        let expected = named ? try arguments.requiredString("expected_name") : nil
        return try await session.document(identifier, expecting: expected)
    }

    func containerSpecifier(_ container: Container, in document: Specifier) async throws -> Specifier {
        switch container {
        case .document:
            return document
        case .section(let number):
            return try await existing(PagesTerms.section, number, in: document, name: "section")
        case .page(let number):
            return try await existing(PagesTerms.page, number, in: document, name: "page")
        }
    }

    func existing(_ kind: Code, _ number: Int, in container: Specifier, name: String) async throws -> Specifier {
        let total = try await session.count(kind, of: container)
        guard (1...max(total, 1)).contains(number), total > 0 else {
            throw ToolError.noSuch(thing: name, number: number, existing: total)
        }
        return container.element(kind, number)
    }

    func itemSpecifier(
        _ itemClass: ItemClass, _ index: Int, in container: Specifier
    ) async throws -> Specifier {
        try await existing(itemClass.code, index, in: container, name: itemClass.rawValue)
    }

    func tableSpecifier(_ arguments: Arguments, document: Specifier) async throws -> Specifier {
        let container = try await containerSpecifier(try arguments.container(), in: document)
        return try await itemSpecifier(.table, try arguments.requiredNumber("table"), in: container)
    }

    func reply(
        _ document: DocumentHandle, _ label: Label? = nil, _ values: [String: Value] = [:], notices: [String] = [],
        count: Int? = nil
    ) -> Reply {
        var fields = values
        fields["document"] = document.value
        if let label { fields["target"] = label.value }
        return Reply(
            text: ToolStandard.withNotices(notices, Format.json(.object(fields))),
            objects: [touched(document, label)], count: count)
    }

    func touched(_ document: DocumentHandle, _ label: Label?) -> TouchedObject {
        guard let label else { return document.touched }
        return TouchedObject(
            name: "\(document.touched.name): \(label.loggedPhrase)", identifier: "\(document.identifier) \(label.kind)\(label.index.map { " \($0)" } ?? "")")
    }

    func documentReceipt(_ document: DocumentHandle) async throws -> [String: Value] {
        let values = try await session.readProperties(
            PagesTerms.documentProperties.filter { ["id", "name", "file", "modified", "passwordProtected"].contains($0.name) },
            of: document.specifier)
        var clipped = false
        return Format.properties(PagesTerms.documentProperties, values, clipped: &clipped)
    }

    func documentReply(
        _ document: DocumentHandle, extra: [String: Value] = [:], notices: [String] = []
    ) async throws -> Reply {
        let fields = try await documentReceipt(document).merging(extra) { _, new in new }
        return Reply(
            text: ToolStandard.withNotices(notices, Format.json(.object(fields))),
            objects: [document.touched], count: nil)
    }
}

struct Label: Sendable, Equatable {
    let kind: String
    let index: Int?
    var name: String?
    var text: String?

    init(_ kind: String, _ index: Int? = nil, name: String? = nil, text: String? = nil) {
        self.kind = kind
        self.index = index
        self.name = name.flatMap { $0.isEmpty ? nil : $0 }
        self.text = text.flatMap { $0.isEmpty ? nil : $0 }
    }

    var value: Value {
        var fields: [String: Value] = ["class": .string(kind)]
        if let index { fields["index"] = .int(index) }
        if let name { fields["name"] = .string(name) }
        if let text { fields["text"] = .string(text) }
        return .object(fields)
    }

    var loggedPhrase: String {
        var words = kind
        if let index { words += " \(index)" }
        if let name { words += " \"\(name)\"" }
        return words
    }
}
