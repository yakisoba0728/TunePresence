import XCTest
import Darwin
@testable import TunePresenceCore

// MARK: - Test doubles

/// Minimal in-process Unix-socket server that speaks the Discord IPC framing, used to exercise
/// the client's handshake / SET_ACTIVITY behavior deterministically without touching real Discord.
private final class FakeDiscordServer: @unchecked Sendable {
    struct ServerError: Error, CustomStringConvertible {
        let description: String
    }

    let directory: URL
    var socketPath: String { directory.appendingPathComponent("discord-ipc-0").path }

    private var listenFD: Int32 = -1
    private(set) var clientFD: Int32 = -1
    /// The previous connection's fd, kept open so tests can assert that the client closed it.
    private(set) var previousClientFD: Int32 = -1

    init() throws {
        directory = try makeShortScratchDirectory(prefix: "tpfake")

        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw ServerError(description: "socket() failed: \(String(cString: strerror(errno)))") }

        var one: Int32 = 1
        setsockopt(listenFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else {
            close(listenFD)
            listenFD = -1
            throw ServerError(description: "Socket path too long: \(socketPath)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            for (index, byte) in bytes.enumerated() { destination[index] = byte }
            destination[bytes.count] = 0
        }

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.bind(listenFD, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let reason = String(cString: strerror(errno))
            close(listenFD)
            listenFD = -1
            throw ServerError(description: "bind() failed: \(reason)")
        }
        guard listen(listenFD, 8) == 0 else {
            let reason = String(cString: strerror(errno))
            close(listenFD)
            listenFD = -1
            throw ServerError(description: "listen() failed: \(reason)")
        }
    }

    func cleanup() {
        if clientFD >= 0 { close(clientFD); clientFD = -1 }
        if previousClientFD >= 0 { close(previousClientFD); previousClientFD = -1 }
        if listenFD >= 0 { close(listenFD); listenFD = -1 }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Blocking accept; call from a background queue. The previous connection fd (if any) is retained.
    func acceptClient() throws {
        var address = sockaddr_un()
        var length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let accepted = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.accept(listenFD, sockaddrPointer, &length)
            }
        }
        guard accepted >= 0 else {
            throw ServerError(description: "accept() failed: \(String(cString: strerror(errno)))")
        }
        var one: Int32 = 1
        setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(accepted, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        if clientFD >= 0 {
            if previousClientFD >= 0 { close(previousClientFD) }
            previousClientFD = clientFD
        }
        clientFD = accepted
    }

    func readExact(_ count: Int, fd: Int32? = nil) throws -> Data {
        let descriptor = fd ?? clientFD
        var buffer = [UInt8](repeating: 0, count: count)
        var offset = 0
        while offset < count {
            let received = buffer.withUnsafeMutableBytes { raw -> Int in
                recv(descriptor, raw.baseAddress!.advanced(by: offset), count - offset, 0)
            }
            if received > 0 {
                offset += received
                continue
            }
            if received == 0 {
                throw ServerError(description: "Client closed the connection (after \(offset) of \(count) bytes).")
            }
            let code = errno
            if code == EINTR { continue }
            throw ServerError(description: "recv() failed: \(String(cString: strerror(code)))")
        }
        return Data(buffer)
    }

    func readFrame(fd: Int32? = nil) throws -> DiscordIPCFrame {
        let headerData = try readExact(8, fd: fd)
        guard let header = DiscordIPCFrame.decodeHeader(headerData) else {
            throw ServerError(description: "Malformed header from client: \(headerData as NSData)")
        }
        let payload = header.payloadLength > 0 ? try readExact(header.payloadLength, fd: fd) : Data()
        return DiscordIPCFrame(opcode: header.opcode, payload: payload)
    }

    func writeRaw(_ data: Data) throws {
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let written = bytes.withUnsafeBytes { raw -> Int in
                send(clientFD, raw.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
            }
            if written > 0 {
                offset += written
                continue
            }
            let code = errno
            if code == EINTR { continue }
            throw ServerError(description: "send() failed: \(String(cString: strerror(code)))")
        }
    }

    func writeFrame(_ frame: DiscordIPCFrame) throws {
        try writeRaw(frame.encoded())
    }

    func closeClient() {
        if clientFD >= 0 {
            close(clientFD)
            clientFD = -1
        }
    }

    /// Drains whatever the client still sends (e.g. its best-effort CLOSE frame) until EOF/reset.
    /// Returns `true` if the peer closed the connection within the timeout.
    func waitForPeerClose(fd: Int32) -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remainingMs = Int32(max(deadline.timeIntervalSinceNow * 1000.0, 1.0))
            let result = poll(&descriptor, 1, remainingMs)
            if result <= 0 { return false }
            var buffer = [UInt8](repeating: 0, count: 64)
            let received = recv(fd, &buffer, buffer.count, 0)
            if received == 0 { return true }
            if received < 0 {
                let code = errno
                if code == EINTR || code == EAGAIN || code == EWOULDBLOCK { continue }
                return true // ECONNRESET and friends
            }
            // Discard bytes (the CLOSE frame) and keep draining until EOF.
        }
        return false
    }

    // MARK: Scripted protocol steps

    /// Reads the client's HANDSHAKE frame and returns its parsed JSON body.
    func readHandshake() throws -> [String: Any] {
        let frame = try readFrame()
        guard frame.opcode == DiscordIPCOpcode.handshake.rawValue else {
            throw ServerError(description: "Expected HANDSHAKE (op 0), got opcode \(frame.opcode)")
        }
        guard let json = try JSONSerialization.jsonObject(with: frame.payload) as? [String: Any] else {
            throw ServerError(description: "Handshake payload was not a JSON object")
        }
        return json
    }

    static func readyFrame(user: [String: Any] = ["id": "42", "username": "tester", "global_name": "Test User", "discriminator": "0"]) throws -> DiscordIPCFrame {
        let body: [String: Any] = [
            "cmd": "DISPATCH",
            "evt": "READY",
            "data": ["v": 1, "user": user],
        ]
        return DiscordIPCFrame(opcode: .frame, payload: try JSONSerialization.data(withJSONObject: body))
    }

    static func closeFrame(code: Int, message: String) throws -> DiscordIPCFrame {
        let body: [String: Any] = ["code": code, "message": message]
        return DiscordIPCFrame(opcode: .close, payload: try JSONSerialization.data(withJSONObject: body))
    }

    static func frame(_ json: [String: Any]) throws -> DiscordIPCFrame {
        DiscordIPCFrame(opcode: .frame, payload: try JSONSerialization.data(withJSONObject: json))
    }

    static func json(_ frame: DiscordIPCFrame) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: frame.payload) as? [String: Any] else {
            throw ServerError(description: "Frame payload was not a JSON object: \(String(decoding: frame.payload, as: UTF8.self))")
        }
        return object
    }
}

