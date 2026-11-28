import AppKit

/// Commands are stable persistence IDs, independent of menus and view classes.
enum FileCommand: String, CaseIterable, Codable, Sendable {
    case open, rename, copy, cut, paste, trash, selectAll, newFolder, undo, back, forward, up, refresh, preview
    var title: String {
        switch self {
        case .open: "Open"
        case .rename: "Rename…"
        case .copy: "Copy"
        case .cut: "Cut"
        case .paste: "Paste"
        case .trash: "Move to Trash"
        case .selectAll: "Select All"
        case .newFolder: "New Folder…"
        case .undo: "Undo"
        case .back: "Back"
        case .forward: "Forward"
        case .up: "Parent Folder"
        case .refresh: "Refresh"
        case .preview: "Quick Look"
        }
    }
    var fileAction: FileAction? {
        switch self {
        case .rename: .rename
        case .copy: .copy
        case .cut: .cut
        case .paste: .paste
        case .trash: .trash
        case .newFolder: .newFolder
        case .undo: .undo
        default: nil
        }
    }
    var isNavigation: Bool { [.back, .forward, .up, .refresh].contains(self) }
}

struct FileKeyChord: Codable, Equatable, Sendable {
    let keyCode: UInt16
    let modifiers: UInt
    let label: String
    static let modifierMask: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    init(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = [], _ label: String) {
        self.keyCode = keyCode; modifiers = flags.intersection(Self.modifierMask).rawValue; self.label = label
    }
    init(event: NSEvent) {
        self.init(event.keyCode, event.modifierFlags, Self.keyLabel(event))
    }
    func matches(_ event: NSEvent) -> Bool {
        keyCode == event.keyCode && modifiers == event.modifierFlags.intersection(Self.modifierMask).rawValue
    }
    func sameKey(as other: Self) -> Bool { keyCode == other.keyCode && modifiers == other.modifiers }
    var title: String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + label
    }
    var menuEquivalent: String {
        let codes: [UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
        if let index = codes.firstIndex(of: keyCode) { return String(UnicodeScalar(0xF704 + index)!) }
        return label.count == 1 ? label.lowercased() : ""
    }
    private static func keyLabel(_ event: NSEvent) -> String {
        switch event.keyCode {
        case 36: return "Return"
        case 76: return "Enter"
        case 51: return "Delete"
        case 117: return "⌦"
        case 49: return "Space"
        case 123: return "←"
        case 124: return "→"
        case 126: return "↑"
        default:
            if let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first,
               scalar.value >= 0xF704, scalar.value <= 0xF717 { return "F\(scalar.value - 0xF704 + 1)" }
            return (event.charactersIgnoringModifiers ?? "").uppercased()
        }
    }
}

