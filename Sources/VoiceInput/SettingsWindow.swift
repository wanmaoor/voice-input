import AppKit
import SwiftUI

struct SettingsView: View {

    @State private var qwenEnabled: Bool
    @State private var qwenBaseURL: String
    @State private var qwenStatus: String = ""
    @State private var qwenTesting: Bool = false

    @State private var llmEnabled: Bool
    @State private var llmBaseURL: String
    @State private var llmAPIKey: String
    @State private var llmModel: String
    @State private var llmStatus: String = ""
    @State private var llmTesting: Bool = false

    var onSave: (() -> Void)?

    init() {
        let qwenConfig = QwenASRClient.Config.load()
        _qwenEnabled = State(initialValue: qwenConfig.enabled)
        _qwenBaseURL = State(initialValue: qwenConfig.baseURL)

        let llmConfig = LLMRefiner.Config.load()
        _llmEnabled = State(initialValue: llmConfig.enabled)
        _llmBaseURL = State(initialValue: llmConfig.baseURL)
        _llmAPIKey = State(initialValue: llmConfig.apiKey)
        _llmModel = State(initialValue: llmConfig.model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Qwen3-ASR Section
            GroupBox(label: Text("Qwen3-ASR (Local Speech Recognition)").font(.headline)) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Enable Local ASR", isOn: $qwenEnabled)

                    HStack {
                        Text("Server URL:")
                            .frame(width: 80, alignment: .trailing)
                        TextField("http://127.0.0.1:8000", text: $qwenBaseURL)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Button("Test Connection") {
                            testQwenConnection()
                        }
                        .disabled(qwenTesting)

                        if !qwenStatus.isEmpty {
                            Text(qwenStatus)
                                .font(.caption)
                                .foregroundColor(qwenStatus.hasPrefix("Connected") ? .green : .red)
                        }
                    }
                }
                .padding(8)
            }

            // LLM Refinement Section
            GroupBox(label: Text("LLM Text Refinement").font(.headline)) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Enable LLM Refinement", isOn: $llmEnabled)

                    HStack {
                        Text("API URL:")
                            .frame(width: 80, alignment: .trailing)
                        TextField("https://api.openai.com/v1", text: $llmBaseURL)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Text("API Key:")
                            .frame(width: 80, alignment: .trailing)
                        SecureField("sk-...", text: $llmAPIKey)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Text("Model:")
                            .frame(width: 80, alignment: .trailing)
                        TextField("gpt-4o-mini", text: $llmModel)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Button("Test Connection") {
                            testLLMConnection()
                        }
                        .disabled(llmTesting)

                        if !llmStatus.isEmpty {
                            Text(llmStatus)
                                .font(.caption)
                                .foregroundColor(llmStatus.hasPrefix("Connected") ? .green : .red)
                        }
                    }
                }
                .padding(8)
            }

            Spacer()

            HStack {
                Spacer()
                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440, height: 460)
    }

    private func save() {
        var qwenConfig = QwenASRClient.Config.load()
        qwenConfig.enabled = qwenEnabled
        qwenConfig.baseURL = qwenBaseURL
        qwenConfig.save()

        var llmConfig = LLMRefiner.Config.load()
        llmConfig.enabled = llmEnabled
        llmConfig.baseURL = llmBaseURL
        llmConfig.apiKey = llmAPIKey
        llmConfig.model = llmModel
        llmConfig.save()

        onSave?()
    }

    private func testQwenConnection() {
        qwenTesting = true
        qwenStatus = "Testing..."
        let client = QwenASRClient()
        client.config.baseURL = qwenBaseURL
        Task {
            do {
                let result = try await client.testConnection()
                await MainActor.run {
                    qwenStatus = result
                    qwenTesting = false
                }
            } catch {
                await MainActor.run {
                    qwenStatus = error.localizedDescription
                    qwenTesting = false
                }
            }
        }
    }

    private func testLLMConnection() {
        llmTesting = true
        llmStatus = "Testing..."
        let refiner = LLMRefiner()
        refiner.config = LLMRefiner.Config(baseURL: llmBaseURL, apiKey: llmAPIKey, model: llmModel, enabled: true)
        Task {
            do {
                let result = try await refiner.testConnection()
                await MainActor.run {
                    llmStatus = result
                    llmTesting = false
                }
            } catch {
                await MainActor.run {
                    llmStatus = error.localizedDescription
                    llmTesting = false
                }
            }
        }
    }
}

final class SettingsWindowController {

    private var window: NSWindow?
    var onSave: (() -> Void)?

    func show() {
        if let existingWindow = window {
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        var settingsView = SettingsView()
        settingsView.onSave = { [weak self] in
            self?.onSave?()
            self?.window?.close()
        }

        let hostingView = NSHostingView(rootView: settingsView)
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "VoiceInput Settings"
        newWindow.contentView = hostingView
        newWindow.center()
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = nil

        self.window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
