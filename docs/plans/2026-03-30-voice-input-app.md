# VoiceInput - macOS Menu Bar Voice Input App Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Build a macOS menu-bar voice input app that records speech while holding Fn, transcribes via Apple Speech Recognition (streaming) + Qwen3-ASR (final accuracy), optionally refines with LLM, and injects text into the focused input field.

**Architecture:** Hybrid ASR architecture. Swift LSUIElement app using AppKit. CGEvent tap monitors Fn key globally. AVAudioEngine captures audio, feeding both SFSpeechRecognizer (real-time streaming display) and saving audio to a temp WAV file. On Fn release, the WAV is sent to a local Qwen3-ASR Python server for accurate final transcription, which replaces the streaming result. Optional LLM post-processing for additional refinement. NSPanel displays a floating capsule with real-time waveform + transcription. Text injection via pasteboard + simulated Cmd+V with CJK input method workaround.

**Tech Stack:** Swift 6.3, AppKit, AVFoundation, Speech framework, CoreGraphics (CGEvent), Carbon (TIS input sources), SPM executable target. Python sidecar: `qwen-asr` package with transformers backend on MPS (Apple Silicon GPU).

---

## File Structure

```
VoiceInput/
├── Package.swift
├── Makefile
├── Info.plist
├── VoiceInput.entitlements
├── Sources/
│   └── VoiceInput/
│       ├── Main.swift            # @main entry, NSApplication setup
│       ├── AppDelegate.swift     # Menu bar, status item, menus
│       ├── FnKeyMonitor.swift    # CGEvent tap for Fn press/release
│       ├── AudioEngine.swift     # AVAudioEngine + level metering + WAV writer
│       ├── SpeechRecognizer.swift # SFSpeechRecognizer streaming
│       ├── QwenASRClient.swift   # HTTP client for local Qwen3-ASR server
│       ├── CapsulePanel.swift    # NSPanel subclass (non-activating)
│       ├── CapsuleContentView.swift # SwiftUI view for capsule content
│       ├── WaveformView.swift    # 5-bar waveform driven by RMS
│       ├── TextInjector.swift    # Pasteboard + Cmd+V + CJK handling
│       ├── LLMRefiner.swift      # OpenAI-compatible API client
│       ├── SettingsWindow.swift  # LLM settings UI
│       └── LanguageManager.swift # Language selection + UserDefaults
├── Server/
│   ├── requirements.txt          # qwen-asr, torch
│   ├── server.py                 # FastAPI/vLLM serve wrapper
│   └── setup.sh                  # One-click server setup script
└── docs/
    └── plans/
        └── 2026-03-30-voice-input-app.md
```

---

### Task 1: Project Skeleton — SPM Package + Makefile + App Bundle

**Files:**
- Create: `Package.swift`
- Create: `Makefile`
- Create: `Info.plist`
- Create: `VoiceInput.entitlements`
- Create: `Sources/VoiceInput/Main.swift`

**Step 1: Create `Package.swift`**

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoiceInput",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "VoiceInput",
            path: "Sources/VoiceInput",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("Carbon"),
            ]
        )
    ]
)
```

**Step 2: Create `Info.plist`**

Key entries:
- `LSUIElement` = true (no Dock icon)
- `NSMicrophoneUsageDescription` — required for audio recording
- `NSSpeechRecognitionUsageDescription` — required for speech recognition
- `CFBundleIdentifier` = `com.wanmao.VoiceInput`
- `CFBundleName` = `VoiceInput`

**Step 3: Create `VoiceInput.entitlements`**

Entitlements needed:
- `com.apple.security.device.audio-input` = true
- `com.apple.security.temporary-exception.apple-events` = true (for Cmd+V simulation — only needed if sandboxed; we'll run unsandboxed)

**Step 4: Create minimal `Main.swift`**

```swift
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        print("VoiceInput launched")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
```

**Step 5: Create `Makefile`**

Targets: `build`, `run`, `install`, `clean`

```makefile
APP_NAME = VoiceInput
BUILD_DIR = .build/release
APP_BUNDLE = $(BUILD_DIR)/$(APP_NAME).app
INSTALL_DIR = /Applications

build:
	swift build -c release
	# Create .app bundle
	mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	mkdir -p "$(APP_BUNDLE)/Contents/Resources"
	cp "$(BUILD_DIR)/$(APP_NAME)" "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"
	cp Info.plist "$(APP_BUNDLE)/Contents/Info.plist"
	# Sign ad-hoc
	codesign --force --sign - --entitlements VoiceInput.entitlements "$(APP_BUNDLE)"

run: build
	"$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)"

install: build
	cp -R "$(APP_BUNDLE)" "$(INSTALL_DIR)/"

