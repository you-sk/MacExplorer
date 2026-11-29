import AppKit
import ExplorerCore

@MainActor
final class FolderNode: NSObject {
    let title: String
    let identity: SidebarNodeID
    let url: URL?
    let symbol: String
    let section: Bool
    var favoriteID: UUID?
    var finderColors = FinderColorSummary()
    var children: [FolderNode]?
    var loading: Task<[FileItem], Error>?
    lazy var placeholder = FolderNode(title: L10n.text("Loading…"), url: nil, symbol: "", section: false, children: [])
    init(title: String, url: URL?, symbol: String = "folder", section: Bool = false, children: [FolderNode]? = nil, identity: SidebarNodeID? = nil, branch: String = "standalone") {
        self.identity = identity ?? url.map { SidebarNodeID(branch: branch, url: $0) } ?? SidebarNodeID(branch: UUID().uuidString)
        self.title = title; self.url = url; self.symbol = symbol; self.section = section; self.children = children
    }
}

@MainActor
final class FolderSidebar: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let outline = FolderOutlineView()
    var onStateChanged: (() -> Void)?
    var onNavigate: ((URL) -> Void)?
    var onNewTab: ((URL) -> Void)?
    var onOtherPane: ((URL) -> Void)?
    var showHidden = false
    private var roots: [FolderNode] = []
    private var syncing = false
    private(set) var syncTask: Task<Void, Never>?
    private var generation = UUID()
    private(set) var state = SidebarState()
    private var request = UUID()
    private var needsReveal = false
    private var collapsing = 0
    private let listFolders: @Sendable (URL) async throws -> [FileItem]
    private var storageIdentity: [String] = []
    private let sources: SidebarSources
    private let notifications: NotificationCenter
    init(sources: SidebarSources = .system, notifications: NotificationCenter = .default,
         listFolders: @escaping @Sendable (URL) async throws -> [FileItem] = { url in
             let worker = Task.detached(priority: .utility) { try FileSystem.listFolders(url) }
             return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
         }) {
        self.sources = sources; self.notifications = notifications; self.listFolders = listFolders
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let surface = Surface(); surface.color = Palette.sidebar; view = surface
        let scroll = NSScrollView(); scroll.drawsBackground = false
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        outline.backgroundColor = Palette.sidebar; outline.headerView = nil
        outline.rowHeight = 29; outline.intercellSpacing = NSSize(width: 0, height: 2)
        outline.indentationPerLevel = 13
        outline.style = .plain
        outline.autoresizesOutlineColumn = false
        outline.autoresizingMask = [.width]; outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.floatsGroupRows = false
        outline.allowsEmptySelection = true
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder")); column.width = 215
        outline.addTableColumn(column); outline.outlineTableColumn = column
        outline.dataSource = self; outline.delegate = self
        outline.onTreeKey = { [weak self] in self?.handleTreeKey($0) }
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        outline.setAccessibilityLabel(L10n.text("Folder tree"))
        let menu = NSMenu(); menu.delegate = self; outline.menu = menu
        scroll.documentView = outline
        scroll.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        rebuild()
        notifications.addObserver(self, selector: #selector(favoritesChanged), name: FavoriteStore.changed, object: nil)
        notifications.addObserver(self, selector: #selector(volumesChanged), name: StorageStore.changed, object: nil)
        sources.refresh()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if let scroll = outline.enclosingScrollView { outline.tableColumns.first?.width = max(100, scroll.contentSize.width - 2) }
    }
    @objc private func favoritesChanged() { rebuild() }
    @objc private func volumesChanged() {
        let identity = sources.locations().map { $0.id + $0.title + $0.kind.rawValue }
        guard identity != storageIdentity else { return }; storageIdentity = identity
        rebuild()
    }

    func rebuild() {
        generation = UUID(); syncTask?.cancel(); cancelLoads(roots)
        let pins = sources.favorites().map { favorite in
            let node = FolderNode(title: favorite.name, url: favorite.url, symbol: favoriteSymbol(favorite.url), branch: "favorite:\(favorite.id)")
            node.favoriteID = favorite.id; return node
        }
        let locations = sources.locations()
        var devices = locations.filter { !$0.isNetworkLocation }.map {
            FolderNode(title: $0.title, url: $0.url, symbol: $0.kind == .internalDrive ? "internaldrive" : "externaldrive", branch: "volume:" + $0.id)
        }
        if sources.showsStartupDisk && !devices.contains(where: { $0.url?.path == "/" }) {
            devices.insert(FolderNode(title: "Macintosh HD", url: URL(fileURLWithPath: "/"), symbol: "internaldrive", branch: "volume:/"), at: 0)
        }
        let networks = locations.filter(\.isNetworkLocation).map {
            FolderNode(title: $0.title, url: $0.url, symbol: $0.kind == .network ? "network" : "cloud.fill", branch: "network:" + $0.id)
        }
        roots = [FolderNode(title: L10n.text("Favorites"), url: nil, section: true, children: pins, identity: .favorites),
                 FolderNode(title: L10n.text("This Mac"), url: BrowserLocation.thisMac, symbol: "desktopcomputer", children: devices, identity: .overview)]
        if !networks.isEmpty { roots.append(FolderNode(title: L10n.text("Network locations"), url: nil, section: true, children: networks, identity: .network)) }
        mutateOutline { outline.reloadData() }
        scheduleRestore()
        let colorGeneration = generation
        let colorNodes = roots.flatMap { $0.children ?? [] }.filter { $0.url?.isFileURL == true }
        let urls = colorNodes.compactMap(\.url)
        Task { [weak self] in
            let summaries = await Task.detached(priority: .utility) { urls.map { FinderColors.summary(at: $0) } }.value
            guard let self, self.generation == colorGeneration else { return }
            for (node, summary) in zip(colorNodes, summaries) { node.finderColors = summary; self.outline.reloadItem(node) }
        }
    }

    /// Explicit navigation reveals a new path. Repeated synchronization of the
    /// same path must not reopen an ancestor the user deliberately collapsed.
    func sync(to url: URL) {
        if state.selectedURL.map(SidebarNodeID.path) != SidebarNodeID.path(url) {
            state.selectedURL = url
            state.selectedNode = nil
            needsReveal = true
        }
        scheduleRestore()
    }

    func restore(_ session: SidebarSession?) {
        guard let session = session?.sanitized else { return }
        state.expanded = Set(session.expanded.map { SidebarNodeID(branch: $0.branch, path: $0.path) })
        state.selectedNode = session.selected.map { SidebarNodeID(branch: $0.branch, path: $0.path) }
        state.selectedURL = session.selectedPath.flatMap(BrowserLocation.restored)
        needsReveal = false
    }

    func suspend() {
        generation = UUID(); syncTask?.cancel(); cancelLoads(roots)
    }
    private func cancelLoads(_ nodes: [FolderNode]) {
        for node in nodes { node.loading?.cancel(); cancelLoads(node.children ?? []) }
    }
    private func mutateOutline(_ action: () -> Void) {
        let previous = syncing; syncing = true
        defer { syncing = previous }
        action()
    }
    private func current(_ generation: UUID, _ request: UUID) -> Bool {
        !Task.isCancelled && self.generation == generation && self.request == request
    }
    private func contains(_ parent: URL, _ child: URL) -> Bool {
        let a = SidebarNodeID.path(parent), b = SidebarNodeID.path(child)
        return a == b || (parent.isFileURL && child.isFileURL && (a == "/" || b.hasPrefix(a + "/")))
    }
    private func selectionRoot(_ url: URL) -> FolderNode? {
        let entries = roots + roots.flatMap { $0.children ?? [] }
        let candidates = entries.filter { $0.url.map { contains($0, url) } == true }
        if let previous = state.selectedNode, let same = candidates.first(where: { $0.identity.branch == previous.branch }) { return same }
        return candidates.sorted { SidebarNodeID.path($0.url!).count > SidebarNodeID.path($1.url!).count }.first
    }
    private func scheduleRestore() {
        syncTask?.cancel(); request = UUID()
        let generation = generation, request = request
        syncTask = Task { [weak self] in
            guard let self, self.current(generation, request) else { return }
            let scrollToSelection = self.needsReveal
            if let url = self.state.selectedURL, let root = self.selectionRoot(url) {
                self.state.selectedNode = root.url.map(SidebarNodeID.path) == SidebarNodeID.path(url)
                    ? root.identity : SidebarNodeID(branch: root.identity.branch, url: url)
                if self.needsReveal {
                    if let container = self.roots.first(where: { $0.children?.contains(where: { $0 === root }) == true }) {
                        self.state.expanded.insert(container.identity)
                    }
                    await self.reveal(url, from: root, generation: generation, request: request)
                    guard self.current(generation, request) else { return }
                    self.needsReveal = false
                }
            }
            for root in self.roots {
                await self.restoreExpanded(root, generation: generation, request: request)
                guard self.current(generation, request) else { return }
            }
            self.restoreSelection()
            self.onStateChanged?()
            if scrollToSelection, self.outline.selectedRow >= 0 { self.outline.scrollRowToVisible(self.outline.selectedRow) }
        }
    }
    /// Add only a selected hidden ancestor; never expose unrelated hidden items.
    private func selectedChild(_ node: FolderNode, generation: UUID, request: UUID) async -> FolderNode? {
        guard let parent = node.url, parent.isFileURL, let selected = state.selectedURL,
              state.selectedNode?.branch == node.identity.branch, contains(parent, selected),
              SidebarNodeID.path(parent) != SidebarNodeID.path(selected) else { return nil }
        let parentParts = parent.standardizedFileURL.pathComponents
        let parts = selected.standardizedFileURL.pathComponents
        guard parts.count > parentParts.count else { return nil }
        let part = parts[parentParts.count]
        if let child = node.children?.first(where: { $0.url?.lastPathComponent == part }) { return child }
        let candidate = parent.appendingPathComponent(part, isDirectory: true)
        let exists = await Task.detached(priority: .utility) { (try? FileSystem.validateDirectory(candidate)) != nil }.value
        guard current(generation, request), exists else { return nil }
        let child = FolderNode(title: part, url: candidate, branch: node.identity.branch)
        node.children = ((node.children ?? []).filter { $0.url != nil } + [child])
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        mutateOutline { outline.reloadItem(node, reloadChildren: true) }
        return child
    }
    private func reveal(_ url: URL, from root: FolderNode, generation: UUID, request: UUID) async {
        var node = root
        while current(generation, request), let location = node.url, SidebarNodeID.path(location) != SidebarNodeID.path(url) {
            await loadChildren(node)
            guard current(generation, request) else { return }
            let child = await selectedChild(node, generation: generation, request: request)
            guard current(generation, request), let child else { return }
            state.expanded.insert(node.identity)
            mutateOutline { outline.expandItem(node) }
            node = child
        }
    }
    private func restoreExpanded(_ node: FolderNode, generation: UUID, request: UUID) async {
        guard current(generation, request), state.expanded.contains(node.identity) else { return }
        await loadChildren(node)
        guard current(generation, request), state.expanded.contains(node.identity) else { return }
        _ = await selectedChild(node, generation: generation, request: request)
        guard current(generation, request), state.expanded.contains(node.identity) else { return }
        mutateOutline { outline.expandItem(node) }
        for child in node.children ?? [] {
            await restoreExpanded(child, generation: generation, request: request)
            guard current(generation, request) else { return }
        }
    }
    private func restoreSelection() {
        func find(_ nodes: [FolderNode], _ id: SidebarNodeID) -> FolderNode? {
            for node in nodes {
                if node.identity == id { return node }
                if let match = find(node.children ?? [], id) { return match }
            }
            return nil
        }
        let row = state.selectedNode.flatMap { find(roots, $0) }.map { outline.row(forItem: $0) } ?? -1
        mutateOutline {
            if row >= 0 { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
            else { outline.deselectAll(nil) }
        }
    }

    private func loadChildren(_ node: FolderNode) async {
        guard node.children == nil, let url = node.url, url.isFileURL else { return }
        if node.loading == nil {
            let list = listFolders
            node.loading = Task { try await list(url) }
        }
        let generation = self.generation
        let children: [FileItem]
        let loading = node.loading!
        do { children = try await loading.value }
        catch {
            guard self.generation == generation else { return }
            node.children = [FolderNode(title: L10n.text("Cannot read folder"), url: nil, symbol: "lock", children: [])]
            node.loading = nil; mutateOutline { outline.reloadItem(node, reloadChildren: true) }; return
        }
        guard self.generation == generation, node.children == nil else { return }
        node.children = FileSort().apply(to: children, showHidden: showHidden).map {
            let child = FolderNode(title: $0.name, url: $0.url, symbol: "folder", branch: node.identity.branch)
            child.finderColors = $0.finderColors; return child
        }
        node.loading = nil
        mutateOutline { outline.reloadItem(node, reloadChildren: true) }
    }

    private func favoriteSymbol(_ url: URL) -> String {
        if DemoData.active, url == DemoData.root { return "house.fill" }
        if url == FileManager.default.homeDirectoryForCurrentUser { return "house.fill" }
        return ["Desktop": "desktopcomputer", "Downloads": "arrow.down.circle.fill", "Documents": "doc.text.fill", "Pictures": "photo.fill", "Music": "music.note", "Movies": "film.fill"][url.lastPathComponent] ?? "folder.fill"
    }
    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { SidebarRowView() }
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? FolderNode else { return roots.count }
        return node.children?.count ?? 1
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? FolderNode else { return false }
        return node.children.map { !$0.isEmpty } ?? (node.url != nil)
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? FolderNode else { return roots[index] }
        if let children = node.children { return children[index] }
        return node.placeholder
    }
    private func handleTreeKey(_ code: UInt16) {
        let row = outline.selectedRow
        let node = row >= 0 ? outline.item(atRow: row) as? FolderNode : nil
        func select(_ target: FolderNode) {
            let index = outline.row(forItem: target)
            guard index >= 0, target.url != nil else { return }
            outline.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            outline.scrollRowToVisible(index)
        }
        if code == 125 || code == 126 {
            let step = code == 125 ? 1 : -1
            var next = row < 0 ? (step == 1 ? 0 : outline.numberOfRows - 1) : row + step
            while next >= 0 && next < outline.numberOfRows {
                if let target = outline.item(atRow: next) as? FolderNode, target.url != nil { select(target); break }
                next += step
            }
            return
        }
        guard let node else { return }
        switch code {
        case 124:
            if !outline.isItemExpanded(node) { outline.expandItem(node) }
            else if let child = node.children?.first(where: { $0.url != nil }) { select(child) }
        case 123:
            if outline.isItemExpanded(node) { outline.collapseItem(node) }
            else if let parent = outline.parent(forItem: node) as? FolderNode { select(parent) }
        case 36, 76:
            if let url = node.url { onNavigate?(url) }
        default: break
        }
    }
    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !syncing, let node = notification.userInfo?["NSObject"] as? FolderNode else { return }
        state.expanded.insert(node.identity); onStateChanged?(); scheduleRestore()
    }
    func outlineViewItemWillCollapse(_ notification: Notification) {
        guard !syncing, let node = notification.userInfo?["NSObject"] as? FolderNode else { return }
        // AppKit also collapses descendants when their ancestor is closed.
        // Keep their remembered state so reopening the ancestor restores them.
        if collapsing == 0 { state.expanded.remove(node.identity); onStateChanged?() }
        collapsing += 1; needsReveal = false; syncTask?.cancel()
    }
    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !syncing else { return }
        collapsing = max(0, collapsing - 1)
        guard collapsing == 0 else { return }
        restoreSelection(); scheduleRestore()
    }
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { (item as? FolderNode)?.section == true }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { (item as? FolderNode)?.url != nil }
    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat { (item as? FolderNode)?.section == true ? 33 : 29 }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FolderNode else { return nil }
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: node.title); label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: node.section ? 11 : 12, weight: node.section ? .semibold : .regular)
        label.textColor = node.section || node.url == nil ? .secondaryLabelColor : .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false; cell.textField = label; cell.addSubview(label)
        let leading: NSLayoutXAxisAnchor
        if !node.section {
            let image = NSImageView(image: Palette.symbol(node.symbol) ?? NSImage()); image.translatesAutoresizingMaskIntoConstraints = false
            image.contentTintColor = node.symbol.hasPrefix("folder") ? .systemYellow : node.favoriteID != nil ? (node.symbol == "house.fill" ? .systemOrange : .systemBlue) : .secondaryLabelColor
            if let color = node.finderColors.colors.first { image.contentTintColor = FileColors.color(color) }
            cell.imageView = image; cell.addSubview(image)
            NSLayoutConstraint.activate([image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), image.centerYAnchor.constraint(equalTo: cell.centerYAnchor), image.widthAnchor.constraint(equalToConstant: 17), image.heightAnchor.constraint(equalToConstant: 17)])
            leading = image.trailingAnchor
        } else { leading = cell.leadingAnchor }
        if node.favoriteID != nil {
            let pin = NSImageView(image: Palette.symbol("pin.fill", size: 9) ?? NSImage()); pin.contentTintColor = .tertiaryLabelColor
            cell.addSubview(pin); pin.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([pin.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8), pin.centerYAnchor.constraint(equalTo: cell.centerYAnchor), pin.widthAnchor.constraint(equalToConstant: 10), pin.heightAnchor.constraint(equalToConstant: 12)])
        }
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: leading, constant: 8), label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: node.favoriteID == nil ? -5 : -24), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        cell.toolTip = [node.url?.path ?? "", FileColors.description(node.finderColors)].filter { !$0.isEmpty }.joined(separator: "\n")
        return cell
    }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !syncing, collapsing == 0, let node = outline.item(atRow: outline.selectedRow) as? FolderNode, let url = node.url else { return }
        let changed = state.selectedURL.map(SidebarNodeID.path) != SidebarNodeID.path(url)
        state.selectedURL = url; state.selectedNode = node.identity; needsReveal = false
        scheduleRestore()
        if changed { onNavigate?(url) }
    }
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard !FileOperationController.shared.busy, let url = (item as? FolderNode)?.url, url.isFileURL else { return nil }
        return url as NSURL
    }
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard view.window?.attachedSheet == nil, let node = item as? FolderNode, let url = node.url, url.isFileURL else { return [] }
        outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return FileDrag.operation(info, to: url)
    }
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let url = (item as? FolderNode)?.url, url.isFileURL else { return false }
        return FileDrag.accept(info, to: url, window: view.window)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        ContextMenu.configure(menu)
        let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
        guard let node = outline.item(atRow: row) as? FolderNode, let url = node.url else { return }
        func add(_ title: String, _ action: Selector, value: Any, enabled: Bool = true, symbol: String = "folder") {
            let item = NSMenuItem(title: L10n.text(title), action: action, keyEquivalent: "")
            item.target = self; item.representedObject = value; item.isEnabled = enabled
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title); menu.addItem(item)
        }
        add("Open in New Tab", #selector(openNodeInTab(_:)), value: url)
        add("Open in Other Pane", #selector(openNodeInOtherPane(_:)), value: url)
        guard url.isFileURL else { return }
        menu.addItem(ContextMenu.item("Open in New Window", symbol: "macwindow.badge.plus") { (NSApp.delegate as? AppDelegate)?.newWindow(urls: [url]) })
        if let window = view.window { menu.addItem(FileColorMenu.shared.item(urls: [url], summaries: [node.finderColors], window: window)) }
        menu.addItem(.separator())
        add(FavoriteStore.shared.favorites.contains(url) ? "Unpin from Favorites" : "Pin to Favorites", #selector(pinNode(_:)), value: url, symbol: "pin")
        menu.addItem(ContextMenu.item("Copy as Path", symbol: "link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url.path, forType: .string) })
        menu.addItem(.separator())
        menu.addItem(ExternalApplications.terminalItem(folder: url, window: view.window))
        menu.addItem(.separator())
        menu.addItem(ContextMenu.item("Compress to ZIP", symbol: "doc.zipper", enabled: !FileOperationController.shared.busy) { [weak self] in
            guard let window = self?.view.window else { return }
            FileOperationController.shared.run(.compress([url], to: url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".zip")), window: window)
        })
        menu.addItem(FileProperties.item(urls: [url], window: view.window))
        if let id = node.favoriteID, let index = FavoriteStore.shared.favorites.items.firstIndex(where: { $0.id == id }) {
            menu.addItem(.separator())
            add("Move Favorite Up", #selector(favoriteUp(_:)), value: id, enabled: index > 0)
            add("Move Favorite Down", #selector(favoriteDown(_:)), value: id, enabled: index + 1 < FavoriteStore.shared.favorites.items.count)
        }
    }
    @objc private func pinNode(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { FavoriteStore.shared.toggle(url) } }
    @objc private func favoriteUp(_ sender: NSMenuItem) { if let id = sender.representedObject as? UUID { FavoriteStore.shared.move(id, by: -1) } }
    @objc private func favoriteDown(_ sender: NSMenuItem) { if let id = sender.representedObject as? UUID { FavoriteStore.shared.move(id, by: 1) } }
    @objc private func openNodeInTab(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { onNewTab?(url) } }
    @objc private func openNodeInOtherPane(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { onOtherPane?(url) } }
}