/// Creates a short scratch directory under /tmp. Unix domain socket paths are limited to ~103 bytes,
/// and the per-user TMPDIR on macOS is already ~62 bytes, so socket tests use a compact path instead.
private func makeShortScratchDirectory(prefix: String = "tp") throws -> URL {
    let url = URL(fileURLWithPath: "/tmp", isDirectory: true)
        .appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8).lowercased())", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Collects an error thrown by a background server script so the test can assert on it.
private final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Error?

    func set(_ error: Error) {
        lock.lock()
        stored = error
        lock.unlock()
    }

    var error: Error? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private let fakeClientID = "123456789012345678"

// MARK: - Frame codec (pure unit tests)

final class DiscordIPCClientTestsFrameCodec: XCTestCase {
    func testEncodedLayoutIsLittleEndianHeaderPlusPayload() {
        let frame = DiscordIPCFrame(opcode: 1, payload: Data("hi".utf8))
        let bytes = [UInt8](frame.encoded())
        XCTAssertEqual(bytes, [0x01, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x68, 0x69])
    }

    func testEncodedLayoutForHandshakeWithEmptyPayload() {
        let bytes = [UInt8](DiscordIPCFrame(opcode: .handshake).encoded())
        XCTAssertEqual(bytes, [0, 0, 0, 0, 0, 0, 0, 0])
    }

    func testEncodedLengthUsesLittleEndianForLargerPayloads() {
        let payload = Data(repeating: 0x41, count: 0x0102) // 258 bytes
        let bytes = [UInt8](DiscordIPCFrame(opcode: .frame, payload: payload).encoded())
        XCTAssertEqual(Array(bytes[4..<8]), [0x02, 0x01, 0x00, 0x00])
        XCTAssertEqual(bytes.count, 8 + 0x0102)
    }