clean:
	swift package clean
	rm -rf "$(BUILD_DIR)/$(APP_NAME).app"
```

**Step 6: Verify build**

Run: `cd ~/Projects/VoiceInput && make build`
Expected: Successful build, .app bundle created in `.build/release/VoiceInput.app`

**Step 7: Commit**

```bash
git init
git add -A
git commit -m "feat: project skeleton with SPM, Makefile, and app bundle structure"
```

---

### Task 2: AppDelegate — Menu Bar Status Item + Language Menu

**Files:**
- Create: `Sources/VoiceInput/AppDelegate.swift`
- Create: `Sources/VoiceInput/LanguageManager.swift`
- Modify: `Sources/VoiceInput/Main.swift`

**Step 1: Create `LanguageManager.swift`**

Manages language selection, persists to UserDefaults.

```swift
import Foundation
import Speech

final class LanguageManager {
    static let shared = LanguageManager()

    // Language options: (display name, locale identifier)
    let languages: [(name: String, locale: String)] = [
        ("简体中文", "zh-CN"),
        ("繁體中文", "zh-TW"),
        ("English", "en-US"),
        ("日本語", "ja-JP"),
        ("한국어", "ko-KR"),
    ]

    private let key = "selectedLanguageIndex"

    var selectedIndex: Int {
        get { UserDefaults.standard.integer(forKey: key) } // defaults to 0 = zh-CN
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    var currentLocale: Locale {
        Locale(identifier: languages[selectedIndex].locale)
    }

    var currentLocaleName: String {
        languages[selectedIndex].name
    }
}
```

**Step 2: Create `AppDelegate.swift`**

Responsibilities:
- Creates NSStatusItem with microphone icon (SF Symbol `mic.fill`)
- Builds menu: language submenu (radio items), LLM Refinement submenu (toggle + Settings), Quit
- Language switch updates UserDefaults via LanguageManager

```swift
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "mic.fill",
                                   accessibilityDescription: "VoiceInput")
        }
        statusItem.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        // Language submenu
        let langItem = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        let langSubmenu = NSMenu()
        let lm = LanguageManager.shared
        for (i, lang) in lm.languages.enumerated() {
            let item = NSMenuItem(title: lang.name,
                                  action: #selector(selectLanguage(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = i
            item.state = (i == lm.selectedIndex) ? .on : .off
            langSubmenu.addItem(item)
        }
        langItem.submenu = langSubmenu
        menu.addItem(langItem)

        menu.addItem(.separator())

        // LLM Refinement submenu (placeholder - Task 8 fills this in)
        let llmItem = NSMenuItem(title: "LLM Refinement", action: nil, keyEquivalent: "")
        let llmSubmenu = NSMenu()
        let enableItem = NSMenuItem(title: "Enabled",
                                     action: #selector(toggleLLM(_:)),
                                     keyEquivalent: "")
        enableItem.target = self
        enableItem.state = UserDefaults.standard.bool(forKey: "llmEnabled") ? .on : .off
        llmSubmenu.addItem(enableItem)
        llmSubmenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings...",
                                       action: #selector(openLLMSettings(_:)),
                                       keyEquivalent: "")
        settingsItem.target = self
        llmSubmenu.addItem(settingsItem)
        llmItem.submenu = llmSubmenu
        menu.addItem(llmItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit VoiceInput",
                                   action: #selector(NSApplication.terminate(_:)),
                                   keyEquivalent: "q")
        menu.addItem(quitItem)

        return menu
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        LanguageManager.shared.selectedIndex = sender.tag
        // Rebuild menu to update radio states
        statusItem.menu = buildMenu()
    }

    @objc private func toggleLLM(_ sender: NSMenuItem) {
        let current = UserDefaults.standard.bool(forKey: "llmEnabled")
        UserDefaults.standard.set(!current, forKey: "llmEnabled")
        statusItem.menu = buildMenu()
    }

    @objc private func openLLMSettings(_ sender: NSMenuItem) {
        // Task 8 implements SettingsWindow
    }
}
```

**Step 3: Update `Main.swift`** to use separate AppDelegate file

```swift
import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
```

**Step 4: Build and verify**

Run: `make run`
Expected: App launches with menu bar mic icon, language submenu works, no Dock icon.

**Step 5: Commit**

```bash
git add -A
git commit -m "feat: menu bar status item with language selection and LLM submenu"
```

---

### Task 3: Fn Key Monitor — CGEvent Tap

**Files:**
- Create: `Sources/VoiceInput/FnKeyMonitor.swift`

**Step 1: Implement `FnKeyMonitor`**

Critical details:
- Uses `CGEvent.tapCreate` with `kCGEventFlagsChanged` mask
- Detects Fn press/release by checking `kCGEventFlagMaskSecondaryFn` flag
- Must suppress the event (return nil from callback) to prevent emoji picker
- Requires Accessibility permission — app should prompt if not granted
- Calls `onFnDown` / `onFnUp` closures

```swift
import CoreGraphics
import AppKit

