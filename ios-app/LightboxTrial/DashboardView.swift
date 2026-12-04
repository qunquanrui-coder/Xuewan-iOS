import SwiftUI
import UIKit

struct DashboardView: View {
    @ObservedObject var store: AppSessionStore
    let onNavigate: (AppDestination) -> Void

    @State private var showScanner = false
    @State private var showUnbindConfirm = false

    private let gridColumns = [
        GridItem(.adaptive(minimum: 155), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    vehicleHeroCard

                    if store.boundVehicle != nil {
                        DashboardEnergyPreviewCard(control: store.vehicleControl) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            store.remoteHubTab = 3
                            onNavigate(.vehicleInfo)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("快捷入口")
                            .font(.headline)
                            .padding(.horizontal, 4)

                        LazyVGrid(columns: gridColumns, spacing: 12) {
                            QuickActionCard(
                                title: "车机安装",
                                subtitle: adbSubtitle,
                                systemImage: "arrow.down.app.fill",
                                accent: .teal
                            ) {
                                onNavigate(.installer)
                            }

                            QuickActionCard(
                                title: "行车记录仪",
                                subtitle: store.dashcamEndpoint == nil ? "热点扫码下载到相册" : "已连 \(store.dashcamEndpoint!.host)",
                                systemImage: "video.badge.waveform.fill",
                                accent: .blue
                            ) {
                                onNavigate(.dashcam)
                            }

                            VehicleInfoQuickCard(
                                control: store.vehicleControl,
                                isBound: store.boundVehicle != nil
                            ) {
                                store.remoteHubTab = 3
                                onNavigate(.vehicleInfo)
                            }

                            QuickActionCard(
                                title: "远程灯语",
                                subtitle: store.boundVehicle == nil ? "绑定车辆后可用" : "灯语库与车辆控制",
                                systemImage: "sparkles",
                                accent: .indigo
                            ) {
                                store.remoteHubTab = 0
                                onNavigate(.remote)
                            }

                            QuickActionCard(
                                title: "远程查看 / 喊话",
                                subtitle: store.boundVehicle == nil ? "绑定车辆后可用" : "WebRTC 实时视角与喊话",
                                systemImage: "video.fill",
                                accent: .orange
                            ) {
                                store.remoteHubTab = 1
                                onNavigate(.remote)
                            }

                            QuickActionCard(
                                title: "灯语创作工作室",
                                subtitle: "364×28 / 246×8 像素与动效",
                                systemImage: "wand.and.stars",
                                accent: .pink
                            ) {
                                onNavigate(.lightStudio)
                            }

                            QuickActionCard(
                                title: "公告与车机服务",
                                subtitle: "官方公告、行人预警与反馈",
                                systemImage: "megaphone.fill",
                                accent: .mint
                            ) {
                                onNavigate(.community)
                            }

                            QuickActionCard(
                                title: "车机应用市场",
                                subtitle: "音乐、影视与车机工具",
                                systemImage: "bag.fill",
                                accent: .cyan
                            ) {
                                onNavigate(.carMarket)
                            }

                            QuickActionCard(
                                title: "车机应用管理",
                                subtitle: "多屏应用体检与权限",
                                systemImage: "square.grid.2x2.fill",
                                accent: .purple
                            ) {
                                onNavigate(.carApps)
                            }

                            QuickActionCard(
                                title: "诊断与工具",
                                subtitle: "扫码、SHA-256 与日志",
                                systemImage: "wrench.and.screwdriver.fill",
                                accent: .gray
                            ) {
                                onNavigate(.tools)
                            }
                        }
                    }

                    adbStatusSummaryCard
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .refreshable {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if store.boundVehicle != nil {
                    store.syncBoundVehicleStatus()
                    if store.vehicleControl.phase.isReady {
                        store.vehicleControl.requestVehicleInfoStatus()
                    }
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            .onAppear {
                if let vehicle = store.boundVehicle {
                    store.vehicleControl.loadCachedTelemetry(for: vehicle.bindingId)
                }
            }
            .navigationTitle("车机连接")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showScanner = true
                    } label: {
                        Label("扫一扫", systemImage: "qrcode.viewfinder")
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerSheet { code in
                    store.handleUniversalQRCode(code, onNavigate: onNavigate)
                }
            }
            .confirmationDialog(
                "确认解除本机与该车辆的绑定？",
                isPresented: $showUnbindConfirm,
                titleVisibility: .visible
            ) {
                Button("解除绑定", role: .destructive) {
                    store.unbindCurrentVehicle()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("解绑后将断开远程灯语与远程查看，可随时在车机重新扫码绑定。")
            }
        }
    }

    private var vehicleHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: store.boundVehicle == nil ? "car.badge.gearshape" : "car.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        LinearGradient(
                            colors: store.boundVehicle == nil ? [.gray, .teal] : [.teal, .blue],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 14)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    if let vehicle = store.boundVehicle {
                        HStack(spacing: 6) {
                            Text(vehicle.vehicleName)
                                .font(.title3.weight(.bold))
                            Text("已绑定")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.16), in: Capsule())
                                .foregroundStyle(.green)
                        }
                        if !vehicle.lightboxVersion.isEmpty {
                            Text("车机 LIGHTBOX MAX：v\(vehicle.lightboxVersion)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("绑定 ID：\(vehicle.bindingId.prefix(12))…")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("尚未绑定车辆")
                            .font(.title3.weight(.bold))
                        Text("扫描车机 LIGHTBOX MAX 中的绑定二维码，解锁车辆状态、远程灯语与远程查看")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            if let vehicle = store.boundVehicle, vehicle.lightboxUpdateAvailable {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("车机 LIGHTBOX MAX 有新版本 v\(vehicle.lightboxLatestVersion)")
                            .font(.caption.weight(.semibold))
                        if !vehicle.lightboxLatestNotes.isEmpty {
                            Text(vehicle.lightboxLatestNotes)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer()
                    Button("去更新") {
                        onNavigate(.installer)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(.orange)
                }
                .padding(10)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            }

            if let msg = store.vehicleBindingStatus {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(store.vehicleBindingError ? Color.red : Color.secondary)
            }

            HStack(spacing: 10) {
                if store.boundVehicle != nil {
                    Button {
                        store.syncBoundVehicleStatus()
                    } label: {
                        HStack(spacing: 6) {
                            if store.isSyncingVehicle {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("同步车辆状态")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(store.isSyncingVehicle)

                    Button {
                        showScanner = true
                    } label: {
                        Label("重扫", systemImage: "qrcode")
                    }
                    .buttonStyle(.bordered)

                    Button(role: .destructive) {
                        showUnbindConfirm = true
                    } label: {
                        Text("解绑")
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        showScanner = true
                    } label: {
                        HStack {
                            if store.isSyncingVehicle {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "qrcode.viewfinder")
                            }
                            Text(store.isSyncingVehicle ? "正在绑定车辆…" : "扫码绑定车辆 / 记录仪")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)
                    .disabled(store.isSyncingVehicle)

                    Button {
                        store.fetchBoundVehiclesFromCloud()
                    } label: {
                        Label("云端恢复", systemImage: "icloud.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isSyncingVehicle)
                }
            }

            if store.boundVehicles.count > 1 {
                HStack {
                    Text("已绑定车辆")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        ForEach(store.boundVehicles) { vehicle in
                            Button {
                                store.selectBoundVehicle(vehicle)
                            } label: {
                                if vehicle.bindingId == store.boundVehicle?.bindingId {
                                    Label(vehicle.vehicleName, systemImage: "checkmark")
                                } else {
                                    Text(vehicle.vehicleName)
                                }
                            }
                        }
                    } label: {
                        Label("切换车辆（\(store.boundVehicles.count)）", systemImage: "arrow.left.arrow.right")
                            .font(.caption.weight(.medium))
                    }
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var adbStatusSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("车机热点 ADB 通道", systemImage: "wifi")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(adbBadgeText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(store.connectedDeviceInfo == nil ? Color.secondary : Color.green)
            }
            if let info = store.connectedDeviceInfo {
                let targetLabel = store.selectedUserId == AppSessionStore.defaultUserSentinel
                    ? "默认空间"
                    : "user \(store.selectedUserId)"
                Text("\(info.manufacturer) \(info.model) · Android \(info.androidVersion) · 当前目标 \(targetLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("连接车机热点后，在「车机安装」中即可一键拉取官方包、推送自定义 APK 或管理各屏应用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var adbSubtitle: String {
        if let info = store.connectedDeviceInfo {
            return "已连 \(info.model)"
        }
        return "官方 OTA 与自定义 APK"
    }

    private var adbBadgeText: String {
        switch store.connectionState {
        case .connected: return "已连接"
        case .connecting: return "连接中…"
        case .failed: return "连接失败"
        case .disconnected: return "未连接"
        }
    }
}

private struct VehicleInfoQuickCard: View {
    @ObservedObject var control: VehicleControlClient
    let isBound: Bool
    let action: () -> Void

    var body: some View {
        QuickActionCard(
            title: "车辆信息",
            subtitle: control.vehicleTelemetry.compactSummary
                ?? (isBound ? "里程、电量、胎压与空调" : "绑定车辆后可用"),
            systemImage: "gauge",
            accent: .green,
            action: action
        )
    }
}

private struct DashboardEnergyPreviewCard: View {
    @ObservedObject var control: VehicleControlClient
    let onOpen: () -> Void

    var body: some View {
        let hasMetrics = control.telemetryMetrics.totalRangeKm != nil
            || control.telemetryMetrics.evRangeKm != nil
            || control.telemetryMetrics.batterySocPct != nil
        if hasMetrics {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 6) {
                    VehicleDualEnergyCard(
                        snapshot: control.vehicleTelemetry,
                        metrics: control.telemetryMetrics,
                        thresholds: control.alertThresholds
                    )
                    HStack {
                        let alerts = control.alertThresholds.evaluateAlerts(
                            metrics: control.telemetryMetrics,
                            tires: control.vehicleTelemetry.tires
                        )
                        if let first = alerts.first {
                            Label("\(first.title)（共 \(alerts.count) 项）", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else if control.isShowingCachedTelemetry {
                            Label("显示最近一次车况缓存 · 点击刷新", systemImage: "clock.arrow.circlepath")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Label("点击查看四轮胎压、油电占比与趋势图表", systemImage: "chart.line.uptrend.xyaxis")
                                .font(.caption2)
                                .foregroundStyle(.teal)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 6)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

private struct QuickActionCard: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(
                        LinearGradient(colors: [accent, accent.opacity(0.78)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
