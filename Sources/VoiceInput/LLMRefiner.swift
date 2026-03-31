import Foundation

enum LLMError: Error, LocalizedError {
    case notConfigured
    case apiError(String)
    case parseError

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "LLM is not configured"
        case .apiError(let msg):
            return "API error: \(msg)"
        case .parseError:
            return "Failed to parse LLM response"
        }
    }
}

final class LLMRefiner {

    struct Config {
        var baseURL: String
        var apiKey: String
        var model: String
        var enabled: Bool

        var isConfigured: Bool {
            !baseURL.isEmpty && !apiKey.isEmpty && !model.isEmpty
        }

        static func load() -> Config {
            let defaults = UserDefaults.standard
            return Config(
                baseURL: defaults.string(forKey: "llmBaseURL") ?? "",
                apiKey: defaults.string(forKey: "llmAPIKey") ?? "",
                model: defaults.string(forKey: "llmModel") ?? "",
                enabled: defaults.bool(forKey: "llmEnabled")
            )
        }

        func save() {
            let defaults = UserDefaults.standard
            defaults.set(baseURL, forKey: "llmBaseURL")
            defaults.set(apiKey, forKey: "llmAPIKey")
            defaults.set(model, forKey: "llmModel")
            defaults.set(enabled, forKey: "llmEnabled")
        }
    }

    private let systemPrompt = """
    You are a speech-recognition error corrector. Your task is to fix ONLY obvious speech recognition errors in the transcribed text. Rules:
    1. Fix Chinese homophone errors (谐音错误), e.g. 「的」vs「地」vs「得」when clearly wrong.
    2. Fix English technical terms that were incorrectly transcribed as Chinese, e.g. 「配森」→「Python」,「杰森」→「JSON」,「瑞安」→「React」,「诺德」→「Node」,「吉特」→「Git」,「哈伯」→「GitHub」,「API」should stay as「API」.
    3. Fix obvious misheard words where context makes the correct word unambiguous.
    4. DO NOT rewrite, rephrase, summarize, or polish the text.
    5. DO NOT add or remove punctuation beyond what's needed for fixes.
    6. DO NOT change anything that looks correct or that you're unsure about.
    7. If the entire input looks correct, return it EXACTLY as-is.
    8. Return ONLY the corrected text, nothing else. No explanations.
    """

    var config: Config

    init() {
        self.config = Config.load()
    }

    func refine(text: String) async throws -> String {
        guard config.isConfigured else {
            throw LLMError.notConfigured
        }

        let baseURL = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(baseURL)/chat/completions") else {
            throw LLMError.apiError("Invalid URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text],
            ],
            "temperature": 0.0,
            "max_tokens": 2048,
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            // On any error, return original text as fallback
            return text
        }

        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            return text
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return text
        }

        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? text : trimmed
    }

    func testConnection() async throws -> String {
        let result = try await refine(text: "这是一个测试，用来验证连接是否正常。配森是一个编程语言。")
        return "Connected. Test: \(result)"
    }
}