final class FnKeyMonitor {
    var onFnDown: (() -> Void)?
    var onFnUp: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var fnIsDown = false

    func start() {
        let eventMask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)

        // Store self in a pointer for the C callback
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,  // active tap — can modify/suppress events
            eventsOfInterest: eventMask,
            callback: { (proxy, type, event, userInfo) -> Unmanaged<CGEvent>? in
                guard let userInfo = userInfo else { return Unmanaged.passRetained(event) }
                let monitor = Unmanaged<FnKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            print("Failed to create event tap. Check Accessibility permissions.")
            // Prompt user to grant Accessibility
            promptAccessibility()
            return
        }

        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handleEvent(proxy: CGEventTapProxy, type: CGEventType,
                              event: CGEvent) -> Unmanaged<CGEvent>? {
        // If tap is disabled by timeout, re-enable it
        if type == .tapDisabledByTimeout {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passRetained(event)
        }

        let flags = event.flags
        let fnDown = flags.contains(.maskSecondaryFn)

        if fnDown && !fnIsDown {
            fnIsDown = true
            DispatchQueue.main.async { self.onFnDown?() }
            return nil  // suppress — prevent emoji picker
        } else if !fnDown && fnIsDown {
            fnIsDown = false
            DispatchQueue.main.async { self.onFnUp?() }
            return nil  // suppress release too
        }

        return Unmanaged.passRetained(event)
    }

    private func promptAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue(): true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
    }
}
```

**Step 2: Wire into AppDelegate**

In `applicationDidFinishLaunching`:
```swift
fnMonitor = FnKeyMonitor()
fnMonitor.onFnDown = { [weak self] in self?.startRecording() }
fnMonitor.onFnUp = { [weak self] in self?.stopRecording() }
fnMonitor.start()
```

**Step 3: Build and test manually**

Run: `make run`
Expected: Grant Accessibility permission when prompted. Hold Fn → console prints "startRecording". Release Fn → console prints "stopRecording". Emoji picker does NOT appear.

**Step 4: Commit**

```bash
git add -A
git commit -m "feat: Fn key global monitor via CGEvent tap with emoji suppression"
```

---

### Task 4: Audio Engine — Recording + RMS Level Metering

**Files:**
- Create: `Sources/VoiceInput/AudioEngine.swift`

**Step 1: Implement `AudioEngine`**

Responsibilities:
- Wraps AVAudioEngine
- Installs a tap on the input node to capture audio buffers
- Computes RMS level from each buffer, publishes via closure
- Provides the audio buffers to SpeechRecognizer (via a callback or shared buffer)

```swift
import AVFoundation

final class AudioEngine {
    private let engine = AVAudioEngine()
    private let busIndex: AVAudioNodeBus = 0

    /// Called on audio thread with RMS level (0.0 - 1.0)
    var onLevel: ((Float) -> Void)?

    /// Called on audio thread with audio buffer (for speech recognition)
    var onBuffer: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?

    func start() throws {
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: busIndex)

        inputNode.installTap(onBus: busIndex, bufferSize: 1024, format: format) {
            [weak self] buffer, time in
            guard let self = self else { return }

            // Compute RMS
            let rms = self.computeRMS(buffer: buffer)
            self.onLevel?(rms)
            self.onBuffer?(buffer, time)
        }

        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: busIndex)
        engine.stop()
    }

    private func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let channelDataValue = channelData.pointee
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }

        var sum: Float = 0
        for i in 0..<count {
            let sample = channelDataValue[i]
            sum += sample * sample
        }
        let rms = sqrtf(sum / Float(count))
        // Normalize to 0-1 range (typical mic RMS is 0-0.5)
        return min(rms * 3.0, 1.0)
    }
}
```

**Step 2: Build and verify**

Run: `make build`
Expected: Compiles without errors.

**Step 3: Commit**

```bash
git add -A
git commit -m "feat: audio engine with real-time RMS level metering"
```

---

### Task 5: Speech Recognizer — Streaming Transcription

**Files:**
- Create: `Sources/VoiceInput/SpeechRecognizer.swift`

**Step 1: Implement `SpeechRecognizer`**

Uses SFSpeechRecognizer with streaming (SFSpeechAudioBufferRecognitionRequest). Key details:
- Creates recognizer with locale from LanguageManager
- Feeds audio buffers from AudioEngine
- Reports partial results via closure
- Handles authorization request on first use

```swift
import Speech

