import AppCore
import Foundation
import Observation

/// Presentation sink for human-help requests. The real app uses
/// `HumanHelpWindowController`; tests inject a fake.
@MainActor
public protocol HumanHelpPresenting: AnyObject {
    /// Shows the guidance for a request. Call `resolve` once with the human's
    /// answer (note is optional).
    func present(_ request: HumanHelpRequest, resolve: @escaping @MainActor (HumanHelpState, String?) -> Void)
    func dismiss()
}

/// Owns the queue of human-help requests, their timeouts, and their results.
@MainActor
@Observable
public final class HumanHelpController {
    @ObservationIgnored private let presenter: (any HumanHelpPresenting)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var records: [String: HumanHelpStatus] = [:]
    @ObservationIgnored private var deadlines: [String: Date] = [:]
    @ObservationIgnored private var queue: [String] = []

    /// Request currently shown to the human (if any).
    public private(set) var active: HumanHelpStatus?
    /// Most recently resolved requests, newest first.
    public private(set) var history: [HumanHelpStatus] = []
    /// Active + queued requests.
    public private(set) var waitCount: Int = 0

    public var maxHistory: Int = 20

    public init(
        presenter: (any HumanHelpPresenting)? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.presenter = presenter
        self.now = now
    }

    // MARK: Lifecycle

    /// Starts the timeout ticker (0.5 s). Safe to call multiple times.
    public func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkTimeouts()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        presenter?.dismiss()
    }

    // MARK: Requests

    /// Enqueues a request and returns its initial `pending` status (nil when
    /// the instruction text is empty after normalization).
    @discardableResult
    public func submit(_ rawRequest: HumanHelpRequest) -> HumanHelpStatus? {
        guard let request = rawRequest.normalized() else { return nil }
        let id = UUID().uuidString.lowercased()
        let timestamp = now()
        let status = HumanHelpStatus(
            id: id,
            state: .pending,
            request: request,
            createdAt: timestamp.timeIntervalSince1970
        )
        records[id] = status
        deadlines[id] = timestamp.addingTimeInterval(request.effectiveTimeout)
        if active == nil {
            activate(id)
        } else {
            queue.append(id)
        }
        updateWaitCount()
        return status
    }

    public func status(id: String) -> HumanHelpStatus? {
        records[id]
    }

    /// Cancels a pending request (queued or active).
    @discardableResult
    public func cancel(id: String) -> HumanHelpStatus? {
        resolve(id: id, state: .cancelled, note: nil)
    }

    /// Resolves the active request from the UI.
    @discardableResult
    public func completeActive(note: String? = nil) -> HumanHelpStatus? {
        guard let active else { return nil }
        return resolve(id: active.id, state: .completed, note: note)
    }

    @discardableResult
    public func cancelActive() -> HumanHelpStatus? {
        guard let active else { return nil }
        return resolve(id: active.id, state: .cancelled, note: nil)
    }

    @discardableResult
    public func resolve(id: String, state: HumanHelpState, note: String? = nil) -> HumanHelpStatus? {
        guard var status = records[id] else { return nil }
        guard status.state == .pending else { return status }

        status.state = state == .pending ? .completed : state
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedNote, !trimmedNote.isEmpty {
            status.note = String(trimmedNote.prefix(HumanHelpDefaults.maxNoteLength))
        }
        status.resolvedAt = now().timeIntervalSince1970
        records[id] = status
        deadlines[id] = nil
        queue.removeAll { $0 == id }

        if active?.id == id {
            presenter?.dismiss()
            active = nil
            appendHistory(status)
            promoteNext()
        } else {
            appendHistory(status)
        }
        updateWaitCount()
        return status
    }

    public func clearHistory() {
        history = []
    }

    // MARK: Timeouts

    /// Resolves any pending requests past their deadline and promotes the next
    /// queued request. Driven by the timer in the app; tests call it directly.
    public func checkTimeouts() {
        let current = now()
        let expired = records.values
            .filter { $0.state == .pending && (deadlines[$0.id] ?? .distantFuture) <= current }
            .sorted { $0.createdAt < $1.createdAt }
        for status in expired {
            _ = resolve(id: status.id, state: .timedOut, note: nil)
        }
        if active == nil {
            promoteNext()
        }
    }

    // MARK: Private

    private func activate(_ id: String) {
        guard let status = records[id], status.state == .pending else { return }
        active = status
        let request = status.request ?? HumanHelpRequest(message: "")
        presenter?.present(request) { [weak self] state, note in
            self?.resolve(id: id, state: state, note: note)
        }
    }

    private func promoteNext() {
        let current = now()
        while active == nil, !queue.isEmpty {
            let id = queue.removeFirst()
            guard var status = records[id], status.state == .pending else { continue }
            if let deadline = deadlines[id], deadline <= current {
                status.state = .timedOut
                status.resolvedAt = current.timeIntervalSince1970
                records[id] = status
                deadlines[id] = nil
                appendHistory(status)
                continue
            }
            activate(id)
            break
        }
        updateWaitCount()
    }

    private func appendHistory(_ status: HumanHelpStatus) {
        history.insert(status, at: 0)
        if history.count > maxHistory {
            history.removeLast(history.count - maxHistory)
        }
    }

    private func updateWaitCount() {
        waitCount = (active != nil ? 1 : 0) + queue.count
    }
}
