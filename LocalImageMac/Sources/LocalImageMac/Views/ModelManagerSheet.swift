import AppKit
import SwiftUI

struct ModelManagerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private let hostMemoryGB = SystemMonitor.totalMemoryGB

    var body: some View {
        VStack(spacing: 0) {
            // 헤더
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("모델 매니저 (macOS MLX)")
                        .font(.system(size: 16, weight: .bold))
                    Text("spec/models.catalog.json 기반 · 현재 기기 통합 메모리 \(hostMemoryGB) GB")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("새로고침") {
                    appState.loadLocalCatalogAndScan()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("닫기") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            // 모델 폴더 경로 바
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.fill")
                    .foregroundStyle(Color.accentColor)
                Text(appState.settings.modelDirectory)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Finder에서 열기") {
                    appState.revealInFinder(path: appState.settings.modelDirectory)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            // 모델 목록
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(appState.catalogModels) { model in
                        modelCard(model)
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 720, height: 560)
    }

    private func modelCard(_ model: ImageCatalogModel) -> some View {
        let dl = appState.activeDownloads[model.id]
        let isDownloading = dl != nil && dl?.done != true && dl?.status == "running"
        let isSelected = appState.selectedModel?.id == model.id
        let compat = compatibilityInfo(minMem: model.minMemoryGB)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.displayName)
                            .font(.system(size: 14, weight: .semibold))

                        Text(model.badgeText)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())

                        Text(compat.label)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(compat.color.opacity(0.15))
                            .foregroundStyle(compat.color)
                            .clipShape(Capsule())

                        if let elo = model.eloScore {
                            Text("Elo \(elo)")
                                .font(.system(size: 10).monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }

                    HStack(spacing: 10) {
                        Text(model.quantization)
                        Text(model.isInstalled
                             ? String(format: "설치됨 %.2f GB", model.diskSizeGB ?? model.estimatedDiskGB)
                             : String(format: "예상 %.1f GB", model.estimatedDiskGB))
                        Text("권장 \(model.minMemoryGB)GB+ RAM")
                        Text(model.license)
                            .lineLimit(1)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }

                Spacer()

                // 액션 버튼
                HStack(spacing: 6) {
                    if model.isInstalled {
                        if isSelected {
                            Label("선택됨", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.green)
                        } else {
                            Button("선택") {
                                appState.selectModel(model.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        Button(role: .destructive) {
                            appState.deleteInstalledModel(model)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("로컬 모델 폴더 삭제")
                    } else if isDownloading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("다운로드 중...")
                                .font(.system(size: 11))
                        }
                    } else {
                        Button("다운로드") {
                            appState.downloadModel(model)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            let cmd = "hf download \(model.repoId) --local-dir \"\(appState.settings.modelDirectory)/\(model.localDirName)\""
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                            appState.showToast("다운로드 명령어를 복사했습니다.")
                        } label: {
                            Image(systemName: "terminal")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("터미널 다운로드 명령 복사")
                    }
                }
            }

            // 지원 기능 배지
            HStack(spacing: 6) {
                featureTag("T2I", active: model.supportsT2I)
                featureTag("참조 편집 (최대 \(model.maxReferenceImages)장)", active: model.supportsEdit)
                featureTag("투명 RGBA PNG", active: model.supportsRGBA)
                featureTag("한글 텍스트", active: model.supportsKoreanText)
                if model.requiresHfAuth {
                    Text("HF 로그인 필요")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.18))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
                }
                Spacer()
                if !model.repoId.isEmpty {
                    Text(model.repoId)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            Text(model.notes)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            if let dl, isDownloading || dl.status == "failed" {
                Text(dl.message)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(dl.status == "failed" ? .red : .secondary)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .stroke(isSelected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func featureTag(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(active ? Color.green.opacity(0.14) : Color.secondary.opacity(0.08))
            .foregroundStyle(active ? .green : .secondary)
            .clipShape(Capsule())
    }

    private func compatibilityInfo(minMem: Int) -> (label: String, color: Color) {
        if hostMemoryGB >= minMem {
            return ("기기 권장", .green)
        } else if hostMemoryGB >= minMem - 8 {
            return ("저메모리 주의", .orange)
        } else {
            return ("메모리 초과", .red)
        }
    }
}
