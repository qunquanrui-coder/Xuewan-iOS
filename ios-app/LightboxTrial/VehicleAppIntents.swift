#if canImport(AppIntents)
import AppIntents
import Foundation

extension Notification.Name {
    static let appIntentNavigate = Notification.Name("com.qunquanrui.xuewantrial.appIntentNavigate")
}

enum AppIntentRouteTarget: String {
    case vehicleInfo
    case remoteView
    case lightStudio
    case lightShow
}

/// Bridges Siri / Shortcuts deep-link targets safely across both cold app launch and warm resume.
@MainActor
enum AppIntentNavigationBridge {
    private static var pendingTarget: AppIntentRouteTarget?

    static func route(to target: AppIntentRouteTarget) {
        pendingTarget = target
        NotificationCenter.default.post(
            name: .appIntentNavigate,
            object: nil,
            userInfo: ["target": target.rawValue]
        )
    }

    static func consumePendingTarget() -> AppIntentRouteTarget? {
        let target = pendingTarget
        pendingTarget = nil
        return target
    }
}

// MARK: - Siri & Shortcuts: Check Vehicle Range / SOC / Fuel / Odometer

struct CheckVehicleStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "查询车辆续航与电量"
    static var description = IntentDescription("查看已绑定领克 900 最近同步的电量、纯电与综合续航、剩余油量、累计里程与胎压概况。")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle = MobileSecureKeychain.shared.loadBoundVehicle() else {
            return .result(dialog: "尚未绑定车辆，请先打开「车机连接」扫码绑定领克 900。")
        }

        let cacheKey = "cached_vehicle_state_v1_\(vehicle.bindingId)"
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let flat = try? JSONDecoder().decode([String: String].self, from: data),
              !flat.isEmpty else {
            return .result(dialog: "\(vehicle.vehicleName) 暂无本地缓存车况，请打开「车机连接」刷新一次车辆信息。")
        }

        let snap = VehicleTelemetrySnapshot.parse(from: flat)
        let metrics = VehicleTelemetryNumericMetrics.parse(from: flat)
        let thresholds = VehicleAlertThresholds.load()
        let alerts = thresholds.evaluateAlerts(metrics: metrics, tires: snap.tires)

        var parts: [String] = []
        if let soc = snap.batteryPercent { parts.append("电量 \(soc)") }
        if let ev = snap.evRangeKm { parts.append("纯电续航 \(ev)") }
        if let fuelRange = snap.fuelRangeKm { parts.append("燃油续航 \(fuelRange)") }
        if let total = snap.totalRangeKm { parts.append("综合续航 \(total)") }
        if let fuel = snap.fuelLevel { parts.append("剩余油量 \(fuel)") }
        if let odo = snap.odometerKm { parts.append("累计里程 \(odo)") }
        if let cabin = snap.cabinTemp { parts.append("车内温度 \(cabin)") }

        var summary: String
        if parts.isEmpty {
            summary = "\(vehicle.vehicleName) 已缓存车况，请打开 App 查看详细数据。"
        } else {
            summary = "\(vehicle.vehicleName) 当前：" + parts.joined(separator: "，") + "。"
        }

        if let firstAlert = alerts.first {
            summary += " 注意：\(firstAlert.title)（\(firstAlert.detail)）。"
        }

        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}

// MARK: - Siri & Shortcuts: Open Vehicle Info

struct OpenVehicleInfoIntent: AppIntent {
    static var title: LocalizedStringResource = "打开车辆信息"
    static var description = IntentDescription("打开「车机连接」并直达车辆实时信息、四轮胎压与趋势图表。")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentNavigationBridge.route(to: .vehicleInfo)
        return .result()
    }
}

// MARK: - Siri & Shortcuts: Open Remote Camera View

struct OpenRemoteViewIntent: AppIntent {
    static var title: LocalizedStringResource = "打开远程看车"
    static var description = IntentDescription("打开「车机连接」并直达远程摄像头实时查看与远程喊话。")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentNavigationBridge.route(to: .remoteView)
        return .result()
    }
}

// MARK: - Siri & Shortcuts: Open LightStudio

struct OpenLightStudioIntent: AppIntent {
    static var title: LocalizedStringResource = "打开灯语创作"
    static var description = IntentDescription("打开「车机连接」灯语创作工作室，编辑或推送交互灯语。")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppIntentNavigationBridge.route(to: .lightStudio)
        return .result()
    }
}

// MARK: - Registered Siri App Shortcuts Provider (iOS 16.0+ compatible @AppShortcutsBuilder)

struct LightboxAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckVehicleStatusIntent(),
            phrases: [
                "用\(.applicationName)查续航",
                "用\(.applicationName)查车况",
                "查询\(.applicationName)电量和油量"
            ]
        )
        AppShortcut(
            intent: OpenVehicleInfoIntent(),
            phrases: [
                "打开\(.applicationName)车辆信息",
                "用\(.applicationName)看胎压"
            ]
        )
        AppShortcut(
            intent: OpenRemoteViewIntent(),
            phrases: [
                "用\(.applicationName)远程看车",
                "打开\(.applicationName)远程查看"
            ]
        )
        AppShortcut(
            intent: OpenLightStudioIntent(),
            phrases: [
                "打开\(.applicationName)灯语创作"
            ]
        )
    }
}
#endif
