import Foundation
import Testing

@testable import PagesMCPCore

@Suite("A Finder alias given as a path")
struct AliasPathTests {
    private let home: String

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)").path
        for folder in ["Second", "Chosen", "Elsewhere"] {
            try FileManager.default.createDirectory(atPath: "\(home)/\(folder)", withIntermediateDirectories: true)
        }
    }

    private var folders: ChosenFolders {
        ChosenFolders(paths: ["Chosen", "Second"].map { ChosenFolders.resolved("\(home)/\($0)") }, canWrite: true)
    }

    private func alias(_ name: String, of original: String) throws {
        let data = try URL(fileURLWithPath: "\(home)/\(original)").bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: URL(fileURLWithPath: "\(home)/\(name)"))
    }

    private func open(_ path: String, on connection: FakePagesConnection) async -> ToolOutput {
        let tools = PageTools(connection: connection, folders: folders)
        return await tools.handle(ToolCall(name: "pages_open_document", arguments: ["path": .string(path)]))
    }

    @Test("Pages is handed the original, and the result says so")
    func followsToTheOriginal() async throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data("invented".utf8).write(to: URL(fileURLWithPath: "\(home)/Second/Report.pages"))
        try alias("Chosen/Report alias", of: "Second/Report.pages")
        let connection = FakePagesConnection()
        let output = await open("\(home)/Chosen/Report alias", on: connection)
        #expect(output.text.contains("is a Finder alias of"), "\(output.text)")
        let opened = connection.events.compactMap { event -> String? in
            if case .file(let path)? = event.directObject { path } else { nil }
        }
        #expect(opened.count == 1 && opened.allSatisfy { $0.hasSuffix("/Second/Report.pages") }, "\(opened)")
    }

    @Test("An original outside the folders Pages may open from is refused without its path")
    func refusesAnOriginalOutside() async throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data("invented".utf8).write(to: URL(fileURLWithPath: "\(home)/Elsewhere/Hidden.pages"))
        try alias("Chosen/Report alias", of: "Elsewhere/Hidden.pages")
        let connection = FakePagesConnection()
        let output = await open("\(home)/Chosen/Report alias", on: connection)
        #expect(output.isError && output.text.contains("this server cannot read"), "\(output.text)")
        #expect(!output.text.contains("Elsewhere") && !output.text.contains("Hidden"))
        #expect(connection.events.isEmpty)
    }

    @Test("A new file in a folder alias that leads out of the chosen folders is refused without the original's path")
    func refusesANewFileOutside() async throws {
        defer { try? FileManager.default.removeItem(atPath: home) }
        try FileManager.default.createDirectory(atPath: "\(home)/Elsewhere/Reports", withIntermediateDirectories: true)
        try alias("Chosen/Reports alias", of: "Elsewhere/Reports")
        let connection = FakePagesConnection()
        let tools = PageTools(connection: connection, folders: folders)
        let output = await tools.handle(
            ToolCall(
                name: "pages_export_document",
                arguments: ["id": "D1", "to": .string("\(home)/Chosen/Reports alias/out.pdf"), "as": "pdf"]))
        #expect(output.isError && output.text.contains("this server cannot read"), "\(output.text)")
        #expect(!output.text.contains("Elsewhere"))
        #expect(connection.events.isEmpty)
    }
}