final class SpeechRecognizer {
    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    /// Called on main thread with transcribed text (partial or final)
    var onResult: ((String, Bool) -> Void)?  // (text, isFinal)
    var onError: ((Error) -> Void)?

    static func requestAuthorization(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                completion(status == .authorized)
            }
        }
    }

    func start(locale: Locale) {
        recognizer = SFSpeechRecognizer(locale: locale)

        guard let recognizer = recognizer, recognizer.isAvailable else {
            print("Speech recognizer not available for locale: \(locale.identifier)")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // On-device recognition if available (lower latency)
        if #available(macOS 15, *) {
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        }

        recognitionRequest = request

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result = result {
                let text = result.bestTranscription.formattedString
                let isFinal = result.isFinal
                DispatchQueue.main.async {
                    self?.onResult?(text, isFinal)
                }
            }
            if let error = error {
                DispatchQueue.main.async {
                    self?.onError?(error)
                }
            }
        }
    }

    /// Feed audio buffer from AudioEngine
    func appendBuffer(_ buffer: AVAudioPCMBuffer) {
        recognitionRequest?.append(buffer)
    }

    func stop() {
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
    }
}
```

**Step 2: Build and verify**

Run: `make build`
Expected: Compiles without errors.

**Step 3: Commit**

```bash
git add -A
git commit -m "feat: streaming speech recognition with SFSpeechRecognizer"
```

---

### Task 6: Capsule Floating Window — NSPanel + Waveform + Text

**Files:**
- Create: `Sources/VoiceInput/CapsulePanel.swift`
- Create: `Sources/VoiceInput/CapsuleContentView.swift`
- Create: `Sources/VoiceInput/WaveformView.swift`

This is the most visually complex task. Three sub-components:

**Step 1: Create `WaveformView.swift`**

SwiftUI view — 5 vertical bars driven by RMS level.

```swift
import SwiftUI

struct WaveformView: View {
    /// Current RMS level 0.0-1.0, driven by AudioEngine
    var level: CGFloat

    // Bar weights: center-high, sides-low
    private let weights: [CGFloat] = [0.5, 0.8, 1.0, 0.75, 0.55]
    private let barWidth: CGFloat = 4
    private let barSpacing: CGFloat = 3
    private let maxHeight: CGFloat = 32
    private let minHeight: CGFloat = 4

    @State private var smoothedLevels: [CGFloat] = Array(repeating: 0, count: 5)
    @State private var jitter: [CGFloat] = Array(repeating: 0, count: 5)

    var body: some View {
        HStack(spacing: barSpacing) {
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: barWidth / 2)
                    .fill(.white.opacity(0.9))
                    .frame(width: barWidth,
                           height: barHeight(for: i))
            }
        }
        .frame(width: 44, height: 32)
        .onChange(of: level) { _, newLevel in
            updateLevels(newLevel)
        }
    }

    private func barHeight(for index: Int) -> CGFloat {
        let base = smoothedLevels[index] * weights[index] * maxHeight
        let jittered = base * (1.0 + jitter[index])
        return max(minHeight, min(maxHeight, jittered))
    }

    private func updateLevels(_ newLevel: CGFloat) {
        for i in 0..<5 {
            let current = smoothedLevels[i]
            // Envelope: attack 40%, release 15%
            let alpha: CGFloat = newLevel > current ? 0.4 : 0.15
            smoothedLevels[i] = current + alpha * (newLevel - current)
            // ±4% random jitter
            jitter[i] = CGFloat.random(in: -0.04...0.04)
        }
    }
}
```

**Step 2: Create `CapsuleContentView.swift`**

SwiftUI view combining waveform + text label.

```swift
import SwiftUI

struct CapsuleContentView: View {
    var level: CGFloat
    var text: String
    var status: CapsuleStatus

    enum CapsuleStatus {
        case recording
        case refining
    }

    var body: some View {
        HStack(spacing: 12) {
            WaveformView(level: status == .recording ? level : 0)
                .padding(.leading, 16)

            Group {
                if status == .refining {
                    Text("Refining...")
                        .foregroundStyle(.white.opacity(0.6))
                        .italic()
                } else if text.isEmpty {
                    Text("Listening...")
                        .foregroundStyle(.white.opacity(0.4))
                } else {
                    Text(text)
                        .foregroundStyle(.white)
                }
            }
            .font(.system(size: 14, weight: .medium))
            .lineLimit(1)
            .frame(minWidth: 120, maxWidth: 520, alignment: .leading)
            .padding(.trailing, 16)
        }
        .frame(height: 56)
        .animation(.easeInOut(duration: 0.25), value: text)
    }
}
```

**Step 3: Create `CapsulePanel.swift`**

NSPanel subclass — non-activating, borderless, vibrancy material.

```swift
import AppKit
import SwiftUI

