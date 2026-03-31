import AppKit
import Speech

// Debug logging to file — print() doesn't flush in GUI apps
func debugLog(_ message: String) {
    let msg = "[VoiceInput \(Date())] \(message)\n"
    let path = "/tmp/voiceinput_debug.log"
    if let handle = FileHandle(forWritingAtPath: path) {
        handle.seekToEndOfFile()
        handle.write(msg.data(using: .utf8)!)
        handle.closeFile()
    } else {
        FileManager.default.createFile(atPath: path, contents: msg.data(using: .utf8))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private let fnMonitor = FnKeyMonitor()
    private let audioEngine = AudioEngine()
    private let speechRecognizer = SpeechRecognizer()
    private let qwenASRClient = QwenASRClient()
    private let textInjector = TextInjector()
    private let llmRefiner = LLMRefiner()
    private var capsulePanel: CapsulePanel?
    private let settingsController = SettingsWindowController()

    private var currentTranscription: String = ""
    private var isRecording: Bool = false

    // MARK: - App Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        debugLog("applicationDidFinishLaunching started")

        // Request speech recognition authorization
        SpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                if status != .authorized {
                    print("[VoiceInput] Speech recognition not authorized: \(status.rawValue)")
                }
            }
        }

        // Setup status item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "VoiceInput")
            button.image?.isTemplate = true
        }

        // Build menu
        buildMenu()

        // Setup Fn monitor
        fnMonitor.onFnDown = { [weak self] in
            self?.startSession()
        }
        fnMonitor.onFnUp = { [weak self] in
            self?.endSession()
        }
        fnMonitor.start()
        debugLog("Fn monitor started")

        // Settings save callback — reload configs
        settingsController.onSave = { [weak self] in
            self?.reloadConfigs()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        fnMonitor.stop()
    }

    // MARK: - Menu

    private func buildMenu() {
        let menu = NSMenu()

        // Language submenu
        let languageItem = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        let languageMenu = NSMenu()
        let langManager = LanguageManager.shared
        for (index, lang) in langManager.languages.enumerated() {
            let item = NSMenuItem(title: lang.name, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == langManager.selectedIndex ? .on : .off
            languageMenu.addItem(item)
        }
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)

        menu.addItem(.separator())

        // Qwen3-ASR submenu
        let qwenItem = NSMenuItem(title: "Qwen3-ASR", action: nil, keyEquivalent: "")
        let qwenMenu = NSMenu()

        let qwenEnableItem = NSMenuItem(
            title: qwenASRClient.config.enabled ? "Enabled ✓" : "Disabled",
            action: #selector(toggleQwenASR(_:)),
            keyEquivalent: ""
        )
        qwenEnableItem.target = self
        qwenMenu.addItem(qwenEnableItem)

        let qwenURLItem = NSMenuItem(title: qwenASRClient.config.baseURL, action: nil, keyEquivalent: "")
        qwenURLItem.isEnabled = false
        qwenMenu.addItem(qwenURLItem)

        qwenItem.submenu = qwenMenu
        menu.addItem(qwenItem)

        // LLM submenu
        let llmItem = NSMenuItem(title: "LLM Refinement", action: nil, keyEquivalent: "")
        let llmMenu = NSMenu()

        let llmEnableItem = NSMenuItem(
            title: llmRefiner.config.enabled ? "Enabled ✓" : "Disabled",
            action: #selector(toggleLLM(_:)),
            keyEquivalent: ""
        )
        llmEnableItem.target = self
        llmMenu.addItem(llmEnableItem)

        if llmRefiner.config.isConfigured {
            let configuredItem = NSMenuItem(title: "Model: \(llmRefiner.config.model)", action: nil, keyEquivalent: "")
            configuredItem.isEnabled = false
            llmMenu.addItem(configuredItem)
        }

        llmMenu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings(_:)), keyEquivalent: "")
        settingsItem.target = self
        llmMenu.addItem(settingsItem)

        llmItem.submenu = llmMenu
        menu.addItem(llmItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit VoiceInput", action: #selector(quitApp(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Menu Actions

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        LanguageManager.shared.selectedIndex = sender.tag
        buildMenu()
    }

    @objc private func toggleQwenASR(_ sender: NSMenuItem) {
        qwenASRClient.config.enabled.toggle()
        qwenASRClient.config.save()
        buildMenu()
    }

    @objc private func toggleLLM(_ sender: NSMenuItem) {
        llmRefiner.config.enabled.toggle()
        llmRefiner.config.save()
        buildMenu()
    }

    @objc private func openSettings(_ sender: NSMenuItem) {
        settingsController.show()
    }

    @objc private func quitApp(_ sender: NSMenuItem) {
        NSApp.terminate(nil)
    }

    // MARK: - Config reload

    private func reloadConfigs() {
        qwenASRClient.config = QwenASRClient.Config.load()
        llmRefiner.config = LLMRefiner.Config.load()
        buildMenu()
    }

    // MARK: - Recording Session

    private func startSession() {
        guard !isRecording else { return }
        isRecording = true
        currentTranscription = ""

        // Create and show capsule
        let panel = CapsulePanel()
        capsulePanel = panel
        panel.showAnimated()

        // Setup speech recognizer callbacks
        speechRecognizer.onResult = { [weak self] text, isFinal in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.currentTranscription = text
                self.capsulePanel?.updateText(text)
            }
        }

        speechRecognizer.onError = { error in
            print("[VoiceInput] Speech recognition error: \(error)")
        }

        // Start speech recognizer
        speechRecognizer.start(locale: LanguageManager.shared.currentLocale)

        // Setup audio engine callbacks
        audioEngine.onLevel = { [weak self] level in
            DispatchQueue.main.async {
                self?.capsulePanel?.updateLevel(CGFloat(level))
            }
        }

        audioEngine.onBuffer = { [weak self] buffer, time in
            self?.speechRecognizer.appendBuffer(buffer)
        }

        // Start audio engine
        audioEngine.start()
    }

    private func endSession() {
        guard isRecording else { return }
        isRecording = false

        // Stop audio engine and get WAV file
        let wavURL = audioEngine.stop()

        // Stop speech recognizer
        speechRecognizer.stop()

        let text = currentTranscription.trimmingCharacters(in: .whitespacesAndNewlines)

        // If no text, just hide and return
        guard !text.isEmpty else {
            capsulePanel?.hideAnimated { [weak self] in
                self?.capsulePanel = nil
            }
            cleanupWAV(wavURL)
            return
        }

        // Process pipeline
        Task { @MainActor in
            var finalText = text
            defer { cleanupWAV(wavURL) }

            // Step A: Qwen3-ASR (if enabled)
            if qwenASRClient.config.enabled, let wavURL = wavURL {
                capsulePanel?.updateStatus(.recognizing)
                capsulePanel?.updateText("Recognizing...")
                do {
                    let qwenResult = try await qwenASRClient.transcribe(
                        audioFileURL: wavURL,
                        language: LanguageManager.shared.currentLocale
                    )
                    if !qwenResult.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        finalText = qwenResult.trimmingCharacters(in: .whitespacesAndNewlines)
                        capsulePanel?.updateText(finalText)
                    }
                } catch {
                    print("[VoiceInput] Qwen ASR error (falling back to Apple Speech): \(error)")
                }
            }

            // Step B: LLM refinement (if enabled and configured)
            if llmRefiner.config.enabled && llmRefiner.config.isConfigured {
                capsulePanel?.updateStatus(.refining)
                capsulePanel?.updateText("Refining...")
                do {
                    let refined = try await llmRefiner.refine(text: finalText)
                    if !refined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        finalText = refined.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } catch {
                    print("[VoiceInput] LLM refinement error: \(error)")
                }
            }

            // Step C: Inject text
            capsulePanel?.updateText(finalText)

            // Brief pause to show final text
            try? await Task.sleep(nanoseconds: 200_000_000) // 200ms

            textInjector.inject(text: finalText)

            // Step D: Hide capsule
            capsulePanel?.hideAnimated { [weak self] in
                self?.capsulePanel = nil
            }
        }
    }

    private func cleanupWAV(_ url: URL?) {
        guard let url = url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
