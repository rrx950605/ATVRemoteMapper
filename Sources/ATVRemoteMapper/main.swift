import ApplicationServices
import AppKit
import CoreFoundation
import Darwin
import Foundation
import GameController
import IOKit
import IOKit.hid
import IOKit.pwr_mgt

typealias MTDeviceRef = OpaquePointer

private var serviceLockFileDescriptor: Int32 = -1

func acquireServiceLock() -> Bool {
    let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("org.ish-lab.ATVRemoteMapper.service.lock")
    let descriptor = open(path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { return false }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
        close(descriptor)
        return false
    }
    serviceLockFileDescriptor = descriptor
    return true
}
typealias MTContactFrameCallback = @convention(c) (MTDeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

@_silgen_name("MTDeviceCreateList")
func MTDeviceCreateList() -> Unmanaged<CFArray>?
@_silgen_name("MTDeviceGetService")
func MTDeviceGetService(_ device: MTDeviceRef?) -> io_service_t
@_silgen_name("MTRegisterContactFrameCallback")
func MTRegisterContactFrameCallback(_ device: MTDeviceRef?, _ callback: MTContactFrameCallback?)
@_silgen_name("MTDeviceStart")
func MTDeviceStart(_ device: MTDeviceRef?, _ mode: Int32) -> Int32
@_silgen_name("MTDeviceStop")
func MTDeviceStop(_ device: MTDeviceRef?)
@_silgen_name("MTContact_isActive")
func MTContact_isActive(_ contact: UnsafeMutableRawPointer?) -> Bool

private weak var currentRemoteMapperForMT: RemoteMapper?

func revealMouseCursor() {
    CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
    CGDisplayShowCursor(CGMainDisplayID())
}

struct AppConfig: Codable {
    var deviceNameContains: [String]
    var mappings: [String: Action]
    var mouseStep: Int
    var wheelStep: Int
    var touchMouse: TouchMouseConfig?
    var gameController: GameControllerConfig? = nil
    var volumeControl: String? = nil
    var quickPasswordDestination: QuickPasswordDestination? = nil
    var tvNetwork: TVNetworkConfiguration? = nil

    var effectiveVolumeControl: VolumeControlMode {
        VolumeControlMode(rawValue: volumeControl ?? "system") ?? .system
    }

    static let fallback = AppConfig(
        deviceNameContains: ["Siri Remote", "Apple TV", "Remote"],
        mappings: [:],
        mouseStep: 60,
        wheelStep: 4,
        touchMouse: TouchMouseConfig()
    )

    var effectiveTouchMouse: TouchMouseConfig {
        touchMouse ?? TouchMouseConfig()
    }

    var effectiveGameController: GameControllerConfig {
        gameController ?? GameControllerConfig()
    }
}

struct GameControllerConfig: Codable {
    var enabled: Bool = true
    var mouseStick: String = "both"
    var mouseSpeed: Double = 18
    var deadZone: Double = 0.16
    var invertY: Bool = false
    var rightStickScrollSpeed: Double? = nil
    var precisionMouseSpeed: Double? = nil

    var effectiveRightStickScrollSpeed: Double {
        rightStickScrollSpeed ?? 24
    }

    var effectivePrecisionMouseSpeed: Double {
        precisionMouseSpeed ?? 3
    }
}

struct TouchMouseConfig: Codable {
    var enabled: Bool = true
    var fullSwipePixels: Double = 900
    var minDelta: Int = 1
    var idleResetSeconds: Double = 0.25
    var invertX: Bool = false
    var invertY: Bool = false
}

struct Action: Codable, Equatable {
    var type: String
    var key: String? = nil
    var modifiers: [String]? = nil
    var button: String? = nil
    var dx: Int? = nil
    var dy: Int? = nil
    var wheel: Int? = nil
    var media: String? = nil
}

enum TouchAxis {
    case x
    case y
}

struct TouchAxisState {
    var axis: TouchAxis
    var lastValue: Int
    var logicalMin: Int
    var logicalMax: Int
}

final class RemoteMapper {
    private let manager: IOHIDManager
    private let config: AppConfig
    private let learnMode: Bool
    private let wizardOutputPath: String?
    private let acceptAllDevices: Bool
    private let playKeyInterceptor = RemotePlayKeyInterceptor()
    private var devices: Set<IOHIDDevice> = []
    private var capturedButtonDevices: Set<IOHIDDevice> = []
    private var rawReportBuffers: [IOHIDDevice: UnsafeMutablePointer<UInt8>] = [:]
    private var lastValues: [String: Int] = [:]
    private var wizardIndex = 0
    private var wizardMappings: [String: Action] = [:]
    private var hidPressed: [String: String] = [:]
    private var hidGestures: [String: (eventKey: String, state: RemoteButtonGesture)] = [:]
    private var hidGestureTimers: [String: DispatchWorkItem] = [:]
    private var hidGestureTokens: [String: UUID] = [:]
    private var comboSuppressed: Set<String> = []
    private var voiceInputHoldActive = false
    private var chatGPTMicHoldActive = false
    private var touchAxes: [String: TouchAxisState] = [:]
    private var lastTouchTime = Date.distantPast
    private var mtDevices: [MTDeviceRef] = []
    private var mtDeviceList: NSArray?
    private var mtLastPoint: CGPoint?
    private var mtLastTouchTime = Date.distantPast
    private var mtTouchStartPoint: CGPoint?
    private var mtTouchStartTime = Date.distantPast
    private var mtTouchMaxDistance: CGFloat = 0
    private var mtGestureIsDragging = false
    private var mtCircularScore = 0
    private var mtCircularRecognitionAngle: CGFloat = 0
    private var mtCircularRecognitionDistance: CGFloat = 0
    private var mtCircularScrollAngle: CGFloat = 0
    private var mtCircularScrollDistance: CGFloat = 0
    private var mtCircularActive = false
    private var pendingTouchTap: DispatchWorkItem?
    private var lastOKButtonActivityAt = Date.distantPast
    private var mtReconnectGeneration = 0
    private var mtLastFrameReceivedAt = Date.distantPast
    private var mtHealthCheckWorkItem: DispatchWorkItem?
    private var mtLastAutomaticRepairAt = Date.distantPast
    private var touchMouseEnabled: Bool
    private var volumePresses: [String: UUID] = [:]

    private let wizardSteps: [(label: String, action: Action)] = [
        ("Up", Action(type: "key", key: "up", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Down", Action(type: "key", key: "down", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Left", Action(type: "key", key: "left", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Right", Action(type: "key", key: "right", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Select", Action(type: "key", key: "space", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Back", Action(type: "mouseBack", key: nil, modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Up long", Action(type: "key", key: "b", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Down long", Action(type: "key", key: "h", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Play/Pause", Action(type: "key", key: "space", modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Volume +", Action(type: "media", key: nil, modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: "volumeUp")),
        ("Volume -", Action(type: "media", key: nil, modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: "volumeDown")),
        ("Mute", Action(type: "media", key: nil, modifiers: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: "mute"))
    ]

    init(config: AppConfig, learnMode: Bool, wizardOutputPath: String?, acceptAllDevices: Bool) {
        self.config = config
        self.learnMode = learnMode
        self.wizardOutputPath = wizardOutputPath
        self.acceptAllDevices = acceptAllDevices
        self.touchMouseEnabled = config.effectiveTouchMouse.enabled
        self.manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    func run() {
        configureDeviceMatching()

        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<RemoteMapper>.fromOpaque(context).takeUnretainedValue().deviceMatched(device)
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<RemoteMapper>.fromOpaque(context).takeUnretainedValue().deviceRemoved(device)
        }, context)

        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            Unmanaged<RemoteMapper>.fromOpaque(context).takeUnretainedValue().input(value)
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            fputs("Failed to open IOHIDManager: \(result)\n", stderr)
            exit(1)
        }

        if !learnMode && wizardOutputPath == nil { playKeyInterceptor.start() }
        registerSleepWakeNotifications()
        startMultitouchRemote()
        if config.effectiveVolumeControl.usesCEC(hdmiAudio: TVVolumeController.hdmiAudioIsDefault()) {
            TVVolumeController.shared.report()
        }

        print("ATVRemoteMapper running. Press Ctrl-C to stop.")
        if learnMode {
            print("Learn mode: press remote buttons, then copy the printed event keys into config.json.")
        }
        if wizardOutputPath != nil {
            print("Wizard mode: press each remote button once when prompted.")
            promptWizardStep()
        }
        CFRunLoopRun()
    }

    private func registerSleepWakeNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.playKeyInterceptor.cancelRemotePress()
            self?.volumePresses.removeAll()
            if let self {
                for key in Array(self.hidGestures.keys) where self.doubleClickVolumeMedia(key) != nil {
                    self.cancelHIDGesture(key)
                }
            }
            self?.stopMultitouchRemote(reason: "sleep")
        }
        center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.playKeyInterceptor.reenable()
            self?.recoverAfterWake()
        }
        center.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.playKeyInterceptor.reenable()
            self?.reconnectMultitouchRemote(reason: "session active")
        }
        center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reconnectMultitouchRemote(reason: "display wake")
        }
    }

    private func configureDeviceMatching() {
        if acceptAllDevices {
            IOHIDManagerSetDeviceMatching(manager, nil)
            return
        }

        let productIDs = [789, 788, 621, 614]
        let matches = productIDs.map { productID in
            [
                kIOHIDVendorIDKey as String: 76,
                kIOHIDProductIDKey as String: productID
            ] as CFDictionary
        } as CFArray
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches)
    }

    private func deviceMatched(_ device: IOHIDDevice) {
        let name = productName(device)
        guard acceptAllDevices || isKnownAppleRemoteDevice(device) || isConfiguredRemoteDevice(name) else {
            if learnMode {
                print("Ignoring HID device: \(name)")
            }
            return
        }

        guard captureConsumerButtons(device) else { return }
        devices.insert(device)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        registerRawReportCallback(for: device)
        print("Listening to HID device: \(name)")
        fflush(stdout)
        if touchMouseEnabled, mtDevices.isEmpty {
            scheduleMultitouchReconnect(reason: "remote connected")
        }
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        volumePresses.removeAll()
        let name = productName(device)
        if capturedButtonDevices.remove(device) != nil {
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        devices.remove(device)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        if let buffer = rawReportBuffers.removeValue(forKey: device) {
            buffer.deallocate()
        }
        print("Device removed: \(name)")
        if isKnownAppleRemoteDevice(device) || isConfiguredRemoteDevice(name) {
            playKeyInterceptor.cancelRemotePress()
            for key in Array(hidGestures.keys) { cancelHIDGesture(key) }
            hidPressed.removeAll()
            comboSuppressed.removeAll()
            lastValues.removeAll()
            reconnectMultitouchRemote(reason: "remote disconnected")
        }
    }

    private func captureConsumerButtons(_ device: IOHIDDevice) -> Bool {
        guard !learnMode, wizardOutputPath == nil,
              RemoteConsumerCapturePolicy.shouldCapture(
                vendorID: hidIntProperty(device, kIOHIDVendorIDKey as String),
                productID: hidIntProperty(device, kIOHIDProductIDKey as String),
                usagePage: hidIntProperty(device, kIOHIDPrimaryUsagePageKey as String),
                usage: hidIntProperty(device, kIOHIDPrimaryUsageKey as String)
              ) else { return true }
        // IOHIDManager already opened this device in shared mode. A second open
        // would report success without upgrading it to an exclusive connection.
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        if result == kIOReturnSuccess {
            capturedButtonDevices.insert(device)
            print("遥控器按键接口已独占接管：原生媒体动作已隔离，触摸和麦克风接口保持共享。")
            return true
        }
        let fallback = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        print("遥控器按键独占接管失败：\(result)，已尝试共享监听（\(fallback)）；系统仍可能处理播放键。")
        return fallback == kIOReturnSuccess
    }

    private func registerRawReportCallback(for device: IOHIDDevice) {
        guard rawReportBuffers[device] == nil else { return }
        let reportSize = 256
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: reportSize)
        buffer.initialize(repeating: 0, count: reportSize)
        rawReportBuffers[device] = buffer

        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceRegisterInputReportCallback(device, buffer, reportSize, { context, result, sender, type, reportID, report, reportLength in
            guard let context else { return }
            Unmanaged<RemoteMapper>.fromOpaque(context).takeUnretainedValue().rawInputReport(
                result: result,
                sender: sender,
                type: type,
                reportID: reportID,
                report: report,
                length: reportLength
            )
        }, context)
    }

    private func rawInputReport(
        result: IOReturn,
        sender: UnsafeMutableRawPointer?,
        type: IOHIDReportType,
        reportID: UInt32,
        report: UnsafeMutablePointer<UInt8>,
        length: CFIndex
    ) {
        guard learnMode else { return }
        guard result == kIOReturnSuccess else { return }
        guard length > 0 else { return }
        let bytes = UnsafeBufferPointer(start: report, count: length)
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        print("rawReport type=\(type.rawValue) id=\(reportID) length=\(length) data=\(hex)")
    }

    private func input(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        guard devices.contains(device) else { return }

        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let cookie = Int(IOHIDElementGetCookie(element))
        let intValue = IOHIDValueGetIntegerValue(value)
        if usagePage == 12, usage == 205, isKnownAppleRemoteDevice(device) {
            playKeyInterceptor.recordRemoteValue(down: intValue != 0, machTimestamp: IOHIDValueGetTimeStamp(value))
        }
        let key = "\(usagePage):\(usage):\(cookie)=\(intValue)"

        let baseKey = "\(usagePage):\(usage):\(cookie)"
        guard lastValues[baseKey] != intValue else { return }
        lastValues[baseKey] = intValue

        if !learnMode, usagePage == 12, usage == 205, isKnownAppleRemoteDevice(device) {
            print("遥控器播放键：\(intValue == 0 ? "松开" : "按下")，\(capturedButtonDevices.contains(device) ? "独占接管" : "共享监听")。")
        }

        if learnMode {
            let name = productName(device)
            print("event=\(key) value=\(intValue) usagePage=\(usagePage) usage=\(usage) device=\"\(name)\"")
        }

        if handleTouchAxis(element: element, usagePage: usagePage, usage: usage, baseKey: baseKey, value: intValue) {
            return
        }

        if wizardOutputPath != nil {
            handleHIDEvent(baseKey: baseKey, eventKey: key, value: intValue)
            return
        }

        handleHIDEvent(baseKey: baseKey, eventKey: key, value: intValue)
    }

    private func handleHIDEvent(baseKey: String, eventKey: String, value: Int) {
        if wizardOutputPath == nil && handleTVVolume(baseKey: baseKey, value: value) { return }
        if canonicalBaseEventKey(baseKey) == "12:128" {
            lastOKButtonActivityAt = Date()
            pendingTouchTap?.cancel()
            pendingTouchTap = nil
        }
        if handleOKDirectionalCombo(baseKey: baseKey, eventKey: eventKey, value: value) {
            return
        }

        if value != 0 {
            guard hidPressed[baseKey] == nil else { return }
            hidPressed[baseKey] = eventKey
            updateHIDGesture(baseKey: baseKey, eventKey: eventKey, input: .down)
            return
        }

        guard let pressedEvent = hidPressed.removeValue(forKey: baseKey) else { return }
        if comboSuppressed.remove(baseKey) != nil {
            cancelHIDGesture(baseKey)
            return
        }
        updateHIDGesture(baseKey: baseKey, eventKey: pressedEvent, input: .up)
    }

    private func updateHIDGesture(baseKey: String, eventKey: String, input: RemoteButtonGesture.Input) {
        let doubleAction = action(for: "\(eventKey).double")
        var gesture = hidGestures[baseKey] ?? (eventKey, RemoteButtonGesture(
            allowsDoubleClick: wizardOutputPath == nil && doubleAction != nil && doubleAction?.type != "none"
        ))
        let now = ProcessInfo.processInfo.systemUptime
        let output = gesture.state.handle(input, at: now)
        hidGestureTimers.removeValue(forKey: baseKey)?.cancel()
        hidGestureTokens.removeValue(forKey: baseKey)
        if gesture.state.isIdle {
            hidGestures.removeValue(forKey: baseKey)
        } else {
            hidGestures[baseKey] = gesture
        }
        for event in output {
            if wizardOutputPath == nil, let media = doubleClickVolumeMedia(baseKey) {
                handleVolumeGesture(event, baseKey: baseKey, eventKey: gesture.eventKey, media: media)
                continue
            }
            switch event {
            case .singleClick:
                if !learnMode, wizardOutputPath == nil, canonicalBaseEventKey(baseKey) == "12:205",
                   action(for: gesture.eventKey)?.type == "none" {
                    playKeyInterceptor.playSingleClick(nativeKeyCaptured: !capturedButtonDevices.isEmpty)
                } else {
                    emitHID(gesture.eventKey)
                }
            case .doubleClick: emitHID("\(gesture.eventKey).double")
            case .longPress: emitHID("\(gesture.eventKey).long")
            case .longRelease: releaseHID("\(gesture.eventKey).long")
            }
        }
        guard let deadline = gesture.state.nextDeadline else { return }
        let token = UUID()
        hidGestureTokens[baseKey] = token
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hidGestureTokens[baseKey] == token,
                  let current = self.hidGestures[baseKey] else { return }
            self.updateHIDGesture(baseKey: baseKey, eventKey: current.eventKey, input: .timer)
        }
        hidGestureTimers[baseKey] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - ProcessInfo.processInfo.systemUptime), execute: work)
    }

    private func cancelHIDGesture(_ baseKey: String) {
        guard let gesture = hidGestures[baseKey] else { return }
        updateHIDGesture(baseKey: baseKey, eventKey: gesture.eventKey, input: .cancel)
    }

    private func handleTVVolume(baseKey: String, value: Int) -> Bool {
        if doubleClickVolumeMedia(baseKey) != nil { return false }
        guard let key = canonicalBaseEventKey(baseKey),
              let media = ["12:233": "volumeUp", "12:234": "volumeDown", "12:226": "mute"][key] else { return false }
        if value == 0 { return volumePresses.removeValue(forKey: key) != nil }
        guard !capturedButtonDevices.isEmpty ||
                config.effectiveVolumeControl.usesCEC(hdmiAudio: TVVolumeController.hdmiAudioIsDefault()) else { return false }
        guard volumePresses[key] == nil else { return true }
        let token = UUID()
        volumePresses[key] = token
        if volumePresses.count == 1 { postMedia(media) }
        if media != "mute" { repeatTVVolume(key: key, media: media, token: token, started: Date(), delay: 0.55) }
        return true
    }

    private func repeatTVVolume(key: String, media: String, token: UUID, started: Date, delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.volumePresses[key] == token else { return }
            // Bound a hold in case Bluetooth loses the release report.
            guard Date().timeIntervalSince(started) < 8,
                  !self.capturedButtonDevices.isEmpty ||
                    self.config.effectiveVolumeControl.usesCEC(hdmiAudio: TVVolumeController.hdmiAudioIsDefault()) else { return }
            if self.volumePresses.count == 1 { self.postMedia(media) }
            self.repeatTVVolume(key: key, media: media, token: token, started: started, delay: 0.35)
        }
    }

    private func doubleClickVolumeMedia(_ baseKey: String) -> String? {
        guard let key = canonicalBaseEventKey(baseKey),
              let media = ["12:233": "volumeUp", "12:234": "volumeDown"][key],
              let double = action(for: "\(baseKey)=1.double"), double.type != "none" else { return nil }
        return media
    }

    private func handleVolumeGesture(_ event: RemoteButtonGesture.Output, baseKey: String, eventKey: String, media: String) {
        switch event {
        case .singleClick:
            postMedia(media)
        case .doubleClick:
            volumePresses.removeAll()
            if let double = action(for: "\(eventKey).double") { perform(double) }
        case .longPress:
            let token = UUID()
            volumePresses[baseKey] = token
            if volumePresses.count == 1 { postMedia(media) }
            repeatMappedVolume(baseKey, media: media, token: token, started: Date())
        case .longRelease:
            volumePresses.removeValue(forKey: baseKey)
        }
    }

    private func repeatMappedVolume(_ key: String, media: String, token: UUID, started: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.volumePresses[key] == token, Date().timeIntervalSince(started) < 8 else { return }
            if self.volumePresses.count == 1 { self.postMedia(media) }
            self.repeatMappedVolume(key, media: media, token: token, started: started)
        }
    }

    private func handleOKDirectionalCombo(baseKey: String, eventKey: String, value: Int) -> Bool {
        let okBaseKey = "12:128:11"
        let upBaseKey = "12:66:17"
        let downBaseKey = "12:67:19"
        let canonicalBaseKey = canonicalBaseEventKey(baseKey) ?? baseKey

        if value == 0 {
            if comboSuppressed.remove(baseKey) != nil {
                hidPressed.removeValue(forKey: baseKey)
                cancelHIDGesture(baseKey)
                return true
            }
            return false
        }

        let pressedOKKeys = hidPressed.keys.filter { $0 == okBaseKey || canonicalBaseEventKey($0) == "12:128" }
        guard !pressedOKKeys.isEmpty else { return false }
        if baseKey == upBaseKey || canonicalBaseKey == "12:66" {
            comboSuppressed.insert(okBaseKey)
            comboSuppressed.insert(upBaseKey)
            comboSuppressed.insert(baseKey)
            pressedOKKeys.forEach { comboSuppressed.insert($0); cancelHIDGesture($0) }
            scroll(config.wheelStep)
            return true
        }
        if baseKey == downBaseKey || canonicalBaseKey == "12:67" {
            comboSuppressed.insert(okBaseKey)
            comboSuppressed.insert(downBaseKey)
            comboSuppressed.insert(baseKey)
            pressedOKKeys.forEach { comboSuppressed.insert($0); cancelHIDGesture($0) }
            scroll(-config.wheelStep)
            return true
        }
        return false
    }

    private func handleTouchAxis(element: IOHIDElement, usagePage: UInt32, usage: UInt32, baseKey: String, value: Int) -> Bool {
        guard touchMouseEnabled else { return false }
        guard usagePage == kHIDPage_GenericDesktop else { return false }
        guard usage == kHIDUsage_GD_X || usage == kHIDUsage_GD_Y else { return false }
        let device = IOHIDElementGetDevice(element)
        guard isTouchMouseDevice(productName(device)) else { return false }
        scheduleMultitouchHealthCheck()

        let now = Date()
        let touchConfig = config.effectiveTouchMouse
        let axis = usage == kHIDUsage_GD_X ? TouchAxis.x : TouchAxis.y
        var state = touchAxes[baseKey] ?? TouchAxisState(axis: axis, lastValue: value, logicalMin: 0, logicalMax: 0)

        if state.logicalMin == state.logicalMax {
            state.logicalMin = IOHIDElementGetLogicalMin(element)
            state.logicalMax = IOHIDElementGetLogicalMax(element)
        }

        let resetIdle = now.timeIntervalSince(lastTouchTime) > touchConfig.idleResetSeconds
        let delta = value - state.lastValue
        state.lastValue = value
        touchAxes[baseKey] = state
        lastTouchTime = now

        guard !resetIdle else { return true }
        guard abs(delta) >= touchConfig.minDelta else { return true }

        let range = max(1, abs(state.logicalMax - state.logicalMin))
        var pixels = CGFloat(Double(delta) / Double(range) * touchConfig.fullSwipePixels)
        if axis == .x, touchConfig.invertX {
            pixels = -pixels
        } else if axis == .y, touchConfig.invertY {
            pixels = -pixels
        }

        if axis == .x {
            moveMouse(dx: Int(pixels.rounded()), dy: 0)
        } else {
            moveMouse(dx: 0, dy: Int(pixels.rounded()))
        }
        return true
    }

    private func startMultitouchRemote() {
        guard touchMouseEnabled else { return }
        guard mtDevices.isEmpty else {
            mtLastPoint = nil
            mtLastTouchTime = .distantPast
            return
        }
        guard let unmanagedDevices = MTDeviceCreateList() else {
            print("No Multitouch devices found.")
            return
        }

        currentRemoteMapperForMT = self
        let devices = unmanagedDevices.takeRetainedValue() as NSArray
        mtDeviceList = devices
        for item in devices {
            let device = unsafeBitCast(item as AnyObject, to: MTDeviceRef.self)
            let service = MTDeviceGetService(device)
            let name = registryName(service)
            guard isRemoteMultitouchService(name) else {
                if learnMode {
                    print("Ignoring Multitouch device: \(name)")
                }
                continue
            }

            MTRegisterContactFrameCallback(device, { _, touches, count, timestamp, frame in
                currentRemoteMapperForMT?.handleMultitouchFrame(
                    touches: touches,
                    count: count,
                    timestamp: timestamp,
                    frame: frame
                )
                return 0
            })

            let result = MTDeviceStart(device, 0)
            if result == 0 {
                mtDevices.append(device)
                mtLastFrameReceivedAt = Date()
                print("Listening to Multitouch device: \(name)")
            } else {
                print("Failed to start Multitouch device \(name): \(result)")
            }
        }
    }

    private func stopMultitouchRemote(reason: String) {
        for device in mtDevices {
            MTRegisterContactFrameCallback(device, nil)
            MTDeviceStop(device)
        }
        if !mtDevices.isEmpty {
            print("Detached Multitouch callbacks for \(reason).")
        }
        mtDevices.removeAll()
        mtDeviceList = nil
        resetMultitouchGesture()
        mtLastTouchTime = .distantPast
    }

    private func recoverAfterWake() {
        print("System woke. Reconnecting Multitouch remote.")
        touchAxes.removeAll()
        lastValues.removeAll()
        reconnectMultitouchRemote(reason: "system wake")
    }

    private func reconnectMultitouchRemote(reason: String) {
        guard touchMouseEnabled else { return }
        stopMultitouchRemote(reason: reason)
        scheduleMultitouchReconnect(reason: reason)
    }

    private func scheduleMultitouchReconnect(reason: String) {
        guard touchMouseEnabled else { return }
        mtReconnectGeneration += 1
        let generation = mtReconnectGeneration
        for delay in [0.35, 1.5, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self,
                      self.touchMouseEnabled,
                      self.mtDevices.isEmpty,
                      self.mtReconnectGeneration == generation else { return }
                print("Reconnecting Multitouch remote after \(reason), attempt at \(delay)s.")
                self.startMultitouchRemote()
            }
        }
    }

    private func handleMultitouchFrame(touches: UnsafeMutableRawPointer?, count: Int32, timestamp: Double, frame: Int32) {
        guard touchMouseEnabled else { return }
        mtLastFrameReceivedAt = Date()
        guard count > 0, let touches else {
            finishMultitouchGesture()
            return
        }

        let contact = touches
        guard MTContact_isActive(contact) else {
            finishMultitouchGesture()
            return
        }

        let x = CGFloat(contact.advanced(by: 32).assumingMemoryBound(to: Float.self).pointee)
        let y = CGFloat(contact.advanced(by: 36).assumingMemoryBound(to: Float.self).pointee)
        guard x.isFinite, y.isFinite, x >= 0, x <= 1.5, y >= 0, y <= 1.5 else { return }
        revealMouseCursor()

        let now = Date()
        let point = CGPoint(x: x, y: y)
        let resetIdle = now.timeIntervalSince(mtLastTouchTime) > config.effectiveTouchMouse.idleResetSeconds
        mtLastTouchTime = now
        if resetIdle || mtTouchStartPoint == nil {
            mtTouchStartPoint = point
            mtTouchStartTime = now
            mtTouchMaxDistance = 0
        } else if let startPoint = mtTouchStartPoint {
            mtTouchMaxDistance = max(mtTouchMaxDistance, hypot(point.x - startPoint.x, point.y - startPoint.y))
            if mtTouchMaxDistance > 0.018 {
                mtGestureIsDragging = true
            }
        }
        defer { mtLastPoint = point }
        guard !resetIdle, let lastPoint = mtLastPoint else { return }

        if handleCircularGesture(from: lastPoint, to: point) {
            return
        }

        let touchConfig = config.effectiveTouchMouse
        var dx = (point.x - lastPoint.x) * CGFloat(touchConfig.fullSwipePixels)
        var dy = (point.y - lastPoint.y) * CGFloat(touchConfig.fullSwipePixels)
        if touchConfig.invertX {
            dx = -dx
        }
        if touchConfig.invertY {
            dy = -dy
        }

        let intDX = Int(dx.rounded())
        let intDY = Int(dy.rounded())
        guard mtGestureIsDragging else { return }
        guard abs(intDX) >= touchConfig.minDelta || abs(intDY) >= touchConfig.minDelta else { return }
        moveMouse(dx: intDX, dy: intDY)
    }

    private func scheduleMultitouchHealthCheck() {
        guard touchMouseEnabled, !mtDevices.isEmpty else { return }
        let hidTouchTime = Date()
        mtHealthCheckWorkItem?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, self.touchMouseEnabled, !self.mtDevices.isEmpty else { return }
            let callbackIsStale = self.mtLastFrameReceivedAt < hidTouchTime.addingTimeInterval(-0.20)
            let repairCooldownPassed = Date().timeIntervalSince(self.mtLastAutomaticRepairAt) > 3.0
            guard callbackIsStale, repairCooldownPassed else { return }
            self.mtLastAutomaticRepairAt = Date()
            print("Multitouch callback stalled; repairing automatically.")
            self.reconnectMultitouchRemote(reason: "callback health check")
        }
        mtHealthCheckWorkItem = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40, execute: check)
    }

    private func handleCircularGesture(from lastPoint: CGPoint, to point: CGPoint) -> Bool {
        let center = CGPoint(x: 0.5, y: 0.5)
        let lastVector = CGPoint(x: lastPoint.x - center.x, y: lastPoint.y - center.y)
        let vector = CGPoint(x: point.x - center.x, y: point.y - center.y)
        let lastRadius = hypot(lastVector.x, lastVector.y)
        let radius = hypot(vector.x, vector.y)
        let outerRingMinimumRadius: CGFloat = 0.34
        guard min(lastRadius, radius) >= outerRingMinimumRadius else {
            mtCircularScore = 0
            mtCircularRecognitionAngle = 0
            mtCircularRecognitionDistance = 0
            mtCircularScrollAngle = 0
            mtCircularScrollDistance = 0
            mtCircularActive = false
            return false
        }

        var angleDelta = atan2(vector.y, vector.x) - atan2(lastVector.y, lastVector.x)
        if angleDelta > .pi {
            angleDelta -= 2 * .pi
        } else if angleDelta < -.pi {
            angleDelta += 2 * .pi
        }

        let averageRadius = (lastRadius + radius) / 2
        let tangentialDistance = abs(angleDelta) * averageRadius
        let radialDistance = abs(radius - lastRadius)
        if tangentialDistance >= 0.0035, tangentialDistance > radialDistance * 1.35 {
            mtCircularScore = min(6, mtCircularScore + 1)
            mtCircularRecognitionAngle += angleDelta
            mtCircularRecognitionDistance += angleDelta >= 0 ? tangentialDistance : -tangentialDistance
        } else {
            mtCircularScore = max(0, mtCircularScore - 1)
            mtCircularRecognitionAngle *= 0.65
            mtCircularRecognitionDistance *= 0.65
        }

        if !mtCircularActive,
           mtCircularScore >= 4,
           abs(mtCircularRecognitionAngle) >= 0.12,
           abs(mtCircularRecognitionDistance) >= 0.06 {
            mtCircularActive = true
            mtGestureIsDragging = true
            mtCircularScrollAngle = 0
            mtCircularScrollDistance = 0
        }
        guard mtCircularActive else { return false }

        mtCircularScrollAngle += angleDelta
        mtCircularScrollDistance += angleDelta >= 0 ? tangentialDistance : -tangentialDistance
        let stepAngle: CGFloat = 0.42
        let stepDistance: CGFloat = 0.12
        while abs(mtCircularScrollAngle) >= stepAngle,
              abs(mtCircularScrollDistance) >= stepDistance,
              mtCircularScrollAngle * mtCircularScrollDistance > 0 {
            // Multitouch coordinates use a lower-left origin: clockwise is negative.
            scroll(mtCircularScrollAngle > 0 ? 1 : -1)
            mtCircularScrollAngle += mtCircularScrollAngle > 0 ? -stepAngle : stepAngle
            mtCircularScrollDistance += mtCircularScrollDistance > 0 ? -stepDistance : stepDistance
        }
        return true
    }

    private func finishMultitouchGesture() {
        defer { resetMultitouchGesture() }
        guard mtTouchStartPoint != nil else { return }
        let gestureEndedAt = Date()
        let duration = gestureEndedAt.timeIntervalSince(mtTouchStartTime)
        guard duration >= 0.035, duration <= 0.32, !mtGestureIsDragging else { return }
        guard gestureEndedAt.timeIntervalSince(lastOKButtonActivityAt) > 0.45 else { return }

        pendingTouchTap?.cancel()
        let tap = DispatchWorkItem { [weak self] in
            guard let self, self.touchMouseEnabled else { return }
            let okIsPressed = self.hidPressed.keys.contains { self.canonicalBaseEventKey($0) == "12:128" }
            let okWasRecentlyActive = Date().timeIntervalSince(self.lastOKButtonActivityAt) <= 0.45
            guard !okIsPressed, !okWasRecentlyActive else {
                self.pendingTouchTap = nil
                return
            }
            self.clickMouse("left")
            self.pendingTouchTap = nil
        }
        pendingTouchTap = tap
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: tap)
    }

    private func resetMultitouchGesture() {
        mtLastPoint = nil
        mtTouchStartPoint = nil
        mtTouchStartTime = .distantPast
        mtTouchMaxDistance = 0
        mtGestureIsDragging = false
        mtCircularScore = 0
        mtCircularRecognitionAngle = 0
        mtCircularRecognitionDistance = 0
        mtCircularScrollAngle = 0
        mtCircularScrollDistance = 0
        mtCircularActive = false
    }

    private func isRemoteMultitouchService(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.contains("mouse") || lower.contains("trackpad") || lower.contains("keyboard") {
            return false
        }
        return lower.contains("applemultitouch") || lower.contains("siri") || lower.contains("remote")
    }

    private func isConfiguredRemoteDevice(_ name: String) -> Bool {
        config.deviceNameContains.contains { name.localizedCaseInsensitiveContains($0) }
    }

    private func isKnownAppleRemoteDevice(_ device: IOHIDDevice) -> Bool {
        let vendorID = hidIntProperty(device, kIOHIDVendorIDKey as String)
        let productID = hidIntProperty(device, kIOHIDProductIDKey as String)
        return vendorID == 76 && [789, 788, 621, 614].contains(productID)
    }

    private func hidIntProperty(_ device: IOHIDDevice, _ key: String) -> Int {
        guard let value = IOHIDDeviceGetProperty(device, key as CFString) else { return -1 }
        if CFGetTypeID(value) == CFNumberGetTypeID() {
            var result = 0
            CFNumberGetValue((value as! CFNumber), .intType, &result)
            return result
        }
        return -1
    }

    private func isTouchMouseDevice(_ name: String) -> Bool {
        let lower = name.lowercased()
        let blocked = ["mouse", "trackpad", "keyboard", "receiver", "dongle", "logi", "logitech", "razer", "steelseries", "keychron"]
        if blocked.contains(where: { lower.contains($0) }) {
            return false
        }
        return isConfiguredRemoteDevice(name)
    }

    private func emitHID(_ eventKey: String) {
        if wizardOutputPath != nil {
            captureWizardEvent(eventKey)
            return
        }

        guard let action = action(for: eventKey) else {
            return
        }
        perform(action)
    }

    private func releaseHID(_ eventKey: String) {
        guard let action = action(for: eventKey) else { return }
        if action.type == "voiceInputHold" {
            stopVoiceInputHold()
        }
    }

    private func action(for eventKey: String) -> Action? {
        if let configuredAction = config.mappings[eventKey] {
            return configuredAction
        } else if let canonicalKey = canonicalEventKey(eventKey), let configuredAction = config.mappings[canonicalKey] {
            return configuredAction
        } else if let defaultAction = defaultAction(for: eventKey) {
            return defaultAction
        } else if isSiriButtonEvent(eventKey) {
            return Action(type: "voiceInput")
        } else if isTVButtonEvent(eventKey) {
            return Action(type: "key", key: "return")
        } else if isPowerButtonEvent(eventKey) {
            return Action(type: "cecPowerToggle")
        }
        return nil
    }

    private func canonicalBaseEventKey(_ baseKey: String) -> String? {
        let parts = baseKey.split(separator: ":")
        guard parts.count >= 2 else { return nil }
        return "\(parts[0]):\(parts[1])"
    }

    private func canonicalEventKey(_ eventKey: String) -> String? {
        let longSuffix = eventKey.hasSuffix(".long")
        let rawKey = longSuffix ? String(eventKey.dropLast(5)) : eventKey
        let split = rawKey.split(separator: "=", maxSplits: 1)
        guard split.count == 2, let canonicalBase = canonicalBaseEventKey(String(split[0])) else { return nil }
        return "\(canonicalBase)=\(split[1])\(longSuffix ? ".long" : "")"
    }

    private func defaultAction(for eventKey: String) -> Action? {
        guard let canonicalKey = canonicalEventKey(eventKey) else { return nil }
        switch canonicalKey {
        case "1:134=1":
            return Action(type: "mouseBack")
        case "1:134=1.long":
            return Action(type: "keyCombo", key: "w", modifiers: ["command"])
        case "1:134=1.double":
            return Action(type: "key", key: "delete")
        case "12:4=1":
            return Action(type: "none")
        case "12:4=1.long":
            return Action(type: "voiceInputHold")
        case "12:48=1":
            return Action(type: "cecPowerToggle")
        case "12:66=1":
            return Action(type: "key", key: "up")
        case "12:66=1.long":
            return Action(type: "key", key: "b")
        case "12:67=1":
            return Action(type: "key", key: "down")
        case "12:67=1.long":
            return Action(type: "key", key: "h")
        case "12:68=1":
            return Action(type: "key", key: "left")
        case "12:69=1":
            return Action(type: "key", key: "right")
        case "12:96=1":
            return Action(type: "key", key: "return")
        case "12:96=1.long":
            return Action(type: "toggleTouchMouse")
        case "12:128=1":
            return Action(type: "mouseClick", button: "left")
        case "12:128=1.long":
            return Action(type: "key", key: "return")
        case "12:128=1.double":
            return Action(type: "keyCombo", key: "v", modifiers: ["command"])
        case "12:205=1", "12:233=1", "12:234=1":
            return Action(type: "none")
        default:
            return nil
        }
    }

    private func isPowerButtonEvent(_ eventKey: String) -> Bool {
        eventKey.hasPrefix("12:48:") && eventKey.hasSuffix("=1")
    }

    private func isSiriButtonEvent(_ eventKey: String) -> Bool {
        eventKey.hasPrefix("12:4:") && eventKey.hasSuffix("=1")
    }

    private func isTVButtonEvent(_ eventKey: String) -> Bool {
        eventKey.hasPrefix("12:96:") && eventKey.hasSuffix("=1")
    }

    private func perform(_ action: Action) {
        switch action.type {
        case "none":
            return
        case "voiceInput":
            startVoiceInput()
        case "voiceInputHold":
            startVoiceInputHold()
        case "chatGPTVoice":
            ChatGPTVoiceLauncher.shared.request()
        case "quickPassword":
            QuickPasswordInput.shared.request(destination: config.quickPasswordDestination ?? .both)
        case "toggleTouchMouse":
            toggleTouchMouse()
        case "disableTouchMouse":
            setTouchMouseEnabled(false)
        case "systemSleep":
            sleepSystem()
        case "displaySleep":
            sleepDisplay()
        case "cecStandby":
            TVVolumeController.shared.standby()
        case "cecPowerToggle":
            TVVolumeController.shared.togglePower()
        case "cecInputToggle":
            TVVolumeController.shared.toggleHDMIInput()
        case "tvNetworkInputToggle":
            TVNetworkInputController.shared.toggle(config.tvNetwork)
        case "localAudioAndTVPower":
            TVVolumeController.shared.switchToLocalAudioAndTogglePower()
        case "keyCombo":
            guard let keyName = action.key, let code = KeyCodes.map[keyName.lowercased()] else {
                print("Unknown keyCombo action: \(action.key ?? "nil")")
                return
            }
            postKeyCombo(code, modifiers: action.modifiers ?? [])
        case "key":
            guard let keyName = action.key, let code = KeyCodes.map[keyName.lowercased()] else {
                print("Unknown key action: \(action.key ?? "nil")")
                return
            }
            postKey(code)
        case "mouseMove":
            moveMouse(dx: action.dx ?? 0, dy: action.dy ?? 0)
        case "mouseClick":
            clickMouse(action.button ?? "left")
        case "mouseBack":
            clickOtherMouse(buttonNumber: 3)
        case "scroll":
            scroll(action.wheel ?? config.wheelStep)
        case "media":
            guard let media = action.media else { return }
            postMedia(media)
        default:
            print("Unknown action type: \(action.type)")
        }
    }

    private func postKey(_ code: CGKeyCode) {
        revealMouseCursor()
        MappedInputEvents.keyPress(code).forEach { $0.post(tap: .cghidEventTap) }
    }

    private func postKeyCombo(_ code: CGKeyCode, modifiers: [String]) {
        revealMouseCursor()
        MappedInputEvents.keyPress(code, modifiers: modifierFlags(modifiers)).forEach { $0.post(tap: .cghidEventTap) }
    }

    private func startVoiceInput() {
        guard !usesChatGPTMicrophone() else { return }
        guard let fnCode = KeyCodes.map["fn"] else { return }
        revealMouseCursor()
        CGEvent(keyboardEventSource: nil, virtualKey: fnCode, keyDown: true)?.post(tap: .cghidEventTap)
        usleep(900_000)
        CGEvent(keyboardEventSource: nil, virtualKey: fnCode, keyDown: false)?.post(tap: .cghidEventTap)
        print("Voice input long-press Fn sent.")
    }

    private func startVoiceInputHold() {
        guard !voiceInputHoldActive, !chatGPTMicHoldActive else { return }
        if usesChatGPTMicrophone() {
            chatGPTMicHoldActive = true
            print("ChatGPT 遥控器收音：Siri 已按住，不触发微信输入法 Fn。")
            return
        }
        guard let fnCode = KeyCodes.map["fn"] else { return }
        revealMouseCursor()
        CGEvent(keyboardEventSource: nil, virtualKey: fnCode, keyDown: true)?.post(tap: .cghidEventTap)
        voiceInputHoldActive = true
        print("Voice input Fn hold started.")
    }

    private func stopVoiceInputHold() {
        if chatGPTMicHoldActive {
            chatGPTMicHoldActive = false
            print("ChatGPT 遥控器收音：Siri 已松开。")
            return
        }
        guard voiceInputHoldActive, let fnCode = KeyCodes.map["fn"] else { return }
        CGEvent(keyboardEventSource: nil, virtualKey: fnCode, keyDown: false)?.post(tap: .cghidEventTap)
        voiceInputHoldActive = false
        print("Voice input Fn hold ended.")
    }

    private func usesChatGPTMicrophone() -> Bool {
        let doubleAction = config.mappings["12:4=1.double"] ?? config.mappings["12:4:13=1.double"]
        return ChatGPTVoiceLauncher.usesRemoteMicOnly(
            foregroundBundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            doubleActionType: doubleAction?.type
        )
    }

    private func toggleTouchMouse() {
        setTouchMouseEnabled(!touchMouseEnabled)
    }

    private func setTouchMouseEnabled(_ enabled: Bool) {
        touchMouseEnabled = enabled
        pendingTouchTap?.cancel()
        pendingTouchTap = nil
        resetMultitouchGesture()
        if !touchMouseEnabled {
            mtLastTouchTime = .distantPast
            touchAxes.removeAll()
        } else {
            startMultitouchRemote()
        }
        print("Touch mouse \(touchMouseEnabled ? "enabled" : "disabled").")
    }

    private func sleepSystem() {
        mtLastPoint = nil
        lastValues.removeAll()
        print("System sleep scheduled.")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.performSystemSleepNow()
        }
    }

    private func performSystemSleepNow() {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else {
            print("Failed to access power management.")
            return
        }
        let result = IOPMSleepSystem(port)
        IOServiceClose(port)
        if result != kIOReturnSuccess {
            print("Failed to sleep system: \(result)")
        }
    }

    private func sleepDisplay() {
        mtLastPoint = nil
        lastValues.removeAll()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        do {
            try process.run()
            print("Display sleep requested.")
        } catch {
            print("Failed to sleep display: \(error)")
        }
    }

    private func modifierFlags(_ modifiers: [String]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers.map({ $0.lowercased() }) {
            switch modifier {
            case "command", "cmd", "meta":
                flags.insert(.maskCommand)
            case "shift":
                flags.insert(.maskShift)
            case "option", "alt":
                flags.insert(.maskAlternate)
            case "control", "ctrl":
                flags.insert(.maskControl)
            default:
                break
            }
        }
        return flags
    }

    private func moveMouse(dx: Int, dy: Int) {
        guard let event = CGEvent(source: nil) else { return }
        let current = event.location
        let next = CGPoint(x: current.x + CGFloat(dx), y: current.y + CGFloat(dy))
        revealMouseCursor()
        CGWarpMouseCursorPosition(next)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: next, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private func clickMouse(_ buttonName: String) {
        guard let event = CGEvent(source: nil) else { return }
        revealMouseCursor()
        MappedInputEvents.mouseClick(at: event.location, button: buttonName == "right" ? .right : .left)
            .forEach { $0.post(tap: .cghidEventTap) }
    }

    private func clickOtherMouse(buttonNumber: Int64) {
        guard let event = CGEvent(source: nil) else { return }
        revealMouseCursor()
        let button = CGMouseButton(rawValue: UInt32(buttonNumber)) ?? .center
        MappedInputEvents.mouseClick(at: event.location, button: button).forEach { $0.post(tap: .cghidEventTap) }
    }

    private func scroll(_ amount: Int) {
        revealMouseCursor()
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(amount), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    private func postMedia(_ media: String) {
        if TVVolumeController.shared.route(media, mode: config.effectiveVolumeControl) { return }
        let keyType: Int32
        switch media {
        case "volumeUp":
            keyType = 0
        case "volumeDown":
            keyType = 1
        case "mute":
            keyType = 7
        default:
            print("Unknown media action: \(media)")
            return
        }

        postAuxControl(keyType: keyType, down: true)
        postAuxControl(keyType: keyType, down: false)
    }

    private func postAuxControl(keyType: Int32, down: Bool) {
        let keyState = down ? 0xA : 0xB
        let data1 = (Int(keyType) << 16) | (keyState << 8)
        let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        )
        event?.cgEvent?.post(tap: .cghidEventTap)
    }

    private func promptWizardStep() {
        guard wizardIndex < wizardSteps.count else {
            saveWizardConfig()
            return
        }
        print("Press: \(wizardSteps[wizardIndex].label)")
    }

    private func captureWizardEvent(_ key: String) {
        guard wizardIndex < wizardSteps.count else { return }
        let step = wizardSteps[wizardIndex]
        wizardMappings[key] = step.action
        print("Mapped \(step.label) -> \(key)")
        wizardIndex += 1
        promptWizardStep()
    }

    private func saveWizardConfig() {
        guard let path = wizardOutputPath else { return }
        let output = AppConfig(
            deviceNameContains: config.deviceNameContains,
            mappings: wizardMappings,
            mouseStep: config.mouseStep,
            wheelStep: config.wheelStep,
            touchMouse: config.touchMouse
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(output)
            try data.write(to: URL(fileURLWithPath: path))
            print("Wrote \(path)")
            exit(0)
        } catch {
            fputs("Failed to write \(path): \(error)\n", stderr)
            exit(1)
        }
    }

    private func productName(_ device: IOHIDDevice) -> String {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
        let manufacturer = IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String
        return [manufacturer, product].compactMap { $0 }.joined(separator: " ")
    }

    private func registryName(_ service: io_service_t) -> String {
        guard service != 0 else { return "Unknown" }
        var name = [CChar](repeating: 0, count: 128)
        let result = IORegistryEntryGetName(service, &name)
        guard result == KERN_SUCCESS else { return "Unknown" }
        return String(cString: name)
    }
}

