import Foundation

/// mflux 로컬 워커 서버(start-engine.sh) 온디맨드 기동·헬스체크·유휴 자동 종료 관리자
@MainActor
final class EngineManager: ObservableObject {
    @Published var status: EngineStatus = .stopped
    @Published var health: EngineHealth?
    @Published var logs: [String] = []
    @Published var isManagedByApp: Bool = false

    private var process: Process?
    private var idleTimer: Timer?
    private var lastActivityDate: Date = Date()

    func resolveStartScript(customPath: String) -> String? {
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [String] = []
        if !trimmed.isEmpty { candidates.append(trimmed) }

        // .app 번들 위치 기준 상위 프로젝트 scripts/start-engine.sh 자동 탐색
        let bundleURL = Bundle.main.bundleURL
        let parentFromDist = bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/start-engine.sh").path
        candidates.append(parentFromDist)
        candidates.append("/Volumes/sub drive/local-image-macos/scripts/start-engine.sh")

        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    func appendLog(_ line: String) {
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        logs.append("[\(ts)] \(line)")
        if logs.count > 250 {
            logs.removeFirst(logs.count - 250)
        }
    }

    func touchActivity(idleTimeoutSeconds: Int) {
        lastActivityDate = Date()
        scheduleIdleTimer(timeoutSeconds: idleTimeoutSeconds)
    }

    private func scheduleIdleTimer(timeoutSeconds: Int) {
        idleTimer?.invalidate()
        guard timeoutSeconds > 0 else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.isManagedByApp, self.status == .running else { return }
                let elapsed = Date().timeIntervalSince(self.lastActivityDate)
                if elapsed >= Double(timeoutSeconds) {
                    self.appendLog("유휴 시간(\(timeoutSeconds)초) 경과 → 로컬 엔진 자동 종료")
                    self.stopEngine()
                }
            }
        }
    }

    func refreshHealth(settings: AppSettings) async -> EngineHealth? {
        let client = ImageEngineClient(baseURL: settings.engineBaseURL)
        do {
            let h = try await client.fetchHealth(modelDir: settings.modelDirectory)
            self.health = h
            if h.status == "busy" {
                self.status = .busy(message: "생성 중...")
            } else {
                self.status = .running
            }
            return h
        } catch {
            if process == nil || process?.isRunning == false {
                if case .starting = status {
                    // 시작 대기 중
                } else {
                    status = .stopped
                }
            }
            self.health = nil
            return nil
        }
    }

    func ensureRunning(settings: AppSettings) async -> Bool {
        if let h = await refreshHealth(settings: settings) {
            appendLog("기존 로컬 이미지 엔진 연결됨 (서버 RSS \(Int(h.serverRssMB)) MB)")
            touchActivity(idleTimeoutSeconds: settings.idleTimeoutSeconds)
            return true
        }

        guard let scriptPath = resolveStartScript(customPath: settings.engineScriptPath) else {
            let msg = "엔진 스크립트를 찾을 수 없습니다. 설정에서 scripts/start-engine.sh 경로를 확인하세요."
            status = .error(msg)
            appendLog(msg)
            return false
        }

        let (host, port) = settings.parsedHostAndPort
        status = .starting
        appendLog("로컬 이미지 엔진 시작: \(scriptPath) (\(host):\(port))")

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = [scriptPath]

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        env["LOCAL_IMAGE_HOST"] = host
        env["LOCAL_IMAGE_PORT"] = String(port)
        env["LOCAL_IMAGE_MODEL_DIR"] = settings.modelDirectory
        env["LOCAL_IMAGE_OUTPUT_DIR"] = settings.outputDirectory
        env["LOCAL_IMAGE_IDLE_TTL"] = String(settings.idleTimeoutSeconds)
        env["LOCAL_IMAGE_MLX_CACHE_LIMIT_GB"] = String(format: "%.1f", settings.cacheLimitGB)
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            let lines = text.split(whereSeparator: \.isNewline).map(String.init)
            Task { @MainActor [weak self] in
                for line in lines where !line.isEmpty {
                    self?.appendLog(line)
                }
            }
        }

        proc.terminationHandler = { [weak self] terminated in
            pipe.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.appendLog("로컬 이미지 엔진 종료됨 (code: \(terminated.terminationStatus))")
                self.process = nil
                self.isManagedByApp = false
                if self.status.isRunning {
                    self.status = .stopped
                } else if case .starting = self.status {
                    self.status = .error("엔진 시작 실패 (code: \(terminated.terminationStatus))")
                }
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.isManagedByApp = true
        } catch {
            let msg = "엔진 실행 실패: \(error.localizedDescription)"
            status = .error(msg)
            appendLog(msg)
            return false
        }

        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if proc.isRunning == false { return false }
            if await refreshHealth(settings: settings) != nil {
                appendLog("로컬 이미지 엔진 준비 완료")
                touchActivity(idleTimeoutSeconds: settings.idleTimeoutSeconds)
                return true
            }
        }

        status = .error("엔진 응답 시간 초과 (16초)")
        appendLog("로컬 이미지 엔진 헬스체크 타임아웃")
        return false
    }

    func unloadAndStop(settings: AppSettings) async {
        let client = ImageEngineClient(baseURL: settings.engineBaseURL)
        await client.unload()
        stopEngine()
    }

    func stopEngine() {
        idleTimer?.invalidate()
        idleTimer = nil

        if let proc = process, proc.isRunning {
            appendLog("로컬 이미지 엔진 종료 요청 (SIGTERM) → 메모리 100% 반환")
            proc.terminate()
            let deadline = Date().addingTimeInterval(1.5)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        process = nil
        isManagedByApp = false
        health = nil
        status = .stopped
    }
}
