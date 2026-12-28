// SpeakSel: select text, press ⌥S, and hear it read by Microsoft Edge neural voices (English: Molly, Chinese: Xiaoxiao).
import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement

let enVoice = "en-NZ-MollyNeural"
let zhVoice = "zh-CN-XiaoxiaoNeural"
let rates: [Double] = [0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5]

let edgeTTS: String? = ["~/.local/bin/edge-tts", "/opt/homebrew/bin/edge-tts", "/usr/local/bin/edge-tts"]
    .map { NSString(string: $0).expandingTildeInPath }
    .first { FileManager.default.isExecutableFile(atPath: $0) }

// MARK: - Segmentation: split by language, then by sentence, so early chunks play while later ones synthesize

struct Chunk { let voice: String; let text: String }

func isCJK(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x3000...0x303F, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF: true
    default: false
    }
}

func chunks(of text: String) -> [Chunk] {
    // 1. Split into language runs; digits, spaces and punctuation stay with the current run
    var runs: [(zh: Bool?, text: String)] = [] // zh == nil: run has only neutral characters so far
    for ch in text {
        let lang: Bool? = isCJK(ch.unicodeScalars.first!) ? true : (ch.isASCII && ch.isLetter ? false : nil)
        if let i = runs.indices.last, lang == nil || runs[i].zh == nil || runs[i].zh == lang {
            runs[i].text.append(ch)
            if runs[i].zh == nil { runs[i].zh = lang }
        } else {
            runs.append((lang, String(ch)))
        }
    }
    // 2. Stray English words inside Chinese text go to the Chinese voice to avoid voice ping-pong
    let hasZh = runs.contains { $0.zh == true }
    var merged: [(zh: Bool, text: String)] = []
    for r in runs {
        let zh = r.zh ?? false || (hasZh && r.text.split(whereSeparator: \.isWhitespace).count < 3)
        if merged.last?.zh == zh { merged[merged.count - 1].text += r.text } else { merged.append((zh, r.text)) }
    }
    // 3. Chunk long runs by sentence (~200 chars); keep the first chunk short for low latency
    var out: [Chunk] = []
    for r in merged {
        let voice = r.zh ? zhVoice : enVoice
        var buf = ""
        r.text.enumerateSubstrings(in: r.text.startIndex..., options: .bySentences) { s, _, _, _ in
            buf += s ?? ""
            if out.isEmpty || buf.count >= 200 { out.append(Chunk(voice: voice, text: buf)); buf = "" }
        }
        if !buf.isEmpty { out.append(Chunk(voice: voice, text: buf)) }
    }
    return out.filter { $0.text.contains { $0.isLetter || $0.isNumber } }
}

// MARK: - Synthesis and playback

func synthesize(_ c: Chunk, rate: Double) -> Data? {
    guard let edgeTTS else { return nil }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: edgeTTS)
    let pct = Int(((rate - 1) * 100).rounded())
    p.arguments = ["--voice", c.voice, "--rate=\(pct >= 0 ? "+" : "")\(pct)%", "--text=\(c.text)"]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 && !data.isEmpty ? data : nil
}

final class Speaker: NSObject, AVAudioPlayerDelegate {
    var onStateChange: (Bool) -> Void = { _ in }
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 3; return q }()
    private var generation = 0
    private var results: [Data?] = []
    private var next = 0
    private var failed = 0
    private var player: AVAudioPlayer?
    private(set) var active = false { didSet { if active != oldValue { onStateChange(active) } } }

    func speak(_ text: String, rate: Double) {
        stop()
        let parts = chunks(of: text)
        guard !parts.isEmpty else { return }
        let gen = generation
        results = Array(repeating: nil, count: parts.count)
        active = true
        for (i, c) in parts.enumerated() {
            queue.addOperation { [weak self] in
                let data = synthesize(c, rate: rate) ?? Data()
                DispatchQueue.main.async {
                    guard let self, gen == self.generation else { return }
                    self.results[i] = data
                    self.pump()
                }
            }
        }
    }

    func stop() {
        generation += 1
        queue.cancelAllOperations()
        player?.stop()
        player = nil
        results = []
        next = 0
        failed = 0
        active = false
    }

    private func pump() {
        while player == nil, next < results.count, let data = results[next] {
            next += 1
            if let p = try? AVAudioPlayer(data: data) {
                p.delegate = self
                p.play()
                player = p
            } else {
                failed += 1
            }
        }
        if player == nil, next == results.count {
            if failed == results.count { NSSound.beep() }
            active = false
        }
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully _: Bool) {
        guard p === player else { return }
        player = nil
        pump()
    }
}

