import Foundation
import Testing

@Suite("Package")
struct PackageTests {

    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }

    @Test("The sandbox holds Downloads, the folders Pages may open from, and nothing else of the user's")
    func entitlements() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/entitlements.plist"))
        let held = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(held.keys) == [
            "com.apple.security.app-sandbox", "com.apple.security.automation.apple-events",
            "com.apple.security.temporary-exception.apple-events",
            "com.apple.security.temporary-exception.files.home-relative-path.read-write",
            "com.apple.security.temporary-exception.files.home-relative-path.read-only",
            "com.apple.security.files.downloads.read-write",
        ])
        #expect(held["com.apple.security.temporary-exception.files.home-relative-path.read-only"] as? [String] == ["/Desktop/", "/Documents/", "/Code/"])
        #expect(held["com.apple.security.files.downloads.read-write"] as? Bool == true)
        #expect(held["com.apple.security.temporary-exception.apple-events"] as? [String] == ["com.apple.Pages"])
        #expect(held["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String] == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("The usage descriptions are those for Apple events and for the three folders")
    func usageDescriptions() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let held = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(held.keys.filter { $0.hasSuffix("UsageDescription") }) == ["NSAppleEventsUsageDescription", "NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription", "NSDownloadsFolderUsageDescription"])
    }

    @Test("No source but the file inspector and the log writes a file or an attribute")
    func noFileWrites() throws {
        let sources = root.appendingPathComponent("Sources")
        let banned = ["setxattr", "FileHandle(forWriting", "FileManager.default.createFile", "write(to:", "FileManager.default.removeItem"]
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" && !["CallLog.swift", "FileInspector.swift"].contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in banned { #expect(!text.contains(name), "\(file.lastPathComponent) uses \(name)") }
        }
    }
}
