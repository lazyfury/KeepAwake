import AppCore
import AgentHookKit
import Darwin
import Foundation

/// Listens on a UNIX domain socket and feeds hook events into the coordinator.
/// All work happens on the main actor; local clients write a tiny request line
/// immediately, so per-connection reads are bounded (200 ms).
@MainActor
public final class AgentLeaseServer {
    public typealias Handler = @MainActor (IPCRequest) -> IPCResponse

    public enum ServerError: Error, LocalizedError, Equatable {
        case alreadyRunning
        case socketPathTooLong
        case system(String)

        public var errorDescription: String? {
            switch self {
            case .alreadyRunning:
                return "Agent Helper is already listening on the hook socket."
            case .socketPathTooLong:
                return "Socket path is too long."
            case .system(let message):
                return message
            }
        }
    }

    private let socketPath: String
    private let handler: Handler
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    public private(set) var isRunning = false

    public init(socketURL: URL = SocketPath.defaultSocketURL(), handler: @escaping Handler) {
        self.socketPath = socketURL.path
        self.handler = handler
    }

    public func start() throws {
        guard !isRunning else { return }
        let fm = FileManager.default
        let directory = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch {
            throw ServerError.system(error.localizedDescription)
        }

        // Refuse to steal the socket from a live instance.
        if fm.fileExists(atPath: socketPath), Self.canConnect(path: socketPath) {
            throw ServerError.alreadyRunning
        }
        unlink(socketPath)

        guard let address = UnixSocketAddress(path: socketPath) else {
            throw ServerError.socketPathTooLong
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ServerError.system("socket() errno \(errno)") }

        let bindResult = address.withSockaddr { bind(fd, $0, $1) }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            throw ServerError.system("bind() errno \(code)")
        }
        chmod(socketPath, 0o600)
        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            unlink(socketPath)
            throw ServerError.system("listen() errno \(code)")
        }
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.acceptPending()
            }
        }
        src.setCancelHandler {
            close(fd)
        }
        src.resume()

        listenFD = fd
        source = src
        isRunning = true
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        listenFD = -1
        source?.cancel()
        source = nil
        unlink(socketPath)
    }

    private static func canConnect(path: String) -> Bool {
        guard let address = UnixSocketAddress(path: path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return address.withSockaddr { connect(fd, $0, $1) } == 0
    }

    private func acceptPending() {
        guard listenFD >= 0 else { return }
        while true {
            var address = sockaddr_un()
            var length = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    accept(listenFD, sockaddrPointer, &length)
                }
            }
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            handleConnection(clientFD)
        }
    }

    private func handleConnection(_ fd: Int32) {
        defer { close(fd) }

        // A client that disappears before reading our reply must not raise
        // SIGPIPE (whose default disposition would terminate the app).
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        // Only the current user may talk to us.
        var uid: uid_t = 0
        var gid: gid_t = 0
        if getpeereid(fd, &uid, &gid) == 0, uid != getuid() {
            return
        }

        guard let line = SocketIO.readLine(fd: fd, timeoutMs: 200, maxBytes: IPCCodec.maxLineBytes) else {
            return
        }
        guard let request = IPCCodec.decode(IPCRequest.self, from: line) else {
            writeResponse(IPCResponse(ok: false, error: "bad request"), to: fd)
            return
        }
        let response = handler(request)
        writeResponse(response, to: fd)
    }

    private func writeResponse(_ response: IPCResponse, to fd: Int32) {
        guard let data = try? IPCCodec.encodeLine(response) else { return }
        _ = SocketIO.writeAll(fd: fd, data: data)
    }
}
