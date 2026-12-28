import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct LocalImageMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .onAppear {
                    let state = appState
                    appDelegate.onTerminate = {
                        MainActor.assumeIsolated {
                            state.handleAppTermination()
                        }
                    }
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("새 작업") {
                    appState.startNewWork()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("이미지 저장...") {
                    appState.saveSelectedImageAs()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(appState.selectedItem == nil)

                Button("이미지 클립보드 복사") {
                    appState.copySelectedImageToClipboard()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(appState.selectedItem == nil)
            }

            CommandMenu("생성") {
                Button("이미지 생성 / 편집 실행") {
                    appState.generate()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(appState.isGenerating)

                Button("생성 중단") {
                    appState.cancelGeneration()
                }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!appState.isGenerating)

                Divider()

                Button("사이드바 토글") {
                    appState.showSidebar.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            }

            CommandMenu("엔진") {
                Button("모델 매니저") {
                    appState.showModelManager = true
                }
                .keyboardShortcut("m", modifiers: .command)

                Button("엔진 시작") {
                    appState.startEngineManually()
                }

                Button("즉시 언로드 (메모리 반환)") {
                    appState.unloadEngine()
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .appSettings) {
                Button("설정...") {
                    appState.showSettings = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
