import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            TopStatusBar()

            HStack(spacing: 0) {
                if appState.showSidebar {
                    SidebarView()
                }

                CanvasView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if appState.showControlPanel {
                    ControlPanelView()
                }
            }
        }
        .frame(minWidth: 1040, minHeight: 680)
        .sheet(isPresented: $appState.showModelManager) {
            ModelManagerSheet()
                .environmentObject(appState)
        }
        .sheet(isPresented: $appState.showSettings) {
            SettingsSheet()
                .environmentObject(appState)
        }
    }
}
