import CryptoKit
import Darwin
import XCTest
@testable import ExplorerCore

@MainActor
final class LargeDirectoryTests: XCTestCase {
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("explorer-performance-\(UUID())").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
        var hash = SHA256()
        while true {
            let read = try autoreleasepool {
                guard let data = try file.read(upToCount: 1_048_576), !data.isEmpty else { return false }
                hash.update(data: data); return true
            }
            if !read { break }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private func peak() -> Int64 {
        var usage = rusage(); getrusage(RUSAGE_SELF, &usage); return Int64(usage.ru_maxrss)
    }
    private func sample<T>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
        let start = ContinuousClock.now, before = peak()
        var beats = 0, last = start, longest = Duration.zero
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                let now = ContinuousClock.now
                longest = max(longest, last.duration(to: now)); last = now; beats += 1
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        defer { heartbeat.cancel() }
        let value = try await work()
        longest = max(longest, last.duration(to: .now))
        print("PERFORMANCE phase=\(name) seconds=\(start.duration(to: .now)) peakRSSBytes=\(peak()) previousPeakRSSBytes=\(before) mainActorBeats=\(beats) maxHeartbeatGap=\(longest)")
        return value
    }
    func testBoundedPerformanceSample() async throws {
        guard ProcessInfo.processInfo.environment["EXPLORER_PERFORMANCE_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt in to bounded 4100-entry / 64 MiB performance fixture")
        }
        let root = try root(), tree = root.appendingPathComponent("Tree"), dest = root.appendingPathComponent("Destination")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
        for folder in 0..<100 {
            let child = tree.appendingPathComponent("Folder-\(folder)")
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
            for item in 0..<20 { try Data("fixture \(folder) \(item)".utf8).write(to: child.appendingPathComponent("match-\(item)")) }
        }
        for item in 0..<2000 { try Data("flat \(item)".utf8).write(to: tree.appendingPathComponent("match-\(item)")) }
        let large = root.appendingPathComponent("large.bin")
        FileManager.default.createFile(atPath: large.path, contents: nil)
        let writer = try FileHandle(forWritingTo: large)
        let block = Data(repeating: 0x57, count: 1_048_576)
        for _ in 0..<64 { try writer.write(contentsOf: block) }; try writer.close()
        let original = try digest(large)
        print("PERFORMANCE fixtureEntries=4100 payloadBytes=67108864 root=\(root.path)")
        let list = try await sample("list") { try await Task.detached { try FileSystem.list(tree) }.value }
        XCTAssertEqual(list.count, 2100)
        let folders = try await sample("tree") { try await Task.detached { try FileSystem.listFolders(tree) }.value }
        XCTAssertEqual(folders.count, 100)
        let search = try await sample("search") {
            try await Task.detached { try await DirectorySearch.run(root: tree, query: "match", onUpdate: { _ in }) }.value
        }
        XCTAssertEqual(search.scanned, 4100)
        let first = ContinuousClock.now
        let limited = try await sample("search-first-100") {
            try await Task.detached { try await DirectorySearch.run(root: tree, query: "match", resultLimit: 100, onUpdate: { _ in }) }.value
        }
        XCTAssertTrue(limited.reachedLimit)
        print("PERFORMANCE firstResults=\(first.duration(to: .now))")
        for mode in ["list", "tree", "search"] {
            let task = Task.detached {
                if mode == "search" {
                    _ = try await DirectorySearch.run(root: tree, query: "match", onUpdate: { _ in })
                } else if mode == "tree" { _ = try FileSystem.listFolders(tree) }
                else { _ = try FileSystem.list(tree) }
            }
            try await Task.sleep(for: .milliseconds(5))
            let start = ContinuousClock.now; task.cancel()
            do { try await task.value; XCTFail("Fixture should still be scanning") }
            catch is CancellationError {} catch { XCTFail("\(error)") }
            print("PERFORMANCE phase=\(mode)-cancellation wait=\(start.duration(to: .now))")
        }
        let engine = FileOperationEngine(trashItem: { source in
            let target = root.appendingPathComponent("Trash-\(UUID())")
            try FileManager.default.moveItem(at: source, to: target); return target
        }, recoveryDirectory: root.appendingPathComponent("Recovery"))
        var beats = 0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled { beats += 1; try? await Task.sleep(for: .milliseconds(5)) }
        }
        let report = await sample("checked-transfer") { await engine.perform(.copy([large], to: dest)) }
        heartbeat.cancel()
        XCTAssertNil(report.error); XCTAssertFalse(report.cancelled); XCTAssertEqual(report.completed.count, 1)
        XCTAssertGreaterThan(beats, 0)
        XCTAssertEqual(try digest(dest.appendingPathComponent("large.bin")), original)
        XCTAssertEqual(try digest(large), original)
        print("PERFORMANCE mainActorHeartbeats=\(beats) sha256=\(original)")
        let cancelled = Task { await engine.perform(.copy([large], to: dest)) }
        try await Task.sleep(for: .milliseconds(5))
        let cancelStart = ContinuousClock.now; cancelled.cancel()
        let result = await cancelled.value
        print("PERFORMANCE phase=transfer-cancellation wait=\(cancelStart.duration(to: .now)) cancelled=\(result.cancelled)")
        XCTAssertTrue(result.cancelled); XCTAssertTrue(result.completed.isEmpty)
        XCTAssertEqual(try digest(large), original)
        XCTAssertEqual(try digest(dest.appendingPathComponent("large.bin")), original)
        let treeReport = await sample("checked-tree-transfer") { await engine.perform(.copy([tree], to: dest)) }
        XCTAssertNil(treeReport.error); XCTAssertFalse(treeReport.cancelled)
        let copiedTree = dest.appendingPathComponent("Tree")
        for folder in 0..<100 {
            for item in 0..<20 {
                XCTAssertEqual(try Data(contentsOf: copiedTree.appendingPathComponent("Folder-\(folder)/match-\(item)")), Data("fixture \(folder) \(item)".utf8))
            }
        }
        for item in 0..<2000 {
            XCTAssertEqual(try Data(contentsOf: copiedTree.appendingPathComponent("match-\(item)")), Data("flat \(item)".utf8))
        }
        print("PERFORMANCE verifiedTreeFiles=4000 sourceAndDestination=preserved")
        let recoveryRoot = root.appendingPathComponent("Review"), exports = root.appendingPathComponent("Exports")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: false)
        let transaction = try RecoveryTransaction(root: recoveryRoot, operation: "Copy", sources: [large], destination: nil, checkpoint: { _ in })
        _ = try transaction.preserve(large, name: "source-0"); try transaction.advance("protected")
        let records = try await sample("recovery-inventory") { try await Task.detached { try RecoveryStorage.records(in: recoveryRoot) }.value }
        XCTAssertEqual(records.count, 1); XCTAssertTrue(records[0].canExport)
        let directory = transaction.directory
        let receipt = try await sample("verified-recovery-export") {
            try await Task.detached { try RecoveryStorage.export(record: directory, in: recoveryRoot, to: exports) }.value
        }
        XCTAssertEqual(try digest(receipt.exportDirectory.appendingPathComponent(directory.lastPathComponent).appendingPathComponent("source-0")), original)
        XCTAssertEqual(try digest(large), original)

    }

    func testWideDirectoryAndSearchLimitSample() async throws {
        guard ProcessInfo.processInfo.environment["EXPLORER_WIDE_DIRECTORY_BENCHMARK"] == "1" else {
            throw XCTSkip("Opt in to bounded 20256-entry enumeration fixture")
        }
        let root = try root(), value = Data([0x57])
        for index in 0..<20_000 { try value.write(to: root.appendingPathComponent("match-\(index)")) }
        for index in 0..<256 { try FileManager.default.createDirectory(at: root.appendingPathComponent("Folder-\(index)"), withIntermediateDirectories: false) }
        print("PERFORMANCE wideEntries=20256 payloadBytes=20000 root=\(root.path)")
        let items = try await sample("wide-list") { try await Task.detached { try FileSystem.list(root) }.value }
        XCTAssertEqual(items.count, 20_256)
        let sorted = await sample("wide-sort") { await Task.detached { FileSort().apply(to: items) }.value }
        XCTAssertTrue(sorted.prefix(256).allSatisfy(\.isNavigable)); XCTAssertEqual(sorted.count, 20_256)
        let folders = try await sample("wide-tree") { try await Task.detached { try FileSystem.listFolders(root) }.value }
        XCTAssertEqual(folders.count, 256)
        let result = try await sample("wide-search-limit") {
            try await Task.detached { try await DirectorySearch.run(root: root, query: "match", onUpdate: { _ in }) }.value
        }
        XCTAssertTrue(result.reachedLimit); XCTAssertGreaterThanOrEqual(result.scanned, 20_000)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("match-0")), value)
        print("PERFORMANCE wideSearchLimit=20000 reached=true source=preserved")
    }
    func testCancelledTaskStillVerifiesRollbackAndPreservesBothOriginals() async throws {
        let root = try root(), source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("Destination")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let target = destination.appendingPathComponent("source")
        try Data("source original".utf8).write(to: source)
        try Data("previous destination".utf8).write(to: target)
        let journal = root.appendingPathComponent("Recovery")
        let engine = FileOperationEngine(trashItem: { from in
            let to = root.appendingPathComponent("Trash-\(UUID())")
            try FileManager.default.moveItem(at: from, to: to); return to
        }, volumeID: FileOperationEngine.fileVolume, afterTransferCommit: { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw CancellationError()
        }, recoveryDirectory: journal)
        let report = await Task.detached {
            await engine.perform(.copy([source], to: destination), resolve: { _ in ConflictResolution(.replace) })
        }.value
        XCTAssertTrue(report.cancelled); XCTAssertNil(report.error)
        XCTAssertTrue(report.completed.isEmpty); XCTAssertTrue(report.consumedSources.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), Data("source original".utf8))
        XCTAssertEqual(try Data(contentsOf: target), Data("previous destination".utf8))
        let entries = try RecoveryJournal.entries(in: journal)
        XCTAssertEqual(entries.count, 1)
        let saved = journal.appendingPathComponent(entries[0].id.uuidString)
        XCTAssertEqual(try Data(contentsOf: saved.appendingPathComponent("source-0")), Data("source original".utf8))
        XCTAssertEqual(try Data(contentsOf: saved.appendingPathComponent("previous-destination")), Data("previous destination".utf8))
    }
    func testShallowFolderListingPreservesHiddenPackagesLinksAndColors() async throws {
        let root = try root()
        for name in ["Folder/Deep", ".Hidden", "Tool.app/Contents"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data("keep".utf8).write(to: root.appendingPathComponent("plain"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Linked"), withDestinationURL: root.appendingPathComponent("Folder"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Broken"), withDestinationURL: root.appendingPathComponent("Missing"))
        let labels = FileOperationEngine()
        let labelReport = await labels.perform(.color([root.appendingPathComponent("Folder")], .red))
        XCTAssertNil(labelReport.error)
        let all = try await Task.detached { try FileSystem.list(root) }.value
        let folders = try await Task.detached { try FileSystem.listFolders(root) }.value
        XCTAssertEqual(Set(all.map(\.name)), ["Folder", ".Hidden", "Tool.app", "plain", "Linked", "Broken"])
        XCTAssertEqual(FileSort().apply(to: folders, showHidden: true), FileSort().apply(to: all.filter(\.isNavigable), showHidden: true))
        XCTAssertEqual(Set(folders.map(\.name)), ["Folder", ".Hidden", "Linked"])
        XCTAssertTrue(folders.first { $0.name == "Folder" }?.finderColors.colors.contains(.red) == true)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("plain")), Data("keep".utf8))
    }
    func testIncrementalListingCancellationAndReadErrorsAreNotEmptySuccess() async throws {
        let root = try root()
        for index in 0..<120 { try Data().write(to: root.appendingPathComponent("match-\(index)")) }
        let task = Task.detached {
            let reader = try FileSystem.DirectoryReader(root)
            for _ in 0..<10 { _ = try XCTUnwrap(reader.next()) }
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try reader.next()) { XCTAssertTrue($0 is CancellationError) }
        }
        try await task.value
        let missing = root.appendingPathComponent("missing")
        XCTAssertThrowsError(try FileSystem.listFolders(missing))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        XCTAssertThrowsError(try FileSystem.list(root))
        XCTAssertThrowsError(try FileSystem.listFolders(root))
    }
}
