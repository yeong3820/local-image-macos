import AppKit
import SwiftUI

struct SettingsSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("설정")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Picker("", selection: $selectedTab) {
                    Text("일반 · 경로").tag(0)
                    Text("메모리 · LLM 연동").tag(1)
                    Text("엔진 로그").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 320)
                Spacer()
                Button("닫기") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            Group {
                if selectedTab == 0 {
                    generalTab
                } else if selectedTab == 1 {
                    memoryAndLLMTab
                } else {
                    logsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 640, height: 470)
    }

    private var generalTab: some View {
        Form {
            Section("로컬 이미지 엔진 (mflux)") {
                TextField("엔진 서버 URL", text: $appState.settings.engineBaseURL)
                HStack {
                    TextField("엔진 실행 스크립트", text: $appState.settings.engineScriptPath)
                    Button("찾기") { pickFile { appState.settings.engineScriptPath = $0 } }
                }
            }

            Section("저장 경로 (메인 SSD / 외장 드라이브 자유 전환)") {
                HStack {
                    TextField("모델 디렉토리", text: $appState.settings.modelDirectory)
                    Button("폴더 선택") {
                        pickFolder {
                            appState.settings.modelDirectory = $0
                            appState.loadLocalCatalogAndScan()
                        }
                    }
                }
                HStack {
                    TextField("생성 이미지 출력 폴더", text: $appState.settings.outputDirectory)
                    Button("폴더 선택") {
                        pickFolder { appState.settings.outputDirectory = $0 }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var memoryAndLLMTab: some View {
        Form {
            Section("24GB 통합 메모리 보호 (Apple Silicon MLX)") {
                Toggle("저메모리 모드 (--low-ram, 권장)", isOn: $appState.settings.lowRamMode)
                HStack {
                    Text("MLX 캐시 상한 (GB)")
                    Spacer()
                    Stepper(
                        value: $appState.settings.cacheLimitGB,
                        in: 1.0...8.0,
                        step: 0.5
                    ) {
                        Text(String(format: "%.1f GB", appState.settings.cacheLimitGB))
                            .monospacedDigit()
                    }
                }
                HStack {
                    Text("유휴 자동 종료 TTL (초)")
                    Spacer()
                    TextField("300", value: $appState.settings.idleTimeoutSeconds, format: .number)
                        .frame(width: 80)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("앱 종료 시 로컬 엔진 자동 종료 (메모리 0 유지)", isOn: $appState.settings.stopEngineOnQuit)
            }

            Section("선택형 로컬 LLM 프롬프트 확장 (독립 앱 연동)") {
                Toggle("프롬프트 확장 버튼 표시", isOn: $appState.settings.enablePromptEnhancer)
                TextField("로컬 LLM API URL (oMLX / llama-server)", text: $appState.settings.llmBaseURL)
                    .disabled(!appState.settings.enablePromptEnhancer)
                TextField("LLM 모델 ID (비워두면 자동 선택)", text: $appState.settings.llmModelId)
                    .disabled(!appState.settings.enablePromptEnhancer)
                Toggle("확장 요청 전 이미지 엔진 먼저 언로드 (메모리 충돌 방지)", isOn: $appState.settings.unloadImageBeforeLLM)
                    .disabled(!appState.settings.enablePromptEnhancer)
            }
        }
        .formStyle(.grouped)
    }

    private var logsTab: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if appState.engineManager.logs.isEmpty {
                        Text("엔진 로그가 아직 없습니다.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(16)
                    } else {
                        ForEach(Array(appState.engineManager.logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
            }
            .background(Color(nsColor: .textBackgroundColor))

            Divider()

            HStack {
                Button("로그 복사") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(appState.engineManager.logs.joined(separator: "\n"), forType: .string)
                    appState.showToast("엔진 로그를 복사했습니다.")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("엔진 즉시 종료") {
                    appState.unloadEngine()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)
        }
    }

    private func pickFolder(onSelect: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }

    private func pickFile(onSelect: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }
}