struct FileKeyMap: Codable, Equatable, Sendable {
    var overrides: [String: FileKeyChord] = [:]
    var deleteGoesBack = false
    static let defaults: [FileCommand: FileKeyChord] = [
        .open: .init(36, [], "Return"), .rename: .init(120, [], "F2"),
        .copy: .init(8, .command, "C"), .cut: .init(7, .command, "X"), .paste: .init(9, .command, "V"),
        .trash: .init(51, [], "Delete"), .selectAll: .init(0, .command, "A"),
        .newFolder: .init(45, [.command, .shift], "N"), .undo: .init(6, .command, "Z"),
        .back: .init(123, .option, "←"), .forward: .init(124, .option, "→"), .up: .init(126, .option, "↑"),
        .refresh: .init(96, [], "F5"), .preview: .init(49, [], "Space")
    ]
    /// Conventional menu shortcuts remain available even after changing a primary key.
    static let aliases: [FileCommand: [FileKeyChord]] = [
        .open: [.init(76, [], "Enter")], .copy: [.init(8, .control, "C")], .cut: [.init(7, .control, "X")],
        .paste: [.init(9, .control, "V")], .undo: [.init(6, .control, "Z")], .selectAll: [.init(0, .control, "A")],
        .trash: [.init(117, [], "⌦"), .init(51, .command, "Delete")],
        .newFolder: [.init(45, [.control, .shift], "N")], .back: [.init(33, .command, "[")],
        .forward: [.init(30, .command, "]")], .up: [.init(126, .command, "↑")], .refresh: [.init(15, .command, "R")]
    ]
    static func fixedAliases(_ command: FileCommand) -> [FileKeyChord] {
        let primary = defaults[command]!
        return (aliases[command] ?? []) + (NSEvent.ModifierFlags(rawValue: primary.modifiers).contains(.command) ? [primary] : [])
    }
    func primary(_ command: FileCommand) -> FileKeyChord { overrides[command.rawValue] ?? Self.defaults[command]! }
    func hint(_ command: FileCommand) -> String {
        var keys = [primary(command)] + Self.fixedAliases(command)
        if deleteGoesBack, command == .trash { keys.removeAll { $0.sameKey(as: .init(51, [], "Delete")) } }
        if deleteGoesBack, command == .back { keys.insert(.init(51, [], "Delete"), at: 0) }
        var seen: Set<String> = []
        return keys.filter { seen.insert("\($0.keyCode):\($0.modifiers)").inserted }.map(\.title).joined(separator: " / ")
    }
    func command(for event: NSEvent) -> FileCommand? {
        if deleteGoesBack, FileKeyChord(51, [], "Delete").matches(event) { return .back }
        return FileCommand.allCases.first { primary($0).matches(event) || Self.fixedAliases($0).contains { $0.matches(event) } }
    }
    /// Consume replaced primary keys before AppKit can invoke an obsolete menu equivalent.
    func manages(_ event: NSEvent) -> Bool {
        command(for: event) != nil || Self.defaults.values.contains { $0.matches(event) }
    }
    func canAssign(_ chord: FileKeyChord, to command: FileCommand) -> Bool {
        guard chord.keyCode < 128, chord.modifiers & ~FileKeyChord.modifierMask.rawValue == 0,
              !chord.label.isEmpty, chord.label.count <= 16 else { return false }
        // Never shadow another command, including its default/alias after remapping.
        for other in FileCommand.allCases where other != command {
            if primary(other).sameKey(as: chord) || Self.defaults[other]!.sameKey(as: chord)
                || (Self.aliases[other] ?? []).contains(where: { $0.sameKey(as: chord) }) { return false }
        }
        if Self.defaults[command]!.sameKey(as: chord) || (Self.aliases[command] ?? []).contains(where: { $0.sameKey(as: chord) }) { return true }
        let flags = NSEvent.ModifierFlags(rawValue: chord.modifiers)
        // Reserve typing, arrows/Tab/Escape, VO Control-Option and native menu chords.
        let functionKeys: Set<UInt16> = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
        if flags.isEmpty { return functionKeys.contains(chord.keyCode) }
        let safeModifiers = flags == .control || flags == [.control, .shift] || flags == [.command, .option] || flags == [.command, .option, .shift]
        if flags == [.control, .shift], [UInt16(8), 46, 18,19,20,21,22,23,25,26,28,29].contains(chord.keyCode) { return false }
        let letterCodes: Set<UInt16> = [0,1,2,3,4,5,6,7,8,9,11,12,13,14,15,16,17,18,19,20,21,22,23,25,26,28,29,31,32,34,35,37,38,40,45,46]
        return safeModifiers && letterCodes.contains(chord.keyCode)
    }
    var isValid: Bool {
        overrides.allSatisfy { key, chord in FileCommand(rawValue: key).map { canAssign(chord, to: $0) } == true }
    }
    mutating func assign(_ chord: FileKeyChord, to command: FileCommand) -> Bool {
        guard canAssign(chord, to: command) else { return false }
        overrides[command.rawValue] = chord; return true
    }
}