final class GameControllerMapper {
    private let config: AppConfig
    private let wizardOutputPath: String?
    private var wizardIndex = 0
    private var wizardMappings: [String: Action] = [:]
    private var pressed: Set<String> = []
    private var longFired: Set<String> = []
    private var leftStick = CGPoint.zero
    private var rightStick = CGPoint.zero
    private var scrollAccumulator: CGFloat = 0
    private var mouseTimer: Timer?
    private var controllers: [GCController] = []
    private var polledButtonStates: [String: Bool] = [:]

    private let wizardSteps: [(label: String, action: Action)] = [
        ("Up", Action(type: "key", key: "up", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Down", Action(type: "key", key: "down", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Left", Action(type: "key", key: "left", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Right", Action(type: "key", key: "right", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Select", Action(type: "key", key: "space", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Back", Action(type: "mouseBack", key: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Up long", Action(type: "key", key: "b", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Down long", Action(type: "key", key: "h", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Play/Pause", Action(type: "key", key: "space", button: nil, dx: nil, dy: nil, wheel: nil, media: nil)),
        ("Volume +", Action(type: "media", key: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: "volumeUp")),
        ("Volume -", Action(type: "media", key: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: "volumeDown")),
        ("Mute", Action(type: "media", key: nil, button: nil, dx: nil, dy: nil, wheel: nil, media: "mute"))
    ]

    init(config: AppConfig, wizardOutputPath: String?) {
        self.config = config
        self.wizardOutputPath = wizardOutputPath
    }

    func run() {
        start()
        RunLoop.main.run()
    }

    func start() {
        guard config.effectiveGameController.enabled else {
            print("GameController support disabled.")
            return
        }
        GCController.shouldMonitorBackgroundEvents = true
        NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let controller = notification.object as? GCController else { return }
            self?.attach(controller)
        }
        NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let controller = notification.object as? GCController else { return }
            self?.detach(controller)
        }

        for controller in GCController.controllers() {
            attach(controller)
        }

        GCController.startWirelessControllerDiscovery {
            print("GameController discovery complete.")
        }

        startMouseTimer()
        print("ATVRemoteMapper GameController backend running.")
        if wizardOutputPath != nil {
            print("Wizard mode: press each remote button once when prompted.")
            promptWizardStep()
        }
    }

    private func attach(_ controller: GCController) {
        guard !controllers.contains(where: { $0 === controller }) else { return }
        controllers.append(controller)
        print("Controller connected: \(controller.vendorName ?? "Unknown")")
        controller.microGamepad?.reportsAbsoluteDpadValues = true
    }

    private func detach(_ controller: GCController) {
        controllers.removeAll { $0 === controller }
        polledButtonStates.removeAll()
        pressed.removeAll()
        longFired.removeAll()
        leftStick = .zero
        rightStick = .zero
        print("Controller disconnected: \(controller.vendorName ?? "Unknown")")
    }

    private func pollController() {
        guard let controller = controllers.first else {
            leftStick = .zero
            rightStick = .zero
            return
        }

        if let gamepad = controller.extendedGamepad {
            leftStick = CGPoint(x: CGFloat(gamepad.leftThumbstick.xAxis.value), y: CGFloat(gamepad.leftThumbstick.yAxis.value))
            rightStick = CGPoint(x: CGFloat(gamepad.rightThumbstick.xAxis.value), y: CGFloat(gamepad.rightThumbstick.yAxis.value))
            let inputs: [(String, GCControllerButtonInput?)] = [
                ("gc:up", gamepad.dpad.up), ("gc:down", gamepad.dpad.down),
                ("gc:left", gamepad.dpad.left), ("gc:right", gamepad.dpad.right),
                ("gc:buttonA", gamepad.buttonA), ("gc:buttonB", gamepad.buttonB),
                ("gc:buttonX", gamepad.buttonX), ("gc:buttonY", gamepad.buttonY),
                ("gc:leftShoulder", gamepad.leftShoulder), ("gc:rightShoulder", gamepad.rightShoulder),
                ("gc:leftTrigger", gamepad.leftTrigger), ("gc:rightTrigger", gamepad.rightTrigger),
                ("gc:leftThumbstick", gamepad.leftThumbstickButton), ("gc:rightThumbstick", gamepad.rightThumbstickButton),
                ("gc:menu", gamepad.buttonMenu), ("gc:options", gamepad.buttonOptions),
                ("gc:home", gamepad.buttonHome)
            ]
            for (key, input) in inputs {
                updatePolledButton(key, isPressed: input?.isPressed == true)
            }
        } else if let gamepad = controller.microGamepad {
            leftStick = CGPoint(x: CGFloat(gamepad.dpad.xAxis.value), y: CGFloat(gamepad.dpad.yAxis.value))
            rightStick = .zero
            let inputs: [(String, GCControllerButtonInput?)] = [
                ("gc:up", gamepad.dpad.up), ("gc:down", gamepad.dpad.down),
                ("gc:left", gamepad.dpad.left), ("gc:right", gamepad.dpad.right),
                ("gc:buttonA", gamepad.buttonA), ("gc:buttonX", gamepad.buttonX)
            ]
            for (key, input) in inputs {
                updatePolledButton(key, isPressed: input?.isPressed == true)
            }
        }
    }

    private func updatePolledButton(_ key: String, isPressed: Bool) {
        let previous = polledButtonStates[key] ?? false
        guard previous != isPressed else { return }
        polledButtonStates[key] = isPressed
        handle(key, pressed: isPressed)
    }

    private func startMouseTimer() {
        mouseTimer?.invalidate()
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.pollController()
            self?.applyStickActions()
        }
    }

    private func applyStickActions() {
        let settings = config.effectiveGameController
        let raw = leftStick
        let magnitude = min(1, hypot(raw.x, raw.y))
        if magnitude > settings.deadZone {
            let normalized = (magnitude - settings.deadZone) / max(0.01, 1 - settings.deadZone)
            let curved = normalized * normalized
            let activeMouseSpeed = pressed.contains("gc:leftTrigger") ? settings.effectivePrecisionMouseSpeed : settings.mouseSpeed
            let scale = CGFloat(activeMouseSpeed) * curved / max(0.01, magnitude)
            let dySign: CGFloat = settings.invertY ? 1 : -1
            ActionRunner(config: config).moveMouse(
                dx: Int((raw.x * scale).rounded()),
                dy: Int((raw.y * scale * dySign).rounded())
            )
        }

        let scrollInput = rightStick.y
        guard abs(scrollInput) > settings.deadZone else {
            scrollAccumulator = 0
            return
        }
        let normalizedScroll = (abs(scrollInput) - settings.deadZone) / max(0.01, 1 - settings.deadZone)
        let scrollDirection: CGFloat = scrollInput >= 0 ? 1 : -1
        scrollAccumulator += scrollDirection * normalizedScroll * normalizedScroll * CGFloat(settings.effectiveRightStickScrollSpeed) / 120
        guard abs(scrollAccumulator) >= 1 else { return }
        let lines = Int(scrollAccumulator.rounded(.towardZero))
        scrollAccumulator -= CGFloat(lines)
        ActionRunner(config: config).scroll(lines)
    }

    private func handle(_ key: String, pressed isPressed: Bool) {
        print("Controller input: \(key) \(isPressed ? "down" : "up")")
        if isPressed {
            pressed.insert(key)
            longFired.remove(key)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                guard let self, self.pressed.contains(key) else { return }
                let longKey = "\(key).long"
                self.longFired.insert(key)
                self.emit(longKey)
            }
        } else {
            pressed.remove(key)
            if !longFired.contains(key) {
                emit(key)
            }
            longFired.remove(key)
        }
    }

