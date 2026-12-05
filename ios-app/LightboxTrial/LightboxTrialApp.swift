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
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

@main
struct LightboxTrialApp: App {
    @StateObject private var store = AppSessionStore()
    @AppStorage("app_appearance_mode") private var appearanceMode: Int = 0

    private var preferredScheme: ColorScheme? {
        switch appearanceMode {
        case 1: return .dark
        case 2: return .light
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            AdaptiveRootView(store: store)
                .tint(.teal)
                .preferredColorScheme(preferredScheme)
        }
    }
}

private struct AdaptiveRootView: View {
    @ObservedObject var store: AppSessionStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedDestination: AppDestination? = .dashboard
    @State private var compactTab: AppDestination = .dashboard
    @State private var showVehicleInfoSheet = false
    @State private var showLightStudioSheet = false
    @State private var showCarAppsSheet = false
    @State private var showCarMarketSheet = false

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
                    .navigationTitle("领驭 900")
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
                .sheet(isPresented: $showVehicleInfoSheet) {
                    NavigationStack {
                        VehicleInfoView(store: store, control: store.vehicleControl)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭") { showVehicleInfoSheet = false }
                                }
                            }
                    }
                }
                .sheet(isPresented: $showLightStudioSheet) {
                    NavigationStack {
                        LightStudioView(store: store)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭") { showLightStudioSheet = false }
                                }
                            }
                    }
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
                if showVehicleInfoSheet {
                    showVehicleInfoSheet = false
                    selectedDestination = .vehicleInfo
                } else if showLightStudioSheet {
                    showLightStudioSheet = false
                    selectedDestination = .lightStudio
                } else if showCarAppsSheet {
                    showCarAppsSheet = false
                    selectedDestination = .carApps
                } else if showCarMarketSheet {
                    showCarMarketSheet = false
                    selectedDestination = .carMarket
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
            navigate(to: .vehicleInfo)
        case .remoteView:
            store.remoteHubTab = 1
            navigate(to: .remote)
        case .lightStudio:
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
        showVehicleInfoSheet = false
        showLightStudioSheet = false
        showCarAppsSheet = false
        showCarMarketSheet = false
        switch destination {
        case .vehicleInfo:
            showVehicleInfoSheet = true
        case .lightStudio:
            showLightStudioSheet = true
        case .carApps:
            showCarAppsSheet = true
        case .carMarket:
            showCarMarketSheet = true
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
        case .tools:
            ToolsView(store: store) { dest in
                selectedDestination = dest
            }
        }
    }
}
