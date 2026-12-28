import SwiftUI

struct TopStatusBar: View {
    @EnvironmentObject private var appState: AppState

    private var statusColor: Color {
        switch appState.engineManager.status {
        case .stopped: return .secondary
        case .starting, .busy: return .orange
        case .running: return .green
        case .error: return .red
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            // 좌측: 사이드바 토글 + 모델 스위처
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    appState.showSidebar.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(.borderless)
            .help("갤러리 사이드바 토글 (⌘⇧S)")

            Menu {
                if !appState.installedModels.isEmpty {
                    Section("설치된 모델") {
                        ForEach(appState.installedModels) { model in
                            Button {
                                appState.selectModel(model.id)
                            } label: {
                                HStack {
                                    Text("\(model.displayName)  [\(model.badgeText)]")
                                    if model.id == appState.selectedModel?.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
                Divider()
                Button("모델 매니저 열기...") {
                    appState.showModelManager = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .foregroundStyle(Color.accentColor)
                    if let model = appState.selectedModel {
                        Text(model.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(model.badgeText)
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    } else {
                        Text("모델 선택")
                            .font(.system(size: 13, weight: .medium))
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            // 중앙: 엔진 상태 + 진행률 / 메모리 지표
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)

                if let job = appState.activeJob, appState.isGenerating {
                    Text("\(job.message) · \(String(format: "%.1fs", job.elapsedSeconds))")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                } else {
                    Text(appState.engineManager.status.label)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Divider()
                    .frame(height: 12)

                Text("RAM \(appState.memorySnapshot.formatted)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            .clipShape(Capsule())

            Spacer()

            // 우측: 언로드 / 모델 매니저 / 설정 / 우측 패널 토글
            HStack(spacing: 6) {
                if appState.engineManager.status.isRunning || appState.isGenerating {
                    Button {
                        appState.unloadEngine()
                    } label: {
                        Label("언로드", systemImage: "memorychip")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("즉시 언로드 및 메모리 반환 (⌘⇧U)")
                } else {
                    Button {
                        appState.startEngineManually()
                    } label: {
                        Label("엔진 준비", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    appState.showModelManager = true
                } label: {
                    Image(systemName: "square.stack.3d.down.right")
                }
                .buttonStyle(.borderless)
                .help("모델 매니저 (⌘M)")

                Button {
                    appState.showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help("설정 (⌘,)")

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        appState.showControlPanel.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .buttonStyle(.borderless)
                .help("생성 컨트롤 패널 토글")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}