    private func emit(_ key: String) {
        if wizardOutputPath != nil {
            captureWizardEvent(key)
            return
        }
        guard let action = config.mappings[key] ?? defaultAction(for: key) else { print("event=\(key)"); return }
        ActionRunner(config: config).perform(action)
    }

    private func defaultAction(for key: String) -> Action? {
        switch key {
        case "gc:buttonA": return Action(type: "mouseClick", button: "left")
        case "gc:buttonB": return Action(type: "mouseClick", button: "right")
        case "gc:buttonX": return Action(type: "mouseBack")
        default: return nil
        }
    }

    private func promptWizardStep() {
        guard wizardIndex < wizardSteps.count else {
            saveWizardConfig()
            return
        }
        print("Press: \(wizardSteps[wizardIndex].label)")
    }

    private func captureWizardEvent(_ key: String) {
        guard wizardIndex < wizardSteps.count else { return }
        let step = wizardSteps[wizardIndex]
        wizardMappings[key] = step.action
        print("Mapped \(step.label) -> \(key)")
        wizardIndex += 1
        promptWizardStep()
    }

    private func saveWizardConfig() {
        guard let path = wizardOutputPath else { return }
        let output = AppConfig(
            deviceNameContains: config.deviceNameContains,
            mappings: wizardMappings,
            mouseStep: config.mouseStep,
            wheelStep: config.wheelStep,
            touchMouse: config.touchMouse
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(output)
            try data.write(to: URL(fileURLWithPath: path))
            print("Wrote \(path)")
            exit(0)
        } catch {
            fputs("Failed to write \(path): \(error)\n", stderr)
            exit(1)
        }
    }
}

