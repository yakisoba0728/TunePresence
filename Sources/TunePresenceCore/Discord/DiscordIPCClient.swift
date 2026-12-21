import Foundation
import Darwin

/// Opcodes used by the Discord IPC protocol (sent as little-endian Int32 in the frame header).
public enum DiscordIPCOpcode: Int32, Sendable {
    case handshake = 0
    case frame = 1
    case close = 2
    case ping = 3
    case pong = 4
}

/// A single Discord IPC frame: an 8-byte little-endian header (opcode + payload length)
/// followed by a UTF-8 JSON payload.
public struct DiscordIPCFrame: Equatable, Sendable {
    public static let headerSize = 8
    /// Upper bound on accepted payload sizes, so a corrupt stream cannot trigger a huge allocation.
    public static let maxPayloadLength = 16 * 1024 * 1024

    public var opcode: Int32
    public var payload: Data

    public init(opcode: Int32, payload: Data = Data()) {
        self.opcode = opcode
        self.payload = payload
    }

    public init(opcode: DiscordIPCOpcode, payload: Data = Data()) {
        self.init(opcode: opcode.rawValue, payload: payload)
    }

    public var opcodeValue: DiscordIPCOpcode? { DiscordIPCOpcode(rawValue: opcode) }

    /// Serializes the frame: Int32 LE opcode, Int32 LE payload length, payload bytes.
    public func encoded() -> Data {
        var data = Data(capacity: Self.headerSize + payload.count)
        var op = opcode.littleEndian
        var len = Int32(payload.count).littleEndian
        withUnsafeBytes(of: &op) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &len) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }

    /// Parses an 8-byte header. Returns `nil` when the header is malformed
    /// (wrong size, negative length, or a length above `maxPayloadLength`).
    public static func decodeHeader(_ header: Data) -> (opcode: Int32, payloadLength: Int)? {
        let bytes = [UInt8](header)
        guard bytes.count == headerSize else { return nil }
        let opcodeBits = UInt32(bytes[0])
            | (UInt32(bytes[1]) << 8)
            | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
        let lengthBits = UInt32(bytes[4])
            | (UInt32(bytes[5]) << 8)
            | (UInt32(bytes[6]) << 16)
            | (UInt32(bytes[7]) << 24)
        let length = Int32(bitPattern: lengthBits)
        guard length >= 0, Int(length) <= maxPayloadLength else { return nil }
        return (Int32(bitPattern: opcodeBits), Int(length))
    }

    /// Decodes one complete frame from the start of `data`. Returns the frame and how many bytes
    /// it occupied, or `nil` when `data` does not yet hold a complete frame or its header is malformed.
    public static func decode(from data: Data) -> (frame: DiscordIPCFrame, consumed: Int)? {
        let bytes = [UInt8](data)
        guard bytes.count >= headerSize,
              let header = decodeHeader(Data(bytes[0..<headerSize])) else {
            return nil
        }
        let end = headerSize + header.payloadLength
        guard bytes.count >= end else { return nil }
        let payload = Data(bytes[headerSize..<end])
        return (DiscordIPCFrame(opcode: header.opcode, payload: payload), end)
    }
}

