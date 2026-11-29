import Foundation
import Darwin
import CryptoKit

public enum FileOperation: Sendable {
    case copy([URL], to: URL)
    case move([URL], to: URL)
    case rename(URL, to: String)
    case newFolder(in: URL, name: String)
    case trash([URL])
    case color([URL], FinderColor)
    case compress([URL], to: URL)
    case extract(URL, to: URL)

    public var title: String {
        switch self {
        case .copy: "Copy"
        case .move: "Move"
        case .rename: "Rename"
        case .newFolder: "New Folder"
        case .trash: "Trash"
        case .color: "Change Color Label"
        case .compress: "Compress"
        case .extract: "Extract All"
        }
    }
}

public enum ConflictChoice: Sendable { case replace, keepBoth, skip, cancel }
public struct ConflictResolution: Sendable {
    public let choice: ConflictChoice
    public let applyToAll: Bool
    public init(_ choice: ConflictChoice, applyToAll: Bool = false) {
        self.choice = choice; self.applyToAll = applyToAll
    }
}
public struct FileConflict: Sendable {
    public let source: URL
    public let destination: URL
    public let destinationIsDirectory: Bool
}
public struct OperationProgress: Sendable {
    public let title: String
    public let item: String
    public let index: Int
    public let total: Int
}
public struct OperationReport: Sendable {
    public var completed: [URL] = []
    public var consumedSources: [URL] = []
    public var skipped = 0
    public var cancelled = false
    public var error: String?
    public var failure: OperationFailure?
    public var metadataOnly = false
    public init() {}
}
public struct FileOperationError: LocalizedError, Sendable {
    public let detail: OperationFailure
    public var message: String { detail.description }
    public init(_ message: String, arguments: [String] = []) { detail = OperationFailure(message, arguments: arguments) }
    public init(_ detail: OperationFailure) { self.detail = detail }
    public var errorDescription: String? { message }
}