struct ActionRunner {
    let config: AppConfig

    func perform(_ action: Action) {
        switch action.type {
        case "none":
            return
        case "chatGPTVoice":
            ChatGPTVoiceLauncher.shared.request()
        case "quickPassword":
            QuickPasswordInput.shared.request(destination: config.quickPasswordDestination ?? .both)
        case "keyCombo":
            guard let keyName = action.key, let code = KeyCodes.map[keyName.lowercased()] else {
                print("Unknown keyCombo action: \(action.key ?? "nil")")
                return
            }
            postKeyCombo(code, modifiers: action.modifiers ?? [])
        case "key":
            guard let keyName = action.key, let code = KeyCodes.map[keyName.lowercased()] else {
                print("Unknown key action: \(action.key ?? "nil")")
                return
            }
            postKey(code)
        case "mouseMove":
            moveMouse(dx: action.dx ?? 0, dy: action.dy ?? 0)
        case "mouseClick":
            clickMouse(action.button ?? "left")
        case "mouseBack":
            clickOtherMouse(buttonNumber: 3)
        case "scroll":
            scroll(action.wheel ?? config.wheelStep)
        case "media":
            guard let media = action.media else { return }
            postMedia(media)
        case "cecStandby":
            TVVolumeController.shared.standby()
        case "cecPowerToggle":
            TVVolumeController.shared.togglePower()
        case "cecInputToggle":
            TVVolumeController.shared.toggleHDMIInput()
        case "tvNetworkInputToggle":
            TVNetworkInputController.shared.toggle(config.tvNetwork)
        case "localAudioAndTVPower":
            TVVolumeController.shared.switchToLocalAudioAndTogglePower()
        default:
            print("Unknown action type: \(action.type)")
        }
    }

