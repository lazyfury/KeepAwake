import Darwin
import AppCore
import Foundation

/// Reads process liveness and start time via libproc. Used both by the app
/// (to drop leases of dead agents) and by the CLI (to record pidStart).
public enum ProcessProbe {
    public struct Info: Equatable, Sendable {
        public var pid: Int32
        public var parentPID: Int32
        public var startTime: UInt64
        public var isZombie: Bool
    }

    public static func info(for pid: Int32) -> Info? {
        guard pid > 0 else { return nil }
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size)
        guard result == size else { return nil }
        let start = UInt64(bsd.pbi_start_tvsec) &* 1_000_000 &+ UInt64(bsd.pbi_start_tvusec)
        return Info(
            pid: pid,
            parentPID: Int32(bsd.pbi_ppid),
            startTime: start,
            isZombie: UInt32(bsd.pbi_status) == UInt32(SZOMB)
        )
    }

    public static func startTime(of pid: Int32) -> UInt64? {
        info(for: pid)?.startTime
    }

    public static func isAlive(pid: Int32, startTime expectedStart: UInt64?) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) != 0 && errno != EPERM { return false }
        guard let info = info(for: pid) else {
            // kill(0) succeeded but libproc gave nothing (e.g. permissions); be conservative.
            return expectedStart == nil
        }
        if info.isZombie { return false }
        if let expectedStart, info.startTime != expectedStart { return false }
        return true
    }

    /// Best-effort process name (used to identify the agent process in the ancestry).
    public static func name(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Walks the parent chain from `startPID` (inclusive) and returns the nearest
    /// ancestor whose process name matches one of `nameHints`.
    public static func findAncestor(matching hints: [String], startingAt startPID: Int32, maxDepth: Int = 16) -> Int32? {
        guard !hints.isEmpty else { return nil }
        var pid = startPID
        for _ in 0..<maxDepth {
            guard pid > 1 else { return nil }
            if let name = name(of: pid) {
                let lower = name.lowercased()
                if hints.contains(where: { hint in lower == hint || lower.hasPrefix(hint + "-") || lower == hint + "_cli" }) {
                    return pid
                }
            }
            guard let parent = info(for: pid)?.parentPID, parent != pid else { return nil }
            pid = parent
        }
        return nil
    }
}
