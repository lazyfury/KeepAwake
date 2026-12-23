import AppCore
import Foundation
import IOKit.pwr_mgt

/// IOKit power assertion driver — the same mechanism `caffeinate` uses.
@MainActor
public final class IOPMAssertionDriver: AssertionDriving {
    private var activityAssertionID: IOPMAssertionID?

    public init() {}

    public func acquire(mode: AwakeMode, reason: String) throws -> AssertionToken {
        var id: IOPMAssertionID = 0
        let type: String
        switch mode {
        case .screenOn:
            type = kIOPMAssertPreventUserIdleDisplaySleep
        case .systemOnly:
            type = kIOPMAssertPreventUserIdleSystemSleep
        }
        let result = IOPMAssertionCreateWithName(
            type as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        guard result == kIOReturnSuccess else {
            throw PowerAssertionError.createFailed(code: result)
        }
        return AssertionToken(id: id)
    }

    public func release(_ token: AssertionToken) {
        IOPMAssertionRelease(token.id)
    }

    /// Wakes the display if it is currently off (no-op when already on).
    public func declareUserActivity() {
        var id: IOPMAssertionID = activityAssertionID ?? 0
        let result = IOPMAssertionDeclareUserActivity(
            "Agent Helper: session start" as CFString,
            kIOPMUserActiveLocal,
            &id
        )
        if result == kIOReturnSuccess {
            activityAssertionID = id
        }
    }

    public func releaseUserActivity() {
        if let id = activityAssertionID {
            IOPMAssertionRelease(id)
            activityAssertionID = nil
        }
    }

    public func releaseActivityAssertion() {
        releaseUserActivity()
    }
}
