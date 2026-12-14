import Foundation
import BreezeCore

// MARK: - Verification Coordinator

/// Coordinates Kugou risk-control / Tencent captcha verification challenges between
/// protocol APIs (SMS login, daily VIP claim) and the SwiftUI `WKWebView` dialog.
/// Suspends the calling async task until the UI submits a `VerificationAnswer` or cancels.
public actor VerificationCoordinator {
    public enum VerificationError: Error, LocalizedError, Equatable, Sendable {
        case cancelled
        case timedOut
        case replacedByNewerRequest

        public var errorDescription: String? {
            switch self {
            case .cancelled: return "已取消安全验证"
            case .timedOut: return "安全验证超时，请重试"
            case .replacedByNewerRequest: return "安全验证请求已被新请求替换"
            }
        }
    }

    private struct PendingChallenge {
        let request: VerificationRequest
        let continuation: CheckedContinuation<VerificationAnswer, Error>
    }

    private var pending: PendingChallenge?
    private var observers: [UUID: AsyncStream<VerificationRequest?>.Continuation] = [:]

    public init() {}

    /// Current active verification request, if any.
    public var currentRequest: VerificationRequest? {
        pending?.request
    }

    /// Observes changes to the active verification request (emits current value immediately upon subscription).
    public func observeRequests() -> AsyncStream<VerificationRequest?> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.yield(self.pending?.request)
            self.observers[id] = continuation
            continuation.onTermination = { _ in
                Task { await self.removeObserver(id: id) }
            }
        }
    }

    /// Suspends the caller until the UI resolves the challenge via `submit(requestId:answer:)`
    /// or cancels it via `cancel(requestId:)`.
    public func requestVerification(
        type: Int = 23,
        txAppId: String,
        message: String = "请完成安全验证",
        timeoutSeconds: TimeInterval = 180
    ) async throws -> VerificationAnswer {
        try Task.checkCancellation()
        let request = VerificationRequest(
            id: UUID().uuidString,
            type: type,
            txAppId: txAppId,
            message: message
        )

        if let existing = pending {
            pending = nil
            existing.continuation.resume(throwing: VerificationError.replacedByNewerRequest)
        }

        let timeoutTask = Task { [weak self] in
            let nanos = UInt64(max(5, timeoutSeconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            await self?.timeoutIfStillPending(requestId: request.id)
        }
        defer { timeoutTask.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<VerificationAnswer, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                self.pending = PendingChallenge(request: request, continuation: cont)
                self.broadcast(request)
            }
        } onCancel: {
            Task { await self.cancel(requestId: request.id) }
        }
    }

    /// Called by the `WKWebView` bridge (`VerificationBridge`) once `{code, sid, edt}` is received.
    public func submit(requestId: String? = nil, answer: VerificationAnswer) {
        guard let active = pending else { return }
        if let requestId, !requestId.isEmpty, active.request.id != requestId {
            return
        }
        pending = nil
        broadcast(nil)
        active.continuation.resume(returning: answer)
    }

    /// Cancels the active verification challenge (e.g. user dismissed the sheet).
    public func cancel(requestId: String? = nil) {
        guard let active = pending else { return }
        if let requestId, !requestId.isEmpty, active.request.id != requestId {
            return
        }
        pending = nil
        broadcast(nil)
        active.continuation.resume(throwing: VerificationError.cancelled)
    }

    private func timeoutIfStillPending(requestId: String) {
        guard let active = pending, active.request.id == requestId else { return }
        pending = nil
        broadcast(nil)
        active.continuation.resume(throwing: VerificationError.timedOut)
    }

    private func removeObserver(id: UUID) {
        observers.removeValue(forKey: id)
    }

    private func broadcast(_ request: VerificationRequest?) {
        for (_, cont) in observers {
            cont.yield(request)
        }
    }
}
