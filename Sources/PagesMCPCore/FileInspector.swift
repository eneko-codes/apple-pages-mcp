import Foundation

/// What is on disk at a path, enough to tell whether a write changed it: Pages can report
/// that it saved or exported while writing nothing, so the tools compare this before and
/// after the write rather than trust the report.
public struct FileState: Sendable, Equatable {
    public let modified: Date?
    public let size: Int?
    /// Atomic saves replace the file, which a new inode shows even when the date and size
    /// come out the same.
    public let inode: Int?

    public init(modified: Date?, size: Int?, inode: Int?) {
        self.modified = modified
        self.size = size
        self.inode = inode
    }
}

/// The seam between the tools and the file system, so a test can play a write that never
/// landed without touching a real file.
public protocol FileInspector: Sendable {
    /// `nil` when nothing is at `path`. Throws when something is there but cannot be read,
    /// since "not there" would let an overwrite through without confirm.
    func state(atPath path: String) throws -> FileState?
}

public struct LocalFileInspector: FileInspector {
    public init() {}

    public func state(atPath path: String) throws -> FileState? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        return FileState(
            modified: attributes[.modificationDate] as? Date,
            size: (attributes[.size] as? NSNumber)?.intValue,
            inode: (attributes[.systemFileNumber] as? NSNumber)?.intValue)
    }
}