    func testRoundTripThroughHeaderAndDecode() {
        for opcode in DiscordIPCOpcode.allCasesForTests {
            let payload = Data(#"{"v":1,"client_id":"773825528921849856"}"#.utf8)
            let original = DiscordIPCFrame(opcode: opcode, payload: payload)
            let encoded = original.encoded()

            let header = DiscordIPCFrame.decodeHeader(encoded.prefix(8))
            XCTAssertEqual(header?.opcode, opcode.rawValue)
            XCTAssertEqual(header?.payloadLength, payload.count)

            let decoded = DiscordIPCFrame.decode(from: encoded)
            XCTAssertEqual(decoded?.frame, original)
            XCTAssertEqual(decoded?.consumed, encoded.count)
        }
    }

    func testDecodeSkipsTrailingBytesAndReportsConsumedCount() {
        let first = DiscordIPCFrame(opcode: .frame, payload: Data("one".utf8))
        let second = DiscordIPCFrame(opcode: .ping, payload: Data("two".utf8))
        var stream = first.encoded()
        stream.append(second.encoded())

        let decodedFirst = DiscordIPCFrame.decode(from: stream)
        XCTAssertEqual(decodedFirst?.frame, first)
        XCTAssertEqual(decodedFirst?.consumed, 8 + 3)

        let remainder = stream.dropFirst(decodedFirst?.consumed ?? 0)
        let decodedSecond = DiscordIPCFrame.decode(from: Data(remainder))
        XCTAssertEqual(decodedSecond?.frame, second)
        XCTAssertEqual(decodedSecond?.consumed, remainder.count)
    }

    func testDecodeReturnsNilForIncompleteInput() {
        let encoded = DiscordIPCFrame(opcode: .frame, payload: Data("payload".utf8)).encoded()
        XCTAssertNil(DiscordIPCFrame.decode(from: Data()))
        XCTAssertNil(DiscordIPCFrame.decode(from: encoded.prefix(7)))
        XCTAssertNil(DiscordIPCFrame.decode(from: encoded.prefix(8)))
        XCTAssertNil(DiscordIPCFrame.decode(from: encoded.dropLast()))
        XCTAssertNotNil(DiscordIPCFrame.decode(from: encoded))
    }

    func testDecodeHeaderRejectsMalformedHeaders() {
        XCTAssertNil(DiscordIPCFrame.decodeHeader(Data()))
        XCTAssertNil(DiscordIPCFrame.decodeHeader(Data(repeating: 0, count: 7)))
        XCTAssertNil(DiscordIPCFrame.decodeHeader(Data(repeating: 0, count: 9)))
        // Negative length (-1 == 0xFFFFFFFF little-endian).
        XCTAssertNil(DiscordIPCFrame.decodeHeader(Data([1, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF])))
        // Length above maxPayloadLength.
        var oversized = Int32(DiscordIPCFrame.maxPayloadLength + 1).littleEndian
        var header = Data([1, 0, 0, 0])
        withUnsafeBytes(of: &oversized) { header.append(contentsOf: $0) }
        XCTAssertNil(DiscordIPCFrame.decodeHeader(header))
        // Exactly maxPayloadLength is accepted.
        var atLimit = Int32(DiscordIPCFrame.maxPayloadLength).littleEndian
        var limitHeader = Data([1, 0, 0, 0])
        withUnsafeBytes(of: &atLimit) { limitHeader.append(contentsOf: $0) }
        XCTAssertEqual(DiscordIPCFrame.decodeHeader(limitHeader)?.payloadLength, DiscordIPCFrame.maxPayloadLength)
        // A complete frame with a malformed header does not decode.
        XCTAssertNil(DiscordIPCFrame.decode(from: Data([1, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0])))
    }
}

private extension DiscordIPCOpcode {
    static let allCasesForTests: [DiscordIPCOpcode] = [.handshake, .frame, .close, .ping, .pong]
}

// MARK: - Payload encoding (pure unit tests)

final class DiscordIPCClientTestsPayloads: XCTestCase {
    func testSetActivityPayloadShape() throws {
        let activity = DiscordActivity(
            type: 2,
            statusDisplayType: 1,
            details: "TunePresence IPC Test",
            state: "Integration test",
            assets: .init(largeImage: "https://example.com/art.jpg", largeText: "Album")
        )
        let data = try DiscordIPCClient.encodeSetActivityPayload(activity: activity, nonce: "nonce-1", pid: 4242)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["cmd"] as? String, "SET_ACTIVITY")
        XCTAssertEqual(json["nonce"] as? String, "nonce-1")

        let args = try XCTUnwrap(json["args"] as? [String: Any])
        XCTAssertEqual(args["pid"] as? Int, 4242)
        let encodedActivity = try XCTUnwrap(args["activity"] as? [String: Any])
        XCTAssertEqual(encodedActivity["type"] as? Int, 2)
        XCTAssertEqual(encodedActivity["status_display_type"] as? Int, 1)
        XCTAssertEqual(encodedActivity["details"] as? String, "TunePresence IPC Test")
        XCTAssertEqual(encodedActivity["state"] as? String, "Integration test")
        let assets = try XCTUnwrap(encodedActivity["assets"] as? [String: Any])
        XCTAssertEqual(assets["large_image"] as? String, "https://example.com/art.jpg")
        XCTAssertEqual(assets["large_text"] as? String, "Album")
        // Nil activity fields must be omitted, not encoded as null.
        XCTAssertFalse(encodedActivity.keys.contains("details_url"))
        XCTAssertFalse(encodedActivity.keys.contains("buttons"))
        XCTAssertFalse(assets.keys.contains("small_image"))
    }

    func testClearActivityPayloadOmitsActivityKey() throws {
        let data = try DiscordIPCClient.encodeSetActivityPayload(activity: nil, nonce: "nonce-2", pid: 7)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["cmd"] as? String, "SET_ACTIVITY")
        XCTAssertEqual(json["nonce"] as? String, "nonce-2")
        let args = try XCTUnwrap(json["args"] as? [String: Any])
        XCTAssertEqual(Set(args.keys), ["pid"])
        XCTAssertEqual(args["pid"] as? Int, 7)
    }

    func testClientIDValidation() {
        XCTAssertTrue(DiscordIPCClient.isValidClientID("773825528921849856"))
        XCTAssertFalse(DiscordIPCClient.isValidClientID(""))
        XCTAssertFalse(DiscordIPCClient.isValidClientID("abc"))
        XCTAssertFalse(DiscordIPCClient.isValidClientID("123abc"))
        XCTAssertFalse(DiscordIPCClient.isValidClientID("123 456"))
        XCTAssertFalse(DiscordIPCClient.isValidClientID("-123"))
        XCTAssertFalse(DiscordIPCClient.isValidClientID("１２３")) // non-ASCII digits
    }
}

// MARK: - Socket path discovery (pure unit tests)

final class DiscordIPCClientTestsSocketPaths: XCTestCase {
    private func makeScratchDirectory() throws -> URL {
        try makeShortScratchDirectory(prefix: "tppaths")
    }

