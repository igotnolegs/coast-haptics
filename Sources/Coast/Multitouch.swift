import Foundation
import CoreFoundation

/// int callback(MTDeviceRef device, Finger *data, int nFingers, double timestamp, int frame)
typealias MTContactCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

private let contactCallback: MTContactCallback = { _, _, fingers, _, _ in
    Engine.shared.contactFrame(fingers: Int(fingers))
    return 0
}

final class Multitouch {
    private typealias CreateList = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias Register = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    private typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    private typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Void
    private typealias FamilyID = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>) -> Int32

    private typealias GetDeviceID = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias ActuatorCreate = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
    private typealias ActuatorOpen = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias ActuatorClose = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias ActuationCreate = @convention(c) (CFDictionary, Int32) -> UnsafeMutableRawPointer?
    private typealias ActuationActuate = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, Int32, Float, Int32) -> Int32

    private var createList: CreateList?
    private var register: Register?
    private var start: Start?
    private var stop: Stop?
    private var familyID: FamilyID?

    private var getDeviceID: GetDeviceID?
    private var actuatorCreate: ActuatorCreate?
    private var actuatorOpen: ActuatorOpen?
    private var actuatorClose: ActuatorClose?
    private var actuationCreate: ActuationCreate?
    private var actuationActuate: ActuationActuate?

    private var devices: [UnsafeMutableRawPointer] = []   // touched only on the main thread
    private var actuators: [UnsafeMutableRawPointer] = [] // guarded by actuatorLock
    private let actuatorLock = NSLock()
    private let hapticQueue = DispatchQueue(label: "com.igotnolegs.coast-haptics.haptics", qos: .userInteractive)
    private var lastTickTime = 0.0
    private var lastPreviewTime = 0.0

    /// Contact detection came up at launch (at least one trackpad).
    private(set) var active = false

    func open() -> Bool {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW),
              let c = dlsym(h, "MTDeviceCreateList"), let r = dlsym(h, "MTRegisterContactFrameCallback"),
              let s = dlsym(h, "MTDeviceStart"), let t = dlsym(h, "MTDeviceStop") else { return false }
        createList = unsafeBitCast(c, to: CreateList.self)
        register = unsafeBitCast(r, to: Register.self)
        start = unsafeBitCast(s, to: Start.self)
        stop = unsafeBitCast(t, to: Stop.self)
        familyID = dlsym(h, "MTDeviceGetFamilyID").map { unsafeBitCast($0, to: FamilyID.self) }

        // Optional actuator symbols (missing on pre-Force-Touch Macs; fails open so coasting still works)
        getDeviceID = dlsym(h, "MTDeviceGetDeviceID").map { unsafeBitCast($0, to: GetDeviceID.self) }
        actuatorCreate = dlsym(h, "MTActuatorCreateFromDeviceID").map { unsafeBitCast($0, to: ActuatorCreate.self) }
        actuatorOpen = dlsym(h, "MTActuatorOpen").map { unsafeBitCast($0, to: ActuatorOpen.self) }
        actuatorClose = dlsym(h, "MTActuatorClose").map { unsafeBitCast($0, to: ActuatorClose.self) }
        actuationCreate = dlsym(h, "MTActuationCreateFromDictionary").map { unsafeBitCast($0, to: ActuationCreate.self) }
        actuationActuate = dlsym(h, "MTActuationActuate").map { unsafeBitCast($0, to: ActuationActuate.self) }

        devices = openDevices()
        active = !devices.isEmpty
        log("multitouch: \(devices.count) trackpad(s), \(actuatorLock.withLock { actuators.count }) actuator(s)")
        return active
    }

    func restart() {
        guard active, let stop else { return }
        for d in devices { stop(d) }
        devices = []
        actuatorLock.withLock {
            if let actuatorClose {
                for a in actuators { _ = actuatorClose(a) }
            }
            actuators = []
        }
        usleep(50_000)
        devices = openDevices()
        log("rebuilt multitouch -> \(devices.count) device(s)")
    }

    private func openDevices() -> [UnsafeMutableRawPointer] {
        guard let createList, let register, let start, let raw = createList() else { return [] }
        let list = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue()
        var out: [UnsafeMutableRawPointer] = []
        var openedActuators: [UnsafeMutableRawPointer] = []

        for i in 0..<CFArrayGetCount(list) {
            guard let item = CFArrayGetValueAtIndex(list, i) else { continue }
            let device = UnsafeMutableRawPointer(mutating: item)
            if isMagicMouse(device) { log("skipping Magic Mouse multitouch device"); continue }
            register(device, contactCallback)
            start(device, 0)
            out.append(device)

            if let getDeviceID, let actuatorCreate, let actuatorOpen {
                var id: UInt64 = 0
                if getDeviceID(device, &id) == 0,
                   let act = actuatorCreate(id),
                   actuatorOpen(act) == 0 {
                    openedActuators.append(act)
                }
            }
        }
        actuatorLock.withLock { actuators = openedActuators }
        return out
    }

    private func isMagicMouse(_ device: UnsafeMutableRawPointer) -> Bool {
        guard let familyID else { return false }
        var family: Int32 = -1
        return familyID(device, &family) == 0 && Tune.mtMouseFamilies.contains(family)
    }

    // MARK: - Steam-style trackball detents

    /// Fires one detent click scaled to current pointer speed (px/sec). Safe to call from RT threads.
    func tick(speedPxPerSec: Double, gain: Float = 1.0) {
        guard Settings.shared.haptics else { return }
        let now = Clock.now()
        guard now - lastTickTime >= Tune.hapticMinInterval else { return }
        lastTickTime = now

        let norm = Float(min(max(speedPxPerSec / 3500.0, 0.0), 1.0))
        let baseHz = Double(155.0 + norm * 95.0)
        let master = Float(Settings.shared.hapticStrength)
        let level = min(1.0, max(0.0, (0.28 + norm * 0.52) * gain * master))

        hapticQueue.async { [weak self] in
            self?.fire(tones: [(baseHz, 0.72), (baseHz * 2.4, 0.28)], durationMS: 3.8, level: level)
        }
    }

    /// Fires a weighted low-frequency thud when catching a spinning cursor with a finger.
    /// Uses a perceptual floor + power boost so low haptic strength settings still feel solid.
    func brakeThud(speedPxPerSec: Double) {
        guard Settings.shared.haptics else { return }
        let norm = Float(min(max(speedPxPerSec / 3000.0, 0.0), 1.0))
        guard norm > 0.06 else { return }

        let master = Float(max(Settings.shared.hapticStrength, 0.0))
        let boostedMaster = max(0.38, pow(master, 0.45))
        let level = min(1.0, max(0.32, (0.50 + norm * 0.50) * boostedMaster))

        hapticQueue.async { [weak self] in
            self?.fire(tones: [(95.0, 0.88), (190.0, 0.12)], durationMS: 6.5, level: level)
        }
    }

    /// Fires a single sample detent tick while adjusting haptic sliders.
    func preview() {
        guard Settings.shared.haptics else { return }
        let now = Clock.now()
        guard now - lastPreviewTime >= 0.045 else { return }
        lastPreviewTime = now

        let master = Float(Settings.shared.hapticStrength)
        let level = min(1.0, max(0.0, 0.55 * master))
        hapticQueue.async { [weak self] in
            self?.fire(tones: [(205.0, 0.72), (492.0, 0.28)], durationMS: 3.8, level: level)
        }
    }

    /// Fires a 3-tick decelerating burst illustrating the selected DetentCurve.
    func previewCurve() {
        guard Settings.shared.haptics else { return }
        let now = Clock.now()
        guard now - lastPreviewTime >= 0.12 else { return }
        lastPreviewTime = now

        let curve = Settings.shared.hapticCurve
        let master = Float(Settings.shared.hapticStrength)
        let baseStep = Settings.shared.hapticStepPx

        // Simulate 3 decelerating flick speeds (3200 -> 1500 -> 450 px/s) scaled by curve spacing
        let speeds = [3200.0, 1500.0, 450.0]
        var delay = 0.0
        for (i, speed) in speeds.enumerated() {
            if i > 0 {
                let effStep = curve.effectiveStep(baseStep, speedPxPerSec: speed)
                delay += min(max((effStep / speed) * 2.2, 0.025), 0.14)
            }
            let norm = Float(min(max(speed / 3500.0, 0.0), 1.0))
            let baseHz = Double(155.0 + norm * 95.0)
            let level = min(1.0, max(0.0, (0.32 + norm * 0.50) * master))
            hapticQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.fire(tones: [(baseHz, 0.72), (baseHz * 2.4, 0.28)], durationMS: 3.8, level: level)
            }
        }
    }

    private func fire(tones: [(hz: Double, weight: Double)], durationMS: Double, level: Float) {
        guard let actuationCreate, let actuationActuate else { return }
        let sum = max(tones.reduce(0.0) { $0 + $1.weight }, 0.0001)
        let shape: [String: Any] = [
            "BaseWaveform": ["Type": "Gaussian", "Amplitude": 0.0, "DurationMS": durationMS],
            "Tones": tones.map {
                [
                    "Type": "Sine",
                    "Amplitude": $0.weight / sum,
                    "DurationMS": durationMS,
                    "DelayMS": 0.0,
                    "FrequencykHz": $0.hz / 1000.0
                ]
            }
        ]
        guard let actuation = actuationCreate(shape as CFDictionary, 0) else { return }
        actuatorLock.withLock {
            for actuator in actuators {
                _ = actuationActuate(actuation, actuator, 0, level, 0)
            }
        }
    }
}
