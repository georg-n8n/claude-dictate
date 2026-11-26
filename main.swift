// claude-dictate: use Claude's Quick Entry dictation in any app.
//
// Hold-to-talk: hold Right Command, speak, release. The helper starts and stops
// Claude's dictation for you (by sending the Caps Lock shortcut), waits for the
// transcript, closes Quick Entry without sending, and pastes into the text field
// you were in. If no text field was focused, the text is only copied (Pop sound).
//
// Manual: after dictating into Quick Entry yourself, press Ctrl+Option+V.
//
// Timings and the hold key live in ~/.config/claude-dictate.json (read on every
// press, so tuning needs no rebuild). Log: ~/Library/Logs/claude-dictate.log
import Cocoa
import Carbon.HIToolbox
import IOKit.hidsystem

let claudeBundleID = "com.anthropic.claudefordesktop"
let quickEntrySubrole = "AXSystemDialog"   // Quick Entry overlay; Claude's main window is AXStandardWindow
let home = FileManager.default.homeDirectoryForCurrentUser
let logURL = home.appendingPathComponent("Library/Logs/claude-dictate.log")
let configURL = home.appendingPathComponent(".config/claude-dictate.json")

// MARK: - Config

struct Config {
    var holdKeyCode = kVK_RightCommand  // 54 Right Command, 61 Right Option, 63 Fn
    var holdMs = 300            // hold this long before dictation starts (shorter = normal shortcut)
    var capsMode = "state"      // "state": switch the real Caps Lock state; "single"/"double": send fake key events
    var stopDelayMs = 150       // keep listening briefly after release so the last word isn't cut
    var maxWaitMs = 8000        // max wait for the transcript after stopping
    var stableMs = 700          // transcript must stop changing for this long
    var fallbackWaitMs = 800    // fixed wait if the transcript can't be read (raise it if last words get cut)
}

func loadConfig() -> Config {
    var c = Config()
    guard let d = try? Data(contentsOf: configURL),
          let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return c }
    if let v = j["holdKeyCode"] as? Int { c.holdKeyCode = v }
    if let v = j["holdMs"] as? Int { c.holdMs = v }
    if let v = j["capsMode"] as? String { c.capsMode = v }
    if let v = j["stopDelayMs"] as? Int { c.stopDelayMs = v }
    if let v = j["maxWaitMs"] as? Int { c.maxWaitMs = v }
    if let v = j["stableMs"] as? Int { c.stableMs = v }
    if let v = j["fallbackWaitMs"] as? Int { c.fallbackWaitMs = v }
    return c
}

// MARK: - Helpers

func log(_ s: String) {
    let line = "\(Date()) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
    else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
}

func ms(_ n: Int) { usleep(useconds_t(max(n, 0) * 1000)) }

func key(_ code: Int, _ flags: CGEventFlags = []) {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }
    ms(40)
}

func capsLock(on: Bool) {
    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                    virtualKey: CGKeyCode(kVK_CapsLock), keyDown: on)!
    e.type = .flagsChanged
    e.flags = on ? .maskAlphaShift : []
    e.post(tap: .cghidEventTap)
}

/// Really switches the system Caps Lock state, like pressing the key.
func setCapsLockState(_ on: Bool) -> Bool {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
    guard service != 0 else { return false }
    defer { IOObjectRelease(service) }
    var connect: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return false }
    defer { IOServiceClose(connect) }
    return IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), on) == KERN_SUCCESS
}

/// Starts or stops Claude's dictation. Claude starts when Caps Lock turns on and stops when it turns off.
func toggleDictation(start: Bool, _ cfg: Config) {
    switch cfg.capsMode {
    case "double": capsLock(on: true); ms(60); capsLock(on: false)
    case "single": capsLock(on: start)
    default: if !setCapsLockState(start) { log("caps lock state change failed, sending key event"); capsLock(on: start) }
    }
}

func waitForModifiersUp() {
    for _ in 0..<50 where !CGEventSource.flagsState(.combinedSessionState)
        .intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]).isEmpty { ms(20) }
}

func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}

func bundleID(_ app: AXUIElement) -> String {
    var pid: pid_t = 0
    AXUIElementGetPid(app, &pid)
    return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
}

