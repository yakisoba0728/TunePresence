import AppKit
import Foundation

/// Detects whether a Discord desktop client is running on this Mac.
public enum DiscordProcess {
    /// Bundle identifiers of official and common community Discord clients.
    public static let bundleIdentifiers: Set<String> = [
        "com.hnc.Discord",
        "com.hnc.DiscordPTB",
        "com.hnc.DiscordCanary",
        "com.hnc.DiscordDevelopment",
        "dev.vencord.Vesktop",
        "org.equicord.equibop",
        "com.equibop.Equibop",
    ]

    /// Localized / executable names used as a fallback for clients with unusual bundle IDs.
    public static let processNames: Set<String> = [
        "Discord", "Discord PTB", "Discord Canary", "Discord Development", "Vesktop", "Equibop",
    ]

    /// Whether one of the Discord clients currently appears in the workspace's running applications.
    @MainActor
    public static func isRunning() -> Bool {
        let apps = NSWorkspace.shared.runningApplications
        // Inspect bundle IDs first. The fallbacks can touch the filesystem for every process.
        if apps.contains(where: { $0.bundleIdentifier.map(bundleIdentifiers.contains) == true }) { return true }
        return apps.contains(where: isDiscordApplication)
    }

    /// Whether the application belongs to a known Discord client.
    public static func isDiscordApplication(_ application: NSRunningApplication?) -> Bool {
        guard let application else { return false }
        if let bundleID = application.bundleIdentifier {
            if bundleIdentifiers.contains(bundleID) { return true }
            // A renderer or updater starting/stopping must not reset a healthy session.
            if bundleID.lowercased().hasPrefix("com.hnc.discord") && bundleID.lowercased().contains(".helper") {
                return false
            }
        }
        if let name = application.localizedName, processNames.contains(name) { return true }
        if let executable = application.executableURL?.lastPathComponent, processNames.contains(executable) { return true }
        return false
    }
}
