// Menu bar app: when netlog's latest speed test (speed.log) shows slow download,
// count down 30 s, then run new-mac.sh. "Dismiss" skips this test; "Do now" skips the wait.
import Cocoa
import ServiceManagement
import CoreWLAN
import CoreLocation

let dir = NSHomeDirectory() + "/netlog"
let slowMbps = 30.0 // Tests are bimodal: under 25 Mbps when throttled, over 100 otherwise.
let countdown = 30

/// Last speed test in speed.log: its "== time" header and download in Mbps.
/// nil while the test still runs, or if it failed.
func latest(_ log: String) -> (header: String, mbps: Double)? {
    guard let block = log.components(separatedBy: "== ").last,
          let header = block.split(separator: "\n").first,
          let line = block.split(separator: "\n").first(where: { $0.hasPrefix("Downlink capacity:") })
    else { return nil }
    let w = line.split(separator: " ")
    guard w.count >= 4, var v = Double(w[2]) else { return nil }
    switch w[3] { case "Gbps": v *= 1000; case "Kbps": v /= 1000; case "bps": v /= 1_000_000; default: break }
    return (String(header), v)
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, URLSessionDataDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var seen = ""
    var panel: NSPanel?
    var tick: Timer?
    var left = 0
    let label = NSTextField(labelWithString: "")
    var reset: Process?
    var session: URLSession?
    var got = 0
    var first = Date()
    var timers: [Timer] = []
    let auto = NSMenuItem(title: "Watch this network", action: #selector(toggleAuto), keyEquivalent: "")
    var snooze = Date.distantPast
    let location = CLLocationManager() // macOS shows the Wi-Fi name (SSID) only to apps with Location access

    func applicationDidFinishLaunching(_: Notification) {
        try? SMAppService.mainApp.register() // start at login
        location.requestWhenInUseAuthorization()
        let menu = NSMenu()
        menu.addItem(auto)
        menu.addItem(withTitle: "Reset now", action: #selector(doNow), keyEquivalent: "")
        menu.addItem(withTitle: "Open log", action: #selector(openLog), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        item.menu = menu
        // A test from before launch (e.g. before a reboot) is stale: show it, do not act on it.
        let t = read()
        seen = t?.header ?? ""
        item.button?.title = t.map { "↓\(Int($0.mbps))" } ?? "↓?"
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.check() }
        let every = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self, Date() > self.snooze, let n = self.network(), self.enabled.contains(n) else { return }
            self.checkNow(full: Date().timeIntervalSince(self.peakAt) >= 600)
        }
        RunLoop.main.add(every, forMode: .common)
    }

    func read() -> (header: String, mbps: Double)? {
        // shortcut: reads the whole log (~200 KB) every 30 s; read only the tail if it grows to many MB.
        (try? String(contentsOfFile: dir + "/speed.log", encoding: .utf8)).flatMap(latest)
    }

    func check() {
        guard let t = read(), t.header != seen else { return }
        seen = t.header
        if reset == nil { item.button?.title = "↓\(Int(t.mbps))" }
        if t.mbps < slowMbps && reset == nil && panel == nil { prompt(t.mbps) }
    }

    func prompt(_ mbps: Double) {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 110),
                        styleMask: [.titled], backing: .buffered, defer: false)
        p.title = "Slow internet: \(String(format: "%.1f", mbps)) Mbps down"
        p.level = .floating
        let dismiss = NSButton(title: "Dismiss", target: self, action: #selector(dismiss))
        dismiss.keyEquivalent = "\u{1b}"
        let now = NSButton(title: "Do now", target: self, action: #selector(doNow))
        now.keyEquivalent = "\r"
        let buttons = NSStackView(views: [dismiss, now])
        let stack = NSStackView(views: [label, buttons])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        p.contentView = stack
        p.center()
        panel = p
        left = countdown
        update()
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        NSSound.beep()
        let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.left -= 1
            self.left > 0 ? self.update() : self.doNow()
        }
        RunLoop.main.add(tick, forMode: .common) // keep counting while the menu is open
        self.tick = tick
    }

    func update() { label.stringValue = "Changing the Wi-Fi MAC address in \(left) s.\nWi-Fi drops for about 10–40 s." }

    func close() {
        tick?.invalidate(); tick = nil
        panel?.close(); panel = nil
    }

    // Without a pause, the next failed heartbeat 10 s later would ask again.
    @objc func dismiss() { close(); snooze = Date().addingTimeInterval(15 * 60) }

    @objc func doNow() {
        close()
        guard reset == nil else { return }
        let logPath = dir + "/app.log"
        if !FileManager.default.fileExists(atPath: logPath) { FileManager.default.createFile(atPath: logPath, contents: nil) }
        guard let log = FileHandle(forWritingAtPath: logPath) else { return }
        log.seekToEndOfFile()
        log.write("== \(Date()) reset\n".data(using: .utf8)!)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [dir + "/new-mac.sh"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = log
        p.standardError = log
        p.terminationHandler = { p in
            DispatchQueue.main.async {
                self.reset = nil
                self.item.button?.title = p.terminationStatus == 0 ? (self.read().map { "↓\(Int($0.mbps))" } ?? "↓?") : "reset failed"
            }
        }
        do { try p.run(); reset = p; item.button?.title = "resetting…" }
        catch { item.button?.title = "reset failed" }
    }

    // Clicking the menu bar item opens the menu and starts a quick check: download up to 50 MB,
    // show live Mbps. Over 50 Mbps: green, stop. Still under after 5 MB: yellow; 1 s later still under: red, reset countdown.
    func menuWillOpen(_: NSMenu) {
        let n = network()
        auto.isEnabled = n != nil
        auto.state = n.map(enabled.contains) == true ? .on : .off
        auto.title = "Watch " + (CWWiFiClient.shared().interface()?.ssid() ?? "this network")
        checkNow(full: false)
    }

    // Networks with auto-check on, by router MAC: macOS hides the Wi-Fi name (SSID) from apps without Location access.
    var enabled: [String] {
        get { UserDefaults.standard.stringArray(forKey: "networks") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "networks") }
    }

    @objc func toggleAuto() {
        guard let n = network() else { return }
        if enabled.contains(n) { enabled.removeAll { $0 == n } } else { enabled.append(n) }
    }

    /// Router MAC of the current network, same as new-mac.sh uses. nil when offline.
    func network() -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "ip=$(ipconfig getoption en0 router) && arp -n \"$ip\" | awk '$4 ~ /:/ {print $4; exit}'"]
        p.standardOutput = out
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    // Quick check (every 10 s): stop once over 50 Mbps, about 1 MB. Full check (on click, and every 10 min):
    // keep going until the rate stops climbing, about 15 MB, and keep that as the number in the menu bar.
    var full = false
    var peak: Double? // last full check's result
    var peakAt = Date.distantPast
    var peakText: String? { peak.map { String(format: "↓%.0f", $0) } }

    func checkNow(full: Bool) {
        guard session == nil, reset == nil, panel == nil else { return }
        got = 0
        first = Date()
        best = 0
        self.full = full
        let s = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
        session = s
        // Apple's networkQuality server: a 4 GB file; ask for the first 50 MB. Cloudflare rate-limits checks every 10 s (HTTP 429).
        var r = URLRequest(url: URL(string: "https://mensura.cdn-apple.com/api/v1/gm/large")!)
        r.setValue("bytes=0-49999999", forHTTPHeaderField: "Range")
        s.dataTask(with: r).resume()
        show(peakText ?? "↓…", .labelColor) // white: verifying
        after(30) { self.slow() } // no answer at all counts as slow
    }

    var samples: [(t: Date, got: Int)] = []
    var best = 0.0 // highest rate so far; over 0 once the check is green
    var climbAt = Date() // last time the rate rose 10 % above the previous high
    /// Rate over the last 0.3 s, once there is that much data; before that, since the first byte.
    /// The average since the first byte stays low on a fast line while TCP ramps up.
    var mbps: Double {
        let now = Date()
        let base = samples.last { now.timeIntervalSince($0.t) >= 0.3 } ?? (first, 0)
        return Double(got - base.got) * 8 / max(now.timeIntervalSince(base.t), 0.001) / 1e6
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        first = Date() // time from the first byte, so connection setup does not count
        samples = []
        // A server error says nothing about the line: show it grey, do not reset.
        if let h = response as? HTTPURLResponse, !(200...299).contains(h.statusCode) {
            got = 0
            timers.forEach { $0.invalidate() }; timers = []
            session?.invalidateAndCancel(); session = nil
            show("↓? \(h.statusCode)", .secondaryLabelColor)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard s === session else { return } // late data from a cancelled check
        let wasUnder5 = got < 5_000_000
        got += data.count
        samples.append((Date(), got))
        samples.removeAll { Date().timeIntervalSince($0.t) > 2 }
        let m = mbps
        // Under 1 MB the rate is noise: one early burst can look fast.
        if best > 0 || (got >= 1_000_000 && m > 50) {
            // Over 50 Mbps: a quick check passes here.
            if !full { finish(.systemGreen, peak ?? m); return }
            // Full check: keep going while TCP still ramps up, so the number is near the real speed.
            // Stop once the rate has not climbed 10 % for 0.15 s: about 15 MB on a 500 Mbps line.
            if m > best * 1.1 { climbAt = Date() }
            best = max(best, m)
            if Date().timeIntervalSince(climbAt) >= 0.15 { passFull(); return }
            show(String(format: "↓%.0f", m), .labelColor)
            return
        }
        if wasUnder5 && got >= 5_000_000 { after(1) { self.slow() } }
        got >= 5_000_000 ? show(String(format: "↓%.0f", m), .systemYellow) : show(peakText ?? String(format: "↓%.0f", m), .labelColor)
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError _: Error?) {
        guard s === session else { return }
        best > 0 ? passFull() : slow() // all 50 MB before the rate settled: still a pass
    }

    func passFull() {
        peak = best
        peakAt = Date()
        finish(.systemGreen, best)
    }

    func slow() {
        guard session != nil, best == 0 else { return }
        let m = mbps
        finish(.systemRed)
        prompt(m)
    }

    func finish(_ color: NSColor, _ value: Double? = nil) {
        let m = value ?? mbps
        timers.forEach { $0.invalidate() }; timers = []
        session?.invalidateAndCancel(); session = nil
        show(String(format: "↓%.0f", m), color)
    }

    func show(_ text: String, _ color: NSColor) {
        item.button?.attributedTitle = NSAttributedString(string: text, attributes: [.foregroundColor: color])
    }

    // .common mode: plain timers do not fire while the menu is open.
    func after(_ s: TimeInterval, _ f: @escaping () -> Void) {
        let t = Timer(timeInterval: s, repeats: false) { _ in f() }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    @objc func openLog() { NSWorkspace.shared.open(URL(fileURLWithPath: dir + "/app.log")) }
}

if CommandLine.arguments.dropFirst().first == "--test" {
    let log = "== 2026-12-21 19:32:37\n==== SUMMARY ====\nUplink capacity: 31.587 Mbps\nDownlink capacity: 18.752 Mbps\n"
    let t = latest(log)!
    assert(t.header == "2026-12-21 19:32:37" && t.mbps == 18.752)
    assert(latest(log + "== 2026-12-21 20:00:01\n") == nil) // test still running
    assert(latest("== x\nDownlink capacity: 1.2 Gbps\n")!.mbps == 1200)
    print("tests OK")
    exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
