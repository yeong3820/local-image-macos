import Foundation

struct ImageGenerationPayload: Encodable {
    let modelId: String
    let prompt: String
    let negativePrompt: String
    let width: Int
    let height: Int
    let steps: Int
    let guidance: Double
    let seed: Int?
    let transparent: Bool
    let lowRam: Bool
    let cacheLimitGB: Double
    let referenceImages: [String]
    let strength: Double
    let modelDir: String
    let outputDir: String

    enum CodingKeys: String, CodingKey {
        case prompt, width, height, steps, guidance, seed, transparent, strength
        case modelId = "model_id"
        case negativePrompt = "negative_prompt"
        case lowRam = "low_ram"
        case cacheLimitGB = "cache_limit_gb"
        case referenceImages = "reference_images"
        case modelDir = "model_dir"
        case outputDir = "output_dir"
    }
}

struct ImageEngineClient {
    let baseURL: String

    private func endpoint(_ path: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + path) else {
            throw URLError(.badURL)
        }
        return url
    }

    func fetchHealth(modelDir: String) async throws -> EngineHealth {
        var components = URLComponents(url: try endpoint("/v1/health"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "model_dir", value: modelDir)]
        var req = URLRequest(url: components.url!)
        req.timeoutInterval = 3.0
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response, data: data)
        return try JSONDecoder().decode(EngineHealth.self, from: data)
    }

    func fetchModels(modelDir: String) async throws -> [ImageCatalogModel] {
        var components = URLComponents(url: try endpoint("/v1/models"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "model_dir", value: modelDir)]
        var req = URLRequest(url: components.url!)
        req.timeoutInterval = 5.0
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response, data: data)
        struct Resp: Decodable { let data: [ImageCatalogModel] }
        return try JSONDecoder().decode(Resp.self, from: data).data
    }

    func submitJob(payload: ImageGenerationPayload, isEdit: Bool) async throws -> String {
        let path = isEdit ? "/v1/images/edits" : "/v1/images/generations"
        var req = URLRequest(url: try endpoint(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)
        req.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response, data: data)
        struct Resp: Decodable { let job_id: String }
        return try JSONDecoder().decode(Resp.self, from: data).job_id
    }

    func fetchJob(jobId: String) async throws -> JobProgress {
        var req = URLRequest(url: try endpoint("/v1/jobs/\(jobId)"))
        req.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response, data: data)
        return try JSONDecoder().decode(JobProgress.self, from: data)
    }

    func streamJobEvents(jobId: String) -> AsyncThrowingStream<JobProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = URLRequest(url: try endpoint("/v1/jobs/\(jobId)/events"))
                    req.timeoutInterval = 3600
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        throw NSError(domain: "LocalImage", code: 1, userInfo: [NSLocalizedDescriptionKey: "SSE 연결 실패"])
                    }
                    let decoder = JSONDecoder()
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let jsonData = payload.data(using: .utf8) else { continue }
                        if let event = try? decoder.decode(JobProgress.self, from: jsonData) {
                            continuation.yield(event)
                            if event.isTerminal { break }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func cancelJob(jobId: String) async {
        guard let url = try? endpoint("/v1/jobs/\(jobId)/cancel") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 5
        _ = try? await URLSession.shared.data(for: req)
    }

    func unload() async {
        guard let url = try? endpoint("/v1/models/unload") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 5
        _ = try? await URLSession.shared.data(for: req)
    }

    func startDownload(modelId: String, modelDir: String) async throws -> DownloadProgress {
        var req = URLRequest(url: try endpoint("/v1/models/download"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = ["model_id": modelId, "model_dir": modelDir]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response, data: data)
        return try JSONDecoder().decode(DownloadProgress.self, from: data)
    }

    func fetchDownloadStatus(downloadId: String) async throws -> DownloadProgress {
        let req = URLRequest(url: try endpoint("/v1/models/download/\(downloadId)"))
        let (data, response) = try await URLSession.shared.data(for: req)
        try validate(response, data: data)
        return try JSONDecoder().decode(DownloadProgress.self, from: data)
    }

    private func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let detail = obj["detail"] as? String {
                throw NSError(domain: "LocalImage", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: detail])
            }
            let text = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "LocalImage", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: text])
        }
    }
}
