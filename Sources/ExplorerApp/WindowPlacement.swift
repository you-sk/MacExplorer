import AppKit

/// Keep a saved window usable when a display disappears or its resolution changes.
enum WindowPlacement {
    static func constrain(_ frame: NSRect, to screens: [NSRect]) -> NSRect {
        let screens = screens.filter { !$0.isEmpty && $0.width.isFinite && $0.height.isFinite }
        guard let first = screens.first else { return frame }
        let valid = [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite) && frame.width > 0 && frame.height > 0
        let frame = valid ? frame : NSRect(x: first.minX, y: first.minY, width: min(1160, first.width), height: min(760, first.height))
        let screen = screens.max { a, b in
            let x = frame.intersection(a), y = frame.intersection(b)
            return (x.isNull ? 0 : x.width * x.height) < (y.isNull ? 0 : y.width * y.height)
        } ?? first
        let width = min(screen.width, max(min(900, screen.width), frame.width))
        let height = min(screen.height, max(min(520, screen.height), frame.height))
        return NSRect(x: min(max(frame.minX, screen.minX), screen.maxX - width),
                      y: min(max(frame.minY, screen.minY), screen.maxY - height), width: width, height: height)
    }
}
