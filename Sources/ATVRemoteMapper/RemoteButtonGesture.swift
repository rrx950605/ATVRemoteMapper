import Foundation

struct RemoteButtonGesture {
    enum Input { case down, up, timer, cancel }
    enum Output: Equatable { case singleClick, doubleClick, longPress, longRelease }

    let allowsDoubleClick: Bool
    let doubleClickInterval: TimeInterval = 0.30
    let longPressInterval: TimeInterval = 0.55
    private var pressedAt: TimeInterval?
    private var pendingClickAt: TimeInterval?
    private var secondClick = false
    private var longFired = false

    init(allowsDoubleClick: Bool) {
        self.allowsDoubleClick = allowsDoubleClick
    }

    var isIdle: Bool { pressedAt == nil && pendingClickAt == nil }

    var nextDeadline: TimeInterval? {
        if let pressedAt, !longFired { return pressedAt + longPressInterval }
        return pendingClickAt.map { $0 + doubleClickInterval }
    }

    mutating func handle(_ input: Input, at now: TimeInterval) -> [Output] {
        if case .cancel = input {
            let output: [Output] = longFired ? [.longRelease] : []
            pressedAt = nil
            pendingClickAt = nil
            secondClick = false
            longFired = false
            return output
        }

        var output = advance(to: now)
        switch input {
        case .down:
            guard pressedAt == nil else { return output }
            // Reserve the first click while the second press is down. A hold wins
            // over the pending click, so it never emits a click before its action.
            secondClick = pendingClickAt != nil
            pendingClickAt = nil
            pressedAt = now
            longFired = false
        case .up:
            guard pressedAt != nil else { return output }
            pressedAt = nil
            if longFired {
                output.append(.longRelease)
            } else if secondClick {
                output.append(.doubleClick)
            } else if allowsDoubleClick {
                pendingClickAt = now
            } else {
                output.append(.singleClick)
            }
            secondClick = false
            longFired = false
        case .timer, .cancel:
            break
        }
        return output
    }

    private mutating func advance(to now: TimeInterval) -> [Output] {
        if let pressedAt, !longFired, now >= pressedAt + longPressInterval {
            longFired = true
            secondClick = false
            return [.longPress]
        }
        if let pendingClickAt, now >= pendingClickAt + doubleClickInterval {
            self.pendingClickAt = nil
            return [.singleClick]
        }
        return []
    }
}