    func testSearchOrderIsSocketDirectoryThenTMPDIRThenTmpThenAppSupport() throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let explicit = scratch.appendingPathComponent("explicit", isDirectory: true)
        let tmp = scratch.appendingPathComponent("tmpdir", isDirectory: true)
        let home = scratch.appendingPathComponent("home", isDirectory: true)

        let paths = DiscordIPCClient.socketPaths(
            socketDirectory: explicit,
            environment: ["TMPDIR": tmp.path + "/"],
            homeDirectory: home.path
        ).map(\.path)

        let explicitDir = explicit.path
        let tmpDir = tmp.path
        let discordHome = home.appendingPathComponent("Library/Application Support/discord").path

        XCTAssertEqual(paths.count, 40)
        XCTAssertEqual(Array(paths[0..<10]), (0...9).map { "\(explicitDir)/discord-ipc-\($0)" })
        XCTAssertEqual(Array(paths[10..<20]), (0...9).map { "\(tmpDir)/discord-ipc-\($0)" })
        XCTAssertEqual(Array(paths[20..<30]), (0...9).map { "/tmp/discord-ipc-\($0)" })
        XCTAssertEqual(Array(paths[30..<40]), (0...9).map { "\(discordHome)/discord-ipc-\($0)" })
    }

    func testWithoutSocketDirectoryTMPDIRComesFirst() throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let tmp = scratch.appendingPathComponent("tmpdir", isDirectory: true)
        let home = scratch.appendingPathComponent("home", isDirectory: true)

        let paths = DiscordIPCClient.socketPaths(
            environment: ["TMPDIR": tmp.path],
            homeDirectory: home.path
        ).map(\.path)

        XCTAssertEqual(paths.count, 30)
        XCTAssertEqual(paths.first, "\(tmp.path)/discord-ipc-0")
        XCTAssertEqual(paths[9], "\(tmp.path)/discord-ipc-9")
        XCTAssertEqual(paths[10], "/tmp/discord-ipc-0")
    }

    func testDuplicateDirectoriesAreSkipped() throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let explicit = scratch.appendingPathComponent("explicit", isDirectory: true)
        let home = scratch.appendingPathComponent("home", isDirectory: true)

        // TMPDIR pointing at /tmp (with trailing slash) must not duplicate the /tmp candidates.
        let paths = DiscordIPCClient.socketPaths(
            socketDirectory: explicit,
            environment: ["TMPDIR": "/tmp/"],
            homeDirectory: home.path
        ).map(\.path)
        XCTAssertEqual(paths.count, 30)
        XCTAssertEqual(Array(paths[10..<20]), (0...9).map { "/tmp/discord-ipc-\($0)" })
        XCTAssertEqual(paths[20], "\(home.path)/Library/Application Support/discord/discord-ipc-0")

        // An explicit socket directory equal to TMPDIR is also only searched once.
        let sameDirectory = DiscordIPCClient.socketPaths(
            socketDirectory: URL(fileURLWithPath: "/tmp", isDirectory: true),
            environment: ["TMPDIR": "/tmp"],
            homeDirectory: home.path
        ).map(\.path)
        XCTAssertEqual(sameDirectory.count, 20)
        XCTAssertEqual(sameDirectory[0], "/tmp/discord-ipc-0")
    }

    func testEmptyOrMissingTMPDIRIsSkipped() throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let home = scratch.appendingPathComponent("home", isDirectory: true)

        for environment in [[String: String](), ["TMPDIR": ""]] {
            let paths = DiscordIPCClient.socketPaths(environment: environment, homeDirectory: home.path).map(\.path)
            XCTAssertEqual(paths.count, 20)
            XCTAssertEqual(paths.first, "/tmp/discord-ipc-0")
            XCTAssertEqual(paths[10], "\(home.path)/Library/Application Support/discord/discord-ipc-0")
        }
    }

    func testPathsThatDoNotFitInSockaddrUnAreOmitted() throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let longDirectory = scratch.appendingPathComponent(String(repeating: "a", count: 120), isDirectory: true)
        let home = scratch.appendingPathComponent("home", isDirectory: true)
        XCTAssertGreaterThan(longDirectory.path.utf8.count, DiscordIPCClient.maxSocketPathLength)

        let paths = DiscordIPCClient.socketPaths(
            socketDirectory: longDirectory,
            environment: ["TMPDIR": scratch.path],
            homeDirectory: home.path
        ).map(\.path)
        XCTAssertFalse(paths.contains { $0.hasPrefix(longDirectory.path) })
        XCTAssertEqual(paths.first, "\(scratch.path)/discord-ipc-0")
        XCTAssertTrue(paths.allSatisfy { $0.utf8.count <= DiscordIPCClient.maxSocketPathLength })
    }

    func testClientIDOverloadMatchesDefaultOrder() {
        let withClientID = DiscordIPCClient.socketPaths(clientID: fakeClientID, socketDirectory: nil).map(\.path)
        let withoutClientID = DiscordIPCClient.socketPaths(socketDirectory: nil).map(\.path)
        XCTAssertEqual(withClientID, withoutClientID)
        XCTAssertEqual(withClientID.count % 10, 0)
        XCTAssertTrue(withClientID.first?.hasSuffix("/discord-ipc-0") ?? false)
    }

    func testSocketDirectoryIsOnlyAPreferredCandidateNotExclusive() throws {
        let scratch = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: scratch) }
        // A directory with no socket still lists the fallback locations afterwards, so the client
        // falls through to $TMPDIR etc. when the explicit directory has no socket.
        let empty = scratch.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let paths = DiscordIPCClient.socketPaths(
            socketDirectory: empty,
            environment: ["TMPDIR": "/tmp"],
            homeDirectory: scratch.path
        ).map(\.path)
        XCTAssertEqual(paths[0], "\(empty.path)/discord-ipc-0")
        XCTAssertEqual(paths[10], "/tmp/discord-ipc-0")
    }
}

