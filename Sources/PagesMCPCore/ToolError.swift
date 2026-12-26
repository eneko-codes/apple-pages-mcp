import Foundation

public enum ToolError: Error, Equatable {
    case notAvailable(PagesAvailability)
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case notFound(identifier: String)
    case nameMismatch(expected: String, present: String, identifier: String)
    case unreadablePath(path: String, code: Int32)
    case folderNotPassedOn(argument: String, path: String?, writing: Bool)
    case pagesCouldNotWrite(number: Int, path: String)
    case noSuch(thing: String, number: Int, existing: Int)
    case confirmationRequired(tool: String, acknowledges: String)
    case alreadyExists(path: String)
    case notWritten(path: String, reason: String)
    case openUnanswered(seconds: Int)
    case unknownTool(String)
    case unknownArgument(name: String, tool: String, taken: [String])
    case timedOut(seconds: Int, changes: Bool)
    case pagesFailure(number: Int, message: String?)
    case unexpectedReply(String)
    case nothingMade
    case aliasNotFollowed(FinderAlias.Problem)

    public static let pagesTextWidth = 500

    func withholdingPagesText(_ withheld: Bool) -> ToolError {
        guard withheld, case .pagesFailure(let number, _) = self else { return self }
        return .pagesFailure(number: number, message: nil)
    }

    public init(_ failure: EventFailure) {
        self = .pagesFailure(number: failure.number, message: failure.message)
    }

    public var message: String {
        switch self {
        case .notAvailable(let state):
            return Self.availabilityMessage(state)

        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .notFound(let identifier):
            return """
                No open document has the id '\(ToolStandard.echo(identifier))'. Pages only \
                knows the documents open right now, and a document's id can change while it \
                stays open, right after a save for one. Call pages_list_documents again, or \
                pages_open_document for a file that is not open.
                """

        case .nameMismatch(let expected, let present, let identifier):
            return """
                The document with the id '\(ToolStandard.echo(identifier))' is named '\(ToolStandard.echo(present))', \
                not '\(ToolStandard.echo(expected))'. Nothing was changed.
                """

        case .unreadablePath(let path, let code):
            return """
                macOS did not let this server look at '\(ToolStandard.echo(path))' (error \(code)), so whether a file \
                is there was not verified. Nothing was changed.
                """

        case .folderNotPassedOn(let argument, let path, let writing):
            let got = path.map { "Got '\(ToolStandard.echo($0))'. " } ?? ""
            return writing
                ? """
                '\(argument)' must be a new file in ~/Downloads, such as "~/Downloads/Report.pdf": Pages can write only where this \
                server can pass its access on, and macOS lets it pass on ~/Downloads only. \(got)\
                Nothing was sent to Pages.
                """
                : """
                '\(argument)' must be in ~/Desktop, ~/Documents, ~/Downloads or ~/Code: Pages can read only where this server \
                can pass its access on. \(got)Nothing was sent to Pages.
                """

        case .pagesCouldNotWrite(let number, let path):
            return """
                Pages could not write '\(ToolStandard.echo(path))' (error \(number)) and no file was made. Pages may now be showing \
                an alert, such as "The document could not be autosaved", that someone has to dismiss with OK before it \
                answers again. Then choose a new file name in ~/Downloads where nothing exists, and try again.
                """

        case .noSuch(let thing, let number, let existing):
            return existing == 0
                ? "There is no \(thing) \(number): the container holds none."
                : "There is no \(thing) \(number): the container holds \(existing), numbered from 1."

        case .confirmationRequired(let tool, let acknowledges):
            return "\(tool) requires confirm=true, which acknowledges that \(acknowledges). Nothing was changed."

        case .alreadyExists(let path):
            return """
                '\(ToolStandard.echo(path))' already exists, and this server never overwrites \
                a file. Choose a path where nothing is.
                """

        case .notWritten(let path, let reason):
            return """
                Pages reported no error, but '\(ToolStandard.echo(path))' was not written: \
                \(reason). Pages can report a save or an export done while writing nothing.
                """

        case .openUnanswered(let seconds):
            return """
                Pages did not finish opening the file within \(seconds) seconds. If the file \
                is password protected, Pages shows its own prompt and waits for someone at the \
                keyboard; this server cannot answer it. The file may still open once it is \
                answered: call pages_list_documents before opening it again.
                """

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .unknownArgument(let name, let tool, let taken):
            let list = taken.isEmpty ? "It takes no arguments." : "It takes: \(taken.joined(separator: ", "))."
            return "'\(ToolStandard.echo(name))' is not an argument of \(tool). \(list)"

        case .timedOut(let seconds, let changes):
            let cause = "The call did not finish within \(seconds) seconds and was abandoned. Pages may be busy or showing a dialog that waits for someone at the keyboard."
            return changes
                ? cause + " An Apple event already sent cannot be recalled, so the change may still take effect: read the document again before repeating it."
                : cause + " A read changes nothing; ask for less with a smaller limit or a narrower range."

        case .pagesFailure(let number, let text):
            let detail = text.map { ": " + String($0.prefix(Self.pagesTextWidth)) } ?? ""
            return "Pages did not carry out an Apple event (error \(number))\(detail)"

        case .unexpectedReply(let detail):
            return "Pages answered with something this server did not expect: \(detail)."

        case .aliasNotFollowed(let problem):
            return problem.localizedDescription

        case .nothingMade:
            return "Pages reported no error, but nothing was made: there are as many as before. This kind of document may not take it, such as a section in a page layout document, or Pages could not use the file or properties given."
        }
    }

    static func availabilityMessage(_ state: PagesAvailability) -> String {
        switch state {
        case .ready:
            return "Pages is running and automation is permitted."
        case .notInstalled:
            return "Pages was not found on this Mac. This server drives the Pages app through Apple events."
        case .notRunning:
            return "Pages is not running. This server never launches it. Another server may open it (apple-workspace-mcp: workspace_open_application with com.apple.Pages), or the person opens Pages; then try again."
        case .consentNotGranted:
            return """
                Automation permission for Pages has not been granted yet. macOS asks the first \
                time this server sends an Apple event: approve "apple-pages-mcp wants to \
                control Pages" (the app may show as "Pages Creator Studio").
                """
        case .automationDenied:
            return """
                Automation permission for Pages is denied. Grant it in System Settings → \
                Privacy & Security → Automation → apple-pages-mcp → enable Pages, then restart \
                Claude Desktop.
                """
        }
    }
}