final class CapsulePanel: NSPanel {
    private var hostingView: NSHostingView<CapsuleContentView>?

    // Published state for SwiftUI
    private(set) var currentLevel: CGFloat = 0
    private(set) var currentText: String = ""
    private(set) var currentStatus: CapsuleContentView.CapsuleStatus = .recording

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 56),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        level = .floating           // above normal windows
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = false
        hidesOnDeactivate = false

        setupContent()
    }

    private func setupContent() {
        // Visual effect background
        let visualEffect = NSVisualEffectView()
        visualEffect.material = .hudWindow
        visualEffect.state = .active
        visualEffect.blendingMode = .behindWindow
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 28
        visualEffect.layer?.masksToBounds = true

        // SwiftUI content
        let contentView = CapsuleContentView(
            level: currentLevel,
            text: currentText,
            status: currentStatus
        )
        let hosting = NSHostingView(rootView: contentView)
        hostingView = hosting

        // Layout
        visualEffect.translatesAutoresizingMaskIntoConstraints = false
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.wantsLayer = true
        container.addSubview(visualEffect)
        container.addSubview(hosting)

        NSLayoutConstraint.activate([
            visualEffect.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            visualEffect.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            visualEffect.topAnchor.constraint(equalTo: container.topAnchor),
            visualEffect.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        self.contentView = container
    }

    // MARK: - Public API

    func updateLevel(_ level: CGFloat) {
        currentLevel = level
        refreshContent()
    }

    func updateText(_ text: String) {
        currentText = text
        refreshContent()
        resizeToFitText()
    }

    func updateStatus(_ status: CapsuleContentView.CapsuleStatus) {
        currentStatus = status
        refreshContent()
    }

    private func refreshContent() {
        hostingView?.rootView = CapsuleContentView(
            level: currentLevel,
            text: currentText,
            status: currentStatus
        )
    }

    func showAnimated() {
        guard let screen = NSScreen.main else { return }
        let screenFrame = screen.visibleFrame

        // Position: bottom center, 80px from bottom
        let panelWidth = frame.width
        let x = screenFrame.midX - panelWidth / 2
        let y = screenFrame.origin.y + 80

        setFrameOrigin(NSPoint(x: x, y: y))

        // Spring entrance animation
        alphaValue = 0
        setFrame(NSRect(x: x + panelWidth * 0.1, y: y - 10,
                        width: panelWidth * 0.8, height: 56 * 0.8), display: false)
        orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            self.animator().alphaValue = 1
            self.animator().setFrame(
                NSRect(x: x, y: y, width: panelWidth, height: 56),
                display: true
            )
        }
    }

    func hideAnimated(completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0
            let f = self.frame
            self.animator().setFrame(
                NSRect(x: f.midX - f.width * 0.4,
                       y: f.origin.y + 5,
                       width: f.width * 0.8,
                       height: f.height * 0.8),
                display: true
            )
        }, completionHandler: {
            self.orderOut(nil)
            self.alphaValue = 1
            completion?()
        })
    }

    private func resizeToFitText() {
        guard let screen = NSScreen.main else { return }
        // Measure text width
        let font = NSFont.systemFont(ofSize: 14, weight: .medium)
        let textWidth = (currentText as NSString).size(
            withAttributes: [.font: font]
        ).width
        // 44 waveform + 12 spacing + 16 leading + 16 trailing + padding
        let totalWidth = min(max(textWidth + 104, 200), 600)

        let screenFrame = screen.visibleFrame
        let x = screenFrame.midX - totalWidth / 2
        let y = frame.origin.y

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.animator().setFrame(
                NSRect(x: x, y: y, width: totalWidth, height: 56),
                display: true
            )
        }
    }
}
```

**Step 4: Build and verify**

Run: `make build`
Expected: Compiles. Visual verification happens in Task 7 integration.

**Step 5: Commit**

```bash
git add -A
git commit -m "feat: floating capsule panel with waveform animation and spring transitions"
```

---

### Task 7: Text Injector — Clipboard + Cmd+V + CJK Input Method Handling

**Files:**
- Create: `Sources/VoiceInput/TextInjector.swift`

**Step 1: Implement `TextInjector`**

Key logic:
1. Save current pasteboard content
2. Set new text to pasteboard
3. Check current input source — if CJK, switch to ABC
4. Simulate Cmd+V via CGEvent
5. Restore original input source
6. Restore original pasteboard content (with small delay)

```swift
import AppKit
import Carbon