// MARK: - Client behavior against a fake IPC server

final class DiscordIPCClientTestsFakeServer: XCTestCase {
    private func makeClient(for server: FakeDiscordServer, operationTimeout: TimeInterval = 3) -> DiscordIPCClient {
        // Keep fallback directories pointing at the scratch area so a missing fake socket can never
        // reach the user's real Discord.
        let emptyFallback = server.directory.appendingPathComponent("fallback", isDirectory: true)
        return DiscordIPCClient(
            clientID: fakeClientID,
            socketDirectory: server.directory,
            environment: ["TMPDIR": emptyFallback.path],
            homeDirectory: emptyFallback.path,
            handshakeTimeout: operationTimeout,
            activityTimeout: operationTimeout
        )
    }

    private func runScript(_ body: @escaping @Sendable () throws -> Void) -> (XCTestExpectation, ErrorBox) {
        let done = expectation(description: "fake server script completed")
        let box = ErrorBox()
        DispatchQueue.global().async {
            do { try body() } catch { box.set(error) }
            done.fulfill()
        }
        return (done, box)
    }

    func testInvalidClientIDThrowsBeforeTouchingAnySocket() async throws {
        for badID in ["", "abc", "123abc", "12 34", "-1"] {
            let client = DiscordIPCClient(clientID: badID, socketDirectory: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)"))
            do {
                _ = try await client.connect()
                XCTFail("Expected invalidClientID for '\(badID)'")
            } catch let error as DiscordIPCError {
                XCTAssertEqual(error, .invalidClientID, "for '\(badID)'")
            }
            let connected = await client.isConnected
            XCTAssertFalse(connected)
        }
    }

