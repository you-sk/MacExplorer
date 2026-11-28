import AppKit
import Testing
@testable import ExplorerCore
@testable import ExplorerApp

@Suite(.serialized) @MainActor
struct FileKeyboardTests {
    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "") throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }
    @Test func ordinaryDeleteMustNotNavigateBackFromAFileList() throws {
        let map = FileKeyMap()
        #expect(map.command(for: try key(51, text: "\u{7f}")) == .trash)
        #expect(map.command(for: try key(117)) == .trash)
        #expect(map.command(for: try key(51, flags: .command)) == .trash)
    }

    @Test func defaultBindingsAndIncidentalFnFlagsAreConsistent() throws {
        let map = FileKeyMap()
        for (command, chord) in FileKeyMap.defaults {
            #expect(map.command(for: try key(chord.keyCode, flags: NSEvent.ModifierFlags(rawValue: chord.modifiers))) == command)
        }
        #expect(map.command(for: try key(117, flags: [.function, .numericPad])) == .trash)
        #expect(map.command(for: try key(120, flags: .function)) == .rename)
        #expect(map.command(for: try key(76, flags: .numericPad)) == .open)
        #expect(map.command(for: try key(126, flags: [.option, .function, .numericPad])) == .up)
        #expect(map.command(for: try key(123, flags: [.control, .option])) == nil)
        #expect(map.command(for: try key(51, flags: .shift)) == nil)
        #expect(map.command(for: try key(51, flags: .option)) == nil)
    }
    @Test func remappingPersistsRejectsConflictsAndPreservesNativeAliases() throws {
        let name = "Explorer.FileKeys.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults)
        var map = prefs.fileKeyMap
        #expect({ map.assign(.init(99, [], "F3"), to: .rename) }())
        #expect({ !map.assign(.init(99, [], "F3"), to: .trash) }())
        #expect({ !map.assign(.init(120, [], "F2"), to: .trash) }())
        #expect({ !map.assign(.init(12, .command, "Q"), to: .trash) }())
        #expect({ !map.assign(.init(0, [], "A"), to: .trash) }())
        #expect({ !map.assign(.init(0, [.control, .option], "A"), to: .trash) }())
        #expect({ !map.assign(.init(8, [.control, .shift], "C"), to: .trash) }())
        #expect({ map.assign(.init(4, [.command, .option], "H"), to: .trash) }())
        prefs.fileKeyMap = map
        let loaded = AppPreferences(defaults: defaults).fileKeyMap
        #expect(loaded == map)
        #expect(loaded.command(for: try key(99)) == .rename)
        #expect(loaded.command(for: try key(120)) == nil)
        #expect(loaded.manages(try key(120)))
        #expect(loaded.command(for: try key(51, flags: .command)) == .trash)
        #expect({ map.assign(.init(3, .control, "F"), to: .copy) }())
        #expect(map.command(for: try key(8, flags: .command)) == .copy)
        var legacy = loaded; legacy.deleteGoesBack = true
        #expect(legacy.command(for: try key(51)) == .back)
        #expect(legacy.command(for: try key(117)) == .trash)
        defaults.set(Data("broken".utf8), forKey: "explorer.fileKeys.v1")
        #expect(prefs.fileKeyMap == FileKeyMap())
        var corrupt = FileKeyMap(); corrupt.overrides["trash"] = .init(0, [], "A")
        defaults.set(try JSONEncoder().encode(corrupt), forKey: "explorer.fileKeys.v1")
        #expect(prefs.fileKeyMap == FileKeyMap())
    }
    @Test func recorderCancelsAndInvalidAssignmentsKeepPreviousJapaneseStatus() throws {
        _ = NSApplication.shared
        let name = "Explorer.FileKeys.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = AppPreferences(defaults: defaults), editor = FileKeyboardSettingsView(preferences: prefs)
        editor.commandPicker.selectItem(at: FileCommand.allCases.firstIndex(of: .rename)!)
        editor.recorder.begin(); editor.recorder.capture(try key(99, text: String(UnicodeScalar(NSF3FunctionKey)!)))
        #expect(prefs.fileKeyMap.primary(.rename).keyCode == 99)
        editor.recorder.begin(); editor.recorder.capture(try key(51))
        #expect(prefs.fileKeyMap.primary(.rename).keyCode == 99)
        #expect(!editor.status.stringValue.isEmpty)
        editor.recorder.begin(); editor.recorder.capture(try key(53))
        #expect(!editor.recorder.isRecording)
        #expect(prefs.fileKeyMap.primary(.rename).keyCode == 99)
        func buttons(_ view: NSView) -> [NSButton] { (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons) }
        let reset = try #require(buttons(editor).first { $0.title == L10n.text("Reset this key") })
        reset.performClick(nil)
        #expect(prefs.fileKeyMap.primary(.rename).keyCode == 120)
        editor.legacyDelete.state = .on; editor.legacyDelete.performClick(nil)
        let resetAll = try #require(buttons(editor).first { $0.title == L10n.text("Reset all file keys") })
        resetAll.performClick(nil); #expect(prefs.fileKeyMap == FileKeyMap())
    }
}
