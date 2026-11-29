import AppKit

@MainActor
final class FileKeyRecorder: NSButton {
    private(set) var isRecording = false
    var onFinish: ((FileKeyChord?) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    init() {
        super.init(frame: .zero); bezelStyle = .rounded
        target = self; action = #selector(begin)
        setAccessibilityLabel(L10n.text("Record file command key"))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc func begin() {
        isRecording = true; title = L10n.text("Press shortcut…"); window?.makeFirstResponder(self)
    }
    func cancel() { if isRecording { isRecording = false; onFinish?(nil) } }
    func capture(_ event: NSEvent) {
        guard isRecording else { return }
        if event.keyCode == 53 { cancel(); return }
        isRecording = false; onFinish?(FileKeyChord(event: event))
    }
    override func keyDown(with event: NSEvent) { if isRecording { capture(event) } else { super.keyDown(with: event) } }
}

@MainActor
final class FileKeyboardSettingsView: NSView {
    let commandPicker = NSPopUpButton()
    let recorder = FileKeyRecorder()
    let legacyDelete = NSButton(checkboxWithTitle: L10n.text("Use Delete to go back (legacy)"), target: nil, action: nil)
    let status = NSTextField(wrappingLabelWithString: "")
    private let preferences: AppPreferences
    var selectedCommand: FileCommand { FileCommand.allCases[max(0, commandPicker.indexOfSelectedItem)] }
    init(preferences: AppPreferences) {
        self.preferences = preferences
        super.init(frame: NSRect(x: 0, y: 0, width: 590, height: 480))
        commandPicker.addItems(withTitles: FileCommand.allCases.map { L10n.text($0.title) })
        commandPicker.target = self; commandPicker.action = #selector(commandChanged)
        commandPicker.setAccessibilityLabel(L10n.text("File command"))
        recorder.onFinish = { [weak self] chord in self?.finish(chord) }
        legacyDelete.target = self; legacyDelete.action = #selector(deleteChanged)
        let reset = NSButton(title: L10n.text("Reset this key"), target: self, action: #selector(resetKey)); reset.bezelStyle = .rounded
        let resetAll = NSButton(title: L10n.text("Reset all file keys"), target: self, action: #selector(resetAllKeys)); resetAll.bezelStyle = .rounded
        let heading = NSTextField(labelWithString: L10n.text("File browsing keys")); heading.font = .systemFont(ofSize: 20, weight: .semibold)
        let note = NSTextField(wrappingLabelWithString: L10n.text("Keys apply only to the file list. Standard menu shortcuts remain available. Use an unused function key, Control plus a letter, or Command-Option plus a letter. Escape cancels recording."))
        note.font = .systemFont(ofSize: 12); note.textColor = .secondaryLabelColor
        let caution = NSTextField(wrappingLabelWithString: L10n.text("Delete moves selected files to Trash by default. It never permanently deletes them. Control-Option and typing keys are reserved. macOS may require Fn for function keys."))
        caution.font = .systemFont(ofSize: 12); caution.textColor = .secondaryLabelColor
        let controls = NSStackView(views: [recorder, reset]); controls.orientation = .horizontal; controls.spacing = 12
        status.font = .systemFont(ofSize: 12); status.setAccessibilityLabel(L10n.text("Key assignment status"))
        let stack = NSStackView(views: [heading, note, commandPicker, controls, legacyDelete, caution, resetAll, status])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28), stack.topAnchor.constraint(equalTo: topAnchor, constant: 25)])
        for child in stack.arrangedSubviews { child.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func refresh() {
        recorder.title = preferences.fileKeyMap.primary(selectedCommand).title
        legacyDelete.state = preferences.fileKeyMap.deleteGoesBack ? .on : .off
    }
    private func finish(_ chord: FileKeyChord?) {
        defer { refresh() }
        guard let chord else { status.stringValue = L10n.text("Key recording cancelled."); return }
        var map = preferences.fileKeyMap
        guard map.assign(chord, to: selectedCommand) else {
            status.stringValue = L10n.text("This key is reserved or already assigned. Your previous key is unchanged."); return
        }
        preferences.fileKeyMap = map
        status.stringValue = L10n.format("%@ is now %@.", L10n.text(selectedCommand.title), chord.title)
    }
    @objc private func commandChanged() { recorder.cancel(); refresh(); status.stringValue = "" }
    @objc private func deleteChanged() {
        var map = preferences.fileKeyMap; map.deleteGoesBack = legacyDelete.state == .on; preferences.fileKeyMap = map
    }
    @objc private func resetKey() {
        recorder.cancel(); var map = preferences.fileKeyMap; map.overrides.removeValue(forKey: selectedCommand.rawValue)
        preferences.fileKeyMap = map; refresh(); status.stringValue = L10n.text("File key restored to default.")
    }
    @objc private func resetAllKeys() {
        recorder.cancel(); preferences.fileKeyMap = FileKeyMap(); refresh(); status.stringValue = L10n.text("File keys restored to defaults.")
    }
}