// MARK: - Selected text: try the Accessibility API, fall back to simulated ⌘C and restore the clipboard

func selectedText(_ done: @escaping (String?) -> Void) {
    var focused: CFTypeRef?
    var value: CFTypeRef?
    if AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
       AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success,
       let s = value as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return done(s)
    }

    let pb = NSPasteboard.general
    let saved = (pb.pasteboardItems ?? []).map { item in
        let copy = NSPasteboardItem()
        for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
        return copy
    }
    let before = pb.changeCount
    let src = CGEventSource(stateID: .combinedSessionState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: down)
        e?.flags = .maskCommand
        e?.post(tap: .cghidEventTap)
    }
    func poll(_ tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard pb.changeCount != before else { return tries > 0 ? poll(tries - 1) : done(nil) }
            let s = pb.string(forType: .string)
            pb.clearContents()
            pb.writeObjects(saved)
            done(s)
        }
    }
    poll(8)
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate {
    let speaker = Speaker()
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var rate = UserDefaults.standard.object(forKey: "rate") as? Double ?? 1.0
    var hotKey: EventHotKeyRef?

    func applicationDidFinishLaunching(_: Notification) {
        setIcon(false)
        speaker.onStateChange = { [weak self] in self?.setIcon($0) }
        buildMenu()
        registerHotKey()
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        if edgeTTS == nil { alert("edge-tts not found", "Install it first: uv tool install edge-tts") }
    }

    func setIcon(_ speaking: Bool) {
        status.button?.image = NSImage(systemSymbolName: speaking ? "speaker.wave.3.fill" : "speaker.wave.2",
                                       accessibilityDescription: "SpeakSel")
    }

    func buildMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Speak Selection / Stop  ⌥S", action: #selector(toggle), keyEquivalent: "")
        menu.addItem(.separator())
        let rateItem = menu.addItem(withTitle: "Speed", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for r in rates {
            let item = sub.addItem(withTitle: String(format: "%gx", r), action: #selector(setRate(_:)), keyEquivalent: "")
            item.representedObject = r
            item.state = r == rate ? .on : .off
        }
        rateItem.submenu = sub
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit SpeakSel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items.forEach { if $0.action != #selector(NSApplication.terminate(_:)) { $0.target = self } }
        sub.items.forEach { $0.target = self }
        status.menu = menu
    }

    @objc func toggle() {
        if speaker.active { return speaker.stop() }
        guard AXIsProcessTrusted() else {
            alert("Accessibility access needed",
                  "Enable SpeakSel in System Settings → Privacy & Security → Accessibility so it can read the selected text.")
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            return
        }
        selectedText { [weak self] text in
            guard let self, let text else { return NSSound.beep() }
            self.speaker.speak(text, rate: self.rate)
        }
    }

    @objc func setRate(_ sender: NSMenuItem) {
        rate = sender.representedObject as! Double
        UserDefaults.standard.set(rate, forKey: "rate")
        sender.menu?.items.forEach { $0.state = $0 === sender ? .on : .off }
    }

    @objc func toggleLogin(_ sender: NSMenuItem) {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch { alert("Couldn't change Launch at Login", error.localizedDescription) }
        sender.state = svc.status == .enabled ? .on : .off
    }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x5350_4B53), id: 1) // 'SPKS'
        if RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKey) != noErr {
            alert("Couldn't register ⌥S", "The shortcut may be in use by another app.")
        }
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
