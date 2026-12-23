import AgentHookKit
import AppCore
import CoreGraphics
import Foundation
import Testing
@testable import HumanFeature

@MainActor
private final class FakePresenter: HumanHelpPresenting {
    var presented: [HumanHelpRequest] = []
    var resolvers: [@MainActor (HumanHelpState, String?) -> Void] = []
    var dismissCount = 0

    func present(
        _ request: HumanHelpRequest,
        resolve: @escaping @MainActor (HumanHelpState, String?) -> Void
    ) {
        presented.append(request)
        resolvers.append(resolve)
    }

    func dismiss() {
        dismissCount += 1
    }

    func resolveLast(_ state: HumanHelpState, _ note: String? = nil) {
        resolvers.last?(state, note)
    }
}

@MainActor
private final class FakeClock {
    var now = Date(timeIntervalSince1970: 1_700_000_000)
    func advance(_ seconds: TimeInterval) { now.addTimeInterval(seconds) }
}

@MainActor
private func makeRequest(
    message: String = "Click the Start button",
    title: String? = "Click test",
    steps: [String] = [],
    anchor: HumanHelpAnchor? = nil,
    timeout: Double? = nil
) -> HumanHelpRequest {
    HumanHelpRequest(title: title, message: message, steps: steps, anchor: anchor, timeout: timeout, agent: "pi")
}

@MainActor
struct HumanHelpControllerTests {
    @Test func submitNormalizesAndPresents() {
        let presenter = FakePresenter()
        let clock = FakeClock()
        let controller = HumanHelpController(presenter: presenter, now: { clock.now })

        let raw = HumanHelpRequest(
            title: String(repeating: "T", count: 200),
            message: "  Click the button  \n",
            steps: ["  step one  ", "", "   ", "step two"],
            anchor: HumanHelpAnchor(x: 120, y: 80, width: 0, height: 40),
            timeout: 0.5,
            agent: "  pi  "
        )
        let submitted = controller.submit(raw)
        #expect(submitted?.state == .pending)
        #expect(submitted?.id.isEmpty == false)
        #expect(submitted?.request?.message == "Click the button")
        #expect(submitted?.request?.title?.count == 120)
        #expect(submitted?.request?.steps == ["step one", "step two"])
        #expect(submitted?.request?.anchor == HumanHelpAnchor(x: 120, y: 80))
        #expect(submitted?.request?.timeout == HumanHelpDefaults.minTimeout)
        #expect(submitted?.request?.agent == "pi")
        #expect(presenter.presented.count == 1)
        #expect(controller.active?.id == submitted?.id)
        #expect(controller.waitCount == 1)
        #expect(controller.status(id: submitted!.id)?.state == .pending)
    }

    @Test func emptyMessageIsRejected() {
        let presenter = FakePresenter()
        let controller = HumanHelpController(presenter: presenter)
        #expect(controller.submit(HumanHelpRequest(message: "   \n")) == nil)
        #expect(presenter.presented.isEmpty)
        #expect(controller.active == nil)
        #expect(controller.waitCount == 0)
    }

    @Test func completionStoresNoteAndPromotesQueue() {
        let presenter = FakePresenter()
        let clock = FakeClock()
        let controller = HumanHelpController(presenter: presenter, now: { clock.now })

        let first = controller.submit(makeRequest(message: "First"))!
        let second = controller.submit(makeRequest(message: "Second"))!
        #expect(presenter.presented.map(\.message) == ["First"])
        #expect(controller.waitCount == 2)

        presenter.resolveLast(.completed, "  all good  ")
        let resolvedFirst = controller.status(id: first.id)
        #expect(resolvedFirst?.state == .completed)
        #expect(resolvedFirst?.note == "all good")
        #expect(resolvedFirst?.resolvedAt != nil)
        #expect(presenter.dismissCount == 1)
        #expect(controller.active?.id == second.id)
        #expect(presenter.presented.map(\.message) == ["First", "Second"])
        #expect(controller.waitCount == 1)

        presenter.resolveLast(.cancelled)
        #expect(controller.status(id: second.id)?.state == .cancelled)
        #expect(controller.active == nil)
        #expect(controller.waitCount == 0)
        #expect(controller.history.map(\.id) == [second.id, first.id])
    }

