import SwiftUI

@main
struct LightboxTrialApp: App {
    @StateObject private var store = AppSessionStore()
    @State private var selectedTab = 0

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                ConnectionView(store: store)
                    .tabItem { Label("连接与安装", systemImage: "dot.radiowaves.left.and.right") }
                    .tag(0)
                ToolsView(store: store)
                    .tabItem { Label("扫码与工具", systemImage: "qrcode.viewfinder") }
                    .tag(1)
                DiagnosticsView(store: store)
                    .tabItem { Label("状态与日志", systemImage: "list.bullet.rectangle") }
                    .tag(2)
            }
            .tint(.teal)
            .onOpenURL { url in
                selectedTab = 0
                store.importCustomAPK(from: url)
            }
        }
    }
}
