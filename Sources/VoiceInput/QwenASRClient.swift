import Foundation

enum QwenASRError: Error, LocalizedError {
    case serverNotRunning
    case transcriptionFailed(String)
    case parseError

    var errorDescription: String? {
        switch self {
        case .serverNotRunning:
            return "Qwen ASR server is not running"
        case .transcriptionFailed(let msg):
            return "Transcription failed: \(msg)"
        case .parseError:
            return "Failed to parse server response"
        }
    }
}

final class QwenASRClient {

    struct Config {
        var baseURL: String
        var enabled: Bool

        static func load() -> Config {
            let defaults = UserDefaults.standard
            let baseURL = defaults.string(forKey: "qwenASRBaseURL") ?? "http://127.0.0.1:8000"
            let enabled = defaults.bool(forKey: "qwenASREnabled")
            return Config(baseURL: baseURL, enabled: enabled)
        }

        func save() {
            let defaults = UserDefaults.standard
            defaults.set(baseURL, forKey: "qwenASRBaseURL")
            defaults.set(enabled, forKey: "qwenASREnabled")
        }
    }

    var config: Config

    init() {
        self.config = Config.load()
    }

    func transcribe(audioFileURL: URL, language: Locale?) async throws -> String {
        let fileData = try Data(contentsOf: audioFileURL)
        let boundary = UUID().uuidString

        let baseURL = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(baseURL)/v1/audio/transcriptions") else {
            throw QwenASRError.serverNotRunning
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()

        // file field
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n".data(using: .utf8)!)

        // model field
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"model\"\r\n\r\n".data(using: .utf8)!)
        body.append("Qwen/Qwen3-ASR-1.7B\r\n".data(using: .utf8)!)

        // language field (optional)
        if let language = language {
            let langID = language.identifier // e.g. "zh-CN", "en-US"
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"language\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(langID)\r\n".data(using: .utf8)!)
        }

        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw QwenASRError.serverNotRunning
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw QwenASRError.serverNotRunning
        }

        guard httpResponse.statusCode == 200 else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw QwenASRError.transcriptionFailed(msg)
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String else {
            throw QwenASRError.parseError
        }

        return text
    }

    func testConnection() async throws -> String {
        let baseURL = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: baseURL) else {
            throw QwenASRError.serverNotRunning
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5

        let (_, response): (Data, URLResponse)
        do {
            (_, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw QwenASRError.serverNotRunning
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw QwenASRError.serverNotRunning
        }

        return "Connected (HTTP \(httpResponse.statusCode))"
    }
}