    private func postKey(_ code: CGKeyCode) {
        revealMouseCursor()
        MappedInputEvents.keyPress(code).forEach { $0.post(tap: .cghidEventTap) }
    }

    private func postKeyCombo(_ code: CGKeyCode, modifiers: [String]) {
        revealMouseCursor()
        MappedInputEvents.keyPress(code, modifiers: modifierFlags(modifiers)).forEach { $0.post(tap: .cghidEventTap) }
    }

    private func modifierFlags(_ modifiers: [String]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers.map({ $0.lowercased() }) {
            switch modifier {
            case "command", "cmd", "meta":
                flags.insert(.maskCommand)
            case "shift":
                flags.insert(.maskShift)
            case "option", "alt":
                flags.insert(.maskAlternate)
            case "control", "ctrl":
                flags.insert(.maskControl)
            default:
                break
            }
        }
        return flags
    }

    func moveMouse(dx: Int, dy: Int) {
        guard let event = CGEvent(source: nil) else { return }
        let current = event.location
        let next = CGPoint(x: current.x + CGFloat(dx), y: current.y + CGFloat(dy))
        revealMouseCursor()
        CGWarpMouseCursorPosition(next)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: next, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private func clickMouse(_ buttonName: String) {
        guard let event = CGEvent(source: nil) else { return }
        revealMouseCursor()
        MappedInputEvents.mouseClick(at: event.location, button: buttonName == "right" ? .right : .left)
            .forEach { $0.post(tap: .cghidEventTap) }
    }

    private func clickOtherMouse(buttonNumber: Int64) {
        guard let event = CGEvent(source: nil) else { return }
        revealMouseCursor()
        let button = CGMouseButton(rawValue: UInt32(buttonNumber)) ?? .center
        MappedInputEvents.mouseClick(at: event.location, button: button).forEach { $0.post(tap: .cghidEventTap) }
    }

    func scroll(_ amount: Int) {
        revealMouseCursor()
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(amount), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    private func postMedia(_ media: String) {
        if TVVolumeController.shared.route(media, mode: config.effectiveVolumeControl) { return }
        let keyType: Int32
        switch media {
        case "volumeUp":
            keyType = 0
        case "volumeDown":
            keyType = 1
        case "mute":
            keyType = 7
        default:
            print("Unknown media action: \(media)")
            return
        }
        postAuxControl(keyType: keyType, down: true)
        postAuxControl(keyType: keyType, down: false)
    }

    private func postAuxControl(keyType: Int32, down: Bool) {
        let keyState = down ? 0xA : 0xB
        let data1 = (Int(keyType) << 16) | (keyState << 8)
        let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        )
        event?.cgEvent?.post(tap: .cghidEventTap)
    }
}

enum KeyCodes {
    static let map: [String: CGKeyCode] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
        "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
        "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
        "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32,
        "return": 0x24, "tab": 0x30, "space": 0x31, "delete": 0x33, "escape": 0x35,
        "fn": 0x3F, "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E
    ]
}

