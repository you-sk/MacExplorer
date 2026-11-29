import Foundation

public struct PaneSession: Codable, Equatable, Sendable {
    public var paths: [String]
    public var active: Int
    public var modes: [String]
    public var presentations: [TabPresentation]?
    public var columns: [ColumnSetting]?
    public init(paths: [String], active: Int = 0, modes: [String] = [], presentations: [TabPresentation]? = nil, columns: [ColumnSetting]? = nil) {
        let valid = Array(paths.enumerated().filter { $0.element.count <= 4096 && !$0.element.contains("\0") && BrowserLocation.restored($0.element) != nil }.prefix(20))
        self.columns = columns.map(ColumnSetting.sanitize)
        self.paths = valid.map(\.element)
        self.modes = valid.map { modes.indices.contains($0.offset) ? modes[$0.offset] : "" }
        self.presentations = presentations.map { values in valid.map { values.indices.contains($0.offset) ? values[$0.offset] : TabPresentation() } }
        self.active = valid.firstIndex(where: { $0.offset == active }) ?? min(max(active, 0), max(0, self.paths.count - 1))
    }
    private enum CodingKeys: String, CodingKey { case paths, active, modes, presentations, columns }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(paths: try c.decode([String].self, forKey: .paths),
                  active: (try? c.decode(Int.self, forKey: .active)) ?? 0,
                  modes: (try? c.decode([String].self, forKey: .modes)) ?? [],
                  presentations: try? c.decode([TabPresentation].self, forKey: .presentations),
                  columns: try? c.decode([ColumnSetting].self, forKey: .columns))
    }

    public var sanitized: Self { Self(paths: paths, active: active, modes: modes, presentations: presentations, columns: columns) }
}
public struct WorkspaceSession: Codable, Equatable, Sendable {
    public var left: PaneSession
    public var right: PaneSession?
    public var dualPane: Bool
    public var activeRight: Bool
    public var sidebar: SidebarSession?
    public var sidebarWidth: Double?
    public var paneFraction: Double?
    public init(left: PaneSession, right: PaneSession? = nil, dualPane: Bool = false, activeRight: Bool = false, sidebar: SidebarSession? = nil, sidebarWidth: Double? = nil, paneFraction: Double? = nil) {
        self.sidebar = sidebar?.sanitized
        self.sidebarWidth = sidebarWidth.flatMap { $0.isFinite ? min(500, max(165, $0)) : nil }
        self.paneFraction = paneFraction.flatMap { $0.isFinite ? min(0.8, max(0.2, $0)) : nil }
        self.left = left.sanitized; self.right = right?.sanitized
        self.dualPane = dualPane && right != nil; self.activeRight = activeRight && self.dualPane
    }
    private enum CodingKeys: String, CodingKey { case left, right, dualPane, activeRight, sidebar, sidebarWidth, paneFraction }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(left: try c.decode(PaneSession.self, forKey: .left),
                  right: try? c.decode(PaneSession.self, forKey: .right),
                  dualPane: (try? c.decode(Bool.self, forKey: .dualPane)) ?? false,
                  activeRight: (try? c.decode(Bool.self, forKey: .activeRight)) ?? false,
                  sidebar: try? c.decode(SidebarSession.self, forKey: .sidebar),
                  sidebarWidth: try? c.decode(Double.self, forKey: .sidebarWidth),
                  paneFraction: try? c.decode(Double.self, forKey: .paneFraction))
    }

    public var sanitized: Self { Self(left: left, right: right, dualPane: dualPane, activeRight: activeRight, sidebar: sidebar, sidebarWidth: sidebarWidth, paneFraction: paneFraction) }
}
