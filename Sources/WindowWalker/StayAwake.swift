import AppKit

/// Stay awake: `pmset -a disablesleep 1|0` (the Mac does not sleep, lid closed included).
/// The state is whatever `pmset -g` says (`SleepDisabled`), never a stored flag: Terminal or another tool may change it, and every panel open corrects the cell.
/// Permission: one sudoers drop-in with exactly two lines (see `installScript`), installed once through the system's own authentication sheet.
/// Every toggle after that is `sudo -n` (never prompts, never hangs). No polling, no timers.
enum StayAwakeSystem {
    static let sudoersPath = "/etc/sudoers.d/windowwalker-stayawake"
    private static let pmset = "/usr/bin/pmset", sudo = "/usr/bin/sudo"

    @discardableResult
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 10) -> (status: Int32, out: String) {
        let p = Process(), pipe = Pipe(), done = DispatchSemaphore(value: 0)
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return (-1, "") }
        if done.wait(timeout: .now() + timeout) == .timedOut { p.terminate(); return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    /// nil = `pmset -g` has no SleepDisabled line at all.
    static func readState() -> Bool? {
        let out = run(pmset, ["-g"]).out
        for line in out.split(separator: "\n") where line.contains("SleepDisabled") {
            return line.split(whereSeparator: { $0 == " " || $0 == "\t" }).last == "1"
        }
        return nil
    }
    /// Exit 0 = allowed. `-n` never asks for a password.
    static func hasPermission() -> Bool { run(sudo, ["-n", "-l", pmset, "-a", "disablesleep", "1"], timeout: 5).status == 0 }
    static func set(_ on: Bool, timeout: TimeInterval = 10) -> Bool { run(sudo, ["-n", pmset, "-a", "disablesleep", on ? "1" : "0"], timeout: timeout).status == 0 }

    /// The elevated install: two sudoers lines for this user only, validated with visudo before they are installed (fails closed).
    static func installScript(user: String) -> String? {
        guard user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return nil }
        let t = "\"$T\""
        return "T=$(/usr/bin/mktemp /tmp/ww-sudoers.XXXXXX) || exit 1; "
            + "printf '%s ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0\\n%s ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1\\n' '\(user)' '\(user)' > \(t); "
            + "if /usr/sbin/visudo -cf \(t) >/dev/null 2>&1; then /usr/bin/install -m 0440 -o root -g wheel \(t) \(sudoersPath); R=$?; else R=1; fi; "
            + "/bin/rm -f \(t); exit $R"
    }
    static let removeScript = "/bin/rm -f \(sudoersPath)"

    /// The system's authentication sheet (Touch ID where it offers it, else the password); the app never sees either.
    static func runElevated(_ script: String) -> Bool {
        var auth: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &auth) == errAuthorizationSuccess, let auth else { return false }
        defer { AuthorizationFree(auth, []) }
        // AuthorizationExecuteWithPrivileges is deprecated (and hidden from Swift), so it is looked up by name. RTLD_DEFAULT = -2.
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AuthorizationExecuteWithPrivileges") else { return false }
        typealias ExecFn = @convention(c) (AuthorizationRef, UnsafePointer<CChar>, AuthorizationFlags, UnsafePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?) -> OSStatus
        let exec = unsafeBitCast(sym, to: ExecFn.self)
        let sh = "/bin/sh"
        // The standard sheet (Touch ID where the Mac has it, else the password); the app never sees either.
        let granted: Bool = sh.withCString { cpath in
            "system.privilege.admin".withCString { name in
                var item = AuthorizationItem(name: name, valueLength: sh.utf8.count, value: UnsafeMutableRawPointer(mutating: cpath), flags: 0)
                return withUnsafeMutablePointer(to: &item) { ip in
                    var rights = AuthorizationRights(count: 1, items: ip)
                    return AuthorizationCopyRights(auth, &rights, nil, [.interactionAllowed, .extendRights, .preAuthorize], nil) == errAuthorizationSuccess
                }
            }
        }
        guard granted else { return false }   // cancelled or refused: nothing runs
        var pipe: UnsafeMutablePointer<FILE>?
        var args: [UnsafeMutablePointer<CChar>?] = [strdup("-c"), strdup("( \(script) ); echo WWRC:$?"), nil]
        defer { args.forEach { free($0) } }
        let status: OSStatus = args.withUnsafeMutableBufferPointer { buf in
            let argv = UnsafeRawPointer(buf.baseAddress!).assumingMemoryBound(to: UnsafeMutablePointer<CChar>?.self)
            return sh.withCString { exec(auth, $0, [], argv, &pipe) }
        }
        guard status == errAuthorizationSuccess, let pipe else { return false }
        var out = ""
        var line = [CChar](repeating: 0, count: 256)
        while fgets(&line, Int32(line.count), pipe) != nil { out += String(cString: line) }   // EOF = the script has finished
        fclose(pipe)
        return out.contains("WWRC:0")
    }
}

