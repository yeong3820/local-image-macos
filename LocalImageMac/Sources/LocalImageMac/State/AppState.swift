import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {
    // 설정 및 엔진
    @Published var settings: AppSettings {
        didSet { settings.save() }
    }
    @Published var engineManager = EngineManager()
    @Published var memorySnapshot: MemorySnapshot = SystemMonitor.currentMemory()

    // 카탈로그 및 선택 모델
    @Published var catalogModels: [ImageCatalogModel] = []
    @Published var selectedModelId: String = ""

    // 생성/편집 입력 상태
    @Published var mode: GenerationMode = .t2i
    @Published var prompt: String = ""
    @Published var negativePrompt: String = ""
    @Published var width: Int = 1024
    @Published var height: Int = 1024
    @Published var steps: Int = 16
    @Published var guidance: Double = 1.0
    @Published var useFixedSeed: Bool = false
    @Published var fixedSeedText: String = "42"
    @Published var transparent: Bool = false
    @Published var referenceImages: [String] = []
    @Published var strength: Double = 0.85

    // 실행 및 진행률 상태
    @Published var isGenerating: Bool = false
    @Published var isEnhancingPrompt: Bool = false
    @Published var activeJob: JobProgress?
    @Published var errorBanner: String?
    @Published var infoToast: String?

    // 갤러리 및 선택 항목
    @Published var history: [GenerationItem] = []
    @Published var selectedItemId: String?
    @Published var searchQuery: String = ""
    @Published var favoritesOnly: Bool = false

    // 캔버스 표시 옵션
    @Published var showSidebar: Bool = true
    @Published var showControlPanel: Bool = true
    @Published var showCheckerboard: Bool = true
    @Published var showOriginalCompare: Bool = false
    @Published var zoomScale: Double = 1.0

    // 모달 시트 & 다운로드
    @Published var showModelManager: Bool = false
    @Published var showSettings: Bool = false
    @Published var activeDownloads: [String: DownloadProgress] = [:]

    private let store = HistoryStore()
    private var generationTask: Task<Void, Never>?
    private var memoryTimer: Timer?

    var selectedModel: ImageCatalogModel? {
        catalogModels.first(where: { $0.id == selectedModelId })
            ?? installedModels.first
            ?? catalogModels.first
    }

    var installedModels: [ImageCatalogModel] {
        catalogModels.filter(\.isInstalled)
    }

    var selectedItem: GenerationItem? {
        guard let selectedItemId else { return nil }
        return history.first(where: { $0.id == selectedItemId })
    }

    var filteredHistory: [GenerationItem] {
        history.filter { item in
            if favoritesOnly && !item.isFavorite { return false }
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return item.prompt.lowercased().contains(q) || item.modelName.lowercased().contains(q)
        }
    }

    init() {
        self.settings = AppSettings.load()
        self.history = store.fetchAll()
        self.selectedItemId = history.first?.id
        loadLocalCatalogAndScan()
        startMemoryMonitor()
        Task {
            _ = await engineManager.refreshHealth(settings: settings)
            await syncModelsFromEngineIfRunning()
        }
    }

    private func startMemoryMonitor() {
        memoryTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.memorySnapshot = SystemMonitor.currentMemory()
            }
        }
    }

    func handleAppTermination() {
        generationTask?.cancel()
        if settings.stopEngineOnQuit {
            engineManager.stopEngine()
        }
    }

    // MARK: - 카탈로그 로딩 & 로컬 스캔 (엔진 미기동 상태에서도 0 MB로 즉시 동작)

    func loadLocalCatalogAndScan() {
        var loaded: [ImageCatalogModel] = []
        let candidatePaths: [URL] = [
            URL(fileURLWithPath: "/Volumes/sub drive/local-image-macos/spec/models.catalog.json"),
            Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("spec/models.catalog.json"),
            Bundle.main.url(forResource: "models.catalog", withExtension: "json")
        ].compactMap { $0 }

        for url in candidatePaths {
            if let data = try? Data(contentsOf: url),
               let doc = try? JSONDecoder().decode(CatalogDocument.self, from: data) {
                loaded = doc.models.filter { $0.platform == "macos" }
                break
            }
        }

        let baseDir = URL(fileURLWithPath: settings.modelDirectory)
        let fm = FileManager.default
        var knownDirs = Set<String>()

        for idx in loaded.indices {
            let dirName = loaded[idx].localDirName
            knownDirs.insert(dirName)
            let full = baseDir.appendingPathComponent(dirName)
            let installed = directoryHasSafetensors(full)
            loaded[idx].installed = installed
            loaded[idx].localPath = full.path
            loaded[idx].diskSizeGB = installed ? directorySizeGB(full) : 0
        }

        // 사용자 커스텀 로컬 모델 폴더 자동 감지
        if let contents = try? fm.contentsOfDirectory(at: baseDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for child in contents where !child.lastPathComponent.hasPrefix(".") {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
                guard !knownDirs.contains(child.lastPathComponent), directoryHasSafetensors(child) else { continue }
                let lower = child.lastPathComponent.lowercased()
                let family: String
                if lower.contains("flux3") || lower.contains("flux-3") { family = "flux3" }
                else if lower.contains("qwen") { family = "qwen-2.1" }
                else if lower.contains("z-image") || lower.contains("zimage") { family = "z-image-turbo" }
                else { family = "flux2-klein-4b" }
                let sizeGB = directorySizeGB(child)
                loaded.append(ImageCatalogModel(
                    id: child.lastPathComponent,
                    family: family,
                    displayName: child.lastPathComponent,
                    role: "custom",
                    roleLabel: "사용자 모델",
                    platform: "macos",
                    engine: "mflux",
                    mfluxFamily: family,
                    quantization: "MLX",
                    quantizeBits: nil,
                    repoId: "",
                    localDirName: child.lastPathComponent,
                    estimatedDiskGB: sizeGB,
                    minMemoryGB: 16,
                    defaultWidth: 1024,
                    defaultHeight: 1024,
                    defaultSteps: lower.contains("turbo") ? 8 : 16,
                    defaultGuidance: 1.0,
                    supportsT2I: true,
                    supportsEdit: family == "flux3" || family == "qwen-2.1",
                    maxReferenceImages: (family == "flux3" || family == "qwen-2.1") ? 10 : 0,
                    supportsRGBA: family == "qwen-2.1",
                    supportsKoreanText: family == "qwen-2.1",
                    requiresHfAuth: false,
                    license: "사용자 로컬 모델",
                    eloScore: nil,
                    status: "custom",
                    notes: "로컬 폴더에서 자동 감지된 모델입니다.",
                    installed: true,
                    localPath: child.path,
                    diskSizeGB: sizeGB
                ))
            }
        }

        catalogModels = loaded
        if selectedModelId.isEmpty || !catalogModels.contains(where: { $0.id == selectedModelId }) {
            if let firstInstalled = catalogModels.first(where: \.isInstalled) {
                selectModel(firstInstalled.id)
            } else if let first = catalogModels.first {
                selectModel(first.id)
            }
        }
    }

    func syncModelsFromEngineIfRunning() async {
        guard engineManager.status.isRunning else {
            loadLocalCatalogAndScan()
            return
        }
        let client = ImageEngineClient(baseURL: settings.engineBaseURL)
        if let models = try? await client.fetchModels(modelDir: settings.modelDirectory), !models.isEmpty {
            catalogModels = models
            if selectedModelId.isEmpty || !catalogModels.contains(where: { $0.id == selectedModelId }) {
                if let firstInstalled = models.first(where: \.isInstalled) {
                    selectModel(firstInstalled.id)
                }
            }
        }
    }

    func selectModel(_ id: String) {
        selectedModelId = id
        guard let model = catalogModels.first(where: { $0.id == id }) else { return }
        steps = model.defaultSteps
        guidance = model.defaultGuidance
        if !model.supportsRGBA {
            transparent = false
        }
        if !model.supportsEdit && mode == .edit {
            mode = .t2i
        }
    }

    func applyPreset(_ preset: AspectPreset) {
        width = preset.width
        height = preset.height
    }

    func startNewWork() {
        selectedItemId = nil
        showOriginalCompare = false
        errorBanner = nil
        zoomScale = 1.0
    }

    // MARK: - 이미지 생성 및 편집

    func generate() {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else {
            errorBanner = "프롬프트를 입력해 주세요."
            return
        }
        guard let model = selectedModel else {
            errorBanner = "사용 가능한 모델이 없습니다. 모델 매니저(⌘M)에서 모델을 먼저 다운로드하세요."
            return
        }
        guard model.isInstalled else {
            errorBanner = "\(model.displayName) 모델이 설치되어 있지 않습니다. 모델 매니저(⌘M)에서 다운로드하세요."
            return
        }
        if mode == .edit && referenceImages.isEmpty {
            errorBanner = "편집 모드에서는 참조 이미지를 1장 이상 추가해 주세요."
            return
        }

        errorBanner = nil
        isGenerating = true
        showOriginalCompare = false
        let reqMode = mode
        let refs = (reqMode == .edit) ? referenceImages : []
        let parsedSeed: Int? = useFixedSeed ? Int(fixedSeedText.trimmingCharacters(in: .whitespaces)) : nil

        generationTask?.cancel()
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isGenerating = false
            }

            let ok = await self.engineManager.ensureRunning(settings: self.settings)
            guard ok else {
                self.errorBanner = "로컬 이미지 엔진을 시작하지 못했습니다. 설정의 로그를 확인하세요."
                return
            }

            let client = ImageEngineClient(baseURL: self.settings.engineBaseURL)
            let payload = ImageGenerationPayload(
                modelId: model.id,
                prompt: trimmedPrompt,
                negativePrompt: self.negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines),
                width: self.width,
                height: self.height,
                steps: self.steps,
                guidance: self.guidance,
                seed: parsedSeed,
                transparent: model.supportsRGBA ? self.transparent : false,
                lowRam: self.settings.lowRamMode,
                cacheLimitGB: self.settings.cacheLimitGB,
                referenceImages: refs,
                strength: self.strength,
                modelDir: self.settings.modelDirectory,
                outputDir: self.settings.outputDirectory
            )

            do {
                let jobId = try await client.submitJob(payload: payload, isEdit: reqMode == .edit)
                self.engineManager.status = .busy(message: "모델 로딩 중...")

                var finished = false
                for try await event in client.streamJobEvents(jobId: jobId) {
                    if Task.isCancelled { break }
                    self.activeJob = event
                    self.engineManager.status = .busy(message: event.message)

                    if event.status == "completed", let outPath = event.outputPath {
                        finished = true
                        self.recordCompletedJob(
                            event: event,
                            outPath: outPath,
                            prompt: trimmedPrompt,
                            negativePrompt: payload.negativePrompt,
                            model: model,
                            mode: reqMode,
                            guidance: payload.guidance,
                            parsedSeed: parsedSeed,
                            transparent: payload.transparent,
                            refs: refs
                        )
                        break
                    } else if event.status == "failed" {
                        finished = true
                        self.errorBanner = event.error ?? event.message
                        break
                    } else if event.status == "cancelled" {
                        finished = true
                        self.showToast("생성이 중단되었습니다.")
                        break
                    }
                }

                // SSE 스트림이 일찍 종료되었을 경우 최종 작업 상태 폴백 확인
                if !finished && !Task.isCancelled {
                    if let snap = try? await client.fetchJob(jobId: jobId) {
                        if snap.status == "completed", let outPath = snap.outputPath {
                            self.recordCompletedJob(
                                event: snap,
                                outPath: outPath,
                                prompt: trimmedPrompt,
                                negativePrompt: payload.negativePrompt,
                                model: model,
                                mode: reqMode,
                                guidance: payload.guidance,
                                parsedSeed: parsedSeed,
                                transparent: payload.transparent,
                                refs: refs
                            )
                        } else if snap.status == "failed" {
                            self.errorBanner = snap.error ?? snap.message
                        }
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.errorBanner = error.localizedDescription
                }
            }

            self.activeJob = nil
            self.isGenerating = false
            self.engineManager.status = .running
            self.engineManager.touchActivity(idleTimeoutSeconds: self.settings.idleTimeoutSeconds)
            try? await Task.sleep(nanoseconds: 350_000_000)
            _ = await self.engineManager.refreshHealth(settings: self.settings)
        }
    }

    private func recordCompletedJob(
        event: JobProgress,
        outPath: String,
        prompt: String,
        negativePrompt: String,
        model: ImageCatalogModel,
        mode: GenerationMode,
        guidance: Double,
        parsedSeed: Int?,
        transparent: Bool,
        refs: [String]
    ) {
        let item = GenerationItem(
            id: event.jobId,
            createdAt: Date(),
            prompt: prompt,
            negativePrompt: negativePrompt,
            modelId: model.id,
            modelName: model.displayName,
            mode: mode,
            width: event.width,
            height: event.height,
            steps: event.totalSteps,
            guidance: guidance,
            seed: event.seed ?? (parsedSeed ?? 0),
            transparent: event.hasAlpha ?? transparent,
            referenceImages: refs,
            outputPath: outPath,
            elapsedSeconds: event.elapsedSeconds,
            peakMemoryGB: event.peakMemoryGB ?? 0,
            isFavorite: false
        )
        self.store.insert(item)
        self.history.insert(item, at: 0)
        self.selectedItemId = item.id
        self.zoomScale = 1.0
        self.showToast("생성 완료 (\(String(format: "%.1f", event.elapsedSeconds))초 · 피크 \(String(format: "%.1f", event.peakMemoryGB ?? 0)) GB)")
    }

    func cancelGeneration() {
        let jobId = activeJob?.jobId
        generationTask?.cancel()
        Task {
            if let jobId {
                let client = ImageEngineClient(baseURL: settings.engineBaseURL)
                await client.cancelJob(jobId: jobId)
            }
            _ = await engineManager.refreshHealth(settings: settings)
        }
    }

    func unloadEngine() {
        generationTask?.cancel()
        Task {
            await engineManager.unloadAndStop(settings: settings)
            showToast("엔진 언로드 완료 · 통합 메모리 반환")
        }
    }

    func startEngineManually() {
        Task {
            let ok = await engineManager.ensureRunning(settings: settings)
            if ok {
                await syncModelsFromEngineIfRunning()
                showToast("로컬 이미지 엔진 준비 완료")
            }
        }
    }

    // MARK: - 선택형 로컬 LLM 프롬프트 확장 (독립 동작)

    func enhancePromptWithLocalLLM() {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorBanner = "확장할 프롬프트를 먼저 입력해 주세요."
            return
        }
        guard !isEnhancingPrompt else { return }

        errorBanner = nil
        isEnhancingPrompt = true
        let modelName = selectedModel?.displayName ?? "FLUX 3 Image Klein"
        let keepKorean = selectedModel?.supportsKoreanText ?? false

        Task {
            defer { isEnhancingPrompt = false }
            if settings.unloadImageBeforeLLM && engineManager.status.isRunning && !isGenerating {
                await engineManager.unloadAndStop(settings: settings)
            }
            let client = PromptEnhancerClient(
                baseURL: settings.llmBaseURL,
                preferredModelId: settings.llmModelId
            )
            do {
                let expanded = try await client.enhance(
                    prompt: trimmed,
                    targetModelName: modelName,
                    keepKoreanText: keepKorean
                )
                self.prompt = expanded
                self.showToast("로컬 LLM으로 프롬프트를 상세화했습니다.")
            } catch {
                self.errorBanner = error.localizedDescription
            }
        }
    }

    // MARK: - 참조 이미지 및 파일 액션

    func pickReferenceImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .webP, .tiff, .heic]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "편집·참조할 이미지를 선택하세요 (최대 10장)"
        guard panel.runModal() == .OK else { return }
        addReferenceURLs(panel.urls)
    }

    func addReferenceURLs(_ urls: [URL]) {
        let maxCount = max(1, selectedModel?.maxReferenceImages ?? 10)
        for url in urls {
            let path = url.path
            guard !referenceImages.contains(path), referenceImages.count < maxCount else { continue }
            referenceImages.append(path)
        }
        if !referenceImages.isEmpty && (selectedModel?.supportsEdit ?? true) {
            mode = .edit
        }
    }

    func removeReferenceImage(at index: Int) {
        guard referenceImages.indices.contains(index) else { return }
        referenceImages.remove(at: index)
    }

    func sendSelectedImageToReferences() {
        guard let item = selectedItem else { return }
        addReferenceURLs([URL(fileURLWithPath: item.outputPath)])
        showToast("참조 이미지에 추가되었습니다.")
    }

    func restoreParameters(from item: GenerationItem) {
        prompt = item.prompt
        negativePrompt = item.negativePrompt
        if catalogModels.contains(where: { $0.id == item.modelId }) {
            selectedModelId = item.modelId
        }
        mode = item.mode
        width = item.width
        height = item.height
        steps = item.steps
        guidance = item.guidance
        useFixedSeed = true
        fixedSeedText = String(item.seed)
        transparent = item.transparent
        referenceImages = item.referenceImages.filter { FileManager.default.fileExists(atPath: $0) }
        showToast("파라미터와 시드(\(item.seed))를 복원했습니다.")
    }

    func saveSelectedImageAs() {
        guard let item = selectedItem,
              FileManager.default.fileExists(atPath: item.outputPath) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = URL(fileURLWithPath: item.outputPath).lastPathComponent
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: item.outputPath), to: dest)
            showToast("저장 완료: \(dest.lastPathComponent)")
        } catch {
            errorBanner = "저장 실패: \(error.localizedDescription)"
        }
    }

    func copySelectedImageToClipboard() {
        guard let item = selectedItem,
              let image = NSImage(contentsOfFile: item.outputPath) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
        showToast("이미지를 클립보드에 복사했습니다.")
    }

    func revealInFinder(path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    func toggleFavorite(_ item: GenerationItem) {
        guard let idx = history.firstIndex(where: { $0.id == item.id }) else { return }
        let next = !history[idx].isFavorite
        history[idx].isFavorite = next
        store.toggleFavorite(id: item.id, isFavorite: next)
    }

    func deleteHistoryItem(_ item: GenerationItem, removeFile: Bool = false) {
        store.delete(id: item.id)
        history.removeAll(where: { $0.id == item.id })
        if removeFile {
            try? FileManager.default.removeItem(atPath: item.outputPath)
        }
        if selectedItemId == item.id {
            selectedItemId = history.first?.id
        }
    }

    // MARK: - 모델 매니저 다운로드 / 삭제

    func downloadModel(_ model: ImageCatalogModel) {
        Task {
            let ok = await engineManager.ensureRunning(settings: settings)
            guard ok else {
                errorBanner = "모델 다운로드를 위해 로컬 엔진을 시작하지 못했습니다."
                return
            }
            let client = ImageEngineClient(baseURL: settings.engineBaseURL)
            do {
                let started = try await client.startDownload(modelId: model.id, modelDir: settings.modelDirectory)
                activeDownloads[model.id] = started

                while true {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    let snap = try await client.fetchDownloadStatus(downloadId: started.downloadId)
                    activeDownloads[model.id] = snap
                    if snap.done == true || snap.status == "completed" || snap.status == "failed" {
                        if snap.status == "completed" {
                            showToast("\(model.displayName) 다운로드 완료!")
                            loadLocalCatalogAndScan()
                            await syncModelsFromEngineIfRunning()
                        } else {
                            errorBanner = "\(model.displayName) 다운로드 실패: \(snap.message)"
                        }
                        break
                    }
                }
            } catch {
                errorBanner = "다운로드 오류: \(error.localizedDescription)"
            }
        }
    }

    func deleteInstalledModel(_ model: ImageCatalogModel) {
        guard let localPath = model.localPath,
              FileManager.default.fileExists(atPath: localPath) else { return }
        do {
            try FileManager.default.removeItem(atPath: localPath)
            loadLocalCatalogAndScan()
            showToast("\(model.displayName) 삭제 완료")
        } catch {
            errorBanner = "모델 삭제 실패: \(error.localizedDescription)"
        }
    }

    func showToast(_ msg: String) {
        infoToast = msg
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if self.infoToast == msg {
                self.infoToast = nil
            }
        }
    }

    // MARK: - 파일 유틸

    private func directoryHasSafetensors(_ dir: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return false }
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return false }
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension == "safetensors" { return true }
        }
        return false
    }

    private func directorySizeGB(_ dir: URL) -> Double {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return (Double(total) / (1024 * 1024 * 1024) * 100).rounded() / 100
    }
}
