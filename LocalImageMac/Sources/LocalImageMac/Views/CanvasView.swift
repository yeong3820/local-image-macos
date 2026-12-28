import AppKit
import SwiftUI

struct CanvasView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            // 오류 / 알림 배너
            if let error = appState.errorBanner {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.system(size: 12))
                        .lineLimit(3)
                    Spacer()
                    Button {
                        appState.errorBanner = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.12))
                .overlay(alignment: .bottom) { Divider() }
            }

            if let toast = appState.infoToast {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.green.opacity(0.12))
                .overlay(alignment: .bottom) { Divider() }
            }

            // 메인 프리뷰 영역
            ZStack {
                Color(nsColor: .underPageBackgroundColor)

                if appState.isGenerating {
                    generatingOverlay
                } else if let item = appState.selectedItem {
                    imagePreview(for: item)
                } else {
                    emptyWelcomeView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 하단 액션 및 메타데이터 바
            if let item = appState.selectedItem, !appState.isGenerating {
                bottomActionBar(for: item)
            }
        }
    }

    @ViewBuilder
    private func imagePreview(for item: GenerationItem) -> some View {
        let displayPath: String = {
            if appState.showOriginalCompare, let firstRef = item.referenceImages.first,
               FileManager.default.fileExists(atPath: firstRef) {
                return firstRef
            }
            return item.outputPath
        }()

        VStack(spacing: 0) {
            // 상단 미니 뷰어 툴바
            HStack(spacing: 10) {
                if !item.referenceImages.isEmpty {
                    Picker("비교", selection: $appState.showOriginalCompare) {
                        Text("결과").tag(false)
                        Text("원본 참조").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                Toggle(isOn: $appState.showCheckerboard) {
                    Label("투명 격자", systemImage: "checkerboard.rectangle")
                        .font(.system(size: 11))
                }
                .toggleStyle(.checkbox)

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        appState.zoomScale = 1.0
                    } label: {
                        Text("맞춤")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Slider(value: $appState.zoomScale, in: 0.5...2.5)
                        .frame(width: 90)

                    Text("\(Int(appState.zoomScale * 100))%")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.85))
            .overlay(alignment: .bottom) { Divider() }

            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    ZStack {
                        if let nsImg = NSImage(contentsOfFile: displayPath) {
                            ZStack {
                                if appState.showCheckerboard {
                                    CheckerboardView()
                                }
                                Image(nsImage: nsImg)
                                    .resizable()
                                    .scaledToFit()
                            }
                            .frame(
                                maxWidth: max(200, (geo.size.width - 48) * appState.zoomScale),
                                maxHeight: max(200, (geo.size.height - 48) * appState.zoomScale)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.secondary)
                                Text("이미지 파일을 찾을 수 없습니다")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                Text(displayPath)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .frame(
                        minWidth: geo.size.width,
                        minHeight: geo.size.height
                    )
                    .padding(24)
                }
            }
        }
    }

    private var generatingOverlay: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 6)
                    .frame(width: 72, height: 72)
                Circle()
                    .trim(from: 0, to: max(0.04, appState.activeJob?.progress ?? 0.05))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .frame(width: 72, height: 72)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.25), value: appState.activeJob?.progress ?? 0)
                Text("\(Int((appState.activeJob?.progress ?? 0.05) * 100))%")
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
            }

            VStack(spacing: 4) {
                Text(appState.activeJob?.message ?? "로컬 MLX 엔진 준비 중...")
                    .font(.system(size: 14, weight: .semibold))
                if let job = appState.activeJob {
                    HStack(spacing: 12) {
                        Text("경과 \(String(format: "%.1f초", job.elapsedSeconds))")
                        if let peak = job.peakMemoryGB, peak > 0 {
                            Text("피크 \(String(format: "%.1f GB", peak))")
                        }
                        Text("\(job.width)×\(job.height)")
                    }
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }

            ProgressView(value: appState.activeJob?.progress ?? 0.05, total: 1.0)
                .frame(width: 280)

            Button(role: .destructive) {
                appState.cancelGeneration()
            } label: {
                Label("생성 중단 (Esc)", systemImage: "stop.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
        .padding(32)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var emptyWelcomeView: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 42))
                .foregroundStyle(Color.accentColor.opacity(0.85))

            Text("LocalImage — 오프라인 네이티브 이미지 스튜디오")
                .font(.system(size: 18, weight: .semibold))

            if let model = appState.selectedModel {
                Text("선택 모델: \(model.displayName) · \(model.quantization) · 완료 후 메모리 즉시 반환")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Text("모델 매니저(⌘M)에서 Apple Silicon MLX 모델을 설치해 주세요.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("빠른 시작 프롬프트")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(quickPrompts, id: \.title) { qp in
                    Button {
                        appState.prompt = qp.prompt
                        if let targetId = qp.preferredModelId,
                           appState.installedModels.contains(where: { $0.id == targetId }) {
                            appState.selectModel(targetId)
                        }
                        appState.transparent = qp.transparent
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(qp.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text(qp.prompt)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color(nsColor: .controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 460)
        }
        .padding(32)
    }

    private func bottomActionBar(for item: GenerationItem) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    appState.saveSelectedImageAs()
                } label: {
                    Label("저장", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.copySelectedImageToClipboard()
                } label: {
                    Label("복사", systemImage: "doc.on.doc")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.sendSelectedImageToReferences()
                } label: {
                    Label("편집 참조로 추가", systemImage: "photo.badge.plus")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.restoreParameters(from: item)
                } label: {
                    Label("파라미터 복원", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.toggleFavorite(item)
                } label: {
                    Image(systemName: item.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(item.isFavorite ? .yellow : .secondary)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    appState.revealInFinder(path: item.outputPath)
                } label: {
                    Label("Finder", systemImage: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
            }

            HStack(spacing: 12) {
                Text(item.modelName)
                    .fontWeight(.medium)
                Text("\(item.width)×\(item.height)")
                Text("\(item.steps) steps")
                Text("Seed \(item.seed)")
                Text(String(format: "%.1f초", item.elapsedSeconds))
                if item.peakMemoryGB > 0 {
                    Text(String(format: "피크 %.1f GB", item.peakMemoryGB))
                }
                if item.transparent {
                    Text("RGBA")
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.purple.opacity(0.16))
                        .foregroundStyle(.purple)
                        .clipShape(Capsule())
                }
                Spacer()
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) { Divider() }
    }

    private struct QuickPrompt {
        let title: String
        let prompt: String
        let preferredModelId: String?
        let transparent: Bool
    }

    private var quickPrompts: [QuickPrompt] {
        [
            QuickPrompt(
                title: "FLUX 3 · 사실적 풍경 사진",
                prompt: "A cozy corner bakery storefront at dawn on a wet cobblestone street, warm golden light spilling through glass windows full of artisan bread, misty morning air, 35mm film photography, crisp focus",
                preferredModelId: "flux3-klein-mlx-8bit",
                transparent: false
            ),
            QuickPrompt(
                title: "Qwen-Image-2.1 · 한글 포스터 & 타이포그래피",
                prompt: "서울 북촌 한옥 카페의 따뜻한 저녁 풍경, 나무 간판에 선명한 한글로 '로컬 스튜디오'라고 적혀 있고 은은한 조명과 비 젖은 골목길, 사실적인 사진",
                preferredModelId: "qwen-image-2.1-turbo-mlx-4bit",
                transparent: false
            ),
            QuickPrompt(
                title: "Qwen-Image-2.1 · 투명 배경(RGBA) 스티커",
                prompt: "귀여운 3D 클레이 스타일의 한국 고양이 바리스타 캐릭터가 커피잔을 들고 있는 모습, 깔끔한 외곽선, transparent background",
                preferredModelId: "qwen-image-2.1-turbo-mlx-4bit",
                transparent: true
            )
        ]
    }
}

private struct CheckerboardView: View {
    var body: some View {
        Canvas { context, size in
            let tile: CGFloat = 12
            let cols = Int(ceil(size.width / tile))
            let rows = Int(ceil(size.height / tile))
            for r in 0..<rows {
                for c in 0..<cols {
                    let isLight = (r + c).isMultiple(of: 2)
                    let rect = CGRect(x: CGFloat(c) * tile, y: CGFloat(r) * tile, width: tile, height: tile)
                    context.fill(
                        Path(rect),
                        with: .color(isLight ? Color.white.opacity(0.85) : Color.gray.opacity(0.28))
                    )
                }
            }
        }
    }
}