extension AppDelegate {
    /// Reads the real state off the main thread, then applies it (cell, buddy tint, status icon). Needs no permission.
    func readStayAwake(done: ((Bool?) -> Void)? = nil) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let s = StayAwakeSystem.readState()
            DispatchQueue.main.async { if let s { self?.applyStayAwakeState(s) }; done?(s) }
        }
    }

    private func applyStayAwakeState(_ on: Bool) {
        let changed = on != stayAwakeOn
        stayAwakeOn = on
        if !on { stayAwakeByUs = false; clearStayAwakeMarker() }
        walker.stayAwakeLook = on
        if changed { updateIcon() }
        panel.refreshLive()
    }

    private func stayAwakeToast(_ text: String) { panel.view?.toast(text) }

    /// The one entry point (the footer pill today; a Settings row or shortcut can share it).
    func setStayAwake(_ on: Bool) { stayAwakeStep(on, mayOfferSetup: true) }

    private func stayAwakeStep(_ on: Bool, mayOfferSetup: Bool) {
        guard !stayAwakeBusy else { return }
        stayAwakeBusy = true
        let cached = stayAwakePermitted
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var allowed = cached || StayAwakeSystem.hasPermission()
            var ok = false
            if allowed { ok = StayAwakeSystem.set(on); if !ok { allowed = false } }
            let state = ok ? StayAwakeSystem.readState() : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.stayAwakeBusy = false
                self.stayAwakePermitted = allowed
                if !allowed { if mayOfferSetup { self.offerStayAwakeSetup(then: on) }; return }
                if let state { self.applyStayAwakeState(state) }
                if ok, state == on {
                    if on { self.stayAwakeByUs = true; self.stampStayAwake() }
                    if on, !self.defaults.bool(forKey: "stayAwakeTold") {
                        self.defaults.set(true, forKey: "stayAwakeTold")
                        self.stayAwakeToast("Your Mac won't sleep, even with the lid closed. Turn it off before putting it in a bag.")
                    }
                } else {
                    if state == nil { self.stayAwakeUnavailable = true }
                    self.stayAwakeToast("Couldn't change the sleep setting")
                    self.readStayAwake()
                }
            }
        }
    }

    /// Permission is missing: explain, then (only on Continue) ask macOS to authenticate. One attempt per click.
    private func offerStayAwakeSetup(then on: Bool) {
        panel.close()
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Stay awake needs a one-time OK"
        a.informativeText = "WindowWalker will be allowed to run only “pmset -a disablesleep 0” and “pmset -a disablesleep 1” without asking again. Nothing else is installed, and you can remove it any time in Settings > Settings > Stay awake."
        a.addButton(withTitle: "Continue"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        guard let script = StayAwakeSystem.installScript(user: NSUserName()) else { stayAwakeToast("Couldn't set up Stay awake"); return }
        guard StayAwakeSystem.runElevated(script) else { return }   // cancelled or refused: nothing was installed
        stayAwakePermitted = true
        stayAwakeStep(on, mayOfferSetup: false)
    }

    /// Settings > Stay awake > Remove: turns it off first, then deletes the drop-in through the same sheet.
    func removeStayAwakePermission() {
        let finish = { [weak self] in
            guard let self else { return }
            if StayAwakeSystem.runElevated(StayAwakeSystem.removeScript) { self.stayAwakePermitted = false; self.settingsWindow?.rebuildPage() }
        }
        guard stayAwakeOn else { finish(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = StayAwakeSystem.set(false)
            DispatchQueue.main.async { self?.readStayAwake { _ in finish() } }
        }
    }

    /// Unplugged and at 20% or less: off, and say so. Called from `handlePower` (no new observer).
    func stayAwakeBattery(_ info: PowerInfo) {
        guard stayAwakeOn, info.hasBattery, !info.plugged, info.percent <= 20, stayAwakeLowBattery else { return }
        setStayAwake(false)
        stayAwakeToast("Stay awake off: battery at \(info.percent)%")
        raiseIssue("Stay awake turned off", "Battery at \(info.percent)%", symbol: "battery.25percent")
    }
    var stayAwakeLowBattery: Bool { defaults.object(forKey: "stayAwakeLowBattery") as? Bool ?? true }

    /// A quit must not leave the Mac unable to sleep: only if this session turned it on, synchronous, 2 s at most.
    func stayAwakeOnQuit() {
        guard stayAwakeByUs, stayAwakeOn else { return }
        if StayAwakeSystem.set(false, timeout: 2) { applyStayAwakeState(false) }   // also right if the power-off is cancelled
    }

    // MARK: orphan marker and time cap

    /// When this app turned it on (seconds since 1970); 0 = no marker. A marker with SleepDisabled on at launch means an earlier run died without turning it off.
    var stayAwakeSince: Double { stored(defaults.object(forKey: "stayAwakeSince"), 0...4_000_000_000, 0) }
    /// Hours until it turns itself off: 0 (off), 2, 4 or 8.
    var stayAwakeCapHours: Double { stored(defaults.object(forKey: "stayAwakeCap"), 0...8, 8) }

    func stampStayAwake() { defaults.set(Date().timeIntervalSince1970, forKey: "stayAwakeSince"); armStayAwakeCap() }
    func clearStayAwakeMarker() { defaults.removeObject(forKey: "stayAwakeSince"); stayAwakeCapTimer?.cancel(); stayAwakeCapTimer = nil }

    func setStayAwakeCap(_ hours: Double) {
        defaults.set(hours, forKey: "stayAwakeCap")
        if stayAwakeByUs, stayAwakeOn { armStayAwakeCap() }
    }

    /// One one-shot, aimed at since + cap; re-aimed when the cap changes, cancelled when it turns off. Not repeating.
    func armStayAwakeCap() {
        stayAwakeCapTimer?.cancel(); stayAwakeCapTimer = nil
        var seconds = stayAwakeCapHours * 3600
        #if SELFTEST
        if let t = ProcessInfo.processInfo.environment["WW_STAYAWAKE_CAP_SECONDS"].flatMap(Double.init), stayAwakeCapHours > 0 { seconds = t }
        #endif
        guard seconds > 0, stayAwakeByUs, stayAwakeOn, stayAwakeSince > 0 else { return }
        let left = max(0.1, stayAwakeSince + seconds - Date().timeIntervalSince1970)
        stayAwakeCapTimer = Scheduler.timer(left, owner: "AppDelegate.stayAwakeCap") { [weak self] in self?.stayAwakeCapFired(attempt: 0) }
    }

    /// Turns it off; if it is still on 30 s later (a toggle was busy, or the set failed) one more one-shot tries again, at most 5 times.
    private func stayAwakeCapFired(attempt: Int) {
        stayAwakeCapTimer = nil
        guard stayAwakeOn, attempt < 5 else { return }
        if attempt == 0 {
            stayAwakeToast("Stay awake off: time limit reached")
            raiseIssue("Stay awake turned off", "The time limit you set was reached", symbol: "bolt.slash.fill")
        }
        setStayAwake(false)
        stayAwakeCapTimer = Scheduler.timer(30, owner: "AppDelegate.stayAwakeCap") { [weak self] in self?.stayAwakeCapFired(attempt: attempt + 1) }   // cancelled by the state turning off
    }

    /// Launch: SleepDisabled is on, we left a marker, and this session did not turn it on = the last run died with it on. Turn it off without a prompt.
    /// No marker = the user set it themselves: leave it alone.
    func recoverStayAwakeOrphan(_ state: Bool?) {
        guard state == true, stayAwakeSince > 0, !stayAwakeByUs, !stayAwakeBusy else { return }
        stayAwakeBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = StayAwakeSystem.hasPermission() && StayAwakeSystem.set(false)
            let now = ok ? StayAwakeSystem.readState() : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.stayAwakeBusy = false
                if let now { self.applyStayAwakeState(now) }
                if ok, now == false {
                    self.stayAwakePermitted = true
                    self.stayAwakeToast("Stay awake was left on when WindowWalker closed. Your Mac can sleep again.")
                    self.raiseIssue("Stay awake turned off", "It was left on when WindowWalker closed unexpectedly", symbol: "bolt.slash.fill")
                } else {
                    self.raiseIssue("Stay awake is still on", "It was left on when WindowWalker closed. Click Awake in the tray to turn it off.")
                }
            }
        }
    }

    /// After Reset: the marker key is gone, but a session that really has it on keeps its marker (and cap) so a crash is still caught.
    func stayAwakeAfterReset(since: Double) { if stayAwakeByUs, stayAwakeOn, since > 0 { defaults.set(since, forKey: "stayAwakeSince"); armStayAwakeCap() } }
}
