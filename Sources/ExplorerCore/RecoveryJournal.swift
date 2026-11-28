import Foundation
import Darwin

/// Write-ahead records and private safety copies for process-termination recovery.
public enum RecoveryJournal {
    public static var applicationDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacExplorer/Recovery", isDirectory: true)
    }

    public struct Entry: Codable, Sendable {
        public let id: UUID
        public let operation: String
        public let sources: [URL]
        public let destination: URL?
        public let created: Date
        public var phase: String
        public var savedItems: [String]
    }

    /// Inspection is read-only. Even malformed or partial records are left in place.
    public static func entries(in root: URL) throws -> [Entry] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .map { folder -> Entry in
                do {
                    let manifest = folder.appendingPathComponent("operation.json")
                    guard fm.fileExists(atPath: manifest.path) else {
                        throw FileOperationError("A recovery record is missing. Review the recovery storage.")
                    }
                    let entry: Entry
                    do { entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: manifest)) }
                    catch let error as DecodingError {
                        throw FileOperationError(.init("A recovery record could not be read. Saved files were kept.",
                                                      causes: [.capture(error)]))
                    }
                    guard entry.id.uuidString == folder.lastPathComponent else {
                        throw FileOperationError("A recovery record has an unexpected identity.")
                    }
                    return entry
                } catch {
                    throw FileOperationError(.init("Recovery files need review.", causes: [.capture(error)],
                                                  locations: [.init("Recovery files", folder.path)]))
                }
            }
            .sorted { $0.created < $1.created }
    }
    /// Export safety copies into a newly created folder. Original locations are never modified.
    public static func export(from root: URL, to parent: URL) throws -> URL {
        let fm = FileManager.default
        let export = parent.appendingPathComponent("MacExplorer Recovered-\(UUID().uuidString)", isDirectory: true)
        do {
            let records = try entries(in: root)
            guard !records.isEmpty else { throw FileOperationError("There are no recovery records.") }
            let resolvedParent = parent.resolvingSymlinksInPath().standardizedFileURL
            let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
            guard resolvedParent.path != resolvedRoot.path,
                  !resolvedParent.path.hasPrefix(resolvedRoot.path + "/") else {
                throw FileOperationError("Choose a folder outside the recovery storage.")
            }
            // Validate all manifests and payloads before creating any output.
            for entry in records {
                guard !entry.savedItems.isEmpty else {
                    throw FileOperationError("No completed safety copies are recorded. Review the recovery storage and original locations.")
                }
                let source = root.appendingPathComponent(entry.id.uuidString)
                for name in entry.savedItems {
                    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
                        throw FileOperationError("A recovery record contains an invalid item name.")
                    }
                    // attributesOfItem handles broken symbolic links without following them.
                    do { _ = try fm.attributesOfItem(atPath: source.appendingPathComponent(name).path) }
                    catch { throw FileOperationError(.init("A saved item is missing or cannot be read.", causes: [.capture(error)],
                        locations: [.init("Saved item", source.appendingPathComponent(name).path)])) }
                }
            }
            try fm.createDirectory(at: export, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            for entry in records {
                let source = root.appendingPathComponent(entry.id.uuidString)
                let destination = export.appendingPathComponent(entry.id.uuidString)
                try fm.createDirectory(at: destination, withIntermediateDirectories: false)
                try fm.copyItem(at: source.appendingPathComponent("operation.json"), to: destination.appendingPathComponent("operation.json"))
                for name in entry.savedItems {
                    try fm.copyItem(at: source.appendingPathComponent(name), to: destination.appendingPathComponent(name))
                }
            }
        } catch {
            throw FileOperationError(.init("Recovery files could not be exported. Saved files were kept.",
                causes: [.capture(error)], locations: [.init("Recovery files", root.path), .init("Export destination", export.path)]))
        }
        return export
    }

}

/// Owned by one engine operation. Incomplete records are never automatically removed.
final class RecoveryTransaction {
    let directory: URL
    private var entry: RecoveryJournal.Entry
    private let checkpoint: @Sendable (String) throws -> Void
    private let fm = FileManager()
    private let copyItem: @Sendable (URL, URL) throws -> Void

    init(root: URL, operation: String, sources: [URL], destination: URL?,
         checkpoint: @escaping @Sendable (String) throws -> Void,
         copyItem: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager().copyItem(at: $0, to: $1) }) throws {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        // Do not let a recursive safety copy include its own recovery directory.
        for source in sources + (destination.map { [$0] } ?? []) {
            let path = source.resolvingSymlinksInPath().path
            guard root.path != path, !root.path.hasPrefix(path + "/") else {
                throw FileOperationError("Choose a recovery directory outside the selected items.")
            }
        }
        let id = UUID()
        directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        entry = RecoveryJournal.Entry(id: id, operation: operation, sources: sources,
                                      destination: destination, created: Date(), phase: "prepared", savedItems: [])
        self.checkpoint = checkpoint
        self.copyItem = copyItem
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try save()
        try checkpoint(entry.phase)
    }

    func preserve(_ source: URL, name: String) throws -> URL {
        let backup = directory.appendingPathComponent(name)
        try copyItem(source, backup)
        // The manifest marks a safety copy ready only after copying returned successfully.
        entry.savedItems.append(name)
        try advance("saved-" + name)
        return backup
    }

    func advance(_ phase: String) throws {
        entry.phase = phase
        try save()
        try checkpoint(phase)
    }

    func complete() throws {
        try advance("completed")
        try? fm.removeItem(at: directory)
    }

    private func save() throws {
        let data = try JSONEncoder().encode(entry)
        let manifest = directory.appendingPathComponent("operation.json")
        try data.write(to: manifest, options: .atomic)
        let file = try FileHandle(forWritingTo: manifest)
        defer { try? file.close() }
        try file.synchronize()
        let fd = Darwin.open(directory.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { Darwin.close(fd) }
        guard fsync(fd) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}
