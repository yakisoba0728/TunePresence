import Foundation

/// STUB — to be replaced by the real Unix-socket Discord IPC implementation.
public actor DiscordIPCClient {
    private let clientID: String
    private let socketDirectory: URL?
    private var user: DiscordUser?

    public init(clientID: String, socketDirectory: URL? = nil) {
        self.clientID = clientID
        self.socketDirectory = socketDirectory
    }

    public var isConnected: Bool { false }

    public func connect() async throws -> DiscordUser? {
        throw DiscordIPCError.discordNotRunning
    }

    /// Sets the activity, or clears it when `activity` is `nil`.
    public func setActivity(_ activity: DiscordActivity?) async throws {
        throw DiscordIPCError.notConnected
    }

    public func disconnect() async {
        user = nil
    }
}
