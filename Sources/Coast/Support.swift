import Foundation
import Darwin

// MARK: - Fixed tunables

enum Tune {
    static let historyLen = 10          // recent samples kept for the velocity estimate
    static let velocityWindow = 0.05    // estimate release velocity from motion in this final window (s)
    static let staleSample = 0.08       // if the last motion is older than this at lift, don't fling
    static let launchPoll = 0.010       // launcher wakeup cadence while the pad is in use
    static let idlePoll = 0.25          // launcher wakeup cadence once the pad has gone idle
    static let padActive = 0.5          // "pad in use" = a real move event within this window
    static let minSpeed = 2.0           // px/frame below which the coast ends
    static let frameDT = 1.0 / 120.0    // animation tick rate
    static let coarseWait = 0.002       // the last part of each frame wait is a precise mach_wait_until
    static let tapHealth = 2.0          // how often to confirm the event tap is still enabled
    static let maxLaunchSpeed = 700.0   // px/frame ceiling; faster than any human flick -> a glitch
    static let mtStale = 0.25           // no multitouch frame within this while the pad is in use
    static let rtComputation = 0.0015   // real-time coast thread: CPU it may use each frame ...
    static let rtConstraint = 0.004     // ... and the window it must get that CPU within
    static let mtMouseFamilies: Set<Int32> = [112, 113]  // MTDeviceGetFamilyID values for Magic Mice
    static let mtSilentRebuild = 30.0   // min gap between rebuilds triggered by frame silence alone
    static let captureMinDelta = 1.0    // px/frame: delta motion below this never reads as "captured"
    static let capturePosRatio = 0.25   // captured = on-screen motion under this fraction of the delta motion
    static let syntheticTag: Int64 = 0x7242B411  // stamped on our own posted moves so the tap ignores them
    static let hapticStepPx = 180.0         // default cursor distance per detent click during coast
    static let hapticDragGain: Float = 0.45 // softer impulse while finger is on the glass
    static let hapticMinInterval = 0.009   // minimum seconds between ticks
}

let appName = "CoastHaptics"
let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"

// MARK: - Clocks

enum Clock {
    static let machToSec: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb.denom == 0 ? 1e-9 : Double(tb.numer) / Double(tb.denom) * 1e-9
    }()
    static func now() -> Double { Double(mach_absolute_time()) * machToSec }
    static func wall() -> Double { Date().timeIntervalSince1970 }
}

// MARK: - Debug log

let debugLogging = ProcessInfo.processInfo.environment["COAST_DEBUG"].map { !$0.isEmpty } ?? false
private let logPath = NSHomeDirectory() + "/.coast-haptics.log"
private let logLock = NSLock()
private let logTimeFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

func log(_ message: @autoclosure () -> String) {
    guard debugLogging else { return }
    logLock.lock(); defer { logLock.unlock() }
    let line = "\(logTimeFormat.string(from: Date())) \(message())\n"
    if let h = FileHandle(forWritingAtPath: logPath) {
        h.seekToEndOfFile(); h.write(Data(line.utf8)); h.closeFile()
    } else {
        FileManager.default.createFile(atPath: logPath, contents: Data(line.utf8))
    }
}

// MARK: - Signal (a threading.Event)

final class Signal {
    private let cond = NSCondition()
    private var flag = false

    func set() { cond.lock(); flag = true; cond.broadcast(); cond.unlock() }
    func clear() { cond.lock(); flag = false; cond.unlock() }
    var isSet: Bool { cond.lock(); defer { cond.unlock() }; return flag }

    @discardableResult func wait(_ timeout: Double) -> Bool {
        cond.lock(); defer { cond.unlock() }
        let until = Date(timeIntervalSinceNow: max(timeout, 0))
        while !flag { if !cond.wait(until: until) { break } }
        return flag
    }
}

// MARK: - Detent curve

enum DetentCurve: String, CaseIterable {
    case linear = "linear"
    case momentum = "momentum"
    case fineTail = "fine_tail"

    var title: String {
        switch self {
        case .linear:   return "Linear (Crisp)"
        case .momentum: return "Momentum (Weighted)"
        case .fineTail: return "Fine Tail (Progressive)"
        }
    }

    /// Returns effective detent pixel spacing for the current speed (px/sec).
    func effectiveStep(_ baseStep: Double, speedPxPerSec: Double) -> Double {
        let norm = min(max(speedPxPerSec / 3500.0, 0.0), 1.0)
        switch self {
        case .linear:
            return baseStep
        case .momentum:
            // Wider spacing at high flick speeds, tighter ratcheting as it slows down
            return baseStep * (1.0 + norm * 1.15)
        case .fineTail:
            // Smooth fast glide with dense micro-ticks right before stopping
            return baseStep * (0.65 + (norm * norm) * 1.65)
        }
    }
}

// MARK: - Settings

final class Settings {
    static let shared = Settings()
    /// False in the engine process: only the menu bar app writes the file.
    var persist = true

