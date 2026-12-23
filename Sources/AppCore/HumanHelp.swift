import Foundation

/// Where the agent wants the human to look/click.
///
/// Coordinates are in **screen points** with a top-left origin on the primary
/// display (the same coordinate space most screenshot/computer-use tools use).
/// `width`/`height` describe an optional rectangular region; when omitted the
/// anchor marks a single point (highlighted with a small ring).
public struct HumanHelpAnchor: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double?
    public var height: Double?

    public init(x: Double, y: Double, width: Double? = nil, height: Double? = nil) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// A request from an AI agent asking the human to do or verify something.
public struct HumanHelpRequest: Codable, Equatable, Sendable {
    public var title: String?
    public var message: String
    public var steps: [String]
    /// Optional on-screen anchor (top-left points on the primary display).
    public var anchor: HumanHelpAnchor?
    /// Seconds to wait for the human; `nil` uses `HumanHelpDefaults.timeout`.
    public var timeout: Double?
    /// Name of the requesting agent (e.g. `pi`, `codex`, `claude-code`).
    public var agent: String?

    public init(
        title: String? = nil,
        message: String,
        steps: [String] = [],
        anchor: HumanHelpAnchor? = nil,
        timeout: Double? = nil,
        agent: String? = nil
    ) {
        self.title = title
        self.message = message
        self.steps = steps
        self.anchor = anchor
        self.timeout = timeout
        self.agent = agent
    }

    /// Trims/caps all user-provided fields. Returns `nil` when there is no
    /// usable instruction text.
    public func normalized() -> HumanHelpRequest? {
        let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMessage.isEmpty else { return nil }
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedTitle = trimmedTitle?.isEmpty == true ? nil : trimmedTitle.map { String($0.prefix(120)) }
        let cleanedSteps = steps
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(20)
            .map { String($0.prefix(300)) }
        let trimmedAgent = agent?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedAgent = trimmedAgent?.isEmpty == true ? nil : trimmedAgent.map { String($0.prefix(64)) }
        let cleanedAnchor: HumanHelpAnchor?
        if let anchor, anchor.x.isFinite, anchor.y.isFinite {
            let width = anchor.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let height = anchor.height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            if let width, let height {
                cleanedAnchor = HumanHelpAnchor(x: anchor.x, y: anchor.y, width: width, height: height)
            } else {
                cleanedAnchor = HumanHelpAnchor(x: anchor.x, y: anchor.y)
            }
        } else {
            cleanedAnchor = nil
        }
        let timeout = min(
            HumanHelpDefaults.maxTimeout,
            max(HumanHelpDefaults.minTimeout, self.timeout ?? HumanHelpDefaults.timeout)
        )
        return HumanHelpRequest(
            title: cleanedTitle,
            message: String(trimmedMessage.prefix(HumanHelpDefaults.maxMessageLength)),
            steps: Array(cleanedSteps),
            anchor: cleanedAnchor,
            timeout: timeout,
            agent: cleanedAgent
        )
    }

    /// Timeout in seconds after normalization.
    public var effectiveTimeout: Double {
        min(HumanHelpDefaults.maxTimeout, max(HumanHelpDefaults.minTimeout, timeout ?? HumanHelpDefaults.timeout))
    }
}

public enum HumanHelpDefaults {
    public static let timeout: Double = 15 * 60
    public static let minTimeout: Double = 3
    public static let maxTimeout: Double = 2 * 3600
    public static let maxMessageLength = 4000
    public static let maxNoteLength = 1000
}

public enum HumanHelpState: String, Codable, Equatable, Sendable {
    case pending
    case completed
    case cancelled
    case timedOut
}

/// Current state of a human-help request, returned over IPC and shown in the UI.
public struct HumanHelpStatus: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var state: HumanHelpState
    public var note: String?
    public var request: HumanHelpRequest?
    public var createdAt: Double
    public var resolvedAt: Double?

    public init(
        id: String,
        state: HumanHelpState,
        note: String? = nil,
        request: HumanHelpRequest? = nil,
        createdAt: Double = Date().timeIntervalSince1970,
        resolvedAt: Double? = nil
    ) {
        self.id = id
        self.state = state
        self.note = note
        self.request = request
        self.createdAt = createdAt
        self.resolvedAt = resolvedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, state, note, request, createdAt, resolvedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        state = try container.decode(HumanHelpState.self, forKey: .state)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        request = try container.decodeIfPresent(HumanHelpRequest.self, forKey: .request)
        createdAt = try container.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
        resolvedAt = try container.decodeIfPresent(Double.self, forKey: .resolvedAt)
    }
}
