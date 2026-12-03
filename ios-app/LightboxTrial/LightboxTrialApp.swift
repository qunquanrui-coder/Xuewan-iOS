import SwiftUI

@main
struct LightboxTrialApp: App {
    @StateObject private var store = AppSessionStore()

    var body: some Scene {
        WindowGroup {
            TabView {
                ConnectionView(store: store)
                    .tabItem { Label("连接与安装", systemImage: "dot.radiowaves.left.and.right") }
                ToolsView(store: store)
                    .tabItem { Label("扫码与工具", systemImage: "qrcode.viewfinder") }
                DiagnosticsView(store: store)
                    .tabItem { Label("状态与日志", systemImage: "list.bullet.rectangle") }
            }
            .tint(.teal)
        }
    }
}
