import Foundation

/// Structured app-owned explanations, separate from OS diagnostics and literal paths.
public struct OperationFailure: Sendable {
    public struct Location: Sendable {
        public let label: String
        public let path: String
        public init(_ label: String, _ path: String) { self.label = label; self.path = path }
    }
    public let key: String
    public let arguments: [String]
    public let causes: [OperationFailure]
    public let locations: [Location]
    public init(_ key: String, arguments: [String] = [], causes: [OperationFailure] = [], locations: [Location] = []) {
        self.key = key; self.arguments = arguments; self.causes = causes; self.locations = locations
    }
    public var description: String {
        ([arguments.isEmpty ? key : String(format: key, arguments: arguments)] + causes.map(\.description)
         + locations.map { "\($0.label): \($0.path)" }).joined(separator: "\n")
    }
    public static func capture(_ error: Error) -> OperationFailure {
        if let error = error as? FileOperationError { return error.detail }
        let ns = error as NSError
        var chain: NSError? = ns
        for _ in 0..<8 {
            guard let current = chain else { break }
            if current.domain == NSPOSIXErrorDomain && current.code == 28 {
                return OperationFailure("There is not enough free space. Saved files were kept.",
                                        causes: [.init("System details: %@", arguments: [ns.localizedDescription])])
            }
            if (current.domain == NSPOSIXErrorDomain && current.code == 30) ||
                (current.domain == NSCocoaErrorDomain && current.code == NSFileWriteVolumeReadOnlyError) {
                return OperationFailure("The volume is read-only. Saved files were kept.",
                                        causes: [.init("System details: %@", arguments: [ns.localizedDescription])])
            }
            if (current.domain == NSPOSIXErrorDomain && [1, 13, 30].contains(current.code)) ||
                (current.domain == NSCocoaErrorDomain && [257, 513, 642].contains(current.code)) {
                return OperationFailure("Access was denied. Check the folder permissions. Saved files were kept.",
                                        causes: [.init("System details: %@", arguments: [ns.localizedDescription])])
            }
            chain = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError {
            return OperationFailure("There is not enough free space. Saved files were kept.",
                                    causes: [.init("System details: %@", arguments: [ns.localizedDescription])])
        }
        return OperationFailure("System details: %@", arguments: [ns.localizedDescription])
    }
}