    func testDiscordNotRunningWhenNoSocketExists() async throws {
        let scratch = try makeShortScratchDirectory(prefix: "tpnodiscord")
        defer { try? FileManager.default.removeItem(at: scratch) }

        let client = DiscordIPCClient(
            clientID: fakeClientID,
            socketDirectory: scratch,
            environment: ["TMPDIR": scratch.path],
            homeDirectory: scratch.path,
            handshakeTimeout: 1,
            activityTimeout: 1
        )
        do {
            _ = try await client.connect()
            XCTFail("Expected discordNotRunning")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .discordNotRunning)
        }
        let connected = await client.isConnected
        XCTAssertFalse(connected)
    }

    func testSetActivityWithoutConnectionThrowsNotConnected() async throws {
        let client = DiscordIPCClient(clientID: fakeClientID)
        do {
            try await client.setActivity(nil)
            XCTFail("Expected notConnected")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .notConnected)
        }
        do {
            try await client.setActivity(DiscordActivity(type: 2, details: "x"))
            XCTFail("Expected notConnected")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .notConnected)
        }
    }

    func testHandshakePingPongSetClearFlowAgainstFakeServer() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)
        let setNonce = ErrorBox()
        let clearNonce = ErrorBox()

        let (done, scriptError) = runScript {
            try server.acceptClient()

            // 1. Handshake
            let handshake = try server.readHandshake()
            XCTAssertEqual(handshake["v"] as? Int, 1)
            XCTAssertEqual(handshake["client_id"] as? String, fakeClientID)

            // 2. A PING before READY must be answered with a PONG carrying the identical payload.
            let pingPayload = Data(#"{"nonce":"server-ping-1"}"#.utf8)
            try server.writeFrame(DiscordIPCFrame(opcode: .ping, payload: pingPayload))
            let pong = try server.readFrame()
            XCTAssertEqual(pong.opcode, DiscordIPCOpcode.pong.rawValue)
            XCTAssertEqual(pong.payload, pingPayload)

            // 3. READY, deliberately fragmented across two writes with a pause in between.
            let ready = try FakeDiscordServer.readyFrame()
            let readyBytes = ready.encoded()
            try server.writeRaw(Data(readyBytes.prefix(5)))
            usleep(40_000)
            try server.writeRaw(Data(readyBytes.dropFirst(5)))

            // 4. SET_ACTIVITY (set)
            let setFrame = try server.readFrame()
            XCTAssertEqual(setFrame.opcode, DiscordIPCOpcode.frame.rawValue)
            let setJSON = try FakeDiscordServer.json(setFrame)
            XCTAssertEqual(setJSON["cmd"] as? String, "SET_ACTIVITY")
            let setNonceValue = try XCTUnwrap(setJSON["nonce"] as? String)
            XCTAssertFalse(setNonceValue.isEmpty)
            let setArgs = try XCTUnwrap(setJSON["args"] as? [String: Any])
            XCTAssertEqual(setArgs["pid"] as? Int, Int(getpid()))
            let activity = try XCTUnwrap(setArgs["activity"] as? [String: Any])
            XCTAssertEqual(activity["type"] as? Int, 2)
            XCTAssertEqual(activity["status_display_type"] as? Int, 1)
            XCTAssertEqual(activity["details"] as? String, "TunePresence IPC Test")
            XCTAssertEqual(activity["state"] as? String, "Integration test")
            let assets = try XCTUnwrap(activity["assets"] as? [String: Any])
            XCTAssertEqual(assets["large_image"] as? String, "https://example.com/art.jpg")

            // An unrelated dispatch frame (no nonce) must be skipped by the client.
            try server.writeFrame(try FakeDiscordServer.frame(["cmd": "DISPATCH", "evt": "SOME_EVENT", "data": ["x": 1]]))
            // Then the matching ack.
            try server.writeFrame(try FakeDiscordServer.frame(["cmd": "SET_ACTIVITY", "nonce": setNonceValue, "data": ["name": "TunePresence", "type": 2]]))
            setNonce.set(SimpleBox(value: setNonceValue))

            // 5. SET_ACTIVITY (clear)
            let clearFrame = try server.readFrame()
            XCTAssertEqual(clearFrame.opcode, DiscordIPCOpcode.frame.rawValue)
            let clearJSON = try FakeDiscordServer.json(clearFrame)
            XCTAssertEqual(clearJSON["cmd"] as? String, "SET_ACTIVITY")
            let clearNonceValue = try XCTUnwrap(clearJSON["nonce"] as? String)
            let clearArgs = try XCTUnwrap(clearJSON["args"] as? [String: Any])
            XCTAssertEqual(Set(clearArgs.keys), ["pid"], "Clearing must send args with only pid")
            XCTAssertEqual(clearArgs["pid"] as? Int, Int(getpid()))
            // A PING while waiting for the ack must also be answered.
            try server.writeFrame(DiscordIPCFrame(opcode: .ping, payload: Data("p2".utf8)))
            let pong2 = try server.readFrame()
            XCTAssertEqual(pong2.opcode, DiscordIPCOpcode.pong.rawValue)
            XCTAssertEqual(pong2.payload, Data("p2".utf8))
            try server.writeFrame(try FakeDiscordServer.frame(["cmd": "SET_ACTIVITY", "nonce": clearNonceValue, "data": ["name": "TunePresence", "type": 2]]))
            clearNonce.set(SimpleBox(value: clearNonceValue))
        }

        let user = try await client.connect()
        let connected = await client.isConnected
        XCTAssertTrue(connected)
        XCTAssertEqual(user, DiscordUser(id: "42", username: "tester", globalName: "Test User", discriminator: "0"))
        let currentUser = await client.currentUser
        XCTAssertEqual(currentUser, user)
        let path = await client.connectedSocketPath
        XCTAssertEqual(path, server.socketPath)

        try await client.setActivity(DiscordActivity(
            type: 2,
            statusDisplayType: 1,
            details: "TunePresence IPC Test",
            state: "Integration test",
            assets: .init(largeImage: "https://example.com/art.jpg")
        ))
        try await client.setActivity(nil)

        await client.disconnect()
        let connectedAfter = await client.isConnected
        XCTAssertFalse(connectedAfter)
        let userAfter = await client.currentUser
        XCTAssertNil(userAfter)

        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
        XCTAssertNotEqual(setNonce.error as? SimpleBox<String>, clearNonce.error as? SimpleBox<String>)
        XCTAssertNotNil(setNonce.error)
        XCTAssertNotNil(clearNonce.error)
    }

    func testHandshakeCloseFrameThrowsClosedAndResets() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.closeFrame(code: 4000, message: "Invalid Client ID"))
        }

        do {
            _ = try await client.connect()
            XCTFail("Expected closed error")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .closed(code: 4000, message: "Invalid Client ID"))
        }
        let connected = await client.isConnected
        XCTAssertFalse(connected)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
    }

    func testHandshakeWithoutReadyTimesOut() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server, operationTimeout: 0.25)

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            // Never send READY; hold the connection open until the client gives up.
            _ = try? server.readExact(1)
        }

        let started = Date()
        do {
            _ = try await client.connect()
            XCTFail("Expected timeout")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .timeout)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        let connected = await client.isConnected
        XCTAssertFalse(connected)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
    }

    func testSetActivityErrorReplyThrowsProtocolErrorAndKeepsConnection() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame())

            // First SET_ACTIVITY -> ERROR reply with the matching nonce.
            let rejected = try server.readFrame()
            let rejectedNonce = try XCTUnwrap(try FakeDiscordServer.json(rejected)["nonce"] as? String)
            try server.writeFrame(try FakeDiscordServer.frame([
                "cmd": "SET_ACTIVITY",
                "evt": "ERROR",
                "nonce": rejectedNonce,
                "data": ["code": 4000, "message": "child \"activity\" was not found"],
            ]))

            // Connection must still be usable: a second SET_ACTIVITY is acknowledged.
            let retry = try server.readFrame()
            let retryNonce = try XCTUnwrap(try FakeDiscordServer.json(retry)["nonce"] as? String)
            try server.writeFrame(try FakeDiscordServer.frame(["cmd": "SET_ACTIVITY", "nonce": retryNonce, "data": [:]]))
        }

        _ = try await client.connect()
        do {
            try await client.setActivity(DiscordActivity(type: 2, details: "bad"))
            XCTFail("Expected protocolError")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .protocolError("(4000) child \"activity\" was not found"))
        }
        let stillConnected = await client.isConnected
        XCTAssertTrue(stillConnected, "An ERROR reply is an application-level rejection; the socket stays open")

        try await client.setActivity(nil)
        await client.disconnect()
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
    }

    func testCloseFrameDuringSetActivityThrowsClosedAndResets() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame())
            _ = try server.readFrame() // SET_ACTIVITY
            try server.writeFrame(try FakeDiscordServer.closeFrame(code: 1000, message: "Shutting down"))
        }

        _ = try await client.connect()
        do {
            try await client.setActivity(DiscordActivity(type: 2, details: "x"))
            XCTFail("Expected closed error")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .closed(code: 1000, message: "Shutting down"))
        }
        let connected = await client.isConnected
        XCTAssertFalse(connected)
        do {
            try await client.setActivity(nil)
            XCTFail("Expected notConnected after close")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .notConnected)
        }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
    }

    func testAbruptSocketCloseDuringSetActivityThrowsConnectionFailedAndResets() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame())
            _ = try server.readFrame() // SET_ACTIVITY
            server.closeClient() // Discord died without a CLOSE frame
        }

        _ = try await client.connect()
        do {
            try await client.setActivity(DiscordActivity(type: 2, details: "x"))
            XCTFail("Expected connectionFailed")
        } catch let error as DiscordIPCError {
            guard case .connectionFailed = error else {
                return XCTFail("Expected connectionFailed, got \(error)")
            }
        }
        let connected = await client.isConnected
        XCTAssertFalse(connected)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
    }

    func testSetActivityTimeoutResetsConnection() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server, operationTimeout: 0.25)

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame())
            _ = try server.readFrame() // SET_ACTIVITY; never reply
            _ = try? server.readExact(1)
        }

        _ = try await client.connect()
        let started = Date()
        do {
            try await client.setActivity(DiscordActivity(type: 2, details: "x"))
            XCTFail("Expected timeout")
        } catch let error as DiscordIPCError {
            XCTAssertEqual(error, .timeout)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        let connected = await client.isConnected
        XCTAssertFalse(connected)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
    }

    func testConnectWhileConnectedResetsPreviousConnection() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)
        let firstClosed = ErrorBox()

        let (done, scriptError) = runScript {
            // First connection
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame(user: ["id": "1", "username": "first"]))

            // Second connection (client resets the first before reconnecting)
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame(user: ["id": "2", "username": "second"]))

            let closed = server.waitForPeerClose(fd: server.previousClientFD)
            firstClosed.set(SimpleBox(value: closed))
        }

        let firstUser = try await client.connect()
        XCTAssertEqual(firstUser?.username, "first")
        let secondUser = try await client.connect()
        XCTAssertEqual(secondUser?.username, "second")
        let connected = await client.isConnected
        XCTAssertTrue(connected)
        await client.disconnect()

        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
        XCTAssertEqual(firstClosed.error as? SimpleBox<Bool>, SimpleBox(value: true), "Previous socket should be closed by the client")
    }

    func testDisconnectClosesSocketAndIsIdempotent() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)
        let peerClosed = ErrorBox()

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame())
            // disconnect() first sends a best-effort CLOSE frame (op 2, empty payload)...
            let goodbye = try server.readFrame()
            XCTAssertEqual(goodbye.opcode, DiscordIPCOpcode.close.rawValue)
            XCTAssertEqual(goodbye.payload, Data())
            // ...then closes the socket.
            peerClosed.set(SimpleBox(value: server.waitForPeerClose(fd: server.clientFD)))
        }

        _ = try await client.connect()
        await client.disconnect()
        await client.disconnect() // idempotent
        let connected = await client.isConnected
        XCTAssertFalse(connected)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)
        XCTAssertEqual(peerClosed.error as? SimpleBox<Bool>, SimpleBox(value: true))
    }

    func testIsConnectedDetectsPeerShutdownWithoutIO() async throws {
        let server = try FakeDiscordServer()
        defer { server.cleanup() }
        let client = makeClient(for: server)

        let (done, scriptError) = runScript {
            try server.acceptClient()
            _ = try server.readHandshake()
            try server.writeFrame(try FakeDiscordServer.readyFrame())
            // Give the client a moment to observe READY, then shut the socket down like a quitting Discord.
            usleep(100_000)
            server.closeClient()
        }

        _ = try await client.connect()
        let connectedBefore = await client.isConnected
        XCTAssertTrue(connectedBefore)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertNil(scriptError.error)

        // The socket is at EOF now; isConnected should notice without any explicit I/O call.
        var observedDisconnect = false
        for _ in 0..<50 {
            let connected = await client.isConnected
            if !connected {
                observedDisconnect = true
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(observedDisconnect, "isConnected should flip to false after Discord closes the socket")
    }
}

/// Tiny Sendable box so background scripts can hand values back through `ErrorBox`.
private struct SimpleBox<T: Equatable>: Error, Equatable {
    let value: T
    init(value: T) { self.value = value }
}

// MARK: - Live integration test against the real Discord desktop app
//
// These tests talk to the user's real Discord desktop app and briefly change their presence.
// They are OPT-IN so normal `swift test` runs never touch Discord and never flake on Discord's
// throttling of repeated handshakes for the same client ID. To run them:
//
//     TUNEPRESENCE_LIVE_DISCORD_TESTS=1 swift test --filter DiscordIPCClientTestsLiveIntegration
//
// They are also skipped automatically when no Discord IPC socket exists.

final class DiscordIPCClientTestsLiveIntegration: XCTestCase {
    /// Public Discord application ID known to handshake successfully on this machine.
    private static let liveClientID = "773825528921849856"

    /// Set `TUNEPRESENCE_LIVE_DISCORD_TESTS=1` in the environment to enable the live tests.
    private static func requireLiveTestsOptIn() throws {
        guard ProcessInfo.processInfo.environment["TUNEPRESENCE_LIVE_DISCORD_TESTS"] == "1" else {
            throw XCTSkip("Live Discord tests are opt-in; set TUNEPRESENCE_LIVE_DISCORD_TESTS=1 to run them against the real Discord desktop app.")
        }
    }

    private func liveSocketPath() -> String? {
        let candidates = DiscordIPCClient.socketPaths(clientID: Self.liveClientID)
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }?.path
    }

    func testLiveConnectSetActivityAndClear() async throws {
        try Self.requireLiveTestsOptIn()
        guard let socketPath = liveSocketPath() else {
            throw XCTSkip("Discord IPC socket not found; skipping live integration test.")
        }
        print("[LiveIntegration] Using live socket: \(socketPath)")

        // Discord throttles rapid repeat handshakes per client ID (an immediate reconnect can stall
        // for 15-25s before READY arrives), so the live test uses a patient handshake budget and one
        // retry on timeout instead of the 10s default.
        let client = DiscordIPCClient(
            clientID: Self.liveClientID,
            socketDirectory: nil,
            environment: ProcessInfo.processInfo.environment,
            homeDirectory: NSHomeDirectory(),
            handshakeTimeout: 20,
            activityTimeout: 10
        )
        // Always leave the user's real Discord presence clean, even if an assertion throws below.
        addTeardownBlock {
            try? await client.setActivity(nil)
            await client.disconnect()
        }

        let connectStart = Date()
        var handshakeUser: DiscordUser?
        for attempt in 1...2 {
            do {
                handshakeUser = try await client.connect()
                break
            } catch let error as DiscordIPCError {
                if case .timeout = error, attempt < 2 {
                    print("[LiveIntegration] Handshake attempt \(attempt) timed out (Discord may be throttling new connections); retrying once...")
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                throw error
            }
        }
        print(String(format: "[LiveIntegration] Handshake completed in %.2fs", Date().timeIntervalSince(connectStart)))

        let user = handshakeUser
        let connected = await client.isConnected
        XCTAssertTrue(connected, "Expected isConnected after a successful handshake")
        let readyUser = try XCTUnwrap(user, "Expected the READY frame to contain a Discord user")
        XCTAssertFalse(readyUser.id.isEmpty)
        XCTAssertFalse(readyUser.username.isEmpty)
        print("[LiveIntegration] READY user: \(readyUser.username) (id \(readyUser.id))")

        let activity = DiscordActivity(
            type: 2,
            statusDisplayType: 1,
            details: "TunePresence IPC Test",
            state: "Integration test",
            assets: .init(largeImage: "https://is1-ssl.mzstatic.com/image/thumb/Music211/v4/6b/8e/9c/6b8e9c0e-3f6a-4a0e-9c5e-2f1b1c8a9d1e/600x600bb.jpg")
        )

        try await client.setActivity(activity)
        let stillConnected = await client.isConnected
        XCTAssertTrue(stillConnected, "Expected connection to remain healthy after SET_ACTIVITY")
        // Brief pause so the activity is actually visible in Discord before it gets cleared.
        try await Task.sleep(nanoseconds: 750_000_000)

        try await client.setActivity(nil)
        let connectedAfterClear = await client.isConnected
        XCTAssertTrue(connectedAfterClear, "Expected connection to remain healthy after clearing")

        await client.disconnect()
        let connectedAfterDisconnect = await client.isConnected
        XCTAssertFalse(connectedAfterDisconnect, "Expected isConnected to be false after disconnect")
    }

    func testLiveInvalidButNumericClientIDIsRejectedByDiscord() async throws {
        try Self.requireLiveTestsOptIn()
        guard liveSocketPath() != nil else {
            throw XCTSkip("Discord IPC socket not found; skipping live integration test.")
        }
        // 20 digits: passes local validation, but is not a real Discord application.
        let client = DiscordIPCClient(clientID: "99999999999999999999")
        do {
            _ = try await client.connect()
            await client.disconnect()
            throw XCTSkip("Discord accepted the synthetic client ID; nothing to assert.")
        } catch let error as DiscordIPCError {
            switch error {
            case .closed(let code, _):
                XCTAssertEqual(code, 4000, "Invalid client ID should be rejected with CLOSE 4000, got \(error)")
            case .handshakeFailed:
                break
            case .timeout:
                throw XCTSkip("Discord did not answer the invalid client ID handshake in time.")
            default:
                XCTFail("Unexpected error for invalid client ID: \(error)")
            }
        }
        let connected = await client.isConnected
        XCTAssertFalse(connected)
    }
}
