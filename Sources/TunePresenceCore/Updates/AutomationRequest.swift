import Foundation

/// Only parse our automation flags. A normal Finder launch can have its own arguments.
public enum AutomationRequest: Equatable, Sendable {
    case setLoginItem(Bool)
    case installUpdate
    case invalidUsage

    public static func parse(_ arguments: [String]) -> Self? {
        guard arguments.contains("--set-login-item") || arguments.contains("--install-update") else { return nil }
        if arguments == ["--install-update"] { return .installUpdate }
        guard arguments.count == 2, arguments.first == "--set-login-item" else { return .invalidUsage }
        switch arguments[1].lowercased() {
        case "on", "enable", "enabled", "true", "1", "yes": return .setLoginItem(true)
        case "off", "disable", "disabled", "false", "0", "no": return .setLoginItem(false)
        default: return .invalidUsage
        }
    }
}
