import XCTest
@testable import ExplorerCore

final class ViewSettingsTests: XCTestCase {
    func testLegacyWorkspaceAndMalformedNewFieldsKeepTabsAndModes() throws {
        let json = #"{"left":{"paths":["/One","/Two"],"active":1,"modes":["details","large"],"columns":"broken"},"dualPane":false,"activeRight":false,"sidebarWidth":"bad","sidebar":{"expanded":"bad"},"paneFraction":null}"#
        let value = try JSONDecoder().decode(WorkspaceSession.self, from: Data(json.utf8))
        XCTAssertEqual(value.left.paths, ["/One", "/Two"]); XCTAssertEqual(value.left.active, 1)
        XCTAssertEqual(value.left.modes, ["details", "large"])
        XCTAssertEqual(PaneSession(paths: ["/valid", "/bad\0", "/" + String(repeating: "x", count: 5000)]).paths, ["/valid"])
        XCTAssertNil(value.left.columns); XCTAssertNil(value.sidebar); XCTAssertNil(value.sidebarWidth)
        let old = #"{"left":{"paths":["/One"],"active":0,"modes":[]},"dualPane":false,"activeRight":false}"#
        let legacy = try JSONDecoder().decode(WorkspaceSession.self, from: Data(old.utf8))
        XCTAssertNil(legacy.sidebar); XCTAssertNil(legacy.left.columns)
    }
    func testColumnsAreBoundedDeduplicatedAndNameCannotDisappear() {
        let values = ColumnSetting.sanitize([.init(id: "size", width: -50, visible: false), .init(id: "size", width: 700),
            .init(id: "unknown", width: 20), .init(id: "name", width: .nan, visible: false), .init(id: "created", width: .infinity)])
        XCTAssertEqual(values.map(\.id), ["size", "name", "created", "modified", "kind", "location"])
        XCTAssertEqual(values[0].width, 60); XCTAssertFalse(values[0].visible)
        XCTAssertEqual(values[1].width, 385); XCTAssertTrue(values[1].visible)
        XCTAssertTrue(values.allSatisfy { $0.width.isFinite && $0.width >= 60 && $0.width <= 1600 })
    }
    func testRoundTripRetainsIndependentPaneColumnsAndBoundedTreeState() throws {
        let expanded = (0..<300).map { SidebarExpansion(branch: "favorite:test", path: "/Root/\($0)") }
        let sidebar = SidebarSession(expanded: expanded + [.init(branch: "x", path: "relative")], selected: .init(branch: "favorite:test", path: "/Root/1"), selectedPath: "/Root/1")
        let session = WorkspaceSession(left: PaneSession(paths: ["/Root"], columns: [.init(id: "size", width: 222, visible: false)]),
            right: PaneSession(paths: ["/Other"], columns: [.init(id: "kind", width: 333)]), dualPane: true,
            sidebar: sidebar, sidebarWidth: 9000, paneFraction: -1)
        let decoded = try JSONDecoder().decode(WorkspaceSession.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(decoded, session); XCTAssertEqual(decoded.sidebar?.expanded.count, 256)
        XCTAssertEqual(decoded.sidebarWidth, 500); XCTAssertEqual(decoded.paneFraction, 0.2)
        XCTAssertEqual(decoded.left.columns?.first?.id, "size"); XCTAssertEqual(decoded.right?.columns?.first?.id, "kind")
        XCTAssertNil(WorkspaceSession(left: .init(paths: []), sidebarWidth: .infinity).sidebarWidth)
    }
    func testInvalidSelectionAndExpansionDoNotBecomeFilePaths() {
        let state = SidebarSession(expanded: [.init(branch: "unknown"), .init(branch: "overview"), .init(branch: "x", path: "\0")], selected: .init(branch: "x", path: "relative"), selectedPath: "https://example.com")
        XCTAssertEqual(state.expanded, [.init(branch: "overview")]); XCTAssertNil(state.selected); XCTAssertNil(state.selectedPath)
    }
}