    @Test func cancelQueuedRequestKeepsActive() {
        let presenter = FakePresenter()
        let controller = HumanHelpController(presenter: presenter)
        let first = controller.submit(makeRequest(message: "First"))!
        let second = controller.submit(makeRequest(message: "Second"))!
        let cancelled = controller.cancel(id: second.id)
        #expect(cancelled?.state == .cancelled)
        #expect(controller.active?.id == first.id)
        #expect(presenter.dismissCount == 0)
        #expect(controller.waitCount == 1)
        #expect(controller.history.map(\.id) == [second.id])
    }

    @Test func timeoutsResolveActiveAndSkipExpiredQueue() {
        let presenter = FakePresenter()
        let clock = FakeClock()
        let controller = HumanHelpController(presenter: presenter, now: { clock.now })
        let first = controller.submit(makeRequest(message: "First", timeout: 5))!
        let second = controller.submit(makeRequest(message: "Second", timeout: 5))!
        #expect(controller.active?.id == first.id)

        clock.advance(6)
        controller.checkTimeouts()
        #expect(controller.status(id: first.id)?.state == .timedOut)
        // The queued request expired too, so it is resolved without being shown.
        #expect(controller.status(id: second.id)?.state == .timedOut)
        #expect(controller.active == nil)
        #expect(controller.waitCount == 0)
        #expect(controller.history.count == 2)
        #expect(presenter.presented.count == 1)
    }

    @Test func promoteNextSkipsExpiredQueuedRequest() {
        let presenter = FakePresenter()
        let clock = FakeClock()
        let controller = HumanHelpController(presenter: presenter, now: { clock.now })
        let first = controller.submit(makeRequest(message: "First", timeout: 100))!
        let second = controller.submit(makeRequest(message: "Second", timeout: 5))!
        let third = controller.submit(makeRequest(message: "Third", timeout: 100))!
        _ = first
        _ = second

        clock.advance(6)
        // Active request is still valid; finish it. The queued second request
        // expired while waiting and must be skipped in favor of the third.
        presenter.resolveLast(.completed)
        #expect(controller.active?.id == third.id)
        #expect(controller.status(id: second.id)?.state == .timedOut)
        #expect(presenter.presented.map(\.message) == ["First", "Third"])
    }

    @Test func completeAndCancelActiveHelpers() {
        let presenter = FakePresenter()
        let controller = HumanHelpController(presenter: presenter)
        _ = controller.submit(makeRequest(message: "One"))
        let done = controller.completeActive(note: "ok")
        #expect(done?.state == .completed)
        _ = controller.submit(makeRequest(message: "Two"))
        let cancelled = controller.cancelActive()
        #expect(cancelled?.state == .cancelled)
        #expect(controller.active == nil)
        #expect(controller.history.count == 2)
    }
}

@MainActor
struct HumanHelpToolTests {
    @Test func metadata() {
        let controller = HumanHelpController()
        let tool = HumanHelpTool(controller: controller)
        #expect(tool.id == "human")
        #expect(tool.symbol == "hand.point.up.left.fill")
        #expect(tool.status.isActive == false)
        #expect(tool.popoverSize == HumanHelpPopoverView.contentSize)
    }