/// Electron apps (Slack, Claude) only build their accessibility tree when asked.
func enableAX(_ app: AXUIElement) {
    AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
}

func focusedApp() -> AXUIElement? {
    attr(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute).map { $0 as! AXUIElement }
}

func focusedElement(_ app: AXUIElement) -> AXUIElement? {
    attr(app, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
}

/// The Claude app element if Quick Entry is the focused window, else nil.
func quickEntry() -> AXUIElement? {
    guard let app = focusedApp(), bundleID(app) == claudeBundleID,
          let win = attr(app, kAXFocusedWindowAttribute),
          attr(win as! AXUIElement, kAXSubroleAttribute) as? String == quickEntrySubrole else { return nil }
    return app
}

let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

func isEditable(_ el: AXUIElement) -> (Bool, String) {
    let role = attr(el, kAXRoleAttribute) as? String ?? "?"
    if textRoles.contains(role) { return (true, role) }
    var settable: DarwinBoolean = false
    if AXUIElementIsAttributeSettable(el, kAXSelectedTextRangeAttribute as CFString, &settable) == .success,
       settable.boolValue { return (true, role) }
    return (false, role)
}

/// Copies the Quick Entry text and closes Quick Entry without sending.
func grabQuickEntry() -> String? {
    guard quickEntry() != nil else { log("skip: Quick Entry not focused"); return nil }
    let pb = NSPasteboard.general
    let before = pb.changeCount
    key(kVK_ANSI_A, .maskCommand)
    key(kVK_ANSI_C, .maskCommand)
    var copied = false
    for _ in 0..<25 { if pb.changeCount != before { copied = true; break }; ms(20) }
    let text = copied ? pb.string(forType: .string) : nil
    // Close without sending. One Escape isn't always enough, so repeat while Quick Entry still has focus.
    var escapes = 0
    while escapes < 4, quickEntry() != nil { key(kVK_Escape); escapes += 1; ms(250) }
    log("closed Quick Entry with \(escapes) Escape(s), still open: \(quickEntry() != nil)")
    return (text?.isEmpty == false) ? text : nil
}

func pasteInto(_ app: NSRunningApplication?) {
    if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID {
        app?.activate()
        ms(250)
    }
    key(kVK_ANSI_V, .maskCommand)
}

// Remember the last app that wasn't Claude, so the manual hotkey can paste back into it.
var lastOtherApp: NSRunningApplication?
NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
) { note in
    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
       app.bundleIdentifier != claudeBundleID { lastOtherApp = app }
}

// MARK: - Hold-to-talk

enum State { case idle, pending, recording, busy }
var state = State.idle
var cfg = loadConfig()
var pendingStart: DispatchWorkItem?
var cancelled = false
var target: NSRunningApplication?
var targetEditable = false
let worker = DispatchQueue(label: "claude-dictate")

func beginDictation() {
    target = NSWorkspace.shared.frontmostApplication
    targetEditable = false
    var role = "none"
    if let t = target, t.bundleIdentifier != claudeBundleID {
        let appEl = AXUIElementCreateApplication(t.processIdentifier)
        enableAX(appEl)
        var el = focusedElement(appEl)
        if el == nil { ms(100); el = focusedElement(appEl) }  // Electron builds its tree lazily
        if let el { (targetEditable, role) = isEditable(el) }
    }
    log("start: app=\(target?.bundleIdentifier ?? "?") focus=\(role) editable=\(targetEditable)")
    toggleDictation(start: true, cfg)
}

