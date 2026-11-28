import AppKit

// Coast runs as two processes from the same executable.
//
//   * The menu bar app (no arguments): the icon, the menu, the settings file, the single-instance lock.
//   * The engine (`--engine`), started by the app: the event tap, multitouch contact detection, the
//     launcher and the glide.
//
// The app sends one line per change on the engine's stdin: "enabled 0|1", "haptics 0|1",
// "hapticstrength <x>", "hapticstep <x>", "hapticcurve <name>", "previewhaptic", "previewcurve",
// "friction <x>", "minspeed <x>".

/// Engine process entry point. Never returns.
func runEngineProcess() -> Never {
    signal(SIGPIPE, SIG_IGN)
    Settings.shared.persist = false
    Settings.shared.load()
    let activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Coast animates the cursor after a flick")
    let ok = Engine.shared.start()
    log("engine process \(getpid()) started (parent \(getppid()))")
    print(ok ? "ready 1" : "ready 0")
    fflush(stdout)

    let reader = Thread {
        while let line = readLine() {
            let parts = line.split(separator: " ")
            guard let cmd = parts.first else { continue }
            let value = parts.count > 1 ? String(parts[1]) : ""
            DispatchQueue.main.async {
                switch cmd {
                case "enabled":        Engine.shared.setEnabled(value == "1")
                case "haptics":        Settings.shared.haptics = (value == "1")
                case "hapticstrength": if let v = Double(value) { Settings.shared.hapticStrength = v }
                case "hapticstep":     if let v = Double(value) { Settings.shared.hapticStepPx = v }
                case "hapticcurve":    if let c = DetentCurve(rawValue: value) { Settings.shared.hapticCurve = c }
                case "previewhaptic":  Engine.shared.multitouch.preview()
                case "previewcurve":   Engine.shared.multitouch.previewCurve()
                case "friction":       if let v = Double(value) { Settings.shared.friction = v }
                case "minspeed":       if let v = Double(value) { Settings.shared.minLaunchSpeed = v }
                default: break
                }
            }
        }
        Engine.shared.stop()
        exit(0)
    }
    reader.name = "Coast engine stdin"
    reader.start()
    withExtendedLifetime(activity) { CFRunLoopRun() }
    exit(0)
}

/// The app's handle on the engine process: starts it, restarts it if it dies, sends it settings.
final class EngineHost {
    var onStatus: ((Bool) -> Void)?
    private var process: Process?
    private var input: FileHandle?
    private var stopping = false
    private var restarts: [Date] = []

    func start() {
        signal(SIGPIPE, SIG_IGN)
        launch()
    }

    private func launch() {
        guard !stopping, let exe = Bundle.main.executablePath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["--engine"]
        let toEngine = Pipe(), fromEngine = Pipe()
        p.standardInput = toEngine
        p.standardOutput = fromEngine
        fromEngine.fileHandleForReading.readabilityHandler = { [weak self] h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            for line in text.split(separator: "\n") {
                if line == "ready 1" || line == "ready 0" {
                    let ok = line == "ready 1"
                    DispatchQueue.main.async { self?.onStatus?(ok) }
                } else {
                    print(line)
                }
            }
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async { self?.engineExited(status: proc.terminationStatus) }
        }
        do {
            try p.run()
        } catch {
            log("could not start the engine: \(error)")
            return
        }
        process = p
        input = toEngine.fileHandleForWriting
        log("started engine process \(p.processIdentifier)")
        sendSettings()
    }

    private func engineExited(status: Int32) {
        input = nil
        process = nil
        guard !stopping else { return }
        let now = Date()
        restarts = restarts.filter { now.timeIntervalSince($0) < 60 } + [now]
        let delay = restarts.count > 3 ? 10.0 : 0.5
        log("engine exited (\(status)); restarting in \(delay)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.launch() }
    }

    /// Sends the current settings (after any change, and to a freshly started engine).
    func sendSettings() {
        let s = Settings.shared
        send("enabled \(s.enabled ? 1 : 0)")
        send("haptics \(s.haptics ? 1 : 0)")
        send("hapticstrength \(s.hapticStrength)")
        send("hapticstep \(s.hapticStepPx)")
        send("hapticcurve \(s.hapticCurve.rawValue)")
        send("friction \(s.friction)")
        send("minspeed \(s.minLaunchSpeed)")
    }

    /// Triggers a single sample detent tick on the trackpad while adjusting haptic sliders.
    func previewHaptic() {
        send("previewhaptic")
    }

    /// Triggers a 3-tick decelerating preview burst demonstrating the active detent curve.
    func previewCurve() {
        send("previewcurve")
    }

    private func send(_ line: String) {
        try? input?.write(contentsOf: Data((line + "\n").utf8))
    }

    func stop() {
        stopping = true
        try? input?.close()
        process?.terminate()
    }
}
