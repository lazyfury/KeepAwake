import Foundation

/// One active AI-agent lease. Keyed by `"<agent>:<session>"` so parallel sessions
/// (and parallel agents) are counted independently.
public struct AgentLeaseState: Equatable, Sendable, Identifiable {
    public var key: String
    public var agent: String
    public var pid: Int32?
    public var pidStart: UInt64?
    public var acquiredAt: Date
    public var lastEventAt: Date

    public var id: String { key }

    public init(key: String, agent: String, pid: Int32?, pidStart: UInt64?, acquiredAt: Date, lastEventAt: Date) {
        self.key = key
        self.agent = agent
        self.pid = pid
        self.pidStart = pidStart
        self.acquiredAt = acquiredAt
        self.lastEventAt = lastEventAt
    }
}

/// Pure lease table with begin / refresh / end and TTL / liveness purging.
public struct AgentLeaseStore: Equatable, Sendable {
    public private(set) var leases: [String: AgentLeaseState]

    public init(leases: [String: AgentLeaseState] = [:]) {
        self.leases = leases
    }

    public var isEmpty: Bool { leases.isEmpty }

    public var sorted: [AgentLeaseState] {
        leases.values.sorted {
            if $0.acquiredAt != $1.acquiredAt { return $0.acquiredAt < $1.acquiredAt }
            return $0.key < $1.key
        }
    }

    public func lease(for key: String) -> AgentLeaseState? { leases[key] }

    @discardableResult
    public mutating func begin(key: String, agent: String, pid: Int32?, pidStart: UInt64?, now: Date) -> AgentLeaseState {
        if var existing = leases[key] {
            existing.agent = agent
            existing.lastEventAt = now
            if let pid { existing.pid = pid }
            if let pidStart { existing.pidStart = pidStart }
            leases[key] = existing
            return existing
        }
        let lease = AgentLeaseState(key: key, agent: agent, pid: pid, pidStart: pidStart, acquiredAt: now, lastEventAt: now)
        leases[key] = lease
        return lease
    }

    public mutating func refresh(key: String, agent: String, pid: Int32?, pidStart: UInt64?, now: Date) {
        _ = begin(key: key, agent: agent, pid: pid, pidStart: pidStart, now: now)
    }

    public mutating func end(key: String) {
        leases.removeValue(forKey: key)
    }

    public mutating func removeAll() {
        leases.removeAll()
    }

    public struct PurgeOutcome: Equatable, Sendable {
        public var removedKeys: [String] = []
        /// Agents whose lease hit the hard retention limit (worth notifying about).
        public var retentionLimitAgents: [String] = []
    }

    /// Removes leases that are gone:
    /// - hard cap reached (`maxLeaseDuration`)
    /// - known pid is dead (or start time mismatch → pid reuse)
    /// - no usable pid and idle beyond `idleTTL`
    /// - pid is alive but idle beyond a generous allowance (`max(2 * idleTTL, 10 min)`)
    public mutating func purge(
        now: Date,
        idleTTL: TimeInterval,
        maxLeaseDuration: TimeInterval,
        isProcessAlive: (Int32, UInt64?) -> Bool
    ) -> PurgeOutcome {
        var outcome = PurgeOutcome()
        for (key, lease) in leases {
            if now.timeIntervalSince(lease.acquiredAt) >= maxLeaseDuration {
                outcome.removedKeys.append(key)
                outcome.retentionLimitAgents.append(lease.agent)
                continue
            }
            if let pid = lease.pid {
                if !isProcessAlive(pid, lease.pidStart) {
                    outcome.removedKeys.append(key)
                    continue
                }
                let aliveIdleLimit = max(idleTTL * 2, 600)
                if now.timeIntervalSince(lease.lastEventAt) >= aliveIdleLimit {
                    outcome.removedKeys.append(key)
                    continue
                }
            } else {
                if now.timeIntervalSince(lease.lastEventAt) >= idleTTL {
                    outcome.removedKeys.append(key)
                    continue
                }
            }
        }
        for key in outcome.removedKeys {
            leases.removeValue(forKey: key)
        }
        return outcome
    }
}