final class TextInjector {
    func inject(text: String) {
        let pasteboard = NSPasteboard.general

        // 1. Save original pasteboard
        let originalItems = pasteboard.pasteboardItems?.compactMap { item -> [String: Data]? in
            var dict = [String: Data]()
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type.rawValue] = data
                }
            }
            return dict
        }

        // 2. Set text to pasteboard
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // 3. Handle CJK input method
        let originalSource = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let needsSwitch = isCJKInputSource(originalSource)

        if needsSwitch {
            switchToASCIIInput()
            // Small delay for input source switch to take effect
            usleep(50_000) // 50ms
        }

        // 4. Simulate Cmd+V
        simulatePaste()

        // 5. Restore input source
        if needsSwitch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                TISSelectInputSource(originalSource)
            }
        }

        // 6. Restore original pasteboard (with delay to let paste complete)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            pasteboard.clearContents()
            if let items = originalItems {
                for itemDict in items {
                    let newItem = NSPasteboardItem()
                    for (typeStr, data) in itemDict {
                        newItem.setData(data, forType: NSPasteboard.PasteboardType(typeStr))
                    }
                    pasteboard.writeObjects([newItem])
                }
            }
        }
    }

    private func isCJKInputSource(_ source: TISInputSource) -> Bool {
        guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
            return false
        }
        let sourceID = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        // CJK input methods typically contain these identifiers
        let cjkPatterns = [
            "com.apple.inputmethod.SCIM",    // Simplified Chinese
            "com.apple.inputmethod.TCIM",    // Traditional Chinese
            "com.apple.inputmethod.Japanese", // Japanese
            "com.apple.inputmethod.Korean",   // Korean
            "com.sogou.inputmethod",          // Sogou
            "com.baidu.inputmethod",          // Baidu
            "com.tencent.inputmethod",        // QQ Input
            "im.rime.inputmethod.Squirrel",   // Rime/Squirrel
        ]
        return cjkPatterns.contains { sourceID.contains($0) }
    }

    private func switchToASCIIInput() {
        // Find and select ABC or US keyboard
        guard let sources = TISCreateInputSourceList(
            [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource] as CFDictionary,
            false
        )?.takeRetainedValue() as? [TISInputSource] else { return }

        for source in sources {
            guard let idPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else {
                continue
            }
            let sid = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
            if sid == "com.apple.keylayout.ABC" || sid == "com.apple.keylayout.US" {
                TISSelectInputSource(source)
                return
            }
        }
    }

    private func simulatePaste() {
        // Create Cmd+V key events
        let source = CGEventSource(stateID: .combinedSessionState)

        guard let keyDown = CGEvent(keyboardEventSource: source,
                                     virtualKey: 0x09, // V key
                                     keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source,
                                   virtualKey: 0x09,
                                   keyDown: false) else { return }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
```

**Step 2: Build and verify**

Run: `make build`
Expected: Compiles. Manual test: inject text into a TextEdit window.

**Step 3: Commit**

```bash
git add -A
git commit -m "feat: text injector with clipboard preservation and CJK input method handling"
```

---

### Task 8: LLM Refiner — OpenAI-Compatible API Client

**Files:**
- Create: `Sources/VoiceInput/LLMRefiner.swift`

**Step 1: Implement `LLMRefiner`**

Pure URLSession-based client, no third-party deps. Conservative system prompt for error correction only.

```swift
import Foundation

final class LLMRefiner {
    struct Config {
        var baseURL: String
        var apiKey: String
        var model: String

        var isConfigured: Bool {
            !baseURL.isEmpty && !apiKey.isEmpty && !model.isEmpty
        }

        static func load() -> Config {
            Config(
                baseURL: UserDefaults.standard.string(forKey: "llmBaseURL") ?? "",
                apiKey: UserDefaults.standard.string(forKey: "llmAPIKey") ?? "",
                model: UserDefaults.standard.string(forKey: "llmModel") ?? ""
            )
        }

        func save() {
            UserDefaults.standard.set(baseURL, forKey: "llmBaseURL")
            UserDefaults.standard.set(apiKey, forKey: "llmAPIKey")
            UserDefaults.standard.set(model, forKey: "llmModel")
        }
    }

    private let systemPrompt = """
    You are a speech-recognition error corrector. Your task is to fix ONLY obvious \
    speech recognition errors in the transcribed text. Rules:
    1. Fix Chinese homophone errors (谐音错误), e.g. 「的」vs「地」vs「得」when clearly wrong.
    2. Fix English technical terms that were incorrectly transcribed as Chinese, e.g. \
    「配森」→「Python」,「杰森」→「JSON」,「瑞安」→「React」,「诺德」→「Node」, \
    「吉特」→「Git」,「哈伯」→「GitHub」,「API」should stay as「API」.
    3. Fix obvious misheard words where context makes the correct word unambiguous.
    4. DO NOT rewrite, rephrase, summarize, or polish the text.
    5. DO NOT add or remove punctuation beyond what's needed for fixes.
    6. DO NOT change anything that looks correct or that you're unsure about.
    7. If the entire input looks correct, return it EXACTLY as-is.
    8. Return ONLY the corrected text, nothing else. No explanations.
    """

    func refine(text: String) async throws -> String {
        let config = Config.load()
        guard config.isConfigured else { return text }

        let url = URL(string: "\(config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/chat/completions")!

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10

        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text]
            ],
            "temperature": 0.0,
            "max_tokens": 2048
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw LLMError.apiError("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw LLMError.parseError
        }

        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Test API connectivity
    func testConnection() async throws -> String {
        let config = Config.load()
        guard config.isConfigured else {
            throw LLMError.notConfigured
        }
        let result = try await refine(text: "测试连接 hello world")
        return "Success: \(result)"
    }

    enum LLMError: LocalizedError {
        case notConfigured
        case apiError(String)
        case parseError

        var errorDescription: String? {
            switch self {
            case .notConfigured: return "LLM not configured"
            case .apiError(let msg): return "API error: \(msg)"
            case .parseError: return "Failed to parse response"
            }
        }
    }
}
```

**Step 2: Build and verify**

Run: `make build`
Expected: Compiles.

**Step 3: Commit**

```bash
git add -A
git commit -m "feat: LLM refiner with OpenAI-compatible API and conservative correction prompt"
```

---

### Task 9: Settings Window — LLM Configuration UI

**Files:**
- Create: `Sources/VoiceInput/SettingsWindow.swift`

**Step 1: Implement `SettingsWindow`**

SwiftUI-based settings window hosted in an NSWindow. Fields: API Base URL, API Key (secure), Model. Buttons: Test, Save.

```swift
import SwiftUI
import AppKit

