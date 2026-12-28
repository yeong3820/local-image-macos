import Foundation

enum GenerationMode: String, Codable, CaseIterable, Identifiable {
    case t2i = "t2i"
    case edit = "edit"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .t2i: return "이미지 생성"
        case .edit: return "이미지 편집"
        }
    }
}

struct AspectPreset: Identifiable, Hashable {
    let id: String
    let label: String
    let width: Int
    let height: Int
    let warning: String?

    static let presets: [AspectPreset] = [
        AspectPreset(id: "1:1", label: "1:1 (1024)", width: 1024, height: 1024, warning: nil),
        AspectPreset(id: "16:9", label: "16:9 (1344×768)", width: 1344, height: 768, warning: nil),
        AspectPreset(id: "9:16", label: "9:16 (768×1344)", width: 768, height: 1344, warning: nil),
        AspectPreset(id: "4:3", label: "4:3 (1152×896)", width: 1152, height: 896, warning: nil),
        AspectPreset(id: "3:4", label: "3:4 (896×1152)", width: 896, height: 1152, warning: nil),
        AspectPreset(id: "fast", label: "고속 (768×768)", width: 768, height: 768, warning: nil),
        AspectPreset(id: "2k", label: "2K (2048×2048)", width: 2048, height: 2048, warning: "메모리·시간 4배 증가")
    ]
}

struct CatalogDocument: Codable {
    let schemaVersion: String
    let updatedAt: String
    let description: String?
    let models: [ImageCatalogModel]
}

struct ImageCatalogModel: Codable, Identifiable, Hashable {
    let id: String
    let family: String
    let displayName: String
    let role: String
    let roleLabel: String?
    let platform: String
    let engine: String
    let mfluxFamily: String?
    let quantization: String
    let quantizeBits: Int?
    let repoId: String
    let localDirName: String
    let estimatedDiskGB: Double
    let minMemoryGB: Int
    let defaultWidth: Int
    let defaultHeight: Int
    let defaultSteps: Int
    let defaultGuidance: Double
    let supportsT2I: Bool
    let supportsEdit: Bool
    let maxReferenceImages: Int
    let supportsRGBA: Bool
    let supportsKoreanText: Bool
    let requiresHfAuth: Bool
    let license: String
    let eloScore: Int?
    let status: String
    let notes: String

    // 런타임 로컬 상태 (서버 또는 로컬 스캔으로 채움)
    var installed: Bool?
    var localPath: String?
    var diskSizeGB: Double?

    var isInstalled: Bool { installed ?? false }
    var badgeText: String {
        if let roleLabel, !roleLabel.isEmpty { return roleLabel }
        switch role {
        case "primary_general": return "범용·상업"
        case "primary_text_rgba": return "한글·투명"
        case "fast_apache": return "초고속·오픈"
        case "fast_draft": return "초고속"
        default: return "사용자"
        }
    }
}

enum EngineStatus: Equatable {
    case stopped
    case starting
    case running
    case busy(message: String)
    case error(String)

    var isRunning: Bool {
        switch self {
        case .running, .busy: return true
        default: return false
        }
    }

    var label: String {
        switch self {
        case .stopped: return "대기 중 (0 GB)"
        case .starting: return "엔진 시작 중..."
        case .running: return "준비됨 (대기 0 GB)"
        case .busy(let msg): return msg
        case .error(let msg): return "오류: \(msg)"
        }
    }
}

struct EngineHealth: Codable {
    let status: String
    let engine: String
    let activeJobId: String?
    let loadedModelId: String?
    let memoryUsedGB: Double
    let memoryTotalGB: Double
    let serverRssMB: Double
    let workerRssGB: Double
    let idleSeconds: Double
    let modelDir: String?

    enum CodingKeys: String, CodingKey {
        case status, engine
        case activeJobId = "active_job_id"
        case loadedModelId = "loaded_model_id"
        case memoryUsedGB = "memory_used_gb"
        case memoryTotalGB = "memory_total_gb"
        case serverRssMB = "server_rss_mb"
        case workerRssGB = "worker_rss_gb"
        case idleSeconds = "idle_seconds"
        case modelDir = "model_dir"
    }
}

struct JobProgress: Codable, Equatable {
    let jobId: String
    let modelId: String
    let status: String
    let phase: String
    let step: Int
    let totalSteps: Int
    let progress: Double
    let elapsedSeconds: Double
    let loadSeconds: Double?
    let seed: Int?
    let width: Int
    let height: Int
    let hasAlpha: Bool?
    let outputPath: String?
    let peakMemoryGB: Double?
    let message: String
    let error: String?

    enum CodingKeys: String, CodingKey {
        case status, phase, step, progress, seed, width, height, message, error
        case jobId = "job_id"
        case modelId = "model_id"
        case totalSteps = "total_steps"
        case elapsedSeconds = "elapsed_seconds"
        case loadSeconds = "load_seconds"
        case hasAlpha = "has_alpha"
        case outputPath = "output_path"
        case peakMemoryGB = "peak_memory_gb"
    }

    var isTerminal: Bool {
        status == "completed" || status == "failed" || status == "cancelled"
    }
}

struct DownloadProgress: Codable {
    let downloadId: String
    let modelId: String
    let repoId: String?
    let targetDir: String?
    let status: String
    let message: String
    let done: Bool?
    let logs: [String]?

    enum CodingKeys: String, CodingKey {
        case status, message, done, logs
        case downloadId = "download_id"
        case modelId = "model_id"
        case repoId = "repo_id"
        case targetDir = "target_dir"
    }
}

struct GenerationItem: Identifiable, Hashable {
    let id: String
    let createdAt: Date
    let prompt: String
    let negativePrompt: String
    let modelId: String
    let modelName: String
    let mode: GenerationMode
    let width: Int
    let height: Int
    let steps: Int
    let guidance: Double
    let seed: Int
    let transparent: Bool
    let referenceImages: [String]
    let outputPath: String
    let elapsedSeconds: Double
    let peakMemoryGB: Double
    var isFavorite: Bool
}

struct AppSettings: Codable, Equatable {
    var engineBaseURL: String = "http://127.0.0.1:8120"
    var modelDirectory: String = "/Volumes/sub drive/models/image-mlx"
    var outputDirectory: String = "/Volumes/sub drive/local-image-macos/outputs"
    var engineScriptPath: String = "/Volumes/sub drive/local-image-macos/scripts/start-engine.sh"
    var idleTimeoutSeconds: Int = 300
    var lowRamMode: Bool = true
    var cacheLimitGB: Double = 2.0
    var stopEngineOnQuit: Bool = true

    // 선택형 로컬 LLM 프롬프트 확장 설정 (독립 동작 — 미연결 시 무시)
    var enablePromptEnhancer: Bool = true
    var llmBaseURL: String = "http://127.0.0.1:8000/v1"
    var llmModelId: String = ""
    var unloadImageBeforeLLM: Bool = true

    var parsedHostAndPort: (String, Int) {
        guard let url = URL(string: engineBaseURL), let host = url.host else {
            return ("127.0.0.1", 8120)
        }
        return (host, url.port ?? 8120)
    }

    static let storageKey = "LocalImageMac.AppSettings.v1"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