func loadConfig(path: String) -> AppConfig {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else {
        return .fallback
    }

    do {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AppConfig.self, from: data)
    } catch {
        fputs("Failed to load config \(path): \(error)\n", stderr)
        exit(1)
    }
}

func saveConfig(_ config: AppConfig, path: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(config)
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

func printUsage() {
    print("""
    Usage:
      atv-remote-mapper [--gui] [--config config.json]
      atv-remote-mapper --service [--config config.json] [--learn] [--all-devices]
      atv-remote-mapper --wizard config.json [--all-devices]
      atv-remote-mapper --backend gamecontroller --wizard config.json
      atv-remote-mapper --request-permissions
      atv-remote-mapper --test-tv-input [--config config.json]

    Actions in config.json:
      {"type":"key","key":"up"}
      {"type":"mouseMove","dx":0,"dy":-60}
      {"type":"mouseClick","button":"left"}
      {"type":"mouseBack"}
      {"type":"scroll","wheel":4}
      {"type":"media","media":"volumeUp"}
      {"type":"cecStandby"}
      {"type":"cecPowerToggle"}
      {"type":"cecInputToggle"}
      {"type":"tvNetworkInputToggle"}
    """)
}

func requestRuntimePermissions(prompt: Bool) {
    let axOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
    if !AXIsProcessTrustedWithOptions(axOptions) {
        print("Accessibility permission is required for keyboard and mouse output.")
    }

    #if os(macOS)
    if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
        print("Input Monitoring permission is required for HID remote input.")
        if prompt {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
    }
    #endif
}


final class MapperControlApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var workspace: MapperWorkspace!
    private var touchEnabledButton: NSSwitch?
    private var invertXButton: NSSwitch?
    private var invertYButton: NSSwitch?
    private var sensitivityField: ValueSlider?
    private var wheelField: ValueSlider?
    private var tvAddressField: NSTextField?
    private var passwordDestinationPopup: NSPopUpButton?
    private var volumeControlPopup: NSPopUpButton?
    private var controllerEnabledButton: NSSwitch?
    private var controllerInvertYButton: NSSwitch?
    private var controllerSpeedField: ValueSlider?
    private var controllerPrecisionSpeedField: ValueSlider?
    private var controllerScrollSpeedField: ValueSlider?
    private var controllerDeadZoneField: ValueSlider?
    private var remoteEditor: MappingEditor!
    private var controllerEditor: MappingEditor!
    private var serviceProcess: Process?
    private var expectedServiceStop = false
    private let configPath: String

    init(configPath: String) {
        self.configPath = configPath
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconName = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let iconURL = Bundle.main.url(forResource: iconName, withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        NSApp.setActivationPolicy(.regular)
        buildWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshStatus()
        DispatchQueue.main.async { [weak self] in
            self?.startService()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopService()
    }

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.center()
        window.title = "Remote Mapper"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 1080, height: 700)
        window.isReleasedWhenClosed = false
        window.delegate = self

        workspace = MapperWorkspace(frame: NSRect(x: 0, y: 0, width: 1180, height: 780))
        workspace.onStart = { [weak self] in self?.startClicked() }
        workspace.onStop = { [weak self] in self?.stopClicked() }
        workspace.onRestart = { [weak self] in self?.restartClicked() }
        workspace.onPermissions = { [weak self] in self?.permissionClicked() }
        workspace.onJSON = { [weak self] in self?.openConfigClicked() }
        workspace.onQuit = { [weak self] in self?.quitClicked() }
        workspace.onSave = { [weak self] in self?.saveConfigClicked() }
        window.contentView = workspace
        buildSettings()
        workspace.navigate(to: .overview)
        buildMenu()
    }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Remote Mapper")
        let settings = NSMenuItem(title: "遥控器设置…", action: #selector(configClicked), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Remote Mapper", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 Remote Mapper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let file = NSMenu(title: "文件")
        let save = NSMenuItem(title: "保存配置", action: #selector(saveConfigClicked), keyEquivalent: "s")
        save.target = self
        file.addItem(save)
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = file
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        for (title, action, key) in [("剪切", #selector(NSText.cut(_:)), "x"),
                                     ("复制", #selector(NSText.copy(_:)), "c"),
                                     ("粘贴", #selector(NSText.paste(_:)), "v"),
                                     ("全选", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        editItem.submenu = edit
        main.addItem(editItem)
        let viewItem = NSMenuItem()
        let view = NSMenu(title: "显示")
        for page in WorkspacePage.allCases {
            let item = NSMenuItem(title: page.title, action: #selector(navigateMenuClicked(_:)), keyEquivalent: String(page.rawValue + 1))
            item.tag = page.rawValue
            item.target = self
            view.addItem(item)
        }
        viewItem.submenu = view
        main.addItem(viewItem)
        NSApp.mainMenu = main
    }

    @objc private func navigateMenuClicked(_ sender: NSMenuItem) {
        guard let page = WorkspacePage(rawValue: sender.tag) else { return }
        workspace.navigate(to: page)
        window.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    @objc private func startClicked() {
        startService()
    }

    @objc private func stopClicked() {
        stopService()
    }

    @objc private func restartClicked() {
        guard let process = serviceProcess, process.isRunning else {
            startService()
            return
        }
        expectedServiceStop = true
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.serviceProcess = nil
                self.expectedServiceStop = false
                self.appendLog("映射服务已停止，正在重新启动。")
                self.startService()
            }
        }
        process.terminate()
    }

    @objc private func permissionClicked() {
        requestRuntimePermissions(prompt: true)
        appendLog("已触发权限检查。若系统设置打开，请确认 ATVRemoteMapper 的辅助功能和输入监控权限。")
    }

    @objc private func configClicked() {
        workspace.navigate(to: .remote)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func openConfigClicked() {
        NSWorkspace.shared.open(URL(fileURLWithPath: configPath))
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }

    private func startService() {
        guard serviceProcess?.isRunning != true else {
            appendLog("映射已经在运行。")
            return
        }
        guard hasRuntimePermissions() else {
            appendLog("启动被系统权限拦截：请给 ATVRemoteMapper 开启辅助功能和输入监控权限。")
            requestRuntimePermissions(prompt: true)
            openPrivacySettings()
            refreshStatus()
            return
        }

        let executable = URL(fileURLWithPath: CommandLine.arguments[0])
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--service", "--config", configPath]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                self?.appendLog(text.trimmingCharacters(in: .newlines))
            }
        }

        process.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                if self?.expectedServiceStop == true || finished.terminationStatus == 15 {
                    self?.appendLog("映射服务已停止。")
                } else {
                    self?.appendLog("映射进程异常退出，状态码：\(finished.terminationStatus)")
                }
                self?.expectedServiceStop = false
                self?.serviceProcess = nil
                self?.refreshStatus()
            }
        }

        do {
            try process.run()
            serviceProcess = process
            appendLog("已启动映射服务。配置：\(configPath)")
            refreshStatus()
        } catch {
            appendLog("启动失败：\(error)")
            refreshStatus()
        }
    }

    private func stopService() {
        guard let process = serviceProcess else {
            refreshStatus()
            return
        }
        if process.isRunning {
            expectedServiceStop = true
            process.terminate()
        } else {
            expectedServiceStop = false
        }
        serviceProcess = nil
        refreshStatus()
    }

    private func refreshStatus() {
        workspace?.updateService(running: serviceProcess?.isRunning == true, permissionsGranted: hasRuntimePermissions())
    }

    private func appendLog(_ text: String) {
        guard !text.isEmpty else { return }
        workspace?.appendLog(text)
    }

    private func buildSettings() {
        let config = loadConfig(path: configPath)
        workspace.updateConfiguration(config)

        touchEnabledButton = toggle(config.effectiveTouchMouse.enabled)
        remoteEditor = MappingEditor(remote: true, config: config)
        controllerEditor = MappingEditor(remote: false, config: config)
        invertXButton = toggle(config.effectiveTouchMouse.invertX)
        invertYButton = toggle(config.effectiveTouchMouse.invertY)
        sensitivityField = ValueSlider(config.effectiveTouchMouse.fullSwipePixels, range: 50...3000, label: "指针灵敏度")
        wheelField = ValueSlider(Double(config.wheelStep), range: 1...50, label: "滚动步长")
        tvAddressField = textField(config.tvNetwork?.address ?? "")
        tvAddressField?.placeholderString = "192.168.1.100:5555"
        let passwordDestination = NSPopUpButton()
        for destination in QuickPasswordDestination.allCases {
            passwordDestination.addItem(withTitle: destination.title)
            passwordDestination.lastItem?.representedObject = destination.rawValue
        }
        passwordDestination.select(passwordDestination.itemArray.first {
            $0.representedObject as? String == (config.quickPasswordDestination ?? .both).rawValue
        })
        passwordDestinationPopup = passwordDestination
        let volumeModes: [(VolumeControlMode, String)] = [(.system, "macOS 系统音量"), (.automatic, "自动（HDMI 时控制电视）"), (.hdmiCEC, "电视音量（HDMI-CEC）")]
        let volumePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for (mode, title) in volumeModes {
            volumePopup.addItem(withTitle: title)
            volumePopup.lastItem?.representedObject = mode.rawValue
            if mode == config.effectiveVolumeControl { volumePopup.select(volumePopup.lastItem) }
        }
        volumeControlPopup = volumePopup

        let controllerConfig = config.effectiveGameController
        controllerEnabledButton = toggle(controllerConfig.enabled)
        controllerInvertYButton = toggle(controllerConfig.invertY)
        controllerSpeedField = ValueSlider(controllerConfig.mouseSpeed, range: 1...60, label: "指针速度")
        controllerPrecisionSpeedField = ValueSlider(controllerConfig.effectivePrecisionMouseSpeed, range: 1...30, label: "LT 精细速度")
        controllerScrollSpeedField = ValueSlider(controllerConfig.effectiveRightStickScrollSpeed, range: 1...120, label: "滚动速度")
        controllerDeadZoneField = ValueSlider(controllerConfig.deadZone * 100, range: 0...90, label: "摇杆死区")
        for slider in [sensitivityField, wheelField, controllerSpeedField, controllerPrecisionSpeedField, controllerScrollSpeedField, controllerDeadZoneField] {
            slider?.onChange = { [weak self] in self?.workspace.markOptionsChanged() }
        }
        for control in [volumePopup, passwordDestination] {
            control.target = self
            control.action = #selector(optionsChanged)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(optionsChanged), name: NSControl.textDidChangeNotification, object: tvAddressField)
        let leftStickRole = NSTextField(labelWithString: "移动鼠标")
        leftStickRole.textColor = .secondaryLabelColor
        let rightStickRole = NSTextField(labelWithString: "垂直滚动")
        rightStickRole.textColor = .secondaryLabelColor

        let touchSection = SettingsForm.section(title: "指针与滚动", rows: [
            SettingsForm.row(title: "触摸板鼠标", control: touchEnabledButton!),
            SettingsForm.row(title: "指针灵敏度（像素）", control: sensitivityField!),
            SettingsForm.row(title: "滚动步长（行）", control: wheelField!)
        ])
        let axes = SettingsForm.section(title: "滑动方向", rows: [
            SettingsForm.row(title: "左右反向", control: invertXButton!),
            SettingsForm.row(title: "上下反向", control: invertYButton!)
        ])
        let controllerMouseSection = SettingsForm.section(
            title: "摇杆与鼠标",
            rows: [
                SettingsForm.row(title: "手柄输入", control: controllerEnabledButton!),
                SettingsForm.row(title: "左摇杆", control: leftStickRole),
                SettingsForm.row(title: "指针速度", control: controllerSpeedField!),
                SettingsForm.row(title: "LT 精细速度", control: controllerPrecisionSpeedField!),
                SettingsForm.row(title: "右摇杆", control: rightStickRole),
                SettingsForm.row(title: "滚动速度", control: controllerScrollSpeedField!),
                SettingsForm.row(title: "摇杆死区（%）", control: controllerDeadZoneField!),
                SettingsForm.row(title: "反转纵向", control: controllerInvertYButton!)
            ]
        )

        workspace.installSettings(
            remote: [("按键映射", [remoteEditor]),
                     ("触摸与滚动", [touchSection, axes]),
                     ("电视与音量", [SettingsForm.section(title: "电视控制", rows: [
                        SettingsForm.row(title: "音量控制", control: volumePopup)
                     ])]),
                     ("快捷密码", [SettingsForm.section(title: "快捷输入", rows: [
                        SettingsForm.row(title: "适用位置", control: passwordDestination)
                     ]), SettingsForm.section(title: "密码", rows: [QuickPasswordSettingsView()])])],
            controller: [("按键映射", [controllerEditor]), ("摇杆与鼠标", [controllerMouseSection])]
        )
    }

    @objc private func optionsChanged() { workspace.markOptionsChanged() }
    @objc private func saveConfigClicked() {
        window.makeFirstResponder(nil)
        do {
            var config = loadConfig(path: configPath)
            if workspace.optionsChanged {
                let address = (tvAddressField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if address.isEmpty {
                    config.tvNetwork = nil
                } else {
                    let network = TVNetworkConfiguration(address: address, expectedModel: config.tvNetwork?.expectedModel ?? "MiTV-MFFU0")
                    _ = try network.endpoint()
                    config.tvNetwork = network
                }
                config.touchMouse = TouchMouseConfig(
                    enabled: touchEnabledButton?.state == .on,
                    fullSwipePixels: max(50, sensitivityField?.doubleValue ?? config.effectiveTouchMouse.fullSwipePixels),
                    minDelta: config.effectiveTouchMouse.minDelta,
                    idleResetSeconds: config.effectiveTouchMouse.idleResetSeconds,
                    invertX: invertXButton?.state == .on,
                    invertY: invertYButton?.state == .on
                )
                config.wheelStep = max(1, Int(wheelField?.doubleValue ?? Double(config.wheelStep)))
                config.volumeControl = volumeControlPopup?.selectedItem?.representedObject as? String ?? config.volumeControl
                config.quickPasswordDestination = (passwordDestinationPopup?.selectedItem?.representedObject as? String)
                    .flatMap(QuickPasswordDestination.init(rawValue:)) ?? .both
                config.gameController = GameControllerConfig(
                    enabled: controllerEnabledButton?.state == .on,
                    mouseStick: config.effectiveGameController.mouseStick,
                    mouseSpeed: max(1, controllerSpeedField?.doubleValue ?? config.effectiveGameController.mouseSpeed),
                    deadZone: min(0.9, max(0, (controllerDeadZoneField?.doubleValue ?? config.effectiveGameController.deadZone * 100) / 100)),
                    invertY: controllerInvertYButton?.state == .on,
                    rightStickScrollSpeed: max(1, controllerScrollSpeedField?.doubleValue ?? config.effectiveGameController.effectiveRightStickScrollSpeed),
                    precisionMouseSpeed: max(1, controllerPrecisionSpeedField?.doubleValue ?? config.effectiveGameController.effectivePrecisionMouseSpeed)
                )
            }
            remoteEditor.draft.apply(to: &config)
            controllerEditor.draft.apply(to: &config)
            try saveConfig(config, path: configPath)
            workspace.updateConfiguration(config)
            workspace.showSaveResult("已保存 · " + DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short))
            appendLog("已保存配置：\(configPath)")
            if serviceProcess?.isRunning == true {
                restartClicked()
            }
        } catch {
            workspace.showSaveResult("保存失败：\(error.localizedDescription)", failed: true)
            appendLog("保存配置失败：\(error)")
        }
    }


    private func toggle(_ on: Bool) -> NSSwitch {
        let control = NSSwitch()
        control.state = on ? .on : .off
        control.target = self
        control.action = #selector(optionsChanged)
        return control
    }

    private func textField(_ value: String) -> NSTextField {
        let field = NSTextField(string: value)
        field.bezelStyle = .roundedBezel
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.alignment = .center
        return field
    }

}
func hasRuntimePermissions() -> Bool {
    let axTrusted = AXIsProcessTrusted()
    #if os(macOS)
    let hidTrusted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    return axTrusted && hidTrusted
    #else
    return axTrusted
    #endif
}

func openPrivacySettings() {
    let urls = [
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
    ]
    for value in urls {
        if let url = URL(string: value) {
            NSWorkspace.shared.open(url)
        }
    }
}

func defaultConfigPath() -> String {
    let supportURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ATVRemoteMapper", isDirectory: true)
    let configURL = supportURL.appendingPathComponent("config.json")
    if !FileManager.default.fileExists(atPath: configURL.path) {
        do {
            try FileManager.default.createDirectory(at: supportURL, withIntermediateDirectories: true)
            if let bundled = Bundle.main.url(forResource: "DefaultConfig", withExtension: "json") {
                try FileManager.default.copyItem(at: bundled, to: configURL)
            } else {
                try saveConfig(.fallback, path: configURL.path)
            }
        } catch {
            fputs("Failed to create default config \(configURL.path): \(error)\n", stderr)
        }
    }
    return configURL.path
}

func runGUI(configPath: String) {
    setbuf(stdout, nil)
    setbuf(stderr, nil)
    let app = NSApplication.shared
    let delegate = MapperControlApp(configPath: configPath)
    app.delegate = delegate
    app.run()
}

setbuf(stdout, nil)
setbuf(stderr, nil)

let args = CommandLine.arguments.dropFirst()
var configPath = defaultConfigPath()
var learnMode = false
var wizardOutputPath: String?
var allDevices = false
var backend = "hid"
var promptForPermissions = false
var serviceMode = false
var forceGUI = false
var testTVInput = false

var iterator = args.makeIterator()
while let arg = iterator.next() {
    switch arg {
    case "--service":
        serviceMode = true
    case "--gui":
        forceGUI = true
    case "--test-tv-input":
        testTVInput = true
    case "--config":
        guard let next = iterator.next() else {
            fputs("--config requires a path\n", stderr)
            exit(2)
        }
        configPath = next
    case "--learn":
        learnMode = true
    case "--wizard":
        guard let next = iterator.next() else {
            fputs("--wizard requires an output config path\n", stderr)
            exit(2)
        }
        wizardOutputPath = next
        learnMode = false
    case "--all-devices":
        allDevices = true
    case "--backend":
        guard let next = iterator.next() else {
            fputs("--backend requires hid or gamecontroller\n", stderr)
            exit(2)
        }
        backend = next
    case "--request-permissions":
        promptForPermissions = true
    case "--help", "-h":
        printUsage()
        exit(0)
    default:
        fputs("Unknown argument: \(arg)\n", stderr)
        printUsage()
        exit(2)
    }
}

if testTVInput {
    do {
        guard let network = loadConfig(path: configPath).tvNetwork else { throw TVNetworkInputError.invalidAddress }
        let result = try TVNetworkInputSwitcher(adb: TVADBClient.bundled()).toggle(network)
        print("电视网络测试：\(TVNetworkInputSwitcher.transitionLabel(from: result.from, to: result.to))，实际输入会话已确认。")
        exit(0)
    } catch {
        fputs("电视网络测试：\(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

if forceGUI || (!serviceMode && !learnMode && wizardOutputPath == nil && !promptForPermissions && backend == "hid") {
    runGUI(configPath: configPath)
    exit(0)
}

if serviceMode {
    NSApplication.shared.setActivationPolicy(.prohibited)
    guard acquireServiceLock() else {
        fputs("映射服务已在运行，忽略重复启动。\n", stderr)
        exit(0)
    }
}

requestRuntimePermissions(prompt: promptForPermissions)

let config = loadConfig(path: configPath)
if backend == "gamecontroller" {
    let mapper = GameControllerMapper(config: config, wizardOutputPath: wizardOutputPath)
    mapper.run()
} else {
    let controllerMapper = serviceMode ? GameControllerMapper(config: config, wizardOutputPath: nil) : nil
    controllerMapper?.start()
    let mapper = RemoteMapper(config: config, learnMode: learnMode, wizardOutputPath: wizardOutputPath, acceptAllDevices: allDevices)
    mapper.run()
}
