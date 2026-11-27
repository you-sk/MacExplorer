import Foundation

enum L10n {
    private static let bundle: Bundle = {
        if let url = Bundle.main.url(forResource: "Explorer_ExplorerApp", withExtension: "bundle"),
           let packagedResources = Bundle(url: url) {
            return packagedResources
        }
        return .module
    }()

    static func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: .current, arguments: arguments)
    }
}
