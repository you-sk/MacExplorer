import Foundation
import ExplorerCore
import Testing
@testable import ExplorerApp

@MainActor
struct FileOperationStatusTests {
    @Test func terminalStatusReflectsFailureCancellationAndPartialResults() {
        var report = OperationReport()
        #expect(FileOperationController.resultStatus(report, title: "Copy") == "Copy complete")

        report.error = "Destination changed"
        #expect(FileOperationController.resultStatus(report, title: "Undo") == "Undo failed")

        report.completed = [URL(fileURLWithPath: "/tmp/fixture")]
        report.skipped = 2
        #expect(FileOperationController.resultStatus(report, title: "Move") == "Move failed · 1 completed before stopping · 2 skipped")

        report.error = nil
        report.cancelled = true
        #expect(FileOperationController.resultStatus(report, title: "Undo") == "Undo cancelled · 1 completed before stopping · 2 skipped")

        report.completed = []
        report.cancelled = false
        #expect(FileOperationController.resultStatus(report, title: "Copy") == "Copy: no items changed · 2 skipped")
    }
}