/// One serialized queue shared by all windows. Undo records are session-scoped.
/// Existing data is only moved, or sent to the system Trash; it is never unlinked.
public actor FileOperationEngine {
    public typealias ResolveConflict = @Sendable (FileConflict) async -> ConflictResolution
    public typealias ReportProgress = @Sendable (OperationProgress) async -> Void
    public typealias TrashItem = @Sendable (URL) throws -> URL

    private let fm = FileManager()
    private let trashItem: TrashItem
    private let volumeID: @Sendable (URL) throws -> UInt64
    private let afterTransferCommit: @Sendable (URL) throws -> Void
    private let recoveryDirectory: URL?
    private let copyItem: @Sendable (URL, URL) throws -> Void
    private let beforeMutation: @Sendable (Mutation, URL, URL?) throws -> Void
    enum Mutation: Sendable { case move, trash }
    private let zipProcessHooks: ZIPProcessHooks?
    private let recoveryCheckpoint: @Sendable (String) throws -> Void
    private var busy = false
    private var history: [UndoRecord] = []

    public init(trashItem: @escaping TrashItem = FileOperationEngine.systemTrash,
                volumeID: @escaping @Sendable (URL) throws -> UInt64 = FileOperationEngine.fileVolume,
                recoveryDirectory: URL? = nil) {
        self.trashItem = trashItem; self.volumeID = volumeID
        self.afterTransferCommit = { _ in }
        self.recoveryDirectory = recoveryDirectory
        self.recoveryCheckpoint = { _ in }
        self.copyItem = { try FileManager().copyItem(at: $0, to: $1) }
        self.zipProcessHooks = nil
        self.beforeMutation = { _, _, _ in }
    }

    // Deterministic fault injection for the commit/recovery boundary.
    init(trashItem: @escaping TrashItem,
         volumeID: @escaping @Sendable (URL) throws -> UInt64,
         afterTransferCommit: @escaping @Sendable (URL) throws -> Void,
         recoveryDirectory: URL? = nil,
         recoveryCheckpoint: @escaping @Sendable (String) throws -> Void = { _ in },
         copyItem: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager().copyItem(at: $0, to: $1) },
         zipProcessHooks: ZIPProcessHooks? = nil,
         beforeMutation: @escaping @Sendable (Mutation, URL, URL?) throws -> Void = { _, _, _ in }) {
        self.trashItem = trashItem; self.volumeID = volumeID
        self.afterTransferCommit = afterTransferCommit
        self.recoveryDirectory = recoveryDirectory
        self.recoveryCheckpoint = recoveryCheckpoint
        self.copyItem = copyItem
        self.zipProcessHooks = zipProcessHooks
        self.beforeMutation = beforeMutation
    }
    public static func fileVolume(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager().attributesOfItem(atPath: url.path)
        guard let number = attributes[.systemNumber] as? NSNumber else { throw FileOperationError("Could not identify the volume for %@", arguments: [url.path]) }
        return number.uint64Value
    }
    public var undoTitle: String? { history.last?.title }

    public static func systemTrash(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager().trashItem(at: url, resultingItemURL: &result)
        guard let result else { throw FileOperationError("macOS did not return the item's Trash location.") }
        return result as URL
    }

    public static func validateName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains("\0"), !name.contains(":") else {
            throw FileOperationError("Enter a name without /, : or null characters. The name cannot be empty, . or ..")
        }
    }

    public func perform(_ operation: FileOperation,
                        resolve: ResolveConflict = { _ in ConflictResolution(.cancel) },
                        progress: ReportProgress = { _ in }) async -> OperationReport {
        guard !busy else { return failed("Another file operation is running.") }
        busy = true; defer { busy = false }
        switch operation {
        case let .compress(urls, target): return await archive(urls, to: target, extracting: false, resolve: resolve, progress: progress)
        case let .extract(url, target): return await archive([url], to: target, extracting: true, resolve: resolve, progress: progress)
        default: break
        }
        var report = OperationReport()
        if case .color = operation { report.metadataOnly = true }
        var record = UndoRecord(title: operation.title, steps: [])
        var policy: ConflictChoice?
        do {
            let sources: [URL]
            let destinationFolder: URL?
            switch operation {
            case let .copy(urls, destination), let .move(urls, destination):
                sources = try normalizedSelection(urls)
                destinationFolder = destination.resolvingSymlinksInPath().standardizedFileURL
                try FileSystem.validateDirectory(destinationFolder!)
            case let .trash(urls): sources = try normalizedSelection(urls); destinationFolder = nil
            case let .color(urls, _):
                sources = Array(Set(urls.map { canonicalItem($0) })).sorted { $0.path < $1.path }; destinationFolder = nil
            case let .rename(url, name):
                try Self.validateName(name); sources = [canonicalItem(url)]; destinationFolder = nil
            case let .newFolder(parent, name):
                try Self.validateName(name); try FileSystem.validateDirectory(parent)
                sources = [parent.resolvingSymlinksInPath().appendingPathComponent(name)]; destinationFolder = nil
            case .compress, .extract: fatalError("Handled above")
            }
            // Capture initial identity before any awaited progress, but defer a missing
            // later item's error until its turn so earlier successes remain reportable.
            let sourceVolumes = sources.map { source in Result {
                if case .newFolder = operation { return try pinDirectory(source.deletingLastPathComponent()) }
                return try pinItemVolume(source)
            } }
            let destinationVolume = try destinationFolder.map { try pinDirectory($0) }
            for (index, source) in sources.enumerated() {
                try Task.checkCancellation()
                await progress(OperationProgress(title: operation.title, item: source.lastPathComponent, index: index + 1, total: sources.count))
                try Task.checkCancellation()
                let sourceVolume = try sourceVolumes[index].get()
                try requireVolume(sourceVolume)
                if let destinationVolume { try requireVolume(destinationVolume) }
                if case let .color(_, color) = operation {
                    let stamp = try snapshotNode(source)
                    guard stamp.type != FileAttributeType.typeSymbolicLink.rawValue else {
                        throw FileOperationError("Color labels on symbolic links are not supported. The linked item was left untouched.")
                    }
                    let before = try FinderColors.read(source), after = try FinderColors.changing(before, to: color)
                    if before == after { report.skipped += 1; continue }
                    try FinderColors.replace(source, expected: before, with: after)
                    record.steps.insert(.color(source, Snapshot(nodes: ["": stamp]), before: before, after: after), at: 0)
                    report.completed.append(source); continue
                }
                if case .newFolder = operation {
                    // mkdir fails if a file appeared at this name; never replace it.
                    try fm.createDirectory(at: source, withIntermediateDirectories: false)
                    let step = UndoStep.remove(source, try snapshot(source))
                    record.steps.insert(step, at: 0); report.completed.append(source)
                    continue
                }
                try protectRoot(source)
                let original = try snapshot(source, cancellable: true)
                try requireVolume(sourceVolume)
                guard original.nodes[""]?.device == sourceVolume.device,
                      sourceVolume.uuid == nil || original.volumeUUID == sourceVolume.uuid else {
                    throw volumeError(sourceVolume)
                }
                if case .trash = operation {
                    let recovery = try recovery(operation: "Trash", sources: [source], destination: nil)
                    let trashed = try verifiedTrash(source, expected: original)
                    record.steps.insert(.restore(trashed, source, original), at: 0)
                    report.completed.append(source); report.consumedSources.append(source)
                    try recovery?.advance("source-trashed")
                    try recovery?.complete()
                    continue
                }
                var destination: URL
                let copying: Bool
                switch operation {
                case .copy: destination = destinationFolder!.appendingPathComponent(source.lastPathComponent); copying = true
                case .move: destination = destinationFolder!.appendingPathComponent(source.lastPathComponent); copying = false
                case let .rename(_, name): destination = source.deletingLastPathComponent().appendingPathComponent(name); copying = false
                default: fatalError("Handled above")
                }
                if original.isDirectory && isInside(destination, source) {
                    throw FileOperationError("A folder cannot be copied or moved into itself: %@", arguments: [source.lastPathComponent])
                }
                if isInside(source, destination) {
                    throw FileOperationError("The destination contains the source item. Choose a different destination.")
                }
                let sameEntry = sameIdentity(source, destination)
                if source.path == destination.path {
                    if copying { destination = uniqueCopy(of: destination, directory: original.isDirectory) }
                    else { report.skipped += 1; continue }
                } else if sameEntry {
                    if case .rename = operation, source.lastPathComponent.lowercased() == destination.lastPathComponent.lowercased() {
                        // A case-only rename on a case-insensitive volume needs an intermediate name.
                        let recovery = try recovery(operation: "Rename", sources: [source], destination: destination)
                        let staging = temporarySibling(of: source)
                        try verifiedMove(source, staging, expected: original)
                        try recovery?.advance("rename-staged")
                        do { try verifiedMove(staging, destination, expected: original) }
                        catch {
                            if exists(staging) { try verifiedMove(staging, source, expected: original) }
                            throw error
                        }
                        record.steps.insert(.restore(destination, source, original), at: 0)
                        report.completed.append(destination); report.consumedSources.append(source)
                        try recovery?.advance("committed")
                        try recovery?.complete()
                        continue
                    }
                    if copying { destination = uniqueCopy(of: destination, directory: original.isDirectory) }
                    else { report.skipped += 1; continue }
                }
                var replacing: Snapshot?
                if exists(destination) {
                    let existing = try snapshot(destination, cancellable: true)
                    let resolution: ConflictResolution
                    if let policy { resolution = ConflictResolution(policy) }
                    else { resolution = await resolve(FileConflict(source: source, destination: destination, destinationIsDirectory: existing.isDirectory)) }
                    try Task.checkCancellation()
                    if resolution.applyToAll { policy = resolution.choice }
                    switch resolution.choice {
                    case .cancel: throw CancellationError()
                    case .skip: report.skipped += 1; continue
                    case .keepBoth: destination = uniqueCopy(of: destination, directory: original.isDirectory)
                    case .replace: replacing = existing
                    }
                }
                // The user may have left a conflict dialog open while another app edited either item.
                try requireUnchanged(source, original)
                let steps = try transfer(source, destination, copying: copying, original: original, replacing: replacing,
                                         sourceVolume: sourceVolume,
                                         destinationVolume: destinationVolume ?? pinDirectory(destination.deletingLastPathComponent()))
                record.steps.insert(contentsOf: steps, at: 0)
                report.completed.append(destination)
                if !copying { report.consumedSources.append(source) }
            }
        } catch is CancellationError { report.cancelled = true }
        catch { report.error = error.localizedDescription; report.failure = .capture(error) }
        if !record.steps.isEmpty { history.append(record) }
        return report
    }

    private func archive(_ urls: [URL], to target: URL, extracting: Bool,
                         resolve: ResolveConflict, progress: ReportProgress) async -> OperationReport {
        var report = OperationReport()
        let title = extracting ? "Extract All" : "Compress"
        do {
            guard target.isFileURL else { throw FileOperationError("Choose a local destination.") }
            let sources = try normalizedSelection(urls)
            guard !sources.isEmpty else { throw FileOperationError("Select at least one item.") }
            var destination = canonicalItem(target)
            try Self.validateName(destination.lastPathComponent)
            let parent = destination.deletingLastPathComponent()
            try FileSystem.validateDirectory(parent)
            for source in sources {
                if source == destination || sameIdentity(source, destination) || isInside(destination, source) || isInside(source, destination) {
                    throw FileOperationError("Choose a destination outside the selected items.")
                }
            }
            let sourceVolumes = try sources.map { try pinItemVolume($0) }
            let destinationVolume = try pinDirectory(parent)
            let originals = try sources.map { try snapshot($0) }
            var replacing: Snapshot?
            if exists(destination) {
                let existing = try snapshot(destination, cancellable: true)
                let resolution = await resolve(FileConflict(source: sources[0], destination: destination, destinationIsDirectory: existing.isDirectory))
                try Task.checkCancellation()
                switch resolution.choice {
                case .cancel: throw CancellationError()
                case .skip: report.skipped = 1; return report
                case .keepBoth: destination = uniqueCopy(of: destination, directory: extracting)
                case .replace: replacing = existing
                }
            }
            for volume in sourceVolumes { try requireVolume(volume) }
            try requireVolume(destinationVolume)
            let recovery = try recovery(operation: title, sources: sources, destination: destination, replacing: replacing)
            let workspace = parent.appendingPathComponent(".explorer-archive-\(UUID())")
            try fm.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer {
                if (try? requireVolume(destinationVolume)) != nil { try? fm.removeItem(at: workspace) }
            } // Never clean through a mountpoint that has fallen back to the host.
            let output = workspace.appendingPathComponent(extracting ? "contents" : "output.zip")
            for (source, original) in zip(sources, originals) { try requireUnchanged(source, original) }
            await progress(OperationProgress(title: title, item: destination.lastPathComponent, index: 1, total: 1))
            for volume in sourceVolumes { try requireVolume(volume) }
            try requireVolume(destinationVolume)
            if extracting { try await ZIPArchives.extract(sources[0], to: output, workspace: workspace, hooks: zipProcessHooks) }
            else { try await ZIPArchives.compress(sources, to: output, workspace: workspace) }
            try Task.checkCancellation()
            for (source, original) in zip(sources, originals) { try requireUnchanged(source, original) }
            for volume in sourceVolumes { try requireVolume(volume) }
            try requireVolume(destinationVolume)
            let created = try snapshot(output)
            var backup: URL?
            var backupSnapshot: Snapshot?
            if let replacing {
                try requireUnchanged(destination, replacing)
                backup = try verifiedTrash(destination, expected: replacing)
                // Moving to Trash preserves the identity used by the undo preflight.
                backupSnapshot = replacing
                try recovery?.advance("destination-trashed")
            }
            do { try exclusiveMove(output, destination) }
            catch {
                let failure = error
                if let backup {
                    do { try exclusiveMove(backup, destination) }
                    catch { throw FileOperationError(.init("The original destination was kept.", causes: [.capture(failure), .capture(error)], locations: [.init("Original destination", backup.path)])) }
                }
                throw failure
            }
            try recovery?.advance("committed")
            try requireVolume(destinationVolume)
            var steps: [UndoStep] = [.remove(destination, created)]
            if let backup, let backupSnapshot { steps.append(.restore(backup, destination, backupSnapshot)) }
            history.append(UndoRecord(title: title, steps: steps))
            report.completed = [destination]
            try recovery?.complete()
        } catch is CancellationError { report.cancelled = true }
        catch { report.error = error.localizedDescription; report.failure = .capture(error) }
        return report
    }

    public func undo(progress: ReportProgress = { _ in }) async -> OperationReport {
        guard !busy else { return failed("Another file operation is running.") }
        guard var record = history.last else { return OperationReport() }
        busy = true; defer { busy = false }
        var report = OperationReport()
        report.metadataOnly = record.steps.allSatisfy { $0.colorChange != nil }
        do {
            try requireUndoVolumes(record.steps)
            // Preflight the entire batch before changing anything. Destinations that an earlier
            // inverse step vacates are allowed, but unrelated files are never overwritten.
            var virtual: [String: Snapshot] = [:]
            var vacant: Set<String> = []
            for step in record.steps {
                try Task.checkCancellation()
                let current: Snapshot
                if vacant.contains(step.source.path) { throw FileOperationError("An item needed by Undo is missing: %@", arguments: [step.source.path]) }
                else if let projected = virtual[step.source.path] { current = projected }
                else { current = try step.colorChange == nil ? snapshot(step.source) : Snapshot(nodes: ["": snapshotNode(step.source)]) }
                guard current == step.expected else { throw changedError(step.source) }
                if let change = step.colorChange {
                    guard try FinderColors.read(step.source) == change.after else { throw changedError(step.source) }
                    continue
                }
                if let target = step.destination {
                    let occupied = virtual[target.path] != nil || (!vacant.contains(target.path) && exists(target))
                    if occupied && !isCaseOnlyRename(step.source, target) {
                        throw FileOperationError("Undo stopped because %@ is occupied. Move that item aside, then try Undo again.", arguments: [target.path])
                    }
                    virtual[target.path] = current; vacant.remove(target.path)
                }
                virtual.removeValue(forKey: step.source.path); vacant.insert(step.source.path)
            }
            let total = record.steps.count
            while let step = record.steps.first {
                try Task.checkCancellation()
                await progress(OperationProgress(title: "Undo \(record.title)", item: step.source.lastPathComponent, index: total - record.steps.count + 1, total: total))
                try Task.checkCancellation()
                try requireUndoVolumes(record.steps)
                let recovery = try step.colorChange == nil
                    ? recovery(operation: "Undo " + record.title, sources: [step.source], destination: step.destination)
                    : nil
                if let change = step.colorChange {
                    guard try Snapshot(nodes: ["": snapshotNode(step.source)]) == step.expected else { throw changedError(step.source) }
                    try FinderColors.replace(step.source, expected: change.after, with: change.before)
                    report.completed.append(step.source)
                } else if let target = step.destination {
                    try requireUnchanged(step.source, step.expected)
                    if isCaseOnlyRename(step.source, target) {
                        let staging = temporarySibling(of: step.source)
                        try verifiedMove(step.source, staging, expected: step.expected)
                        do { try verifiedMove(staging, target, expected: step.expected) }
                        catch { if exists(staging) { try verifiedMove(staging, step.source, expected: step.expected) }; throw error }
                    } else { try verifiedMove(step.source, target, expected: step.expected) }
                    report.completed.append(target)
                } else {
                    try requireUnchanged(step.source, step.expected)
                    _ = try verifiedTrash(step.source, expected: step.expected)
                    report.completed.append(step.source)
                }
                try recovery?.advance("undo-committed")
                try recovery?.complete()
                record.steps.removeFirst()
                // Save after each step, so a permission failure or cancellation can be retried.
                history[history.count - 1] = record
            }
            history.removeLast()
        } catch is CancellationError { report.cancelled = true }
        catch { report.error = error.localizedDescription; report.failure = .capture(error) }
        return report
    }

    private func transfer(_ source: URL, _ destination: URL, copying: Bool, original: Snapshot, replacing: Snapshot?,
                          sourceVolume: VolumePin, destinationVolume: VolumePin) throws -> [UndoStep] {
        try requireVolume(sourceVolume); try requireVolume(destinationVolume)
        let staging = temporarySibling(of: destination)
        let crossVolume = try volumeID(source) != volumeID(destination.deletingLastPathComponent())
        let needsCopy = copying || crossVolume
        var backup: URL?
        var committed = false
        var sourceBackup: URL?
        var committedSnapshot: Snapshot?
        var keepStaging = false
        let recovery = try recovery(operation: copying ? "Copy" : "Move", sources: [source],
                                    destination: destination, replacing: replacing)
        do {
            if needsCopy {
                try requireVolume(sourceVolume); try requireVolume(destinationVolume)
                try copyItem(source, staging)
                try requireVolume(sourceVolume); try requireVolume(destinationVolume)
                committedSnapshot = try snapshot(staging)
                guard committedSnapshot!.hasSameContents(as: original) else {
                    keepStaging = true
                    throw FileOperationError("The transferred data does not match the source. Review the saved files.")
                }
                do { try requireUnchanged(source, original) }
                catch { keepStaging = true; throw error }
                try recovery?.advance("staged")
                try Task.checkCancellation()
            }
            try Task.checkCancellation()
            // Capture our output before publishing it; never adopt a later external edit
            // as the expected state for recovery or Undo. Renaming preserves this stamp.
            if !needsCopy { committedSnapshot = original }
            try requireVolume(sourceVolume); try requireVolume(destinationVolume)
            if let replacing {
                try requireUnchanged(destination, replacing)
                backup = try verifiedTrash(destination, expected: replacing)
                try recovery?.advance("destination-trashed")
            }
            try verifiedMove(needsCopy ? staging : source, destination, expected: committedSnapshot!) { committed = true }
            try recovery?.advance("committed")
            try afterTransferCommit(destination)
            try requireVolume(sourceVolume); try requireVolume(destinationVolume)
            try requireUnchanged(destination, committedSnapshot!)
            if crossVolume && !copying {
                // Retain the original on its own volume for an exact, recoverable undo.
                try requireUnchanged(source, original)
                sourceBackup = try verifiedTrash(source, expected: original)
                try recovery?.advance("source-trashed")
            }
            try requireVolume(sourceVolume); try requireVolume(destinationVolume)
            try requireUnchanged(destination, committedSnapshot!)
            if let sourceBackup { try requireUnchanged(sourceBackup, original) }
            if let backup, let replacing { try requireUnchanged(backup, replacing) }
            var steps: [UndoStep] = []
            if copying || crossVolume {
                steps.append(.remove(destination, committedSnapshot!))
                if let sourceBackup { steps.append(.restore(sourceBackup, source, original)) }
            } else { steps.append(.restore(destination, source, committedSnapshot!)) }
            if let backup, let replacing { steps.append(.restore(backup, destination, replacing)) }
            // Persist completion only after the caller can reconstruct the resulting state.
            try recovery?.complete()
            return steps
        } catch {
            let failure = error
            var rolledBackOutput: URL?
            do {
                try requireVolume(sourceVolume); try requireVolume(destinationVolume)
                // Preflight every recovery item before moving any of them. If another
                // writer changed or replaced one, preserve all recovery locations.
                if committed { try requireUnchanged(destination, committedSnapshot!) }
                if let sourceBackup { try requireUnchanged(sourceBackup, original) }
                if let backup, let replacing { try requireUnchanged(backup, replacing) }
                if committed {
                    if needsCopy { rolledBackOutput = try verifiedTrash(destination, expected: committedSnapshot!) }
                    else { try verifiedMove(destination, source, expected: committedSnapshot!) }
                }
                if let sourceBackup { try verifiedMove(sourceBackup, source, expected: original) }
                if let backup, let replacing { try verifiedMove(backup, destination, expected: replacing) }
            } catch {
                // Keep all recovery locations in the error, including partial rollback.
                var locations: [OperationFailure.Location] = [.init("Source", source.path), .init("Destination", destination.path)]
                if let backup { locations.append(.init("Original destination", backup.path)) }
                if let sourceBackup { locations.append(.init("Original source", sourceBackup.path)) }
                if let rolledBackOutput { locations.append(.init("Transferred copy", rolledBackOutput.path)) }
                if exists(staging) { locations.append(.init("Unpublished copy", staging.path)) }
                if let recovery { locations.append(.init("Recovery files", recovery.directory.path)) }
                throw FileOperationError(.init("Recovery also stopped. Review the saved files before retrying.",
                    causes: [.capture(failure), .capture(error)], locations: locations))
            }
            if (try? requireVolume(destinationVolume)) != nil, exists(staging), !keepStaging, let expected = committedSnapshot,
               (try? snapshot(staging)) == expected {
                try? fm.removeItem(at: staging) // Only a fully identified, unchanged output we own.
            }
            if failure is CancellationError { throw failure }
            var locations: [OperationFailure.Location] = []
            if exists(staging) { locations.append(.init("Unpublished copy", staging.path)) }
            if let recovery { locations.append(.init("Recovery files", recovery.directory.path)) }
            if !locations.isEmpty {
                locations = [.init("Source", source.path), .init("Destination", destination.path)] + locations
                throw FileOperationError(.init("The operation stopped. Review the saved files before retrying.", causes: [.capture(failure)], locations: locations))
            }
            throw failure
        }
    }

    private func recovery(operation: String, sources: [URL], destination: URL?,
                          replacing: Snapshot? = nil) throws -> RecoveryTransaction? {
        guard let recoveryDirectory else { return nil }
        do {
            let transaction = try RecoveryTransaction(root: recoveryDirectory, operation: operation,
                                                     sources: sources, destination: destination,
                                                     checkpoint: recoveryCheckpoint, copyItem: copyItem)
            for (index, source) in sources.enumerated() {
                let expected = try snapshot(source)
                let copy = try transaction.preserve(source, name: "source-\(index)")
                guard try snapshot(copy).hasSameContents(as: expected) else { throw changedError(source) }
                try requireUnchanged(source, expected)
            }
            if let destination, let replacing {
                let copy = try transaction.preserve(destination, name: "previous-destination")
                guard try snapshot(copy).hasSameContents(as: replacing) else { throw changedError(destination) }
                try requireUnchanged(destination, replacing)
            }
            try transaction.advance("protected")
            return transaction
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw FileOperationError(.init("Safety copies could not be prepared. The operation did not proceed.",
                causes: [.capture(error)], locations: [.init("Recovery files", recoveryDirectory.path)]))
        }
    }

    private func failed(_ message: String) -> OperationReport {
        var report = OperationReport(); report.error = message; report.failure = .init(message); return report
    }
    private func protectRoot(_ url: URL) throws {
        guard url.path != "/", url.path != FileManager.default.homeDirectoryForCurrentUser.path else {
            throw FileOperationError("The startup root and your home folder cannot be changed by Explorer.")
        }
    }
    private func canonicalItem(_ url: URL) -> URL {
        let standardized = url.standardizedFileURL
        if standardized.path == "/" { return standardized }
        // Resolve parents, never the selected symlink itself.
        return standardized.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(standardized.lastPathComponent)
    }
    private func normalizedSelection(_ urls: [URL]) throws -> [URL] {
        var unique: [URL] = []
        for url in urls {
            guard url.isFileURL else { throw FileOperationError("Only local file URLs are supported.") }
            let item = canonicalItem(url)
            if !unique.contains(item) { unique.append(item) }
        }
        return try unique.filter { item in
            try !unique.contains { parent in
                guard parent != item, isInside(item, parent) else { return false }
                return try snapshotNode(parent).type == FileAttributeType.typeDirectory.rawValue
            }
        }
    }
    private func isInside(_ child: URL, _ parent: URL) -> Bool {
        child.path.hasPrefix(parent.path == "/" ? "/" : parent.path + "/")
    }
    private func exists(_ url: URL) -> Bool { (try? fm.attributesOfItem(atPath: url.path)) != nil }
    private func isCaseOnlyRename(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.deletingLastPathComponent() == rhs.deletingLastPathComponent() &&
        lhs.lastPathComponent != rhs.lastPathComponent &&
        lhs.lastPathComponent.lowercased() == rhs.lastPathComponent.lowercased() && sameIdentity(lhs, rhs)
    }
    private func sameIdentity(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let a = try? snapshotNode(lhs), let b = try? snapshotNode(rhs) else { return false }
        return a.inode == b.inode && a.device == b.device
    }
    private func uniqueCopy(of url: URL, directory: Bool) -> URL {
        let ext = directory ? "" : url.pathExtension
        let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var index = 1
        while true {
            let suffix = index == 1 ? " - Copy" : " - Copy (\(index))"
            let name = stem + suffix + (ext.isEmpty ? "" : "." + ext)
            let result = url.deletingLastPathComponent().appendingPathComponent(name)
            if !exists(result) { return result }
            index += 1
        }
    }
    private func temporarySibling(of url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".explorer-staging-\(UUID().uuidString)")
    }
    private struct VolumePin: Sendable {
        let directory: URL
        let device: UInt64
        let uuid: String?
    }
    private func freshVolumeUUID(_ url: URL) -> String? {
        var fresh = URL(fileURLWithPath: url.path)
        fresh.removeAllCachedResourceValues()
        return try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
    }
    private func pinDirectory(_ directory: URL) throws -> VolumePin {
        VolumePin(directory: directory, device: try Self.fileVolume(directory), uuid: freshVolumeUUID(directory))
    }
    private func pinItemVolume(_ item: URL) throws -> VolumePin {
        let parent = item.deletingLastPathComponent()
        // A selected mount root belongs to a different volume than its parent directory.
        return try pinDirectory(Self.fileVolume(item) == Self.fileVolume(parent) ? parent : item)
    }
    private func requireVolume(_ pin: VolumePin) throws {
        do {
            guard try Self.fileVolume(pin.directory) == pin.device,
                  pin.uuid == nil || freshVolumeUUID(pin.directory) == pin.uuid else { throw volumeError(pin) }
        } catch let error as FileOperationError { throw error }
        catch { throw volumeError(pin, cause: error) }
    }
    private func volumeError(_ pin: VolumePin, cause: Error? = nil) -> FileOperationError {
        var locations: [OperationFailure.Location] = [.init("Volume location", pin.directory.path)]
        if let recoveryDirectory { locations.append(.init("Recovery files", recoveryDirectory.path)) }
        return FileOperationError(.init("The selected volume is unavailable or has changed. Review the saved files before retrying.",
            causes: cause.map { [.capture($0)] } ?? [], locations: locations))
    }
    private func requireUndoVolumes(_ steps: [UndoStep]) throws {
        for step in steps {
            guard let device = step.expected.nodes[""]?.device else { continue }
            try requireVolume(VolumePin(directory: step.source.deletingLastPathComponent(), device: device, uuid: step.expected.volumeUUID))
            if let target = step.destination {
                try requireVolume(VolumePin(directory: target.deletingLastPathComponent(), device: device, uuid: step.expected.volumeUUID))
            }
        }
    }

    private func mutationLocations(_ source: URL, _ target: URL) -> [OperationFailure.Location] {
        var locations: [OperationFailure.Location] = [.init("Original location", source.path), .init("Changed item", target.path)]
        if let recoveryDirectory { locations.append(.init("Recovery files", recoveryDirectory.path)) }
        return locations
    }
    private func verifiedMove(_ source: URL, _ destination: URL, expected: Snapshot,
                              didMove: () -> Void = {}) throws {
        try requireUnchanged(source, expected)
        try beforeMutation(.move, source, destination)
        try exclusiveMove(source, destination)
        didMove()
        do { try requireUnchanged(destination, expected) }
        catch {
            throw FileOperationError(.init("An item changed while it was being moved. Review both locations.",
                causes: [.capture(error)], locations: mutationLocations(source, destination)))
        }
    }
    private func verifiedTrash(_ source: URL, expected: Snapshot) throws -> URL {
        try requireUnchanged(source, expected)
        try beforeMutation(.trash, source, nil)
        let trashed: URL
        do { trashed = try trashItem(source) }
        catch {
            throw FileOperationError(.init("The item could not be sent to Trash. Review the saved files.",
                causes: [.capture(error)], locations: mutationLocations(source, source)))
        }
        do { try requireUnchanged(trashed, expected) }
        catch {
            let changed = error
            // Return a late update only if its old name is still vacant. Never overwrite
            // an item recreated by another process while Trash was running.
            do {
                try exclusiveMove(trashed, source)
            } catch {
                throw FileOperationError(.init("An item changed while it was being sent to Trash. Review both locations.",
                    causes: [.capture(changed), .capture(error)], locations: mutationLocations(source, trashed)))
            }
            throw FileOperationError(.init("Changed data was returned to its original location.",
                causes: [.capture(changed)], locations: mutationLocations(source, source)))
        }
        return trashed
    }

    private func exclusiveMove(_ source: URL, _ destination: URL) throws {
        // Unlike POSIX rename(), RENAME_EXCL never silently overwrites a racing writer.
        let result = source.withUnsafeFileSystemRepresentation { from in
            destination.withUnsafeFileSystemRepresentation { to in renamex_np(from!, to!, UInt32(RENAME_EXCL)) }
        }
        if result != 0 {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: destination.path,
                NSLocalizedDescriptionKey: "Could not move \(source.lastPathComponent) to \(destination.path): \(String(cString: strerror(code)))"])
        }
    }

    private struct NodeStamp: Equatable, Sendable {
        let type: String
        let inode: UInt64
        let device: UInt64
        let size: UInt64
        let modified: Date?
        let permissions: UInt16
        let link: String?
        var contentDigest: SHA256.Digest? = nil
    }
    private struct Snapshot: Equatable, Sendable {
        let nodes: [String: NodeStamp]
        var volumeUUID: String? = nil
        var isDirectory: Bool { nodes[""]?.type == FileAttributeType.typeDirectory.rawValue }
        func hasSameContents(as other: Snapshot) -> Bool {
            guard nodes.count == other.nodes.count else { return false }
            for (path, item) in nodes {
                guard let expected = other.nodes[path], item.type == expected.type,
                      item.size == expected.size, item.permissions == expected.permissions,
                      item.link == expected.link, item.contentDigest == expected.contentDigest else { return false }
            }
            return true
        }
    }
    private func snapshotNode(_ url: URL) throws -> NodeStamp {
        let attributes = try fm.attributesOfItem(atPath: url.path)
        let type = (attributes[.type] as? FileAttributeType)?.rawValue ?? ""
        let directory = type == FileAttributeType.typeDirectory.rawValue
        return NodeStamp(type: type, inode: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
                         device: (attributes[.systemNumber] as? NSNumber)?.uint64Value ?? 0,
                         size: directory ? 0 : (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
                         modified: directory ? nil : attributes[.modificationDate] as? Date,
                         permissions: (attributes[.posixPermissions] as? NSNumber)?.uint16Value ?? 0,
                         link: type == FileAttributeType.typeSymbolicLink.rawValue ? try fm.destinationOfSymbolicLink(atPath: url.path) : nil)
    }
    // Only read-only preflight is cancellable. Recovery/rollback verification must
    // finish even when the task is cancelled; it must never skip safety checks.
    private func snapshot(_ url: URL, cancellable: Bool = false) throws -> Snapshot {
        var nodes: [String: NodeStamp] = [:]
        func visit(_ item: URL, relative: String) throws {
            try autoreleasepool {
                if cancellable { try Task.checkCancellation() }
                var stamp = try snapshotNode(item)
                if stamp.type == FileAttributeType.typeRegular.rawValue {
                    stamp.contentDigest = try digest(of: item, matching: stamp, cancellable: cancellable)
                }
                nodes[relative] = stamp
                if stamp.type == FileAttributeType.typeDirectory.rawValue {
                    for child in try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) {
                        try visit(child, relative: relative + "/" + child.lastPathComponent)
                    }
                }
            }
        }
        try visit(url, relative: "")
        let anchor = nodes[""]?.type == FileAttributeType.typeSymbolicLink.rawValue ? url.deletingLastPathComponent() : url
        return Snapshot(nodes: nodes, volumeUUID: freshVolumeUUID(anchor))
    }
    private func digest(of url: URL, matching stamp: NodeStamp, cancellable: Bool) throws -> SHA256.Digest {
        let fd = url.withUnsafeFileSystemRepresentation { path in
            Darwin.open(path!, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: url.path])
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              before.st_ino == stamp.inode, UInt64(truncatingIfNeeded: before.st_dev) == stamp.device else {
            throw changedError(url)
        }
        var hash = SHA256()
        while true {
            if cancellable { try Task.checkCancellation() }
            let read = try autoreleasepool {
                guard let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty else { return false }
                hash.update(data: chunk)
                return true
            }
            if !read { break }
        }
        var after = stat()
        guard fstat(fd, &after) == 0,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec,
              try snapshotNode(url) == stamp else {
            throw changedError(url)
        }
        return hash.finalize()
    }
    private func requireUnchanged(_ url: URL, _ expected: Snapshot) throws {
        guard try snapshot(url) == expected else {
            throw changedError(url)
        }
    }
    private func changedError(_ url: URL) -> FileOperationError {
        FileOperationError("%@ has changed since this operation was recorded. Check the reported locations before retrying.", arguments: [url.path])
    }
    private struct UndoStep: Sendable {
        let source: URL
        let destination: URL?
        let expected: Snapshot
        var colorChange: (before: FinderColors.State, after: FinderColors.State)? = nil
        static func remove(_ source: URL, _ expected: Snapshot) -> Self { Self(source: source, destination: nil, expected: expected) }
        static func restore(_ source: URL, _ destination: URL, _ expected: Snapshot) -> Self { Self(source: source, destination: destination, expected: expected) }
        static func color(_ source: URL, _ expected: Snapshot, before: FinderColors.State, after: FinderColors.State) -> Self {
            Self(source: source, destination: nil, expected: expected, colorChange: (before, after))
        }
    }
    private struct UndoRecord: Sendable { let title: String; var steps: [UndoStep] }
}
