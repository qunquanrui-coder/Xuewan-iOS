import SwiftUI

@main
struct LightboxTrialApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                ConnectionView()
                    .tabItem { Label("连接", systemImage: "dot.radiowaves.left.and.right") }
                ToolsView()
                    .tabItem { Label("文件与扫码", systemImage: "doc.viewfinder") }
            }
            .tint(.teal)
        }
    }
}
