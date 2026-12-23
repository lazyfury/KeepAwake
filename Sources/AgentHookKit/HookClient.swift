import Darwin
import AppCore
import Foundation

/// A `sockaddr_un` wrapper with safe lifetime handling for POSIX calls.
public struct UnixSocketAddress {
    public let address: sockaddr_un
    public let length: socklen_t

    public init?(path: String) {
        var addr = sockaddr_un()
        let cap = MemoryLayout.size(ofValue: addr.sun_path)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= cap else { return nil }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &addr.sun_path) { tuplePtr in
            tuplePtr.withMemoryRebound(to: CChar.self, capacity: cap) { dst in
                for (index, byte) in bytes.enumerated() {
                    dst[index] = byte
                }
            }
        }
        self.address = addr
        self.length = socklen_t(MemoryLayout<sockaddr_un>.size)
    }

    public func withSockaddr<R>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R {
        var addr = address
        return withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                body(sockaddrPointer, length)
            }
        }
    }
}

public enum SocketIO {
    /// Writes all bytes, retrying on EINTR. Returns false on error.
    @discardableResult
    public static func writeAll(fd: Int32, data: Data) -> Bool {
        var offset = 0
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return true }
            while offset < raw.count {
                let n = write(fd, base.advanced(by: offset), raw.count - offset)
                if n > 0 {
                    offset += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    /// Reads a single line (up to `maxBytes`) with an overall timeout. Returns nil on error/timeout without data.
    public static func readLine(fd: Int32, timeoutMs: Int, maxBytes: Int) -> Data? {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 512)
        while data.count < maxBytes {
            let remainingMs = Int(deadline.timeIntervalSinceNow * 1000.0)
            if remainingMs <= 0 { break }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, Int32(min(remainingMs, 1000)))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { break }
            let n = read(fd, &buffer, buffer.count)
            if n > 0 {
                data.append(buffer, count: n)
                if data.contains(0x0A) { break }
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                break
            }
        }
        return data.isEmpty ? nil : data
    }
}

public enum HookClient {
    public struct Result: Sendable, Equatable {
        public var response: IPCResponse?
        public var error: String?
        public var connectedPath: String?

        public init(response: IPCResponse? = nil, error: String? = nil, connectedPath: String? = nil) {
            self.response = response
            self.error = error
            self.connectedPath = connectedPath
        }
    }

    /// Tries each candidate socket URL in order. Stops at the first one that
    /// connects successfully.
    public static func send(_ request: IPCRequest, to urls: [URL], timeoutMs: Int = 300) -> Result {
        guard let payload = try? IPCCodec.encodeLine(request) else {
            return Result(error: "encode failed")
        }
        var lastError = "no socket candidates"
        for url in urls {
            let path = url.path
            guard let addr = UnixSocketAddress(path: path) else {
                lastError = "socket path too long: \(path)"
                continue
            }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else {
                lastError = "socket() errno \(errno)"
                continue
            }
            defer { close(fd) }

            var noSigPipe: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            var timeout = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            let connectResult = addr.withSockaddr { pointer, len in connect(fd, pointer, len) }
            guard connectResult == 0 else {
                lastError = "connect errno \(errno)"
                continue
            }

            guard SocketIO.writeAll(fd: fd, data: payload) else {
                lastError = "write errno \(errno)"
                continue
            }
            shutdown(fd, SHUT_WR)

            let reply = SocketIO.readLine(fd: fd, timeoutMs: timeoutMs, maxBytes: IPCCodec.maxLineBytes)
            let response = reply.flatMap { IPCCodec.decode(IPCResponse.self, from: $0) }
            return Result(response: response, error: nil, connectedPath: path)
        }
        return Result(error: lastError)
    }

    public static func send(_ request: IPCRequest, to url: URL, timeoutMs: Int = 300) -> Result {
        send(request, to: [url], timeoutMs: timeoutMs)
    }
}
