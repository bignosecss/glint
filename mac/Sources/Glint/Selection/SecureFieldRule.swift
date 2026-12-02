import Foundation

/// Password fields are refused before any read and before the clipboard
/// fallback, so a password never reaches the panel or the pasteboard.
enum SecureFieldRule {
    static let secureRole = "AXSecureTextField"

    static func isSecure(role: String?, subrole: String?) -> Bool {
        role == secureRole || subrole == secureRole
    }
}
