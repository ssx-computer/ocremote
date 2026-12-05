import SwiftUI

@main
struct OpenCodeRemoteApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(Color.blue)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        Group {
            switch app.connectionState {
            case .idle:
                ConnectView()
            case .connecting:
                ProgressView("正在连接电脑…")
                    .padding(40)
            case .connected, .disconnected:
                MainTabView()
            }
        }
        .onAppear {
            if app.connectionState == .idle {
                app.loadSavedAndConnect()
            }
        }
    }
}
