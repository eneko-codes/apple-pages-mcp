import Foundation

public struct FileState: Sendable, Equatable {
    public let modified: Date?
    public let size: Int?
    public let inode: Int?
    public let device: Int?

    public init(modified: Date?, size: Int?, inode: Int?, device: Int? = nil) {
        self.modified = modified
        self.size = size
        self.inode = inode
        self.device = device
    }
}

public protocol FileInspector: Sendable {
    func state(atPath path: String) throws -> FileState?
    func hasDraftMark(atPath path: String) -> Bool?
    func clearDraftMark(atPath path: String) -> Bool
}

public struct AccessFolders: Sendable {
    public let home: String

    public init(home: String = UserHome.path) { self.home = home }

    public var downloads: String { home + "/Downloads" }
    public var readable: [String] { ["/Desktop", "/Documents", "/Downloads", "/Code"].map { home + $0 } }

    static func standard(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }

    func isInside(_ path: String, of folder: String) -> Bool { Self.standard(path).hasPrefix(folder + "/") }

    func holds(_ path: String, in folder: String) -> Bool { Self.standard(path) == Self.standard(folder) || isInside(path, of: folder) }
}

extension FileInspector {
    func exists(atPath path: String) throws -> Bool {
        try state(atPath: path) != nil
    }
}

public struct LocalFileInspector: FileInspector {
    public static let draftMarkPrefix = "com.apple.document.draft"

    public init() {}

    public func state(atPath path: String) throws -> FileState? {
        var found = stat()
        if stat(path, &found) != 0 {
            let reason = errno
            guard reason == ENOENT || reason == ENOTDIR else { throw ToolError.unreadablePath(path: path, code: reason) }
            guard lstat(path, &found) == 0 else {
                guard errno == ENOENT || errno == ENOTDIR else { throw ToolError.unreadablePath(path: path, code: errno) }
                return nil
            }
        }
        return FileState(
            modified: Date(timeIntervalSince1970: Double(found.st_mtimespec.tv_sec) + Double(found.st_mtimespec.tv_nsec) / 1e9),
            size: Int(found.st_size), inode: Int(found.st_ino), device: Int(found.st_dev))
    }

    public func clearDraftMark(atPath path: String) -> Bool {
        let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return length == 0 }
        var names = [UInt8](repeating: 0, count: length)
        let read = names.withUnsafeMutableBytes { listxattr(path, $0.bindMemory(to: CChar.self).baseAddress, length, XATTR_NOFOLLOW) }
        guard read >= 0 else { return false }
        return names.prefix(read).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
            .filter { $0.hasPrefix(Self.draftMarkPrefix) }.allSatisfy { removexattr(path, $0, XATTR_NOFOLLOW) == 0 }
    }

    public func hasDraftMark(atPath path: String) -> Bool? {
        let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard length >= 0 else { return nil }
        guard length > 0 else { return false }
        var names = [UInt8](repeating: 0, count: length)
        let read = names.withUnsafeMutableBytes { listxattr(path, $0.bindMemory(to: CChar.self).baseAddress, length, XATTR_NOFOLLOW) }
        guard read >= 0 else { return nil }
        return names.prefix(read).split(separator: 0).contains { String(decoding: $0, as: UTF8.self).hasPrefix(Self.draftMarkPrefix) }
    }
}
