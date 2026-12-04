import SwiftUI

enum AppDestination: String, CaseIterable, Identifiable, Hashable {
    case dashboard
    case vehicleInfo
    case installer
    case carMarket
    case carApps
    case dashcam
    case remote
    case lightStudio
    case community
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "首页"
        case .vehicleInfo: return "车辆信息"
        case .installer: return "车机安装"
        case .carMarket: return "应用市场"
        case .carApps: return "应用管理"
        case .dashcam: return "行车记录仪"
        case .remote: return "灯语与远程"
        case .lightStudio: return "灯语创作"
        case .community: return "公告与服务"
        case .tools: return "工具与日志"
        }
    }

    var systemImage: String {
        switch self {
        case .dashboard: return "car.fill"
        case .vehicleInfo: return "gauge"
        case .installer: return "arrow.down.app.fill"
        case .carMarket: return "bag.fill"
        case .carApps: return "square.grid.2x2.fill"
        case .dashcam: return "video.badge.waveform"
        case .remote: return "sparkles"
        case .lightStudio: return "wand.and.stars"
        case .community: return "megaphone.fill"
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

@main
struct LightboxTrialApp: App {
    @StateObject private var store = AppSessionStore()

    var body: some Scene {
        WindowGroup {
            AdaptiveRootView(store: store)
                .tint(.teal)
        }
    }
}

private struct AdaptiveRootView: View {
    @ObservedObject var store: AppSessionStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedDestination: AppDestination? = .dashboard
    @State private var compactTab: AppDestination = .dashboard
    @State private var showCarAppsSheet = false
    @State private var showCarMarketSheet = false
    @State private var showCommunitySheet = false

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                // Unfolded iPhone Duo / iPad adaptive split workspace
                NavigationSplitView {
                    List(AppDestination.allCases, selection: $selectedDestination) { dest in
                        NavigationLink(value: dest) {
                            Label(dest.title, systemImage: dest.systemImage)
                        }
                    }
                    .navigationTitle("车机连接")
                } detail: {
                    destinationView(selectedDestination ?? .dashboard)
                }
            } else {
                // Standard iPhone / folded iPhone Duo compact 5-tab bar
                TabView(selection: $compactTab) {
                    DashboardView(store: store) { dest in
                        navigateCompact(to: dest)
                    }
                    .tabItem { Label("首页", systemImage: "car.fill") }
                    .tag(AppDestination.dashboard)

                    ConnectionView(store: store)
                        .tabItem { Label("安装", systemImage: "arrow.down.app.fill") }
                        .tag(AppDestination.installer)

                    DashcamView(store: store)
                        .tabItem { Label("记录仪", systemImage: "video.badge.waveform") }
                        .tag(AppDestination.dashcam)

                    RemoteHubView(store: store)
                        .tabItem { Label("灯语远程", systemImage: "sparkles") }
                        .tag(AppDestination.remote)

                    ToolsView(store: store) { dest in
                        navigateCompact(to: dest)
                    }
                    .tabItem { Label("工具日志", systemImage: "wrench.and.screwdriver") }
                    .tag(AppDestination.tools)
                }
                .sheet(isPresented: $showCarAppsSheet) {
                    NavigationStack {
                        CarAppsView(store: store)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭") { showCarAppsSheet = false }
                                }
                            }
                    }
                }
                .sheet(isPresented: $showCarMarketSheet) {
                    NavigationStack {
                        CarMarketView(store: store)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭") { showCarMarketSheet = false }
                                }
                            }
                    }
                }
                .sheet(isPresented: $showCommunitySheet) {
                    NavigationStack {
                        CommunityServicesView(store: store)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭") { showCommunitySheet = false }
                                }
                            }
                    }
                }
            }
        }
        .onOpenURL { url in
            store.handleIncomingURL(url) { destination in
                navigate(to: destination)
            }
        }
        .onAppear {
            if let pending = AppIntentNavigationBridge.consumePendingTarget() {
                handleAppIntentRoute(pending)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appIntentNavigate)) { note in
            if let pending = AppIntentNavigationBridge.consumePendingTarget() {
                handleAppIntentRoute(pending)
            } else if let raw = note.userInfo?["target"] as? String,
                      let target = AppIntentRouteTarget(rawValue: raw) {
                handleAppIntentRoute(target)
            }
        }
        .onChange(of: horizontalSizeClass) { newSizeClass in
            if newSizeClass == .regular {
                if showCarAppsSheet {
                    showCarAppsSheet = false
                    selectedDestination = .carApps
                } else if showCarMarketSheet {
                    showCarMarketSheet = false
                    selectedDestination = .carMarket
                } else if showCommunitySheet {
                    showCommunitySheet = false
                    selectedDestination = .community
                } else if compactTab == .remote && store.remoteHubTab == 2 {
                    selectedDestination = .lightStudio
                } else if compactTab == .remote && store.remoteHubTab == 3 {
                    selectedDestination = .vehicleInfo
                } else {
                    selectedDestination = compactTab
                }
            } else if let current = selectedDestination {
                navigateCompact(to: current)
            }
        }
        .onChange(of: scenePhase) { newPhase in
            switch newPhase {
            case .background:
                store.handleAppBackgrounded()
            case .active:
                store.handleAppBecameActive()
            default:
                break
            }
        }
    }

    private func handleAppIntentRoute(_ target: AppIntentRouteTarget) {
        switch target {
        case .vehicleInfo:
            store.remoteHubTab = 3
            navigate(to: .vehicleInfo)
        case .remoteView:
            store.remoteHubTab = 1
            navigate(to: .remote)
        case .lightStudio:
            store.remoteHubTab = 2
            navigate(to: .lightStudio)
        case .lightShow:
            store.remoteHubTab = 0
            navigate(to: .remote)
        }
    }

    private func navigate(to destination: AppDestination) {
        if horizontalSizeClass == .regular {
            selectedDestination = destination
        } else {
            navigateCompact(to: destination)
        }
    }

    private func navigateCompact(to destination: AppDestination) {
        switch destination {
        case .carApps:
            showCarAppsSheet = true
        case .carMarket:
            showCarMarketSheet = true
        case .community:
            showCommunitySheet = true
        case .vehicleInfo:
            store.remoteHubTab = 3
            compactTab = .remote
        case .lightStudio:
            store.remoteHubTab = 2
            compactTab = .remote
        default:
            compactTab = destination
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: AppDestination) -> some View {
        switch destination {
        case .dashboard:
            DashboardView(store: store) { dest in
                selectedDestination = dest
            }
        case .vehicleInfo:
            NavigationStack {
                VehicleInfoView(store: store, control: store.vehicleControl)
            }
        case .installer:
            ConnectionView(store: store)
        case .carMarket:
            NavigationStack {
                CarMarketView(store: store)
            }
        case .carApps:
            NavigationStack {
                CarAppsView(store: store)
            }
        case .dashcam:
            DashcamView(store: store)
        case .remote:
            RemoteHubView(store: store)
        case .lightStudio:
            NavigationStack {
                LightStudioView(store: store)
            }
        case .community:
            NavigationStack {
                CommunityServicesView(store: store)
            }
        case .tools:
            ToolsView(store: store) { dest in
                selectedDestination = dest
            }
        }
    }
}