    @Test func ipcLifecycle() {
        let presenter = FakePresenter()
        let controller = HumanHelpController(presenter: presenter)
        let tool = HumanHelpTool(controller: controller)

        let request = HumanHelpRequest(message: "Tap Continue", steps: ["Open Settings"], anchor: HumanHelpAnchor(x: 50, y: 60))
        let submitted = tool.handleHookRequest(IPCRequest(
            op: "human", tool: "human", action: "request", humanRequest: request
        ))
        #expect(submitted.ok)
        #expect(submitted.humanHelp?.state == .pending)
        #expect(tool.status.isActive == true)
        let id = submitted.humanHelp!.id

        let status = tool.handleHookRequest(IPCRequest(
            op: "human", tool: "human", action: "status", requestID: id
        ))
        #expect(status.ok)
        #expect(status.humanHelp?.state == .pending)

        presenter.resolveLast(.completed, "works")
        let done = tool.handleHookRequest(IPCRequest(
            op: "human", tool: "human", action: "status", requestID: id
        ))
        #expect(done.humanHelp?.state == .completed)
        #expect(done.humanHelp?.note == "works")
        #expect(tool.status.isActive == false)

        let missing = tool.handleHookRequest(IPCRequest(
            op: "human", tool: "human", action: "request", humanRequest: HumanHelpRequest(message: "x")
        ))
        #expect(missing.ok)
        let cancelled = tool.handleHookRequest(IPCRequest(
            op: "human", tool: "human", action: "cancel", requestID: missing.humanHelp!.id
        ))
        #expect(cancelled.humanHelp?.state == .cancelled)

        #expect(!tool.handleHookRequest(IPCRequest(op: "event")).ok)
        #expect(!tool.handleHookRequest(IPCRequest(op: "human", action: "dance")).ok)
        #expect(!tool.handleHookRequest(IPCRequest(op: "human", action: "status", requestID: "nope")).ok)
    }
}

@MainActor
struct HumanHelpLayoutTests {
    private let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func pointAnchorUsesTopLeftOrigin() {
        let rect = HumanHelpLayout.cocoaTargetRect(
            anchor: HumanHelpAnchor(x: 100, y: 200),
            primaryFrame: primary
        )
        #expect(rect?.size == HumanHelpLayout.pointHighlightSize)
        #expect(rect?.midX == 100)
        #expect(rect?.midY == 700)
    }

    @Test func regionAnchorConvertsHeight() {
        let rect = HumanHelpLayout.cocoaTargetRect(
            anchor: HumanHelpAnchor(x: 100, y: 200, width: 300, height: 80),
            primaryFrame: primary
        )
        #expect(rect == CGRect(x: 100, y: 620, width: 300, height: 80))
        #expect(HumanHelpLayout.cocoaTargetRect(anchor: nil, primaryFrame: primary) == nil)
    }

    @Test func cardPrefersBelowThenAboveThenClamps() {
        let card = CGSize(width: 400, height: 200)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)

        // Target in the upper half: card goes below it.
        let upper = CGRect(x: 200, y: 600, width: 100, height: 50)
        let below = HumanHelpLayout.cardOrigin(target: upper, cardSize: card, visibleFrame: visible)
        #expect(below.x == 50)
        #expect(below.y == 600 - HumanHelpLayout.cardGap - 200)

        // Target near the bottom: no room below, place above.
        let lower = CGRect(x: 200, y: 40, width: 100, height: 50)
        let above = HumanHelpLayout.cardOrigin(target: lower, cardSize: card, visibleFrame: visible)
        #expect(above.x == 50)
        #expect(above.y == 90 + HumanHelpLayout.cardGap)

        // Target hugging the right edge: clamp inside the visible frame.
        let right = CGRect(x: 1380, y: 400, width: 50, height: 50)
        let clamped = HumanHelpLayout.cardOrigin(target: right, cardSize: card, visibleFrame: visible)
        #expect(clamped.x == 1440 - HumanHelpLayout.screenMargin - 400)

        // No target: centered.
        let centered = HumanHelpLayout.cardOrigin(target: nil, cardSize: card, visibleFrame: visible)
        #expect(centered.x == 520)
        #expect(centered.y == 350)
    }
}