    static func friction(slider t: Double) -> Double { 1 - 1 / (5 * pow(10, t)) }
    static func slider(friction f: Double) -> Double { min(max(log10(1 / (1 - min(f, 0.999)) / 5), 0), 1) }

    static func minLaunchSpeed(slider t: Double) -> Double { 20 * pow(0.1, t) }
    static func slider(minLaunchSpeed s: Double) -> Double { min(max(log10(max(s, 0.01) / 20) / -1, 0), 1) }

    // Haptic strength: 0.15 (Light) to 1.35 (Strong; individual impulses remain clamped <= 1.0).
    static func hapticStrength(slider t: Double) -> Double { 0.15 + 1.20 * min(max(t, 0), 1) }
    static func slider(hapticStrength s: Double) -> Double { min(max((s - 0.15) / 1.20, 0), 1) }

    // Detent spacing: 85 px (Coarse) down to 18 px (Fine).
    static func hapticStepPx(slider t: Double) -> Double { 200.0 - 182.0 * min(max(t, 0), 1) }
    static func slider(hapticStepPx px: Double) -> Double { min(max((200.0 - px) / 182.0, 0), 1) }

    private let path = NSHomeDirectory() + "/.coast-haptics.json"
    private let legacyPaths = [NSHomeDirectory() + "/.trackball_inertia.json"]
    private let lock = NSLock()
    private var _enabled = true
    private var _haptics = true
    private var _hapticStrength = 1.0
    private var _hapticStepPx = Tune.hapticStepPx
    private var _hapticCurve: DetentCurve = .momentum
    private var _friction = Settings.friction(slider: 0.60)
    private var _minLaunchSpeed = Settings.minLaunchSpeed(slider: 0.70)

    var enabled: Bool { get { read { _enabled } } set { write { _enabled = newValue } } }
    var haptics: Bool { get { read { _haptics } } set { write { _haptics = newValue } } }
    var hapticStrength: Double { get { read { _hapticStrength } } set { write { _hapticStrength = newValue } } }
    var hapticStepPx: Double { get { read { _hapticStepPx } } set { write { _hapticStepPx = newValue } } }
    var hapticCurve: DetentCurve { get { read { _hapticCurve } } set { write { _hapticCurve = newValue } } }
    var friction: Double { get { read { _friction } } set { write { _friction = newValue } } }
    var minLaunchSpeed: Double { get { read { _minLaunchSpeed } } set { write { _minLaunchSpeed = newValue } } }

    private func read<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    private func write(_ body: () -> Void) { lock.lock(); body(); lock.unlock(); if persist { save() } }

    func load() {
        for p in [path] + legacyPaths {
            guard let data = FileManager.default.contents(atPath: p),
                  let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            lock.lock()
            if let v = dict["enabled"] as? Bool { _enabled = v }
            if let v = dict["haptics"] as? Bool { _haptics = v }
            if let v = (dict["haptic_strength"] as? NSNumber)?.doubleValue { _hapticStrength = v }
            if let v = (dict["haptic_step_px"] as? NSNumber)?.doubleValue { _hapticStepPx = v }
            if let raw = dict["haptic_curve"] as? String, let curve = DetentCurve(rawValue: raw) { _hapticCurve = curve }
            if let v = (dict["friction"] as? NSNumber)?.doubleValue { _friction = v }
            if let v = (dict["min_launch_speed"] as? NSNumber)?.doubleValue { _minLaunchSpeed = v }
            lock.unlock()
            if p != path { save() }
            return
        }
    }

    func save() {
        let dict: [String: Any] = read {
            [
                "enabled": _enabled,
                "haptics": _haptics,
                "haptic_strength": _hapticStrength,
                "haptic_step_px": _hapticStepPx,
                "haptic_curve": _hapticCurve.rawValue,
                "friction": _friction,
                "min_launch_speed": _minLaunchSpeed
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

// MARK: - Single instance

private var instanceLockFD: Int32 = -1

func acquireSingleInstanceLock() -> Bool {
    let fd = open(NSHomeDirectory() + "/.coast-haptics.lock", O_WRONLY | O_CREAT, 0o644)
    guard fd >= 0 else { return true }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return false }
    instanceLockFD = fd
    ftruncate(fd, 0)
    let pid = "\(getpid())"
    _ = pid.withCString { write(fd, $0, strlen($0)) }
    return true
}

// MARK: - Thread scheduling

func makeThreadRealtime() {
    func ticks(_ seconds: Double) -> UInt32 { UInt32(seconds / Clock.machToSec) }
    var policy = thread_time_constraint_policy_data_t(
        period: ticks(Tune.frameDT), computation: ticks(Tune.rtComputation),
        constraint: ticks(Tune.rtConstraint), preemptible: 1)
    let thread = mach_thread_self()
    let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
    let rc = withUnsafeMutablePointer(to: &policy) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            thread_policy_set(thread, thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
        }
    }
    mach_port_deallocate(mach_task_self_, thread)
    if rc != KERN_SUCCESS { log("real-time coast thread refused: \(rc)") }
}
