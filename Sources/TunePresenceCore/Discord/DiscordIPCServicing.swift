import Foundation

/// Abstraction over the Discord IPC client so the presence orchestration can be tested with fakes.
public protocol DiscordIPCServicing: Sendable {
    var isConnected: Bool { get async }
    func connect() async throws -> DiscordUser?
    /// Sets the activity, or clears it when `activity` is `nil`.
    func setActivity(_ activity: DiscordActivity?) async throws
    func disconnect() async
}

extension DiscordIPCClient: DiscordIPCServicing {}