func finishDictation() {
    defer { DispatchQueue.main.async { state = .idle } }
    ms(cfg.stopDelayMs)
    toggleDictation(start: false, cfg)
    waitForModifiersUp()

    if cancelled {
        ms(300)
        if quickEntry() != nil { key(kVK_Escape) }
        log("cancelled: another key was pressed")
        return
    }

    // Wait until the transcript has arrived and stopped changing.
    var last: String?, lastChange = Date(), sawQuickEntry = false
    let started = Date()
    let deadline = started.addingTimeInterval(Double(cfg.maxWaitMs) / 1000)
    while Date() < deadline {
        if let app = quickEntry() {
            sawQuickEntry = true
            enableAX(app)
            guard let el = focusedElement(app), let text = attr(el, kAXValueAttribute) as? String else {
                log("transcript not readable, waiting \(cfg.fallbackWaitMs) ms")
                ms(cfg.fallbackWaitMs)
                break
            }
            if text != last { last = text; lastChange = Date() }
            else if !text.isEmpty, Date().timeIntervalSince(lastChange) * 1000 >= Double(cfg.stableMs) { break }
        } else if !sawQuickEntry, Date().timeIntervalSince(started) > 1.5 {
            log("fail: Quick Entry never opened (is the Caps Lock shortcut reaching Claude?)")
            NSSound.beep()
            return
        }
        ms(100)
    }

    guard let text = grabQuickEntry() else { log("fail: no text"); NSSound.beep(); return }
    if targetEditable {
        pasteInto(target)
        log("pasted \(text.count) chars into \(target?.bundleIdentifier ?? "?")")
    } else {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID { target?.activate() }
        NSSound(named: "Pop")?.play()
        log("copied \(text.count) chars to clipboard (no text field focused)")
    }
}

// Device-specific modifier bits, so Right Command isn't confused with Left Command.
func holdKeyIsDown(_ code: Int, _ flags: CGEventFlags) -> Bool {
    let raw = flags.rawValue
    switch code {
    case kVK_RightCommand: return raw & 0x10 != 0
    case kVK_Command: return raw & 0x08 != 0
    case kVK_RightOption: return raw & 0x40 != 0
    case kVK_Option: return raw & 0x20 != 0
    case kVK_RightControl: return raw & 0x2000 != 0
    case kVK_Control: return raw & 0x01 != 0
    case kVK_RightShift: return raw & 0x04 != 0
    case kVK_Shift: return raw & 0x02 != 0
    case kVK_Function: return flags.contains(.maskSecondaryFn)
    default: return false
    }
}

func handle(_ type: CGEventType, _ e: CGEvent) {
    if type == .keyDown {
        if state == .pending { pendingStart?.cancel(); state = .idle }   // it was a shortcut, not a hold
        else if state == .recording { cancelled = true }
        return
    }
    guard type == .flagsChanged else { return }
    if state == .idle { cfg = loadConfig() }
    let code = Int(e.getIntegerValueField(.keyboardEventKeycode))
    guard code == cfg.holdKeyCode else { return }

    if holdKeyIsDown(code, e.flags) {
        guard state == .idle else { return }
        state = .pending
        let work = DispatchWorkItem {
            state = .recording
            cancelled = false
            worker.async { beginDictation() }
        }
        pendingStart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(cfg.holdMs), execute: work)
    } else if state == .pending {
        pendingStart?.cancel()
        state = .idle
    } else if state == .recording {
        state = .busy
        worker.async { finishDictation() }
    }
}

var eventTap: CFMachPort?
let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = eventTap { CGEvent.tapEnable(tap: t, enable: true) }
    } else {
        handle(type, event)
    }
    return Unmanaged.passUnretained(event)
}

// MARK: - Manual hotkey (Ctrl+Option+V)

func manualGrab() {
    waitForModifiersUp()
    guard let text = grabQuickEntry() else { NSSound.beep(); return }
    pasteInto(lastOtherApp)
    log("manual: pasted \(text.count) chars into \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
}

// MARK: - Start

let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
log("started, accessibility=\(trusted), holdKey=\(cfg.holdKeyCode)")

// A key listener created before permission is granted never receives anything,
// so without permission just wait for it and then restart (launchd starts us again).
if !trusted {
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
        if AXIsProcessTrusted() { log("permission granted, restarting"); exit(0) }
    }
}

let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
eventTap = trusted ? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                       eventsOfInterest: CGEventMask(mask), callback: tapCallback, userInfo: nil) : nil
if let t = eventTap {
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
} else if trusted {
    log("event tap failed; retrying via restart in 10 s")
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { exit(1) }
}

var hotKeyRef: EventHotKeyRef?
var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
    worker.async { manualGrab() }
    return noErr
}, 1, &spec, nil, nil)
RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey),
                    EventHotKeyID(signature: OSType(0x434C4450), id: 1),
                    GetApplicationEventTarget(), 0, &hotKeyRef)

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.run()
