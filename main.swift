// claude-dictate: after dictating into Claude's Quick Entry, press Ctrl+Option+V.
// It copies the dictated text, closes Quick Entry without sending, and pastes
// into the app you were in. The text also stays on the clipboard.
import Cocoa
import Carbon.HIToolbox

let claudeBundleID = "com.anthropic.claudefordesktop"
let quickEntrySubrole = "AXSystemDialog"   // Quick Entry overlay; Claude's main window is AXStandardWindow
let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/claude-dictate.log")

func log(_ s: String) {
    let line = "\(Date()) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
    else { try? line.write(to: logURL, atomically: true, encoding: .utf8) }
}

func key(_ code: Int, _ flags: CGEventFlags = []) {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }
    usleep(40_000)
}

func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}

// Remember the last app that wasn't Claude, so we can paste back into it.
var lastOtherApp: NSRunningApplication?
NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
) { note in
    if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
       app.bundleIdentifier != claudeBundleID { lastOtherApp = app }
}

func grabAndPaste() {
    // Wait until Ctrl/Option from the hotkey are released, so they don't mix into our keystrokes.
    for _ in 0..<50 where !CGEventSource.flagsState(.combinedSessionState)
        .intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand]).isEmpty { usleep(20_000) }

    // Only act when Claude owns the focused window and it is the Quick Entry overlay.
    let sys = AXUIElementCreateSystemWide()
    guard let appEl = attr(sys, kAXFocusedApplicationAttribute) else { log("skip: no focused app"); NSSound.beep(); return }
    var pid: pid_t = 0
    AXUIElementGetPid(appEl as! AXUIElement, &pid)
    let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
    var size = CGSize.zero
    var title = "", subrole = ""
    if let win = attr(appEl as! AXUIElement, kAXFocusedWindowAttribute) {
        let w = win as! AXUIElement
        if let s = attr(w, kAXSizeAttribute) { AXValueGetValue(s as! AXValue, .cgSize, &size) }
        title = attr(w, kAXTitleAttribute) as? String ?? ""
        subrole = attr(w, kAXSubroleAttribute) as? String ?? ""
    }
    log("hotkey: app=\(bundle) window='\(title)' subrole=\(subrole) size=\(Int(size.width))x\(Int(size.height))")
    guard bundle == claudeBundleID, subrole == quickEntrySubrole else {
        log("skip: not Quick Entry"); NSSound.beep(); return
    }

    // Copy the dictated text; give up (without closing anything) if the box was empty.
    let pb = NSPasteboard.general
    let before = pb.changeCount
    key(kVK_ANSI_A, .maskCommand)
    key(kVK_ANSI_C, .maskCommand)
    var copied = false
    for _ in 0..<25 { if pb.changeCount != before { copied = true; break }; usleep(20_000) }
    guard copied, let text = pb.string(forType: .string), !text.isEmpty else {
        log("skip: nothing copied"); NSSound.beep(); return
    }

    // Close Quick Entry without sending, go back to the previous app, paste.
    key(kVK_Escape)
    usleep(200_000)
    if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID {
        lastOtherApp?.activate()
        usleep(250_000)
    }
    key(kVK_ANSI_V, .maskCommand)
    log("pasted \(text.count) chars into \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
}

// Ask for Accessibility permission (needed to send keystrokes).
let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
log("started, accessibility=\(trusted)")

// Global hotkey: Ctrl+Option+V.
var hotKeyRef: EventHotKeyRef?
var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
    DispatchQueue.global().async { grabAndPaste() }
    return noErr
}, 1, &spec, nil, nil)
let status = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey),
                                 EventHotKeyID(signature: OSType(0x434C4450), id: 1),
                                 GetApplicationEventTarget(), 0, &hotKeyRef)
log("hotkey registered: \(status == noErr)")

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.run()
