import AppKit
import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            // 상단 액션
            VStack(spacing: 8) {
                Button {
                    appState.startNewWork()
                } label: {
                    Label("새 작업", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("프롬프트·모델 검색", text: $appState.searchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !appState.searchQuery.isEmpty {
                            Button {
                                appState.searchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 7))

                    Button {
                        appState.favoritesOnly.toggle()
                    } label: {
                        Image(systemName: appState.favoritesOnly ? "star.fill" : "star")
                            .foregroundStyle(appState.favoritesOnly ? .yellow : .secondary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("즐겨찾기만 보기")
                }
            }
            .padding(12)

            Divider()

            // 히스토리 목록
            if appState.filteredHistory.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text(appState.history.isEmpty ? "생성된 이미지가 없습니다" : "검색 결과가 없습니다")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(appState.filteredHistory) { item in
                            HistoryRowCard(
                                item: item,
                                isSelected: appState.selectedItemId == item.id
                            )
                            .onTapGesture {
                                appState.selectedItemId = item.id
                                appState.showOriginalCompare = false
                                appState.zoomScale = 1.0
                            }
                            .contextMenu {
                                Button("파라미터 복원 (변형 생성)") {
                                    appState.restoreParameters(from: item)
                                }
                                Button("편집 참조 이미지로 추가") {
                                    appState.addReferenceURLs([URL(fileURLWithPath: item.outputPath)])
                                }
                                Button(item.isFavorite ? "즐겨찾기 해제" : "즐겨찾기 추가") {
                                    appState.toggleFavorite(item)
                                }
                                Button("Finder에서 보기") {
                                    appState.revealInFinder(path: item.outputPath)
                                }
                                Divider()
                                Button("목록에서만 삭제", role: .destructive) {
                                    appState.deleteHistoryItem(item, removeFile: false)
                                }
                                Button("이미지 파일까지 삭제", role: .destructive) {
                                    appState.deleteHistoryItem(item, removeFile: true)
                                }
                            }
                        }
                    }
                    .padding(10)
                }
            }

            Divider()

            // 하단 푸터
            HStack(spacing: 8) {
                Button {
                    appState.revealInFinder(path: appState.settings.outputDirectory)
                } label: {
                    Label("출력 폴더", systemImage: "folder")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)

                Spacer()

                Text("\(appState.history.count)장")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(width: 260)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        .overlay(alignment: .trailing) {
            Divider()
        }
    }
}

private struct HistoryRowCard: View {
    let item: GenerationItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            ThumbnailView(path: item.outputPath)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.prompt)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if item.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.yellow)
                    }
                }

                HStack(spacing: 6) {
                    Text(item.mode == .edit ? "편집" : "생성")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(item.mode == .edit ? Color.purple.opacity(0.18) : Color.blue.opacity(0.14))
                        .foregroundStyle(item.mode == .edit ? .purple : .blue)
                        .clipShape(Capsule())

                    Text("\(item.width)×\(item.height)")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text(String(format: "%.0fs", item.elapsedSeconds))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}

struct ThumbnailView: View {
    let path: String

    var body: some View {
        if let nsImage = NSImage(contentsOfFile: path) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Color.secondary.opacity(0.12)
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
