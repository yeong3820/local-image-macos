import Foundation

/// 선택형 로컬 LLM 프롬프트 확장 클라이언트 (oMLX / llama-server OpenAI 호환 API).
/// 이미지 앱은 이 서버가 없어도 100% 독립 동작하며, 사용자가 버튼을 눌렀을 때만 호출합니다.
struct PromptEnhancerClient {
    let baseURL: String
    let preferredModelId: String

    func enhance(prompt: String, targetModelName: String, keepKoreanText: Bool) async throws -> String {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let modelId = try await resolveModelId(base: base)

        guard let url = URL(string: "\(base)/chat/completions") else {
            throw URLError(.badURL)
        }

        let systemPrompt: String
        if keepKoreanText {
            systemPrompt = """
            You are an expert image-generation prompt engineer for \(targetModelName).
            Expand the user's request into a vivid, detailed scene caption (composition, subject details, lighting, textures, lens/style).
            If the user asks for Korean text inside the image, keep the exact Korean text in quotes and describe typography/placement clearly.
            Output ONLY the final prompt text with no markdown, no explanations, and no quotes wrapping the entire response.
            """
        } else {
            systemPrompt = """
            You are an expert image-generation prompt engineer for \(targetModelName).
            Translate and expand the user's Korean or short request into one rich, natural English scene caption (framing, subject, environment, lighting, textures, color palette, photography or art style).
            Output ONLY the final English prompt with no explanations, no bullets, and no surrounding quotes.
            """
        }

        let payload: [String: Any] = [
            "model": modelId,
            "temperature": 0.6,
            "max_tokens": 360,
            "stream": false,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": prompt]
            ]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 90
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "PromptEnhancer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "로컬 LLM 서버 응답 오류 (\(base)). oMLX 또는 로컬 LLM 서버가 실행 중인지 확인하세요."]
            )
        }

        struct ChatResp: Decodable {
            struct Choice: Decodable {
                struct Msg: Decodable { let content: String? }
                let message: Msg
            }
            let choices: [Choice]
        }

        let decoded = try JSONDecoder().decode(ChatResp.self, from: data)
        let raw = decoded.choices.first?.message.content ?? ""
        let cleaned = stripThinkTags(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw NSError(domain: "PromptEnhancer", code: 2, userInfo: [NSLocalizedDescriptionKey: "로컬 LLM이 빈 응답을 반환했습니다."])
        }
        return cleaned
    }

    private func resolveModelId(base: String) async throws -> String {
        let trimmed = preferredModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }

        guard let url = URL(string: "\(base)/models") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.cannotConnectToHost)
            }
            struct ModelsResp: Decodable {
                struct Item: Decodable { let id: String }
                let data: [Item]
            }
            let decoded = try JSONDecoder().decode(ModelsResp.self, from: data)
            if let first = decoded.data.first?.id { return first }
            throw NSError(domain: "PromptEnhancer", code: 3, userInfo: [NSLocalizedDescriptionKey: "로컬 LLM 서버에 사용 가능한 모델이 없습니다."])
        } catch {
            throw NSError(
                domain: "PromptEnhancer",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "로컬 LLM 서버(\(base))에 연결할 수 없습니다. 필요 시 LocalLLM 앱 또는 oMLX를 먼저 실행하세요."]
            )
        }
    }

    private func stripThinkTags(_ text: String) -> String {
        var result = text
        while let start = result.range(of: "<think>"), let end = result.range(of: "</think>") {
            if start.lowerBound <= end.upperBound {
                result.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                break
            }
        }
        return result
    }
}
