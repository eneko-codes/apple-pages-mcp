import Foundation

public enum PagesMCPServer {

    public static let name = "apple-pages-mcp"
    public static let version = "3.1.0"

    public static func run(connection: (any PagesConnection)? = nil) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(
                tools: PageTools(connection: connection ?? SystemPagesConnection()), log: CallLog(server: name).append))
    }

    public static func handler(tools: PageTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: FolderChoosing(tools, server: name), log: log)
    }
}