/// Native client for Discord's local IPC socket ("Rich Presence").
///
/// Framing and lifecycle follow Discord's RPC protocol:
/// 1. `connect()` locates a `discord-ipc-N` socket, sends the v1 handshake and waits for the
///    `DISPATCH`/`READY` frame, returning the authenticated `DiscordUser`.
/// 2. `setActivity(_:)` sends `SET_ACTIVITY` and waits for the reply carrying the matching nonce.
///    Passing `nil` clears the activity.
/// 3. `disconnect()` closes the socket. Any I/O failure, timeout or `CLOSE` frame resets the
///    client to disconnected and throws; callers should reconnect on their next tick.
public actor DiscordIPCClient {
    /// Time budget for the handshake (`connect()`): waiting for `READY` can occasionally take
    /// several seconds when Discord is busy or briefly throttling new IPC connections.
    public static let defaultHandshakeTimeout: TimeInterval = 10
    /// Time budget for a `SET_ACTIVITY` round trip (local IPC replies normally arrive in milliseconds).
    public static let defaultActivityTimeout: TimeInterval = 5

    private let clientID: String
    private let socketDirectory: URL?
    private let environment: [String: String]
    private let homeDirectory: String
    private let handshakeTimeout: TimeInterval
    private let activityTimeout: TimeInterval

    private var fd: Int32 = -1
    private var connected = false
    private var user: DiscordUser?
    private var socketPath: String?

    public init(clientID: String, socketDirectory: URL? = nil) {
        self.init(
            clientID: clientID,
            socketDirectory: socketDirectory,
            environment: ProcessInfo.processInfo.environment,
            homeDirectory: NSHomeDirectory(),
            handshakeTimeout: DiscordIPCClient.defaultHandshakeTimeout,
            activityTimeout: DiscordIPCClient.defaultActivityTimeout
        )
    }

    /// Designated initializer with injectable environment, used by tests to exercise the
    /// socket search order and timeouts deterministically.
    init(
        clientID: String,
        socketDirectory: URL?,
        environment: [String: String],
        homeDirectory: String,
        handshakeTimeout: TimeInterval = DiscordIPCClient.defaultHandshakeTimeout,
        activityTimeout: TimeInterval = DiscordIPCClient.defaultActivityTimeout
    ) {
        self.clientID = clientID
        self.socketDirectory = socketDirectory
        self.environment = environment
        self.homeDirectory = homeDirectory
        self.handshakeTimeout = handshakeTimeout
        self.activityTimeout = activityTimeout
    }

    // MARK: - Public API

    /// `true` only after a successful handshake and until the connection is closed or fails.
    /// Also detects (without blocking) a socket that Discord has already shut down.
    public var isConnected: Bool {
        guard connected, fd >= 0 else { return false }

        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let result = poll(&descriptor, 1, 0)
        if result < 0 {
            if errno == EINTR { return true }
            resetConnection()
            return false
        }
        guard result > 0 else { return true }

        let revents = Int32(descriptor.revents)
        if revents & POLLNVAL != 0 {
            resetConnection()
            return false
        }
        if revents & (POLLIN | POLLHUP | POLLERR) != 0 {
            // Peek so pending protocol data is left untouched; only an orderly shutdown (0 bytes) is fatal here.
            var byte: UInt8 = 0
            let peeked = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
            if peeked == 0 {
                resetConnection()
                return false
            }
            if peeked < 0 {
                let code = errno
                if code != EINTR && code != EAGAIN && code != EWOULDBLOCK {
                    resetConnection()
                    return false
                }
            }
        }
        return true
    }

    /// The user returned by Discord in the last successful handshake, if any.
    public var currentUser: DiscordUser? { user }

    /// Filesystem path of the socket currently in use (useful for diagnostics/logging).
    public var connectedSocketPath: String? { socketPath }

    /// Connects to Discord, performs the v1 handshake and waits for `READY`.
    /// Calling this on an already-connected client cleanly resets the previous connection first.
    public func connect() async throws -> DiscordUser? {
        guard Self.isValidClientID(clientID) else { throw DiscordIPCError.invalidClientID }
        resetConnection()

        var openedFD: Int32?
        for path in Self.socketPaths(socketDirectory: socketDirectory, environment: environment, homeDirectory: homeDirectory) {
            if let candidate = try? Self.openSocket(atPath: path.path) {
                openedFD = candidate
                socketPath = path.path
                break
            }
        }
        guard let newFD = openedFD else { throw DiscordIPCError.discordNotRunning }
        fd = newFD

        let deadline = Date().addingTimeInterval(handshakeTimeout)
        do {
            let handshakePayload = try JSONSerialization.data(
                withJSONObject: ["v": 1, "client_id": clientID],
                options: []
            )
            try writeFrame(DiscordIPCFrame(opcode: .handshake, payload: handshakePayload), deadline: deadline)

            while true {
                let frame = try readFrame(deadline: deadline)
                switch frame.opcodeValue {
                case .ping:
                    try writeFrame(DiscordIPCFrame(opcode: .pong, payload: frame.payload), deadline: deadline)
                case .close:
                    let (code, message) = Self.parseClosePayload(frame.payload)
                    resetConnection()
                    throw DiscordIPCError.closed(code: code, message: message)
                case .frame:
                    guard let json = Self.parseJSONObject(frame.payload) else {
                        throw DiscordIPCError.protocolError("Received a non-JSON frame payload during handshake.")
                    }
                    let cmd = json["cmd"] as? String
                    let evt = json["evt"] as? String
                    if cmd == "DISPATCH", evt == "READY" {
                        let readyUser = try Self.parseReadyUser(from: json)
                        user = readyUser
                        connected = true
                        return readyUser
                    }
                    // Unrelated dispatch/event frames before READY are ignored.
                default:
                    continue
                }
            }
        } catch let error as DiscordIPCError {
            resetConnection()
            throw error
        } catch {
            resetConnection()
            throw DiscordIPCError.handshakeFailed(error.localizedDescription)
        }
    }

    /// Sets the activity, or clears it when `activity` is `nil`.
    ///
    /// Throws `.notConnected` if there is no live connection, `.protocolError("(code) message")`
    /// if Discord rejects the activity (the connection stays usable), `.closed(code:message:)` if
    /// Discord closes the socket, and `.timeout` / `.connectionFailed` on transport failures
    /// (in which case the client is reset to disconnected).
    public func setActivity(_ activity: DiscordActivity?) async throws {
        guard connected, fd >= 0 else { throw DiscordIPCError.notConnected }

        let nonce = UUID().uuidString
        let payload: Data
        do {
            payload = try Self.encodeSetActivityPayload(activity: activity, nonce: nonce, pid: getpid())
        } catch {
            throw DiscordIPCError.protocolError("Could not encode activity: \(error.localizedDescription)")
        }

        let deadline = Date().addingTimeInterval(activityTimeout)
        do {
            try writeFrame(DiscordIPCFrame(opcode: .frame, payload: payload), deadline: deadline)

            while true {
                let frame = try readFrame(deadline: deadline)
                switch frame.opcodeValue {
                case .ping:
                    try writeFrame(DiscordIPCFrame(opcode: .pong, payload: frame.payload), deadline: deadline)
                case .close:
                    let (code, message) = Self.parseClosePayload(frame.payload)
                    resetConnection()
                    throw DiscordIPCError.closed(code: code, message: message)
                case .frame:
                    guard let json = Self.parseJSONObject(frame.payload) else {
                        throw DiscordIPCError.protocolError("Received a non-JSON frame payload.")
                    }
                    guard let replyNonce = json["nonce"] as? String, replyNonce == nonce else {
                        continue // dispatch events and other nonce-less frames are skipped
                    }
                    if let evt = json["evt"] as? String, evt == "ERROR" {
                        let (code, message) = Self.parseErrorPayload(json)
                        throw ActivityRejected(code: code, message: message)
                    }
                    return // matching nonce acknowledged
                default:
                    continue
                }
            }
        } catch let rejection as ActivityRejected {
            // Application-level rejection: Discord is still connected and the socket stays open.
            throw DiscordIPCError.protocolError("(\(rejection.code)) \(rejection.message)")
        } catch let error as DiscordIPCError {
            resetConnection()
            throw error
        } catch {
            resetConnection()
            throw DiscordIPCError.connectionFailed(error.localizedDescription)
        }
    }

    /// Sends a best-effort CLOSE frame, closes the socket and resets all state. Never throws.
    public func disconnect() async {
        resetConnection()
    }

    // MARK: - Socket discovery

    /// Maximum length (in UTF-8 bytes) of a path that fits in `sockaddr_un.sun_path`, excluding the NUL terminator.
    public static let maxSocketPathLength = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1

    /// Candidate socket paths in the order they are tried:
    /// `socketDirectory` (if provided), then `$TMPDIR`, then `/tmp`, then `~/Library/Application Support/discord`;
    /// within each directory `discord-ipc-0` through `discord-ipc-9`. Duplicate directories are skipped, as are
    /// paths too long to fit in a Unix socket address.
    public static func socketPaths(
        socketDirectory: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = NSHomeDirectory()
    ) -> [URL] {
        var directories: [URL] = []
        if let socketDirectory {
            directories.append(socketDirectory)
        }
        if let tmp = environment["TMPDIR"], !tmp.isEmpty {
            directories.append(URL(fileURLWithPath: tmp, isDirectory: true))
        }
        directories.append(URL(fileURLWithPath: "/tmp", isDirectory: true))
        directories.append(
            URL(fileURLWithPath: homeDirectory, isDirectory: true)
                .appendingPathComponent("Library/Application Support/discord", isDirectory: true)
        )

        var seenDirectories = Set<String>()
        var paths: [URL] = []
        for directory in directories {
            let key = directory.path
            guard seenDirectories.insert(key).inserted else { continue }
            for index in 0...9 {
                let candidate = directory.appendingPathComponent("discord-ipc-\(index)", isDirectory: false)
                guard candidate.path.utf8.count <= maxSocketPathLength else { continue }
                paths.append(candidate)
            }
        }
        return paths
    }

    /// Convenience overload matching the shape used by callers that already hold a client ID.
    /// (The client ID does not influence socket locations; Discord uses the same `discord-ipc-N` names for every app.)
    public static func socketPaths(clientID: String, socketDirectory: URL? = nil) -> [URL] {
        socketPaths(socketDirectory: socketDirectory)
    }

    /// A Discord client ID must be a non-empty string of ASCII digits.
    public static func isValidClientID(_ clientID: String) -> Bool {
        !clientID.isEmpty && clientID.allSatisfy { $0.isASCII && $0.isNumber }
    }

    // MARK: - Payload encoding / parsing

    private struct SetActivityCommand: Encodable {
        struct Args: Encodable {
            var pid: Int32
            var activity: DiscordActivity?
        }

        var cmd: String = "SET_ACTIVITY"
        var args: Args
        var nonce: String
    }

    private struct ActivityRejected: Error {
        let code: Int
        let message: String
    }

    /// Encodes a `SET_ACTIVITY` command. A `nil` activity omits the `activity` key entirely, which clears the presence.
    static func encodeSetActivityPayload(activity: DiscordActivity?, nonce: String, pid: Int32) throws -> Data {
        let command = SetActivityCommand(args: .init(pid: pid, activity: activity), nonce: nonce)
        return try JSONEncoder().encode(command)
    }

    static func parseJSONObject(_ data: Data) -> [String: Any]? {
        guard !data.isEmpty else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []) else { return nil }
        return object as? [String: Any]
    }

    private static func parseReadyUser(from json: [String: Any]) throws -> DiscordUser? {
        guard let data = json["data"] as? [String: Any],
              let userObject = data["user"] as? [String: Any] else {
            return nil
        }
        do {
            let userData = try JSONSerialization.data(withJSONObject: userObject, options: [])
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(DiscordUser.self, from: userData)
        } catch {
            throw DiscordIPCError.handshakeFailed("READY frame contained an unreadable user: \(error.localizedDescription)")
        }
    }

    static func parseErrorPayload(_ json: [String: Any]) -> (code: Int, message: String) {
        let data = json["data"] as? [String: Any]
        let code = (data?["code"] as? NSNumber)?.intValue ?? 0
        let message = data?["message"] as? String ?? "Unknown error"
        return (code, message)
    }

    static func parseClosePayload(_ payload: Data) -> (code: Int, message: String) {
        guard let json = parseJSONObject(payload) else {
            return (0, "Connection closed by Discord.")
        }
        let code = (json["code"] as? NSNumber)?.intValue ?? 0
        let message = json["message"] as? String ?? "Connection closed by Discord."
        return (code, message)
    }

    // MARK: - Connection lifecycle helpers

    private func resetConnection() {
        if fd >= 0 {
            if connected {
                // Best-effort CLOSE frame so Discord can release the session immediately.
                // Non-blocking and error-ignoring: the socket may already be dead.
                var frame = DiscordIPCFrame(opcode: .close).encoded()
                _ = frame.withUnsafeMutableBytes { raw in
                    send(fd, raw.baseAddress, raw.count, MSG_DONTWAIT)
                }
            }
            close(fd)
            fd = -1
        }
        connected = false
        user = nil
        socketPath = nil
    }

    private static func makeSocketAddress(path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard !bytes.isEmpty, bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            for (index, byte) in bytes.enumerated() {
                destination[index] = byte
            }
            destination[bytes.count] = 0
        }
        return address
    }

    private static func openSocket(atPath path: String) throws -> Int32 {
        guard var address = makeSocketAddress(path: path) else {
            throw DiscordIPCError.connectionFailed("Socket path is empty or too long: \(path)")
        }
        let newFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard newFD >= 0 else {
            throw DiscordIPCError.connectionFailed("socket() failed: \(String(cString: strerror(errno)))")
        }

        // A dead Discord must never raise SIGPIPE in the app.
        var one: Int32 = 1
        setsockopt(newFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        // Belt-and-braces socket timeouts; the poll-based deadline below is the primary mechanism.
        var timeout = timeval(tv_sec: Int(max(Self.defaultHandshakeTimeout, Self.defaultActivityTimeout)), tv_usec: 0)
        setsockopt(newFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(newFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketPointer in
                Darwin.connect(newFD, socketPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let reason = String(cString: strerror(errno))
            close(newFD)
            throw DiscordIPCError.connectionFailed(reason)
        }
        // Only talk to a socket owned by the current user. The search order includes world-writable
        // locations (e.g. /tmp), where another local account could squat a fake Discord socket.
        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        if getpeereid(newFD, &peerUID, &peerGID) != 0 || peerUID != getuid() {
            close(newFD)
            throw DiscordIPCError.connectionFailed("Refusing to use a Discord socket owned by another user.")
        }
        return newFD
    }

    // MARK: - Framed I/O (blocking, bounded by deadlines)

    private func writeFrame(_ frame: DiscordIPCFrame, deadline: Date) throws {
        let data = frame.encoded()
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            try waitForEvents(POLLOUT, deadline: deadline)
            let written = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return send(fd, base.advanced(by: offset), bytes.count - offset, 0)
            }
            if written > 0 {
                offset += written
                continue
            }
            if written == 0 {
                throw DiscordIPCError.connectionFailed("Connection closed while sending.")
            }
            let code = errno
            if code == EINTR { continue }
            if code == EAGAIN || code == EWOULDBLOCK { continue }
            throw DiscordIPCError.connectionFailed(String(cString: strerror(code)))
        }
    }

    private func readFrame(deadline: Date) throws -> DiscordIPCFrame {
        let headerBytes = try readExact(DiscordIPCFrame.headerSize, deadline: deadline)
        guard let header = DiscordIPCFrame.decodeHeader(Data(headerBytes)) else {
            throw DiscordIPCError.protocolError("Received a malformed frame header from Discord.")
        }
        var payload = Data()
        if header.payloadLength > 0 {
            payload = Data(try readExact(header.payloadLength, deadline: deadline))
        }
        return DiscordIPCFrame(opcode: header.opcode, payload: payload)
    }

    private func readExact(_ count: Int, deadline: Date) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: count)
        var offset = 0
        while offset < count {
            try waitForEvents(POLLIN, deadline: deadline)
            let received = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return recv(fd, base.advanced(by: offset), count - offset, 0)
            }
            if received > 0 {
                offset += received
                continue
            }
            if received == 0 {
                let reason = offset == 0
                    ? "Discord closed the connection."
                    : "Discord closed the connection mid-frame."
                throw DiscordIPCError.connectionFailed(reason)
            }
            let code = errno
            if code == EINTR { continue }
            if code == EAGAIN || code == EWOULDBLOCK { continue }
            throw DiscordIPCError.connectionFailed(String(cString: strerror(code)))
        }
        return buffer
    }

    private func waitForEvents(_ events: Int32, deadline: Date) throws {
        while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw DiscordIPCError.timeout }
            let milliseconds = Int32(min(max(remaining * 1000.0, 1.0), Double(Int32.max)))
            var descriptor = pollfd(fd: fd, events: Int16(events), revents: 0)
            let result = poll(&descriptor, 1, milliseconds)
            if result > 0 { return }
            if result == 0 { throw DiscordIPCError.timeout }
            let code = errno
            if code == EINTR { continue }
            throw DiscordIPCError.connectionFailed(String(cString: strerror(code)))
        }
    }
}
