import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ControlPanelView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showNegativePrompt = false
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 모드 선택
                    Picker("모드", selection: $appState.mode) {
                        ForEach(GenerationMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!(appState.selectedModel?.supportsEdit ?? true))

                    // 프롬프트 입력
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("프롬프트")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            if appState.settings.enablePromptEnhancer {
                                Button {
                                    appState.enhancePromptWithLocalLLM()
                                } label: {
                                    if appState.isEnhancingPrompt {
                                        HStack(spacing: 4) {
                                            ProgressView().controlSize(.mini)
                                            Text("확장 중...")
                                        }
                                        .font(.system(size: 11))
                                    } else {
                                        Label("로컬 LLM 확장", systemImage: "sparkles")
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(appState.isEnhancingPrompt || appState.isGenerating)
                                .help("LocalLLM (oMLX) 서버로 한국어/짧은 문장을 영문 상세 묘사로 확장합니다")
                            }
                        }

                        TextEditor(text: $appState.prompt)
                            .font(.system(size: 13))
                            .frame(minHeight: 96, maxHeight: 150)
                            .padding(6)
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                            )

                        if let model = appState.selectedModel, !model.supportsKoreanText {
                            Text("팁: \(model.family)는 상세한 영문 장면 묘사에서 품질이 가장 높습니다.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        } else if appState.selectedModel?.supportsKoreanText == true {
                            Text("팁: 한글 문구를 따옴표('...')로 넣으면 이미지 속 한글 타이포그래피까지 렌더링합니다.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }

                    // 참조 이미지 영역 (편집 모드)
                    if appState.mode == .edit {
                        referenceImagesSection
                    }

                    // 네거티브 프롬프트 (접이식)
                    if appState.selectedModel?.mfluxFamily == "qwen-2.1" {
                        DisclosureGroup("네거티브 프롬프트 (선택)", isExpanded: $showNegativePrompt) {
                            TextField("예: blurry, low quality, distorted", text: $appState.negativePrompt)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .padding(.top, 4)
                        }
                        .font(.system(size: 12, weight: .medium))
                    }

                    Divider()

                    // 해상도 프리셋
                    VStack(alignment: .leading, spacing: 6) {
                        Text("해상도 / 비율")
                            .font(.system(size: 12, weight: .semibold))

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            ForEach(AspectPreset.presets) { preset in
                                let active = appState.width == preset.width && appState.height == preset.height
                                Button {
                                    appState.applyPreset(preset)
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 5)
                                        .background(active ? Color.accentColor.opacity(0.18) : Color(nsColor: .controlBackgroundColor))
                                        .foregroundStyle(active ? Color.accentColor : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7)
                                                .stroke(active ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.08), lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Text("W").font(.system(size: 11)).foregroundStyle(.secondary)
                                TextField("1024", value: $appState.width, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12).monospacedDigit())
                            }
                            HStack(spacing: 4) {
                                Text("H").font(.system(size: 11)).foregroundStyle(.secondary)
                                TextField("1024", value: $appState.height, format: .number)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12).monospacedDigit())
                            }
                        }
                    }

                    // 스텝 수
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("생성 스텝 (Steps)")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text("\(appState.steps)")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(appState.steps) },
                                set: { appState.steps = Int($0.rounded()) }
                            ),
                            in: 4...40,
                            step: 1
                        )
                    }

                    // 편집 강도 (Qwen Edit 등)
                    if appState.mode == .edit && appState.selectedModel?.mfluxFamily == "qwen-2.1" {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("편집 강도 (Strength)")
                                    .font(.system(size: 12, weight: .semibold))
                                Spacer()
                                Text(String(format: "%.2f", appState.strength))
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $appState.strength, in: 0.2...1.0, step: 0.05)
                        }
                    }

                    // 시드 설정
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: $appState.useFixedSeed) {
                            Text("고정 시드 사용")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .toggleStyle(.checkbox)

                        if appState.useFixedSeed {
                            HStack(spacing: 6) {
                                TextField("시드 숫자", text: $appState.fixedSeedText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12).monospacedDigit())
                                Button {
                                    appState.fixedSeedText = String(Int.random(in: 1...999_999_999))
                                } label: {
                                    Image(systemName: "dice")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("랜덤 시드 생성")
                            }
                        }
                    }

                    // 투명 배경 RGBA (Qwen-Image-2.1 지원 시)
                    if appState.selectedModel?.supportsRGBA == true {
                        Toggle(isOn: $appState.transparent) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("투명 배경 PNG (RGBA)")
                                    .font(.system(size: 12, weight: .medium))
                                Text("알파 채널이 포함된 투명 PNG로 저장")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                }
                .padding(14)
            }

            Divider()

            // 하단 Primary 실행 버튼
            VStack(spacing: 6) {
                if appState.isGenerating {
                    Button(role: .destructive) {
                        appState.cancelGeneration()
                    } label: {
                        Label("생성 중단 (Esc)", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button {
                        appState.generate()
                    } label: {
                        Label(
                            appState.mode == .edit ? "이미지 편집 실행 (⌘↵)" : "이미지 생성 (⌘↵)",
                            systemImage: "sparkles"
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                HStack {
                    Text(appState.settings.lowRamMode ? "저메모리 모드 ON · 완료 시 100% 반환" : "표준 모드")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(12)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 320)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
        .overlay(alignment: .leading) {
            Divider()
        }
    }

    private var referenceImagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("참조 이미지 (\(appState.referenceImages.count)/\(appState.selectedModel?.maxReferenceImages ?? 10))")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    appState.pickReferenceImages()
                } label: {
                    Label("추가", systemImage: "plus")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            if appState.referenceImages.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                    Text("이미지를 드래그하거나 '추가'를 클릭하세요")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isDropTargeted ? Color.accentColor : Color.primary.opacity(0.18),
                            style: StrokeStyle(lineWidth: 1.5, dash: [5])
                        )
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(appState.referenceImages.enumerated()), id: \.offset) { idx, path in
                            ZStack(alignment: .topTrailing) {
                                ThumbnailView(path: path)
                                    .frame(width: 60, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                                    )
                                Button {
                                    appState.removeReferenceImage(at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(.white, .black.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 4, y: -4)
                            }
                            .padding(.top, 4)
                        }
                    }
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        appState.addReferenceURLs([url])
                    }
                }
            }
            return true
        }
    }
}