struct SettingsView: View {
    @State private var baseURL: String = UserDefaults.standard.string(forKey: "llmBaseURL") ?? ""
    @State private var apiKey: String = UserDefaults.standard.string(forKey: "llmAPIKey") ?? ""
    @State private var model: String = UserDefaults.standard.string(forKey: "llmModel") ?? ""
    @State private var testResult: String = ""
    @State private var isTesting: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("LLM Refinement Settings")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                Text("API Base URL")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField("https://api.openai.com/v1", text: $baseURL)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("API Key")
                    .font(.subheadline).foregroundStyle(.secondary)
                SecureField("sk-...", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Model")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextField("gpt-4o-mini", text: $model)
                    .textFieldStyle(.roundedBorder)
            }

            if !testResult.isEmpty {
                Text(testResult)
                    .font(.caption)
                    .foregroundStyle(testResult.hasPrefix("Success") ? .green : .red)
                    .lineLimit(3)
            }

            HStack {
                Spacer()
                Button("Test") {
                    testConnection()
                }
                .disabled(isTesting)

                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func save() {
        var config = LLMRefiner.Config(baseURL: baseURL, apiKey: apiKey, model: model)
        config.save()
        // Close window
        NSApp.keyWindow?.close()
    }

    private func testConnection() {
        // Save temporarily for test
        var config = LLMRefiner.Config(baseURL: baseURL, apiKey: apiKey, model: model)
        config.save()

        isTesting = true
        testResult = "Testing..."

        Task {
            do {
                let result = try await LLMRefiner().testConnection()
                await MainActor.run {
                    testResult = result
                    isTesting = false
                }
            } catch {
                await MainActor.run {
                    testResult = "Error: \(error.localizedDescription)"
                    isTesting = false
                }
            }
        }
    }
}

final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView()
        let hostingView = NSHostingView(rootView: settingsView)

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "LLM Settings"
        w.contentView = hostingView
        w.center()
        w.isReleasedWhenClosed = false
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        window = w
    }
}
```

**Step 2: Wire `openLLMSettings` in AppDelegate**

```swift
private let settingsController = SettingsWindowController()

@objc private func openLLMSettings(_ sender: NSMenuItem) {
    settingsController.show()
}
```

**Step 3: Build and verify**

Run: `make build`
Expected: Compiles.

**Step 4: Commit**

```bash
git add -A
git commit -m "feat: LLM settings window with API configuration and connection test"
```

---

### Task 10: Integration — Wire Everything Together in AppDelegate

**Files:**
- Modify: `Sources/VoiceInput/AppDelegate.swift`

**Step 1: Wire all components in AppDelegate**

This is the orchestration layer. Fn down → start audio + speech recognizer + show capsule. Fn up → stop recording, optionally refine with LLM, inject text, hide capsule.

```swift
// In AppDelegate, add properties:
private let fnMonitor = FnKeyMonitor()
private let audioEngine = AudioEngine()
private let speechRecognizer = SpeechRecognizer()
private let textInjector = TextInjector()
private let llmRefiner = LLMRefiner()
private var capsulePanel: CapsulePanel?
private var currentTranscription = ""

