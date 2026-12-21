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
        isDiscordApplication(nil) || NSWorkspace.shared.runningApplications.contains(where: isDiscordApplication)
    }

    /// Whether `application` (or a nil value, meaning "any running app") refers to a Discord client.
    public static func isDiscordApplication(_ application: NSRunningApplication?) -> Bool {
        guard let application else { return false }
        if let bundleID = application.bundleIdentifier {
            if bundleIdentifiers.contains(bundleID) { return true }
            // Catch variants such as com.hnc.Discord.helper or future official builds.
            if bundleID.lowercased().hasPrefix("com.hnc.discord") { return true }
        }
        if let name = application.localizedName, processNames.contains(name) { return true }
        if let executable = application.executableURL?.lastPathComponent, processNames.contains(executable) { return true }
        return false
    }
}
