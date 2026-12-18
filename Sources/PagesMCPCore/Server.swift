import Foundation

public enum PagesMCPServer {

    public static let name = "apple-pages-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Access to the macOS Pages app through Apple events, the only interface Pages offers a \
        program. Pages must be running; this server never launches it. The app may show as \
        "Pages Creator Studio" in permission dialogs: the same app.

        Start with pages_list_documents (open documents) or pages_open_document (a file that is \
        not open). The tools that act on a document take its id and say in their result which \
        document, by name, they acted on. A tool that closes, saves, prints, deletes or clears, \
        that overwrites, merges, sorts or discards content, or that sets or removes a password \
        also takes expected_name, the document's name, and does nothing when the name differs.

        Elements are numbered from 1. Listings come a page at a time and text a window at a \
        time; the first lines of a result say what it left out and the exact arguments for the \
        rest. Each tool's own description states what it needs, returns and refuses.

        What may be used at any moment is decided by the permission switches in the client, \
        not by this code.
        """

    public static func run(connection: (any PagesConnection)? = nil) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(
                tools: PageTools(connection: connection ?? SystemPagesConnection()), log: CallLog(server: name).append))
    }

    public static func handler(tools: PageTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
