import AppKit
import ExplorerCore

@MainActor
final class RecoveryStorageController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let root: URL
    private let operations: FileOperationController
    private let showFolder: (URL) -> Void
    private let trash: @Sendable (URL) throws -> URL
    let table = NSTableView()
    let summary = NSTextField(wrappingLabelWithString: "")
    let details = NSTextView()
    let status = NSTextField(wrappingLabelWithString: "")
    let exportButton = NSButton(title: L10n.text("Export Selected Record…"), target: nil, action: nil)
    let organizeButton = NSButton(title: L10n.text("Move Verified Record to Trash…"), target: nil, action: nil)
    private let refreshButton = NSButton(title: L10n.text("Refresh"), target: nil, action: nil)
    private let closeButton = NSButton(title: L10n.text("Close"), target: nil, action: nil)
    private(set) var records: [RecoveryStorage.Record] = []
    private(set) var receipts: [String: RecoveryStorage.ExportReceipt] = [:]
    private(set) var task: Task<Void, Never>?
    private var loading = false
    private var unverifiedPaths: Set<String> = []
    var onClose: (() -> Void)?
    private var selected: RecoveryStorage.Record? { records.indices.contains(table.selectedRow) ? records[table.selectedRow] : nil }
    init(root: URL, operations: FileOperationController = .shared,
         trash: @escaping @Sendable (URL) throws -> URL = FileOperationEngine.systemTrash,
         showFolder: @escaping (URL) -> Void = { (NSApp.delegate as? AppDelegate)?.newWindow(urls: [$0]) }) {
        self.root = root; self.operations = operations; self.trash = trash; self.showFolder = showFolder
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        super.init(window: window); window.title = L10n.text("Recovery Storage")
        let view = NSView(); window.contentView = view
        summary.font = .systemFont(ofSize: 13, weight: .semibold)
        for (id, title, width) in [("operation", "Operation", 125.0), ("date", "Saved at", 180.0), ("state", "State", 350.0), ("size", "Logical size", 140.0)] {
            let column = NSTableColumn(identifier: .init(id)); column.title = L10n.text(title); column.width = width; table.addTableColumn(column)
        }
        table.autoresizingMask = [.width]; table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        status.maximumNumberOfLines = 2; status.lineBreakMode = .byTruncatingTail
        table.delegate = self; table.dataSource = self; table.rowHeight = 30; table.allowsEmptySelection = true
        table.setAccessibilityLabel(L10n.text("Saved recovery records"))
        let list = NSScrollView(); list.documentView = table; list.hasVerticalScroller = true; list.borderType = .bezelBorder
        details.frame = NSRect(x: 0, y: 0, width: 840, height: 220)
        details.isEditable = false; details.isSelectable = true; details.font = .systemFont(ofSize: 12)
        details.setAccessibilityLabel(L10n.text("Selected recovery record details"))
        let info = NSScrollView(); info.documentView = details; info.hasVerticalScroller = true; info.borderType = .bezelBorder
        details.isVerticallyResizable = true; details.isHorizontallyResizable = false; details.autoresizingMask = [.width]
        details.textContainer?.widthTracksTextView = true
        let note = NSTextField(wrappingLabelWithString: L10n.text("Sizes include saved files and record metadata, without following symbolic links. They are logical sizes, not disk space that will be freed. Refresh if storage changes."))
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        let show = NSButton(title: L10n.text("Show Recovery Storage"), target: self, action: #selector(showStorage)); show.bezelStyle = .rounded
        for (button, action) in [(exportButton, #selector(chooseExport)), (organizeButton, #selector(confirmOrganization)), (refreshButton, #selector(reload)), (closeButton, #selector(closeReview))] {
            button.target = self; button.action = action; button.bezelStyle = .rounded
        }
        let buttons = NSStackView(views: [exportButton, organizeButton, show, refreshButton, closeButton]); buttons.spacing = 8
        let stack = NSStackView(views: [summary, list, note, info, status, buttons]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        view.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 18), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),
            list.heightAnchor.constraint(equalToConstant: 175), info.heightAnchor.constraint(greaterThanOrEqualToConstant: 180)])
        for child in stack.arrangedSubviews { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        operations.notifications.addObserver(self, selector: #selector(updateButtons), name: FileOperationController.changed, object: nil)
        reload()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func numberOfRows(in tableView: NSTableView) -> Int { records.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let record = records[row], strings = RecoveryStoragePresentation()
        let text: String
        switch tableColumn?.identifier.rawValue {
        case "operation": text = record.isAuxiliary ? L10n.text("Finder metadata") : record.entry.map { OperationPresentation().title($0.operation) } ?? L10n.text("Unreadable record")
        case "date": text = record.entry.map { $0.created.formatted(date: .abbreviated, time: .shortened) } ?? L10n.text("Unknown")
        case "size": text = strings.size(unverifiedPaths.contains(record.directory.path) ? nil : record.bytes)
        default: text = unverifiedPaths.contains(record.directory.path) ? L10n.text("Needs review") : strings.state(record)
        }
        let field = NSTextField(labelWithString: text); field.lineBreakMode = .byTruncatingTail; field.toolTip = text; return field
    }
    func tableViewSelectionDidChange(_ notification: Notification) { updateDetails() }
    private func updateDetails() {
        details.string = selected.map { RecoveryStoragePresentation().detail($0, receipt: receipts[$0.directory.path]) } ?? L10n.text("Select a recovery record to inspect it.")
        if !status.stringValue.isEmpty { details.string += "\n\n" + status.stringValue }
        status.toolTip = status.stringValue
        updateButtons()
    }
    @objc private func updateButtons() {
        let available = !loading && !operations.busy
        exportButton.isEnabled = available && selected.map { $0.canExport && !unverifiedPaths.contains($0.directory.path) } == true
        organizeButton.isEnabled = available && selected.map { receipts[$0.directory.path] != nil && $0.canExport && !unverifiedPaths.contains($0.directory.path) } == true
        refreshButton.isEnabled = available; closeButton.isEnabled = !loading && !operations.recoveryBusy
    }
    private func updateSummary() {
        var total: Int64? = 0
        for bytes in records.compactMap(\.bytes) {
            if let sum = total { let (value, overflow) = sum.addingReportingOverflow(bytes); total = overflow ? nil : value }
        }
        if !unverifiedPaths.isEmpty || records.contains(where: { $0.bytes == nil }) { total = nil }
        summary.stringValue = L10n.format("%ld records · measured logical size %@", records.filter { !$0.isAuxiliary }.count, RecoveryStoragePresentation().size(total))
        let auxiliary = records.filter(\.isAuxiliary).count
        if auxiliary > 0 { summary.stringValue += " · " + L10n.format("%ld auxiliary items included", auxiliary) }
        if total == nil || records.contains(where: { $0.bytes == nil }) { summary.stringValue += " · " + L10n.text("Some sizes are unknown") }
    }
    private func invalidate(_ record: RecoveryStorage.Record) {
        unverifiedPaths.insert(record.directory.path)
        if let row = records.firstIndex(where: { $0.directory == record.directory }) {
            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        }
        updateSummary()
    }
    @objc func reload() {
        guard !loading else { return }; receipts.removeAll(); unverifiedPaths.removeAll(); loading = true; status.stringValue = L10n.text("Checking recovery files…"); updateDetails()
        let root = root, selectedPath = selected?.directory.path
        task = Task { [weak self] in
            let result = await Task.detached { Result { try RecoveryStorage.records(in: root) } }.value
            guard let self else { return }; self.loading = false
            switch result {
            case .success(let records):
                self.records = records; self.table.reloadData()
                self.updateSummary()
                if let row = records.firstIndex(where: { $0.directory.path == selectedPath }) ?? records.firstIndex(where: \.canExport) ?? records.indices.first { self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
                self.status.stringValue = records.isEmpty ? L10n.text("No saved records were found. Missing or offline storage is not a completed operation.") : L10n.text("Export and verify a record before organizing it. No automatic deletion.")
            case .failure(let error):
                self.records = []; self.table.reloadData(); self.summary.stringValue = L10n.text("Recovery Storage Needs Review")
                self.status.stringValue = OperationPresentation().error(error)
            }
            self.updateDetails()
        }
    }
    @objc private func chooseExport() {
        guard exportButton.isEnabled, let record = selected, let window else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = L10n.text("Choose where to create a new recovery folder.")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let parent = panel.url else { return }
            Task { @MainActor in self?.export(record: record, to: parent) }
        }
    }
    func export(record: RecoveryStorage.Record, to parent: URL) {
        guard !loading, record.canExport, operations.beginRecoveryWork() else { return }
        loading = true; status.stringValue = L10n.text("Checking recovery files…"); updateDetails(); let root = root
        task = Task { [self] in
            let result = await Task.detached { Result { try RecoveryStorage.export(record: record.directory, in: root, to: parent) } }.value
            self.loading = false
            switch result {
            case .success(let receipt):
                self.receipts[record.directory.path] = receipt
                if let row = self.records.firstIndex(where: { $0.directory == record.directory }) {
                    self.records[row] = receipt.record
                    self.table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<self.table.numberOfColumns))
                    self.updateSummary()
                }
                self.status.stringValue = L10n.text("Recovery export verified. Original locations were not changed.") + "\n" + receipt.exportDirectory.path
                self.showFolder(receipt.exportDirectory)
            case .failure(let error): self.receipts.removeValue(forKey: record.directory.path); self.invalidate(record); self.status.stringValue = OperationPresentation().error(error)
            }
            self.operations.endRecoveryWork(status: self.status.stringValue); self.updateDetails()
        }
    }
    @objc private func confirmOrganization() {
        guard organizeButton.isEnabled, let record = selected, let receipt = receipts[record.directory.path], let window else { return }
        let alert = RecoveryStoragePresentation().confirmation(record, receipt: receipt)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn else { return }
            Task { @MainActor in self?.organize(record: record, receipt: receipt) }
        }
    }
    func organize(record: RecoveryStorage.Record, receipt: RecoveryStorage.ExportReceipt) {
        guard record.directory.standardizedFileURL == receipt.recordDirectory.standardizedFileURL,
              !loading, operations.beginRecoveryWork() else { return }; loading = true; status.stringValue = L10n.text("Checking recovery files…"); updateDetails(); let trash = trash
        task = Task { [self] in
            let result = await Task.detached { Result { try RecoveryStorage.moveToTrash(receipt, trash: trash) } }.value
            self.loading = false; self.receipts.removeValue(forKey: record.directory.path)
            switch result {
            case .success(let parked):
                self.records.removeAll { $0.directory == record.directory }; self.table.reloadData(); self.updateSummary()
                self.status.stringValue = L10n.text("Recovery record moved to Trash. The verified export was kept.") + "\n" + parked.path
            case .failure(let error): self.invalidate(record); self.status.stringValue = OperationPresentation().error(error)
            }
            self.operations.endRecoveryWork(status: self.status.stringValue); self.updateDetails()
        }
    }
    @objc private func showStorage() { showFolder(root) }
    @objc private func closeReview() {
        guard !loading, !operations.recoveryBusy else { return }
        if let window, let parent = window.sheetParent { parent.endSheet(window); window.orderOut(nil) }
        onClose?()
    }
}
