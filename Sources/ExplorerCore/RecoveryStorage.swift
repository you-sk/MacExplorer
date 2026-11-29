import Foundation
import Darwin
import CryptoKit

/// Read-only inventory and explicitly verified, reversible retirement of one record.
public enum RecoveryStorage {
    public struct Record: Sendable {
        public let directory: URL
        public let entry: RecoveryJournal.Entry?
        public let bytes: Int64?
        public let issue: OperationFailure?
        public var isAuxiliary: Bool { directory.lastPathComponent == ".DS_Store" && entry == nil && issue == nil }
        public var canExport: Bool { entry != nil && issue == nil }
    }
    public struct ExportReceipt: Sendable {
        public let recordDirectory: URL
        public let exportDirectory: URL
        public let entry: RecoveryJournal.Entry
        public var record: Record { Record(directory: recordDirectory, entry: entry, bytes: try? original.bytes, issue: nil) }
        fileprivate let root: URL
        fileprivate let original: Tree
        fileprivate let exported: Tree
    }
    fileprivate struct Node: Equatable, Sendable {
        let mode: UInt16, device: Int32, inode: UInt64, size: Int64
        let modified: Int, modifiedNS: Int, changed: Int, changedNS: Int
        var digest: Data? = nil
        var link: String? = nil
        var kind: UInt16 { mode & UInt16(S_IFMT) }
        func sameContent(_ other: Self) -> Bool {
            kind == other.kind && (mode & 0o7777) == (other.mode & 0o7777)
                && (kind == S_IFDIR || size == other.size) && digest == other.digest && link == other.link
        }
    }
    fileprivate struct Tree: Equatable, Sendable {
        private let nodes: [String: Node]
        fileprivate init(_ nodes: [String: Node]) { self.nodes = nodes }
        var bytes: Int64 {
            get throws {
                try nodes.values.filter { $0.kind != S_IFDIR }.reduce(0) { sum, item in
                    let (value, overflow) = sum.addingReportingOverflow(item.size)
                    guard !overflow, value >= 0 else { throw FileOperationError("Recovery usage could not be measured.") }
                    return value
                }
            }
        }
        func sameContents(_ other: Self) -> Bool {
            nodes.count == other.nodes.count && nodes.allSatisfy { key, value in other.nodes[key].map(value.sameContent) == true }
        }
    }
    private static func node(_ url: URL, hash: Bool) throws -> Node {
        var info = stat()
        guard url.withUnsafeFileSystemRepresentation({ lstat($0!, &info) }) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: url.path])
        }
        var result = Node(mode: info.st_mode, device: info.st_dev, inode: info.st_ino,
            size: info.st_size, modified: info.st_mtimespec.tv_sec, modifiedNS: info.st_mtimespec.tv_nsec,
            changed: info.st_ctimespec.tv_sec, changedNS: info.st_ctimespec.tv_nsec)
        if result.kind == S_IFLNK { result.link = try FileManager().destinationOfSymbolicLink(atPath: url.path) }
        if hash && result.kind == S_IFREG {
            let fd = url.withUnsafeFileSystemRepresentation { open($0!, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var opened = stat()
            guard fstat(fd, &opened) == 0, opened.st_ino == info.st_ino, opened.st_dev == info.st_dev,
                  opened.st_mode & S_IFMT == S_IFREG else { throw changed(url) }
            var digest = SHA256()
            while true {
                let read = try autoreleasepool {
                    guard let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty else { return false }
                    digest.update(data: data)
                    return true
                }
                if !read { break }
            }
            var finished = stat()
            guard fstat(fd, &finished) == 0, opened.st_ctimespec.tv_sec == finished.st_ctimespec.tv_sec,
                  opened.st_ctimespec.tv_nsec == finished.st_ctimespec.tv_nsec,
                  try node(url, hash: false) == result else { throw changed(url) }
            result.digest = Data(digest.finalize())
        }
        guard [UInt16(S_IFREG), UInt16(S_IFDIR), UInt16(S_IFLNK)].contains(result.kind) else {
            throw FileOperationError("A recovery record contains an unsupported item. Saved files were kept.")
        }
        return result
    }
    private static func tree(_ url: URL, hash: Bool) throws -> Tree {
        var nodes: [String: Node] = [:]
        let device = try node(url, hash: false).device
        func visit(_ current: URL, path: String, depth: Int) throws {
            try autoreleasepool {
                guard nodes.count < 100_000, depth <= 128 else { throw FileOperationError("The recovery record is too large to inspect safely.") }
                let value = try node(current, hash: hash)
                guard value.device == device else { throw FileOperationError("A recovery record crosses a volume boundary. Saved files were kept.") }
                nodes[path] = value
                if value.kind == S_IFDIR {
                    for child in try FileManager().contentsOfDirectory(at: current, includingPropertiesForKeys: nil) {
                        try visit(child, path: path + "/" + child.lastPathComponent, depth: depth + 1)
                    }
                    guard try node(current, hash: false) == value else { throw changed(current) }
                }
            }
        }
        try visit(url, path: "", depth: 0)
        return Tree(nodes)
    }
    private static func changed(_ url: URL) -> FileOperationError {
        FileOperationError(.init("Recovery data changed. Refresh and export again before organizing.", locations: [.init("Recovery files", url.path)]))
    }
    private static func checkedRoot(_ root: URL) throws -> URL {
        guard try node(root, hash: false).kind == S_IFDIR else { throw changed(root) }
        return root.standardizedFileURL
    }
    private static func validate(_ directory: URL) throws -> RecoveryJournal.Entry {
        guard try node(directory, hash: false).kind == S_IFDIR else { throw changed(directory) }
        let manifest = directory.appendingPathComponent("operation.json")
        let stamp = try node(manifest, hash: false)
        guard stamp.kind == S_IFREG, stamp.size <= 1024 * 1024 else { throw changed(manifest) }
        let entry = try RecoveryJournal.readEntry(in: directory)
        guard !entry.savedItems.isEmpty else {
            throw FileOperationError("No completed safety copies are recorded. Review the recovery storage and original locations.")
        }
        let phases: Set<String> = ["protected", "staged", "destination-trashed", "source-trashed", "rename-staged", "committed", "undo-committed", "completed"]
        guard phases.contains(entry.phase) || entry.phase.hasPrefix("saved-") else {
            throw FileOperationError("The recovery record has an unknown state. Saved files were kept.")
        }
        guard Set(entry.savedItems).count == entry.savedItems.count else { throw changed(directory) }
        for name in entry.savedItems {
            guard !name.isEmpty, name != ".", name != "..", name != "operation.json", !name.contains("/"), !name.contains("\0") else {
                throw FileOperationError("A recovery record contains an invalid item name.")
            }
            let saved = directory.appendingPathComponent(name)
            do { _ = try node(saved, hash: false) }
            catch { throw FileOperationError(.init("A saved item is missing or cannot be read.", causes: [.capture(error)], locations: [.init("Saved item", saved.path)])) }
        }
        return entry
    }
    public static func records(in root: URL) throws -> [Record] {
        // A never-created directory is not an error; permission failures are.
        do { _ = try node(root, hash: false) }
        catch {
            let failure = error as NSError
            guard failure.domain == NSPOSIXErrorDomain, failure.code == Int(ENOENT) else { throw error }
            var parent = root.deletingLastPathComponent()
            while true {
                do {
                    _ = try checkedRoot(parent)
                    _ = try FileManager().contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
                    return []
                } catch {
                    let failure = error as NSError
                    guard failure.domain == NSPOSIXErrorDomain, failure.code == Int(ENOENT), parent.path != "/" else { throw error }
                    parent = parent.deletingLastPathComponent()
                }
            }
        }
        let root = try checkedRoot(root)
        return try FileManager().contentsOfDirectory(at: root, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }.map { directory in
            var bytes: Int64?, entry: RecoveryJournal.Entry?, issue: OperationFailure?
            do { bytes = try tree(directory, hash: false).bytes } catch { issue = .capture(error) }
            // Finder metadata contributes usage but is not a failed journal record.
            if directory.lastPathComponent == ".DS_Store", (try? node(directory, hash: false).kind) == S_IFREG {
                return Record(directory: directory, entry: nil, bytes: bytes, issue: issue)
            }
            do { entry = try validate(directory) } catch {
                // Keep whatever readable metadata is available for review, without enabling export.
                if (try? node(directory, hash: false).kind) == S_IFDIR,
                   let manifest = try? node(directory.appendingPathComponent("operation.json"), hash: false),
                   manifest.kind == S_IFREG, manifest.size <= 1024 * 1024 { entry = try? RecoveryJournal.readEntry(in: directory) }
                issue = .capture(error)
            }
            return Record(directory: directory, entry: entry, bytes: bytes, issue: issue)
        }
    }
    public static func export(record directory: URL, in root: URL, to parent: URL) throws -> ExportReceipt {
        try export(record: directory, in: root, to: parent, copy: { try FileManager().copyItem(at: $0, to: $1) })
    }
    static func export(record directory: URL, in root: URL, to parent: URL,
                       copy: (URL, URL) throws -> Void) throws -> ExportReceipt {
        let root = try checkedRoot(root)
        guard directory.standardizedFileURL.deletingLastPathComponent() == root else { throw changed(directory) }
        _ = try validate(directory)
        let resolvedParent = parent.resolvingSymlinksInPath().standardizedFileURL
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedParent != resolvedRoot, !resolvedParent.path.hasPrefix(resolvedRoot.path + "/") else {
            throw FileOperationError("Choose a folder outside the recovery storage.")
        }
        let before = try tree(directory, hash: true)
        let output = parent.appendingPathComponent("MacExplorer Recovered-\(UUID())")
        do {
            try FileManager().createDirectory(at: output, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let saved = output.appendingPathComponent(directory.lastPathComponent)
            // Include manifest, completed copies and any unrecorded partial data.
            try copy(directory, saved)
            let exported = try tree(saved, hash: true)
            let entry = try validate(saved)
            guard before == (try tree(directory, hash: true)), before.sameContents(exported),
                  exported == (try tree(saved, hash: true)) else { throw changed(directory) }
            return ExportReceipt(recordDirectory: directory, exportDirectory: output, entry: entry, root: root, original: before, exported: exported)
        } catch {
            throw FileOperationError(.init("Recovery files could not be exported. Saved files were kept.", causes: [.capture(error)],
                locations: [.init("Recovery files", directory.path), .init("Export destination", output.path)]))
        }
    }
    public static func moveToTrash(_ receipt: ExportReceipt,
                                   trash: @Sendable (URL) throws -> URL = FileOperationEngine.systemTrash) throws -> URL {
        let locations: [OperationFailure.Location] = [.init("Recovery files", receipt.recordDirectory.path), .init("Export destination", receipt.exportDirectory.path)]
        do {
            _ = try checkedRoot(receipt.root)
            let exported = receipt.exportDirectory.appendingPathComponent(receipt.recordDirectory.lastPathComponent)
            guard receipt.original == (try tree(receipt.recordDirectory, hash: true)),
                  receipt.exported == (try tree(exported, hash: true)) else { throw changed(receipt.recordDirectory) }
        } catch {
            throw FileOperationError(.init("Recovery record was not organized. Review the saved locations.", causes: [.capture(error)], locations: locations))
        }
        let parked: URL
        do { parked = try trash(receipt.recordDirectory) }
        catch { throw FileOperationError(.init("Recovery record could not be moved to Trash. Review the saved locations.", causes: [.capture(error)], locations: locations)) }
        do {
            guard parked.standardizedFileURL != receipt.recordDirectory.standardizedFileURL,
                  !FileManager().fileExists(atPath: receipt.recordDirectory.path),
                  receipt.original.sameContents(try tree(parked, hash: true)) else { throw changed(parked) }
        } catch {
            throw FileOperationError(.init("Recovery organization needs review. Exported files were kept.", causes: [.capture(error)],
                locations: [.init("Recovery files", receipt.recordDirectory.path), .init("Trash location", parked.path), .init("Export destination", receipt.exportDirectory.path)]))
        }
        return parked
    }
}