// In applicationDidFinishLaunching:
func applicationDidFinishLaunching(_ notification: Notification) {
    SpeechRecognizer.requestAuthorization { granted in
        guard granted else {
            print("Speech recognition not authorized")
            return
        }
    }

    setupStatusItem()

    fnMonitor.onFnDown = { [weak self] in self?.startSession() }
    fnMonitor.onFnUp = { [weak self] in self?.endSession() }
    fnMonitor.start()
}

private func startSession() {
    currentTranscription = ""

    // Create and show capsule
    let panel = CapsulePanel()
    capsulePanel = panel
    panel.showAnimated()

    // Setup speech recognizer
    let locale = LanguageManager.shared.currentLocale
    speechRecognizer.onResult = { [weak self] text, isFinal in
        self?.currentTranscription = text
        self?.capsulePanel?.updateText(text)
    }
    speechRecognizer.start(locale: locale)

    // Setup audio engine
    audioEngine.onLevel = { [weak self] level in
        DispatchQueue.main.async {
            self?.capsulePanel?.updateLevel(CGFloat(level))
        }
    }
    audioEngine.onBuffer = { [weak self] buffer, time in
        self?.speechRecognizer.appendBuffer(buffer)
    }

    try? audioEngine.start()
}

private func endSession() {
    audioEngine.stop()
    speechRecognizer.stop()

    let text = currentTranscription
    guard !text.isEmpty else {
        capsulePanel?.hideAnimated()
        capsulePanel = nil
        return
    }

    let llmEnabled = UserDefaults.standard.bool(forKey: "llmEnabled")
    let config = LLMRefiner.Config.load()

    if llmEnabled && config.isConfigured {
        capsulePanel?.updateStatus(.refining)
        Task {
            let refined: String
            do {
                refined = try await llmRefiner.refine(text: text)
            } catch {
                refined = text // fallback to original on error
            }
            await MainActor.run {
                capsulePanel?.updateText(refined)
                // Brief pause to show refined text
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.textInjector.inject(text: refined)
                    self?.capsulePanel?.hideAnimated {
                        self?.capsulePanel = nil
                    }
                }
            }
        }
    } else {
        textInjector.inject(text: text)
        capsulePanel?.hideAnimated {
            self.capsulePanel = nil
        }
    }
}
```

**Step 2: Build full app**

Run: `make build`
Expected: Compiles and links successfully.

**Step 3: Manual integration test**

Run: `make run`
Test checklist:
- [ ] Menu bar icon appears, no Dock icon
- [ ] Language submenu shows 5 options, zh-CN selected by default
- [ ] Hold Fn → capsule appears at bottom center with spring animation
- [ ] Waveform bars animate with voice
- [ ] Transcribed text appears in real-time
- [ ] Release Fn → text injected into focused field, capsule fades out
- [ ] CJK input method correctly handled

**Step 4: Commit**

```bash
git add -A
git commit -m "feat: integrate all components — Fn recording, transcription, and text injection"
```

---

### Task 11: Polish — Edge Cases, Error Handling, Menu Bar Icon

**Files:**
- Modify: Multiple files for edge case handling

**Step 1: Handle edge cases**

1. **Empty transcription**: Don't inject if nothing was transcribed (already handled)
2. **Rapid Fn toggling**: Debounce — ignore Fn down if less than 200ms since last up
3. **Audio engine failure**: Show error in capsule instead of crashing
4. **Microphone permission denied**: Show alert with System Settings link
5. **Speech recognition unavailable for locale**: Fallback to en-US

**Step 2: Add SF Symbol menu bar icon**

Use `waveform` SF Symbol as an alternative to `mic.fill` for more distinctive look.

**Step 3: Final build and test**

Run: `make clean && make build`
Run: `make run`

**Step 4: Commit**

```bash
git add -A
git commit -m "polish: edge case handling, debouncing, and error feedback"
```

---

## Dependency Graph

```
Task 1 (Skeleton)
  ├── Task 2 (Menu Bar + Language) ─── Task 3 (Fn Monitor)
  │                                        │
  ├── Task 4 (Audio Engine) ───────── Task 5 (Speech Recognizer)
  │                                        │
  ├── Task 6 (Capsule Window) ────────────┤
  │                                        │
  ├── Task 7 (Text Injector) ─────────────┤
  │                                        │
  ├── Task 8 (LLM Refiner) ── Task 9 (Settings Window)
  │                                        │
  └──────── Task 10 (Integration) ────────┘
                    │
             Task 11 (Polish)
```

Tasks 2-9 can be built in parallel after Task 1. Task 10 integrates all. Task 11 polishes.
