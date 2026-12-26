import Foundation
import Testing

@testable import PagesMCPCore

@Suite("A Finder alias given as a path")
struct AliasPathTests {
    private let home: String

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)").path
        for folder in ["Documents", "Downloads", "Elsewhere"] {
            try FileManager.default.createDirectory(atPath: "\(home)/\(folder)", withIntermediateDirectories: true)
        }
    }

    private func alias(_ name: String, of original: String) throws {
        let data = try URL(fileURLWithPath: "\(home)/\(original)").bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: URL(fileURLWithPath: "\(home)/\(name)"))
    }

    private func open(_ path: String, on connection: FakePagesConnection) async -> ToolOutput {
        let tools = PageTools(connection: connection, access: AccessFolders(home: home))
        return await tools.handle(ToolCall(name: "pages_open_document", arguments: ["path": .string(path)]))
    }

    @Test("Pages is handed the original, and the result says so")
    func followsToTheOriginal() async throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data("invented".utf8).write(to: URL(fileURLWithPath: "\(home)/Documents/Report.pages"))
        try alias("Downloads/Report alias", of: "Documents/Report.pages")
        let connection = FakePagesConnection()
        let output = await open("\(home)/Downloads/Report alias", on: connection)
        #expect(output.text.contains("is a Finder alias of"), "\(output.text)")
        let opened = connection.events.compactMap { event -> String? in
            if case .file(let path)? = event.directObject { path } else { nil }
        }
        #expect(opened.count == 1 && opened.allSatisfy { $0.hasSuffix("/Documents/Report.pages") }, "\(opened)")
    }

    @Test("An original outside the folders Pages may open from is refused without its path")
    func refusesAnOriginalOutside() async throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data("invented".utf8).write(to: URL(fileURLWithPath: "\(home)/Elsewhere/Hidden.pages"))
        try alias("Downloads/Report alias", of: "Elsewhere/Hidden.pages")
        let connection = FakePagesConnection()
        let output = await open("\(home)/Downloads/Report alias", on: connection)
        #expect(output.isError && output.text.contains("this server cannot read"), "\(output.text)")
        #expect(!output.text.contains("Elsewhere") && !output.text.contains("Hidden"))
        #expect(connection.events.isEmpty)
    }

    @Test("A new file in a folder alias that leads out of Downloads is refused as any other one there")
    func refusesANewFileOutsideDownloads() async throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try FileManager.default.createDirectory(atPath: "\(home)/Documents/Reports", withIntermediateDirectories: true)
        try alias("Downloads/Reports alias", of: "Documents/Reports")
        let connection = FakePagesConnection()
        let tools = PageTools(connection: connection, access: AccessFolders(home: home))
        let output = await tools.handle(
            ToolCall(
                name: "pages_export_document",
                arguments: ["id": "D1", "to": .string("\(home)/Downloads/Reports alias/out.pdf"), "as": "pdf"]))
        #expect(output.failure == "ToolError.folderNotPassedOn", "\(output.text)")
        let refusal = output.text.components(separatedBy: "\n\n").last ?? ""
        #expect(refusal.contains("must be a new file in ~/Downloads") && !refusal.contains("Documents"), "\(refusal)")
        #expect(connection.events.isEmpty)
    }
}
