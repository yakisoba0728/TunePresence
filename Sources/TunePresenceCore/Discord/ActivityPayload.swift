import Foundation

/// The `activity` object sent to Discord over IPC (`SET_ACTIVITY`).
/// Field names follow the Discord Gateway activity schema (snake_case on the wire).
public struct DiscordActivity: Codable, Equatable, Sendable {
    /// 0 = Playing, 2 = Listening, 3 = Watching, 5 = Competing.
    public var type: Int?
    /// 0 = name, 1 = details, 2 = state.
    public var statusDisplayType: Int?
    public var details: String?
    public var detailsURL: String?
    public var state: String?
    public var stateURL: String?
    public var assets: Assets?
    public var timestamps: Timestamps?
    public var buttons: [Button]?

    public init(
        type: Int? = nil,
        statusDisplayType: Int? = nil,
        details: String? = nil,
        detailsURL: String? = nil,
        state: String? = nil,
        stateURL: String? = nil,
        assets: Assets? = nil,
        timestamps: Timestamps? = nil,
        buttons: [Button]? = nil
    ) {
        self.type = type
        self.statusDisplayType = statusDisplayType
        self.details = details
        self.detailsURL = detailsURL
        self.state = state
        self.stateURL = stateURL
        self.assets = assets
        self.timestamps = timestamps
        self.buttons = buttons
    }

    public struct Assets: Codable, Equatable, Sendable {
        public var largeImage: String?
        public var largeText: String?
        public var largeURL: String?
        public var smallImage: String?
        public var smallText: String?
        public var smallURL: String?

        public init(
            largeImage: String? = nil,
            largeText: String? = nil,
            largeURL: String? = nil,
            smallImage: String? = nil,
            smallText: String? = nil,
            smallURL: String? = nil
        ) {
            self.largeImage = largeImage
            self.largeText = largeText
            self.largeURL = largeURL
            self.smallImage = smallImage
            self.smallText = smallText
            self.smallURL = smallURL
        }
    }

    public struct Timestamps: Codable, Equatable, Sendable {
        /// Unix time in milliseconds.
        public var start: Int?
        public var end: Int?

        public init(start: Int? = nil, end: Int? = nil) {
            self.start = start
            self.end = end
        }
    }

    public struct Button: Codable, Equatable, Sendable {
        public var label: String
        public var url: String

        public init(label: String, url: String) {
            self.label = label
            self.url = url
        }
    }

    enum CodingKeys: String, CodingKey {
        case type
        case statusDisplayType = "status_display_type"
        case details
        case detailsURL = "details_url"
        case state
        case stateURL = "state_url"
        case assets
        case timestamps
        case buttons
    }
}

extension DiscordActivity.Assets {
    enum CodingKeys: String, CodingKey {
        case largeImage = "large_image"
        case largeText = "large_text"
        case largeURL = "large_url"
        case smallImage = "small_image"
        case smallText = "small_text"
        case smallURL = "small_url"
    }
}

/// A user returned by Discord in the IPC `READY` dispatch.
public struct DiscordUser: Equatable, Sendable, Codable {
    public var id: String
    public var username: String
    public var globalName: String?
    public var discriminator: String?

    public init(id: String, username: String, globalName: String? = nil, discriminator: String? = nil) {
        self.id = id
        self.username = username
        self.globalName = globalName
        self.discriminator = discriminator
    }

    /// Best human-friendly name for display in the UI.
    public var displayName: String {
        if let globalName, !globalName.isEmpty { return globalName }
        return username
    }
}

/// Connection state of the Discord IPC client, surfaced to the UI.
public enum DiscordConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(DiscordUser?)
    case waitingForDiscord
    case failed(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Errors thrown by the Discord IPC client.
public enum DiscordIPCError: Error, LocalizedError, Equatable {
    case discordNotRunning
    case connectionFailed(String)
    case handshakeFailed(String)
    case invalidClientID
    case notConnected
    case timeout
    case protocolError(String)
    case closed(code: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .discordNotRunning: return "Discord is not running."
        case .connectionFailed(let reason): return "Could not connect to Discord: \(reason)"
        case .handshakeFailed(let reason): return "Discord handshake failed: \(reason)"
        case .invalidClientID: return "The Discord application ID is invalid."
        case .notConnected: return "Not connected to Discord."
        case .timeout: return "Discord did not respond in time."
        case .protocolError(let reason): return "Discord IPC protocol error: \(reason)"
        case .closed(let code, let message): return "Discord closed the connection (\(code)): \(message)"
        }
    }
}
