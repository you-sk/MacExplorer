import AppKit
import ExplorerCore

extension BrowserViewController {
    func applyColumnSettings() {
        guard !tableShowsContent else { return }
        applyingColumnSettings = true; defer { applyingColumnSettings = false }
        for (index, setting) in ColumnSetting.sanitize(columnSettings).enumerated() {
            let id = NSUserInterfaceItemIdentifier(setting.id)
            let current = table.column(withIdentifier: id)
            guard current >= 0 else { continue }
            if current != index { table.moveColumn(current, toColumn: index) }
            table.tableColumn(withIdentifier: id)?.width = setting.width
        }
        table.columnAutoresizingStyle = table.tableColumns.first?.identifier.rawValue == "name" ? .firstColumnOnlyAutoresizingStyle : .noColumnAutoresizing
    }
    func tableViewColumnDidResize(_ notification: Notification) { captureColumns() }
    func tableViewColumnDidMove(_ notification: Notification) { captureColumns() }
    func captureColumns() {
        guard !applyingColumnSettings, !tableShowsContent, isViewLoaded else { return }
        columnSettings = table.tableColumns.map { column in
            ColumnSetting(id: column.identifier.rawValue, width: column.width,
                          visible: columnSettings.first { $0.id == column.identifier.rawValue }?.visible ?? true)
        }
        columnsCustomized = true
        table.columnAutoresizingStyle = table.tableColumns.first?.identifier.rawValue == "name" ? .firstColumnOnlyAutoresizingStyle : .noColumnAutoresizing
        saveSession()
    }
    func columnMenu() -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        for column in table.tableColumns {
            let item = NSMenuItem(title: column.title, action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = column.identifier.rawValue
            item.state = columnSettings.first { $0.id == column.identifier.rawValue }?.visible == true ? .on : .off
            let requiredCreated = column.identifier.rawValue == "created" && (tab.sort.key == .created || tab.grouping.key == .created)
            if requiredCreated { item.state = .on }
            item.isEnabled = column.identifier.rawValue != "name" && !requiredCreated
            menu.addItem(item)
        }
        return menu
    }
    @objc func toggleColumn(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, id != "name",
              let index = columnSettings.firstIndex(where: { $0.id == id }) else { return }
        columnSettings[index].visible.toggle(); columnsCustomized = true
        configureTablePresentation(); saveSession()
    }
}
