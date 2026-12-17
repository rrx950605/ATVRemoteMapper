import AppKit
import CoreGraphics
import Darwin
import Foundation

enum RemoteConsumerCapturePolicy {
    static func shouldCapture(vendorID: Int, productID: Int, usagePage: Int, usage: Int) -> Bool {
        vendorID == 76 && [614, 621, 788, 789].contains(productID) && usagePage == 12 && usage == 1
    }
}

struct RemotePlayKeySuppression {
    private struct Press {
        var down: TimeInterval
        var up: TimeInterval?
    }

    private var presses: [Press] = []
    private let tolerance: TimeInterval = 0.08
    private let maximumHold: TimeInterval = 30

    mutating func record(down: Bool, at timestamp: TimeInterval) {
        presses.removeAll { timestamp - ($0.up ?? $0.down) > maximumHold }
        if down {
            if presses.last?.up == nil, !presses.isEmpty { return }
            presses.append(Press(down: timestamp))
            if presses.count > 8 { presses.removeFirst() }
        } else if let index = presses.indices.last, presses[index].up == nil {
            presses[index].up = timestamp
        }
    }

    func contains(_ timestamp: TimeInterval) -> Bool {
        presses.contains {
            timestamp >= $0.down - tolerance &&
                timestamp <= min($0.up ?? ($0.down + maximumHold), $0.down + maximumHold) + tolerance
        }
    }

    mutating func cancel(at timestamp: TimeInterval) {
        if let index = presses.indices.last, presses[index].up == nil {
            presses[index].up = timestamp
        }
    }
}

final class RemotePlayKeyInterceptor {
    static let syntheticMarker: Int64 = 0x415456504C4159
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var healthTimer: Timer?
    private var suppression = RemotePlayKeySuppression()
    private var pending: [UUID: CGEvent] = [:]

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { reenable(); return true }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << 14,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<RemotePlayKeyInterceptor>.fromOpaque(context)
                    .takeUnretainedValue().handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            print("播放键拦截未启动：请检查 Remote Mapper 的无障碍权限，系统媒体键可能仍会唤起音乐。")
            return false
        }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.reenable() }
        RunLoop.main.add(timer, forMode: .common)
        healthTimer = timer
        print("播放键后备事件拦截已启用。")
        return true
    }

    func recordRemoteValue(down: Bool, machTimestamp: UInt64) {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let seconds = Double(machTimestamp) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        suppression.record(down: down, at: seconds)
    }

    func cancelRemotePress() {
        suppression.cancel(at: ProcessInfo.processInfo.systemUptime)
    }

    func reenable() {
        if let tap, !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    func playSingleClick(nativeKeyCaptured: Bool = false) {
        guard nativeKeyCaptured || tap.map({ CGEvent.tapIsEnabled(tap: $0) }) == true else { return }
        Self.singleClickEvents().forEach { $0.post(tap: .cghidEventTap) }
    }

    static func singleClickEvents() -> [CGEvent] {
        [0xA, 0xB].compactMap { state in
            guard let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8,
                data1: (16 << 16) | (state << 8), data2: -1
            )?.cgEvent else { return nil }
            event.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
            return event
        }
    }

    static func isNativePlayEvent(_ event: CGEvent) -> Bool {
        guard event.type.rawValue == 14,
              event.getIntegerValueField(.eventSourceUserData) != syntheticMarker,
              let value = NSEvent(cgEvent: event), value.subtype.rawValue == 8 else { return false }
        let key = (value.data1 >> 16) & 0xFFFF
        let state = (value.data1 >> 8) & 0xFF
        return key == 16 && (state == 0xA || state == 0xB)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reenable()
            return Unmanaged.passUnretained(event)
        }
        guard Self.isNativePlayEvent(event) else { return Unmanaged.passUnretained(event) }
        let timestamp = Double(event.timestamp) / 1_000_000_000
        if suppression.contains(timestamp) {
            logSuppression(event)
            return nil
        }
        guard let copy = event.copy(), pending.count < 64 else { return Unmanaged.passUnretained(event) }
        let token = UUID()
        pending[token] = copy
        // The event tap and IOHID callbacks can arrive in either order. Only defer
        // unmatched play events; never block the tap while waiting for IOHID.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, let event = self.pending.removeValue(forKey: token) else { return }
            if self.suppression.contains(timestamp) {
                self.logSuppression(event)
            } else {
                self.repost(event)
            }
        }
        return nil
    }

    private func repost(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticMarker)
        event.post(tap: .cghidEventTap)
    }

    private func logSuppression(_ event: CGEvent) {
        guard let value = NSEvent(cgEvent: event), value.data1 & 0xFFFF == 0xA00 else { return }
        DispatchQueue.main.async { print("已拦截遥控器原生播放键，等待单击、双击或长按动作。") }
    }

    func stop() {
        healthTimer?.invalidate()
        healthTimer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        for event in pending.values where !suppression.contains(Double(event.timestamp) / 1_000_000_000) {
            repost(event)
        }
        pending.removeAll()
    }

    deinit { stop() }
}
